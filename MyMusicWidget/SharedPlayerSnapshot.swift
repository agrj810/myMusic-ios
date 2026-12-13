import Foundation

struct SharedPlayerSnapshot: Codable, Equatable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var coverURL: String = ""
    var lyric: String = ""
    var isPlaying: Bool = false
    var position: Double = 0
    var duration: Double = 0
    var updatedAt: Date = Date()
}

enum SharedPlayerStore {
    static let appGroup = "group.com.github.mytv.music.ios"
    private static let key = "myMusic.widget.snapshot"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroup) ?? .standard
    }

    static func save(_ snapshot: SharedPlayerSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
    }

    static func load() -> SharedPlayerSnapshot {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode(SharedPlayerSnapshot.self, from: data) else {
            return SharedPlayerSnapshot()
        }
        return value
    }
}

struct SharedSongSummary: Codable, Hashable, Identifiable {
    var id: String = ""
    var title: String = ""
    var artist: String = ""
    var cover: String = ""
}

struct SharedPlaylistSummary: Codable, Hashable, Identifiable {
    var id: String = ""
    var name: String = ""
    var cover: String = ""
    var count: Int = 0
    var source: String = ""
}

struct SharedLibrarySnapshot: Codable {
    var favoriteCount: Int = 0
    var playlistCount: Int = 0
    var downloadCount: Int = 0
    var recent: [SharedSongSummary] = []
    var charts: [SharedPlaylistSummary] = []
    var playlists: [SharedPlaylistSummary] = []
    var updatedAt: Date = Date()
}

enum SharedLibraryStore {
    static let appGroup = "group.com.github.mytv.music.ios"
    private static let key = "myMusic.widget.library"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroup) ?? .standard
    }

    static func save(_ snapshot: SharedLibrarySnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
    }

    static func load() -> SharedLibrarySnapshot {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode(SharedLibrarySnapshot.self, from: data) else {
            return SharedLibrarySnapshot()
        }
        return value
    }
}
