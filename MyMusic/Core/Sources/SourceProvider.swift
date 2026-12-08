import Foundation

/// 上游 `NativeProvider` 的 Swift 对应。所有平台共用这一组能力；
/// 未实现的方法由协议扩展抛 `unsupported`，界面据此隐藏入口。
protocol MusicSourceProvider: AnyObject {
    var info: ProviderInfo { get }

    // 搜索 / 解析 / 取流
    func searchSongs(cookie: String, keyword: String, page: Int, limit: Int) async throws -> SongSearchPage
    func parseSong(cookie: String, link: String) async throws -> Song
    func stream(cookie: String, song: Song, quality: AudioQuality) async throws -> PlayableStream
    func invalidateStreams()
    func availableQualities(cookie: String) async throws -> [AudioQualityOption]

    // 歌词 / 评论 / 相似
    func lyrics(cookie: String, song: Song) async throws -> LyricDoc
    func comments(cookie: String, song: Song, page: Int, limit: Int) async throws -> SongCommentPage
    func similarSongs(cookie: String, song: Song, limit: Int) async throws -> [Song]

    // 歌单 / 榜单 / 听歌模式
    func searchPlaylists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem]
    func playlistSongs(cookie: String, id: String) async throws -> [Song]
    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult
    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem]
    func categories(cookie: String) async throws -> [PlaylistCategory]
    func categoryPlaylists(cookie: String, id: String, page: Int, limit: Int) async throws -> [PlaylistItem]
    func userPlaylists(cookie: String, page: Int, limit: Int) async throws -> [PlaylistItem]
    func topLists(cookie: String) async throws -> [TopList]
    func topListSongs(cookie: String, id: String) async throws -> [Song]
    func hotSongs(cookie: String, limit: Int) async throws -> [Song]
    func listeningModes(cookie: String) async throws -> [ListeningMode]
    func listeningModeSongs(cookie: String, mode: ListeningMode) async throws -> [Song]

    // 专辑 / 歌手
    func searchAlbums(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [AlbumSummary]
    func searchArtists(cookie: String, keyword: String, page: Int, limit: Int) async throws -> [PlaylistItem]
    func artistSongs(cookie: String, id: String) async throws -> [Song]
    func albumSongs(cookie: String, id: String) async throws -> [Song]
    func parseAlbum(cookie: String, link: String) async throws -> CollectionResult
    func artistDetail(cookie: String, id: String) async throws -> ArtistDetail
    func artistAlbums(cookie: String, id: String, page: Int, limit: Int) async throws -> ArtistAlbumPage
    func albumDetail(cookie: String, id: String) async throws -> AlbumDetail

    // 账号 / 登录
    func createLogin(type: String) async throws -> QRLoginSession
    func checkLogin(sessionID: String) async throws -> QRLoginResult
    func cancelLogin(sessionID: String)
    func logout() async
    func passwordLogin(username: String, password: String) async throws -> String
    func accountInfo(cookie: String) async throws -> ProviderAccount

    // 收藏 / 平台歌单写入
    func collectTrack(cookie: String, song: Song) async throws -> String?
    func uncollectTrack(cookie: String, song: Song) async throws -> String?
    func playlistWritable(cookie: String, id: String) async throws -> Bool?
    func addSong(cookie: String, playlistID: String, song: Song) async throws
    func removeSong(cookie: String, playlistID: String, song: Song) async throws
    func reorderPlaylist(cookie: String, playlistID: String, songIDs: [String]) async throws
}

extension MusicSourceProvider {
    func searchSongs(cookie: String, keyword: String, page: Int = 1, limit: Int = 20) async throws -> SongSearchPage {
        throw ProviderError.unsupported("搜索")
    }
    func parseSong(cookie: String, link: String) async throws -> Song {
        throw ProviderError.unsupported("链接解析")
    }
    func stream(cookie: String, song: Song, quality: AudioQuality = .auto) async throws -> PlayableStream {
        throw ProviderError.unsupported("播放")
    }
    func invalidateStreams() {}
    func availableQualities(cookie: String) async throws -> [AudioQualityOption] { [] }

    func lyrics(cookie: String, song: Song) async throws -> LyricDoc {
        throw ProviderError.unsupported("歌词")
    }
    func comments(cookie: String, song: Song, page: Int, limit: Int) async throws -> SongCommentPage {
        throw ProviderError.unsupported("评论")
    }
    func similarSongs(cookie: String, song: Song, limit: Int) async throws -> [Song] { [] }

    func searchPlaylists(cookie: String, keyword: String, page: Int = 1, limit: Int = 20) async throws -> [PlaylistItem] {
        throw ProviderError.unsupported("歌单搜索")
    }
    func playlistSongs(cookie: String, id: String) async throws -> [Song] {
        throw ProviderError.unsupported("歌单歌曲")
    }
    func parsePlaylist(cookie: String, link: String) async throws -> CollectionResult {
        throw ProviderError.unsupported("歌单链接解析")
    }
    func recommendedPlaylists(cookie: String) async throws -> [PlaylistItem] {
        throw ProviderError.unsupported("推荐歌单")
    }
    func categories(cookie: String) async throws -> [PlaylistCategory] {
        throw ProviderError.unsupported("歌单分类")
    }
    func categoryPlaylists(cookie: String, id: String, page: Int = 1, limit: Int = 20) async throws -> [PlaylistItem] {
        throw ProviderError.unsupported("分类歌单")
    }
    func userPlaylists(cookie: String, page: Int = 1, limit: Int = 50) async throws -> [PlaylistItem] {
        throw ProviderError.unsupported("个人歌单")
    }
    func topLists(cookie: String) async throws -> [TopList] {
        throw ProviderError.unsupported("排行榜")
    }
    func topListSongs(cookie: String, id: String) async throws -> [Song] {
        throw ProviderError.unsupported("榜单歌曲")
    }
    func hotSongs(cookie: String, limit: Int = 50) async throws -> [Song] {
        throw ProviderError.unsupported("热门单曲")
    }
    func listeningModes(cookie: String) async throws -> [ListeningMode] {
        throw ProviderError.unsupported("听歌模式")
    }
    func listeningModeSongs(cookie: String, mode: ListeningMode) async throws -> [Song] {
        throw ProviderError.unsupported("听歌模式")
    }

    func searchAlbums(cookie: String, keyword: String, page: Int = 1, limit: Int = 20) async throws -> [AlbumSummary] {
        throw ProviderError.unsupported("专辑搜索")
    }
    func searchArtists(cookie: String, keyword: String, page: Int = 1, limit: Int = 20) async throws -> [PlaylistItem] {
        throw ProviderError.unsupported("歌手搜索")
    }
    func artistSongs(cookie: String, id: String) async throws -> [Song] {
        throw ProviderError.unsupported("歌手歌曲")
    }
    func albumSongs(cookie: String, id: String) async throws -> [Song] {
        throw ProviderError.unsupported("专辑歌曲")
    }
    func parseAlbum(cookie: String, link: String) async throws -> CollectionResult {
        throw ProviderError.unsupported("专辑链接解析")
    }
    func artistDetail(cookie: String, id: String) async throws -> ArtistDetail {
        throw ProviderError.unsupported("歌手资料")
    }
    func artistAlbums(cookie: String, id: String, page: Int = 1, limit: Int = 20) async throws -> ArtistAlbumPage {
        throw ProviderError.unsupported("歌手专辑")
    }
    func albumDetail(cookie: String, id: String) async throws -> AlbumDetail {
        throw ProviderError.unsupported("专辑详情")
    }

    func createLogin(type: String) async throws -> QRLoginSession {
        throw ProviderError.unsupported("扫码登录")
    }
    func checkLogin(sessionID: String) async throws -> QRLoginResult {
        throw ProviderError.unsupported("扫码登录")
    }
    func cancelLogin(sessionID: String) {}
    func logout() async {}
    func passwordLogin(username: String, password: String) async throws -> String {
        throw ProviderError.unsupported("账号密码登录")
    }
    func accountInfo(cookie: String) async throws -> ProviderAccount {
        throw ProviderError.unsupported("账号资料")
    }

    func collectTrack(cookie: String, song: Song) async throws -> String? {
        throw ProviderError.unsupported("收藏")
    }
    func uncollectTrack(cookie: String, song: Song) async throws -> String? {
        throw ProviderError.unsupported("取消收藏")
    }
    func playlistWritable(cookie: String, id: String) async throws -> Bool? { nil }
    func addSong(cookie: String, playlistID: String, song: Song) async throws {
        throw ProviderError.unsupported("歌单写入")
    }
    func removeSong(cookie: String, playlistID: String, song: Song) async throws {
        throw ProviderError.unsupported("歌单写入")
    }
    func reorderPlaylist(cookie: String, playlistID: String, songIDs: [String]) async throws {
        throw ProviderError.unsupported("歌单排序")
    }
}

/// 还没有移植的平台先用它占位：它能回答“支持什么、为什么不可用”，
/// 但不能假装能搜索或播放。
final class UnavailableProvider: MusicSourceProvider {
    let info: ProviderInfo
    let reason: String

    init(info: ProviderInfo, reason: String) {
        self.info = info
        self.reason = reason
    }
}
