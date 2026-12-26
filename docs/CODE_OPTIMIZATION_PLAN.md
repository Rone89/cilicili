# cilicili 代码优化计划

2026-12-26 · `main` / `58a03f8b` · 2.2.4（1177）· 初始审查基线

## 第一轮实施结果

2026-12-26 · `main` · 2.2.4（1186）· 本地提交，未推送

| 检查点 | 修复前证据 | 实施与验证 |
| --- | --- | --- |
| `c7f22219` 评论预览 | 一次预览触发 gRPC 和 HTTP，两处总数断言均为 2 ≠ 1 | [按方法和路径验收](../biliTests/CommentPhaseThreeEnhancementTests.swift#L559)，验证直达、回退、取消、去重及重置。21 项连续三轮通过。 |
| `622a07e4` 相关推荐 | [任务交替测试](../biliTests/RelatedImagePrefetchTasksTests.swift) 在按 ID 清理时复现单项及全量取消后新任务丢失 | 每次注册独立标识，旧任务只清理自己。预取、详情菜单及横滑 18 项通过。未测量网络流量变化。 |
| `5775886d` 播放启动 | [暂停云历史查询](../biliTests/CloudHistoryStartupGateTests.swift#L109) 后手动切集被误判为历史跳转。同集替换后旧请求写回来源和 300 秒进度 | 加载代次与视频标识共同校验，云历史仅报告自身触发的跳转。覆盖合法重定向、进度单次消费、同集替换、取消和离页。五套 77 项连续三轮通过。 |
| `5f1f776d` 扩展回归 | 竖屏预览用等比适配，测试要求铺满 440 × 956 容器 | [用 AVMakeRect 核对位置和尺寸](../biliTests/PortraitFeedContinuationTests.swift#L811)，未改生产布局。 |

最终回归使用本轮获准的 iPhone Duo（iOS 27.1）模拟器，Release 构建成功，Debug 15 套关联单元测试 242/242 通过，详情与评论横滑、短滑防误触及全局返回 UI 测试 1/1 通过。重复轮次不计入最终用例数。当前[预热等待预算](../bili/Sources/Utilities/PlaybackEnvironment.swift#L663)固定为零，非零等待后的校验仅作防护。未安装真机，未测首帧或内存收益。真机复核重点是快速滚动后返回、切集与切清晰度、正常历史续播。

## 第二轮实施结果

2026-12-26 · `main` · 2.2.4（1192）· 基线 `a1dcdfd4`

五个检查点合计修改 10 个生产文件，新增 225 行、删除 602 行，**净减 377 行**。另在三个测试文件中新增 91 行。未改依赖。

| 本地提交 | 共享实现 | 保留的差异 |
| --- | --- | --- |
| `b6732560` | [评论网格与缩略图布局](../bili/Sources/Features/VideoDetail/VideoDetailCommentNativeSharedComponents.swift#L19) | 主评论单图固定 132 pt，楼中楼和预取依旧受可用宽度限制。最多显示九张，预览可查看全部图片。 |
| `7f1932aa` | [本地续播判断](../bili/Sources/Features/VideoDetail/VideoDetailPlaybackRecoveryAndResume.swift#L469) | 同步快启可以转交云端查询。异步入口保留缓存和等待预算。 |
| `b9fda01f` | [选流与创建播放器](../bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift#L569) | 同步缓存命中不增加挂起点。异步预热返回后仍校验请求和选流身份。 |
| `397a5760` | [首页与每日精选的卡片菜单](../bili/Sources/Features/Home/HomeFeedNativeCollectionViewCells.swift#L1968) | 系统分享和屏蔽标题共用。手势、预览、辅助功能仍由各自宿主提供。 |
| `857f89ea` | [每日精选常看 UP 主排名](../bili/Sources/Features/DailyPicks/DailyPicksProfileSheet.swift#L786) | 保留两页的标题、关闭顺序与跳转回调。 |

**已验证**　通用 iOS 模拟器 arm64 Release 构建成功，Debug 应用、单元测试和 UI 测试目标编译成功。Mac 上独立运行 Swift 几何对照，0～10 张图 × 7 个宽度 × 6 种比例 × 2 种单图策略共 924 组，与原算法的矩形完全相同。另按代码片段对照本地续播分支、选流与调度顺序、菜单动作、系统分享和排名视图。

**待验证**　第二轮的 XCTest 和 UI 运行结果待补。优先跑评论图片与预取、云历史、启动调度、首页原生卡片、每日精选，再验证长按菜单、长名称和关闭后跳转。尚未真机验收，未测首帧或内存变化。

## 第三轮实施结果

2026-12-26 · `main` · 2.2.4（1202）· 基线 `d4edcd86`

| 本地提交 | 发现与处理 | 验证范围 |
| --- | --- | --- |
| `cc6ebb78` | [HLS 续传](../bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift)的两条路径共用缓冲和已发送字节计数。先记录已交付字节，再追加缓存。 | 截断、尾块和取消的独立检查。磁盘写满、真机切换 CDN 待测。 |
| `8aa8d508` | 从 [DanmakuService](../bili/Sources/Services/DanmakuService.swift) 拆出 Protobuf、听视频播放列表、空降助手模型、服务和本地检测。 | 排除导入、空行和 MARK 后 2,487 行按原顺序一致。分类与区间合并样例通过。 |
| `e62e4e7c` | [空降助手缓存](../bili/Sources/Services/SponsorBlockService.swift)满 64 条时更新不再清空缓存，新键只淘汰最早过期项。 | 两项测试修复前失败，修复后通过。 |
| `593cd79e` | [播放竞速](../bili/Sources/Services/BiliAPIClient+VideoPlayback.swift)在真实请求耗尽时取消诊断计时器，保留预算和仍在执行的后备请求。 | Mac 简化调度实验中，180 毫秒计时器下，单路失败约 188 → 2 毫秒，双路失败约 187 → 14 毫秒。较慢第二路仍可胜出。该数据仅反映模拟等待。 |
| `79ae6204` | [播放清晰度](../bili/Sources/Models/BiliPlaybackModels.swift)重复时取首个标签，合并时主响应优先。 | 覆盖重复标签、数组长度不一和主备合并。 |
| `932395db` | [收藏夹操作确认](../bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift)改为逐项检查，无需创建唯一键字典。 | 覆盖重复且一致、状态冲突、无关和缺失项。 |
| `af0d4d66` | [私信](../bili/Sources/Features/Mine/AccountMessageModels.swift)首次加载和增量刷新按序号合并，撤回优先。 | 两种撤回顺序与十种分页组合。完整解码和已读回执待测。 |
| `7695ba38` | [片段去重](../bili/Sources/Services/LocalSponsorBlockDetector.swift)在整数转换前处理越界时间，避免占用合法片段 ID。 | 超大正负值、无穷值和同 ID 的有效区间。 |
| `f702057f` | [回退候选](../bili/Sources/Services/BiliAPIClient+VideoPlayback.swift)按响应评分一次，直接胜出不评分。 | 简化媒体模型下 1,024 对新旧选择和交叉验证结果一致。 |
| `8faf105a` | [重试决策](../bili/Sources/Services/SponsorBlockService.swift)集中处理重试、切换和终止。 | 取消、超时、502、503、解码异常等策略测试通过。原有 URLProtocol 用例验证 HTML 404 切换、缓存和服务状态。 |

**验证范围**　通用 iOS Simulator arm64 的 Release 构建和 Debug 应用与测试目标编译成功。Mac 临时 SwiftPM 包抽取生产方法，结合模拟输入和项目测试执行 15 项检查，全部通过。未在设备上运行本轮 iOS 测试。优先补跑 HLSPlaybackTransferSchedulerTests、BiliAPIClientPlaybackStartupRaceTests、VideoDefaultQualitySelectionTests、VideoDetailTripleFavoriteSyncTests、AccountMessageModelsTests、CommentPhaseTwoEnhancementTests 与 SponsorBlock 两套新增测试。首帧、内存、真实网络和真机交互仍待测。

## 第四轮实施结果

2026-12-26 · `main` · 2.2.4（1209）· 基线 `1ae310fd`

| 提交 | 变化 | 验证 |
| --- | --- | --- |
| `d93a6cd0` | [回复树索引](../bili/Sources/Features/VideoDetail/VideoDetailCommentThreadNativeTableViewHost.swift)和列表均保留首次出现的回复。推荐入口已按 BVID 去重，未修改。 | 重叠页 101、102、101 对应两行。补充 UIKit 测试输入，运行待补。 |
| `b4b58182` | [楼中楼遍历](../bili/Sources/Features/VideoDetail/CommentReplyTreeAndNavigation.swift)改为显式栈，折叠时复用访问集合。 | 1,000 组随机树新旧结果一致，万层深链、环和孤立分支通过。Mac 优化编译、简化评论对象，3,000 个折叠分支共 6,000 条回复的一次构造约 34.2 → 1.4 毫秒。 |
| `25cb9867` | [测速调度](../bili/Sources/Services/PlaybackCDNProbeService.swift)取消后停止派发和回调。 | 模拟操作的预取消启动数 5 → 0，首次进度取消时回调数 5 → 1，未取消返回全部 15 个样本。 |
| `750ddde2` | 延时与吞吐混合排名使用同一评分，未测吞吐时带宽加分为零，得分按毫秒取整并固定同分顺序。 | 三条线路六种输入顺序，修复前有三个不同首选，修复后均选择 hw。 |
| `b275a9a9` | 复测、实时显示和局部测速共用合并方法，重复样本取最新结果。 | 保留未测线路，新旧样本同时有重复项时仍输出唯一列表。 |
| `8421b479` | [两个设置页](../bili/Sources/Features/Mine/MinePlaybackSettingsView.swift)共享自定义 Host 表单，保留原文案。 | 独立 UserDefaults 测试规范化、非法输入和清除，使用简化存储。 |
| `59ab5998` | 进行中的测速按网络、地址族与 Host 核对，旧结果不可覆盖新设置。持久化键格式不变。 | 模拟挂起后改变 Host、改变网络或取消，旧结果均未写回。重试写入一次。 |

**验证范围**　通用 iOS 模拟器 arm64 Release 构建和 Debug 应用与测试目标编译通过。Mac 临时包内 12 项测速检查通过，含混合排序、合并、取消和既有推荐稳定性用例。上表的树构造与请求数字来自受控实验。设备上仍需观察 UI、网络切换和实际帧耗时。优先运行 CommentPhaseThreeEnhancementTests、PhaseNineCommentRenderingAndTableOptimizationTests、PlaybackCDNSettingsProbeTests、PlaybackCDNRoutingAndThroughputTests 与 PlaybackCDNStickyRecommendationTests。

## 第五轮实施结果

2026-12-26 · `main` · 2.2.4（1219）· 基线 `54ae2666`

| 本地检查点 | 改动及证据 |
| --- | --- |
| `e24abfe4`、`81978998` | [视口测量](../bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift)只在主线程取窗口信息，网格、内容和滚动边距分别计算。八处回调的 32 条目标警告消除。五处同步布局各少查一次窗口。Mac 对照 6,912 组尺寸与安全区组合一致。 |
| `82cbfbdc` | [分页窗口](../bili/Sources/Utilities/FeedLoadAdmission.swift)只查尾部 4 或 6 项。5,454 组输入及合法索引与旧判断一致。移除仅测试调用的首页触发器，测试改为直接覆盖真实窗口。 |
| `448998d4` | 详情工具栏传递窗口尺寸、竖栏布尔值，保留 96 点宽度容差。Mac 覆盖临界尺寸和两种竖栏来源，未改根 TabBar 显隐控制。 |
| `cde5f63e`、`599d5ce0` | [首页推荐补全](../bili/Sources/Features/Home/HomeViewModel.swift)按批次 ID 校验写回与清理，记录分批实际变更。Mac 用延迟响应替身验证取消重试，旧请求无法清除新任务，补全后快照写入由 0 次恢复至 1 次。 |
| `02b80131`、`7a667932` | 纯布局常量和 HLS 策略不依赖主线程，移除共享 JSON 编解码器两处多余的 unsafe 标注。Mac 500 次并发编解码往返通过。 |
| `c52b68f5`、`622435ec` | [快照观察器](../bili/Sources/Utilities/RenderSnapshotObserver.swift)合并同轮发布，搜索、我的、直播、直播间与动态共用。动态保留 16 毫秒延迟，原有切换已取消旧任务。Mac 直接运行三项 Combine 测试，覆盖释放、无关状态与替换。 |

**验证范围**　通用 iOS 模拟器 arm64 Debug 测试目标编译和 Release 构建通过。Mac 临时包累计 31 项独立检查通过，其中有生产代码提取、测试替身及纯算法对照。尚未运行本轮 iOS 单元测试、UI 测试或真机验收。优先回归 AdaptiveLayoutAndPlayerIdentityTests、VideoStartupP0OptimizationTests、BiliAPIClientRequestContractTests 的首页推荐用例、RenderSnapshotObserverTests、LiveRoomPlaybackLifecycleTests。重点检查折叠与横屏切换、快速切页、冷启动恢复和直播间工具栏状态。

## 第六轮实施结果

2026-12-26 · `main` · 2.2.4（1236）· 基线 `a589de98`

十三个本地检查点合计修改 10 个生产文件（+553 / -499，净增 54 行）和 9 个测试文件（+720 / -13）。

| 本地检查点 | 改动及证据 |
| --- | --- |
| `d3d50111`、`dfca5f54` | [网页播放信息解析](../bili/Sources/Utilities/ResourceLoadingServices.swift)统一标记顺序、跨块重叠区与字节级 JSON 边界状态机，修复引号后紧跟组合字符误截断并去掉流式 `subdata` 拷贝。Mac 16 KiB 分块样本（510,057 B）标记查找约 2.2 → 0.28 ms，整页样本（96,021 B）提取约 1.08 → 0.20 ms。 |
| `58a646e2` | [共享网络请求合并](../bili/Sources/Utilities/ResourceLoadingServices.swift)改为原地增删等待者，新增只提升优先级，取消时避免创建中间数组。Mac 覆盖共享、三级优先级、中间取消与末位取消。 |
| `c6ae2aa5`、`e99e2328` | [图片加载队列](../bili/Sources/Utilities/RemoteImageServices.swift)在强刷替换普通读时转交全部等待者并继承可见优先级，取消后不再提交磁盘写入；原地移除取消等待者且仅在可见请求取消时检查是否降级为预取。Mac 300 组重叠请求及 300 组末位取消通过。 |
| `71464c16`、`8d8596fb`、`90d84b8f` | 新增共享 [DiskCacheFileIndex / DiskCacheDirectory](../bili/Sources/Utilities/DiskCacheFileIndex.swift)，统一图片与接口磁盘缓存的 `Date` 淘汰时间基准与外部目录清理后重建恢复；接口缓存过期/截断/缺失清理移至串行写入队列复核，避免旧读误删新写。 |
| `293ffe54` | [VideoRangeCache](../bili/Sources/Utilities/VideoRangeCache.swift) 接入共享 `DiskCacheFileIndex` 与 `DiskCacheDirectory`，统一 `Date` 淘汰时钟与备份排除、支持外部清目录后重建并清掉幽灵索引、缺失文件读取改由串行队列复核、合并同步与异步淘汰循环（净减 45 行）。Mac 4/4 检查通过。 |
| `12c8a714` | [LocalHLSCaches](../bili/Sources/Features/Player/LocalHLSCaches.swift) 中 `HLSRenditionCache` 与 `HLSBridgeRoutePlanCache` 补齐构建身份与等待者自身取消校验：单个等待者取消不再清掉仍在运行的共享任务，`removeAll` 后迟到的旧构建/救援构建不再覆盖替代构建或回写失效缓存及 `syncMirror`。新增 [LocalHLSCacheCancellationTests](../biliTests/LocalHLSCacheCancellationTests.swift)，Mac 3/3 场景通过。 |
| `6cbd78e6` | [LiveHLSSegmentPrefetchStore](../bili/Sources/Features/Live/LiveHLSLocalPrefetchProxy.swift) 增加 `generation` 代次隔离，`invalidateAll()` 后旧预取回调不再误扣新代次并发槽位，旧预取与在途 `fetchOrJoin` 不再将失效分片回填缓存。Mac 2/2 场景通过。 |
| `9022b894` | [LocalHLSProxyServer](../bili/Sources/Features/Player/LocalHLSProxyServer.swift) 活跃请求跟踪改为先预留后挂载的 `HLSActiveRequestRegistry`，移除取消后永久累积请求 ID 的 `finishedBeforeRegister`，并拦截启动到挂载窗口内的漏取消与快速完成残留。Mac 4/4 检查及 1,000 轮取消循环零泄漏通过。 |
| `7e510227` | [HLSRemoteRangeStreaming](../bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift) 统一 `isCancellationError`（含包装后的 `HLSBridgeRemoteFailure(.cancelled)`），`fetchSingleParallelPiece` 取消时立即终止不重试、不误记 `stalledURLs`；提取 `flushPendingChunk` 保证所有流式路径先记账清缓冲再追加缓存，消除缓存写失败二次发送字节并阻止取消时多余刷新。Mac 3/3 场景通过。 |

**验证范围**　通用 iOS 模拟器 arm64 Debug 测试目标编译和 Release 构建均成功（Build `1236`，核心改动文件 0 新增警告）。Mac 独立运行累计 63 项检查（Codex 第六轮 01–08 独立包 47 项 + 第六轮 09–13 独立校验 16 项及 1,000 轮取消循环）全部通过。经用户授权在 `iPhone Duo`（iOS 27.1）补跑第 2～6 轮全部 31 套优先 XCTest：第六轮 11 套 **141/141 全过**，第 2～5 轮其余 19 套 **331/331 全过**，`BiliAPIClientRequestContractTests` 中第五轮新增 2 条首页补全用例全过（176 通过，另暴露 8 项早于第一轮的历史契约漂移，零新增回归）。尚未真机验收。

## 第七轮实施结果

2026-12-26 · `main` · 2.2.4（1247）· 基线 `c3b4ca7c` · 本地提交，未推送

| 检查点 | 改动 | 验证结果 |
| --- | --- | --- |
| `6dc5572d` | 接口缓存从磁盘转入内存和解码对象时保留原始截止时间，受当前策略上限约束 | 第 299 秒转存，第 300 秒仍新鲜，第 301 秒只可兜底，第 3601 秒已失效。缓存及启动套件 18/18 |
| `e9ee056f` | 修复游客访问 UP 主空间仍携带登录 Cookie 和访问密钥的问题，统一资料上下文的凭据处理 | 空间及 UP 主 40/40。第六轮记录的 8 项异常中，此项确实涉及生产行为 |
| `7cf82ddd`、`92681d24` | 区分初载、刷新轮换和下播截止，固定 HTTP 评论错误测试的请求通道，显式验证 WBI 二次尝试 | 直播 7/7，对话与限流 3/3 |
| `beb0176c`、`a7e8a63d` | 让单路候选真正走到 280 ms 兜底截止时间，验证共享请求仍可继续。番剧检查同一视图的 CID 和布局变化，移除固定 80 pt 增高假设 | 请求契约套件 184/184 且结果包写入成功。保留现有起播策略和页面布局 |
| `1afad8cb`、`bed2a284` | HLS 请求、分片结果与路由计划取消不必要的主线程隔离。直播响应按值捕获，明确监听器生命周期与引导回调并发约束 | 调度测试 45 条隔离警告及三个源文件 12 条回调警告消除。两组测试分别通过 37 和 39 项，有重叠 |
| `4c0c722e` | 弹幕字形缓存改用弱前驱，解除链表节点之间的循环引用 | Mac 提取实际缓存，清空和直接销毁各 100 次，残留从各 100 次降至 0 次。Duo 弹幕测试 79/79 |
| `d312ff9a` | 校正共享端口的会话路径，校验一个会话停止后另一个仍可播放，未预取分片精确核对上游字节范围 | 本地回环代理集成 6/6，包含单 TCP 连接连续请求 |

**里程碑验证**　Build 1247 已通过通用 iOS 模拟器 arm64 Release 构建。iPhone Duo（iOS 27.1）合并执行本轮涉及的 17 个测试类或选定方法，结果包确认 337/337 通过。该结果仅覆盖所选范围。尚未在 RCe2027 验收。

### 第七轮后续实施结果

| 本地提交 | 改动与验证 |
| --- | --- |
| `81bfe41e` | 评论主列表、回复和对话的 gRPC 失败后，默认 HTTP 回退沿用游客匿名身份。模拟请求修复前共 9 项请求头断言失败，修复后 17 项评论契约测试通过 |
| `f6a76ff0` | 首屏缓存键包含播放账号、互动账号、凭据版本与游客状态。过期任务返回时重新检查身份，切换账号和跨排序失效等 199 项测试通过 |
| `586ba21d`、`60856d27` | API 清理入口去掉重复的同步磁盘删除和评论清空。缓存测试 19 项各跑三次通过。Foundation URLCache 的磁盘删除异步完成，立即读取仍可能命中，等待占用回落后 5/5 通过，未改变系统行为 |
| `6a8e8bc1` | DASH 测试将服务端地址顺序与按测速历史自动选择分开验证。资源及 CDN 测试 57/57 通过 |
| `7c4b03e2` | 合并首页可见卡片预加载预算，维持 Wi-Fi、蜂窝和保守环境的原有上限，消除 10 条隔离警告。首页、分页和预热测试 12/12 通过 |
| `3cd7feed` | 直播传输协议与具体实现统一并发隔离。状态队列按连接身份安装和清理心跳，停止通知只发一次。服务、渲染和生命周期 45/45 通过，重复停止再跑 10 次通过 |
| `af17f813` | 合并回归发现共享 URLCache 的占用变化会干扰磁盘测试。改用临时目录和零内存容量，确认条目实际写入并验证删除后读取为空。启动测试四次共 24/24，合并回归 468/468 |
| `140ba50e` | 评论媒体批次按值捕获，表情达到上限停止收集，空图片批次不等待预取。相关 44/44 项通过，消除 6 条并发捕获警告 |

**验证范围**　Build 1262 已通过通用 iOS 模拟器 arm64 Release 构建，在 iPhone Duo（iOS 27.1）合并运行 501 个选定用例，全部通过。各检查点的套件有重叠，不能将表内数字相加。真机播放、网络切换及内存峰值仍待验收。

### 第七轮收口实施结果（Build 1263 – 1273）

| 本地提交 | 改动与验证 |
| --- | --- |
| `350f55c0` | 音频会话失效或停用递增代次，后台迟到激活不再误标会话有效。Mac 模拟中断 7/7、iPhone Duo 音频及播放暂停 9/9 通过（Build 1263） |
| `5cc38988` | 播放器 `SendablePixelBufferBox` 与 `PlayerEnginePlaybackState` 标 `nonisolated`，`configureAudioSession` 改用实例代次替代可变局部捕获，`observeNotification` 回调内提取失败文案；同步适配共享回环代理 404/拒绝连接断言。Duo 5 套播放器测试 41/41 通过（Build 1265） |
| `e1e1f544` | 收敛纯值模型、字符串扩展（`nilIfEmpty`、`prefersCharacterWrappingForCJKText`）、布局/控件常量、`LibraryStore.readRaw` 与服务层闭包及 8 处多余 `await`。Duo 8 套关联测试 207/207 通过，21 个文件目标警告归零（Build 1266） |
| `89b1c0d6` | 4 处 `onGeometryChange` 复用 `AdaptiveGeometryInput` 将窗口读取移回 `@MainActor`；消除 7 处隐式强捕获；PiP KVO 改以 `ObjectIdentifier` 传递身份、AVKit 全屏过渡代理进入 `MainActor.assumeIsolated`；UIKitShell 观察者与 `dispatchMainSync` 隔离。Duo 5 套测试 99/99 通过，12 个文件 37 条告警归零（Build 1268） |
| `9903987e` | `DanmakuSyncBulletLayer` 初始化与 `DanmakuBoundedGlyphCache.State`、`DanmakuSharedTextGlyphCache.cache`、`sharedVIPGradient`、`UITestFixtureRootView` 完成并发隔离；修复 `DanmakuSynchronizedLayerTests` 未持有测试 `AVPlayer` 引发的异步预热偶发失效。Duo 弹幕 3 套 79/79 通过且同步层复跑 57/57 零抖动（Build 1270） |
| `adc6ae1d` | 新增 `BiliAPIResponseCacheEpoch` 拦截清理后迟到的三层响应写回与后台 SWR 回填；新增 `clearMemoryOnly()` 在内存警告与系统内存压力下释放 API 内存响应、解码对象、评论首屏、渐进式媒体分片、动态富文本及首页/详情静态内存缓存（完整保留磁盘 SWR 与用户选项）；评论首屏满容先淘汰过期项；同步表情缓存预算断言至 480。Duo 6 套缓存测试 86/86 通过（Build 1272） |
| Build 1273 收口 | `AppTab`、`VideoCompactListRow.MetadataStyle`、`DynamicTopUploaderStripItem` 标 `nonisolated` + `Sendable`，设置页 `Binding` 补 `@MainActor`，清理 `UploaderAccount` 4 处多余 `await`。全仓 Release 编译非弃用并发隔离告警彻底归零（**0 条**），通用模拟器 arm64 Release 构建通过，Duo 25 套核心回归 **459/459 全部通过** |

### 后续优化

1. ~~覆盖音频会话在后台激活时被中断的顺序，防止旧任务重新标记会话有效。~~（已完成，`350f55c0`）
2. ~~检查播放器回调中的可变捕获、通知跨隔离传递和视频恢复图像的所有权。用本地音视频样本复核暂停、恢复和释放。~~（已完成，`5cc38988`）
3. ~~继续检查静态缓存的内存占用与响应清理时序，保持磁盘格式和用户选项不变。~~（已完成，`adc6ae1d`；并顺带实现全仓 Swift 6 并发隔离告警归零）
4. 真机 `RCe2027` 集中验收起播、切集、弱网回退、图片滚动、后台音频中断与缓存恢复（`make device-install`）。

以下保留原审查依据与验收设计，历史行号对应 1177。

近期拆分已经缩小文件，但同一条规则仍要改多处。最直观的例子是评论单图宽度。主列表写死 132 pt，楼中楼和预取取 132 与可用宽度的较小值。再拆三个文件也无法决定窄屏应该用哪个值。

## 审查依据

| 范围 | 基线 | 如何解读 |
| --- | ---: | --- |
| bili/Sources | 218 个 Swift 文件，215,357 行 | 含注释、空行和 UI 测试夹具 |
| biliTests / biliUITests | 192 / 24 个 Swift 文件，72,173 / 5,293 行 | 文件数不能推断覆盖率 |
| 详情 / 播放器 | 51 / 38 个 Swift 文件 | 两者共占源码文件的 41%，优先审查交界处 |
| 最近 100 个触及源码的提交 | 相关推荐宿主 20 次、HLS 桥接引擎 15 次、首页视图及预载各 14 次 | 含搬迁和重构，仅表示改动频率 |

统计使用 Git 跟踪的 Swift 文件。以下命令在基线提交的工作树中复核规模和历史。重复段按逐行去除首尾空白、连续 12 行且合计超过 180 字符寻找候选，再向后延伸并人工核对。行数是相同片段长度，不能直接相加当作收益。

```sh
for dir in bili/Sources biliTests biliUITests; do
  git ls-files "$dir/*.swift" | wc -l
  git ls-files -z "$dir/*.swift" | xargs -0 wc -l | tail -1
done
git log -100 --format= --name-only 58a03f8b -- bili/Sources | sort | uniq -c | sort -rn | head
```

[开发记录](DEVELOPMENT_STATUS.md) 中 Build 1177 的关联测试为 129/131，涉及评论预览测试的历史失败。1173～1177 尚待真机集中验收。初始审查未重新运行测试、采集首帧耗时或内存数据。下文行号对应上述基线。

## 第一轮原始方案 · 建立可重复的验证

### 01　拆开评论预览测试的两个断言目标

- **证据**　[测试 523–630 行](../biliTests/CommentPhaseThreeEnhancementTests.swift#L523) 用同一个 URLProtocol 接收全部请求、返回同一份 JSON，并两次断言总请求数为 1。[预览入口](../bili/Sources/Features/VideoDetail/VideoDetailCommentStoreAndActions.swift#L1271) 请求第一页。[请求路由](../bili/Sources/Services/BiliAPIClient+Comments.swift#L1209) 在满足条件时先走 gRPC，普通首页请求失败后可退回 HTTP。一次预览允许产生多个传输请求。历史失败原因仍需逐路由复现。
- **改法**　先记录夹具收到的方法和路径，按测试隔离计数。固定会话条件，分别测 HTTP 直达、gRPC 失败后 HTTP 成功、请求取消。用可控的响应完成信号代替固定睡眠。保留 [Hydrator](../bili/Sources/Features/VideoDetail/CommentReplyTreeAndNavigation.swift#L156) 的同一 root 去重及 reset 测试。
- **验收**　两处回复数组均为 201、202、203，第二次触发无新增请求。回退场景分别断言每条路径的次数，取消时不回退。原测试套件连续三次通过。禁止仅把次数放宽为大于零或全局关闭 gRPC。

### 02　验证旧预取任务能否清掉新任务

[相关推荐宿主 1571–1615 行](../bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift#L1571) 取消时立即按 ID 移除任务，完成时又通过独立的主线程任务按 ID 清空。两个动作之间允许同一个 ID 重新入队。即使都在主线程执行，先后顺序仍有影响。

1. 用可暂停的图片加载替身启动 A，取消 A，同 ID 启动 B，再让 A 完成。分别覆盖单项取消和全部取消。
2. 断言 B 仍可取消，重复预取不会启动 C，B 结束后条目释放。若测试失败，为每次注册保存独立标识，只有标识仍匹配时才清理。保持既有缓存命中和保守播放模式分支。
3. 快速往返滚动相关推荐，返回上页再进入。记录同 ID 的启动、取消和结束顺序。避免用滚动体感判断是否解决。此项是静态推断，尚未证明会重复下载。

### 03　确认等待预热后仍属于当前播放请求

[播放应用入口](../bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift#L514) 等待历史记录及启动包。[预热函数](../bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift#L837) 等待后校验视频、CID、清晰度与导航状态，但返回类型为 Void。内部提前返回只会退出该函数，调用方仍会继续调度续播、更新播放器并设置 loaded。下游是否已拦截全部副作用需要验证。

| 暂停位置 | 等待期间的操作 | 恢复旧请求后应满足 |
| --- | --- | --- |
| 云历史查询 | 手动切换分集 | 新分集的选流、进度和错误状态不被覆盖 |
| 启动包预热 | 切换清晰度、退出详情、取消请求 | 不重建旧播放器，不为旧流安排首帧后任务 |
| 同视频同分集重试 | 第二次请求先完成 | 第一次完成不能覆盖第二次结果 |
| 零等待快速启动 | 无干扰 | 仍同步完成，续播进度仅消费一次 |

先用可控暂停点测试，若能复现，优先复用当前请求身份，在恢复后、写状态前校验。仅比较 CID 无法区分同分集重试。保留合法的历史分集重定向。修复与下面的代码合并分开提交，以便独立回退。

## 第二轮原始方案 · 每条业务规则只保留一份实现

按预计可减少的重复量排列。每行独立提交，优先完成前两项。行数估算仅用于排序。

| 类型 | 可合并的实现 | 变更边界和验收 |
| --- | --- | --- |
| shrink · 评论图片 | [主评论 364](../bili/Sources/Features/VideoDetail/VideoDetailCommentNativeTableViewCell.swift#L364) 与 [楼中楼 211](../bili/Sources/Features/VideoDetail/VideoDetailCommentThreadNativeLayoutAndCells.swift#L211) 有 59 行相同，[预取 1602](../bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift#L1602) 又推算一遍尺寸 | 提取无副作用的布局函数，输入可用宽度、图片比例和数量，输出容器尺寸和相对矩形。预取直接读矩形尺寸。先保留三方宽度策略，再单独决定窄宽是否统一。测试 0～10 张、120/132/320 pt、2x/3x、无效链接和末行不足三张。比对实际缩略图像素规格与预取请求，保留批次上限与去重。 |
| shrink · 选流与续播 | [选流 531、611](../bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift#L531) 重复 46 行，[续播 470、531](../bili/Sources/Features/VideoDetail/VideoDetailPlaybackRecoveryAndResume.swift#L470) 重复 39 行 | 分两次提交。先将本地历史判断收敛为继续、重定向、需查云端三种结果，再共享选流、空结果清理和日志。保留同步入口和异步等待的区别。覆盖手选分集、主副账号、隐身、空流、缓存命中，重跑 03。 |
| shrink · 首页菜单 | [SwiftUI 桥接 541](../bili/Sources/Features/Home/HomeFeedCards.swift#L541) 与 [UIKit 卡片 1984](../bili/Sources/Features/Home/HomeFeedNativeCollectionViewCells.swift#L1984) 有 39 行相同 | 先查两个入口的活跃调用点。均在用时共享菜单项构建，弹窗、预览和手势留在宿主。覆盖无 aid、无 UP、稍后再看权限、屏蔽确认及卡片复用后回调目标。 |
| shrink · 每日精选 | [偏好页 553](../bili/Sources/Features/DailyPicks/DailyPicksProfileSheet.swift#L553) 与 [周报 498](../bili/Sources/Features/DailyPicks/DailyPicksWeeklyReportSheet.swift#L498) 有 44 行相同 | 共享排名行，外层负责关闭和导航。验证前三名配色、关注标识、长名称和点击跳转。若需大量样式开关则保留两份。 |

**粗估**　以上四组生产代码合计净减约 150～220 行，新增测试另计，预计移除依赖 0 个。按重复段保留一份并扣除函数签名、参数和调用开销估算。验收看规则修改点和行为一致性。

## 第三轮原始方案 · 有证据再动高风险模块

- [HLS 分片 725、1143](../bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift#L725) 有 33 行相同，涉及写入、缓存追加、计数和看门狗。先覆盖截断、末块不足、写入异常、取消及切换 CDN 后续传。只有两条路径输出字节、缓存范围和失败顺序一致，才提取共同的缓冲区写入步骤。竞速策略保持独立。
- [DanmakuService 1681](../bili/Sources/Services/DanmakuService.swift#L1681) 起包含 SponsorBlock 模型、网络请求和本地识别。下次调整识别规则时按职责迁出，保留弹幕解析接口。用相同输入对照分类、区间合并和过滤结果。若仅为移动文件就要扩大内部可见性，推迟处理。
- [播放请求竞速](../bili/Sources/Services/BiliAPIClient+VideoPlayback.swift#L1807) 暂不重写。先用现有 BiliAPIClientPlaybackStartupRaceTests 固定胜出路由、取消与回退行为。只有测到额外请求或启动延迟，才调整竞速预算。

## 执行与回退

- 每项先记录基线、再做最小变更、跑对应测试，独立本地提交。若无法复现风险，保留有价值的回归测试并记录排除依据。无需为完成清单强行改生产逻辑。
- 评论优先跑 CommentPhaseThreeEnhancementTests、PhaseNineCommentRenderingAndTableOptimizationTests。播放优先跑 CloudHistoryStartupGateTests、StartupResumeSeekOwnershipTests、AVPlayerStartupPathOptimizationExperimentTests。首页和精选分别跑 HomeFeedNativeCollectionViewTests、DailyPicksTests，另补上表中缺少的场景。
- 后续编译新代码前同步递增六处 Build，按[缓存规范](build-cache.md)使用默认 iPhone 18 Pro Max（iOS 27.0）。按[真机流程](local-device-development.md)用 `make device-install` 集中验收。先留存 1177 真机基线，再对照候选版本。保持根 TabBar 现有控制权。
- 播放改动在同一设备、账号、网络与视频集上，冷启动和缓存命中各做至少 20 次，记录首帧中位数、P95、失败数及重复创建次数。建议将中位数或 P95 恶化超过 10% 作为复测触发线，非已有性能承诺。复测仍退化或出现串集、错位、漏取消时，回退对应提交并保留复现步骤。
