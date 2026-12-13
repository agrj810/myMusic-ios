import Foundation

// MARK: - 歌曲

/// 一首歌。`id` 在 App 内唯一（形如 `netease:1901371647`），本地文件为 `local:<uuid>`。
///
/// 字段与上游 `data.Song` 对齐；原有字段保留，新增字段全部有默认值，并用自定义
/// `init(from:)` 兼容旧版本已落盘的歌曲，避免升级后资料库解码失败。
struct Song: Identifiable, Hashable, Codable, Sendable {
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

    // 上游字段：播放、质量、下载与聚合换源需要。
    var url: String = ""
    var ext: String = ""
    var bitrate: Int = 0
    var size: Int64 = 0
    var albumID: String = ""
    var link: String = ""
    /// 平台附加字段。汽水、MHub 等需要把响度、live、songmid 等带进队列。
    var extra: [String: String] = [:]
    var isVIP: Bool = false
    var isInvalid: Bool = false

    init(id: String, source: String = "netease", nativeID: String = "", name: String,
         artist: String = "", album: String = "", cover: String = "",
         durationMS: Int = 0, fee: Int = 0, localPath: String? = nil,
         url: String = "", ext: String = "", bitrate: Int = 0,
         size: Int64 = 0, albumID: String = "", link: String = "",
         extra: [String: String] = [:], isVIP: Bool = false, isInvalid: Bool = false) {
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
        self.url = url
        self.ext = ext
        self.bitrate = bitrate
        self.size = size
        self.albumID = albumID
        self.link = link
        self.extra = extra
        self.isVIP = isVIP
        self.isInvalid = isInvalid
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, nativeID, name, artist, album, cover, durationMS, fee, localPath
        case url, ext, bitrate, size, albumID, link, extra, isVIP, isInvalid
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "netease"
        nativeID = try c.decodeIfPresent(String.self, forKey: .nativeID) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        album = try c.decodeIfPresent(String.self, forKey: .album) ?? ""
        cover = try c.decodeIfPresent(String.self, forKey: .cover) ?? ""
        durationMS = try c.decodeIfPresent(Int.self, forKey: .durationMS) ?? 0
        fee = try c.decodeIfPresent(Int.self, forKey: .fee) ?? 0
        localPath = try c.decodeIfPresent(String.self, forKey: .localPath)
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        ext = try c.decodeIfPresent(String.self, forKey: .ext) ?? ""
        bitrate = try c.decodeIfPresent(Int.self, forKey: .bitrate) ?? 0
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        albumID = try c.decodeIfPresent(String.self, forKey: .albumID) ?? ""
        link = try c.decodeIfPresent(String.self, forKey: .link) ?? ""
        extra = try c.decodeIfPresent([String: String].self, forKey: .extra) ?? [:]
        isVIP = try c.decodeIfPresent(Bool.self, forKey: .isVIP) ?? false
        isInvalid = try c.decodeIfPresent(Bool.self, forKey: .isInvalid) ?? false
    }

    var isLocal: Bool { localPath != nil }
    var isLive: Bool { extra["live"] == "1" }
    var key: String { "\(source):\(nativeID)" }
    var title: String { name.isEmpty ? "未命名歌曲" : name }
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
        if isVIP { return .vip }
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

struct PlaylistItem: Identifiable, Hashable, Codable, Sendable {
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
    /// 平台原始链接与附加字段，详情/解析/绑定平台歌单时使用。
    var link: String = ""
    var extra: [String: String] = [:]

    init(id: String, source: String = "netease", name: String, cover: String = "",
         trackCount: Int = 0, playCount: Int = 0, creator: String = "",
         intro: String = "", updateFrequency: String = "",
         link: String = "", extra: [String: String] = [:]) {
        self.id = id
        self.source = source
        self.name = name
        self.cover = cover
        self.trackCount = trackCount
        self.playCount = playCount
        self.creator = creator
        self.intro = intro
        self.updateFrequency = updateFrequency
        self.link = link
        self.extra = extra
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, name, cover, trackCount, playCount, creator, intro, updateFrequency, link, extra
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "netease"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        cover = try c.decodeIfPresent(String.self, forKey: .cover) ?? ""
        trackCount = try c.decodeIfPresent(Int.self, forKey: .trackCount) ?? 0
        playCount = try c.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        creator = try c.decodeIfPresent(String.self, forKey: .creator) ?? ""
        intro = try c.decodeIfPresent(String.self, forKey: .intro) ?? ""
        updateFrequency = try c.decodeIfPresent(String.self, forKey: .updateFrequency) ?? ""
        link = try c.decodeIfPresent(String.self, forKey: .link) ?? ""
        extra = try c.decodeIfPresent([String: String].self, forKey: .extra) ?? [:]
    }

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
    var source: String = ""
    var group: String = ""
}

struct SongSection: Identifiable, Hashable {
    var id: String
    var title: String
    var subtitle: String
    var songs: [Song]
}

struct SearchResults {
    var songs: [Song] = []
    var aggregatedSongs: [AggregatedSong] = []
    var playlists: [PlaylistItem] = []
    var albums: [AlbumSummary] = []
    var artists: [PlaylistItem] = []
    var errors: [String] = []
    var searchedSources: [String] = []
    var failedSources: [String] = []
}

// MARK: - 音源

struct SourceDescriptor: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var available: Bool
    /// `native` / `subsonic` / `lx` / `local`。设置页按这个分组。
    var kind: String = "native"
}

enum SourceCatalog {
    /// 与 myMusic 1.1 的 `NativeProviders.all()` 顺序一致，加上 Subsonic 与洛雪。
    static let all: [SourceDescriptor] = [
        SourceDescriptor(id: "netease", name: "网易云音乐", available: true),
        SourceDescriptor(id: "qq", name: "QQ 音乐", available: true),
        SourceDescriptor(id: "kugou", name: "酷狗音乐", available: true),
        SourceDescriptor(id: "kuwo", name: "酷我音乐", available: true),
        SourceDescriptor(id: "migu", name: "咪咕音乐", available: true),
        SourceDescriptor(id: "soda", name: "汽水音乐", available: true),
        SourceDescriptor(id: "bodian", name: "波点音乐", available: true),
        SourceDescriptor(id: "apple", name: "Apple Music", available: true),
        SourceDescriptor(id: "joox", name: "JOOX", available: true),
        SourceDescriptor(id: "qianqian", name: "千千音乐", available: true),
        SourceDescriptor(id: "bilibili", name: "Bilibili", available: true),
        SourceDescriptor(id: "fivesing", name: "5sing", available: true),
        SourceDescriptor(id: "jamendo", name: "Jamendo", available: true),
        SourceDescriptor(id: "spotify", name: "Spotify", available: true),
        SourceDescriptor(id: "youtubemusic", name: "YouTube Music", available: true),
        SourceDescriptor(id: "mhub", name: "music.op.wiki", available: true),
        SourceDescriptor(id: "yunting", name: "云听", available: true),
        SourceDescriptor(id: "subsonic", name: "Subsonic", available: true, kind: "subsonic"),
        SourceDescriptor(id: "lx", name: "洛雪音源", available: true, kind: "lx"),
    ]

    private static let aliases: [String: String] = [
        "youtube": "youtubemusic",
        "tencent": "qq",
        "neteasecloud": "netease",
    ]

    static func canonical(_ id: String) -> String { aliases[id] ?? id }

    static func name(_ id: String) -> String {
        if id == "local" { return "本地音乐" }
        return all.first(where: { $0.id == canonical(id) })?.name ?? "网易云音乐"
    }

    static func descriptor(_ id: String) -> SourceDescriptor? {
        all.first(where: { $0.id == canonical(id) })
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
    case album(AlbumSummary)
    case artist(PlaylistItem)
    case settingsRoot
    case settingsSection(SettingsSection)
    case lxSources
}

enum SettingsSection: String, Hashable, CaseIterable {
    case appearance = "外观"
    case player = "播放页"
    case lyrics = "歌词"
    case playback = "播放与换源"
    case equalizer = "均衡器"
    case sources = "音乐源"
    case accounts = "平台账号"
    case karaoke = "K 歌与麦克风"
    case screens = "大屏与互控"
    case accessibility = "无障碍"
    case stats = "听歌统计"
    case storage = "存储"
    case sync = "音乐库同步"
    case cloud = "云端副本"
    case transfer = "歌单迁移"
    case contract = "工程验收"
    case privacy = "隐私与许可"
    case logs = "运行日志"
    case about = "关于与更新"
}
