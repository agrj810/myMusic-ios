# myMusic-ios

把 [mytv-android/myMusic](https://github.com/mytv-android/myMusic) 的界面与交互移植到 **iOS 16+** 的原生 SwiftUI 客户端。四个入口（榜单/歌单/搜索/我的）、播放页、歌词、设置与底部导航保持 Android 版的结构；播放与数据层改为 AVFoundation / URLSession。

## 源码

当前运行环境没有可用的 git push 凭据，完整工程尚未直接提交到本仓库。源码包（含 `MyMusic.xcodeproj`、22 个 Swift 文件、AppIcon、AGPL-3.0 LICENSE、README 与移植笔记）在这里：

- [myMusic-ios-src.zip](https://aka.doubaocdn.com/s/Lwr4bvnSR3)（136 KB）
- [myMusic-ios.bundle](https://aka.doubaocdn.com/s/mxpwoRkUXO)（105 KB，含三条 Git 提交）

把源码推到本仓库：

```bash
# 方式一：从 bundle 克隆
git clone myMusic-ios.bundle myMusic-ios
cd myMusic-ios
git remote set-url origin https://github.com/agrj810/myMusic-ios.git
git push -u origin main

# 方式二：解压 zip 后
git init -b main && git add -A && git commit -m "feat: myMusic iOS 移植"
git remote add origin https://github.com/agrj810/myMusic-ios.git
git push -u origin main
```

## 构建

macOS + Xcode 15，打开 `MyMusic.xcodeproj`，选择 Team 后直接 Run（iOS 16.0+）。没有 SPM/CocoaPods 依赖。

- 数据源：网易云网页版公开接口，不做登录、不绕过 VIP；无版权/需会员时如实提示。
- 后台播放、锁屏控制、本地音乐、下载、自建歌单、歌词、封面取色均已实现。
- iPad 使用左侧导航 + 右侧播放窗格；iPhone 使用底部悬浮/通栏导航 + 迷你播放器。

## 许可

AGPL-3.0，沿用上游。Coda 仅作为 iOS 工程组织参考，未复制代码。
