# 本地全量移植工作区

当前分支：`full-port`（本地，未推送）。

## 规则

1. 上游基线固定为 `a7e880be43f20c92e61d6a4f9c72ce3012ccb7b1`（myMusic Android 1.1）。
2. 所有功能按 `docs/full-port-parity.md` 逐项验收；未完成项不勾。
3. 本地完成并通过验收后，才推送 GitHub；GitHub Actions 只做最终 IPA 编译。
4. iOS 端没有 macOS/Xcode 时，数据层用 `scripts/typecheck-core.sh` 做 Swift 类型检查；UI 与 AVFoundation 代码到 macOS 上再做完整编译。

## 目录

- `MyMusic/Core/Models`：`Song` / `PlaylistItem` 等跨平台模型，字段对齐上游。
- `MyMusic/Core/Sources`：`MusicSourceProvider` 协议、18 源注册表、网易云 / music.op.wiki Provider。
- `MyMusic/Core/Aggregation`：聚合搜索、自动换源。
- `MyMusic/Core/Net`：`ProviderHTTP`，平台 Provider 共用的 URLSession 层。
- `MyMusic/UI`：SwiftUI 界面；按上游页面逐项替换/补齐。
- `MyMusic/CarPlay`：CarPlay 模板层。

## 当前阶段

Phase 0（本地基线）：
- 建立全量对照表；
- 建立 Provider 协议、18 源注册表；
- 接入 music.op.wiki 作为第二个可用音源；
- 接入聚合搜索与自动换源骨架；
- 本地类型检查通过。

Phase 1（P0 主链路，进行中）：
- 逐个替换 14 个原生 Provider 占位实现；
- 网易云补登录/评论/专辑/分页；
- 聚合搜索的录音匹配、试听/VIP/无源标记；
- 搜索/榜单/歌单/详情页接真实聚合数据。

Phase 2–4 见对照表。
