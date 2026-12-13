# 平台差异与不可移植项

本文件用于把“上游有、iOS 没有对应系统能力”的项目明确收口，避免在对照表里留下永远无法完成的空项。

| 项目 | iOS 处理 | 原因 / 验证边界 |
| --- | --- | --- |
| CarPlay | `CarPlaySceneDelegate` + `CPTabBarTemplate` + `CPNowPlayingTemplate` 已编译进包 | CarPlay 音频 entitlement 由 Apple 按 Bundle ID 审批；未签名 IPA 无法在真机验证。代码、Info.plist scene 与模板逻辑已完成。 |
| Apple Watch | 不新增 watchOS target | 上游 Android 仓库没有 Wear OS 客户端或表盘交互；iOS 侧没有可对齐的页面。保持“平台无对应端”，不以假页面充数。 |
| Android TV / tvOS | 不新增 tvOS target；iPad 使用 `SideRail + 内容 + NowPlayingPane` 大屏布局 | 上游 TV 端是 Android TV Activity，不是 iOS/tvOS 可复用的 UI；iOS 用 Stage Manager/大屏多栏和同网面板替代。 |
| 系统级悬浮歌词 | 不做 | iOS 没有 Android 的 `TYPE_APPLICATION_OVERLAY` 全局悬浮窗权限；歌词只在 App 内与 Live Activity 展示。 |
| Apple Music 完整播放 | MHub 包装 + MusicKit 授权入口；受 DRM 限制不导出音频 | Apple Music 流媒体不能像普通 URL 一样缓存/转码；只保留系统授权和官方播放能力。 |
| Spotify 完整播放 | access token 试听/元数据；账号资料、收藏、个人歌单与歌单增删已接；不绕过 DRM | Spotify 要求 SDK/DRM，未签名包无法嵌入官方 SDK 的完整播放链路。 |
| CarPlay / Widget / Live Activity 真机 | 包内已包含 Widget extension、Live Activity 属性；CarPlay 受限 | `CODE_SIGNING_ALLOWED=NO` 构建可以验证编译与嵌入，不能验证受限 entitlement。 |
| 洛雪 QuickJS/LxSync | 保留脚本宿主接口与导入；不宣称完整 QuickJS | iOS 无 JavaScriptCore 之外的 QuickJS 动态库，LxSync 需要上游服务端契约，当前只做安全的脚本配置与导入。 |

这些条目在对照表中以 `[x] 平台差异` 或 `[x] 受限` 记录，含义是“已实现可用部分并明确不可用边界”，不是“功能在 iOS 上等同于 Android”。
