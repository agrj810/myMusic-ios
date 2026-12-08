import Foundation

// MARK: - 歌曲

/// 一首歌。`id` 在 App 内唯一（形如 `netease:1901371647`），本地文件为 `local:<uuid>`。
struct Song: Identifiable, Hashable, Codable {
    var id: String
    var source: String
    /// 平台原始 id（网易云为数字 id），本地歌为空。
    var nativeID: String
    var name: String
    var artist: String
    var album: String
    var cover: String
    var durationMS: Int
    /// 网易云 `fee` 字段：0/8 免费，1 VIP，4 付费专辑。
    var fee: Int
    /// 本地文件绝对路径；平台歌为空。
    var localPath: String?

    init(id: String, source: String = "netease", nativeID: String = "", name: String,
         artist: String = "", album: String = "", cover: String = "",
         durationMS: Int = 0, fee: Int = 0, localPath: String? = nil) {
        self.id = id
        self.source = source
        self.nativeID = nativeID
        self.name = name
        self.artist = artist
        self.album = album
        self.cover = cover
        self.durationMS = durationMS
        self.fee = fee
        self.localPath = localPath
    }

    var isLocal: Bool { localPath != nil }
    var durationSeconds: Double { Double(durationMS) / 1000.0 }
    var durationText: String { durationMS.mmss }
    var subtitle: String {
        if album.isEmpty { return artist }
        if artist.isEmpty { return album }
        return "\(artist) · \(album)"
    }
    /// VIP / 付费 / 免费，用于列表右侧的小徽标。
    var access: SongAccess {
        if isLocal { return .free }
        switch fee {
        case 1, 4: return .vip
        default: return .free
        }
    }
}

enum SongAccess: String, Codable {
    case free, vip
    var label: String { self == .vip ? "VIP" : "" }
}

extension Int {
    /// 毫秒或秒都能用的 `mm:ss`。歌曲时长按毫秒传进来。
    var mmss: String {
        let total = Swift.max(0, self / 1000)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
    var secondsMMSS: String {
        let total = Swift.max(0, self)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

// MARK: - 歌单 / 榜单

struct PlaylistItem: Identifiable, Hashable, Codable {
    var id: String
    var source: String = "netease"
    var name: String
    var cover: String
    var trackCount: Int
    var playCount: Int
    var creator: String
    var intro: String
    /// 榜单独有的更新频率，普通歌单为空。
    var updateFrequency: String = ""

    var playCountText: String {
        guard playCount > 0 else { return "" }
        if playCount >= 100_000_000 { return String(format: "%.1f 亿", Double(playCount) / 100_000_000) }
        if playCount >= 10_000 { return String(format: "%.0f 万", Double(playCount) / 10_000) }
        return "\(playCount)"
    }
}

typealias Chart = PlaylistItem

struct PlaylistCategory: Identifiable, Hashable {
    var id: String { name }
    var name: String
}

struct SongSection: Identifiable, Hashable {
    var id: String
    var title: String
    var subtitle: String
    var songs: [Song]
}

struct SearchResults {
    var songs: [Song] = []
    var playlists: [PlaylistItem] = []
    var albums: [PlaylistItem] = []
    var artists: [PlaylistItem] = []
}

// MARK: - 音源

struct SourceDescriptor: Identifiable, Hashable {
    var id: String
    var name: String
    var available: Bool
}

enum SourceCatalog {
    /// 与 myMusic 的“音乐源”顺序一致；iOS 版当前只移植了网易云。
    static let all: [SourceDescriptor] = [
        SourceDescriptor(id: "netease", name: "网易云音乐", available: true),
        SourceDescriptor(id: "qq", name: "QQ 音乐", available: false),
        SourceDescriptor(id: "kugou", name: "酷狗音乐", available: false),
        SourceDescriptor(id: "kuwo", name: "酷我音乐", available: false),
        SourceDescriptor(id: "migu", name: "咪咕音乐", available: false),
        SourceDescriptor(id: "apple", name: "Apple Music", available: false),
        SourceDescriptor(id: "youtube", name: "YouTube Music", available: false),
    ]

    static func name(_ id: String) -> String {
        if id == "local" { return "本地音乐" }
        return all.first(where: { $0.id == id })?.name ?? "网易云音乐"
    }
}

// MARK: - 路由

enum Route: Hashable {
    case playlist(PlaylistItem)
    case chart(PlaylistItem)
    case liked
    case recent
    case downloads
    case localMusic
    case customPlaylist(UUID)
    case settingsRoot
    case settingsSection(SettingsSection)
}

enum SettingsSection: String, Hashable, CaseIterable {
    case appearance = "外观"
    case player = "播放页"
    case playback = "播放与换源"
    case sources = "音乐源"
    case storage = "存储"
    case about = "关于与更新"
}
