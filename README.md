# myMusic for iOS

把 [mytv-android/myMusic](https://github.com/mytv-android/myMusic) 的界面与交互移植到 **iOS 16+** 的原生 SwiftUI 客户端。不是 WebView、不是 Flutter，播放、封面、歌词、本地文件都走 iOS 原生能力。

- 上游：`mytv-android/myMusic`（Android，Jetpack Compose / Material 3 Expressive，AGPL-3.0）
- 本仓库：`myMusic-ios`（iOS 16.0+，SwiftUI + AVFoundation）
- 参考：`Wow-CaiCai/Coda` / `agrj810/Coda` 的 iOS 工程组织、CarPlay 模板与系统集成思路（仅参考架构，未复制其 UI 或资源）
- 上游 fork：`agrj810/myMusic`

## 当前构建

GitHub Actions 在 `macos-15-intel` 上使用 Xcode 16.4 / iPhoneOS 18.5 SDK 编译，产物是**未签名 IPA**：

- IPA：[`ci/myMusic.ipa`](https://github.com/agrj810/myMusic-ios/raw/main/ci/myMusic.ipa)
- 构建日志：[`ci/build.log`](https://github.com/agrj810/myMusic-ios/blob/main/ci/build.log)
- 构建状态：[`ci/status.txt`](https://github.com/agrj810/myMusic-ios/blob/main/ci/status.txt)
- Release：[`ios-v1.1.0`](https://github.com/agrj810/myMusic-ios/releases/tag/ios-v1.1.0)

```text
bundle id : com.github.mytv.music.ios
version   : 1.1.0 (2)
minimum   : iOS 16.0
arch      : arm64
signing   : unsigned
```

> 未签名 IPA 不能直接双击安装。TrollStore 可直接装；AltStore / Sideloadly 需要自备 Apple ID；Xcode 打开工程选自己的 Team 也可真机运行。

## 这次新增：CarPlay

新增了 `MyMusic/CarPlay/CarPlaySupport.swift`，没有另起播放器，CarPlay 与手机端共用同一个 `AppModel` / `AudioPlayer`：

- `CPTemplateApplicationSceneDelegate` 生命周期桥接
- `CPTabBarTemplate` 三个车机页签：**榜单 / 歌单 / 我的**
- 榜单、推荐歌单、自建歌单、喜欢、最近播放、下载、本地歌单均可浏览
- 歌单详情支持“播放全部”和单曲点播；点歌后跳转系统 `CPNowPlayingTemplate`
- 手机端正在播放/切歌状态与车机列表共享，不在车机上维护第二套队列

**重要限制：** CarPlay 音频能力使用受限 entitlement `com.apple.developer.carplay-audio`，必须向 Apple 单独申请 CarPlay Audio 权限，并在开发者后台为 App ID 启用后重新生成描述文件。未签名 IPA 或没有该权限的签名构建，车机不会显示本 App，代码编译通过 ≠ CarPlay 真机可用。配置步骤见 [`docs/carplay.md`](docs/carplay.md)。

## 界面

保留 Android 版的四个入口与整体视觉：

- **榜单**：42pt 大标题、网易云音源胶囊、172×212 圆角轮播卡、榜首大卡、更多榜单横滑
- **歌单**：推荐 / 分类 / 听歌模式三档、编辑推荐大卡、双列歌单卡
- **搜索**：单曲 / 歌单 / 专辑 / 歌手四类、搜索历史、空结果
- **我的**：Bento 统计卡、本地音乐、自建歌单、设置入口
- **播放页**：模糊封面背景、9/12 瓣 Cookie 封面、两行歌词、4 秒自动隐藏控件、上滑关闭
- **全屏歌词**：随距离淡出、点行跳转、译文
- **底部**：迷你播放器（2.5pt 进度线）+ 悬浮/通栏导航；iPad 为左侧导航 + 右侧播放窗格

品牌种子色沿用上游 `BrandSeed = #006B5F`；Material 3 调色板用“色相不变、明度分层”的方式近似，不引入第三方颜色库。

## 已实现

- 网易云榜单、歌单详情、推荐歌单、歌单分类、综合搜索（单曲/歌单/专辑/歌手）
- LRC 歌词解析（offset、多时间标签、译文合并）、当前行二分查找
- AVPlayer 播放、进度拖拽、上一首/下一首、顺序/单曲/随机
- 后台播放、锁屏信息、远程控制（播放/暂停/切歌/进度）、中断与耳机拔出处理
- 喜欢、最近播放、自建歌单、下载到本机（JSON 持久化）
- 本地音乐扫描（Documents/Music、Documents/Downloads），读 ID3 标签、内嵌封面、同名 `.lrc`
- 封面取色 → 主题种子色，播放页固定深色 + 鲜艳强调色
- iPhone / iPad 自适应布局
- 「文件」App 共享 Documents 目录（`UIFileSharingEnabled`）
- CarPlay 模板层（榜单/歌单/我的 + Now Playing），需 Apple 授权后真机生效

## 尚未实现（与上游的差距）

这些在 Android 版存在，iOS 版这次没有做；界面上会给出“尚未接入”的提示，不会假装可用：

- QQ 音乐、酷狗、酷我、咪咕、Apple Music、YouTube Music 等其它音源（`SourceCatalog` 已留入口，但只有网易云 Provider 落地）
- 账号登录、云端歌单同步（GitHub Gist / Gitee / WebDAV）
- 专辑详情、歌手详情（上游接口在无登录态下分别返回 `-462` 与超时）
- 自动换源、音质选择、均衡器、K 歌、音量增强
- 逐字歌词、歌词动画、SuperLyric / 词幕互通、海报墙、多选
- 私人漫游 / 心动模式 / 场景电台（依赖登录态与推荐接口）
- 小组件、Apple Watch

**这不是 100% 功能对齐的“全部移植”**：上游约 23.7 万行 Kotlin、18 个音源 Provider，当前 iOS 版是可运行的核心客户端（约 5.6 千行 Swift），先把 UI、播放、歌词、本地库、网易云链路与 CarPlay 模板做通；剩余能力仍需按模块继续补。把“全部移植”理解为“所有界面与主链路能跑 + CarPlay 可用”时，当前版本已覆盖前者，CarPlay 还差 Apple 的 entitlement 审批。

## 构建

要求：macOS + Xcode 15（或更新），iOS 16.0+ 的 iPhone / iPad。

1. 推荐先按 `project.yml` 生成工程（会包含新增的 CarPlay 文件与 entitlement 配置）：

```bash
brew install xcodegen
xcodegen generate
open MyMusic.xcodeproj
```

2. 选中 `myMusic` target → Signing & Capabilities，选择自己的 Team；如需上架，把 Bundle Identifier `com.github.mytv.music.ios` 改成自己的。
3. 没有 CarPlay 授权时，先删除 `CODE_SIGN_ENTITLEMENTS` 或删掉 `MyMusic.entitlements` 里的 `com.apple.developer.carplay-audio`，否则真机签名会报 entitlement 不在描述文件里。详见 `docs/carplay.md`。
4. 选择模拟器或真机，Run。

不要改 `Info.plist` 里的 `NSAllowsArbitraryLoads`：网易云返回的播放地址与部分封面是 `http://`，去掉会直接播不了。`UIBackgroundModes = audio` 也不要删，否则退到后台就停。

工程没有 Swift Package / CocoaPods 依赖。仓库里的 `.github/workflows/build-ios.yml` 会先 `xcodegen generate`，再在 `macos-15-intel` 上跑未签名 IPA，并把构建日志、IPA 和最新工程文件提交回仓库。

## 目录

```
MyMusic/
├── App/                 MyMusicApp、RootView、AppModel（全局状态与导航）
├── CarPlay/             CarPlay scene delegate、三页签模板、车机点播
├── Core/
│   ├── Models/          Song / PlaylistItem / Route / SettingsSection
│   ├── Net/             NetEaseAPI、ImageStore
│   ├── Player/          AudioPlayer（AVPlayer + 锁屏 + 后台）
│   ├── Lyrics/          LRC 解析与二分索引
│   ├── Library/         LibraryStore（喜欢/最近/歌单/下载）、LocalLibrary
│   └── Theme/           品牌色、M3Palette、封面取色
├── UI/
│   ├── Components/      页头、歌曲行、歌单卡、迷你播放器、底部导航
│   ├── Charts/          榜单
│   ├── Playlists/       歌单
│   ├── Search/          搜索
│   ├── Library/         我的
│   ├── Detail/          歌单/榜单详情、收藏列表、本地音乐
│   ├── Player/          播放页、全屏歌词、队列
│   └── Settings/        设置
└── Resources/           Info.plist、MyMusic.entitlements、Assets.xcassets、Music 说明
```

更细的 Android → iOS 对照、接口清单和已知坑见 [`docs/porting-notes.md`](docs/porting-notes.md)，CarPlay 配置见 [`docs/carplay.md`](docs/carplay.md)。

## 数据与版权

- 只调用网易云网页版的公开接口，不携带登录 Cookie，不做签名破解，不绕过 VIP / 付费限制。
- 接口不返回播放地址（VIP、下架、无版权）时，界面显示“该歌曲暂无版权或需要会员”，不会静默失败或换源。
- 本项目不附带任何音乐文件。用户自己放进 `Documents/Music` 的本地文件由用户自行负责版权。
- 本项目沿用上游 **AGPL-3.0**，见 `LICENSE`。二次分发（包括上架 App Store）请遵守 AGPL 的源码开放要求。

## 与 Coda 的关系

Coda 是一个已存在的 iOS 16+ SwiftUI 音乐客户端。本仓库参考了它的工程组织与 CarPlay 模板思路：

- `AVFoundation` 播放 + `MediaPlayer` 锁屏/远程控制
- `UIBackgroundModes = audio`、ATS 例外、文件共享等 iOS 配置
- `CPTemplateApplicationSceneDelegate` + `CPTabBarTemplate` / `CPListTemplate` / `CPNowPlayingTemplate` 的 CarPlay 结构

没有复制 Coda 的源代码、资源或文案；CarPlay 连接器是按本项目的模型和播放器重写的。Coda 原仓库在 2026-12-07 因版权通知被清空，本仓库与此无关；如果后续要继续参考，请自行确认其授权状态。

## Roadmap

1. 用 `MusicSource` 协议把 QQ / 酷狗 / 酷我 / 咪咕接进来（各平台 Provider 的字段映射可参考上游 `data/native`）
2. WebDAV / Gist 同步，和 Android 版共用同一份歌单 JSON 结构
3. 逐字歌词（网易云 `yrc`）与歌词动画
4. AVQueuePlayer + 预加载，做无缝切歌
5. 小组件、Apple Watch；CarPlay 在拿到 entitlement 后补真机/车机测试

## 致谢

- [mytv-android/myMusic](https://github.com/mytv-android/myMusic)
- [Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda)
- [sodahub-org/sodam](https://github.com/sodahub-org/sodam)
