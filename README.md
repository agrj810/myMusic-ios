# myMusic-ios

把 mytv-android/myMusic 的界面与交互移植到 iOS 16+ 的原生 SwiftUI 客户端。

当前运行环境没有可用的 git push 凭据，完整工程（Xcode 工程、Swift 源码、图标、LICENSE、移植笔记）在源码包中：

- myMusic-ios-src.zip: https://aka.doubaocdn.com/s/QxSCdkkGjU
- myMusic-ios.bundle: https://aka.doubaocdn.com/s/UHWyCQjJ0U

推到本仓库：

```bash
git clone myMusic-ios.bundle myMusic-ios
cd myMusic-ios
git remote set-url origin https://github.com/agrj810/myMusic-ios.git
git push -u origin main
```

构建：macOS + Xcode 15，打开 MyMusic.xcodeproj，选 Team 后 Run（iOS 16+）。

AGPL-3.0，沿用上游。Coda 仅参考 iOS 工程组织，未复制代码。
