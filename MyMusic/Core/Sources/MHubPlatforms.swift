import Foundation

/// 把 music.op.wiki 已经支持的平台包装成独立音源。
///
/// 上游每个平台都有自己的 Provider；iOS 侧先复用 MHub 的真实搜索与取流能力，
/// 让 QQ 音乐、Apple Music、Bilibili、YouTube Music 可以独立启停、独立出现在
/// 聚合结果里。等原生协议逐项移植后，再用同名 Provider 替换实现即可。
final class MHubPlatformProvider: MusicSourceProvider {
    let info: ProviderInfo
    let platform: String
    private let hub: MHubProvider
    private let sourceID: String

    init(sourceID: String, name: String, platform: String, hub: MHubProvider,
         capabilities: ProviderInfo? = nil) {
        self.sourceID = sourceID
        self.platform = platform
        self.hub = hub
        if var value = capabilities {
            value.id = sourceID
            value.name = name
            info = value
        } else {
            info = ProviderInfo(
                id: sourceID,
                name: name,
                search: true,
                download: true,
                lyrics: true,
                parseSong: true,
                hotSongs: true,
                loginRequired: false,
                note: "通过 music.op.wiki 接入 \(name)"
            )
        }
    }

    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage {
        guard page == 1, !keyword.isEmpty else { return SongSearchPage(songs: [], page: page, hasMore: false) }
        let songs = try await hub.searchPlatformSongs(platform: platform, keyword: keyword, limit: limit)
        return SongSearchPage(songs: songs.map(remap), page: 1, hasMore: songs.count >= limit)
    }

    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream {
        var value = song
        value.extra["platform"] = platform
        return try await hub.stream(cookie: cookie, song: value, quality: quality)
    }

    func invalidateStreams() { hub.invalidateStreams() }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        var value = song
        value.extra["platform"] = platform
        return try await hub.lyrics(cookie: cookie, song: value)
    }

    func hotSongs(cookie: String, limit: Int) async throws -> [Song] {
        let songs = try await hub.hotSongs(platform: platform, limit: limit)
        return songs.map(remap)
    }

    func parseSong(cookie: String, link: String) async throws -> Song {
        let value = try await hub.parseSong(cookie: cookie, link: link)
        return remap(value)
    }

    private func remap(_ song: Song) -> Song {
        var value = song
        value.source = sourceID
        value.id = "\(sourceID):\(song.nativeID)"
        value.extra["platform"] = platform
        return value
    }
}

enum MHubPlatforms {
    /// 上游 `NativeProviders.all()` 里能由 MHub 真实支撑的平台。
    static func providers(hub: MHubProvider) -> [MusicSourceProvider] {
        [
            MHubPlatformProvider(
                sourceID: "qq", name: "QQ 音乐", platform: "tencent", hub: hub,
                capabilities: ProviderInfo(
                    id: "qq", name: "QQ 音乐", search: true, download: true, lyrics: true,
                    parseSong: true, hotSongs: true, loginRequired: false,
                    note: "music.op.wiki 的 tencent 平台；原生 QQ 协议仍在移植"
                )
            ),
            MHubPlatformProvider(
                sourceID: "apple", name: "Apple Music", platform: "applemusic", hub: hub,
                capabilities: ProviderInfo(
                    id: "apple", name: "Apple Music", search: true, download: true, lyrics: true,
                    parseSong: true, hotSongs: true, loginRequired: false,
                    note: "music.op.wiki 的 applemusic 平台；MusicKit 登录与整曲播放后续接入"
                )
            ),
            MHubPlatformProvider(
                sourceID: "bilibili", name: "Bilibili", platform: "bilibili", hub: hub,
                capabilities: ProviderInfo(
                    id: "bilibili", name: "Bilibili", search: true, download: true, lyrics: true,
                    parseSong: true, hotSongs: true, loginRequired: false,
                    note: "music.op.wiki 的 bilibili 平台"
                )
            ),
            MHubPlatformProvider(
                sourceID: "youtubemusic", name: "YouTube Music", platform: "youtubemusic", hub: hub,
                capabilities: ProviderInfo(
                    id: "youtubemusic", name: "YouTube Music", search: true, download: true, lyrics: true,
                    parseSong: true, hotSongs: true, loginRequired: false,
                    note: "music.op.wiki 的 youtubemusic 平台"
                )
            ),
        ]
    }
}
