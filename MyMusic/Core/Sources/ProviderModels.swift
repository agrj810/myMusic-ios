import Foundation

// MARK: - 音源描述

/// 与上游 `ProviderInfo` 一一对应。能力字段不是装饰：界面据此隐藏入口，
/// 聚合层据此决定是否尝试该平台，避免“点进去才发现不支持”。
struct ProviderInfo: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var search = false
    var download = false
    var lyrics = false
    var parseSong = false
    var searchPlaylist = false
    var recommendedPlaylists = false
    var playlistSongs = false
    var parsePlaylist = false
    var searchAlbum = false
    var searchArtist = false
    var albumSongs = false
    var parseAlbum = false
    var userPlaylists = false
    var qrLogin = false
    var passwordLogin = false
    var playlistCategories = false
    var topLists = false
    var topListSongs = false
    var hotSongs = false
    var listeningModes = false
    var playlistWrite = false
    var playlistReorder = false
    var comments = false
    var loginRequired = true
    var unstable = ""
    var note = ""

    init(id: String, name: String, search: Bool = false, download: Bool = false,
         lyrics: Bool = false, parseSong: Bool = false, searchPlaylist: Bool = false,
         recommendedPlaylists: Bool = false, playlistSongs: Bool = false,
         parsePlaylist: Bool = false, searchAlbum: Bool = false,
         searchArtist: Bool = false, albumSongs: Bool = false,
         parseAlbum: Bool = false, userPlaylists: Bool = false, qrLogin: Bool = false,
         passwordLogin: Bool = false, playlistCategories: Bool = false,
         topLists: Bool = false, topListSongs: Bool = false, hotSongs: Bool = false,
         listeningModes: Bool = false, playlistWrite: Bool = false,
         playlistReorder: Bool = false, comments: Bool = false,
         loginRequired: Bool = true, unstable: String = "", note: String = "") {
        self.id = id
        self.name = name
        self.search = search
        self.download = download
        self.lyrics = lyrics
        self.parseSong = parseSong
        self.searchPlaylist = searchPlaylist
        self.recommendedPlaylists = recommendedPlaylists
        self.playlistSongs = playlistSongs
        self.parsePlaylist = parsePlaylist
        self.searchAlbum = searchAlbum
        self.searchArtist = searchArtist
        self.albumSongs = albumSongs
        self.parseAlbum = parseAlbum
        self.userPlaylists = userPlaylists
        self.qrLogin = qrLogin
        self.passwordLogin = passwordLogin
        self.playlistCategories = playlistCategories
        self.topLists = topLists
        self.topListSongs = topListSongs
        self.hotSongs = hotSongs
        self.listeningModes = listeningModes
        self.playlistWrite = playlistWrite
        self.playlistReorder = playlistReorder
        self.comments = comments
        self.loginRequired = loginRequired
        self.unstable = unstable
        self.note = note
    }
}

// MARK: - 音质与播放流

enum AudioQuality: String, Codable, CaseIterable, Sendable {
    case auto
    case preview
    case standard
    case high
    case lossless
    case hires
    case spatial

    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "自动"
        case .preview: return "试听"
        case .standard: return "标准"
        case .high: return "高音质"
        case .lossless: return "无损"
        case .hires: return "Hi-Res"
        case .spatial: return "空间音频"
        }
    }

    /// 数值越大档位越高；`auto` / `preview` 不参与高低比较。
    var rank: Int {
        switch self {
        case .preview: return 0
        case .standard: return 1
        case .high: return 2
        case .lossless: return 3
        case .hires: return 4
        case .spatial: return 5
        case .auto: return -1
        }
    }
}

struct AudioQualityOption: Identifiable, Hashable, Codable, Sendable {
    var quality: AudioQuality
    var label: String
    var detail: String = ""
    var id: String { quality.id }
}

struct PlayableStream: Hashable, Sendable {
    var url: String
    var ext: String = ""
    var bitrate: Int = 0
    var quality: AudioQuality = .auto
    var sampleRate: Int = 0
    var bitDepth: Int = 0
    var codec: String = ""
    /// 取流后才知道只是试听片段；聚合层据此继续换源。
    var preview: Bool = false
    var extra: [String: String] = [:]

    var isPlayable: Bool { !url.isEmpty }
}

// MARK: - 分页 / 账号 / 登录

struct SongSearchPage: Hashable, Sendable {
    var songs: [Song]
    var page: Int
    var hasMore: Bool
}

struct ProviderAccount: Hashable, Codable, Sendable {
    var nickname: String = ""
    var avatar: String = ""
    var detail: String = ""
    var isVIP: Bool = false
    /// 平台账号 ID；网易云个人歌单、收藏同步需要。
    var uid: String = ""
}

struct QRLoginSession: Hashable, Sendable {
    var sessionID: String
    var qrImage: String = ""
    var qrURL: String = ""
    var expiresAt: Date?
}

enum QRLoginState: String, Sendable {
    case waiting
    case scanned
    case confirmed
    case expired
    case failed
}

struct QRLoginResult: Sendable {
    var state: QRLoginState
    var cookie: String = ""
    var message: String = ""
}

// MARK: - 评论 / 专辑 / 歌手

struct SongComment: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var user: String
    var avatar: String
    var content: String
    var time: String
    var likedCount: Int
}

struct SongCommentPage: Hashable, Sendable {
    var comments: [SongComment]
    var page: Int
    var hasMore: Bool
    var total: Int = 0
}

struct AlbumSummary: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var source: String
    var cover: String = ""
    var artist: String = ""
    var artistID: String = ""
    var releaseDate: String = ""
    var company: String = ""
    var intro: String = ""
    var trackCount: Int = 0
}

struct AlbumDetail: Hashable, Sendable {
    var summary: AlbumSummary
    var songs: [Song]
}

struct ArtistProfile: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var source: String
    var avatar: String = ""
    var intro: String = ""
    var followers: Int = 0
    var songCount: Int = 0
    var albumCount: Int = 0
}

struct ArtistDetail: Hashable, Sendable {
    var profile: ArtistProfile
    var songs: [Song]
    var albums: [AlbumSummary]
}

struct ArtistAlbumPage: Hashable, Sendable {
    var albums: [AlbumSummary]
    var page: Int
    var hasMore: Bool
}

// MARK: - 听歌模式 / 榜单

struct ListeningMode: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var source: String
    var cover: String = ""
    var subtitle: String = ""
    var group: String = ""
    var extra: [String: String] = [:]

    private enum CodingKeys: String, CodingKey { case id, name, source, cover, subtitle, group, extra }

    init(id: String, name: String, source: String, cover: String = "", subtitle: String = "",
         group: String = "", extra: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.source = source
        self.cover = cover
        self.subtitle = subtitle
        self.group = group
        self.extra = extra
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        source = try c.decode(String.self, forKey: .source)
        cover = try c.decodeIfPresent(String.self, forKey: .cover) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        extra = try c.decodeIfPresent([String: String].self, forKey: .extra) ?? [:]
    }
}

struct TopList: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var source: String
    var cover: String = ""
    var updateFrequency: String = ""
    var trackCount: Int = 0
    var playCount: Int = 0
}

// MARK: - 链接解析 / 错误

enum CollectionKind: String, Sendable {
    case song, playlist, album
}

struct CollectionResult: Sendable {
    var kind: CollectionKind
    var song: Song?
    var playlist: PlaylistItem?
    var album: AlbumSummary?
    var songs: [Song] = []
}

enum ProviderError: LocalizedError, Sendable {
    case unsupported(String)
    case notLoggedIn
    case badURL
    case http(Int, String)
    case api(String)
    case empty
    case unavailable
    case loginRequired

    var errorDescription: String? {
        switch self {
        case .unsupported(let feature): return "该音源暂不支持\(feature)"
        case .notLoggedIn: return "请先登录该音源账号"
        case .badURL: return "链接无效"
        case .http(let code, let message):
            return message.isEmpty ? "网络错误（HTTP \(code)）" : "网络错误（HTTP \(code)）：\(message)"
        case .api(let message): return message
        case .empty: return "没有找到内容"
        case .unavailable: return "该歌曲暂无版权或需要会员"
        case .loginRequired: return "该音源需要登录后使用"
        }
    }
}

// MARK: - Cookie 小工具

enum CookieTool {
    static func value(_ cookie: String, _ name: String) -> String {
        for part in cookie.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            if trimmed[..<eq].trimmingCharacters(in: .whitespaces) == name {
                return String(trimmed[trimmed.index(after: eq)...])
            }
        }
        return ""
    }

    static func merge(_ cookies: [String]) -> String {
        var map: [String: String] = [:]
        var order: [String] = []
        for cookie in cookies {
            for part in cookie.split(separator: ";") {
                let trimmed = part.trimmingCharacters(in: .whitespaces)
                guard let eq = trimmed.firstIndex(of: "=") else { continue }
                let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
                let value = String(trimmed[trimmed.index(after: eq)...])
                if map[key] == nil { order.append(key) }
                map[key] = value
            }
        }
        return order.compactMap { key in
            guard let value = map[key], !value.isEmpty else { return nil }
            return "\(key)=\(value)"
        }.joined(separator: "; ")
    }
}
