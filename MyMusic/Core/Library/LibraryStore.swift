import Foundation
import Combine

struct CustomPlaylist: Identifiable, Hashable, Codable {
    var id: UUID = UUID()
    var name: String
    var songs: [Song] = []
    var createdAt: Date = Date()
}

private struct LibrarySnapshot: Codable {
    var liked: [Song] = []
    var recent: [Song] = []
    var playlists: [CustomPlaylist] = []
    var downloaded: [Song] = []
}

/// 喜欢、最近播放、自建歌单、下载记录，全部存在 Documents/library.json。
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var liked: [Song] = []
    @Published private(set) var recent: [Song] = []
    @Published private(set) var playlists: [CustomPlaylist] = []
    @Published private(set) var downloaded: [Song] = []
    @Published private(set) var downloading: Set<String> = []

    private var snapshotURL: URL {
        LocalLibrary.documents.appendingPathComponent("library.json")
    }

    init() {
        load()
    }

    // MARK: - 喜欢

    func isLiked(_ song: Song) -> Bool { liked.contains(where: { $0.id == song.id }) }

    func toggleLike(_ song: Song) {
        if let index = liked.firstIndex(where: { $0.id == song.id }) {
            liked.remove(at: index)
        } else {
            liked.insert(song, at: 0)
        }
        save()
    }

    // MARK: - 最近播放

    func addRecent(_ song: Song) {
        recent.removeAll(where: { $0.id == song.id })
        recent.insert(song, at: 0)
        if recent.count > 100 { recent.removeLast(recent.count - 100) }
        save()
    }

    var todayRecentCount: Int {
        // 只记录顺序，不做时间戳；这里用列表长度近似“今天听过”。
        min(recent.count, 99)
    }

    // MARK: - 自建歌单

    @discardableResult
    func createPlaylist(named name: String) -> UUID {
        let playlist = CustomPlaylist(name: name)
        playlists.append(playlist)
        save()
        return playlist.id
    }

    func add(_ songs: [Song], to playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        for song in songs where !playlists[index].songs.contains(where: { $0.id == song.id }) {
            playlists[index].songs.append(song)
        }
        save()
    }

    func remove(_ songID: String, from playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].songs.removeAll(where: { $0.id == songID })
        save()
    }

    func rename(_ playlistID: UUID, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        playlists[index].name = name
        save()
    }

    func deletePlaylist(_ playlistID: UUID) {
        playlists.removeAll(where: { $0.id == playlistID })
        save()
    }

    func playlist(_ id: UUID) -> CustomPlaylist? {
        playlists.first(where: { $0.id == id })
    }

    // MARK: - 下载

    func isDownloaded(_ song: Song) -> Bool {
        downloaded.contains(where: { $0.id == song.id }) || song.isLocal
    }

    func download(_ song: Song) {
        guard !isDownloaded(song), !downloading.contains(song.id) else { return }
        downloading.insert(song.id)
        Task {
            defer { downloading.remove(song.id) }
            do {
                let resolved = try await PlaybackResolver().resolve(song: song, quality: .high)
                guard let url = URL(string: resolved.stream.url) else { throw ProviderError.badURL }
                let (temp, _) = try await URLSession.shared.download(from: url)
                LocalLibrary.ensureDirectories()
                let ext = resolved.stream.ext.isEmpty ? (url.pathExtension.isEmpty ? "mp3" : url.pathExtension) : resolved.stream.ext
                let name = LocalLibrary.safeFileName("\(song.name) - \(song.artist)", ext: ext)
                let target = LocalLibrary.downloadsDirectory.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: target.path) {
                    try? FileManager.default.removeItem(at: target)
                }
                try FileManager.default.moveItem(at: temp, to: target)
                var local = LocalLibrary.makeSong(url: target)
                local.fee = 0
                downloaded.insert(local, at: 0)
                save()
            } catch {
                // 下载失败不打扰；界面上仍然显示“未下载”
            }
        }
    }

    func deleteDownload(_ song: Song) {
        if let path = song.localPath { try? FileManager.default.removeItem(atPath: path) }
        downloaded.removeAll(where: { $0.id == song.id })
        save()
    }


    // MARK: - 同步

    func mergeFromSync(liked incomingLiked: [Song], playlists incomingPlaylists: [CustomPlaylist]) {
        var likedKeys = Set(liked.map { $0.id })
        for song in incomingLiked where !likedKeys.contains(song.id) {
            liked.append(song)
            likedKeys.insert(song.id)
        }
        for incoming in incomingPlaylists {
            if let index = playlists.firstIndex(where: { $0.name == incoming.name }) {
                var keys = Set(playlists[index].songs.map { $0.id })
                for song in incoming.songs where !keys.contains(song.id) {
                    playlists[index].songs.append(song)
                    keys.insert(song.id)
                }
            } else {
                playlists.append(incoming)
            }
        }
        save()
    }

    // MARK: - 持久化

    private func load() {
        LocalLibrary.ensureDirectories()
        guard let data = try? Data(contentsOf: snapshotURL),
              let snapshot = try? JSONDecoder().decode(LibrarySnapshot.self, from: data) else { return }
        liked = snapshot.liked
        recent = snapshot.recent
        playlists = snapshot.playlists
        downloaded = snapshot.downloaded
    }

    private func save() {
        let snapshot = LibrarySnapshot(liked: liked, recent: recent, playlists: playlists, downloaded: downloaded)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: snapshotURL, options: .atomic)
    }
}
