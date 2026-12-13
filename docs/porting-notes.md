# 移植笔记：myMusic（Android）→ myMusic-ios（iOS 16+）

这份文档记录两件事：Android 的每一块在 iOS 上对应什么，以及哪些地方是特意改掉的。给后续维护者看，也给“为什么这里和 Android 不一样”留个依据。

## 1. 技术栈对照

| Android（上游） | iOS（本仓库） | 说明 |
| --- | --- | --- |
| Jetpack Compose + Material 3 Expressive | SwiftUI 自定义组件 | 没有用 Material 库；圆角、Cookie 形、拱形、悬浮导航全部手写 Shape |
| Media3 / ExoPlayer | AVPlayer + AVAudioSession | 单曲播放、进度观察、后台播放、中断处理 |
| MediaSession + 通知栏 | MPRemoteCommandCenter + MPNowPlayingInfoCenter | 锁屏/控制中心/耳机按键 |
| Coil | `ImageStore` + `RemoteImage` | NSCache + URLCache，本地文件与 http 封面统一入口 |
| Retrofit / OkHttp | URLSession + JSONSerialization | 接口少，不引入第三方网络库 |
| Kotlin Coroutines / Flow | async/await + `@Published` | `@MainActor` 保证 UI 状态在主线程 |
| Navigation Compose | `NavigationStack` + `Route` enum | 四个 tab 共用一条 path；设置也走 push |
| Hilt / Koin | `AppModel` 持有 `AudioPlayer` / `LibraryStore` | 单例靠 `@StateObject` 注入，不引 DI 框架 |
| DataStore / Room | UserDefaults + Documents 下的 JSON | 设置、搜索历史、喜欢、最近、歌单、下载 |
| material-kolor 动态取色 | `M3Palette` 近似 | 种子色 → HSB 明度分层；不做完整 M3 scheme |
| Baseline Profile / decoder 模块 | 未移植 | iOS 不需要 AOT profile；音频解码交给 AVFoundation |
| `lib-runtime-lx`、`lib-separation` | 未移植 | 依赖 Android 侧的 LX  Music 与分离模型 |

## 2. 页面与文件对照

| Android 页面（`app/.../ui`） | iOS 文件 |
| --- | --- |
| `ChartScreen` / 榜单轮播 | `UI/Charts/ChartsView.swift` |
| `PlaylistScreen` / 推荐、分类 | `UI/Playlists/PlaylistsView.swift` |
| `SearchScreen` | `UI/Search/SearchView.swift` |
| `LibraryScreen` / 我的 | `UI/Library/LibraryView.swift` |
| `PlaylistDetailScreen` / `ChartDetailScreen` | `UI/Detail/DetailViews.swift`（`PlaylistDetailView`） |
| `PlayerScreen` | `UI/Player/PlayerView.swift` |
| `LyricsScreen` | `UI/Player/PlayerView.swift`（`LyricsFullView`） |
| `QueueScreen` | `UI/Player/PlayerView.swift`（`QueueSheet`） |
| `SettingsScreen` | `UI/Settings/SettingsView.swift` |
| `MainScreen` / 底部导航、迷你播放器 | `UI/Components/BottomChrome.swift` |
| `Theme.kt` / `Appearance.kt` | `Core/Theme/Theme.swift` |
| `data/native/NetEaseProvider.kt` | `Core/Net/NetEaseAPI.swift` |
| `player/PlayerController.kt` | `Core/Player/AudioPlayer.swift` |
| `data/local/*` | `Core/Library/LocalLibrary.swift`、`LibraryStore.swift` |
| `lyrics/*` | `Core/Lyrics/Lyrics.swift` |

## 3. 网易云接口

全部使用网页旧版的明文接口（无 `weapi` 加密），只带 `User-Agent` 与 `Referer`：

| 用途 | 接口 | 备注 |
| --- | --- | --- |
| 榜单列表 | `/api/toplist` | 返回 `list`，含 `coverImgUrl`、`updateFrequency` |
| 歌单详情 | `/api/playlist/detail?id=<id>` | 返回 `result.tracks`，字段可能是旧版 `artists/album/duration` |
| 推荐歌单 | `/api/personalized/playlist?limit=30&total=true` | 返回 `result` |
| 歌单分类 | `/api/playlist/catalogue` | 返回 `sub` |
| 分类歌单 | `/api/playlist/list?cat=<cat>&order=hot&offset=&limit=` | 返回 `playlists` |
| 搜索 | `/api/search/get/web?s=<kw>&type=<1/10/100/1000>&offset=&limit=` | `type` 对应单曲/专辑/歌手/歌单 |
| 歌词 | `/api/song/lyric?id=<id>&lv=-1&tv=-1&rv=-1` | `lrc.lyric` + `tlyric.lyric` |
| 播放地址 | `/api/song/enhance/player/url?ids=%5B<id>%5D&br=320000` | `data[0].url` 可能为 `null` / `code != 200` |

已知限制（2026-12 实测）：

- `/api/album/<id>` 返回 `code = -462`（安全验证），所以专辑详情不做，搜索结果里的专辑只展示、不跳转。
- `/api/artist/songs` 在无登录态下超时，歌手详情同理。
- `weapi` 路径在本机 Python 下返回 200 空 body；iOS 端没有继续尝试加密路径，避免维护签名逻辑。
- 播放地址对 `fee = 1/4` 的歌曲可能返回 `null`。`AudioPlayer` 会把 `MusicAPIError.unavailable` 展示为“该歌曲暂无版权或需要会员”，不换源、不绕过。

## 4. iOS 工程配置

`Info.plist` 里几个不能删的键：

- `UIBackgroundModes = [audio]`：AVPlayer 后台播放的前提。
- `NSAppTransportSecurity.NSAllowsArbitraryLoads = true`：播放地址和部分封面是 http。
- `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`：让「文件」App 能往 `Documents/Music` 拖歌。
- `UILaunchScreen = {}`：没有 launch screen 的 App 在旧设备上会被降分辨率。

工程用 XcodeGen 的 `project.yml` 作为可读配置，同时提交了生成后的 `MyMusic.xcodeproj`，不装 XcodeGen 也能直接打开。

## 5. 关键实现说明

### 播放器

- `AudioPlayer` 是 `@MainActor` 的单例，`AppModel` 注入 `resolver`（平台歌 → URL）与 `onSongChange`（最近播放 + 取色）。
- `AVPlayer.addPeriodicTimeObserver` 每 0.25s 更新 `position`，同时更新 `duration`、歌词当前行。
- 远程控制：play / pause / toggle / next / previous / changePlaybackPosition，全部转发到 `AudioPlayer`。
- 中断：`.began` 记录之前是否在播并暂停；`.ended` 且 `shouldResume` 时恢复。
- 耳机拔出：`routeChange` 的 `.oldDeviceUnavailable` 暂停。
- 锁屏封面：先查 `artworkCache`，没有则异步取图并二次刷新 `MPNowPlayingInfoCenter`。

### 歌词

- 支持 `[mm:ss.xx]`、一行多时间标签、`[offset:]`、译文按时间对齐；对不上时按行序兜底。
- `LyricDoc.index(at:)` 二分找“最后一个 time <= 当前时间”的行，播放页和全屏歌词共用。

### 主题

- `AppTheme(seed:isDark:vivid:)` 根据 HSB 生成 `M3Palette`；播放页固定 `isDark = true, vivid = true`。
- 封面取色：32×32 缩略图，过滤近黑/近白/低饱和像素，按“饱和度 × 亮度”排序取前 20% 平均，再抬饱和/压亮度，避免封面把 UI 拖黑。
- 颜色来源为“跟随封面”时，切歌后异步更新 `seedColor`；切到“品牌松绿”会重置为 `#006B5F`。

### 本地音乐

- 扫描 `Documents/Music` 与 `Documents/Downloads`，扩展名白名单：mp3/m4a/aac/flac/wav/aiff/aif/caf/mp4。
- ID3 标签用 `AVURLAsset.commonMetadata` 读 title/artist/album/artwork；封面转 JPEG 存到 Caches，列表用本地路径加载。
- 同名 `.lrc` 直接作为歌词源，优先于在线歌词。
- 下载走 `URLSession.download`，完成后把临时文件移到 `Documents/Downloads`，再重新读标签生成 `Song`；`LocalLibrary.makeSong` 生成的本地歌曲会写入 `extra["originID"]`，用于反查平台原曲。
- 1.6.0 的下载队列在 `LibraryStore`：`DownloadState` 记录排队/解析/下载/暂停/失败/取消/完成、进度与字节数；`NWPathMonitor` 只放行 Wi‑Fi/有线，蜂窝下新任务转 `.paused`，连回 Wi‑Fi 自动续传。最多 2 并发，解析阶段也计数；当前仍是前台 `URLSession`，没有后台会话与断点续传。
- 本地导入走 `.fileImporter` + 安全作用域复制到 `Documents/Music`，重名追加短 UUID；导入后整目录重扫。没有做增量索引或音频指纹。
- `LocalMatchStore` 把“本地歌曲 id → 平台 Song”存到 `Documents/local-matches.json`；`autoMatch` 用聚合搜索按歌名/歌手归一化打分，阈值 5，只接受可靠结果，不硬塞。匹配只改显示和同步引用，不改文件、不改标签。

## 6. 已知缺口与后续

1. **编译验证**：1.6.0 已在 GitHub Actions run 48193613899 通过 Xcode 16.4 完整 archive；CI 先下载 `ci/source-url.txt` 的源码包覆盖仓库 checkout。此前修过 `MTAudioProcessingTap` C 回调签名、`SettingsDetailView` 的 `playReporter` 作用域、`fileImporter` 的 `[URL]` 返回值。
2. **K 歌**：当前只做本地伴奏录制、take 管理与“演唱覆盖分”；音准评分需要伴奏分离与参考旋律，升降调、混响、TV 点歌未复刻。
3. **歌词**：LRC/YRC/KRC 逐字已落地；网易云 weapi 的逐字 yrc 仍受匿名接口限制，KRC 解密已验证可解出逐字文本。
4. **同步**：三后端读写、墓碑、三方时间戳、上传/合并/覆盖已落地；1 MB 只提示不拦截；歌单仍按名称匹配合并。
5. **音频过渡**：AVPlayer 仍是单 item，交叉淡化/智能过渡属平台差异，未用双 AVPlayer 重写。
6. **平台扩展**：酷我/QQ 播放上报、WebDAV 云端副本已做；网易云 eapi 上报、网易云盘/QQ 云盘上传、WidgetKit、Apple Watch、CarPlay entitlement 真机验证未做。
7. **1.6.0 下载/本地匹配**：下载队列已有进度/取消/重试/仅 Wi‑Fi；后台 URLSession、断点续传、批量导出未做。本地匹配是“标签搜索近似匹配”，不是音频指纹识曲；手动换匹配只有取消/重新匹配，没有候选列表选择。
