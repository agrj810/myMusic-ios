# myMusic for iOS

把 [mytv-android/myMusic](https://github.com/mytv-android/myMusic) 的界面与交互移植到 **iOS 16+** 的原生 SwiftUI 客户端。不是 WebView、不是 Flutter，播放、封面、歌词、本地文件都走 iOS 原生能力。

- 上游：`mytv-android/myMusic`（Android，Jetpack Compose / Material 3 Expressive，AGPL-3.0）
- 本仓库：`myMusic-ios`（iOS 16.0+，SwiftUI + AVFoundation）
- 参考：`Wow-CaiCai/Coda` / `agrj810/Coda` 的 iOS 工程组织、音源 Provider 与 CarPlay 模板
- 上游 fork：`agrj810/myMusic`

## 当前构建

GitHub Actions 在 `macos-15-intel` 上使用 Xcode 16.4 / iPhoneOS 18.5 SDK 编译，产物是**未签名 IPA**：

- Release：[`ios-v1.4.0`](https://github.com/agrj810/myMusic-ios/releases/tag/ios-v1.4.0)（构建完成后由 Actions 发布）
- IPA：`myMusic-fullport.ipa`
- 本地副本：`dist/myMusic-ios-1.4.0-unsigned.ipa`

```text
bundle id : com.github.mytv.music.ios
version   : 1.4.0 (5)
minimum   : iOS 16.0
arch      : arm64
signing   : unsigned
```

> 未签名 IPA 不能直接双击安装。TrollStore 可直接装；AltStore / Sideloadly 需要自备 Apple ID；Xcode 打开工程选自己的 Team 也可真机运行。

## 这一版覆盖的功能

### 音源与聚合

- 18 个上游音源入口已注册到“音乐源”设置页，可单独启停。
- 已落地的 18 个：网易云、MHub（music.op.wiki）、QQ / Apple Music / Bilibili / YouTube Music（通过 MHub 平台包装）、酷我、酷狗、咪咕、Subsonic、5sing、云听、Jamendo、千千、JOOX、Spotify（需 access token，仅试听）、汽水音乐（匿名搜索/试听）、洛雪解析源（Coda 同款端点换源，不内置 QuickJS）。
- 音乐源设置：启停、拖动排序、单源上下移；关闭的源不参与聚合搜索与自动换源，排序决定换源优先级。
- 网易云：搜索分页、歌单/专辑/歌手搜索、榜单、歌单详情、推荐歌单、分类、链接解析、取流、音质、LRC 歌词、扫码登录、账号资料、歌曲评论。
- 酷我：搜索、320k 取流、歌词、歌单/专辑/歌手搜索、专辑曲目与详情、链接解析。
- 咪咕：搜索、HQ 320k 取流、歌词、专辑/歌手搜索、专辑曲目与详情。
- 酷狗：搜索、KRC 歌词解码、歌单/专辑/歌手搜索；受版权限制时返回空 `url`，交给自动换源。
- Subsonic / Navidrome / Airsonic：`search3`、`stream`、`getLyrics`、`getAlbum`、`getPlaylist`、`getCoverArt`。
- 聚合搜索：单曲 / 歌单 / 专辑 / 歌手四类都搜全部启用源；同曲合并并标出「完整 / 试听 / VIP / 无音源」，展开可看失败源。支持粘贴网易云、QQ、酷狗、酷我、B 站、Spotify、Apple Music、YouTube Music 链接直接打开。
- 自动换源：按设置里的音源顺序依次尝试，记忆本曲成功来源；网易云无版权时可切到 tencent / 酷我等源。
- 队列持久化：退出后恢复上次队列、进度与播放模式；播放缓存落盘，30 秒试听不会污染缓存，超过 512 MB 按 LRU 清理。
- 播放音质选择：自动 / 标准 / 高 / 无损，按源实际能力请求。

### 界面与资料库

- 四个主入口：榜单、歌单、搜索、我的；播放页、全屏歌词、队列、详情页。
- 歌单 / 专辑 / 歌手详情；专辑优先 `albumDetail`，歌手优先 `artistSongs`。
- 歌单多选：全选、批量下载、批量加入自建歌单。
- 海报墙：三列封面网格，点封面从该首开始播。
- 歌曲评论页（网易云）。
- 网易云扫码登录（二维码状态轮询 801/802/803/800）、手动 Cookie、Subsonic 服务器配置。
- 喜欢、最近播放、自建歌单、下载（下载走同一个自动换源解析器）。
- 本地音乐扫描、ID3 标签/内嵌封面、同名 `.lrc`。
- 睡眠定时：关闭 / 15 / 30 / 45 / 60 / 90 分钟。
- WebDAV 音乐库同步：`mymusic.library` v3 兼容 JSON，上传 / 合并 / 云端覆盖本机。
- 歌词动效开关：当前行渐变、发光、缩放。

### iOS 系统能力

- AVPlayer 后台播放、锁屏信息、远程控制、中断与耳机拔出处理。
- 文件 App 共享 Documents；本地导入。
- iPhone / iPad 自适应。
- CarPlay 模板层：榜单 / 歌单 / 我的 + Now Playing，与手机端共用 `AppModel` / `AudioPlayer`。

**CarPlay 限制：** `com.apple.developer.carplay-audio` 是 Apple 按 App ID 单独审批的受限 entitlement。未签名 IPA 或没有该权限的签名构建，车机不会显示本 App；代码编译通过 ≠ CarPlay 真机可用。配置见 [`docs/carplay.md`](docs/carplay.md)。

## 与上游的差距

这不是 100% 功能对齐的完成版。上游 479 个 Kotlin 文件、约 23.7 万行，当前 iOS 版已覆盖主界面、播放/歌词/资料库、10 个可用音源、自动换源、登录、评论、多选、海报墙、睡眠定时和 WebDAV 同步；仍未完成：

- 1 个音源仍是占位：洛雪自定义源（需要 JavaScriptCore + LX 脚本运行时）。
- QQ / Apple Music / Bilibili / YouTube Music 目前是 MHub 包装，不是各自原生协议。
- 5sing、云听、Jamendo、千千、JOOX 已接入真实搜索/详情/取流；JOOX 播放地址来自登录态 openjoox2，部分版权曲会返回空。
- 酷狗取流受版权限制，依赖换源；网易云专辑曲目接口仍返回 `-462`。
- 账号侧只完成网易云扫码登录与 Subsonic 配置；QQ/酷狗/汽水扫码、平台收藏写入、云盘上传未接入。
- 未完成：K 歌、均衡器、逐字歌词/罗马音/多套歌词动画模板、歌词分享卡片、词幕/SuperLyric、桌面小组件、Apple Watch、TV/折叠屏布局。
- CarPlay 仅模板层，未做带 entitlement 的真机/车机验证。

逐项清单见 [`docs/full-port-parity.md`](docs/full-port-parity.md)，没有勾选的项就是未完成，不用“核心版”冒充“全量”。

## 构建

要求：macOS + Xcode 15（或更新），iOS 16.0+ 的 iPhone / iPad。

1. 推荐先按 `project.yml` 生成工程（会包含 CarPlay 文件与 entitlement 配置）：

```bash
brew install xcodegen
xcodegen generate
open MyMusic.xcodeproj
```

2. 选中 `myMusic` target → Signing & Capabilities，选择自己的 Team；如需上架，把 Bundle Identifier `com.github.mytv.music.ios` 改成自己的。
3. 没有 CarPlay 授权时，先删除 `CODE_SIGN_ENTITLEMENTS` 或删掉 `MyMusic.entitlements` 里的 `com.apple.developer.carplay-audio`，否则真机签名会报 entitlement 不在描述文件里。详见 `docs/carplay.md`。
4. 选择模拟器或真机，Run。

不要改 `Info.plist` 里的 `NSAllowsArbitraryLoads`：网易云返回的播放地址与部分封面是 `http://`，去掉会直接播不了。`UIBackgroundModes = audio` 也不要删，否则退到后台就停。

工程没有 Swift Package / CocoaPods 依赖。CI 使用 `.github/workflows/selfhost-fullport-v4.yml`：下载源码包、提交源码、无签名 archive、打包 IPA、发布 Release。

## 目录

```
MyMusic/
├── App/                 MyMusicApp、RootView、AppModel（全局状态与导航）
├── CarPlay/             CarPlay scene delegate、三页签模板、车机点播
├── Core/
│   ├── Models/          Song / PlaylistItem / Route / SettingsSection
│   ├── Net/             NetEaseAPI、ProviderHTTP、ImageStore
│   ├── Sources/         18 源注册表与 Provider 实现
│   ├── Aggregation/     聚合搜索、播放换源
│   ├── Player/          AudioPlayer（AVPlayer + 锁屏 + 后台 + 睡眠定时）
│   ├── Lyrics/          LRC 解析与二分索引
│   ├── Library/         LibraryStore、本地扫描、WebDAV 同步
│   └── Theme/           品牌色、M3Palette、封面取色
├── UI/
│   ├── Components/      页头、歌曲行、歌单卡、迷你播放器、底部导航
│   ├── Charts/          榜单
│   ├── Playlists/       歌单
│   ├── Search/          搜索
│   ├── Library/         我的
│   ├── Detail/          歌单/榜单/专辑/歌手详情、评论、海报墙
│   ├── Player/          播放页、全屏歌词、队列
│   └── Settings/        设置、音乐源登录、WebDAV 同步
└── Resources/           Info.plist、MyMusic.entitlements、Assets.xcassets
```

更细的接口清单和已知坑见 [`docs/porting-notes.md`](docs/porting-notes.md)。

## 数据与版权

- 优先调用各平台网页/公开接口；需要登录的功能由用户自己扫码或填 Cookie，不做签名破解，不绕过 VIP / 付费限制。
- 接口不返回播放地址（VIP、下架、无版权）时，按“自动换源”设置尝试其它源；全部失败才提示无源。
- 本项目不附带任何音乐文件。用户自己放进 `Documents/Music` 的本地文件由用户自行负责版权。
- 本项目沿用上游 **AGPL-3.0**，见 `LICENSE`。二次分发（包括上架 App Store）请遵守 AGPL 的源码开放要求。

## 与 Coda 的关系

参考了 Coda 的工程组织与系统集成思路：`AVFoundation` 播放、`MediaPlayer` 锁屏/远程控制、ATS 例外、`CPTemplateApplicationSceneDelegate` + `CPTabBarTemplate` / `CPListTemplate` / `CPNowPlayingTemplate` 的 CarPlay 结构。未复制 Coda 的 UI 或资源；各 Provider 按本项目模型重写。

## 后续

1. 按 `docs/full-port-parity.md` 补齐剩余 8 个音源和原生 QQ/酷狗协议。
2. 账号收藏写入、平台歌单、云盘、逐字歌词、K 歌、均衡器。
3. 拿到 CarPlay Audio entitlement 后做真机车机验证。

## 致谢

- [mytv-android/myMusic](https://github.com/mytv-android/myMusic)
- [Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda)
- [sodahub-org/sodam](https://github.com/sodahub-org/sodam)
