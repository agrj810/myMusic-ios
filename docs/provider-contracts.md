# Provider 契约检查

App 内入口：`设置 › 工程验收`。实现位于 `MyMusic/UI/Settings/ContractTestsView.swift`，运行器为 `ProviderContractSuite`。

## 固定用例

1. 注册表：音源目录不少于 19 项；注册 ID 不重复；每个注册 ID 都能取到 Provider。
2. 身份：可用 Provider 的 `info.id` 与注册 ID 规范化后一致，名称非空。
3. 能力依赖：
   - `topLists` ↔ `topListSongs`
   - `searchPlaylist` → `playlistSongs`
   - `playlistWrite` → `userPlaylists`
   - `playlistReorder` → `playlistWrite`
   - 登录入口（扫码/密码）→ `loginRequired`
4. 链接解析固定样本：网易云歌曲/歌单、QQ 歌曲/歌单、酷狗、酷我、Bilibili、YouTube Music、Spotify、Apple Music，共 10 条；断言 source 与 kind。
5. 设置路由：所有 `SettingsSection` 可枚举且 rawValue 唯一，保证设置页没有漏接。

## 边界

- 契约检查不发起网络请求，不会用线上接口波动判定移植失败。
- 平台接口可用性由各 Provider 自己的 `ProviderError` 与 UI 提示负责；网络回归仍需真机/签名包。
- 新增 Provider 时必须同时补注册表、`info` 能力标记和至少一条链接解析样本，否则该页会出现红项。
