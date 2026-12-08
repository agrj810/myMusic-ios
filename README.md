# myMusic-ios

把 [mytv-android/myMusic](https://github.com/mytv-android/myMusic) 的界面与交互移植到 **iOS 16+** 的原生 SwiftUI 客户端。

## 源码

当前运行环境没有可用的 git push 凭据，完整工程尚未直接提交到本仓库。源码包：

- [myMusic-ios-src.zip](https://aka.doubaocdn.com/s/GS0WxLtFs4)（136 KB）
- [myMusic-ios.bundle](https://aka.doubaocdn.com/s/ftQ7nPh3hw)（106 KB，含四条 Git 提交）

```bash
git clone myMusic-ios.bundle myMusic-ios
cd myMusic-ios
git remote set-url origin https://github.com/agrj810/myMusic-ios.git
git push -u origin main
```

## 构建

macOS + Xcode 15，打开 `MyMusic.xcodeproj`，选择 Team 后直接 Run（iOS 16.0+）。没有 SPM/CocoaPods 依赖。

- 数据源：网易云网页版公开接口，不做登录、不绕过 VIP。
- 后台播放、锁屏控制、本地音乐、下载、自建歌单、歌词、封面取色均已实现。
- iPad 左侧导航 + 右侧播放窗格；iPhone 底部悬浮/通栏导航 + 迷你播放器。

## 许可

AGPL-3.0，沿用上游。Coda 仅作为 iOS 工程组织参考，未复制代码。
