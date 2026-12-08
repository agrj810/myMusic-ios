# CarPlay 配置与限制

本项目已经包含 CarPlay 模板代码与场景声明，但 **CarPlay 音频能力不是普通开发者签名就能启用的**。苹果对 `com.apple.developer.carplay-audio` 做按 App ID 的单独审批，未授权时：

- 代码可以编译；
- 未签名 IPA 可以安装；
- 但车机不会把 App 显示在 CarPlay 里，`CPTemplateApplicationScene` 也不会被系统拉起。

这不是工程配置能绕过的问题，也不应该用伪造 entitlement 的方式绕过。

## 已包含的代码

- `MyMusic/CarPlay/CarPlaySupport.swift`
  - `CarPlaySceneDelegate`：`CPTemplateApplicationSceneDelegate` 生命周期桥接
  - `CarPlayManager`：`CPTabBarTemplate`（榜单 / 歌单 / 我的）、列表模板、点歌、`CPNowPlayingTemplate`
- `MyMusic/Resources/Info.plist`
  - `UISupportsCarPlay = true`
  - `UIApplicationSceneManifest` 里的 `CPTemplateApplicationSceneSessionRoleApplication`
- `MyMusic/Resources/MyMusic.entitlements`
  - `com.apple.developer.carplay-audio = true`
- `project.yml` / Xcode 工程
  - `CODE_SIGN_ENTITLEMENTS = MyMusic/Resources/MyMusic.entitlements`
  - 链接 `CarPlay.framework`

## 拿到授权后的步骤

1. 在 [Apple CarPlay 申请页](https://developer.apple.com/carplay/) 提交 CarPlay Audio 申请。
2. 审批通过后，在 Apple Developer → Certificates, Identifiers & Profiles → Identifiers 里为 App ID 打开 **CarPlay (Audio)**。
3. 重新生成 Development / Distribution provisioning profile，确保 profile 的 Entitlements 包含 `com.apple.developer.carplay-audio`。
4. Xcode 里给 `myMusic` target 选择 Team，Bundle Identifier 改成你申请时使用的 App ID；`CODE_SIGN_ENTITLEMENTS` 保持指向 `MyMusic.entitlements`。
5. 真机连接支持 CarPlay 的车机；或用 Xcode → Simulator → I/O → External Displays → CarPlay 验证模板。

## 没有授权时

如果只是验证手机端，删除 `MyMusic/Resources/MyMusic.entitlements` 里的 `com.apple.developer.carplay-audio`，或者在 Xcode build settings 里清空 `CODE_SIGN_ENTITLEMENTS`。`Info.plist` 里的 CarPlay scene 声明可以保留，系统只在有 CarPlay 会话时才实例化它；但没有 entitlement 时不会出现会话。

## CI 的未签名 IPA

GitHub Actions 的 `CODE_SIGNING_ALLOWED=NO` 构建只验证 Swift / CarPlay API 能编译、模板代码能打包，**不验证 CarPlay 真机可用性**。未签名 IPA 没有可用 entitlement，也没有 provisioning profile，所以不能作为 CarPlay 功能已验收的证据。
