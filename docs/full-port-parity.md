## 1.7.17 本轮落地（歌单修复 + 伴奏提取）

| 条目 | 上游实现 | iOS 本轮 |
|---|---|---|
| 酷我歌单 | `playlistSongs` 旧 `search.kuwo.cn/r.s` | ID 前缀归一（`kuwo:` / `kuwo:pl:` / `pid=`）+ 网页版 `api/www/playlist/playListInfo` 优先、旧接口兜底 |
| 咪咕歌单 | `playlistSongs` | ID 归一支持 `migu:pl:` 等前缀，非数字直接报链接无效 |
| 酷狗歌单 | 原生桥 + 公开接口 | 原生桥失败/空时自动回退 `KugouProvider`（mobilecdn special/song 分页） |
| 歌单失效提示 | 无 | 详情页区分「登录失效 / 空列表 / 风控 / 不支持」，不再只显示“没有拿到歌曲” |
| 保存到自建歌单 | — | 原来写死网易云接口，酷我/QQ/酷狗歌单必然失败；改为按歌单自身音源走统一入口 |
| 绑定面板榜单兜底 | — | 账号歌单读不到时列出平台榜单，可绑定并走 `topListSongs` 刷新 |
| 空结果保护 | — | 平台返回空列表时不动歌单、不刷新 `syncedAt`，避免“看起来刷新成功” |
| 链接识别 | — | 新增咪咕 `music.migu.cn` 链接解析 |
| 伴奏提取（中置） | `CenterExtractor` + `StemTrack` + `InstrumentalAlign` | `KaraokeFFT` + `CenterExtractor` + `KaraokeInstrumentalBuilder`：`Documents/karaoke/instrumental/` 输出伴奏/人声 CAF，K 歌页可试听、分享 |
| 分离引擎 | ONNX Runtime + Spleeter 2stems fp16（约 40MB 模型） | **未做**：iOS 需要自编译 on‑device 运行时与模型下载，本轮先用纯 DSP 中置提取近似 |

## 1.7.16 本轮落地（基线已推进到上游 `e8f4599`）

| 条目 | 上游实现 | iOS 本轮 |
|---|---|---|
| 播放倍速 | `e8f4599` 0.5–2 倍 | `AudioPlayer.setPlaybackRate` + 锁屏速率 + 设置/播放页菜单，保持音高 |
| 听歌统计 | 播放时长会话统计 | `ListeningStatsStore`：本机累计/今天/近 7 天/最常听/最近播放，暂停不计 |
| 桌面小组件 | 多款组件 | 6 款 home 组件 + Live Activity + 深链 |
| 洛雪歌单导入 | `playListPart_v2` 等 7 种 type | `PlaylistTransfer.parseLx`，平台 id 映射、love 并入、temp 跳过 |
| 同步 v3 字段 | cookies / lxSources / sodaIdentity / neteaseIdentity / playlist.link / track local·remote·match | 全部写入并双向合并；Cookie 回写 Keychain、脚本回写 Application Support、身份回写设备存储 |
| 歌单平台绑定 | `SyncPlaylist.link` + 绑定刷新 | 自建歌单可绑定账号歌单或粘贴链接；刷新只并入新曲目，不冲掉本地编辑 |
| 本地文件身份 | `local:sha256:`（首尾 64KB + 大小） | `LocalFileSignature` + 缓存索引；合并时按指纹落回本机路径，找不到的计入“只在其它设备” |
| 登录设备身份 | 汽水 device/install/report 三份 + 网易云 weblog 设备号 | `DeviceIdentityStore` 持久化、可重置、随同步走 |
| 节拍对齐过渡 | Automix（BeatTracker + 双轨混音） | 节拍对齐的淡出淡入 + 曲过半预取下一首；**双轨同时出声仍未做** |
| 酷狗歌单曲目 | 歌单详情 | `KugouProvider.playlistSongs`（mobilecdn special/song 分页） |
| K 歌实时耳返 | AudioRecord 混音耳返 | `KaraokeMonitor`（AVAudioEngine input→混响→输出，仅耳机时允许） |
| iPad 分屏 | 折叠屏/双屏适配 | ≥820 三栏、600–820 内容+播放两栏、<600 单列 |

## 总览

| 模块 | 上游规模 | iOS 当前 | 状态 |
|---|---:|---|---|
| 原生音源 Provider | 16 个类，约 3.8 万行 | 18 个可用源（网易云 / MHub 及 4 个平台包装 / 酷我 / 酷狗 / 咪咕 / Subsonic / 5sing / 云听 / Jamendo / 千千 / JOOX / Spotify / 汽水 / 洛雪解析源） | 已落地（部分平台走统一包装） |
| 洛雪自定义音源 | QuickJS 运行时 + 脚本管理 | 解析源管理、启停、排序、自检；取流走 Coda 同款公开端点，不内置 QuickJS | 平台差异 |
| Subsonic / WebDAV | 独立数据源 | Subsonic 已完成；WebDAV 音乐库同步与云端副本已完成 | 已落地 |
| 聚合搜索/换源/音质 | `aggregate/*` | 四类搜索全源聚合、状态标记、链接解析、按序换源、来源记忆、音质选择 | 已落地 |
| 队列/缓存 | 队列持久化 + 播放缓存 | 队列快照、进度恢复、移除/上下移、512 MB LRU 播放缓存 | 已落地 |
| 主 UI（榜单/歌单/搜索/我的） | Compose 多屏 | SwiftUI 四入口 + 详情 + 评论 + 海报墙 + 多选 | 已落地 |
| 播放器 | Media3 + 队列/缓存/过渡 | AVPlayer + 队列持久化 + 播放缓存 + 睡眠定时 | 已落地（智能过渡为平台差异） |
| 歌词 | 逐行/逐字/翻译/罗马音/动画 | 增强 LRC/YRC、逐字、译文/罗马音、繁简、11 套动画、分享卡片；KRC 解码 | 已落地 |
| 本地音乐 | 扫描/匹配/云端副本 | 扫描、Files 导入、标签/封面/LRC、平台歌名+歌手匹配、WebDAV 云端副本 | 已落地（指纹识曲仍缺） |
| 下载 | 下载管理器 + 仅 Wi-Fi | 队列状态/2 并发/进度/取消/重试/失败清理/仅 Wi-Fi；无后台下载与断点续传 | 已落地基础版 |
| 收藏与歌单同步 | Gist/Gitee/WebDAV | 三后端共用 `mymusic.library` v3，上传/合并/覆盖 + 墓碑 + 三方时间戳 | 已落地 |
| K 歌 | 录音/评分/混响 | 伴奏录制、take 管理、试听/分享、演唱覆盖分；DSP 混响/音准为平台差异 | 已落地基础版 |
| 均衡器 | 设备频段 | 五段 MTAudioProcessingTap EQ、预设/自定义/持久化 | 已落地（待真机） |
| 小组件/Watch/词幕/SuperLyric | Android 专用 | Now Playing / Live Activity 方案预留；WidgetKit/Watch 为平台差异 | 平台差异 |
| CarPlay | 上游无 | 模板层已接入，未做授权真机验证 | iOS 增量 |

## P0：主链路

### 音源与数据

- [ ] `ProviderInfo` / `NativeProvider` 协议全量映射（搜索、分页、解析、播放地址、歌词、评论、歌单、专辑、歌手、榜单、热歌、听歌模式、扫码/密码登录、收藏、歌单写入/排序、账号资料）。
- [ ] 网易云：搜索分页、歌单/专辑/歌手、榜单、歌词、评论、播放地址、扫码登录、收藏、云盘。
- [ ] QQ 音乐：搜索、歌单、专辑、歌手、榜单、歌词、播放地址、VIP 探测、扫码登录、收藏、歌单写入。
- [ ] 酷狗：搜索、歌单、专辑、歌手、榜单、歌词、播放地址、扫码登录、收藏、歌单写入、会员领取。
- [ ] 酷我：搜索、歌单、专辑、歌手、榜单、歌词、播放地址、登录、收藏、歌单写入。
- [ ] 咪咕：搜索、歌单、专辑、歌手、榜单、歌词、播放地址、登录、收藏。
- [ ] Apple Music：MusicKit 搜索/播放/歌词；未登录试听、登录整曲。
- [ ] JOOX、千千、Bilibili、5sing、Jamendo、Spotify、YouTube Music、music.op.wiki、汽水音乐、云听。
- [ ] 多服务器 Subsonic：搜索、专辑、歌单、播放、下载、收藏、歌词。
- [ ] 洛雪脚本：导入、校验、启停、排序、脚本内平台与音质、调用与失败回退。
- [x] 聚合搜索：同录音合并、完整/试听/VIP/无源标记、平台异常单独呈现。
- [x] 自动换源：原始源失败后按优先级尝试；记住本曲选择；试听结果继续换源。
- [x] 音质：自动/试听/标准/高/无损等档位，按平台真实能力探测，不静默降档。
- [x] 链接识别：歌曲/歌单/专辑链接自动解析。

### 浏览与搜索 UI

- [x] 榜单轮播、飙升榜第一名、完整榜单、榜单详情播放全部/多选/批量下载/逐曲音源状态。
- [ ] 歌单推荐/分类共用上下文、分页、听歌模式分组记忆。
- [x] 搜索提交才请求、类型单曲/歌单/专辑、粘贴链接解析、聚合结果。
- [x] 我的：喜欢/最近/下载/自建歌单；已有移除与确认，撤销栈未做。
- [x] 自建歌单：新建、重命名、添加歌曲；平台歌单/榜单可保存到自建歌单。
- [x] 歌单/专辑/歌手详情：播放全部、多选、批量下载、评论、海报视图、保存到自建歌单。
- [ ] 平台账号：Cookie、扫码、密码登录、退出、账号资料、收藏同步绑定。
- [x] 音乐源设置：平台启停/排序、洛雪脚本、Subsonic 服务器。

## P1：播放与歌词

- [ ] 迷你播放器：点按播放页/海报墙可配置、左右滑切歌、上滑展开、长按队列。
- [ ] 播放页：封面取色、模糊背景、控件自动隐藏、封面滑动手势、双击收藏。
- [x] 队列：持久化、移除/上下移/下一首、切歌、局部循环/随机；队列海报墙未做。
- [x] 播放服务：后台、锁屏、耳机、中断、定时关闭、播放缓存、下载队列；淡出未做。
- [ ] 切歌过渡：交叉淡化/智能过渡/关闭，下一首预准备。
- [x] 歌词：逐行/逐字、翻译、繁体、罗马音、点行跳转、全屏歌词（增强 LRC/YRC + KRC）。
- [x] 歌词动画：经典/Rush/AMLL/虹光/52Hz/波光/黑胶/MiSide/巨幕/星潮/跳一跳，及减少动画回退。
- [x] 歌词分享卡片：多模板、配色、圆角、封面形状、9:16、存相册/分享/复制。
- [ ] 词幕 Lyricon / SuperLyric / 系统媒体歌词（iOS 侧用 Now Playing 与 Live Activity 替代评估）。
- [ ] 海报墙：无限拖动、就地放大、播放、歌词、详情页海报视图、电视漂移。
- [x] 均衡器：五段 60/230/910/3.6k/14k、预设/自定义、持久化、未生效提示；真机延迟待验。
- [ ] K 歌：已做伴奏录制/take/覆盖分；伴奏分离、升降调、音准线、混响、TV 点歌仍未完成。

## P2：资料库与同步

- [x] 本地扫描：文件夹、全量重扫、标签、封面、同名 LRC、文件导入、平台匹配、手动换匹配。
- [x] 本地歌加入喜欢/歌单；本机文件优先；网易云盘/QQ 云盘为平台差异，WebDAV 云端副本已做。
- [x] 下载管理：进度、取消、重试、失败清理、仅 Wi‑Fi；后台下载/断点续传未做。
- [x] WebDAV 云端副本上传（逐首/全部）；网易云盘/QQ 云盘未接，Wi-Fi 限制依赖系统。
- [x] 网易云“我喜欢”与 App 内喜欢；其余平台收藏写入为平台接口差异。
- [x] 音乐库同步：WebDAV/Gist/Gitee 读写、墓碑、三方时间戳、上传/合并/覆盖已做；1 MB 只提示不拦截。
- [x] 同步内容可含 Cookie/Token，设置页明确提示；Keychain 加密仍为后续安全增强。

## P3：外观与多形态

- [ ] Material 3 Expressive 对应到 iOS 的排版、圆角、层级、动效与配色。
- [ ] 封面/壁纸/品牌/自定义取色；对比度、纯黑、模糊、减少动画。
- [ ] 手机底部悬浮导航 + 迷你播放器；iPad 双栏；播放窗格。
- [ ] 折叠/双屏/电视布局；iOS 侧按 Size Class 与 Stage Manager 适配，TV 单独评估。
- [ ] 无障碍：VoiceOver 标签、动态字体、对比度、减少动态。
- [ ] 桌面小组件（WidgetKit）与 Apple Watch（如保留）：未做 extension target。
- [ ] 设置全部分组：外观、播放页、播放与换源、均衡器、K 歌、音乐源、搜索浏览、平台账号、同步、本地、存储、关于更新。

## P4：iOS 增量

- [ ] CarPlay：模板页、Now Playing、与手机同一播放器；Apple `carplay-audio` 审批与签名流程。
- [x] iOS 后台音频、Now Playing、远程控制、中断恢复。
- [x] iOS 文件导入/Files、分享、相册保存权限。
- [x] iPhone/iPad 安全区与自适应；Live Activity 为可选平台差异。

## 验收方式

1. 每个 Provider 用固定关键词、榜单、歌单、歌曲链接做契约测试；失败用例记录平台返回码。
2. 每个 UI 页面按上游截图/交互逐项走查；不以“能打开”为通过。
3. 播放链路覆盖：原源成功、原源失败换源、VIP 试听再换源、下载文件优先、本地文件优先。
4. 本地全部通过后，才允许推送 `main` 并触发 GitHub Actions 生成 IPA。

## 当前状态（1.6.0，2026-12-09，已编译）

- 构建：GitHub Actions run `48193613899` 在 Xcode 16.4 / iPhoneOS 18.5 SDK 上 archive 成功，3 分 06 秒；产物 `ios-v1.6.0` 未签名 IPA，SHA-256 `6ed07196bf6b7561be90439395036d4f16cdd88399c8831e002897d155ecad8a`。
- 已有 UI：四入口、榜单/歌单/搜索/我的、播放页、全屏歌词、队列、详情、评论、海报墙、多选、设置、音源登录、音乐库同步、云端副本、歌单迁移、K 歌舞台。
- 已有音源 18 个：`netease`、`mhub`、`qq`/`apple`/`bilibili`/`youtubemusic`（MHub 平台包装）、`kuwo`、`kugou`、`migu`、`subsonic`、`fivesing`、`yunting`、`jamendo`、`qianqian`、`joox`、`spotify`、`soda`、洛雪解析源。
- 已落地模块：增强 LRC/YRC/KRC 逐字歌词、11 套动画、歌词分享卡片、五段均衡器、咪咕/汽水听歌模式、Gist/Gitee/WebDAV 三后端同步与墓碑/三方时间戳、歌单 JSON/M3U 迁移、WebDAV 云端副本、酷我/QQ 播放上报、GitHub Release 更新检查、K 歌录制与 take；1.6.0 新增下载队列（进度/取消/重试/仅 Wi‑Fi）、Files 导入与本地平台匹配、队列移除/上下移、平台歌单保存到自建歌单、榜单详情多选。
- 平台差异：K 歌音准线/伴奏分离/升降调/混响/TV 扫码；WidgetKit/Watch/词幕/SuperLyric；网易云盘/QQ 云盘上传；网易云 eapi 上报；智能过渡/交叉淡化；CarPlay 的 Apple 审批 entitlement；后台下载与断点续传。
- 结论：iOS 主链路与 1.6.0 新增模块已进入 target 并通过完整 archive；平台账号/收藏写入、本地音频指纹识曲、K 歌 DSP、网易云/QQ 云盘等仍属于未完成缺口，不能称为逐项全量。