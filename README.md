# myMusic for iOS

把 [mytv-android/myMusic](https://github.com/mytv-android/myMusic) 的界面与交互移植到 **iOS 16+** 的原生 SwiftUI 客户端。不是 WebView、不是 Flutter，播放、封面、歌词、本地文件都走 iOS 原生能力。

- 上游：`mytv-android/myMusic`（Android，Jetpack Compose / Material 3 Expressive，AGPL-3.0）
- 本仓库：`myMusic-ios`（iOS 16.0+，SwiftUI + AVFoundation）
- 参考：`Wow-CaiCai/Coda` / `agrj810/Coda` 的 iOS 工程组织、音源 Provider 与 CarPlay 模板
- 上游 fork：`agrj810/myMusic`

## 当前构建

GitHub Actions 在 `macos-15-intel` 上使用 Xcode 16.4 / iPhoneOS 18.5 SDK 编译，产物是**未签名 IPA**：

- Release：[`ios-v1.7.4`](https://github.com/agrj810/myMusic-ios/releases/tag/ios-v1.7.4)
- IPA：`myMusic-fullport.ipa`
- 本地副本：`dist/myMusic-ios-1.7.4-unsigned-run40.ipa`
- 构建状态：GitHub Actions [Build Full Port IPA](https://github.com/agrj810/myMusic-ios/actions/workflows/build-fullport.yml) run 40 成功（2026-12-10，12m49s）
- SHA-256：`28dbf98aad4245490fb67bb2492dc61a5bce6ca7d72cb77ef70d11fb1e7bc353`

```text
bundle id : com.github.mytv.music.ios
version   : 1.7.4 (17)
widget    : 1.7.4 (12)
minimum   : iOS 16.0
arch      : arm64
signing   : unsigned
```

> 1.7.4 是封面/咪咕榜单修复版：咪咕榜单 songData 字段归一化，榜单不再空列表；海报墙只加载当前页封面；封面请求限制 6 并发，同域名连续失败 3 次后冷却 30 秒并折叠日志；封面失败日志补充 URL 路径、URLError 码、MIME 和响应体片段；汽水歌单详情原生为空时回落匿名详情；汽水推荐失败 5 分钟内不再重复请求；榜单详情记录真实错误。包含 1.7.3 的封面限流/汽水详情兜底，以及 1.7.2 的推荐/听歌模式/Subsonic 修复。CI 会先下载 `ci/source-url.txt` 指向的源码包覆盖 checkout，再用 Xcode 16.4 完整 archive；Release 产物即上方 IPA。

> 未签名 IPA 不能直接双击安装。TrollStore 可直接装；AltStore / Sideloadly 需要自备 Apple ID；Xcode 打开工程选自己的 Team 也可真机运行。

## 这一版覆盖的功能

### 音源与聚合

- 18 个上游音源入口已注册到“音乐源”设置页，可单独启停。
- 已落地的 18 个：网易云、MHub（music.op.wiki）、QQ、酷狗、波点、汽水、Bilibili、YouTube Music、酷我、咪咕、Subsonic、5sing、云听、Jamendo、千千、JOOX、Spotify（需 access token，仅试听）、洛雪解析源（Coda 同款端点换源，不内置 QuickJS）。
- 原生协议：QQ / 酷狗 / 波点 / 汽水 / Bilibili / YouTube Music；其中 QQ、酷狗已接入专辑、歌手、榜单、推荐/搜索歌单和个人歌单增删。
- 音乐源设置：启停、拖动排序、单源上下移；关闭的源不参与聚合搜索与自动换源，排序决定换源优先级。
- 网易云：搜索分页、歌单/专辑/歌手搜索、榜单、歌单详情、推荐歌单、分类、链接解析、取流、音质、LRC 歌词、扫码登录、账号资料、歌曲评论。
- QQ 音乐：原生搜索、取流、歌词、收藏、个人歌单、专辑/歌手/榜单、推荐歌单与歌单增删；扫码登录后可取会员曲目。
- 酷狗：原生搜索、取流、KRC 歌词、专辑/歌手/榜单、推荐/搜索歌单与个人歌单增删；登录后可取会员音质。
- 酷我：搜索、320k 取流、歌词、歌单/专辑/歌手搜索、专辑曲目与详情、链接解析。
- 咪咕：搜索、HQ 320k 取流、歌词、专辑/歌手搜索、专辑曲目与详情。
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
- 下载队列：排队 / 解析 / 下载 / 暂停 / 失败 / 取消 / 完成状态，最多 2 并发，进度与字节数实时更新；支持取消、重试、清除失败记录、仅 Wi‑Fi（蜂窝下暂停，连 Wi‑Fi 自动续传）。下载仍走同一个自动换源解析器，文件落在 `Documents/Downloads`。
- 喜欢、最近播放、自建歌单；平台歌单/榜单详情可一键“保存到自建歌单”。
- 本地音乐扫描、`Files` 文件导入、ID3 标签/内嵌封面、同名 `.lrc`；导入后自动重扫。
- 本地平台匹配：按歌名 + 歌手在已启用音源里聚合搜索并打分，命中后显示匹配平台/歌名/歌手/专辑；支持单首、全部、取消匹配。只改显示与同步引用，不改本地文件。
- 队列编辑：队列行右键支持下一首播放、上移一位、下移一位、从队列移除。
- 睡眠定时：关闭 / 15 / 30 / 45 / 60 / 90 分钟。
- 音乐库同步：WebDAV / GitHub Gist / Gitee 三后端共用 `mymusic.library` v3 JSON，上传 / 合并 / 云端覆盖本机；带喜欢/歌单墓碑与三方时间戳合并，旧数据兼容；设置页可选后端并填 Token。
- 歌单迁移：导出/导入 JSON（喜欢 + 自建歌单）与 M3U/M3U8，导入支持同名合并、喜欢并集；走系统文件选择器。
- 云端副本：把本机已下载/导入的音频通过 WebDAV `PUT` 到 `myMusic/`，逐首或全部上传；网易云盘/QQ 云盘未接入时会明确提示。
- 播放上报：按实际播放秒数统计，酷我走 `log.kuwo.cn` 埋点、QQ 在拿到数字 `song_id` 时发信标；网易云 eapi 未接，不伪装全平台。
- 歌词：增强 LRC、YRC、KRC 逐字解码，翻译/罗马音/繁体/时间偏移；11 套全屏歌词动画与歌词分享卡片（9:16 / 1:1、存相册/系统分享/复制）。
- 均衡器：五段 60/230/910/3.6k/14k Hz，预设与自定义，MTAudioProcessingTap 挂到 AVPlayer；开关切换保留进度重载。
- 听歌模式：咪咕分组/模式与出歌（需登录 Cookie）；汽水签名 GET 列模式、签名 POST 场景出歌。
- K 歌：伴奏录制、麦克风电平、take 列表/试听/重命名/分享、演唱覆盖分、音准评分与离线混响。
- 应用内更新：检查 GitHub 最新 Release，显示版本说明与 IPA 资产。

### iOS 系统能力

- AVPlayer 后台播放、锁屏信息、远程控制、中断与耳机拔出处理。
- 文件 App 共享 Documents；本地导入。
- iPhone / iPad 自适应。
- CarPlay 模板层：榜单 / 歌单 / 我的 + Now Playing，与手机端共用 `AppModel` / `AudioPlayer`。
- WidgetKit：正在播放/歌词/进度快照；Live Activity 在锁屏与灵动岛显示歌词。

**CarPlay 限制：** `com.apple.developer.carplay-audio` 是 Apple 按 App ID 单独审批的受限 entitlement。未签名 IPA 或没有该权限的签名构建，车机不会显示本 App；代码编译通过 ≠ CarPlay 真机可用。配置见 [`docs/carplay.md`](docs/carplay.md)。

## 平台差异与已知边界

主链路、四个入口、18 个音源入口、播放/歌词/资料库、同步与迁移均已在 iOS 侧落地。以下是受 iOS 平台、版权或第三方接口限制的差异，不是静默缺失：

- 洛雪自定义源：保留脚本导入、校验、启停、排序与解析端点，不内置 QuickJS；不要求在 iOS 里执行任意脚本。
- Apple Music 目前仍是 MHub 包装；Spotify 需 access token；JOOX 播放地址依赖登录态，部分版权曲返回空后自动换源。
- 酷狗取流受版权限制；网易云专辑曲目接口偶发 `-462`，由换源兜底。
- 账号侧：网易云、QQ、酷狗、波点、汽水支持扫码或 Cookie；酷狗收藏、会员领取与播放上报仍未接，QQ 云盘上传未接。
- K 歌：音准评分与离线混响已接；伴奏分离、变声、麦克风增益、合唱与 TV 扫码点歌仍未接。
- 词幕、SuperLyric、桌面小组件、Apple Watch、TV/折叠屏布局为 Android/多形态专属；iOS 以 Now Playing、Live Activity 方案预留。
- 音乐库同步：WebDAV/Gist/Gitee + 墓碑 + 三方时间戳已做；1 MB 只提示不拦截。
- 网易云盘/QQ 云盘上传未接；WebDAV 云端副本可用。网易云 eapi 播放上报未接，酷我/QQ 已尽力上报。
- CarPlay 仅模板层，`carplay-audio` entitlement 需 Apple 单独审批，未签名 IPA 不显示车机入口。

逐项状态见 [`docs/full-port-parity.md`](docs/full-port-parity.md)。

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
│   ├── Player/          AudioPlayer（AVPlayer + 锁屏 + 后台 + 睡眠定时）、均衡器、播放上报
│   ├── Lyrics/          LRC/YRC/KRC 解析与逐字索引
│   ├── Library/         LibraryStore、本地扫描、WebDAV/Gist/Gitee 同步
│   ├── Transfer/        歌单 JSON/M3U 迁移
│   ├── Cloud/           WebDAV 云端副本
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

1. 咪咕登录/收藏/榜单；千千、JOOX、5sing、Jamendo、云听的账号与收藏。
2. Apple Music MusicKit、Spotify 完整登录/DRM、Subsonic 多服务器、洛雪 QuickJS/LxSync。
3. K 歌伴奏分离、变声、合唱与 TV 点歌；TV/大屏、局域网互控、CarPlay 真机 entitlement。

## 致谢

- [mytv-android/myMusic](https://github.com/mytv-android/myMusic)
- [Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda)
- [sodahub-org/sodam](https://github.com/sodahub-org/sodam)
