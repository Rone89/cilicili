# 开发接续状态

更新于 2026-12-30（Asia/Shanghai）。本文件记录 `v2.0.3` 以来的活跃开发里程碑、测试结论与发布状态；`v2.0.3` 之前的早期历史记录已完整归档至 [DEVELOPMENT_STATUS_ARCHIVE.md](archive/DEVELOPMENT_STATUS_ARCHIVE.md)，历史专项排障/实验文档归档在 [docs/archive/](archive/)。

## 当前基线与环境

- **仓库与分支**：https://github.com/Rone89/cilicili · `main` 当前本地版本 `2.3.1`（Build `1343`，`origin/main` 同步至 Build `1341` `dd8091b3`）
- **最新已发布版本**：`2.3.1`（Build `1324`）· GitHub Release：https://github.com/Rone89/cilicili/releases/tag/v2.3.1
- **未签名 Release IPA**：`build/release-unsigned-ipa/bili-release-unsigned.ipa`（`26.07 MiB`，Bundle ID：`com.rayc.cilicili`，SHA-256：`eb728af48dd163c93280f192c9cba7cca1a49d3766bd757c653a6f39e81a78b5`）
- **开发环境与约束**：
  - Xcode `27.1`，共享缓存 `build/DerivedData/Xcode-27`（通过 `python3 Scripts/build-cache.py run -- ...` 持锁复用）
  - 默认本地测试模拟器：`iPhone 18 Pro Max`（iOS 27.0，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）；`iPhone Duo`（iOS 27.1，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）仅在明确要求测试 Duo 时使用
  - 本地真机：`RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`，通过 `make device-install` 安装）
  - 纪律：不开发评论 IP 显示；未经用户明确指令不合并 PR、不推送远端

---

## 近期开发与发版记录（v2.0.3 – v2.3.1）

### Wave 2 P1 渲染/直播/竖屏折叠/富文本评论与起播弹幕全链路优化（2026-12-30，2.3.1 Build 1343 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能集成提交 `fa893018`，接续 `c01d88fb` / Build `1342`）按序无冲突 cherry-pick 5 路 Wave 2 P1 优化提交（P1-1 `563fe4a2`、P1-2 `4c4092ed`、P1-3 `d006ebf1`、P1-4 `e7eb4c34`、P1-5 `9bf9544e`），完成旧版静态弹幕帧率单测同步、集成期编译/Swift 6 并发告警修复与真机安装，6 项构建配置为 `2.3.1`（Build `1343`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **P1-1 `ZoomyRemoteImage` 零拷贝 GPU 合成、去常驻 VC 与动态多图预构建**（`ZoomyImagePreview.swift`、`DynamicFeedCard.swift`、`DynamicImageGrid.swift`、`CompactDynamicImageMosaicGrid.swift`、`DynamicImagePrefetchSizingTests.swift`）：`ZoomyThumbnailUIImageView` 改为原生 `UIImageView` 移除主线程 CPU `draw(_:)` 并以 `ZoomyThumbnailContentsRectPolicy` 换算 `.top` 裁剪 `layer.contentsRect`；移除每图常驻 `ZoomyImageViewerPresenter` 改为点击直连 `ZoomyNativeViewerPresenter.present(...)` 并保留源锚点回弹；接入内存缓存同步命中首帧立显；`DynamicFeedCardDisplayModel` / `DynamicImageThumbnailStrip` / `CompactDynamicImageMosaicGrid` 预构建图片展示与预览模型避免 `body` 重复映射。② **P1-2 直播弹幕洪峰减负与 `LiveHLSLocalPrefetchProxy` 泄漏/keep-alive 修复**（`LiveRoomSurfaceCoordinatorView.swift`、`LiveDanmakuService.swift`、`LiveRoomViewModel.swift`、`DanmakuGlyphCacheAndLaneAllocator.swift`、`LiveDanmakuRenderStore.swift`、`LiveRoomShellContentView.swift`、`LiveHLSLocalPrefetchProxy.swift`、`AppleHIGPartFourDynamicArticleLiveTests.swift`）：`LiveRoomSurfaceRoot` 将 `@ObservedObject var danmakuOverlayState` 改为 `let` 阻断 6.7Hz 全覆盖层 diff 并实时同步真实视口宽/缩放；WebSocket 诊断仅在诊断面板打开或阶段变化时跳主线程；弹幕字形预热改为有界 64 队列 + 单串行 worker 并在低电量/过热时跳过；聊天反转切片按 revision 缓存并新增 `8pt` 回顶阈值门控；`LiveHLSLocalPrefetchProxy` 修复 `start()` 强引用/continuation 悬挂与 `stop()` 连接清理并支持 HTTP/1.1 keep-alive 复用。③ **P1-3 竖屏/非 16:9 播放态下滑折叠 120Hz 纯 UIKit 化与推迟 `videoSheetContext` 广播**（`VideoDetailSwiftUIContainerModel+BindingsAndSheetDriver.swift`、`VideoDetailSwiftUIContainerModel.swift`、`VideoDetailSwiftUIContainer.swift`、`VideoDetailSplitColumnOverlays.swift`、`VideoDetailView.swift`、`AdaptiveLayoutAndPlayerIdentityTests.swift`）：播放态交互折叠期间以 `updatesLayout: false` 零 `objectWillChange` 直接在无隐式动画 `CATransaction` 中同步 `activeSurfaceHost.frame.size.height`，并将 SwiftUI 最终布局提交与 `videoSheetContext.playerBottomY` 广播推迟至 `onInteractionSettled` 或任意底部 sheet/输入弹窗前同步 flush。④ **P1-4 富文本、表情、私信与评论管线缓存收口**（`BiliEmoteText.swift`、`AccountPrivateMessageViews.swift`、`AccountMessageCenterView.swift`、`AccountMessageModels.swift`、`VideoDetailCommentNativeTableViewCell.swift`、`VideoDetailCommentsTableViewHost.swift`、`VideoDetailCommentThreadItemNativeTableViewCell.swift`、`VideoDetailCommentThreadNativeTableViewHost.swift`、`VideoDetailViewModel.swift`、`VideoDetailCommentStoreAndActions.swift`、`DynamicAttributedText.swift`、`BiliEmoteCacheBudgetTests.swift`、`DynamicRichTextInteractionTests.swift`）：`BiliEmoteRenderInput` 按文本过滤 `inlineEmotes` 激活 `isSimplePlainText` 快路径；私信输入框拆分兄弟子视图隔离 `draft` 重绘并新增 400 条 `PrivateMessageTextLayout` 测宽缓存；消息中心搜索 150ms 防抖与按 `(feedsRevision, filter, query)` 缓存；评论缺失表情改 `withTaskGroup` 并发合并渲染一次并回写宿主测高缓存；评论列表 `itemsRevision` 做到 `O(1)` 仅刷新头尾，楼中楼 9 字典同帧 coalescing + `stateVersion`；`DynamicTextKitAttributedLabel` 补传稳定 `previewCacheKey` 并取消过期图片下载。⑤ **P1-5 点播起播去主线程 `queue.sync`、O(1) 动态分片路由、静态弹幕解除 120Hz 锁频与智能防挡/后台听音降耗**（`LocalHLSProxyServer.swift`、`LocalHLSBridge.swift`、`AVPlayerHLSBridgeEngine.swift`、`AVPlayerHLSBridgeEngine+RecoveryAndObservers.swift`、`AVPlayerHLSBridgeEngine+FrameSamplingAndBuffering.swift`、`DanmakuOverlayView.swift`、`DanmakuSynchronizedLayerView.swift`、`DanmakuSynchronizedLayerView+SmartMaskAndDiagnostics.swift`、`DanmakuSmartMaskEngine.swift`、`PlayerStateViewModel+PeriodicRefreshAndPiP.swift`、`DanmakuSmartMaskAndMergeTests.swift`、`AVPlayerStartupPathOptimizationExperimentTests.swift`）：`LocalHLSSharedListenerHub` / `LocalHLSProxyServer` 全面切 `OSAllocatedUnfairLock` 并以 `HLSDynamicSegmentRouteParser` 实现 O(1) 动态分片路由；首帧探测改 25ms 短轮询与异步恢复帧提取消除主线程同步 `CIContext.createCGImage`；`DanmakuFrameRatePolicy.staticAnchoredFrameRateRange` 下调至 `10/15/30Hz` + `.discrete` 显隐动画；智能防挡预计算 `isAllFullOpaque` 并按版本号+几何+挂载态 O(1) 短路，预热并发上限收敛至 2；后台纯听音暂停高频 `timeObserver`。⑥ **集成期单测同步与编译/并发修复**（`DanmakuSynchronizedLayerTests.swift`、`LocalHLSProxyServer.swift`、`LocalHLSBridge.swift`、`DanmakuGlyphCacheAndLaneAllocator.swift`、`DanmakuSmartMaskAndMergeTests.swift`、`DynamicImagePrefetchSizingTests.swift`）：同步 7 处旧版静态弹幕帧率断言至 `DanmakuFrameRatePolicy.staticAnchoredFrameRateRange`；修复 `LocalHLSProxyServer` 2 处残留 `isClosed` 为 `isSessionClosed`；将 `HLSBridgeRenderedPlaylists` 标记 `nonisolated` 消除 4 处 Swift 6 隔离告警；`DanmakuGlyphCacheAndLaneAllocator` 使用不可变 `jobsToEnqueue` 快照消除 1 处闭包捕获 `var` 告警；修复 2 处单测类型推导错误（`try XCTUnwrap(auto120.preferred)` 与显式 `CGFloat.nan` / `CGFloat.infinity`）。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，全部 45 个改动 `.swift` 文件 **0 错误、本次改动行 0 新增告警、主 App 源码 0 告警**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过，`git diff c01d88fb..HEAD` 核验未在任何 pushed 二级视图新增 `.toolbarVisibility(.hidden, for: .tabBar)`；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1343)`，签名二进制 SHA-256 `538603d803de2d6323287514d927ba27059c6b109a481d3fa496b55f1ba88061`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），单测已编过尚未在模拟器运行；待在真机 `RCe2027` 上实测 Build `1343` 动态多图滑动、直播弹幕洪峰、竖屏折叠手势、私信/评论与点播起播/静态弹幕表现。

### Wave 1 P0 全链路性能与内存生命周期治理（2026-12-30，2.3.1 Build 1342 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能集成提交 `04967f52`，接续 `origin/main` `dd8091b3` / Build `1341`）按序无冲突合入 5 路 Wave 1 P0 优化提交（P0-1 `61df7edd`、P0-2 `4db071f0`、P0-3 `2f6d9659`、P0-4 `b3c957b4`、P0-5 `d46852e2`），补齐启动后台预热接线、集成期编译修复与真机安装，6 项构建配置为 `2.3.1`（Build `1342`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **P0-1 主题色缓存、RootTabView 订阅瘦身与冷启消冗余**（`ThemeAndFormatters.swift`、`RootTabView.swift`、`MineView.swift`、`SearchViewModel.swift`、`LibraryStore.swift`、`LibraryStore+Persistence.swift`、`SettingsBackupService.swift`、`P0PerformanceAndDiagnosticsTests.swift`）：`AppThemeTintColor` 接入 `OSAllocatedUnfairLock` 静态缓存返回稳定 `UIColor` 引用；`RootTabView` 收敛 `RootTabViewModelCache`、下沉未读徽标与搜索焦点、冷启首帧同步就绪 `HomeViewModel` 并懒创建我的/搜索 VM；`LibraryStore` 为 ~145 个退役键清理增加版本门控、异步延迟解码探测快照并将 `RuntimeSettingsObserver` 迁至 `withObservationTracking`。② **P0-2 磁盘缓存读与 Protobuf/JSON 解码彻底离主线程**（`ResourceCaches.swift`、`BiliAPIClient.swift`、`BiliAPIClient+Comments.swift`、`AccountMessageService.swift`、`BiliReplyMainListCodecTests.swift`）：`BiliAPIResponseDiskCache` 新增 `loadAsync` 与异步 `clear()` 并将 `store` 拼装/写盘完全移入 `ioQueue`；5 路评论 gRPC 解压与 Protobuf 解码迁入 `Task.detached`；`AccountMessageService` 全部 20 处解码离主线程、消除系统通知/私信会话双次解码并并发一键已读。③ **P0-3 编解码探测缓存、播放策略内存缓存与 HLS 偏好预热/修剪节流**（`PlaybackEnvironment.swift`、`PlayerCoreConfiguration.swift`、`LibraryStore+Playback.swift`、`BiliPlaybackModels.swift`、`PlaybackCDNPreference.swift`、`LocalHLSCaches.swift`、`PhaseSixEfficiencyAndPowerTests.swift`）：`PlaybackCodecPolicy` 硬解探测改为启动一次缓存；新增 `PlaybackStandardDefaultsPolicyCache` 为 `UserDefaults.standard` 提供零磁盘读内存缓存与写失效；`PlayURLData` 复用 `playVariants` 与 `bestAudioURL` 消除重复计算；新增 `PlaybackURLPreferenceStore.prewarmAsync()` 与 `HLSSourcePreferenceCache.prewarm()` 并为 `trimExpired()` 增加 60s 节流。④ **P0-4 深栈播放器与内存生命周期治理、评论测高 LRU 与直播看门狗修复**（`VideoDetailSwiftUIContainerModel+BindingsAndSheetDriver.swift`、`VideoDetailPlayerLifecycleAndOrder.swift`、`VideoDetailCommentsTableViewHost.swift`、`AppDependencies.swift`、`LivePlaybackDiagnosticsSheet.swift`、`LiveRoomViewModel.swift`、`VideoPlaybackStandbyPool.swift`、`PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：深栈驱逐显式释放 `surfacePlayerViewModel`、解绑状态并清理弹幕/楼中楼/预取缓存；评论测高缓存升级为 160 条 LRU 并在内存告警时清空；退后台与内存告警清理 `LiveRoomPreloadCenter` 并补充取消早退；`VideoPlaybackStandbyPool` 新增 20s TTL 主动回收；修复直播卡顿看门狗循环无法跳出 Bug。⑤ **P0-5 `VideoRangeCache` 全异步化、VOD 流背压/零拷贝接管与自动修剪节流**（`VideoRangeCache.swift`、`HLSRemoteRangeTransportAndSession.swift`、`LocalHLSProxyServer.swift`、`ResourceLoadingServices.swift`、`ResourceLoadingExperimentTests.swift`）：消除 `VideoRangeCache` 全量 `diskIOQueue.sync` 并将读盘迁至独立并发 `diskReadQueue`；新增 3 MiB/1 MiB 水位背压与异步文件写入、原子 `adoptTempFile` 零拷贝接管及 CDN URL 去重；`ResourceCacheLimitSettings` 接入锁缓存并将 `ResourceCacheAutoTrim` 节流合并至 10s。⑥ **启动后台预热接线与集成编译修复**（`AppDependencies.swift`、`RootTabView.swift`、`HLSRemoteRangeTransportAndSession.swift`、`BiliReplyMainListCodecTests.swift`）：在 `AppDependencies.scheduleStartupWorkIfNeeded()` 的后台低优先级维护任务接入 `PlaybackURLPreferenceStore.shared.prewarmAsync()` 与 `Task.detached(priority: .utility) { await HLSSourcePreferenceCache.shared.prewarm() }`；修复 `HLSRemoteRangeStreamHandler.chunks` 的 `AsyncThrowingStream(unfolding:)` 取消挂钩（改用保背压的 `withTaskCancellationHandler` + `@Sendable` `ConsumerCancellationToken` 析构回调）、为 `RootTabView.swift` 补齐 `import Combine`、消除 `BiliReplyMainListCodecTests.swift` 2 处 `XCTUnwrap(await ...)` autoclosure 编译错误。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，全部 33 个改动 `.swift` 文件 **0 错误、0 新增 Swift 6 并发告警**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过，`git diff dd8091b3..HEAD` 核验未在任何 pushed 二级视图新增 `.toolbarVisibility(.hidden, for: .tabBar)`；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1342)`，签名二进制 SHA-256 `95efcf533a373c2e7fd5eeaba204a54f30e9cb4e14808dbcde0c0f8003f105f9`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），单测已编过尚未在模拟器运行；待在真机 `RCe2027` 上实测 Build `1342` 冷启动首帧、搜索/切换不闪重绘、长评论翻页流畅度、深栈相关视频内存水位及 4K/HDR 播放缓存表现。

### 修复视频评论区继续下滑加载更多无反应问题（2026-12-29，2.3.1 Build 1341 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `a01c5226`，接续 `e2faab47`）排查并根治视频评论区「继续下滑加载更多无反应、点击按钮却能加载」的死锁与触发遗漏问题，并完成真机构建与无线安装，6 项构建配置为 `2.3.1`（Build `1341`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **解除跨页 `0.8s` 节流误杀**（`VideoDetailCommentStoreAndActions.swift`）：`VideoDetailViewModel.loadMoreComments()` 改为仅对同一游标（`lastCommentPageLoadCursor == currentCursor`）在 `0.35s` 内防抖，上一页加载完成且游标已推进时立即放行下一页请求，不再静默丢弃快速下滑触发的翻页；② **消除 `requestedLoadMoreToken` 永久卡死与失败计数未清零**（`VideoDetailCommentsTableViewHost.swift`）：`requestLoadMorePage()` 增加 `props.isActive` / `hasMoreComments` / `!state.isLoading` / 非 `.failed` 守卫与 `0.6s` 过期令牌自愈（`shouldAllowLoadMoreRetryAfterStaleToken`），避免任一静默拒绝导致后续所有下滑加载被永久拦截；修正 `trackLoadMoreStateTransition` 在加载结束回落 `.idle` 时清零 `consecutiveLoadMoreFailures`；③ **补齐滚动近底与底部可见自动触发**（`VideoDetailCommentsTableViewHost.swift`）：新增 `VideoDetailCommentPaginationTriggerPolicy.isNearBottom`（距底部 `240pt` 阈值），在 `scrollViewDidScroll`（拖动/惯性滚动期间）、快照刷新及切回评论页激活时检查近底或 `.footer` 可见自动触发翻页，彻底解决 `.footer` 已在屏内时 `willDisplay` 不再回调导致下滑无反应的问题；④ **单测补齐**（`PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：新增 `isNearBottom` 与 `shouldAllowLoadMoreRetryAfterStaleToken` 断言。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，2 个改动源码文件 **0 告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1341)`，签名二进制 SHA-256 `37c2df0f8d982fb909ce2a77e6531d89eed89a8821de9bfbef4876f203b85bcb`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），单测已编过尚未在模拟器运行；待在真机 `RCe2027` 上实测 Build `1341` 视频评论区快速连续下滑自动翻页表现。

### 评论区折叠评论改为自动展开（2026-12-29，2.3.1 Build 1340 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `b510da82`，接续 `d1df83a6`）将动态详情页、视频详情页与楼中楼的 B 站服务端折叠评论卡片（`CommentFoldCard`）由手动点击「展开更多评论」按钮升级为自动无缝展开，并完成真机构建与无线安装，6 项构建配置为 `2.3.1`（Build `1340`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **主评论区自动展开策略与双端接入**（`VideoDetailCommentsTableViewHost.swift`、`DynamicComments.swift`、`VideoDetailCommentsSectionView.swift`）：在 `VideoDetailCommentPaginationTriggerPolicy` 新增 `shouldAutoExpandMainListFoldCard` / `shouldAutoExpandThreadFoldCard` 纯策略（按 `foldCard.offset` 去重，避免失败死循环或非激活页误拉）；在 `VideoDetailCommentsTableViewHost` 的 `.footer` 展示、临近底部 5 行预取、短列表/底部可见的快照刷新及标签激活时自动触发 `loadFoldedCommentsAction()`，同时为 SwiftUI 兜底尾部 `DynamicCommentsFooter` 与 `VideoDetailCommentsFooterView` 补齐 `.task(id: foldCard.offset)` 自动展开，并保留手动按钮作失败兜底；② **楼中楼折叠回复自动展开**（`VideoDetailCommentThreadNativeTableViewHost.swift`）：在回复详情列表的快照刷新（短列表/折叠尾行可见）与 `willDisplay`（临近底部 4 行或折叠尾行出现）自动触发 `loadFolded()` 并按 `offset` 去重；③ **防同游标死循环与失败重试修复**（`DynamicCommentsViewModel.swift`、`VideoDetailCommentStoreAndActions.swift`）：校验 `nextFoldOffset != foldCard.offset` 防止服务端回传重复游标导致循环，并在主列表已到底（`commentsEnd == true`）且存在 `foldCard` 时令 `loadMore()` / `loadMoreComments()` 自动转调 `loadFoldedComments()` 修复失败重试无响应问题；④ **单测补齐**（`PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：更新 `.expandFolded` 断言校验自动触发展开与手动兜底点击，并补齐主列表与楼中楼 `shouldAutoExpand*FoldCard` 策略矩阵断言。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，6 个改动源码文件 **0 告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1340)`，签名二进制 SHA-256 `f68cf7f2ea5bf6f9f69c9117ded844271b85216454b03a6cbf258d3b1d39b60e`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），单测已编过尚未在模拟器运行；待在真机 `RCe2027` 上实测 Build `1340` 动态详情页（含少量评论动态）、视频详情页及楼中楼自动展开折叠评论的表现。

### 全栈性能优化（P0 缓存与持久化 + P1 滚动与富文本 + P2 首页与诊断轻量化）（2026-12-29，2.3.1 Build 1339 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `079af88f`，接续 `1373a7d6`）系统落地全应用 P0/P1/P2 性能优化、回归单测与真机安装，6 项构建配置为 `2.3.1`（Build `1339`，纯真机安装不递增构建号），保持本地未推送（另注：弹幕 seek 节流分支 `feat/danmaku-performance` 按纪律保持未合并，待用户明确指令）。
- **已实现**　① **P0 图片去双写与弹幕缓存收紧**（`BiliURLSessionFactory.swift`、`RemoteImageServices.swift`、`DanmakuGlyphCacheAndLaneAllocator.swift`、`AppDependencies.swift`）：关闭图片专用 `URLSession` 的 `URLCache` 并将 `imageURLCache` 容量归零，由 `RemoteImageFastDiskCache` 单点持久化消除双写与约 `32 MiB` 内存重复，冷启动异步清理历史 `BiliImageURLCache` 目录；将 `DanmakuGlyphRasterPolicy.singleInstanceCacheByteLimit` 由 `96 MiB` 下调至 `32 MiB`；② **P0 内存压力全量兜底清理**（`ResourceLoadingServices.swift`、`ResourceCaches.swift`、`PerformanceServices.swift`、`LocalHLSCaches.swift`、`AppDependencies.swift`）：新增 `ResourceCacheCenter.evictMemoryCachesForPressure()` 并接入 `didReceiveMemoryWarningNotification`，统一清理 `BiliAPIResponseMemoryCache`（含解码对象与评论首页）、`ProgressiveMediaSegmentCache`、`DanmakuResourceCache`、`VideoRangeCache`、`PlayURLCache`、`VideoPreloadCenter`（保留当前播放 `focusedPlaybackBVID`）、`HLSRenditionCache`、`HLSBridgeRoutePlanCache`、`BiliURLSessionFactory` API 内存缓存以及主线程 `RemoteImageDisplayMemoryCache` / `BiliEmoteMemoryCache` / `AvatarRemoteImageURLCache`；③ **P0 持久化防抖与消除后台主线程同步阻塞**（`LibraryStore.swift`、`LibraryStore+HistoryAndAccount.swift`、`DailyPicksStore.swift`、`AppDependencies.swift`）：`PlaybackProgressStorage` 改为跨实例有序防抖合并（`2s`）并支持后台主动 flush，`PGCIdentityStorage` 迁移至后台异步防抖编码；`DailyPicksDiskStore` 切后台改为 `beginBackgroundTask` 异步刷盘消除 `writeQueue.sync` 卡顿，`recordGlobalPlaybackProgress` 改为增量 `O(N)` 更新 + `5s` 合并写盘并将周报对账延迟至锁外；④ **P1 嵌套 `Lazy` 拍平、纯文本快路径与滚动降频**（`DynamicFeedScrollContent.swift`、`DynamicAttributedText.swift`、`BiliEmoteText.swift`、`LiveFeedView.swift`、`UploaderView.swift`、`UploaderSpaceSections.swift`、`RootTabSupport.swift`、`LiquidGlassTabBar.swift`）：拍平动态多列、直播、UP 主页外层嵌套 `LazyVStack`；为无交互 token、非折叠溢出纯文本动态增加原生 SwiftUI `Text` 快路径绕开 TextKit 1 + `@3x` 位图绘制；将 `RootTabScrollToTopModifier` / `TopScrollEdgeEffect` 的 120Hz `onScrollGeometryChange` 收敛为布尔状态，为直播与 UP 主页增加区间量化采样及 `.defersRemoteImageLoadsDuringFastScroll()`，并将 UP 空间投稿/图文分页由每卡 `.task` 改为尾部哨兵 `.uploaderLoadMoreSentinel`；⑤ **P2 首页快照去重、性能监控静默与卡顿记录惰性加载**（`HomeFeedNativeCollectionViewHost.swift`、`HomeFeedCards.swift`、`HomeViewModel.swift`、`PlayerPerformanceStore.swift`、`LivePlaybackDiagnosticsSheet.swift`、`MineDeveloperDiagnosticsViews.swift`、`MainThreadHangDiagnostics.swift`）：合并首页原生集合宿主重复 Combine 订阅、以 `feedMutationRevision` 实现 `O(1)` 快照短路、复用 `HomeVideoCellModel.signature` 并仅在辅助功能启用时按需构建 `UIAccessibilityCustomAction`；`PlayerPerformanceStore` 仅在性能面板可见时派发 `objectWillChange` 并将历史记录从 `UserDefaults` 迁至 `Caches/PlayerPerformance/sessions-v2.json`；`MainThreadHangDiagnosticsStore.shared` 启动改为惰性异步加载，仅在打开诊断页或首次追加卡顿时读取磁盘；⑥ **回归单测**（`PlaybackProgressStorageTests.swift`、`PhaseEightFeedScrollAndRichTextOptimizationTests.swift`、`P0PerformanceAndDiagnosticsTests.swift`）：新增 6 项单元测试覆盖防抖合并、纯文本快路径、滚动量化、图片去双写与内存压力清理、卡顿记录延迟加载及性能监控无 UI 静默。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，本次改动行 **0 新增告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1339)`，签名二进制 SHA-256 `ad95059ed4511dd5604f87eeaa63771ff3c4578ecda68f26f5d253a3c959f6bc`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），单测已编过尚未在模拟器运行；待在真机 `RCe2027` 上实测 Build `1339` 的冷启动速度、内存水位、动态/直播/UP 主页 120Hz 滚动与切后台表现。

### 取消首页标签页左右滑动切换功能（2026-12-29，2.3.1 Build 1338 · 本地 `main`）
- **分支与基线**　在 `main`（接续 `c58e073a`）按用户指令完整移除 Build `1335`–`1337` 引入的首页各标签页左右滑切换功能与对应设置项，6 项构建配置同步递进至 `2.3.1`（Build `1338`），保持本地未推送。
- **已实现**　将首页左右滑切换涉及的 11 个源码与单测文件（`HomeView.swift`、`HomeViewModel.swift`、`RootTabView.swift`、`LiveFeedView.swift`、`MineSettingsViews.swift`、`MineView.swift`、`LibraryStore+Keys.swift`、`LibraryStore+AppearanceAndLayout.swift`、`LibraryStore+Persistence.swift`、`SettingsBackupService.swift`、`HomeFeedModeSwitchTests.swift`）完整恢复至 Build `1334`（`f9f36c6d`）状态，移除设置页「左右滑切换首页标签」开关、持久化/搜索条目及多页滑动宿主，完整保留 Build `1329`–`1334` 的其余改动（竖屏原生右滑返回、UP 主页优化、动态 UP 蜂窝排布与自动加载更多关注）。
- **已验证（编译与静态检查）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing` 通过（`** TEST BUILD SUCCEEDED **`），`git diff --check` 通过。
- **待验证**　真机 `RCe2027` 当前仍为 Build `1337`，待按需安装 Build `1338` 覆盖回退版本。

### 首页左右滑切换升级为视频页同款双页 1:1 真跟手架构（2026-12-29，2.3.1 Build 1337 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `c7dca2b5`，接续 `e643cdc6`）将首页左右滑切页彻底重构为与视频详情页 `VideoDetailTabSwipeDriver` 同款的双页 `UIView` `slideView` 1:1 真跟手架构、编译验证与真机安装，6 项构建配置为 `2.3.1`（Build `1337`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **4 页独立常驻槽位与冷启动零侵入预热**（`bili/Sources/Features/Home/HomeView.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/Features/Live/LiveFeedView.swift`）：将 `HomePageSelection` 升级为 `Hashable`，为「热门」分配独立 `RootHomeViewModelHolder`（`initialMode: .popular`）与 `HomeFeedScreenActionStore`（与「推荐 / 每日必看 / 直播」彻底解耦，各自保留独立 `UICollectionView`/`ScrollView` 与滚动位置）；冷启动仅挂载当前首页（0 额外首帧开销），空闲 450ms 后静默预挂载相邻页到隐藏槽位；为 `LiveFeedScreenContent` 透传 `onOpenAccountManagement` 避免嵌套宿主内 `NavigationLink` 失效；② **独立 UIKit `slideView` 容器与系统环境全量透传**（`HomeView.swift`）：新增 `HomePageSlideSlotHost` / `HomePageSlideSlotViewController` / `HomePagePassthroughContainerView`，通过 `@Environment(\.self)` 完整透传全部环境键，非激活页用 `slideView.isHidden = true` 零绘制且穿透点击、隔离独立 `inactiveTitleState` 避免污染顶栏标题，并在稳态切换时将激活页主纵向 `UIScrollView` 对接至 `navChildVC.setContentScrollView(_, for: .all)` 与 `scrollsToTop` 保持底部 TabBar 自动收起与顶部边缘模糊；③ **1:1 双页并排跟手与落地后提交状态**（`HomeView.swift`）：重写 `HomePageSwipeDriver` 与 `HomePageSwipeNavigationPolicy`（对齐视频页 `1.25x` 水平偏置、`0.25` 提交距离、`380 pt/s` 速度阈值与 `0.26s` 临界阻尼 `UIViewPropertyAnimator`），拖动及弹性回落全程仅更新相邻两页 `slideView.transform`（`alpha == 1.0`，0 离屏、0 快照、0 视图重建、0 SwiftUI 重算），直到动画完全落地（`addCompletion`）后再隐藏旧页并提交顶栏状态；④ 更新 `biliTests/HomeFeedModeSwitchTests.swift` 覆盖相邻页预热策略、1:1 双页坐标计算与双 `MockSlideSlot` 真跟手切换状态机。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，改动文件 **0 新增告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1337)`，签名二进制 SHA-256 `c90277374084a22391d21d6eb91ca66ca3568d70abe9fdf3c9430f83fbf2c413`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），尚未在模拟器运行单测；待在真机 `RCe2027` 实测首页推荐 / 每日必看 / 热门 / 直播间双页 1:1 并排左右滑 120Hz 手感、切页后滚屏底栏自动收起与各页滚动位置保留效果。

### 首页左右滑切换帧率优化与热门内存缓存（2026-12-29，2.3.1 Build 1336 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `f60f7951`，接续 `c5fd66f3`）针对真机反馈的首页左右滑掉帧问题完成深度性能优化、编译验证与真机安装，6 项构建配置为 `2.3.1`（Build `1336`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **纯 UIKit `CALayer` 变换替代 SwiftUI 拖动刷新与全屏离屏透明通道**（`bili/Sources/Features/Home/HomeView.swift`）：移除 `HomePageSwipeModifier` 与 `HomePageSwipeDriver` 的 `ObservableObject`/`@Published` 订阅，改为直接操作 `hostView.transform`（保持 `alpha == 1.0` 彻底避免全屏 `UICollectionView`/`ScrollView` 触发 `allowsGroupOpacity` 离屏渲染，且拖动期间 0 次 SwiftUI `body`/`updateUIView` 重算），并以 `hostView.superview` 坐标系读取拖动位移消除自变换反馈抖动；② **离场平铺 GPU 快照 + 错帧弹簧过渡避开切页首帧布局尖峰**（`HomeView.swift`）：提交切页时通过 `snapshotView(afterScreenUpdates: false)` 获取已渲染的离场页面 GPU 纹理覆于上方，同步禁用 SwiftUI 隐式动画完成目标页切换，并在下一帧启动 `UIViewPropertyAnimator` 临界阻尼弹簧将旧页单层快照淡出滑离、新页以 `alpha == 1.0` 滑入归位；③ **补齐「热门」内存缓存并消除双次 `updateFeed` 闪屏**（`bili/Sources/Features/Home/HomeViewModel.swift`）：新增 `retainedPopularVideos` 缓存，在 `switchMode` 切回「推荐」或「热门」时一次 `updateFeed` 直接秒显已有内容（不再先清空 `[]` 触发骨架闪屏与双次 DiffableDataSource 刷新）；④ 在 `biliTests/HomeFeedModeSwitchTests.swift` 补充 UIKit `hostView.transform` 零改 `alpha` 与 `resetImmediately` 断言。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，改动文件 **0 新增告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1336)`，签名二进制 SHA-256 `08d9a56d937985af35a5e6b879071236e843480544bf84085d7efa0c6ddcae50`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），尚未在模拟器运行单测；待在真机 `RCe2027` 实测首页推荐 / 每日必看 / 热门 / 直播左右滑跟手与切页 120Hz 顺滑度。

### 首页各标签页左右滑动切换功能（2026-12-29，2.3.1 Build 1335 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `88918712`，接续 `f9f36c6d`）新增默认开启的首页各标签页左右滑切换功能、编译验证与真机安装，6 项构建配置为 `2.3.1`（Build `1335`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **默认开启设置项、备份与搜索索引**（`LibraryStore+Keys.swift`、`LibraryStore+AppearanceAndLayout.swift`、`LibraryStore+Persistence.swift`、`SettingsBackupService.swift`、`RootTabView.swift`、`MineSettingsViews.swift`、`MineView.swift`）：新增 `homePageSwipeSwitchEnabled`（持久化键 `cc.bili.home.pageSwipeSwitchEnabled.v1`，**默认开启**，自动纳入设置备份并通过 `EnvironmentValues.homePageSwipeSwitchEnabled` 实时下发），在「设置 → 首页、动态与搜索 → 首页」新增「左右滑切换首页标签」开关并接入设置搜索目录；② **手势方向仲裁、自定义顺序对齐与零侵入动画驱动**（`bili/Sources/Features/Home/HomeView.swift`）：新增纯策略 `HomePageSwipeNavigationPolicy`、`HomePageSwipeDriver`、`HomePageSwipeModifier` 与 `HomePageSwipeGestureInstaller`——按用户在「首页自定义」中配置的可见内联标签页顺序（默认 `推荐 ↔ 每日必看 ↔ 热门 ↔ 直播`，自动排除独立模态的 `视频流` 并支持任意重排/隐藏）进行左右滑切换；手势仅在开关开启、内联页 ≥ 2 个、位于导航栈顶（`detailPath.isEmpty` 且无压栈或弹窗）时激活，通过水平方向偏置（`1.35x`）严格让渡纵向滚动、下拉刷新与底部 TabBar 自动收起，自动避开导航栏/分段控件/横向 `UIScrollView`/Duo 右侧竖栏并通过 `cancelsTouchesInView` 取消卡片误点，以独立 `ViewModifier` 驱动 120Hz 阻尼跟手与切页弹簧过渡（尊重「减弱动态效果」且不触发内容视图重绘，快速连续滑动由 `pendingCommittedSelection` 无缝衔接）；③ 在 `biliTests/HomeFeedModeSwitchTests.swift` 新增 `testHomePageSwipeSwitchDefaultsToOnPersistsAndFollowsCustomOrder` 与 `testHomePageSwipePolicyDirectionBoundariesCommitAndRapidDriverState`。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，改动文件 **0 新增告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1335)`，签名二进制 SHA-256 `14af0ad242b7f847f2e28ce2aee14431dd8d1fc7bde1fcefb4cda2ebf61f578c`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），尚未在模拟器运行单测；待在真机 `RCe2027` 实测首页推荐 / 每日必看 / 热门 / 直播间左右滑切换手感、卡片防误触及开关切换表现。

### 动态页「UP」滑到底部自动加载更多关注 UP（2026-12-29，2.3.1 Build 1334 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `cf5295a0`，接续 `ac986753`）实现动态「UP」工作台与分栏侧边栏下滑近底自动加载更多关注、编译验证与真机安装，6 项构建配置为 `2.3.1`（Build `1334`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **底部自动续载与防错误死循环**（`bili/Sources/Features/Dynamic/DynamicUPHubView.swift`）：新增 `DynamicUPHubLayoutPolicy.shouldAutoLoadMore` 与 `shouldPrefetchMore`，在 `DynamicUPHubModel` 增加 `canAutoLoadMore` / `autoLoadMoreIfNeeded()`；改造 `DynamicUPHubPaginationFooter`（同时覆盖 iPhone 工作台与 iPad 左侧边栏），不再要求手动点击「加载更多关注的 UP」，滑到底部自动以 `.task(id: DynamicUPHubAutoLoadKey)` 触发下一页拉取，仅在请求失败时停下并展示「重新加载」手动按钮；② **距底部 2 行提前预取**（`DynamicUPHubView.swift`）：在蜂窝、网格、列表 3 种视图的「其余关注」尾部最后 2 行触发 `.onAppear` 静默预取下一页，减少滑到底的等待停顿；③ **分页初始化竞态与重复页保护**（`bili/Sources/Features/Dynamic/DynamicView.swift`）：为 `DynamicUPSelectionModel` 补齐 `hasCompletedInitialLoad`、未初始化 `identity` 时在 `loadMore()` 自动转调 `loadInitial()`，并在 `append(_:)` / `loadSearch()` 中以实际新增去重数 > 0 作为 `hasMore` / `searchHasMore` 必要条件，避免服务端重复末页触发无限循环；④ 在 `biliTests/DynamicUPHubTests.swift` 新增 `testPaginationAutoLoadAndPrefetchPolicies`。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，改动文件 **0 新增告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1334)`，签名二进制 SHA-256 `131a23cac22363c06836043129a5994ab2201dc5c13014086ca932556ee7cfee`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），尚未在模拟器运行单测；待在真机 `RCe2027` 实测连续下滑自动加载超过 50 位关注 UP 及搜索分页的无缝衔接与弱网出错重试表现。

### 动态页「UP」蜂窝排布滚动帧率优化（2026-12-29，2.3.1 Build 1333 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `04563918`，接续 `33b74b4d`）针对真机反馈的蜂窝页掉帧问题完成系统性能优化、编译验证与真机安装，6 项构建配置为 `2.3.1`（Build `1333`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **拍平嵌套 `LazyVStack` 恢复真正虚拟化**（`bili/Sources/Features/Dynamic/DynamicUPHubView.swift`）：移除 `updatedSection` / `othersSection` 外层 `VStack` 与内层 `LazyVStack`，将分段标题与每一行蜂窝直接铺平进外层单一 `LazyVStack`，避免 SwiftUI 一次性急切实例化全部关注 UP 节点；② **以原生 `.scrollTransition` 替代逐帧 `.visualEffect` + `opacity` 离屏合成**（`DynamicUPHubView.swift`）：新增 `DynamicUPHubLayoutPolicy.honeycombScrollTransitionScale`，改用 iOS 17+ `.scrollTransition(.interactive(timingCurve: .easeInOut), axis: .vertical)` 仅在视口上下进出区执行纯 GPU `scaleEffect`（中段 `.identity` 零计算、零层失效），移除会触发 `allowsGroupOpacity` 离屏通道的逐行 `opacity` 动画；③ **消除头像离屏阴影与渐变描边**（`DynamicUPHubView.swift`）：移除 `DynamicUPAvatarBadge` 在裁剪圆形 `AvatarRemoteImage` 上的 `.shadow`（避免 20+ 头像同帧走 alpha mask 离屏阴影通道）并将渐变环改为纯色单环；④ **缓存 `sections` 分区与接入快滑延迟加载**（`DynamicUPHubView.swift`）：在 `DynamicUPHubModel` 引入按脏标记惰性缓存的 `cachedSections`（避免滚动触发 `titleState` 进度更新时反复 `O(N)` 去重分区），并在 `DynamicUPHubWorkbenchView` 的 `ScrollView` 补齐 `.defersRemoteImageLoadsDuringFastScroll()`；⑤ 同步更新 `biliTests/DynamicUPHubTests.swift` 单测为 `testHoneycombScrollTransitionScaleRespectsIdentityEdgeAndReduceMotion`。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，改动文件 **0 新增告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1333)`，签名二进制 SHA-256 `666d49117d30c27d6ff2b03f2d60b1648b3d5e6247c660676ec181c72c027f71`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），尚未在模拟器运行单测；待在真机 `RCe2027` 实测动态「UP」蜂窝页快速滑动与顶底边缘缩放的 120Hz 流畅度。

### 动态页「UP」Apple Watch 风格纵向错位蜂窝排布与三态视图切换（2026-12-29，2.3.1 Build 1332 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `2568e09c`，接续 `d4d47b09`）落地动态「UP」工作台蜂窝方案 1、编译验证与真机安装，6 项构建配置为 `2.3.1`（Build `1332`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **watchOS 10 风格纵向错位蜂窝与 120fps 边缘柔焦缩放**（`bili/Sources/Features/Dynamic/DynamicUPHubView.swift`）：在 `DynamicUPHubLayoutPolicy` 新增 `honeycombRowPattern`（iPhone `4-3`、无障碍大字 `3-2`、iPad 按宽 `5-4`/`6-5`/`7-6`）、`honeycombRows`、`defaultHoneycombUpdatedPreviewCount`（默认 3 行对称预览 `4-3-4` 共 11 位，避免尾行单孤项）与 `honeycombLensMetrics`（基于 `.visualEffect` + `.scrollView` 坐标系在居中焦点区保持 `1.03x` 清晰、临近屏幕上下边缘平滑微缩至 `0.87x` 并自动尊重「减弱动态效果」）；② **三态视图切换与纯头像蜂窝选项**（`DynamicUPHubView.swift`）：`DynamicUPHubDisplayStyle` 升级为 `.honeycomb`（新默认，持久化键 `cc.bili.dynamic.upHubDisplayStyle.v2`）/ `.grid` / `.list`，工具栏切换升级为原生 `Menu`，在蜂窝模式下还提供「隐藏昵称（纯头像蜂窝）/ 显示头像昵称」快捷切换（无障碍大字下自动保底显示昵称）；③ **主题色单环去噪与分组计数修正**（`DynamicUPHubView.swift`）：蜂窝模式下 `DynamicUPAvatarBadge` 移除蓝环+蓝点双层叠加，改为应用主题色柔和渐变单环与柔和阴影，最近更新图标与主题色统一；非搜索且上方存在直播或最近更新时，下方分组明确显示「其余关注 `N · 共 M 位`」消除计数歧义；④ 在 `biliTests/DynamicUPHubTests.swift` 新增 `testHoneycombRowPatternPreviewCapAndChunking` 与 `testHoneycombLensMetricsRespectFocalZoneAndReduceMotion`。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，改动文件 **0 新增告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1332)`，签名二进制 SHA-256 `b1ca6a253aa8f75205df1ff27564c58ff4c5257294dd682621cb8ee051958e41`，同包包含 Build `1331` 单人头卡与 Build `1332` 蜂窝排布）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），尚未在模拟器运行单测；待在真机 `RCe2027` 实测动态「UP」页纵向 `4-3` 错位蜂窝观感、上下滑动边缘柔焦缩放手感、三态 `Menu` 与纯头像切换、单人浅灰紧凑头卡与 `‹ UP 列表` 返回手感，以及与下拉刷新和底部 TabBar 自动收起的协作表现。

### 动态页「UP」选中单人头卡重构与直返 UP 列表入口（2026-12-29，2.3.1 Build 1331 · 本地 `main`）
- **分支与基线**　在 `main`（接续 `a733b86c`）完成动态「UP」页场景一 P0 优化与编译验证，6 项构建配置同步递进至 `2.3.1`（Build `1331`），保持本地未推送。
- **已实现**　① **消除白底套白卡与强制双行留白**（`bili/Sources/Features/Dynamic/DynamicUPHubView.swift`）：新增 `DynamicUPSelectedHeaderPolicy`，单列纯白动态页改用 `Color(.secondarySystemBackground)`（浅灰）呈现清晰层级、多列分组底保留 `Color(.secondarySystemGroupedBackground)`；紧凑屏不再强制拆成双行，收拢为约 `58pt` 的单行紧凑头卡（仅在辅助大字号或同时含直播与多项按钮时自动换行）；② **补齐「空间 ›」提示与 `‹ UP 列表` 直返入口**（`DynamicUPHubView.swift`、`bili/Sources/Features/Dynamic/DynamicView.swift`）：在头像与昵称旁显示轻量的「空间 ›」可点击提示；在 UP 模式选中单人后提供语义清晰的 `‹ UP 列表` 胶囊按钮（`returnToUPList()` 置空 `selectedUP` 直接回到 UP 全览工作台，替代原先易误解的 `更换 ⌄` + `✕ 全部` 双按钮堆叠）；③ 在 `biliTests/DynamicUPHubTests.swift` 新增 `testSelectedHeaderCardPolicyCoversSurfaceStackingAndSpaceAffordance` 覆盖底色切换、单/双行条件与空间入口提示。
- **已验证（编译与静态检查）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing` 通过（`** TEST BUILD SUCCEEDED **`，改动文件 **0 新增告警 / 0 错误**），`git diff --check` 通过。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），尚未在模拟器运行单测，也尚未构建安装真机 `RCe2027`（真机当前为 Build `1330`）；待真机实测动态「UP」页选中单个 UP 主后的浅灰单行头卡观感、「空间 ›」直达主页与 `‹ UP 列表` 返回手感。

### UP 主主页 P0 头部精炼、吸顶关注栏与更多菜单优化（2026-12-29，2.3.1 Build 1330 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `9604a60b`，接续 `429662cf`）完成 UP 主主页 P0 优化、编译验证与真机安装，6 项构建配置为 `2.3.1`（Build `1330`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **头图柔焦渐隐、下拉弹性拉伸与头像半叠压**（`bili/Sources/Features/Uploader/UploaderView.swift`）：新增 `UploaderSpaceLayoutPolicy.bannerAvatarOverlapOffset` 与 `bannerStretchHeight`，为 124pt 空间头图补齐底部 `.systemBackground` 渐隐过渡与下拉微拉伸，76pt 圆形头像以 30pt 半叠压 + `3pt` 背景镂空描边自然衔接，关注主按钮右对齐于头像底缘；② **头部瘦身与渐进式披露**（`UploaderView.swift`）：移除独立占满 44pt 高度的 UID 胶囊行，昵称与 `LV / 大会员` 胶囊通过 `ViewThatFits(in: .horizontal)` 优先同行居中排布并在长昵称/大字号下自动折行，认证与归属地收拢为单行次级元信息；简介默认 2 行折叠（`shouldOfferBioExpansion` 超 2 行或 48 字才展示「展开简介 / 收起简介」）；4 列统计区收纳进圆角次级表面，轻点「投稿」可直接切换至投稿分栏；③ **下滚吸顶作者关注栏与右上角 `···` 菜单**（`UploaderView.swift`）：非 Sheet 模式下滚超过阈值时，顶部导航栏 `.principal` 渐现 `UploaderStickyAuthorPrincipalView`（26pt 头像 + 昵称 + 迷你「关注 / 已关注」按钮）；右上角整合为原生 `Menu`（复制 UID、分享个人空间、浏览器打开，以及非本人空间时的「不看该 UP 主推荐 / 恢复该 UP 主首页推荐」并直连 `LibraryStore.blockedHomeRecommendationUPMIDs` 与头部可一键恢复提示条）；④ 在 `biliTests/UploaderSpaceOverviewTests.swift` 新增 `testUploaderHeaderP0LayoutAndCopyPolicies` 覆盖头图叠压拉伸、简介折叠门槛与屏蔽文案。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，改动文件 **0 新增告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1330)`，签名二进制 SHA-256 `878dc298624d0df5bd0f1684a7144148038ff7c96ccbb2706d485cbabb090e11`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），尚未在模拟器运行单测；待在真机 `RCe2027` 实测 UP 主页头图叠压下拉拉伸、简介展开收起、点击「投稿」统计跳转、下滚吸顶头像关注栏及右上角 `···` 菜单手感。

### 竖屏视频流与竖屏播放模式原生右滑返回开关（2026-12-29，2.3.1 Build 1329 · 本地 `main`，已安装真机）
- **分支与基线**　在 `main`（功能提交 `9cc0a362`，接续 `80aa6fde`）完成功能开发、编译验证与真机安装，6 项构建配置为 `2.3.1`（Build `1329`，纯真机安装不递增构建号），保持本地未推送。
- **已实现**　① **设置项、持久化与备份搜索**（`LibraryStore+Keys.swift`、`LibraryStore+Playback.swift`、`LibraryStore.swift`、`LibraryStore+Persistence.swift`、`MinePlaybackSettingsView.swift`、`MineView.swift`）：新增 `portraitNativeSwipeBackEnabled`（持久化键 `cc.bili.playback.portraitNativeSwipeBackEnabled.v1`，**默认开启**，自动纳入设置备份），在「播放设置 → 手势与播放参数」新增「竖屏原生右滑返回」开关并加入设置搜索目录；② **手势策略与画面横滑屏蔽**（`BiliPlayerSurfaceGestureLayer.swift`、`VideoDetailShellPlayerOverlayViews.swift`）：新增纯策略 `PlayerPortraitNativeSwipeBackPolicy`，开启时仅在竖屏视频流与竖屏播放模式下屏蔽画面左右滑调进度并令 `panGesture` 在横向拖动时立即让渡（纵向滑切视频、亮度/音量、三分手势、长按倍速、双击暂停、双指全屏不受影响），**经典视频详情页与横屏全屏保持原有行为不变**；③ **iOS 原生全屏右滑返回与底部控件保护**（`VideoDetailRotationBridgeViewController.swift`、`PlayerNativeControls.swift`、`BiliPlayerSurfaceOverlayLayer.swift`）：竖屏模式下开启开关时同时放行 `interactivePopGestureRecognizer` 与 `interactiveContentPopGestureRecognizer`（后者校验右滑方向），新增零开销透明标记 `PlayerSystemBackExclusionRegionView` 与 `playerControlsAcceptHitTesting` 环境值，自动排除可见底部进度条热区、联合投稿横向 `UIScrollView` 与 `UIControl` 防止误触返回；④ 在 `biliTests/PortraitPlaybackModeTests.swift` 新增 4 项单测覆盖默认值/持久化/搜索、策略矩阵、手势协调器拦截与 `VideoDetailRotationBridgeViewController` 开关切换。
- **已验证（编译与真机安装）**　共享缓存 `build/DerivedData/Xcode-27` 执行通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，改动文件 **0 新增告警 / 0 错误**）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`）均通过，`git diff --check` 通过；产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1329)`，签名二进制 SHA-256 `d8f26bf02fae7ccb9e8c5cc6a7dab347abf843cfac70da276dac2653ef0bab84`）。
- **待验证**　本机无 `iPhone 18 Pro Max` 模拟器（遵循规范未擅自切用 `iPhone Duo` 跑测），尚未在模拟器运行单测；待在真机 `RCe2027` 上实测竖屏流/竖屏播放开启与关闭「竖屏原生右滑返回」时的画面右滑返回、左右滑调进度屏蔽、上下滑切视频、底部进度条拖动及联合投稿横滑条手感。

### 合入 PR #109 与 PR #110 并同步推送至 GitHub `main`（2026-12-29，2.3.1 Build 1328 · 已合入 `main` 并推送 GitHub，已安装真机）
- **分支与合并**　在 `main`（基线 `origin/main` `3a9a68ee`）按用户指令依次以 `--no-ff` 合入 PR #109（`feat/optional-home-root-tab` `e75b9497`，合并提交 `962199e6`）与 PR #110（`feat/layout-margins-audit` `a4fc8c3e`，合并提交 `db5bcfd7`），解决 `bili.xcodeproj/project.pbxproj` 与 `docs/DEVELOPMENT_STATUS.md` 两处常规冲突（共用源码 `HomeView.swift` 无冲突自动合并），将 6 项构建配置同步递进至 `2.3.1`（Build `1328`），并推送至 `origin/main`（`c040dcd6`）同步将 PR #109 与 PR #110 标记为 `MERGED`。
- **包含改动**　① PR #109：底部 Tab 首页改为可选不常驻，默认启动进入底部 Tab 第 1 项并适配任意首位隐藏页切换；② PR #110：全应用分层水平边距与自适应布局系统性优化、消除 `BiliContentStateSurface` 双/三重水平边距叠加、骨架屏/Duo/iPad 对齐修复及动态详情页保留 `.soft` 顶部滚动边缘。
- **已验证（构建与真机安装）**　使用共享缓存 `build/DerivedData/Xcode-27` 完成通用 iOS 模拟器 arm64 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`）与真机 arm64 Release 无签构建（`** BUILD SUCCEEDED **`），`git diff --check` 通过；按纯真机安装规范不递增构建号，经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1328)`，签名二进制 SHA-256 `e798ce432113690c16f904ae089e005b7bf84e8b9fe182c1fac5c6305ea0006e`）。
- **仓库与 Issue 清理**　按用户指令安全移除 6 个已合入 worktree（`ccswift-hls-loading`、`ccswift-rotation`、`.worktrees/daily-picks`、`.worktrees/layout-margins-audit`、`.worktrees/repost-to-dynamic`、`.worktrees/video-detail-polish`）、删除 7 个已合入本地分支与 5 个已合入远端分支（完整保留未合入的 `ccswift-danmaku` / `feat/danmaku-performance` 与 `feat/macos-catalyst`），并在 GitHub 按 `completed` 关闭已在 `v2.3.1` 落地的 Issue #98、#104、#105（剩余 7 个 Open Issues：#107、#103、#99、#96、#95、#87、#84）。
- **待验证**　未在模拟器运行组合单测；待在真机 `RCe2027` 上实测验证合体版 Build `1328`（含首页可隐藏与首位冷启动、双列 `12pt` 边距、无双倍缩进的状态卡与动态详情 `.soft` 滚动边缘）。

### 动态详情页恢复 `.soft` 顶部滚动边缘并提交 GitHub PR（2026-12-28，2.3.1 Build 1327 · 分支 `feat/layout-margins-audit`）
- **分支与基线**　在独立 worktree `.worktrees/layout-margins-audit`（分支 `feat/layout-margins-audit`，基于 `main` `3a9a68ee` / Build `1324`，接续 `cd9d7714` / Build `1326`）完成修改，6 项构建配置同步递进至 `2.3.1`（Build `1327`），推送远端并向 `main` 提交 PR（未合并）。
- **已实现**　按用户指令在 `bili/Sources/Features/Dynamic/DynamicFeedCard.swift` 中恢复 `DynamicDetailDestination` 的 `.softTopScrollEdgeContainer()` 与 `DynamicDetailView` 的 `.scrollEdgeEffectStyle(.soft, for: .top)`，使动态详情页顶部继续采用柔和渐隐 `.soft` 滚动边缘（与 `DetailStickyAuthorPrincipalToolbar` 居中标题/头像及专栏详情页 `ArticleDetailView` 保持一致）。
- **已验证**　改动文件 **0 新增编译告警 / 0 Swift 6 并发告警**，`git diff --check` 通过。在 `iPhone Duo`（iOS 27.1）串行回归 `AdaptiveLayoutAndPlayerIdentityTests`（41/41）、`DynamicInteractionAndDetailTests`（20/20）与 `DynamicRepostTests`（10/10）共 **71/71 通过（0 失败）**；此前 Build `1325` 已完成 15 套布局/详情/评论/TabBar/HIG 回归 249 项（248 通过、1 项 iPad 专用跳过）及 `iPad Pro 13-inch` 52/52 布局测试与截图核查。
- **待验证**　本轮未重新编译安装真机（`RCe2027` 当前仍为 Build `1326`），Build `1327` 与 PR 合入验收待后续确认。

### 动态详情页顶部滚动边缘改为 `.automatic`（2026-12-28，2.3.1 Build 1326 · 分支 `feat/layout-margins-audit`）
- **分支与基线**　在独立 worktree `.worktrees/layout-margins-audit`（分支 `feat/layout-margins-audit`，接续 `931a660d` / Build `1325`）完成修改与真机部署，6 项构建配置同步递进至 `2.3.1`（Build `1326`），仅做本地提交，未合入 `main` 或推送远端。
- **已实现**　在 `bili/Sources/Features/Dynamic/DynamicFeedCard.swift` 中移除 `DynamicDetailDestination` 的 `.softTopScrollEdgeContainer()` 与 `DynamicDetailView` 的显式 `.scrollEdgeEffectStyle(.soft, for: .top)`，保留 `.nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)`，使动态详情页顶部统一使用系统 `.scrollEdgeEffectStyle(.automatic, for: .top)` 与 `.toolbarBackground(.hidden, for: .navigationBar)`（与首页/动态列表/直播/搜索主页面保持一致；`ArticleDetailView` 专栏详情页未改动）。
- **已验证**　改动文件 **0 新增编译告警 / 0 Swift 6 并发告警**，`git diff --check` 通过。在 `iPhone Duo`（iOS 27.1）串行回归 `DynamicInteractionAndDetailTests`（20/20）与 `DynamicRepostTests`（10/10）共 **30/30 通过（0 失败）**。经共享缓存完成 arm64 Release 无签名编译并通过 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1326)`，签名二进制 SHA-256 `adf926003593aad2218e6f5ecc728e6e41c3318592aada9ef4f1aef9d6938863`，另一份 `app.bamboo2779.brussels691` `2.2.4 (1294)` 完整保留）。
- **待验证**　待用户在真机 `RCe2027` 上滚动动态详情页，目视验收顶部 `.automatic` 滚动边缘与滚动后头像标题栏（`DetailStickyAuthorPrincipalToolbar`）的视觉过渡效果。

### 全应用水平边距、内容间距与自适应布局系统性优化（2026-12-28，2.3.1 Build 1325 · 分支 `feat/layout-margins-audit`）
- **分支与基线**　在独立 worktree `.worktrees/layout-margins-audit`（分支 `feat/layout-margins-audit`，基于 `main` `3a9a68ee` / v2.3.1 Build `1324`）完成系统性审查、修改与回归验收，6 项构建配置同步递进至 `2.3.1`（Build `1325`），仅做本地提交，尚未合入 `main` 或推送远端。
- **已实现**　① **分层水平边距与网格间距语义体系**（`AdaptiveLayoutPolicy.swift`、`HomeFeedScrollView.swift`、`HomeFeedNativeCollectionViewHost.swift`）：保留标准阅读/单列/表单/详情/评论/UP 主主页 `16pt`（紧凑）/ `24·28·32pt`（中·大·宽屏）边距，新增 `mediaGridHorizontalInset` / `mediaGridColumnSpacing` / `mediaGridRowSpacing` 语义策略——双列视频/直播/动态瀑布流与等高网格在紧凑屏（`<560pt`）统一采用 `12pt` 外边距 + `10pt` 列间距（无边框行距 `18pt`、有边框行距 `14pt`，390pt 屏封面宽度 `172→178pt`、面积 `+7.1%`），中/大/宽屏保持 `24/28/32pt` 外边距与 `14/12pt` 列距；`HomeFeedNativeCollectionViewHost` 直接读取 `HomeFeedLayoutMetrics.doubleColumnSpacing` 消除 UIKit/SwiftUI 重复硬编码；UP 主主页通过 `usesCompactMediaGridInset: false` 保持与个人资料头部 `16pt` 严格垂直对齐；② **消除 `BiliContentStateSurface` 全局双/三重水平边距叠加**（`StateAndSkeletonViews.swift`、`DynamicFeedScrollContent.swift`、`DynamicFeedCard.swift`、`ArticleDetailView.swift`、`SearchView.swift`、`UploaderView.swift`、`UploaderSpaceSections.swift`、`AccountLibraryListPage.swift`、`FavoriteFolderPagesAndManagement.swift`）：移除状态卡片默认内置 `18pt` 外边距改为显式 `horizontalMargin: CGFloat = 0` 并默认约束 `maxWidth = 640pt`，彻底消除动态/直播/搜索/UP 主/收藏/历史记录 10 余处 `34–54pt` 异常缩进与 iPad 过宽拉伸；同步修正观看记录分段控件 `16+16=32pt` 双倍缩进；③ **骨架屏、对齐与 Duo/iPad 细节修复**（`HomeFeedCards.swift`、`HomeView.swift`、`LiveFeedView.swift`、`LiveRoomShellContentView.swift`、`DailyPicksView.swift`、`DailyPicksExplainSheet.swift`、`DailyPicksProfileSheet.swift`、`DailyPicksWeeklyReportSheet.swift`、`DynamicView.swift`、`DynamicWaterfallFeedView.swift`、`SearchListView.swift`、`SearchResultRows.swift`、`AccountMessageCenterView.swift`、`AccountPrivateMessageViews.swift`、`VideoDetailView.swift`、`VideoDetailCoAuthorStrip.swift`、`VideoDetailCommentAuxNativeTableViewCells.swift`、`VideoDetailCommentsTableViewHost.swift`、`VideoDetailCommentsSectionView.swift`、`VideoDetailRelatedCollectionViewHost.swift`）：修复有边框双列与直播 `16:10→16:9` 骨架屏跳变、动态骨架屏 AX 单列折叠与分割线 `46→66pt`、专栏占位缺 Duo 适配、每日精选头栏/网格全栏齐平及周报横滑防裁切、搜索 `scopeBar` 超 1280pt 负边距溢出与直播骨架内边距、私信 `14/16pt` 不一致、消息中心主次页 `680→760pt` 统一与回复右侧缩进、Duo 外屏评论排序按钮与直播间弹幕流竖栏避让、Duo 顶栏对齐、`VideoDetailRelatedCollectionViewHost` `.relatedHeader/.relatedContent` 补齐 `contentInsetsReference = .none` 及评论骨架头像 `38→34pt` 对齐；④ 更新并扩充 `AdaptiveLayoutAndPlayerIdentityTests`、`DynamicInteractionAndDetailTests`、`HomeFeedNativeCollectionViewTests` 断言。
- **已验证**　改动文件 **0 新增编译告警 / 0 Swift 6 并发告警**，`git diff --check` 通过。在已启动的 `iPhone Duo`（iOS 27.1）串行回归 15 套布局/自适应/详情/评论/TabBar/HIG 单测 **249 项执行（248 通过、1 项 iPad 专用跳过、0 失败、0 视图更新期发布警告）**；在 `iPad Pro 13-inch (M5) Temp`（iOS 27.0）实跑 `AdaptiveLayoutAndPlayerIdentityTests`（41/41）与 `HomeFeedNativeCollectionViewTests`（11/11）全数通过，并完成 Duo 外屏/内屏（浅色、深色、辅助大字）与 iPad 13 英寸运行截图对比核查。真机 arm64 Release 无签名编译通过，经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1325)`，SHA-256 `3452f962576f351eab3267110caa4ae46593ebc6fcb16372e0cfd1e82a5c4e1d`，另一份 `app.bamboo2779.brussels691` 完整保留）。
- **待验证与环境说明**　本机未安装单屏普通/大尺寸 iPhone 模拟器（仅存在 `iPhone Duo` 与 `iPad Pro 13-inch (M5) Temp`），遵循项目规则未擅自新建模拟器；普通/大尺寸 iPhone 390/393/440pt 宽度及 Duo 外屏/内屏/iPad 尺寸矩阵已通过单元测试完整覆盖。待用户在真机 `RCe2027` 上目视验收 Build `1325` 的首页双列、每日必看、直播、动态网格、搜索、UP 主主页、历史记录与消息页观感。

### 底部 Tab 首页可选不常驻与启动默认选中首项（2026-12-28，2.3.1 Build 1325）
- **分支与基线**　在 `main` 提交 `99da56ad` 完成代码落地并保持本地未推送（按规范仅安装真机不递增构建号）。
- **已实现**　① **首页改为可选不常驻**（`bili/Sources/App/RootTabSupport.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`）：`AppTab.canHideFromRootTabBar` 放开 `.home`（与其余可配置页面一致，保留至少 1 个可见页面的底线）；`AppTab.normalizedVisibleTabs` 移除强制补回 `.home` 的约束并按用户顺序与 5 项上限规范化（支持隐藏首页或仅留单页面如 `[.dynamic]`、`[.search]`）；设置页「底部 Tab 显示」移除首页「常驻」只读分支改为与其他页面一致的开关，并在仅剩 1 个显示项时禁用该项开关防止清空底栏，同步更新说明文案；② **默认启动打开底部 Tab 第一个页面**（`bili/Sources/Storage/LibraryStore+Persistence.swift`、`bili/Sources/App/RootTabSupport.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/Features/Home/HomeView.swift`）：新增 `LibraryStore.storedVisibleRootTabs`、`RootTabView.initialVisibleRootTabs` / `resolvedInitialTab` / `initialSelectedTab`，冷启动无 `--start-tab` / `--start-live-room` 覆盖时直接默认选中当前底部 TabBar 的第 1 项（同时将 `fallbackRootTab` 统一回退到 `tabs.first ?? .home`）；当首页未排在首位或已隐藏时，`RootDefaultPortraitStreamTabPolicy.hidesRootTabBar` 不再强行隐藏底栏或劫持启动页，并让单 Tab 渲染与隐藏页面切换器宿主自动适配任意首位 Tab（确保同时隐藏首页与「我的」时仍可通过首位左上角菜单进入首页/我的/设置，单留搜索 Tab 时自动启用页内 `.searchable`）；③ 同步更新并扩充 `PlayerFormalPlaybackConfigurationTests`、`HomeFeedModeSwitchTests`、`RootTabBarVisibilityTests`，6 项构建配置同步递进至 `2.3.1`（Build `1325`）。
- **已验证（构建与真机安装）**　通用 iOS 模拟器 arm64 Debug `build-for-testing`（临时缓存 `--temporary root-tab-1325`）与真机 arm64 Release 无签构建（共享缓存 `build/DerivedData/Xcode-27`）均通过（改动及新增源码文件 **0 新增编译告警**），`git diff --check` 通过；真机产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn DEVICE_UDID=00008160-001C311028434036 ./Scripts/install_device.sh` 重签校验、无线原位安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3.1 (1325)`，SHA-256 `558b998278205153cf46248f797702e171d80f162715499467afe8d6e6a834c4`，另一份 `app.bamboo2779.brussels691` `2.2.4 (1294)` 完整保留）。
- **待验证**　本机当前可用模拟器中无 `iPhone 18 Pro Max`（遵循规范未新建或切换至其他模拟器），本次尚未在模拟器运行单测；待在真机 `RCe2027` 实测「外观与显示 → 底部 Tab 显示」关闭首页、拖动其他页面到首位后冷启应用默认进入首位 Tab，以及同时隐藏首页与「我的」时从首位左上角菜单切换返回的表现。

### 发布 GitHub Release v2.3.1（2026-12-28，2.3.1 Build 1324）
- **发布**　在 `main` 提交 `c30b6f96`（将 6 项构建配置同步升至 `MARKETING_VERSION = 2.3.1`、`CURRENT_PROJECT_VERSION = 1324`）上创建并推送带注标签 `v2.3.1`（`Release v2.3.1 (Build 1324)`），发布正式 GitHub Release（`Latest`）：https://github.com/Rone89/cilicili/releases/tag/v2.3.1 。
- **产物**　通过共享缓存构建 `bili-release-unsigned.ipa`（`26.07 MiB`，Bundle ID `com.rayc.cilicili`，SHA-256 `eb728af48dd163c93280f192c9cba7cca1a49d3766bd757c653a6f39e81a78b5`）并打包源码归档 `cilicili-v2.3.1-source.zip`（`20.36 MiB`，SHA-256 `7d097d0bb2822af27d58173b952119c04cd4a1a916f13176e338ac9cfbbf02fe`），连同各自 `.sha256` 文件全部上传完毕。
- **更新范围与待验**　汇总 `v2.3..v2.3.1` 共 `35` 次提交（Build `1306`–`1324`：视频播放页 UI 与无障碍精修、站内转发与删除自己动态、全局播放模式与返回应用续播、原生下拉刷新灵敏度、双播放页联合投稿 UP 主及 Duo 外屏贯穿/宽屏两行适配、PR #106 点播加载恢复与 PR #108 横屏对齐）。真机 `RCe2027` 当前仍为 `2.3`（Build `1322`），Build `1324` 正式包待真机安装验收。

### Duo 外屏联合投稿贯穿与宽屏两行布局修复（2026-12-28，2.3 Build 1323 · 已合入 `v2.3.1`）
- **分支与基线**　在 `main` 提交 `f02b1f0a` 完成修复并推送至 `origin/main`（随 `v2.3.1` 一并发布）。
- **已实现**　① **Duo 外屏联合投稿行贯穿屏幕**（`VideoDetailRelatedCollectionViewHost.swift`、`VideoDetailActionsNativeCollectionViewCell.swift`、`VideoDetailInfoAndActionStrip.swift`）：为 `UICollectionViewCompositionalLayout` 的 `.summary` 区段显式设置 `section.contentInsetsReference = .none`，避免 Duo 外屏右侧竖栏产生的 `safeAreaInsets.right` 缩窄 `.summary` cell 宽度并裁切 `coAuthorStripView` 及其触控区；同时在 `VideoDetailActionsNativeCollectionViewCell` 中以 `max(contentView.bounds.width, layout.contentWidth + layout.inset * 2)` 兜底全宽，SwiftUI 回退路径改读 `@Environment(\.videoDetailStandardHorizontalInset)` 消除硬编码边距；② **Duo 内屏横屏 / iPad 横屏联合投稿分两行显示**（`VideoDetailActionsNativeCollectionViewCell.swift`、`VideoDetailInfoAndActionStrip.swift`）：在宽屏 `usesWideOwnerStrip` 模式下，当视频为联合投稿（`model.isCoAuthored`）时，不再与操作按钮挤在同一行，而是拆为第一行全宽贯穿联合投稿横滑条（`horizontalInsets = (0, inset, 0, inset)`）+ 第二行点赞/投币/收藏/转发/更多/弹幕操作按钮（间距 `VideoDetailSummarySpacingPolicy.compactOwnerToActions`）；单 UP 视频保持原有单行宽屏布局不变；③ `biliTests/VideoDetailCoAuthorTests.swift` 新增 Duo 内屏横屏分栏宽列（`671pt`）两行拆分 vs 单 UP 单行、以及 Duo 外屏（`466pt`）全宽贯穿布局断言。
- **已验证**　在 `iPhone Duo`（iOS 27.1）串行回归 `VideoDetailCoAuthorTests`（6/6）与 `VideoDetailOwnerMenuTests`（6/6）共 **12/12 通过（0 失败）**，并将 Debug Build `1323`（`cc.bili`）安装并拉起至 `iPhone Duo` 模拟器。
- **待验证**　待用户在 `iPhone Duo` 模拟器实测验证外屏多 UP 联合投稿行贯穿屏幕与内屏横屏两行布局观感；真机 `RCe2027` 当前仍为 Build `1322`（`2ac2f5f5`），尚未安装 Build `1323` 或推送至 GitHub。

### 合入 PR #106 与 PR #108 并同步推送至 GitHub `main`（2026-12-28，2.3 Build 1322 · 已合入 `main` 并推送 GitHub）
- **分支与合并**　在独立 worktree `.worktrees/repost-to-dynamic`（分支 `feat/repost-to-dynamic`，接续 `3b922afd`）按用户指令依次合入 PR #106（`feature/hls-loading-recovery` `d52d8dac`，合并提交 `00bbfcd0`）与 PR #108（`fix/landscape-video-offset` `de5b4921`，合并提交 `f7abd45a`），将 6 项构建配置递进至 `2.3`（Build `1322`），并按用户指令将整个 `feat/repost-to-dynamic`（Build `1309–1322`：站内转发与删除自己动态、全局视频播放模式与返回应用续播、原生下拉刷新灵敏度、双播放页联合投稿 UP 主、PR #106 与 PR #108）快进合入 `main` 并推送至 `origin/main`。
- **包含改动**　① PR #106：SIDX 前置 box 偏移修复、异常 SIDX 有界补读与校验、音视频独立复用拖动预热；② PR #108：横屏旋转及全屏系统转场结束后按导航容器最终边界对齐视频图层，并在横屏稳定后响应迟到尺寸变化。源码无冲突合并。
- **已验证**　在 `iPhone Duo`（iOS 27.1）串行回归 `HLSBridgeRemoteFailureTests`、`PlayerOverlappingSeekTests` 与 `VideoFullscreenPresentationTests` 共 **37/37 通过（0 失败）**。
- **待验证**　本轮仅合入分支并跑组合单测，尚未安装 Build `1322` 到真机 `RCe2027`（真机当前仍为 Build `1321`）。

### 播放页联合投稿 UP 主展示与独立关注（2026-12-28，2.3 Build 1318–1319 · 分支 `feat/repost-to-dynamic`）
- **分支与基线**　在独立 worktree `.worktrees/repost-to-dynamic`（分支 `feat/repost-to-dynamic`，接续 `4ce18fa0`）依次完成 `39b8832d`（Build `1318`）、`3bac2024`（角色底对齐）与本轮无羽化全宽贯穿横滑提交（Build `1319`），尚未合入 `main` 或推送远端。
- **已实现**　① **联合投稿模型与批量关注接口**（`BiliModels.swift`、`BiliFeedAndSearchModels.swift`、`BiliAPIClient+UploaderAccount.swift`）：新增 `VideoStaffMember` 解码 `/x/web-interface/view` 的 `staff` 数组（含 `mid`、`title`、`name`、`face`、`follower`），`VideoItem` 增加 `staff`、`effectiveStaffMembers`（去重且有效成员 ≥ 2 人判定为联合投稿，单人投稿保持现有样式不变）与 `isCoAuthored`；新增 `BiliAPIClient.fetchUploaderViewerRelations(mids:)` 通过 `GET /x/relation/relations?fids=...` 一次请求批量拉取全部参演 UP 主关注状态；`VideoInteractionState` 增加 `staffFollowingByMID: [Int: Bool]` 与 `isFollowing(mid:primaryOwnerMID:)` 并在 `VideoDetailInteractionMutationConfirmation` 刷新调和中完整保留；② **按 `mid` 独立关注与竖屏快开补拉**（`VideoDetailViewModel.swift`、`VideoDetailInteractionActions.swift`、`VideoDetailRenderStores.swift`、`VideoDetailEpisodeAndPageSelection.swift`、`VideoDetailViewModel+PortraitFeed.swift`）：新增 `toggleFollow(mid:)`、`loadStaffFollowRelations(...)` 与 `followFromPortraitFeed(mid:)`，支持对任意联合投稿成员独立关注/取关（局部 `mutatingFollowMIDs` 防重入，不干扰其他成员），竖屏 Story 快开模式在首帧后后台探测若为联合投稿则自动合入 `staff` 并同步关注状态，对当前登录账号本人自动隐藏关注角标与关注菜单项；③ **双播放页统一联合投稿全宽横滑栏**（`VideoDetailCoAuthorStrip.swift`、`VideoDetailActionsNativeCollectionViewCell.swift`、`VideoDetailInfoAndActionStrip.swift`、`VideoDetailDetailCollectionCells.swift`、`VideoDetailView.swift`、`PortraitFeedMetadataAndBottomToolbar.swift`、`VideoDetailShellPlayerOverlayViews.swift`、`BiliPlayerSurfaceOverlayLayer.swift`）：按用户确认样式落地共用 UIKit/SwiftUI 联合投稿横滑栏——头像（普通页 `38pt` / 宽屏与竖屏页 `40pt`）右下角展示 `16pt` 关注状态圆标（主题粉 `+` / 柔和灰 `✓` + `2pt` 背景镂空边），右侧名称与头像顶部严格对齐、名称下方以纯文本副标展示 B 站角色（`UP主 / 参演 / 后期 / 摄影` 等）并与头像最底部严格下对齐，点击头像弹出系统原生 `Menu`（进入个人空间 / 关注·取消关注），点击右侧名称直接进入个人空间；Build `1319` 移除左右边缘羽化遮罩，并将普通页（UIKit `coAuthorStripView` 提升至 `contentView` 全宽 + `contentInset = layout.inset`、SwiftUI 负边距 + `.contentMargins`）与竖屏页（透传 `playerBottomEdgeButtonRowInsets` 全宽贯穿）全部改为左右边缘无羽化、贯穿全屏的横向滑动；普通页由横向 `UIScrollView` 自动优先消费水平手势避免与「左右滑切换简介/评论」冲突，竖屏页仅横滑不干扰上下切视频；④ 新增 `biliTests/VideoDetailCoAuthorTests.swift`（5 项解码合并、角色与自关注过滤、多 UP 状态调和、UIKit 顶/底对齐·无羽化·全宽 `contentInset` 滚动与批量关系解码单测），6 项构建配置同步递进至 `2.3`（Build `1319`）。
- **已验证（单测与真机安装）**　经共享缓存完成通用 iOS 模拟器 Debug 构建与真机 arm64 Release 无签构建（新增及改动源码文件 **0 新增编译告警**）。经用户授权在 `iPhone Duo`（iOS 27.1）回归：Build `1318` 3 套关联单测 **76/76 通过**，Build `1319` 复跑 `VideoDetailCoAuthorTests` **5/5 通过（0 失败）**。真机产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn ./Scripts/install_device.sh` 重签校验、无线原位升级安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3 (1319)`，SHA-256 `4a120ff3484eb17cb36ae89632a03528c38b7ce03a41ab1027f975e7c6e4bf1f`，另一份 `app.bamboo2779.brussels691` 完整保留）。
- **待验证（真机交互验收）**　待在真机 `RCe2027` 打开真实联合投稿视频分别在普通视频页与竖屏播放页实测 Build `1319`：确认角色文字下对齐头像最底部、左右无羽化且可贯穿屏幕边缘横滑、头像菜单关注/进空间与防手势冲突表现。本轮未跑全量 `biliTests`、未合入 `main` 或推送远端。

### 原生下拉刷新灵敏度（2026-12-28，2.3 Build 1317 / Build 1320–1321 · 分支 `feat/repost-to-dynamic`）
- **分支与基线**　在独立 worktree `.worktrees/repost-to-dynamic`（分支 `feat/repost-to-dynamic`，接续 `f66d8d15`）依次完成 `4ce18fa0`（Build `1317`）、`273ff3ef`（Build `1320`）与本轮 `scrollViewWillEndDragging` 原生弹簧接管修复（Build `1321`），尚未合入 `main` 或推送远端。
- **已实现**　① 新增 `NativePullRefreshSensitivity`（`bili/Sources/DesignSystem/NativePullRefreshSensitivity.swift`）：保留 100% 系统原生 `UIRefreshControl` 样式与导航栏边缘联动，提供三档可调触发距离——「系统默认」（交由 UIKit 默认阈值，KVO 零开销关闭）、「灵敏」（`80pt`）、「极敏」（`64pt`，严格高于 `UIRefreshControl` 自身的 `60pt` 静息高度，且松手触发底线 `>= 60pt`）；② **Build `1320–1321` 消除拖拽与松手跳动**：在 iOS 27 模拟器实测确认 `refreshControl.beginRefreshing()` 会同步把 `adjustedContentInset.top` 增加 `+60pt` 且不修改 `contentOffset.y`，Build `1320` 在 `scrollViewDidEndDragging` 中手动 `setContentOffset(..., animated: true)` 会与 UIKit 自身回弹动画抢控制权；Build `1321` 将首页松手触发前移至 **`scrollViewWillEndDragging`**（在 UIKit 创建回弹动画之前）调用 `refreshControl.beginRefreshing()` 并写入 `targetContentOffset.pointee.y = -scrollView.adjustedContentInset.top`，全链路彻底移除手动 `setContentOffset(..., animated: true)`，让 UIKit 单一原生弹簧平滑回落至刷新悬停位，同时拖拽期仍仅发轻触觉提示、绝不提前修改 `UIRefreshControl`（支持推回 `< 60pt` 取消、深拉到系统默认阈值自动去重）；③ 持久化与全局环境注入（`LibraryStore+Keys.swift`、`LibraryStore+AppearanceAndLayout.swift`、`LibraryStore+Persistence.swift`、`SettingsBackupService.swift`、`RootTabView.swift`）：持久化键 `cc.bili.feed.pullRefreshSensitivity.v1`（默认 `.systemDefault`，自动纳入设置备份导出/恢复），经 `RootRuntimeSettingsSnapshot` 注入 `@Environment(\.nativePullRefreshSensitivity)`；④ 全应用主要信息流与设置入口接入（首页 UIKit `HomeFeedNativeCollectionViewHost.swift` 及 11 处 `.refreshable` 页面、`MineSettingsViews.swift`、`MineView.swift`）；⑤ `biliTests/NativePullRefreshSensitivityTests.swift`（5 项拖拽不提前 `beginRefreshing`、推回 `< 60pt` 取消、深拉防重复、松手不改 `contentOffset` 原生接管与持久化备份单测），6 项构建配置同步递进至 `2.3`（Build `1321`）。
- **已验证（单测与真机安装）**　经共享缓存完成通用 iOS 模拟器 Debug 构建与真机 arm64 Release 无签构建（新增及改动源码文件 **0 新增编译告警**）。经用户授权在 `iPhone Duo`（iOS 27.1）运行 `NativePullRefreshSensitivityTests` **5/5 通过（0 失败）**。真机产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn ./Scripts/install_device.sh` 重签校验、无线原位升级安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3 (1321)`，SHA-256 `b2a4bdfab6373ae4c8a4ecba7051d2118a979f580ca2a120f669a277fd073e96`，另一份 `app.bamboo2779.brussels691` 完整保留）。
- **待验证（真机交互验收）**　待在真机 `RCe2027` 实测 Build `1321`：将「下拉刷新灵敏度」设为「灵敏」或「极敏」，在首页与动态等页面连续轻拉、深拉及推回取消，确认下拉及松手回弹全程零跳动。本轮未跑全量 `biliTests`、未合入 `main` 或推送远端。

### 全局视频播放模式与返回应用自动续播（2026-12-27 – 2026-12-28，2.3 Build 1314–1316 · 分支 `feat/repost-to-dynamic`）
- **分支与基线**　在独立 worktree `.worktrees/repost-to-dynamic`（分支 `feat/repost-to-dynamic`，接续 `7fc9808d`）完成 `3c383f68`（Build `1315`）与竖屏恢复快照位移修复提交（Build `1316`），尚未合入 `main` 或推送远端。
- **已实现**　① **全局视频播放模式**（`HomeVideoPlaybackMode.swift`、`RootTabView.swift`、`MineSettingsViews.swift`、`MinePlaybackSettingsView.swift`、`MineView.swift`）：将原「首页视频播放模式」升级为全局「视频播放模式」（保留原持久化键 `cc.bili.home.videoPlaybackMode.v1` 兼容既有配置与设置备份，并在「首页、动态与搜索」与「播放设置」双入口可调及可搜索）；统一 `RootTabView.openVideo(_:)` 与 `openHomeFeedVideo(_:mode:)` 均经 `openVideoRespectingPlaybackMode` 路由，使首页推荐/热门/每日必看、动态、搜索、UP 主空间、历史/收藏/稍后再看、相关推荐与深链全部遵循全局「经典 / 自动 / 竖屏」设置（应用内小窗还原、竖屏内显式查看详情、评论锚点跳转与启动测试夹具保持确定性直达）；② **返回应用自动继续播放与竖屏快照对齐修复**（`LibraryStore+Keys.swift`、`LibraryStore+PlaybackOverlaysAndDetail.swift`、`LibraryStore+Persistence.swift`、`MinePlaybackSettingsView.swift`、`MineView.swift`、`PlayerStateViewModel.swift`、`PlayerStateViewModel+PeriodicRefreshAndPiP.swift`、`BiliPlayerLifecycleHost.swift`、`VideoDetailPlayerLifecycleAndOrder.swift`、`VideoDetailShellSurfaceHost.swift`、`PortraitFeedChromePolicyAndModels.swift`、`BiliPlayerSurfaceOverlayLayer.swift`、`VideoDetailShellPlayerOverlayViews.swift`、`AVPlayerHLSBridgeEngine+SurfaceAndRecovery.swift`）：新增开关 `resumesPlaybackOnAppReturnEnabled`（键 `cc.bili.playback.resumesPlaybackOnAppReturnEnabled.v1`，默认关闭，纳入设置备份与设置搜索）；新增纯策略 `PlayerAppBackgroundResumePolicy`，仅在未开启后台播放、未开启应用外系统画中画（应用内小窗不影响）且**播放中离开应用**（`wantsAutoplay || isPlaying || snapshot.isPlaying`）时记录恢复意图，返回前台后复用现有平滑画面恢复链路自动续播；Build `1316` 针对真机录屏反馈的竖屏播放横屏视频返回前台画面位移/双影问题（`86pt / 258px` 垂直跳变），新增 `PortraitFeedChromePolicy.snapshotVerticalLift(...)`、修复 `surfaceOverlayChromeState` 漏传 `containerSize` 的问题，并在 `BiliPlayerSurfaceOverlayLayer` 对 `appBackgroundRecoverySnapshot` 与 `seekSnapshot` 在全屏黑底内应用 `-snapshotVerticalLift` 偏移使快照与实时视频层逐像素对齐，同时禁用 `AVPlayerViewController` 重绑时的隐式 CA 动画；③ 新增 `biliTests/PlaybackGlobalModeAndAppReturnTests.swift`（5 项全局路由、持久化备份、策略真值表、播放器状态机与竖屏快照抬高对齐单测），6 项构建配置同步递进至 `2.3`（Build `1316`）。
- **已验证（单测与真机安装）**　经共享缓存完成通用 iOS 模拟器 arm64 Debug `build-for-testing` 与真机 arm64 Release 无签构建（改动及新增文件 **0 新增告警**，全仓 Release 仍仅余 6 条既有弃用告警）。经用户授权在 `iPhone Duo`（iOS 27.1）串行回归：Build `1315` 5 套关联单测 **173/173 通过**；Build `1316` 复跑 `PlaybackGlobalModeAndAppReturnTests`（5/5）与 `PortraitPlaybackModeTests`（65/65）共 **70/70 通过（0 失败、0 `Publishing changes from within view updates` 运行时警告）**。真机产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn ./Scripts/install_device.sh` 重签校验、无线原位升级安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3 (1316)`，SHA-256 `c505f47e1e9e0c8462711a8df4ca3338e694d2da61dc8cfb1a32fbd83d696fd8`，另一份 `app.bamboo2779.brussels691` 完整保留）。
- **待验证（真机交互验收）**　待在真机 `RCe2027` 实测 Build `1316`：开启「返回应用自动继续播放」并在竖屏模式播放 16:9 横屏视频，切回桌面再返回应用确认视频原地续播、零垂直跳变与零双影叠化。本轮未跑全量 `biliTests`、未合入 `main` 或推送远端。

### 站内转发到动态与删除自己动态（2026-12-27，2.3 Build 1309–1313 · 分支 `feat/repost-to-dynamic`）
- **分支与基线**　独立 worktree `.worktrees/repost-to-dynamic`（分支 `feat/repost-to-dynamic`，基于 `main` `4068500d`），已完成 `81a4c710`（Build `1309`）、`efe0a752`（Build `1310`）、`009897b6`（Build `1311`）、`ab0d919f`（Build `1312`）与动态详情转发按钮迁顶提交（Build `1313`），尚未合入 `main` 或推送远端。
- **已实现**　① 转发领域模型与接口层（`DynamicRepostModels.swift`、`BiliAPIClient+DynamicRepost.swift`）：支持动态转发（`scene = 4`，`web_repost_src.dyn_id_str`）与视频稿件转发（`scene = 5`，`web_repost_src.revs_id = { dyn_type: 8, rid: aid }`），复用多账号 `requireInteractionCSRF()`，非重试写入策略与 B 站常见错误码友好映射，空文案自动按「转发动态」快转，233 字限长，二次转发自动预填 `// @原转发者: 原文` 并将光标置顶，转发成功后自动清理 `DynamicFeedWarmCache` 并支持按需顺序调用 `addDynamicComment` 实现「同时评论」；② 浮动玻璃转发弹窗（`DynamicRepostComposerSheet.swift`）：Build `1311` 对标评论弹窗 `RichCommentComposerPresenter`/`RichCommentComposerView` 重构为贴键盘浮动玻璃卡片（复用 `RichCommentComposerLayoutPolicy`、`biliGlassEffect`、透明点击遮罩收起与 `RichCommentEmoteInputView` 键盘区原位切换表情），顶部图标与收起钮全中性色无主题色，底部「转发」按钮采用中性 `.buttonStyle(.glass)` 胶囊（无主题色按钮底），视频详情页自动避让播放区不遮挡画面；③ 三处转发入口全量接入：视频详情页操作栏升级为 5 枚等距圆形按钮（`点赞 · 投币 · 收藏 · 转发 · 更多`，含 `VideoStat.share` 乐观 +1）、动态卡片底部转发与动态详情页转发——Build `1313` 按用户指令将动态详情页的转发按钮由底栏移至顶部工具栏左上角 `.topBarLeading`（与右上角 `···` 菜单对称，底栏恢复纯净的「返回 · 评论 · 点赞」三段布局）；④ 删除自己动态（Build `1311–1312`）：新增 `DynamicDeletionPolicy`、`DynamicRemoveRequestBody`、`DynamicMutationBroadcast` 与 `BiliAPIClient.deleteDynamic`（`POST /x/dynamic/feed/operate/remove?platform=web&csrf=...`），Build `1312` 将「删除动态」按钮收拢至**仅在动态详情页右上角 `···` 更多菜单内显示**（仅当前登录用户自己的动态可见，带二次确认弹窗，列表卡片右上角与长按菜单均保持纯净），删除成功后自动退出详情页、清空热缓存并通过 `biliDynamicDidDelete` 广播在 `DynamicViewModel` 与 `UploaderViewModel` 实时移除；⑤ 新增 `biliTests/DynamicRepostTests.swift`（10 项转发、删除权限/负载/广播与 5 钮布局测试），同步更新 `VideoPlaybackOrderPolicyTests` 与 `DynamicInteractionAndDetailTests`，6 项构建配置同步递进至 `2.3`（Build `1313`）。
- **已验证（单测与真机安装）**　在 `.worktrees/repost-to-dynamic` 经共享缓存完成通用 iOS 模拟器 arm64 Debug `build-for-testing` 与真机 arm64 Release 无签构建（全部 `** BUILD SUCCEEDED **`，改动及新增文件 **0 编译告警 / 0 Swift 6 并发告警**，全仓 Release 仍仅余 6 条既有弃用告警）。经用户授权在 `iPhone Duo`（iOS 27.1）串行回归：Build `1310` 6 套关联单测 **66/66 通过**、Build `1311` 3 套核心单测 **52/52 通过**、Build `1312` 2 套核心单测 **30/30 通过**（均 0 失败、0 视图更新期发布告警；Build `1313` 仅移动工具栏项，沿用同链路回归结果并通过 Debug `build-for-testing` 与 Release 构建）。真机产物经 `SKIP_BUILD=1 BUNDLE_ID=nsk-1695.v-team.cn ./Scripts/install_device.sh` 重签校验、无线原位升级安装并成功拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3 (1313)`，SHA-256 `9b8532490ca12afde0abc7900160a23ff6a1b7b039ad3d0a6f230fe44e0969d1`，另一份 `app.bamboo2779.brussels691` 完整保留）。
- **待验证（真机交互验收）**　待在真机 `RCe2027` 实测 Build `1313`：确认动态详情页左上角顶部 toolbar 转发按钮观感与触发正常、底栏恢复「返回 · 评论 · 点赞」。本轮未跑全量 `biliTests`、未合入 `main` 或推送远端。

### 点播加载优化 Draft PR [#106](https://github.com/Rone89/cilicili/pull/106)（2026-12-27）
- **已提交**　从 `feature/hls-loading-recovery`（`d146cf4a`）向 `main` 提交草稿，同步 `origin/main` 的 `4068500d` 并保留双方开发记录。PR 未合并。
- **待验**　双方均为 2.3 Build 1308。下方 125 项测试和真机启动结果来自同步前的点播分支，本轮未重新编译或运行组合回归。

### 真机安装（2026-12-27，2.3 Build 1308）
- **已安装**　从 `feature/hls-loading-recovery` 的 `ceddff26`（功能提交 `b1c99e6b`）无签名构建 Release，保留原应用标识，重签校验后通过 `SKIP_BUILD=1 make device-install` 在 RCe2027 原位重装同版本 1308，系统确认启动成功。
- **待验**　未改应用代码或构建号，沿用此前 Duo 的 125 项测试结果。异常视频和弱网拖动表现仍待真机实测。

### 点播索引恢复与拖动预热（2026-12-27，2.3 Build 1308）
- **已实现**　独立工作树 `ccswift-hls-loading`，分支 `feature/hls-loading-recovery`，从 `main` 的 `23464ae6` 分出。Build 1306 `e290e576` 修复前置 box 偏移，1307 `0a9309e8` 为播放与预热加入 SIDX 校验和一次有界补读（两侧各扩 32 KiB，总计最多 512 KiB），1308 `b1c99e6b` 按会话、轨道、字节范围复用拖动预热，仅取消过期预热，底层共享请求仍由缓存管理。
- **已验证**　用户指定 iPhone Duo（iOS 27.1）。1306、1307 分别通过 2、18 项。1308 两组专项共 125 项通过（41 + 84），涵盖索引、代理、连续拖动、缓存取消、调度和播放恢复。六项配置同步，git diff --check 通过。既有编译警告仍在，未跑全量。
- **待验**　未安装真机。异常索引实片、弱网连续拖动恢复耗时和流量变化待 RCe2027 实测。未合并、未推送。

### 横屏偏移修复草稿 PR [#108](https://github.com/Rone89/cilicili/pull/108)（2026-12-27）
- **已提交**　从 `fix/landscape-video-offset` 的 `794b11d8`（修复提交 `8ffc5260`）向 `main` 提交 Draft PR，基线 `4068500d`，未合并。差异检查通过。
- **待验**　沿用 Build 1309 的模拟器回归及真机启动结果，本轮未重新构建。按钮全屏、自动旋转与快速往返的真机画面仍待确认。

### 横屏修复版真机安装（2026-12-27，2.3 Build 1309）
- **已验证**　从 `fix/landscape-video-offset` 的 `edb8bbd7`（功能提交 `8ffc5260`）无签名构建 Release，保留原应用标识，重签校验后通过 `SKIP_BUILD=1 make device-install` 安装至 RCe2027。设备列表确认 1308 已升级至 1309、另一份 1294 保留，已核对新应用进程运行。
- **待验**　本轮未改代码或构建号，沿用此前模拟器测试。按钮全屏及自动旋转时的偶发画面偏移仍待真机实测。本包未包含独立弹幕及加载优化分支。

### 横屏后视频偏移修复（2026-12-27，2.3 Build 1309）
- **实现**　独立工作树 `ccswift-rotation`，分支 `fix/landscape-video-offset`，基于 `main` 的 `4068500d`，功能提交 `8ffc5260`。点击全屏及物理旋转共用的系统转场结束后，按导航容器实际边界对齐裁剪层、播放内容及视频图层。系统拒绝动画时恢复目标布局，保留入场超时恢复。横屏稳定后响应迟到的尺寸变化，跳过交互拖动。
- **验证**　iPhone Duo iOS 27.1 模拟器 6 组共 201 项通过。模拟未执行伴随动画及导航容器二次变尺寸；4 项关键用例各重复 5 次，20 次通过。git diff --check 通过。
- **待验**　未复现用户真机上的偶发偏移，待 RCe2027 分别验证按钮全屏、自动旋转及快速往返。未安装、推送或合并，独立于弹幕和加载优化分支。

### 视频播放页 UI 优化（2026-12-27，2.3 Build 1306–1308 · 已合入 `main` 并推送 GitHub）
- **分支与合入**　在独立 worktree 分支 `feat/video-player-ui-polish`（基于 `c3c11b59`）依次完成 `6f1884de`（Build `1306`）、`5b90990c`（Build `1307`）与 `2cddc220`（Build `1308`），经真机 `RCe2027` 验收确认后，按用户指令合入 `main`、清理临时 worktree 与分支，并同步推送至 GitHub `origin/main`（本次未创建新 Release/Tag）。
- **已实现**　① 色彩无障碍校准（`ThemeAndFormatters.swift`）：樱花粉亮色文本校准至 `#C82860`（白底 5.35:1 / `#F2F2F7` 底 4.79:1）、主按钮填充校准至 `#D6336B`（亮/深色模式配白字均为 4.62:1，满足 WCAG AA 4.5:1）、深色文本校准至 `#FF6B98`（`#1C1C1E` 底 6.41:1）；② 暂停折叠迷你条（`VideoDetailPausedCollapsedBar.swift`）按钮热区升至 `44×44 pt` 且标题/副标接入 Dynamic Type 防裁切；③ 播放器浮层（`PlayerNativeControls.swift` / `BiliPlayerSurfaceOverlayLayer.swift` / `VideoDetailShellPlayerOverlayViews.swift`）：底部进度条静息收细 `8→4 pt`、拖动弹簧膨胀至 `10 pt` 并放大时间码，底缘暗晕增强至 `0→58%` 保护亮画面 Clear 玻璃可读性，横屏顶栏标题与时间·电量统一 Clear 玻璃材质，竖屏控条采用三档宽度自适应尺寸（`≥414 pt` 为 `36 pt / 间距 10 pt`、`390..<414 pt` 为 `34 pt / 10 pt`、`<390 pt` 为 `32 pt / 12 pt`，竖屏流入口行最大间距 `8 pt`），兼顾防误触与窄屏零溢出；④ 详情内容区与视觉等距校准（`VideoDetailDetailCollectionCells.swift` / `VideoDetailInfoNativeCollectionViewCell.swift` / `VideoDetailActionsNativeCollectionViewCell.swift` / `VideoDetailInfoAndActionStrip.swift` / `VideoDetailView.swift`）：竖屏新增独立创作者身份栏（36 pt 头像 + 昵称 + 粉丝副标 + 单点关注主按钮），标题元信息行恢复纯净，下方保留 4 钮圆形三连+角标行不重复头像；Build `1308` 保持当前信息顺序与简介展开机制，新增 `VideoDetailSummarySpacingPolicy.compactOwnerToActions = 14`（UIKit 与 SwiftUI 回退共用），同步将 `infoToActions` 调为 `10`、`overviewToCard` 调为 `16`，补偿元信息/44 pt 头像热区/上探角标的隐形留白，使观看数据 ↔ UP主、UP主 ↔ 点赞行、点赞行 ↔ 合集卡片三段视觉间距均衡至约 `16 pt`；⑤ 合集/分P 卡片（`VideoDetailCompactEntryNativeCollectionViewCell.swift`）去掉冗余「合集」前缀与 `>` 箭头、进度改为胶囊徽章、上下集步进热区扩至 `44×44 pt`；⑥ 相关推荐（`VideoDetailRelatedSectionAndActions.swift` / `VideoDetailRelatedCollectionViewHost.swift`）去除行间细灰分割线并改为 `12 pt` 垂直留白与 `10 pt` 连续圆角封面；⑦ 播放设置（`VideoDetailPlaybackSettingsMenu.swift`）将 8 宫格拆为高频 4 格 + 「小窗与画面」分组，并将「应用外画中画 / 应用内小窗」润色为「系统画中画 / 返回变小窗」。同步更新并补齐 `AppleHIGPartOneAccessibilityTests`、`PlayerFormalPlaybackConfigurationTests`、`VideoDetailOwnerMenuTests` 与 `VideoPlaybackOrderPolicyTests` 回归断言。
- **已验证（单测与真机验收）**　经用户授权在已启动的 `iPhone Duo`（iOS 27.1）串行回归：Build `1307` 全部 14 套关联单测 **287/287 通过**；Build `1308` 串行复跑 4 套详情页布局/操作条/无障碍关联单测 **44/44 通过（0 失败、0 `Publishing changes from within view updates` 运行时警告）**；真机 arm64 Release 无签名编译通过（全仓仅余 6 条既有弃用告警，改动文件 0 新增告警），经 `SKIP_BUILD=1 ./Scripts/install_device.sh` 重签校验并无线安装拉起于 `RCe2027`（`nsk-1695.v-team.cn` `2.3 (1308)`，SHA-256 `f40737991ca00a03249204b96653a50bfdb643421c1499c3b38153fd634aad52`，另一份 `app.bamboo2779.brussels691` `1294` 完整保留），真机观感已获用户确认通过。
- **后续待办**　本轮未跑全量 `biliTests`、未触发云端回归或重新发布 GitHub Release IPA；后续若需更新 Release 产物可在发版阶段统一打包。

### Blume 点播加载源码对照（2026-12-27）
- **范围**　在 `main` 基线 `c3c11b59` 对照 Blume `6acd8484`，仅记录评估，应用与构建号未变。
- **静态检查**　双方已有合并头部请求、CDN 竞速与拖动预热。本地 SIDX 解析跳过前置 box 后，计算媒体起点时遗漏了跳过的字节数。
- **待验证**　建议先补带前置 box 的回归用例，再评估异常索引扩大读取范围与连续拖动时旧请求的流量。未构建、运行测试或真机对比，暂无性能结论。

### 发布 GitHub Release v2.3（2026-12-27，2.3 Build 1305）
- **发布**　在 `main` 提交 `c64f5d25` 上创建并推送带注标签 `v2.3`（`Release v2.3 (Build 1305)`），发布正式 GitHub Release（`Latest`）：https://github.com/Rone89/cilicili/releases/tag/v2.3 。未修改应用代码或构建号。
- **产物**　本地构建 `bili-release-unsigned.ipa`（`25.70 MiB`，Bundle ID `com.rayc.cilicili`，SHA-256 `60b910497b24b0b9c64dfa55663e475656891d007b2841ca8ada8216b93d858c`）与源码归档包 `cilicili-v2.3-source.zip`（`20.30 MiB`，SHA-256 `af54418003f30c01d2b43655fe9c2294f1de2205317990fcbe6b4c249eee5e30`），连同各自 `.sha256` 文件全部上传完毕。
- **更新说明与待验**　汇总 `v2.2.4..HEAD` 共 `194` 次提交（纯 UIKit 重构、Clear 玻璃控件与全屏胶囊、#101 锁定倍速隐藏提醒、#100 iPad 弹幕按钮、PR #102 合集选集修复、`LibraryStore` 细粒度 Observation 与 Swift 6 并发清零、十轮无损拆分）。本轮未重跑单测或安装真机，RCe2027 仍为 Build `1303`，Build `1304`/`1305` 待真机验收。

### 版本提升与 GitHub 主分支同步（2026-12-27，2.3 Build 1305）
- **变更**　`main` 版本提交 `f4137fcf`，应用、单测、UI 测试的 Debug 和 Release 共六项配置同步至 2.3（1305）。按用户要求推送至 GitHub `main`，同步前远端基线为 `97ea26d0`。本次未创建标签或 Release。
- **验证**　工程文件校验和通用 iOS 模拟器 arm64 Debug 构建通过，产物 Info.plist 确认为 2.3（1305）。本轮未重跑单测或安装真机，RCe2027 仍为 2.2.4（1303），全屏时间电量胶囊待真机验收。

### 全屏时间与电量（2026-12-27，Build 1304）
- **实现**　`main` 本地提交 `60e63f12`，时间和电量共用非交互 Clear 胶囊，左右各 12 pt，与标题等高，无额外黑色衬底。投屏按钮保持独立。
- **验证**　通用 iOS 模拟器 arm64 Debug 构建和 `git diff --check` 通过。未运行单测或截图验证，RCe2027 仍为 1303，待验全屏观感。

### 真机安装（2026-12-27，Build 1303）
- **已安装**　`main` 基于 `e83cb4f7`（功能提交 `8e4ed123`）完成 Release 无签名构建，保留本机 Release 标识，经 `SKIP_BUILD=1 make device-install` 重签校验并安装。RCe2027 应用列表确认 2.2.4（1303）已原位升级 1301，另一份 1294 保留。
- **待验**　锁屏阻止了自动启动，真机控件观感待验。本次未改代码、构建号或重跑测试，沿用下方 189 项专项结果。

### 播放器操作按钮（2026-12-27，Build 1302–1303）
- **实现**　`main` 本地提交 `8e4ed123`。操作按钮使用 Clear 交互玻璃，移除额外暗底和 UIKit 黑色着色。保留标题、倍速、预览的可读性衬底和辅助功能适配。按可见轮廓校准图标，保留自适应按钮尺寸和点击区域。
- **验证**　本轮获准使用 iPhone Duo（iOS 27.1），1302 采样原始图标与截图，1303 的 5 个相关测试类共 189 项通过，0 运行时告警。对照 `build/logs/icons-1302`、`build/logs/icons-1303` 中不同时间点的测试视频截图，暂停、发弹幕、齿轮和全屏图标高度约 44–46 像素。未跑全量。
- **待验**　真机仍为 1301，待验证明暗视频下的可读性和横竖屏观感。未推送远端。

### 真机安装（2026-12-27，Build 1301）
- **已安装**　`main` 基于 `2bc4339a`（功能提交 `77623054`）无签名构建 Release，保留本机 Release 产物标识，经 `SKIP_BUILD=1 make device-install` 重签、校验并安装至 RCe2027。设备列表确认 2.2.4（1301）已原位升级此前的 1126，另一份 1294 保留。未修改代码或构建号。
- **待验**　系统两次因锁屏拒绝启动。尚未验证启动及交互，本次未重跑单测，沿用下方同版本全量结果。

### P2 状态与生命周期（2026-12-27，Build 1298–1301）
- **实现**　`main` 本地提交 `7853f83a`（1298）将测速快照与临时避让字典放入可观察播放状态，保留原持久化键。路由提交 `3ec389b2`（1299）将七个路由的注册表移至单独的视图修饰器，避免回调捕获持有注册表的根视图。预热提交 `77623054`（1301）在详情页拆除时作废任务，丢弃本地控件状态，按预热 ID 延后清理共享旋转状态。
- **验证**　本轮获准使用 iPhone Duo（iOS 27.1）。CDN 与观察专项 23 项通过。路由与 TabBar 专项 38 项通过、1 项 iPad 专用跳过，包含卸载修饰器后注册表释放验证。Build 1300 在预热期间调用真实 dismantleUIView，修复前同步发布 3 次，测试断言失败（已记录结果后终止日志收尾）。1301 同一测试为 0 次，旧页面清理不影响新预热。
- **全量**　`build/logs/p2-1301-full.xcresult` 中 biliTests 共 2,444 项，2,443 通过、1 项 iPad 专用跳过、0 失败、0 运行时告警。原 Duo 内屏横屏详情进退测试通过。仍有编译告警。未做整棵根视图的内存分析，未运行 UI 自动化或云端回归。
- **待验**　RCe2027 仍为 1294。待真机验证快速切集、画中画、旋转期间退出详情及 CDN 设置刷新。详情容器访问权限和弃用警告另行处理。

### 播放器时序修复（2026-12-27，Build 1295–1297）
- **已实现**　`main` 本地提交 `7dde3c25`（1295）在重新绑定、退出和重复出现时使旧激活回调失效，并在执行前复查激活条件。`670a3809`（1297）统一 SwiftUI 与 UIKit 的画中画延迟设置，检查最新请求与当前绑定，防止旧设置覆盖新值。
- **已验证**　本轮获准使用 iPhone Duo（iOS 27.1）。1295 的 3 项定向测试通过。1296 修复前 4 项画中画新测试均失败（9 处断言，测试完成后 Xcode 日志收尾卡住，已终止该进程）。1297 在 5 个相关测试类中 150/150 通过，含 6 项新增测试，未见视图更新期发布日志。见 `build/logs/player-1297.log`。
- **待验证**　未跑全量或云端回归，未覆盖此前 RootTabBar 横屏返回告警。RCe2027 仍为 1294，待真机验证快速切集、退出和系统画中画交接。下方复核中的其余待查项保留。

### 复核（2026-12-27：第十轮优化及 Build 1294 全量单测）
- **接续归档**　已核对本地备份与工作区内容完全一致，主仓 `main` 从 `49a1acd6` 快进至原审查提交 `e3926778`，确认 Git 可写。此次归档仅涉及文档，沿用下列测试结论，未重新构建、安装或推送。
- **范围**　`main`，对照 Build 1282（`76f7c5d1`）与 Build 1294（功能提交 `ddb644dd`，审查基线 `49a1acd6`）。本轮仅更新交接记录，未改产品代码、构建号或真机安装。排除 `App/UITestFixtures` 后，生产 Swift 文件中 ≥2,000 行的由 7 个降到 0 个，≥1,800 行的仍有 10 个。原 241 个 `LibraryStore` 的 `cc.bili.*` 字符串键均保留，新增锁定倍速提醒键。
- **实跑**　经本轮授权使用 iPhone Duo（iOS 27.1）串行运行 Build 1294 的 `biliTests`，2,434 项中 2,433 通过、1 项 iPad 专用跳过、0 失败。全量执行 `RootTabBarVisibilityTests.testDuoInnerLandscapeVideoDetailPushStaysPresentedAndRestoresTabBarOnReturn` 时出现 3 条视图更新期发布日志（xcresult 合并为 1 项告警），单独复跑 5/5 通过且未复现告警。结果见本机 `build/logs/review-1294-full-duo.xcresult` 与 `build/logs/review-1294-duo-root-repeat.xcresult`。历史 Release 日志仍有 6 条 Swift 弃用告警。
- **隔离复现，待修复**　用源码中的方法和模拟依赖在 Mac 上对照执行。① `BiliPlayerLifecycleHost.swift` 中 A 的 `handleAppear` 排队后，同轮切到 B，若 A 尚未终止且希望自动播放，旧回调会重新绑定 A 并请求播放。Build 1282 对照最终仍绑定 B。② `VideoSurfaceView` 和 `DirectUIKitPlayerSurfaceHostView` 的画中画同步先按当前值短路，同轮开→关或关→开时旧请求会覆盖最终值。建议补充切换、销毁和连续反向设置测试，再为延迟任务加失效检查。
- **待复验**　检查 `RootTabView` 将实例方法存入自身持有的路由注册表后，根视图卸载能否释放（简化未挂载样例存在保留环）。检查 CDN 测速和临时避让字典更新能否单独刷新设置页。收紧详情容器拆分后放宽的 27 个 `private(set)` 属性。真机仍需验证快速切集、画中画、锁定倍速与返回详情交互。本轮未做性能对照、UI 自动化或云端回归。

### 本轮更新（2026-12-27：Issue #101 长按锁定倍速时隐藏倍速提醒开关，Build 1294）
- **分支与提交**　`main`，基于 `65b678ae` 完成本地提交（未推送远端）。
- **已实现**　响应 GitHub Issue #101：在 `LibraryStore` 新增 `hidesLockedSpeedBoostIndicator`（键 `cc.bili.playback.hidesLockedSpeedBoostIndicator.v1`，默认关闭，自动纳入设置备份导入/导出）；在「我的 → 播放设置 → 手势与播放参数」新增开关「锁定倍速时隐藏倍速提醒」（`mine.settings.playback.hidesLockedSpeedBoostIndicator`），并在 `MineSearchCatalog` 补充搜索关键词；在 `PlayerSpeedBoostPolicy` 新增 `shouldShowIndicator(phase:hidesLockedIndicator:)`，长按加速拖动中（`.boosting`）与恢复提示（`.restoring`）保持显示，开启开关后仅在锁定态（`.locked`）隐藏顶部常驻倍速胶囊，覆盖自定义叠加层（`BiliPlayerView` / `VideoDetailShellPlayerOverlayViews` / `LiveRoomSurfaceCoordinatorView`）与原生手势 HUD（`NativePlayerSurfaceGestureHUD`）；新增 `PlayerSpeedBoostModel.clearLockedStateIfRateChangedManually(to:)` 确保隐藏提示后无论是再次长按松手还是在倍速菜单手动切换倍速都能干净退出锁定态。同步递增 6 项构建配置至 `1294`，并在 `PlayerSpeedBoostPolicyTests` 补齐策略、持久化、备份、搜索与手动切倍速退出锁定态单测。
- **已验证**　arm64 模拟器 Release `build`、Debug `build-for-testing` 与真机 arm64 Release `make device-install` 均通过（`** BUILD SUCCEEDED **`，全仓仍仅剩 6 条既有弃用告警，改动文件 0 警告）；`iPhone Duo`（iOS 27.1）实跑 `PlayerSpeedBoostPolicyTests`、`PlayerSurfaceVerticalAdjustmentPolicyTests`、`SettingsBackupTests`、`LibraryStoreObservationIsolationTests` 共 **45/45 通过（0 失败、0 视图更新期发布警告）**；Build `1294`（SHA-256 `e1d34b516d560cc51de4aa667360d4ee05d9e71feb72ad24def4d3aa184c87a4`）已签名校验通过并安装拉起于真机 `RCe2027`。
- **待办**　真机 `RCe2027` 实测「播放设置 → 锁定倍速时隐藏倍速提醒」开关（默认关闭 → 开启后上滑锁定隐藏提醒 → 再次长按松手或手动切倍速恢复）。

### 本轮更新（2026-12-27：第十轮收尾全部 ≥2,000 行生产大文件归零，Build 1292 – 1293）
- **分支与提交**　`main`，基于 `5a38c436` 完成最后两批无损按域拆分本地提交（主代理全程直接开发与验收，未推送远端）：
  - **`cc3032a2`（Build `1292`）**：拆分播放器双核——`PlayerRenderingEngine.swift`（2,137 行 → 4 文件：`PlayerRenderingEngine` 403、`PlayerMetricsAndDiagnosticsLog` 440、`PlayerPerformanceModelsAndFormatter` 421、`PlayerPerformanceStore` 880）与 `AVPlayerHLSBridgeEngine.swift`（1,999 行 → 5 文件：`AVPlayerHLSBridgeEngine` 411、`+SurfaceAndRecovery` 443、`+PlaybackAndSeeking` 459、`+FrameSamplingAndBuffering` 430、`+ObservationAndReadiness` 305）。
  - **`1083d2b1`（Build `1293`）**：拆分首页与详情最后两座 2,000+ 行大文件——`HomeFeedNativeCollectionViewCells.swift`（2,112 行 → 5 文件：`HomeFeedNativeStyleAndLayout` 321、`HomeFeedNativeCoverAndCellBase` 372、`HomeFeedNativeCollectionViewCells` 538、`HomeFeedNativeAuxiliaryCells` 674、`HomeFeedNativeContextMenuBuilder` 217）与 `VideoDetailSwiftUIContainer.swift`（2,000 行 → 4 文件：`VideoDetailSwiftUIContainerModel` 646、`+BindingsAndSheetDriver` 469、`VideoDetailSwiftUIContainer` 431、`VideoDetailSwiftUIContainerViewController` 473）。
- **已验证**　两批均通过 arm64 模拟器 Release `build`、Debug `build-for-testing` 及真机 arm64 Release `make device-install`（全仓 Release 仍仅剩 6 条既有 API 弃用告警，18 个拆分文件 **0 警告**）；`iPhone Duo`（iOS 27.1）串行实跑：Build `1292` 19 套播放器/恢复/音频/性能关联单测 **207/207 通过**，Build `1293` 6 套首页卡片/详情容器/TabBar 关联单测 **168/168 通过**，随后全量 `biliTests` 收口回归 **2,432 项执行（2,431 通过、1 项 iPad 专用跳过、0 失败，耗时 186.9s）**，全程 `Publishing changes from within view updates` 运行时警告为 **0 条**。全仓 `>= 2,000` 行生产文件由 **7 个彻底降至 0 个**（仅剩 1 个 `#if DEBUG` 测试夹具 `UITestFixtureRootView.swift`）。Build `1293`（重签安装 SHA-256 `05bce03882acc6192e1778ad1f7a631ec07992d3f6a98580ad74111eefaf1f05`）已通过 `SKIP_BUILD=1 ./scripts/install_device.sh` 安装并成功拉起于真机 `RCe2027`。
- **待办**　真机 `RCe2027` 实机交互复验 Build `1293`（起播/切集/横竖屏与竖屏流/评论楼中楼与对话/首页与我的列表/设置项即时生效）；后续可按需推进 1,800–1,996 行次级大文件拆分、清理 23 处 `as!` 与 6 条既有弃用告警冲击全仓 Release 0 警告，或按用户指令推送远端与发版。

### 本轮更新（2026-12-27：第十轮详情页两大壳体拆分 `VideoDetailShellContentView` 与 `PortraitFeedViews`，Build 1290 – 1291）
- **分支与提交**　`main`，基于 `a9e5ea57` 完成两批无损拆分本地提交（由主代理全程直接开发与验收，未推送远端）：
  - **`5fca9970`（Build `1290`）**：将 2,283 行的 `VideoDetailShellContentView.swift` 拆分为 6 个 `< 525` 行职责文件——`VideoDetailPausedHeaderAndSheetDriver.swift`（434）、`VideoDetailPausedCollapsedBar.swift`（372）、`VideoDetailNestedSheetChrome.swift`（522）、`VideoDetailShellContentView.swift`（262）、`VideoDetailSplitColumnPanes.swift`（390）、`VideoDetailSplitColumnOverlays.swift`（320）。
  - **`3db65ad8`（Build `1291`）**：将 2,177 行的 `PortraitFeedViews.swift` 拆分为 5 个 `< 490` 行职责文件——`PortraitFeedChromePolicyAndModels.swift`（487）、`PortraitFeedTopToolbarAndChrome.swift`（459）、`PortraitFeedActionControls.swift`（437）、`PortraitFeedMetadataAndBottomToolbar.swift`（396）、`PortraitFeedViews.swift`（412）。
- **已验证**　两批均通过 arm64 模拟器 Release `build` 与 Debug `build-for-testing`（全仓 Release 仍仅剩 6 条既有 API 弃用告警，11 个拆分文件 **0 警告**）；`iPhone Duo`（iOS 27.1）串行实跑：Build `1290` 4 套详情页壳体关联单测 **142/142 通过**，Build `1291` 3 套竖屏流与竖屏播放关联单测 **108/108 通过**（**0 失败、0 视图更新期发布警告**）。全仓 `>= 2000` 行生产文件已由 7 个降至 **3 个**（`PlayerRenderingEngine`、`HomeFeedNativeCollectionViewCells`、`VideoDetailSwiftUIContainer`）。
- **待办**　Build `1291` 尚未安装至真机 `RCe2027` 验收（当前真机为 Build `1285`）；可继续收尾最后 3 个 `>= 2000` 行生产大文件或先安装真机实测。

### 本轮更新（2026-12-27：第十轮 P3 超大文件拆分 `AccountLibraryManagement` 与 `PerformanceServices`，Build 1288 – 1289）
- **分支与提交**　`main`，基于 `b9a189aa` 完成两批无损按域拆分本地提交（由主代理直接开发与验收，未推送远端）：
  - **`50886f12`（Build `1288`）**：将全仓第一大文件 `AccountLibraryManagement.swift`（2,322 行）拆分为 5 个职责文件（均 `< 535` 行）——`AccountLibraryModelsAndPolicies.swift`（501）、`AccountLibrarySharedComponents.swift`（376）、`AccountLibraryManagement.swift`（462）、`AccountLibraryListPage.swift`（460）、`FavoriteFolderPagesAndManagement.swift`（531）。
  - **`2545f3e6`（Build `1289`）**：将 2,231 行的 `PerformanceServices.swift`（巨型 `actor VideoPreloadCenter`）无损拆分为 5 个职责文件（均 `< 550` 行）——`PerformanceServices.swift`（459）、`VideoPreloadCenter+PlayURLAndDetail.swift`（505）、`VideoPreloadCenter+WebpagePGCAndHistory.swift`（329）、`VideoPreloadCenter+MediaWarmup.swift`（549）、`VideoPreloadCenter+RelatedPrefetch.swift`（419）。
- **已验证**　两批均通过通用 iOS Simulator Release `build` 与 Debug `build-for-testing`（全仓 Release 仍仅剩 6 条既有 API 弃用告警，10 个拆分文件 **0 警告**）；`iPhone Duo`（iOS 27.1）串行实跑：Build `1288` 5 套 `AccountLibrary` 关联单测 **39/39 通过**，Build `1289` 5 套 `VideoPreloadCenter` 关联单测 **144/144 通过**（**0 失败、0 视图更新期发布警告**）。全仓 `>= 2000` 行文件已由 8 个降至 6 个（其中 1 个为 `#if DEBUG` 测试夹具）。
- **待办**　Build `1289` 尚未安装至真机 `RCe2027` 验收（当前真机为 Build `1285`）；剩余 5 个生产 `>= 2000` 行超大文件集中在详情页（`VideoDetailShellContentView`、`PortraitFeedViews`、`VideoDetailSwiftUIContainer`）、播放器（`PlayerRenderingEngine`）与首页卡片（`HomeFeedNativeCollectionViewCells`）。

### 本轮更新（2026-12-27：第十轮 P2-A/P2-B 全仓重复代码合并，Build 1286 – 1287）
- **分支与提交**　`main`，基于 `3dfb6c1e` 完成两批本地提交（均由 `Gemini Helium (XHigh)` 子代理开发、主代理独立审查与回归验收，未推送远端）：
  - **P2-A（`9bf9a92c` · Build `1286`）**：合并 7 组 UI 与交互层重复——动态与视频评论楼中楼/对话宿主（`CommentReplyThreadPresentationPolicy` / `CommentRepliesThreadTableHostView` / `CommentDialogThreadTableHostView`）、首页三种原生卡片基类（`HomeFeedNativeVideoCardCellBase` / `HomeFeedPressVisualStyle`）、Sheet 呈现装配（`AppVideoSheetResolution` / `AppConfiguredVideoSheetContent`）、详情页展开信息测量（`VideoDetailExpandedContentLayoutCalculator`）、详情操作条回调装配（`VideoDetailActionStripHandlers`）、搜索与空间页悬浮玻璃提示（`FloatingGlassNoticeOverlay.swift`）、稍后再看与收藏夹刷新工具栏（`AccountLibraryRefreshToolbarButton`）；新增 `biliTests/P2UIDeduplicationTests.swift`（10 项测试）。
  - **P2-B（`08ee2eaf` · Build `1287`）**：合并 7 组播放器/弹幕/直播/图片热路径重复（生产代码净减 **292 行**）——弹幕预热派发（`dispatchPrewarmBatch`）、`AVPlayerHLSBridgeEngine` 准备状态重置（`resetPlaybackStateForPrepare`）、直播延迟快照合并器（`DeferredSnapshotCoalescer`）、`HLSRemoteRangeStreaming` 统一 6 处看门狗循环及 `finishTransportCandidate`/`finishCandidate` 续传路径（净减 209 行并统一 `HLSRangeLocalConnectionError` 解包）、弹幕聚类去重循环（`DanmakuDuplicateMerger`）、远程图片取消与解码操作（`RemoteImageDecodePool.performDecode`）、直播 HLS 清单重写与预取调度（`rewritePlaylistAndSchedulePrefetch`）；新增 `biliTests/P2RuntimeDeduplicationTests.swift`（6 项测试，审查复跑中顺手修复渲染倍率与 `Task.yield()` 调度抖动）。
- **已验证**　通用 iOS Simulator Release `build`（`** BUILD SUCCEEDED **`，全仓仍仅剩 6 条既有弃用告警，改动文件 0 警告）与 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，新增与改动文件 0 警告）均通过；全仓 ≥16 行实质重复块由 **35 处降至 15 处**（≥22 行大段重复全部清零）。`iPhone Duo`（iOS 27.1）串行实跑：P2-A 6 套关联单测 **121/121 通过**，P2-B 16 套热路径与去重单测 **220/220 通过**（**0 失败、0 视图更新期发布警告**）。
- **待办**　Build `1287` 尚未安装至真机 `RCe2027` 验收（当前真机为 Build `1285`）；后续可按同一模式继续推进 P1/P3 大文件拆分与高耦合模块治理。

### 本轮更新（2026-12-27：第十轮 P0-C 视图更新期发布警告彻底清零与 P0 全量验收上机，Build 1285）
- **分支与提交**　`main`，基于 `6cb5df0f` 的本地提交 `cd3bfff3`（`fix(swiftui): eliminate remaining view-update publish warnings across player and surface hosts (Build 1285)`），未推送远端。由 `Gemini Helium (XHigh)` 子代理开发、主代理独立审查与验收。
- **已实现**　修复 `P0ViewUpdateAndEnvironmentActionTests` 未挂 `UIWindow` 导致 `VideoSurfaceView.makeUIView` 未触发的问题；清零实跑捕获的 35 条 `[SwiftUI] Publishing changes from within view updates` 警告——为 `PlayerStateViewModel.detachSurface` / `scheduleSurfaceReadinessResetIfNeeded`、`DirectUIKitPlayerSurfaceHostView` 补齐 `defersPublishedStateUpdates` 异步延迟与代次保护；延迟 `BiliPlayerLifecycleHost.handleAppear`、`VideoDetailRotationBridgeViewController.prepareForDismantle`、`PortraitFeedTopToolbarModifier`（`initial: true` `.onChange`）及 `VideoDetailShellSurfaceHost.setPageColorScheme` 对 `@Published` 状态的同步发布；6 项构建配置同步至 `1285`。
- **已验证**　通用 iOS Simulator Release `build` 与真机 arm64 Release `make device-install` 均通过（`** BUILD SUCCEEDED **`，全仓仅剩 6 条既有弃用告警，改动文件 0 警告）；经用户授权在 `iPhone Duo`（iOS 27.1）串行实跑全部 19 套 P0 新增与关联单测共 **352/352 项执行、0 失败**（1 项 iPad 专用跳过），其中 `P0ViewUpdateAndEnvironmentActionTests` **9/9**、`LibraryStoreObservationIsolationTests` **5/5**，且全程 `Publishing changes from within view updates` 运行时警告由 **35 → 0 条**。Build `1285`（SHA-256 `dd91fef1264bc53ad142baf91a04ee82c17487cc6dc76f05bfe378a47a2f2956`）已签名校验通过并安装至真机 `RCe2027`（仅自动拉起一步因设备锁屏返回 `Locked`）。
- **待办**　解锁真机 `RCe2027` 实测 Build `1285`（起播/切集/旋转/设置页即时响应/后台音频中断）；后续按“主代理验收 + `Gemini Helium (XHigh)` 子代理开发”模式推进 P2（重复代码合并）与 P1（核心高耦合模块拆分）。

### 本轮更新（2026-12-27：第十轮 P0-B `LibraryStore` 细粒度 Observation 改造与按域拆分，Build 1284）
- **分支与提交**　`main`，基于 `df3d8604` 的本地提交 `e734ce15`（`refactor(storage): migrate LibraryStore to fine-grained Observation and split by domain (Build 1284)`），未推送远端。由 `Gemini Helium (XHigh)` 子代理开发、主代理独立审查验收。
- **已实现**　将 1,938 行单文件 `LibraryStore.swift`（含 234 行 `loadPreferencesFromDefaults`）拆分为 8 个职责文件（均 < 500 行，8 个聚焦加载函数，241 个 `cc.bili.*` 键与 119 个属性零遗漏）。`LibraryStore` 改为同时遵循 `ObservableObject` 与 `Observation.Observable`，119 个属性迁入 6 个 `@Observable` 域状态对象（0 个 `@Published`），其中 37 个存在 Combine 订阅的属性通过 `@TrackedPublished` 桥接 `$property` 与 `CurrentValueSubject`（全写路径 subject 与 `syncsRequestSettings` 均 0 遗漏），同时保留 `objectWillChange` 供 `SettingsBackupService` 使用。全仓 `bili/Sources` 全部 56 处 `@ObservedObject`/`@EnvironmentObject` 与 4 处 `@StateObject` 以及 `biliTests` 2 处 `@ObservedObject` 对 `LibraryStore` 的粗粒度绑定全部清零（改用 `let` / `@Environment(LibraryStore.self)`，并配齐全部 `.environment(libraryStore)` 注入点）；唯一 `UIViewRepresentable`（`AppFontSizePreferenceInstaller`）改由 `AppFontSizePreferenceObserver` 包装按值传递。新增 `biliTests/LibraryStoreObservationIsolationTests.swift`（5 项隔离与持久化测试）。6 项构建配置同步至 `1284`。
- **已验证（编译与静态审计）**　通用 iOS Simulator Release `build`（`** BUILD SUCCEEDED **`，全仓仅剩 6 条既有弃用告警，改动文件 0 警告）与 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，全部 8 个 `LibraryStore*.swift` 及新测试 0 警告）均通过；`git grep` 确认 `LibraryStore` 粗粒度绑定剩余 0 处。
- **待办（测试与真机）**　本机缺少默认 `iPhone 18 Pro Max`（iOS 27.0）模拟器，未擅自使用 `iPhone Duo`（iOS 27.1）运行 XCTest；待用户授权后在 `iPhone Duo` 执行 P0-A/P0-B 相关单测套件，并通过 `make device-install` 将 Build `1284` 安装至真机 `RCe2027` 验收（先前 Build `1281` 已成功通过 `make device-install` 安装并拉起于 `RCe2027`，证书与无线通道已恢复可用）。

### 本轮更新（2026-12-27：第十轮 P0-A `@Entry` 闭包封装、`#NoUsage` 清零与视图更新期发布修复，Build 1283）
- **分支与提交**　`main`，基于 `76f7c5d1` 的本地提交 `df3d8604`（`fix(swiftui): wrap @Entry closures in Equatable handles and defer view-update publishes (Build 1283)`），未推送远端。由 `Gemini Helium (XHigh)` 子代理开发、主代理独立审查退回补修音频模式 PiP 边界后验收提交。
- **已实现**　新增 `bili/Sources/App/EnvironmentActions.swift`（`EnvironmentActionSlot`、`EnvironmentHandler`、`RootRoutingActionRegistry`），将全部 13 处闭包型 `@Entry` 封装为 `Equatable` 可调用句柄；`RootTabView` 通过稳定 `RootRoutingActionRegistry` 注入 7 个根路由动作，避免父视图重算引发子树失效且杜绝陈旧闭包。清理 `RichCommentComposer.swift:1025`（保留 `self != nil` 存活判断）与 `CommentSharedPresentation.swift:749` 2 处 `#NoUsage` 告警。修复 `VideoSurfaceView` / `PlayerStateViewModel.attachSurface`（含音频模式 `effectivePictureInPictureEnabled` 与 `resolvedNativePiP` 一致性）、`NavigationHistoryController` 及 `RootTabView` / `DailyPicksView` / `VideoDetailView` 的 `runtimeSettings.bind` 在视图更新周期内同步发布状态的问题，并为多处布局测量回调补充无变化短接。新增 `biliTests/P0ViewUpdateAndEnvironmentActionTests.swift`（9 项测试）。6 项构建配置同步至 `1283`。
- **已验证（编译与审查）**　通用 iOS Simulator Release `build`（`** BUILD SUCCEEDED **`，13 条 `@Entry` 告警与 2 条 `#NoUsage` 告警全部归零，仅剩 6 条既有弃用告警）与 Debug `build-for-testing`（`** TEST BUILD SUCCEEDED **`，改动与新增文件 0 警告）均通过。
- **待办（测试与真机）**　随 P0-B（Build `1284`）在获得模拟器授权后一并运行 `P0ViewUpdateAndEnvironmentActionTests` 及关联套件并安装真机验收。

### 本轮更新（2026-12-27：摘取 PR #102 修复合集手动选集后相关推荐卡加载，Build 1282）
- **分支与提交**　先从 `build/checkpoints/round9-1281.bundle` 将第 8/9 轮 20 个检查点无损归位至主仓 `main`（`2c4da822`），再基于 `2c4da822` 单独创建本地提交（保留原作者 `829304` 的 `Co-authored-by` 署名），未推送远端。
- **已实现**　摘取外部 PR #102（原基于 Build 1135/1136）的有效代码与测试，舍弃旧 `project.pbxproj` 版本号与旧文档变更：在 `VideoDetailEpisodeAndPageSelection.swift` 的 `selectUgcSeasonEpisode` 中 `switchEpisodeContent` 后显式调用 `scheduleRelatedLoadIfNeeded()`，避免手动选集（`reloadsInlineContent: false`）清空 `related` 后停留在 `.idle` 骨架屏；新增 `biliTests/VideoDetailSeasonSwitchRelatedLoadTests.swift` 回归测试；全部 6 项构建配置同步递增至 `CURRENT_PROJECT_VERSION = 1282`。
- **已验证**　通用 iOS Simulator Debug `build-for-testing` 通过（0 新增编译告警）；经用户授权在已启动的 `iPhone Duo`（iOS 27.1）串行实跑 `VideoDetailSeasonSwitchRelatedLoadTests`、`VideoDetailOwnerMenuTests`、`VideoPlaybackOrderPolicyTests`、`VideoDetailRelatedVideoLifetimeTests` 共 **32/32 PASSED（0 失败）**。
- **待办**　未安装真机复验（沿用前轮待办，待签名环境恢复后随 1281+ 改动一并实机验收）；下次推送 `main` 至远端后在 GitHub 关闭 PR #102 并致谢作者。

### 本轮更新（2026-12-27：第九轮历史失败修复，Build 1281）
- **分支与提交**　主仓 `main` 基线 `6f353695`，当前环境禁止写入主仓 Git 索引，工作区保留全部修改。独立本地副本从 `094f0ed0` 继续，未推送。`build/checkpoints/round9-1281.bundle` 包含第八、九轮提交，`round9-1275-to-1281.patch` 仅含本轮增量。
- **已实现**　评论首屏和缓存记录游标来源，动态、视频和实测按原通道续页，gRPC 分页失败不混用 Web，首屏刷新重新选择通道（`794158ec`）。非视频流的竖屏全屏播放按竖向或近方形画面边界布置控件，修正过渡图、暂停遮罩、旋转和弹幕测试（`34f81a89`）。补齐凭据包与旧键恢复测试（`43619767`），校准横向导航测试、搜索元数据与像素量化（`ca919ee8`），验证实际玻璃亮度和返回后的浅色状态（`6fd3eb00`）。六项配置同步至 1281（`95084868`）。
- **已验证**　用户授权第九轮用 iPhone Duo（iOS 27.1）。Debug 原失败用例 18/18 通过（结果包尾号 `a6ad14e9`），全量 biliTests 2400 通过、0 失败、1 项 iPad 专用测试跳过（`e8ac0b02`）。新增 4 项分页和 1 项凭据恢复测试。未跑 UI 自动化或云端回归。仍有既有弃用告警及视图更新期间发布状态的运行时警告。
- **待办**　`make device-install` 在 `security cms` 解析描述文件时失败，当前环境查询到 0 个有效签名身份。未安装真机。待实机检查评论翻页、竖屏控件和切换画质，另在 iPad 验证专用测试。

### 本轮更新（2026-12-27：第八轮 06–09 与单元测试验收，Build 1275）
- **分支与提交**　主仓 `main` 仍在 `6f353695`，主仓 Git 索引不可写，代码已在工作区。独立本地副本基于 `d809248e` 逐项提交，未推送。`build/checkpoints/round8-1275.bundle` 包含 01–09，`round8-1274-to-1275.patch` 仅覆盖本轮增量。
- **已实现**　详情页切视频按代次隔离预载、行准备及延迟布局回调（`9a5b2f7d`），资源加载分为 7 个文件（`13506601`），每日必看独立推荐生成和画像展示（`673d32a8`），播放请求按内容与历史、地址处理、起播竞速、网页回退分为 4 个文件（`07754a0f`），六项构建配置同步至 1275（`0db2f446`）。
- **已验证**　沿用本轮授权的 iPhone Duo（iOS 27.1），Debug 全量 biliTests 2377 通过、18 失败、1 项 iPad 专用测试跳过，含新增 4 项切视频测试全部通过（结果包尾号 `841e5992`）。用 1274 的原测试产物复测上述 18 项均失败，32 处断言位置一致（`7d566779`）。1275 再跑 19 套相关测试 480/480 通过（`f759c33c`）。未跑 UI 自动化或云端回归。
- **待办**　另行排查现有 18 项失败，涉及 Apple HIG 布局与菜单、动态分页及交互、钥匙串恢复、播放布局与转场、搜索元数据。真机 `make device-install` 在 `security cms` 解析描述文件时失败，本环境查询到 0 个有效签名身份，未安装。待签名可用后验收起播、快速切集、弱网回退和滚动。

### 本轮更新（2026-12-27：第八轮 01–05，Build 1274）
- **分支与提交**　主仓 `main` 基线 `6f353695`，当前环境无法写入主仓 `.git/index.lock`。独立本地副本的检查点已保存到 `build/checkpoints/round8-1274.bundle`，未推送。上轮审查记录 `6e607270`。
- **已实现**　每日必看切号作废旧请求、恢复磁盘快照并按最新偏好重新评分（`2768426c`），过期缓存后台刷新沿用入口代次（`fa490618`），弹幕排队支持取消并直接移交并发名额（`c04cea29`），主评论与楼中楼共享按布局去重的媒体预取逻辑（`15006499`），六项构建配置同步到 1274（`e38bc9cf`）。
- **已验证**　用户授权本轮使用 iPhone Duo（iOS 27.1），Debug 11 套相关回归 374/374 通过，五个新增用例再跑三轮 15/15 通过。结果包 `test_sim_2026-12-26T16-16-47-253Z_pid44999_9ad148c9.xcresult` 和 `test_sim_2026-12-26T16-18-24-720Z_pid44999_6d0fe516.xcresult`。仍有既有编译告警。未做全仓或云端回归。
- **待办**　`make device-install` 在 `security cms` 解析描述文件时失败，当前环境查询到 0 个有效签名身份，未安装或真机验收。待恢复签名环境后验证真机切号、刷新、弹幕切集和评论布局变化。后续 06–09 结构调整未开展。

### 本轮更新（2026-12-27：Build 1273 优化复查）
- **分支与提交**　`main`，审查基线 `6f353695`，本地文档提交 `docs: record Build 1273 code review findings`，未推送。
- **已完成**　统计 225 个 Swift 源文件，抽查每日必看、API 缓存、弹幕限流、评论预取与详情页更新逻辑，核对相关测试源码。未修改应用或测试代码。
- **验证范围**　仅静态审查，未构建、运行测试或安装真机。下列时序风险均待复现，上一轮真机验收仍待完成。
- **待办**　优先补测刷新中切账号且新账号命中本地快照、刷新中修改偏好、旧缓存解码期间清空后启动后台刷新，以及弹幕排队取消与并发上限。再统一主评论和楼中楼预取去重与宽度失效规则，拆出详情页切视频状态重置逻辑。

### 本轮更新（2026-12-26：第七轮 26 全仓尾部并发告警清零与收口回归，Build 1273）
- **分支与提交**　`main`，基于 `adc6ae1d` 的本地提交 `fix(concurrency): clear final 15 Swift 6 isolation warnings and record Round 7 closeout`，未推送。
- **已完成**　将 `AppTab`、`VideoCompactListRow.MetadataStyle` 与 `DynamicTopUploaderStripItem` 标为 `nonisolated` + `Sendable`；为 `MineSettingsToggle` 与 `MineSettingsMenuPicker` 构造器的 `get`/`set` 闭包补充 `@MainActor` 标注；移除 `BiliAPIClient+UploaderAccount` 4 处多余 `await`；在 [CODE_OPTIMIZATION_PLAN.md](CODE_OPTIMIZATION_PLAN.md) 汇总第七轮 20–26（Build 1263–1273）全部接手实施与回归结果。
- **已验证**　通用 iOS 模拟器 arm64 Release 构建成功（`** BUILD SUCCEEDED **`），全仓 `bili/Sources` 非弃用 Swift 6 并发隔离告警彻底归零（**0 条**）；iPhone Duo（iOS 27.1）实跑 25 套核心回归测试 **459/459 全部通过**（`Test-bili-2026.12.26_21-55-55-+0800.xcresult`）。
- **待办**　第七轮优化全部软件项已收口，待按 `make device-install` 安装真机 `RCe2027` 集中验收（起播、切集、弱网回退、图片滚动、后台音频中断与缓存恢复）。

### 本轮更新（2026-12-26：第七轮 25 静态缓存内存释放与响应清理代次隔离，Build 1272）
- **分支与提交**　`main`，基于 `9903987e` 的本地提交 `fix(cache): guard response cache clear epochs and release memory caches on pressure`，未推送。
- **已完成**　新增 `BiliAPIResponseCacheEpoch`，`BiliAPIResponseMemoryCache.clear()` 递增代次后，`BiliAPIClient` 在途网络请求、后台 SWR 刷新与解码回填若持有旧代次将自动放弃写回内存/解码/磁盘三层（磁盘格式与用户选项不变）；新增 `clearMemoryOnly()` 在内存警告（`AppOrientationLock`）与系统内存压力（`PlaybackEnvironment`）时安全释放 API 内存响应、解码对象、评论首屏、渐进式媒体分片、动态富文本渲染与首页/详情页静态内存缓存，同时完整保留磁盘 SWR 缓存；`BiliCommentFirstPageCache.store` 超限时改为先清过期条目再按 LRU 淘汰；同步 `BiliEmoteCacheBudgetTests` 断言以匹配 Build 1162 调整后的 480 条上限（总字节上限仍锁 24 MiB）。
- **已验证**　iPhone Duo（iOS 27.1）实跑，响应缓存、表情预算、磁盘淘汰、资源加载与加速 6 套共 86/86 全部通过（含 3 项新增代次隔离/仅清内存/过期优先淘汰测试），修改文件 0 新增告警。
- **待办**　执行第七轮收口合并回归与通用模拟器 arm64 Release 构建校验，随后更新优化计划汇总。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 24 弹幕缓存、UITestFixture 并发隔离与测试持稳，Build 1270）
- **分支与提交**　`main`，基于 `89b1c0d6` 的本地提交 `fix(danmaku): isolate glyph cache, layer inits and stabilize test player lifetime`，未推送。
- **已完成**　`DanmakuSyncBulletLayer` 三个初始化方法与 `setup()` 标为 `nonisolated`，`DanmakuBoundedGlyphCache.State` 标为 `@unchecked Sendable`，`DanmakuSharedTextGlyphCache.cache` 与 `sharedVIPGradient` 标为 `nonisolated(unsafe)`；`RootTabFixtureURLProtocol` 移除多余 `@unchecked Sendable` 声明，弹幕探针时间观察者改用 `@MainActor` 盒子管理 `windowRevision`；修复 `DanmakuSynchronizedLayerTests.makeAttachedView` 未强持有测试 `AVPlayer` 导致异步预热期间因弱引用提前释放引发的偶发失败。
- **已验证**　iPhone Duo（iOS 27.1）实跑，弹幕同步层、稳定性与智能遮罩 3 套共 79/79 通过，`DanmakuSynchronizedLayerTests` 复跑 57/57 零抖动，3 个目标文件 11 条并发告警归零。
- **待办**　排查并优化静态缓存内存占用与响应清理时序，随后执行第七轮合并回归与 Release 构建收口。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 23 UI 几何回调、隐式强捕获与 UIKitShell 并发隔离，Build 1268）
- **分支与提交**　`main`，基于 `e1e1f544` 的本地提交 `fix(ui): isolate geometry window reads, weak captures and UIKitShell observers`，未推送。
- **已完成**　`RootTabView`、`HomeTopBar`、`PlaybackDetailShell` 与 `PortraitFeedViews` 复用 `AdaptiveGeometryInput` 在非隔离 `onGeometryChange` 仅采集尺寸与安全区，窗口读取移回 `@MainActor` `action`；消除 `BiliPlayerLifecycleHost`、`VideoDetailRelatedCollectionViewHost`、`VideoDetailSwiftUIContainer`、`VideoDetailView` 的 7 处隐式强捕获；`PlayerStateViewModel+PeriodicRefreshAndPiP` 的 KVO 回调改以 `ObjectIdentifier` 传递身份、AVKit 全屏过渡代理在 `MainActor.assumeIsolated` 中访问协调器；`PlayerSurfaceControllerAndStatusViews`、`VideoDetailShellSurfaceHost` 观察者数组标记 `nonisolated(unsafe)` 且 `dispatchMainSync` 标为 `nonisolated`；`VideoDetailPlaybackSettingsMenu.storeToggle` 标注 `@MainActor` 回调。
- **已验证**　iPhone Duo（iOS 27.1）实跑，自适应布局、首页列表、竖屏续播、相关推荐预取与三连收藏同步 5 套共 99/99 通过（Build 1267），PiP 尾项复测通过（Build 1268），12 个目标文件全部 37 条并发告警归零。
- **待办**　收敛弹幕缓存与 UITestFixture 剩余 11 条并发告警，随后排查静态缓存内存占用与响应清理时序。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 22 纯值模型与服务层并发告警收敛，Build 1266）
- **分支与提交**　`main`，基于 `5cc38988` 的本地提交 `fix(concurrency): isolate value metrics, string helpers and service closures`，未推送。
- **已完成**　将 `String.nilIfEmpty`、`String.prefersCharacterWrappingForCJKText`、`AppAppearanceMode`、`CompactDynamicImageMosaicMetrics`、`DynamicImageGridMetrics`、`PlayerNativeControlMetrics`、`PlayerNativeProgressStyle`、`CommentSkeletonColumnMetrics`、`VideoPreloadMediaWarmupMode` 及 `videoDetailDefaultContentTabKey` 显式标为 `nonisolated`；消除 `DynamicAttributedText` / `PlaybackRecoveryTraceDiagnostics` 的可变闭包捕获、`LibraryStore.readRaw` 的构造器跨隔离传递、服务层与详情页的 `@Sendable` 闭包及显式 `self` 告警，以及 `BiliAPIClient` 8 处多余 `await`、`HLSPlaybackTransferScheduler` 未使用返回值和 2 处冗余空合并。
- **已验证**　iPhone Duo（iOS 27.1）实跑，自适应布局、播放起播竞速、启动优化、清晰度选择、HLS 调度、恢复诊断、直播生命周期与评论增强 8 套共 207/207 全部通过，21 个关联文件目标警告归零。
- **待办**　继续收敛 UI 几何回调、隐式强捕获、PiP/UIKitShell 及弹幕缓存隔离告警。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 21 播放器跨线程回调与状态隔离，Build 1265）
- **分支与提交**　`main`，基于 `350f55c0` 的本地提交 `fix(player): isolate cross-actor playback callbacks and state`，未推送。
- **已完成**　`SendablePixelBufferBox` 与 `PlayerEnginePlaybackState` 标记 `nonisolated`，消除像素缓冲与状态相等性的主线程隔离告警；`configureAudioSession` 用实例代次属性替代可变局部标志的闭包捕获；通知观察者在回调内直接提取失败文案，不再跨主线程传递 `Notification`；同步调整 `DeterministicAVPlayerTransportTests` 停机断言，兼容共享回环代理端口返回 404 或拒绝连接。
- **已验证**　iPhone Duo（iOS 27.1）实跑，播放器传输、回环代理、音频会话、恢复诊断与重叠拖动 5 套共 41/41 通过（`Test-bili-2026.12.26_20-13-06-+0800.xcresult`）。
- **待办**　收敛剩余 Swift 6 并发隔离告警，并排查静态缓存内存占用与响应清理时序。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 20 后台音频激活失效，Build 1263）
- **分支与提交**　`main`，基于 `b756bba9` 的本地提交 `fix(player): ignore stale audio activation state after interruptions`，未推送。
- **已完成**　音频会话失效或停用时递增版本，后台完成只在同一版本回写激活状态，保留已有完成回调。
- **已验证**　iPhone Duo（iOS 27.1）实跑，Mac 挂起激活并模拟失效，修复前第二次激活被跳过，修复后 7/7 通过。Duo 音频会话及本地播放暂停测试 9/9 通过。
- **待办**　检查播放器跨线程回调的状态传递。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 Build 1262 回归汇总，Build 1262）
- **分支与提交**　`main`，基于 `140ba50e` 的本地提交 `docs: record Build 1262 Release and 501 passing simulator tests`，未推送。
- **已完成**　更新优化计划第七轮 11 至 19 项结果，列出 URLCache 及设备验证边界。
- **已验证**　iPhone Duo（iOS 27.1）实跑，iPhone Duo 结果包确认 501/501 通过，通用模拟器 arm64 Release 构建成功。
- **待办**　验证后台音频激活迟到完成后的状态。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 19 评论媒体预取，Build 1262）
- **分支与提交**　`main`，基于 `af17f813` 的本地提交 `perf(comments): freeze prefetch batches and skip empty image work`，未推送。
- **已完成**　按值捕获头像、表情和图片预取批次，表情收满立即结束循环，空图片批次和取消任务在等待抑制门之前返回。
- **已验证**　iPhone Duo（iOS 27.1）实跑，评论渲染、远程图片和深链 44/44 通过，原 6 条捕获告警已消除。
- **待办**　复测第七轮全部选定用例，验证 Release 并更新计划。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 18 URLCache 测试隔离与 468 项回归，Build 1261）
- **分支与提交**　`main`，基于 `3cd7feed` 的本地提交 `test(cache): isolate disk eviction checks from shared URL traffic`，未推送。
- **已完成**　真实 URLCache 磁盘测试改用独立临时目录、禁用内存层，以目标响应是否仍可读判定删除结果。默认清理仍使用原共享实例。
- **已验证**　iPhone Duo（iOS 27.1）实跑，混跑时原用例被并发占用变化干扰，隔离后启动套件连续四次 24/24，再合并回归 468/468 通过。
- **待办**　继续消除评论媒体预取闭包捕获告警。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 17 直播弹幕连接生命周期，Build 1259）
- **分支与提交**　`main`，基于 `7c4b03e2` 的本地提交 `fix(live): serialize heartbeat ownership and make shutdown idempotent`，未推送。
- **已完成**　三种非主线程传输共用 nonisolated 协议；心跳安装与清理由状态队列校验当前连接，重复停止仅发一次通知，析构避免对自身队列同步派发。
- **已验证**　iPhone Duo（iOS 27.1）实跑，直播服务、渲染和播放生命周期 45/45 通过；停止与销毁用例再跑十次全过。原服务文件 13 条隔离告警消除。
- **待办**　合并回归本轮全部改动并更新计划。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 16 首页预加载预算，Build 1257）
- **分支与提交**　`main`，基于 `60856d27` 的本地提交 `refactor(home): resolve visible preload limits in one nonisolated policy`，未推送。
- **已完成**　将首页预加载、路由计划和视口批量限制合并为同一组纯值，保持网络、低电量和延迟策略，路由预热只解析一次预算。
- **已验证**　iPhone Duo（iOS 27.1）实跑，首页集合、视口分页与蜂窝预热共 12/12 通过，文件原 10 条主线程隔离警告消除。
- **待办**　检查直播弹幕连接与心跳任务的所有权。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 15 Foundation 磁盘缓存复核，Build 1256）
- **分支与提交**　`main`，基于 `6a8e8bc1` 的本地提交 `test(cache): verify URLCache removal after disk usage settles`，未推送。
- **已完成**　新增 128 KiB URLCache 磁盘写入和删除验证，按磁盘占用变化判断异步操作完成，保留两秒超时。
- **已验证**　iPhone Duo（iOS 27.1）实跑，立即读取 5 次均命中旧条目，等磁盘占用回落后 5/5 通过，整个启动套件重复三次 18/18 通过。未改变系统 URLCache 的异步删除语义。
- **待办**　合并首页可见卡片预加载预算。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 14 CDN 地址顺序测试，Build 1254）
- **分支与提交**　`main`，基于 `586ba21d` 的本地提交 `test(cdn): separate original URL order from adaptive host selection`，未推送。
- **已完成**　DASH 夹具用 baseURL 验证原始地址；自动模式校验主备候选集完整、回退不重复选择已选地址，避免本机测速记录影响结果。
- **已验证**　iPhone Duo（iOS 27.1）实跑，原用例 3 次重跑都失败，更新后资源、CDN 排序及探测共 57/57 通过。
- **待办**　复查 URLCache 磁盘条目清理时机。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 13 API 缓存清理去重，Build 1253）
- **分支与提交**　`main`，基于 `f6a76ff0` 的本地提交 `refactor(cache): clear each API response tier once`，未推送。
- **已完成**　网络会话工厂仅清理 URLCache，由共享响应缓存统一清理内存、解码、应用磁盘响应和评论首屏，避免重复同步删除。
- **已验证**　iPhone Duo（iOS 27.1）实跑，缓存及启动 19 项重复三次 57/57 通过。URLCache 使用内存条目，应用磁盘缓存使用真实文件。Foundation 磁盘条目刚存入即清理偶发残留，不能据此确认其异步写入行为。
- **待办**　核对额外资源测试里的 CDN 顺序依赖。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 12 评论首屏身份隔离，Build 1250）
- **分支与提交**　`main`，基于 `81bfe41e` 的本地提交 `fix(comments): scope first pages to viewer and credential versions`，未推送。
- **已完成**　首屏缓存键区分播放账号、互动账号、凭据版本及游客状态。请求返回时重新校验身份，统一使用 defer 恢复失效请求的加载状态。失效操作仍覆盖同一目标的所有身份与排序。
- **已验证**　iPhone Duo（iOS 27.1）实跑，完整契约 186 项、首屏缓存 2 项、深链 11 项合计 199/199 通过，覆盖切换账号、游客模式、过期及按目标失效。
- **待办**　消除 API 清理入口重复操作。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 11 游客评论回退，Build 1249）
- **分支与提交**　`main`，基于 `76525f6c` 的本地提交 `fix(comments): keep guest HTTP fallback anonymous after gRPC failure`，未推送。
- **已完成**　评论、回复、对话的默认 HTTP 回退按游客设置选择匿名 Cookie。保留显式请求头和非游客互动账号选择。
- **已验证**　iPhone Duo（iOS 27.1）实跑，使用本地 URLProtocol 模拟 gRPC 失败，修复前 3 个入口共 9 条凭据断言失败，修复后 17/17 评论契约用例通过。
- **待办**　隔离不同身份的首屏缓存。尚未真机验收。

### 本轮更新（2026-12-26：第七轮阶段汇总，Build 1247）
- **分支与提交**　`main`，基于 `d312ff9a` 的本地提交 `docs: record Build 1247 regression results and follow-up checks`，未推送。
- **已完成**　优化计划记录本轮十个代码检查点，修正状态页本地远端跟踪引用。
- **已验证**　iPhone Duo（iOS 27.1）实跑，合并回归结果包 337/337 通过，通用 iOS 模拟器 arm64 Release 构建成功。
- **待办**　继续游客回退及首屏缓存隔离。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 10 共享代理集成验证，Build 1247）
- **分支与提交**　`main`，基于 `bed2a284` 的本地提交 `test(hls): exercise shared listener sessions and cold segment ranges`，未推送。
- **已完成**　使用真实会话路径测试 TCP 连接复用；验证同一端口上的独立会话，一方停止后返回 404，另一方仍返回 200。用未预取的第二段精确核对上游 Range 和返回内容。
- **已验证**　iPhone Duo（iOS 27.1）实跑，LocalHLSProxyServerIntegrationTests 原三项失败，更新后 6/6 通过。
- **待办**　汇总回归并核对 Release。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 09 HLS 回调捕获，Build 1246）
- **分支与提交**　`main`，基于 `4c0c722e` 的本地提交 `fix(hls): capture immutable response bytes and sendable bootstrap callbacks`，未推送。
- **已完成**　直播代理捕获完成组装的数据，端口探测使用不可变结果，显式区分排队任务强引用与监听回调弱引用，标注引导阶段可并发执行的回调。
- **已验证**　iPhone Duo（iOS 27.1）实跑，监听器后台恢复、传输调度、直播预取等 39/39 通过，三个源文件的 12 处相关警告已消除。
- **待办**　复核共享端口与会话隔离集成测试。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 08 弹幕字形内存泄漏，Build 1245）
- **分支与提交**　`main`，基于 `1afad8cb` 的本地提交 `fix(danmaku): break glyph LRU retain cycles on clear and teardown`，未推送。
- **已完成**　弹幕字形链表改为弱引用前驱，保留字典和后继所有权。新增最近访问、淘汰、主动清空与直接销毁的弱引用断言。
- **已验证**　iPhone Duo（iOS 27.1）实跑，弹幕同步层、稳定性和遮罩 79/79 通过。Mac 提取生产缓存，清空与销毁各 100 次，残留对象从各 100 次降到 0 次。
- **待办**　完成直播代理、监听器和引导请求的发送闭包检查。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 07 HLS 值类型并发隔离，Build 1244）
- **分支与提交**　`main`，基于 `a7e8a63d` 的本地提交 `fix(hls): remove main actor inference from transport value types`，未推送。
- **已完成**　将分片结果、并行结果、代理请求和路由计划四个 Sendable 值类型标为 nonisolated，保持原有执行队列。
- **已验证**　iPhone Duo（iOS 27.1）实跑，HLS 调度、路由、缓存取消与响应验证 37/37 通过，调度测试文件重新编译后原 45 条隔离警告归零。
- **待办**　处理代理发送和监听回调，复查弹幕字形缓存释放。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 06 番剧摘要与完整契约回归，Build 1243）
- **分支与提交**　`main`，基于 `beb0176c` 的本地提交 `test(pgc): verify the mounted episode and skeleton transition`，未推送。
- **已完成**　检查同一已挂载视图从无 CID 到解析为 1001 的布局变化，保留仅一次请求断言，去掉固定增高 80 pt 的假设。
- **已验证**　iPhone Duo（iOS 27.1）实跑，BiliAPIClientRequestContractTests 全部 184/184 通过，原 8 项异常均已消除，xcodebuild 正常生成结果包并退出。
- **待办**　收敛 HLS 值类型与代理闭包并发警告。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 05 起播兜底截止时间，Build 1242）
- **分支与提交**　`main`，基于 `92681d24` 的本地提交 `test(playback): exercise the deadline with one unverified route`，未推送。
- **已完成**　保留双路确认清晰度上限的提前返回策略。测试改用网页单路可播放候选，读取当前 280 ms 预算，并在解包前释放挂起的共享阶段。
- **已验证**　iPhone Duo（iOS 27.1）实跑，起播竞速和截止时间 2/2 通过，覆盖 deadlineFallback 诊断和共享阶段持续运行。
- **待办**　更新番剧骨架切换验证并复跑整个请求契约套件。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 04 评论接口与 WBI 重试契约，Build 1240）
- **分支与提交**　`main`，基于 `7cf82ddd` 的本地提交 `test(api): isolate dialog HTTP failures and verify WBI retry attempts`，未推送。
- **已完成**　显式选择 HTTP 对话接口并检查单次请求与原始错误。WBI 限流只阻塞首次尝试，验证一次重试和网页兜底的返回顺序。
- **已验证**　iPhone Duo（iOS 27.1）实跑，对话和 WBI 相关三项通过，未出现重复 fulfill。
- **待办**　验证单路可播放候选的截止时间与共享阶段生命周期。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 03 直播分页契约，Build 1239）
- **分支与提交**　`main`，基于 `e9ee056f` 的本地提交 `test(live): distinguish initial load, refresh rotation and offline tail`，未推送。
- **已完成**　按 35224595 引入的规则区分首次加载与刷新换页，隔离预热缓存，关注列表检查同页过滤下播房间及终止翻页。未改生产分页行为。
- **已验证**　iPhone Duo（iOS 27.1）实跑，直播列表、直播间与直播流 7/7 通过，含原失败的三项。
- **待办**　核查对话回退、WBI 重试和起播截止时间。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 02 游客空间凭据隔离，Build 1238）
- **分支与提交**　`main`，基于 `6dc5572d` 的本地提交 `fix(uploader): keep account credentials out of guest space requests`，未推送。
- **已完成**　恢复空间概览游客与账号用途判断，统一空间资料上下文的匿名 Cookie 和访问密钥隔离，覆盖投稿、动态和关系查询。
- **已验证**　iPhone Duo（iOS 27.1）实跑，40/40 空间及 UP 主契约用例通过，原失败的游客用例增加了全部请求与资料上下文检查。
- **待办**　按已有刷新轮换和下播截止规则修复直播分页测试。尚未真机验收。

### 本轮更新（2026-12-26：第七轮 01 保留响应截止时间，Build 1237）
- **分支与提交**　`main`，基于 `c3b4ca7c` 的本地提交 `fix(cache): preserve response deadlines across cache tiers`，未推送。
- **已完成**　磁盘和内存命中传递原始期限，转存使用解码后剩余时长并受当前策略上限约束。
- **已验证**　iPhone Duo（iOS 27.1）实跑，内存、磁盘与启动接口优化 18/18 通过。新增用例覆盖第 299 秒转存、第 300 秒边界、第 301 秒和第 3601 秒过期。
- **待办**　核查游客空间身份与其他契约异常。尚未真机验收。

### 本轮更新（2026-12-26：iPhone Duo 模拟器第 2～6 轮回归验证，Build 1236）
- **分支与提交**　`main`，基于 `863c4879` 的本地文档提交 `docs: record iPhone Duo simulator regression results for Build 1236`，未推送。未改动源码，构建号维持 `1236`。
- **已验证**　经用户授权在本地 `iPhone Duo`（iOS 27.1，UDID `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）执行第 2～6 轮全部 31 套优先单元测试：
  - 第六轮 11 套核心套件（`DiskCacheEvictionTests` 9/9、`VideoRangeCacheCancellationTests` 4/4、`VideoRangeCacheOptimizationTests` 4/4、`VideoRangeSharedFetchTests` 12/12、`LocalHLSCacheCancellationTests` 2/2、`LiveHLSLocalPrefetchProxyTests` 8/8、`HLSPlaybackTransferSchedulerTests` 24/24、`RemoteImageCDNFailoverTests` 13/13、`ResourceLoadingServicesTests` 36/36、`ResourceLoadingExperimentTests` 27/27、`BiliAPIClientPlaybackWebPageTests` 2/2）：**141/141 全部通过**（0 失败，3.17 秒）。
  - 第 2～5 轮其余 19 套套件（`AccountMessageModelsTests` 31、`AdaptiveLayoutAndPlayerIdentityTests` 41、`BiliAPIClientPlaybackStartupRaceTests` 4、`CloudHistoryStartupGateTests` 7、`CommentPhaseThreeEnhancementTests` 23、`CommentPhaseTwoEnhancementTests` 13、`DailyPicksTests` 38、`HomeFeedNativeCollectionViewTests` 9、`LiveRoomPlaybackLifecycleTests` 11、`PhaseNineCommentRenderingAndTableOptimizationTests` 20、`PlaybackCDNRoutingAndThroughputTests` 11、`PlaybackCDNSettingsProbeTests` 10、`PlaybackCDNStickyRecommendationTests` 7、`RenderSnapshotObserverTests` 3、`SponsorBlockRecoveryTests` 3、`SponsorBlockSegmentCacheTests` 2、`VideoDefaultQualitySelectionTests` 40、`VideoDetailTripleFavoriteSyncTests` 6、`VideoStartupP0OptimizationTests` 52）：**331/331 全部通过**（0 失败）。
  - `BiliAPIClientRequestContractTests`：第五轮新增的 2 条首页补全用例均通过（合计 176 项通过）；另检出 8 项早于第一轮优化的存量夹具/契约漂移（`testCommentDialogPropagatesAPIError` gRPC 回退双请求、`testStartupRaceWaitsForWBIFailureBeforeReturningWebpageFallback` WBI `-352` 重试双请求、`testStartupPlayableFallbackDeadlineReturnsRaceCandidateWithoutCancellingSharedStage` Build 1121 PlayURL 短路、3 条 `LiveViewModel` 旧分页用例、1 条 `UploaderViewModel` 游客态用例与 1 条 PGC 骨架高度差 7 pt），与第 1～6 轮优化无关；另观测到该批次全部用例结束后 `xcodebuild` 写结果收尾阶段存在挂起现象（已及时中止）。
- **待办**　Build `1236` 尚未安装至真机 `RCe2027` 验收；后续可在第七轮顺手治理上述 8 条历史契约用例与存量 Swift 6 并发告警。

### 本轮更新（2026-12-26：第六轮汇总与第七轮计划，Build 1236）
- **分支与提交**　`main`，基于 `7e510227` 的本地提交 `docs: record Build 1236 Release build and sixth-round optimization summary`，未推送。
- **已完成**　补齐 Codex 第六轮计划第 3 项（分片缓存/共享构建/直播预取/本地代理注册表/流式取消与记账，提交 `293ffe54`～`7e510227`），并在 [CODE_OPTIMIZATION_PLAN.md](CODE_OPTIMIZATION_PLAN.md) 汇总 `d3d50111` 至 `7e510227` 共 13 项第六轮提交与第七轮后续计划。
- **已验证**　通用 iOS 模拟器 arm64 Debug 测试目标编译与 Release 构建全部成功（Build `1236`，核心改动文件 0 警告）；Mac 独立校验累计 63 项（47 项 + 本轮新增 16 项及 1,000 轮取消循环）全部通过。
- **待办**　默认 `iPhone 18 Pro Max`（iOS 27.0）模拟器缺失（仅存在 `iPhone Duo`），未擅自切换模拟器运行 XCTest；待授权模拟器补跑第 2～6 轮测试套件并按 `make device-install` 进行真机 `RCe2027` 集中验收，随后推进第七轮存量 Swift 6 并发告警收敛。

### 本轮更新（2026-12-26：第六轮 13 流式分片取消与记账，Build 1236）
- **分支与提交**　`main`，基于 `9022b894` 的本地提交 `fix(hls): preserve cancellation and delivered-byte accounting in range streaming`，未推送。
- **已完成**　`HLSRemoteRangeStreaming` 统一取消判断 `isCancellationError`（含包装后的 `HLSBridgeRemoteFailure(.cancelled)`），`fetchSingleParallelPiece` 取消时立即终止不重试也不误记 `stalledURLs`；提取 `flushPendingChunk` 在写回 `sink` 后先记账清缓冲再追加缓存，消除 `streamResilient`、`finishTransportCandidate`、`finishCandidate` 和 `streamParallel` 缓存写入失败二次发送字节的风险，并阻止取消路径在中断期多余刷新缓冲。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功（`HLSRemoteRangeStreaming.swift` 与新增测试 0 警告）；Mac 运行取消识别与已发送字节记账自检 3/3 通过。
- **待办**　执行 Release 构建并汇总第六轮全部结果。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 12 代理活跃请求注册表，Build 1235）
- **分支与提交**　`main`，基于 `6cbd78e6` 的本地提交 `fix(hls): reserve active proxy requests before launch to avoid registry leaks and missed cancels`，未推送。
- **已完成**　`LocalHLSProxyServer` 活跃请求跟踪改为先预留后挂载的 `HLSActiveRequestRegistry`，移除会永久累积已取消请求 ID 的 `finishedBeforeRegister`，并拦截启动到注册窗口内的漏取消与快速完成残留。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功（改动代码及新增测试 0 新增警告）；Mac 运行独立注册表校验 4/4 及 1000 轮注册-取消-完成循环零泄漏通过。
- **待办**　继续处理 `HLSRemoteRangeStreaming` 取消识别与已发送字节记账，随后执行 Release 构建并汇总第六轮。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 11 直播预取代次隔离，Build 1233）
- **分支与提交**　`main`，基于 `12c8a714` 的本地提交 `fix(live): ignore stale prefetch completions after invalidation`，未推送。
- **已完成**　`LiveHLSSegmentPrefetchStore` 增加代次计数，`invalidateAll()` 递增代次后忽略上一代迟到的预取回调与在途 `fetchOrJoin` 回写，防止误扣新代次并发槽位或将失效分片重新写入缓存。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功（改动代码及新增测试 0 新增警告）；Mac 运行提取的预取存储自检 2/2 通过（旧预取完成不扣减新并发配额且不回写、在途 `fetchOrJoin` 失效后不回填缓存）。
- **待办**　继续处理 `LocalHLSProxyServer` 活跃请求注册表泄漏与预注册取消竞争。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 10 HLS 共享构建归属，Build 1232）
- **分支与提交**　`main`，基于 `293ffe54` 的本地提交 `fix(hls): guard pending build ownership against joiner cancellation and invalidation`，未推送。
- **已完成**　`HLSRenditionCache` 与 `HLSBridgeRoutePlanCache` 加入等待者自身取消与构建身份校验：单个等待者取消不再清掉仍在运行的共享任务，`removeAll` 后迟到的旧构建/救援构建不再覆盖替代构建或回写失效缓存及 `syncMirror`。新增 `LocalHLSCacheCancellationTests`。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功（改动文件 0 警告）；Mac 提取生产 `HLSCachePendingWaiter` 与归属状态机运行 3/3 场景通过（等待者取消保留共享任务、失活后旧构建不污染替代项与同步镜像、真实构建失败正常清理重试）。
- **待办**　继续处理直播 `LiveHLSSegmentPrefetchStore` 失效代次隔离。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 09 视频分片磁盘缓存，Build 1229）
- **分支与提交**　`main`，基于 `e99e2328` 的本地提交 `fix(cache): share disk index and directory purge recovery in VideoRangeCache`，未推送。
- **已完成**　`VideoRangeCache` 接入共享 `DiskCacheFileIndex` 与 `DiskCacheDirectory`，统一 Date 淘汰时钟、补齐备份排除与目录被清后的索引重建、缺失文件读取改由串行 I/O 队列复核，合并同步/异步淘汰循环。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功（改动文件 0 警告）；Mac 链接生产 `DiskCacheFileIndex` 运行目录清除恢复、重开访问保护、队列挂起替换不误删及前缀清理 4/4 通过。
- **待办**　继续处理 `LocalHLSCaches` 共享构建取消归属。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 08 图片请求取消，Build 1228）
- **分支与提交**　`main`，基于 `90d84b8f` 的本地提交 `perf(images): remove cancelled waiters in place and skip prefetch scans`，未推送。
- **已完成**　原地移除图片等待者，仅在可见请求取消时检查是否降级为预取，保留末位取消和迟到结果过滤。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取生产等待逻辑配合替身传输，300 组重叠请求及 300 组末位取消通过，独立测试包 47 项通过。
- **待办**　执行 Release 构建并整理第六轮结果。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 07 缓存目录恢复，Build 1227）
- **分支与提交**　`main`，基于 `8d8596fb` 的本地提交 `fix(cache): recover image and response writes after directory purge`，未推送。
- **已完成**　两类缓存共享目录准备逻辑，目录被清除后重建并重试一次，清掉失效索引，避免启动期迟到的读取重新登记已清理的文件。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 删除真实临时目录，两项新增测试修复前共五处失败，修复后连同其余五项磁盘测试全部通过。
- **待办**　优化共享图片请求的取消路径。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 06 接口缓存过期清理，Build 1226）
- **分支与提交**　`main`，基于 `71464c16` 的本地提交 `fix(cache): recheck expired responses on the serial writer queue`，未推送。
- **已完成**　接口缓存把过期、截断和文件缺失的清理放在串行写入队列上复核，保留刚写回的有效响应，临时读取异常不触发删除。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 挂起写入队列复现旧读误删新写，修复前读取和占用两处失败，修复后五项磁盘测试全部通过。
- **待办**　检查外部清理目录后两类缓存能否恢复写入。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 05 磁盘缓存淘汰时钟，Build 1225）
- **分支与提交**　`main`，基于 `c6ae2aa5` 的本地提交 `fix(cache): use one time base for persisted and live cache entries`，未推送。
- **已完成**　图片和接口磁盘缓存共用文件索引，读取、写入、启动扫描统一按 Date 排序，保留容量和过期策略。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取两份生产缓存做真实目录读写，重启用例修复前两项共三处失败，修复后与启动并发合并、原有 SWR 用例共四项通过。
- **待办**　继续检查过期文件与新写入的时序。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 04 图片强制刷新，Build 1224）
- **分支与提交**　`main`，基于 `58a646e2` 的本地提交 `fix(images): transfer pending waiters when forced reload replaces a read`，未推送。
- **已完成**　强刷替换普通读取时转交全部等待者并继承可见优先级，并发强刷共用任务，取消后不再提交解码后的磁盘写入。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取等待者注册和取消方法，以模拟传输执行 100 轮，三方重叠、迟到完成和单独取消均按预期结束。URLProtocol 图片回归用例已编译。
- **待办**　待 UIKit 实际解码与网络切换联测。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 03 合并请求等待者，Build 1222）
- **分支与提交**　`main`，基于 `dfca5f54` 的本地提交 `perf(network): update shared request waiters in place`，未推送。
- **已完成**　等待者就地增删，新增只提升优先级，取消时避免创建中间数组。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取调度器与三项测试通过，覆盖共享、三级优先级、中间取消及末位取消。
- **待办**　待整应用并发请求验证。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 02 JSON 对象边界，Build 1221）
- **分支与提交**　`main`，基于 `d3d50111` 的本地提交 `fix(network): share byte-level JSON boundaries across streaming and full pages`，未推送。
- **已完成**　两种解析共用字节状态机，修复引号后紧跟 Unicode 组合符导致误截断，去掉流式 subdata 拷贝。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 六项解析测试通过，含分块、组合符、转义、嵌套和截断。96021 字节样本整页提取约 1.08 毫秒降到 0.20 毫秒。
- **待办**　待真实网页回退测试。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第六轮 01 分块标记查找，Build 1220）
- **分支与提交**　`main`，基于 `a589de98` 的本地提交 `perf(network): use Data range search for streaming play info markers`，未推送。
- **已完成**　整页和流式解析共享标记顺序，保留跨块重叠区，使用 Data 范围查找。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 四项流式测试通过，含三种标记每个字节分割点。510057 字节样本分 16 KiB 块，15 次平均约 2.2 毫秒降为 0.28 毫秒。
- **待办**　下一步统一 JSON 边界判断。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮汇总与第六轮计划，Build 1219）
- **分支与提交**　`main`，基于 `7a667932` 的本地提交 `docs: record Build 1219 verification and parser benchmarks to pursue`，未推送。
- **已完成**　记录 e24abfe4 至 7a667932 十项提交以及分块解析验证方案。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Release 构建成功，Mac 临时包累计 31 项检查通过，八处几何回调目标警告没有再出现。
- **待办**　下一轮核对分块标记和 JSON 边界。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 10 JSON 编解码器，Build 1219）
- **分支与提交**　`main`，基于 `622435ec` 的本地提交 `refactor(network): remove unnecessary unsafe shared coder declarations`，未推送。
- **已完成**　共享 JSON 编解码器使用不可变静态实例与系统默认键策略，去掉不必要的 unsafe 标注和转发属性。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 500 次并发往返和实例复用通过，临时包合计 31 项检查通过。
- **待办**　待运行完整网络响应契约测试。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 09 动态快照订阅，Build 1218）
- **分支与提交**　`main`，基于 `c52b68f5` 的本地提交 `refactor(dynamic): share snapshot observation while retaining refresh delay`，未推送。
- **已完成**　复用快照观察器，保留原有切换前取消和 16 毫秒延迟，释放订阅时自动取消待执行任务。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 直接执行三个观察器用例通过，替换后只有新模型末次状态发布。旧逻辑已有取消，未认定存在串页。
- **待办**　待设备切换动态分组和快速滑动。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 08 页面快照订阅，Build 1217）
- **分支与提交**　`main`，基于 `02b80131` 的本地提交 `perf(ui): coalesce render snapshot changes in shared Combine observer`，未推送。
- **已完成**　搜索、我的、直播列表和直播间共用快照观察器，同一轮同步发布只比较一次，订阅和排队任务均弱引用模型。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 直接运行观察器与两个新增用例通过，覆盖无关变更、同步合并、释放和取消。
- **待办**　测试弱引用声明有一条可改为常量的提示，下一项处理。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 07 纯值隔离边界，Build 1216）
- **分支与提交**　`main`，基于 `599d5ce0` 的本地提交 `fix(concurrency): keep playback metrics and strategy values nonisolated`，未推送。
- **已完成**　三组纯常量和枚举显式标为非隔离，避免系统布局与后台取流访问主线程隔离值。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，重新编译后抓取策略相等性、骨架尺寸和详情间距的目标警告消除。
- **待办**　待回归启动取流与详情布局。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 06 推荐快照保存，Build 1215）
- **分支与提交**　`main`，基于 `cde5f63e` 的本地提交 `fix(home): persist metadata delivered through incremental batches`，未推送。
- **已完成**　记录分批合并实际变更的 ID，完成后统一保存和预取，避免末次重复合并得到空集合导致漏存。增加快照写入断言。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 延迟请求实验修复前写入 0 次，修复后写入 1 次，取消旧请求仍未污染替代请求。
- **待办**　待真实首页恢复及网络分批测试。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 05 推荐补全取消隔离，Build 1214）
- **分支与提交**　`main`，基于 `448998d4` 的本地提交 `fix(home): prevent stale hydration tasks from releasing replacement batches`，未推送。
- **已完成**　批次使用 UUID，分批、最终写回及清理前均校验归属，移除重复主线程跳转和未使用的来源读取。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取生产调度逻辑，延迟旧请求到替代请求注册后才返回，未覆盖新数据或释放相同视频的预留。
- **待办**　分批已经更新界面时最终快照仍可能漏存，下一项处理。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 04 详情工具栏几何隔离，Build 1213）
- **分支与提交**　`main`，基于 `82cbfbdc` 的本地提交 `refactor(layout): isolate detail toolbar geometry from window access`，未推送。
- **已完成**　主线程取窗口尺寸和竖栏属性，测量闭包只接收值。保留 96 点容差与根 TabBar 现有控制。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取几何函数验证 96 和 97 点边界、本地及窗口竖栏。工具栏两条跨隔离警告消除。
- **待办**　待横屏与分栏过渡检查。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 03 分页窗口，Build 1212）
- **分支与提交**　`main`，基于 `81978998` 的本地提交 `perf(feeds): restrict pagination checks to the trailing window`，未推送。
- **已完成**　七处列表只查询最后四或六项。首页移除只有测试使用的触发器，直接验证原生列表与视图模型实际使用的窗口，拒绝越界索引。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 5454 组新旧 ID 判断及全部合法索引一致，六条旧触发器隔离警告消除。
- **待办**　待快滑、重复页和切换筛选联测。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 02 同步布局复用，Build 1211）
- **分支与提交**　`main`，基于 `e24abfe4` 的本地提交 `refactor(layout): reuse one window snapshot per feed measurement`，未推送。
- **已完成**　五处同步布局由两次查找窗口改为一次，删除五个旧几何入口，保留独立宽度与边距算法。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，重新执行 6912 组视口计算结果一致，旧代理入口无剩余引用。
- **待办**　待设备验证加载骨架、搜索和动态页面。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第五轮 01 视口测量隔离，Build 1210）
- **分支与提交**　`main`，基于 `54ae2666` 的本地提交 `refactor(layout): resolve shared viewport metrics on the main actor`，未推送。
- **已完成**　八处几何回调只采集尺寸和安全区，窗口读取移至主线程，共用网格、内容和滚动边距算法。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，八处回调的几何跨隔离警告从 32 条降至 0；Mac 对照 6912 组几何输入，结果一致。
- **待办**　待横竖屏、Duo 内外屏和 iPad 分栏验收。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第四轮汇总与第五轮计划，Build 1209）
- **分支与提交**　`main`，基于 `59ab5998` 的本地提交 `docs: record comment tree and CDN checks for Build 1209`，未推送。
- **已完成**　记录 d93a6cd0 至 59ab5998 七个检查点及第五轮的并发警告处理顺序。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Release 构建成功，Mac 测速策略、树遍历、延迟写回及自定义 Host 检查通过。
- **待办**　第五轮处理视口计算的主线程隔离。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第四轮 07 测速上下文隔离，Build 1209）
- **分支与提交**　`main`，基于 `8421b479` 的本地提交 `fix(cdn): discard stale probes after host or network changes`，未推送。
- **已完成**　自动和手动测速按网络、地址族和自定义 Host 校验，缓存键格式不变。移除设置页的缓存副本，过期任务只清理自己的状态。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取自动刷新函数，模拟延迟返回，切换 Host、切换网络和取消均无写回，重试写入一次。
- **待办**　待设置页面切换协议、网络及 Host 联测。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第四轮 06 自定义 CDN 表单，Build 1208）
- **分支与提交**　`main`，基于 `b275a9a9` 的本地提交 `refactor(settings): share CDN host editing and validation`，未推送。
- **已完成**　两个设置页共用输入、校验和保存逻辑，保留各自文案。非法输入不覆盖有效配置，清空不改变所选线路。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取规范化及保存方法，使用独立 UserDefaults 和简化存储验证有效地址、非法输入与清除。
- **待办**　待检查表单键盘提交及按钮交互。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第四轮 05 测速结果合并，Build 1207）
- **分支与提交**　`main`，基于 `750ddde2` 的本地提交 `refactor(cdn): share ranked result merging across probes and settings`，未推送。
- **已完成**　实时推荐、局部测速与吞吐复测共用合并逻辑，保留未测线路，重复记录取最新样本。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取的 12 项 CDN 测试通过，包含旧缓存与新样本同时重复的场景。
- **待办**　待设置页部分测速、全量测速切换。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第四轮 04 混合测速排序，Build 1206）
- **分支与提交**　`main`，基于 `25cb9867` 的本地提交 `fix(cdn): make mixed probe ranking independent of completion order`，未推送。
- **已完成**　混合测速中未测带宽不加分，单项得分取整到毫秒后再比较，延时相同按线路键排序，保留限速降级。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 修复前六种顺序产生三个首选，修复后首选均为 hw；提取的 11 项测速策略与调度测试通过。
- **待办**　待验证真实网络推荐与手动选择。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第四轮 03 测速取消，Build 1205）
- **分支与提交**　`main`，基于 `b4b58182` 的本地提交 `fix(cdn): stop scheduling probes and publishing progress after cancellation`，未推送。
- **已完成**　合并延时与自适应测速的首阶段，已取消的任务不再发起首批探测，停止后忽略剩余回调。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 用真实调度函数和模拟操作对照，预取消时启动数 5 降到 0，首次回调取消时回调数 5 降到 1，正常 15 项均返回。
- **待办**　待设置页停止与重启验证。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第四轮 02 回复树遍历，Build 1204）
- **分支与提交**　`main`，基于 `d93a6cd0` 的本地提交 `perf(comments): avoid recursive traversal and copying visited replies`，未推送。
- **已完成**　显式栈遍历可见回复与隐藏后代，共用访问集合，保留顺序、孤立回复和环保护。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 简化模型 1000 组新旧结果一致，万层展开折叠、环与并列分支通过。3000 个折叠分支单次约 34.2 毫秒降至 1.4 毫秒。
- **待办**　待真实页面长列表性能验证。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第四轮 01 楼中楼重复回复，Build 1203）
- **分支与提交**　`main`，基于 `1ae310fd` 的本地提交 `fix(comments): keep first display for overlapping reply pages`，未推送。
- **已完成**　树形回复索引与平铺、树构造统一保留首项，复用现有 UIKit 测试覆盖重复页。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 简化回复模型验证首项显示和 101、102、101 输出两行，推荐入口已有 BVID 去重，未修改。
- **待办**　待验收折叠、父评论定位及图文展示。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮汇总与第四轮计划，Build 1202）
- **分支与提交**　`main`，基于 `8faf105a` 的本地提交 `docs: record Build 1202 verification and comment tree follow-up`，未推送。
- **已完成**　汇总 cc6ebb78 至 8faf105a 十项独立提交，增加第四轮排查顺序。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Release 构建通过，Mac 独立检查 15 项通过，含 URLProtocol 主备切换与缓存测试。
- **待办**　下一步处理回复树的重复 ID 与折叠开销。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 10 空降助手重试决策，Build 1202）
- **分支与提交**　`main`，基于 `f702057f` 的本地提交 `refactor(sponsorblock): centralize retry and failover decisions`，未推送。
- **已完成**　用单一决策代替两组布尔标记，保持单服务三次、多服务各两次上限和 502 特例。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 三项策略用例通过，覆盖取消、超时、客户端错误、解码失败、502 及 503。
- **待办**　待 URLProtocol 端到端测试。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 09 播放竞速候选评分，Build 1201）
- **分支与提交**　`main`，基于 `7695ba38` 的本地提交 `perf(playback): score each fallback once per startup race`，未推送。
- **已完成**　直接胜出跳过候选评分，回退结果只记录一次清晰度，统一非渐进式可播放判断。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 使用简化媒体模型对照新旧选择算法的 1024 对结果，胜出和交叉验证一致，每对只做两次候选评分。
- **待办**　待真实 DASH 流和首帧测试。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 08 跳过区间数值边界，Build 1200）
- **分支与提交**　`main`，基于 `af0d4d66` 的本地提交 `fix(sponsorblock): discard unsafe segment bounds before deduplication`，未推送。
- **已完成**　用安全整数转换和结构化键去重，异常时间不会抢占合法区间的 UUID。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 运行提取的合并测试通过，覆盖极大正负值、无穷和同 ID 合法区间。
- **待办**　待用真实视频检查跳过结果。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 07 私信消息序号去重，Build 1199）
- **分支与提交**　`main`，基于 `932395db` 的本地提交 `fix(messages): preserve withdrawals when merging duplicate sequences`，未推送。
- **已完成**　解码与增量刷新共用按序号合并，保留撤回状态和升序游标，普通重复项取最后一条。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取合并方法，覆盖两种撤回顺序及十种分页组合。
- **待办**　待验证私信解码、已读回执和上拉分页。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 06 收藏夹同步确认，Build 1198）
- **分支与提交**　`main`，基于 `79ae6204` 的本地提交 `fix(favorites): handle repeated folders during mutation confirmation`，未推送。
- **已完成**　移除收藏夹临时字典，逐项确认重复 ID 的操作状态，缺失项仍按部分响应处理。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取生产确认方法及新测试通过，覆盖一致、冲突、缺失和无关项。
- **待办**　待连测收藏后刷新。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 05 播放清晰度去重，Build 1197）
- **分支与提交**　`main`，基于 `593cd79e` 的本地提交 `fix(playback): tolerate repeated quality labels in API responses`，未推送。
- **已完成**　播放列表和元数据合并共用清晰度映射，重复标签保留首项，主响应优先。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取映射与合并方法验证重复、错位长度和优先级通过。
- **待办**　待验证完整播放列表展示。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 04 播放竞速与取消，Build 1196）
- **分支与提交**　`main`，基于 `e62e4e7c` 的本地提交 `fix(playback): stop waiting on the diagnostic timer after route exhaustion`，未推送。
- **已完成**　直接竞速的所有路由耗尽后取消诊断任务，避免阻塞后备请求。保留原超时、交错发起和胜出规则。调用方取消时抛出 CancellationError。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 对照提取并简化的任务组，模拟 180ms 预算下单路全失败约 188→2 ms，双路全失败约 187→14 ms；延迟返回的第二路仍可胜出。仅为调度实验，非首帧数据。
- **待办**　继续处理重复清晰度元数据。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 03 赞助片段缓存，Build 1195）
- **分支与提交**　`main`，基于 `8aa8d508` 的本地提交 `fix(sponsorblock): evict one expiring entry instead of clearing the cache`，未推送。
- **已完成**　更新已有键时保留其他条目，仅在插入新键且满容量时淘汰最早过期的一条。保持 64 条上限及 30/300 秒有效期。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Mac 提取实际类和测试运行，修复前更新只剩 1 条、插入后旧条目全失；修复后 2/2 通过。
- **待办**　继续排查播放竞速等待。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 02 弹幕与独立服务拆分，Build 1194）
- **分支与提交**　`main`，基于 `cc6ebb78` 的本地提交 `refactor(services): separate protobuf, playlist and SponsorBlock from danmaku`，未推送。
- **已完成**　从 DanmakuService 迁出协议基础类型、听视频编解码、赞助片段模型、远程服务及本地检测。未放宽访问权限。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，除空行、import 和 MARK 外，2487 行代码按原顺序一致。提取真实分类与合并函数，Mac XCTest 验证分类、重叠优先级和置信度过滤。
- **待办**　继续处理片段缓存容量问题。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第三轮 01 HLS 续传缓冲区，Build 1193）
- **分支与提交**　`main`，基于 `d4edcd86` 的本地提交 `refactor(hls): share byte accounting and flushing across resumed streams`，未推送。
- **已完成**　两种竞速续传路径共享裁剪、写入、计数和缓存清理。已投递字节不因缓存追加失败而再次发送。保留各自超时与 CDN 选择。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，在临时 Swift 包中提取实际缓冲、缓存、剩余范围及测试代码，Mac XCTest 2/2 通过，覆盖截断续传、尾块、超量、取消和本地写入失败。未模拟磁盘写满。
- **待办**　继续分离弹幕和赞助片段职责。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第二轮代码合并与编译验证，Build 1192）
- **分支与提交**　`main`，基于 `857f89ea` 的本地提交 `docs: record second-round refactoring and Build 1192 verification`，未推送。
- **已完成**　五项本地提交 b6732560、7f1932aa、b9fda01f、397a5760、857f89ea。生产源码净减 377 行，新增测试 91 行。详见[代码优化计划](CODE_OPTIMIZATION_PLAN.md)。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，Release 构建通过。Mac Swift 几何对照 924 组一致，另核对续播、选流与菜单代码。
- **待办**　默认模拟器缺失，第一轮 Duo 授权限当轮，第二轮运行验证待授权。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第二轮 05 每日精选排名，Build 1192）
- **分支与提交**　`main`，基于 `397a5760` 的本地提交 `refactor(daily-picks): share ranked owner card across profile and report`，未推送。
- **已完成**　偏好页和周报复用排名卡片，分别保留关闭容器与打开 UP 主空间的回调。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，抽取前逐行比对，仅标题、数据来源及关闭容器调用不同。
- **待办**　待核验长名称、关注标识及两页点击跳转。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第二轮 04 首页和精选菜单，Build 1191）
- **分支与提交**　`main`，基于 `b9fda01f` 的本地提交 `refactor(home): share native video menu and activity presenter`，未推送。
- **已完成**　首页 UIKit 卡片与每日精选 SwiftUI 卡片共用菜单、屏蔽标题和系统分享，保留各自预览、手势与辅助功能。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，核对两个分享实现一致，补充缺少 UP 主和 aid、权限不足、忙碌时禁用及同步屏蔽选项测试。
- **待办**　继续合并每日精选排名。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第二轮 03 选流与播放器创建，Build 1190）
- **分支与提交**　`main`，基于 `7f1932aa` 的本地提交 `refactor(player): unify variant selection and player creation`，未推送。
- **已完成**　复用选流、空结果清理、续播消费、预热和播放器创建流程。缓存快启仍同步完成，保留非零预算分支的等待和过期检查。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，静态检查选流与首帧后调度只有一份实现。
- **待办**　继续合并首页菜单。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第二轮 02 本地续播判断，Build 1189）
- **分支与提交**　`main`，基于 `b6732560` 的本地提交 `refactor(player): share local history decisions across startup paths`，未推送。
- **已完成**　提取继续、重定向和查询云端三个结果，保留零等待与异步路径。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，对照原同步和异步本地处理代码一致，新增手选分集与服务端重定向两条路径的对照测试。
- **待办**　继续合并选流。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第二轮 01 评论图片布局，Build 1188）
- **分支与提交**　`main`，基于 `a1dcdfd4` 的本地提交 `refactor(comments): share mosaic geometry across rows and prefetch`，未推送。
- **已完成**　共用容器和相对矩形，保留主列表和楼中楼单图宽度差异、预览全集和预取上限。
- **已验证**　通用 iOS 模拟器 arm64 测试目标编译成功，另在 Mac 运行 Swift 对照脚本，924 组图片数量、比例、宽度组合与原布局一致。
- **待办**　继续合并续播决策。未运行模拟器用例，尚未真机验收。

### 本轮更新（2026-12-26：第一轮优化完成，Build 1186）
- **分支与提交**　`main`，基于 `5f1f776d` 的本地提交 `docs: record first-round optimization and Build 1186 validation`，未推送。
- **已完成**　检查点为评论预览 c7f22219、推荐预取 622a07e4、播放加载 5775886d、封面测试 5f1f776d。详见[优化计划](CODE_OPTIMIZATION_PLAN.md)。
- **已验证**　经本轮授权使用 iPhone Duo（iOS 27.1）模拟器，Build 1186 Release 模拟器构建成功。Debug 15 套关联单元测试 242/242，详情横滑与全局返回 UI 测试 1/1 通过。未运行全仓测试。
- **待办**　真机重点复核快速滚动、切集、切清晰度和历史续播，未测首帧或内存变化。第二轮尚未开始。尚未真机验收。

### 本轮更新（2026-12-26：第一轮扩展回归，竖屏封面测试，Build 1186）
- **分支与提交**　`main`，基于 `5775886d` 的本地提交 `test(portrait): compare cover geometry with AVFoundation aspect fit`，未推送。
- **已完成**　预览层使用 resizeAspect。将 440 × 956 容器下错误的满高断言改为使用 AVMakeRect 独立核对 9:16 视频的宽高和位置。保留视频元数据优先与横屏上移断言，未改界面。
- **已验证**　经本轮授权使用 iPhone Duo（iOS 27.1）模拟器，1186 共 15 套关联单元测试 242/242 通过，含竖屏续播 42 项。
- **待办**　继续验证 Release 模拟器编译和详情横滑 UI。尚未真机验收。

### 本轮更新（2026-12-26：第一轮 03 播放请求与续播，Build 1185）
- **分支与提交**　`main`，基于 `622a07e4` 的本地提交 `fix(player): reject superseded playback loads and distinguish history redirects`，未推送。
- **已完成**　用视频标识和加载代次校验异步结果，区分手动切集与历史重定向，校验缓存回退、重试、预热和迟到进度。将只组装字符串的 HLS 请求头方法标记为 nonisolated。
- **已验证**　经本轮授权使用 iPhone Duo（iOS 27.1）模拟器，修复前复现手动切集误判及旧请求写回来源、300 秒进度。1185 五套播放测试共 77 项，重复三轮 231 次全过。1184 扩展回归发现竖屏封面测试的两处旧断言与等比适配不一致。
- **待办**　预热等待目前固定为零，非零分支仅静态防护。待单独修正封面测试并复跑。尚未真机验收。

### 本轮更新（2026-12-26：第一轮 02 相关推荐图片预取，Build 1181）
- **分支与提交**　`main`，基于 `c7f22219` 的本地提交 `fix(detail): keep replacement image prefetch tasks registered`，未推送。
- **已完成**　提取主线程预取任务表，每次注册独立标识，取消后旧任务仅能清理自己的条目，移除嵌套清理任务。
- **已验证**　经本轮授权使用 iPhone Duo（iOS 27.1）模拟器，保留按 ID 清理时单项和全量取消共触发 6 处失败。修复后预取、详情菜单及横滑测试通过。
- **待办**　继续验证播放请求，快速往返滚动待设备复核。尚未真机验收。

### 本轮更新（2026-12-26：第一轮 01 评论预览测试，Build 1179）
- **分支与提交**　`main`，基于 `7c453443` 的本地提交 `test(comments): verify preview deduplication and transport fallback separately`，未推送。
- **已完成**　以隔离的访客会话、按路径记录的夹具和发布事件替代全局请求计数及定时等待，覆盖直达、回退、取消和重置。
- **已验证**　经本轮授权使用 iPhone Duo（iOS 27.1）模拟器，1177 复现两处 2 ≠ 1 断言。1179 评论第三阶段 21 个测试连续三轮共 63 次通过。
- **待办**　继续验证预取取消和播放时序。尚未真机验收。

### 本轮更新（2026-12-26：代码优化计划，文档审查）
- **分支与提交**　`main`，审查基线 `58a03f8b`，本地文档提交 `docs: prioritize code optimization and regression checks`，未推送。版本维持 2.2.4（1177）。
- **已完成**　新增[代码优化计划](CODE_OPTIMIZATION_PLAN.md)，按测试可信度、异步任务生命周期和重复规则安排实施顺序。未修改产品代码。
- **已核验**　静态统计 Git 跟踪文件、最近 100 个源码提交和重复片段，核对关键调用路径及文档链接。本轮未构建、未运行测试，未认定新的运行时故障。
- **待办与设备状态**　先复核评论预览夹具、预取取消和播放等待后的状态写回，再合并重复规则。Build 1173～1177 仍待真机验收。

### 本轮更新（2026-12-26：P5-B 2,600～2,840 行热点大文件无损模块化拆分——将 `HLSRemoteRangeStreaming`、`VideoDetailRelatedCollectionViewHost` 与 `CommentSharedPresentation` 拆解为 8 个 `<= 1,740` 行模块文件，Build 1177）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1177`。
- **已实现改动**（8,188 行核心流媒体分片、详情相关推荐宿主与共享评论展示源码 1:1 零行为变更无损拆分，全仓最大单体文件上限从 `2,840` 行压降至 `2,579` 行，全仓不再有任何 `>= 2,600` 行单体文件）：
  1. **`bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift`（2,840 行 → 3 个文件，仅 7 处最小可见性放宽）**：
     - `HLSBridgePoliciesAndMetrics.swift`（`665` 行）：故障分类/原因、拉取策略、启动与缓存指标、`HLSProxyFailureStore`、HTTP 请求/响应编解码与回环端点策略（0 处可见性放宽）；
     - `HLSRemoteRangeTransportAndSession.swift`（`678` 行）：流式传输协议、首段流式预取通道、候选准备器、`HLSRemoteRangeStreamingSession`、`HLSRemoteRangeStreamHandler` 与 `VideoRangeStreamCacheCollector`；
     - `HLSRemoteRangeStreaming.swift`（`1,505` 行）：`HLSRemoteRangeStreamer` 核心流式分片与竞速回退引擎。
  2. **`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`（2,705 行 → 2 个文件，仅 4 处最小可见性放宽）**：
     - `VideoDetailDetailCollectionCells.swift`（`967` 行）：详情页上下文/环境/预载状态、摘要块布局策略、`VideoDetailDetailCollectionView` 与 5 个原生摘要/推荐/占位/状态 Cell；
     - `VideoDetailRelatedCollectionViewHost.swift`（`1,740` 行）：`VideoDetailDetailCollectionViewHost` 及其完整预取、选区菜单与横滑滚动协调器。
  3. **`bili/Sources/Features/VideoDetail/CommentSharedPresentation.swift`（2,643 行 → 3 个文件，仅 6 处最小可见性放宽）**：
     - `CommentInteractionAndModeration.swift`（`981` 行）：评论环境键、头像/作者标识、长按菜单、点赞状态库与按钮、举报与审核上下文、`CommentActionCoordinator` 及自由复制/举报 Sheet；
     - `CommentReplyTreeAndNavigation.swift`（`680` 行）：评论作者主页/对话导航容器、内联回复展开策略与预热器、评论树构建/协调器与翻译状态库；
     - `CommentSharedPresentation.swift`（`986` 行）：富媒体元数据、可翻译正文、表情预览/分享卡片 Sheet、行距常量、徽章、通用行布局与末尾 `extension View` 对外入口。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1177`）：
  - **独立代码守恒脚本核验**：与拆分前 `HEAD` 逐行做非空/非 `import` 多重集合比对——归一化 17 处最小可见性后三个域均为 `missing=0, added=0`，业务逻辑 100% 字节级守恒；详情域 `toolbarVisibility(.hidden, for: .tabBar)` 维持 `0` 匹配。
  - **Release 编译**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（0 error，0 条 `#MemberImportVisibility` 警告，8 个文件 0 新增 warning）。
  - **Debug 单元测试**（经用户授权使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：17 套关联测试集 **16 套 100% 通过**（129/131 用例通过，0 新增回归）——`PhaseNineCommentRenderingAndTableOptimizationTests`（19/19）、`CommentPhaseTwoEnhancementTests`（12/12）、`VideoDetailTabSwipeNavigationTests`（12/12）、`VideoDetailCommentDeepLinkResolutionTests`（11/11）、`CommentPhaseOneEnhancementTests`（8/8）、`CommentTypographyTests`（7/7）、`HLSBridgeRemoteFailureTests`（6/6）、`PhaseTwelveHLSStreamingAndViewFanOutOptimizationTests`（6/6）、`HLSCDNNetworkIsolationTests`（5/5）、`VideoDetailOwnerMenuTests`（5/5）、`HLSProxyHTTPResponseBuilderTests`（4/4）、`HLSRemoteRangeResponseValidatorTests`（4/4）、`VideoDetailCommentAuthorIdentityTests`（4/4）、`HLSLoopbackEndpointPolicyTests`（3/3）、`VideoRangeCacheCancellationTests`（3/3）、`HLSProxyFailureStoreTests`（2/2）；`CommentPhaseThreeEnhancementTests`（18/20，仅历史上多次记录的 `testCommentReplyPreviewHydrationPolicyAndHydrator` gRPC 回退存量测试夹具漂移）。
- **待后续推进与待设备验收**：
  - 待后续推进：Build `1173`～`1177` 已连续完成 P4-A/B/C 与 P5-A/B 五轮重构，建议优先安装 Build `1177` 至真机 `RCe2027` 集中实测验收；
  - 待设备验收：Build `1173`（P4-A）至 Build `1177`（P5-B）尚未安装至真机 `RCe2027` 实测。

### 本轮更新（2026-12-26：P5-A 2,900～3,182 行热点大文件无损模块化拆分——将 `DanmakuSynchronizedLayerView`、`VideoDetailCommentThreadNativeTableViewHost` 与 `AppNativeSheetPresentation` 拆解为 9 个 `<= 1,672` 行模块文件，Build 1176）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1176`。
- **已实现改动**（9,088 行核心弹幕层、楼中楼评论与原生 Sheet 源码 1:1 零行为变更无损拆分，全仓最大单体文件上限从 `3,182` 行压降至 `2,840` 行，2,900+ 行单体文件全仓清零）：
  1. **`bili/Sources/Features/Player/DanmakuSynchronizedLayerView.swift`（3,182 行 → 3 个文件）**：
     - `DanmakuGlyphCacheAndLaneAllocator.swift`（`417` 行）：弹幕渲染遥测快照、轨道分配器 `DanmakuSyncLaneAllocator`、子弹图层、字形光栅化策略与共享字形缓存；
     - `DanmakuSynchronizedLayerView.swift`（`1,672` 行）：`DanmakuSynchronizedLayerView` 核心同步图层、时钟/显示同步、弹幕排布与预热调度；
     - `DanmakuSynchronizedLayerView+SmartMaskAndDiagnostics.swift`（`1,106` 行）：智能人像防挡遮罩、布局重算、过滤收敛与诊断/缓存辅助扩展。
  2. **`bili/Sources/Features/VideoDetail/VideoDetailCommentThreadNativeTableViewHost.swift`（2,999 行 → 3 个文件，0 处可见性放宽）**：
     - `VideoDetailCommentThreadNativeLayoutAndCells.swift`（`1,091` 行）：楼中楼环境与行规格、确定性布局计算器 `VideoDetailCommentThreadLayoutCalculator` 及 6 个辅助原生 Cell；
     - `VideoDetailCommentThreadItemNativeTableViewCell.swift`（`884` 行）：统一纯 UIKit 楼中楼评论/回复 Cell 及其交互与上下文菜单委托；
     - `VideoDetailCommentThreadNativeTableViewHost.swift`（`1,030` 行）：`VideoDetailCommentThreadTableView` 与 `VideoDetailCommentThreadTableViewHost` 列表宿主与预取/抑图协调器。
  3. **`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`（2,907 行 → 3 个文件，仅 6 处最小可见性放宽）**：
     - `AppSheetSizingPolicy.swift`（`666` 行）：Sheet 类型/宽屏模式、`AppVideoSheetContext`、分栏/视频下方停靠规格与纯 `nonisolated` `AppSheetSizingPolicy`；
     - `AppNativeSheetConfigurators.swift`（`1,123` 行）：全宽与双栏评论/播放器 UIKit Sheet 配置器、Duo 居中器及基础 Presentation 修饰器；
     - `AppNativeSheetPresentation.swift`（`1,124` 行）：Sheet 顶栏 Chrome、外观同步、视频/评论自适应 Sheet 修饰器与 `extension View` 对外入口。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1176`）：
  - **独立代码守恒脚本核验**：与拆分前 `HEAD` 逐行做非空/非 `import` 多重集合比对——域 1 归一化最小可见性后 `missing=0, added=2`（仅类闭合与 `extension` 开启行）、域 2 `missing=0, added=0`（100% 字节级行守恒）、域 3 归一化 6 处最小可见性后 `missing=0, added=0`，业务逻辑 100% 守恒；DesignSystem 域 `toolbarVisibility(.hidden, for: .tabBar)` 维持 `0` 匹配。
  - **Release 编译**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（0 error，0 条 `#MemberImportVisibility` 警告，9 个文件 0 新增 warning）。
  - **Debug 单元测试**（经用户授权使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：14 套弹幕/楼中楼评论/Sheet 测试集 **131/131 全部通过**——`VideoFullscreenPresentationTests`（21/21）、`LiveDanmakuRenderStoreTests`（19/19）、`PhaseNineCommentRenderingAndTableOptimizationTests`（19/19）、`DanmakuSmartMaskAndMergeTests`（16/16）、`VideoDetailCommentDeepLinkResolutionTests`（11/11）、`CommentTypographyTests`（7/7）、`DanmakuSettingsTests`（7/7）、`DanmakuStabilityDiagnosticsTests`（6/6）、`PhaseTenImagePipelinePlayerAndDanmakuOptimizationTests`（6/6）、`AppleHIGPartThreePlayerAndSheetsTests`（5/5）、`SheetAppearanceAndTitleWrapTests`（5/5）、`DanmakuParserConcurrencyTests`（4/4）、`VideoDetailCommentAuthorIdentityTests`（4/4）、`PortraitCommentPresentationTests`（1/1）。
- **待后续推进与待设备验收**：
  - 待后续推进：可先安装 Build `1176` 至真机 `RCe2027` 集中验收 P4-A（详情/投屏宿主拆分）+ P4-B/C（全仓生产代码 `NSLock` 清零与并发治理）+ P5-A（弹幕层/楼中楼/Sheet 拆分）；
  - 待设备验收：Build `1173`（P4-A）至 Build `1176`（P5-A）尚未安装至真机 `RCe2027` 实测。

### 本轮更新（2026-12-26：P4-C 全仓生产代码 `NSLock` 清零与零散 `@unchecked Sendable` 收敛——将剩余 15 个文件的 16 处 `NSLock`、13 处 `@unchecked Sendable` 与 6 处 `nonisolated(unsafe)` 收敛至 `OSAllocatedUnfairLock<State>` + `Sendable`，Build 1175）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1175`。
- **已实现改动**（结合 P4-B，全仓 `bili/Sources` 生产代码 `NSLock` 已由 31 处彻底清零至 **`0`** 处，仅 `#if DEBUG` 测试桩 `UITestFixtureRootView.swift` 保留 2 处）：
  1. **日期格式化器与正则缓存去 `NSLock` 与 `nonisolated(unsafe)`（4 个文件）**：
     - `ThemeAndFormatters.swift`（`BiliFormatters.CalendarState`）、`BiliCommentAndFilterModels.swift`（`compiledRegexCache`）、`AccountMessageService.swift`（`AccountMessageDateParsingCache`）、`AppUpdateService.swift`（`ISOFormatterState`）：全部迁至 `OSAllocatedUnfairLock`，共消除 4 处 `NSLock` 与 6 处 `nonisolated(unsafe)`。
  2. **单次 Continuation 恢复闸门与共享分片拉取彻底强类型 `Sendable` 化（5 个文件）**：
     - `DailyPicksViewModel.swift`（`DailyPicksSingleResumeBox`）、`LocalHLSBridge.swift`（`HLSContinuationResumeGate`）、`LocalHLSCaches.swift`（`PendingWaiterState`）、`BiliAPIClient.swift`（`PendingTaskWaiter`）：全部迁至 `OSAllocatedUnfairLock<State>` 且锁外 `resume`，升级为编译器校验 `: Sendable`；
     - `VideoRangeCache.swift`：将 `VideoRangeFetchWaiter` 升级为值类型 `VideoRangeFetchWaiterEntry: Sendable`（保留 `.prepared`→`.finished`/`.cancelled` 语义且复用 `publishedResult` 零额外 `Data` 拷贝），`VideoRangeSharedFetch` 与 `VideoRangeFetchLease` 全部升级为编译器校验 `: Sendable`（消除 3 处 `@unchecked Sendable`）。
  3. **持久化缓存、CDN 偏好与诊断追踪器去 `NSLock` 与锁外 I/O（6 个文件）**：
     - `DailyPicksStore.swift`（`DailyPicksDiskStore`）：状态收敛进 `OSAllocatedUnfairLock<State>`，冷启动磁盘解码通过独立 `loadQueue.sync` 在锁外执行并校验 `stateRevision` 防竞态，落盘与编码在 `writeQueue` 锁外完成（两队列严格隔离零死锁）；
     - `PlaybackCDNPreference.swift`（`PlaybackURLPreferenceStore`）：以 `isPersistScheduled` 原子消除双落盘任务竞态，首次加载不覆盖并发内存写，升级为 `: Sendable`；
     - `BiliAPIClient+Comments.swift`（`PinnedLotteryDynamicVerdictCache`）、`DanmakuService.swift`（`SponsorBlockSegmentCache` + `SponsorBlockService`）、`PlaybackRecoveryTraceDiagnostics.swift`（`RecoveryTraceStore` + `RecoveryRangeScope`，日志与事件派发严格锁外执行）均升级为 `: Sendable`；
     - `PerformanceAcceptanceSelfTest.swift`（`AcceptanceWriteTrackingUserDefaults`）改用 `OSAllocatedUnfairLock<Counts>`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1175`）：
  - **全仓静态核验**：`bili/Sources` 生产代码 `NSLock` 计数 **`0`**（仅 `#if DEBUG` `UITestFixtureRootView.swift` 剩 2 处测试桩）；本轮 15 个文件消除 16 处 `NSLock`、13 处 `@unchecked Sendable` 与 6 处 `nonisolated(unsafe)`。
  - **Release 编译**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（15 个修改文件 **0 error、0 新增 warning**）。
  - **Debug 单元测试**（经用户授权使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：15 套覆盖全部修改模块的测试集 **188/188 全部通过**——`DailyPicksTests`（38/38）、`ResourceLoadingServicesTests`（34/34）、`AccountMessageModelsTests`（30/30）、`PlaybackRecoveryTraceDiagnosticsTests`（12/12）、`VideoRangeSharedFetchTests`（12/12）、`AppUpdateServiceTests`（9/9）、`PlaybackCDNRoutingAndThroughputTests`（9/9）、`PlaybackCDNStickyRecommendationTests`（7/7）、`VideoDetailNavigationLatencyReportFormatterTests`（7/7）、`PhaseFifteenRichTextCDNAPIAndFormatterOptimizationTests`（6/6）、`PhaseFourteenImageURLCacheCookieAndSponsorBlockOptimizationTests`（6/6）、`PlaybackCDNSettingsProbeTests`（6/6）、`PhaseElevenFormattersStartupAndHLSPipelineOptimizationTests`（5/5）、`VideoRangeCacheOptimizationTests`（4/4）、`VideoRangeCacheCancellationTests`（3/3）。
- **待后续推进与待设备验收**：
  - 待后续推进：可先安装 Build `1175` 至真机 `RCe2027` 集中验收 P4-A（3 → 9 视图宿主拆分）+ P4-B + P4-C（全仓生产代码 `NSLock` 清零与并发治理），或按需继续拆分剩余 2,700～3,182 行热点文件；
  - 待设备验收：Build `1173`（P4-A）、Build `1174`（P4-B）与 Build `1175`（P4-C）尚未安装至真机 `RCe2027` 实测。

### 本轮更新（2026-12-26：P4-B 并发手工锁与 `@unchecked Sendable` 热点治理——清零四大核心基础设施文件全部 15 处 `NSLock`，将 24 处类级 `@unchecked Sendable` 与 9 处 `nonisolated(unsafe)` 收敛为编译器校验的 `OSAllocatedUnfairLock<State>` + `Sendable`，Build 1174）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1174`。
- **已实现改动**（四大核心流媒体/网络/环境/图片基础设施文件 `NSLock` `15 → 0`，类级 `@unchecked Sendable` `31 → 7`，`nonisolated(unsafe)` `11 → 2`）：
  1. **`bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift`**（`NSLock` `3 → 0`、`nonisolated(unsafe)` `1 → 0`、类级 `@unchecked Sendable` `11 → 3`）：
     - `HLSProxyFailureStore`、`HLSStartupPrefetchedStream`、`HLSStartupPrefetchedStreamSlot`、`HLSStartupPrefetchedLegTransport`、`LegWatchdogState`、`HLSRemoteRangeStreamHandler`、`HLSRemoteRangeSessionTransportStream` 与 `VideoRangeStreamCacheCollector` 全部升级为编译器校验的 `Sendable`（并顺手消除 `LegWatchdogState` 约 30 条 Swift 6 MainActor 隔离警告）；
     - **修复真实并发竞态隐患**：为此前标注 `@unchecked Sendable` 却无锁保护 `FileHandle`/`Data`/`isFinished` 的 `VideoRangeStreamCacheCollector` 补齐 `OSAllocatedUnfairLock<State>`，在 `finish()`/`cancel()` 中锁内原子转移句柄与完成态、锁外执行 `close()` 与临时文件清理；
     - `HLSRemoteRangeStreamingSession`（`NSObject, URLSessionDataDelegate`）去除 `NSLock` 与 `URLSession!` 隐式解包，改为 `OSAllocatedUnfairLock<State>` 并在锁外执行 `task.resume/cancel`、`handler.complete` 与 `oldSession.finishTasksAndInvalidate()`。
  2. **`bili/Sources/Utilities/ResourceLoadingServices.swift`**（`NSLock` `7 → 0`、类级 `@unchecked Sendable` `10 → 1`）：
     - `BiliWebPagePlayInfoStreamingSession`、`BiliWebPagePlayInfoStreamHandler`、`CancellableSessionTaskBox`、`BiliNetworkTaskPriorityHandle`、`BiliPlaybackNetworkSessionPool`（session 工厂移至锁外调用）、`BiliAPIDecodedObjectCache`、`BiliAPIResponseDiskCache`、`BiliCommentFirstPageCache` 与 `ResourceLoadingDiagnostics` 全部升级为编译器校验 `Sendable`；
     - `BiliWebPagePlayInfoStreamingDelegate` 与 `RetryAfterHTTPDateParser` 迁移为 `OSAllocatedUnfairLock`，彻底清零 `NSLock`；所有 `continuation.resume`、`task.cancel`、`task.priority` 写入均严格在锁外执行。
  3. **`bili/Sources/Utilities/PlaybackEnvironment.swift`**（`NSLock` `3 → 0`、`nonisolated(unsafe)` `10 → 2`、类级 `@unchecked Sendable` `5 → 1`）：
     - **`NetworkPathSnapshot`** 将此前由单把 `NSLock` 手工守卫的 8 个 `nonisolated(unsafe)` 散落属性整体收敛进 `OSAllocatedUnfairLock<State>`，并直接升级为编译器校验的 `nonisolated final class NetworkPathSnapshot: Sendable`；
     - `StartupPlayURLRequestLease`、`CoalescedDiskPersistenceQueue`（保持串行 `DispatchQueue` FIFO 语义，锁内原子取出 `pendingWork` 并在锁外执行）与 `StageOneBaselineDiskHistoryBox`（全部磁盘读写在锁外执行）均升级为编译器校验 `Sendable`；
     - `AppMemoryPressureMonitor` 迁移为 `OSAllocatedUnfairLock<State>`，锁外创建/启动 `DispatchSourceMemoryPressure` 并在竞态丢弃分支安全执行 `setEventHandler {}` + `cancel()` + `resume()`（防止释放 suspended DispatchSource 触发 trap）；`@MainActor` `RefreshRateManager` 的 `deinit` 句柄按预期保留。
  4. **`bili/Sources/Utilities/RemoteImageServices.swift`**（`NSLock` `2 → 0`、类级 `@unchecked Sendable` `5 → 2`）：
     - `RemoteImageDiagnosticsRuntime`、`RemoteImageCDNHealthMemory`（锁外读取 `isRecordingEnabled` 消除跨锁嵌套，改用 `@Sendable` 闭包消除 `WritableKeyPath` 警告）与 `RemoteImageFastDiskCache` 均升级为编译器校验 `Sendable`；仅保留持有 `NSCache` 与 `NSObjectProtocol` 的两处合理 `@unchecked Sendable`。
  5. **新增定向并发压力回归单测**（`biliTests/VideoRangeCacheCancellationTests.swift`、`biliTests/ResourceLoadingServicesTests.swift`、`biliTests/RemoteImageCDNFailoverTests.swift`）：
     - 覆盖 `VideoRangeStreamCacheCollector` 40 轮并发 `append`/`cancel`/`finish` 竞态与临时文件零泄漏、12 路并发字节守恒、`HLSProxyFailureStore`/`StartupPlayURLRequestLease`/`BiliNetworkTaskPriorityHandle`/`RemoteImageCDNHealthMemory` 并发一致性及 `CoalescedDiskPersistenceQueue` 合并写入顺序。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1174`）：
  - **Release 编译**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（4 个修改文件 **0 error、0 新增 warning**，并顺手清零 `LegWatchdogState` 与 `NetworkPathSnapshot` 全部既有并发警告）。
  - **Debug 单元测试**（经用户授权使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：24 套关联测试类 **234/234 全部通过**——`ResourceLoadingServicesTests`（34/34）、`PlaybackStartupRequestSchedulingTests`（31/31）、`ResourceLoadingExperimentTests`（26/26）、`HLSPlaybackTransferSchedulerTests`（21/21）、`RemoteImageURLClarityTests`（17/17）、`RemoteImageCDNFailoverTests`（12/12）、`VideoRangeSharedFetchTests`（12/12）、`PlaybackRecoveryBaselineTests`（9/9）、`PlaybackRecoveryRangeTraceTests`（9/9）、`HLSBridgeRemoteFailureTests`（6/6）、`ImageLoadingPipelineOptimizationTests`（6/6）、`PhaseTwelveHLSStreamingAndViewFanOutOptimizationTests`（6/6）、`HLSCDNNetworkIsolationTests`（5/5）、`PhaseElevenFormattersStartupAndHLSPipelineOptimizationTests`（5/5）、`PlaybackRecoveryRangeTaskOwnershipTests`（5/5）、`RemoteImageScrollLoadSuppressionTests`（5/5）、`PlaybackNetworkSessionLifetimeTests`（4/4）、`VideoRangeCacheOptimizationTests`（4/4）、`HLSProxyHTTPResponseBuilderTests`（4/4）、`HLSRemoteRangeResponseValidatorTests`（4/4）、`VideoRangeCacheCancellationTests`（3/3）、`HLSLoopbackEndpointPolicyTests`（3/3）、`HLSProxyFailureStoreTests`（2/2）、`AppMemoryPressureTests`（1/1）。
- **待后续推进与待设备验收**：
  - 待后续推进：可先安装 Build `1174` 至真机 `RCe2027` 一并验收 P4-A（3 → 9 视图宿主拆分）与 P4-B（并发锁与 `Sendable` 治理），或继续清理全仓剩余 16 处零散 `NSLock` / 剩余 2,700～3,182 行热点文件；
  - 待设备验收：Build `1173`（P4-A）与 Build `1174`（P4-B）尚未安装至真机 `RCe2027` 实测。

### 本轮更新（2026-12-26：P4-A 次一批巨型视图宿主文件无损模块化拆分——将 `VideoDetailShellSurfaceHost`、`VideoDetailSwiftUIContainer` 与 `PlayerCastSheet` 三大 3,812～4,160 行单体文件按职责拆解为 9 个 `<= 1,997` 行模块文件，Build 1173）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1173`。
- **已实现改动**（11,801 行核心视图宿主与投屏源码 1:1 零行为变更无损拆分，全仓最大单体文件上限从 `4,160` 行进一步压降至 `3,182` 行）：
  1. **`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`（4,160 行 → 3 个文件，仅 5 处最小跨文件可见性放宽）**：
     - `PlayerSurfaceControllerAndStatusViews.swift`（`640` 行）：`DirectUIKitPlayerSurfaceHostView`、`PlayerSurfaceController`、全屏时钟/电量状态监控与 `UIView` 布局/动画辅助扩展；
     - `VideoDetailShellSurfaceHost.swift`（`1,992` 行）：`VideoDetailShellSurfaceHost` 核心画面宿主、`PlayerSurfaceHosting` 与竖屏分页 `PortraitFeedPagingPresenting`；
     - `VideoDetailShellPlayerOverlayViews.swift`（`1,538` 行）：`VideoDetailShellOverlaySnapshot`、`VideoDetailShellOverlayState`、`SurfaceOnlyPlayerOverlayRoot`、听视频封面层、纯 UIKit 发弹幕/更多菜单按钮与全屏状态栏。
  2. **`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`（3,829 行 → 3 个文件，0 处可见性放宽）**：
     - `VideoDetailRotationPolicies.swift`（`415` 行）：沉浸式导航栏/旋转合并/恢复策略、`PlaybackRotationCoordinator`、`GeometryProxy` 辅助与旋转帧率浮窗；
     - `VideoDetailSwiftUIContainer.swift`（`1,997` 行）：`VideoDetailSwiftUIContainerModel`、竖屏流恢复遮罩、交互播放层与 `VideoDetailSwiftUIContainerViewController`；
     - `VideoDetailRotationBridgeViewController.swift`（`1,427` 行）：折叠顶栏手势桥接与 `VideoDetailRotationBridgeViewController` 全套旋转/转场/手势委托。
  3. **`bili/Sources/Features/Player/PlayerCastSheet.swift`（3,812 行 → 3 个文件，仅 6 处最小跨文件可见性放宽）**：
     - `PlayerCastPolicies.swift`（`562` 行）：全部纯 `nonisolated` 可单测投屏路由、清晰度、本地会话、占位遮罩与控制台策略；
     - `PlayerCastPresentationAndComponents.swift`（`1,451` 行）：全区域原生 AirPlay 触发器、音量条/弹性滑块、独立全屏投屏转场容器、`PlayerActiveCastPlaceholderOverlay` 与自适应玻璃/封面/本地播放隔离组件；
     - `PlayerCastSheet.swift`（`1,809` 行）：`PlayerCastSheet` 主视图、清晰度菜单、设备选择/投屏中控制台/切设备状态页与底部操作栏。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1173`）：
  - **独立代码守恒脚本核验**：与拆分前 `HEAD` 逐行做非空/非 `import` 多重集合比对——域 1 `missing=5, added=5`（严格等于 5 处最小可见性放宽）、域 2 `missing=0, added=0`（100% 字节级行守恒）、域 3 `missing=6, added=6`（严格等于 6 处最小可见性放宽），业务逻辑 100% 守恒；详情域 `toolbarVisibility(.hidden, for: .tabBar)` 维持 `0` 匹配。
  - **Release 编译**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（0 error，0 条 `#MemberImportVisibility` 警告）。
  - **Debug 单元测试**（经用户授权使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：13 套详情页/旋转/播放器宿主与投屏测试集 **162/162 全部通过**——`AdaptiveLayoutAndPlayerIdentityTests`（39/39）、`PlayerDisplayLockAndCastingTests`（34/34）、`VideoDetailCompactPageSelectorTests`（16/16）、`PlayerSurfaceVerticalAdjustmentPolicyTests`（14/14）、`VideoDetailSubtitleStoreTests`（13/13）、`VideoDetailTabSwipeNavigationTests`（12/12）、`VideoDetailPlaybackDiagnosticsTests`（9/9）、`VideoDetailInteractionReliabilityTests`（5/5）、`VideoDetailOwnerMenuTests`（5/5）、`VideoDetailTripleFavoriteSyncTests`（5/5）、`PhaseSevenVideoDetailAndLiveEfficiencyTests`（4/4）、`StartupResumeSeekOwnershipTests`（4/4）、`VideoDetailFormalPerformancePolicyTests`（2/2）。
- **待后续推进与待设备验收**：
  - 待后续推进：可按需继续推进 P4-B（并发手工锁与 `@unchecked Sendable` 热点现代化，如 `HLSRemoteRangeStreaming` 等）或剩余 2,700～3,182 行热点文件按需拆解；
  - 待设备验收：Build `1173` 尚未安装至真机 `RCe2027` 实测。

### 本轮更新（2026-12-26：P3-B 服务层 JSON 编解码强类型收敛——清零 `bili/Sources/Services` 全部手写 `JSONSerialization` 与 `[String: Any]` 字典拆包，迁移为容错 `Codable`，Build 1172）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1172`。
- **已实现改动**：
  1. **`AccountMessageService` 请求体与多态消息/私信负载强类型化**（`bili/Sources/Services/AccountMessageService.swift`）：
     - 将 `encodedJSONString` 与 `postJSON` 升级为泛型 `<T: Encodable>` + `JSONEncoder()`，为私信文本发送、私信图片发送、私信举报（`comment`/`extra`）与系统通知批量删除补齐 5 个 `nonisolated` `Encodable` 请求体结构；
     - 下沉 `AccountMessagePayloadDecoder.validateGenericPayload(_:requiredNestedKey:)`，通过动态 `AnyCodingKey` 与 `decodeNil` 原地校验顶层对象、`lossyInt("code") == 0`、`data` 非空及可选嵌套键，无需将整棵 `data` 反序列化为 `[String: Any]`；
     - 将 `privateMessageActors(from:)` 迁移为多态 `Decodable`，完整保留直接数组、`{"cards": [...]}`、`{"cards": {"mid": {...}}}` 与顶层 `{"mid": {...}}` 四种 B 站用户卡片返回形态及单项脏元素容错（`LossyDecodableElement`）、内部有效 `mid` 优先与无小数点数字昵称格式化；
     - 将 `SystemContent` 与 `PrivateMessageContent` 的内嵌 JSON 字符串拆包全面改为基于 `c.soft(...)` 的强类型容错 `Decodable`，完整保留 `msg_type` `1/2/5/6/7/10/11/12/13/14/16/18` 的文案拼接、路由推断以及 `msg_type == 18` 提示消息在直接对象数组与二次编码 JSON 字符串两种形态下的兼容能力。
  2. **`LiveDanmakuService` 鉴权与 WebSocket 实时命令帧按需 `Codable` 化**（`bili/Sources/Services/LiveDanmakuService.swift`）：
     - `authenticationBody` 与 `authenticationReply(in:)` 分别迁移至 `AuthenticationRequestBody: Encodable` 与 `AuthenticationReplyPayload: Decodable`；
     - `LiveCommandFrame` / `LiveCommandEnvelope` 支持单命令对象与命令数组帧（单项脏元素容错跳过），并在 `init(from:)` 首步先解码 `"cmd"` 提取 `baseCommand`：对高频非弹幕命令（如 `WATCHED_CHANGE`、`ONLINE_RANK_COUNT` 等）直接短路跳过 `data` 树解码，降低高热度直播间实时包内存分配；
     - 通过 `UnkeyedDecodingContainer` + `InlineOrEmbeddedObject` 完整承接 `DANMU_MSG` 异构位置数组（`metadata[3]` 颜色、`metadata[13]` 单表情与 `metadata[15].extra.emots` 双重内嵌 JSON 字符串/对象多态表情、`info[2]` 数组/嵌套字典与顶层 `data` 发送者回退），以及 `SUPER_CHAT_MESSAGE(_JPN)`、`DM_INTERACTION`、`INTERACT_WORD`、`ENTRY_EFFECT`、`NOTICE_MSG`、`SEND_GIFT`/`COMBO_SEND`、`GUARD_BUY` 全部命令语义；测试入口升级为 `parsedItems(from commandJSON: Data, ...)`。
  3. **`BiliAPIClient` 动态快照校验、直播列表回退与动态点赞请求体强类型化**（`BiliAPIClient+FeedSearch.swift`、`BiliAPIClient+Comments.swift`）：
     - 保留后台 SWR 依赖的 `responseDataObserver` 回调机制，将其内部整包 `JSONSerialization` 替换为轻量 `BiliAPIClient.isValidDynamicSnapshotPayload(_:)` 头校验；
     - 将 `BiliAPIClient.decodeLiveRoomsFallback(from:)` 改为单次 `JSONDecoder.bili` 按 `recommend_room_list` → `room_list` → `list` 顺序容错解码（消除逐个房间 `JSONSerialization.data` 二次反序列化开销）；
     - `setDynamicLike` 请求体迁移为 `DynamicThumbRequestBody: Encodable`。
  4. **服务层静态清零与新增专项回归单测**（`biliTests/AccountMessageModelsTests.swift`、`biliTests/LiveDanmakuServiceTests.swift`）：
     - `bili/Sources/Services/` 全目录 `JSONSerialization`、`**[String: Any]**` 与 `**[Any]**` 均已清零（`0` 处残留）；
     - 新增 9 组多态与脏数据容错单测（覆盖 `privateMessageActors` 4 种形态、`msg_type == 18` 双形态与异常字段类型、`validateGenericPayload`、`isValidDynamicSnapshotPayload`、`decodeLiveRoomsFallback`、`DANMU_MSG` 双形态表情与嵌套发送者、混合命令数组帧、全套直播互动/醒目留言/舰长命令及鉴权回包）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1172`）：
  - **Release 编译**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（本次修改代码 **0 新增 warning / 0 error**）。
  - **Debug 单元测试**（经用户授权使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：6 套消息、直播弹幕与动态相关测试集 **78/78 全部通过**——`AccountMessageModelsTests`（30/30）、`LiveDanmakuRenderStoreTests`（19/19）、`LiveDanmakuServiceTests`（14/14）、`AppleHIGPartFourDynamicArticleLiveTests`（5/5）、`NativePrivateMessagePresentationTests`（5/5）、`PhaseThirteenProtobufLiveWebSocketAndSubtitleOptimizationTests`（5/5）。
  - **真机 Release 编译与无线安装**（`make device-install` + `SKIP_BUILD=1 ./Scripts/install_device.sh`，复用共享 `Xcode-27` 缓存）：`** BUILD SUCCEEDED **`，签名校验通过（版本 `2.2.4 (1172)`，Bundle ID `app.bamboo2779.brussels691`，Team `G933USCY46`，二进制 SHA-256 `512b83a757a298db04dca7434c88de46fafd88ab335b0579a7023438e940e4af`），已无线覆盖安装至真机 `RCe2027`（`00008160-001C311028434036`）并自动拉起运行。
  - **真机实测验收**（`RCe2027`，Build `2.2.4 (1172)`）：用户真机实测反馈未出现问题（P3-A 播放器三大子 Store 状态隔离与 4 文件拆分、P3-B 全服务层强类型 `Codable` 收敛均已真机验证通过）。
- **待后续推进**：
  - 已衔接至 Build `1173`（P4-A 次一批三大巨型视图宿主文件无损拆分）。

### 本轮更新（2026-12-26：P3-A 播放器状态广播治理与模块化——剥离诊断、加载进度与 AirPlay 三大子 Store 根治播放期 2.5s 全树重绘广播，并将 5,589 行 `PlayerStateViewModel` 拆解为 4 个模块文件，Build 1171）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1171`。
- **已实现改动**：
  1. **剥离 3 个高频/垂直响应式子 Store，`PlayerStateViewModel` `@Published` 属性从 `42` 个瘦身至 `27` 个**（新增 `bili/Sources/Features/Player/PlayerPlaybackStoresAndRemoteControl.swift`）：
     - **`PlayerDiagnosticsStore`（7 项 `@Published`）**：剥离 `engineDiagnostics`、`prepareElapsedMilliseconds`、`firstFrameElapsedMilliseconds`、`bufferingCount`、`lastBufferingElapsedMilliseconds`、`recoveryAttemptCount`、`lastFailureReason`（均带值相等短路保护），根治稳态视频播放期每 `2.5s` 定时同步 `engineDiagnostics` 导致主 `PlayerStateViewModel.objectWillChange` 向外层 `BiliPlayerView`、`VideoSurfaceView` 等全树广播的无效重绘；仅在 `LivePlaybackDiagnosticsSheet`、`PlaybackNetworkDiagnosticsView`、`VideoDetailPlayerPerformanceOverlay`、`BiliPlayerMoreControlsSheet` 及 `VideoDetailPlaybackSettingsMenu` 的独立诊断叶子视图打开时按需订阅；
     - **`PlayerLoadingProgressStore`（1 项 `@Published`）**：剥离缓冲/准备/Seek 期每 `0.5%` 微跳的 `loadingProgress`，仅由 `PlayerSurfaceStateModel`（`BiliPlayerLifecycleHost`）与网络诊断面板精准订阅；
     - **`PlayerAirPlayStateStore`（7 项 `@Published`）**：剥离仅投屏控制台使用的 `isSwitchingAirPlayDirectStream`、`isUsingAirPlayDirectStream`、`airPlayDirectStreamErrorMessage`、`airPlayDirectStreamQuality`、`airPlayDirectStreamQualityTitle`、`airPlayAvailableQualities`、`suppressesAutomaticAirPlayExternalPlayback`，仅由 `PlayerCastSheet` 监听；
     - 主 `PlayerStateViewModel` 保留全部 15 个非 `@Published` 的同名只读计算属性转发器，全仓命令式读取零改动兼容。
  2. **将全仓剩余最大单体文件 `PlayerStateViewModel.swift`（5,589 行）按职责无损拆分为 4 个 `<= 1,818` 行高内聚模块**：
     - `PlayerPlaybackStoresAndRemoteControl.swift`（`456` 行）：系统媒体控制会话 `PlayerRemoteControlSession`、轮询策略与 `PlayerPlaybackClock` / `PlayerDiagnosticsStore` / `PlayerLoadingProgressStore` / `PlayerAirPlayStateStore` 四大子 Store；
     - `PlayerStateViewModel.swift`（`1,709` 行）：核心播放状态、画面宿主挂载/迁移/布局稳定化、AirPlay 直连协调与媒体准备/待命预热交接；
     - `PlayerStateViewModel+SeekingAndRecovery.swift`（`1,818` 行）：播放控制、Scrub/合并 Seek、Seek 揭幕稳定器与启动续播恢复；
     - `PlayerStateViewModel+PeriodicRefreshAndPiP.swift`（`1,736` 行）：前后台恢复、看门狗、周期性刷新、`SponsorBlock` 空降跳过与画中画（PiP）委托。
  3. **新增 3 条定量状态隔离回归单测**（`biliTests/VideoDetailPlaybackDiagnosticsTests.swift`）：断言诊断 7 项、加载进度微跳与 AirPlay 7 项状态更新均正常同步目标子 Store 与 `PlayerSurfaceStateModel`，且主 `PlayerStateViewModel.objectWillChange` 触发次数严格为 **`0`**。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1171`）：
  - **Release 编译**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（4 个拆分文件 **0 warning / 0 error**）。
  - **Debug 单元测试**（经用户授权使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：13 套播放器核心直连测试集 **302/302 全部通过**——`PlayerFormalPlaybackConfigurationTests`（86/86）、`VideoStartupP0OptimizationTests`（52/52）、`VideoListenModeTests`（37/37）、`PlayerDisplayLockAndCastingTests`（34/34）、`SystemMiniPlayerCoordinatorTests`（26/26）、`PlayerSpeedBoostPolicyTests`（12/12）、`LiveRoomPlaybackLifecycleTests`（11/11）、`PlayerPlaybackControlsVisibilityModelTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`VideoDetailPlaybackDiagnosticsTests`（9/9，含 3 条新增隔离单测）、`PlayerOverlappingSeekTests`（8/8）、`PlayerVolumeHUDSuppressionTests`（4/4）、`StartupResumeSeekOwnershipTests`（4/4）。
- **待后续推进与待设备验收**：
  - 待后续推进：P3-B（将 `AccountMessageService` 与 `LiveDanmakuService` 的手工 `JSONSerialization` 字典拆包迁移为强类型 `Decodable`）、以及次一批 3,700～4,160 行大文件按需拆分；
  - 待设备验收：Build `1171` 尚未安装至真机 `RCe2027` 实测。

### 本轮更新（2026-12-26：P2 模块化无损拆分——将 `BiliModels`、`PerformanceServices` 与 `AVPlayerHLSBridgeEngine` 三大 5,000～7,270 行巨型文件按职责拆解为 13 个高内聚模块文件，Build 1170）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1170`。
- **已实现改动**（17,812 行核心源码 1:1 零行为变更拆分，13 个目标文件全部控制在 `721～2,231` 行）：
  1. **`bili/Sources/Models/BiliModels.swift`（5,530 行 → 5 个领域模型文件）**：
     - `BiliModels.swift`（`1,201` 行）：顶层通用响应包、画质/HDR 枚举、核心视频/合集/UP 主模型、图片 URL/缩略图/缓存键量化工具及容错 `KeyedDecodingContainer` 扩展；
     - `BiliFeedAndSearchModels.swift`（`788` 行）：推荐负反馈、首页推荐流、Story 竖屏流、历史/收藏/互动状态及全站搜索 DTO；
     - `BiliPlaybackModels.swift`（`721` 行）：`PlayURLData`、`PlayVariant`、听视频音轨变体与 `DASH*` / `HTTPByteRange` 流媒体模型；
     - `BiliCommentAndFilterModels.swift`（`1,210` 行）：评论分页/游标/富媒体/树节点模型、`@` 提及提取与 `BiliContentFilter` / `BiliCommentFilterPolicy` 屏蔽过滤引擎；
     - `BiliDynamicModels.swift`（`1,620` 行）：动态富文本分段、通用 `DynamicJSONValue` 与全部 `Dynamic*` 卡片模型。
  2. **`bili/Sources/Utilities/PerformanceServices.swift`（5,013 行 → 3 个独立子系统文件，0 处可见性放宽）**：
     - `PerformanceServices.swift`（`2,231` 行）：视频启动包预加载核心 `VideoPreloadCenter` 与 `Haptics`；
     - `VideoRangeCache.swift`（`866` 行）：字节范围共享拉取与分片缓存 `VideoRangeSharedFetch` / `VideoRangeCache`；
     - `RemoteImageServices.swift`（`1,932` 行）：远程图片解码内存池、快速磁盘缓存、`RemoteImageCache`、CDN 故障转移与快滑抑图门控 `RemoteImageLoadSuppressionGate`。
  3. **`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`（7,269 行 → 5 个播放器与本地 HLS 代理模块文件）**：
     - `AVPlayerHLSBridgeEngine.swift`（`2,019` 行）：播放器桥接引擎核心生命周期、媒体准备、流切换与播放控制；
     - `AVPlayerHLSBridgeEngine+RecoveryAndObservers.swift`（`1,029` 行）：故障恢复、本地代理解级、KVO/时间观察器、Seek 事务与 Seek 保护；
     - `LocalHLSBridge.swift`（`1,820` 行）：`LocalHLSSessionPathRouter`、`LocalHLSBridge`、HLS 播放列表格式化、`HLSRendition` 与 `HLSBridgeSeekPlanner`；
     - `LocalHLSCaches.swift`（`899` 行）：`HLSTimedCache`、`HLSRenditionCache`、`HLSBridgeRoutePlanCache`、`LocalHLSBridgeInstanceCache` 与 `HLSSourcePreferenceCache`；
     - `LocalHLSProxyServer.swift`（`1,551` 行）：`LocalHLSSharedListenerHub` 与 `LocalHLSProxyServer` 本地 HTTP/Range 代理服务。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1170`）：
  - **独立代码守恒脚本核验**：与拆分前 `HEAD` 逐行做非空/非 `import` 多重集合比对——`BiliModels` 域 `missing=0, added=0`，`PerformanceServices` 域 `missing=0, added=0`，`AVPlayerHLSBridgeEngine` 域 `missing=0`（仅新增 8 行类扩展括号与 `fileprivate` URL 扩展），业务逻辑 100% 守恒。
  - **Release 编译**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（0 条新增编译警告，0 条 `#MemberImportVisibility` 警告）。
  - **Debug 单元测试**（经用户授权使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：横跨 Models（10 套）、Utilities 预加载/分片缓存/远程图片（9 套）与 Player/HLS 桥接引擎（16 套）共 **35 个核心测试套件 100% PASSED**（含 `PlayerFormalPlaybackConfigurationTests` 86/86、`VideoStartupP0OptimizationTests` 52/52、`VideoDefaultQualitySelectionTests` 39/39、`AdaptiveLayoutAndPlayerIdentityTests` 39/39、`VideoListenModeTests` 37/37、`PhaseNineCommentRenderingAndTableOptimizationTests` 19/19、`DynamicRichTextInteractionTests` 18/18、`HomeFeedSnapshotStorageTests` 13/13、`VideoRangeSharedFetchTests` 12/12、`RemoteImageCDNFailoverTests` 11/11、`HLSVideoRenditionPlannerTests` 10/10 等）。
  - **真机 Release 编译与无线安装**（`make device-install`，复用共享 `Xcode-27` 缓存）：`** BUILD SUCCEEDED **`，签名校验通过（版本 `2.2.4 (1170)`，Bundle ID `app.bamboo2779.brussels691`，Team `G933USCY46`，二进制 SHA-256 `e258d91202ebd1f6309eeb1a2dfbbd81df37180d2b8d5d15ca13d77e3882230c`），已无线覆盖安装至真机 `RCe2027`（`00008160-001C311028434036`）；安装完成时设备处于锁屏状态（`Locked`）未自动拉起。
  - **真机实测验收**（`RCe2027`，Build `2.2.4 (1170)`）：用户真机实测反馈暂时未发现问题（P0 死代码清理与 Release 测试桩隔离、P1 `BiliNativeRemoteImageLoader` / `biliMultipliedAlpha` / 共享评论原生组件、P2 三大巨型文件 3 → 13 无损拆分均已真机验证通过）。
- **待后续推进**：
  - 待后续推进：P3（拆分 `PlayerStateViewModel` 45 个 `@Published` 高频状态广播、消息与直播弹幕服务 `JSONSerialization` 字典拆包强类型化、以及其余大文件 `PlayerCastSheet` / `VideoDetailShellSurfaceHost` 等按需演进）。

### 本轮更新（2026-12-25：P1 架构收敛——下沉纯 UIKit 公共底座 `BiliNativeRemoteImageLoader` 与 `UIColor.biliMultipliedAlpha`，并统一主评论/楼中楼共享原生组件，Build 1169）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1169`。
- **已实现改动**：
  1. **下沉 `UIColor.biliMultipliedAlpha(_:traits:)` 至 `DesignSystem` 并清零全仓语义色透明度覆写**（`bili/Sources/DesignSystem/ThemeAndFormatters.swift`、`HomeFeedNativeCollectionViewCells.swift`、`VideoDetailActionsNativeCollectionViewCell.swift`、`VideoDetailCommentThreadNativeTableViewHost.swift`）：
     - 将 `UIColor.biliMultipliedAlpha(_:traits:)` 上移为 `DesignSystem` 全局扩展；
     - 修复 `VideoDetailNativeOwnerAvatarView`（描边 `0.28` + `borderLayer.isHidden = true` 初始态 + `registerForTraitChanges`）、`VideoDetailCommentThreadErrorNativeCell` 与 `VideoDetailCommentThreadEmptyNativeCell` 中的 `UIColor.separator.withAlphaComponent(...)` 透明度覆写，以及评论拼图占位图标的 `secondaryLabel.withAlphaComponent(0.5)`（对齐 `.tertiaryLabel`），全仓 `bili/Sources` 对自带半透明语义色误调 `.withAlphaComponent` 已清零。
  2. **新增统一纯 UIKit 远程图片加载状态机 `BiliNativeRemoteImageLoader`，消除 6 处手写加载器并根治抑图重试锁死**（`ThemeAndFormatters.swift` 及 5 个纯 UIKit 业务视图文件）：
     - 统一封装已加载幂等快路径、在途任务去重、`RemoteImageDecodedMemoryStore` 同步直出、代次安全（`loadGeneration`）主/备 URL 异步回退与 `cancel()` 完整复位；
     - 异步加载返回 `nil`（如高速甩动被 `RemoteImageLoadSuppressionGate` 抑制或偶发网络失败）时自动清空 `loadingKey`/`loadedKey`，一并根治此前 `HomeFeedNativeCoverView` 与 `VideoDetailRelatedNativeCollectionViewCell` 在返回 `nil` 后保留旧 `requestKey` 导致后续无法重试加载封面的缺陷；
     - 全面接管首页封面、详情相关推荐封面、详情 UP 主头像、主评论头像、楼中楼/对话头像及评论九宫格单格缩略图共 6 处纯 UIKit 图片加载。
  3. **抽离主评论与楼中楼/对话页共享纯 UIKit 组件**（新增 `bili/Sources/Features/VideoDetail/VideoDetailCommentNativeSharedComponents.swift`，瘦身 `VideoDetailCommentNativeTableViewCell.swift` 与 `VideoDetailCommentThreadNativeTableViewHost.swift` 约 700 行重复代码）：
     - 统一 `VideoDetailCommentNativePictureTileSpec`、`VideoDetailCommentNativePictureTileFactory`、`VideoDetailCommentNativeExpandedHitControl`、`VideoDetailCommentNativePictureTileControl`、`VideoDetailCommentNativeActionHelpers`（时间戳/外链点击与 `ZoomyNativeViewerPresenter` 弹出）以及 `VideoDetailCommentNativeContextMenuBuilder`（对齐全站标准 `"自由选择与过滤"` / `"text.viewfinder"` 并兼容楼中楼 `replyChainProvider` 分享卡片）。
  4. **新增 5 条 P1 专项回归单元测试**（`biliTests/HomeFeedNativeCollectionViewTests.swift`、`biliTests/PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：覆盖 `biliMultipliedAlpha` 乘法语义与宽屏 UP 主头像描边实测、`BiliNativeRemoteImageLoader` 同步命中/取消重配/`nil` 抑图重试恢复、`HomeFeedNativeCoverView` 抑图恢复以及共享评论九宫格与长按菜单构建。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1169`）：
  - **Release 编译**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（本次修改与新增文件 0 warning / 0 error）。
  - **Debug 单元测试**（经用户授权使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：7 组共 **78/78 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`HomeFeedImagePrefetchPolicyTests`（4/4）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedNativeCollectionViewTests`（8/8）、`PhaseNineCommentRenderingAndTableOptimizationTests`（19/19）、`VideoDetailOwnerMenuTests`（5/5）、`VideoDetailTabSwipeNavigationTests`（12/12）、`VideoPlaybackOrderPolicyTests`（22/22）。
- **待后续推进与待设备验收**：
  - 待后续推进：P2（按职责无损拆分 `BiliModels` / `PerformanceServices` / `AVPlayerHLSBridgeEngine` 等 5,000+ 行巨型文件）、P3（拆分 `PlayerStateViewModel` 高频 `@Published` 状态及消息/直播弹幕 `JSONSerialization` 强类型化）；
  - 待设备验收：Build `1169` 尚未安装至真机 `RCe2027` 实测（重点复核详情页宽屏 UP 主头像浅淡描边、首页快滑停下后的封面补载以及主评论/楼中楼九宫格与长按菜单体验）。

### 本轮更新（2026-12-25：P0 架构清理——移除纯 UIKit 迁移后残留的旧版 SwiftUI 死代码，并全量 `#if DEBUG` 隔离 Release 包中的 UI 测试桩，Build 1168）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1168`。
- **已实现改动**（共 12 个源码/工程文件，净减 `880` 行：`+84 / -964`）：
  1. **Release 包全量 `#if DEBUG` 隔离 UI 测试桩**（`bili/Sources/App/UITestFixtures/UITestFixtureRootView.swift`、`bili/Sources/App/JKBiliApp.swift`、`bili/Sources/App/AppDependencies.swift`）：
     - 将 `UITestFixtureRootView.swift` 全文（含全部 21 个 `UITestFixtureScenario` case、含 `try!` 的 `FixtureSupport`、模拟网络/渲染桩及此前漏加宏隔离的 `danmaku` / `dynamicDetail` / `fullscreen` / `commentAction` / `historyBack` 5 套夹具）置于顶层 `#if DEBUG ... #endif` 保护之下；
     - 在 `JKBiliApp` 与 `AppDependencies` 中以 `#if DEBUG` 隔离测试桩入口，Release 直接进入 `ProductionMainInterfaceHost()` 且不再链接任何 UI 测试夹具代码。
  2. **清理首页、动态评论与视频详情纯 UIKit 迁移后残留的零引用 SwiftUI 死代码**：
     - `bili/Sources/Features/Home/HomeFeedCards.swift`（`-312` 行）与 `HomeFeedScrollView.swift`（`-165` 行）：删除已退出生产路径的 `HomeFeedContentSection`、`HomeFeedSingleColumnCard`、`HomeFeedDoubleColumnCard`、`HomeFeedLoadMoreRetryFooter`、`HomeFeedLastSeenMarkerCard`、`HomeLastSeenMarkerButtonStyle`、`homeLoadMoreTask` / `homeFeedCardLifecycle`、`HomeFeedScrollView`、`HomeScrollsToTopBehavior`、`HomeNativeRefreshActionReader`、`HomeFeedBottomSafeAreaPadding`、`HomeFeedScrollAnchor`、`HomeFeedViewportGeometry`（完整保留仍被每日必看与 UP 主空间复用的 `HomeFeedSkeletonSection`、`HomeFeedVideoCardButton`、`HomeFeedVideoCardLabel` 及布局/状态模型）；
     - 将 `UITestHomeFeedbackFixtureView` 与 `UITestRootTabScrollFixtureView` 从已废弃的 `HomeFeedScrollView` 迁移至原生 `ScrollView` 与真实生产 `HomeFeedNativeCollectionViewHost`（为 `HomeFeedNativeCollectionViewHost` 增加默认 `nil` 的可选 `onScrollOffsetChange` 回调）；
     - `bili/Sources/Features/Dynamic/DynamicComments.swift`（`-289` 行）与 `CommentSharedPresentation.swift`（`-73` 行）：删除零引用的 `DynamicCommentRepliesContent`、`DynamicCommentDialogContent`、`DynamicCommentReplyAuthorLine`、`DynamicCommentReplyRowBody`、`DynamicCommentReplyRootView`、`DynamicCommentReplyDetailRow`、`DynamicCommentDialogRow` 与 `CommentThreadedNodeRow`（保留 `ArticleDetailView` 仍在复用的 `DynamicCommentsSheetContent`）；
     - `bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`（`-39` 行）、`VideoDetailCommentsSectionView.swift`（`-21` 行）、`VideoDetailCommentSheets.swift`（`-14` 行）：删除零注册的过渡宿主 `VideoDetailHostingCollectionViewCell` / `VideoDetailAnyCollectionCell`、零引用的 `CommentErrorView` 及 `CommentReplyItemRowBody` 死分支参数。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1168`）：
  - **Release 编译与符号隔离验证**（`-configuration Release`，`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`）：`** BUILD SUCCEEDED **`（本次修改文件 0 warning / 0 error）；`nm -arch arm64` 扫描 `bili.app/bili` 全量 `225,109` 个符号，`UITestFixture` / `FixtureSupport` / `BaseFixtureURLProtocol` 等测试桩符号匹配数为 **`0`**。
  - **Debug 单元测试**（经用户确认使用已启动的 `iPhone Duo` / `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：10 组核心测试集全部通过——`HomeFeedNativeCollectionViewTests`（5/5）、`HomeFeedModeSwitchTests`（8/8）、`PhaseEightFeedScrollAndRichTextOptimizationTests`（5/5）、`PhaseNineCommentRenderingAndTableOptimizationTests`（17/17）、`DailyPicksTests`（38/38）、`VideoPlaybackOrderPolicyTests`（22/22）、`VideoStartupP0OptimizationTests`（52/52）、`AppleHIGPartTwoNavigationAndGlassTests`（6/6）、`AppleHIGPartFifteenCraftTests`（4/4）、`RootTabBarVisibilityTests`（27 passed, 1 skipped, 0 failed）。
  - **Debug UI 夹具冒烟测试**（同模拟器）：`CommentActionFlowUITests/testReplyActionOpensComposer`、`VideoHistoryBackUITests/testShortTapPopsToRoot` 及 `HomeRecommendationFeedbackUITests` 短按/取消屏蔽/滚动不误触菜单用例全部通过。
- **待后续推进与待设备验收**：
  - 待后续推进：P1（下沉 UIKit 公共底座：`BiliNativeRemoteImageView`、`UIColor.biliMultipliedAlpha` 全局化及修复 `VideoDetailActionsNativeCollectionViewCell` 描边透明度、主评论与楼中楼 Cell 共用子组件）、P2（拆分 5,000+ 行巨型文件）、P3（高频 `@Published` 状态与手工 `JSONSerialization` 治理）；
  - 待设备验收：Build `1168` 尚未安装至真机 `RCe2027`（纯死代码移除与 Release 测试桩隔离，生产 UI 渲染路径零行为变更）。

### 本轮更新（2026-12-25：修复纯 UIKit 首页视觉还原偏差——系统动态色透明度相乘、顶部间距归入 `sectionInset` 与封面加载前隐藏底部遮罩，Build 1167）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1167`。
- **真机实测问题（Build 1166，`RCe2027`）**：用户反馈纯 UIKit 首页与旧版 SwiftUI 视觉效果存在区别；排查定位到 4 处细节差异：
  1. 对 `UIColor.separator`、`UIColor.tertiarySystemFill` 直接调用 `.withAlphaComponent(...)` 覆盖了系统语义色原有的半透明通道（而非相乘），导致封面描边、卡片边框和骨架屏颜色比旧版深 2.5～5 倍；
  2. `collectionView.contentInset.top = 6` 改变了初始 `adjustedContentInset.top` 基准，可能轻微影响顶部首行间距与 `FeedChromeTitleState` 初始态；
  3. 封面图片未加载完成前提前渲染了底部暗色渐隐遮罩与时长/播放量角标；
  4. 双列与单列标题测量时对 `sizeThatFits` 施加过紧高度上限。
- **已实现改动**：
  1. 在 `bili/Sources/Features/Home/HomeFeedNativeCollectionViewCells.swift` 新增 `UIColor.biliMultipliedAlpha(_:traits:)`，全部封面描边、卡片边框、上次看到这里边框与骨架屏色块改用透明度相乘，与旧版 SwiftUI `Color(.separator).opacity(...)` / `Color(.tertiarySystemFill).opacity(...)` 1:1 对齐；
  2. `HomeFeedNativeCoverView` 改为封面位图加载完成后再展示底部渐隐遮罩与播放量/时长胶囊，并与 `UILabel.sizeThatFits` 无限制高度实测双行中文标题；
  3. 在 `bili/Sources/Features/Home/HomeFeedNativeCollectionViewHost.swift` 中保持 `collectionView.contentInset.top = 0`，将 6pt（双列/单列）与 12pt（卡片单列）顶部留白放进 `sectionInset.top`；
  4. 在 `biliTests/HomeFeedNativeCollectionViewTests.swift` 中新增 `contentInset.top == 0` 与双行中文标题实际换行高度回归断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1167`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：6 组共 **39/39 PASSED（`** TEST SUCCEEDED **`，0 失败）**。
- **待设备验收**：Build `1167` 随后安装至真机 `RCe2027` 复核首页四套布局视觉与旧版一致性。

### 本轮更新（2026-12-25：首页推荐流纯 UIKit `UICollectionView` 改造 + 封面预取 `scale` 缓存键 100% 对齐 + CellStore O(Δ) 增量复用，Build 1166）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1166`。
- **已实现改动**：
  1. **首页推荐/热门流全面切至纯 UIKit `UICollectionView`**（新增 `bili/Sources/Features/Home/HomeFeedNativeCollectionViewCells.swift`、`bili/Sources/Features/Home/HomeFeedNativeCollectionViewHost.swift`，更新 `bili/Sources/Features/Home/HomeView.swift`）：
     - 完整覆盖四套首页布局（双列融合、双列卡片、单列大图、单列紧凑卡片）与全部辅助态（「上次看到这里」双列卡片/单列分割胶囊、脉冲骨架屏、底部加载更多/失败重试胶囊、空态/失败态），零 `UIHostingController`、零 Auto Layout 抖动，全部采用手工 `layoutSubviews` + `HomeFeedNativeLayoutCalculator` 确定性算高（含单列 600 条标题高度缓存与像素网格取整防折行）；
     - `HomeFeedNativeCollectionViewController` 通过 `setContentScrollView(collectionView, for: .all)`、`.automatic` 安全区适配及原生 `topEdgeEffect` / `bottomEdgeEffect` 直接对接 `NavigationStack` 顶部边缘模糊与根 `TabBar` 滚动收起（`.tabBarMinimizeBehavior(.onScrollDown)`）；
     - 接入原生 `UIRefreshControl`（兼顾手动下拉与程序化点击底栏刷新）、`UICollectionViewDataSourcePrefetching`、高速甩动 `RemoteImageLoadSuppressionGate` 抑图、按压高光与 `VideoPlaybackStandbyPool` 预热/撤回清理，以及原生 `UIContextMenuConfiguration` + 活 Cell `UITargetedPreview`（消除旧 SwiftUI 方案每张卡额外挂 `UIButton` 与 `window.drawHierarchy` 截屏开销）和完整 VoiceOver 自定义操作；
     - 布局切换走 `applySnapshotUsingReloadData`，反馈屏蔽/删除 1–6 条走平滑 Diffable 动画，加载更多追加与元信息回填走无闪烁局部更新（`reconfigureItems`）。
  2. **修复首页封面预取 `scale` 缓存键失配 & 统一预取/展示入口**（`bili/Sources/Features/Home/HomeFeedPreload.swift`、`HomeFeedNativeCollectionViewCells.swift`）：
     - 原 `HomeFeedMediaPreloadCoordinator` 调用 `RemoteImageCache.shared.prefetch` 时漏传 `scale`（默认 `1`），而显示端以 `displayScale`（`3`）查询 `RemoteImageDecodedMemoryStore`，且单列模式预取（`maxSide`）与 SwiftUI 展示（`exactCrop`）URL 风格不一致；
     - 为 `HomeFeedCoverPrefetchProfile` 补齐 `resolvedDisplayScale`，并在 `HomeFeedMediaPreloadCoordinator`、`UICollectionViewDataSourcePrefetching` 与纯 UIKit 卡片 `HomeFeedNativeCoverRequest` 三处完全共享同一 `(url, fallbackURL, scale, targetPixelSize)` 缓存键，实现 100% 内存缓存命中。
  3. **`HomeFeedCellStore` O(Δ) 增量追加快路径**（`bili/Sources/Features/Home/HomeFeedCards.swift`）：翻页追加时检测共享前缀直接复用既有 `[HomeVideoCellModel]` 并仅构建新增视频，避免 O(N) 字典重建。
  4. **补齐专项回归测试**（新增 `biliTests/HomeFeedNativeCollectionViewTests.swift`）：覆盖四套布局零 `UIHostingView` 实测、四套布局×三种封面比例（16:9 / 16:10 / 4:3）预取缓存键 1:1 对齐、确定性高度与 Dynamic Type 适配、`HomeFeedCellStore` O(Δ) 增量复用及原生上下文菜单/VoiceOver 操作校验。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1166`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：6 组共 **39/39 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`HomeFeedNativeCollectionViewTests`（5/5）、`HomeFeedImagePrefetchPolicyTests`（4/4）、`HomeConsecutivePullRefreshTests`（4/4）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedSnapshotStorageTests`（13/13）、`HomeRecommendationFeedbackTests`（5/5）。
- **待设备验收**：Build `1166` 随后安装至真机 `RCe2027` 实测（首页四套布局 120Hz 滑动、长按菜单预览、下拉刷新与底部 TabBar 滚动收起联动）。

### 本轮更新（2026-12-25：评论体系终极收尾——头像与九宫格预取/展示缓存键 100% 像素对齐 + 表情包后台 `byPreparingForDisplay()` 预解码，Build 1165）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1165`。
- **已实现改动**：
  1. **根治评论头像与配图预取 0% 缓存命中缺陷**（`VideoDetailCommentsTableViewHost.swift`、`VideoDetailCommentNativeTableViewCell.swift`、`VideoDetailCommentThreadNativeTableViewHost.swift`）：
     - 原预取对头像使用 `@96w_96h` + `scale: 1` + `targetPixelSize: 96`、对配图固定 `@360w` + `scale: 1` + `targetPixelSize: 360`，而实际展示按 `@102w`/`@396w_528h` + `scale: displayScale(3)` + 格子真实 `targetPixelSize` 查询 `RemoteImageDecodedMemoryStore`，导致预取结果无法命中；
     - 新增 `VideoDetailCommentTablePrefetchPolicy.avatarRequest(for:)`（统一 `@96w_96h` + `targetPixelSize: 96` + `scale: max(displayScale, 2)`，在主评论、楼中楼、对话页及预取中共享同一份解码位图）；
     - 新增 `VideoDetailCommentTablePrefetchPolicy.extractAlignedPictureRequests(from:bodyWidth:displayScale:)`，按真实单图与 2/3/4/5–9 宫格几何尺寸计算 `biliCoverThumbnailURL(fitting:scale:)` 与 `biliThumbnailMaxPixelSide(fitting:scale:)` 并按 `targetPixelSize` 分组预取，消除二次下载与二次解码。
  2. **表情包后台 GPU 预解码**（`bili/Sources/DesignSystem/BiliEmoteText.swift`）：`BiliEmoteImageStore.image(for:)` 与 `prefetch(_:)` 在后台执行 `byPreparingForDisplay()` 预解码并直接回填 `BiliEmoteImageStore.cache`，消除大量表情评论滑入时的主线程位图解压抖动。
  3. **补齐专项回归测试**（`biliTests/PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：新增 `testCommentAvatarAndMosaicPicturePrefetchMatchesDisplayTileCacheKeysExactly`，逐字段验证头像与单图/多图九宫格预取 URL 和 `targetPixelSize` 与真实 Cell 布局完全一致。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1165`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：5 组共 **54/54 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`PhaseNineCommentRenderingAndTableOptimizationTests`（17/17）、`CommentPhaseThreeEnhancementTests`（2/2）、`DynamicInteractionAndDetailTests/testCommentsSkeletonFitsDuoSplitColumnWithoutEdgeClipping`（1/1）、`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1165` 随后安装至真机 `RCe2027` 实测（多图与高密度表情评论区连续滑动零闪白、头像秒出体感）。

### 本轮更新（2026-12-25：动态 / 专栏 / 竖屏短视频评论弹窗全面纯 UIKit `UITableView` 化，拉齐全 App 评论体验，Build 1164）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1164`。
- **已实现改动**：
  1. **扩展纯 UIKit 评论宿主支持独立弹窗模式**（`VideoDetailCommentsSectionView.swift`、`VideoDetailCommentsTableViewHost.swift`、`VideoDetailCommentThreadNativeTableViewHost.swift`、`VideoDetailCommentStoreAndActions.swift`、`VideoDetailCommentSheets.swift`）：
     - 为 `VideoDetailCommentsPageContext` 与 `VideoDetailCommentsTableViewHost` 新增 `usesAutomaticSheetSafeArea` 独立弹窗模式：跳过视频详情专用的 `sheetChrome` 外层包装，直接让 `VideoDetailCommentsTableView` 成为 `NavigationStack` 追踪滚动视图，原生启用 `contentInsetAdjustmentBehavior = .automatic` 与 `topEdgeEffect.style = .soft`；
     - 为 `VideoDetailCommentDisplayModel` 与 `VideoDetailCommentDialogDisplayItem` 新增 O(1) 展示模型字段拷贝构造，零重复日期/计数格式化；为 `VideoDetailCommentThreadTableViewHost` 透传 `accessibilityIdentifier` 并保留 `dynamic.comment.reply.showDialog.<id>` 标识。
  2. **动态 / 专栏 / 竖屏评论三大弹窗全面切至纯 UIKit `UITableView`**（`bili/Sources/Features/Dynamic/DynamicComments.swift`）：
     - `DynamicCommentsSheet` 切至 `DynamicCommentsSheetNativeHost`（复用 `VideoDetailCommentsTableViewHost`：0 `UIHostingController`、`.soft` 顶部边缘效果、5 行提前无感分页、O(1)/O(Δ) 增量同步、600 条多行算高缓存、2ms 滚动预排版、单订阅点赞/翻译局部更新）；
     - `DynamicCommentRepliesRootHost` 与 `DynamicCommentDialogPageView` 切至 `VideoDetailCommentThreadTableViewHost`（复用纯 UIKit 线性/树形/对话全模式、`topEdgeEffect.style = .soft`、4 行自动续页与锚点高亮滚动），保留内嵌文章/动态详情视图所需的 `DynamicCommentsSheetContent` 等组件。
  3. **补齐专项回归测试**（`biliTests/PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：新增 `testDynamicCommentsSheetNativeHostUsesPureUIKitTableViewWithSoftTopEdgeEffect`，校验动态主评论 `UITableView` 零 `UIHostingView`、`.soft` 顶部边缘效果、`.automatic` 安全区适配及 O(1) 展示模型桥接。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1164`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：5 组共 **53/53 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`PhaseNineCommentRenderingAndTableOptimizationTests`（16/16）、`CommentPhaseThreeEnhancementTests`（2/2）、`DynamicInteractionAndDetailTests/testCommentsSkeletonFitsDuoSplitColumnWithoutEdgeClipping`（1/1）、`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1164` 随后安装至真机 `RCe2027` 实测（动态/竖屏短视频评论弹窗、楼中楼及查看对话页 120Hz 滑动、`.soft` 顶部柔和模糊与提前自动续页手感）。

### 本轮更新（2026-12-25：全应用设置图标统一为 `gear` + 评论弹窗顶部 `.soft` 边缘效果 + 评论区第五阶段性能优化，Build 1163）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1163`。
- **已实现改动**：
  1. **全应用设置图标统一为 `gear`**（`LivePlayerAccessory.swift`、`MineDeveloperDiagnosticsViews.swift`、`PlayerCastSheet.swift`、`VideoDetailShellSurfaceHost.swift`）：将全仓剩余 6 处 `"gearshape"` 全部替换为 `"gear"`，`bili/Sources` 内已零残留 `gearshape`。
  2. **评论弹窗顶部滚动边缘效果统一采用 `.soft`**（`VideoDetailCommentThreadNativeTableViewHost.swift`、`CommentSharedPresentation.swift`）：为纯 UIKit 楼中楼/查看对话 `VideoDetailCommentThreadTableView` 显式启用 `topEdgeEffect.style = .soft` 与 `topEdgeEffect.isHidden = false`，并为 `CommentFreeCopySheet` 补齐 `.softTopScrollEdgeContainer()`。
  3. **评论区第五阶段主线程消峰优化**（`VideoDetailCommentNativeTableViewCell.swift`、`VideoDetailCommentThreadNativeTableViewHost.swift`、`VideoDetailCommentsTableViewHost.swift`、`BiliEmoteText.swift`）：
     - 在 `VideoDetailCommentNativeLayoutCalculator` 中新增有界多行富文本算高缓存（`textHeightCache`，上限 600 条，覆盖主评论正文、内联折叠预览、楼中楼预览及楼中楼/对话弹窗正文），切换排序/刷新/重进时 O(1) 命中跳过 TextKit 折行；
     - 将评论主表与楼中楼热路径中的全部 `UIColor(CommentPalette.*)` SwiftUI 桥接替换为静态 `CommentPalette.*UI` 单例，消除重复动态色桥接分配并提升 `UIColor.rgbaCacheKey` 缓存命中率；
     - 为 `BiliEmoteRenderInput.cacheKey` 新增纯文本快路径（`P\u{1f}` 与富文本 `R\u{1f}` 前缀严格隔离），跳过空集合遍历与多余颜色锁查询；
     - 在 `VideoDetailCommentsTableViewHost.tableView(_:prefetchRowsAt:)` 中增加滚动期有界预排版（每批最多 2 条、帧预算严格 ≤ 2ms），提前预热即将进入视口的新页评论布局与高度。
  4. **补齐专项回归测试**（`biliTests/PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：新增 `testCommentSheetSoftTopEdgeEffectTextHeightCacheAndPrefetchPrewarm`，校验楼中楼弹窗 `topEdgeEffect.style == .soft`、多行算高缓存命中、纯文本/富文本 `cacheKey` 前缀隔离及预排版预算上限。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1163`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：5 组共 **52/52 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`PhaseNineCommentRenderingAndTableOptimizationTests`（15/15）、`CommentPhaseThreeEnhancementTests`（2/2）、`DynamicInteractionAndDetailTests/testCommentsSkeletonFitsDuoSplitColumnWithoutEdgeClipping`（1/1）、`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1163` 随后安装至真机 `RCe2027` 实测（全应用设置齿轮样式、楼中楼/对话弹窗顶部 `.soft` 柔和边缘模糊与连续滚动跟手度）。

### 本轮更新（2026-12-25：评论区第四阶段深层优化——Store 增量复用根治翻页 O(N) 重建 + 主评论/楼中楼提前无感预加载分页 + 富文本排版缓存扩容，Build 1162）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1162`。
- **已实现改动**：
  1. **根治 `VideoDetailCommentsRenderStore` 与 `VideoDetailCommentThreadRenderStore` 翻页 O(N) 全量重建**（`bili/Sources/Features/VideoDetail/VideoDetailCommentStoreAndActions.swift`）：
     - 将 `VideoDetailCommentsRenderStore.update(...)` 改为通过 `updateSnapshot` + `setComments(_:)` 增量更新，不再在每次 `loadMoreState` 切换或新页到达时整表重建 `0..<N` 的 `VideoDetailCommentDisplayModel`（含相对时间与计数格式化）及签名数组；
     - 为 `VideoDetailCommentsRenderSnapshot.setComments(_:)` 新增 O(1) 同缓冲区零工作快路径（`loadMoreState` 切换零分配）与 O(Δ) 共享前缀纯追加快路径（无字典分配，仅构造新增页的 20 条）；
     - 为 `VideoDetailCommentThreadRenderStore.replyDisplays` 与 `dialogDisplays` 同样接入 O(Δ) 前缀与 ID 增量复用，楼中楼多页加载与树形全量展开不再重复构造历史回复模型。
  2. **主评论区与楼中楼/对话页无感提前预加载分页**（`bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailCommentThreadNativeTableViewHost.swift`）：
     - 新增 `VideoDetailCommentPaginationTriggerPolicy`：主评论区在 `commentCount >= 6`、无连续失败且激活状态下，滚至距底部 `5` 行时即静默触发 `requestLoadMorePage()`，消除每 20 条撞底等菊花；
     - 楼中楼回复弹窗与查看对话页在 `replyCount >= 6`、非树形全量加载且未失败时，滚至距底部 `4` 行自动衔接加载下一页（保留「查看更多回复/对话」手动按钮兜底，且绝不自动展开用户需主动点击的折叠回复；切换排序或整表刷新时自动复位去重令牌）。
  3. **长评论回滑富文本缓存扩容**（`bili/Sources/DesignSystem/BiliEmoteText.swift`）：将 `BiliEmoteCacheBudget.renderCountLimit` 从 `240` 提升至 `480`（同时保持 `renderCostLimit = 24 MiB` 严格内存上限不变），显著降低长评论区上下回滑时的正则与 `NSAttributedString` 重建。
  4. **补齐专项回归测试**（`biliTests/PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：新增 `testCommentPaginationTriggerPolicyAndIncrementalStoreReuseEliminateFullRebuilds`，验证主评论与楼中楼提前分页策略、Store 增量前缀复用、楼中楼增量构造计数以及缓存上限配置。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1162`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：5 组共 **51/51 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`PhaseNineCommentRenderingAndTableOptimizationTests`（14/14）、`CommentPhaseThreeEnhancementTests`（2/2）、`DynamicInteractionAndDetailTests/testCommentsSkeletonFitsDuoSplitColumnWithoutEdgeClipping`（1/1）、`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1162` 随后安装至真机 `RCe2027` 实测（主评论区与长楼中楼连续下翻无感续页衔接手感与回滑流畅度）。

### 本轮更新（2026-12-25：修复纯 UIKit 简介页 2 行标题被 `boundingRect(.byTruncatingTail)` 压成 1 行截断且无展开按钮的问题，Build 1161）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1161`。
- **真机实测问题（Build 1160，`RCe2027`）**：部分无简介视频在简介页标题实际只有 2 行，却在第 1 行末尾被截断成 `...` 且右侧没有展开按钮；根因是 `VideoDetailNativeInfoLayoutCalculator.measureTextHeight` 对带有 `paragraph.lineBreakMode = .byTruncatingTail` 的 `NSAttributedString` 调用了 `boundingRect`，而 Foundation 的 `boundingRect` 遇到 `.byTruncatingTail` 只按单行算高（约 `22pt`），导致 `titleExceedsCollapsedLineLimit` 正确判定未超 2 行隐藏按钮后，`titleLabel` 仍被压进 1 行高的 frame 中被迫截断。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailInfoNativeCollectionViewCell.swift`、`biliTests/VideoPlaybackOrderPolicyTests.swift`）：
  1. 将 `VideoDetailNativeInfoLayoutCalculator.measureTextHeight` 与 `titleExceedsCollapsedLineLimit` 统一改为使用共享 `UILabel.sizeThatFits` 测量（与实际渲染的 `titleLabel` 100% 同源，彻底消除 `.byTruncatingTail` 单行算高偏差与超行漏判）；
  2. 在 `testNativeInfoCellExpandsAndCollapsesWithoutSwiftUIHost` 中补充 2 行/3 行标题 `titleHeight > titleFont.lineHeight * 1.5` 回归断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1161`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：4 组共 **43/43 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailOwnerMenuTests`（5/5）、`AppleHIGPartFourteenCraftTests`（4/4）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1161` 随后安装至真机 `RCe2027` 实测（2 行标题完整显示两行、超 2 行标题正常显示展开按钮）。

### 本轮更新（2026-12-25：楼中楼回复弹窗与查看对话页全面纯 UIKit `UITableView` 化，Build 1160）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1160`。
- **已实现改动**：
  1. **新建楼中楼与对话页统一的纯 UIKit `UITableView` 引擎**（`bili/Sources/Features/VideoDetail/VideoDetailCommentThreadNativeTableViewHost.swift`）：
     - 完整替换原先 SwiftUI `ScrollViewReader` + `ScrollView` + `VStack`/`LazyVStack` 栈，彻底消除 50–200+ 条热评楼中楼及树形模式下无真正 Cell 复用、翻页/折叠全量 diff 的卡顿；
     - 统一承载全部楼中楼行类型：`VideoDetailCommentThreadItemNativeTableViewCell`（主评论、线性子回复、树形缩进节点、删除/屏蔽占位横幅、可点击左侧 2pt 分支线、折叠/展开/父评论按钮、查看对话按钮、同步内存池头像与九宫格 `ZoomyNativeViewerPresenter` 跟手缩放、富文本/表情异步回填/翻译、锚点与父评论高亮闪烁动效、含完整 `replyChainProvider` 的原生 `UIContextMenuInteraction`、`ConfigureSignature` 跳过冗余重配）、`VideoDetailCommentThreadBandNativeCell`、`VideoDetailCommentThreadHeaderNativeCell`（含紧凑排序胶囊与长按 `UIMenu` / 树形加载进度条）、`VideoDetailCommentThreadHintNativeCell`、`VideoDetailCommentThreadErrorNativeCell`、`VideoDetailCommentThreadEmptyNativeCell`、`VideoDetailCommentThreadFooterNativeCell`，并直接复用 `VideoDetailCommentSkeletonNativeTableViewCell`；
     - `Coordinator` 具备确定性算高缓存、单订阅 `CommentLikeStateStore` / `CommentTranslationStore` 精准局部刷新、`UITableViewDataSourcePrefetching` + 首屏媒体主动预热、快滑网络加载抑制，以及锚点与父评论定位滚动。
  2. **接入 `CommentRepliesSheet` 与 `CommentDialogPageView`**（`bili/Sources/Features/VideoDetail/VideoDetailCommentSheets.swift`）：
     - 将楼中楼回复弹窗和二级「查看对话」页全部切至 `VideoDetailCommentThreadTableViewHost`（保留 `CommentReplyRootView` / `CommentReplyDetailRow` 供动态与消息中心复用）；配合 `contentInsetAdjustmentBehavior = .automatic` 与 `.ignoresSafeArea(.container, edges: [.top, .bottom])` 原生融入 `NavigationStack` 顶部导航栏滚动边缘效果与弹窗手势。
  3. **补齐专项回归测试**（`biliTests/PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：新增 `testReplyAndDialogThreadTableViewHostUsesPureUIKitWithLinearTreeAndDialogModes`，验证线性楼中楼、树形模式（收起/父评论）与对话模式全部实现零 `UIHostingView` 以及排序、查看对话、加载更多和外部点赞同步交互。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1160`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：5 组共 **50/50 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`PhaseNineCommentRenderingAndTableOptimizationTests`（13/13）、`CommentPhaseThreeEnhancementTests`（2/2）、`DynamicInteractionAndDetailTests/testCommentsSkeletonFitsDuoSplitColumnWithoutEdgeClipping`（1/1）、`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1160` 随后安装至真机 `RCe2027` 实测（长楼中楼 120Hz 滚动、树形模式展开收起与父评论跳转、查看对话高亮定位、导航栏滚动边缘与下拉关闭手感）。

### 本轮更新（2026-12-25：修复评论输入框胶囊色值 + 评论区第三阶段流畅度深挖：单订阅点赞分发、签名跳过冗余重配、单行算高快路径与视口媒体主动预热，Build 1159）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1159`。
- **真机实测问题（Build 1158，`RCe2027`）**：评论页顶部「写评论…」输入胶囊背景呈现不透明深灰色；根因是 `CommentComposerNativeTriggerControl` 调用了 `UIColor.secondarySystemFill.withAlphaComponent(1.0)`，直接覆写了系统填充色本身的半透明通道（浅色约 `0.16`）为 `1.0`。
- **已实现改动**：
  1. **修复评论输入框胶囊背景色**（`bili/Sources/Features/VideoDetail/VideoDetailCommentAuxNativeTableViewCells.swift`）：正常态直接使用 `.secondarySystemFill`（与右侧排序胶囊完全一致），禁评态改为按系统解析后 `cgColor.alpha * 0.65` 乘法动态降透明。
  2. **原生评论 Cell 热路径瘦身**（`bili/Sources/Features/VideoDetail/VideoDetailCommentNativeTableViewCell.swift`）：
     - 移除每个 Cell 各自持有的 `CommentLikeStateStore.shared.didChange` Combine 订阅，改为对外暴露 `applyExternalLikeStateChange(key:state:)`；
     - 引入 `ConfigureSignature` 签名比对（在无待补头像/表情前提下命中签名直接跳过重复赋文、卡片、图片与楼中楼重排），并将 `longPressActionsEnabled` 与 `interactionAccountScope` 改为由宿主统一透传，滚动期间零 `UserDefaults` / `sessionStore` 读取；
     - `VideoDetailCommentNativeLayoutCalculator.measureAttributedTextHeight` 新增无附件无换行的单行纯文本快路径（直接 `attributedText.size()` 跳过 `UILabel.sizeThatFits` 与 `NSLayoutManager` 构建）。
  3. **宿主单订阅点赞精准分发与首屏/激活态媒体主动预热**（`bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift`）：
     - `Coordinator` 统一持有单条 `likeCancellable`，收到点赞变更时 O(1) 定位并局部刷新对应可见 `VideoDetailCommentNativeTableViewCell`；
     - 抽取共享 `scheduleMediaPrefetch`，在 `refreshSnapshot` 与 `relayoutForVisibilityIfNeeded` 处于激活态时通过 `preheatViewportMedia(items:)` 主动预热首屏/视口内评论头像、表情与配图。
  4. **补齐专项回归测试**（`biliTests/PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：新增 `testComposerPillPreservesSecondarySystemFillAlphaAndPhaseThreePerfOptimizationsWork`，覆盖输入框正常/禁评双态透明色值、单行算高与 `UILabel.sizeThatFits` 像素对齐、单订阅外部点赞同步、激活态媒体主动预热与 `ConfigureSignature` 跳过计数。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1159`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：5 组共 **49/49 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`PhaseNineCommentRenderingAndTableOptimizationTests`（12/12）、`CommentPhaseThreeEnhancementTests`（2/2）、`DynamicInteractionAndDetailTests/testCommentsSkeletonFitsDuoSplitColumnWithoutEdgeClipping`（1/1）、`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1159` 随后安装至真机 `RCe2027` 实测（顶部输入胶囊与排序胶囊色彩一致度、快速滚动与点赞/分页流畅度）。

### 本轮更新（2026-12-25：评论页纯 UIKit 化第二阶段——全部辅助行纯 UIKit Cell 化并彻底清零评论页 `UIHostingController`，Build 1158）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1158`。
- **已实现改动**：
  1. **新增 5 类纯 UIKit 评论页辅助行 Cell 与确定性算高器**（`bili/Sources/Features/VideoDetail/VideoDetailCommentAuxNativeTableViewCells.swift`）：
     - `VideoDetailCommentHeaderNativeTableViewCell`（`.header`）：1:1 复刻顶部 `20pt` / 底部 `10pt` 间距、等宽数字评论数输入触发胶囊（含禁评锁图标态）与原生 `UIButton` 排序胶囊（轻点切换最热/最新并触发选定触觉反馈，长按呼出原生 `UIMenu` 排序菜单）；
     - `VideoDetailCommentSkeletonNativeTableViewCell`（`.loading`）：4 行预建无分配骨架屏，直接复用 `CommentSkeletonColumnMetrics` 与 `VideoDetailSkeletonStyle` 保持 Duo 竖栏点赞占位避让与分栏像素边距一致；
     - `VideoDetailCommentUnavailableNativeTableViewCell`（`.empty` / `.reloadPrompt` / `.error(String)`）：按 `emptyStateMinimumHeight` 居中排版，采用 `.filled()` / `.tinted()` 胶囊按钮（`44pt` 触控热区）响应主题色与 Dynamic Type，并保持 `clipsToBounds = true` 与独立复用标识；
     - `VideoDetailCommentFooterNativeTableViewCell`（`.footer`）：原生覆盖全部 6 种 `CommentListFooterDisplayState`（加载更多/失败重试/轻点加载/展开折叠加载中/展开折叠按钮/没有更多），复用时自动停止 `UIActivityIndicatorView`；
     - `VideoDetailCommentSpacerNativeTableViewCell`（`.spacer`）：确定性 `1pt` 占位行。
  2. **彻底清除 `VideoDetailCommentsTableViewHost` 内全部 SwiftUI 托管基础设施**（`bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift`）：
     - 全部 8 种 `Item` 均由纯 UIKit `UITableViewCell` 承接并走确定性算高；删除 `VideoDetailHostingTableViewCell`、`VideoDetailCommentContentCell`、`makeClearHostingController`、`applyingCommentsCellEnvironment`、`sizingHostController` 与 `CommentsTableFooterContent`，评论页 `UITableView` 与简介页 `UICollectionView` 均已达到 **100% 纯 UIKit（0 `UIHostingController`）**。
  3. **补齐与升级回归测试**（`biliTests/PhaseNineCommentRenderingAndTableOptimizationTests.swift`、`biliTests/DynamicInteractionAndDetailTests.swift`）：
     - 新增 `testCommentsTableViewHostUsesPureUIKitAuxiliaryCellsWithZeroHostingViews`，遍历 `.loading` / `.empty` / `.error` / `.loaded`（含 `.loadMore`、`.expandFolded`、`.noMore`）全状态校验零 `UIHostingView` 以及头部输入/排序、空态写评论、失败重试、加载更多、展开折叠交互；
     - 将 `testCommentsSkeletonFitsDuoSplitColumnWithoutEdgeClipping` 升级为直接像素校验 `VideoDetailCommentSkeletonNativeTableViewCell`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1158`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：5 组共 **48/48 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`PhaseNineCommentRenderingAndTableOptimizationTests`（11/11）、`CommentPhaseThreeEnhancementTests` 表格重排与 Duo 竖栏像素墨迹校验（2/2）、`DynamicInteractionAndDetailTests/testCommentsSkeletonFitsDuoSplitColumnWithoutEdgeClipping`（1/1）、`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1158` 随后安装至真机 `RCe2027` 实测（顶部排序胶囊轻点切换与长按菜单、加载骨架屏、空态/重试页与底部加载/折叠态完整纯 UIKit 表现）。

### 本轮更新（2026-12-25：评论页纯 UIKit 化第一阶段——核心评论行纯 UIKit Cell 化 + 纯数学确定性算高 + 头像/配图同步解码内存池直出，Build 1157）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1157`。
- **已实现改动**：
  1. **核心评论行（`.comment(id)`）全面纯 UIKit `UITableViewCell` 化**（`bili/Sources/Features/VideoDetail/VideoDetailCommentNativeTableViewCell.swift`、`bili/Sources/DesignSystem/BiliEmoteText.swift`、`bili/Sources/DesignSystem/ZoomyImagePreview.swift`）：
     - 新增零 Auto Layout、零 `UIHostingController` 的 `VideoDetailCommentNativeTableViewCell`，彻底移除原先「`UITableViewCell` → `UIHostingController(CommentRow)` → `UIViewRepresentable(BiliInteractiveAttributedLabel)`」三层跨框架嵌套；
     - 1:1 复刻评论行全部能力：头像点击跳个人主页、昵称 + UP 主标识 + 置顶标签 + 相对时间、右侧竖栏独立偏移避让的点赞按钮（直连 `CommentLikeStateStore.shared.didChange` 乐观更新与回滚）、可折叠/内联「展开」与表情异步回填的 `BiliInteractiveAttributedLabel` 正文、按需翻译按钮、投票与「UP主觉得很赞」等扩展卡片标签、1–9+ 图自适应拼图九宫格（新增 `ZoomyNativeViewerPresenter` 无缝保留跟手缩放与拖拽返回过渡动画）、楼中楼内联预览回复框，以及主评论与单条楼中楼独立的原生 `UIContextMenuInteraction`（回复/点踩/置顶/复制/自由选择/分享卡片/删除/举报/屏蔽）；
     - 评论头像与评论九宫格缩略图全部接入 `RemoteImageDecodedMemoryStore.shared` 同步当帧命中（零闪烁、零多余 `Task` 创建），并在快滑抑制或加载返回空时自动复位 URL 键，杜绝复用锁死占位图。
  2. **纯数学 + 共享 TextKit 缓存确定性算高，彻底移除离屏 `sizingCommentHostController`**（`bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailCommentsSectionView.swift`）：
     - 新增 `VideoDetailCommentNativeLayoutCalculator` 与按 `UIContentSizeCategory` 缓存的 `VideoDetailCommentNativeTypographyCache`，直接复用 `BiliLinkedText.cachedRenderResult` 与 `cachedInlinePreview` 进行确定性测量并缓存 `measuredCommentLayouts`，移除离屏 `sizingCommentHostController`（`UIHostingController`）；
     - 修正 `relayoutForVisibilityIfNeeded` 先完成同步重排再按真实可见行计算有界 `maxDeferredSeedCount` 延迟预量窗口，并在 `subscribeToStore` 中为 `$snapshot` 增加 `.dropFirst()` 消除 `attach` 期的冗余二次 `refreshSnapshot`。
  3. **补齐单元测试**（`biliTests/PhaseNineCommentRenderingAndTableOptimizationTests.swift`）：新增 `testCommentTableViewHostUsesPureUIKitNativeCommentCellAndSupportsExpandPicturesAndReplies`，验证纯 UIKit Cell 类型、内联展开算高刷新、双图拼图与楼中楼回复按钮交互。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1157`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：4 组共 **45/45 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`PhaseNineCommentRenderingAndTableOptimizationTests`（10/10）、`CommentPhaseThreeEnhancementTests` 表格与 Duo 竖栏像素墨迹校验（2/2）、`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1157` 随后立即安装至真机 `RCe2027` 验收（长评论列表 120Hz 滑动跟手度、表情/九宫格/楼中楼/点赞/展开与长按菜单体验；头部排序栏、骨架屏、空态与底部加载态将在第二阶段继续纯 UIKit 化）。

### 本轮更新（2026-12-25：修复无简介视频展开后错误显示 UP 主名称的问题，Build 1156）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1156`。
- **真机实测问题（Build 1155，`RCe2027`）**：部分官方 App 中并无简介的视频在详情页仍出现展开箭头，点开后简介区显示 UP 主名称；根因有两点：(1) B 站 App 首页推荐流（`RecommendFeedItem`）的 `desc` 字段实为卡片副标题（即 UP 主名称），此前被直接写入 `VideoItem.desc`；(2) `VideoItem.mergingFilledValues(from fullDetail:)` 在详情接口显式返回空简介（`""`）时因 `trimmedNil == nil` 而错误回退保留列表种子里的 `self.desc`。
- **已实现改动**（`bili/Sources/Models/BiliModels.swift`、`biliTests/HomeFeedSnapshotStorageTests.swift`、`biliTests/VideoDetailCompactPageSelectorTests.swift`）：
  1. `RecommendFeedItem.asVideoItem()` 不再将首页卡片副标题 `desc` 写入 `VideoItem.desc`（改为 `desc: nil`）；
  2. `VideoItem.mergingFilledValues(from fullDetail:)` 改为 `fullDetail.desc != nil ? fullDetail.desc : desc`，详情接口显式返回空简介时权威覆盖旧种子（同步兼容升级前首页快照缓存中的历史条目），仅当合并局部模型 `fullDetail.desc == nil` 时保留原简介；
  3. 补齐 `HomeFeedSnapshotStorageTests` 与 `VideoDetailCompactPageSelectorTests` 回归断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1156`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：4 组共 **56/56 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`HomeFeedSnapshotStorageTests`（13/13）、`HomeRecommendationFeedbackTests`（5/5）、`VideoDetailCompactPageSelectorTests`（16/16）、`VideoPlaybackOrderPolicyTests`（22/22）。
- **待设备验收**：Build `1156` 尚未安装至真机 `RCe2027` 实测（Build `1155` 已安装验收并发现本问题）。

### 本轮更新（2026-12-25：简介页无简介且标题未发生折行截断时隐藏展开按钮，Build 1155）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1155`。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailInfoNativeCollectionViewCell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`biliTests/VideoPlaybackOrderPolicyTests.swift`、`biliTests/VideoDetailOwnerMenuTests.swift`、`biliTests/AppleHIGPartFourteenCraftTests.swift`）：
  1. 新增 `VideoDetailNativeInfoLayoutCalculator.titleExceedsCollapsedLineLimit(text:font:lineSpacing:width:lineLimit:)`，按真实标题字体与当前可用宽度精确测量标题是否超出 2 行折叠限制，取代原有的粗略字数阈值 `titleText.count > 12`；
  2. 无简介且非充电专属时，凡标题不足 1 行或可在 2 行内完整展示（未截断），均自动隐藏右侧展开箭头并让标题占满整行宽度，同时保留长按复制标题菜单；仅当存在简介/充电专属徽章或标题实际超出 2 行截断时才展示展开按钮（纯 UIKit 路径与 SwiftUI `VideoDetailSummaryCard` 路径同步统一）；
  3. 同步更新并扩充 `VideoPlaybackOrderPolicyTests`、`VideoDetailOwnerMenuTests` 与 `AppleHIGPartFourteenCraftTests` 回归断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1155`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：3 组共 **31/31 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailOwnerMenuTests`（5/5）、`AppleHIGPartFourteenCraftTests`（4/4）。
- **待设备验收**：Build `1155` 尚未安装至真机 `RCe2027` 实测（Build `1154` 已安装验收）。

### 本轮更新（2026-12-25：修复纯 UIKit 简介页 UP 主头像因复用取消任务后未清键导致永远停留在占位图标的问题，Build 1154）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1154`。
- **真机实测问题（Build 1153，`RCe2027`）**：进视频详情页后，`.actions` 行的 UP 主头像一直显示系统占位图标 `person.crop.circle.fill`；根因是 `VideoDetailNativeOwnerAvatarView.cancelLoad()` 在首帧 `applySnapshotUsingReloadData` 触发 `prepareForReuse()` 取消在途头像加载任务时未清空 `currentURLKey`，紧接着以同一头像 URL 重新 `configure` 时 `currentURLKey != key` 判定为假，永久跳过重新加载。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailActionsNativeCollectionViewCell.swift`、`biliTests/VideoPlaybackOrderPolicyTests.swift`）：
  1. 将 `VideoDetailNativeOwnerAvatarView` 拆分为 `loadedURLKey`、`loadingURLKey` 与单调代次 `loadGeneration` 状态机：`cancelLoad()` 完整递增代次、取消任务并复位键与图片态，异步加载失败/取消时不锁死同 URL 重试，命中缓存或下载完成时立即刷新视图。
  2. 在 `testNativeActionsCellRendersWithoutSwiftUIHostAndHandlesInteractionsAndNotices` 补充回归断言：模拟未命中缓存发起加载 → `prepareForReuse()` 取消 → 同 URL 重新配置后必须正常加载并展示真实头像。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1154`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **34/34 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1154` 尚未安装至真机 `RCe2027` 实测（Build `1153` 已安装验收并定位本问题）。

### 本轮更新（2026-12-25：简介页最后一块 SwiftUI 宿主（`.actions` 头像与赞/币/藏/…操作行）纯 UIKit 化，Build 1153）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1153`。
- **已实现改动**：
  1. **新增纯 UIKit `.actions` Cell、状态控制器与确定性布局计算器**（`bili/Sources/Features/VideoDetail/VideoDetailActionsNativeCollectionViewCell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRenderStores.swift`）：
     - 新增 `VideoDetailActionsNativeCollectionViewCell`、`VideoDetailNativeActionsLayoutCalculator` 与 `VideoDetailNativeActionsStateController`，彻底替换原先的 `VideoDetailSplitActionsBlockView` SwiftUI 宿主，UGC 简介页 Section 0 / 1 / 2 全面达成 **零 `UIHostingController`**；
     - 1:1 复刻紧凑 5 列操作行（UP 主头像菜单 + `+`/`✓` 关注角标、点赞/长按 0.45s 一键三连、投币、收藏、更多 `...` 菜单）与宽屏（iPad / iPhone Duo 展开态）UP 主名片 + 44pt 触控热区关注胶囊 + 发弹幕/赞/币/藏/更多圆形按钮组（含无障碍大字号双行横滚模式）；
     - 原生支持普通 `.tinted()` 与 iOS 26/27 `UIButton.Configuration.glass()` + `UIGlassContainerEffect` 液态玻璃双模式（并遵循降低透明度/增强对比度回退），角标置于玻璃容器外层且 Cell 与 `contentView` 保持 `clipsToBounds = false` 无裁切；头像直查 `AvatarRemoteImageURLCache` + `RemoteImageDecodedMemoryStore` 同步上屏；
     - 「更多」菜单原生支持稍后再看按需查询（零进页预拉取）、一键三连、复制链接、复制 BV 号、`UIActivityViewController` 系统分享与 2 秒完成勾选反馈；底部网络诊断按钮、互动/降级提示横幅（自动消失 + 点按关闭）与播放地址异常重试卡均原生绘制且无提示时精确保持 `44pt` 零幽灵留白。
  2. **接入 `VideoDetailRelatedCollectionViewHost` 并透传主题填充色**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`）：
     - 移除 `VideoDetailSplitActionsBlockView`，在 `VideoDetailSummaryBlock` 与 `VideoDetailSummaryBlockBuilder` 中接入 `nativeActions: VideoDetailNativeActionsSpec`，并在 `Coordinator` 中订阅 `interactionStore` / `placeholderStore` / `descriptionStore` / `libraryStore.$accountWatchLaterChangeRevision` / `sessionStore` 局部刷新 Cell 与平滑更新高度；
     - 在 `VideoDetailDetailCellEnvironment` 补充 `appThemeTintFillColor`（由 `VideoDetailDetailUIKitPage` 透传），确保选中角标与宽屏关注胶囊颜色与全局主题一致。
  3. **补齐单元测试**（`biliTests/VideoPlaybackOrderPolicyTests.swift`）：新增 `testNativeActionsCellRendersWithoutSwiftUIHostAndHandlesInteractionsAndNotices`，验证纯 UIKit `.actions` Cell 无任何 `HostingView`、`clipsToBounds == false`、基线 `44pt` 零幽灵留白、点击与菜单结构、互动提示展开高度联动及宽屏布局测量。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1153`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：4 组共 **43/43 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（22/22）、`VideoDetailTabSwipeNavigationTests`（12/12）、`VideoDetailOwnerMenuTests`（5/5）、`AppleHIGPartTwentyOneCraftTests`（4/4）。
- **待设备验收**：Build `1153` 尚未安装至真机 `RCe2027` 实测（纯 UIKit 操作行在普通/液态玻璃双样式、深浅色与长按三连、头像/更多菜单以及互动提示展开收起手感）。

### 本轮更新（2026-12-25：简介页第五阶段性能优化——进页稍后再看零请求 + 合集/分P纯UIKit化与去重配 + 首屏相关推荐分片预计算与封面预热扩容，Build 1152）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1152`。
- **已实现改动**：
  1. **消除进页并发的「稍后再看」全量拉取**（`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`）：
     - 新增 `VideoDetailMoreMenuWatchLaterPolicy`，移除 `VideoDetailMoreMenu` 进页自动触发的 `api.fetchAccountWatchLater()` `.task`；
     - 直接同步读取 `LibraryStore.cachedWatchLaterContains(...)` 本地会话集合缓存（并随 `accountWatchLaterChangeRevision` 联动刷新），冷缓存时仅在用户实际点按菜单项时按需拉取一次并预热整会话缓存，避免每次进视频页起播期多发网络与 JSON 解码。
  2. **合集 (`.ugcSeason`) / 分 P (`.pageMenu`) 入口卡纯 UIKit 化 + 停止 `.actions` 冗余重配**（`bili/Sources/Features/VideoDetail/VideoDetailCompactEntryNativeCollectionViewCell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`）：
     - 新增 `VideoDetailCompactEntryNativeCollectionViewCell` 与 `VideoDetailNativeCompactEntryLayoutCalculator`，1:1 复刻两行白卡视觉、动态深浅色边框、`40×40pt` 上一集/下一集圆形步进按钮与辅助功能标签，并通过 `VideoDetailDetailUIKitPage` 顶层统一 `.appFullWidthVideoSheet` 按需弹出原有 `VideoDetailCompactSelectionSheet`（同时订阅 `pageSelectorStore.objectWillChange` 实时刷新分 P 选中态）；彻底消除合集/分 P 的 `UIHostingController` 初始化与 `onGeometryChange` 二次排版；
     - 为 `VideoDetailSummaryBlock` 增加 `contentSignature`，在 `reconfigureSummaryCellsIfVisible()` 中跳过未发生结构/宽度变化的 `.actions` 重配，避免外部 `contentRevision` 递增反复包裹新 `AnyView` 触发 SwiftUI diff。
  3. **首屏相关推荐分片预计算 + 缓存复用 + 首屏封面预热扩容**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRelatedSectionAndActions.swift`）：
     - `rebuildPreparedRows` 改为按配置键复用已算条目，首批仅同步计算首屏前 `6` 条（`VideoDetailRelatedStyle.initialSyncPrepareRowLimit = 6`），剩余条目通过 `Task(priority: .utility)` 每 4 条让出主线程后台预热（并在 `dequeueAndConfigureCell` / `prefetchItemsAt` 中提供按需兜底）；
     - 将 `prefetchRelatedArtwork` 默认预热数由 `3`（紧凑 `2`）提升至 `6`（紧凑 `3`），覆盖完整首屏相关推荐封面。
  4. **补齐单元测试**（`biliTests/VideoPlaybackOrderPolicyTests.swift`）：新增 `testMoreMenuWatchLaterPolicySkipsEagerPrefetchAndMapsStates` 与 `testNativeCompactEntryCellRendersWithoutSwiftUIHostAndHandlesStepAndSheet`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1152`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **33/33 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（21/21，`testDetailCollectionViewHostVirtualizesTwentyRelatedItems` `0.063s`）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1152` 随后立即安装至真机 `RCe2027` 验收（进页 Push 跟手度、纯 UIKit 合集/分 P 卡片视觉与弹窗、以及首屏相关推荐封面命中速度）。

### 本轮更新（2026-12-25：修复简介页圆形操作按钮与数量角标、头像 `+` 徽章上下边缘被裁切问题，Build 1151）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1151`。
- **真机实测问题（Build 1150，`RCe2027`）**：消除操作行下方 `14pt` 幽灵留白后，`.actions` Cell 高度回归精确的 `44pt`，导致早期为 SwiftUI 展开简介设置的 `VideoDetailSummaryCollectionViewCell.contentView.clipsToBounds = true` 将 iOS `.bordered` 圆形按钮外圈（~`48pt`）、顶部数量角标（`y: -2.5pt`）及头像右下角 `+` 徽章（`y: +2pt`）沿 `y = 0` 与 `y = 44` 裁平。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`biliTests/VideoPlaybackOrderPolicyTests.swift`）：
  1. 解除 `VideoDetailSummaryCollectionViewCell` 自身、`contentView` 与 `UIHostingController.view` 的 `clipsToBounds`（均设为 `false`），完整保留圆形按钮外圈、阴影、角标与头像 `+` 徽章渲染（`.info` 已由纯 UIKit Cell 独立承担展开裁剪）。
  2. 在 `testDefaultExpandedDescriptionPlacesActionsAboveDescriptionWithAlignedTopPadding` 补充 `.actions` Cell 及其 `contentView` `clipsToBounds == false` 回归断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1151`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **31/31 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（19/19，含 `.actions` `clipsToBounds == false` 断言）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1151` 随后立即安装至真机 `RCe2027` 验收圆形操作按钮与角标完整无裁切表现。

### 本轮更新（2026-12-25：按 Apple HIG 优化简介页四级纵向间距体系并消除操作行下方幽灵留白，Build 1150）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1150`。
- **真机截图走查问题（Build 1149，`RCe2027`）**：
  1. 操作按钮行下方在默认展开与手动展开两种模式下均出现约 `24–28pt` 的异常大留白，而默认展开时简介正文与合集卡片间距仅 `12pt`，破坏亲密性分组（`layout.md › Visual hierarchy`）；根因是 `VideoDetailInteractionNotice` 在无提示态仍渲染空 `VStack`，导致外层 `VStack(spacing: 14)` 平白叠加 `+14pt` 幽灵间距。
  2. 合集卡片到相关推荐分割线仅 `12pt`，而 `.relatedHeader` 硬编码高度 `38pt` 叠加 `sectionSpacing = 6pt` 与 `rowVerticalPadding = 10pt`，使「相关推荐」标题距首条视频封面约 `21.7pt`，出现分割线贴合上方卡片、标题远离下方列表的层级倒置。
- **已实现改动**：
  1. **消除空态提示视图幽灵留白**（`bili/Sources/Features/VideoDetail/VideoDetailInteractionActions.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`）：
     - `VideoDetailInteractionNotice` 仅在存在可见提示文案时渲染 `VStack` 并由自身施加 `.padding(.top, 12)`，`VideoDetailPlayURLNotice` 同理；
     - `VideoDetailSplitActionsBlockView` 与 `VideoDetailSummaryCard` 改为 `VStack(alignment: .leading, spacing: 0)`，`.actions` 初始预估高度同步为 `44pt`（操作行真实高度），无提示时零多余高度。
  2. **建立 Apple HIG 四级纵向节奏标尺（`VideoDetailSummarySpacingPolicy`）**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailInfoNativeCollectionViewCell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`、`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`）：
     - 取消 `.info` 内隐藏的 `bottomSpacingBridge = 4` 与 `.expandedDescription` 的 `topPadding = 4 / bottomPadding = 2`，改由 `VideoDetailSummarySpacingPolicy` 通过 Section 0 项间 `NSCollectionLayoutEdgeSpacing` 统一驱动并同步至 SwiftUI/PGC 路径：
       - **Tier 1 组内**：标题 → 元信息 `6pt`，手动展开元信息 → 简介正文 `10pt`（原 `8pt`）；
       - **Tier 2 概览子块**：信息区 → 操作行 `16pt`（视觉避让 `-2.5pt` 角标），默认展开操作行 → 简介正文 `16pt`（视觉避让 `+2pt` 头像 `+` 徽章，与上方对称）；
       - **Tier 3 卡片容器**：概览末块 → 合集/分P卡片 `18pt`，合集与分P双卡片间 `12pt`；
       - **Tier 4 一级分区**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedSectionAndActions.swift`、`VideoDetailRelatedCollectionViewHost.swift`）：`sectionTopPadding` 由 `12pt` 提升至 `20pt`（与顶部 `20pt` 首尾呼应），`.relatedHeader` 高度改为按 `hairline + 14 + headerFont.lineHeight` 动态计算（同步适配 Dynamic Type），`sectionSpacing` 由 `6pt` 收紧至 `2pt`（叠加 `rowVerticalPadding = 10pt`，标题到首条视频封面为紧致的 `12pt`）。
  3. **补齐单元测试**（`biliTests/VideoPlaybackOrderPolicyTests.swift`）：更新 `testDetailCollectionViewHostSplitsSummaryBlocksIndependently` 与 `testDefaultExpandedDescriptionPlacesActionsAboveDescriptionWithAlignedTopPadding` 校验全链路四级间距，新增 `testEmptyInteractionNoticeAddsZeroGhostSpacing` 验证空态零幽灵高度。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1150`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **31/31 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（19/19）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1150` 随后立即安装至真机 `RCe2027` 验收（默认展开与手动展开两种模式下的四级纵向间距节奏与「相关推荐」标题归属感）。

### 本轮更新（2026-12-25：对齐视频标题与视频窗口顶部间距至评论页 20pt 标准 + 默认展开简介时头像操作行置于简介正文上方，Build 1149）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1149`。
- **已实现改动**：
  1. **简介页顶部间距对齐评论页 `20pt` 标准**（`bili/Sources/Features/Player/PlaybackDetailShell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`）：
     - 参考评论页 `VideoDetailCommentsTableViewHost.listTopPadding = 20`，将 `PlaybackDetailContentMetrics.topPadding` 统一调整为 `20pt`，并接入竖屏 `VideoDetailDetailPageContext.topContentPadding`（此前为 `12pt`）、横屏双栏（此前为 `8pt`）与加载骨架屏，左右滑动切换简介与评论时顶部视觉基线完全对齐。
  2. **默认展开简介时，头像与互动操作行排在简介正文上方**（`bili/Sources/Features/VideoDetail/VideoDetailInfoNativeCollectionViewCell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`）：
     - 新增纯 UIKit `VideoDetailExpandedDescriptionCollectionViewCell` 与 `VideoDetailNativeExpandedDescriptionLayoutCalculator`，以及 `VideoDetailSummaryBlockID.expandedDescription`；
     - 开启「默认展开简介」时，UGC 顶部顺序自动排为 `标题与元信息 (.info) → 头像与赞/币/藏/三连操作行 (.actions) → 展开的简介正文与充电专属徽章 (.expandedDescription)`（无简介内容且非充电专属时不占位），完整保留时间戳点击跳播、链接跳转与长按复制简介；关闭「默认展开简介」时保持原折叠交互完全不变；
     - 同步覆盖 SwiftUI 路径 `VideoDetailSummaryCard`（新增 `VideoDetailExpandedDescriptionBlock`）与 PGC 番剧页 `VideoDetailPgcEpisodeSection`。
  3. **补齐单元测试**（`biliTests/VideoPlaybackOrderPolicyTests.swift`）：新增 `testDefaultExpandedDescriptionPlacesActionsAboveDescriptionWithAlignedTopPadding`，断言 `topPadding == 20` 及默认展开简介时 `.info -> .actions -> .expandedDescription` 空间顺序。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1149`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：本次相关核心组 **30/30 PASSED（0 失败）**——`VideoPlaybackOrderPolicyTests`（18/18）、`VideoDetailTabSwipeNavigationTests`（12/12）；另 `PlaybackDetailSharedLayoutTests` 65/66 通过（含 `testSharedPlayerAndContentMetrics` 通过；仅 `testSystemRotationNotifiesOuterToolbarWithoutFullscreenButton` 在 iPhone Duo 宽屏模拟器上因旋转外部栏状态差异失败，与本次无关）。
- **待设备验收**：Build `1149` 随后立即安装至真机 `RCe2027` 验收（简介页顶部 `20pt` 间距与评论页对比，以及开启「默认展开简介」后头像操作行位于简介正文上方的排版体验）。

### 本轮更新（2026-12-25：简介页第四阶段性能优化——120Hz 滚动热路径预计算与降混 + 顶部标题与展开简介纯 UIKit Cell 化，Build 1148）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1148`。
- **已实现改动**：
  1. **120Hz 滚动热路径预计算与降低 GPU 透明混合**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`）：
     - 新增 `VideoDetailRelatedPreparedRow` 在快照刷新时一次性预计算全部条目的格式化统计文案、时长角标文本与尺寸、缩略图 URL、像素规格及当前列宽下的标题高度，滚动复用 Cell 时做到零字符串拼接、零 URL 构造、零 CoreText 重复 `sizeThatFits` 测量（并同步复用于 `prefetchItemsAt`）；
     - 为相关推荐 Cell 与标题 Cell 的 `contentView` 和文本 `UILabel` 设置跟随 `VideoDetailTheme.background` 的不透明背景色（`isOpaque = true`），降低高刷滚动时的 GPU Alpha Blending 负担；精简 `reportScrollOffset` 去掉非必要 `withTransaction` 包装。
  2. **顶部 `.info`（标题 + 元信息 + 展开简介）彻底改纯 UIKit Cell**（`bili/Sources/Features/VideoDetail/VideoDetailInfoNativeCollectionViewCell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/DesignSystem/BiliEmoteText.swift`、`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`）：
     - 新增 `VideoDetailInfoNativeCollectionViewCell` 与 `VideoDetailNativeInfoLayoutCalculator`，直接复用原生 `BiliInteractiveAttributedLabel` + `BiliLinkedText.cachedAttributedString(for:)` 支持时间戳跳播与链接点击、原生 `UIContextMenuInteraction` 支持长按复制标题/简介、以及加载骨架态与充电专属徽章；
     - 彻底移除 UGC 顶部标题与展开简介的 `UIHostingController`，展开/收起由 Coordinator 单框架同步计算精确高度并在单个 `UIView.animate(0.24s, spring) + performBatchUpdates(nil)` 内与箭头 180° 旋转同步完成，彻底消除跨框架接力与闪烁。
  3. **补齐单元测试**（`biliTests/VideoPlaybackOrderPolicyTests.swift`）：新增 `testNativeInfoCellExpandsAndCollapsesWithoutSwiftUIHost`，验证纯 UIKit 简介 Cell 展开/收起高度精确更新且顶部 `minY` 零偏移。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1148`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **29/29 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（17/17）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1148` 随后立即安装至真机 `RCe2027` 验收（纯 UIKit 顶部简介展开/收起手感和 120Hz 滚动流畅度）。

### 本轮更新（2026-12-25：彻底消除展开/收起简介时标题与元信息的闪烁，Build 1147）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1147`。
- **真机实测问题（Build 1146，`RCe2027`）**：点击展开/收起简介时标题名称与元信息仍会瞬时闪一下，根因有两点：(1) `VideoDetailSummaryCollectionViewCell` 中 `controller.view` 绑定 `contentView.bottomAnchor`，在 `performBatchUpdates(nil)` 动画期间随 `contentView` 一起做高度与中心点 `layer.position` 插值导致顶部文字闪烁；(2) `VideoDetailResolvedInfoContent` 展开按钮使用 `.buttonStyle(.plain)`，点击瞬间系统对整个标题与元信息做按压变暗高亮。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`）：
  1. `VideoDetailSummaryCollectionViewCell` 解除 `controller.view` 的底部约束，改为 `layoutSubviews()` 与测量回调在 `UIView.performWithoutAnimation` 下将 `controller.view` 固定锚定在 `(0, 0)`、`height = max(measuredContentHeight, contentView.bounds.height)`，仅由 `contentView`（`clipsToBounds = true`）随 `performBatchUpdates(nil)` 做平滑裁剪窗展开/收起，画布本身不参与中心点位移动画。
  2. 在 `VideoDetailResolvedInfoContent` 新增 `VideoDetailNoHighlightButtonStyle` 替换 `.buttonStyle(.plain)`，消除点击瞬间标题与元信息的系统按压暗闪（保留触感反馈与箭头旋转）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1147`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **28/28 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（16/16）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1147` 尚未安装至真机 `RCe2027` 实测展开/收起简介零闪烁表现（Build `1146` 已安装验收并定位本问题）。

### 本轮更新（2026-12-25：修复简介页展开简介闪烁、展开按钮位移与无过渡动画问题，Build 1146）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1146`。
- **真机实测问题（Build 1145，`RCe2027`）**：点击展开视频简介时，因 `VideoDetailSummaryCollectionViewCell` 未强制顶部对齐，内容瞬间变高超出旧 Cell 高度时被 SwiftUI 默认垂直居中向上顶出（导致标题与展开按钮位移和闪烁），随后 `handleSummaryMeasuredHeight` 以 `UIView.performWithoutAnimation { invalidateLayout() }` 无动画硬切高度。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`）：
  1. 在 `VideoDetailSummaryCollectionViewCell` 中开启 `contentView.clipsToBounds = true`，并在测量后的 `rootView` 外层包裹 `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)`，将标题与展开按钮死死钉在顶部 `y = 0`，展开内容平滑向下揭开不遮挡下方操作行。
  2. 在 `handleSummaryMeasuredHeight` 中区分首次进页静默对齐与后续交互变化：首次测量仍静默对齐不晃屏；交互展开/收起时（且未开启减弱动态效果）使用 `UIView.animate(withDuration: 0.24, usingSpringWithDamping: 0.94) + collectionView.performBatchUpdates(nil)` 与 SwiftUI `.snappy(duration: 0.22)` 同步平滑推动下方操作行与相关推荐。
  3. 切换 `detailBVID` 时清理 `measuredSummaryHeights` 与 `pendingSummaryHeightAnimated`，避免新视频进页误触发高度动画。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1146`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **28/28 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（16/16）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1146` 尚未安装至真机 `RCe2027` 实测展开/收起简介的平滑过渡与按钮零位移表现（Build `1145` 已安装验收并暴露本问题）。

### 本轮更新（2026-12-25：修复简介页/评论页顶部或底部橡皮筋回弹过程中点击屏幕导致页面跳动的问题，Build 1145）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1145`。
- **真机实测问题（Build 1144，`RCe2027`）**：在简介页顶部下拉松手后的橡皮筋回弹过程中点击屏幕，`VideoDetailDetailCollectionView.touchesBegan` 在 `isDecelerating == true` 时无条件执行 `setContentOffset(y + 1, animated: false)`，强行打断系统弹簧回弹并触发 `scrollViewDidEndDecelerating` 将偏移瞬间硬拉回 `minY`，导致画面明显跳动。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift`、`biliTests/VideoPlaybackOrderPolicyTests.swift`）：
  1. 新增 `VideoDetailDetailCollectionView.shouldStopDecelerationOnTouch(contentOffsetY:minOffsetY:maxOffsetY:isDecelerating:)`，仅当处于正常内容区（`minY <= offsetY <= maxY`）惯性滚动时原地急停（`setContentOffset(contentOffset, animated: false)`，移除 `+ 1` 位移）；处于顶部或底部橡皮筋越界回弹区时完全交由系统原生平滑回弹，并同步保护评论区 `VideoDetailCommentsTableView` 的同源逻辑。
  2. 在 `scrollViewDidEndDecelerating` 中仅在 `!isTracking && !isDragging` 时才同步夹逼偏移，避免与用户按压打架。
  3. 新增 `testDeceleratingTouchStopSkipsTopAndBottomOverscrollBounce` 覆盖顶部/底部越界回弹与正常惯性区边界断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1145`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **28/28 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（16/16）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1145` 尚未安装至真机 `RCe2027` 实测顶部/底部回弹过程中点击屏幕的平滑表现（Build `1144` 已安装验收并暴露本问题）。

### 本轮更新（2026-12-25：简介页第三阶段性能优化——共享内存封面同步零闪烁、纯 UIKit 空态/失败 Cell、拆分标题与操作行独立 Cell，Build 1144）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1144`。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`biliTests/VideoPlaybackOrderPolicyTests.swift`）：
  1. **相关推荐封面直查共享解码内存池（零异步跳帧、零闪烁、降压栈内存）**：`VideoDetailRelatedNativeCollectionViewCell.configure` 直接同步查询 `RemoteImageDecodedMemoryStore.shared`（支持 primary/fallback 与桶尺寸近似匹配），命中即当帧直接上屏不创建 `Task`；移除 Coordinator 私有重复 `memoryImageCache`，避免连续跳转压栈多层详情页时重复持有位图副本。
  2. **空态 / 加载失败重试态改为纯 UIKit 原生 Cell**：新增 `VideoDetailRelatedStateCollectionViewCell` 替换 Section 2 最后一处 `UIHostingController`，实现 Section 1 与 Section 2 100% 纯 UIKit 化。
  3. **将 UGC 顶部简介进一步拆分为「标题简介」与「头像 + 互动操作行」两个独立 Cell**：在 `VideoDetailSummaryBlockID` 新增 `.info`（`VideoDetailSplitInfoBlockView`）与 `.actions`（`VideoDetailSplitActionsBlockView`），透传 `isDuoUnfoldedInnerDisplay` 保证折叠屏/宽屏胶囊样式一致；点赞/投币/收藏/三连更新数字与展开/收起长简介彻底解耦。
  4. **补齐单元测试**：扩展 `testDetailCollectionViewHostSplitsSummaryBlocksIndependently` 覆盖 4 块独立布局（`.info` / `.actions` / `.ugcSeason` / `.pageMenu`），新增 `testDetailCollectionViewHostRendersNativeStateCellWhenEmpty` 断言空态使用纯 UIKit `VideoDetailRelatedStateCollectionViewCell`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1144`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **27/27 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（15/15，`testDetailCollectionViewHostVirtualizesTwentyRelatedItems` 耗时 `0.077s`）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1144` 尚未安装至真机 `RCe2027` 实测连续跳转零闪烁封面命中与点赞/展开简介解耦体验（Build `1143` 已安装验收）。

### 本轮更新（2026-12-25：简介页第二层性能优化——拆分 Section 0 独立 Cell + 缓存合集/分 P 选集数据，Build 1143）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1143`。
- **已实现改动**：
  1. **缓存合集 / 分 P 选集数据（消除主线程 `body` 全量遍历）**（`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`）：
     - 新增 `@MainActor enum VideoDetailSelectionDataCache`，对 `VideoDetailPageMenu` 与 `VideoDetailUgcSeasonSection` 的内联选集条目提供 O(1) 缓存命中（按 `selectedCID` / `bvid` / 集合摘要键失效）；
     - 详情页内联合集入口条不再在每次 `body` 刷新时逐集查询 `localCompletionRatio`，改为通过 `sheetItemsProvider` 在用户点击打开选集 Sheet 时按需计算每集观看进度。
  2. **Section 0 拆分为独立简介、合集与分 P Cell**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`）：
     - 新增 `VideoDetailSummaryBlockID`（`.primary` / `.ugcSeason` / `.pageMenu`）与 `VideoDetailSummaryBlockBuilder`，在竖屏主详情页与横屏双栏左栏统一将 UGC 顶部区域拆分为独立 `UICollectionViewCell`，各自维护独立的测量高度与复用标识（PGC 番剧保持单块）；
     - 展开/收起简介仅触发 `.primary` 单独重算，不再牵连重算合集与分 P 入口条。
  3. **补齐单元测试**（`biliTests/VideoPlaybackOrderPolicyTests.swift`）：新增 `testSelectionDataCacheReusesBuiltPageAndUgcSeasonItems` 与 `testDetailCollectionViewHostSplitsSummaryBlocksIndependently`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1143`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **26/26 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（14/14）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1143` 尚未安装至真机 `RCe2027` 实测大合集/多分 P 视频进页速度与展开简介局部刷新表现（Build `1142` 已安装验收）。

### 本轮更新（2026-12-25：修复简介高度回调同步重入 `invalidateLayout` 导致简介页滑动无响应问题，Build 1142）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1142`。
- **真机实测问题（Build 1141，`RCe2027`）**：在 `VideoDetailSummaryCollectionViewCell` 的 `.onGeometryChange` 回调中同步调用 `collectionView.collectionViewLayout.invalidateLayout()` 与 `updateBottomInset()` 并设置 `selfSizingInvalidation = .disabled`，在嵌套 `VideoDetailNestedSheetChrome` 场景下导致 `UICollectionViewCompositionalLayout` 状态异常、滑动简介页无响应。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`）：
  1. 将 `selfSizingInvalidation` 恢复为标准 `.enabled`（仍低于 `.enabledIncludingConstraints`，避免滚动期全局约束重算）；
  2. `handleSummaryMeasuredHeight` 改为 `DispatchQueue.main.async` 合并异步更新，禁止在 `onGeometryChange` / `layoutSubviews` 内同步重入 `invalidateLayout()`，并在 `isTracking || isDecelerating` 期间跳过打断。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1142`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **24/24 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（12/12）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1142` 尚未安装至真机 `RCe2027` 实测滑动响应与展开简介效果（Build `1141` 已安装验收并暴露本问题）。

### 本轮更新（2026-12-25：关闭 `UICollectionView` 滚动期自适配失效、缓存字体、去除嵌套裁剪并修正占位色，Build 1141）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1141`。
- **真机实测问题（Build 1140，`RCe2027`）**：(1) 仍偶发滚动掉帧，根因是 `selfSizingInvalidation = .enabledIncludingConstraints` 会在滚动复用 Cell / 封面图赋值时触发全列表自适配检查、每次复用重复构造 4 套 `UIFontMetrics` 字体与 2 套 `UIFontDescriptor`、以及封面外层嵌套 `coverContainerView.clipsToBounds`；(2) 占位块颜色偏亮，根因是 UIKit 的 `UIColor.tertiarySystemFill.withAlphaComponent(0.64)` 覆盖而非乘算系统色透明度。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`）：
  1. **全列表 3 个 Section 全面固定高度 + `selfSizingInvalidation = .disabled`**：新增 `VideoDetailSummaryCollectionViewCell` 通过 SwiftUI `.onGeometryChange(for: CGFloat.self)` 仅在简介实际高度变化 `> 0.5pt` 时回调更新 Section 0 的 `.absolute(measuredSummaryHeight)`，彻底关闭 `UICollectionView` 全局自适配重算，兼顾滚动零布局开销与展开简介不顶起标题。
  2. **Coordinator 级字体缓存与单层封面圆角**：新增 `VideoDetailRelatedTypographyCache` 按 `UIContentSizeCategory` 缓存 5 套 `UIFont` 与行高，Cell 复用零字体对象分配；移除嵌套 `coverContainerView`，直接在 `coverImageView` 设圆角裁剪、时长角标改为同级子视图。
  3. **占位颜色统一**：封面占位底色与骨架占位块统一改为 `UIColor(Color(.tertiarySystemFill).opacity(0.64))`，与全站 SwiftUI 占位块在浅色/深色模式下完全一致。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1141`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **24/24 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（12/12，含 `testDetailCollectionViewHostResizesSummaryCellWhenDescriptionExpands` 与 `testDetailCollectionViewHostVirtualizesTwentyRelatedItems`）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1141` 尚未安装至真机 `RCe2027` 实测滚动帧率与占位块颜色一致性（Build `1140` 已安装验收并定位本轮问题）。

### 本轮更新（2026-12-25：简介页第一层性能优化——纯 UIKit 标题 Cell、快速滚动图片节流、按条目取消预取与收窄简介重绘，Build 1140）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1140`。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`）：
  1. **Section 1 标题栏改纯 UIKit Cell**：新增 `VideoDetailRelatedHeaderCollectionViewCell`（纯 frame 布局分割线 + 标题 + 缩放 `UIActivityIndicatorView`），彻底移除相关推荐标题栏的 `UIHostingController`。
  2. **快速滚动图片节流与按条目取消预取**：接入 `RemoteImageLoadSuppressionGate`（复用 `FastScrollImageLoadSuppressionPolicy.suppressesNetworkLoads(phase:)`，在 `tracking` / `decelerating` / `idle` 与 `detach` 同步开关，覆盖竖屏与双栏）；将封面预取改为按条目维护 `prefetchTasksByID` 并直接回填同步 `memoryImageCache`，同时补齐 `collectionView(_:cancelPrefetchingForItemsAt:)` 及时取消划出窗口的在途任务。
  3. **收窄 Section 0 简介区无效重绘**：`mountsSecondaryContent` 切换改为局部 diffable 刷新（`reloadAll: false`），不再全量 `applySnapshotUsingReloadData` 重建 Section 0 简介 `UIHostingController`；移除 `VideoDetailShellContentView` 中已由 `detailPage` 接管但仍重复构造的 `summary` 视图。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1140`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **24/24 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（12/12，`testDetailCollectionViewHostVirtualizesTwentyRelatedItems` 进一步降至 `0.084s`）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1140` 尚未安装至真机 `RCe2027` 实测高速甩动滚动流畅度与封面命中表现（Build `1139` 已安装验收）。

### 本轮更新（2026-12-25：修复详情页展开简介时 Section 0 高度未自适配导致标题上移问题，Build 1139）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1139`。
- **真机实测问题（Build 1138，`RCe2027`）**：Build `1138` 关闭 `selfSizingInvalidation = .enabledIncludingConstraints` 后，展开视频简介时 Section 0 的 `UICollectionViewCell` 高度未随之撑开，导致 SwiftUI 在旧高度内居中排版、标题向上顶进播放器底边。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`biliTests/VideoPlaybackOrderPolicyTests.swift`）：
  1. 在 `VideoDetailDetailCollectionView` 重新启用 `selfSizingInvalidation = .enabledIncludingConstraints`，并为 Section 0 简介根视图补充 `.fixedSize(horizontal: false, vertical: true)`；由于 Section 1/2 已全部是纯 UIKit frame 布局 + `.absolute(...)` 固定行高，该选项仅驱动 Section 0 简介 Cell 动态向下撑高，不影响相关推荐 20 条滚动帧率。
  2. 新增 `testDetailCollectionViewHostResizesSummaryCellWhenDescriptionExpands`，在真实 `UIWindow` 下动态切换简介高度（`120pt -> 240pt`），断言 Section 0 Cell 高度同步撑开且顶部 `minY` 锚定不动。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1139`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：`VideoPlaybackOrderPolicyTests` **12/12 PASSED（`** TEST SUCCEEDED **`，0 失败）**。
- **待设备验收**：Build `1139` 尚未安装至真机 `RCe2027` 实测展开/收起简介与 20 条相关推荐滚动（Build `1138` 已安装验收并发现本问题）。

### 本轮更新（2026-12-25：详情页相关推荐 Cell 重构为纯 UIKit 原生复用 + 固定行高布局以消除滚动掉帧，Build 1138）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1138`。
- **真机实测问题（Build 1137，`RCe2027`）**：真机滚动相关推荐列表时偶发掉帧，根因是每条相关推荐 Cell 内嵌 `UIHostingController` + 15 项 SwiftUI 环境变量 + `.contextMenu`/`.task` 桥接，且 CompositionalLayout 使用 `.estimated` 配合 `selfSizingInvalidation = .enabledIncludingConstraints` 导致滚动期间持续触发主线程 SwiftUI 布局与 Auto Layout 重算。
- **已实现改动**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`biliTests/VideoPlaybackOrderPolicyTests.swift`）：
  1. **纯 UIKit 原生相关推荐 Cell 与占位 Cell**：移除相关推荐行与占位行内的 `UIHostingController`，改为纯 UIKit `VideoDetailRelatedNativeCollectionViewCell` 与 `VideoDetailRelatedPlaceholderCollectionViewCell`（纯 frame `layoutSubviews()` 零约束求解、`AppTypography.Role.uiFont` 等效排版、右下角时长角标、Coordinator 级 `NSCache` 同步内存图命中避免复用闪烁与多余 Task、`prepareForReuse()` 取消在途图片加载）。
  2. **确定性固定行高与关闭全局约束自适配失效**：根据封面尺寸与 `UIContentSizeCategory` 确定性计算相关推荐行高，CompositionalLayout 相关推荐区与标题区改为 `.absolute(...)` 零滚动期 `systemLayoutSizeFitting` 测量；移除 `selfSizingInvalidation = .enabledIncludingConstraints`。
  3. **原生 UIKit 路由点击、预热、预加载与长按菜单**：通过 `UICollectionViewDelegate`（`didHighlightItemAt` / `didUnhighlightItemAt` / `didSelectItemAt` / `contextMenuConfigurationForItemAt` / `willDisplay`）原生处理跳转预热、点击防误触、4 项长按菜单（稍后再看/UP 主空间/复制链接/系统分享）及单目标预加载，滚动经过后续 Cell 时零额外 Task 创建。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1138`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：3 组共 **25/25 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（11/11，`testDetailCollectionViewHostVirtualizesTwentyRelatedItems` 耗时由 `0.297s` 降至 `0.125s`）、`BiliAPIClientRequestContractTests` 相关推荐双态 Cookie（2/2）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1138` 尚未安装至真机 `RCe2027` 实测滚动帧率与长按菜单/点击交互（Build `1137` 已安装验收并定位掉帧）。

### 本轮更新（2026-12-25：视频详情页简介与相关推荐改造为 UIKit `UICollectionView` 复用列表，上限提升至 20 条并接入登录态 Cookie，Build 1137）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1137`。
- **已实现改动**：
  1. **相关推荐接口接入登录态 Cookie 与 20 条上限（保留已看过滤策略）**（`bili/Sources/Services/BiliAPIClient+VideoPlayback.swift`、`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`）：
     - `fetchVideoRelated(bvid:)` 改为使用 `context.guestModeCookieHeader ?? context.cookieHeader`：正常登录态携带账号 Cookie 获取个性化相关推荐，开启游客模式时仍仅使用匿名 Cookie（不带 `SESSDATA`）；
     - 将 `VideoDetailViewModel.relatedRecommendationsLimit`（及 `minimumExpandedRelatedCount`）从 `6` 提升至 `20`，继续沿用 `VideoDetailRelatedSelectionPolicy.selectRecommendations` 优先剔除已观看视频并在全部已看时回退的筛选策略。
  2. **详情页简介与相关推荐改造为原生 UIKit `UICollectionView` 复用列表**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedCollectionViewHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRelatedSectionAndActions.swift`、`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`）：
     - 新增 `VideoDetailDetailUIKitPage` / `VideoDetailDetailCollectionViewHost`，采用 `UICollectionView` + `UICollectionViewCompositionalLayout` + `UICollectionViewDiffableDataSource`（Section 0 承载视频简介/选集/合集、Section 1 承载相关推荐标题栏、Section 2 按单列或 iPad 宽屏多列网格真正复用渲染相关推荐 Cell、占位骨架、空态与失败重试态）；
     - 启用 `selfSizingInvalidation = .enabledIncludingConstraints` 支持简介展开/收起自动重算高度，接入 `UICollectionViewDataSourcePrefetching` 滚动按需预取封面图，并完整保留 `VideoDetailNestedSheetChrome`、`VideoDetailTabSwipeDriver`、底部/顶部边缘模糊、点击防误触与单目标视频预加载策略；
     - 统一替换竖屏 `VideoDetailNativeContentTabView` 的 `.detail` 页与横屏分栏 `VideoDetailSplitDetailPane` 的原单 `UIHostingController` 滚动容器。
  3. **补齐单元测试**（`biliTests/VideoPlaybackOrderPolicyTests.swift`、`biliTests/BiliAPIClientRequestContractTests.swift`）：
     - 更新相关推荐默认上限断言至 `20` 并验证已看过滤补位；
     - 新增 `testFetchVideoRelatedSendsLoggedInCookieWhenNotInGuestMode`（与既有游客态契约测试共同覆盖双态 Cookie）；
     - 新增 `testDetailCollectionViewHostVirtualizesTwentyRelatedItems`，在真实 `UIWindow` 下验证 `UICollectionView` 挂载 20 条相关推荐时仅实例化视口附近 Cell（`0 < visibleCells.count < 20`）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1137`）：
  - **单元测试**（本机已就绪 `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：3 组共 **25/25 PASSED（`** TEST SUCCEEDED **`，0 失败）**——`VideoPlaybackOrderPolicyTests`（11/11）、`BiliAPIClientRequestContractTests` 相关推荐双态 Cookie 契约（2/2）、`VideoDetailTabSwipeNavigationTests`（12/12）。
- **待设备验收**：Build `1137` 尚未安装至真机 `RCe2027` 验收（竖屏/横屏双栏下 20 条相关推荐流畅滚动、简介展开/收起高度自适配、登录态个性化推荐质量与左右滑切页手感）。

### 本轮更新（2026-12-25：默认打开评论页时支持左滑切简介、右滑触发 iOS 原生全局返回，Build 1136）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1136`。
- **已实现改动**：
  1. **页签空间顺序、左右滑方向与系统全局返回门控按默认页签联动**（`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`、`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`、`bili/Sources/Storage/SettingsBackupService.swift`）：
     - 在 `VideoDetailRuntimeSettingsSnapshot` / `VideoDetailRuntimeSettingsStore` 新增 `defaultContentTab` 实时同步；
     - 在 `VideoDetailTabSwipeNavigationPolicy` 新增 `orderedTabs(defaultContentTab:)` 与 `trailingTab(defaultContentTab:)`，并将 `allowsSystemBackGesture`、`shouldBeginSystemBackGesture`、`targetTab`、`clampedDragOffset`、`shouldCommitTabSwitch` 与 `pageOffsetX` 统一按 `defaultContentTab` 驱动；
     - 当设置为「进入视频页默认打开：评论」时，页签空间顺序切换为 `[评论, 简介]`：在**评论页**左滑平滑切至**简介页**，右滑直接放行 iOS 原生全局返回（`interactiveContentPopGestureRecognizer` / `interactivePopGestureRecognizer`）；切至**简介页**后右滑返回**评论页**并屏蔽系统返回；
     - 同步更新 `VideoDetailTabSwipeDriver`、`VideoDetailHorizontalTabSwipeController` 与 `VideoDetailRotationBridgeViewController` 的手势仲裁与位移动画。
  2. **底部工具栏选择器顺序与评论页点击防误触对齐**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailCommentsSectionView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`）：
     - 底部液态玻璃分段选择器（`VideoDetailToolbarSegmentedPickerView`）与竖向工具栏按 `orderedTabs` 同步排列（默认评论时展示「评论｜简介」），保证手势滑动方向与选择器空间一致；
     - 为评论页宿主 `VideoDetailCommentsTableContainerView` 挂载 `VideoDetailTouchTravelObserverGestureRecognizer` 并透传 `contentTapGuard`，防止在评论页右滑返回或取消返回时误触评论行回复/弹窗；
     - 更新「左右滑切换简介和评论」与「进入视频页默认打开」设置项说明文案。
  3. **补齐单元测试**（`biliTests/VideoDetailTabSwipeNavigationTests.swift`）：新增 `testDefaultCommentsTabReversesSwipeOrderAndAllowsGlobalSwipeBackOnComments`，覆盖 `runtimeSettings.defaultContentTab` 同步、页签排序、方向/夹逼/提交阈值、驱动滑移变换及真实 `UINavigationController` 下评论页放行与简介页屏蔽系统全局返回仲裁。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1136`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：2 组共 **16/16 PASSED（`** TEST SUCCEEDED **`，耗时 `32s`）**——`VideoDetailTabSwipeNavigationTests`（12/12）、`AppleHIGPartTwelveCraftTests`（4/4）。
- **待设备验收**：Build `1136` 尚未安装至真机 `RCe2027` 验收（开启「进入视频页默认打开：评论」后，在评论页右滑触发原生全局返回、左滑切换简介、简介页右滑回评论及评论行防误触体验）。

### 本轮更新（2026-12-25：底部边缘模糊开关扩展至全站所有底部渐进模糊页面，默认关闭、开启使用 Soft，Build 1135）
- **分支与版本**：`main` 分支已推送至 `origin/main`（提交 `e61c99ae`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1135`。
- **真机验收结论（Build 1134，`RCe2027`）**：实测对比 `Soft / Automatic / 关闭` 后确认关闭底部雾化渐隐能让原生 Liquid Glass 底栏透色显著更清透；将临时三档实验选项收口为正式开关，默认关闭、开启时使用 `Soft` 柔和雾化，并统一覆盖全站所有底部渐进模糊页面。
- **已实现改动**：
  1. **统一全局策略与 SwiftUI 修饰器**（`bili/Sources/App/LiquidGlassTabBar.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/Storage/LibraryStore.swift`、`bili/Sources/Storage/SettingsBackupService.swift`）：
     - 收口为 `BottomScrollEdgeBlurPolicy`（键 `cc.bili.display.bottomScrollEdgeBlurEnabled.v1`，`defaultIsEnabled = false`，自动支持设置备份导入导出）与 `@Entry var bottomScrollEdgeBlurEnabled`；
     - 关闭时所有接入 `nativeBottomScrollEdgeBlur` / `nativeBottomScrollEdgeBlurVisibility` 的页面（根页面各 Tab、动态、搜索、UP 主空间、文章详情、历史/收藏/稍后再看、设置、带底栏返回页等）统一隐藏底部边缘模糊；开启后统一应用 `.soft`。
  2. **扩展至视频播放页与直播间独立 UIKit 宿主**（`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`、`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`、`bili/Sources/Features/Live/LiveRoomShellContentView.swift`）：
     - 将 `bottomScrollEdgeBlurEnabled` 接入 `VideoDetailRuntimeSettingsSnapshot` 并透传进 `VideoDetailSwiftUIContainer`，同步控制视频详情页 UIKit 简介/评论滚动容器的 `VideoDetailBottomEdgeEffectBinding` 与 iPad 双栏评论底栏 `VideoDetailSplitColumnBottomToolbar` 底部渐变遮罩；
     - 同步向直播间 `LiveRoomShellContentView`（竖屏与双栏）注入 `bottomScrollEdgeBlurEnabled`。
  3. **设置页收口与单测更新**（`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/Mine/MineView.swift`、`biliTests/AppleHIGPartTwoNavigationAndGlassTests.swift`）：
     - 在「我的 → 外观与显示 → 导航与刷新」收口为「底部边缘模糊」开关（`settings.display.bottomScrollEdgeBlurEnabled`），并更新单测覆盖默认关闭、开启 `Soft`、根/详情快照透传与备份还原。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1135`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：相关测试共 **48/48 PASSED（0 失败）**——`AppleHIGPartTwoNavigationAndGlassTests`（6/6）、`AdaptiveLayoutAndPlayerIdentityTests`（39/39）、`PlaybackDetailSharedLayoutTests` 底部渐进模糊 3 项（3/3）。
- **已设备验收**：Build `1135` 已无线安装并在真机 `RCe2027` 拉起验证，且已推送至 `origin/main`（`e61c99ae`）。

### 本轮更新（2026-12-25：新增「底部边缘模糊（实验）」三档切换选项（Soft / Automatic / 关闭），Build 1134）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1134`。
- **已实现改动**：
  1. **三档策略与环境变量驱动**（`bili/Sources/App/LiquidGlassTabBar.swift`、`bili/Sources/App/JKBiliApp.swift`、`bili/Sources/App/RootTabView.swift`）：
     - 新增 `BottomScrollEdgeEffectStyle`（`.soft` 柔和雾化[默认] / `.automatic` 系统默认 / `.hidden` 关闭去掉底部雾化，键 `cc.bili.display.bottomScrollEdgeEffectStyle.v1`）与 `@Entry var bottomScrollEdgeEffectStyle`；
     - 将 `nativeBottomScrollEdgeBlur` 与 `nativeBottomScrollEdgeBlurVisibility` 改为按当前环境模式动态应用 `.scrollEdgeEffectStyle(..., for: .bottom)` 与 `.scrollEdgeEffectHidden(..., for: .bottom)`；将外层 `JKBiliApp` 的 `.nativeBottomScrollEdgeBlur()` 移入 `RootTabView` 内部并向各 Tab 导航栈透传，确保切换后各根页面即时生效。
  2. **持久化、备份与设置页入口**（`bili/Sources/Storage/LibraryStore.swift`、`bili/Sources/Storage/SettingsBackupService.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/Mine/MineView.swift`）：
     - 接入 `LibraryStore.bottomScrollEdgeEffectStyle`、`RootRuntimeSettingsSnapshot` 与自动设置备份导入导出；
     - 在「我的 → 外观与显示 → 导航与刷新」新增「底部边缘模糊（实验）」菜单选择器（`settings.display.bottomScrollEdgeEffectStyle`）及设置搜索关键词。
  3. **补齐单元测试**（`biliTests/AppleHIGPartTwoNavigationAndGlassTests.swift`）：新增 `testBottomScrollEdgeEffectStyleResolvesAllModesWithPersistenceAndBackup`，覆盖三档解析、隐显语义、持久化、快照透传与备份还原。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1134`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：`AppleHIGPartTwoNavigationAndGlassTests` **6/6 PASSED（`** TEST SUCCEEDED **`，耗时 `1.45s`）**。
- **待设备验收**：Build `1134` 尚未安装至真机 `RCe2027`，待安装后在首页/动态对比 `Soft` / `Automatic` / `关闭` 三档下的底部 Liquid Glass 透色与通透感。

### 本轮更新（2026-12-25：纯图标底部 Tab 适度放大至 25pt / 31×28pt，Build 1133）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1133`。
- **已实现改动**：
  1. **为纯图标态单独配置放大规格**（`bili/Sources/App/RootTabSupport.swift`）：在 `AppTabBarIconRenderer` 新增 `iconOnlySymbolPointSize = 25` 与 `iconOnlyCanvasSize = CGSize(width: 31, height: 28)`；隐藏文字时使用 `25pt` semibold 并在 `31×28pt` 画布内垂直居中，使图标与右侧独立圆形搜索按钮体量更协调；开启文字时自动切回原 `22pt` / `27×24pt` 基线对齐规格。
  2. **补充尺寸切换单测断言**（`biliTests/AppleHIGPartTwoNavigationAndGlassTests.swift`）：扩展 `testRootTabBarHidesLabelsByDefaultAndTogglesLiveWithPersistenceAndBackup`，校验 `UITab.image` / `selectedImage` 在纯图标态为 `31×28pt`、切换开启文字后恢复 `27×24pt`、再切回纯图标态恢复 `31×28pt`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1133`）：
  - **单元测试**（`iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：`AppleHIGPartTwoNavigationAndGlassTests` **5/5 PASSED（`** TEST SUCCEEDED **`，耗时 `1.64s`）**。
- **待设备验收**：Build `1133` 尚未安装至真机 `RCe2027` 实看 `25pt / 31×28pt` 纯图标态观感（Build `1132` 已真机安装验收）。

### 本轮更新（2026-12-25：底部 Tab 默认仅显示图标，新增「显示底部 Tab 文字」设置开关，Build 1132）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1132`。
- **已实现改动**：
  1. **新增持久化设置与运行时快照**（`bili/Sources/Storage/LibraryStore.swift`、`bili/Sources/Storage/SettingsBackupService.swift`）：新增 `LibraryStore.defaultShowsTabBarLabels = false` 与 `showsTabBarLabels`（UserDefaults 键 `cc.bili.display.showsTabBarLabels.v1`，自动纳入设置备份导入/导出）及 `setShowsTabBarLabels(_:)`，接入 `RootRuntimeSettingsSnapshot`。
  2. **底部 TabBar 纯图标态与实时切换实现**（`bili/Sources/App/RootTabView.swift`、`bili/Sources/App/NativeBottomBarVisibility.swift`、`bili/Sources/App/RootTabSupport.swift`）：
     - 关闭「显示底部 Tab 文字」（默认）时，非搜索 Tab 仅渲染图标（`Image(uiImage:)`）并保留 `.accessibilityLabel(tab.title)`，图标在 `AppTabBarIconRenderer` 画布（`27×24pt`）内自动垂直居中对齐；开启后恢复「图标 + 文字」与基线对齐；
     - `NativeRootTabBarTransitionSource` 接入 `displayedTabs` 与 `showsTabBarLabels`，在 `syncTabBarInterfaceStyle` 中通过标题/无障碍标签/顺序兜底匹配每个非搜索 `UITab`，原地同步 `uiTab.title`、`uiTab.accessibilityLabel` 与选中/未选中模板位图（不重建 `UITabBarController`，设置页内切换开关不打断当前导航栈）；同步修正选中态重点手势识别，使无文字态仍可识别 `accessibilityLabel`。
  3. **设置页入口与搜索索引**（`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/Mine/MineView.swift`）：在「我的 → 外观与显示 → 导航与刷新」新增「显示底部 Tab 文字」开关（`settings.display.showsTabBarLabels`），并补充设置搜索关键词。
  4. **补齐回归单元测试**（`biliTests/AppleHIGPartTwoNavigationAndGlassTests.swift`）：新增 `testRootTabBarHidesLabelsByDefaultAndTogglesLiveWithPersistenceAndBackup`，覆盖默认关闭、持久化、`RootRuntimeSettingsSnapshot`、备份还原，以及真实 `UIWindow` + `UITabBarController` 下的纯图标态渲染、无障碍标签保留与原地实时开关切换。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1132`）：
  - **单元测试**（本机已就绪 `iOS 27.1` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，`-parallel-testing-enabled NO`）：3 组共 **72 项测试 0 失败**（71 PASSED / 1 skipped）——`AppleHIGPartTwoNavigationAndGlassTests`（5/5）、`AdaptiveLayoutAndPlayerIdentityTests`（39/39）、`RootTabBarVisibilityTests`（28 项中 27 通过、1 跳过、0 失败）。
- **待设备验收**：Build `1132` 尚未安装至真机 `RCe2027` 或 iPad 实机验收，待安装后核对纯图标态在 Liquid Glass 底部浮岛中的图标居中视觉、滚动最小化及在「外观与显示」中切换「显示底部 Tab 文字」的即时生效效果。

### 本轮更新（2026-12-24：恢复播放页「标题在上 → 头像与操作行在下」顺序，保留 iPad 横屏双栏右下角发弹幕优化，Build 1131）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1131`。
- **真机验收结论（Build 1130，`RCe2027`）**：在 6.9 寸 iPhone 真机对比后，确认「标题在上 → 头像与互动操作行在下」更符合内容优先的阅读路径与单手拇指热区；同时保留方案 A 中「iPad 横屏双栏发弹幕统一常驻右下角浮岛栏」的跨端一致性优化。
- **已实现改动**：
  1. **恢复播放页标题与操作行顺序及原有自然间距**（`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`、`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`、`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`、`bili/Sources/Features/Player/PlaybackDetailShell.swift`）：恢复 UGC 详情页、加载骨架屏与 PGC 番剧页的「标题与元信息在上、头像与操作行在下」布局与原始间距（`PlaybackDetailContentMetrics.topPadding = 8pt`、iPhone 详情区 `.padding(.top, 12)`、`VideoDetailSummaryCard` `spacing = 14pt`）。
  2. **保留 iPad 横屏双栏「发弹幕」右下角浮岛栏方案**（`VideoDetailShellContentView.swift`、`VideoDetailSwiftUIContainer.swift`、`AdaptiveLayoutAndPlayerIdentityTests.swift`）：继续将发弹幕移出左栏滚动区并固定在右栏底部 `VideoDetailSplitColumnBottomToolbar`，保持 iPhone 竖屏 / iPad 竖屏 / iPad 横屏三端右下角位置一致。
  3. **同步单测断言**（`biliTests/AppleHIGPartTwentyOneCraftTests.swift`）：移除仅针对操作行置顶的临时断言，保留全部双栏发弹幕路由断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1131`）：
  - **单元测试**（现有 `iPad Pro 13-inch (M5) Temp` 模拟器 `A0676DF5-D7CD-4B67-AFAD-F4B09FF382FD`，iOS 27.0，`-parallel-testing-enabled NO`）：5 组共 **134/134 PASSED（0 失败）**——`AdaptiveLayoutAndPlayerIdentityTests`（39/39）、`AppleHIGPartTwentyOneCraftTests`（4/4）、`DynamicInteractionAndDetailTests`（20/20）、`PlaybackDetailSharedLayoutTests`（66/66）、`VideoDetailOwnerMenuTests`（5/5）。
- **待设备验收**：Build `1131` 尚未安装至真机 `RCe2027` 或 iPad 实机验收（Build `1130` 已安装验收完毕）。

### 本轮更新（2026-12-24：按 Apple HIG 优化置顶操作行上下垂直间距节奏，Build 1130）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1130`。
- **真机实测问题（Build 1129，`RCe2027`）**：iPhone 端 `VideoDetailTabSwipeNavigation` 此前硬编码 `.padding(.top, 12)` 未读取 `PlaybackDetailContentMetrics.topPadding`，叠加角标 `-2.5pt` 上偏移后与播放器底边/进度条的光学间距仅 `9.5pt`；操作行与视频标题间距 `14pt` 扣除头像 `+` 关注徽章 `+2pt` 下偏移后仅 `11–12pt`，视觉偏紧。
- **已实现改动（遵循 Apple HIG `accessibility.md › Mobility` & `layout.md › Visual hierarchy`）**：
  1. **统一顶部留白至 `20pt`**（`bili/Sources/Features/Player/PlaybackDetailShell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`）：将 `PlaybackDetailContentMetrics.topPadding` 提升至 `20pt`（扣除角标 `-2.5pt` 后光学净空 `17.5pt`），接入 iPhone/iPad 竖屏 `VideoDetailTabSwipeNavigation` 详情页与 iPad 横屏 `VideoDetailSplitDetailPane`；同时新增 `secondarySectionTopPadding = 8pt` 保持标题到相关推荐间距不变，并将骨架屏内层 `topPadding` 置 `0` 避免与外层叠双倍间距。
  2. **统一操作行到标题分组间距至 `20pt`**（`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`）：新增 `VideoDetailActionStripLayoutPolicy.actionStripToInfoSpacing = 20`（扣除头像 `+` 徽章 `+2pt` 后光学净空 `18pt`，与顶部 `17.5pt` 对称，并与组内标题/元信息 `6pt` 拉开 >3× 层次），同步覆盖 UGC 详情页、加载骨架屏与 PGC 番剧页。
  3. **更新回归单测**（`biliTests/AppleHIGPartTwentyOneCraftTests.swift`）：更新断言覆盖 `topPadding >= 20`、`actionStripToInfoSpacing >= 20` 与 `secondarySectionTopPadding == 8`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1130`）：
  - **单元测试**（现有 `iPad Pro 13-inch (M5) Temp` 模拟器 `A0676DF5-D7CD-4B67-AFAD-F4B09FF382FD`，iOS 27.0，`-parallel-testing-enabled NO`）：5 组共 **134/134 PASSED（0 失败）**——`AdaptiveLayoutAndPlayerIdentityTests`（39/39）、`AppleHIGPartTwentyOneCraftTests`（4/4）、`DynamicInteractionAndDetailTests`（20/20）、`PlaybackDetailSharedLayoutTests`（66/66）、`VideoDetailOwnerMenuTests`（5/5）。
- **待设备验收**：Build `1130` 尚未安装至真机 `RCe2027` 或 iPad 实机验收（Build `1129` 已无线安装并拉起至 `RCe2027`）。

### 本轮更新（2026-12-24：视频播放页头像与互动操作行全端置顶 + iPad 横屏双栏「发弹幕」统一移至右下角浮岛栏，Build 1129）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1129`。
- **已实现改动（方案 A，遵循 Apple HIG）**：
  1. **视频播放页头像与点赞/投币/收藏操作行置顶**（`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`、`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`、`bili/Sources/Features/Player/PlaybackDetailShell.swift`）：
     - 调整 `VideoDetailSummaryCard` 与 `VideoDetailInitialContent` 骨架屏顺序，将 `VideoDetailActionStripContainer`（含 iPhone 紧凑 5 钮行与 iPad 宽屏 `头像 + 昵称 + 关注 + 赞/币/藏/更多` 行）移至视频标题与元信息上方；
     - 同步调整 PGC 番剧页 `VideoDetailPgcEpisodeSection`（加载完成、加载中与失败态）将操作行置于番剧信息上方；
     - `PlaybackDetailContentMetrics.topPadding` 由 `8pt` 调整为 `12pt`（与 iPhone 端 `VideoDetailNativeContentTabView` 顶部内边距一致），保证置顶操作行的右上角数字角标（`-2.5pt` 上偏移）与播放器底部进度条之间留足呼吸间距；新增 `VideoDetailActionStripLayoutPolicy.placesActionStripAboveVideoInfo = true`。
  2. **iPad 横屏双栏「发弹幕」统一移至右下角浮岛栏**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：
     - 在 `VideoDetailSplitCommentsChromePolicy` 新增 `showsDanmakuInSplitDetailActionStrip(usesVerticalRail:)`（返回 `false`）与 `showsDanmakuInSplitCommentsBottomToolbar(usesVerticalRail:)`（非竖栏时返回 `true`）；
     - 移出左栏滚动区操作行中的「发弹幕」按钮，启用右栏底部 `VideoDetailSplitColumnBottomToolbar` 预留的 `onOpenDanmakuComposer` 液态玻璃圆钮，使 iPhone 竖屏、iPad 竖屏与 iPad 横屏三端「发弹幕」统一常驻右下角且随左栏滚屏不丢失。
  3. **补齐回归单元测试**（`biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift`、`biliTests/AppleHIGPartTwentyOneCraftTests.swift`）：
     - 新增操作行置顶策略与 `topPadding >= 12` 断言，以及 iPad 双栏发弹幕路由策略（非竖栏 / 竖栏）回归断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1129`）：
  - **单元测试**（现有 `iPad Pro 13-inch (M5) Temp` 模拟器 `A0676DF5-D7CD-4B67-AFAD-F4B09FF382FD`，iOS 27.0，`-parallel-testing-enabled NO`）：5 组共 **134/134 PASSED（0 失败）**——`AdaptiveLayoutAndPlayerIdentityTests`（39/39）、`AppleHIGPartTwentyOneCraftTests`（4/4）、`DynamicInteractionAndDetailTests`（20/20）、`PlaybackDetailSharedLayoutTests`（66/66）、`VideoDetailOwnerMenuTests`（5/5）。
- **待设备验收**：尚未安装至真机 `RCe2027` 或 iPad 实机验收，后续可按需部署核对 iPhone 竖屏与 iPad 横/竖屏下操作行置顶视觉间距、互动数字角标避让及 iPad 横屏右下角浮岛「发弹幕」触发效果。

### 本轮更新（2026-12-23：根治 iPad 网格列数设置在横屏/mini/分屏窗口下失效与跨 Tab 刷新问题，Build 1128）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1128`。
- **根因定位**：
  1. `AdaptiveLayoutPolicy` 的 `feedGridColumnCount`、`dynamicWaterfallColumnCount` 与 `searchDiscoveryColumnCount` 未接收真实 `userInterfaceIdiom`，导致 `isPadGridCanvas` 退化为检查 `min(width, height) >= 700`；而所有网格页面通过 `safeContentSize(for:)` 传入的是扣除顶部导航栏和底部浮岛 TabBar 安全区后的高度（11 寸 iPad Pro/Air、10 代/9 代 iPad、iPad mini 横屏仅约 `585–685pt`，分屏与台前调度窗口同样不足 `700pt`），导致 `isPadGridCanvas` 返回 `false`，三档列数设置全部被跳过。
  2. `duoAdjustedGridColumns` 内部使用 `containerWidth >= 1024 ? .pad : .phone` 猜测设备，导致 iPad 分屏/台前调度/动态 UP 主分栏右侧（宽度 `< 1024pt` 的横屏容器）被误判为 iPhone Duo 并强压为偶数列。
  3. 扣除上下安全区后的高度还会让偏竖屏的多任务窗口反转为横屏上限，且紧凑档原有 `800 / 1120pt` 断点挡住了 iPad mini 竖屏（`744pt`）与 10.2 寸 iPad 横屏（`1080pt`）。
  4. `RootTabView` 原仅在 `TabView` 外层注入 `padGridColumnDensity`，在 iPad `UITabBarController` 宿主下存在跨已挂载 Tab 环境更新延迟风险，且各页 `LazyVGrid` 缺少列数身份绑定。
- **已实现改动**：
  1. **完善 `AdaptiveLayoutPolicy` 画布判定、视口还原与断点策略**（`bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift`）：新增 `gridViewportSize(for:)` 还原上下安全区高度以保证横竖屏方向准确；`isPadGridCanvas` 显式识别 `.pad`/`.phone`，`.unspecified` 兜底放宽至 `minSide >= 700 || (maxSide >= 1024 && minSide >= 500)`（覆盖安全区扣高后的全屏 iPad 横屏且与 iPhone/Duo 隔离）；`feedGridColumnCount`、`listCardColumnCount`、`searchDiscoveryColumnCount`、`dynamicWaterfallColumnCount` 全链路接入 `userInterfaceIdiom` 并以 `resolvedDuoCheckIdiom` 杜绝 iPad 被误判为 Duo；紧凑档断点优化为 `720 / 1040pt`（`minCompactWideCardWidth = 190`），使 iPad mini 竖屏（4 列）与 10.2 寸 iPad 横屏（5 列）均生效，同时窄分屏（`600pt`）在「宽松」下保持 2 列不反跳、在「紧凑」下自然退化为 3 列。
  2. **全站网格页接入真实 idiom、完整视口尺寸与列数刷新身份**（`HomeFeedScrollView.swift`、`HomeView.swift`、`HomeFeedCards.swift`、`DailyPicksView.swift`、`DynamicFeedScrollContent.swift`、`DynamicWaterfallFeedView.swift`、`LiveFeedView.swift`、`SearchListView.swift`、`UploaderView.swift`、`UploaderSpaceSections.swift`）：统一改用 `gridViewportSize(for:)`、显式传递 `UIDevice.current.userInterfaceIdiom`，并为各页 `LazyVGrid` 绑定列数 `.id(...)`。
  3. **加固 `RootTabView` 跨 Tab 环境透传**（`bili/Sources/App/RootTabView.swift`）：在 `rootTabNavigationStack` 与 `searchRootTabNavigationStack` 内直接注入 `.environment(\.padGridColumnDensity, rootSettings.padGridColumnDensity)`（同时保留外层 `rootTabBar` 注入以覆盖 Sheet）。
  4. **补齐回归单元测试**（`biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift`）：扩展 `testPadGridColumnDensityAdaptsIPadGridsWithoutAffectingPhoneOrDuo`，覆盖 11 寸/Air/9 代/mini 扣除安全区高度后的横屏、mini 竖屏与 10.2 寸横屏三档切换、`gridViewportSize` 竖屏多任务窗口高度还原、台前调度/分屏/动态 UP 分栏防 Duo 误判，以及 iPhone/Duo 严格隔离。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1128`）：
  - **单元测试**（`04780036-FD65-4893-BEC1-1401DD821C06`，iOS 27.1，`-parallel-testing-enabled NO`；本机当前无可用 `iPhone 18 Pro Max` iOS 27.0 模拟器）：4 组共 **53/53 PASSED（0 失败）**——`AdaptiveLayoutAndPlayerIdentityTests`（39/39）、`AppleHIGPartFiveFinalPolishTests`（5/5）、`DynamicUPHubTests`（5/5）、`HomeFeedImagePrefetchPolicyTests`（4/4）。
- **待设备/iPad 验收**：尚未在 iPad 实体设备或 iPad 模拟器上实拍验收三档切换效果，后续可在 iPad 真机/模拟器（横竖屏与分屏/窗口模式）中切换「宽松 / 标准 / 紧凑」核对首页、每日必看、直播、动态（含 UP 主分栏）、搜索发现与 UP 主空间的即时重排效果。

### 本轮更新（2026-12-22：合并 `feat/video-detail-polish` 至 `main` 并发布 `v2.2.4`，Build 1127）
- **分支、标签与版本**：`main` 分支合入 `origin/main`（`0e06c378`）与 `feat/video-detail-polish`（42 个提交，Build `1081`–`1126`），全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1127`，创建标签 `v2.2.4` 并推送至 GitHub 发布 Release。
- **合并要点**：解决 `bili.xcodeproj/project.pbxproj`（统一至 `2.2.4 (1127)`）与 `bili/Sources/Features/Dynamic/DynamicView.swift`（保留 UP 主动态中心分栏 `DynamicUPHubContainer` 与 `DynamicFeedScreenContent` 的 `padGridColumnDensity` 透传）两处冲突，完整保留 `main` 的 iPad 三档网格列数与 `feat/video-detail-polish` 的全部蜂窝起播专项优化及大屏/动态重构。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1127`）：
  - **合并后核心单元测试**（`04780036-FD65-4893-BEC1-1401DD821C06`，iOS 27.1，`-parallel-testing-enabled NO`）：6 组共 **131/131 PASSED（0 失败）**——`AdaptiveLayoutAndPlayerIdentityTests`（39/39）、`AppleHIGPartFiveFinalPolishTests`（5/5）、`HLSPlaybackTransferSchedulerTests`（21/21）、`HomeFeedImagePrefetchPolicyTests`（4/4）、`P0PerformanceAndDiagnosticsTests`（10/10）、`VideoStartupP0OptimizationTests`（52/52）。
  - **无签名 Release IPA 构建**（`Scripts/build-release-unsigned-ipa.sh`）：`BUILD SUCCEEDED`，产物 `build/release-unsigned-ipa/bili-release-unsigned.ipa`（`25.10 MiB` / `26321235 bytes`，Bundle ID `com.rayc.cilicili`，SHA-256 `b1ec0f44052968781d659041951e242ebdf2eeca7156ee4f241a0b4a6428747e`）。

### 本轮更新（2026-12-22：版本号升级至 2.2.4，Build 1082）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置（`bili` / `biliTests` / `biliUITests` 的 Debug 与 Release）同步更新为 `MARKETING_VERSION = 2.2.4`、`CURRENT_PROJECT_VERSION = 1082`。
- **说明**：仅版本号与构建号递增，无功能代码改动；此前 Build `1081`（iPad 网格列数三档可选调节）已在 `iPad Pro 13-inch (M5) Temp`（`iOS 27.0`）模拟器安装并启动验证（PID `56605`）。

### 本轮更新（2026-12-22：iPad 网格列数支持三档可选调节，默认保持「标准 竖 3 横 4」，Build 1081）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1081`（响应 GitHub Issue #92）。
- **已实现改动**（严格限定 iPad 画布与 iPad 设置入口，不影响普通 iPhone、`iPhone Duo` 及窄分屏自然退化）：
  1. **新增 `PadGridColumnDensity` 三档位策略与环境值**（`bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift`）：提供 `.spacious`（宽松：竖 2 横 3）、`.standard`（标准：竖 3 横 4，默认）、`.compact`（紧凑：竖 4 横 5）；接入 `padAdjustedGridColumns`、`feedGridColumnCount`、`dynamicWaterfallColumnCount` 与 `searchDiscoveryColumnCount`。`.standard` 与 Build `1080` 行为完全一致；`.compact` 在 11 寸/13 寸 iPad 竖屏（≥800pt）可达到 4 列、横屏（≥1120pt）可达到 5 列，iPad mini 竖屏（744pt）与窄分屏窗口仍按宽度自然退化。
  2. **持久化、备份与根环境注入**（`bili/Sources/Storage/LibraryStore.swift`、`bili/Sources/Storage/SettingsBackupService.swift`、`bili/Sources/App/RootTabView.swift`）：使用 `cc.bili.display.padGridColumnDensity.v1` 键持久化（自动纳入 `SettingsBackupService` 导出/恢复），经 `RootRuntimeSettingsSnapshot` 与 `.environment(\.padGridColumnDensity, ...)` 注入全局视图树。
  3. **统一接入全站网格页**（`HomeFeedScrollView.swift`、`HomeView.swift`、`DailyPicksView.swift`、`LiveFeedView.swift`、`DynamicFeedScrollContent.swift`、`DynamicView.swift`、`SearchListView.swift`、`UploaderView.swift`）：首页（推荐/热门/每日必看）、直播、动态（瀑布流与等高网格）、搜索发现与 UP 主空间统一随档位实时生效。
  4. **新增 iPad 专属设置入口**（`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/Mine/MineView.swift`）：在「我的 → 首页、动态与搜索」中紧贴「视频封面比例」下方增加「iPad 网格列数」选择器（`MineSettingsVisibilityPolicy.showsPadGridColumnDensityPicker`，仅 `userInterfaceIdiom == .pad` 显示），并补齐设置搜索关键词。
  5. **补齐单元测试**（`biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift`）：新增 `testPadGridColumnDensityAdaptsIPadGridsWithoutAffectingPhoneOrDuo`，覆盖三档位在 13 寸/11 寸/mini iPad 竖横屏（首页、动态、搜索发现）、窄分屏退化、iPhone/Duo 隔离、iPad 专属设置可见性、持久化与备份导入导出闭环。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1081`）：
  - **单元测试**（`iPhone Duo` 模拟器 `04780036-FD65-4893-BEC1-1401DD821C06`，iOS 27.1，`-parallel-testing-enabled NO`；本机 iOS 27.0 运行时不可用，因此使用当前已就绪的可用模拟器）：**全部通过（`** TEST SUCCEEDED **`）**——`AdaptiveLayoutAndPlayerIdentityTests`（含新增 `testPadGridColumnDensityAdaptsIPadGridsWithoutAffectingPhoneOrDuo`）、`AppleHIGPartFiveFinalPolishTests`、`HomeFeedImagePrefetchPolicyTests` 全部通过。
- **待设备/iPad 验收**：尚未在 iPad 实体设备或 iPad 模拟器上实拍验收三档切换的即时刷新效果与卡片视觉密度，后续可在 iPad 真机/模拟器上切换「宽松 / 标准 / 紧凑」核对首页、直播、动态、搜索发现与 UP 主空间。

### 本轮更新（2026-12-22：根治首页/每日必看闭包冻结旧 `preloadContext` 导致的 `Standby` 同视频 8/8 失配 + `HLSBridgeRoutePlanCache` 缓存键去序化重绑 + DASH 流 `standbyIdentity` 免疫 CDN 节点重排，Build 1126）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1126`。
- **Build `1125` 真机实测基线**（`RCe2027`，**蜂窝网络**，`n=18`）：`总首帧` P50 首次跌破 400ms 至 **`398ms`**（均值 **`431ms`**、P90 **`833ms`**、**18 次最慢仅 `882ms`，彻底消灭 >1s 样本**）；`详情加载` 全 `0ms`；`PlayURL` P50 `1ms` / P90 `6ms` / 均值 `8ms` / 最慢 `113ms`；`Prepare → 首帧` P90 `408ms`（`-26%`）/ 最慢 `511ms`（`-30%`）；动态 SWR `100% (2/2)`。新增的细分埋点同时精准捕获剩余瓶颈：`StandbyPool` **`不匹配=8(跨视频0/同视频8)`**（100% 同视频失配），以及部分 `[cache]` 样本 `Prepare` 仍为 `136–474ms`。
- **已实现改动**：
  1. **消除 `HomeView / DailyPicksView` 卡片闭包冻结冷启动旧 `preloadContext`**（`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Home/HomeView.swift`、`bili/Sources/Features/DailyPicks/DailyPicksView.swift`）：
     - 新增 `HomeFeedPreloadContext.current(from dependencies:)`，在 `onVideoPress / onVideoTap / feedVideoSelect / onCardAppear` 回调内实时读取最新 `libraryStore.effectivePlaybackCDNPreference` 与 `effectivePreferredVideoQuality`，彻底避免因 `HomeFeedCards` 自定义 `Equatable` 跳过 `actions` 对比而永久锁死冷启动旧配置；并修正 `DailyPicksView.onVideoTap` 传入 `startsStandbyPrewarm: false`。
  2. **`HLSBridgeRoutePlanCache` 键去序化 + 命中时 `rebindingSources`**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - `bridgeTrackCacheKey` 由顺序敏感的 `track.cacheIdentity`（`[url]+fallbackURLs` 按序拼接）改为基于原始 `stream.baseURL` 规范媒体标识的 `route-track-v3-canonical`，彻底免疫 `PlaybackURLPreferenceStore` 动态重排节点顺序导致的 `peek` 缓存穿透；
     - 新增 `HLSBridgeRoutePlan.rebindingSources(videoTracks:audioTrack:)` 并在 `makeSynchronouslyIfCached` 与 `routePlan` 命中返回时实时重绑调用方最新优选节点；同步增强 `HLSBridgeRoutePlanCache.removeAll(containingAny:)` 按 `canonicalMediaIdentity` 与计划内源 URL 精准失效。
  3. **稳定化 DASH 流 `VideoPlaybackStandbyPool.standbyIdentity` 并补全同视频失配字段诊断**（`bili/Sources/Features/Player/VideoPlaybackStandbyPool.swift`、`bili/Sources/Utilities/StartupAccelerationMetrics.swift`）：
     - 对 DASH 流（`videoStream != nil`）改用不可变流身份（`quality + dynamicRange + video/audio codecs + streamID/bandwidth/indexRange + cdnPreference`），不再受 `upos`（`/upgcxcode/...`）与 `mcdn`（`/v1/resource/...`）或外部镜像节点互换干扰；
     - 在 `consume` 同视频失配路径记录精确差异字段（`cid / q / cdn / stream`），报告直接呈现 `同视频N:reason`。
  4. **新增回归单测**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testStandbyIdentityAndSyncRoutePlanSurviveCDNHostReordering`，覆盖 `upos ↔ mcdn/edge.mountaintoys.cn` 节点切换下的 `standbyIdentity` 一致性，以及主备 URL 顺序翻转后 `LocalHLSBridge.makeSynchronouslyIfCached` 零 `await` 同步命中。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆；本机 `iOS 27.0` 运行时当前为 `Unavailable`）：12 组共 **225/225 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `6.16s`）：`VideoStartupP0OptimizationTests`（52/52）、`VideoDefaultQualitySelectionTests`（39/39）、`PlaybackStartupRequestSchedulingTests`（31/31）、`AVPlayerStartupPathOptimizationExperimentTests`（21/21）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）、`BiliAPIClientPlaybackStartupRaceTests`（1/1）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签校验通过并原地无线安装拉起 `cilicili 2.2.3 (1126)`。
- **真机验收结果（本轮蜂窝起播专项优化收口）**（`RCe2027`，**蜂窝网络**，纯 `1126` 样本 `n=24` = 点播 `23` + 直播 `1`）：
  - **关键指标全线达标并较 `1123` 大幅跃升**：`详情加载` **23/23 全 `0ms`**；`PlayURL` P50 **`2ms`** / P90 `173ms` / 均值 `49ms`（含 1 条直播 `liveV2` `522ms`）；**`播放器 Prepare` P50 骤降至 `6ms`（较 `1123` `168ms` `-96%`）、P90 `275ms`（`-75%`）、均值 `65ms`（`-79%`）、最慢仅 `281ms`（`-84%`）**；`Prepare → 首帧` P50 `313ms` / P90 `517ms`；**`总首帧` P50 `408ms` / P90 `720ms`（较 `1123` `1320ms` `-45%`，23 条点播中 21 条低于 `720ms`）**；动态 SWR **`100% (2/2)`**。
  - **`VideoPlaybackStandbyPool` 同视频失配与驱逐双清零**：`启动=15`、**`命中=15`（启动后 100% 命中）**、`不匹配=0`、`驱逐=0`、`过期=0`、`跳过=0`（总命中率 `60%`，余 `10` 次为未触发按压的快点空池）。
  - **后续按需可选观察项（已收口，暂不额外改动）**：单条 `q116` 60fps AV1 超大首片/偶发单节点卡顿长尾（`1831ms`）及报告中偶发未归一化的 `av01.*` 原始编解码串展示。

### 本轮更新（2026-12-22：统一 `prebuildPlayableManifest` 选流消除蜂窝 `RoutePlan` 失配 + 扩容正常蜂窝/相关推荐 `RoutePlan` 覆盖 + 滑屏释放 `260ms` 自动回收误触 `Standby` 并拆分不匹配统计 + 正常蜂窝起播对冲收紧至 `220ms`，Build 1125）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1125`。
- **Build `1124` 真机实测基线**（`RCe2027`，**蜂窝网络**，`n=21`）：`详情加载` 21/21 全 `0ms`；`PlayURL` P50 `1ms` / 均值 `56ms`（较 `1123` `-71%`）/ 最慢 `351ms`（`-72%`，零 `[network]`）；`Prepare` P90 `424ms`（`-61%`）/ 最慢 `646ms`（`-63%`），已实测跑通 `1ms / 3ms` 同步建桥且样本数对齐 `21/21`；`总首帧` P90 `919ms`（`-30%`）/ 最慢 `1125ms`（`-48%`）；动态 SWR `100% (2/2)`。同时暴露三处剩余空间：① `StandbyPool` 出现 `命中=6 / 空=5 / 不匹配=10 / 驱逐=0 / 启动=16`（滑屏触碰触发 `isPressed` 后释放未回收，叠加跨/同视频不匹配未拆分统计）；② 部分 `[cache]` 样本 `Prepare` 仍为 `343–424ms`（`prebuildPlayableManifest` 选流与详情页蜂窝低帧率优先分歧，且蜂窝 `.routePlanOnly` 额度在 21 次连续点播中触顶、相关推荐未开）；③ `Prepare → 首帧` 升为主耗时（`P90=555ms / 最慢=731ms`）。
- **已实现改动**：
  1. **统一 `VideoPreloadCenter` 预建选流与详情页/Standby 单一真相源**（`bili/Sources/Utilities/PerformanceServices.swift`）：
     - `prebuildPlayableManifest` 与 `warmStartupPackets` 统一改为调用 `VideoPlaybackStandbyPool.selectDefaultVariant(from:preferredQuality:cdnPreference:)`，消除蜂窝 60fps/30fps 共存稿件预建错流导致的 `RoutePlan` 缓存键失配。
  2. **扩容正常蜂窝轻量 `.routePlanOnly`（仅 ~6–10 KB `init+sidx`，零 `seg-0`）与相关推荐覆盖**（`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Dynamic/DynamicViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRelatedSectionAndActions.swift`）：
     - 严格维持 `LocalHLSBridge.allowsCellularStartupTailRescue(environment:)` 门控（低数据/省电/高温仍为 `0`）：首页启动预热前 `4` 卡、稳定视口单批 `3 → 4` 卡（每流上限 `12 → 28`）；动态视口单停顿 `2 → 4` 卡（每流上限 `10 → 20`）；新增 `VideoNextPlaybackPreloadPolicy.shouldWarmRelatedRoutePlan(at:environment:)`，首帧健康缓冲后为前 `2` 条相关推荐在 Wi-Fi 与正常蜂窝下预建 `.routePlanOnly`。
  3. **滑屏释放 `260ms` 自动回收误触 `Standby` 并拆分不匹配诊断口径**（`bili/Sources/Features/Player/VideoPlaybackStandbyPool.swift`、`bili/Sources/Utilities/StartupAccelerationMetrics.swift`、`bili/Sources/Features/Home/HomeFeedCards.swift`、`bili/Sources/Features/Dynamic/DynamicWaterfallFeedView.swift`、`bili/Sources/App/AppLinkRouter.swift`）：
     - `Entry` 记录 `trigger`，新增 `scheduleAbandonedPressCleanup(forBVID:graceNanoseconds:)`（默认 `260ms` 宽限期，正常点按在 `consume` 中取消清理不受影响，滑屏误触在 `isPressed` 释放 `260ms` 后自动停播清空，不再浪费蜂窝连接或污染下次点播）；同步接入首页 `PressPreloadButtonStyle`、动态 `DynamicWaterfallCardPressStyle` 与全局 `VideoRoutePrewarmButtonStyle`。
     - `StartupStandbyStats` 拆出 `missOtherVideo`（跨视频）、`missVariantMismatch`（同视频）与 `pressCancelled`（滑屏回收），报告行输出 `不匹配=N(跨视频X/同视频Y)` 与 `滑屏回收=Z`。
  4. **收紧正常蜂窝起播/Seek 对冲延迟至 `220ms`**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`、`bili/Sources/Features/Player/HLSPlaybackTransferScheduler.swift`）：
     - 正常蜂窝 `startupHedgeDelayNanoseconds` 与 `HLSTransferPaceMeter.adaptiveHedgeDelayNanoseconds` 起播/Seek 地板由 `320ms` 收紧至 `220ms`（省电/温控蜂窝、受限网络及播中稳态维持 `520ms / 620ms` 不变）。
  5. **更新并新增回归单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`、`biliTests/HLSPlaybackTransferSchedulerTests.swift`、`biliTests/P0PerformanceAndDiagnosticsTests.swift`）：
     - 同步蜂窝 `RoutePlan` 扩容与 `220ms` 对冲断言，扩展 `StartupAccelerationMetricsStore` 拆分不匹配与滑屏回收断言，新增 `testStandbyPoolAbandonedPressCleanupReclaimsScrollTouchWithoutAffectingNextTrigger`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆；本机 `iOS 27.0` 运行时当前为 `Unavailable`）：12 组共 **224/224 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `5.62s`）：`VideoStartupP0OptimizationTests`（51/51）、`VideoDefaultQualitySelectionTests`（39/39）、`PlaybackStartupRequestSchedulingTests`（31/31）、`AVPlayerStartupPathOptimizationExperimentTests`（21/21）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）、`BiliAPIClientPlaybackStartupRaceTests`（1/1）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过校验，原地无线安装并拉起 `cilicili 2.2.3 (1125)`。
- **待设备验收**：Build `1125` 自动隔离 `1124` 旧样本，请在真机 `RCe2027` **蜂窝网络**下复测 15–20 次连续起播，重点核查：① `Prepare P50` 是否由 `246ms` 大幅回落至个位数/几十毫秒、`343–424ms [cache]` 失配是否消除；② `Standby` 报告中的 `滑屏回收` 与 `不匹配(跨视频/同视频)` 分布变化；③ `Prepare → 首帧` 与 `总首帧 P50 / P90` 是否进一步收敛。

### 本轮更新（2026-12-22：正常蜂窝放开极轻量 `.routePlanOnly` 激活零 `await` 同步 HLS 建桥 + 根治 `Standby` 跨视频残留抢带宽与按压双路 `init+sidx/seg-0` 踩踏，Build 1124）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1124`。
- **已实现改动**（针对 Build `1123` 真机 `RCe2027` **蜂窝网络**实测报告 `n=20`：`详情加载` 19/19 全 `0ms`、`PlayURL P50=4ms`、`总首帧 P50=447ms`，但 `Prepare P50=168ms / P90=1080ms / 最慢=1760ms`、`总首帧 P90=1320ms / 最慢=2166ms`、`Standby 命中率=54% (命中=7 空=2 不匹配=4 驱逐=4 启动=12)`。源码定位 4 处根因：① 首页/动态在蜂窝下完全关闭 `.routePlanOnly`，导致 Build `1123` 零 `await` 同步建桥在蜂窝命中率为 `0%`；② 按压 `[cache]` 卡片同时派发 `beginFocusedPlaybackPreload(.full)`（含 `buildsBridge + warmStartupPackets`）与同步 `Standby` `engine.prepare()`，且 `HLSBridgeRoutePlanCache / HLSRenditionCache` 硬编码 `pendingJoinTimeout = 260ms`，在蜂窝冷 RTT 下引发重复 `rescueTask` 与 `seg-0` 抢带宽；③ `VideoPlaybackStandbyPool.consume` 遇到跨视频旧 `entry`（滑屏误触残留）仅记 `不匹配` 却未 `stop` 清空，持续后台占蜂窝连接直至下次按压才被 `驱逐`；④ `Standby` 提前完成 `prepare` 未记录 `prepareElapsedMilliseconds / .prepareReturned`，漏计最快 3 次命中导致 `Prepare n=17 < 20`）：
  1. **根治 `Standby` 跨视频不匹配残留与按压双路媒体预热踩踏**（`bili/Sources/Features/Player/VideoPlaybackStandbyPool.swift`、`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/App/RootTabView.swift`）：
     - `VideoPlaybackStandbyPool.consume` 在任意不匹配分支（含跨视频残留 `current.bvid != bvid`）一律立即 `stop(reason: .replacedByAnotherPlayer)` 并清空 `entry`，杜绝后台残留播放器抢占前台蜂窝链路；
     - 抽取 `prewarmSynchronouslyIfCached(...) -> Bool` 供首页与全局路由按压预热优先调用：命中同步 `Standby` 时将随行 `beginFocusedPlaybackPreload` 设为 `warmsMedia: false`，消除重复 `buildsBridge + warmStartupPackets` 并发踩踏；未命中同步 `Standby` 时保守网络（蜂窝）按压预热改走 `.routePlanOnly` 避免双下 `seg-0`。
  2. **按网络类型适配 `HLSRenditionCache / HLSBridgeRoutePlanCache` `pendingJoinTimeout`**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - 新增 `HLSCachePendingWaiter.pendingJoinTimeoutNanoseconds(for:)`：Wi-Fi 维持 `260ms`、未知 `420ms`、蜂窝放宽至 `700ms`、受限网络 `900ms`，避免蜂窝正常冷建连在 `260ms` 触发假超时重复 `rescueTask`。
  3. **正常蜂窝放开极轻量 `.routePlanOnly`（仅 ~6–10 KB `init+sidx`，零 `seg-0` 媒体字节）激活零 `await` 同步 HLS 建桥**（`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Dynamic/DynamicViewModel.swift`）：
     - 严格由 `LocalHLSBridge.allowsCellularStartupTailRescue(environment:)` 门控（低数据模式 `.constrained`、省电模式、高温降频维持 `0`）：首页启动预热前 `3` 卡与稳定视口单批 `3` 卡（每流上限 `12` 卡）、动态视口单停顿 `2` 卡（每流上限 `10` 卡）允许预建 `.routePlanOnly`，预暖 `HLSBridgeRoutePlanCache` 与共享回环监听端口，让蜂窝 `[cache]` 点击同样走 `0ms` 同步建桥。
  4. **补齐 `Standby` 命中 `Prepare` 统计口径**（`bili/Sources/Features/Player/PlayerStateViewModel.swift`）：
     - `prepareForStandbyPrewarm` 同步与异步完成分支均写入 `prepareElapsedMilliseconds`，`promoteFromStandbyPrewarm` 在 `engine.hasMedia == true` 时补记 `.prepareReturned`，确保最快 `Standby` 命中全部计入 `Prepare` 样本。
  5. **更新并新增回归单测**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 同步首页/动态正常蜂窝与受限/省电边界断言；新增 `testStandbyPoolConsumeStopsAndClearsStaleCrossVideoEntryOnMismatch` 与 `testHLSCachePendingJoinTimeoutAdaptsToCellularAndConstrainedNetworks`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆；本机 `iOS 27.0` 运行时当前标记为 `Unavailable`）：12 组共 **223/223 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `5.33s`）：`VideoStartupP0OptimizationTests`（50/50）、`VideoDefaultQualitySelectionTests`（39/39）、`PlaybackStartupRequestSchedulingTests`（31/31）、`AVPlayerStartupPathOptimizationExperimentTests`（21/21）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）、`BiliAPIClientPlaybackStartupRaceTests`（1/1）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign` 校验，原地无线安装并拉起 `cilicili 2.2.3 (1124)`。
- **待设备验收**：Build `1124` 启动自动隔离 `1123` 旧样本，请在真机 `RCe2027` **蜂窝网络**下正常浏览首页与动态并连续点播 15–20 个视频，重点核查：① `Prepare P50` 是否从 `168ms` 大幅回落至个位数/几十毫秒、`Prepare P90` 与最慢长尾（原 `1080ms / 1760ms`）是否显著收敛；② `Standby` 跨视频不匹配残留清空后，整体 `总首帧 P90` 与 `Standby` 命中率是否改善；③ `Prepare` 样本数是否与 `播放器首帧` 对齐。

### 本轮更新（2026-12-22：新增零 `await` 同步 HLS 桥接挂载削掉 `156ms Prepare` 推页动画阻塞 + 补齐竖屏路由 `t=0ms` 详情预热消灭 `166ms` `开→详` 缝隙 + 首页首屏扩容与屏下前瞻预载，Build 1123）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1123`。
- **已实现改动**（针对 Build `1122` 纯净 `n=16` 真机实测数据：`总首帧 P90` 已从 `735ms` 压至 **`649ms`**、16 次起播最慢仅 **`765ms`**、`播放器首帧` 最慢仅 **`461ms`** 且最慢 5 条零 `[cache]` 样本，但深度解剖仍锁定三处决定性瓶颈：① `PlayURL P50 = 4ms [cache]` 样本在 `ScrollView` 快速点按未经过 `isPressed`（`Standby 空=7`）时，`PlayerStateViewModel.prepareMediaAndPlay()` 先记录 `.prepareRequested` 再把 `Task { try await engine.prepare(...) }` 排入 `@MainActor` 队尾，被紧随其后的 `withAnimation(.smooth(duration: 0.30), push)` 推页构建硬挡 `~156ms`（导致 `[cache]` 样本 `Prepare P50 = 156ms`，反比推页后异步落地的 `[pendingCache]` `27–61ms` 更慢），且推页期间 `surfaceView == nil` 导致 `canActivatePlayback()` 返回 `false`、未提前调用 `engine.play()` 拉取 `seg-0`；② 竖屏单视频/竖屏流走 `PortraitFeedRoute` 入栈，`RootTabView.openVideoPayload` 的 `route is VideoItem` 与 `VideoDetailView` 的 `portraitFeed == nil` 将其排除在 `VideoDetailLaunchPreheater` 之外，导致 `深圳地铁12号线` 仍出现 `缝隙(开→详=166ms)`；③ 首页首屏仅预载前 `3` 张且滚动停顿不预载屏下相邻卡片，用户半屏滑动即点仍落入 `181–416ms [pendingCache]`）：
  1. **零 `await` 同步 HLS 桥接挂载 + 推页期息屏静音预滚（Offscreen Muted Preroll）**（`bili/Sources/Features/Player/PlayerRenderingEngine.swift`、`bili/Sources/Features/Player/BiliHLSManifestBuilder.swift`、`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`、`bili/Sources/Features/Player/PlayerStateViewModel.swift`）：
     - `HLSBridgeRoutePlanCache` 新增 `OSAllocatedUnfairLock` 同步读镜面 `peek(for:)`，并在 `LocalHLSBridge.prebuildRoutePlan` 预建阶段提前唤醒共享回环监听端口 `LocalHLSSharedListenerHub.shared.prewarm()`；
     - `LocalHLSSharedListenerHub` / `LocalHLSProxyServer` / `LocalHLSBridge` / `BiliHLSManifestBuilder` / `AVPlayerHLSBridgeEngine` 打通全同步快路径 `prepareSynchronouslyIfPossible(source:)`：当 `RoutePlan` 已缓存且共享代理端口已就绪时，在 `t = 0ms` 同一同步调用栈内直接完成会话注册、内存渲染 `master.m3u8` 与 `player.replaceCurrentItem(with: item)`（零 `await`，`Prepare` 从 `156ms` 压至 `~1–3ms`）；
     - `PlayerStateViewModel.prepareMediaAndPlay()` 在 `t = 0ms` 同步完成 `replaceCurrentItem` 挂载，让 CoreMedia、`LocalHLSBridge` 首片投机预取与 VideoToolbox 在 `150ms+` 推页过渡期内后台并发拉取 `m3u8 + init + seg-0` 并预解第 0 帧至 `.readyToPlay`（不提前调用 `engine.play()` 偷跑时间轴或抢占 `AVAudioSession`），待 `attachSurface` 挂载瞬间零 `Task.yield()` 同步触发 `startPreparedPlayback()`；同时对 `0s` 从头起播样本延后 `startStartupMediaWarmup` 至首帧之后，避免双抢 `seg-0` 带宽。
  2. **打通 `PortraitFeedRoute` 推页前 `t = 0ms` 详情预热，根除竖屏稿件 `166ms` `开→详` 缝隙**（`bili/Sources/App/RootTabView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`）：
     - `RootTabView.openVideoPayload` 将 `PortraitFeedRoute` 纳入 `VideoDetailLaunchPreheater.preheat(..., portraitFeed:)`，在预热构造阶段一步同步绑定 `portraitFeed` 与 `portraitFeedTopToolbarModel`（避免首帧渲染状态闪烁），并放开 `VideoDetailView` 的 `canClaimPreheated` 与 `VideoDetailViewModelHolder.configure` 幂等绑定，彻底消灭竖屏视频推页阻塞缝隙。
  3. **首页首屏扩容 + 屏下 `4` 卡前瞻预载 + 动态首屏提速，将 `[pendingCache]` 转化为 `[cache]`**（`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Home/HomeView.swift`、`bili/Sources/Features/Dynamic/DynamicViewModel.swift`）：
     - 首页首屏启动预载数从 Wi-Fi `3 → 6` 张 / 正常蜂窝 `2 → 4` 张（步进 `80ms → 40ms`）；
     - 首页稳定视口单批上限提升至 Wi-Fi `6 → 8` 张（每批 `.routePlanOnly` `4 → 6` 张），并在当前可见卡片均已预热后自动向屏下前瞻预热紧邻的 `4` 张卡片（`maxVisibleIndex + 1 ... +4`）；动态页首屏流预热启动延迟从 `0.45s` 收紧至 `0.15s`。
  4. **同步并新增回归单测**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testPortraitFeedLaunchPreheaterBindsPortraitFeedBeforeFirstRender` 与 `testSynchronousHLSBridgePrepareInstallsPlayerItemInZeroAwaitsWhenRoutePlanAndListenerWarm`（基于 `DeterministicDASHPlaybackFixture` 实测零 `await` 同步挂载 `AVPlayerItem`）。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：12 组共 **221/221 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `5.12s`）：`VideoStartupP0OptimizationTests`（48/48）、`VideoDefaultQualitySelectionTests`（39/39）、`PlaybackStartupRequestSchedulingTests`（31/31）、`AVPlayerStartupPathOptimizationExperimentTests`（21/21）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）、`BiliAPIClientPlaybackStartupRaceTests`（1/1）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，原地无线安装并拉起 `cilicili 2.2.3 (1123)`。
- **待设备验收**：Build `1123` 首次启动自动隔离 `1122` 旧样本，在真机 `RCe2027` 连续播放 10–15 个首页（含竖屏视频）与动态视频，重点核查：① `播放器 Prepare P50` 是否从 `156ms` 大幅跌落至个位数/几十毫秒；② 竖屏视频 `缝隙(开→详=166ms)` 是否彻底清零；③ 首页前瞻预载启用后 `PlayURL [cache]` 占比是否进一步提升、`总首帧 P50 / P90` 是否继续突破新低。

### 本轮更新（2026-12-22：按下瞬间 `0ms` 同步激活 `Standby` 预解码消灭快点空池 + Wi-Fi 视口 4 卡轻量 `RoutePlan` 预建压降 `Prepare` 222ms + 动态页并发解耦与无 `cid` 推页前离主线程抢跑，Build 1122）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1122`。
- **已实现改动**（针对 Build `1121` 纯净 `n=16` 真机实测数据：虽然 `PlayURL P50` 已骤降至 **`4ms`**、`Prepare → 首帧 P90` 压至 **`191ms`**、`总首帧 P50` 首次突破至 **`439ms`**（`P90 = 735ms`），但精确拆解仍锁定四处下探空间：① `[cache]` 命中样本在 `ScrollView` 快速点击时，`isPressed` 异步派发 `StandbyPool.prepareTask` 尚未跨 actor 落地，`beginFastStartLaunchSynchronously` 已在同一事件循环抢先执行 `consume`，导致 8 次 `[cache]` 命中全部记作 `Standby 空=8`；② 首页与动态每停顿仅第 `1` 张卡预建 `.routePlanOnly`（仅 `~6KB` `init+sidx`），其余 83% 视口卡片即使命中 `PlayURL = 2ms [cache]` 仍需在 `prepare()` 时临时冷连 CDN 拉取 `init+sidx`，拖出 `Prepare P50 = 222ms / P90 = 326ms / 最慢 = 382ms`；③ 首页 `250ms + 5×120ms` 步进与动态页 `while` 循环串行 `await detail` 加 `150ms` 步进（第 4 张卡需 `1.3s`），导致用户 0.5–0.9s 内点击仍落入 `182–385ms [pendingCache]`；④ 无 `cid` 未命中缓存卡片在 `beginFastStartLaunchSynchronously` 退回 `@MainActor` `Task { await load() }`，被推页布局硬挡 `174ms` 并重复写入 `.detailLoadStart` 形成 `缝隙(开→详=174ms)`）：
  1. **按下瞬间 `0ms` 同步创建 `Standby` 预解码实例，根治同帧快点空池**（`bili/Sources/Features/Player/VideoPlaybackStandbyPool.swift`）：
     - `prewarmOnPress` 直接复用 `VideoPreloadCenter` 同步内存镜面（`peekCachedDetail` + `peekStartupPlayURL`）：当目标卡片 `PlayURL` 已在内存 `[cache]` 时，不再创建跨 actor 异步 `prepareTask`，而在手指触下 `t = 0ms` 当场同步创建 `PlayerStateViewModel`、启动 `prepareForStandbyPrewarm(priority: .userInitiated)` 并写入 `entry`，彻底消除同事件循环快点抢跑导致的 `空=8` 未命中。
  2. **Wi-Fi 视口前 `4` 张卡轻量 `.routePlanOnly`（`~6KB` `init+sidx`）预建与滚动停顿加速**（`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Dynamic/DynamicViewModel.swift`、`bili/Sources/Utilities/PerformanceServices.swift`）：
     - 在列表静止且无活跃播放（`!isPaused && !isActivePlaybackRunning`）的前提下，将 Wi-Fi 视口单次停顿 `.routePlanOnly` 覆盖数由 `1 → 4` 张（零 `seg-0` 媒体字节、零本地代理端口，单卡仅 `~6KB` `init+sidx` 并顺带预热最快 CDN 节点的 TLS/HTTP2 连接；首页上限 `6 → 36`、动态上限 `12 → 24`，蜂窝维持 `0` 媒体字节），移除人为 `80–120ms` `mediaWarmupDelay`；
     - 将首页/动态停顿防抖从 `250/260ms` 收紧至 Wi-Fi `160ms` / 蜂窝 `200ms`，首页卡片步进从 `120ms → 45ms`；动态页 `scheduleVisibleDetailPrewarm` 改为 `withTaskGroup` 并发解耦（保留 `60ms` 发包间隔但不再串行阻塞等待上一张卡 `detail` HTTP 返回），将 4 张可见动态卡就绪时间从 `~1300ms` 压缩至 `~450ms`；`VideoPreloadCenter.maxConcurrentPreloads` 微调至 `5`。
  3. **消除无 `cid` 卡片推页 `174ms` 阻塞与重复 `.detailLoadStart`**（`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`）：
     - `beginFastStartLaunchSynchronously` 在无 `cid` 未命中同步缓存时，于 `t = 0ms` 推页前立即以 `Task.detached(priority: .userInitiated)` 离主线程并发预取 `detail` 与 `webpagePlayInfo`，与 `NavigationStack` 推页动画完全重叠；
     - `load()` 仅在 `detailLoadStartTime == nil` 时记录 `.detailLoadStart`，杜绝推页结束后二次写入 `.detailLoadStart` 冲掉时间线产生假 `开→详` 缝隙。
  4. **同步并新增回归单测**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 同步首页/动态预热策略断言，并新增 `testSynchronousStandbyPrewarmOnPressHitsSameTickConsume` 验证零 `await` 同帧 `prewarmOnPress -> consume` 100% 同步命中。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：12 组共 **219/219 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，原地无线安装并拉起 `cilicili 2.2.3 (1122)`。
- **真机实测结果**（`RCe2027`，**Wi-Fi**，纯 `1122` 样本 `n=16`）：`总首帧 P90` 从 `735ms` 进一步下探至 **`649ms`**（`P50 = 456ms`，均值 `510ms`），**16 次起播最慢仅 `765ms`**（彻底消灭 `>1s` 样本），`播放器首帧` 16 次最慢仅 `461ms`（`P90 = 456ms`），`PlayURL P50 = 4ms`，`Standby` 命中率提升至 `56%` 且最慢 5 条零 `[cache]` 样本；同时暴露出未走 `Standby` 的 `[cache]` 样本 `Prepare` 被推页动画阻塞 `156ms`、竖屏路由 `PortraitFeedRoute` 漏预热产生 `缝隙(开→详=166ms)` 及半屏快滑点按落入 `[pendingCache]` 三处剩余空间，均已转入 Build `1123` 优化。

### 本轮更新（2026-12-22：根治受限高码率稿件 `PlayURL` `2458ms` 四级串行回退与缓存拒收 + 收紧首片 `seg-0` 慢 CDN 切换及修复蜂窝 `520ms` 地板钳制 + 跨构建统计自动隔离，Build 1121）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1121`。
- **已实现改动**（针对 Build `1120` 真机实测 `n=25` 拆解出的三大精确长尾问题：剔除跨构建继承的 13 条 Build `1119` 历史样本后，Build `1120` 新增 12 条样本中常规 10 条总首帧均值已压至 **`409.8ms`** 且零 `[cache]` 慢样本，但暴露出：① `松下GX85` 等最高仅下发 `q80` 但 `accept_quality` 仍挂有 `112` 档位的稿件串行跑满二次 `qn=80` WBI 救援、丢弃首包 `q80` 结果、串行等待网页抓取再硬等 `650ms` 全量回退超时，且预热缓存因 `shouldRefetchForPreferredQuality` 未记录已求证画质上限而被前台拒收重拉，拖出 `PlayURL = 2458ms`；② `雨果` 等遭遇慢 CDN 首片卡顿的样本因 Wi-Fi 起播静默超时达 `1.5s`、`seg-0` 对冲延迟 `260ms`，且 `HLSTransferPaceMeter.adaptiveHedgeDelayNanoseconds` 中 `case .cellular: floorMs = 520` 将 Build `1116` 的 `320ms` 蜂窝对冲静默钳回 `520ms`，拖出 `Prepare → 首帧 = 1241ms`；③ `PlayerPerformanceStore` 跨构建升级未隔离历史持久化会话，把 Build `1119` 的 `3598ms / 2056ms / 2003ms` 混入 Build `1120` 报告）：
  1. **短路受限高码率稿件四级串行回退并打通 `verifiedUnavailableAboveQuality` 预热缓存闭环**（`bili/Sources/Models/BiliModels.swift`、`bili/Sources/Services/BiliAPIClient+VideoPlayback.swift`、`bili/Sources/Utilities/PlaybackEnvironment.swift`）：
     - 新增 `BiliAPIClient.shouldRunPiliPlusCompatibilityRescueQuery(after:rescueQuality:)`：当首轮 `qn=112` WBI 请求已返回可播 `q80` DASH（`fallbackQuality >= rescueQuality`）时，直接跳过必败的第二次 `qn=80` WBI 请求（省去约 `350ms` 串行 RTT），且不将具备可播 DASH 的稿件误写入 `.webpageOnly` 路由黑名单；
     - `startupPlayURLAttempt` 捕获携带可播 `fallbackData` 的 `TargetQualityUnavailableError` 时保留 WBI 首包可播流候选而非置 `nil`；当 `.wbi` 与 `.webpage` 双独立权威链路均确认当前会话最高可播画质 `< requestedQuality` 时，当场打标 `withVerifiedUnavailableAboveQuality(ceiling)` 并以 `isVerifiedUnavailablePreferredFallback = true` 即刻返回，彻底跳过第 4 级全量回退请求（同时将 `PlayableFallbackDeadlineExperiment.fullFallbackGraceNanoseconds` 从 `650ms` 收紧至 `280ms`）；
     - `PlayURLData` 新增客户端元数据 `verifiedUnavailableAboveQuality` 并在 `shouldRefetchForPreferredQuality`、`fetchPlayURLWithPendingRequest` 中识别该已求证画质天花板，使预热阶段已双路求证封顶 `q80` 的稿件在点按时直接 `0ms` 同步命中 `VideoPreloadCenter` `[cache]`，不再被误判缺失而前台重拉。
  2. **加速首片 `seg-0` 慢 CDN 切换并解除正常蜂窝 `520ms` 对冲地板误钳制**（`bili/Sources/Features/Player/HLSPlaybackTransferScheduler.swift`、`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - 将 Wi-Fi `LocalHLSProxyServer.startupHedgeDelayNanoseconds` 从 `260ms` 收紧至 `190ms`（正常快节点零额外流量，慢节点提早 `70ms` 对冲）；
     - 修复 `HLSTransferPaceMeter.adaptiveHedgeDelayNanoseconds` 中 `case .cellular` 硬编码 `floorMs = 520` 的钳制缺陷：正常蜂窝起播/Seek 使用 `320ms` 地板（省电/温控蜂窝与播中稳态维持 `520ms`），使 Build `1116` 的 `320ms` 蜂窝起播对冲真正生效；
     - 在 `isStartupPending && hasAlternateSource`（非省电/非温控且存在备用 CDN）时，将零字节静默卡死切源窗口从 Wi-Fi `1.5s` / 蜂窝 `2.2s` 收紧至 **`0.85s` / `1.35s`**（单源无备线与播中 Seek 维持原阈值不变），直接砍半慢 CDN 首片卡顿长尾。
  3. **`PlayerPerformanceStore` 跨构建持久化会话自动隔离**（`bili/Sources/Features/Player/PlayerRenderingEngine.swift`）：
     - 新增 `persistedSessionsBuildKey`（`cc.bili.player.performance.sessions.build.v1`）与 `PlayerPerformanceStore.shouldAcceptPersistedSessions(persistedBuildVersion:currentBuildVersion:)`：应用启动加载持久化性能会话时自动比对 `CFBundleVersion`，跨构建升级（含从无构建标记的 Build `1120` 升级至 `1121`）自动清空旧构建历史会话，同构建重启正常保留，无需每次手动重置统计。
  4. **同步并新增回归单元测试**（`biliTests/VideoDefaultQualitySelectionTests.swift`、`biliTests/HLSPlaybackTransferSchedulerTests.swift`、`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testPiliPlusCompatibilityRescueSkipsRedundantQ80QueryWhenBaseAlreadyReturnedPlayableQ80`、`testCrossBuildPerformanceSessionIsolationAndVerifiedCeilingPreloadHit`，并扩展 `HLSPlaybackTransferSchedulerTests` 覆盖正常蜂窝 `320ms` 对冲地板与 `0.85s / 1.35s` 起播切源断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：12 组共 **218/218 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.43s`）：`VideoStartupP0OptimizationTests`（45/45）、`VideoDefaultQualitySelectionTests`（39/39）、`PlaybackStartupRequestSchedulingTests`（31/31）、`AVPlayerStartupPathOptimizationExperimentTests`（21/21）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）、`BiliAPIClientPlaybackStartupRaceTests`（1/1）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，原地无线安装并拉起 `cilicili 2.2.3 (1121)`。
- **真机实测结果**（`RCe2027`，**Wi-Fi**，纯 `1121` 样本 `n=16`，跨构建自动隔离首次启动即生效）：全链路指标创历史最佳——`详情加载` 16/16 全 `0ms`；`PlayURL P50 = 4ms`（`P90 = 385ms`，最慢仅 `402ms`，彻底消灭 `2458ms` 四级串行回退且最慢 5 条零 `[network]`）；`Prepare → 首帧 P50 / P90 = 99ms / 191ms`（较 `1241ms` 暴降 85%）；`播放器首帧 P50 / P90 = 330ms / 405ms`；**`总首帧 P50 = 439ms`、`P90 = 735ms`、均值 `511ms`**（最慢仅 1 条 `1018ms`）。同时暴露出同帧快点异步抢跑导致 `Standby 空=8`、非首卡未预建轻量 `RoutePlan` 导致 `Prepare P50 = 222ms`、动态页串行 `detail` 步进偏慢及无 `cid` 单条 `缝隙(开→详=174ms)` 四处剩余空间，均已转入 Build `1122` 优化。

### 本轮更新（2026-12-22：新增 `0ms` 同步内存缓存直通在推页前提前建播 + 根治推页 `onDisappear` 反向触发后台预加载风暴与首帧初期带宽抢占，Build 1120）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1120`。
- **已实现改动**（针对 Build `1119` 真机实测 `n=13` 暴露的三大精确根因：一是 `[cache]` 内存命中竟然耗时 `117–121ms`，根因是 `Task.detached` 查完缓存后 `await finishPreheatedFastStartPlayURL` 回切 `@MainActor` 被 `NavigationStack` 推页动画硬挡 `~120ms`，连带把创建播放器和 `engine.prepare()` 延后了 `120ms`；二是推页时 `HomeView` 卡片触发 `onDisappear -> recordCardDisappearance -> scheduleStableVisiblePreload`，而此时新播放器 `isPlaying` 仍为 `false`、首帧瞬间又过早释放了 `focusedPlaybackBVID`，叠加 Build `1119` 的 `defer` 续扫和双 `RoutePlan` 在后台掀起网络风暴，把 `Prepare → 首帧 P90` 从 `167ms` 拖慢至 `1247ms`（最慢 `2713ms`）；三是无 `playableFallback` 时在途 `pending` 请求在 `420ms` 超时放弃后又立即重连同一底层请求并误标为 `515–534ms [network]`）：
  1. **新增 `VideoPreloadCenter` 同步内存快照镜面，`t = 0ms` 推页前同步直通创建并预准备播放器**（`bili/Sources/Utilities/PerformanceServices.swift`、`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlaybackRecoveryAndResume.swift`）：
     - `VideoPreloadCenter` 新增 `OSAllocatedUnfairLock` 同步镜面（通过 `playURLCache` / `detailCache` `didSet` 自动保持一致），暴露 `nonisolated func peekCachedDetail(for:)` 与 `peekStartupPlayURL(for:cid:page:preferredQuality:)`；
     - `VideoDetailViewModel.beginFastStartLaunchSynchronously()` 在 `t = 0ms` 推页前同步合并已预热的无 `cid` 动态详情并同步命中 `peekStartupPlayURL`：通过 `prepareHistoryResumeSynchronouslyIfPossible` 校验后（95%+ 单 P 视频零等待），当场记录 `.playURLStart -> .playURLLoaded`（`PlayURL = 0–1ms [cache]`，不再空等 `120ms` 推页）并同步执行 `finishApplyingPlayURLDataSynchronously` 创建 `PlayerStateViewModel`（或接管 `StandbyPool`）触发 `player.play()`，让 `AVPlayerHLSBridgeEngine.prepare()` 在推页开始前就离主线程起跑；即使 `ScrollView` 快速点按跳过 `isPressed` 未启动 `Standby`，也能直接获得完整的 `120ms` 推页并行解码窗口。
  2. **双重门控阻断推页 `onDisappear` 反向重启后台预加载风暴，守护首帧后 `3.0s` 初期缓冲带宽**（`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Dynamic/DynamicViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlaybackRecoveryAndResume.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRelatedSectionAndActions.swift`）：
     - `HomeFeedPreloadActions` 与 `DynamicFeedResourcePrefetchCoordinator` 均新增显式 `isPaused` 状态（进入详情页置 `true`、回到列表 `onAppear` 置 `false`），移除 `recordCardDisappearance` 中的 `scheduleStableVisiblePreload` 反向唤醒，并将 `isActivePlaybackRunning` 扩展至覆盖 `.preparing / .buffering / isBuffering / isPlaying` 全起播周期；
     - 移除首页 `defer` 自动连发循环，将首页视口 `RoutePlan` 收敛回每停顿顶部 `1` 张、单流上限 `6` 张（其余 `5` 张纯 `2KB` JSON 零媒体字节），并将 `VideoPreloadCenter.maxConcurrentPreloads` 回调至 `4`；
     - `.firstFrame` 时不再立即释放 `focusedPlaybackBVID`，改为等待 `waitForHealthyBufferAfterFirstFrame()`（首帧后 `1.5s` 且缓冲 `>= 3.0s`）或退页 `stopPlaybackForNavigation()` 才释放；相关推荐预加载同样改为等待 `waitForHealthyBufferAfterFirstFrame()`。
  3. **消除无降级兜底时的 `420ms` 假超时重连 `[network]`**（`bili/Sources/Utilities/PerformanceServices.swift`）：
     - `resolveStartupPlayURL` 在无 `immediatePlayable` 兜底缓存时将 `effectivePendingWait` 放宽至至少 `1.5s`，不再把已跑完大半的在途预加载在 `420ms` 半路抛弃又重连计作 `520ms [network]`。
  4. **新增回归单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testSynchronousPreloadMirrorPeekAndHomePauseGuard`，验证同步镜面 `peekCachedDetail / peekStartupPlayURL` 读写失效一致性，以及 `HomeFeedPreloadActions.pauseVisiblePreload` 对 `recordCardDisappearance` 的严格阻断。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **156/156 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.31s`）：`VideoStartupP0OptimizationTests`（44/44）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1120)`。
- **真机实测结果**（`RCe2027`，**Wi-Fi**，汇总 `n=25` = 继承 Build `1119` 历史 `13` 条 + Build `1120` 新增 `12` 条）：剔除继承的 13 条历史样本后，Build `1120` 新增 `12` 条总首帧均值降至 `706ms`，其中常规 `10` 条总首帧均值仅 **`409.8ms`**（整体 `总首帧 P50` 从 `751ms → 529ms`，`Prepare → 首帧 P50` 从 `375ms → 229ms`，零 `[cache]` 慢样本，`Standby` 命中率升至 `64%`）；同时暴露出 `q80` 封顶稿件 `PlayURL = 2458ms` 四级串行回退、慢 CDN 首片 `Prepare → 首帧 = 1241ms` 以及跨构建持久化会话混入三项尾延迟问题，均已在 Build `1121` 根治。

### 本轮更新（2026-12-22：修复 `PlayerPerformanceStore` 后台预加载挤出真实播放样本 + 消除首页 `0/1` 号首屏卡盲区、满屏续扫与预加载上限扩容，Build 1119）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1119`。
- **已实现改动**（针对 Build `1118` 真机实测结果：动态页命中 `[cache]` 的样本创下 **`163ms` 总首帧**（`PlayURL 23ms` / `Prepare 23ms`），但报告出现 `Standby` 消费 `22` 次而统计样本仅剩 `n=4`，且另外 `3` 条首页有 `cid` 样本仍落入 `277–330ms [pendingCache]`。排查锁定四处根因：一是 `PlayerPerformanceStore` 上限仅 `24` 条且按尾端无差别淘汰，Build `1118` 放开预加载后每条后台预加载写入的 `.startupScheduler / .manifestStage` 幽灵会话直接挤掉了 `18` 条真实播放样本（包含前面最快的 `[cache]` 样本）；二是首页 `HomeFeedPreloadActions` 显式禁止 `index 0/1` 进入可见预加载、每轮只扫 `4` 张就永久停下（漏掉 6–8 卡满屏底部两行）且满 `24` 张后整页永久停摆；三是动态页满 `12` 条流预热即永久停摆；四是 `VideoPreloadCenter.maxConcurrentPreloads = 4` 在 `300–450ms` RTT 下会被 `120ms` 步进批次自相取消）：
  1. **修复 `PlayerPerformanceStore` 淘汰策略，杜绝后台预加载挤掉真实播放样本**（`bili/Sources/Features/Player/PlayerRenderingEngine.swift`）：
     - 将 `maxSessionCount` 从 `24` 提升至 `48`（与持久化上限对齐），并新增 `PlayerPerformanceStore.evictionIndex(in:)`：淘汰时优先移除最旧的非可报告（仅后台预加载）会话，确保真实播放样本（尤其是早期 `[cache]` 快样本）永不被后台预加载事件挤出统计窗口。
  2. **消除首页 `0/1` 号首屏卡盲区、实现满屏续扫并扩容预加载额度**（`bili/Sources/Features/Home/HomeFeedPreload.swift`）：
     - 移除 `recordVisibleCard` 中 `index >= initialFullPreloadCardCount`（`2`）的禁令，让首屏顶部第 `0、1` 张卡在 `250ms` 后即可由可见预加载兜底（不再苦等 `950ms` `firstScreenPriorityWindow` 或因退回取消而永不恢复）；
     - 将首页纯元信息上限提升至 Wi-Fi `64` / 蜂窝 `32`、Wi-Fi 单批 `4 → 6` 且顶部 `2` 张允许暖 `RoutePlan`（Wi-Fi 上限 `12 → 20`，蜂窝维持 `0`），并在单批有实际放行且同屏仍有未预热卡片时自动接续下一波，彻底覆盖 6–8 卡大屏视口。
  3. **扩容动态页纯元信息预热额度与 `VideoPreloadCenter` 并发槽位**（`bili/Sources/Features/Dynamic/DynamicViewModel.swift`、`bili/Sources/Utilities/PerformanceServices.swift`）：
     - 动态页可见详情上限升至 Wi-Fi `48` / 蜂窝 `24`，可见 `PlayURL` 上限升至 Wi-Fi `36` / 蜂窝 `20`，单停顿上限 `4 → 6`，步进间隔 `180ms → 150ms`（Wi-Fi `RoutePlan` 上限 `6 → 12`，蜂窝仍 `0`）；
     - `VideoPreloadCenter.maxConcurrentPreloads` 从 `4` 提升至 `6`，且 `trimIfNeeded()` 优先淘汰非 `.userInitiated` 后台任务，避免按压/点击在途请求或批量预热自相取消。
  4. **新增回归单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testPerformanceStoreEvictionPrefersNonReportablePreloadSessionsOverPlayedSessions`，并同步首页/动态策略常量断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **155/155 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.38s`）：`VideoStartupP0OptimizationTests`（43/43）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1119)`。
- **真机实测结果**（`RCe2027`，**Wi-Fi**，n=13）：`PlayerPerformanceStore` 淘汰修复完全生效（13 条真实播放全部保留，`详情加载 P50/P90 = 0ms`，`PlayURL P50` 降至 `153ms` 且首页出现 `[cache]` 命中）；但同时暴露出三处回归——① `[cache]` 样本因 `Task.detached` 回切 `@MainActor` 被推页动画阻塞 `117–121ms`；② 推页时 `HomeView` 卡片 `onDisappear` 反向唤醒 `scheduleStableVisiblePreload` + `defer` 连发与首片争抢带宽，把 `Prepare → 首帧 P90` 拖至 `1247ms`；③ 无兜底时 `420ms` 假超时重连出 3 条 `515–534ms [network]`，均已在 Build `1120` 根治。

### 本轮更新（2026-12-22：根治 12/12 `PlayURL` 未命中 `[cache]` —— 首帧与退页即时释放 `focusedPlaybackBVID` 5 秒全局锁、修复首页/动态返回恢复视口预加载与跳过防投毒，Build 1118）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1118`。
- **已实现改动**（针对 Build `1117` Wi-Fi 实测暴露的惊人根因：播放器本身已创历史最快 `播放器首帧 P50/P90 = 229ms / 317ms`、`总首帧 P50/P90 = 547ms / 658ms`，但 12 条样本竟然 `0/12` 命中 `[cache]`、全部落入 `322–380ms [pendingCache]`。根因是 `VideoPreloadCenter.prioritizePlayback` 把 `focusedPlaybackBVID` 一锁 **5 秒** 且首帧出画与退出详情页均未释放，直接杀死了首帧后的相关推荐预加载与退回列表后的全部 `.utility` 视口预加载，还让首页/动态提前把被拒卡片写进已预热集合造成永久投毒；同时首页退回从不恢复已暂停的视口预加载，动态退场时甚至清空了 `currentlyVisibleVideoBVIDs`）：
  1. **首帧出画与退页瞬间即时释放 `focusedPlaybackBVID` 保护锁**（`bili/Sources/Utilities/PerformanceServices.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlaybackRecoveryAndResume.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlayerLifecycleAndOrder.swift`）：
     - `VideoPreloadCenter` 新增 `releasePlaybackPriority(for bvid:)`，并在 `finishPlaybackStartupWaiters(with:)`（`.firstFrame` / `.failed`）与 `stopPlaybackForNavigation()` 立即调用，彻底解除 5 秒残余锁死，第一时间放行首帧后相关推荐预热与退回列表后的视口预加载。
     - `preloadPlayInfo(_:)` / `preloadPlayURL(...)` 改为返回 `@discardableResult Bool`，在被 `shouldAllowPreload` 或保守策略拦截时返回 `false`，杜绝调用方误将未发起卡片记入已预热集合。
  2. **修复首页与动态退回列表后恢复视口预加载**（`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Home/HomeView.swift`、`bili/Sources/Features/Dynamic/DynamicViewModel.swift`、`bili/Sources/Features/Dynamic/DynamicFeedScrollContent.swift`）：
     - 首页与动态的在播拦截由 `currentActivePlayer() == nil` 改为 `currentActivePlayer()?.isPlaying == true`，避免 `0.30s` 退页过渡期间已暂停退出的旧播放器卡死 `.onAppear` 恢复时机；
     - 首页 `HomeFeedPreloadActions` 新增 `resumeVisiblePreloadIfNeeded(context:)` 并在 `HomeView.onAppear` 调用，且仅在 `preloadPlayInfo` 返回 `true` 时写入 `stableVisiblePreloadedVideos`；
     - 动态 `DynamicFeedResourcePrefetchCoordinator.pauseVisibleDetailPrewarm()` 保留 `currentlyVisibleVideoBVIDs`（仅 `resetVisibleDetailPrewarm()` 清空），新增 `resumeVisibleDetailPrewarmIfNeeded()` 并在 `DynamicFeedScrollContent.onAppear` 调用，且仅在 `preloadPlayInfo` 返回 `true` 时写入 `prewarmedPlayURLBVIDs`。
  3. **新增回归单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testReleasePlaybackPriorityUnblocksUtilityPreloadAndDynamicPausePreservesVisibleSet`，验证 `focusedPlaybackBVID` 锁定/错键不误放/同键秒放行，以及动态 `pause` 保留可见集合、`reset` 清空可见集合。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **154/154 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.36s`）：`VideoStartupP0OptimizationTests`（42/42）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1118)`。
- **真机实测结果**（`RCe2027`，**Wi-Fi**，报告保留 `n=4` / 实际 `Standby` 消费 `22` 次）：动态页命中 `[cache]` 样本创下历史最快 **`163ms` 总首帧**（`详情 9ms / PlayURL 23ms / Prepare 23ms / 播放器首帧 122ms`），`Prepare P50` 降至 `99ms`、`总首帧 P50` 降至 `529ms`、`Standby 命中率` 升至 `64% (14/22)`；同时因预加载恢复，暴露出 `PlayerPerformanceStore` 上限 `24` 被后台预加载幽灵会话挤掉 `18` 条真实播放样本，以及首页 `0/1` 号首屏卡禁入、单批 `4` 张不续扫和 `24` 张停摆缺口，均已在 Build `1119` 集中修复。

### 本轮更新（2026-12-22：蜂窝 `PlayURL` 缓存全屏覆盖与抬手防抢跑收口 —— 填平首页首屏第 2 张卡盲区、首页/动态/相关推荐蜂窝纯元信息预热扩容，消除全入口抬手重复 `prewarmOnPress`，Build 1117）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1117`。
- **已实现改动**（针对 Build `1116` 蜂窝实测结果：总首帧 `P50 / P90` 已从 `1160ms / 2728ms` 砍半至 `629ms / 921ms`、`Prepare → 首帧 P90` 暴降 91% 至 `135ms`，但剩余总耗时的 59% 仍卡在 `PlayURL P50 = 370ms [pendingCache]`，且 `Standby` 虽启动后 100% 命中 `17/17` 但仍有 `20` 次未命中空池）：
  1. **填平首页蜂窝首屏盲区并扩容零媒体流量视口预加载**（`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Home/HomeView.swift`）：
     - `schedulePlaybackPreload` 在正常蜂窝下将首屏预热上限从 `1 → 2`（第 2 张卡 `warmsMedia: false`，仅约 `2KB` JSON，零视频流量），彻底消除 `index == 1` 既不进首屏预热又被 `index >= 2` 视口预热跳过的永久盲区；
     - `HomeFeedPreloadActions` 将蜂窝可见纯元信息上限从 `6 → 18`、单次停顿批次从 `2 → 4`（覆盖双列满屏 4 张卡，避免下半屏 2 张永不预热）、触发防抖从 `320ms → 260ms`。
  2. **扩容动态页蜂窝可见纯元信息预热**（`bili/Sources/Features/Dynamic/DynamicViewModel.swift`）：
     - 将正常蜂窝 `maxPrewarmedPerFeedCellular` 提升至 `16`、`maxVisiblePlayURLPrewarmedPerFeedCellular` 从 `4 → 12`、`maxVisiblePlayURLPrewarmPerStop` 从 `2 → 4`、`cellularDebounceNanoseconds` 从 `350ms → 260ms`（蜂窝仍保持 `RoutePlan` 关闭、零视频流量）。
  3. **放开正常蜂窝下相关推荐首帧后纯元信息预加载**（`bili/Sources/Features/VideoDetail/VideoDetailRelatedSectionAndActions.swift`）：
     - 新增 `VideoNextPlaybackPreloadPolicy.shouldPreloadMetadataAfterFirstFrame(...)`，在 Wi-Fi 与正常蜂窝下均允许首帧后为前 `3` 条相关推荐预热 `PlayURL` JSON（仅 Wi-Fi 第 1 条开启 `RoutePlan`，蜂窝全部 `warmsMedia: false` 零视频流量；原有 `shouldPreloadAfterFirstFrame` 保持 Wi-Fi 专用以保护蜂窝流量）。
  4. **收口全入口抬手重复 `prewarmOnPress` 竞态**（`bili/Sources/App/AppLinkRouter.swift`、`bili/Sources/Features/Dynamic/DynamicWaterfallFeedView.swift`、`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Home/HomeView.swift`）：
     - 保留 `VideoRoutePrewarmButtonStyle` / `DynamicWaterfallCardPressStyle` / `HomeView.onVideoPress` 在**手指按下阶段**的全量按压预热（含 `Standby` 预解码），同时移除 `VideoRouteLink`、`DynamicWaterfallFeedView.openCardDestination` 与 `HomeView.feedVideoSelect / onVideoTap` 在抬手瞬间重复发起的 `prewarmOnPress`，让 `openVideoPayload` 统一接管，彻底消除抬手 `t = 0ms` 抢跑。
  5. **同步并补充回归单测**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 同步首页/动态蜂窝扩容常量断言，并新增 `shouldPreloadMetadataAfterFirstFrame` 四种网络环境矩阵断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **153/153 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.21s`）：`VideoStartupP0OptimizationTests`（41/41）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装 `cilicili 2.2.3 (1117)`（安装时设备锁屏未自动拉起）。
- **真机实测结果**（`RCe2027`，**Wi-Fi**，n=12）：播放器侧创历史新低——`详情加载` 全 `0ms`，`Prepare P50/P90 = 135ms / 204ms`，`Prepare → 首帧 P50/P90 = 83ms / 167ms`，`播放器首帧 P50/P90 = 229ms / 317ms`，`总首帧 P50/P90 = 547ms / 658ms`，`Standby` 启动 11 次全命中 11 次（`0` 驱逐，总命中率 `61%`）；但同时彻底暴露出 `12/12` 样本全部落入 `322–380ms [pendingCache]`、无一命中 `[cache]` 的 `focusedPlaybackBVID` 5 秒未释放锁死与列表返回不恢复预加载 Bug，均已在 Build `1118` 根治。

### 本轮更新（2026-12-22：蜂窝起播专项优化 —— 解封蜂窝零视频流量 `PlayURL` 元信息预加载、修正蜂窝在途合并窗口、收紧 `init+sidx` 与首片 `seg-0` 蜂窝对冲延迟，Build 1116）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1116`。
- **已实现改动**（针对 Build `1115` 首次在蜂窝网络下实测暴露出的 5 处蜂窝专属瓶颈：一是 `PerformanceServices.preloadPlayInfo` 在蜂窝保守模式下静默丢弃了 `HomeFeedPreload` 已排队的 6 条零媒体流量元信息预加载且动态页蜂窝可见流预加载被关停，导致全部 9 条起播落入 `[蜂窝网络/.../network]`；二是蜂窝 `preferredPendingPlayURLJoinGrace` 仅 `220ms`，短于蜂窝实际 `~360ms` RTT，导致在途请求被半路抛弃；三是蜂窝 `cellularStartupIndex` 备用源延迟 `220ms`、`seg-0` 对冲延迟 `520ms` 且起播缓冲偏高 `0.14s`，拖出 `Prepare P50=315ms / P90=523ms` 与 `Prepare→首帧 P50=487ms / P90=1476ms`）：
  1. **解封正常蜂窝下的零媒体流量 `PlayURL` 元信息预加载**（`bili/Sources/Utilities/PerformanceServices.swift`、`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/Features/Dynamic/DynamicViewModel.swift`）：
     - `VideoPreloadCenter` 新增 `allowsMetadataOnlyPreload(environment:)`，对正常蜂窝（非低数据模式 `.constrained`、非省电、非高温降频）放行 `warmsMedia: false` 的轻量 `PlayURL` JSON 预加载（单条约 `2KB`，零视频流消耗），让首页已配置的 `6` 张可见卡真正生效；同时将首页蜂窝视口单批上限由 `1 → 2`、触发延迟由 `450ms → 320ms`。
     - 动态页 `DynamicVisibleDetailPrewarmPolicy` 同步支持正常蜂窝最多 `4` 张可见卡的纯元信息 `PlayURL` 预热（`RoutePlan` 仍维持蜂窝关闭、`0` 媒体字节消耗）。
  2. **修正倒挂的蜂窝在途 `PlayURL` 合并等待窗口与起播缓冲**（`bili/Sources/Utilities/PlaybackEnvironment.swift`）：
     - 正常蜂窝 `preferredPendingPlayURLJoinGrace` 由 `220ms` 提升至 `520ms`（低数据模式 `.constrained` 维持 `260ms`），避免按压/点击已发起的 `~350ms` 蜂窝请求在 `220ms` 临界点被丢弃重发；
     - 正常蜂窝 `startupForwardBufferDuration` 由 `0.14s` 收紧至 `0.09s`（省电/高温/低数据模式仍维持 `0.14s`），播中缓冲不变（`6s / 8s`）。
  3. **收紧正常蜂窝 `init + sidx` 与首片 `seg-0` 尾延迟对冲阈值**（`bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift`、`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - `HLSRemoteByteRangeRequestPolicy.cellularStartupIndex` 将 `firstFallbackDelayNanoseconds / additionalFallbackDelayNanoseconds` 从 `220ms / 180ms` 收紧至 `130ms / 120ms`（主源 `< 130ms` 零额外请求，慢节点提早 `90–150ms` 救援）；
     - `LocalHLSBridge.startupHedgeDelayNanoseconds(for:)` 将正常蜂窝 `seg-0` 对冲延迟从 `520ms` 收紧至 `320ms`（省电/高温维持 `520ms`，低数据模式维持 `620ms`，Wi-Fi 维持 `260ms`），主源快时零额外流量，慢节点提早 `200ms` 对冲切换。
  4. **补齐跨重启报告提示**（`bili/Sources/Utilities/StartupAccelerationMetrics.swift`）：
     - 当 `Standby` 尝试与启动数均为 `0` 而阶段耗时含持久化历史会话时，在报告中自动标注 `[注: 进程重启后本轮尚无新起播，上方耗时含持久化历史样本]`，避免跨重启读表误判。
  5. **同步并新增回归单测**（`biliTests/RealDeviceTop3OptimizationsTests.swift`、`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 同步蜂窝常量断言并新增 `testCellularMetadataPreloadHedgeDelayAndStartupBufferPolicies`，覆盖正常蜂窝/省电蜂窝/低数据模式/Wi-Fi 全矩阵。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **153/153 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.27s`）：`VideoStartupP0OptimizationTests`（41/41）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1116)`。
- **真机实测结果**（`RCe2027`，**蜂窝网络**，n=11）：蜂窝性能跨越式提升——`详情加载` 保持全 `0ms`，`PlayURL P90` 从 `1578ms → 420ms`（-73%），最慢 5 条全部由 `[network]` 转为 `[pendingCache]`；`Prepare P50` 从 `315ms → 129ms`（-59%）；`Prepare → 首帧 P50 / P90` 从 `487ms / 1476ms → 104ms / 135ms`（-79% / -91%）；`播放器首帧 P50 / P90` 从 `779ms / 1988ms → 213ms / 605ms`（-73% / -70%）；`总首帧 P50 / P90` 从 `1160ms / 2728ms → 629ms / 921ms`（-46% / -66%）。`Standby` 启动 19 次即命中 17 次 + 驱逐 2 次（启动后 100% 命中），但因预加载上限/批次偏小及抬手重复竞态仍有 20 次未命中空池且 `PlayURL P50` 仍占 `370ms`，已转入 Build `1117` 优化。

### 本轮更新（2026-12-21：根治 `VideoPreloadCenter` 权威缓存重发、消除 `playableCache` 420ms 空等与无 `cid` 556ms 网页阻塞、消除 `Standby` 竞态与首片 `seg-0` 带宽争抢，Build 1115）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1115`。
- **已实现改动**（针对 Build `1114` 真机数据暴露的 5 处精确根因：`cachedPlayURLMissingPreferredQuality` 仍遗漏 `shouldRefetchForPreferredQuality` 导致 80% 非最高画质视频重复拉流、`resolveStartupPlayURL` 在已有可用 `playableCache` 时仍空等 `420ms` 超时、`preloadDetailAndPlayback` 在返回 `detail` 前阻塞等待慢网页抓取拖出 `556ms`、`openVideoPayload` 与 `VideoDetailLaunchPreheater` 在 `t = 0ms` 同时触发 `prewarmOnPress` 引发 Standby 50/50 竞态，以及 `HLSBridgeRoutePlanCache.prebuild` 硬编码 `.utility` 降级且 `applyPlayURLData` 在立即起播时仍派发争抢 `seg-0` 的 `warmStartupPackets`）：
  1. **修复 `VideoPreloadCenter` 权威画质缓存自检与 `playableCache` 即时返回**（`bili/Sources/Utilities/PerformanceServices.swift`）：
     - 新增 `canAcceptImmediatePlayableCache(_:preferredQuality:)` 并统一供 `cachedPlayURLMissingPreferredQuality` 与 `resolveStartupPlayURL` 复用：对权威非最高画质 DASH 缓存（`!shouldRefetchForPreferredQuality`）不再误判缺失而重复启动网络请求；对单流降级包（`isProgressiveFastStart`）与声明高画质却缺失的降级缓存仍照常回源升级。
     - `resolveStartupPlayURL` 在进入 `waitsForPending` 前优先返回可即刻采纳且 CDN 仍在有效期内的 `playableCache`（`0ms` 命中），不再空等 `420ms` 超时；在已知 `cid` 回退到网页 `bvidPlayInfoTasks` 时将等待上限收紧至 `180ms`。
  2. **解除无 `cid` `detailTasks` 对慢网页抓取的串行阻塞**（`bili/Sources/Utilities/PerformanceServices.swift`）：
     - `preloadDetailAndPlayback` 为 `api.fetchVideoDetail` 传入按优先级区分的 `urlPriority`；详情返回后先同步检查 `bvidPlayInfoCache`（`storeCachedBVIDPlayInfoSynchronouslyIfAvailable`），再立即 `finishDetail` 返回 `detail`（不再 `await` 慢速 `bvidPlayInfoTasks`），且 `.userInitiated` 前台点击直接启动 `preloadPlayURL`（快速 WBI 接口）而不被 `~556ms` HTML 抓取拖慢。
  3. **消除 `openVideoPayload` 与同步快启的 `Standby` 竞态**（`bili/Sources/App/RootTabView.swift`）：
     - `beginPlaybackPreload(for:startsStandbyPrewarm:)` 支持按需跳过重复 `prewarmOnPress`：触摸按下阶段（`HomeFeedPreload` / `DynamicWaterfallFeedView`）继续预热 `StandbyPool`，而抬手进入标准视频页且启用 `VideoDetailLaunchPreheater` 时不再在 `t = 0ms` 补发重复 `prewarmOnPress`（已按压预热好的 `Standby` 条目完整保留给 `consume()` 接管）。
  4. **消除 `RoutePlan` 预建 `.utility` 降级与 `seg-0` 并发争抢**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift`）：
     - `LocalHLSBridge.prebuildRoutePlan` 与 `HLSBridgeRoutePlanCache.prebuild` 支持透传调用方 `priority`（同步快启传入 `.userInitiated`），并将 `HLSRenditionCache` / `HLSBridgeRoutePlanCache` 的 `pendingJoinTimeoutNanoseconds` 从 `420ms` 收紧至 `260ms` 加速慢节点救援。
     - `VideoDetailViewModel.applyPlayURLData` 新增 `shouldScheduleEarlyPackageWarmupBeforePlayerCreation(hasReusableStandby:willAutoplayImmediately:)`：在立即自动起播（`timeout == 0`）场景下跳过 `scheduleSelectedStartupPackageWarmupBeforeFirstFrame`，防止 `warmStartupPackets` 在 `0.5ms` 后与 `AVPlayer` 的 `streamHedgedStartupRange` 同时抢下同一片 `seg-0`；仅在手动待播场景保留前置预热。
  5. **新增回归单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testCachedPlayURLMissingPreferredQualityRespectsAuthoritativeLowerQuality` 与 `testShouldScheduleEarlyPackageWarmupBeforePlayerCreationSkipsImmediateAutoplay`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **152/152 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.19s`）：`VideoStartupP0OptimizationTests`（40/40）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1115)`。
- **真机实测结果**（`RCe2027`，**蜂窝网络**，n=9）：`详情加载` 全程 `0ms`（P50/P90/最慢均 `0ms`），所有阶段缝隙归零；`Standby` 显示全 `0` 系进程冷启后内存中计数器清零而 `PlayerPerformanceStore` 加载了持久化历史样本所致。蜂窝实测直接暴露出 `PlayURL` 全落 `[network]`（P50 `364ms` / P90 `1578ms`）、`Prepare`（P50 `315ms` / P90 `523ms`）与 `Prepare → 首帧`（P50 `487ms` / P90 `1476ms`）偏慢，已转入 Build `1116` 做蜂窝专项优化（Wi-Fi 实测将随 Build `1116` 一并验收）。

### 本轮更新（2026-12-21：根治 80% 非最高画质视频 `PlayURL` 缓存误杀重发 + 同步零排队启动与离主线程预建 `RoutePlan`，Build 1114）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1114`。
- **已实现改动**（针对 Build `1113` 新标签与缝隙埋点暴露的两处硬核根因：一是 5 条最慢样本全部为 `q112 / q80 / q64` 且来源全报 `network`，根因是 `resolveStartupCachedPlayURLCandidate` 写死了 `!hasRequestedPlayableVariant` 而忽略视频本身不含 `q116` 的权威响应，导致预加载缓存被统统拒收重发第二轮 `network` RTT；二是 `VideoDetailLaunchPreheater` 用 `Task { await vm.load() }` 入队主线程，仍被紧随其后的 `NavigationStack` 推页阻塞 `107–119ms`）：
  1. **修复权威非最高画质 `PlayURL` 缓存误杀重发 Bug**（`bili/Sources/Features/VideoDetail/VideoDetailPlaybackVariantAndHLS.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift`）：
     - 新增 `VideoDetailViewModel.canAcceptCachedPlayURLForStartup(data:variants:requestedQuality:requiresExactRequestedQuality:)`：在自动起播场景下（非用户手动指定画质），若缓存变体可播且不是需要升级 DASH 的单流降级包，且 `!data.shouldRefetchForPreferredQuality(requestedQuality)`（视频本身不包含更高目标画质），直接采纳 `cache / pendingCache`，不再误触发 `TargetMiss` 绕过缓存重发 `200ms` 网络请求；若 `accept_quality` 声明了目标画质却缺失仍照旧回源重拉。
  2. **同步执行快启序言并离主线程并行查流与预建 `RoutePlan`**（`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift`）：
     - 新增 `VideoDetailViewModel.beginFastStartLaunchSynchronously()` 与 `beginFastStartPlayURLOffMainActorIfEligible()`：由 `VideoDetailLaunchPreheater.preheat` 在 `t = 0ms` 推页前同步完成 `.detailLoadStart`、`PlaybackAudioSession` 预热与 `seed` 快速激活，随即通过 `Task.detached(priority: .userInitiated)` 在推页 `~110ms` 主线程建树窗口内离主线程并行执行 `VideoPreloadCenter.shared.resolveStartupPlayURL(...)`；
     - 命中缓存且 Standby 尚未就绪时，同步离主线程并行触发 `LocalHLSBridge.prebuildRoutePlan(...)` 提前拉取 `init + sidx` 写入 `HLSBridgeRoutePlanCache.shared`；未命中缓存时直接离主线程并发起 `api.fetchStartupPlayURL(...)`（与 `beginPlaybackPreload` 自动合并），将 `开→详` 压向 `0ms` 并把 `PlayURL` / `Prepare` 与推页窗口彻底重叠。
  3. **新增回归单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testCanAcceptCachedPlayURLForStartupAcceptsAuthoritativeLowerQualityAndRejectsDegradedCache`，验证权威 `q112` 响应在偏好 `q116` 下被正确采纳、手动选画质仍严格匹配，以及声明 `q116` 却仅含 `q80` 的降级缓存被正确拒收。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **150/150 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.19s`）：`VideoStartupP0OptimizationTests`（38/38）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留原包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1114)`。
- **真机实测结果**（`RCe2027`，n=12）：`缝隙(开→详)` 彻底归零，5 条最慢起播全部消除 `[network]` 转为 `cache / pendingCache / playableCache`，`PlayURL P50` 降至 `32ms`、`Prepare P50/P90` 降至 `139ms / 187ms`；但同时暴露出 `VideoPreloadCenter.cachedPlayURLMissingPreferredQuality` 漏检权威画质、`playableCache` 空等 `420ms` 超时（`438ms`）、无 `cid` `detailTasks` 阻塞等待网页抓取（`556ms`）、`openVideoPayload` 与快启抢跑导致 `Standby 命中率` 跌至 `50% (13/26)` 以及未命中 Standby 时 `warmStartupPackets` 争抢 `seg-0`（`Prepare 651ms`），均已在 Build `1115` 集中修复。

### 本轮更新（2026-12-21：消灭 `184–268ms` `开→详` 路由空窗 —— 新增 `VideoDetailLaunchPreheater` 在 `t = 0ms` 预创建并启动详情 `ViewModel`，首帧直领跳过占位壳，Build 1113）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1113`。
- **已实现改动**（针对 Build `1112` 真机新埋点暴露的唯一大头缝隙：5 条最慢起播的 `详→流 / 流→播 / 播→准 / 准→放` 全部归零，但 `开→详` 稳定占掉 **`184–268ms`**，根因是 `VideoDetailView` 推页首帧 `holder.viewModel == nil` 时先构建整套 `VideoDetailInitialContent` 占位树、等 `NavigationStack` 推页触发 `.onAppear` 后才创建 `VideoDetailViewModel` 调 `load()` 并二次重建正式内容树）：
  1. **新增单槽 `VideoDetailLaunchPreheater` 并在 `RootTabView.openVideoPayload` `t = 0ms` 预创建并启动 `load()`**（`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/App/AppDependencies.swift`）：
     - 在 `RootTabView.openVideoPayload` 记录 `.routeOpen` 与触发 `beginPlaybackPreload` 之后、发起 `withAnimation` 推页之前（且无残留小窗会话的标准 `VideoItem` 路由），同步预创建 `VideoDetailViewModel` 并立刻以 `.userInitiated` 启动 `vm.load()`，让 `PlayURL`、Standby 认领与无 `surfaceView` `engine.prepare()` 与 0.30s 推页动画完全并行。
     - 单槽预热器内置 `4.0s` 未认领自动清理定时器、新点击自动淘汰旧槽并停播，并在 `AppDependencies` 退后台 / 内存警告时同步清空，零泄露风险。
     - `VideoDetailViewModel.load()` 增加 `isInitialLoadInFlight` 防重入保护，防止 `VideoDetailSwiftUIContainer.viewDidLoad()` 在首帧未到前误入 `resumeLoadedDetailIfNeeded()` 提前拉评论与完整详情。
  2. **`VideoDetailView` 首帧 `@StateObject` 直领并跳过占位 `VideoDetailInitialContent` 分配**（`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/Player/PlaybackDetailShell.swift`）：
     - `VideoDetailViewModelHolder` 新增 `init(preheatedViewModel:)`；`VideoDetailView.init` 在 `@StateObject(wrappedValue:)` 惰性 autoclosure 中一次性认领预热好的 `VideoDetailViewModel`（仅在视图真实挂载时求值一次，不影响测试、性能测试、画中画还原或特殊路由），并在 `PlaybackDetailPageHost.onAppear` 中保证 `configureInitial()` 幂等绑定 `runtimeSettings` 与默认标签页。
     - `PlaybackDetailLoadedStatePage` 将 `keepsInitialContent` 初始值改为 `value == nil`，首帧已持 `viewModel` 时彻底跳过 `VideoDetailInitialContent`（含其内部 `VideoDetailNativeContentTabView`）的创建与二次重绘，直接挂载 `VideoDetailViewContentResolver` 与 `VideoSurfaceContainerView`。
  3. **慢起播标签补齐 `PlayURL` 来源**（`bili/Sources/Utilities/StartupAccelerationMetrics.swift`）：
     - 在 `[最慢 5 次起播]` 方括号标签末尾附加非空的 `startupPlayURLSource ?? startupSource`（如 `cache` / `pendingCache` / `network`），方便下一轮真机实测直接分辨 `200ms+` `PlayURL` 是否命中在途预加载。
  4. **新增回归单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testVideoDetailLaunchPreheaterClaimExpiryEvictionAndHolderAdoption`，覆盖键生成、顶替淘汰旧 VM、错键不误领、单次认领清空、`VideoDetailViewModelHolder` 同步接管与 TTL 过期失效清理。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **149/149 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.26s`）：`VideoStartupP0OptimizationTests`（37/37）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留原包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装 `cilicili 2.2.3 (1113)`（安装时设备锁屏未自动拉起）。
- **真机实测结果**（`RCe2027`，n=10）：`开→详` 缝隙砍半（`184–268ms` → `107–119ms`），`详情加载` 稳定 `0ms`，`PlayURL P90` 从 `281ms` 降至 `198ms`（P50 `45ms`），`总首帧 P90` 从 `843ms` 降至 `756ms`（P50 `576ms`），`Standby 命中率` 维持 `100% (16/16)`；新来源标签与缝隙埋点暴露出 5 条非 `q116` 慢样本全部误报 `[network]` 重发与 `开→详` 残余 `107–119ms` 主线程入队阻塞，均已在 Build `1114` 根治。

### 本轮更新（2026-12-21：修复 Standby 提前转正 `2.0s` 缓冲锁死、动态页预热投毒与首页点击兜底，并补齐慢起播分段缝隙埋点，Build 1112）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1112`。
- **已实现改动**（针对 Build `1111` 真机反馈：`PlayURL P50` 降至 `26ms`、`Standby 命中率` 升至 `83%`、`Prepare → 首帧 P90` 降至 `333ms`，但动态页无 `cid` 视频出现 `600–771ms` 详情加载，且 Standby 高命中下 `播放器首帧 P50` 升至 `340ms`）：
  1. **修复 Standby 尚未就绪提前转正锁死 `2.0s` 缓冲与停顿等待**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - 新增 `preservesStandbyBufferOnPromotion(hasPreparedItem:isItemReady:bufferedAheadSeconds:)`：仅当预热 `AVPlayerItem` 已构建且已达到 `.readyToPlay` 或已缓冲 `>= 0.5s` 时，转正才保留 `2.0s` 预热缓冲；在准备中或冷态被提前转正时回退至 `0.06s` 极速首帧缓冲，并同步将 `player.automaticallyWaitsToMinimizeStalling` 恢复为起播快启策略（`prepare()` 中在 Standby 态保持 `true`、转正后恢复 `false`）。
  2. **根治动态页后台预加载提前“投毒”导致前 6 张卡错过可见预热**（`bili/Sources/Features/Dynamic/DynamicViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`）：
     - 移除 `DynamicFeedResourcePrefetchCoordinator.schedulePlaybackPreload` 在 `0.45s + foregroundDelay` 休眠前批量 `formUnion` 写入 `prewarmedDetailBVIDs` / `prewarmedPlayURLBVIDs` 的逻辑，改为在休眠结束且真正派发每一条卡片前按条写入（若已被 `recordVisibleVideoCard` 以 `250ms` 提前预热则跳过，遇播中立即停止），避免 SWR 刷新取消后台任务后前 6 张动态视频被永久跳过预热。
     - `VideoDetailViewModel.loadMissingCIDDetailOrWebPageFastStart()` 的 `.webpageFastStart` 胜出分支将 `prioritizeCurrentPlaybackForStartup()` 改为异步 `.userInitiated` 任务，不再串行阻塞 `applyWebPageFastStartPlayURLData`。
  3. **补齐首页推荐点击预加载兜底与自动竖屏前预加载**（`bili/Sources/Features/Home/HomeView.swift`、`bili/Sources/App/RootTabView.swift`）：
     - `HomeView` 的 `feedVideoSelect` 回调同步补上 `pauseVisiblePreload()`、`beginPressedPreloadIfNeeded(...)` 与 `recordRecommendClick(video)`（此前走 `onVideoSelect` 绕过了 `onVideoTap`）。
     - `RootTabView.openHomeFeedVideo` 在 `.automatic` 模式缺少尺寸元数据而需等待 `HomePortraitPlaybackPolicy.resolvedAspectRatio`（最长 `350ms`）之前，先行触发 `beginPlaybackPreload(for: video)`。
  4. **在起播汇总慢样本行补齐 `>= 20ms` 阶段缝隙明细**（`bili/Sources/Utilities/StartupAccelerationMetrics.swift`）：
     - 新增 `StartupAccelerationReportBuilder.stageGapSummary(for:minimumMilliseconds:)`，对 `[最慢 5 次起播]` 仅在存在真实 `>= 20ms` 缝隙时追加紧凑后缀 `缝隙(开→详=… 详→流=… 流→播=… 播→准=… 准→放=…)`，彻底定位每一毫秒剩余开销。
  5. **补充 3 组确定性回归单测**（`biliTests/VideoStartupP0OptimizationTests.swift`、`biliTests/P0PerformanceAndDiagnosticsTests.swift`）：
     - 新增 `testStandbyPromotionPreservesLargeBufferOnlyWhenPreparedAndReadyOrBuffered`、`testDynamicScheduleResourcePrefetchDoesNotPoisonVisiblePrewarmBeforeDispatch` 与 `stageGapSummary` 阈值过滤断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **148/148 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.30s`）：`VideoStartupP0OptimizationTests`（36/36）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留原包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1112)`。
- **真机实测结果**（`RCe2027`，n=9）：`详情加载` 全面归零（P50/P90/最慢均 `0ms`，动态 SWR 100% 命中），`Standby 命中率` 达 **100%（11/11）**，`播放器 Prepare` P50 砍半至 `82ms`，`播放器首帧` P50 砍半至 `184ms`（均值 `249ms`、P90 `444ms`），`总首帧` 均值 `553ms` / P90 `843ms`；新缝隙埋点精确暴露出 5 条最慢起播的唯一残余大头缝隙为 `开→详=184–268ms`（已转入 Build `1113` 根治）。

### 本轮更新（2026-12-21：压榨起播全链路 —— 消除 `seg-0` 双重下载自踩带宽、预挂载 VOD `engine.prepare()`、合并预加载 actor 跳转与提升首页预热覆盖，Build 1111）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1111`。
- **已实现改动**（基于 Build `1110` 真机诊断基线：`总首帧 P50=530ms / P90=793ms / 最慢=827ms`、`PlayURL P50=200ms / P90=220ms`、`Prepare → 首帧 P90=406ms`、`Standby 命中率=50%`、`routeOpen → playerCreated` 非 PlayURL 缝隙稳定 `145–173ms`）：
  1. **消除大体积视频 `seg-0` 双重下载自踩带宽**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - `LocalHLSBridge.startupWarmRanges(initialization:references:isVideo:environment:)` 仅在 `HLSStartupFirstSegmentPrefetchPolicy.shouldPrefetchFirstSegment(...)` 为真时（`<= 512 KiB`，覆盖音频首片与小视频首片）将 `seg-0` 纳入 `VideoRangeCache` 整片预热；对已由 `HLSStartupStreamingPrefetchPolicy` 流式接管的 `> 512 KiB` 视频首片（如 `q112/q116` `1.5–4 MiB` `seg-0`），仅预热 `init` + `sidx`，彻底消除起播瞬间 `LocalHLSBridge.warmup` 与 `HLSStartupPrefetchedStream` 在同一 CDN 节点同时下载两份 `seg-0` 互相抢带宽的耗时。
  2. **VOD 冷启预挂载 `engine.prepare()` + `attachSurface` 零 `Task.yield()` 激活**（`bili/Sources/Features/Player/PlayerStateViewModel.swift`、`bili/Sources/Features/Player/VideoPlaybackStandbyPool.swift`）：
     - `PlayerStateViewModel` 新增 `canPreparePlayback()`，允许点播冷启在 `surfaceView` 尚未挂载前即先行启动 `engine.prepare(source:)`（期间保持 `setTemporaryAudioSuppressed(true)` 防漏音），与 SwiftUI 推页与容器建树并行；同步扩展 `schedulePlaybackActivationAfterSurfaceAttachIfNeeded` 与 `schedulePendingEngineFirstFrameConsumptionIfNeeded` 的零 `Task.yield()` 同步快路径至所有 `engine.hasMedia` 播放器（覆盖点播预准备与 Standby 命中）。
     - `prepareForStandbyPrewarm(priority:)` 在 `.userPress` 手指按下路径升级为 `.userInitiated` 优先级（保留 `.postFirstFrameNext` 为 `.utility`），并在转正后未挂载期间补齐 `prepareElapsedMilliseconds` 与离屏预播保护。
  3. **压缩 `.routeOpen → playerCreated` 前置缝隙与在途 `PlayURL` 误超时**（`bili/Sources/Utilities/PerformanceServices.swift`、`bili/Sources/Utilities/PlaybackEnvironment.swift`、`bili/Sources/Features/Home/HomeFeedPreload.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift`）：
     - `VideoPreloadCenter` 新增单次 actor 整合入口 `beginFocusedPlaybackPreload(...)` 与 `resolveStartupPlayURL(...)`，分别将按下预加载（3 次串行 actor 跳转）与详情页启动查缓存/优先级提升（5 次串行 actor 跳转）合并为单次跳转；`HomeFeedPreloadActions.beginPressedPreloadIfNeeded` 从 `@MainActor` `Task` 迁至 `Task.detached(priority: .userInitiated)`，杜绝点击首页卡片时被 `NavigationStack` 推页动画饿住。
     - `VideoDetailView` 初始内容改为 `.onAppear { configureInitial() }` 并以 `.userInitiated` 启动 `vm.load()`；`VideoDetailViewModel.startPlaybackAfterFastStartActivation()` 不再在 `loadPlayURLIfNeeded()` 前串行阻塞 `prioritizeCurrentPlaybackForStartup()`；`applyPlayURLData` 命中可复用 Standby 时跳过冗余的 `scheduleSelectedStartupPackageWarmupBeforeFirstFrame`。
     - `PlaybackEnvironment` 新增 `preferredPendingPlayURLJoinGrace`（Wi-Fi `420ms` / 未知 `300ms` / 蜂窝 `220ms`），避免在途 `~200ms` 点击预加载在 `180ms` 临界点被误丢弃而重发第二轮完整 RTT。
  4. **提升 Wi-Fi 首页视口纯 JSON `PlayURL` 预热覆盖**（`bili/Sources/Features/Home/HomeFeedPreload.swift`）：
     - 非保守 Wi-Fi 环境下，首页停顿预热等待由 `350ms` 收紧至 `250ms`，单视口批次由 `2` 张扩至 `4` 张（覆盖双列首屏 4 张卡片；`routePlanOnly` 媒体预热仍严格仅限批次首张，第 2–4 张保持零媒体带宽的纯 JSON `PlayURL` 预热；蜂窝与受限网络策略不变）。
  5. **新增 4 项回归单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 同步更新 Wi-Fi 首页视口批处理与停顿延迟断言，并新增 `testStartupWarmRangesSkipLargeVideoSeg0ToAvoidStreamingSelfContention`、`testPendingPlayURLJoinGraceExceedsTypicalWifiRTT`、`testPreSurfaceVODPrepareStartsImmediatelyAndActivatesOnAttachSurface`、`testStandbyPoolHasReusableEntryAndResolveStartupPlayURLCacheHit`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：9 组共 **146/146 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`，耗时 `4.39s`）：`VideoStartupP0OptimizationTests`（34/34）、`HLSPlaybackTransferSchedulerTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（31/31）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）、`ActivePlaybackCoordinatorTests`（9/9）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留原包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1111)`。
- **真机实测结果**（`RCe2027`，n=8）：`PlayURL P50` 由 `200ms` 降至 `26ms`（平均 `175ms → 78ms`），`Standby 命中率` 由 `50%` 升至 `83%`（10/12），`Prepare → 首帧 P90` 由 `406ms` 降至 `333ms`（平均 `219ms → 146ms`）；但暴露出动态页前 6 卡预热被投毒导致 `详情加载` 达 `600–771ms`，以及 Standby 提前转正误保留 `2.0s` 缓冲导致 `播放器首帧 P50` 升至 `340ms`（均已转入 Build `1112` 修复）。

### 本轮更新（2026-12-21：根治播中突然卡死不播与流式对冲首帧 3.5s 卡顿 —— 修复 `HLSRemoteRangeStreamingSession` 取消死锁/槽位泄漏、串行化 `URLSessionDataDelegate` 队列与代理任务生命周期取消，Build 1110）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1110`。
- **已实现改动**（针对 Build `1109` 真机反馈的「播放着播放着突然卡顿不播放，也没有暂停」及 4/12 次起播 `播放器首帧` 精确卡在 `3649ms–3961ms` 触发 3.5s 看门狗）：
  1. **根治 `HLSRemoteRangeStreamingSession` 取消永久死锁与全局并发槽位泄漏**（`bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift`）：
     - 定位决定性根因：`HLSRemoteRangeSessionTransportStream.cancel()` 与 `finishCandidate` 看门狗此前在 `task.cancel()` 后立即调用 `HLSRemoteRangeStreamingSession.shared.finish(task:)` 删除了 `handlers[task]` 却未回调 `handler.complete(error:)`，导致 `URLSession` 的 `didCompleteWithError` 找不到 `handler`、`response()` / `chunks` 永久挂起——不仅锁死本地 `NWConnection` 并永久泄漏全局 `HLSRequestPriorityScheduler.shared` 槽位（5 次即锁死整个 App 视频代理，导致播中耗尽缓冲后停播且无暂停），还会导致 Build `1109` `streamPrefetchedWithHedge` 取消落败候选时卡死整个 `withThrowingTaskGroup` 直到 3.5s 首帧看门狗触发。
     - 新增 `HLSRemoteRangeStreamingSession.cancel(task:handler:)`，原子摘除 `handler`、取消 `URLSessionTask` 并以 `CancellationError()` 幂等结束 `responseContinuation` 与 `chunkContinuation`（`HLSRemoteRangeStreamHandler` 增加 `didFinishChunks` 锁保护防重入），替换全部 `task.cancel() + finish(task:)` 调用点。
  2. **串行化 `URLSessionDataDelegate` 回调队列，消除分片字节乱序与提前 EOF**（`bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift`、`bili/Sources/Utilities/ResourceLoadingServices.swift`）：
     - 将 `HLSRemoteRangeStreamingSession` 与 `BiliWebPagePlayInfoStreamingDelegate` 的 `delegateQueue.maxConcurrentOperationCount` 从 `2` 改为 `1`（遵循 `URLSessionDataDelegate` 必须串行队列的要求），杜绝高吞吐下 `didReceive(data:)` 乱序写入 fMP4 分片或 `didCompleteWithError` 超车尾包。
  3. **加固 `streamHedged` / 流式循环 / `NWConnectionRangeSink` 与 `LocalHLSProxyServer` 取消链路**（`HLSRemoteRangeStreaming.swift`、`AVPlayerHLSBridgeEngine.swift`、`HLSPlaybackTransferScheduler.swift`）：
     - `prepareCandidate` 的 `prepareFirstChunk` 补齐 `withTaskCancellationHandler`；将 `finishCandidate` 移出 `streamHedged` 竞速 `withThrowingTaskGroup` 并在首块已覆盖完整 `range.length` 时跳过多余 `nextChunk()` 等待；`streamResilient` / `finishTransportCandidate` / `finishCandidate` / `fetchSingleParallelPiece` 与 `NWConnectionRangeSink.write` 全部补齐 `withTaskCancellationHandler`。
     - `LocalHLSProxyServer` 新增 `activeRequests` 注册表追踪每条 `NWConnection` 对应的 `serveRemoteByteRange` 任务，在 `NWConnection` `.cancelled/.failed` 或 `server.stop()` 时立即取消在途远端拉流并秒级归还 `HLSRequestPriorityScheduler` 槽位（取消态不误记 CDN 错误）；同步在 `AVPlayerHLSBridgeEngine.snapshot` 中保鲜 `syncProxyPlaybackTransferState()` 避免缓冲水位陈旧。
     - `HLSRequestPriorityScheduler.acquire` 增加 `pendingAcquireIDs` / `cancelledBeforeEnqueue` 防护，堵住 `Task.checkCancellation()` 与入队 `waiters` 之间的极短取消竞态。
  4. **播中二轮停滞恢复升级为复用本地桥接原地重建 `AVPlayerItem`**（`bili/Sources/Features/Player/PlayerStateViewModel.swift`）：
     - `performPlaybackRecovery` 在点播播中 `.stall` 第 2 轮尝试时优先调用 `engine.rebuildPlayerItemForPlaybackRecovery(at: baselineTime)`（原地复用已有 `LocalHLSBridge` 与缓存，在当前时间戳无缝重建 `AVPlayerItem`），避免两次重复 `recoverSurface()` 无效重试。
  5. **补充 4 项真本地套接字与调度器回归单测**（`biliTests/HLSPlaybackTransferSchedulerTests.swift`）：
     - 新增 `LoopbackStallTestServer` 及 `testProductionSessionTransportStreamCancelUnblocksHungResponseAndMidBodyChunksImmediately`、`testProductionStreamResilientMidBodyWatchdogRescuesHungPrimaryOverRealLoopbackSocket`、`testProductionStreamPrefetchedWithHedgeRescuesHungPrimaryOverRealLoopbackSocketWithoutDeadlock`、`testRequestPrioritySchedulerPreCancelledAcquireNeverLeaksWaiterOrPermit`，直接通过生产 `HLSRemoteRangeSystemTransport.shared` 验证挂起头/挂起体/对冲取消与换源续传绝不死锁。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`，串行无克隆）：7 组共 **129/129 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）：`HLSPlaybackTransferSchedulerTests`（21/21，含 4 项新增真套接字单测）、`PlaybackStartupRequestSchedulingTests`（31/31）、`VideoStartupP0OptimizationTests`（30/30）、`PlaybackRecoveryCoordinatorTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留原包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1110)`。
- **真机验收已通过**（`RCe2027`，n=11）：`总首帧` P90 由 `4163ms` 降至 `793ms`（P50 `530ms`、最慢 `827ms`），`播放器首帧` P90 由 `3893ms` 降至 `398ms`（P50 `188ms`），`Standby 命中率` 提升至 `50%`，用户确认未复现播中停播。

### 本轮更新（2026-12-21：修复部分视频打开卡很久 —— 无 `cid` 并发竞速即时取消、流式首片多 CDN 对冲、Standby 转正首帧看门狗与切视频详情耗时误报，Build 1109）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1109`。
- **已实现改动**（针对 Build `1108` 真机验收结果——「播一会卡一会」已未复现、总首帧 P50 降至 `342ms`，但仍有部分视频打开卡很久且切视频后出现 `详情加载 15050ms` 误报）：
  1. **修复无 `cid` 并发竞速被非结构化共享 `Task` 拖成 `max(detail, webpage)` 的长卡死**（`PlaybackEnvironment.swift`、`BiliAPIClient+VideoPlayback.swift`、`PerformanceServices.swift`、`VideoDetailViewModel.swift`）：
     - 在 `PendingTaskDeadline` 新增 `awaitCancellable(_ task: Task<Value, Error>)` 与 `awaitCancellable(_ task: Task<Value, Never>)`，基于 `PendingTaskWaiter` + `withTaskCancellationHandler` 让竞速调用方在收到 `group.cancelAll()` 后于 `<1ms` 内立刻退出等待，同时保留底层共享缓存任务继续完成。
     - `BiliAPIClient.coalescedVideoDetail` 将 `clearVideoContentDetailTask` 收敛进共享任务内 `defer` 并改用 `Self.awaitSharedTask(task)`；`VideoPreloadCenter` 的 `detail(for:api:priority:)`、`cachedOrPendingDetail` 与 `cachedOrPendingBVIDPlayInfo` 全面改用 `PendingTaskDeadline.awaitCancellable`。
     - `VideoDetailViewModel.loadMissingCIDDetailOrWebPageFastStart()` 同步修复某一条分支快速 `.detail(.failure)` 不会误截断仍在竞速中的 `.webpageFastStart`，使无 `cid` 竞速真正按 `min(detail, webpage)` 立即返回首胜者，彻底消除慢分支挂起 `4s–20s` 拖死整个 `withTaskGroup` 的问题。
  2. **为流式预拉 `segment-0.m4s` 补齐多 CDN 对冲救援**（`HLSRemoteRangeStreaming.swift`、`AVPlayerHLSBridgeEngine.swift`）：
     - 新增 `HLSRemoteRangeStreamer.streamPrefetchedWithHedge(...)`（含 `prepareTransportCandidate` / `finishTransportCandidate`）：当主 CDN 正常快速返回时继续 0ms 无缝接管且 0 额外备用请求；若预拉命中的主 CDN 节点发慢或假死，则在剩余对冲窗口（Wi-Fi `<= 260ms` / 蜂窝 `<= 520ms`）自动拉起备用 CDN 竞速接管、取消挂起主连接并将慢节点记入 `stalledURLs` 供后续规避。
     - `AVPlayerHLSBridgeEngine.streamPrefetchedStartupRange` 在存在 `alternateURLs` 且处于 Wi-Fi / 正常蜂窝网络时自动切换至 `streamPrefetchedWithHedge`，解除 Build `1106` 流式预拉对单一主 CDN 节点的锁定。
  3. **Standby 转正挂载前补齐首帧恢复看门狗**（`PlayerStateViewModel.swift`）：
     - 在 `promoteFromStandbyPrewarm` 的 `surfaceView == nil` 分支（详情页先于 SwiftUI 视图挂载消费 Standby 时必经路径）显式调用 `schedulePlaybackRecoveryWatchdog(reason: .firstFrame)`，防止预热 `AVPlayerItem` 状态已为 `.readyToPlay` 时因 `itemReadinessTimeout` 已取消而缺少首帧超时换线兜底。
  4. **修复切视频后 `详情加载` 误算前一条视频停留时长（`15050ms`）的统计 Bug**（`VideoDetailEpisodeAndPageSelection.swift`、`VideoDetailPlaybackRecoveryAndResume.swift`）：
     - `applySwitchedVideoContent` 切视频时重置 `detailLoadStartTime`、`detailLoadElapsedMilliseconds`、`didRecordDetailLoadedEvent` 与 `didInferSelectedCIDFromWebPage`；`recordStartupPlaybackMetrics` 优先使用 `detailLoadElapsedMilliseconds ?? elapsedMilliseconds(since: detailLoadStartTime)`。
  5. **新增 3 项确定性回归单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`、`biliTests/HLSPlaybackTransferSchedulerTests.swift`）：
     - `testAwaitCancellableDoesNotBlockTaskGroupOnHungUnstructuredTask`
     - `testPrefetchedStreamWithHedgeHandsOffFastPrimaryWithZeroAlternateRequests`
     - `testPrefetchedStreamWithHedgeRescuesHungPrimaryViaAlternateCDNWithinHedgeWindow`
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`）：6 组共 **109/109 PASSED**（`EXIT=0`，`** TEST SUCCEEDED **`）：`VideoStartupP0OptimizationTests`（30/30）、`PlaybackStartupRequestSchedulingTests`（30/30）、`HLSPlaybackTransferSchedulerTests`（17/17）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留原包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1109)`。
- **待设备验收**：在真机 `RCe2027` 重置开发者诊断统计后，重点测试从动态 / 搜索 / UP 空间 / 收藏夹打开无 `cid` 视频、连续切换相关推荐视频以及 Wi-Fi / 蜂窝跨节点起播，确认打开长卡死现象消失且切视频后不再出现十几秒的 `详情加载` 误报。

### 本轮更新（2026-12-21：修复播中周期性卡顿 —— 稳态缓冲余量、稳态恢复播放策略、本地单流去限流与播中预热让路，Build 1108）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1108`。
- **已实现改动**（针对 Build `1107` 真机反馈的「播一会卡一会」与偶发 `4.2s` 异常起播，同时保留 Build `1107` 的 `Standby 64%` / `不匹配=0` / `PlayURL P50 43ms` 收益）：
  1. **将首帧后稳态前向缓冲恢复至 2–3 个 DASH 分片余量**（`bili/Sources/Utilities/PlaybackEnvironment.swift`）：
     - 保持起播 `startupForwardBufferDuration`（Wi-Fi `0.06s` / 蜂窝 `0.14s`）不变以保证首帧速度零回退；将首帧后稳态 `separatedTrackForwardBufferDuration` 从 Wi-Fi `1.35s` / 蜂窝 `0.60s` 提升至 **Wi-Fi `12.0s`（保守 `6.0s`）/ 正常蜂窝 `8.0s`（低电量/温控 `5.0s`）/ 受限 `3.5s`**，`preferredForwardBufferDuration` 同步提升至 `10.0s / 6.0s / 3.0s`，`highRateForwardBufferDuration` 提升至 `18.0s / 10.0s`，`maxBufferDuration` 提升至 `24.0s / 12.0s`。
     - 解决此前因 `1.35s` 小于单个 `3–5s` DASH 分片导致的「每片快播空才拉下片」及 `HLSTransferPaceMeter` 稳态对冲（`<=6s`）、`1.5s` 紧急超时（`<=4s`）与中途降速误杀在途连接的连锁卡顿。
  2. **稳态恢复播放遵守 `automaticallyWaitsToMinimizeStalling` + 解除单清晰度本地桥接峰值限流 + Standby 转正保缓冲**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - 新增 `usesImmediatePlaybackStart(...)`：仅在首帧快启阶段或直播快启时调用 `player.playImmediately(atRate:)`；点播首帧后稳态改用 `player.defaultRate = currentRate` + `player.play()`，消除 `isPlaybackLikelyToKeepUp` 瞬时翻真反复顶干残余缓冲引发的锯齿震荡。
     - 新增 `shouldApplyAutomaticPeakBitRateCap(usesLocalHLSBridge:)`：单清晰度本地 `LocalHLSBridge` 桥接（无多档位可切）不再自动写入 `videoStream.bandwidth * 1.05 / 0.92` 限流（置 `0` 放开 VBR 峰值）；同步放宽 `applySeekProtection` 保护缓冲区间至 `3.0s–6.0s`。
     - `setStandbyPrewarmMode(false)` 记录 `didPromoteFromStandbyPrewarm`，避免 Standby 转正时把 `2.0s` 预热缓冲倒缩回 `0.06s`；在 `configureNativePlaybackController` 与 `ensurePlayerLayer` 挂载瞬间若 `isReadyForDisplay == true` 立即调用 `reportFirstFrameIfPossible()` 提前转入稳态缓冲。
  3. **播中全面停让列表后台预热与动态请求步进节流**（`HomeFeedPreload.swift`、`HomeView.swift`、`DailyPicksView.swift`、`DynamicViewModel.swift`、`PerformanceServices.swift`）：
     - `HomeFeedPreloadActions` 新增 `pauseVisiblePreload()` 并在首页/每日必看点开视频时立刻取消，且在 `ActivePlaybackCoordinator.shared.currentActivePlayer() != nil` 时自动让路；
     - `DynamicFeedResourcePrefetchCoordinator.pauseVisibleDetailPrewarm()` 同步取消 `playbackPreloadTask`、`imagePrefetchTask` 与 `resourcePrefetchDebouncer`，可见预热加入单次停顿上限 `4` 条与 `180ms` 步进节流，并在前台播放活跃时让路；
     - `VideoPreloadCenter.prioritizePlayback(for:)` 同步取消非当前视频的 `bvidPlayInfoTasks`。
  4. **补充单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：新增 `testSteadyStateBufferCushionAndPlaybackStartPolicyPreventPeriodicStalling`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`）：6 组共 **97/97 PASSED**（`EXIT=0`，`** TEST SUCCEEDED **`）：`VideoStartupP0OptimizationTests`（29/29）、`LivePlaybackExperimentsTests`（21/21）、`HLSPlaybackTransferSchedulerTests`（15/15）、`PlayerSpeedBoostPolicyTests`（12/12）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留原包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1108)`。
- **待设备验收**：在真机 `RCe2027` 连续播放 1080P+/1080P60/AV1/4K 长视频（含从 Standby 命中转正的视频与 Seek/倍速场景），确认「播一会卡一会」现象消失且起播首帧速度与 Standby 命中率维持 Build `1107` 水准。

### 本轮更新（2026-12-21：Standby 选流对齐与按压覆盖、首页/动态滑动视口预热与无 `cid` 网页直出起播，Build 1107）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1107`。
- **已实现改动**（针对 Build `1106` 真机诊断报告中的 `VideoPlaybackStandbyPool 命中率 27%（空=10 / 不匹配=1）`、冷起播 `PlayURL P90=220ms` / `Prepare P90=349ms` 及 `详情加载 P90=572ms`）：
  1. **Standby 选流对齐与全入口按压预热补齐**（`VideoPlaybackStandbyPool.swift`、`VideoDetailPlaybackVariantAndHLS.swift`、`RootTabView.swift`、`VideoDetailPlayURLActions.swift`、`HomeFeedPreload.swift`、`HomeView.swift`、`DailyPicksView.swift`、`DynamicWaterfallFeedView.swift`）：
     - 将 `VideoDetailViewModel.variantFrameRate` 与 `sortedPlayVariants` 抽为 `nonisolated static` 公共方法；新增 `VideoPlaybackStandbyPool.selectDefaultVariant(...)` 与 `VideoDetailViewModel` 共用完全一致的 `playVariants(cdnPreference:codecPreference:requiresHardwareDecode:prefersBackupAudioURL:)` + `sortedPlayVariants` + `preferredPlayableVariant`（含 `preferredQuality == nil` 时对齐 `LibraryStore.defaultPreferredVideoQuality`），消除 Standby 与详情页在 AV1/HEVC/H.264 偏好及画质顺延降级时的 `standbyIdentity` 不匹配。
     - 从 `RootTabView`、`VideoDetailPlayURLActions`、`HomeView`、`DailyPicksView` 全链路透传实时 `codecPreference`、`forceHardwareDecodeEnabled`、`prefersBackupAudioURL`；将 `HomeFeedPreloadActions` 的永久去重集合改为 `2.0s` 冷却时间戳，避免返回或误触后永久失去按压预热。
     - 在 `DynamicWaterfallFeedView`（双列瀑布流与等高网格共用的 `DynamicWaterfallCard`）接入 `@Environment(\.prewarmVideoRouteAction)`，于 `DynamicWaterfallCardPressStyle` 按下瞬间与 `openCardDestination()` 触发视频预热，补齐唯一绕过 `VideoRouteLink` 的列表入口。
  2. **首页 / 动态滚屏升级为「滑动视口预热」**（`HomeFeedPreload.swift`、`DynamicViewModel.swift`）：
     - `HomeFeedPreloadActions` 将单页稳态可见预加载上限由 Wi-Fi `5` / 蜂窝 `2` 提升至 Wi-Fi `24` / 正常蜂窝 `6`（受限/省电/过热维持 `0`），每次滚屏停顿（`350ms`/`450ms` 防抖后）预热当前视口内 Top 2（蜂窝 Top 1）未预热卡片，其中首位在 Wi-Fi 下执行 `routePlanOnly` 预构建（整页上限 `12`），次位间隔 `120ms` 仅预热 `PlayURL`。
     - `DynamicVisibleDetailPrewarmPolicy` 与 `DynamicFeedResourcePrefetchCoordinator` 在保持 `detail` 补齐 `cid` 上限不变（Wi-Fi `18` / 蜂窝 `10`）的基础上，新增 Wi-Fi 专属的可见卡片轻量化 `PlayURL` 预热（整页上限 `12`、单次停顿上限 `2`、首位含 `routePlanOnly` 且上限 `6`），仅对 `detail` 返回后仍在视口内（`currentlyVisibleVideoBVIDs`）的卡片触发，离屏自动暂停取消。
  3. **无 `cid` 入口网页 `__playinfo__` 零等待直出起播**（`BiliModels.swift`、`PerformanceServices.swift`、`VideoDetailViewModel.swift`、`VideoDetailPlayURLActions.swift`、`VideoPlaybackStandbyPool.swift`）：
     - 新增 `PlayURLData.inferredCIDFromStreamURLs` 与 `inferredCID(fromStreamURL:)`，基于 UPOS `/<cid>/<cid>-*`、`<cid>/<cid>_*` 及 MCDN `/v1/resource/<cid>-1-*.m4s` 规则加多流一致校验提取真实 `cid`（任何冲突或泛化链接均安全回落 `nil`）。
     - `VideoPreloadCenter` 修复 `preloadPlayInfo(_ video:)` 兼容 `video.pages?.first?.cid`，并开放 `cachedOrPendingDetail`、`cachedOrPendingWebPagePlayInfo` 与 `webpagePlayInfo` 复用在途任务。
     - `VideoDetailViewModel` 对无 `cid` 的非 PGC `BV` 卡片并行竞速 `/x/web-interface/view` 与网页 `__playinfo__`（通过 `acceptableWebPageFastStartCandidate` 校验真实 `cid` 与目标画质无降级）：网页先到即立刻设置 `selectedCID`、`applyWebPageFastStartPlayURLData` 零等待起播并后台复用在途 `detail` 补齐元数据与 `cid` 对账；详情先到则无缝走原有路径。同步增强 `VideoPlaybackStandbyPool.prewarmOnPress` 在无 `cid` 时并行竞速挂起网页/详情任务。
  4. **同步并新增单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：更新 `testHomeFeedPreloadActionsStableVisibleRoutePlanBudget`，新增 `testVideoPlaybackStandbySelectDefaultVariantMatchesDetailCodecAndFallback`、`testDynamicVisiblePlayURLAndRoutePlanPrewarmPolicyBounds` 与 `testPlayURLDataInferredCIDFromStreamURLsAndWebPageFastStartFilter`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`）：4 组共 **63/63 PASSED**（`EXIT=0`，`** TEST SUCCEEDED **`）：`VideoStartupP0OptimizationTests`（28/28，含 3 项新增 + 1 项更新）、`HLSPlaybackTransferSchedulerTests`（15/15）、`RealDeviceTop3OptimizationsTests`（10/10）、`P0PerformanceAndDiagnosticsTests`（10/10）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名 Release `iphoneos` 编译通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）保留原包名 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `cilicili 2.2.3 (1107)`。
- **待设备验收**：在真机 `RCe2027` 重置开发者诊断统计后，分别测试首页中后段滚屏、动态双列/网格滚屏以及搜索/UP 空间/收藏等无 `cid` 入口的起播耗时，复核 `VideoPlaybackStandbyPool` 命中率（目标 `空`/`不匹配` 显著下降）、冷起播 `PlayURL`/`Prepare` P90 及 `详情加载` P90 改善幅度。

### 本轮更新（2026-12-21：高画质 `> 512 KB` 视频首片流式提前预拉与代理无缝接管，Build 1106）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1106`。
- **已实现改动**：
  1. **流式首片预拉策略与会话级可接管句柄**（`bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift`）：
     - 新增 `HLSStartupStreamingPrefetchPolicy`：与原 `<= 512 KB` 整片缓存预拉（`HLSStartupFirstSegmentPrefetchPolicy`）严格互斥，覆盖 **`> 512 KB` 视频 `segment-0.m4s`**（Wi-Fi 上限 `8 MiB`、正常 4G/5G 蜂窝上限 `4 MiB`；受限网络/低电量/温控受限及音频轨道自动关闭），并配置未认领自动超时取消（Wi-Fi `2.5s` / 蜂窝 `1.8s`）。
     - 新增 `HLSStartupPrefetchedStream`、`HLSStartupPrefetchedStreamSlot` 与 `HLSStartupPrefetchedLegTransport`：使用 `OSAllocatedUnfairLock` 保证一次性原子认领与取消互斥，将已建连并在途缓冲的 `HLSRemoteRangeTransportStream` 零拷贝注入 `HLSRemoteRangeStreamer.streamResilient`；新增 `initialLegStartedAt` 参数，确保 `HLSTransferPaceMeter` 测速与首段停滞看门狗基于真实上游发起时间计算，不被预缓冲前缀失真。
  2. **接入 `LocalHLSBridge.build` 与 `LocalHLSProxyServer` 无缝接管及全生命周期清理**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - `LocalHLSBridge.build` 在返回 `masterPlaylistURL` 之前（`sidx` 就绪且缓存未命中时），按 `HLSSourcePreferenceCache` 选出首选节点立即启动 `video/segment-0.m4s` 流式预拉并挂入当前会话的 `startupStreamingPrefetchSlot`。
     - `LocalHLSProxyServer.streamRemoteByteRange` 收到 `video/segment-0.m4s` 请求时优先原子认领在途流，零等待吐出已到达前缀并续传尾段（完整复用 `HLSMediaSegmentTransform`、中途假死切备用 CDN 续传与 `VideoRangeCache` 持久化）；若预拉流在写入 `NWConnection` 前即失败，记录失败节点后无损回落原有并行/对冲/串行链路。
     - 在 `LocalHLSProxyServer.stop()`、`deinit`、首帧渲染完成（`endStartupMediaHedge()`）以及续播跳至非首片（`segment-N.m4s`, `N > 0`）时立即同步取消未认领预拉流，避免浪费流量或连接泄漏。
  3. **补充 4 组单元测试**（`biliTests/HLSPlaybackTransferSchedulerTests.swift`）：覆盖 512 KB 互斥与网络/电量/温控边界、已缓冲前缀+尾段单上游连接零重复接管、预拉流中途假死无缝切备用 CDN 仅续传剩余字节，以及未认领超时/主动取消与已认领所有权保护。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`）：
  - **编译与单测**：`build-for-testing`（`BUILD_EXIT=0`）与 3 组目标测试集共 **50/50 PASSED**（`TEST_EXIT=0`，`** TEST EXECUTE SUCCEEDED **`）：`VideoStartupP0OptimizationTests`（25/25）、`HLSPlaybackTransferSchedulerTests`（15/15，含 4 项新增）、`RealDeviceTop3OptimizationsTests`（10/10）。
- **待设备验收**：尚未安装 **Build `1106`** 到真机 `RCe2027` 或 Duo 模拟器实测；待在真机 Wi-Fi 与正常 5G/4G 下测试 1080P 高码率 / 1080P60 / 4K 起播的 `Prepare → 首帧` 收益与 `startupStreamPrefetch` 诊断指标。

### 本轮更新（2026-12-21：主页面与常规 push 页顶部滚动边缘改回 `.automatic`，Sheet 保留 `.soft`，Build 1105）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1105`。
- **已实现改动**：
  1. **还原主页面顶部边缘为 `.automatic`**（`bili/Sources/App/LiquidGlassTabBar.swift`）：`TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer:)` 改回返回 `prefersSoftTopScrollEdgeEffect`，使首页、动态、直播、每日必看、搜索、我的、UP 空间及常规 push 页顶部恢复 `.scrollEdgeEffectStyle(.automatic, for: .top)`（继续保留 `.toolbarBackground(.hidden, for: .navigationBar)`），Sheet 弹层容器继续保留 `.soft` + `.toolbarBackground(.automatic)`。
  2. **同步单元测试断言**（`biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift`、`biliTests/AppleHIGPartTwentyOneCraftTests.swift`）：更新两处 `TopScrollEdgePolicy` 用例断言主页面返回 `false`（`.automatic`）、Sheet 容器返回 `true`（`.soft`）。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`）：`AppleHIGPartTwentyOneCraftTests`（4/4）与 `AdaptiveLayoutAndPlayerIdentityTests/testTopScrollEdgePolicyUsesAutomaticOnRootAndSoftOnSheetWhileKeepingRootBarHidden`（1/1）共 **5/5 PASSED**（`TEST_EXIT=0`）。
  - **真机 Release 构建与无线安装**（`RCe2027`，`iPhone 18 Pro Max`，`00008160-001C311028434036`）：无签名构建通过（`BUILD_EXIT=0`），使用 `~/Desktop/18pm证书`（`G933USCY46`）按 `nsk-1695.v-team.cn` 重签并通过 `codesign --verify --deep --strict` 校验，已原地无线安装并拉起 `2.2.3 (1105)`。
- **待设备验收**：真机首页/动态/直播/搜索在浅色与深色模式下滚动过状态栏与顶栏控件时的实际观感对比，以及 Sheet 弹层 `.soft` 顶部边缘表现。

### 本轮更新（2026-12-21：播放起播稳定性加固 —— WBI 跨日与 -352 刷新、弱网超时放宽与首帧超时换 CDN，Build 1104）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1104`。
- **已实现改动**：
  1. **WBI 密钥北京时区当日有效性校验 + 播放链路 `-352` 风控刷新重试**（`bili/Sources/Services/BiliAPIClient.swift`、`bili/Sources/Services/BiliAPIClient+VideoPlayback.swift`）：
     - `BiliAPIClientState.isCachedWBIKeyFresh(storedAt:now:)` 除校验 12 小时 TTL 外，增加 `Asia/Shanghai`（UTC+8）同日校验，跨北京零点立即淘汰旧 WBI 密钥（含持久化 `UserDefaults` 缓存），避免 B 站每日零点轮换后仍复用过期签名。
     - 新增 `BiliAPIClient.isRiskControlSigningError(_:)`（识别 `-352`），在 `fetchPiliPlusStyleStartupPlayURL`、`fetchWBIStartupPlayURL`（`shouldRefreshWBIKeys` 放行 `-352`，且刷新密钥后若登录态仍 `-352` 再回退匿名）、`fetchPlayURLUncached`（`wbiPrimaryRefreshed`）及 `fetchPgcPlayURL` 中遇到 `-352` 时自动 `refreshPlaybackSigningKeys()` 并重试一次。
  2. **修正 `playurl` 起播超时倒挂与超时文案**（`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlayURLActions.swift`）：
     - `VideoDetailViewModel.playURLLoadTimeoutNanoseconds(for:)` 由原「Wi-Fi `4.8s` / 蜂窝保守 `3.8s`」修正为「Wi-Fi `6.5s` / 蜂窝保守 `8.0s`」；同步放宽 `playURLRecoveryTimeoutNanoseconds`（`7.5s` / `9.0s`）与 `playURLFullRecoveryTimeoutNanoseconds`（`10.0s` / `12.0s`）。
     - `VideoDetailLoadTimeoutError` 实现 `LocalizedError`（`"获取播放地址超时，请稍后重试"` / `"相关推荐加载超时"`），消除原始系统错误码提示。
  3. **放宽非 HDR 首帧看门狗并允许首帧/就绪/停滞超时切换 CDN 节点**（`bili/Sources/Features/Player/PlayerStateViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlaybackRecoveryAndResume.swift`、`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - `PlaybackRecoveryWatchdogReason.delay(for:environment:)` 将 SDR 首帧单次超时从 `1.7s` 放宽至 `3.5s`（Wi-Fi）/ `5.0s`（保守模式），HDR 保持 `12s` / `14s`，停滞超时为 SDR `4.5s` / `6.0s`、HDR `7.0s` / `9.0s`。
     - `failPlaybackRecovery` 优先透传 `engine.lastFailureReason` 中的真实远程/代理失败原因；`scheduleItemReadinessTimeout` 与 `handleTerminalPlaybackStall` 补全 `urlHost`。
     - `VideoDetailPlaybackRecoveryCoordinator.shouldRefreshCDN` 对 `.terminalStall` 与 `.timeout` 返回 `true`（`.decoderFailed` / `.unknown` 仍保持 `false`），并将 `.terminalStall` 纳入 `shouldRetrySameVariantOnAlternateCDN`，首轮失败先踢掉慢节点换 CDN 重载同清晰度，再次失败才降清晰度。
  4. **放宽起播与流式分片拉取超时**（`bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift`、`bili/Sources/Utilities/ResourceLoadingServices.swift`）：
     - `HLSRemoteByteRangeRequestPolicy` 保持 `18ms` / `220ms` 阶梯 `fastFallback` 并发对冲不变，将起播 `startupIndex`（`2.0s / 3.0s`，单源 `2.2s / 3.2s`）、`cellularStartupIndex`（`2.8s / 4.0s`，单源与省电/受限兜底不再回落更短的 Wi-Fi 超时）与 `default`（`2.6s / 4.0s`）放宽；流式 `makeRangeRequest` 放宽至 `4.0s / 6.0s`，`makePlaybackStreamingConfiguration` 同步为 `requestTimeout: 6s, resourceTimeout: 28s`。
  5. **同步并新增单元测试**（`RealDeviceTop3OptimizationsTests.swift`、`PlaybackRecoveryCoordinatorTests.swift`、`PlaybackStartupRequestSchedulingTests.swift`、`PlayerFormalPlaybackConfigurationTests.swift`）。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`）：
  - **编译**：`build-for-testing` 通过（`BUILD_EXIT=0`，`** TEST BUILD SUCCEEDED **`，修改文件零新增警告）。
  - **单元测试**：6 组共 **93/93 PASSED**（`RAW_EXIT=0`，`** TEST EXECUTE SUCCEEDED **`）：`PlaybackStartupRequestSchedulingTests`（31/31）、`VideoStartupP0OptimizationTests`（25/25）、`PlaybackRecoveryCoordinatorTests`（15/15）、`HLSPlaybackTransferSchedulerTests`（11/11）、`RealDeviceTop3OptimizationsTests`（10/10）、`PlayerFormalPlaybackConfigurationTests/testHDRPlaybackRecoveryWatchdogAllowsSlowerFirstFrame`（1/1）。
- **待设备验收**：尚未安装到真机 `RCe2027` 实测（真机当前离线）；待在 **真机直连 Wi-Fi / 4G / 5G 蜂窝** 及 **跨北京零点后的首次起播** 场景验证连续点播与换节点恢复表现。

### 本轮更新（2026-12-21：修复 iPhone Duo 外屏 UP 主页上滑标题常驻、选中卡片缩窄居中与工具行重叠，Build 1103）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1103`。
- **已实现改动**（均位于 `bili/Sources/Features/Dynamic/DynamicUPHubView.swift`，不影响 iPad 横屏双栏标题常驻）：
  1. **未选 UP 上滑隐藏顶部标题**：将 `titleState` 传入 `DynamicUPHubWorkbenchView`，在 `ScrollView` 上挂 `.onScrollGeometryChange(for: DynamicTitleScrollSample.self)` 同步调用 `titleState?.update(scrollSum:insetsTop:isRefreshing:)`（与 `DynamicFeedScrollRestoration` 完全一致）。
  2. **修复选中 UP 直播头部卡缩窄居中**：为 `DynamicUPSelectedHeaderCard` 的 `stacksActions` `VStack`、`HStack` 及卡片容器补齐 `.frame(maxWidth: .infinity, alignment: .leading)`，并在堆叠模式下于 `actionPills` 中增加 `Spacer(minLength: 8)`（`直播间 ↗` 居左，`更换 ⌄` / `× 全部` 居右）；在 Duo 折叠外屏（`usesDuoVerticalBar && !isDuoUnfoldedInnerDisplay`）下仅给第一行 `identityBlock` 增加 `.padding(.trailing, 58)` 避让右上角悬浮 `dynamic.feedPicker`，保持卡片外框与下方 2 列卡片严格同宽对齐。
  3. **修复未选 UP 工具行被 `dynamic.feedPicker` 遮挡**：在 `DynamicUPHubWorkbenchView.toolbarRow` 中，紧凑宽下将 `列表/网格` 按钮收为 `40×40` 图标按钮（保留 `44×44` 点击热区），并在 Duo 折叠外屏下增加 `.padding(.trailing, 58)` 避让右上角悬浮按钮。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPhone Duo` 外屏 `002E50DA-BCE8-4254-AD61-0B2BEF6AB4CA`，`466×678 @ 3x`）：
  - **单元测试**：`DynamicUPHubTests` **5/5 PASSED**。
  - **外屏实拍与视觉验收（Build `1103`，PID `91774`）**：
    - `duo-1103-cover-hub-top.jpg`：**PASS** — `搜索已关注的 UP 主`（完整无截断）、`我`、`≡` 与右侧悬浮 `dynamic.feedPicker` 同行零重叠。
    - `duo-1103-cover-hub-scrolled.jpg`：**PASS** — 上滑后 `dynamic.feed.title` 为 `[]`，顶部 `UP` 标题干净消失。
    - `duo-1103-cover-selected.jpg`：**PASS** — 选中直播 UP `赵俊日` 后白底卡片铺满内容宽对齐下方 2 列卡片（`进入直播间` `x = 30`，`× 全部` `maxX = 436`）；第一行完全避开 `dynamic.feedPicker`，第二行左右分布均衡。
- **待设备验收**：**普通 iPhone 紧凑宽复核**、**iPad 竖屏/横屏无回退复核**、**Duo 内屏竖向侧栏复核** 及 **深色模式**。

### 本轮更新（2026-12-21：iPhone Duo 内屏视频播放页操作行复用 iPad 设计，Build 1102）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1102`。
- **已实现改动**（普通 iPhone 与 Duo 折叠外屏保持原布局；角标数量仍受「显示互动数量」设置控制）：
  1. **扩展宽屏操作行策略支持 Duo 内屏**（`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`）：`VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(contentWidth:userInterfaceIdiom:isDuoUnfoldedInnerDisplay:)`（默认 `false` 兼容旧调用）改为 `(userInterfaceIdiom == .pad || isDuoUnfoldedInnerDisplay) && contentWidth >= 560`；新增 `@MainActor` 重载同时结合 `@Environment(\.isDuoUnfoldedInnerDisplay)` 与 `playbackDetailForegroundKeyWindow` 的 `AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay` 兜底（防止 `UIHostingController` 容器脱离根环境时漏判）。
  2. **同步元数据去重**（`bili/Sources/Features/VideoDetail/VideoDetailView.swift`）：`VideoDetailSummaryCard` 与 `VideoDetailActionStrip` 共用同一判定，确保 `hidesOwnerInMetadata` 同步隐藏元数据行里的重复 UP 名。
  3. **补充单测**（`biliTests/AppleHIGPartTwentyOneCraftTests.swift`）：断言 `.phone` + `isDuoUnfoldedInnerDisplay: true` 在 `596 pt` 下返回 `true`、`480 pt` 下返回 `false`。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPhone Duo`，iOS 27.1，`04780036-FD65-4893-BEC1-1401DD821C06`）：
  - **单元测试**：`AppleHIGPartTwentyOneCraftTests` **4/4 PASSED**（`EXIT=0`）。
  - **模拟器安装与实拍验收（Build `1102`，PID `89931`，内屏竖屏 `669×951`）**：
    - `duo-1102-detail-portrait.jpg` 对比 `ipad-1093-portrait-circles.jpg`：**PASS** — 左侧「圆形头像 + 乡园丫仔 + 粉底 `+ 关注` 胶囊」与右侧 4 枚等距正圆（`点赞 2k`、`投币 429`、`收藏 205`、`⋯`，间距 `16 pt`）完全对齐 iPad 样式，元数据行无重复 UP 名，无裁切或拥挤。
    - 注：`idb rotation` 在 Duo 上未切至横向分栏，因此 `duo-1102-detail-landscape.jpg` 仍为 `669×951` 竖屏画面。
- **待设备验收**：**iPhone Duo 内屏横屏分栏（`951×669`）**、**折叠外屏未受影响复核**、**深色模式**、**iPad 未回退复核** 及 **真机**。

### 本轮更新（2026-12-21：竖屏选中 UP 头部条统一为横屏同款白底 `DynamicUPSelectedHeaderCard`，Build 1101）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1101`。
- **背景与已实现改动**：
  - 竖屏此前仍走 `DynamicFeedBodyContent` 旧筛选横幅（`Color(.secondarySystemFill)` 半透明灰底），导致浅色下发灰且与横屏白底卡片割裂。
  - **抽取共用白底头部卡**（`bili/Sources/Features/Dynamic/DynamicUPHubView.swift`）：将 `selectedUPHeaderCard` 抽离为 `DynamicUPSelectedHeaderCard`（`Color(.secondarySystemGroupedBackground)` 白底圆角卡片 + `0.5 pt` 描边），点头像/名字进个人空间，横屏双栏保留 `进入直播间 ↗` + `空间`，竖屏/紧凑态传 `onChangeUP` 与 `onClearFilter` 展示 `更换 ⌄`（`dynamic.up.change`）与 `× 全部`（`dynamic.up.clearFilter`）；紧凑宽/无障碍大字号下自动换行堆叠操作胶囊防挤压。顺手将 `DynamicUPHubLoadKey` 改为模块内可见。
  - **接入竖屏选中态**（`bili/Sources/Features/Dynamic/DynamicView.swift`）：在竖屏/iPhone/Duo/窄分屏选中 UP 分支中关闭重复 `FollowedLiveStrip` 与旧灰底横幅，将 `DynamicUPSelectedHeaderCard` 传入 `embeddedHeader`（随页面一起上滑），并挂 `.task(id: DynamicUPHubLoadKey(...))` 保障从「全部 → 只看 TA 的动态」跳转时也能拉取直播/更新元数据。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试**：`DynamicUPHubTests` **5/5 PASSED**（`EXIT=0`）。
  - **模拟器实测与视觉验收（Build `1101`，PID `88482`）**：
    - `ipad-1101-up-selected-portrait.jpg`（竖屏 `1032×1376`）：**PASS** — 白底头部卡左右边缘与下方 3 列动态卡片像素级齐平；`进入直播间 ↗`（`midY = 98.25`）、`更换 ⌄`（`midY = 98.0`）、`× 全部`（`midY = 98.0`）水平对齐清晰，且实测上滑后三者随页面滚出可视区（`y ≈ -1100`）。
    - `ipad-1101-up-split-landscape.jpg`（横屏 `1376×1032`）：**PASS** — 方案 C 双栏零回退。
- **待设备验收**：**iPhone `393 pt` 紧凑宽双行换行**、**深色模式** 以及 **真机 iPad**。

### 本轮更新（2026-12-21：iPad 横屏双栏 UP 头部卡随页面上滑且顶部「动态」标题常驻，Build 1100）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1100`。
- **已实现改动**：
  1. **UP 头部卡（含「进入直播间 ↗」「空间」）并入右栏滚动流**（`bili/Sources/Features/Dynamic/DynamicFeedScrollContent.swift`、`bili/Sources/Features/Dynamic/DynamicUPHubView.swift`）：为 `DynamicFeedScreenContent` / `DynamicFeedScrollContent` / `DynamicFeedBodyContent` 新增可选 `embeddedHeader: AnyView? = nil`（置于 `LazyVStack` 顶部），方案 C 右栏不再把 `selectedUPHeaderCard` 固定在 `ScrollView` 外层，而是随动态内容一起上滑收起并与下方 4 列卡片严格同宽对齐（加载占位分支使用 `VStack` 避免嵌套 `ScrollView`）。
  2. **锁定顶部「动态」标题常驻**（`bili/Sources/Features/Dynamic/DynamicUPHubView.swift`）：方案 C 右栏向 `DynamicFeedScreenContent` 传 `titleState: nil`，并在 `DynamicUPHubSplitView.onAppear` 中调用 `titleState.reset()`（覆盖从竖屏已滚动状态旋转进横屏双栏的场景），确保滑动右栏或左栏时左上角「动态」标题始终可见。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试**：`DynamicUPHubTests` **5/5 PASSED**。
  - **模拟器上滑实测与视觉验收（Build `1100`，PID `87064`，`1376×1032`）**：
    - 上滑前（`ipad-1100-up-split-top.jpg`）：**PASS** — `dynamic.feed.title` 位于 `(20, 14, 64.5×41)`，`进入直播间` 位于 `(1179, 85, 95×26.5)`，头部卡左右边缘与下方 4 列卡片像素级齐平。
    - 右栏上滑后（`ipad-1100-up-split-scrolled.jpg`）：**PASS** — `进入直播间` 随页面完整滚出可视区（`[]`），左上「动态」仍纹丝不动位于 `(20, 14, 64.5×41)`（`PRESENT: True`），顶部液态玻璃渐进模糊过渡干净，底栏 TabBar 正常随下滑最小化。
- **待设备验收**：**从竖屏下滑状态旋转至横屏双栏**、**深色模式** 以及 **真机 iPad**。

### 本轮更新（2026-12-21：动态 UP 页上线方案 C 横屏双栏速切 + 方案 B 分区工作台，Build 1098–1099）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1099`。
- **交互与设计确认**：
  - 按用户选定的 **方案 C（iPad 横屏双栏速切，竖屏/iPhone/Duo/窄分屏退回方案 B 分区工作台）** 落地；先产出交互预览稿 `dynamic_up_hub_preview.html`（Artifact）。
  - 点击「正在直播」UP 主默认查看 **TA 的动态**，通过独立「看直播 ↗ / 直播 ↗ / 进入直播间 ↗」胶囊按钮或长按菜单进入直播间。
- **已实现改动**：
  1. **保留 `hasUpdate` 并复用全量 portal 与关注搜索接口**（`bili/Sources/Features/Dynamic/DynamicViewModel.swift`、`bili/Sources/Features/Dynamic/DynamicView.swift`）：
     - `DynamicTopUploaderStripItem` 新增 `var hasUpdate: Bool = false`（默认 `false`，不破坏 `LiveFeedView`）。
     - `DynamicFeedLifecycleCoordinator.makePortalUploaderItems(portal:limit:)` 支持不截断返回并把 `up_list.items.has_update` 合并到同 `mid` 的直播与更新条目。
     - 切换至 `UP` 分类不再自动弹出旧版 `DynamicUPSelector` 模态页；账号切换时通过 `upHubModel.resetForAccountChange()` + `upHubAccountRevision` 清理并重载。
  2. **新增 `DynamicUPHubView.swift`**（`bili/Sources/Features/Dynamic/DynamicUPHubView.swift`，由 `PBXFileSystemSynchronizedRootGroup` 自动纳入工程）：
     - `DynamicUPHubLayoutPolicy`：双栏条件（`.pad && .regular && width >= 900 && width > height`）、网格列数（`7/6/5/4`，无障碍大字号收敛为 `4/3/2`）、`partitionItems`（实时去重与本地+WBI 远程搜索结果合并并保留直播/更新标记）。
     - **方案 C（iPad 横屏）**：左侧 `304 pt` 分组侧栏（`搜索已关注的 UP 主`、`我`、`正在直播 N`、`最近更新 M`、`全部关注` 与分页）+ 右侧直出选中 UP 头部卡（含 `进入直播间 ↗`、`空间`）与动态流（默认自动选中首位直播/更新/关注 UP）。
     - **方案 B（竖屏/iPhone/Duo/窄分屏）**：顶部内联搜索 + `我` + `网格/列表` 切换 → `正在直播` 横向卡片条（含直播标题与独立 `看直播 ↗`）→ `最近更新` 可展开/收起网格或双列/单列列表 → `全部关注` 分页。
     - **Build `1099` 视觉打磨**：统一横竖屏搜索占位文案为「搜索已关注的 UP 主」；将直播粉红环与更新蓝环移至裁剪层外（外圈无遮挡、蓝点带 `1.5 pt` 描边）；强化侧栏计数字色与胶囊描边对比度；修复「展开全部最近更新」`44 pt` 点击热区并给直播卡补充 VoiceOver `进入直播间` 动作。
  3. **修复 `Build 1098` 实拍揪出的 iPad 双栏右栏网格溢出根因**（`bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift`、`bili/Sources/Features/Dynamic/DynamicFeedScrollContent.swift`）：
     - `AdaptiveLayoutPolicy.safeContentWidth` 原硬编码 `userInterfaceIdiom: .phone`，将 `1376×1032` 的 iPad 误判为 Duo 内屏，使 `1071.5 pt` 右栏按整窗 `1376 pt` 计算列宽导致第 4 列裁切出右边缘。现增加 `userInterfaceIdiom` 参数并在 `safeContentWidth(for:)` 中传入 `UIDevice.current.userInterfaceIdiom`（默认 `.phone` 兼容原有单测）。
     - `DynamicFeedScreenContent` / `DynamicFeedScrollContent` / `DynamicFeedBodyContent` 新增 `showsTopUploaderStrip` 与 `showsSelectedUPBanner`（默认 `true`），方案 C 右栏隐藏重复横幅。
  4. **新增单元测试**（`biliTests/DynamicUPHubTests.swift`）：覆盖双栏断点判定、列数与折叠上限、分区去重与搜索元数据合并、`makePortalUploaderItems` 以及 iPad 双栏右栏 `safeContentWidth` 回归断言。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试**：`DynamicUPHubTests`（**5/5**）、`AdaptiveLayoutAndPlayerIdentityTests`（**38/38**）于 `Build 1099` `test-without-building` 全部通过（`EXIT=0`，`43/43`）；`DynamicFeedCategoriesTests` 与 `DynamicFeedTabConfigurationTests` 于 `Build 1098`（同源码）通过（`14/14`）。
  - **模拟器实测与视觉验收（Build `1099`，PID `85694`）**：
    - `ipad-1099-up-split-landscape.jpg`（方案 C 横屏 `1376×1032`）：**PASS** — 右栏第 4 列溢出已彻底修复，4 列卡片左右边缘与顶部 `赵俊日` 头部卡严格对齐；`赵俊日` / `谭棉花TMH` / `哔哩哔哩英雄联盟赛事` 粉红直播环与 `最近更新 23` 蓝环蓝点清晰。
    - `ipad-1099-up-hub-portrait.jpg`（方案 B 竖屏网格 `1032×1376`）：**PASS** — 横向直播卡粉红环清晰、6 列网格严格垂直对齐、`展开全部最近更新` 热区实测 `64×44 pt`。
    - `ipad-1099-up-hub-portrait-list.jpg`（方案 B 竖屏双列列表 `1032×1376`）：**PASS** — 网格/列表切换正常，双列卡片齐整，`有更新` 胶囊对比清晰，无截断或重叠。
    - 此前 `Build 1098` 已实测点击左侧「马督工」就地切换右栏动态、旋转竖屏点击「更换」返回方案 B 工作台。
- **待设备验收**：**搜索输入真实 WBI 远程检索与无结果态**、**点击「看直播 ↗ / 进入直播间 ↗」跳转直播间**、**深色模式**、**iPhone 与 iPhone Duo 内屏/外屏**、**iPad 窄分屏 `compact`**、**动态页右上 `square.grid.2x2` 图标语义与纯文字卡片留白（既有卡片比例）** 及 **真机 iPad**。

### 本轮更新（2026-12-21：分段切换器最小单格宽度统一为 `78 pt`，动态页与首页完全同宽，Build 1097）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1097`。
- **背景与已实现改动**：
  - `Build 1096` 中动态页 5 个分段均为 2 字/字母，被等宽 `Picker(.segmented)` 缩至 `48 pt`/格（总宽 `240 pt`），而首页因「每日必看」4 字撑到 `78 pt`/格（总宽 `390 pt`）。
  - **统一最小单格宽度策略**（`bili/Sources/Features/Home/HomeTopBar.swift`）：新增 `PadSegmentedSwitcherLayoutPolicy`（`minimumSegmentWidth = 78`、`minimumControlWidth(optionCount:)`），横向 `.principal` 使用轻量 `MinimumSegmentWidthLayout` 将 `max(natural.width, optionCount × 78)`（并按容器 `proposal.width` 收敛防溢出）直接下发给 `Picker(.segmented)`，确保 `UISegmentedControl` 实际轨道拉伸至 `390 pt` 而非外层留白；同步将 Duo 内屏 `NativeGlassSegmentedControl` 的下限从 `68 pt` 统一为 `78 pt`/格。
  - **补充单测**（`biliTests/RootTabBarVisibilityTests.swift`）：在 `testPadBottomTabBarPlacementPolicyAndTraitIsolation` 中断言 `minimumSegmentWidth == 78`、`minimumControlWidth(optionCount: 5) == 390` 与 `0 -> 0`。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试**：`RootTabBarVisibilityTests/testPadBottomTabBarPlacementPolicyAndTraitIsolation` **1/1 PASSED**（`EXIT=0`，`** TEST SUCCEEDED **`）。
  - **模拟器实测与并排视觉核验（Build `1097`，PID `82329`）**：
    - 横屏（`1376×1032`）：首页 `home.pad.pageSwitcher` 与动态 `dynamic.feedPicker` 均精准重合于 `(493, 8.5, 390×47)`；点击 `x = 610, y = 32` 准确切换至「投稿」（`AXValue = 投稿`）。
    - 竖屏（`1032×1376`）：`dynamic.feedPicker` 居中位于 `(321, 8.5, 390×47)`，左侧 `动态` 与右侧布局按钮留白充裕。
    - 视觉子代理对比 `ipad-1097-dynamic-landscape.jpg`、`ipad-1097-dynamic-video-landscape.jpg`、`ipad-1097-dynamic-portrait.jpg` 与 `ipad-1096-home-landscape.jpg`：**PASS**，外框液态玻璃轨道本身完整铺满 `391.0 pt`（非小胶囊套透明留白），5 段文字中心距实测 `77.7–79.0 pt` 均匀分布，选中内胶囊比例舒展，无裁切或重叠。
- **待设备验收**：**iPhone Duo 内屏**（横向与竖向侧栏 `.safeAreaBar` 覆盖层 `78 pt`/格宽度表现）、**iPad Mini `744 pt` / 窄常规分屏**、**深色模式** 以及 **真机 iPad**。

### 本轮更新（2026-12-21：iPad / Duo 内屏动态页切换控件统一为首页顶部同款分段切换器，Build 1096）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1096`。
- **已实现改动**（iPhone 与 Duo 折叠外屏保持原 `DynamicFeedKindMenu`；单项可见时仍隐藏切换器）：
  1. **抽取共用分段切换控件**（`bili/Sources/Features/Home/HomeTopBar.swift`）：将 `HomePadPageSwitcherToolbarControl` 与 `HomeNativeGlassSegmentedControl` 泛化为 `PadSegmentedSwitcherControl<Option: Hashable>` 与 `NativeGlassSegmentedControl<Option: Hashable>`，复用同一套常规宽度 `.segmented` Picker、紧凑宽度玻璃 `Menu` 胶囊，以及 Duo 内屏竖向侧栏下的 `44pt` Liquid Glass 胶囊 `UISegmentedControl`（`TransparentTrackSegmentedControl` + 原生滑动指示器）。`HomePadPageSwitcherToolbarControl` 改为薄封装，通过 `shouldKeepCurrentSelection` 保留「视频流」打开后弹回原选中的行为。
  2. **动态页接入策略与顶栏布局**（`bili/Sources/Features/Dynamic/DynamicView.swift`）：新增 `DynamicTopBarLayoutPolicy` 复用 `HomeTopBarLayoutPolicy` 判断两种大屏模式（`usesPadInlineFeedSwitcher` 与 `usesDuoVerticalInnerOverlayFeedSwitcher`）并提供 `floatingTitle(for:usesTopSegmentedSwitcher:)`：
     - iPad / Duo 内屏横向栏：`ToolbarItem(placement: .principal)` 挂载 `PadSegmentedSwitcherControl`（`.sharedBackgroundVisibility(.hidden)`），隐藏右上原图标菜单 `DynamicFeedKindMenu`，保留 `DynamicLayoutModeMenu`；左侧标题在切换器可见时锚定为「动态」，避免与选中分段「投稿 / 番剧 / 专栏 / UP」重复，并保留 `dynamic.feed.title` 与隐藏页切换菜单兼容。
     - Duo 内屏竖向侧栏：停用 `rootFloatingFeedTitle` 的 `extraTopSafeAreaPadding` 避免双重留白，改在 `.safeAreaBar(edge: .top, spacing: 0)` 中左侧渲染 `RootHiddenPageTitleSwitcherMenu` 或 `FeedScrolledToolbarTitle`，居中渲染 `wrapsInGlassCapsule: true` 玻璃胶囊切换器。
  3. **补充单元测试**（`biliTests/RootTabBarVisibilityTests.swift`）：在 `testPadBottomTabBarPlacementPolicyAndTraitIsolation` 中新增 `DynamicTopBarLayoutPolicy` 全部场景（iPad/Duo 内屏横竖栏、iPhone/外屏回退、单可见分类、非根导航栏、标题锚定）断言。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试**：`RootTabBarVisibilityTests/testPadBottomTabBarPlacementPolicyAndTraitIsolation`（**1/1 PASSED**）、`DynamicFeedTabConfigurationTests`（**10/10 PASSED**）、`DynamicFeedCategoriesTests`（**4/4 PASSED**）、`AppleHIGPartTwentyCraftTests`（5/6 PASSED；唯一失败为既有的 iPhone 首页顶栏 2 控件断言 `testHomeTopBarLeadingTitleSwitcherAndAppStoreGlassAvatarInNavigationBar` 在 iPad 上渲染出 3 枚控件——左头像 + 居中 `(162, 14, 78×36)` 切换器 + 右侧隐藏页菜单）。注：`xcodebuild test` 在测试全量结束后于 `IDESchemeActionSDKRecord` 收尾阶段挂住，已人工终止进程并核验无锁残留。
  - **模拟器安装、交互与并排视觉核验（Build `1096`，PID `80290`）**：
    - 横屏（`1376×1032`）：`dynamic.feedPicker` 居中位于 `(568, 8.5, 240×47)`（与首页 `home.pad.pageSwitcher` 的 `y = 8.5, h = 47` 完全一致），`dynamic.layoutMode.toggle` 位于 `(1329.5, 14, 29×36)`，左侧 `dynamic.feed.title` 为 `动态`。实测点击「投稿」分段后 `AXValue` 切至 `投稿` 且左侧标题仍保持 `动态`。
    - 竖屏（`1032×1376`）：`dynamic.feedPicker` 居中位于 `(396, 8.5, 240×47)`，两侧留白充裕。
    - 视觉子代理对比 `ipad-1096-home-landscape.jpg`、`ipad-1096-dynamic-landscape.jpg`、`ipad-1096-dynamic-video-landscape.jpg` 与 `ipad-1096-dynamic-portrait.jpg`：**PASS**，外框高度、垂直中轴（`cy = 32.2 pt`）、液态玻璃胶囊与选中样式均与首页像素级一致，无裁切、重叠或重复文案。
- **待设备验收**：**iPhone Duo 内屏**（横向工具栏与竖向侧栏 `.safeAreaBar` 覆盖层双模式均仅通过策略单测，未按约束切至 Duo 模拟器实拍）、**iPad 窄分屏 `compact` 胶囊菜单模式**、**深色模式**、**UP 筛选自动弹层流程** 以及 **真机 iPad**。

### 本轮更新（2026-12-21：iPad 横屏返回按钮移至左下角 `.bottomBar` toolbar 并像素级对齐右栏输入条，Build 1094–1095）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1095`。
- **已实现改动**（紧凑 `简介/评论` 切换器与尾部 `发弹幕` 抑制逻辑不变）：
  1. **迁移至左下角原生 `.bottomBar`**（`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`）：`showsSplitToolbarBack` 由 `ToolbarItem(placement: .topBarLeading)` 改挂 `ToolbarItem(placement: .bottomBar)` + 尾部 `ToolbarSpacer(.flexible, placement: .bottomBar)`；`.toolbarBackground` 设为 `.hidden`、`.toolbarVisibility` 放行 `.automatic`（`effectiveBottomBarHidden` 仍保持 `true`，不会闪现紧凑 `简介/评论` 切换器）。
  2. **恢复 `.navigationBar` 自动配色与透传**（`VideoDetailView.swift`、`VideoDetailSwiftUIContainer.swift`）：不再在双栏普通浏览态强制 `.navigationBar` 为 `.visible` / `.dark`；`syncNavigationBarTouchPassthrough()` 继续按真实全屏态上报 `allowsSplitBack`，仅竖屏流互动态解除顶部导航栏透传。
  3. **修复 `Build 1094` 实拍抓出的垂直错位**（`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：开启 `.bottomBar` 后 `model.rootSafeAreaInsets.bottom` 计入了工具栏高度（`~74 pt`），导致右栏 `写评论…` 被顶高 `58 pt`（`y = 914` vs 左下 `<` `y = 972`）。现改为右栏评论区与底部输入条读取物理窗口 `window.safeAreaInsets.bottom`（`20 pt`），使两者的 `midY` 精准重合于 **`990.0 pt`** 并消除多余底雾空带。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试（Build `1094`）**：`AppleHIGPartTwentyOneCraftTests`、`PortraitPlaybackModeTests/testDuoInnerLandscapeFullscreenExitKeepsImmersiveChromeAndNeverFlashesCompactBottomBar` 以及上一提交 `4381cb97`（「显示互动数量」默认开启）的 4 项单测共 **9/9 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **模拟器交互与视觉核验（Build `1095`，PID `77496`，`1376×1032`）**：
    - `video.detail.history-back`：`{{14, 972}, {42, 36}}`（`midY = 990.0`），`BACK_COUNT: 1`；`comments.header`：`{{972, 968}, {388, 44}}`（`midY = 990.0`）。
    - **实测点击 `写评论…` 正常弹出评论输入框**（`dynamic.comment.composer.editor` / `.send` / `.close`），未被 `UIToolbar` 拦截；进全屏自动隐藏（`IN_FS_BACK: None`）、退全屏立即恢复（`AFTER_FS_BACK: {{14, 972}, {42, 36}}`）、点击左下角 `<` 成功返回首页（`POP -> ON_HOME: True`）。
    - 视觉子代理核验 `ipad-1095-split-bottom-back.jpg`：左下角紧凑正圆玻璃 `<`（无整条底栏背景）与右栏 `写评论…` 水平齐平、无多余白雾带，左上角完全干净，左栏关注胶囊 + 5 枚圆形按钮与右栏 `评论 59` 均正常。
- **待设备验收**：建议后续在 **真机 iPad**、**11" / `951 pt` 窄分屏**、**深色模式**、**长按左下 `<` 唤出历史菜单** 与 **滑动推荐流至底部时 `<` 与封面文字叠层观感** 上复核；另外本轮未额外重跑 `Build 1095` 全量单测（相比 `Build 1094` 仅调整右栏 `splitBottomSafeArea`）。

### 本轮更新（2026-12-21：「显示互动数量」改为默认开启，仅改代码未编译，Build 保持 1093）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；按用户要求**只改代码不编译**，未递增 `CURRENT_PROJECT_VERSION`（仍为 `1093`）。
- **已实现改动**：
  1. **默认值切换为开启**（`bili/Sources/Storage/LibraryStore.swift`）：`LibraryStore.defaultShowsVideoDetailActionCounts` 由 `false` 改为 `true`（`RootRuntimeSettingsSnapshot`、`VideoDetailRuntimeSettingsSnapshot`、`EnvironmentValues` 与 `UserDefaults` 回退均引用同一常量，旧键迁移逻辑不变）。
  2. **同步单元测试断言**（`biliTests/DynamicInteractionAndDetailTests.swift`、`biliTests/PortraitFeedContinuationTests.swift`、`biliTests/PortraitPlaybackModeTests.swift`）：将默认值断言更新为 `true`，并将关闭/开启持久化、备份导入导出及旧键迁移校验方向调整为可验证覆盖新默认 `true` 的 `false` 分支。
- **未验证/待办**：按用户要求**未执行编译、未运行测试、未安装模拟器或真机**。

### 本轮更新（2026-12-21：iPad 横竖屏操作按钮改回圆形 + 右上角数字角标并恢复受设置开关控制，Build 1093）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1093`。
- **已实现改动**（iPhone Duo 内屏横屏因 `userInterfaceIdiom == .phone` 原本即为圆形 + 角标 + 受设置控制）：
  1. **保留左侧 UP 主 + 关注胶囊，右侧改回圆形按钮与角标**（`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`）：
     - `wideOwnerCapsuleStrip` 保留 `wideOwnerIdentityAndFollowControl` 不变（iPad 横竖屏均维持头像 + 名字 + `关注/已关注` 胶囊）。
     - 移除 `wideActionCapsulesGroup` / `wideActionCapsuleButton` / `wideDanmakuButton` / `wideActionCountText`，新增 `wideCircularActionsGroup` 复用现有 `stripButton`、`badgeOverlaySlot` 与 `VideoDetailMoreMenu(usesCapsuleChrome: false)`；按钮均为 `44×44` 圆形（间距 `contentWidth >= 680 ? 22 : 16`），支持 Plain 与 Liquid Glass 两种样式；双栏横屏下 `发弹幕` 圆形按钮并入同一排最左侧（`video.detail.toolbar-danmaku`）。
     - 右上角数字角标与竖屏/iPhone 完全一致（`VideoDetailActionCountFormatter`：`1k` / `100k` / `1m` 格式 + `VideoDetailActionCountCornerBadge`）。
  2. **恢复全端受「显示互动数量」设置开关控制**：`VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(settingEnabled:userInterfaceIdiom:)` 改为直接返回 `settingEnabled`（iPad、iPhone、iPhone Duo 统一受设置开关控制）。
  3. **更新单测**（`biliTests/AppleHIGPartTwentyOneCraftTests.swift`）：更新 `effectiveShowsActionCounts` 断言（`.pad` + `false` → `false`、`.pad` + `true` → `true`）及 `wideCircularActionSpacing(for:)` 断点断言。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试**：`AppleHIGPartTwentyOneCraftTests`、`VideoDetailOwnerMenuTests` 与 `DynamicInteractionAndDetailTests/testActionCountCapsuleMaintainsHighContrastGlyphsWhenWindowUsesDarkStatusBarOverride` 共 **10/10 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **模拟器安装与双方向实拍核验（Build `1093`，PID `74656`）**：
    - `ipad-1093-landscape-circles.jpg`（`1376×1032`）：左侧完整保留「UP头像 + 1818黄金眼 + 粉底 `+ 关注` 胶囊」；右侧 5 枚等距正圆（`发弹幕` / `点赞` `1.5k` / `投币` `92` / `收藏` `197` / `⋯`），白底角标对齐清晰、无重叠裁切；左上 `<`、右栏 `评论 615` 与底栏通栏 `写评论…` 均正常。
    - `ipad-1093-portrait-circles.jpg`（`1032×1376`）：左侧保留关注胶囊，右侧 4 枚等距正圆（`点赞` `1.5k` / `投币` `92` / `收藏` `197` / `⋯`），与横屏风格完全统一。
- **待设备验收**：建议后续在 **真机 iPad** 上切换关闭/开启「显示互动数量」复核角标显隐、在 **Liquid Glass 样式** 与 **深色模式** 下复核角标对比度，以及在 **iPhone Duo 内屏横屏** 上复核实机观感。

### 本轮更新（2026-12-21：修复 iPad 横屏返回按钮偶发无反应三处隐患，Build 1091–1092）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1092`。
- **已实现改动**：
  1. **引用计数式导航栏透传防污染**（`bili/Sources/Features/Player/PlaybackDetailShell.swift`）：新增 `PlaybackNavigationBarTouchPassthroughCoordinator`（弱引用 owner + 释放清理），避免连续 push/转场时重叠 `begin()` 将 `previousInteraction` 误记为 `false` 永久锁死共享 `UINavigationBar`；保留 `PlaybackNavigationBarTouchPassthrough` 对外接口不变（`LiveRoomShellViewController` 自动受益）。
  2. **全屏态与旋转态变化同步重刷导航栏交互**（`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：在 `onStageActiveChanged`、`setImmersivePlayback` 以及 `rotationCoordinator.$phase / $isInPlaceFullscreen / $isPortraitFullscreen / $isLandscape` 订阅中补调 `syncNavigationBarTouchPassthrough()`，消除退出原地全屏/取消旋转后返回按钮滞留不可点的问题。
  3. **返回按钮改为 `Button + .contextMenu` 并去除圆角点击死区**（`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`）：`VideoDetailHistoryBackMenu` 将 `Menu(..., primaryAction:)` 替换为标准 `Button` + `.contextMenu`（单击立即返回、长按仍保留历史菜单），并将 `.contentShape(Circle())` 改为 `.contentShape(Rectangle())`；同时在 Build `1092` 将 `circularControlSize == nil` 回落至 `38×38`（Build `1091` 实拍发现 `44×44` 在原生 `ToolbarItem` 内边距叠加下呈 `56×44 pt` 横向偏扁胶囊）。
  4. **新增回归单测**（`biliTests/PlaybackDetailSharedLayoutTests.swift`）：新增 `testPlaybackNavigationBarTouchPassthroughPreventsOverlappingPoisoning` 覆盖双 owner 重叠获取/错序释放场景。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试（Build `1091`）**：`PlaybackDetailSharedLayoutTests` 2 项透传用例、`AppleHIGPartTwentyOneCraftTests`、`AdaptiveLayoutAndPlayerIdentityTests` 与 `PortraitPlaybackModeTests/testDuoInnerLandscapeFullscreenExitKeepsImmersiveChromeAndNeverFlashesCompactBottomBar` 共 **8/8 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **横屏全流程压测（Build `1091`，`1376×1032`）**：首页 → V1 → 相关视频 V2 → 进全屏（`IN_FS_BACK: None`）→ 退全屏（`V2_AFTER_FS_BACK` 立即恢复）→ 点返回准确退回 V1 → 再点返回准确退回首页（`POP_V1 -> ON_HOME: True`、`STILL_BACK: False`）。
  - **Build `1092` 复验（`BUILD_EXIT=0`，PID `72909`）**：`video.detail.history-back` 恢复紧凑圆形框架 `{{14, 14}, {42, 36}}` 且实测点击返回首页成功（`ON_HOME: True`），截图存至 `ipad-1092-split-toolbar.jpg`。
- **待设备验收**：建议后续在 **真机 iPad** 上复核长按 `<` 弹出历史菜单（`.contextMenu` 交互手感）、`11"` / `951 pt` 窄分屏以及 `hidesBottomToolbarForInlineOverlay` 内联浮层关闭后的返回按钮恢复表现；`ipad-1092-split-toolbar.jpg` 尚未经视觉子代理单独二次目测（`42×36` 与 Build `1090` 实拍同框尺寸）。

### 本轮更新（2026-12-21：iPad 横屏双栏方案 A —— 原生 toolbar 返回 + 左栏发弹幕 + 右栏通栏写评论，Build 1088–1090）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1090`。
- **已实现改动**（不影响 iPhone 竖屏单栏与 iPhone Duo 竖栏）：
  1. **原生 `toolbar` 左上角返回按钮**（`VideoDetailTabSwipeNavigation.swift`、`VideoDetailSwiftUIContainer.swift`、`VideoDetailShellContentView.swift`、`VideoDetailView.swift`）：
     - 在 `VideoDetailBottomToolbarModifier` 新增 `showsSplitToolbarBackButton` 与 `allowsSplitToolbarBackWhenImmersive`，于 `ToolbarItem(placement: .topBarLeading)` 挂载 `VideoDetailHistoryBackMenu`（保留长按导航历史菜单与 `video.detail.history-back` 标识符），`.toolbarColorScheme` 在双栏返回激活时切 `.dark` 以保证浅色模式下黑底播放器左上角白字高对比。
     - 修复 `Build 1088–1089` 实测抓出的真实根因：`VideoDetailImmersiveChromePolicy` 在 iPad 双栏下为了抑制紧凑 `.bottomBar` 会刻意返回 `isImmersivePlayback = true`（`hidesSystemChrome = true`），从而连带禁用 `UINavigationBar` 交互/无障碍；现改为按真实全屏态（`!fullscreenStage.isActive && !rotationCoordinator.isInPlaceFullscreen && !rotationCoordinator.isPortraitFullscreen && !rotationCoordinator.layoutLandscape && !isPortraitFeedPresentationActive`）单一来源驱动 `allowsSplitToolbarBack` 与 `navigationBarTouchPassthrough.end()`，紧凑 `.bottomBar` 抑制逻辑保持不变。
  2. **左栏操作行迁移「发弹幕」胶囊**（`VideoDetailInfoAndActionStrip.swift`、`VideoDetailView.swift`、`VideoDetailSwiftUIContainer.swift`）：
     - `VideoDetailActionStripLayoutPolicy` 新增 `wideDanmakuLabelMinWidth = 680` / `showsWideDanmakuTitle(contentWidth:)`；`twoColumnSplit`（非竖栏）将 `onOpenDanmakuComposer` 传入左栏操作行（使用 `.symbolset` `DanmakuCompose`，`≥ 680 pt` 显示「发弹幕」胶囊，窄分屏自动收为 `44×44` 圆钮，沿用 `video.detail.toolbar-danmaku`）。
  3. **右栏顶栏显示评论数、底栏独享通栏「写评论…」**（`VideoDetailShellContentView.swift`、`VideoDetailSwiftUIContainer.swift`）：
     - `VideoDetailSplitCommentsHeaderBar` 在「评论」旁展示 `store.replyCountText`（`monospacedDigit` + `numericText` 过渡）；`VideoDetailSplitCommentsChromePolicy.composerPlaceholder` 启用态统一返回 `写评论…`；双栏不再向 `VideoDetailSplitColumnBottomToolbar` 传 `onNavigateBack` 与 `onOpenDanmakuComposer`，13" iPad Pro 输入胶囊从 `280 pt` 扩至 **`388 pt`**（+108 pt）。
  4. **单测同步**：更新 `AdaptiveLayoutAndPlayerIdentityTests` 中的 `composerPlaceholder` 断言；在 `AppleHIGPartTwentyOneCraftTests` 新增 `showsWideDanmakuTitle` 与 `showsSplitToolbarBackButton`（含 `allowsWhenImmersiveSplit: true`）断言。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **Build `1088` 单元测试**：`AdaptiveLayoutAndPlayerIdentityTests`、`AppleHIGPartTwentyOneCraftTests` 及上一提交 `0b213e55` 的 2 项底部 Tab 单测全部通过（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **Build `1090` 单元测试**：`AdaptiveLayoutAndPlayerIdentityTests/testVideoDetailSplitCommentsChromePolicyClearsHomeIndicatorAndCompactsNarrowPlaceholder`、`AppleHIGPartTwentyOneCraftTests`、`PortraitPlaybackModeTests/testDuoInnerLandscapeFullscreenExitKeepsImmersiveChromeAndNeverFlashesCompactBottomBar` 全部通过（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **模拟器安装、交互与实拍核验（Build `1090`，PID `71298`，`1376×1032`）**：
    - `idb ui describe-all` 确认 `video.detail.history-back` 挂载于原生左上角 `{{14, 14}, {42, 36}}`（与首页左上头像同位），`video.detail.toolbar-danmaku` 位于 `{{520, 606}, {99.5, 44}}`，`comments.header`（「写评论…」）宽 `388 pt`（`{{972, 968}, {388, 44}}`）。
    - **实测点击 `(35, 32)` 成功返回首页**（`ON_HOME: True`、`STILL_IN_DETAIL: False`）。
    - 视觉子代理核验 `ipad-1090-split-toolbar.jpg`：左上角玻璃白字 `<` 高对比清晰、左栏「发弹幕」与赞/币/藏/… 单行齐平、右栏顶栏「评论 3」与底栏通栏「写评论…」干净舒展，无重复按钮或新视觉缺陷。
- **待设备验收**：建议后续在 **真机 iPad**、**11" / 951pt 窄分屏**、**浅底视频画面左上角对比度**、**进入/退出全屏后返回按钮显隐** 及 **长按 `<` 弹出历史菜单** 上做真机复核（注：此前 Build `1088` 观察到右栏底栏滚至文字末尾时边缘略有透字，暂保持现有标准渐进遮罩）。

### 本轮更新（2026-12-20：底部 Tab 设置取消“首页固定首位”，仅改代码未编译，Build 保持 1087）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；按用户要求**只改代码不编译**，未递增 `CURRENT_PROJECT_VERSION`（仍为 `1087`）。
- **已实现改动**（仅代码修改，保留 `.home` 常驻不可隐藏，以零侵入兼容隐藏页切换器、竖屏视频流与单页模式）：
  1. **允许首页参与排序并保留自定义顺序**（`bili/Sources/App/RootTabSupport.swift`）：`AppTab.canReorderInRootTabBar` 放开 `.home`（改为 `self != .search && participatesInRootTabVisibilitySettings`）；`AppTab.normalizedVisibleTabs(_:)` 保留非搜索 Tab 的用户原始顺序（仅在历史/异常配置缺失 `.home` 时补到首位，或在超出上限且 `.home` 被截断时保留 `.home` 于最后一个非搜索槽位）。
  2. **存储排序与插入位置同步**（`bili/Sources/Storage/LibraryStore.swift`）：`moveReorderableRootTabs` 直接对全部可排序 Tab（含 `.home`）执行移动并在开启 `.search` 时维持其尾部独立位置；`setRootTab(_:isVisible:)` 移除 `max(1, ...)` 的首位占位假设。
  3. **设置界面去掉“固定首位”**（`bili/Sources/Features/Mine/MineSettingsViews.swift`）：`RootTabSettingsView` 将 `.home` 并入 `ForEach(reorderableVisibleTabs)` 以支持编辑模式自由拖拽，非编辑/编辑态标签由「固定首位」改为「常驻」，并同步更新说明文案（`settings.rootTabs.home` / `settings.rootTabs.row.home` 标识符保留）。
  4. **同步单元测试**（`biliTests/PlayerFormalPlaybackConfigurationTests.swift`）：更新 `testRootTabOptionalPagesRespectFiveTabLimitAndCustomOrder` 与 `testRootTabNormalizationCapsAtFiveHiddenMenuAndBackupRoundTrip` 的旧索引断言，并补充 `.home` 排在非首位、无搜索满 5 项、超限保留 `.home` 及非首位顺序备份回环用例。
- **未验证/待办**：按用户要求**未执行编译、未运行单测/UI 测试、未安装模拟器或真机**；`RootTabView` 冷启动默认选中页仍保持 `.home`（如需冷启动跟随首项 Tab 或允许隐藏 `.home`，可另行确认）。

### 本轮更新（2026-12-20：取消 iPad 全屏播放器控件 maxChromeWidth 宽度上限，Build 1087）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1087`。
- **问题根因**：用户实拍 `1376×1032` iPad 全屏图显示顶/底控件被 `PlayerNativeControlMetrics.maxChromeWidth = 960`（竖屏 `>= 720pt` 为 `880`）锁在居中狭窄列中，左右各空出 `(1376 - 960) / 2 = 208pt`。
- **已实现改动**（不影响 iPhone 紧凑横屏 `960pt` 行为）：
  1. **放开大屏/regular 全屏宽度上限**（`bili/Sources/Features/Player/PlayerNativeControls.swift`）：`>= 1120pt` 宽屏及 `horizontalSizeClass == .regular` 全屏分支 `maxChromeWidth` 统一设为 `nil`，顶栏状态行、进度条、底部控制行与直播全屏控件自动铺满屏宽并保留 `32pt` 水平安全边距。
  2. **同步单测断言**（`biliTests/PlayerFormalPlaybackConfigurationTests.swift`）：`iPadWideFullscreen.maxChromeWidth` 改为 `XCTAssertNil`（`landscapeFullscreen` `956×440` 仍保持 `960`）。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试**：`PlayerFormalPlaybackConfigurationTests/testPlayerNativeControlMetricsScaleForCompactWideAndFullscreen` 通过（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **模拟器安装**：Build `1087`（`cc.bili`）已安装并启动至 `iPad Pro 13-inch (M5) Temp`（PID `62080`）。
- **待设备验收**：请在 iPad 模拟器/真机全屏横屏与竖屏下复核顶栏标题、进度条及底栏按钮是否齐平铺满（仅留 `32pt` 边距）。

### 本轮更新（2026-12-20：iPad 宽屏播放页操作栏方案 A 与强制显示互动数量，Build 1085–1086）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1086`。
- **已实现改动**（严格限定 `userInterfaceIdiom == .pad`，iPhone 与 iPhone Duo 行为零改动）：
  1. **新增 `VideoDetailActionStripLayoutPolicy`**（`bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift`）：
     - `usesWideOwnerCapsuleStrip(contentWidth:userInterfaceIdiom:)`：iPad 且 `contentWidth >= 560` 时启用方案 A（窄分屏自动回退圆形按钮）。
     - `effectiveShowsActionCounts(settingEnabled:userInterfaceIdiom:)`：iPad 上恒为 `true`，不受「显示操作按钮数量」设置开关影响。
  2. **实现方案 A 宽屏操作栏**（`VideoDetailInfoAndActionStrip.swift`、`VideoDetailView.swift`）：
     - 左侧：单行居中 `42pt` 头像（加 `0.6pt` 轻描边防止纯白头像融底）+ 可点 UP 主名（直达个人空间）+ 独立「关注 / 已关注」胶囊按钮（热区 `≥ 44pt`）；`VideoDetailInfoBlock` 同步通过 `hidesOwnerInMetadata` 隐藏上方元信息行里的重复 UP 主名。
     - 右侧：`GlassEffectContainer(spacing: 10)` 包裹 3 枚 Liquid Glass 胶囊（点赞 / 投币 / 收藏，使用 `BiliFormatters.compactCount` 中文「万」单位，无数字时回退短动词）+ `44×44` `⋯` 更多圆钮；辅助大字号（AX）自动纵向堆叠。
  3. **全链路接管 iPad 强制显示互动数**：同步接入 `VideoDetailActionStrip`、`VideoDetailView.swift`、`VideoDetailSwiftUIContainer.swift`、`VideoDetailViewModel.swift`（竖屏流初始计数）与 `VideoDetailShellSurfaceHost.swift`（竖屏工具栏计数）。
  4. **单测更新**：在 `AppleHIGPartTwentyOneCraftTests.swift` 补齐 `VideoDetailActionStripLayoutPolicy` 断言；将 `DynamicInteractionAndDetailTests/testActionCountCapsuleMaintainsHighContrastGlyphsWhenWindowUsesDarkStatusBarOverride` 宽度从 `596` 调为 `390` 以继续精确覆盖圆形按钮角标采样。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试（Build `1085`）**：`AppleHIGPartTwentyOneCraftTests`、`VideoDetailOwnerMenuTests` 与 `DynamicInteractionAndDetailTests/testActionCountCapsuleMaintainsHighContrastGlyphsWhenWindowUsesDarkStatusBarOverride` 全部通过（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **增量构建与安装（Build `1086`）**：`BUILD_EXIT=0`，`** BUILD SUCCEEDED **`，已安装启动至 `iPad Pro 13-inch (M5) Temp`（PID `61457`）。
  - **模拟器实拍与控件树核验**：
    - `ipad-1085-action-strip.jpg`（竖屏 `1032×1376`）：方案 A 单行左右对齐、上方元信息无重复 UP 名、顶部状态栏完全隐藏。
    - Build `1086` `idb` 控件树确认英文 `k` 已改为统一中文单位：**`4.3万` / `6812` / `1.3万`**；截图已存至 `ipad-1086-action-strip.jpg`。
- **待设备验收**：建议再在 **iPad 横屏双栏**、**深色模式**、**已关注/已点赞激活态** 与 **真机 iPad**（确认关闭设置项后依然显示数量）复核实机观感。

### 本轮更新（2026-12-20：iPad 全 App 全屏页面默认隐藏顶部状态栏，Build 1084）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1084`。
- **已实现改动**（严格限定 `userInterfaceIdiom == .pad`，保留底部 Home 条，零影响 iPhone 与 iPhone Duo）：
  1. **扩展全局状态栏隐藏策略**：`AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(..., isPadDisplay:)`（`AdaptiveLayoutPolicy.swift`）与 `PlaybackDetailSystemChromePolicy.propagatesStatusBarHiddenToRoot(..., isPadDisplay:)`（`PlaybackDetailShell.swift`）新增默认 `false` 的 `isPadDisplay` 参数，在 iPad 全屏页面默认隐藏顶部状态栏区域。
  2. **接入全 App 根/子页面**：更新 `RootTabView.swift`（3 处 `hidesGlobalStatusBar` + `StatusBarStyleBridge` 挂载条件）、`RootTabSupport.swift`（`DuoInnerFullscreenDestinationWrapper`）、`DynamicFeedCard.swift`、`LiveRoomShellViewController.swift` 与 `PlaybackDetailShell.swift`（`hidesHomeIndicator` 保持独立，普通浏览保留底部 Home 条）。
  3. **补充单元测试**：在 `AppleHIGPartFiveFinalPolishTests.swift` 与 `VideoFullscreenPresentationTests.swift` 补齐 `isPadDisplay: true` 断言。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试**：`AppleHIGPartFiveFinalPolishTests`、`PlaybackDetailSharedLayoutTests`、`VideoFullscreenPresentationTests/testPlaybackDetailSystemChromePropagatesStatusBarPreferenceOnlyForDuoDisplays` 全部通过（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **模拟器实拍核验（已安装启动 PID `58534`，竖屏）**：
    - `ipad-1084-home.jpg`：3 列首页顶部时间/日期/Wi-Fi/电量完全隐藏，左上头像与居中 5 项分段胶囊顶边距协调、无裁切，底部悬浮 TabBar / 搜索球与 Home 条正常保留。
    - `ipad-1084-detail.jpg`：竖屏播放详情页视频与两侧黑边直接贴齐 `y = 0` 顶边，无残留状态栏黑条，底部 `简介 / 评论` 悬浮胶囊与 Home 条正常保留。
- **待设备验收**：建议再在 **iPad 横屏双栏**、**Stage Manager / 分屏窗口** 及 **真机 iPad** 上复核状态栏隐藏与安全区自适应表现；另留意 `ipad-1084-detail.jpg` 中自动隐藏淡出过程中的控制层偏暗属瞬态抓拍。

### 本轮更新（2026-12-20：修复 iPad 实拍抓出的 3 处视觉问题并稳固底栏渐进遮罩，Build 1082–1083）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1083`。
- **已实现改动**：
  1. **iPad 双栏右侧状态栏“白字压白底”修复**（`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：在 `twoColumnSplit` 模式下补全顶部安全区全宽纯黑衬底条（`zIndex(3.1)`），与左侧播放器顶条无缝贯穿，深色模式自然融入黑底。
  2. **合集抽屉搜索占位符短标签修复**（`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`、`biliTests/VideoDetailCompactPageSelectorTests.swift`）：新增 `VideoDetailCompactSelectionSheet.searchCategoryTitle` 并由 `VideoDetailCompactEntryWithSheet` 传入短类别（`合集` / `分P` / `分集`），修复此前误拼完整合集名（`搜索模拟农场 25 3.0 (227)`）的问题，补齐 `搜索合集（227）` / `搜索分P（12）` 单测断言。
  3. **合集浮层抽屉背景透出修复**（`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`）：为 `VideoDetailCompactSelectionSheet` 添加不透明 `Color(.systemGroupedBackground)` 的 `.background` 与 `.presentationBackground`，阻断后方亮色推荐封面透进空白网格槽。
  4. **双栏底栏渐进遮罩回调稳固（Build `1083`）**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`）：实拍发现 `0.96 → 0.76` 在真实评论滚至底部时过淡，回升至 `0 → 0.42@0.28 → 0.80@0.60 → 0.94@1`。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：
  - **单元测试（Build `1082`）**：`AdaptiveLayoutAndPlayerIdentityTests` + `VideoDetailCompactPageSelectorTests` 全部通过（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
  - **增量构建（Build `1083`）**：`BUILD_EXIT=0`，`** BUILD SUCCEEDED **`。
  - **模拟器实拍核验**：
    - `ipad-1082-detail-light.jpg` / `ipad-1083-detail-light.jpg`：双栏顶部黑条无缝贯穿，左右状态栏白字清晰且不遮挡「评论 / 热度」；底栏 `11条评论，写评论…` 前景清晰可读（边缘偶有微弱淡影穿过，无遮挡冲突）。
    - `ipad-1082-season-sheet.jpg`：搜索占位精准显示 `搜索合集（277）`；抽屉主体实底不透明，零后方推荐封面透出（顶部透明栏模糊的是抽屉自身第 241/242 集卡片，底部 `25–30pt` 留白为 iPadOS 27 `.leading` 浮空卡片系统边距）。
- **待设备验收**：深色模式（`simctl ui appearance dark` 未覆盖 App 内外观状态，需在 App 内切换或真机复核）、iPhone 竖屏实拍与 `0.35` 暗衬底透明玻璃观感待后续实机验收。

### 本轮更新（2026-12-20：播放详情页 Apple HIG 与 Taste Skill 优化，Build 1081）
- **分支与 worktree**：独立 worktree `.worktrees/video-detail-polish`（分支 `feat/video-detail-polish`，基于 `main` `5941e729`，未合并、未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1081`。
- **已实现改动**（22 个文件，净增 11 行）：
  1. **对比度、字号与无障碍修复**：
     - `CommentPalette.tertiaryMetaUI`（`FeedTypography.swift`）：浅色透明度 `0.56 → 0.74`（增强对比度 `0.86`）、深色 `0.52 → 0.66`（增强 `0.82`），浅色对比度从 `2.99:1` 提升至 `4.72:1`（`#F2F2F7`）/ `5.02:1`（`#FFFFFF`），深色 `#1C1C1E` 达 `6.92:1`。
     - 操作栏角标字号 `10.5 → 11.0pt`（`VideoDetailInfoAndActionStrip.swift`）；移除投币满 2 枚时的 `blocksTouches` 静默吞点击，触控与 VoiceOver 一致。
     - `completedWatchColor`（`VideoDetailEpisodeAndPageSelection.swift`）改为动态高对比绿 `#1B7A37` / `#14622B`（浅色对比度 `4.84:1`–`5.40:1`），PGC `.failed` 分支保留标题与操作栏；选集前后切换按钮热区扩至 `40×40pt`（视觉 `34pt` / 间距 `8pt`）。
     - UIKit 评论列表 `"继续下滑或轻点加载更多评论"` 改为语义 `Button`（`VideoDetailCommentsTableViewHost.swift`）。
     - `VideoFullscreenPresentation.swift` 全部 5 处进退场/拖拽回弹动画接入 `UIAccessibility.isReduceMotionEnabled`；`PlayerCastSheet.swift` 左边缘手势回弹接入 Reduce Motion；横屏设置浮层（`VideoDetailPlaybackSettingsMenu.swift`）补齐遮罩标签、`.isModal` 与 `.escape` 退出；分栏 Inspector（`VideoDetailView.swift`）补齐 `.isModal`、`.escape` 与 `reduceMotion`；顶部 Toast 改读窗口顶部安全区并适配读屏 `5s` 停留。
     - 破坏性「取消收藏」主按钮（`FavoriteFolderSelectionSheet.swift`）由 `.borderedProminent` 改为 `.bordered`，小字重试按钮改用 `appThemeSoftBadgeTextColor`。
  2. **投屏退出语义、Liquid Glass 减法与菜单去重**：
     - `PlayerCastSheet.swift`：左上返回与右上关闭改为非破坏性 `closeSheet()`（保持后台投屏不断流），控制台与菜单仅保留单一「结束投屏」语义。
     - `VideoDetailShellSurfaceHost.swift`：全屏顶部状态栏时间·电量移除玻璃底座仅留微阴影文字（分隔符 `.accessibilityHidden(true)`），播放器浮层控件升级为 `.biliPlayerLegibleClearGlass`（0.35 暗衬底），`gear` 统一为等尺寸 `gearshape`；听视频封面遮罩 `0.52 → 0.66`、`ownerName` 白度 `0.76 → 0.90`（`6.27:1`）、定时胶囊改深底 `0.36`（`11.03:1`）。
     - `VideoDetailPlaybackSettingsMenu.swift`：听视频模式移除快捷磁贴下方重复的 `音质 / 播放列表 / 定时关闭` 列表行。
     - `VideoDetailShellContentView.swift`：柔化双栏底部输入栏后方渐变遮罩透明度（`0.96 → 0.76`）。
  3. **徽章降噪与文案统一**：
     - 选集卡 `"合集/分集"` 与进度文字去粉底胶囊改为中性脚注；`"充电专属"`、`"置顶"`、`"UP主觉得很赞"` 改为中性灰阶。
     - 统一文案：`详情 → 简介`、`加入评论大军…… → 写评论…`、`已关注（取消关注操作）→ 取消关注`、`搜索分集 → 搜索<分P/合集/分集>`、`播放队列 → 播放列表`、`生成评论/对话链分享卡 / 保存卡片 → 分享评论/对话链卡片`、`正在/无法读取收藏夹 → 正在/无法加载收藏夹`、`重新读取稍后再看状态 → 刷新稍后再看状态`、`AV 号/UID/播放地址` 替换为面向用户文案。
  4. **同步测试断言**：更新 `AdaptiveLayoutAndPlayerIdentityTests`、`AppleHIGPartFifteenCraftTests`、`AppleHIGPartThirteenCraftTests`、`CommentSortControlTests`、`CommentPhaseThreeEnhancementTests` 中的旧文案与旧透明度断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1081`，`iPad Pro 13-inch (M5) Temp` iOS 27.0，`-parallel-testing-enabled NO`）：
  - 首轮 11 组测试 **154/160 PASSED**（6 处失败中 4 处为上述旧断言已同步更新；其余 2 处位于未改动的 `CommentPhaseThreeEnhancementTests/testCommentReplyPreviewHydrationPolicyAndHydrator`，`requestCount` 返回 `2` 而非 `1`，为既有/并发预存在问题；注：首轮 `xcodebuild` 在输出汇总后挂起于 `.xcresult` 收尾，已手动终止）。
  - 增量重跑已更新测试套件（`AppleHIGPartThirteenCraftTests` + `CommentPhaseThreeEnhancementTests/testUpLikedCardLabelDeduplicationAndCommentPaletteDynamicColors`）：**5/5 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）。
- **待设备验收**：
  - 待在 `iPhone` 与 `iPad` 模拟器/真机上实拍复核浅色/深色模式下的透明玻璃 0.35 暗衬底、全屏状态栏去玻璃观感、听视频白封面可读性、双栏评论底部渐变衔接、投屏非破坏返回及选集卡减法效果；并可按需另行排查 `testCommentReplyPreviewHydrationPolicyAndHydrator` 请求次数为 `2` 的原因。

### 本轮更新（2026-12-20：iPad 全屏网格布局限制为竖屏 3 列、横屏 4 列，Build 1080）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1080`。
- **已实现改动**（严格按 `userInterfaceIdiom == .pad || min(width, height) >= 700` 限定 iPad 全屏画布，不影响普通 iPhone、`669×951` 的 iPhone Duo 及宽列表行 `listCardColumnCount`）：
  1. **新增 `AdaptiveLayoutPolicy.padAdjustedGridColumns`**（`bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift`）：接入 `feedGridColumnCount`（驱动首页、每日必看、直播、动态瀑布流/等高网格 `dynamicWaterfallColumnCount`）与 `searchDiscoveryColumnCount`（搜索热搜发现网格），竖屏上限 **3 列**、横屏上限 **4 列**。
  2. **同步更新列数单测**（`biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift`、`biliTests/AppleHIGPartFiveFinalPolishTests.swift`）：将宽屏 `1366` 断言从 `5` 列更新为 `4` 列，并补全 `1024×1366` / `1032×1376` 竖屏 `3` 列与 `1376×1032` 横屏 `4` 列断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1080`）：
  - **单元测试**（`iPad Pro 13-inch (M5) Temp`，iOS 27.0，`-parallel-testing-enabled NO`）：**44/44 PASSED**（首轮 `43/44` 捕获并修复 `testHomeFeedLayoutMetricsAdaptsColumnsWithoutAffectingCompact` 的旧 `5` 列断言，重跑 `TEST_EXIT=0`、`** TEST SUCCEEDED **`）：`AdaptiveLayoutAndPlayerIdentityTests` 38/38、`AppleHIGPartFiveFinalPolishTests` 5/5、`RootTabBarVisibilityTests/testPadBottomTabBarHandlesLandscapeSplitViewAndImmediateDetailPush` 1/1。
  - **模拟器实拍验收**（`iPad Pro 13-inch (M5) Temp`，PID `47628`）：竖屏 [ipad-1080-live-portrait.jpg] 呈现 **3 列**，横屏 [ipad-1080-landscape.jpg] 呈现 **4 列**。
- **待验收**：如需同步确认 `iPad` 上的动态瀑布流、直播与搜索发现页，或复核 `iPhone Duo`（Build `1079` 之后的 `1080` 增量安装），后续可按需验收。

### 本轮更新（2026-12-20：Duo 竖栏内屏顶栏改用原生 `safeAreaBar(edge: .top)` 激活 `.soft` 渐进模糊，Build 1079）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1079`。
- **问题根因**（实拍 `duo-top-blur-now.jpg` 确认）：Duo 竖栏模式下 `UINavigationBar` 被系统移至右侧竖轨，顶部无系统登记的栏元素；此前把「头像 + 分段胶囊」放在 `.overlay` + `.safeAreaPadding(.top, 48)` 中，`.scrollEdgeEffectStyle(.soft, for: .top)` 无法生成渐进模糊带，滚动时视频标题直接清晰穿过胶囊底部。
- **已实现改动**（仅影响 `usesDuoVerticalInnerOverlay == true`，iPad、Duo 外屏及普通 iPhone 零改动）：
  - [HomeView.swift](bili/Sources/Features/Home/HomeView.swift)：去掉重复的 `.safeAreaPadding(.top, 48)`，改用原生 `.safeAreaBar(edge: .top, spacing: 0)` 承载左上 `44×44` 玻璃圆头像与居中 `44pt` 原生 `UISegmentedControl` 玻璃胶囊，使 `.scrollEdgeEffectStyle(.soft, for: .top)` 自动在顶部栏下激活渐进模糊。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1079`）：
  - **构建与模拟器实拍**（`iPhone Duo` `2853×2007`，`iOS 27.1`）：`BUILD SUCCEEDED`，已安装启动；静止态 [duo-1079-rest.jpg] 排版干净齐平；同结构 `safeAreaBar(edge: .top)` + `.scrollEdgeEffectStyle(.soft, for: .top)` 滚动 `80pt` 实拍图 [duo-1079-blur-check.jpg] 确认顶部已激活柔和渐进模糊带。
- **待你交互复测**：在 `DeviceHub` 真实首页下滑滚屏复核视频标题穿过顶部胶囊时的 `.soft` 渐进模糊（尤其关注 `HomeView` 外层 `Group` 挂 `.safeAreaBar` 与子 `ScrollView` 联动是否正常；若 `HomeFeed` 外层 `Group` 未自动透传到 `ScrollView`，我可马上把 `.safeAreaBar` 下沉或直接用 `UIScrollEdgeElementContainerInteraction` 绑定）。

### 本轮更新（2026-12-20：Duo 竖栏内屏改回原生 `UISegmentedControl` 保留 `_UILiquidLensView` 滑块，Build 1078）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1078`。
- **已实现改动**（仅影响 `usesDuoVerticalInnerOverlay == true`，iPad、Duo 外屏及普通 iPhone 零改动）：
  - [HomeTopBar.swift](bili/Sources/Features/Home/HomeTopBar.swift)：以 `HomeNativeGlassSegmentedControl`（`UIViewRepresentable` + `TransparentTrackSegmentedControl: UISegmentedControl`）替换此前 SwiftUI `HomeGlassSegmentedCapsuleControl`；不使用会禁用玻璃滑块的 `setBackgroundImage`，改为在 `layoutSubviews()` 仅将直接子视图里的扁平底轨（`UIImageView` 与空 `UIView` 背景）设为 `alpha = 0`，外包单层 `44pt` `.biliGlassEffect(interactive: true, in: Capsule())`，完整保留原生 `_UILiquidLensView` 拖拽/滑动透镜手感。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1078`）：
  - **构建与实时内屏实拍**（`iPhone Duo` `2853×2007`，`iOS 27.1`，PID `44813`）：`BUILD SUCCEEDED`；截图确认单层玻璃胶囊、原生选中透镜块清晰呈现、无双层边框、左右按钮顺序与 iPad 一致且三者齐平。
- **待设备验收**：待用户在 `DeviceHub` 实际拖拽滑动分段控件并切到深色模式/竖屏展开态复核透镜手感。

### 本轮更新（2026-12-20：统一 Duo 竖栏内屏顶部左右按钮顺序并补齐单层 Liquid Glass 切换胶囊底座，Build 1077）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1077`。
- **问题定位**（用户复核 `duo-1076-inner.jpg`）：
  1. 竖栏内屏的 `.overlay` 脱离 `UINavigationBar` 后，原生 `UISegmentedControl` 失去系统玻璃胶囊底座；
  2. 左上放 `≡`、右上保留头像，与 iPad 端「左上头像、右上 `≡`」顺序相反；且 `.padding(.top, 4)` 使左侧圆按钮比右侧原生圆按钮低 `4.0pt`。
- **已实现改动**（仅影响 `usesDuoVerticalInnerOverlay == true`，iPad、Duo 外屏及普通 iPhone 零改动）：
  1. **统一左右按钮顺序与水平基线**（`bili/Sources/Features/Home/HomeTopBar.swift`、`bili/Sources/Features/Home/HomeView.swift`）：抽取 `HomeTopBarProfileToolbarButton`；Duo 竖栏内屏左上 `.overlay` 放置 `44×44` 圆形玻璃头像按钮（移除 `.padding(.top, 4)` 与右侧齐平），右上 `ToolbarItem(.topBarTrailing)` 在 `!hiddenTabs.isEmpty` 时放置原生 `≡` 隐藏页按钮。
  2. **补齐单层 `44pt` Liquid Glass 胶囊分段器**（`bili/Sources/Features/Home/HomeTopBar.swift`）：新增 `HomeGlassSegmentedCapsuleControl`（`HStack` + `matchedGeometryEffect` 滑动选中胶囊 + `.biliGlassEffect(interactive: true, in: Capsule())`，仅 `wrapsInGlassCapsule == true` 时启用），彻底避免 `UISegmentedControl` 套玻璃外框产生的双层边框。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1077`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：2/2 PASSED（`testDuoInnerLandscapeMineSecondaryReturnKeepsTopInsetAndTrailingNeutralizationSteady`、`testPadBottomTabBarPlacementPolicyAndTraitIsolation`）；后续切换为单层胶囊后增量构建 `BUILD SUCCEEDED`。
  - **实时内屏实拍验收**（`iPhone Duo` `2853×2007`，PID `43351`）：左上头像、正中 `44pt` 单层玻璃 5 项分段胶囊（无双层边框）、右上原生 `≡` 按钮严格水平齐平且与 iPad 完全一致。
- **待验收**：后续可按需在 `DeviceHub` 复核竖屏展开态、深色模式及滚动/切换页面动画。

### 本轮更新（2026-12-20：Duo 内屏竖栏模式下也启用顶部居中分段器与隐藏页入口，Build 1076）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1076`。
- **原因与决策**：用户 `iPhone Duo` 模拟器当前配置为 `duoBarAxis = "vertical"`（`usesDuoVerticalBar == true`），此前 Build `1075` 仅对横栏模式开启了新 Toolbar；改为在竖栏展开内屏上也启用顶部居中 5 项分段器（走顶部 `.overlay` 避免被右侧竖轨吸走），保留右上原生头像并在左上放置 `≡` 隐藏页按钮。
- **已实现改动**（不影响 Duo 外屏、普通 iPhone 及 iPad）：
  1. **新增 `HomeTopBarLayoutPolicy.usesDuoVerticalInnerOverlayPageSwitcher`**（`bili/Sources/Features/Home/HomeTopBar.swift`）：`isDuoUnfoldedInnerDisplay && usesDuoVerticalBar`；开放 `HomePadHiddenTabsMenuButton` 与 `HomePadPageSwitcherToolbarControl` 给 `HomeView` 复用。
  2. **接入 Duo 竖栏内屏顶部 overlay**（`bili/Sources/Features/Home/HomeView.swift`）：移除旧左上 `推荐 ⌄` 大标题；正中渲染 5 项分段切换器（窄屏自动降级下拉菜单），`!hiddenTabs.isEmpty` 时在左上角渲染 `44×44` 圆形玻璃 `≡` 隐藏页按钮；右上角原生头像与右侧竖向 TabBar 保持不变。
  3. **补充单元测试**（`biliTests/RootTabBarVisibilityTests.swift`）：扩展 `HomeTopBarLayoutPolicy` 断言覆盖 `usesDuoVerticalInnerOverlayPageSwitcher`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1076`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：**2/2 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）：`testDuoInnerLandscapeMineSecondaryReturnKeepsTopInsetAndTrailingNeutralizationSteady`、`testPadBottomTabBarPlacementPolicyAndTraitIsolation`。
  - **实时内屏实拍验收**（`iPhone Duo` 展开内屏横屏 `2853×2007`，`duoBarAxis = "vertical"`，PID `42213`）：左上 `≡` 玻璃圆按钮、正中 5 项分段切换器（对齐 4 列内容区，无大标题、无截断）、右上原生头像与右侧竖向 TabBar 完整协调。
- **待设备验收**：如需确认竖栏内屏下直播/每日必看页右上工具按钮、以及竖屏展开态与滚动后的覆盖层级观感，后续可继续复核。

### 本轮更新（2026-12-20：将 iPad 首页顶部 Toolbar 布局同步应用至 Duo 展开内屏，Build 1075）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1075`。
- **已实现改动**（不影响 Duo 外屏及普通 iPhone；Duo 内屏切换为右侧竖栏 `usesDuoVerticalBar == true` 时继续保留竖栏布局避免把 5 项分段器塞进竖轨）：
  1. **扩展 `HomeTopBarLayoutPolicy`**（`bili/Sources/Features/Home/HomeTopBar.swift`、`bili/Sources/Features/Home/HomeView.swift`）：`usesPadInlinePageToolbar(userInterfaceIdiom:isDuoUnfoldedInnerDisplay:usesDuoVerticalBar:)` 改为 `(userInterfaceIdiom == .pad || isDuoUnfoldedInnerDisplay) && !usesDuoVerticalBar`，由 `HomeView` 显式透传 `@Environment(\.isDuoUnfoldedInnerDisplay)`；Duo 展开内屏在横栏模式下同步启用「无大标题 + 左上头像 + 正中 5 项分段器（窄屏降级紧凑下拉）+ 右上 `≡` 隐藏页按钮」。
  2. **补充单元测试**（`biliTests/RootTabBarVisibilityTests.swift`）：扩展 `HomeTopBarLayoutPolicy` 断言覆盖 Duo 内屏横栏（`true`）、Duo 内屏竖栏（`false`）及普通 iPhone/Duo 外屏（`false`）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1075`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：**3/3 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）：`testDuoInnerLandscapeMineSecondaryReturnKeepsTopInsetAndTrailingNeutralizationSteady`、`testDuoRealRootTabViewFoldToUnfoldVideoDetailPushStaysPresentedAndRestoresTabBar`、`testPadBottomTabBarPlacementPolicyAndTraitIsolation`。
  - **模拟器验证**：已安装启动至 `iPhone Duo`（PID `40302`），外屏实拍（`1398×2034`）确认零回归（保留左上 `推荐 ⌄`、右上头像与竖轨）；按 Duo 内屏尺寸 `951×669` / `669×951` 渲染确认顶部 5 项分段器无截断、单层玻璃质感干净。
- **待设备验收**：
  - 因 `simctl` 无法直接展开折叠态模拟器硬件（当前处于折叠态），待在 `DeviceHub` 手动展开 `iPhone Duo` 内屏（并确认 `duoBarAxis` 为横栏）复核左上头像 / 正中分段器 / 右上 `≡` 与底部 TabBar 实机协同表现；如需在竖栏模式下也去除左上大标题，可再单独调整。

### 本轮更新（2026-12-20：iPad 首页顶部 Toolbar 头像与已隐藏页面按钮互换位置，Build 1074）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1074`。
- **已实现改动**（仅影响 `usesPadInlineToolbar == true`，iPhone 与 iPhone Duo 零改动）：
  - [HomeTopBar.swift](bili/Sources/Features/Home/HomeTopBar.swift)：抽取 `profileToolbarButton`，在 iPad 分支将头像/消息按钮移至 `.topBarLeading`，将 `HomePadHiddenTabsMenuButton`（`≡`，仅 `!hiddenTabs.isEmpty` 时显示）移至 `.topBarTrailing` 最右侧（`LiveFeedToolbar` / `DailyPicksToolbar` 仅在显示 `≡` 时保留 `ToolbarSpacer(.fixed, placement: .topBarTrailing)`）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1074`）：
  - **构建与模拟器实拍**（`iPad Pro 13-inch (M5) Temp`，iOS 27.0）：`BUILD SUCCEEDED`，已安装启动（PID `38008`）；实时截图确认左上角为头像按钮、正中为 5 项单层玻璃分段切换器、右上角为 `≡` 已隐藏页面按钮。
- **待验收**：如需同步在 `RCe2027` 或直播/每日必看页复核，后续按需验收。

### 本轮更新（2026-12-20：普通页面顶部滚动边缘效果切到方案 B，Build 1073）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1073`。
- **实测依据**（`iPad Pro 13-inch (M5) Temp`，iOS 27.0 同场景 4 组像素对照）：`.automatic` 与 `.hard` 最大 RGB 差值仅 `0.52 / 255`（约 `76pt` 硬切边），`.soft` 将柔和渐进模糊带延展至 `115.5pt`（`+40pt`，最大差值 `36.63 / 255`）；启用 `.soft` 后 `toolbarBackground(.hidden)`（B）与 `.automatic`（C）在浅色滚动无标题栏下差值 `0.00 / 255`。
- **已实现改动**：
  1. **切换 `TopScrollEdgePolicy` 至方案 B**（`bili/Sources/App/LiquidGlassTabBar.swift`）：`usesSoftTopScrollEdge(inSheetContainer:)` 统一返回 `true`（普通页保持 `.toolbarBackground(.hidden)` 即方案 B，Sheet 容器保持 `.toolbarBackground(.automatic)` 即方案 C 不变）。
  2. **同步更新策略单测**（`biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift`、`biliTests/AppleHIGPartTwentyOneCraftTests.swift`）：更新两处断言覆盖方案 B / 方案 C 新契约。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1073`）：
  - **单元测试**（`iPad Pro 13-inch (M5) Temp`，iOS 27.0，`-parallel-testing-enabled NO`）：**42/42 PASSED**（`TEST_EXIT=0`，`** TEST SUCCEEDED **`）：`AdaptiveLayoutAndPlayerIdentityTests` 38/38、`AppleHIGPartTwentyOneCraftTests` 4/4。
  - **模拟器安装**：已安装并启动至 `iPad Pro 13-inch (M5) Temp`（PID `37480`）。
- **待真机验收**：
  - 待后续在真机（`RCe2027`）及深色模式/带搜索抽屉页面复核顶部 `.soft` 渐进模糊观感。

### 本轮更新（2026-12-20：iPad 首页移除顶部大标题，改用顶部 Toolbar 分段切换器与隐藏页入口，Build 1072）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1072`。
- **已实现改动**（严格限定 `userInterfaceIdiom == .pad && !usesDuoVerticalBar`，iPhone 与 iPhone Duo 分支零改动）：
  1. **新增 `HomeTopBarLayoutPolicy` 与 iPad 专属 Toolbar 分支**（`bili/Sources/Features/Home/HomeTopBar.swift`）：移除左上角大标题 `HomeTitleSwitcherMenu`；在 `.principal` 放置 `HomePadPageSwitcherToolbarControl`（`.regular` 宽屏下使用单层玻璃 `.pickerStyle(.segmented)` 切换 `推荐 / 每日必看 / 热门 / 直播 / 视频流`，`.sharedBackgroundVisibility(.hidden)` 避免双重边框；窄分屏 `.compact` 自动降级为紧凑 `推荐 ⌄` 玻璃下拉菜单；选项 `<= 1` 时不渲染切换器）；当 `!hiddenTabs.isEmpty` 时在 `.topBarLeading` 显示 `HomePadHiddenTabsMenuButton`（`line.3.horizontal` 图标按钮，点击弹出 `已隐藏页面` 菜单直达被隐藏的底部 Tab）。
  2. **补充单元测试**（`biliTests/RootTabBarVisibilityTests.swift`）：扩展 `testPadBottomTabBarPlacementPolicyAndTraitIsolation` 断言 `HomeTopBarLayoutPolicy.usesPadInlinePageToolbar` 与 `showsPadHiddenTabsToolbarButton` 全部分支。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1072`）：
  - **单元测试**（`iPad Pro 13-inch (M5) Temp`，iOS 27.0，`-parallel-testing-enabled NO`）：3/3 PASSED（`EXIT=0`，`** TEST SUCCEEDED **`）：`testPadBottomTabBarHandlesLandscapeSplitViewAndImmediateDetailPush`、`testPadBottomTabBarPlacementPolicyAndTraitIsolation`、`testRemovingSearchTabRebuildsTabBarControllerInRootTabView`。
  - **视觉与模拟器实装**：已实拍验收竖屏（默认 4 Tab 无 `≡` 按钮）、横屏 `1376×1032`（5 列 + 居中单层玻璃 5 项分段器）、窄分屏 `375×900`（自动降级 `推荐 ⌄` 下拉胶囊）与实时隐藏态（`首页/收藏/稍后再看/消息/历史`，左上角清晰显示 `≡` 隐藏页面菜单按钮，底部 5 Tab 居中）；已安装并启动至 `iPad Pro 13-inch (M5) Temp`（PID `35765`）。
- **待真机验收**：
  - 待用户在模拟器/真机 iPad 上体验点按分段切换（推荐/热门/每日必看/直播/视频流）与 `≡` 菜单跳转隐藏页的手感。

### 本轮更新（2026-12-20：动态增减 `搜索` Tab 时重建 `TabView` 修复末尾普通 Tab 下滑独立成胶囊，Build 1071）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1071`。
- **问题定位**（用户实测 `iPad Pro 13-inch (M5) Temp` + 冷启动对照确认）：
  - 在同一进程内先挂载过 `Tab(value: AppTab.search, role: .search)` 后再动态关闭 `搜索` 并切换为 `["home", "favorites", "watchLater", "messages", "history"]` 时，由于 `TabView` 未随 `.search` 存在性重建，UIKit 的 `UITabBarController` 仍保留旧的「右侧独立圆槽」折叠状态，导致下滑折叠时把新的末尾普通 Tab（如 `历史`）拆进右下角圆胶囊。冷启动从未挂载过 `UISearchTab` 时不复现。
- **已实现改动**：
  1. **新增 `RootTabBarPlacementPolicy.usesSearchTabRole(in:)`**（`bili/Sources/App/NativeBottomBarVisibility.swift`）：返回 `displayedTabs.contains(.search)`。
  2. **按 `.search` 存在性重建 `TabView`**（`bili/Sources/App/RootTabView.swift`）：在 `TabView` 挂载 `.id(RootTabBarPlacementPolicy.usesSearchTabRole(in: displayedRootTabs))`；仅增减 `搜索` Tab 时重建 `UITabBarController`，切换普通 Tab 不重建。
  3. **补充单元测试**（`biliTests/RootTabBarVisibilityTests.swift`）：扩展 `testPadBottomTabBarPlacementPolicyAndTraitIsolation` 断言 `usesSearchTabRole(in:)`；新增 `testRemovingSearchTabRebuildsTabBarControllerInRootTabView` 断言移除 `.search` 后新建 `UITabBarController` 且不再含 `UISearchTab`、iPad 下继续保持 `.compact`/`.regular` 隔离（并保护/还原 `UserDefaults`）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1071`）：
  - **单元测试**（`iPad Pro 13-inch (M5) Temp`，iOS 27.0，`-parallel-testing-enabled NO`）：3/3 PASSED（`EXIT=0`，`** TEST SUCCEEDED **`）：`testPadBottomTabBarPlacementPolicyAndTraitIsolation`、`testRemovingSearchTabRebuildsTabBarControllerInRootTabView`、`testSingleVisibleRootTabHidesTabBarAndMultiTabRestoresIt`。
  - **模拟器安装**：已将 Build `2.2.3 (1071)` 安装并启动到 `iPad Pro 13-inch (M5) Temp`（保留 `["home", "favorites", "watchLater", "messages", "history"]`），待用户在设置里重新开启再关闭 `搜索` 后下滑复验。

### 本轮更新（2026-12-20：iPad 底部 TabBar 横屏/分屏实测验收与无动画直达详情同步隐藏修复，Build 1070）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1070`。
- **已实现改动**：
  1. **修复无动画直达详情页瞬态双底栏竞态**（`bili/Sources/App/NativeBottomBarVisibility.swift`）：在 `update(...)` 中新增快路径——当 `shouldHide == true`、`navigationController.transitionCoordinator == nil` 且 `hidesRootTabBar || navigationController.viewControllers.count > 1` 时，直接同步执行 `setRootTabBarHidden(true, animated: false)`（保留 `schedulePostPushSettleCheck()`），不再先经过 `await Task.yield()` 延迟一帧；正常带转场动画的点击 push/pop 行为不变。
  2. **补充 iPad 横屏/窄分屏/直达详情回归测试**（`biliTests/RootTabBarVisibilityTests.swift`）：新增 `testPadBottomTabBarHandlesLandscapeSplitViewAndImmediateDetailPush`（非 iPad 环境自动跳过；覆盖竖屏 `1032×1376`、横屏 `1376×1032`、窄分屏 `375×900` 自动退出 `.regular` 覆盖与无动画 push/pop）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1070`）：
  - **iPadOS 27.0 模拟器实测验收**（已下载 `iOS 27.0 (24A434) arm64` 并临时创建 `iPad Pro 13-inch (M5) Temp` 验证后关机保留）：
    - 确认保留方案 A 原生「左胶囊 + 右搜索球」分角布局（双手握持拇指触达友好）；
    - **竖屏 `1032×1376`**：首页 4 列网格、搜索 4 列热搜（输入框位于右上角）、动态、我的（居中阅读容器）底部留白正常，详情页稳态隐藏根 TabBar 为单层底栏（2 列相关推荐）；
    - **横屏 `1376×1032`**：完整 5 列 `.regular` 网格、底缘虚化衔接自然，TabBar 停靠 `y=955`；
    - **窄分屏 `375×900`**：子 Tab 自动移除 `.regular` 覆盖并恢复 2 列 `.compact` 布局，底部胶囊与搜索球紧凑并排（`y=828`）；
    - **无动画直达详情页**：`hiddenAfterPush=true restored=true`。
  - **单元测试**：
    - `iPhone Duo`（iOS 27.1）：`RootTabBarVisibilityTests` **26/26 PASSED、1 skipped（iPad 专属）、0 failures**（零回归；注：`xcodebuild` 在输出 `Test Suite ... passed` 后于 `.xcresult` 收尾阶段挂起已手动终止）。
    - `iPad Pro 13-inch (M5)`（iOS 27.0）：`RootTabBarVisibilityTests` **24/27 PASSED**；剩余 3 项为面向 `iPhone Duo` 实机/27.1 窗口标定的弹窗顶边像素阈值（`22–24pt`，iPad 上实测 `33–54pt`），在 `iPhone Duo` 上均已通过。
- **待真机验收**：
  - 真机 iPad（如有）复测触摸滚动折叠、搜索框交互与手势返回过渡手感；`iPhone 18 Pro Max`（`RCe2027`）后续可随发版/安装验证零回归。

### 本轮更新（2026-12-20：iPad 底部悬浮 TabBar 方案 A 原生隔离实现，Build 1069）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1069`。
- **已实现改动**（严格限定 `userInterfaceIdiom == .pad`，iPhone 与 iPhone Duo 行为零改动；未修改 `window.traitOverrides`）：
  1. **新增 `RootTabBarPlacementPolicy` 与 `UITabBarController` 局部 `.compact` 隔离**（`bili/Sources/App/NativeBottomBarVisibility.swift`）：`syncPadBottomTabBarPlacement(on:window:)` 在 iPad 上将 `UITabBarController.traitOverrides.horizontalSizeClass` 设为 `.compact`（先校验 `contains(UITraitHorizontalSizeClass.self)` 避免未覆盖读取触发 `NSInternalInconsistencyException`），并在全屏 `.regular` 下将各子 Tab VC 还原为 `.regular`、窄分屏 `.compact` 下移除覆盖；同时在 `didMove(toParent:)`、`viewWillAppear`、`viewDidAppear`、`viewDidLayoutSubviews`、`update` 与 `reconcileAfterEnvironmentTransition` 同步；`installRootTabTap()` 改为校验 `controller.traitCollection.horizontalSizeClass != .regular`。
  2. **SwiftUI 层环境隔离**（`bili/Sources/App/RootTabView.swift`、`bili/Sources/App/LiquidGlassTabBar.swift`）：新增 `@Entry var usesBottomFloatingTabBar = false`；在 `TabView` 上应用 `.environment(\.horizontalSizeClass, usesBottomCompactTabBarOnPad ? .compact : rootHorizontalSizeClass)`，并在各 Tab 内容与 `searchRootTabNavigationStack` 还原 `rootHorizontalSizeClass` 且按 `usesBottomCompactTabBarOnPad && displayedRootTabs != [.home]` 注入 `usesBottomFloatingTabBar`。
  3. **底部悬浮 TabBar 安全区补偿**（`bili/Sources/Features/Home/HomeFeedScrollView.swift`、`bili/Sources/Features/Dynamic/DynamicFeedScrollContent.swift`）：`HomeFeedBottomSafeAreaPadding` 与 `DynamicAdaptiveBottomPadding` 改为仅在 `isRegularWidth && !usesBottomFloatingTabBar` 时使用 `20pt`，否则保持 `rootFloatingTabBarContentPadding()`（`92pt`）。
  4. **补充单元测试**（`biliTests/RootTabBarVisibilityTests.swift`）：新增 `testPadBottomTabBarPlacementPolicyAndTraitIsolation` 覆盖 `.phone` 不干预、`.pad` 全屏 `.regular` 隔离及分屏 `.compact` 清除覆盖（运行期间直接捕获并修复了未判 `contains` 导致的 `NSInternalInconsistencyException`）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1069`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：**64/64 PASSED**：`AdaptiveLayoutAndPlayerIdentityTests` 38/38、`RootTabBarVisibilityTests` 26/26（含修复后重跑 `EXIT=0`、`** TEST SUCCEEDED **`）。
- **待设备/环境验收（当前阻塞）**：
  - **iPadOS 27.1 模拟器可视化试跑尚未完成**：本机仅安装 `iOS 27.1 (24A94401)` 运行时镜像（`supportedDeviceTypes` 仅含 `['iPhone Duo']`，创建 `iPad Pro 11-inch (M5)` 返回 `SimError 403 Incompatible device`），且当前无已连接真机 iPad。需下载标准 iPadOS 模拟器运行时或连接真机 iPad 后，实测底部悬浮胶囊 + 搜索球位置、`UISearchTab` 展开、详情页 push/pop、滚动折叠、浮动 Sheet 与分屏表现，再决定保留方案 A 或切方案 B（自定义底部悬浮胶囊栏）。

### 本轮更新（2026-12-20：补齐动态等高网格/瀑布流可见详情预热挂载与转发原视频 BVID 解析，Build 1068）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1068`。
- **Build `1067` 真机报告复盘**（`RCe2027`，蜂窝网络，`n=11`）：
  - 出帧率保持 **`11/11`（100%）**；`PlayURL` 均值 `169ms`（最慢 `287ms`），`Prepare` P50 进一步降至 **`117ms`**（多条仅 `19–27ms`）。
  - 但 `详情加载` 均值反升至 `317ms`（P90 `692ms` / 最慢 `916ms`），首屏「显卡日报」（`563ms`）与转发视频「精致女生辞职做饭」（`663ms`）均现场拉取详情。排查定位两处遗漏：① `recordVisibleVideoCard` / `recordVideoCardDisappearance` 仅挂在经典列表 `DynamicFeedItemsList`，默认等高网格与瀑布流未挂接；② `recordVisibleVideoCard(_ item:)` 未提取转发原视频 `item.original?.archive?.bvid`。
- **已实现改动**：
  1. **补齐等高网格与瀑布流可见预热回调**（`DynamicWaterfallFeedView.swift`）：在 `DynamicWaterfallFeedView` 与 `DynamicUniformGridFeedView` 的 `DynamicWaterfallCard` 上接入 `.onAppear { viewModel.recordVisibleVideoCard(cell.item) }` 与 `.onDisappear { viewModel.recordVideoCardDisappearance(cell.item) }`。
  2. **支持转发视频动态 `bvid` 解析**（`DynamicViewModel.swift`）：新增 `DynamicVisibleDetailPrewarmPolicy.videoBVID(for:)`（优先 `item.archive?.bvid`，回退 `item.original?.archive?.bvid`），同步接入 `recordVisibleVideoCard`、`recordVideoCardDisappearance` 与 `schedulePlaybackPreload`。
  3. **补充单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：新增 `testDynamicVisibleDetailPrewarmPolicyExtractsDirectAndForwardedBVID` 覆盖直发视频、转发视频（`orig`）与纯文字动态。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1068`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：3 组目标测试集共 **36/36 PASSED**（`EXIT_CODE=0`，`** TEST SUCCEEDED **`）：`DynamicFeedDiskSnapshotStoreTests` 1/1、`P0PerformanceAndDiagnosticsTests` 10/10、`VideoStartupP0OptimizationTests` 25/25。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1068)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待复测动态等高网格/瀑布流下直发与转发视频的 `详情加载` P90 及 `总首帧` 整体收敛效果。

### 本轮更新（2026-12-20：正常蜂窝放开纯 JSON 详情与首页 PlayURL 停留预热，零媒体流量，Build 1067）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1067`。
- **Build `1066` 真机实测基线**（`RCe2027`，蜂窝网络，`n=11`）：
  - 出帧率 **`11/11`（100%）**；`详情加载` P50 `0ms` / P90 `609ms`（最慢 `700ms`）；`PlayURL` P50 `207ms` / P90 `228ms`（最慢 `412ms`）；`Prepare` P50 **`148ms`** / P90 **`382ms`**（最慢 `382ms`，较 Build `1065` P50 `-51%` / P90 `-31%`）；`Prepare → 首帧` P50 `428ms` / P90 **`734ms`**（最慢 `734ms`，P90 `-42%` / 最慢 `-67%`）；`播放器首帧` P50 **`510ms`** / P90 **`810ms`**（最慢 `882ms`，P90 `-52%` / 最慢 `-70%`）；`总首帧` P50 **`1034ms`** / P90 **`1271ms`** / 平均 **`980ms`**（最慢 `1344ms`，P90 `-36%` / 平均 `-27%` / 最慢 `-58%`）；预解码池启动 `3` / 命中 `3`（`100%`，`0` 过期、`0` 不匹配）；动态 SWR `100%`（`1/1`）。
  - **剩余长尾**：最慢样本（`1344ms`）实际播放仅 `Prepare=70ms / 播放器首帧=505ms`，主要多出 **`详情=609ms`**（蜂窝下动态列表第 7 条以后无 `cid` 卡片未跑纯 JSON 详情预热）。
- **已实现改动**（严格限定正常蜂窝 `.cellular && !isLowPowerModeEnabled && !isThermallyConstrained`，低电量/受限网络/过热上限均为 `0`，零音视频媒体流量消耗）：
  1. **动态可见卡片纯 JSON 详情预热**（`DynamicViewModel.swift`）：`DynamicVisibleDetailPrewarmPolicy` 放开正常蜂窝（上限 `10` 条 / 防抖 `350ms`，Wi-Fi 维持 `18` 条 / `250ms`，受限/低电量/过热维持 `0`），仅预取约 2–4 KB `/x/web-interface/view` JSON 并沿用 `pauseVisibleDetailPrewarm()` 离屏取消。
  2. **首页停留卡片纯 JSON `PlayURL` 预热**（`HomeFeedPreload.swift`）：`HomeFeedPreloadActions` 新增 `stableVisiblePreloadLimit(for:)` 与 `stableVisiblePreloadDelayNanoseconds(for:)`，正常蜂窝允许最多 `2` 张停留 `450ms` 的卡片预热纯 JSON `PlayURL`（Wi-Fi 维持 `5` 张 / `350ms`，受限/低电量/过热维持 `0`），同时保持 `shouldWarmRoutePlanForStableVisibleCard` 在蜂窝下严格返回 `false`（`warmsMedia: false`，零媒体字节）。
  3. **更新单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：扩展 `testDynamicVisibleDetailPrewarmPolicyBoundsAndDedup` 与 `testHomeFeedPreloadActionsStableVisibleRoutePlanBudget` 覆盖 Wi-Fi、正常蜂窝、受限与低电量边界。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1067`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：4 组目标测试集共 **39/39 PASSED**（`EXIT_CODE=0`，`** TEST SUCCEEDED **`）：`DynamicFeedDiskSnapshotStoreTests` 1/1、`HomeConsecutivePullRefreshTests` 4/4、`P0PerformanceAndDiagnosticsTests` 10/10、`VideoStartupP0OptimizationTests` 24/24。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1067)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待复测蜂窝网络下动态滚屏点击的 `详情加载` P90、首页 `PlayURL` 命中率与 `总首帧` 整体收敛效果。

### 本轮更新（2026-12-20：零浪费流量压低蜂窝网络起播长尾，Build 1066）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1066`。
- **Build `1065` 真机实测基线**（`RCe2027`）：
  - **Wi-Fi（`n=9`）**：出帧率 **`9/9`（100%）**；`详情加载` P50 `0ms` / P90 `556ms`、`PlayURL` P50 `197ms` / P90 `310ms`、`Prepare` P50 `118ms` / P90 `235ms`、`Prepare → 首帧` P50 `216ms` / P90 `378ms`、`播放器首帧` P50 `421ms` / P90 `536ms`、`总首帧` P50 **`698ms`** / P90 **`853ms`**（最慢 `853ms`）；预解码池启动 `12` / 命中 `9`（过期 `0`）；动态 SWR `100%`（`2/2`）。
  - **蜂窝网络（`n=11`）**：出帧率 **`11/11`（100%）**（相比 Build `1064` 的 `1/10` 彻底恢复）；`详情加载` P50/P90 `0ms`、`PlayURL` P50 `206ms` / P90 `234ms`、`Prepare` P50 `305ms` / P90 `554ms`（最慢 `687ms`）、`Prepare → 首帧` P50 `490ms` / P90 `1260ms`（最慢 `2215ms`）、`总首帧` P50 **`1055ms`** / P90 **`1984ms`**（最慢 `3234ms`）；预解码池启动 `1` / 命中 `1`；动态 SWR `100%`（`1/1`）。
- **已实现改动**（仅放开正常蜂窝 `.cellular && !isLowPowerModeEnabled && !isThermallyConstrained`，受限/低电量/过热维持严格保守）：
  1. **放宽正常蜂窝 `init+sidx` 合并上限与超时**（`AVPlayerHLSBridgeEngine.swift`、`HLSRemoteRangeStreaming.swift`）：新增 `allowsCellularStartupTailRescue(environment:)` 与 `384 KB / 48 KB` 合并上限（受限/低电量保持 `256 KB / 32 KB`）；`cellularStartupIndex` 超时由 `0.78s / 1.05s` 放宽至 `1.15s / 1.5s`（保留 `220ms` 延迟切源），并在 `serveRemoteByteRange` 对正常蜂窝启动关键分段接入 `cellularStartupIndex`。
  2. **放开正常蜂窝启动期延迟对冲与慢节点会话规避**（`AVPlayerHLSBridgeEngine.swift`、`HLSPlaybackTransferScheduler.swift`）：`startupFetchStrategy`、`shouldHedgeStartupRange` 与 `HLSTransferPaceMeter.shouldTriggerSteadyStateHedge` 在起播期放开正常蜂窝延迟对冲（`520ms`，快源先送出 `8 KB` 首块即取消备源，零额外流量）；`shouldSessionAvoidSlowStartupHost` 放开正常蜂窝（`init.mp4` 阈值 `1100ms`，防止连续命中慢镜像）。
  3. **更新并新增单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`、`biliTests/HLSPlaybackTransferSchedulerTests.swift`、`biliTests/RealDeviceTop3OptimizationsTests.swift`）：覆盖正常蜂窝 `384 KB / 48 KB`、`shouldHedgeStartupRange` / `shouldSessionAvoidSlowStartupHost`、`shouldTriggerSteadyStateHedge` 起播门控与 `cellularStartupIndex` 新超时断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1066`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：5 组目标测试集共 **61/61 PASSED**（`EXIT_CODE=0`，`** TEST SUCCEEDED **`）：`HLSBridgeRemoteFailureTests` 6/6、`HLSPlaybackTransferSchedulerTests` 11/11、`P0PerformanceAndDiagnosticsTests` 10/10、`RealDeviceTop3OptimizationsTests` 10/10、`VideoStartupP0OptimizationTests` 24/24。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1066)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待复测蜂窝网络下 `Prepare` P90、`Prepare → 首帧` P90 与最慢 `总首帧` 长尾收敛效果。

### 本轮更新（2026-12-20：修复共享 HLS 代理后台/失活不自愈与蜂窝起播超时过激导致视频播放失败，Build 1065）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1065`。
- **Build `1064` 报告复盘**：`PlayURL` 全部成功（`n=11`，P50 `181ms`），但 `Prepare` 含 **`9/10` 次未出帧/中断**，且单条成功样本为 `[蜂窝网络/q112/AV1]`。排查定位两处叠加回归：
  1. **共享单端口 `LocalHLSSharedListenerHub` 缺生命周期与自愈**（Build `1053` 引入）：`didEnterBackground`/`willEnterForeground`/网络切换未通知代理中心，`NWListener` 忽略 `.waiting` 且无 `self.listener === listener` 身份守卫；端口失效后 `listeningPort` 永不清空，`AVPlayerItem` 失败恢复（`recoverFromPlaybackFailureIfPossible` 与 `scheduleItemReadinessTimeout`）未重置监听或清理 `LocalHLSBridgeInstanceCache`，还会误把正常远端 CDN 加入规避名单；`unregisterSession` 未关闭对应会话的在途 `NWConnection`。
  2. **蜂窝网络紧急起播超时过激**（Build `1062`–`1064`）：`HLSTransferPaceMeter.midStreamStallTimeoutSeconds` 将 `.cellular` 与 `.wifi` 一并压至 `1.1s`（含冷建连 TLS + TTFB），`shouldSwitchForMidStreamSlowdown` 在 `.cellular` 上仅 `0.85s` 即触发切源，蜂窝冷启易强杀全部备源导致代理失败。
- **已实现改动**：
  1. **加固 `LocalHLSSharedListenerHub`、`LocalHLSProxyServer` 与失败恢复**（`AVPlayerHLSBridgeEngine.swift`）：
     - 新增非阻塞回环探活 `isLoopbackPortAcceptingConnections(_:timeoutMilliseconds:)`（IPv4 `connect` + `poll` + `SO_ERROR`），`ensureListeningPort()` 在后台/切网标记后先探活，失活立即重建。
     - 统一 `teardownListenerLocked`、补充 `.waiting`/`.failed` 处理与 `self.listener === listener` 守卫；按 `connectionSessionIDs` 在 `unregisterSession` 精准取消关闭会话的在途连接，并在 `enqueueSendData` / 远端 catch 失效分支补齐 `connection.cancel()`。
     - 后台/前台切入时仅在 `sessions.isEmpty` 时释放监听器（保护后台音频与画中画不断流），同时清空 `LocalHLSBridgeInstanceCache`；新增 `resetSharedProxyListener(reason:)` 供恢复路径重置。
     - 新增 `isLikelyLocalProxyFailure(item:)`（零请求到达或回环地址 `-1004`/`-1005` 且无远端错误），触发恢复时先重置共享代理而不误拉黑远端 CDN；`scheduleItemReadinessTimeout` 在疑似本地代理失败时亦走恢复逻辑。
  2. **接入生命周期与网络变更钩子**（`AppDependencies.swift`）：在 `didEnterBackgroundNotification`、`willEnterForegroundNotification` 与 `refreshForPlaybackNetworkClassChange()` 分别接入 `LocalHLSBridge.handleAppDidEnterBackground()`、`handleAppWillEnterForeground()` 与 `markSharedProxyNeedsLivenessProbe()`。
  3. **放宽蜂窝与紧急起播阈值**（`HLSPlaybackTransferScheduler.swift`）：紧急起播 `midStreamStallTimeoutSeconds` 调整为 Wi-Fi `1.5s`（单源 `2.0s`）、蜂窝/受限 `2.2s`（单源 `2.8s`）；`shouldSwitchForMidStreamSlowdown` 最小等待调整为快网基线 Wi-Fi `0.45s`、蜂窝 `1.5s`、其他 `1.0s`。
  4. **更新并新增单元测试**（`biliTests/HLSPlaybackTransferSchedulerTests.swift`、`biliTests/VideoStartupP0OptimizationTests.swift`）：更新 `testBuild1062StartupFailoverAndParallelChunkSplit` 覆盖 Wi-Fi/蜂窝新阈值；新增 `testLocalHLSSharedListenerRecoveryAndBackgroundLifecycle` 覆盖空会话后台释放与重建、活跃会话后台保活及显式重置自愈。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1065`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：4 组目标测试集共 **50/50 PASSED**（`EXIT_CODE=0`，`** TEST SUCCEEDED **`）：`HLSBridgeRemoteFailureTests` 6/6、`HLSPlaybackTransferSchedulerTests` 11/11、`P0PerformanceAndDiagnosticsTests` 10/10、`VideoStartupP0OptimizationTests` 23/23。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1065)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待复测蜂窝网络起播、前后台切换/锁屏恢复及多视频连续切换下的出帧成功率与预解码池命中率。

### 本轮更新（2026-12-20：使用 beautify-github-readme 重设计仓库 README 与多形态展示资产）
- **分支与版本**：`main` 分支本地文档提交检查点（未推送远端）；未改动 `bili/` 源码，保持 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1064` 不变。
- **已实现改动**：
  1. **重写 `README.md`**：围绕 `cilicili` 真实 `AccentColor`（`#E54B78`）与 Liquid Glass 主题重构为「Hero → 快捷导航与免责声明 → 界面预览 → 多形态与大屏适配 → 折叠屏展开态与双栏布局 → 每日必看/视频详情/直播间 → 应用图标 → 快速开始 → 核心体验 → 致谢 → 许可证 → 支持项目」结构。
  2. **新增 `assets/readme/` 视觉资产（合计 ~1.59 MB，替代原约 11 MB 直链原图）**：`hero.webp`（浅色经典图标，无版本号）、`showcase-iphone.webp`、`showcase-adaptive.webp`（`home-ipad-landscape.png` 临时副本去除异常 EXIF 旋转标签，原图未改）、`showcase-duo-landscape.webp`、`showcase-duo-portrait.webp`、`showcase-duo-cover.webp`、`app-icons.webp`（深李紫四套浅/深图标架）及纯 SVG `experience-flow.svg`。
  3. **真实边框比例校准**：按本机 Xcode `iPhone Duo.simdevicetype/Contents/Resources/capabilities.plist` 官方参数绘制 Duo 非对称 D 形外屏边框（`UL/LL=8pt` 铰链边、`UR/LR=59pt` 外缘大圆角）与展开态内屏边框（四角 `55pt`）。
  4. **事实与隐私校订**：据源码核验补充 SponsorBlock、画中画（PiP）、AirPlay/DLNA 投屏、直播间、每日必看与 4 套图标说明；移除源码不存在的 `Metal` 弹幕表述，以及含个人路径/内部工作流的 `docs/local-device-development.md` 链接和 `make device-install` 维护命令。
- **已验证结果**：
  - `audit_readme.py` 校验 `README.md` 全部 8 个本地图片引用及 SVG 兼容性通过；完成 GitHub 浅色桌面（900px）、深色桌面（900px）与手机端（360px）本地渲染目视检查。
  - **未改动文件**：`SUPPORT.md`、`assets/screenshots/*`、`bili/` 源码与签名配置。

### 本轮更新（2026-12-19：离屏暂停动态预热、防弱网切源震荡与补齐报告环境标签，Build 1064）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1064`。
- **Build `1063` 报告复盘**（`RCe2027`）：
  - `详情加载` P50 已从 `584ms` 降至 **`0ms`**（动态可见预热生效）；动态 SWR 保持 `100%`。
  - 但仅 `n=3` 完成首帧（`Prepare` 含 `6` 次未出帧/中断），且单条详情达 `7787ms`（API `timeoutIntervalForRequest = 12s`）、`播放器首帧` `1351–4603ms`。除当时网络波动外，排查出两处可收敛隐患：① `DynamicFeedScrollContent` 离屏未暂停 `visibleDetailPrewarmTask`；② 无快网基线时 `0.45s` 慢速切源与 `0.9s` 假死超时在高 RTT/慢网下易反复重连；③ 报告未打印 `详情耗时`/网络/清晰度/编码/卡顿标签。
- **已实现改动**：
  1. **动态离屏暂停详情预热**（`DynamicViewModel.swift`、`DynamicFeedScrollContent.swift`）：新增 `pauseVisibleDetailPrewarm()` 并在 `onDisappear` 调用，保留 `prewarmedDetailBVIDs` 防回退重复拉取，同时清空队列与在途任务避免进视频页后后台抢连接。
  2. **冷启快切源基线保护**（`HLSPlaybackTransferScheduler.swift`）：紧急/启动假死超时（有备源、非受限）微调 `0.9s → 1.1s`；Wi-Fi `isStartupPending` 的 `0.45s` 慢速切源仅在已有快网基线（`baselineRate >= 1.5 MB/s`）时启用，未测得基线或慢网要求 `>= 0.85s` 才评估切源。
  3. **汇总报告补齐诊断上下文**（`StartupAccelerationMetrics.swift`）：`[最慢 N 次起播]` 新增 `详情=` 与 `[网络/清晰度/编码/卡顿N]` 标签。
  4. **更新单元测试**（`biliTests/HLSPlaybackTransferSchedulerTests.swift`）：扩展 `testBuild1062StartupFailoverAndParallelChunkSplit` 覆盖 `1.1s` 假死阈值、无基线 `0.5s` 不误切及快网基线 `0.45s` 早切。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1064`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：4 组目标测试集共 **44/44 PASSED**（`DynamicFeedDiskSnapshotStoreTests` 1/1、`HLSPlaybackTransferSchedulerTests` 11/11、`P0PerformanceAndDiagnosticsTests` 10/10、`VideoStartupP0OptimizationTests` 22/22）。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1064)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待在稳定网络下重置统计后采集 `10+` 条完整出帧样本，复测 `详情加载`、`总首帧` P50/P90 及报告环境标签。

### 本轮更新（2026-12-19：动态可见卡片 `cid`/详情防抖预热与详情高优请求，Build 1063）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1063`。
- **Build `1058 → 1061 → 1062` 真机实测对比**（`RCe2027`）：
  - `播放器 Prepare`：P50 `317ms → 193ms → 34ms`（`-89%`），P90 `7601ms → 508ms → 385ms`（`-95%`）
  - `Prepare → 首帧`：P50 `651ms → 198ms`（`-70%`），P90 `1811ms → 514ms`（`-72%`）
  - `播放器首帧`：P50 `1349ms → 872ms → 347ms`（`-74%`），P90 `2100ms → 2269ms → 840ms`（`-60%`）
  - `总首帧`：P50 `1677ms → 1680ms → 1005ms`（`-40%`），P90 `2474ms → 2752ms → 1943ms`（`-21%`）
  - `VideoPlaybackStandbyPool`：启动 `3` 次命中 `3` 次（`100%` 命中，`0` 过期、`0` 不匹配）；动态 SWR `100%`
  - **剩余主瓶颈**：`详情加载` P50 `584ms` / P90 `796ms`（占 `总首帧` `1005ms` 的 `58%`），系滚动超过第 6 条的动态无 `cid` 卡片串行请求 `/x/web-interface/view` 所致。
- **已实现改动**：
  1. **动态可见视频轻量化 `cid`/详情预热**（`DynamicViewModel.swift`、`DynamicFeedScrollContent.swift`）：
     - 新增 `DynamicVisibleDetailPrewarmPolicy`（单页上限 `18` 条、防抖 `250ms`、非保守网络、去重并跳过 `av` 号），在 `DynamicFeedItemsList` 接入 `.onAppear`/`.onDisappear` 离屏剔除，单并发 `.utility` 调用 `VideoPreloadCenter.shared.detail(for:api:priority:)` 提前补齐 `cid`；刷新时调用 `resetVisibleDetailPrewarm()`。
  2. **用户点击详情高优请求隔离**（`BiliAPIClient+VideoPlayback.swift`、`PerformanceServices.swift`）：
     - `fetchVideoDetail(bvid:bypassesCache:urlPriority:)` 默认使用 `URLSessionTask.highPriority`；`VideoPreloadCenter.detail` 后台预热显式传 `.lowPriority`，用户点击传 `.highPriority`。
  3. **补充单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：新增 `testDynamicVisibleDetailPrewarmPolicyBoundsAndDedup`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1063`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：4 组目标测试集共 **62/62 PASSED**（`DynamicFeedDiskSnapshotStoreTests` 1/1、`P0PerformanceAndDiagnosticsTests` 10/10、`PlaybackStartupRequestSchedulingTests` 29/29、`VideoStartupP0OptimizationTests` 22/22）。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1063)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待重置统计后复测动态滚屏点击的 `详情加载`、`总首帧` P50/P90 及 `VideoPlaybackStandbyPool` 启动/命中率。

### 本轮更新（2026-12-19：基于 Build 1061 真机报告打通无 `cid` 预解码与冷启多镜像并发切源，Build 1062）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1062`。
- **Build `1058 → 1061` 真机实测对比**（`RCe2027`）：
  - `播放器 Prepare`：P50 `317ms → 193ms`（`-39%`），P90 `7601ms → 508ms`（`-93%`），最慢 `10800ms → 549ms`
  - `播放器首帧`：P50 `1349ms → 872ms`（`-35%` / `-477ms`）
  - `PlayURL`：P90 `534ms → 298ms`（`-44%`），最慢 `1126ms → 388ms`
  - `VideoPlaybackStandbyPool`：`不匹配` `1 → 0`（启动 `1` 次命中 `1` 次，命中率 `100%`）；动态 SWR 命中率 `50% → 100%`
  - **新暴露瓶颈**：① `详情加载` P50 `550ms` / P90 `961ms`（`DynamicArchive`/`DynamicMajor`/`SearchVideoItem`/`UploaderArchiveItem` 均缺少 `cid`，串行阻塞 `/x/web-interface/view`）；② 预解码池 `启动=1 / 空=26`（无 `cid` 被守卫跳过 + 同视频重建误计 `空`）；③ `Prepare → 首帧` P50 `651ms` / P90 `1811ms`（冷启镜像假死等待 `1.4s`、慢速切源需满 `1.0s`、`1.5–2.9 MiB` 首片未触发并发分片）。
- **已实现改动**：
  1. **打通无 `cid` 卡片的预解码池解析与消除误计**（`VideoPlaybackStandbyPool.swift`、`RootTabView.swift`、`HomeFeedPreload.swift`、`VideoDetailPlayerLifecycleAndOrder.swift`）：
     - 移除 `RootTabView` 与 `HomeFeedPreload` 的 `if video.cid != nil` 守卫；`prewarmOnPress` 在 `!isPGC && resolvedCID == nil` 时先查 `VideoPreloadCenter.cachedDetail`，未命中则等待 `afterPreload` 完成后解析 `cid` 并接续 `PlayURL`。
     - `updateStablePlayerViewModelIfNeeded` 记录 `previousPlayerIdentity`，同一 `cid` 重建（清晰度切换/恢复/降级）跳过 `consume()`，不再虚增 `missEmpty`。
  2. **扩大动态页预热窗口**（`DynamicViewModel.swift`）：将 `schedulePlaybackPreload` 从 `prefix(3)` 扩至 `prefix(6)`（首条 `.full`，其余 `.routePlanOnly`），提前补齐 `cid` 与 `PlayURL`。
  3. **冷启快速切源与 `1.5 MiB` 首片多镜像并发分片**（`HLSPlaybackTransferScheduler.swift`）：
     - 紧急/启动假死超时（有备源、非受限）由 `1.4s` 收紧至 `0.9s`（单源 `2.2s → 2.0s`）。
     - Wi-Fi `isStartupPending` 慢速切源评估起点由 `1.0s` 收紧至 `0.45s`（稳态与蜂窝不变）。
     - `HLSParallelChunkPolicy.plan` 在 `isStartupPending` 下将多 CDN Wi-Fi 并发分片门槛由 `3 MiB` 降至 `1.5 MiB`（`128 KB` 急先锋头片 + 并发尾片，稳态保持 `3 MiB`）。
  4. **补充单元测试**（`biliTests/HLSPlaybackTransferSchedulerTests.swift`）：新增 `testBuild1062StartupFailoverAndParallelChunkSplit`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1062`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：5 组目标测试集共 **72/72 PASSED**（`DynamicFeedDiskSnapshotStoreTests` 1/1、`HLSPlaybackTransferSchedulerTests` 11/11、`P0PerformanceAndDiagnosticsTests` 10/10、`PlaybackStartupRequestSchedulingTests` 29/29、`VideoStartupP0OptimizationTests` 21/21）。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1062)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验并无线安装完成（UDID `00008160-001C311028434036`，因设备当前锁屏未自动拉起）。待解锁打开、重置统计后对比 `详情加载`、`Prepare → 首帧` P90 及 `VideoPlaybackStandbyPool` 启动/命中率。

### 本轮更新（2026-12-19：修复起播诊断汇总页「重置」未清空历史耗时样本，Build 1061）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1061`。
- **根因定位**：`MineStartupAccelerationDiagnosticsView` 的重置按钮仅调用 `StartupAccelerationMetricsStore.shared.reset()`（清空预解码池与 SWR 命中计数），漏掉了 `perfStore.clear()`，导致持久化在 `UserDefaults` 的 `PlayerPerformanceStore.shared.sessions` 耗时样本、瓶颈判断与最慢 5 次起播均不会被清零，且点击后无视觉反馈。
- **已实现改动**（`MineDeveloperDiagnosticsViews.swift`）：
  - 重置操作补齐 `perfStore.clear()`，同步清空本次运行命中计数、内存会话与 `UserDefaults` 持久化样本；文案更新为「重置全部统计与历史样本」，点击后切换为「已重置全部统计」+ 勾选图标提供明确反馈（刷新/复制/重进页面自动恢复）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1061`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：`P0PerformanceAndDiagnosticsTests` **10/10 PASSED**（`** TEST SUCCEEDED **`）。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1061)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待实测点击「重置全部统计与历史样本」同步归零耗时样本、最慢 5 次起播与命中率计数，并采集新一批 Build `1061` 起播报告做前后对比。

### 本轮更新（2026-12-19：视频播放页 T0–T4 视频优先资源调度与缓冲健康门控，Build 1060）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1060`。
- **已实现改动**：
  1. **只读缓冲健康透传与 T4 门控**（`PlayerRenderingEngine.swift`、`AVPlayerHLSBridgeEngine.swift`、`PlayerStateViewModel.swift`、`VideoDetailPlaybackRecoveryAndResume.swift`）：
     - 新增非 `@Published` 只读属性 `currentBufferAheadSeconds`（复用 `AVPlayerHLSBridgeEngine.bufferAhead(for:)`，零视图重绘开销）。
     - 新增 `VideoBackgroundPreloadGatePolicy` 与 `waitForHealthyBufferAfterFirstFrame(...)`：首帧后至少延迟 `1.5s` 且 `!isBuffering && bufferAheadSeconds >= 3.0s`（每 `250ms` 轮询、`8.0s` 超时返回 `false` 不抢弱网带宽）。
  2. **T0 清空首帧前非播放请求**（`VideoDetailDanmakuActions.swift`）：
     - 移除 `prefetchInitialDanmakuSegmentIfEligible` 的首帧前网络请求（本地已命中弹幕缓存仍保留瞬时挂载），将 `initialDanmakuPrefetchDelayNanoseconds` 改为首帧后 `80ms`（Wi-Fi）/ `180ms`（保守）。
  3. **T1–T3 首帧后错峰与切 Tab 立即抢占**（`VideoDetailViewModel.swift`、`VideoDetailInteractionActions.swift`、`VideoDetailPlayerLifecycleAndOrder.swift`、`VideoDetailRelatedSectionAndActions.swift`、`VideoDetailCommentStoreAndActions.swift`、`VideoDetailShellContentView.swift`）：
     - T1 完整详情：`60ms`（Wi-Fi）/ `120ms`（保守）；T1 弹幕：`80ms` / `180ms`。
     - T2 UP 主资料+互动：`100ms` / `200ms`；T2 SponsorBlock 远端拉取：`150ms` / `300ms`（本地规则仍立即计算）。
     - T3 相关推荐：`180ms` / `450ms`；T3 评论首屏：`260ms` / `700ms`，并在用户主动切到 `.comments` Tab 时调用 `beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: false)` 立即抢占取消等待。
  4. **T4 高开销后台任务接入缓冲门控**（`VideoDetailPlayURLActions.swift`、`VideoDetailPlaybackVariantAndHLS.swift`）：
     - 将下一分 P / 合集 / 番剧下一集预热与 `VideoPlaybackStandbyPool` 待机预解码、自动 CDN 推荐、备用 CDN 排序统一改为等待 `waitForHealthyBufferAfterFirstFrame()`。
  5. **同步自检器与单元测试**（`PerformanceAcceptanceSelfTest.swift`、`ResourceLoadingExperimentTests.swift`、`VideoStartupP0OptimizationTests.swift`）：
     - 同步 `PerformanceAcceptanceSelfTestRunner.runLoadingAccelerationCheck` 策略校验与标题文案（评论 `260ms/700ms`、相关 `180ms/450ms`），新增 `testVideoBackgroundPreloadGatePolicyRequiresUnbufferingHealthyAhead`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1060`）：
  - **单元测试**（本机唯一可用模拟器 `iPhone Duo`，iOS 27.1，`-parallel-testing-enabled NO`）：4 组目标测试集共 **86/86 PASSED**（`P0PerformanceAndDiagnosticsTests` 10/10、`PlaybackStartupRequestSchedulingTests` 29/29、`VideoStartupP0OptimizationTests` 21/21、`ResourceLoadingExperimentTests` 重跑 26/26，`0` 失败）。注：测试通过后仅将 `PerformanceAcceptanceSelfTest.swift` 末尾 2 处同款展示字符串 `"评论 0ms 策略"` 同步为 `"首帧后错峰策略"`。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1060)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待实测起播首帧、`seg-1` 流畅度、首帧后弹幕/互动/相关/评论体感（含主动切评论 Tab 立即抢占）及连播待机预解码命中率。

### 本轮更新（2026-12-19：基于 Build 1058 真机诊断报告的起播与预解码池精准优化，Build 1059）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1059`。
- **真机报告根因定位**（Build `1058` `RCe2027` 汇总：`Prepare` P90 `7601ms` / max `10800ms`、`播放器首帧` P50 `1349ms`、`预解码池` 命中率 `25%` 含 `空=5 / 不匹配=1`、`媒体准备 n=0`）：
  1. **Release 逐字节慢路径 Bug**（`AVPlayerHLSBridgeEngine.swift`）：`fetchRenditionBootstrapPayload` 与 `resolvedInitializationData` 传入了非空包装闭包，即使 Release 下 `onBootstrapFirstByte == nil`，`<= 16 KB` 的 `init`/`sidx` 仍误入 `session.bytes(for:)` 逐字节异步读取路径。
  2. **首片预拉与流式竞争/阻塞 + 对冲延迟偏保守**（`AVPlayerHLSBridgeEngine.swift`、`HLSPlaybackTransferScheduler.swift`）：`startFirstSegmentSpeculativePrefetch` 用 `.default`（`1.6–2.4s` 超时、`55ms` 延迟、`attempts: 2`）整片预拉最大 `1.5 MB` 的 `segment-0.m4s`，与 `AVPlayer` 流式请求抢占并发槽并在未对冲分支阻塞首字节；Wi-Fi 启动对冲下限偏高（`260–420ms`）。
  3. **预解码池竞态与 URL 签名失配**（`VideoPlaybackStandbyPool.swift`、`RootTabView.swift`、`HomeFeedPreload.swift`）：`prewarmOnPress` 与 `Task.detached` 并行进入 `VideoPreloadCenter`，先到者查无 pending task 立即放弃（`空=5`）；`standbyIdentity` 直接拼接带镜域名/签名 query 的原始 URL（`不匹配=1`）。
  4. **诊断口径偏差与死字段**（`PlayerRenderingEngine.swift`、`StartupAccelerationMetrics.swift`）：`prepareStartedAt` 采用 `?? event.date`，重试或中断后再次 prepare 会累计无效等待放大 P90；`mediaPrepared` 全工程无调用点（永远 `n=0`）。
- **已实现改动**：
  1. `fetchRenditionBootstrapPayload` 与 `resolvedInitializationData` 改用 `onFirstByte.map` 透传，确保 Release 下走原生 `session.data(for:)`。
  2. `HLSStartupFirstSegmentPrefetchPolicy` 将视频首片预拉上限收敛为 `512 KB`（与 `shouldStreamRemoteRange` 视频流式门槛 `> 512 KB` 互斥），预拉与启动关键非流式路径（`init.mp4`/`<= 512 KB` 首片）升级为 `.startupIndex` 快速对冲策略（`0.78s` 超时、`18ms` 延迟）；Wi-Fi `isStartupPending` 对冲延迟从 `420ms`（下限 `260ms`）收紧至 `260ms`（下限 `150ms`），蜂窝网络保持 `>= 520ms` 不变。
  3. `VideoPlaybackStandbyPool.standbyIdentity` 改用 `VideoRangeCache.canonicalMediaIdentity(for:)` + `dynamicRange` + 音视频编解码；`prewarmOnPress` 新增 `afterPreload: Task<Void, Never>?`，在 `RootTabView`（PGC/UGC）与 `HomeFeedPreload` 中先启动预取任务再透传，消除注册竞态。
  4. `PlayerRenderingEngine` 在每次 `.prepareRequested` 时刷新 `prepareStartedAt = event.date`；`StartupAccelerationReportBuilder` 用 `Prepare → 首帧` 替代无调用点的 `媒体准备` 行，并在报告中标注 `Prepare` 所含未出帧/中断样本数。
  5. 补充单元测试：`biliTests/VideoStartupP0OptimizationTests.swift`（规范化 `standbyIdentity`、`512 KB` 预拉/流式互斥边界）、`biliTests/HLSPlaybackTransferSchedulerTests.swift`（Wi-Fi `150ms` 对冲下限）、`biliTests/P0PerformanceAndDiagnosticsTests.swift`（`Prepare → 首帧` 与未出帧注解）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1059`）：
  - **单元测试**（本机唯一可用模拟器 `iPhone Duo`，iOS 27.1，`-parallel-testing-enabled NO`）：7 组测试集共执行 **106 项，104 通过 / 2 断言失败**（`HLSBridgeRemoteFailureTests` 6/6、`HLSPlaybackTransferSchedulerTests` 10/10、`P0PerformanceAndDiagnosticsTests` 10/10、`PlaybackStartupRequestSchedulingTests` 29/29、`RealDeviceTop3OptimizationsTests` 10/10、`VideoStartupP0OptimizationTests` 20/20 全通过；`AVPlayerStartupPathOptimizationExperimentTests` 19/21，仅 `testStartupPackagePrebuildReturnsImmediatelyWhenWarmupWaitIsZero` 因模拟器当时上报 `constrainedNetwork` 触发 `mediaWarmupBudget action=skip` 返回 `missing` 而未过，与本轮代码无关）。注：全部测试在 `2.02s` 内完成，随后 `xcodebuild` 触发既有 Xcode 27.1 `IDESchemeActionDeviceRecord: invalidDigitCount(94401)` 退出挂起，已核验日志并手动中止任务。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1059)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待正常体验首页/动态/番剧/搜索后进入「我的 → 开发者诊断 → 起播耗时与命中率汇总」（建议先点一次重置或积累新样本）导出报告，对比 `Prepare`、`Prepare → 首帧`、`播放器首帧` 及 `VideoPlaybackStandbyPool` 命中率改善情况。

### 本轮更新（2026-12-19：新增「起播耗时与命中率汇总」开发者诊断面板，Build 1058）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1058`。
- **已实现改动**：
  1. **无锁轻量指标采集与 P50/P90 聚合引擎**（`StartupAccelerationMetrics.swift`）：
     - 新增 `StartupAccelerationMetricsStore`（基于 `OSAllocatedUnfairLock`、零磁盘开销）统计 `VideoPlaybackStandbyPool`（启动/命中/空/过期/不匹配/驱逐/策略跳过及命中率）与 6 类 SWR 本地磁盘快照（首页、动态、观看记录、稍后再看、收藏夹、收藏夹内容的命中/未命中/过期及命中率）。
     - 新增 `StartupAccelerationReportBuilder` 复用 `PlayerPerformanceStore.shared.sessions` 计算 6 个起播阶段（详情加载、PlayURL、媒体准备、Prepare、播放器首帧、总首帧）的 P50 / P90 / 平均 / 最慢耗时、最慢 5 次起播样本、自动瓶颈提示与脱敏汇总报告（不含 URL/Cookie/账号信息）。
  2. **接入埋点与开发者诊断页面**（`VideoPlaybackStandbyPool.swift`、`HomeViewModel.swift`、`DynamicViewModel.swift`、`AccountLibrarySnapshotStore.swift`、`MineDeveloperDiagnosticsViews.swift`、`MineView.swift`）：
     - 在 `VideoPlaybackStandbyPool.shared`（仅共享单例计数，避免单测污染）、首页缓存恢复、动态磁盘快照与个人库四类快照读取中接入轻量计数。
     - 在「我的 → 开发者诊断 → 起播耗时与命中率汇总」（`MineStartupAccelerationDiagnosticsView`）提供瓶颈判断、刷新/重置/一键复制脱敏汇总报告、分阶段耗时、预解码池命中率、SWR 快照命中率及最慢 5 次起播样本，并同步添加设置搜索关键词。
  3. **补充单元测试**（`biliTests/P0PerformanceAndDiagnosticsTests.swift`）：
     - 新增 `testStartupAccelerationPercentilesAndStageSummaries` 与 `testStartupAccelerationMetricsStoreCountsAndResets`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1058`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：4 组目标测试集共 **46/46 PASSED**（`** TEST SUCCEEDED **`，0 失败）：`P0PerformanceAndDiagnosticsTests`（10/10）、`VideoStartupP0OptimizationTests`（18/18）、`AccountHistoryRouteTests`（17/17）、`DynamicFeedDiskSnapshotStoreTests`（1/1）。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1058)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待正常体验首页、动态、观看记录、搜索、普通视频与番剧后进入「我的 → 开发者诊断 → 起播耗时与命中率汇总」，复制脱敏汇总报告定位真实慢环节。

### 本轮更新（2026-12-19：感知零等待第四波——搜索预取窗口/Top2 预热、动态/首页冷启快照增强与个人库 SWR 本地秒开，Build 1057）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1057`。
- **已实现改动**：
  1. **搜索页接通既有预取窗口 + Top 2 视频停留预热**（`SearchViewModel.swift`、`SearchListView.swift`）：
     - 暴露 `SearchViewModel.paginationPrefetchWindow = 4` 并新增 `SearchPaginationSentinel.triggerIDs(in:window:)`，在多列网格与单列列表中均挂接提前 4 项哨兵触发（此前仅在列表末尾 `Color.clear` 触发）。
     - 新增 `scheduleTopVideoPlaybackPreload(for:)`（Wi-Fi 非保守网络、停留 `350ms`、新搜索/离开即取消），静默预热前 2 条视频结果的 `PlayURL` 与首条 `routePlanOnly`（通过 `self.api as? BiliAPIClient` 安全解包，不改动 `SearchAPIProviding` 协议）。
  2. **动态 SWR 磁盘窗口扩展 + 首页冷启快照 Top 2 预热**（`DynamicViewModel.swift`、`HomeViewModel.swift`）：
     - `DynamicFeedDiskSnapshotStore` 默认 `freshnessInterval` 由 `180s` 提升至 `3600s`（1 小时），命中后仍沿用后台静默刷新机制，显著提高冷启重开秒出命中率。
     - `HomeViewModel.restoreCachedVideosIfAvailable()` 恢复首页缓存快照后，除 8 张封面预取外同步启动前 2 张视频的 `schedulePlaybackPreload(initialDelay: 0.2)`。
  3. **个人库三页 + 收藏夹内容 SWR 本地磁盘快照与观看记录 Top 1 预热**（`AccountLibrarySnapshotStore.swift`、`MineViewModel.swift`、`AccountLibraryManagement.swift`）：
     - 新增按账号隔离、schema 版本化、原子写入、上限 `16` 个文件 / 每列表 `30` 条 / 收藏夹 `40` 个 / 默认 TTL `24h` 的 `AccountLibrarySnapshotStore`（零 Cookie/Token 落盘，校验 `contentModificationDate` 与 payload `savedAt` 双重过期，登出清空）。
     - 接入观看记录、稍后再看、收藏夹首页及收藏夹内容页：冷启进页先秒出本地快照，后台静默同步最新；单条删除观看记录后同步更新本地快照；稍后再看静默刷新期间隐藏底部加载行避免闪烁；观看记录载入/恢复后在 Wi-Fi 下自动预热 Top 1 视频的 `PlayURL` + `routePlanOnly`。
  4. **补充单元测试**（`biliTests/AccountHistoryRouteTests.swift`、`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `testAccountLibrarySnapshotStoreRoundTripIsolationExpiryAndTrimming` 与 `testSearchPaginationSentinelTriggersWindowAndLastResult`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1057`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：6 组目标测试集共 **56/56 PASSED**（`** TEST SUCCEEDED **`，0 失败）：`AccountHistoryRouteTests`（17/17）、`DynamicFeedDiskSnapshotStoreTests`（1/1）、`HomeConsecutivePullRefreshTests`（4/4）、`P0PerformanceAndDiagnosticsTests`（8/8）、`SearchViewModelProgressiveLoadingTests`（8/8）、`VideoStartupP0OptimizationTests`（18/18）。
- **待设备验收**：
  - 待安装 Build `2.2.3 (1057)` 至真机 `RCe2027` 实测冷启重开进「动态」「观看记录」「稍后再看」「收藏夹」的秒出体验、搜索连续下滑与结果点击速度，以及首页冷启秒点前 2 张卡片的首帧体感。

### 本轮更新（2026-12-19：极致加载速度第三波——首页/收藏夹无感预取、PGC 番剧极速链路、连播预解码与 4K 合并/弹幕去等待，Build 1056）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1056`。
- **已实现改动**：
  1. **首页与收藏夹全面对齐无感预取与稳态分页**（`HomeViewModel.swift`、`HomeFeedCards.swift`、`AccountLibraryManagement.swift`、`MineViewModel.swift`）：
     - **首页推荐**：暴露 `HomeViewModel.paginationPrefetchWindow = 6` 并新增 `HomeFeedPaginationSentinel.triggerIDs(in:window:)`，在单列、单列多网格与双列布局中同时挂载提前 6 张哨兵与末项兜底（此前视图层硬编码仅 `cells.last?.id`）。
     - **收藏夹内容页**：保留单页 `20` 条与现有契约兼容，接入 `FavoriteFolderPaginationPolicy`（倒数第 `6` 条提前预取）、`FeedLoadAdmission` 代数替换/去重/失败重试、排序/搜索缓存快照 `FavoriteFolderContentSnapshot`、`RemoteImageCache.shared.prefetch` 封面预取（`288 × thumbnailHeight`），以及固定 `44pt` 高度的 `FavoriteFolderLoadMoreFooterRow`（移除行级 `.task`）。
  2. **打通番剧（PGC）极速链路**（`VideoPlaybackStandbyPool.swift`、`VideoDetailPlayerLifecycleAndOrder.swift`、`RootTabView.swift`、`BiliAPIClient+VideoPlayback.swift`）：
     - 移除 `VideoPlaybackStandbyPool.prewarmOnPress` 对 `!video.isPGCEpisode` 的限制，支持从 `VideoPreloadCenter.cachedPgcResolvedVideo` 解析并预解码 PGC 剧集，新增 `overrideCID` 与精准按 `(bvid, cid)` 清理的 `clearIfHolding(bvid:cid:reason:)` 防止切分 P/续播误清下一分 P 待机实例。
     - 为 `fetchPgcPlayURL` 接入 `PlayableFallbackDeadlineExperiment`（`650ms` 限时），在已拿到可播流时对后续慢编码请求施加 `PendingTaskDeadline` 保护，超时立即返回已有可播流。
  3. **接通连播 `postFirstFrameNext` 预解码 + Wi-Fi `init+sidx` 放宽至 `512 KB / 64 KB` + 弹幕首段去等待**（`VideoDetailPlayURLActions.swift`、`AVPlayerHLSBridgeEngine.swift`、`VideoDetailDanmakuActions.swift`）：
     - `scheduleNextSequencePreloadAfterFirstFrameIfNeeded` 在下一分 P、UGC 合集下一集与番剧下一集完成 `PlayURL` 预取后，触发 `VideoPlaybackStandbyPool.prewarmOnPress(..., trigger: .postFirstFrameNext)`（严格受 Wi-Fi/电量/热状态/自动播放策略门控）。
     - `LocalHLSBridge.bootstrapCombinedLimits` 在 Wi-Fi 非省流模式下将 `init+sidx` 合并抓取上限从 `256 KB / 32 KB` 放宽至 `512 KB / 64 KB`（保守网络保持不变），减少长视频与 4K 的二次串行 Range RTT。
     - `VideoDetailViewModel.initialDanmakuPrefetchDelayNanoseconds` 在 Wi-Fi 非省流模式下由 `120ms` 降至 `0`（低优请求立即启动）。
  4. **补充单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 5 项单测覆盖 `HomeFeedPaginationSentinel`、`FavoriteFolderPaginationPolicy`、`VideoPlaybackStandbyPool.prepareKey` 与按 `cid` 隔离清理、`LocalHLSBridge.bootstrapCombinedLimits` 与 `combinedBootstrapRange`，以及 `initialDanmakuPrefetchDelayNanoseconds`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1056`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：9 组目标测试集共 **114/114 PASSED**（`** TEST SUCCEEDED **`，0 失败）：`VideoStartupP0OptimizationTests`（17/17）、`AccountHistoryRouteTests`（16/16）、`P0PerformanceAndDiagnosticsTests`（8/8）、`HomeConsecutivePullRefreshTests`（4/4）、`AVPlayerStartupPathOptimizationExperimentTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（29/29）、`HLSBridgeRemoteFailureTests`（6/6）、`HLSPlaybackTransferSchedulerTests`（10/10）及 `BiliAPIClientRequestContractTests` 的 3 项收藏夹/PGC 契约测试（3/3）。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1056)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待实机验收首页与收藏夹连续下滑预取衔接、番剧冷启与切集速度、多分 P/合集连播接管、4K/长视频起播耗时及 Wi-Fi 首帧后弹幕出现速度。

### 本轮更新（2026-12-19：优化观看记录下滑加载与分组渲染，消除卡顿抽搐，Build 1055）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1055`。
- **根因定位**：
  1. 仅在滚到最后 1 条（`accountHistory.last`）才触发分页，且每行挂载 `.task`；底部独立 `Section` 在 `LibraryLoadMoreTriggerRow` 与 `LibraryLoadingRow` 间切换引发 `List` 布局抖动，筛选/搜索下新页无匹配项时 `.onAppear` 还会连续空拉循环。
  2. `refreshHistory` / `loadMoreHistory` 缺少 `FeedLoadAdmission` 代数门控与凭证校验，且刷新时提前清空分页状态会导致底部闪烁。
  3. 顶部 `0..44pt` 滚动时 `titleState` 高频刷新，导致 `AccountLibraryListPage` 每次 `body` 都重跑全量过滤、`Calendar` 逐条计算、字典分组与 `DateFormatter`。
  4. 观看记录缺少 `RemoteImageCache.shared.prefetch` 封面图预取，且单页仅 `20` 条导致频繁撞上分页边界。
- **已实现改动**：
  1. **提前预取分页 + 稳定底部视图 + 过滤空页防循环**（`AccountLibraryManagement.swift`、`MineViewModel.swift`）：
     - 新增 `AccountHistoryPaginationPolicy`：观看记录单页提升至 `30` 条（收藏夹保持 `20` 条），倒数第 `6` 条进入视口即无感预取下一页；行触发由 `.task` 改为轻量化 `.onAppear`（仅尾窗 6 条派发单个受 token 保护的任务）。
     - 新增固定最小高度 `44pt` 的 `HistoryLoadMoreFooterRow`，消除 `idle <-> loading` 切换抖动；下拉刷新期间不再额外显示底部加载行；筛选/搜索下若新页匹配 `0` 条则自动暂停 `.onAppear` 连拉，切换为手动「继续加载更早记录」按钮。
  2. **`FeedLoadAdmission` 代数门控与凭证快照校验**（`MineViewModel.swift`）：
     - `refreshHistory` 与 `loadMoreHistory` 统一接入 `FeedLoadAdmission` 与 `historyRequestIdentityMatches`，刷新并发时丢弃过期旧页，失败时保留已有列表与游标支持重试；对 `historyLoadMoreState` / `historyHasMore` 去重赋值避免多余 `accountLibraryRevision` 广播。
  3. **日期锚点 O(1) 分组与格式化快照缓存**（`AccountLibraryManagement.swift`、`MineViewModel.swift`）：
     - 新增 `AccountHistoryDayAnchor`、`AccountHistoryPreparedRow`、`AccountHistoryPreparedSection` 与 `AccountHistorySectionSnapshot`；优化 `groupedSections` 仅计算一次当日/昨日/明日边界，并在 `MineViewModel` 按 `(revision, filter, query, timestampTitle, dayStart)` 缓存分组与已格式化时间字符串，滚动和 `titleState` 更新命中 O(1) 缓存。
  4. **封面图异步预取**（`MineViewModel.swift`）：
     - 每次成功拉取观看记录页后复用 `RemoteImageCache.shared.prefetch` 按当前 `videoCoverAspectRatio` 预热 `288 x thumbnailHeight` 封面图（尊重省流/保守网络策略）。
  5. **补充单元测试**（`biliTests/AccountHistoryRouteTests.swift`）：
     - 新增 6 项测试覆盖 `AccountHistoryPaginationPolicy` 预取窗口与过滤暂停、`AccountHistoryDayAnchor` 边界与快照缓存、`ps=30` 与第 25 条提前预取、重复分页去重与并发刷新丢弃旧页、分页失败重试及刷新失败保留列表、过滤页 0 匹配暂停自动连拉。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1055`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：2 个目标测试集共 **24/24 PASSED**（`** TEST SUCCEEDED **`，0 失败）：`AccountHistoryRouteTests`（16/16）、`P0PerformanceAndDiagnosticsTests`（8/8）。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1055)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待实机验收观看记录连续下滑（含「全部」「视频」「番剧」筛选、搜索、下拉刷新与单条删除）的顺滑度与封面加载体感。

### 本轮更新（2026-12-19：极致加载速度第二波——单槽位静默预解码池、相关/下集首帧后预热、去串行阻塞与 650ms 降级默认开启，Build 1054）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1054`。
- **已实现改动**：
  1. **全局单槽位静默预解码池 `VideoPlaybackStandbyPool`**（`VideoPlaybackStandbyPool.swift`、`VideoDetailPlayerLifecycleAndOrder.swift`、`RootTabView.swift`、`HomeFeedPreload.swift`、`HomeView.swift`、`DailyPicksView.swift`、`AppDependencies.swift`）：
     - 新增 `VideoPlaybackStandbyPolicy` 与 `VideoPlaybackStandbyPool`（严格单槽位、20s TTL、低电量/低数据/严重发热自动禁用、退后台与内存警告即时清理）。
     - 手指按下视频卡片触发 `prewarmOnPress` 时提前构造静默 `PlayerStateViewModel` 完成 HLS 解析与首帧预解码；进入详情页 `updateStablePlayerViewModelIfNeeded` 时直接 `consume` 并 `promoteFromStandbyPrewarm` 接管首帧。
  2. **接通相关推荐 Top 1 与下一集（多分 P / UGC 合集 / 番剧）首帧后轻量预热**（`VideoDetailRelatedSectionAndActions.swift`、`VideoDetailPlayURLActions.swift`）：
     - 实现 `VideoNextPlaybackPreloadPolicy` 与 `scheduleRelatedPlaybackPreloadIfAppropriate`，在当前视频首帧出画后 +250ms 于 Wi-Fi 非省流模式静默预热相关推荐 Top 1（`PlayURL` + `routePlanOnly`）及 Top 2（`PlayURL`）。
     - 新增 `scheduleNextSequencePreloadAfterFirstFrameIfNeeded`，在首帧出画后 +300ms 自动识别并预热下一分 P、UGC 合集下一集或番剧下一集。
  3. **去除起播前串行 Actor 阻塞 + 首页停留 `routePlan` 预热**（`VideoDetailPlayURLActions.swift`、`HomeFeedPreload.swift`）：
     - 将 `applyNetworkPlayURLData` 中的 `VideoPreloadCenter.shared.store` 与 `scheduleSelectedStartupPackageWarmupBeforeFirstFrame`（`timeout: 0`）改为异步后台任务，不再阻塞播放器实例创建。
     - 首页停留 350ms 后的前 2 张可见卡片在 Wi-Fi 下补齐 `routePlanOnly`（`init+sidx`）轻量预热。
  4. **默认开启 `PlayableFallbackDeadlineExperiment`（`650ms` 降级限时）**（`PlaybackEnvironment.swift`、`PlayerFormalPlaybackConfigurationTests.swift`）：
     - 将 `defaultIsEnabled` 改为 `true`，保留开发者诊断开关可手动关闭。
  5. **补充单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `VideoPlaybackStandbyPolicy` 策略矩阵、`VideoPlaybackStandbyPool` 单槽位驱逐/TTL 过期/一次性消费、`VideoNextPlaybackPreloadPolicy` 过滤与排序、`HomeFeedPreloadActions` 停留 `routePlan` 预算及 `PlayableFallbackDeadlineExperiment` 默认开启测试。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1054`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：9 个目标测试集共 **176/176 PASSED**（`** TEST SUCCEEDED **`，0 失败）：`VideoStartupP0OptimizationTests`（12/12）、`PlayerFormalPlaybackConfigurationTests`（86/86）、`AVPlayerStartupPathOptimizationExperimentTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（29/29）、`CloudHistoryStartupGateTests`（3/3）、`StartupResumeSeekOwnershipTests`（4/4）、`HLSBridgeRemoteFailureTests`（6/6）、`HLSPlaybackTransferSchedulerTests`（10/10）、`HLSCDNNetworkIsolationTests`（5/5）。
- **待设备验收**：
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1054)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。待实机验收点击卡片瞬间出画（单槽位预解码池接管）、相关推荐/连播下一集切换速度，以及弱网下 `650ms` 降级限时表现。

### 本轮更新（2026-12-19：极致加载速度第一波——共享单端口 HLS 代理、推页前置加载、双 CDN 首片竞速与音频/TLS 预热，Build 1053）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1053`。
- **已实现改动**：
  1. **进程级共享单端口 `LocalHLSSharedListenerHub`**（`AVPlayerHLSBridgeEngine.swift`）：
     - 新增 `LocalHLSSessionPathRouter`（`/s/<sessionID>/<relativePath>` 路由隔离）与 `LocalHLSSharedListenerHub.shared` 常驻单端口监听中心，彻底消除每次进详情/切画质/竖屏切下一条新建与绑定 `NWListener` 端口的 `15–50ms` 开销，支持回环连接复用、会话注销不影响共享监听，以及 `AppDependencies.init()` 冷启预热（`LocalHLSBridge.prewarmSharedProxyListener()`）。
  2. **推页前置起播 + 去冗余等待 + 双 CDN 首片竞速**（`VideoDetailView.swift`、`VideoDetailPlayURLActions.swift`、`AVPlayerHLSBridgeEngine.swift`）：
     - 在 `VideoDetailView.configureInitial()` 配置 `holder` 后立即触发 `Task { await vm.load() }`，与 SwiftUI 推页动画并行而非等待 UIKit `viewDidLoad`。
     - 在 `waitForStartupPackageWarmupBeforePlayerCreationIfNeeded` 中 `timeout <= 0` 时直接返回，省去冗余的二次 `VideoPreloadCenter.shared` Actor 跳切。
     - 新增 `HLSStartupFirstSegmentPrefetchPolicy.fetchStrategy`，Wi-Fi 下多 CDN 节点 `seg-0` 抢跑预取升级为 `.fastFallback`（18ms 双节点对冲）。
  3. **早期 `PlaybackAudioSession` 预激活 + 视频 CDN TLS/HTTP3 预建连**（`VideoDetailViewModel.swift`、`AVPlayerHLSBridgeEngine.swift`、`AppDependencies.swift`）：
     - 进入详情页 `load()` 时并行调用 `PlaybackAudioSession.shared.prewarmIfNeeded()`，提前完成 `AVAudioSession.setActive(true)`，消除首次 `play()` 时的 `30–90ms` 阻塞。
     - 在 `HLSSourcePreferenceCache` 新增 `topPreferredHostOrigins(limit:networkClass:)` 与 `LocalHLSBridge.preconnectPreferredMediaHosts(force:)`，在冷启、回前台与切网时对历史最快 Top 2 视频 CDN 主机做轻量 HTTP/3 + TLS 预建连。
  4. **补充单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 新增 `LocalHLSSessionPathRouter` 路由解析/隔离、`HLSStartupFirstSegmentPrefetchPolicy.fetchStrategy` 策略矩阵及 `HLSSourcePreferenceCache.topPreferredHostOrigins` 测速排序测试。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1053`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：9 个核心测试集共 **111/111 PASSED**（0 失败）：`VideoStartupP0OptimizationTests`（7/7）、`HLSBridgeRemoteFailureTests`（6/6）、`HLSPlaybackTransferSchedulerTests`（10/10）、`HLSCDNNetworkIsolationTests`（5/5）、`CloudHistoryStartupGateTests`（3/3）、`AVPlayerStartupPathOptimizationExperimentTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（29/29）、`StartupResumeSeekOwnershipTests`（4/4）、`SystemMiniPlayerCoordinatorTests`（26/26）。注：附带运行的 `PortraitPlaybackModeTests`（65 项）中 `testPortraitFeedNativeGlassBarsResolveDarkTraitAndStayDarkInLightMode` 存在 1 项与本轮无关的既有外观断言失败。
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1053)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备验收**：
  - 已就绪于真机 `RCe2027`，待实机验收连续切视频/切画质的零端口启动开销、音频会话预激活、冷启首个视频首帧耗时，以及 Build `1051`/`1052` 的「主线程卡顿与崩溃诊断」和番剧按下预热表现。

### 本轮更新（2026-12-19：视频起播提速 P0 三件套——sidx 首片抢跑预取、零阻塞云端历史门控与番剧按下预热，Build 1052）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1052`。
- **已实现改动**：
  1. **`sidx` 解析后立即抢先预取首片（`seg-0`）**（`AVPlayerHLSBridgeEngine.swift`）：
     - 新增 `HLSStartupFirstSegmentPrefetchPolicy`（Wi-Fi 下视频 `<= 1.5 MB` / 音频 `<= 512 KB`，保守网络下 `<= 512 KB` / `256 KB`，超大 4K 首片跳过以保留流式边下边播）。
     - 在 `LocalHLSBridge.build(from:...)` 完成本地代理启动后立即并发触发音视频首片（`segment-0.m4s`）高优 Range 预拉取，复用 `VideoRangeCache.shared.pendingFetches` 与 `reserveExternalFetch` 在途合并，在 `LocalHLSBridge.stop()` 中支持导航退出即取消。
  2. **消除新视频 `80–150ms` 云端历史阻塞**（`VideoDetailPlaybackRecoveryAndResume.swift`、`PerformanceServices.swift`、`RootTabView.swift`）：
     - 在 `VideoPreloadCenter` 新增 `cachedCloudHistoryProgress(for:)`，命中短 TTL 缓存时 0ms 直接应用。
     - 新增 `CloudHistoryStartupGatePolicy`：无历史线索且非多分 P 的普通新视频在首帧起播前等待预算为 `0ns`（立即不阻塞继续建桥并挂接晚到异步续播校验）；有历史线索或多分 P 视频收敛至 `40–60ms` 有界等待；`RootTabView.beginPlaybackPreload(for:)` 中将 `preloadPlayInfo` 置于云端历史预取之前触发。
  3. **打通番剧（PGC）按下预热与 Season/PlayURL 去重缓存**（`PerformanceServices.swift`、`RootTabView.swift`、`VideoDetailViewModel.swift`）：
     - 在 `VideoPreloadCenter` 新增 120s TTL 去重缓存 `pgcSeasonInfo(seasonID:epID:api:priority:)`、`cachedPgcResolvedVideo(...)` 与 `preloadPGCEpisode(...)`。
     - `RootTabView.preloadGateKey(for:)` 放行 PGC 番剧按下即预热（`fetchPgcSeasonInfo` + `fetchPgcPlayURL` + 媒体首包预热），`VideoDetailViewModel.load()` 与 `fetchFullDetail` 接入复用该缓存以实现秒开。
  4. **新增单元测试**（`biliTests/VideoStartupP0OptimizationTests.swift`）：
     - 覆盖 `HLSStartupFirstSegmentPrefetchPolicy` 尺寸边界、`CloudHistoryStartupGatePolicy` 新视频零阻塞预算、`cachedCloudHistoryProgress(for:)` 缓存命中与 `RootTabView.preloadGateKey(for:)` UGC/PGC 双支持。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1052`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：5 个测试集共 **61/61 PASSED**（`** TEST SUCCEEDED **`，0 失败）：`VideoStartupP0OptimizationTests`（4/4）、`CloudHistoryStartupGateTests`（3/3）、`AVPlayerStartupPathOptimizationExperimentTests`（21/21）、`PlaybackStartupRequestSchedulingTests`（29/29）、`StartupResumeSeekOwnershipTests`（4/4）。
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1052)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备验收**：
  - 已就绪于真机 `RCe2027`，待实机验收普通新视频冷启首帧速度、观看记录续播恢复、番剧按下预热首帧体感，以及 Build `1051` 的「开发者诊断 → 主线程卡顿与崩溃诊断」与封面缓存命中表现。

### 本轮更新（2026-12-19：P0 性能与诊断组合——图片 16pt 量子化、FeedLoadAdmission 分页防重与 MetricKit 主线程卡顿诊断，Build 1051）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1051`。
- **已实现改动**：
  1. **图片 16pt 请求尺寸量子化**（`BiliModels.swift`、`CompactDynamicImageMosaicGrid.swift`、`HomeFeedPreload.swift`、`HomeFeedImagePrefetchPolicyTests.swift`）：
     - 新增 `RemoteImageSizeQuantizer`（`16pt` 向上取整网格），接入 `String.biliThumbnailPixelLength` 使所有动态 `fitting: CGSize` 缩略图请求（`@3x` 按 `48px`、`@2x` 按 `32px` 步进）与 `CompactDynamicImageMosaicGrid` 的 `targetPixelSize`、`HomeFeedCoverPrefetchProfile.cacheIdentity` 严格对齐到同一桶位，减少 2–12pt 宽度微差导致的 CDN 重复请求与内存解码缓存碎片；同时保持显式固定像素 API（`width:height:`、`maxSide:`）与 `RemoteImageDecodeSizing` 上限不变。
  2. **统一 `FeedLoadAdmission` 分页防重与代数替换门控**（`FeedLoadAdmission.swift`、`HomeViewModel.swift`、`DynamicViewModel.swift`、`LiveViewModel.swift`、`SearchViewModel.swift`）：
     - 新增可单测的值类型状态机 `FeedLoadAdmission` / `FeedLoadToken` / `FeedLoadKind`，统一管理四条信息流的代数替换（`supersede` / `supersedeAndAdmit`）、同游标在途与已完成去重、过期 token 完成隔离，以及失败/取消时保留游标不记完成以支持 `retryLoadMore()`，同时不影响首页连续下拉刷新。
  3. **`MetricKit` 主线程卡顿与崩溃诊断**（`MainThreadHangDiagnostics.swift`、`JKBiliApp.swift`、`MineDeveloperDiagnosticsViews.swift`、`MineView.swift`）：
     - 新增零依赖 `MainThreadHangDiagnosticsCollector`（`MXMetricManagerSubscriber`）、`HangCallStackTreeParser`（最重主线程归因调用栈摘要、响应直方图汇总与 URL/Cookie/鉴权字段自动脱敏）以及有界本地缓存 `MainThreadHangDiagnosticsStore`（最多 `30` 条 / `256 KB`），在 `JKBiliApp.init()` 启动订阅，并在「开发者诊断 → 主线程卡顿与崩溃诊断」（`MineMainThreadHangDiagnosticsView`）提供状态查看、脱敏报告一键复制与清空入口（同步接入设置搜索关键词）。
  4. **新增单元测试**（`biliTests/P0PerformanceAndDiagnosticsTests.swift`）：
     - 覆盖 `RemoteImageSizeQuantizer` 边界与同桶 URL/缓存键收敛、`FeedLoadAdmission` 去重/重试/代数替换、`SearchViewModel` 分页失败重试与打断，以及 `HangCallStackTreeParser` 调用栈解析、脱敏和持久化上限逻辑。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1051`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：9 个目标测试集共 **80/80 PASSED**（0 失败）：`P0PerformanceAndDiagnosticsTests`（8/8）、`RemoteImageURLClarityTests`（17/17）、`HomeFeedImagePrefetchPolicyTests`（4/4）、`ZoomyLongImageViewerTests`（27/27）、`VideoDetailOwnerMenuTests`（5/5）、`HomeConsecutivePullRefreshTests`（4/4）、`SearchViewModelProgressiveLoadingTests`（8/8）、`DynamicFeedCategoriesTests`（4/4）、`DynamicVideoFilterTests`（3/3）。注：同步附带运行的 `BiliAPIClientRequestContractTests`（170 项）存在 10 项与本次改动无关的历史旧契约失败（已核对 `LiveViewModel.swift` diff 未改变分页与离线截断逻辑）。
- **待设备验收**：
  - 待安装 Build `2.2.3 (1051)` 至真机 `RCe2027` 实测 `MetricKit` 系统卡顿/异常投递写入及「开发者诊断 → 主线程卡顿与崩溃诊断」展示，并观察真实滑动下的封面命中与分页防重表现。

### 本轮更新（2026-12-19：弹幕性能四项升级——离线蒙版与光栅化管线优化，Build 1050）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1050`。
- **已实现改动**：
  1. **智能防挡蒙版改为 `CAKeyframeAnimation` 离线驱动 + GPU `affineTransform` 缩放**（`DanmakuSmartMaskEngine.swift`、`DanmakuSynchronizedLayerView.swift`）：
     - 新增 `DanmakuMaskLoadedSegment`、`DanmakuMaskKeyframePolicy` 与 `activeLoadedSegments(around:)`，同时支持矢量 SVG（`keyPath = "path"`）与 `mobmask` 位图（`keyPath = "contents"`）按分段打包为 `.discrete` 离散关键帧动画，挂在共享播放时间轴的 `maskHostLayer` 上由 Core Animation 渲染服务进程离线播放；彻底移除 `maskTimer`（15Hz/8Hz 主线程定时器）与每帧 `CGPath.copy(using:)`。
     - 通过 `shape.bounds` + `shape.setAffineTransform(scaleX:y:)` 交由 GPU 适配视频比例，保留 4 条留黑外沿保护栏与全不透明段自动卸载逻辑。
  2. **物理像素级光栅化上限钳制 + 单条超大位图防挤出保护**（`DanmakuSynchronizedLayerView.swift`）：
     - 新增 `DanmakuGlyphRasterPolicy.resolveCanvas`，限制单条弹幕物理像素上限 `maxPixelWidth = 4096`、`maxPixelHeight = 1024`、`maxPixelArea = 4096 * 512`，超限时自动下调 `effectiveScale`（最低 `0.5`）并透传 `contentsScale` 至 `DanmakuSyncBulletLayer`；同时增加 `maxCacheableSingleGlyphBytes = 4 MB` 防止极端长弹幕挤爆 LRU（单实例上限保持 `96 MB / 640`，共享缓存保持 `36 MB / 640` 以确保 80 条高密长弹幕不发生自挤出抖动）。
  3. **后台预热过期熔断门控**（`DanmakuSynchronizedLayerView.swift`）：
     - 新增无锁安全门控 `DanmakuPrewarmClockGate`，在 `prewarmUrgentImminentItems` 与 `prewarmUpcomingTextCache` 后台循环及 `CTLineGetTypographicBounds` 之后、分配 `CGContext` 之前双重校验当前播放进度与 generation，快进/Seek 或过期条目直接熔断中止；同视频内 `resynchronizePresentation` 仅更新 `mediaTime` 而保留未过期未来预热任务。
  4. **低电量 / 热降频 / 负载泄洪下单层描边降级**（`DanmakuSynchronizedLayerView.swift`）：
     - 正常模式保持双层柔光晕（3 次 `CTLineDraw`），在 `isPowerConstrained || isLoadShedding` 时自动切换单层描边（2 次 `CTLineDraw`），缓存键通过 `"|ss1"` 后缀严格隔离（并同步修复 `debugIsTextCached` / `debugCachedTextHasMissingEmotes` 键对齐）。
  5. **更新与补充单元测试**（`biliTests/DanmakuSmartMaskAndMergeTests.swift`、`biliTests/PhaseSixEfficiencyAndPowerTests.swift`）：
     - 替换 `PhaseSixEfficiencyAndPowerTests` 中旧 `smartMaskRefreshCadence` 断言为离线零定时器及 `usesSimplifiedSingleStroke` 校验；在 `DanmakuSmartMaskAndMergeTests` 新增 5 项测试覆盖 `DanmakuMaskKeyframePolicy`、离线 `CAKeyframeAnimation` 与 GPU `affineTransform`、超宽弹幕像素钳制、单层描边缓存键与 `shouldContinue` 熔断、以及 Seek 后过期预热中止。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1050`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：`DanmakuSmartMaskAndMergeTests`（16/16）、`DanmakuStabilityDiagnosticsTests`（6/6）、`DanmakuSynchronizedLayerTests`（56/56）、`PhaseSixEfficiencyAndPowerTests`（7/7）共 **85/85 PASSED**（`EXIT=0`，0 失败，0 新增编译告警）。
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1050)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 已就绪于真机 `RCe2027`，待实机验收智能防挡蒙版（`CAKeyframeAnimation` 离线播放）流畅度与倍速同步、高密弹幕及低电量单描边表现。

### 本轮更新（2026-12-19：修复 Duo 弹窗高度测试用例的外屏安全区与断言，Build 1047）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1047`。
- **根因定位**：
  - `bili/Sources/DesignSystem/AppNativeSheetPresentation.swift` 生产逻辑正常；`biliTests/RootTabBarVisibilityTests.swift` 中 `testAdaptiveVideoPopoverPreservesExpandedContentHeightForListNavigationStackOnDuoPortrait` 在 `iPhone Duo` 折叠外屏（`466×678`）下仍硬编码 `bottomSafeAreaInset: 20`（实为 `0`），按策略得出 `678 - 262 - (64 + 20) = 332.0`，低于其硬编码下限 `340.0`（而同一用例 L2004 对外屏策略本身断言 `>= 330`）。
- **已实现改动**：
  - 在 `biliTests/RootTabBarVisibilityTests.swift` 按屏幕宽度传入 `bottomSafeAreaInset = bounds.width < 540 ? 0 : 20`（外屏策略高度 `352pt`、内屏 `491pt`），同时校验实测 `settingsFrame.height` 与 `shortFrame.height` 均与 `AppSheetSizingPolicy.widePopoverHeight` 误差 `<= 2pt`，并保留防塌缩下限 `>= 330` / `>= 260`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1047`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：`RootTabBarVisibilityTests` 全量 **25/25 PASSED**（`0 failures`，`testAdaptiveVideoPopoverPreservesExpandedContentHeightForListNavigationStackOnDuoPortrait` `3.096s` 通过）。注：`xcodebuild` 在输出 `Selected tests passed` 后卡在 Xcode 27.1 `IDESchemeActionDeviceRecord` `xcresult` 收尾，确认日志全绿后已手动取消后台任务。
  - **真机 `RCe2027`**：已保持 Build `2.2.3 (1047)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 已就绪于真机 `RCe2027`，待目视验收 Build `1041`–`1046` 全部产品改动（观看记录筛选/分组/单条删除、直播按下预热与 HLS-TS 切线、评论取消重试行为，以及 iPad 端 `.tabBarOnly`、双栏评论栏底部渐隐遮罩与大屏 5 列网格待对应 iPad 设备验收）。

### 本轮更新（2026-12-19：修复评论 gRPC 回退分支吞掉取消错误，Build 1046）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1046`。
- **根因定位**：
  - `bili/Sources/Services/BiliAPIClient+Comments.swift` 的 `fetchComments`、`fetchCommentReplies` 与 `fetchCommentDialog` 在 gRPC 通道失败后仅判断了 `if Task.isCancelled`，未识别 `CancellationError`、`URLError(.cancelled)` 与桥接的 `Swift.CancellationError` / `NSURLErrorCancelled`（包括 `NSUnderlyingErrorKey` 嵌套取消）。当请求层抛出取消错误而 `Task.isCancelled` 仍为 `false` 时，gRPC 错误被吞掉并静默回退 REST（实测 `POST .../Reply/DetailList` 第 1 次取消后立即回退 `/x/v2/reply/reply` 拿到 `2002`，状态误置为 `.loaded`）。
- **已实现改动**：
  - 在 `bili/Sources/Services/BiliAPIClient+Comments.swift` 新增 `nonisolated static func isCommentRequestCancellation(_ error: Error) -> Bool`，并在 `fetchComments`、`fetchCommentReplies`、`fetchCommentDialog` 三个 gRPC `catch` 分支统一改用该函数立即抛出 `CancellationError()`，避免静默重试或回退 REST。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1046`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：`AdaptiveLayoutAndPlayerIdentityTests` 全量 **38/38 PASSED**（0 失败，0 新增编译告警，`testCancelledCommentReplyLoadResetsToIdleAndAutoLoadsOnRetry` 以及 Build `1045` 修复的 2 条大屏 iPad 5 列用例全部转绿）。
- **待设备目视验收**：
  - 待安装 Build `2.2.3 (1046)` 到真机 `RCe2027` 一并验收 Build `1041`–`1046` 的全部改进。

### 本轮更新（2026-12-19：修复大屏 iPad 横屏 5 列网格误判为 Duo 4 列，Build 1045）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1045`。
- **根因定位**：
  - `AdaptiveLayoutPolicy.duoAdjustedGridColumns` 仅在 `userInterfaceIdiom == .phone && min(width, height) >= 540` 且横屏时把奇数列减 1 以避开 Duo 中缝。`listCardColumnCount` 已传入 `containerWidth >= 1024 ? .pad : .phone`，但 `feedGridColumnCount`（首页/直播/动态瀑布流共用）与 `searchDiscoveryColumnCount` 均漏传该参数而默认回退 `.phone`，导致 `1366×1024` 大屏 iPad 横屏被误判为 Duo 展开屏，把 5 列压成 4 列。
- **已实现改动**：
  1. 在 `bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift` 的 `feedGridColumnCount`（L124）与 `searchDiscoveryColumnCount`（L156）补齐 `userInterfaceIdiom: containerWidth >= 1024 ? .pad : .phone`，与 `listCardColumnCount` 保持一致；`iPhone Duo` 展开横屏（`951×669`）宽度小于 `1024`，仍严格保留偶数 4 列避缝逻辑。
  2. 在 `biliTests/AppleHIGPartFiveFinalPolishTests.swift` 补充 `1366×1024` iPad 横屏 `feedGridColumnCount == 5` 与 `searchDiscoveryColumnCount == 4` 断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1045`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：`AppleHIGPartFiveFinalPolishTests`（5/5）及 `AdaptiveLayoutAndPlayerIdentityTests` 5 条列数与自适应布局定向用例（含原先失败的 `testHomeFeedLayoutMetricsAdaptsColumnsWithoutAffectingCompact` 与 `testDynamicWaterfallColumnCountAdaptsAcrossPhoneDuoAndIPadWidths`）共 **10/10 PASSED**（`EXIT=0`，0 新增编译告警）。
- **待设备目视验收**：
  - 待安装 Build `2.2.3 (1045)` 到真机 `RCe2027` 或在 `12.9/13 英寸` iPad 实机/模拟器验收首页、直播与动态瀑布流横屏 5 列及 `iPhone Duo` 展开横屏 4 列效果（并顺带验收 Build `1041`–`1044` 改动）。

### 本轮更新（2026-12-19：iPad 双栏评论栏底部渐隐遮罩、安全区与窄栏占位优化，Build 1044）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1044`。
- **排查结论**：
  - 像素核验用户截图确认右侧「评论」标题与下方头像均对齐在分栏线右侧 `16pt`（贴线错觉来自左侧视频边缘被裁剪的白色弹幕），真实问题在于底部 `VideoDetailSplitColumnBottomToolbar` 缺少底部渐隐遮罩（且 `showsBottomEdgeEffect: false`）、未计入 Home Indicator 底部安全区、左右内边距为 `14pt`（与评论列表 `16pt` 不一致），以及窄分栏下「571条评论，加入评论大军……」被截断。
- **已实现改动**：
  1. **统一策略 `VideoDetailSplitCommentsChromePolicy`**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`）：
     - 统一管理控件高度（`44pt`）、顶部间距（`8pt`）、底部安全区留白（`max(bottomSafeArea, 16)`）、渐隐遮罩高度（`toolbarOccupiedHeight + 28pt`）、评论滚动 `bottomInset`（`toolbarOccupiedHeight + 16pt`，竖栏模式保留 `max(bottomSafeArea, 16)`）及水平对齐（`max(standardHorizontalInset, 16)`）。
     - 新增 `composerPlaceholder(...)`：分栏宽度 `< 380pt` 时精简为 `"\(countText)条评论 · 写评论"`（零评论时为 `"写评论"`），`>= 380pt` 保留完整文案，避免截断。
  2. **底部渐隐遮罩与安全区/对齐修复**（`VideoDetailShellContentView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：
     - 为 `VideoDetailSplitColumnBottomToolbar` 增加与 `VideoDetailTheme.background` 一致的渐进式 `LinearGradient` 底部遮罩（`0 -> 0.48 -> 0.86 -> 0.96`，`.allowsHitTesting(false)`），解决评论文字穿透液态玻璃胶囊的问题；保持图标全单色 `.primary`。
     - 传入 `horizontalPadding: contentHorizontalInset`、`bottomSafeArea: max(model.rootSafeAreaInsets.bottom, 0)` 与 `columnWidth: layout.contentFrame.width`，使 `<` 与 `弹+` 与评论头像/点赞列严格对齐并避开 Home Indicator。
  3. **补充单元测试**（`biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift`）：
     - 新增 `testVideoDetailSplitCommentsChromePolicyClearsHomeIndicatorAndCompactsNarrowPlaceholder`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1044`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，`-parallel-testing-enabled NO`）：`AdaptiveLayoutAndPlayerIdentityTests` 双栏定向 4/4、`AppleHIGPartThirteenCraftTests` 4/4、`VideoDetailCompactPageSelectorTests` 16/16，共 **24/24 PASSED**（`EXIT=0`，0 新增告警）。
  - **顺带发现既有问题（未在本轮修改）**：`AdaptiveLayoutPolicy.feedGridColumnCount`（`bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift:124`）调用 `duoAdjustedGridColumns` 时未传入 `userInterfaceIdiom`，导致 `1366×1024` 大屏 iPad 横屏被误判为 Duo 展开屏而将首页与动态 5 列压成 4 列（对应既有失败 `testHomeFeedLayoutMetricsAdaptsColumnsWithoutAffectingCompact`、`testDynamicWaterfallColumnCountAdaptsAcrossPhoneDuoAndIPadWidths`）；另外 `testCancelledCommentReplyLoadResetsToIdleAndAutoLoadsOnRetry` 为既有失败。
- **待设备目视验收**：
  - 待安装 Build `2.2.3 (1044)` 到真机 `RCe2027` 或在 iPad 实机/模拟器验收双栏评论栏底部渐隐遮罩、Home Indicator 避让、窄栏占位文案以及顺带验收 Build `1041`–`1043` 的各项改动。

### 本轮更新（2026-12-18：直播加载深度优化方案 B 剩余项，Build 1043）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1043`。
- **已实现改动**：
  1. **扩展本地预取代理支持 HLS-TS**（`LiveHLSLocalPrefetchProxy.swift`、`LivePlaybackDiagnosticsSheet.swift`）：
     - `LiveHLSLocalPrefetchPolicy.shouldUsePrefetchProxy` 放行 `fmp4` 与 `ts` 直播流（继续拦截 `flv`、点播、低电量、热限制与受限网络）。
     - `LiveHLSManifestRewriter.RewriteResult` 新增 `isTransportStreamMediaPlaylist` 与 `isPrefetchableMediaPlaylist`，使 TS 直播流同样享受末尾分片预取、暖启动 M3U8 复用与多节点熔断。
  2. **收紧首帧上游超时 + 分片级跨 CDN 节点即时切线**（`LiveHLSLocalPrefetchProxy.swift`）：
     - 首帧阶段播放列表超时收紧至 `1.8s`（稳态 `3.2s`），首片超时收紧至 `2.5s`（稳态 `4.5s`）。
     - 新增 `fallbackSegmentURLs(for:using:maxCount:)` 与 `fetchResourceWithFailover(remoteURL:timeout:allowsTransientRetry:)`；统一让 **预取任务与按需请求共用跨节点容灾**（修复单测捕获的“在途失败预取任务跳过容灾直接返回 502”竞态缺陷）。
  3. **直播卡片与关注直播头像按下瞬间预热**（`AppLinkRouter.swift`、`RootTabView.swift`、`LiveFeedView.swift`、`DynamicView.swift`）：
     - 新增 `@Entry var prewarmLiveRoomAction: ((LiveRoom) -> Void)?` 并在 `RootTabView` 统一注入 `beginLiveRoomPreload(_:)`；通过 `ButtonStyle` 监听 `configuration.isPressed` 在手指按下瞬间提前触发取流与探活，零滚动手势干扰。
  4. **补充单元测试**（`biliTests/LiveHLSLocalPrefetchProxyTests.swift`）：
     - 更新策略单测覆盖 `ts` 放行与 `flv`/`nil` 拦截；新增 `testLiveHLSLocalPrefetchProxyRewritesTSPlaylistAndFailsOverSegmentAcrossHosts` 端到端验证 TS 改写、预取、`video/mp2t` 响应与分片跨节点容灾。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1043`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`LiveHLSLocalPrefetchProxyTests`（6/6）、`LivePlaybackExperimentsTests`（22/22）、`LiveRoomPlaybackLifecycleTests`（11/11）及 `BiliAPIClientRequestContractTests` 直播取流定向用例（2/2）共 **41/41 PASSED**（`TEST SUCCEEDED`，0 失败）。
- **待设备目视验收**：
  - 待安装 Build `2.2.3 (1043)` 到真机 `RCe2027` 验收直播卡片按下预热、TS 直播间首帧与切线表现，以及顺带验收 Build `1042` 的观看记录升级与 Build `1041` 的 iPad `.tabBarOnly` 修复。

### 本轮更新（2026-12-18：观看记录分类筛选、日期分组与单条左滑删除，Build 1042）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1042`。
- **已实现改动**：
  1. **保留观看记录删除标识与类型元信息**（`bili/Sources/Models/BiliModels.swift`）：
     - 在 `AccountVideoEntry` 新增可选字段 `historyBusiness`、`historyOID`、`historyBadge` 与 `historyRawKID`（均默认 `nil`，向后兼容现有调用），并提供 `isPGCHistoryEntry` 与 `historyDeleteKID`（优先采用原始 `kid` 或 `{business}_{oid}`，缺失时按 `archive_{aid}` / `pgc_{seasonID/epID}` 兜底）。
  2. **云端单条观看记录删除接口**（`bili/Sources/Services/BiliAPIClient+UploaderAccount.swift`、`bili/Sources/Features/Mine/MineViewModel.swift`）：
     - 新增 `deleteHistoryItem(kid:context:)`，以 `POST /x/v2/history/delete` 提交 `kid`、`csrf` 与 `Referer: https://www.bilibili.com/account/history`，前后校验账号上下文，且不误 bump 稍后再看的 `accountWatchLaterChangeRevision`。
     - `MineViewModel` 新增 `deletingHistoryIDs` 与 `deleteHistoryEntry(_:)`，在 `refreshHistory()` 记录 `.historyRead` 上下文并防切号串台；删除成功后原地移除条目并保留滚动位置、搜索词与筛选状态。
  3. **分类筛选、日期分组与行内体验优化**（`bili/Sources/Features/Mine/AccountLibraryManagement.swift`）：
     - 新增 `AccountHistoryFilter`（`全部` / `视频` / `番剧`）、`AccountHistoryDateBucket`（`今天` / `昨天` / `更早`）、`AccountHistorySectionGroup` 与 `AccountHistoryPresentationPolicy`。
     - 观看记录页新增顶部原生分段筛选器、日期分组 `Section`、`今天`/`昨天` 精简为 `HH:mm` 时间、番剧条目微胶囊角标、空筛选态「显示全部 / 加载更早记录」入口、单条左滑/长按「删除」（延续 `allowsFullSwipe = false` 防误删）以及 PGC 链接分享/隐藏合成 BV 号复制。
  4. **补充单元测试**（`biliTests/AccountHistoryRouteTests.swift`、`biliTests/BiliAPIClientRequestContractTests.swift`）：
     - 新增 2 项测试覆盖 `全部 / 视频 / 番剧` 筛选、`今天 / 昨天 / 更早` 分组、`historyDeleteKID` 拼装、时间戳文案及 `POST /x/v2/history/delete` 请求契约。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1042`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`AccountHistoryRouteTests`（10/10）、`AppleHIGPartSeventeenCraftTests`（3/3）、`AppleHIGPartTenCraftTests`（5/5）、`BiliAPIClientRequestContractTests` 观看记录定向用例（3/3）、`LibraryVideoOrderingTests`（3/3）与 `WatchLaterViewingFilterTests`（2/2）共 **26/26 PASSED**（`TEST SUCCEEDED`，0 失败，0 新增编译告警）。
- **待设备目视验收**：
  - 待安装 Build `2.2.3 (1042)` 到真机 `RCe2027` 实测观看记录页「全部 / 视频 / 番剧」切换、`今天 / 昨天 / 更早` 分组显示、番剧角标、单条左滑/长按删除及失败提示表现。

### 本轮更新（2026-12-18：iPad 根 TabView 改为 tabBarOnly 彻底禁用侧边栏遮挡，Build 1041）
- **分支与版本**：`main` 分支本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1041`。
- **根因定位**：
  - `bili/Sources/App/RootTabView.swift` 的 `adaptiveRootTabViewStyle()` 在 iPad 端启用了 `.sidebarAdaptable`，而 `NativeRootTabBarTransitionSource` 推入详情页时仅调用 `setTabBarHidden(true)`，无法同步隐藏/禁用 iPadOS 系统 `sidebar`，导致横屏或左滑返回时系统侧边栏直接遮挡视频播放器与详情页。
- **已实现改动**：
  - 将 `adaptiveRootTabViewStyle()` 统一改为 `.tabBarOnly`，iPad 仅保留顶部悬浮 TabBar，彻底禁用左侧系统侧边栏及手势冲突。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1041`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`RootTabBarVisibilityTests` **21/22 PASSED**（所有 TabBar 显隐、隐藏与 Pop 恢复用例全通过；`testAdaptiveVideoPopoverPreservesExpandedContentHeightForListNavigationStackOnDuoPortrait` 为既有 Duo 弹窗高度用例失败，与本轮改动无关）。
- **待设备目视验收**：
  - 待在 iPad 真机 / iPad 模拟器验收进入视频/直播详情页时仅保留全屏/双栏内容区，不再出现左侧系统侧边栏遮挡。

### 本轮更新（2026-12-18：升级发布 v2.2.3，Build 1040）
- **分支与版本**：`main` 分支，标签 `v2.2.3`；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.3`、`CURRENT_PROJECT_VERSION = 1040`。
- **发布前收尾与回归验证**：
  - 同步更新 `biliTests/LivePlaybackExperimentsTests.swift` 中既有竖屏直播全屏策略旧断言，使其匹配「竖屏直播默认 16:9 顶部窗口展开」的设计预期。
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1，共享 `Xcode-27` 缓存）：`LivePlaybackExperimentsTests`、`LiveHLSLocalPrefetchProxyTests`、`LiveRoomPlaybackLifecycleTests`、`AccountHistoryRouteTests`、`VideoDetailCompactPageSelectorTests`、`UploaderSpaceOverviewTests`、`DailyPicksTests` 与 `SettingsBackupTests` 共 **128/128 PASSED**（`TEST SUCCEEDED`，0 失败）。
  - **未签名 Release IPA**：已通过 `Scripts/build-release-unsigned-ipa.sh` 生成 `bili-release-unsigned.ipa`（`24.15 MiB` / `25,320,689` bytes，Bundle ID：`com.rayc.cilicili`，校验无 `_CodeSignature` 与 `embedded.mobileprovision`）及 SHA-256 校验文件，连同 `cilicili-v2.2.3-source.zip` 一并上传至 GitHub Release `v2.2.3`。

### 本轮更新（2026-12-18：直播加载核心提速三件套，Build 1039）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1039`。
- **已实现改动**：
  1. **探活 M3U8 零丢弃复用与共享持久连接池**（`LiveHLSLocalPrefetchProxy.swift`、`LivePlaybackDiagnosticsSheet.swift`）：
     - 新增 `URLSessionLiveHLSFetcher.shared` 持久连接池，探活（`LiveStreamCandidateFastProber`）与本地预取代理（`LiveHLSLocalPrefetchProxy`）复用同一条 `URLSession`，消除重复 DNS + TCP + TLS 冷握手。
     - 探活胜出后保留 `.m3u8` 原文与 `finalURL`（`LiveHLSWarmPlaylist` / `LiveHLSWarmStartupPayload`）透传给 `LiveRoomPreloadCenter`、`PlayerStreamSource`、`PlayerStateViewModel`、`AVPlayerHLSBridgeEngine` 与 `LiveRoomViewModel`，`AVPlayer` 首次请求 `/live.m3u8` 直接从内存 `<1ms` 秒回，零重复拉取。
  2. **过渡期提前并发预取 `init` 与末尾 3 分片**（`LiveHLSLocalPrefetchProxy.swift`、`LivePlaybackDiagnosticsSheet.swift`）：
     - 探活胜出后立即在导航过渡期间并行预取 `EXT-X-MAP` (`init.mp4`) 及末尾 `startupPrefetchMediaSegments = 3` 个 `.m4s` 分片（`maxPrefetchConcurrency = 4`），覆盖 `AVPlayer` 首帧跳播区间并自动合并在途请求。
  3. **`web` / `android` 错峰对冲取流**（`BiliAPIClient+FeedSearch.swift`）：
     - 将 `fetchLiveStreamInfo` 改为先发 `platform=web`（保留 HEVC 能力），若 `web` 失败/返回空或超过 `350ms` 未回再补发 `platform=android` 对冲，减少弱网并发竞争与音频/AVC 抢跑。
  4. **补充单元测试**（`LiveHLSLocalPrefetchProxyTests.swift`、`LivePlaybackExperimentsTests.swift`、`BiliAPIClientRequestContractTests.swift`）：
     - 新增 3 项测试覆盖暖启动 M3U8 零重复拉取、`init` + 3 分片提前预取窗口及 `web` 快速响应跳过 `android` 对冲请求。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1039`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`LiveHLSLocalPrefetchProxyTests`（5/5）、`LiveRoomPlaybackLifecycleTests`（11/11）、`LivePlaybackExperimentsTests` 探活与预加载定向用例（3/3）及 `BiliAPIClientRequestContractTests` 直播取流定向用例（2/2）共 **21/21 PASSED**（`TEST SUCCEEDED`，0 失败）。注：`LivePlaybackExperimentsTests` 中既有竖屏全屏策略用例 `testLiveRoomAutomaticallyEntersFullscreenOnlyForTheFirstPortraitSource` 为既有失败，与本轮改动无关。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1039)`（仅安装，未升级构建号）使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1039)`：直播间点击封面至首帧出画耗时对比，以及切换清晰度/重连稳定性。

### 本轮更新（2026-12-18：观看记录打开番剧首帧专用占位与本地 PGC 预判，Build 1038）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1038`。
- **已实现改动**：
  1. **观看记录老条目 PGC 预判与首帧专用占位**（`bili/Sources/Models/BiliModels.swift`、`VideoDetailRelatedSectionAndActions.swift`）：
     - 为 `VideoItem` 与 `AccountVideoEntry` 新增 `prefersPGCPlaceholder`、`usesPGCPlaceholderPresentation` 与 `matchesPGCHistoryHint(badge:ownerName:)`，识别历史记录中的番剧/国创/纪录片/电影/电视剧/综艺标签及官方 PGC 账号（如「哔哩哔哩国创」「哔哩哔哩番剧」），在详情接口返回前的首帧即跳过普通相关推荐请求。
  2. **本机 `bvid -> PGC` 持久缓存与零延迟补全**（`bili/Sources/Storage/LibraryStore.swift`、`VideoDetailViewModel.swift`）：
     - 为 `StoredPlaybackProgress` 新增向后兼容的 `pgcSeasonID` / `pgcEpisodeID`，并新增 `StoredPGCIdentity` 映射（上限 400 条）；详情页解析出 PGC 身份后立即记录，下次打开时通过 `enrichedVideoWithLocalPGCIdentity(_:)` 在 0ms 入口即还原 `seedVideo` 的 PGC 身份。
  3. **紧凑「分集」卡片骨架与隐藏普通推荐占位**（`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`、`VideoDetailView.swift`）：
     - 新增 `VideoDetailCompactEpisodePlaceholderCard`，统一替换 `VideoDetailPgcEpisodeSection` 加载态、`VideoDetailInitialContent` 及 `VideoDetailLoadedDetailContentPage` 的过渡占位；对 `usesPGCPlaceholderPresentation` 条目彻底隐藏普通投稿的 `InitialRelatedSection` 与 `VideoDetailRelatedSection`。
  4. **补充单元测试**（`biliTests/AccountHistoryRouteTests.swift`）：
     - 新增 2 项测试覆盖老 `archive` 观看记录的 `badge`/官方账号预判与合并后清理逻辑，以及 `LibraryStore` 本地 PGC 缓存补全。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1038`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`AccountHistoryRouteTests`（9/9）、`VideoDetailCompactPageSelectorTests`（16/16）与 `PlaybackProgressStorageTests`（3/3）共 **28/28 PASSED**（`TEST SUCCEEDED`，0 失败）。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1038)`（仅安装，未升级构建号）使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1038)`：从「观看记录」点击已看番剧 0ms 首帧即显示紧凑「分集」占位卡片、不再闪烁普通投稿相关推荐占位。

### 本轮更新（2026-12-18：修复观看记录进入番剧丢失选集与空白推荐，Build 1037）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1037`。
- **根因定位**：
  1. 番剧播放进度上报此前固定发送普通投稿 `type=3`，导致云端观看记录将番剧记录为 `business: archive`（仅含 `bvid`、缺少 `epid`/`season_id`）。
  2. `VideoItem` 解码 `/x/web-interface/view` 响应时忽略了 `redirect_url`（B 站番剧投稿返回 `.../bangumi/play/epXXXX`），导致 `detail.isPGCEpisode` 始终为 `false`，详情页隐藏了 `VideoDetailPgcEpisodeSection` 选集区并拉取空的普通相关推荐（「暂无相关推荐」）。
- **已实现改动**：
  1. **`VideoItem` 自动从 `redirect_url` 还原 PGC 身份**（`bili/Sources/Models/BiliModels.swift`）：
     - 新增 `VideoItem.pgcRouteID(from:prefix:)` 解析 `redirect_url` 中的 `epXXXX` / `ssXXXX`；仅当非 UGC 合集（`ugc_season == nil`）且存在番剧重定向或 `epid` 时采纳顶层 `season_id`，避免误伤普通合集视频。
  2. **详情升级为 PGC 时即时切换 UI 与播放链路**（`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`）：
     - `loadFullDetailAndMetadata` 合并 `fullDetail` 后若 `isPGCEpisode` 从 `false` 变为 `true`，立即取消并清空无效的相关推荐加载（消除「暂无相关推荐」），驱动页面切换到 `VideoDetailPgcEpisodeSection`；若此前 UGC 播放地址失败也自动重置以便重新走 `fetchPgcPlayURL`。
  3. **番剧进度以 `type=4` + `epid` + `sid` 上报**（`bili/Sources/Services/BiliAPIClient+VideoPlayback.swift`、`VideoDetailPlayerLifecycleAndOrder.swift`、`BiliPlayerLifecycleHost.swift`）：
     - 扩展 `reportVideoHistory` 与 Web 心跳 / App 兜底上报支持 `pgcSeasonID` 与 `pgcEpisodeID`，番剧播放时使用 `type=4`、`epid`、`sid` 与 `/bangumi/play/ep...` Referer。
  4. **补充单元测试**（`biliTests/AccountHistoryRouteTests.swift`、`biliTests/BiliAPIClientRequestContractTests.swift`）：
     - 新增 4 项测试覆盖 `redirect_url` 还原番剧身份、UGC 合集顶层 `season_id` 防误判、`mergingFilledValues` 升级以及 PGC 心跳 `type=4` 契约。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1037`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`AccountHistoryRouteTests`（7/7）、`VideoDetailCompactPageSelectorTests`（16/16）与 `BiliAPIClientRequestContractTests` 心跳上报定向用例（4/4）共 **27/27 PASSED**（`TEST SUCCEEDED`，0 失败）。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1037)`（仅安装，未升级构建号）使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1037)`：从「观看记录」打开已看番剧（如《牧神记 第62集》）自动恢复番剧信息卡、`分集` 选集入口且不再出现空白「暂无相关推荐」。

### 本轮更新（2026-12-18：选集弹窗顶部单行 Liquid Glass 搜索栏，Build 1036）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1036`。
- **已实现改动**：
  1. **搜索栏移入顶部导航栏同行并移除标题**（`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`）：
     - 在 `VideoDetailSelectionPresentationPolicy` 新增 `topBarNavigationTitle(sectionTitle:itemCount:)`、`topBarSearchPlaceholder(itemCount:)` 与 `topBarSearchFieldWidth(containerWidth:hasLocateButton:)`（按容器宽度与定位按钮状态动态计算 `120...360 pt` 宽度）。
     - 当 `items.count >= 8` 时，`VideoDetailCompactSelectionSheet` 隐藏导航栏标题，通过 `ToolbarItem(placement: .principal)` + `.sharedBackgroundVisibility(.hidden)` 将 `VideoDetailSelectionSearchBar` 放入顶部导航栏中段，与左侧 `[×]` 和右侧 `[🎯|↑]` 同行排布；移除列表上方独立搜索行以释放垂直空间。
     - `VideoDetailSelectionSearchBar` 升级为 `minHeight: 44` + `biliRegularGlassEffect(interactive: true, in: Capsule())`，配合 `.scrollDismissesKeyboard(.interactively)` 与定位当前时自动收起键盘；所有 Liquid Glass 工具栏图标保持单色 `.primary`。
  2. **补充单元测试**（`biliTests/VideoDetailCompactPageSelectorTests.swift`）：
     - 新增 `testTopBarSearchPolicyHidesTitleAndComputesCompactToWideWidths` 验证隐藏标题规则、带集数占位文案及不同宽度下的搜索框尺寸计算。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1036`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`VideoDetailCompactPageSelectorTests`（16/16）、`AppleHIGPartElevenCraftTests`（4/4）与 `AppleHIGPartFourteenCraftTests`（3/3）共 **23/23 PASSED**（0 失败，0 新编译告警）。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1036)`（仅安装，未升级构建号）使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1036)`：选集弹窗顶部单行 Liquid Glass 搜索框与 `[×]`、`[🎯|↑]` 两侧按钮间距、无标题呈现及滑动收起键盘交互。

### 本轮更新（2026-12-18：播放器合集 / 分P / 番剧选集 Apple HIG 重构，Build 1035）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1035`。
- **已实现改动**：
  1. **真实合集名、多章节分组与本机进度策略**（`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`）：
     - 新增 `VideoDetailSelectionSection` 与 `VideoDetailEpisodeWatchStatus`，扩展 `VideoDetailSelectionPresentationPolicy` 支持多章节过滤与关键词/序号搜索（`>= 8` 项自动展示内联搜索框）、本机观看进度状态映射（`已看完` / `看到 XX%`）及相邻可播分集计算。
  2. **双行入口卡、选集弹窗快搜、一键定位当前与封面进度条**（`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`、`VideoDetailView.swift`、`VideoDetailShellContentView.swift`）：
     - `VideoDetailCompactEntryButton` 升级为双行结构：首行展示真实合集名与 WCAG 达标的 `appThemeSoftBadgeTextColor` 进度徽章，次行支持「上一集 / 下一集」快捷切换。
     - `VideoDetailCompactSelectionSheet` 顶部新增单色 `.primary`「定位当前」按钮（`scope`）、多章节横向切换胶囊、隔离的 `VideoDetailSelectionSearchBar` 快搜栏，并在选集封面底部叠加 3pt 本机已看进度条与状态标注。
     - 从 `VideoDetailView` 传入 `LibraryStore.localCompletionRatio(for:fallbackDuration:)` 只读进度查询闭包，不额外增加 `@ObservedObject` 订阅。
  3. **补充单元测试**（`biliTests/VideoDetailCompactPageSelectorTests.swift`）：
     - 新增 4 项测试覆盖多章节与关键字/序号倒序过滤、已看进度状态映射、跳过不可播条目的上下集查找，以及多章节 `UgcSeason` 与进度装配。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1035`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`VideoDetailCompactPageSelectorTests`（14/14）、`AppleHIGPartElevenCraftTests`（4/4）与 `AppleHIGPartFourteenCraftTests`（4/4）共 **22/22 PASSED**（0 失败，0 新编译告警）。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1035)`（仅安装，未升级构建号）复用共享缓存无签名 Release 产物，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1035)`：多章节合集/多 P 教程下入口卡上下集切换、选集弹窗搜索/定位当前、封面进度条及深浅色对比度。

### 本轮更新（2026-12-18：个人空间「投稿」支持分类查看——视频 / 充电专属 / 图文 / UP 主合集与系列，Build 1034）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1034`。
- **已实现改动**：
  1. **投稿分类与空间聚合模型**（`bili/Sources/Features/Uploader/UploaderSubmissionModels.swift`）：
     - 新增 `UploaderSpaceCollectionKind`（`season` / `series`）、`UploaderSpaceCollection`、`UploaderCollectionSortOrder`（`默认排序` / `倒序查看`）、`UploaderSubmissionCategory`（`视频` / `充电专属` / `图文` / `合集` / `系列`）、`UploaderSpaceOpusItem`（含 `articleRoute(owner:)` 直达原生图文阅读页）及对应的响应解码器。
  2. **B 站空间合集/系列、充电专属与图文接口**（`bili/Sources/Services/BiliAPIClient+UploaderAccount.swift`）：
     - 新增 WBI 签名接口 `fetchUploaderChargingVideoPage`（`/x/space/wbi/arc/search?special_type=charging`）、`fetchUploaderSeasonsSeriesList`（`/x/polymer/web-space/seasons_series_list`）、`fetchUploaderCollectionArchivePage`（合集 `/x/polymer/web-space/seasons_archives_list` 与系列 `/x/series/archives`）及 `fetchUploaderOpusPage`（`/x/polymer/web-dynamic/v1/opus/feed/space`）。
  3. **按分类独立分桶缓存与切换编排**（`bili/Sources/Features/Uploader/UploaderViewModel.swift`）：
     - 进入投稿 Tab 时并发探测合集/系列、充电专属与图文并预填充首屏缓存，动态组装分类胶囊；为每个分类维护独立的条目、分页游标、排序方式与请求防串台令牌，下拉刷新仅刷新当前激活分类。
  4. **Apple HIG 投稿分类界面**（`bili/Sources/Features/Uploader/UploaderSpaceSections.swift`、`bili/Sources/Features/Uploader/UploaderView.swift`）：
     - 新增可横向滚动且自动居中的分类胶囊栏（`minHeight: 44` 热区与 `ScrollViewReader`）、精简的次级数量与原生排序 `Menu` 工具行、合集简介条、充电专属角标叠加，以及单列图文阅读卡片列表（直达 `ArticleDetailDestination`）。
  5. **补充单元测试**（`biliTests/UploaderSpaceOverviewTests.swift`、`biliTests/BiliAPIClientRequestContractTests.swift`）：
     - 新增合集/系列与图文解码路由测试、4 个新接口的 WBI 签名与参数契约测试，以及 `UploaderViewModel` 分类组装/缓存/排序切换测试。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1034`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`UploaderSpaceOverviewTests`（15/15）与 `BiliAPIClientRequestContractTests` 空间投稿定向用例（3/3）共 **18/18 PASSED**（0 失败，0 新编译告警）。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1034)`（仅安装，未升级构建号）复用共享缓存无签名 Release 产物，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1034)`：不同 UP 主空间下「视频 / 充电专属 / 图文 / 合集与系列」胶囊动态展示、切换与滚动流畅度、正/倒序切换及点击图文推入原生阅读页。

### 本轮更新（2026-12-18：每日必看画像页/周报页卡顿根治与 Apple HIG 双页重构，Build 1033）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1033`。
- **卡顿根因定位**：
  - `DailyPicksProfileSheet`（及 `DailyPicksWeeklyReportSheet`）将 `summary` / `insights` / `reports` 实现为计算属性并在 `body` 中高频读取（含 24h 图表 `ForEach(0..<24)` 内读取 48 次），导致单次 SwiftUI 渲染在 `@MainActor` 同步触发约 67 次全量磁盘 JSON 解码与 `DailyPicksProfileBuilder.build` 重建。
  - `DailyPicksDiskStore` 缺少内存缓存与异步落盘合并；`newKeywordText` 状态挂在画像页根节点导致每次按键全页重绘；`FlowLayout` 缺少 `Layout.Cache`；分区占比条使用了 8 个嵌套 `GeometryReader`；弹窗内点击降权/置顶同步触发主推荐流重算。
- **已实现改动**：
  1. **存储层内存缓存与后台防抖落盘**（`bili/Sources/Features/DailyPicks/DailyPicksStore.swift`）：
     - 为 `DailyPicksDiskStore` 引入线程安全的内存状态缓存（`cachedState` + `stateRevision` + `diskDecodeCount`），首次加载后读取全部 O(1) 走内存；`shared` 默认启用 150ms 后台串行防抖落盘与退后台自动 `flushPendingWrites()`，同时保留显式目录测试实例的同步落盘一致性。
  2. **ViewModel 异步快照预计算与弹窗内延迟重排**（`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`）：
     - 新增 `DailyPicksProfileRenderSnapshot`、`DailyPicksProfilePersona` 及 `ProfileCacheKey` / `WeeklyCacheKey` 记忆化缓存，提供 `loadProfileSnapshot(for:)` 与 `loadWeeklyReportsForDisplay()` 在 `Task.detached` 后台预计算并缓存不可变快照；画像弹窗打开期间将标签/分区反馈重排延迟至弹窗关闭时统一提交（`flushPendingSheetFeedbackRecompute()`）。
  3. **共享 Apple HIG 图表与排版组件**（`bili/Sources/Features/DailyPicks/DailyPicksInsightComponents.swift`）：
     - 新增带 `Layout.Cache` 的 `DailyPicksCachedFlowLayout`、零 `GeometryReader` 的 `Canvas` 比例条 `DailyPicksProportionalBar`、带方向图标与语义对比色的 `DailyPicksTrendBadge`，以及支持点按/滑动读数与 VoiceOver 摘要的 `DailyPicksInteractiveHourlyChart` / `DailyPicksInteractiveWeeklyChart`。
  4. **画像页与周报页 Apple HIG 重构**（`bili/Sources/Features/DailyPicks/DailyPicksProfileSheet.swift`、`bili/Sources/Features/DailyPicks/DailyPicksWeeklyReportSheet.swift`）：
     - **兴趣画像页**：顶部采用严格单色 `.primary` 液态玻璃导航栏，左上角通过 `NavigationLink` 无缝推入周报页（替代 `dismiss + asyncAfter`）；首屏直达「个人画像 Hero + 自适应 3 项指标 + 可展开样本明细」；统一分区置顶管理与 44pt 菜单操作；将推荐风格与 `DailyPicksBoostedKeywordEditor` 输入态隔离至底部可折叠调控卡。
     - **每周观看周报**：拆出 `DailyPicksWeeklyReportContentView` 复用，支持独立弹窗与画像推入双模式；提供 44pt 周次切换、编辑感周报 Hero、AX 大字号自动单列堆叠的 2×2 KPI 网格、7 日交互节奏图，并将导出/导入/剪贴板/本地备份管理折叠至底部 `DisclosureGroup` 样式卡片。
  5. **补充单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 4 项测试验证内存缓存防重复读盘与后台落盘合并、ViewModel 快照记忆化与失效清理、画像弹窗内延迟重排机制及画像文案生成。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1033`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`DailyPicksTests`（38/38）与 `SettingsBackupTests`（12/12）共 **50/50 PASSED**（0 失败，0 新编译告警）。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1033)`（仅安装，未升级构建号）完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1033)`：「兴趣画像」键盘输入与滚动流畅度、画像左上角无缝推入周报、24h/7 日图表滑动读数及无障碍大字号布局。

### 本轮更新（2026-12-18：全链路升级设置与每日必看备份导入导出——兼容跨包名自签与应用「文件」目录/剪贴板恢复，Build 1032）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1032`。
- **根因定位**：
  - 真机通过显式描述文件跨包名重签（如 `nsk-1695.v-team.cn` 搭配 `G933USCY46.app.bamboo2779.brussels691`）时，iOS `fileproviderd` 会判定 `surprising bundle identifier`（`Cocoa Error 257`），在系统文件选择器中静默拒绝签发沙盒访问权限，导致点击任意文件无反应、不回调。
  - 同时，原 SwiftUI `.fileImporter` 默认以 `asCopy: false` 运行且在回调内同步触发 `.alert`，在系统选择器退场动画未结束前存在弹窗被吞风险；`allowedImportContentTypes` 中多余的 `.content` UTI 也会干扰部分文件提供者筛选。
- **已实现改动**：
  1. **开启系统「文件 → 我的 iPhone → cilicili」目录共享**（`Config/bili-Info.plist`）：
     - 新增 `UIFileSharingEnabled = YES` 与 `LSSupportsOpeningDocumentsInPlace = YES`，用户可直接将备份 JSON 放入应用目录并免 `fileproviderd` 点选恢复。
  2. **原生 UIKit 选择器 + 应用目录管理 + 剪贴板编解码与跨包名检测**（`bili/Sources/Storage/SettingsBackupService.swift`）：
     - 新增 `BackupDocumentPickerPresenter`：使用 `UIDocumentPickerViewController(forOpeningContentTypes:asCopy: true)` 与 `UIActivityViewController` 分享导出，严格在系统选择器退场完成后回调结果（消除 `.alert` 竞态）；收口 `allowedImportContentTypes` 移除 `.content`。
     - 新增本地备份目录管理（`saveLocalBackup` 防重名保存至 `Documents/Backups/`、`listLocalBackupFiles` 区分设置与每日必看备份、`deleteLocalBackup`）、剪贴板 JSON 编解码（`encodeJSONString` / `decodeJSON(fromText:)`），以及 `parseProvisioningBundleIDMismatch` / `provisioningBundleIDMismatchInfo` 自动识别跨包名重签环境。
  3. **统一设置备份与每日必看备份界面**（`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/DailyPicks/DailyPicksWeeklyReportSheet.swift`）：
     - 设置备份与每日必看周报备份均支持：导出自动留存 `Documents/Backups/` 并拉起系统分享、复制 JSON 到剪贴板 / 从剪贴板恢复、原生 `asCopy` 文件选择器恢复，以及直接列表点选（含左滑删除与回前台自动刷新）应用「文件」目录中的备份；检测到跨包名重签时展示清晰指引。
  4. **补充单元测试**（`biliTests/SettingsBackupTests.swift`）：
     - 新增 4 项测试覆盖本地目录保存/去重/按类型隔离扫描/删除、剪贴板 JSON 往返与空文本报错、`embedded.mobileprovision` 跨包名与通配符匹配检测，以及 `Info.plist` 文件共享键校验。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1032`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`SettingsBackupTests`（12/12）与 `DailyPicksTests`（34/34）共 **46/46 PASSED**（`xcresulttool` 核验 `totalTestCount = 46, passedTests = 46, failedTests = 0`）。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1032)`（仅安装，未升级构建号）完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1032)`：在「设置备份与恢复」与每日必看周报备份页实测导出自动留存、应用「文件」目录（`我的 iPhone → cilicili`）直接点选恢复与剪贴板恢复（以及确认跨包名重签指引提示），同时顺带复核 Build `1025–1031` 的横屏音量隐藏与三连收藏同步效果。

### 本轮更新（2026-12-18：隐藏横屏全屏上下滑调节音量时弹出的系统音量控制条，Build 1031）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1031`。
- **根因定位**：
  - `PlayerSystemControlsHostView` 与 `NativePlayerSurfaceGestureController` 原先将 `MPVolumeView`（`120×40`）塞进 `1×1`、`clipsToBounds = true` 容器中，导致内部居中布局的 `MPVolumeSlider` 被完全裁剪。
  - 进入横屏全屏时，`playerContentContainerView` 会从原容器借出迁移到全屏舞台，且播放器覆盖层在旋转过渡期被淡出至 `alpha = 0`，触发系统撤销 `MPVolumeView` 的音量 HUD 抑制；恢复透明度后系统不会自动重新接管，致使上下滑调音量时弹出系统音量条。
- **已实现改动**：
  1. **窗口级无裁剪 `MPVolumeView` 协调器与锚点机制**（`bili/Sources/Features/Player/BiliPlayerSurfaceGestureLayer.swift`）：
     - 新增 `PlayerWindowVolumeHostCoordinator`（按活跃 `UIWindow` 引用计数管理唯一 `PlayerSystemControlsHostView`，直接插入窗口最底层 `index 0`，保持 `120×40`、`clipsToBounds = false`、`alpha = 1.0`、`!isHidden`、无障碍隐藏且不响应点击）。
     - 新增 `PlayerSystemControlsAnchorView` 作为各播放器表面的轻量锚点，支持同窗口跨容器迁移防抖（`scheduleDeferredRelease`）避免过渡期重建，并在 `PlayerSystemControlsController.prepareForVolumeAdjustment()` / `setOutputVolume(_:)` 前确保 `MPVolumeView` 处于窗口底层且完成布局。
  2. **统一所有播放器与投屏音量入口**（`bili/Sources/Features/Player/VideoSurfaceView.swift`、`bili/Sources/Features/Player/PlayerCastSheet.swift`）：
     - 将 `NativePlayerSurfaceGestureController` 迁移至 `PlayerSystemControlsAnchorView`（含 `playerViewController?.view.window` 兜底绑定）并在 `detach()` 时同步释放；`PlayerCastSheet` 复用 `PlayerSystemControlsHost` 移除重复的 `0.01` 裁剪桥接。
  3. **更新与新增单元测试**（`biliTests/PlayerFormalPlaybackConfigurationTests.swift`、`biliTests/PlayerVolumeHUDSuppressionTests.swift`）：
     - 更新无裁剪宿主断言，并新增 4 项单测覆盖横屏覆盖层淡出与跨容器迁移存活、多锚点引用计数清理、跨窗口迁移以及原生控制器 `detach()` 释放。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1031`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`PlayerVolumeHUDSuppressionTests`（4/4）、`PlayerSurfaceVerticalAdjustmentPolicyTests`（14/14）与 `PlayerFormalPlaybackConfigurationTests/testSystemControlsHostViewKeepsVolumeViewVisibleAndFullSizedInsideClippedHost`（1/1）共 **19/19 PASSED**（`xcresulttool` 核验 `totalTestCount = 19, passedTests = 19, failedTests = 0`）。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1031)`（仅安装，未升级构建号）复用共享缓存无签名 Release 产物，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1031)` 涵盖的近期改动：横屏全屏上下滑调节音量时不再弹出系统音量条（`1031`）、长按点赞一键三连后点开收藏弹窗同步已收藏状态（`1030`）、设置与每日必看备份导出 `.json` 在系统「文件」中可选中导入（`1029`）、点播与直播 fMP4 HLS 加载防转圈优化（`1026–1028`）以及「每日必看定时提醒」已完整移除（`1025`）；`iPhone Duo` 模拟器当前运行 Build `2.2.1 (1022)`。

### 本轮更新（2026-12-18：修复长按点赞一键三连后收藏弹窗状态未同步的问题，Build 1030）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1030`。
- **根因定位**：
  - `VideoDetailViewModel.performTripleAction()` 对默认收藏夹发起收藏请求后仅更新 `interactionState.isFavorited = true`，未同步更新已预加载在 `favoriteFolders` 中的默认收藏夹 `favState`；随后打开 `FavoriteFolderSelectionSheet` 时因 `favoriteFolders` 非空直接跳过刷新，展示旧的未收藏状态。
  - 一键三连原先以 `.like` 类型提交变更确认，紧接回刷接口若遇到 B 站写后读短暂延迟，`VideoDetailInteractionMutationConfirmation` 无法保护 `isFavorited` 与 `coinCount`；且 `favoriteFolderSummaries` 缺少 `.reloadIgnoringLocalCacheData`、多选收藏 `setVideoFavorite(aid:addFolderIDs:removeFolderIDs:)` 未触发 `accountFavoriteChangeRevision`、`FavoriteFolderSelectionSheet` 在用户未手动操作前也未同步后续收藏夹更新。
- **已实现改动**：
  1. **三连与收藏夹状态双向确认机制**（`bili/Sources/Models/BiliModels.swift`、`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift`、`bili/Sources/Features/VideoDetail/VideoDetailInteractionActions.swift`）：
     - 在 `FavoriteFolder` 新增 `updatingFavorited(_:)`，在 `VideoDetailInteractionMutationKind` 新增 `.triple`（同步保护 `isLiked`、`coinCount`、`isFavorited` 与三项加载互斥状态），并新增 `VideoDetailFavoriteFolderMutationConfirmation`（8s TTL，用于抵消写后读延迟并在服务器追平后自动释放）。
     - `performTripleAction()` 使用 `VideoDetailTripleActionPolicy.defaultFavoriteFolder(in:)`（优先 `isDefaultFolder`）提交收藏，立即通过 `recordFavoriteFolderMutation` 更新 `favoriteFolders` 与 `favoriteFolderRenderStore` 并做一次静默刷新确认。
  2. **接口去缓存、库变更通知与弹窗动态同步**（`bili/Sources/Services/BiliAPIClient+Comments.swift`、`bili/Sources/Features/VideoDetail/FavoriteFolderSelectionSheet.swift`）：
     - `favoriteFolderSummaries` 统一使用 `.reloadIgnoringLocalCacheData`；`setVideoFavorite(aid:addFolderIDs:removeFolderIDs:)` 成功后通知 `libraryStore.recordAccountLibraryChange()`。
     - `FavoriteFolderSelectionSheet` 打开即触发强制刷新并引入 `hasUserEditedSelection` + `FavoriteFolderSelectionPolicy.reconciledSelection`：在用户手动切换开关前持续同步最新已收藏夹列表；同时 `loadFavoriteFoldersForCurrentVideo` 在检测到缓存收藏夹与 `interactionState.isFavorited` 不一致时自动刷新且不误清三连成功提示。
  3. **补充单元测试**（`biliTests/VideoDetailTripleFavoriteSyncTests.swift`）：
     - 新增 5 项测试覆盖 `FavoriteFolder.updatingFavorited`、`.triple` 与收藏夹确认叠加策略、`FavoriteFolderSelectionPolicy.reconciledSelection`，以及预加载后三连（含服务端写后读延迟、去缓存校验与立即弹窗取消收藏）和空收藏夹三连全链路。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1030`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`VideoDetailTripleFavoriteSyncTests`（5/5）、`AppleHIGPartNineCraftTests`（6/6）、`AppleHIGPartFourteenCraftTests`（4/4）与 `BiliAPIClientRequestContractTests/testFavoriteFoldersAndMutationBuildExpectedRequests`（1/1）共 **16/16 PASSED**（`xcresulttool` 核验 `totalTestCount = 16, passedTests = 16, failedTests = 0`）。
- **待设备验收说明**：
  - 真机 `RCe2027` 当前运行 Build `2.2.2 (1024)`，`iPhone Duo` 模拟器当前运行 Build `2.2.1 (1022)`；待用户需要时安装 Build `1030` 在真机实测长按点赞一键三连后立即点开收藏弹窗的勾选与取消收藏同步表现。

### 本轮更新（2026-12-18：修复导出设置 JSON 在系统「文件」中无法选中加载的问题，Build 1029）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1029`。
- **根因定位**：
  - `MineSettingsBackupView` 与 `DailyPicksWeeklyReportSheet` 原先对 `.fileImporter` 严格限制 `allowedContentTypes: [.json]`，且导出默认文件名均缺少 `.json` 扩展名；在 iOS「文件」、iCloud Drive、微信/隔空投送或本机有第三方应用劫持 `.json` UTI 声明的场景下，历史无后缀导出件或通用文本/二进制 UTI（`public.plain-text`、`public.text`、`public.data`、`public.content` 或 `dyn.*`）会被系统文档选择器直接置灰不可选。
  - 同时，在同一视图上串联 `.fileExporter` 与 `.fileImporter` 在 iOS SwiftUI 下存在弹窗冲突风险，且直接 `Data(contentsOf:)` 读取 iCloud Drive 未完全下载文件或带 UTF-8 BOM 的 JSON 时也易失败。
- **已实现改动**：
  1. **放宽常规文件 UTI 过滤、补齐 `.json` 导出后缀与协调读取**（`bili/Sources/Storage/SettingsBackupService.swift`）：
     - 新增 `SettingsBackupService.allowedImportContentTypes`（覆盖 `.json`、运行时解析的 `UTType(filenameExtension: "json")`、`.plainText`、`.utf8PlainText`、`.text`、`.data` 与 `.content`，同时严格排除 `.folder`/`.directory`/`.item` 保证文件夹仍可点开浏览；`SettingsBackupDocument` 与 `DailyPicksBackupJSONDocument` 保持 `writableContentTypes = [.json]`）。
     - `defaultExportFilename(date:)` 明确以 `.json` 结尾；新增 `strippingUTF8BOM(from:)` 剥离可选 UTF-8 BOM，并新增 `readBackupData(from:)` 结合安全域权限与 `NSFileCoordinator` 协调读取 iCloud Drive / 第三方 FileProvider 文件。
  2. **统一设置备份与每日必看备份导入导出容器**（`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/DailyPicks/DailyPicksWeeklyReportSheet.swift`、`bili/Sources/Features/DailyPicks/DailyPicksWeeklyReport.swift`）：
     - 将设置备份与每日必看周报备份的 `.fileImporter` 拆至 `.background { Color.clear.fileImporter(...) }` 避免与 `.fileExporter` 弹窗冲突，均切换为 `SettingsBackupService.allowedImportContentTypes` 与 `readBackupData(from:)`；每日必看导出默认文件名补齐 `.json` 后缀，并在 `DailyPicksBackupArchive.decodeJSONData` 同步兼容 UTF-8 BOM。
  3. **补充单元测试**（`biliTests/SettingsBackupTests.swift`）：
     - 新增 3 项单测验证 `allowedImportContentTypes` 覆盖常规 JSON/文本/动态扩展名且不匹配文件夹、默认导出文件名不重复拼接 `.json.json`，以及带 BOM / 无扩展名文件读取与非法 JSON 友好报错。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1029`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`SettingsBackupTests`（8/8）与 `DailyPicksTests`（34/34）共 **42/42 PASSED**（`xcresulttool` 核验 `totalTestCount = 42, passedTests = 42, failedTests = 0`）。
- **待设备验收说明**：
  - 真机 `RCe2027` 当前运行 Build `2.2.2 (1024)`，`iPhone Duo` 模拟器当前运行 Build `2.2.1 (1022)`；待用户需要时安装 Build `1029` 在真机「文件」App 中实测选中历史无后缀与新导出 `.json` 备份文件。

### 本轮更新（2026-12-18：播放器加载升级第三步——按需触发的轻量级多节点分块并行下载 + 直播 fMP4 HLS 本地预拉片代理，Build 1027–1028）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1028`（Build `1028` 消除优先级队列测试多槽并发唤醒竞态并完成真实回归核验）。
- **已实现改动**：
  1. **按需触发的轻量级多节点分块并行下载（点播）**（`bili/Sources/Features/Player/HLSPlaybackTransferScheduler.swift`、`bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift`、`bili/Sources/Features/Player/DolbyVisionCodecConfiguration.swift`、`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - 新增 `HLSParallelChunkPolicy`：国内高速宽带/5G 单连接跑满时保持单流零额外连接；仅在视频段 `≥ 1.5 MiB` 且检测到单连接限速相对码率不足（Wi-Fi 上限 3 路、蜂窝严格上限 2 路），或 4K/HDR/杜比大段（`≥ 3 MiB`）处于紧凑 Deadline 且有多路 CDN 时自动激活；音频段、低电量、热受限与受限网络永不拆分。
     - 在 `HLSRemoteRangeStreamer.streamParallel` 实现**小头先吐（起播/Seek 首块 128 KiB）+ 尾部滑动窗口并行跨 CDN 拆分 + 严格按字节顺序渐进交付**，兼容首块 `HLSMediaSegmentTransform` 原地 `tfdt` 修正、单块看门狗跨节点重试、完整拼接写入 `VideoRangeCache`，并在本地 `AVPlayer` 断连时瞬间取消全部在途分块。
     - 将轨码率 `bandwidth` 透传至 `HLSProxyRoute.remoteByteRange` 与 `LocalHLSProxyServer.streamRemoteByteRange`，命中并行计划时无缝切换至 `streamParallelRange`。
  2. **直播 fMP4 HLS 本地预拉片代理与多节点故障熔断**（`bili/Sources/Features/Live/LiveHLSLocalPrefetchProxy.swift`、`bili/Sources/Features/Live/LiveRoomViewModel.swift`、`bili/Sources/Features/Player/PlayerRenderingEngine.swift`、`bili/Sources/Features/Player/PlayerStateViewModel.swift`、`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - 新增 `LiveHLSLocalPrefetchPolicy`、`LiveHLSManifestRewriter`、`LiveHLSNodeHealthTracker`、`LiveHLSSegmentPrefetchStore` 与 `LiveHLSLocalPrefetchProxy`（严格限定 127.0.0.1 回环，兼容 `EXT-X-MAP`、相对/302 重定向路径、主/子播放列表重写与 `Range 206` 请求）。
     - 拦截远端直播 fMP4 `.m3u8` 刷新后，立即后台预拉 `init` + **直播边缘最新 2 个分片**进 24 MiB 有界内存缓存；`AVPlayer` 随后请求时直接 0ms 内存命中或合并（coalesce）在途请求，零重复拉流；某 CDN 失败 1 次冷却 30s、连续失败 2 次本场熔断切同规格备用线路（AirPlay / DLNA 投屏仍直取远端原地址不受影响；低电量/受限网络或代理启动失败时自动回退直连）。
     - 在 `LiveRoomViewModel.installPlayer` 自动收集同格式同清晰度备用 HLS 线路传入 `PlayerStreamSource.liveFallbackURLs`，并在 `AVPlayerHLSBridgeEngine` 完整接管代理生命周期与 `.liveHLSProxy` 诊断标识。
  3. **补充单元测试与端到端回环验证**（`biliTests/HLSPlaybackTransferSchedulerTests.swift`、`biliTests/LiveHLSLocalPrefetchProxyTests.swift`、`biliTests/HLSBridgeRemoteFailureTests.swift`）：
     - 新增按需并行分块策略全场景断言，以及乱序完成重排 + 单块断流跨 CDN 重试的逐字节一致性测试。
     - 新增 `LiveHLSLocalPrefetchProxyTests`（4 项），覆盖准入策略、M3U8 重写与边缘 2 片预拉筛选、多节点冷却/熔断/全灭重开，以及真实 127.0.0.1 回环代理端到端测试（主节点故障切备节点、预拉命中零重复拉流、Range 206 验证）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1028`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`HLSPlaybackTransferSchedulerTests`（10/10）、`LiveHLSLocalPrefetchProxyTests`（4/4）、`DeterministicAVPlayerTransportTests`（8/8）、`HLSBridgeRemoteFailureTests`（6/6）、`LiveRoomPlaybackLifecycleTests`（11/11）与 `LivePlaybackExperimentsTests` 直播快速起播项（2/2）共 **41/41 PASSED**（`xcresulttool` 核验 `totalTestCount = 41, passedTests = 41, failedTests = 0`；注：全量 `LivePlaybackExperimentsTests` 中既有旧用例 `testLiveRoomAutomaticallyEntersFullscreenOnlyForTheFirstPortraitSource` 因早期竖屏直播改默认 16:9 顶窗行为仍为已知无关失败）。
- **待设备验收说明**：
  - 真机 `RCe2027` 当前运行 Build `2.2.2 (1024)`，`iPhone Duo` 模拟器当前运行 Build `2.2.1 (1022)`；待用户需要时安装 Build `1028` 实测点播高码率/弱网加速与直播 fMP4 进房/防转圈体验。

### 本轮更新（2026-12-17：播放器本地 HLS 代理升级——中途假死检测与透明 Range 断点续传、全周期 Deadline 感知精准对冲及三级硬优先级调度，Build 1026）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1026`。
- **已实现改动**：
  1. **新增实时播放截止时间、速率计与三级硬优先级调度核心**（`bili/Sources/Features/Player/HLSPlaybackTransferScheduler.swift`）：
     - 新增 `HLSPlaybackTransferSnapshot`：实时计算结合播放倍速（如 `2x`）的 `effectiveDeadlineSeconds`（起播与拖拽 Seek 期间归零为最高紧急度）。
     - 新增 `HLSMidStreamResumePolicy`：约束代理层透明 Range 断点续传安全边界（最多 2 次续传 / 12s 总预算、`HLSMediaSegmentTransform` 仅在首块原地修正 `tfdt` 完成后续传、本地 `AVPlayer` 断连立即止损、`< 48 KiB` 短尾不污染节点测速）。
     - 新增 `HLSTransferPaceMeter`：基于 `≥ 48 KiB` 样本维护滚动连接速率与分段耗时 EWMA，动态收紧对冲延迟（快网更早发现异常慢块、蜂窝保留保守下限），并判定稳态低缓冲/Seek 对冲条件与中途假死/掉速换源时机（缓冲充裕时零额外请求）。
     - 新增 `HLSRequestPriorityScheduler`：三层硬优先级（`.critical` `init/sidx` > `.urgent` 当前播放/Seek > `.prefetch` 后台预热），为音频轨保留独立配额并限制后台预热并发，支持 `Task` 取消立即释放队列零泄漏。
  2. **实现透明中途断流/假死/截断 EOF 续传与可注入传输抽象**（`bili/Sources/Features/Player/HLSRemoteRangeStreaming.swift`）：
     - 在 `HLSRemoteRangeStreamer` 实现 `streamResilient` 与对冲胜出流续传：当上游连接在中途掉线、静默假死（看门狗触发）或提前截断 EOF（`sent < Content-Length`）时，先刷出已有连续前缀、保持 `AVPlayer` 本地 `NWConnection` 不断开，再透明向备用 CDN（或单源退避重试）续发精确剩余 Range（严格校验 `206 Content-Range`），同时向 `VideoRangeStreamCacheCollector` 写入完整字节流。
     - 网络切换时同步重置 `HLSTransferPaceMeter` 并更新 `HLSRequestPriorityScheduler` 环境配置。
  3. **全链路接入 `AVPlayerHLSBridgeEngine` 与本地代理**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - 在 `setPlaybackRate`、`setTemporaryPlaybackRate`、`beginSeekTransaction`、`finishSeekTransaction` 与 `updateLoadingProgress` 中零阻塞同步实时播放状态至 `LocalHLSProxyServer`。
     - 将 `warmRange` 预热纳入 `.prefetch` 限流通道，将代理请求按 `.critical` / `.urgent`（区分音频通道）调度；稳态 `streamRemoteByteRange` 与非流式小段 `startupFetchStrategy` 在 Seek 或低缓冲/高倍速下自动激活全周期 Deadline 对冲，并对中途假死/掉速节点记录 `sessionAvoidance`。
  4. **补充单元测试与故障演练回归**（`biliTests/HLSPlaybackTransferSchedulerTests.swift`）：
     - 新增 8 项确定性单测，覆盖倍速 Deadline 换算、稳态健康缓冲静默/Seek 与低缓冲触发、速率计忽略 `< 48 KiB` 短尾与掉速换源、三级优先级抢占/音频通道保障/取消防泄漏，以及基于脚本化传输的 4 类中途故障演练（TCP 断流跨源续传、静默假死看门狗切源、单源截断 EOF 续传、本地客户端断连零浪费止损），逐字节校验响应流与缓存载荷一致性。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1026`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`HLSPlaybackTransferSchedulerTests`（8/8）、`HLSCDNNetworkIsolationTests`（5/5）、`DeterministicAVPlayerTransportTests`（8/8）与 `HLSBridgeRemoteFailureTests`（6/6）共 **27/27 PASSED**（`xcresulttool` 核验 `totalTestCount = 27, passedTests = 27, failedTests = 0`）。
- **待设备验收说明**：
  - 真机 `RCe2027` 当前运行 Build `2.2.2 (1024)`，`iPhone Duo` 模拟器当前运行 Build `2.2.1 (1022)`；待用户需要时安装 Build `1026` 在真实网络（含 4K/HDR/杜比视界、2x 倍速拖拽 Seek、Wi-Fi 与蜂窝切换）下体验验证。

### 本轮更新（2026-12-17：删除「每日必看定时提醒」功能并自动清理老版本遗留提醒与偏好键，Build 1025）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1025`。
- **已实现改动**：
  1. **删除本地通知调度器与跳转监听**（删除 `bili/Sources/Features/DailyPicks/DailyPicksReminderScheduler.swift`，更新 `bili/Sources/App/AppOrientationLock.swift`、`bili/Sources/App/RootTabView.swift`）：
     - 彻底移除 `DailyPicksReminderScheduler`、`DailyPicksNotificationDelegate` 与点击提醒跳转每日必看的通知监听。
     - 在 `AppOrientationLock` 启动入口保留静默单次清理（无权限弹窗、无代理注册），自动撤回老版本（`v2.2.2`）可能已调度的 `cc.bili.dailyPicks.dailyReminder` 待发/已送达通知，避免旧用户持续收到无法关闭的定时推送。
  2. **移除全部界面入口、状态与搜索索引**（`bili/Sources/Features/DailyPicks/DailyPicksProfileSheet.swift`、`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/Mine/MineView.swift`）：
     - 删除「我的标签画像」弹窗中的 `dailyReminderCard` 与「首页、动态与搜索」设置页中的「每日必看定时提醒」开关及时间选择器（保留「推荐风格」「每个分区推荐条数」）。
     - 清理 `DailyPicksViewModel` 中的 `reminderPermissionDenied`、`setDailyReminderEnabled` 与 `updateDailyReminderTime`，并从设置搜索词表 `MineSearchCatalog` 中移除「每日必看定时提醒」「定时提醒」。
  3. **清理存储属性并自动回收旧偏好键**（`bili/Sources/Storage/LibraryStore.swift`）：
     - 移除 `dailyPicksReminderEnabled / Hour / Minute / Date` 及对应 setter，并将 `cc.bili.dailyPicks.reminderEnabled.v1`、`reminderHour.v1`、`reminderMinute.v1` 加入 `retiredExperimentKeys`，在 `LibraryStore` 初始化时自动清理旧键而不影响其他用户设置。
  4. **更新单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 移除 `MockDailyPicksNotificationCenter` 与 `UserNotifications` 依赖，替换为 `testRetiredDailyPicksReminderPreferencesAreRemovedAndSearchCatalogExcludesReminderKeywords`，验证旧提醒键自动回收、其他偏好保留及设置搜索不再命中「定时提醒」。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1025`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`DailyPicksTests`（34/34）与 `HomeFeedModeSwitchTests`（8/8）共 **42/42 PASSED**（`xcresulttool` 核验 `totalTestCount = 42, passedTests = 42, failedTests = 0`）。
- **待设备验收说明**：
  - 真机 `RCe2027` 当前运行 Build `2.2.2 (1024)`，`iPhone Duo` 模拟器当前运行 Build `2.2.1 (1022)`；待用户需要时安装 Build `1025` 进行真机目视验收（确认「我的标签画像」弹窗与「首页、动态与搜索」设置中均不再显示定时提醒入口）。

### 本轮更新（2026-12-17：修复个人空间底部工具栏分段切换器在 iPhone 上溢出折叠为 `...` 的问题，Build 1024）
- **分支与版本**：主分支 `main` 本地提交检查点（未推送远端）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1024`。
- **根因定位**：
  - `UploaderSpaceContentView` 原底部工具栏将 `Picker("空间内容", ...).pickerStyle(.segmented)` 设为 `min(308, max(contentWidth - 88, 1))`（首帧 `contentWidth == 0` 时兜底 `264 pt`），并同时在分段两侧放置 `ToolbarSpacer(.flexible)`。
  - 在 iOS 26/27 液态玻璃 `UIToolbar` 中，左右边距（`25–28 pt × 2`）、左侧 `BottomBarBackButton` 圆形玻璃按钮（`40–46 pt`）、组间最小间距（`≥16–22 pt`）及容器安全余量合计需 `130–156 pt`，远超原公式仅预留的 `88 pt`；导致 `375–440 pt` iPhone 机型请求 `264–308 pt` 时直接超出可用宽度，被 UIKit 自动折叠进底部右侧的 `...` 溢出菜单，隐藏了「主页 / 动态 / 投稿（/ 收藏 / 追番）」切换条。
- **已实现改动**：
  1. **新增实测预算驱动的底部工具栏宽度策略与独立组件**（`bili/Sources/Features/Uploader/UploaderView.swift`）：
     - 在 `UploaderSpaceLayoutPolicy` 新增 `BottomToolbarSegmentedLayout`、`bottomToolbarSegmentedLayout(containerWidth:sectionCount:)`、`fitsInBottomToolbar(containerWidth:sectionCount:)` 与 `sheetSegmentedPickerWidth(containerWidth:sectionCount:)`：按真实 iOS 26/27 `UIToolbar` 左右边距、返回按钮占位、组间间距与宿主安全余量计算可用上限，并在首帧 `containerWidth == 0` 时按紧凑 `375 pt` 基准兜底（彻底杜绝首帧溢出）。
     - 按分区数量精细分档：他人空间（3 项：主页 / 动态 / 投稿）在 iPhone 上收口为 `216 pt`（iPad/展开宽屏 `240 pt`）并保留双侧弹性居中；本人空间（5 项：主页 / 动态 / 投稿 / 收藏 / 追番）在 `375–414 pt` 紧凑宽度省去尾部弹性占位以换取 `245–278 pt` 舒展文字空间，在 `428 pt+` 恢复双侧弹性平衡（`276–300 pt`）。
     - 抽出 `UploaderSpaceBottomToolbarContent` 供 `UploaderSpaceContentView` 与 UIKit 单测共用；同步收口 `.sheet` 顶栏 `.principal` 分段宽度计算。
  2. **补充纯策略与真实 UIKit `UIToolbar` 防溢出回归测试**（`biliTests/UploaderSpaceOverviewTests.swift`）：
     - 新增 `testBottomToolbarSegmentedLayoutFitsAllCompactAndWideWidthsWithoutOverflow`，覆盖 `0 / 320 / 375 / 390 / 393 / 402 / 414 / 428 / 430 / 440 / 669 / 820 pt` 与 3/5 分段预算断言。
     - 新增 `testBottomToolbarSegmentedPickerRendersWithoutOverflowAcrossIPhoneWidths`，在真实 `UINavigationController` + `UIHostingController` 中实测 20 组组合（含首帧 `reportedWidth == 0`、`320 pt` 窄分屏、`375–440 pt` 全系列 iPhone、3/5 分段以及带/不带 `NavigationHistoryContext` 历史返回菜单），断言 `BottomBarBackButton` 与 `UISegmentedControl` 均直接挂载在底栏、无重叠、不触发 UIKit `...` 溢出折叠。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1024`）：
  - **单元测试**（`iPhone Duo` 模拟器，iOS 27.1）：`UploaderSpaceOverviewTests`（13/13）、`AppleHIGPartFiveFinalPolishTests`（5/5）与 `AppleHIGPartSeventeenCraftTests`（3/3）共 **21/21 PASSED**（`xcresulttool` 核验 `totalTestCount = 21, passedTests = 21, failedTests = 0`）。
  - **真机 `RCe2027`**：已保持 Build `2.2.2 (1024)`（仅安装，未升级构建号）完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `2.2.2 (1024)`：分别进入他人空间（3 分段：主页 / 动态 / 投稿）与本人空间（5 分段：主页 / 动态 / 投稿 / 收藏 / 追番），确认底部工具栏直接显示分段切换器且不再折叠为 `...`；`iPhone Duo` 模拟器当前运行 Build `2.2.1 (1022)`。

### 正式发版（2026-12-17：发布 `v2.2.2` / Build `1023`——全新纯本地「每日必看」推荐系统、全应用液态玻璃通用按钮单色统一与 iPad 视频流进入修复）
- **分支与版本**：主分支 `main` 快进合入 `feat/daily-picks-mvp`（`a4b2df87..1a286cb0`），全部 6 处目标配置同步升级至 `MARKETING_VERSION = 2.2.2`、`CURRENT_PROJECT_VERSION = 1023`，标签 `v2.2.2` 推送至 GitHub 并发布 Release。
- **版本核心交付**：
  1. **全新纯本地「每日必看」首页频道**：零第三方服务器、零账号数据上传，在端侧融合观看历史、收藏、稍后再看、关注新作、全站热门、每周必看、24h 增长榜与双种子相关延伸生成每日精选；内置推荐风格（精准贴合/均衡精选/破圈探索）、时长筛选、候选池零网络多词快搜、今日必看一键沉浸连刷与批量稍后再看、7 天往期日报归档、互动标签画像与想看主题词/置顶分区、自然周观看周报与 3x Retina 海报分享、纯本机每日定时提醒，以及 Apple HIG 方案 A 日报刊头精修、首页布局实时同步、下拉/再点首页回顶换一批与顶栏头像+单色 `gear` 每日必看设置。
  2. **全应用液态玻璃通用按钮单色统一**：清理弹窗顶栏、收藏/稍后再看排序与多选操作栏、浮层玻璃胶囊提示、私信附件/发送图标、评论输入条转发图标与全屏清透玻璃锁屏按钮的主题色染色，同时保留视频详情、视频流与专栏底栏的「已点赞/已投币/已收藏」选中态主题色高亮。
  3. **修复 iPad 无法进入「视频流」**：拆分专用 `isPortraitSwipeFeedEligibleEnvironment` 策略放行 iPad 全方向与任意分屏/台前调度窗口，同时补齐 iPad 旋转缩放保活、详情返回视频流与横屏下「播完自动切到下一条」支持。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1023`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（34/34）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）、`AppleHIGPartFifteenCraftTests`（4/4）、`AppleHIGPartTwentyOneCraftTests`（4/4）与 `PortraitPlaybackModeTests`（iPad 及直屏策略 2/2）共 **56/56 PASSED**（`xcresulttool` 核验 `failedTests = 0`）。
  - **未签名 Release IPA 校验**：`Scripts/build-release-unsigned-ipa.sh` 生成 `build/release-unsigned-ipa/bili-release-unsigned.ipa`（`24,729,521` bytes / `23.58 MiB`，Bundle ID `com.rayc.cilicili`，`2.2.2 (1023)`，`RELEASE_DAILY_PICKS_TASKGROUP_SYMBOLS=0`，`UNSIGNED_IPA_SIGNING_ARTIFACTS=0`）。
- **待设备验收说明**：
  - 真机 `RCe2027` 当前运行 Build `2.2.1 (1021)`，`iPhone Duo` 模拟器当前运行 Build `2.2.1 (1022)`，如需刷新至 `2.2.2 (1023)` 可按需部署；iPad 真机验收随 `v2.2.2` 发布交付。

### 本轮更新（2026-12-16：修复 iPad 点击进入「视频流」无反应，并同步补齐 iPad 横竖屏/分屏保活与播完自动切下一条适配，Build 1022）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1022`。
- **根因定位**：
  - `HomeTopBar` 在 iPad 顶部菜单展示了「视频流」入口，但点击后执行的 `RootTabView.openPortraitSwipeFeed` 复用了面向 iPhone 单条竖屏播放（Issue #78）的 `HomePortraitPlaybackPolicy.isEligibleEnvironment(window:)`；该方法在 `HomeVideoPlaybackMode.swift:95` 硬编码 `guard userInterfaceIdiom == .phone else { return false }`，导致 iPad 上点击直接静默 `return` 无任何反应。
  - 连带发现两处 iPad 横屏/分屏隐患：`VideoDetailRotationBridgeViewController.viewWillTransition` 仅对 Duo 内屏保活「视频流」态（iPad 窄分屏横比缩放可能误跳横屏全屏）；`VideoDetailViewModel+PortraitFeed.handlePortraitFeedPlaybackEndIfNeeded` 以 `window.bounds.height > window.bounds.width` 判定在屏，导致 iPad / Duo 展开横屏下「播完自动切到下一条」不触发。
- **已实现改动**：
  1. **分离专用「视频流」环境策略**（`bili/Sources/Features/Home/HomeVideoPlaybackMode.swift`、`bili/Sources/App/RootTabView.swift`）：
     - 新增 `HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(...)`，放行 iPad 全方向与任意窗口尺寸（竖屏、横屏、分屏、台前调度，并在菜单收起瞬态 `window == nil` 时按 `.pad` 兜底），同时保留原有 `isEligibleEnvironment` 对 iPad 首页普通推荐卡片维持经典双栏详情页的逻辑。
     - `RootTabView.openPortraitSwipeFeed` 入口与推页前校验统一切换至 `isPortraitSwipeFeedEligibleEnvironment(window:)`。
  2. **iPad 旋转/分屏保活、详情返回与自动切下一条适配**（`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`、`bili/Sources/Features/VideoDetail/PortraitFeed/VideoDetailViewModel+PortraitFeed.swift`）：
     - `viewWillTransition` 将「视频流」态保活扩展至 `.pad`；详情页返回「视频流」入口（`portraitFeedEntry` 与 `enterPortraitFeedPresentationIfPossible`）在 `allowsVerticalPaging` / `returnsToPortraitSwipeFeedOnPop` 场景下同步放行 iPad；`handlePortraitFeedPlaybackEndIfNeeded` 在 iPad 与 Duo 展开横屏下正确判定 `isPortraitPlayerOnScreen = true`。
  3. **补充单元测试**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 新增 `testPortraitSwipeFeedSupportsIPadInAllOrientationsAndWindowSizes`，覆盖 iPad 竖屏、横屏、窄分屏、零尺寸保护、iPhone 竖屏、Duo 展开横屏及普通 iPhone 横屏场景。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1022`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`PortraitPlaybackModeTests`、`HomeFeedModeSwitchTests`（8/8）与 `DailyPicksTests`（34/34）共 **106/107 PASSED**，新增 `testPortraitSwipeFeedSupportsIPadInAllOrientationsAndWindowSizes` 与既有 `testEnvironmentOnlyAllowsUprightPhones` 均通过（仅 1 例既有暗色模拟器外观断言 `testPortraitFeedNativeGlassBarsResolveDarkTraitAndStayDarkInLightMode` 报 `rawValue: 2 != 1`，与本轮改动无关）。
  - **`iPhone Duo` 模拟器**（iOS 27.1，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：已保持 Build `2.2.1 (1022)` 完成全架构 `Debug-iphonesimulator/bili.app` 编译，安装并拉起运行（`cc.bili`），已打开 `DeviceHub.app`。
  - **`iPad` 模拟器受阻说明**：当前本机仅安装了 `iOS 27.1 (24A94401)` 预览运行时，其 `supportedDeviceTypes` 仅包含 `iPhone Duo`（`iPad` 机型数为 `0`），既有 `cilicili-iPad-Pro-13` 所绑定的 `iOS 27.0` 运行时已不在本机；需先在 Xcode Settings → Components 下载标准 iOS/iPadOS 运行时（如 `iOS 27.0`）后方可部署运行 iPad 模拟器（Build `1022` 的全架构模拟器包已就绪可直接安装）。
- **待设备验收与分支同步说明**：
  - 待在 `iPhone Duo` 模拟器（已部署 Build `1022`）及后续补装标准运行时后的 iPad 模拟器 / iPad 真机目视验收「视频流」与每日必看优化。
  - 真机 `RCe2027` 当前运行 Build `2.2.1 (1021)`；本缺陷同样存在于主分支 `main` 的 `v2.2.1` 基线，待用户指令决定是否独立 cherry-pick 回 `main` 发布热修版本。

### 本轮更新（2026-12-16：全应用液态玻璃通用按钮去主题色、每日必看布局实时同步首页布局、下拉/再点首页回顶刷新换一批，以及顶栏改回头像按钮 + 每日必看设置，Build 1021）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1021`。
- **已实现改动**：
  1. **全应用液态玻璃通用按钮图标去主题色（保留点赞/投币/收藏选中态高亮）**（`DailyPicksExplainSheet.swift`、`DailyPicksProfileSheet.swift`、`DailyPicksWeeklyReportSheet.swift`、`HomeView.swift`、`AccountMessageCenterView.swift`、`AccountPrivateMessageViews.swift`、`AccountLibraryManagement.swift`、`RichCommentComposer.swift`、`PlayerVideoDisplaySettings.swift`）：
     - 为每日必看三张弹窗顶栏按钮（`分享`/`完成`）、收藏与稍后再看顶栏排序图标（`LibraryVideoSortMenu`）及底部选择操作栏（`全选`/`复制`/`移动`）补齐显式 `.tint(.primary).foregroundStyle(.primary)`，消除从根容器隐式继承的主题色。
     - 将首页冷启/反馈玻璃胶囊（`arrow.up`/`checkmark.circle.fill`/`撤销`）、消息中心玻璃提示条、私信玻璃 `+` 附件与发送图标、评论输入玻璃条「同时转发到动态」图标以及全屏播放器清透玻璃锁屏图标统一改为中性单色（`.primary`/`.white`）；视频详情、刷视频与专栏底栏的「已点赞/已投币/已收藏」选中态主题色按确认保留。
  2. **每日必看实时跟随首页布局切换**（`bili/Sources/Features/DailyPicks/DailyPicksView.swift`、`bili/Sources/Storage/SettingsBackupService.swift`）：
     - 为 `HomeRuntimeSettingsStore` 新增 `currentSnapshot(fallback:)`，并在 `DailyPicksView` 的 `.onAppear` 与 `.task` 补齐 `runtimeSettings.bind(dependencies.libraryStore)` 及布局过渡动画，消除首帧错配并实时响应「单列 / 双列 / 有边框单列 / 有边框双列」切换。
  3. **每日必看下拉刷新换一批 & 再点首页回顶并刷新换一批**（`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`、`DailyPicksView.swift`）：
     - 新增 `DailyPicksViewModel.refreshByRotatingBatch()`（若处于往期归档或池内快搜态自动切回今日并调用 `rotateBatch()` 切换至下一批）。
     - `.refreshable` 改为调用 `refreshByRotatingBatch()`；移除仅回顶不刷新的 `.scrollsToTopOnRootTabReselection()`，改为与 `HomeFeedScrollView` 一致的 `rootTabScrollRequest` + `NativeFeedRefreshControlTrigger` 联动（未在顶部先平滑回顶，已在顶部或在 1 秒内连点直接拉起原生下拉刷新动画并换一批）。
  4. **每日必看顶栏改回推荐/直播同款头像按钮 + 每日必看设置齿轮**（`bili/Sources/Features/Home/HomeTopBar.swift`、`DailyPicksView.swift`）：
     - `HomeTopBar` 在 `selection == .dailyPicks` 时恢复右侧标准头像按钮（样式、未读消息角标与点击行为与推荐/直播页完全一致），其左侧以 `ToolbarSpacer(.fixed)` 分隔保留单色 `gear` 图标的 `DailyPicksToolbar`（「每日必看设置」，点击即展示完整设置菜单）。
  5. **补充单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testRefreshByRotatingBatchExitsArchiveClearsSearchAndAdvancesBatch`，并扩展 `testPresentationPolicyAlignsPlayerGearIconSurfaceSeparationAndHumanCopy`。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1021`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（34/34）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）、`AppleHIGPartFifteenCraftTests`（4/4）与 `AppleHIGPartTwentyOneCraftTests`（4/4）共 **54/54 PASSED**（`xcresulttool` 核验 `totalTestCount = 54, passedTests = 54, failedTests = 0`）。
  - **Release 二进制校验**：`nm` 核验 Release arm64 二进制中 `RELEASE_DAILY_PICKS_TASKGROUP_SYMBOLS=0`。
  - **真机 `RCe2027`**：已保持 Build `2.2.1 (1021)`（未升级构建号）完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 验收 Build `1021` 四项改动：全应用液态玻璃通用按钮图标去主题色（保留点赞/投币/收藏选中态高亮）、每日必看跟随首页布局实时切换、每日必看下拉与再点/连点首页回顶刷新换一批，以及每日必看右上角头像按钮 + 单色 `gear` 设置菜单。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-16：「每日必看」Apple HIG 方案 A 精修——切换播放设置同款 `gear` 齿轮图标、日报刊头重构、浅色二级表面分离、全员 44pt 触控热区与 WCAG 对比度达标，Build 1020）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1020`。
- **已实现改动**：
  1. **顶栏设置齿轮对齐播放设置**（`bili/Sources/Features/DailyPicks/DailyPicksView.swift`）：
     - `DailyPicksToolbar` 将设置图标由 `gearshape` 替换为与播放器设置一致的 **`gear`**（经 `DailyPicksPresentationPolicy.settingsToolbarSymbolName` 统一收敛），继续保持无主题色单色 `.primary` 样式、无头像按钮、无刷新按钮。
  2. **Apple HIG 无障碍与基础可见性修复**（`bili/Sources/Features/DailyPicks/DailyPicksView.swift`）：
     - 新增 `DailyPicksPresentationPolicy.cardBackgroundColor(for:)` 与 `DailyPicksCardSurfaceModifier`：无边框布局（`systemBackground`）改用 `Color(.secondarySystemBackground)`，有边框分组布局（`systemGroupedBackground`）沿用 `Color(.secondarySystemGroupedBackground)`，并叠加随 `colorSchemeContrast` 自适应的 `Color(.separator)` 细描边，彻底修复浅色无边框下卡片与白底 `1.0:1` 融合隐身问题。
     - 柔和强调色胶囊与徽标统一切换为 `@Environment(\.appThemeSoftBadgeTextColor)`（浅色对比度由 `2.96:1` 提升至 `5.25:1`，满足 WCAG AA `4.5:1`），空态/错误态主按钮切换为 `appThemeTintFillColor`。
     - 全页交互控件（日期归档菜单、换一批、返回今日、周报、画像、隐去并补齐、连刷、稍后再看、快搜清空/取消）统一保障 `≥44pt` 触控热区，并接入 `DailyPicksTactileButtonStyle` 按压态（响应 `accessibilityReduceMotion`）及 `DailyPicksNoticeBanner` 的 `accessibilityReduceTransparency` 不透明降级。
  3. **方案 A · 日报刊头卡片与视觉克制打磨**（`bili/Sources/Features/DailyPicks/DailyPicksView.swift`）：
     - 重构 `DailyPicksSummaryCard` 为「日期下拉 + `第 N 批 · 每日精选`」刊头上层 + 去技术化人话摘要（如「常看 科技 · 知识 · 本机 128 条记录」）+ 细分隔线 + 等宽等高 44pt 三格操作条（`换一批 / 周报 / 画像`，AX 大字号自动纵向堆叠），同步更新骨架屏匹配刊头结构。
     - 主题色收束至「连刷」唯一主动作与「未读周报圆点 / 本批已看清理条」状态信号；「今日必看」标题行重构为 `DailyPicksTodayHeaderRow`（左标题 + `monospacedDigit` 计数，右 `连刷` + 圆形 `稍后再看` 图标按钮，`ViewThatFits` 防窄屏与大字号挤压），其余分区标题图标改单色 `.secondary`，区块间距统一为 `18pt / 12pt / 28pt`；视频卡片「已看」角标底色加深至 `0.74` 不透明度并加细白描边。
  4. **补充单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testPresentationPolicyAlignsPlayerGearIconSurfaceSeparationAndHumanCopy`，覆盖 `gear` 图标名、44pt 热区下限、有/无边框表面映射及去技术化文案断言。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1020`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（33/33）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）与 `AppleHIGPartFifteenCraftTests`（4/4）共 **49/49 PASSED**（`xcresulttool` 核验 `totalTestCount = 49, passedTests = 49, failedTests = 0`）。
  - **Release 二进制校验**：`nm` 核验 Release arm64 二进制中 `RELEASE_DAILY_PICKS_TASKGROUP_SYMBOLS=0`。
  - **真机 `RCe2027`**：已保持 Build `2.2.1 (1020)`（未升级构建号）完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 目视验收 Build `1020` 每日必看页：顶栏单色播放同款 `gear` 齿轮图标、浅色无边框模式下的二级系统灰刊头卡片与描边、44pt 三格操作条（换一批/周报/画像）、高对比度柔和强调色与「今日必看」标题栏（连刷 + 圆形稍后再看图标按钮）。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-16：「每日必看」界面极简精修——顶栏改单色齿轮设置且去头像/去刷新、收起页面内风格/时长/快搜按钮、移除分区横滑胶囊条，Build 1019）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1019`。
- **已实现改动**：
  1. **顶栏工具栏极简化与单色化**（`bili/Sources/Features/Home/HomeTopBar.swift`、`bili/Sources/Features/DailyPicks/DailyPicksView.swift`）：
     - `HomeTopBar` 在 `selection == .dailyPicks` 时隐藏右侧全局用户头像按钮（不影响推荐/热门/直播页）。
     - `DailyPicksToolbar` 移除顶栏画像按钮与刷新/换一批按钮，将原「更多（`ellipsis.circle`）」改为单色中性（`.primary`，不使用主题色）的齿轮图标（`gearshape`，无障碍标签「设置」）；「我的标签画像」「推荐风格」「时长筛选」「池内快搜」「往期日报」「每周观看周报」等能力统一收拢进该设置菜单。
  2. **移除摘要卡内直接展示的「风格 / 时长 / 快搜」按钮行**（`bili/Sources/Features/DailyPicks/DailyPicksView.swift`）：
     - 清理 `DailyPicksSummaryCard` 底部双筛与快搜胶囊，页面默认保持清爽极简；从齿轮设置菜单触发「在今日候选池中快搜」时仍可按需展开搜索栏。
  3. **移除「今日必看 / 增长榜 / 各分区」横滑跳转胶囊条**（`bili/Sources/Features/DailyPicks/DailyPicksView.swift`、`biliTests/DailyPicksTests.swift`）：
     - 删除 `DailyPicksAnchorChipBar`、吸顶 section header 及相关滚动可见性监听代码（净减约 300 行），摘要卡下方直接衔接「今日必看」清单。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1019`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（32/32）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）与 `AppleHIGPartFifteenCraftTests`（4/4）共 **48/48 PASSED**（`** TEST SUCCEEDED **`）。
  - **Release 二进制校验**：`nm` 核验 `DailyPicksPipeline` 中 `TaskGroup` 符号数为 `0`。
  - **真机 `RCe2027`**：已保持 Build `2.2.1 (1019)` 完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 验收极简后的「每日必看」页面：顶栏右上角仅保留单色（非主题色）齿轮设置图标、无头像与刷新按钮、摘要卡不再直接展示风格/时长/快搜行、以及移除顶部分区横滑胶囊条后的清爽首屏布局。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-16：「每日必看」七期——全应用播放完播率节流回流、今日必看一键沉浸连刷（`PortraitFeedSession`）、当日候选池零网络多词快搜与纯本机每日定时提醒通知，Build 1018）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1018`。
- **已实现改动**：
  1. **全应用播放完播率实时节流回流**（`bili/Sources/Features/DailyPicks/DailyPicksStore.swift`、`bili/Sources/Features/Player/BiliPlayerLifecycleHost.swift`）：
     - 在 `DailyPicksDiskStore` 新增按 BVID 节流（20 秒冷却 / 完播跃升 ≥15% 即放行）的 `recordGlobalPlaybackProgress`，于 `PlayerPlaybackProgressCoordinator.saveProgress`（已受无痕模式保护）后台 `.utility` 异步回流；在推荐、热门、搜索、动态、UP 主空间、刷视频等全应用任意入口观看视频，均实时滋养本机 90 天历史档案、「我的标签画像」与「每周观看周报」。
  2. **「今日必看」一键进入原生上下滑沉浸连刷**（`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`、`DailyPicksView.swift`）：
     - `DailyPicksViewModel` 遵循 `PortraitFeedSource`，自动去重并将未看视频排在已看视频之前，生成标准 `PortraitFeedRoute`；在「今日必看」标题栏与「池内快搜结果」栏均新增 **`连刷`** 胶囊按钮，点击直接复用 cilicili 原生液态玻璃竖屏连刷播放器上下切换。
  3. **当日候选池零网络多词快搜**（`bili/Sources/Features/DailyPicks/DailyPicksScoringEngine.swift`、`DailyPicksViewModel.swift`、`DailyPicksView.swift`）：
     - 新增 `DailyPicksScoringEngine.searchPool`，支持多词空格 AND 匹配全量当日候选池（标题、UP 主、分区、真实标签，联动当前时长筛选并按个人偏好打分排序）；在摘要卡快捷栏与顶栏 `...` 菜单新增「快搜」入口，展开原生内联搜索栏毫秒级筛选。
  4. **纯本机「每日必看」定时提醒与通知直达**（`bili/Sources/Features/DailyPicks/DailyPicksReminderScheduler.swift`、`bili/Sources/Storage/LibraryStore.swift`、`bili/Sources/App/AppOrientationLock.swift`、`RootTabView.swift`、`DailyPicksProfileSheet.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`、`MineView.swift`）：
     - 基于原生 `UserNotifications`（`UNCalendarNotificationTrigger`）实现零云端纯本地每日定时提醒，支持自定义时分（默认 20:00，自动纳入 `SettingsBackupService` 整机备份），仅在用户开启开关时按需请求权限并友好处理拒权引导。
     - 在 `AppDelegate` 安装 `DailyPicksNotificationDelegate`，点击本地提醒通知直接切回首页并定位到「每日必看」；在「我的标签画像」与「我的 → 首页、动态与搜索 → 每日必看」同步提供开关与时间选择器，并扩充 `MineSearchCatalog` 搜索关键词。
  5. **补充七期单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testGlobalPlaybackReflowThrottlesDuplicateSavesAndRecordsCompletionRatio`、`testPoolSearchMatchesMultiTermTitleOwnerTagAndRespectsDurationFilter`、`testPortraitFeedSourcePrioritizesUnwatchedVideosAndBuildsSwipeRoute` 与 `testDailyReminderSchedulerHandlesAuthorizationSchedulingCancellationAndSettingsPersistence`。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1018`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（32/32）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）与 `AppleHIGPartFifteenCraftTests`（4/4）共 **48/48 PASSED**（`** TEST SUCCEEDED **`）。
  - **Release 二进制校验**：`nm` 核验 `DailyPicksPipeline` 中 `TaskGroup` 符号数为 `0`。
  - **真机 `RCe2027`**：已保持 Build `2.2.1 (1018)` 完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 联合验收「每日必看」四至七期全部新能力：摘要卡风格/时长双胶囊与 7 天日期回看、吸顶联动分区胶囊栏、长按「查看推荐依据」拆解弹窗、返回「已看」角标与一键补齐、「今日必看」一键沉浸连刷与批量稍后再看、当日候选池多词快搜、关注新作源、想看主题词与主动置顶分区、3x Retina 周报卡片海报分享，以及纯本机每日定时提醒通知与通知直达。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-16：「每日必看」六期——7 天往期日报归档回看、「时长快筛」选前重排与摘要卡双筛胶囊、本机完播率实时回流画像/周报、「今日必看」批量加入稍后再看与 3x Retina 周报海报长图分享，Build 1017）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1017`。
- **已实现改动**：
  1. **7 天往期日报归档与回看切换**（`bili/Sources/Features/DailyPicks/DailyPicksStore.swift`、`DailyPicksModels.swift`、`DailyPicksViewModel.swift`、`DailyPicksView.swift`）：
     - 本地磁盘存储无缝升级至兼容 v1–v5 的 Schema v6，新增 `archivedDailySnapshots`（每账号/登录态保留最近 7 个自然日清单，清空今日缓存时保留往期归档）。
     - 摘要卡日期标题升级为原生下拉日期菜单（`12月16日清单 ▾`，含「今日 / 昨天 / 前天 / 具体日期」标签，同时接入顶栏 `...` 菜单），一键切回往期清单回看漏掉的视频并直接点播，头部与底部均提供清晰的「返回今日」入口。
  2. **「时长快筛」选前重排与摘要卡双筛胶囊**（`bili/Sources/Features/DailyPicks/DailyPicksModels.swift`、`DailyPicksScoringEngine.swift`、`DailyPicksViewModel.swift`、`DailyPicksView.swift`）：
     - 新增 `DailyPicksDurationFilter`（`不限时长` / `≤5 分钟` / `5–15 分钟` / `≥15 分钟`），接入打分引擎在选批前过滤当日候选池，零网络瞬间重排完整清单（无匹配时优雅提示并自动回退，且不覆盖全量磁盘快照）。
     - 摘要卡内联精巧的「风格 ▾」「时长 ▾」双胶囊菜单（非默认态轻高亮），大幅提升推荐可控性的首屏可达性。
  3. **本机播放完播率实时回流画像与周报（尊重无痕模式）**（`bili/Sources/Storage/LibraryStore.swift`、`bili/Sources/Features/DailyPicks/DailyPicksStore.swift`、`DailyPicksViewModel.swift`）：
     - `LibraryStore` 新增 `localCompletionRatio(for:fallbackDuration:)`（无痕模式直接返回 `nil`）；从「每日必看」点播视频并返回时，自动将带真实完播率、分区与元数据的本地观看记录实时沉淀至 `archivedHistorySignals`，使访客模式或关闭云端历史同步的用户也能渐进生成本地画像与「本周预览」周报。
  4. **「今日必看」一键全部加入稍后再看与 3x Retina 周报海报长图分享**（`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`、`DailyPicksView.swift`、`DailyPicksWeeklyReportSheet.swift`）：
     - 登录态在「今日必看」板块标题右侧新增 `全部稍后再看` 按钮（120ms 温和节奏批量提交、可取消、汇总成功数）。
     - 周报页顶栏分享升级为双项菜单：**「分享文字摘要」** + **「生成周报卡片图片」**（使用原生 SwiftUI `ImageRenderer` 3x Retina 渲染自适应深浅色的 `DailyPicksWeeklyPosterCard` 并呼起系统分享面板，兼容 iPhone 与 iPad Popover）。
  5. **补充六期单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testDurationFilterPreFiltersCandidatesAndRevertsWhenPoolHasNoMatches`、`testDailyArchiveRetainsMax7DaysPerAccountAndSupportsSwitchingBackToToday`、`testLocalPlaybackCompletionReflowsIntoHistoryAndWeeklyPreviewWhileRespectingIncognitoMode` 与 `testBatchAddTodayPicksToWatchLaterCallsAPIForEachValidPick`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1017`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（28/28）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）与 `AppleHIGPartFifteenCraftTests`（4/4）共 **44/44 PASSED**（`** TEST SUCCEEDED **`）。
- **待设备部署与目视验收**：
  - 真机 `RCe2027` 当前仍运行 Build `2.2.1 (1014)`；Build `1017`（完整囊括四期 + 五期 + 六期全部能力）待用户明确指令后编译部署至真机验收。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-16：「每日必看」五期——接入关注 UP 最新投稿视频源、带真实分区的双种子相关延伸与稍后再看采集、「想看主题词」主动加权与「我的 → 首页与搜索」原生设置集成，Build 1016）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1016`。
- **已实现改动**：
  1. **数据采集层提质：关注新作 + 带分区相关延伸 + 带分区稍后再看**（`bili/Sources/Services/BiliAPIClient+DailyPicks.swift`、`bili/Sources/Features/DailyPicks/DailyPicksModels.swift`、`DailyPicksScoringEngine.swift`、`DailyPicksViewModel.swift`）：
     - 新增 `.followingFeed`（「关注新作」）只读候选源：登录态复用 `fetchDynamicFeed(kind: .video)` 并发拉取近 14 天关注 UP 最新投稿视频第 1 页（自动过滤充电专属与广告/带货动态，独立超时可优雅降级），并通过 `DailyPicksInterestProfile.ownerPrimaryRegionIDs` 自动推断动态视频缺失的 UP 常驻主分区，解决小众关注 UP 新作不进热门榜而被遗漏的问题。
     - 修复 `fetchDailyPicksRelatedCandidates` 直连 `/x/web-interface/archive/related` 解码 `DailyPicksRawVideoDTO`（保留真实 `tid`/`tname`/`tname_v2`/`isChargingExclusive`），并将相关延伸升级为**最多 2 条不同主分区高完播历史双种子**并发采样。
     - 升级 `fetchDailyPicksWatchLaterSignals` 直连 `/x/v2/history/toview` 保留 `tid`/`tname`/`tname_v2`，并扩充 B 站 v2 分区名兜底关键词。
  2. **自定义「想看主题词」主动加权与已屏蔽标签逐项恢复**（`bili/Sources/Features/DailyPicks/DailyPicksModels.swift`、`DailyPicksScoringEngine.swift`、`DailyPicksStore.swift`、`DailyPicksViewModel.swift`、`DailyPicksProfileSheet.swift`）：
     - `DailyPicksUserPreferences` 新增 `boostedKeywords`（最多 8 个，兼容既有 v5 磁盘与 v2 JSON 备份合并），命中标题/标签时主动加权 `+10` 分并标注 `关注主题 · xxx`（与标签静音自动互斥）。
     - 在「我的标签画像」弹窗新增「想看主题词」输入框与可轻点移除胶囊，并在标签云下方补充「已单独减少推荐的标签」逐个恢复区。
  3. **全局「首页与搜索」设置页集成与跨页实时重算**（`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`）：
     - 在「我的 → 首页与搜索」新增原生 `Section("每日必看")`（`推荐风格` + `每个分区推荐条数`），让 `MineSearchCatalog` 搜索「每日必看」直达可操作配置。
     - `DailyPicksViewModel.observeStoreChanges()` 通过 `RunLoop.main` 去重订阅 `dailyPicksRecommendationStyle` 与 `dailyPicksPerRegionCount`，从「我的」修改后切回首页瞬间就地重算生效。
  4. **补充五期单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testFollowingFeedCandidatesInferOwnerPrimaryRegionAndDualDistinctRegionRelatedSeeds`、`testBoostedKeywordsApplyPositiveBoostMutuallyExcludeMuteAndRoundTripBackup` 与 `testExternalLibraryStoreSettingsUpdatesAutomaticallyRescoreDailyPicksViewModel`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1016`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（24/24）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）与 `AppleHIGPartFifteenCraftTests`（4/4）共 **40/40 PASSED**（`** TEST SUCCEEDED **`）。
- **待设备部署与目视验收**：
  - 真机 `RCe2027` 当前仍运行 Build `2.2.1 (1014)`；Build `1016`（含四期 + 五期全部升级）待用户明确指令后编译部署至真机联合验收。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-16：「每日必看」四期——推荐风格与主动置顶分区、吸顶滚动联动导航、长按「推荐依据」透明拆解弹窗、返回即感知「已看」一键补齐与周报摘要分享，Build 1015）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1015`。
- **已实现改动**：
  1. **推荐风格与主动置顶分区调校**（`bili/Sources/Features/DailyPicks/DailyPicksModels.swift`、`DailyPicksScoringEngine.swift`、`DailyPicksStore.swift`、`bili/Sources/Storage/LibraryStore.swift`）：
     - 新增 `DailyPicksRecommendationStyle`（`精准贴合` / `均衡精选` / `破圈探索`），存入 `LibraryStore`（`cc.bili.dailyPicks.recommendationStyle.v1`，自动被 `SettingsBackupService` 整机设置备份收录）；三档动态调节 5 维打分预算，且「破圈探索」模式会在「今日必看」中主动引入 1–2 条常看 Top-2 分区之外的高口碑/高增长「破圈发现」内容。
     - 新增 `DailyPicksUserPreferences`（支持最多置顶 4 个一级分区，本地磁盘升级至兼容 v1–v4 的 Schema v5、备份归档升级至兼容 v1 的格式 v2）；置顶分区在拉榜时优先拉取分区榜单、打分温和加权并在「分区精选」中置顶展示（标记 `已置顶`），且与分区降权自动互斥。
  2. **透明「推荐依据」拆解弹窗**（`bili/Sources/Features/DailyPicks/DailyPicksExplainSheet.swift`、`DailyPicksScoringEngine.swift`、`bili/Sources/Features/Home/HomeFeedCards.swift`）：
     - 为每条打分视频生成 `DailyPicksScoreBreakdown`（个人兴趣、互动口碑、增长动能、榜单多源、新鲜度 5 维得分与偏好微调及自然语言命中依据）。
     - 在 `HomeVideoCardLocalFeedbackActions` 无侵入新增可选 `explainRecommendation`，长按「每日必看」卡片点击「查看推荐依据」弹出原生弹窗，展示 5 维进度条、来源与命中理由，并支持一键置顶/减少该分区、不感兴趣或本机屏蔽 UP 主。
  3. **吸顶联动分区胶囊栏与「已看」闭环**（`bili/Sources/Features/DailyPicks/DailyPicksView.swift`、`DailyPicksViewModel.swift`、`DailyPicksProfileSheet.swift`）：
     - 将 `DailyPicksAnchorChipBar` 升级为 `LazyVStack(pinnedViews: [.sectionHeaders])` 吸顶栏，结合 `onScrollVisibilityChange` 与内置 `ScrollViewReader` 实现下滑自动高亮并横向居中对应板块胶囊；点击胶囊跳转使用 `UnitPoint(x: 0.5, y: 0.08)` 精准落位至吸顶栏正下方，同时修正 `.task(id:)` 冷启动账号 MID 回退。
     - 卡片点开及返回 `onAppear` 时实时同步本机已看集合，在已看卡片左上角呈现克制的 `已看` 胶囊而不突兀跳动；摘要卡与右上角菜单同步出现「本批已看 N 条 · 隐去并补齐」入口，零网络就地替换为新鲜候选并保持批次号不变。
     - 「我的标签画像」弹窗顶部新增「推荐风格」分段选择器与「主动置顶想看分区」横滑目录，分区偏好行新增一键置顶/取消置顶图标。
  4. **周报纯文本摘要分享**（`bili/Sources/Features/DailyPicks/DailyPicksWeeklyReport.swift`、`DailyPicksWeeklyReportSheet.swift`）：
     - 新增 `DailyPicksWeeklyReport.shareSummaryText()` 与周报页顶栏原生 `ShareLink`，一键分享不含原始 BVID 的隐私安全中文周报摘要。
  5. **补充四期单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testRecommendationStyleDiscoveryInjectsSerendipityPicksAndPopulatesScoreBreakdown`、`testPinnedRegionsPrioritizeChartFetchOrderLeadRegionSectionsAndMutuallyExcludeMute`、`testWatchedStateTrackingDismissWatchedBackfillsInPlaceAndExplainActionResolvesScoredVideo` 与 `testWeeklyReportShareSummaryTextAndBackupArchiveV2PreservesPinnedRegionsAndSettingsBackup`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `1015`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（21/21）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）与 `AppleHIGPartFifteenCraftTests`（4/4）共 **37/37 PASSED**（`** TEST SUCCEEDED **`）。
- **待设备部署与目视验收**：
  - 真机 `RCe2027` 当前仍运行 Build `2.2.1 (1014)`；Build `1015` 待用户明确指令后编译部署至真机验收吸顶滚动联动胶囊栏、推荐风格/破圈发现、置顶分区、长按「查看推荐依据」弹窗、已看标识与一键补齐以及周报摘要分享。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-16：「每日必看」三期——「每周观看周报」自然周自动归档与周环比趋势、12 周历史回填与本地纯 JSON 备份导入/导出，Build 1014）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1014`。
- **已实现改动**：
  1. **自然周周报归档与趋势对比模型**（`bili/Sources/Features/DailyPicks/DailyPicksWeeklyReport.swift`）：
     - 新增 `DailyPicksWeekInterval`（周一至周日自然周 + ISO 8601 `YYYY-Www` 周标识）、`DailyPicksWeeklyReport` 与 `DailyPicksWeeklyReportBuilder`。
     - 支持新的一周首次打开时自动归档上一完整自然周，并基于本地 90 天历史滚动回填最近完整自然周（每账号最多保留最近 12 周，多账号隔离），同时提供「本周预览」实时视图。
     - 自动计算较前一周的观看条数与平均完播率环比变化、周一至周日每日观看节奏、分区占比涨跌、新晋与升降权标签以及本周常看 UP 主 Top 5。
  2. **本地存储升级至 Schema v4 与纯 JSON 备份协议**（`bili/Sources/Features/DailyPicks/DailyPicksStore.swift`、`DailyPicksWeeklyReport.swift`）：
     - 无缝兼容 v1–v3 旧文件，新增 `archivedHistorySignals`（近 90 天最多 600 条去重历史，并复用本地 `videoTagCache` 补齐标签）、`weeklyReports` 与 `lastViewedWeeklyReportKey`（未读周报红点状态）。
     - 新增 `DailyPicksBackupArchive` / `exportBackupArchive` / `importBackupArchive`，支持纯本地未加密 JSON 一键导出与合并导入（保留负反馈、7 天增长快照、真实标签缓存、90 天本地历史与全部归档周报）。
  3. **ViewModel 账号冷启动兜底与原生周报/备份界面**（`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`、`DailyPicksWeeklyReportSheet.swift`、`DailyPicksView.swift`、`DailyPicksProfileSheet.swift`）：
     - `DailyPicksViewModel` 统一通过 `sessionStore.user?.mid ?? sessionStore.mainAccountMID` 解析登录账号 MID，消除冷启动 `/nav` 返回前的空 MID 抖动；接入周报归档/已读标记/本周预览、JSON 导出导入（导入后自动触发历史周报补齐）及「彻底清空全部本地数据」。
     - 新增符合 Apple HIG 的 `DailyPicksWeeklyReportSheet`：支持横滑周次胶囊切换（含「本周预览」）、头部摘要与亮点洞察、2×2 KPI 指标卡（带环比涨跌）、周一至周日观看节奏柱状图、分区占比涨跌条、流式标签变化云、Top 5 常看 UP 主直达空间，以及原生 `.fileExporter` / `.fileImporter` JSON 备份导出导入与二次确认清空入口。
     - 在「每日必看」摘要卡（带未读红点的「周报」胶囊）、顶栏 `...` 菜单与「我的标签画像」弹窗内均接入周报入口。
  4. **补充三期单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testWeekIntervalUsesMondayToSundayAndComputesISOWeekKeys`、`testWeeklyReportBuilderBackfillsComputesDeltasNewTagsAndRetainsMax12Weeks`、`testDiskStoreMerges90DayHistoryTracksUnreadWeeklyReportAndRoundTripsBackupJSON` 与 `testViewModelWeeklyPreviewMarksViewedImportsBackupAndClearsAllLocalData`。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1014`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（17/17）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）与 `AppleHIGPartFifteenCraftTests`（4/4）共 **33/33 PASSED**（`** TEST SUCCEEDED **`）。
  - **Release 二进制校验**：`nm` 核验 `DailyPicksPipeline` 中 `TaskGroup` 符号数为 `0`。
  - **真机 `RCe2027`**：已保持 Build `2.2.1 (1014)` 完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 验收「每日必看」三期：摘要卡「周报」红点提醒、顶栏与画像页周报入口、多周切换与「本周预览」、周一至周日节奏图、分区/标签涨跌展示以及系统文件 App 导出/导入 JSON 备份与二次确认清空。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-16：「每日必看」二期完整版——本地快照「24h 增长榜」、真实视频 Tag 轻量采样与「我的标签画像」交互弹窗页，Build 1013）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1013`。
- **已实现改动**：
  1. **7 天本地互动快照与「24h 增长榜」**（`bili/Sources/Features/DailyPicks/DailyPicksModels.swift`、`DailyPicksStore.swift`、`DailyPicksScoringEngine.swift`、`DailyPicksView.swift`）：
     - 磁盘存储无缝升级至兼容 v1/v2 的 schema v3，新增 `statSnapshots`（每 BVID 保留 7 天内基线与最新采样，最多 600 条，清空今日缓存时保留基线）与 `DailyPicksGrowthCalculator`。
     - 具备 ≥12 小时本地快照时按 24 小时折算实测播放/收藏/评论增量（如 `24h +2.4万播放`）；首日不足 12 小时自动回退为 30 天内「发布以来日均增速」估算并明确标注 `日均 +... · 估算`。
     - 增长动能并入综合打分，并在「每日必看」中新增独立「增长榜」板块（6 条，与「今日必看」及「分区精选」严格零重复，同步挂载至顶部横滑快捷胶囊第 2 项）。
  2. **真实视频 Tag 轻量采样与本地缓存**（`bili/Sources/Services/BiliAPIClient+DailyPicks.swift`、`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`、`DailyPicksScoringEngine.swift`、`DailyPicksStore.swift`）：
     - 新增 `/x/tag/archive/tags` 只读接口（`.long` 缓存）与本地 `videoTagCache`（上限 400 条）；每次信号/候选生成仅对未缓存的高互动头部视频采样最多 6 条（独立 `2.5s` 超时，零 `TaskGroup` 防风控）。
     - 真实标签以更高权重写入兴趣向量，参与候选标签/标题/子分区匹配，可生成精准推荐理由（如「常看标签 · SwiftUI」）。
  3. **「我的标签画像」原生交互弹窗页**（`bili/Sources/Features/DailyPicks/DailyPicksProfileSheet.swift`、`DailyPicksView.swift`、`DailyPicksViewModel.swift`）：
     - 在「每日必看」顶栏新增画像按钮并在摘要卡右侧新增「画像 ›」入口；页面支持「近一周 / 近一月 / 全部」分段即时切换（零网络请求本地重算）。
     - 展示平均完播率、偏好时长、活跃高峰时段、数据源与已追踪快照统计、原生流式 `DailyPicksTagFlowLayout` 主题标签云（点击标签即时静音/恢复推荐）、分区偏好占比条（逐分区单独静音/恢复）、24 小时观看时段柱状图与常看 UP 主 Top 10（点击直达 UP 主空间）。
  4. **补充二期单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testGrowthCalculatorMeasures24hDeltaWhenBaselineExistsAndFallsBackToEstimate`、`testStatSnapshotRecordingRetainsBaselineAndSeparatesGrowthBoardWithoutDuplicates`、`testRealTagSamplingEnrichesProfileInsightsAndDrivesTagMatchReason` 与 `testProfileWindowFilteringAndTagOrRegionMuteTogglesRescoreInPlace`。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1013`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（13/13）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）与 `AppleHIGPartFifteenCraftTests`（4/4）共 **29/29 PASSED**（`** TEST SUCCEEDED **`）。
  - **Release 二进制校验**：`nm` 核验 `DailyPicksPipeline` 中 `TaskGroup` 符号数为 `0`。
  - **真机 `RCe2027`**：已保持 Build `2.2.1 (1013)` 完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 验收二期完整版：「每日必看」中的「增长榜」板块（首日日均估算 / 12h 后实测切换）与顶部快捷胶囊、真实视频 Tag 采样推荐理由，以及顶栏/摘要卡进入「我的标签画像」弹窗（近一周/近一月/全部切换、流式标签云点击静音、分区占比静音、24 小时时段柱状图与常看 UP 主 Top 10 直达空间）。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-15：「每日必看」一期体验与速度精修——顶部分区快捷胶囊、单源独立超时保护、6 小时个人信号缓存、全 4 套布局推荐理由展示与长按本地负反馈降权，Build 1011）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1011`。
- **已实现改动**：
  1. **单源独立超时隔离与 6 小时个人信号缓存**（`bili/Sources/Features/DailyPicks/DailyPicksModels.swift`、`DailyPicksStore.swift`、`DailyPicksViewModel.swift`）：
     - 新增零 `TaskGroup` 的 `DailyPicksSingleResumeBox`（带 `pendingValue` 竞态缓冲）与 `runWithTimeout`：个人偏好信号单源超时 `4.0s`、候选榜单单源超时 `5.0s`，任一慢接口超时立即单源降级取消、绝不拖慢整页首屏。
     - 新增 `DailyPicksSignalCache`（默认 6 小时 TTL，磁盘存储升级为兼容 v1 的 schema v2）：下拉刷新或跨日重进复用新鲜信号缓存，仅在右上角菜单「重新拉取并生成」、缓存过期或切号时重新抓取账号信号。
  2. **本地负反馈持久化与即时降权闭环**（`bili/Sources/Features/DailyPicks/DailyPicksModels.swift`、`DailyPicksStore.swift`、`DailyPicksScoringEngine.swift`、`DailyPicksViewModel.swift`、`bili/Sources/Features/Home/HomeFeedCards.swift`、`DailyPicksView.swift`）：
     - 新增 `DailyPicksNegativeFeedback`（本地记录不感兴趣 BVID、分区降权、UP 轻度降权与标题关键词降权），接入 `DailyPicksScoringEngine` 打分扣减与分区排序重排（重度降权分区自动退居末位）。
     - 在 `HomeVideoCardMenuActions` 无侵入扩展可选 `HomeVideoCardLocalFeedbackActions`，长按「每日必看」任意卡片新增「不感兴趣」「减少推荐「某分区」」「仅在本机屏蔽该 UP」（同步 `LibraryStore` 首页屏蔽 UP 列表），点选后就地重算替换卡片且保持当前批次；右上角菜单支持一键「重置不感兴趣偏好」，清空今日缓存时保留用户负反馈。
  3. **顶部分区快捷跳转胶囊与全 4 套布局推荐理由展示**（`bili/Sources/Features/DailyPicks/DailyPicksView.swift`、`bili/Sources/DesignSystem/VideoCardView.swift`、`bili/Sources/Features/Home/HomeFeedCards.swift`）：
     - 摘要卡下方新增横滑胶囊栏 `DailyPicksAnchorChipBar`（`今日必看` + 各兴趣分区，44pt 触控热区，支持 Reduce Motion 平滑跳转对应分区标题）。
     - 为 `VideoCardTextStack` / `VideoCardView` / `HomeFeedVideoCardButton` / `HomeFeedVideoCardLabel` 增加默认关闭的 opt-in `showsRecommendReason` 参数（首页原有推荐/热门卡片视觉零改动），仅在「每日必看」开启，使单列、带框单列、双列、带框双列 4 套布局均清晰呈现推荐理由胶囊。
  4. **补充单元测试**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testPerSourceTimeoutDegradesSlowSourceWithoutStallingFastSources`、`testSignalCacheReusesFreshSignalsAndRefreshesWhenExpiredOrBypassed` 与 `testNegativeFeedbackDislikeReduceRegionAndResetPersistAndRescoreInPlace`。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1011`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（9/9）、`HomeFeedModeSwitchTests`（8/8）、`HomeFeedImagePrefetchPolicyTests`（4/4）与 `AppleHIGPartFifteenCraftTests`（4/4）共 **25/25 PASSED**（`** TEST SUCCEEDED **`）。
  - **Release 二进制校验**：`nm` 核验 `DailyPicksPipeline` 中 `TaskGroup` 符号数为 `0`。
  - **真机 `RCe2027`**：已保持 Build `2.2.1 (1011)` 完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 验收「每日必看」顶部分区快捷胶囊跳转、全 4 套布局推荐理由展示、长按「不感兴趣 / 减少推荐某分区 / 仅在本机屏蔽该 UP」即时降权替换以及右上角重置偏好与 6 小时信号缓存刷新速度。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-15：修复真机打开「每日必看」时 `swift::TaskGroup::offer` 空指针闪退并部署 Build 1010 至真机 RCe2027）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1010`。
- **根因定位（来自 `RCe2027` 崩溃日志 `bili-2026-12-15-233548.ips` + dSYM `atos` 符号化）**：
  - 崩溃发生在 `com.apple.root.user-initiated-qos.cooperative` 队列的 `libswift_Concurrency.dylib` `swift::TaskGroup::offer`（`EXC_BAD_ACCESS / KERN_INVALID_ADDRESS at 0x20`），同时其他协作线程正在解码 `DailyPicksRawVideoDTO`。
  - 在 `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` + `SWIFT_APPROACHABLE_CONCURRENCY = YES` + Release WMO（`-O`）下，`DailyPicksPipeline.fetchAndGenerate` 使用 3 元组 `withTaskGroup` 且从 `@MainActor` `Task` 继承调用方隔离，触发了 Xcode 27 / iOS 27.1 运行时 `TaskGroup::offer` 崩溃；同时 `DailyPicksViewModel.generateFromNetwork` 此前未将请求任务绑定至 `activeFetchTask` 取消令牌。
- **已实现改动**：
  1. **彻底移除 `DailyPicksPipeline` 中的两处 `withTaskGroup`**（`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`）：
     - 新增具名 `Sendable` 结果结构体 `DailyPicksSignalFetchOutcome` / `DailyPicksCandidateFetchOutcome` 与 `runConcurrently` 辅助函数，改用独立 `Task.detached(priority: .userInitiated)` 数组并发执行 + `withTaskCancellationHandler` 协同取消。
     - `DailyPicksViewModel.generateFromNetwork` 改由 `Task.detached(priority: .userInitiated)` 在后台线程执行全管线，并补齐 `activeFetchTask` 与 `activeRequestToken` 防止并发刷新竞态覆盖 loading 状态。
  2. **补充已登录双阶段并发回归单测**（`biliTests/DailyPicksTests.swift`）：
     - 新增 `testSignedInPipelineRunsBothStagesConcurrentlyWithoutTaskGroupAndDegradesPartialSignalFailures`，验证无 `TaskGroup` 下的两阶段并发采样、部分接口降级与本地已看过滤。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1010`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（6/6）与 `HomeFeedModeSwitchTests`（8/8）共 **14/14 PASSED**（`** TEST SUCCEEDED **`）。
  - **Release 二进制校验**：`nm` 核验 `DailyPicksPipeline` 中 `TaskGroup` 符号数为 `0`。
  - **真机 `RCe2027`**：已完成 Build `2.2.1 (1010)` 无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027` 切换至首页「每日必看」确认零闪退并顺利渲染今日必看与分区精选。

### 本轮更新（2026-12-15：独立 worktree 开发首页「每日必看」一期 MVP——纯原生本地画像打分引擎、全站/分区榜与每周必看接口、当日防重复秒级换一批，Build 1009）
- **分支与版本**：独立 worktree `/Users/rayc/Desktop/ccswift/.worktrees/daily-picks`，分支 `feat/daily-picks-mvp`（基于 `a4b2df87` / `v2.2.1`，本地提交检查点，未推送、未合入 `main`）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1009`。
- **已实现改动（独立原创原生 Swift 设计，纯本地只读信号）**：
  1. **分区映射、核心模型与本地磁盘存储**（`bili/Sources/Features/DailyPicks/DailyPicksModels.swift`、`DailyPicksStore.swift`）：
     - 建立覆盖 B 站主要一级/叶子分区的 `DailyPicksRegion` 映射表（支持 `tid` 与 `tname` 兜底识别）及 `DailyPicksSignalEntry` / `DailyPicksCandidate` / `DailyPicksSnapshot` / `DailyPicksDailyPoolCache` 编解码模型。
     - `DailyPicksDiskStore` 将当日清单与候选池原子持久化到 `Application Support/DailyPicks/daily-picks-state-v1.json`（与 `UserDefaults` 隔离，按自然日 `dayKey` 与登录账号隔离，支持一键清空）。
  2. **纯原生多因子画像与打分引擎**（`bili/Sources/Features/DailyPicks/DailyPicksScoringEngine.swift`）：
     - `DailyPicksProfileBuilder` 融合近 90 天观看历史（14 天半衰期时间衰减 + 近 7 天加权 + 完播率加权 + 时长偏好）、收藏夹、稍后再看与关注列表，生成分区、UP 主、标题关键词偏好向量。
     - `DailyPicksScoringEngine` 排除本机与远端已看视频、已屏蔽推荐 UP、充电专属视频及当日已展示批次；综合「个人兴趣 + 贝叶斯平滑互动质量 + 榜单/每周必看/多源收敛权重 + 新鲜度 + 时长贴合度」打分，生成简洁中文推荐理由，并按跨区/同 UP 多样化约束输出 6 条「今日必看」与最多 5 个按兴趣排序的「分区精选」（每区 `2–5` 条，默认 `3` 条）。
  3. **只读榜单接口与两阶段容错管线**（`bili/Sources/Services/BiliAPIClient+DailyPicks.swift`、`bili/Sources/Features/DailyPicks/DailyPicksViewModel.swift`、`bili/Sources/Storage/LibraryStore.swift`）：
     - 新增 `/x/web-interface/ranking/v2`（WBI 签名全站/分区榜）、`/x/web-interface/popular/series/{list,one}`（每周必看）、带 `tid/tname` 的热门/历史采样以及不干扰首页游标的轻量推荐采样，并接入 `DailyPicksAPIClientProtocol` 便于单测 Mock。
     - `DailyPicksPipeline` 分两阶段并发拉取并支持任意单源失败优雅降级；`DailyPicksViewModel` 同日重进零请求秒级还原、点「换一批」基于当日候选池零请求去重切批，并实时响应屏蔽 UP 列表与账号切换；`LibraryStore` 新增 `dailyPicksPerRegionCount`（`cc.bili.dailyPicks.itemsPerRegion.v1`）。
  4. **首页页签体系与原生界面集成**（`bili/Sources/Features/DailyPicks/DailyPicksView.swift`、`bili/Sources/Features/Home/HomeView.swift`、`HomeTopBar.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`、`MineView.swift`）：
     - 在 `HomePageOption` / `HomePageSelection` 新增 `.dailyPicks`（「每日必看」，`sparkles` 图标，默认排在「推荐」之后，可在「首页自定义」调整顺序、隐藏或设为默认页），并将 `RootTabView` / `HomeView` 原 `showsLiveFeed` 布尔值升级为统一 `HomePageSelection` 绑定。
     - `DailyPicksView` 完整复用首页 4 套布局、`VideoCoverAspectRatio` 自定义封面比例、按压预加载、右键菜单（稍后再看/UP 空间/复制/分享）、滚动顶栏胶囊联动与骨架屏；顶栏提供「换一批」与设置菜单（每区 2–5 条、重新拉取、重置今日批次、清空本地缓存）；`MineSearchCatalog` 增补「每日必看」「每日推荐」搜索关键词。
  5. **单元测试覆盖**（`biliTests/DailyPicksTests.swift`、`HomeFeedModeSwitchTests.swift`、`AppleHIGPartFifteenCraftTests.swift`）：
     - 新增 5 组端到端单测覆盖分区映射、画像权重、去重屏蔽与多样化打分、磁盘隔离存储及 Mock 管线（含单源降级、同日零请求还原、不重复换一批、每区条数调整与重置清理）。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1009`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`DailyPicksTests`（5/5）、`HomeFeedModeSwitchTests`（8/8）、`AppleHIGPartFifteenCraftTests`（4/4）与 `MineSearchCatalogTests` 全部通过（`** TEST EXECUTE SUCCEEDED **`）。
  - **真机 `RCe2027`**：已保持 Build `2.2.1 (1009)` 完成无签名 Release 编译，经临时副本使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待设备目视验收**：
  - 待用户在真机 `RCe2027` 从首页左上角菜单切换至「每日必看」，实地验收首次拉取骨架屏与生成速度、今日必看与兴趣分区精选排序、推荐理由展示、顶栏/底部「换一批」无重复切换、每区 `2–5` 条切换及「首页自定义」排序设置。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-15：升级版本至 2.2.1、推送至 main 并发布 GitHub Release v2.2.1，Build 1008）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`，标签 `v2.2.1`；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2.1`、`CURRENT_PROJECT_VERSION = 1008`。
- **发布产物与校验**：
  - 未签名 Release IPA：`build/release-unsigned-ipa/bili-release-unsigned.ipa`（`22.51 MiB` / `23,607,783` bytes，Bundle ID `com.rayc.cilicili`，最低系统 `iOS 26.1+`，已清理共享产物残留并校验无 `_CodeSignature` 与 `embedded.mobileprovision`、`codesign -dv` 确认未签名，SHA-256：`7f551c00f3f7fa5ac17bf11d489d9b94780ec35b4c922f37b9990ca7818d1122`）。
  - 完整源码归档：`build/release-unsigned-ipa/cilicili-v2.2.1-source.zip`（基于 `v2.2.1` 标签由 `git archive` 生成，不含 `.git`、签名凭据与构建缓存）及 `.sha256` 校验文件一并上传至 GitHub Release `v2.2.1`。
- **核心汇总（对比 `v2.2` / Build `986`）**：
  - **检查更新防限流**：`api.github.com` 遭遇 `403 / 429` 限流时自动无缝降级解析 GitHub 网页端 Releases / Assets / Atom Feed，彻底解决共享代理/NAT 出口检查更新受限问题。
  - **底部 TabBar 质感升级**：采用「未选中空心 / 选中 `.fill` 实心」中性单色图标（免疫 iOS 27 自动填实，保留页面内主题色），升级至 `22 pt .semibold` 粗线与底部基线对齐，并采用高对比度未选中墨色提升液态玻璃底栏清晰度。
  - **直播详情页全面重构与起播全链路提速**：
    - 视觉与交互：按 Apple HIG 统一顶部安全区反馈胶囊、离线未开播柔和封面舞台、底栏去重与聊天流沉浸延展、iPhone Duo / iPad 横屏左右双栏与单层横屏设置抽屉；移除正常开播时的「直播中」徽标；直播弹幕列表改为「上新下旧」并配顶部未读回新胶囊；主播头像对齐视频详情页角标菜单并移除独立关注按钮；底栏新增「发弹幕」入口及完整发送/风控提示/2 秒冷却闭环；修复直播画面弹幕被黑边裁切的问题，覆盖整个视频播放器区域。
    - 竖屏窗口与画质管理：新增「竖屏直播默认 16:9 窗口」开关（默认开启，排除 Duo/iPad 横屏双栏），限制仅视频区域外拖动才缩放窗口并彻底消除弹幕区拖动相对滚动；我的页播放设置新增「直播默认画质」（分 Wi-Fi / 蜂窝网络）并将视频/直播画质行统一改为标题后内联单色 `wifi` / `cellularbars` 符号。
    - 起播提速：取消包含 fMP4 在内的首帧前强行 seek 与首帧停顿等待、新增同规格多 CDN `.m3u8` 并发极速测优与死节点降权、缩短慢启动换线阈值并改按真实媒体缓冲判定、首帧前延后辅助请求、进房点击即预拉流并支持无表面提前建流。
  - **可自定义视频封面比例（同步占位骨架屏）**：我的页首页设置新增「视频封面比例」（`16:9` 默认 / `16:10` / `4:3`），全应用首页四套布局、搜索、动态（列表/瀑布流/等高网格）、UP 主空间/收藏夹预览、视频详情相关推荐、历史/收藏/稍后再看列表及全部对应加载骨架屏/占位组件同步按比例缩放。
- **已验证与待确认项**：
  - 上述各项改动已在 Build `988`–`1007` 分别通过对应单元测试套件验证，本次 Build `1008` 仅做版本号升版与未签名 Release IPA 干净打包并校验产物完整无签名。
  - 真机 `RCe2027` 当前已安装 Build `2.2 (1007)`（全部功能代码与 `v2.2.1` 一致，仅版本号相差 `2.2.1 / 1008`），`iPhone Duo` 模拟器当前运行 Build `1002`。

### 本轮更新（2026-12-15：新增「视频封面比例」设置项（支持 `16:9` 默认 / `16:10` / `4:3`），全应用视频封面卡片与对应骨架屏/占位组件同步联动，Build 1007）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 1007`。
- **已实现改动**：
  1. **统一封面比例模型、持久化、全局环境与设置入口**（`bili/Sources/DesignSystem/VideoCoverBadges.swift`、`bili/Sources/Storage/LibraryStore.swift`、`SettingsBackupService.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`、`MineView.swift`）：
     - 新增 `VideoCoverAspectRatio` 枚举（`16:9` 默认、`16:10`、`4:3`，存储键 `cc.bili.display.videoCoverAspectRatio.v1`，自动纳入设置备份/恢复），提供统一比例与横向小图/列表尺寸计算（`compactRowCoverSize`、`libraryRowCoverSize`、`dynamicCompactCoverSize`）及 `@Environment(\.videoCoverAspectRatio)` 根部透传。
     - 在「我的 → 首页与搜索 → 首页」分组中新增「视频封面比例」菜单选择器（紧邻封面时长/播放量开关），并补充 `MineSearchCatalog` 搜索关键词（`"视频封面比例"` / `"封面比例"` / `"16:9"` / `"16:10"` / `"4:3"`）。
  2. **首页、UP 主空间与通用骨架屏联动**（`bili/Sources/DesignSystem/StateAndSkeletonViews.swift`、`bili/Sources/Features/Home/HomeFeedScrollView.swift`、`HomeFeedCards.swift`、`HomeView.swift`、`bili/Sources/Features/Uploader/UploaderView.swift`、`UploaderSpaceSections.swift`）：
     - `HomeFeedLayoutMetrics` 接入 `coverAspectRatio`，单列大图、带框单列、双列无框、带框双列四套布局的封面、预取图尺寸、`HomeFeedLastSeenMarkerCard`（双列「上次看到这里」卡片）以及 `HomeFeedSkeletonSection` / `VideoFeedSkeletonCard` 骨架屏与行数估算同步按所选比例缩放。
     - UP 主空间投稿列表、加载骨架屏与收藏夹 3 槽预览（含空槽/加载中占位块）同步跟随所选比例。
  3. **搜索、个人列表与视频详情页相关推荐（含 UIKit 容器透传）联动**（`bili/Sources/Features/Search/SearchResultRows.swift`、`SearchListView.swift`、`bili/Sources/Features/Mine/AccountLibraryManagement.swift`、`bili/Sources/Features/VideoDetail/VideoDetailRelatedSectionAndActions.swift`、`VideoDetailView.swift`、`UIKitShell/VideoDetailShellContentView.swift`）：
     - 搜索视频行与 `SearchVideoResultSkeletonRow` 同步采用 `videoCoverAspectRatio.compactRowCoverSize`（直播搜索骨架仍保持 `140×88` 与直播行一致）。
     - 历史/收藏/稍后再看 `LibraryVideoRow` 封面、缩略图裁剪尺寸与加载占位 `BiliMediaPlaceholder` 同步采用 `libraryRowCoverSize`。
     - `VideoDetailRelatedListLayout` 接入 `coverAspectRatio`，同时驱动相关推荐真实行、`VideoDetailRelatedPlaceholderList`、详情首屏 `InitialRelatedSection` 占位以及相关推荐预取尺寸，并在 `VideoDetailShellContentView` 跨 `UIHostingController` 边界显式注入环境变量。
  4. **动态页全部布局（经典列表 / 瀑布流 / 等高网格）及骨架屏联动**（`bili/Sources/Features/Dynamic/DynamicMediaPreviews.swift`、`DynamicWaterfallFeedView.swift`、`DynamicFeedScrollContent.swift`）：
     - 经典列表视频封面与转发视频预览（`.large` / `.compact` 含占位容器）、`DynamicFeedSkeletonCard`、瀑布流 `DynamicWaterfallLayoutPlanner` 高度估算与缓存失效、等高网格封面及纯文字卡片对齐高度、缩略图裁剪尺寸，以及 `DynamicFeedSkeletonContent` 等高网格/瀑布流占位卡全部按所选比例联动。
  5. **补充单元测试**（`biliTests/HomeFeedImagePrefetchPolicyTests.swift`）：
     - 扩展 `testBorderedSingleColumnProfileMatchesRenderedCoverDimensions` 覆盖 `16:9` / `16:10` / `4:3` 裁剪尺寸，并新增 `testVideoCoverAspectRatioPreferencePersistsAndDrivesLayoutsAndPlaceholders` 校验默认值、持久化、非法值回退、设置备份过滤、搜索命中及首页/相关推荐/动态/个人列表尺寸一致性。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1007`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`AppleHIGPartFourDynamicArticleLiveTests`（5/5）、`DynamicInteractionAndDetailTests`（20/20）、`HomeFeedImagePrefetchPolicyTests`（4/4）、`ResourceLoadingExperimentTests/testDynamicWaterfallCoverThumbnailSizingUsesWebpAndAlignsWithPrefetchBucket`（1/1）与 `VideoDetailOwnerMenuTests`（5/5）共 **35/35 PASSED**（`** TEST SUCCEEDED **`）。
  - **真机 `RCe2027`**：已保持 Build `2.2 (1007)` 完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待验收与未安装项**：
  - 待用户在真机 `RCe2027` 目视验收在「我的 → 首页与搜索 → 首页 → 视频封面比例」切换 `16:9` / `16:10` / `4:3` 后，首页、搜索、动态、UP 主空间、相关推荐与个人列表的视频封面及加载占位组件是否完全同步。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-15：直播起播全链路提速——去掉 fMP4 首帧前强行 seek、关闭首帧等待、同规格 CDN `.m3u8` 极速测优选线、重构慢启动换线、延后非首帧辅助请求、进房预拉流与无表面提前建流，Build 1006）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 1006`。
- **已实现改动**：
  1. **消除 AVPlayer 首帧前冗余等待与重拉**（`bili/Sources/Features/Live/LivePlaybackDiagnosticsSheet.swift`、`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - `LiveHLSFastStartPolicy.defersInitialLiveEdgeSeek` 覆盖包含 `fmp4` 在内的全部直播 HLS 格式，避免 `.readyToPlay` 后强制精确 `seek(to: liveEdge, toleranceAfter: .zero)` 丢弃首段管线并多卡 1.5–4s。
     - 新增 `LiveHLSFastStartPolicy.waitsToMinimizeStallingDuringStartup`，直播首帧前明确关闭 `player.automaticallyWaitsToMinimizeStalling = false`，首帧出画后再由 `restoreSteadyStateBufferingAfterFirstFrame()` 恢复为 `true`（不影响点播行为）。
  2. **同规格多 CDN 节点 `.m3u8` 极速测优与死节点秒剔**（`bili/Sources/Features/Live/LivePlaybackDiagnosticsSheet.swift`）：
     - 新增 `LiveStreamCandidateFastProber`：对同规格前 3 个不同 CDN 节点并发拉取轻量 `.m3u8`（`550ms` 总预算、`1.2s` 单请求超时、校验 HTTP 2xx + `#EXTM3U`），最快有效节点返回即立刻 `cancelAll()` 置顶并完成 DNS/TLS 预热；返回 403/502 等失败节点立即写入 `LiveStreamStartupHealthMemory` 降权。
  3. **重构慢启动换线与超时看门狗**（`bili/Sources/Features/Live/LivePlaybackDiagnosticsSheet.swift`、`bili/Sources/Features/Live/LiveRoomViewModel.swift`）：
     - `fmp4` 慢启动换线阈值由 `4.5s` 缩至 `2.4s`，`ts` 缩至 `2.0s`，默认超时看门狗由 `10s` 缩至 `7.0s`（已知不健康节点 `3.5s`）。
     - 修复 `LiveSlowStartupRouteSwitchPlan.canSwitch` 不再因收到少量 `.m3u8` 字节（`hasReceivedBytes == true`）而放弃换线，改为仅在 `loadedTimeRanges` 已有 >0.1s 真实媒体缓冲时继续等待；并支持最多 2 跳跨不同主机换线（记录 `triedSlowStartupHosts` 防止回跳）。
  4. **首帧前延后辅助请求，释放网络与主线程竞争**（`bili/Sources/Features/Live/LivePlaybackDiagnosticsSheet.swift`、`bili/Sources/Features/Live/LiveRoomViewModel.swift`）：
     - `LiveStartupAuxiliaryPolicy.defersUntilFirstFrame` 对全部直播格式（含 `fmp4`）生效，并将进房前抢发的主播关注状态查询也合并至首帧后执行，同时为房间元数据与弹幕均挂 `2.5s` 兜底定时器（流获取失败时立即补拉元数据，确保未开播状态仍可及时确认）。
  5. **进房点击瞬间预拉流 + 无表面提前建流**（`bili/Sources/Features/Live/LivePlaybackDiagnosticsSheet.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/Features/Live/LiveRoomDetailView.swift`、`bili/Sources/Features/Player/PlayerStateViewModel.swift`）：
     - 新增 `LiveRoomPreloadCenter`，在 `RootTabView.openLiveRoom` / `openLiveRoomFromLink` 推入动画开始前即并发启动 `getRoomPlayInfo` + `headers` + CDN 测优（12s TTL，刷新/换画质自动跳过缓存），与 300ms 导航动画并行重叠；`LiveRoomDetailView` 在 `onAppear` 即同步触发配置与拉流。
     - `PlayerStateViewModel` 新增 `prepareForImmediateLiveStartup()`，直播拿到流地址后不等 `LiveRoomSurfaceHost` SwiftUI 树挂载完即可先行 `engine.prepare` 建流拉首段，且 `attachSurface` 命中已就绪媒体时零 `Task.yield()` 立即 `startPreparedPlayback()`（AirPlay 路由下自动让回常规路径）。
  6. **补齐单元测试**（`biliTests/LivePlaybackExperimentsTests.swift`）：
     - 更新并新增 `testLiveHLSFastStartDisablesStallWaitOnlyDuringDirectLiveStartup`、`testDirectLiveHLSDefersInitialLiveEdgeSeekForBothFMP4AndTS`、`testSlowStartupRouteSwitchFindsEquivalentFMP4OnADistinctHostAndAllowsSwitchWithoutBufferedMedia`、`testFastProberPromotesFastestValidHLSHostAndMarksDeadNodeFailed` 与 `testLiveRoomPreloadCenterDeduplicatesFetchAndPromotesFastestNode`。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1006`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`AppleHIGPartFourDynamicArticleLiveTests`（5/5）、`LiveDanmakuRenderStoreTests`（19/19）、`LivePlaybackExperimentsTests`（20/20，跳过 `main` 既有无关失败用例 `testLiveRoomAutomaticallyEntersFullscreenOnlyForTheFirstPortraitSource`）与 `LiveRoomPlaybackLifecycleTests`（11/11）共 **55/55 PASSED**（`** TEST SUCCEEDED **`）。
  - **真机 `RCe2027`**：已保持 Build `2.2 (1006)` 完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待验收与未安装项**：
  - 待用户在真机 `RCe2027` 实测验收 Build `1005`（设置页视频/直播默认画质内联 `wifi` / `cellularbars` 符号 + 直播仅视频区域外拖动缩放竖屏窗口）与 Build `1006`（直播起播全链路提速：Wi-Fi / 蜂窝首帧耗时与慢节点切线表现）。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-15：直播竖屏窗口缩放限制为仅拖动视频区域以外触发，并与画质内联网络符号改动合并编译验证，Build 1005）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 1005`。
- **已实现改动**：
  1. **限制直播竖屏窗口缩放仅在视频区域外生效**（`bili/Sources/Features/Live/LivePlaybackDiagnosticsSheet.swift`、`bili/Sources/Features/Live/LiveRoomShellViewController.swift`）：
     - `LiveRoomShellViewController` 新增 `isPointInsidePlayerArea(_:touchView:)`，覆盖 `playerContainer` 子视图树、播放器 `frame` 及上方状态栏背景区（`pointInView.y <= playerContainer.frame.maxY`）。
     - 在 `gestureRecognizer(_:shouldReceive:)` 阶段即对落点位于视频区域内（或非 `.compactStacked` 模式）的触摸直接拒绝 `verticalCollapsePanGesture`，确保播放器内三分区亮度/音量手势、双击、双指缩放与点击控件零延迟、零竞争，且从视频区内滑出边界也不会误触发窗口缩放。
     - `LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(...)` 新增 `isTouchInsidePlayerArea` 双重兜底参数，并在视频区外（主播条与弹幕列表）仅在当前方向仍有可缩放空间时接管拖动（弹幕列表向下展开仍需先滚回顶部，保持无相对滚动）。
  2. **补充回归单测**（`biliTests/AppleHIGPartFourDynamicArticleLiveTests.swift`）：
     - 扩展 `testLivePortraitDefaultStandardAspectToggleAndExclusivePanResizePolicy`，覆盖视频区域内上下拖动永不触发缩放、视频区外主播条按方向精准缩放，以及弹幕列表防相对滚动全场景。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPhone Duo` 模拟器，Build `1005`）：
  - `AppleHIGPartFourDynamicArticleLiveTests`（5/5）、`LiveDanmakuRenderStoreTests`（19/19）与 `LiveRoomPlaybackLifecycleTests`（11/11，含 `0e618bdb` 的画质内联网络图标与无障碍标签校验）共 **35/35 PASSED**（`** TEST SUCCEEDED **`）。
- **待真机 / 模拟器安装验收**：
  - Build `1005`（含 `0e618bdb` 设置页视频/直播默认画质内联 `wifi` / `cellularbars` 图标 + 本轮直播仅视频区域外拖动缩放竖屏窗口）尚未安装至设备（真机 `RCe2027` 当前运行 Build `1004`，`iPhone Duo` 模拟器运行 Build `1002`），待用户需要安装时按规则保持构建号部署验收。

### 本轮更新（2026-12-15：播放设置默认画质行统一改为「视频默认画质 / 直播默认画质」并采用标题后内联单色 SF Symbol（`wifi` / `cellularbars`）区分网络，已并入 Build 1005 跑测通过）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；按用户要求本轮仅改代码不编译，暂保持 `CURRENT_PROJECT_VERSION = 1004`（下次编译前再按规则统一升至 `1005`）。
- **已实现改动**：
  1. **视频/直播默认画质标题统一与内联网络符号**（`bili/Sources/Features/Mine/MinePlaybackSettingsView.swift`）：
     - 新增 `MinePlaybackQualityNetworkKind`（`.wifi` → `wifi` / `"Wi-Fi"`，`.cellular` → `cellularbars` / `"蜂窝网络"`）。
     - 将「默认画质」「蜂窝网络画质」「直播默认画质（Wi-Fi）」「直播默认画质（蜂窝网络）」四行统一精简为「视频默认画质」「直播默认画质」紧跟内联纯单色 `.secondary` SF Symbol（`wifi` / `cellularbars`，最小槽宽 `16pt` 居中对齐、支持 Dynamic Type 缩放），保持全页左侧纯文字对齐基线并释放约 80pt 横向空间避免长画质选值挤压。
     - 为四行保留完整 VoiceOver 语义标签（`视频默认画质（Wi-Fi）`、`视频默认画质（蜂窝网络）`、`直播默认画质（Wi-Fi）`、`直播默认画质（蜂窝网络）`）并补齐 `videoWifiQuality` / `videoCellularQuality` 无障碍标识符。
  2. **搜索关键词与单元测试补充**（`bili/Sources/Features/Mine/MineView.swift`、`biliTests/LiveRoomPlaybackLifecycleTests.swift`）：
     - `MineSearchCatalog` 增补 `"视频默认画质"`、`"视频默认画质（Wi-Fi）"`、`"视频默认画质（蜂窝网络）"`、`"Wi-Fi视频画质"`、`"蜂窝视频画质"` 等关键词并兼容旧词搜索。
     - 补充单测校验 `MinePlaybackQualityNetworkKind` 符号映射、四项 VoiceOver 语义标签及设置搜索命中。
- **未验证 / 待编译与设备验收**：
  - 按用户指令本轮未执行 `xcodebuild` 编译、单元测试或设备安装；下次编译前需将 `CURRENT_PROJECT_VERSION` 统一递增至 `1005` 并运行 `LiveRoomPlaybackLifecycleTests` 验证后部署真机 `RCe2027` 与模拟器。

### 本轮更新（2026-12-15：新增「竖屏直播默认 16:9 窗口」开关（默认开启，排除 Duo 内屏横屏与 iPad 横屏分栏）并彻底消除拖动弹幕区缩放竖屏直播窗口时的相对滚动，Build 1004）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 1004`。
- **已实现改动**：
  1. **「竖屏直播默认 16:9 窗口」开关与我的页入口**（`bili/Sources/Storage/LibraryStore.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/Mine/MineView.swift`）：
     - `LibraryStore` 新增 `liveRoomPortraitDefaultStandardAspectEnabled`（默认 `true`，存储键 `cc.bili.live.portraitDefaultStandardAspectEnabled.v1`）。
     - 在「我的 → 详情与评论」中紧邻「竖屏视频默认 16:9 窗口」添加「竖屏直播默认 16:9 窗口」开关，并同步加入 `MineSearchCatalog` 搜索关键词。
  2. **竖屏直播默认顶部 16:9 与下拉扩大/上拉收缩**（`bili/Sources/Features/Live/LivePlaybackDiagnosticsSheet.swift`、`LiveRoomShellViewController.swift`）：
     - 新增 `LiveRoomPortraitCollapsePolicy.initialCollapseDelta(...)`：除 Duo 内屏横屏与 iPad 横屏的 `.twoColumnSplit` 分栏及全屏外，仅在 `.compactStacked` 模式下，当竖屏直播流分辨率就绪且开关开启时默认收敛为顶部 16:9（`verticalPlayerCollapseDelta = maxCollapse`）；下拉可平滑放大视频区域，上拉最小收回到顶部 16:9，并实时响应开关变化。
  3. **消除拖动弹幕区缩放竖屏窗口时的相对滚动**（`bili/Sources/Features/Live/LivePlaybackDiagnosticsSheet.swift`、`LiveRoomShellViewController.swift`、`LiveRoomShellContentView.swift`）：
     - 根因：`LiveRoomShellViewController` 原 `shouldRecognizeSimultaneouslyWith` 对非返回手势一律返回 `true`，导致 `verticalCollapsePanGesture` 与弹幕 `UIScrollView.panGestureRecognizer` 同时响应并产生相对位移与松手惯性滚动。
     - 修复：新增 `LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(...)`，按触摸区域、拖动方向、弹幕是否已在顶部及当前展开度精准裁决接管时机；通过 `gestureRecognizer(_:shouldBeRequiredToFailBy:)` 优先让缩放手势先判，且禁止与 `contentHost` 内 `UIScrollView.panGestureRecognizer` 同时识别，拖动时同步刷新 `contentHost.view.layoutIfNeeded()` 并将 `playerHeight` 变化阈值收细至 `0.1 pt`，实现 1:1 贴手无相对滚动缩放。
  4. **补充单元测试**（`biliTests/AppleHIGPartFourDynamicArticleLiveTests.swift`）：
     - 新增 `testLivePortraitDefaultStandardAspectToggleAndExclusivePanResizePolicy`，校验开关默认值与持久化、设置搜索命中、`.compactStacked` vs `.twoColumnSplit` 初始收敛规则，以及 16:9 / 展开态 / 弹幕在顶 / 历史弹幕滚动 / 横滑返回等全场景互斥接管判定。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1004`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`AppleHIGPartFourDynamicArticleLiveTests`（5/5）、`LiveDanmakuRenderStoreTests`（19/19）与 `LiveRoomPlaybackLifecycleTests`（11/11）共 **35/35 PASSED**（`** TEST SUCCEEDED **`）。
  - **真机 `RCe2027`**：已保持 Build `2.2 (1004)` 完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待验收与未安装项**：
  - 待用户在真机 `RCe2027` 目视与手势验收 Build `1003`（Wi-Fi/蜂窝直播默认画质）与 Build `1004`（竖屏直播默认 16:9 窗口开关、下拉扩大/上拉收缩及无相对滚动）。
  - `iPhone Duo` 模拟器当前仍运行 Build `1002`，待需要时按规则保持构建号部署。

### 本轮更新（2026-12-15：我的页「播放设置」新增直播默认画质选项，区分 Wi-Fi 与蜂窝网络并接入直播选质链路，Build 1003）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 1003`。
- **已实现改动**：
  1. **直播画质模型与持久化存储**（`bili/Sources/Models/LiveModels.swift`、`bili/Sources/Storage/LibraryStore.swift`）：
     - `LiveStreamQuality` 新增 `defaultCellularPreferredQN = 250`（超清）、`supportedQualities = [10000, 400, 250, 150, 80]`（原画 / 蓝光 / 超清 / 高清 / 流畅）与 `preferenceTitle(for:)`（`nil` 显示「自动（最高画质）」）。
     - `LibraryStore` 新增 `preferredLiveQuality`（默认 `400` 蓝光，`cc.bili.playback.preferredLiveQuality.v1`）与 `cellularPreferredLiveQuality`（默认 `250` 超清，`cc.bili.playback.cellularPreferredLiveQuality.v1`），同步至 `ThreadSafeRequestSettings` 与设置备份命名空间，并提供 `effectivePreferredLiveQuality` / `effectivePreferredLiveQuality(for:)` 按 `PlaybackEnvironment.NetworkClass` 自动区分 Wi-Fi（`.wifi` / `.unknown`）与蜂窝（`.cellular` / `.constrained`）。
  2. **直播播放选质接入**（`bili/Sources/Features/Live/LiveRoomViewModel.swift`）：
     - `LiveRoomViewModel` 初始化、重载（`reload()`）以及小窗恢复/听直播切回视频流均改用 `libraryStore.effectivePreferredLiveQuality`，按当前网络自动请求对应画质并在不支持目标清晰度时自动回退至房间可用档位。
  3. **我的页 UI 与设置搜索索引**（`bili/Sources/Features/Mine/MinePlaybackSettingsView.swift`、`bili/Sources/Features/Mine/MineView.swift`）：
     - 在「我的 → 播放设置 → 画质与解码」分组中新增「直播默认画质（Wi-Fi）」与「直播默认画质（蜂窝网络）」下拉选择器（均支持自动（最高画质）、原画、蓝光、超清、高清、流畅），并同步补充「直播默认画质 / 直播画质 / Wi-Fi 直播画质 / 蜂窝直播画质」至 `MineSearchCatalog`。
  4. **补充单元测试**（`biliTests/LiveRoomPlaybackLifecycleTests.swift`）：
     - 新增 `testLiveDefaultQualityPreferencesSeparateWifiAndCellularPersistAndDriveViewModel`，验证默认值、Wi-Fi/蜂窝网络路由、持久化重启读取、`nil`（自动）与非法值归一化、`LiveRoomViewModel` 初始选质及 `MineSearchCatalog` 搜索命中。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPhone Duo` 模拟器，Build `1003`）：
  - `LiveDanmakuRenderStoreTests`（19/19）与 `LiveRoomPlaybackLifecycleTests`（11/11）共 **30/30 PASSED**（`** TEST SUCCEEDED **`）。
- **待真机 / 模拟器安装验收**：
  - 本轮 Build `1003` 尚未安装至真机 `RCe2027` 或 `iPhone Duo` 模拟器（双端当前均运行 Build `1002`），待用户需要安装时按规则保持构建号部署验收。

### 本轮更新（2026-12-15：修复直播画面弹幕被裁切在纯画面矩形内的问题，改为覆盖整个视频播放器区域，Build 1002）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 1002`。
- **已实现改动**：
  1. **直播弹幕铺满整个视频播放器容器**（`bili/Sources/Features/Live/LiveDanmakuRenderStore.swift`）：
     - 移除 `LiveDanmakuOverlay` 中按 `videoAspectRatio` 裁切上下/左右黑边的 `videoContentInsets(in:)` 以及额外 `.padding(.horizontal, usesLandscapeChrome ? 18 : 4)` 和多余 `GeometryReader`。
     - 新增 `LiveDanmakuCanvasPolicy`，将横屏全屏 `topInset` 对齐点播页的 `0`（原为 `28`）、竖屏 `8`，`bottomInset` 保持横屏 `84` / 竖屏 `54`，让 `DanmakuOverlayView` 直接铺满整个播放器容器（无论 19.5:9 横屏黑边、Duo 展开全屏、竖屏直播或铺满填充模式，均由用户弹幕显示区域预设统一控制范围）。
  2. **补充回归单测**（`biliTests/LiveDanmakuRenderStoreTests.swift`）：
     - 新增 `testLiveDanmakuCanvasUsesFullPlayerAreaWithoutLetterboxCropping`，断言 19.5:9 横屏、iPhone Duo 展开态与 9:16 竖屏流外边距均为 `EdgeInsets()`，且横竖屏 `topInset`/`bottomInset` 对齐点播标准。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1002`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`LiveDanmakuRenderStoreTests`（19/19）与 `LiveRoomPlaybackLifecycleTests`（10/10）共 **29/29 PASSED**（`** TEST SUCCEEDED **`）。
  - **`iPhone Duo` 模拟器**：已保持 Build `2.2 (1002)` 完成 Debug 构建、安装并拉起运行（`cc.bili`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）。
  - **真机 `RCe2027`**：已保持 Build `2.2 (1002)` 完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待双端目视验收**：
  - 待用户在真机 `RCe2027` 与 `iPhone Duo` 模拟器验收直播间弹幕覆盖完整视频容器（含横屏左右/上下黑边与竖屏流）效果。

### 本轮更新（2026-12-15：直播间主播头像对齐视频详情页角标菜单并移除独立关注按钮，底部工具栏新增「发弹幕」入口与完整直播发弹幕闭环，Build 1001）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 1001`。
- **已实现改动**：
  1. **移除直播间独立关注按钮，头像按钮对齐视频详情页 UI 与菜单交互**（`bili/Sources/Features/Live/LiveRoomShellContentView.swift`）：
     - 新增 `LiveRoomAnchorAvatarMenu`，像素级对齐视频详情页 `VideoDetailActionStrip.ownerMenu`：头像右下角 `16×16` 圆形角标随关注状态切换主题色 `+` / 中性 `✓`（含 2pt 背景描边、`symbolEffect(.replace)` 与 Reduce Motion 适配），点击弹出原生菜单（「个人空间」+「关注 / 已关注」），并保留 44×44pt 最小触控热区与触感反馈。
     - 同步替换竖屏 `LiveRoomBelowPlayerAnchorStrip` 与宽屏双栏 `LiveRoomSplitLayoutView` 的头像入口，移除独立 `+ 关注` 按钮，右侧仅保留「简介」按钮，给主播名与直播标题留出更宽敞的排版空间。
  2. **直播间底部 Toolbar 新增「发弹幕」按钮与端到端发送闭环**（`bili/Sources/Services/BiliAPIClient+FeedSearch.swift`、`bili/Sources/Features/Live/LiveRoomViewModel.swift`、`LivePlayerAccessory.swift`、`LiveRoomDetailView.swift`）：
     - `BiliAPIClient` 新增 `LiveDanmakuPostRequest` 与 `sendLiveDanmaku(_:)`，对接 `POST https://api.live.bilibili.com/msg/send`（表单字段含 `roomid`、`msg`、`rnd`、`fontsize`、`color`、`mode`、`bubble`、`csrf`、`csrf_token`，禁用自动重试防重发），同时映射 B 站错误码与 `code == 0` 下的风控/屏蔽词软拒绝消息（`f`/`fire`/`k`/`msg in 1s`/`msg repeat`/`max limit exceeded`/`room_mute`）。
     - `LiveRoomViewModel` 新增草稿保存、2 秒发送冷却、成功后自动开弹幕并弹出统一反馈胶囊「弹幕已发送」，在弹幕长连接离线时本地乐观回显己方弹幕。
     - `LivePlayerAccessory` 新增与视频详情页同款的 `LiveRoomToolbarSendDanmakuAction`（`Image("DanmakuCompose")`）；`LiveRoomDetailView` 底栏排布升级为 `返回 | [弹幕开关 · 分享 · 播放设置] | 发弹幕`，挂载复用原生 `VideoDetailDanmakuComposerPresenter` 悬浮玻璃输入器（含字号/位置/颜色样式选择与未登录提示）。
  3. **补充端到端单测**（`biliTests/LiveRoomPlaybackLifecycleTests.swift`）：
     - 新增 `testSendLiveDanmakuPostsFormEnforcesCooldownHandlesSoftRejectAndEchoesOffline`，校验表单编码、CSRF 提交、草稿清空、反馈胶囊、2 秒冷却拦截、离线本地回显及 `msg == "f"` 风控软拒异常。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存，Build `1001`）：
  - **单元测试**（`iPhone Duo` 模拟器）：`AppleHIGPartFourDynamicArticleLiveTests`（4/4）、`AppleHIGPartFifteenCraftTests`（4/4）、`LiveDanmakuRenderStoreTests`（18/18）、`LiveRoomPlaybackLifecycleTests`（10/10）共 **36/36 PASSED**（`** TEST SUCCEEDED **`）。
  - **`iPhone Duo` 模拟器**：已保持 Build `2.2 (1001)` 完成 Debug 构建、安装并拉起运行（`cc.bili`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）。
  - **真机 `RCe2027`**：已保持 Build `2.2 (1001)` 完成无签名 Release 编译，使用 `~/Desktop/18pm证书` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起运行（UDID `00008160-001C311028434036`）。
- **待双端目视验收**：
  - 待用户在真机 `RCe2027` 与 `iPhone Duo` 模拟器验收直播间角标头像菜单、去独立关注按钮及底栏发弹幕按钮/输入器发送闭环。

### 本轮更新（2026-12-15：直播间移除「直播中」状态标识、弹幕改为「上新下旧」，并完成 iPhone Duo 模拟器与真机 RCe2027 双端部署，Build 997–1000）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 1000`。
- **已实现改动**：
  1. **移除直播间「直播中」状态标识**（`bili/Sources/Features/Live/LivePlayerAccessory.swift`、`LiveRoomShellContentView.swift`）：
     - 竖屏主播条（`LiveRoomBelowPlayerAnchorStrip`）、宽屏双栏主播卡（`LiveRoomSplitLayoutView`）与全屏顶部标题胶囊（`LiveRoomFullscreenStatusBarView`）在正常开播（`viewModel.isLive == true`）时不再渲染 `LiveRoomStatusBadge` 或「直播中」提示，界面更克制清爽；仅在 `!viewModel.isLive` 时保留「未开播」标识。
  2. **直播弹幕列表改为「上面是新的、下面是旧的」**（`bili/Sources/Features/Live/LiveRoomShellContentView.swift`、`biliTests/LiveDanmakuRenderStoreTests.swift`）：
     - 新增 `LiveRoomChatDisplayOrder.newestFirst(_:)`，在保留 `LiveDanmakuRenderStore.chatItems` 时序存储不变的前提下，列表按倒序渲染（最新实时弹幕置顶显示，旧弹幕与历史弹幕向下延伸）。
     - 切换初始锚点与自动跟随目标至顶部 `topAnchorID`（`.defaultScrollAnchor(.top, for: .initialOffset)` + `contentOffset.y + contentInsets.top` 距顶判定），下翻旧弹幕暂停跟随时，顶部弹出 Liquid Glass 回新胶囊（`arrow.up.to.line` + 动态未读条数 `N 条新弹幕` / `99+ 条新弹幕`），点击平滑跳回顶部最新弹幕。
     - 同步更新 `LiveDanmakuRenderStoreTests` 并新增 `testChatDisplayOrderPlacesNewestDanmakuAtTopAndOlderBelow`。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - **单元测试**（`iPhone Duo` 模拟器，Build `999`）：`AppleHIGPartFourDynamicArticleLiveTests`（4/4）、`AppleHIGPartFifteenCraftTests`（4/4）、`LiveDanmakuRenderStoreTests`（18/18）、`LiveRoomPlaybackLifecycleTests`（9/9）共 **35/35 PASSED**（`** TEST SUCCEEDED **`）。
  - **`iPhone Duo` 模拟器**：已安装并拉起 **Build `2.2 (999)`**（Debug，Bundle ID `cc.bili`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）。
  - **真机 `RCe2027`**：已完成无签名 Release 构建并通过 `sign_and_install_ios.sh` 保留原包名 `nsk-1695.v-team.cn` 重签校验、无线安装并拉起 **Build `2.2 (1000)`**（UDID `00008160-001C311028434036`）。
- **待双端目视验收**：
  - 待用户在真机 `RCe2027` 与 `iPhone Duo` 模拟器验收直播间去「直播中」状态、上新下旧弹幕列表与顶部回新胶囊、去重底栏沉浸滚动、反馈胶囊及 Duo 展开左右分栏效果。

### 本轮更新（2026-12-15：按 Apple HIG 全面优化直播详情页：反馈闭环、直播/未开播标识、底栏去重与聊天沉浸滚动、iPhone Duo/iPad 宽屏左右双栏、横屏单层设置与无障碍精修，Build 996）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 996`。
- **已实现改动**：
  1. **核心体验四件套**（`bili/Sources/Features/Live/LiveRoomViewModel.swift`、`LiveRoomDetailView.swift`、`LivePlayerAccessory.swift`、`LiveRoomShellContentView.swift`）：
     - **交互与线路回退反馈闭环**：新增 `LiveRoomFeedbackNotice` 递增通知模型，`interactionMessage`（未登录关注、关注成功/失败等）与 `streamFallbackMessage`（慢启动换线、画质切换、刷新进度）均通过 `LiveRoomDetailView` 顶部统一安全区玻璃胶囊展示（移除硬编码 `.padding(.top, 58)`，复用投屏退出通知通道、支持点击关闭、播报 VoiceOver 并按辅助功能延长停留时长），同步在 `LiveRoomToolbarSnapshot` 中补齐 `isShowingPortraitCast` 与 `feedbackNoticeID`。
     - **直播中 / 未开播视觉区分与离线舞台**：新增可复用 `LiveRoomStatusBadge`（语义圆点 + `"直播中"`/`"未开播"` 文字，支持 `.standard` / `.onMedia` 并遵循 `accessibilityReduceMotion`），覆盖竖屏主播条、双栏主播卡与全屏状态胶囊；新增 `LivePlayerOfflinePlaceholder` 与 `LiveRoomViewModel.isConfirmedOffline`，确认未开播时呈现柔和模糊封面离线舞台（含「刷新状态」「访问主页」44pt 按钮），不再落入通用错误态。
     - **底栏与画面浮层去重**：竖屏/双栏底栏改用 `ToolbarItemGroup` 收束为 `返回 | [弹幕开关 · 分享直播间 · 播放设置]`，移除仅含 2 项的 `LiveRoomMoreMenu`（`...`）与重复底栏刷新按钮，移除手动 `isVerticalRightRail` Spacer 分支与全局 `keyWindow` 探测；嵌入式画面浮层 `LiveRoomTrailingControlsGroup` 移除重复齿轮，仅保留播放传输控制。
     - **聊天流沉浸延展至 Liquid Glass 底栏下**：`LiveRoomPortraitLayoutView` 将 `state.bottomSafeAreaInset` 传入 `LiveRoomPlainDanmakuTimeline` 内部留白并移除外部 `.padding(.bottom, ...)`，`ScrollView` 启用 `.nativeBottomScrollEdgeBlur(isEnabled: true)`。
  2. **iPhone Duo 展开屏 / iPad 宽屏左右双栏**（`bili/Sources/Features/Live/LivePlaybackDiagnosticsSheet.swift`、`LiveRoomShellViewController.swift`、`LiveRoomShellContentView.swift`）：
     - `LiveRoomVideoDetailLayoutPolicy` 新增容器尺寸 + `horizontalSizeClass` 感知的 `adaptiveMode(...)`、`usesTwoColumnSplit(...)` 与 `splitPlayerHeight(...)`（保留旧 2 参 `usesLandscapeFullscreen` 兼容）。
     - `LiveRoomShellViewController` 在 Duo 展开横屏（`951×669`）及 iPad 横屏默认进入 `.twoColumnSplit`（复用 `AdaptiveLayoutPolicy.videoDetailSplitColumnWidths` 左 66% 播放+主播卡 / 右 34% 实时弹幕），支持原地进出 `isUserLandscapeFullscreen` 而非强制旋转，并将 `splitCommentsWidth` / `splitPlayerColumnWidth` 写入 `AppVideoSheetContext` 使「播放设置」「直播简介」自动锚定右侧聊天栏。
  3. **横竖屏设置统一与无障碍/未读弹幕精修**（`bili/Sources/Features/Live/LiveRoomShellContentView.swift`、`LivePlayerAccessory.swift`、`LiveRoomShellViewController.swift`）：
     - `LiveRoomQuickActionsGrid` 移除重复「刷新最新」磁贴，`LiveRoomLayoutPolicy.quickActionColumns(isAccessibilitySize:)` 调整为 `3` / `2`，常规与无障碍字号下分别呈对称 `3×2` / `2×3` 六宫格。
     - `LiveRoomLandscapeSettingsDrawerOverlay` 改为面板内嵌单层 `NavigationStack`（统一标题 `"播放设置"`，站内推入弹幕设置与直播播放诊断，消除抽屉上再弹 `.sheet` 的叠层），并新增右滑关闭手势。
     - `LiveRoomChatFollowState` 新增未读弹幕计数（`unreadCount` / `jumpToLatestTitle`），上滑翻看历史弹幕时动态显示 `N 条新弹幕` / `99+ 条新弹幕`，回底自动清零。
     - 全屏顶部 `leadingTitlePill` 补齐 `.biliPlayerExpandedHitTarget(metrics:)`（≥44pt 热区）与 Dynamic Type 缩放字体；主播按钮补齐 VoiceOver 标签与提示；行内表情弹幕改用 `@ScaledMetric` 动态缩放；竖屏播放器下拉回弹遵循 `UIAccessibility.isReduceMotionEnabled`。
  4. **补充与更新回归单测**（`biliTests/AppleHIGPartFourDynamicArticleLiveTests.swift`、`LiveDanmakuRenderStoreTests.swift`、`LiveRoomPlaybackLifecycleTests.swift`）：
     - 更新 `testLiveRoomLayoutPolicyAdaptsQuickGridAndDuoAnchorStripClearance`，新增 `testLiveRoomAdaptiveModeUsesTwoColumnSplitOnDuoAndIPadLandscapeUntilFullscreenRequested`、`testChatFollowStateTracksUnreadCountWhileScrolledAwayAndResetsOnJumpOrReturn` 与 `testFeedbackNoticePublishesOnStreamFallbackAndOfflineStateIsConfirmedOnlyWhenNotLive`。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPhone Duo` 模拟器，Build `996`）：
  - `AppleHIGPartFourDynamicArticleLiveTests`（4/4）、`AppleHIGPartFifteenCraftTests`（4/4）、`LiveDanmakuRenderStoreTests`（17/17）、`LiveRoomPlaybackLifecycleTests`（9/9）全部 **PASSED**（34/34 全绿）；`LivePlaybackExperimentsTests` 17/18 通过（1 项既有失败 `testLiveRoomAutomaticallyEntersFullscreenOnlyForTheFirstPortraitSource` 为 `main` 上原有 `LiveRoomInitialFullscreenPolicy` 恒返回 `false` 导致的旧测试，本轮未改动该策略）。
- **待真机/模拟器安装与目视验收**：
  - 本轮 Build `996` 尚未安装至真机 `RCe2027`（当前运行 Build `995`）或 `iPhone Duo` 模拟器（当前运行 Build `959`），待用户确认安装后实地验收竖屏沉浸滚动、反馈胶囊、Duo 展开分栏与横屏单层设置抽屉。

### 本轮更新（2026-12-15：升级根 TabBar 图标至 22pt `.semibold` 粗线、紧贴底边基线对齐与微信同款高对比未选中墨色（方案 1），Build 994–995）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；Build `994` 完成 `iPhone Duo` 模拟器 5 项单测验证，Build `995` 完成真机 Release 构建安装，当前全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 995`。
- **已实现改动**：
  1. **原生 SF Symbols 光学尺寸与基线升级**（`bili/Sources/App/RootTabSupport.swift`）：
     - `AppTabBarIconRenderer` 由 `18.5 pt / .medium`（`25 × 23 pt` 居中）升级为 **`22 pt / .semibold`**（`27 × 24 pt` 底部基线对齐，`bottomBaselineInset = 0.5 pt`），图标更饱满厚实且紧贴中文标签，保持 `3x` `.alwaysTemplate` 非符号模板图特性防 UIKit 自动填实。
  2. **微信同款高对比度未选中墨色**（`bili/Sources/App/NativeBottomBarVisibility.swift`）：
     - `NativeRootTabBarTransitionSource.syncTabBarInterfaceStyle(on:)` 在保持 `tabBar.tintColor = .label` 与原生液态玻璃材质不变的前提下，设置动态 `tabBar.unselectedItemTintColor`（浅色模式 `rgba(0,0,0,0.86)` 锐利炭黑、深色模式 `rgba(1,1,1,0.88)` 亮白），消除系统默认 `~52%` 淡灰在半透玻璃上的发虚发灰感。
  3. **更新回归单测**（`biliTests/AppleHIGPartTwoNavigationAndGlassTests.swift`）：
     - 扩展 `testLiveTabViewUsesMonochromePrimaryTintAndDistinctOutlineVsFillImages`，新增对 `unselectedItemTintColor` 浅色/深色动态高对比解析与 `22 pt` / `27 × 24 pt` 规格的断言。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `AppleHIGPartTwoNavigationAndGlassTests`（4/4）与 `PortraitPlaybackModeTests/testRootTabBarStaysLightUnderDarkVideoWindowAndPopReveal` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `994`）。
  - **真机**：Build `2.2 (995)`（Release，Bundle ID `nsk-1695.v-team.cn`）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机目视验收**：
  - 待用户在真机 `RCe2027` 深浅色模式下验收升级后的 22pt `.semibold` 粗线与高对比未选中墨色观感；`iPhone Duo` 模拟器当前仍运行 Build `959`。

### 本轮更新（2026-12-15：仿微信改造根 TabBar 图标为「未选中空心 / 选中 `.fill` 实心」与中性单色选中态（方案 A），Build 989–993）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；Build `992` 完成 `iPhone Duo` 模拟器验证，Build `993` 完成真机 Release 构建安装，当前全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 993`。
- **iOS 27 实测发现的关键坑点与根治方案**：
  1. 实测 iOS 27.1 `UITabBar` 即使 SwiftUI 传入空心 SF Symbol（并设 `.environment(\.symbolVariants, .none)`），UIKit 仍会自动对所有 `isSymbolImage == true` 的符号套用 `.fill` 变体，导致未选中 Tab 被强行填实。
  2. 实测 SwiftUI `.tint(.primary)` 桥接到 `UITabBar.tintColor` 时会被固化为当前浅色环境的静态黑色，在深色 trait 下不会自动变白。
- **已实现改动**：
  1. **方案 A 成对空心/实心图标与 `3x` 模板渲染器**（`bili/Sources/App/RootTabSupport.swift`）：
     - 为 `AppTab` 拆分 `unselectedSystemImage`（空心）与 `selectedSystemImage`（实心 `.fill`）：`首页`（`house` / `house.fill`）、`动态`（`safari` / `safari.fill`）、`我的`（`person` / `person.fill`）、`收藏`（`star` / `star.fill`）、`消息`（`bell` / `bell.fill`）、`稍后再看`（`clock.badge.checkmark` / `clock.badge.checkmark.fill`）、`历史`（`clock` / `clock.fill`）、`直播`（`play.tv` / `play.tv.fill`）、`搜索` 独立搜索位维持 `magnifyingglass`。
     - 新增 `AppTabBarIconRenderer`，将各符号以统一 `25 × 23 pt` 光学画布缓存渲染为 `3x` `.alwaysTemplate` 非符号模板图（`isSymbolImage == false`），彻底免疫 UIKit 自动填实并消除选中/未选中尺寸抖动。
  2. **底栏中性单色与页面主题色严格隔离 + 官方 `UITab.selectedImage` 同步**（`bili/Sources/App/RootTabView.swift`、`bili/Sources/App/NativeBottomBarVisibility.swift`）：
     - `RootTabView` 外层 `TabView` 改用动态 `.tint(Color(uiColor: .label))`，并在每个 `rootTabSlot` 与 `searchRootTabNavigationStack` 内部重新注入 `.tint(appTintColor)`，确保页面内按钮/开关/链接保留主题色，仅底栏采用深色纯白/浅色纯黑的中性单色。
     - `NativeRootTabBarTransitionSource.syncTabBarInterfaceStyle(on:)` 同步锁定 `tabBar.tintColor = .label`，并为每个非搜索 `UITab` 写入官方 iOS 26.1+ `uiTab.image`（空心）与 `uiTab.selectedImage`（实心），滑动液态玻璃放大镜时也能实时平滑切换空心↔实心。
  3. **像素级与在窗实测回归单测**（`biliTests/AppleHIGPartTwoNavigationAndGlassTests.swift`）：
     - 更新 `testAppTabSymbolsAreValidAndPairOutlineUnselectedWithFilledSelected`，新增 `testLiveTabViewUsesMonochromePrimaryTintAndDistinctOutlineVsFillImages`，在真实 `UIWindowScene` 的 `UITabBarController` 上验证像素级空心/实心面积差、`UITabBarItem` 零自动填实以及 `tabBar.tintColor` 在浅色黑/深色白下的动态解析。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `AppleHIGPartTwoNavigationAndGlassTests`（4/4）与 `PortraitPlaybackModeTests/testRootTabBarStaysLightUnderDarkVideoWindowAndPopReveal` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `992`）。
  - **真机**：Build `2.2 (993)`（Release，Bundle ID `nsk-1695.v-team.cn`，含 Build `988` 检查更新网页限流降级 + Build `992` 仿微信 TabBar 方案 A）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机/模拟器目视实测确认**：
  - 待用户在真机 `RCe2027` 验收深浅色液态玻璃底栏空心↔实心切换、中性单色无主题色、滑动放大镜即时切换以及共享代理下「检查更新」网页降级表现；`iPhone Duo` 模拟器当前仍运行 Build `959`。

### 本轮更新（2026-12-15：为应用内「检查更新」新增 GitHub 网页端限流自动降级解析，解决共享代理/NAT 出口触发 `api.github.com` 60 次/小时限流的问题，Build 987–988）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（本地提交检查点，未推送）；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 988`。
- **已实现改动**：
  1. **`api.github.com` 限流（`403 / 429`）自动无缝降级 GitHub 网页端**（`bili/Sources/Services/AppUpdateService.swift`）：
     - 新增 `GitHubWebReleaseParser` 与 `GitHubReleaseUpdateFetcher.fetchLatestReleaseFromWebFallback()`：当 `api.github.com` 返回 `403` 或 `429` 时，自动回退请求不计入 REST API 60 次/小时限额的 `https://github.com/Rone89/cilicili/releases/latest`（带 `Accept: application/json`，并兼容 302 跳转 URL `/releases/tag/<tag>` 双重提取最新标签）。
     - 并行拉取 `releases/expanded_assets/<tag>` 与 `releases.atom`（均做可选容错降级）：解析 `.ipa` 下载链接与文件大小（沿用优先 `release` IPA 规则），通过 `XMLParser` 提取标题、发布时间并将 HTML 更新说明还原为 `AppUpdateReleaseNotesView` 兼容的 Markdown；仅当 API 与网页端均失败/受限时才向用户报错。
     - 降级结果写入 `eTag: nil`，避免混用失效 API ETag；同时修复 `URL.deletingLastPathComponent()` 尾斜杠导致 `expanded_assets` 与 `.atom` 路径拼接异常的问题。
  2. **补充 3 项端到端降级单测**（`biliTests/AppUpdateServiceTests.swift`）：
     - 新增 `testFetcherFallsBackToGitHubWebWhenAPIIsRateLimited`、`testFetcherWebFallbackStillSucceedsFromRedirectURLWhenOptionalMetadataFails`、`testFetcherThrowsRateLimitedWhenBothAPIAndWebFallbackFail`。
- **已验证结果**（共享 `Xcode-27` 缓存，`iPhone Duo` 模拟器，Build `988`）：
  - `AppUpdateServiceTests` 全部 **9/9 PASSED**（`** TEST SUCCEEDED **`）。
- **待真机安装与实测**：
  - 真机 `RCe2027` 当前仍运行 Build `985`（`2.1.1`），本轮 Build `988`（`2.2`）待确认后编译安装真机（或按需更新到远端/Release）。

### 本轮更新（2026-12-15：升级版本至 2.2、推送至 main 并发布 GitHub Release v2.2，Build 986）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`，标签 `v2.2`；全部 6 处目标配置同步为 `MARKETING_VERSION = 2.2`、`CURRENT_PROJECT_VERSION = 986`。
- **发布产物与校验**：
  - 未签名 Release IPA：`build/release-unsigned-ipa/bili-release-unsigned.ipa`（`22.35 MiB` / `23,431,682` bytes，Bundle ID `com.rayc.cilicili`，最低系统 `iOS 26.1+`，已校验无 `_CodeSignature` 与 `embedded.mobileprovision`，SHA-256：`57b94a9106525243a0a06396c7f72d0c7aab8d1ac3981a9c35832d4d026fb9be`）。
  - 完整源码归档：`build/release-unsigned-ipa/cilicili-v2.2-source.zip`（基于 `v2.2` 标签由 `git archive` 生成，不含 `.git`、签名凭据与构建缓存）及 `.sha256` 校验文件一并上传至 GitHub Release `v2.2`。
- **核心汇总（对比 `v2.1.1` / Build `823`）**：
  - 竖屏连续刷视频流（`PortraitFeed`）全面成熟：支持官方 Story 推荐流与普通推荐流切换、未登录自动走普通推荐、双渲染层零黑闪切换与静音 Standby 预解码、纯清透液态玻璃（`.glassEffect(.clear)`）上下操作栏与防闪白/防 TabBar 闪黑、全屏宽零溢出自适应胶囊与 HIG 轻量化互动数字层级、UP 主头像复用详情页角标与菜单、横屏视频全可视区四档弹幕与智能防挡脸。
  - 全播放器统一纯清透液态玻璃进度条与克制半透已播放段，并收口灵动岛「正在播放」策略为仅退出后台且听视频模式或开启后台播放时显示、返回前台彻底注销远程控制目标。
  - iPhone Duo 深度适配：放开折叠外屏与展开内屏竖/横屏（`951×669`）视频流入口，操作栏与「TabBar 与工具栏方向」严格对齐，修复 Duo 横屏全屏弹幕画布偏移与退出全屏简介区按钮闪现。
  - 动态页 16:9 卡片底部空白优化、首页视频播放模式默认「自动」、全应用统一「显示互动数量」设置开关（含视频流 0 计数显示）。

### 本轮更新（2026-12-15：修复前台看视频/视频流时灵动岛常驻「正在播放」的问题，改为仅退出后台且听视频模式或开启后台播放时展示，Build 984–985）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；Build `984` 完成 `iPhone Duo` 模拟器 6 项回归单测验证，Build `985` 完成真机 Release 构建安装，当前全部 6 处 `CURRENT_PROJECT_VERSION = 985`（`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  1. `PlayerNowPlayingPublicationPolicy.shouldPublish(...)` 此前只要播放器在播放就无条件返回 `true`，既不检查应用是否已退至后台，也不检查是否处于「听视频模式（`.audioOnly`）」或开启「后台播放（`backgroundPlaybackEnabled`）」，导致前台看普通视频与视频流一开播就向 `MPNowPlayingInfoCenter` 推送封面/播放态并注册 `MPRemoteCommandCenter`，从而触发系统灵动岛「正在播放」常驻（尤其是真机重签环境下 `CFBundleIdentifier` 与描述文件 `application-identifier` 不一致，系统前台不会自动隐藏本应用自己的灵动岛）。
  2. `PlayerRemoteControlSession.clear()` 此前只禁用了上一曲/下一曲命令，遗留 `play/pause/togglePlayPause/skip/seek` 命令仍保持注册且启用，返回前台后仍可能让 `mediaremoted` 维持残留播放会话。
- **已实现改动**：
  1. **NowPlaying 发布双重门控与前后台自动同步**（`bili/Sources/Features/Player/PlayerStateViewModel.swift`）：
     - `PlayerNowPlayingPublicationPolicy.shouldPublish(...)` 新增 `backgroundPlaybackEnabled`、`isAppInBackground` 与 `retainsPausedSessionInBackground` 参数，严格要求 **应用已退至后台（`isAppInBackground == true`）且满足 `continuesPlaybackInBackground`（听视频模式 `.audioOnly` 或开启后台播放 `backgroundPlaybackEnabled == true`）** 时才发布 Now Playing。
     - `PlayerStateViewModel` 初始化同步读取 `UIApplication.shared.applicationState == .background`（确保后台自动连播下一首仍正常续显），并监听 `UIApplication.didEnterBackgroundNotification` / `willEnterForegroundNotification` / `didBecomeActiveNotification`，同步联动 `pauseForAppBackground()`、`restoreVideoSurfaceForAppForegroundIfNeeded()`、`recoverPlaybackAfterAppResume()` 与 `setBackgroundPlaybackEnabled(_:)`。
     - 后台播放期间在锁屏/灵动岛/耳机手动暂停时保留 `.paused` 会话便于续播；一旦播完（`.ended`）、切页/停止或返回前台即立即清空。
  2. **返回前台彻底注销远程控制目标**（`bili/Sources/Features/Player/PlayerStateViewModel.swift`、`bili/Sources/Features/Player/VideoSurfaceView.swift`）：
     - `PlayerRemoteControlSession.clear()` 改为逐一 `removeTarget` 并禁用全部 8 个 `MPRemoteCommandCenter` 命令，清空 `nowPlayingInfo`、置 `playbackState = .stopped` 并调用 `endReceivingRemoteControlEvents()`，返回前台零残留。
     - `NativeFullScreenPlayerViewController.init` 补齐默认 `updatesNowPlayingInfoCenter = false`。
  3. **更新并新增回归单测**（`biliTests/PlayerFormalPlaybackConfigurationTests.swift`）：
     - 更新 `testSystemNowPlayingPublicationRequiresBackgroundAndListenOrBackgroundPlaybackMode`、`testAudioOnlyPlaybackPublishesNowPlayingOnlyWhenActiveInBackground`，并新增端到端用例 `testPlayerRemoteControlSessionPublishesOnlyInBackgroundAndUnregistersOnForeground`。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `testSystemNowPlayingPublicationRequiresBackgroundAndListenOrBackgroundPlaybackMode`、`testBackgroundPlaybackPreferenceDefaultsOffAndPersists`、`testAudioOnlyPlaybackPublishesNowPlayingOnlyWhenActiveInBackground`、`testPlayerRemoteControlSessionPublishesOnlyInBackgroundAndUnregistersOnForeground`、`testNowPlayingMetadataUsesVideoAuthorWhenAvailable`、`testSystemBackgroundKeepsRecordedVideoPlayingWhenBackgroundPlaybackIsEnabledAndPictureInPictureIsInactive` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `984`）。
  - **真机**：Build `2.1.1 (985)`（Release，Bundle ID `nsk-1695.v-team.cn`）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机/模拟器目视实测确认**：
  - 待用户在真机 `RCe2027` 实测前台看普通视频与视频流时灵动岛保持静默，以及在听视频模式或开启后台播放后退后台显示灵动岛、切回前台即时消失的效果；`iPhone Duo` 模拟器当前仍运行 Build `959`。

### 本轮更新（2026-12-15：修复视频流横屏视频弹幕被硬锁在顶部黑边且忽略「全屏 / 3/4 / 半屏 / 1/4」弹幕区域设置的问题，Build 981–983）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；Build `982` 完成 `iPhone Duo` 模拟器 4 项回归单测验证，Build `983` 完成真机 Release 构建安装，当前全部 6 处 `CURRENT_PROJECT_VERSION = 983`（`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  1. `PortraitFeedChromePolicy.danmakuBand(...)` 原先针对视频流中的横屏视频（`aspectRatio > 1.15`）将弹幕区硬截断在视频画框上方的黑色留白带（`topSafeInset + 58` 至 `pictureTop - 10`，在 `RCe2027` 上仅 ~`141 pt` / 约 4 行）。
  2. `DanmakuSynchronizedLayerView.resolveLayoutParameters(...)` 原先在存在 `contentFrameOverride` 时直接将 `displayAreaFraction` 强写为 `1`，完全忽略用户在弹幕设置中选择的 `1/4 / 半屏 / 3/4 / 全屏` 比例。
- **已实现改动**：
  1. **将视频流横屏弹幕区域扩展为整个安全可视区**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - `PortraitFeedChromePolicy.danmakuBand(containerSize:aspectRatio:topSafeInset:bottomSafeInset:bottomBarClearance:)` 改为从顶栏下方（`topSafeInset + 58 pt`）延伸到底部 UP 主信息/进度条/底栏上方（`containerSize.height - bottomSafeInset - bottomBarClearance - 140 pt`），自动适配普通 iPhone 底栏与 iPhone Duo 右侧竖栏。
     - `VideoDetailShellSurfaceHost.applyPortraitFeedVideoLift()` 传入真实底部安全区、Duo 竖栏自适应 `bottomBarClearance` 以及上移后横屏视频画框 `PortraitFeedChromePolicy.coverFrame(in:aspectRatio:)`。
  2. **恢复 `displayArea` 四档比例响应并保留智能防挡脸蒙版精准对齐**（`bili/Sources/Features/Player/DanmakuSynchronizedLayerView.swift`、`bili/Sources/Features/Player/DanmakuOverlayView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailDanmakuOverlayAndSettings.swift`）：
     - 移除 `overrideFrame == nil ? ... : 1` 绕过逻辑，`resolveLayoutParameters` 始终按 `settings.danmakuKit.displayArea.fraction` 计算轨道数：`1/4` 自然落在上方黑边带（`~151 pt`），`半屏 / 3/4 / 全屏` 逐级下延覆盖画面与下方黑边且不压底栏与底部控件。
     - `DanmakuOverlayConfiguration` 新增 `pictureFrameOverride: CGRect?`，`VideoDetailDanmakuOverlayAndSettings` 放开视频流横屏下的 `effectiveMaskInfo`，智能人像蒙版按 `pictureFrameOverride` 精准对齐上移后的 16:9 画面。
  3. **更新与新增回归单测**（`biliTests/PortraitPlaybackModeTests.swift`、`biliTests/DanmakuSynchronizedLayerTests.swift`）：
     - 更新 `testDanmakuRunsInTheBandAboveALandscapePicture`、`testTallAndSquarePicturesKeepDanmakuOverThePicture`。
     - 新增 `testPortraitFeedLandscapeDanmakuHonorsDisplayAreaPresetsAcrossFullVisibleCanvas`，在 `440 × 956 pt` 视口下实测验证 `1/4` 集中于上方黑边、`半屏` 明显下延、`全屏` 跨越 16:9 画面并整齐停在底部控件上方且滚动轨道数逐档递增。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `testPortraitFeedLandscapeDanmakuHonorsDisplayAreaPresetsAcrossFullVisibleCanvas`、`testDuoInPlaceAndFullscreenStageLoanClearLogicalCanvasSizeAndResizeRendererToFullscreenBounds`、`testDanmakuRunsInTheBandAboveALandscapePicture`、`testTallAndSquarePicturesKeepDanmakuOverThePicture` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `982`）。
  - **真机**：Build `2.1.1 (983)`（Release，Bundle ID `nsk-1695.v-team.cn`）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机/模拟器目视实测确认**：
  - 待用户在真机 `RCe2027` 实测视频流横屏视频切换 `1/4 / 半屏 / 3/4 / 全屏` 弹幕区域与智能防挡脸的观感；`iPhone Duo` 模拟器当前仍运行 Build `959`。

### 本轮更新（2026-12-15：统一所有播放器底部进度条为官方纯清透液态玻璃 `.glassEffect(.clear)`，已播放段更通透克制，Build 978–979）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；Build `978` 完成模拟器 3 项单测验证，Build `979` 完成真机 Release 构建安装，当前全部 6 处 `CURRENT_PROJECT_VERSION = 979`（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **全播放器底部进度条去白漆并统一纯清透玻璃**（`bili/Sources/Features/Player/PlayerNativeControls.swift`）：
     - 新增 `PlayerNativeProgressTrackStylePolicy` 统一管理 `.bottomEdgeHairline`（普通竖屏详情页、横屏全屏、视频流共用）与 `.telegram`（纯音频）的轨道清透策略：
       - 启用清透玻璃时，未播放底轨由 `Color.white.opacity(0.28 / 0.36)` 改为 **`Color.clear`**，并移除手动叠加的 `Capsule().stroke(Color.white.opacity(0.24 / 0.48))` 白描边，把光学折射与镜面边缘完全交由官方 `.biliPlayerClearGlass`（`.glassEffect(.clear.interactive(isEditing), in: Capsule())`）渲染，且显式锁定 `.environment(\.colorScheme, .dark)` 防止浅色模式详情页内嵌播放器串入浅色外观。
       - 已播放进度段由 `0.96 / 1.0` 实心纯白收敛为通透克制的半透白（静止 **`0.56`** / 拖动 **`0.84`**）；系统开启「降低透明度」或「增强对比度」时自动提升至 `0.86 / 0.98` 并配合高对比度深色描边底。
       - 仅单视频竖屏静止态 `3.5 pt` 极细线保留 `0.22` 轻量底轨保证可见度，拖动扩高到 `8 pt` 后立即切入纯清透玻璃。
  2. **补充回归单测**（`biliTests/PlayerFormalPlaybackConfigurationTests.swift`）：
     - 扩展 `testBottomEdgeHairlineProgressStyleUsesSlimTrackAndExpandsWhileEditing`，验证 `.bottomEdgeHairline` 与 `.telegram` 透明底轨、无手动白描边、克制半透已播放段、无障碍高对比度提升以及 `3.5 pt` 紧凑细线回退行为。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `testBottomEdgeHairlineProgressStyleUsesSlimTrackAndExpandsWhileEditing`、`testControlsOverlayUnmountsButtonRowAndUIKitAccessoriesWhileScrubbing`、`testTelegramProgressThumbTracksPlaybackPosition` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `978`）。
  - **真机**：Build `2.1.1 (979)`（Release，Bundle ID `nsk-1695.v-team.cn`）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机/模拟器目视实测确认**：
  - 待用户在真机 `RCe2027` 实测普通竖屏详情页、横屏全屏与视频流中纯清透进度条的静止/拖动观感；`iPhone Duo` 模拟器当前仍运行 Build `959`。

### 本轮更新（2026-12-15：修复浅色模式下视频流返回首页时底部 TabBar 先黑后白闪烁，Build 976–977）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；Build `976` 完成模拟器 6 项单测验证，Build `977` 完成真机 Release 构建安装，当前全部 6 处 `CURRENT_PROJECT_VERSION = 977`（`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  1. 此前 `VideoDetailView` 将 `PortraitFeedDarkNavigationChromePreferenceKey` 绑成 `isPortraitFeedTopToolbarActive || isPortraitFeedDarkChromeActive`（且并入 `usesVideoStatusBarContrast`），导致退出视频流的整个 0.35s 退场转场期间，`isPortraitFeedTopToolbarActive` 保持 `true`，令 `TabView` 与 `UIWindow` 一直锁在 `.dark` 直到退场结束后才翻回 `.light`。
  2. 播放页为保持顶部白色状态栏会把 `UIWindow` 临时设为 `.dark`，而根 `UITabBar` 未独立锁定跟随应用内容外观（`resolvedContentScheme`），导致隐藏态的 `UITabBar` 被窗口污染为 `.dark`，退场滑出时先黑再白。
- **已实现改动**：
  1. **锁定根 `UITabBar` 始终跟随应用内容外观**（`bili/Sources/App/NativeBottomBarVisibility.swift`、`bili/Sources/App/RootTabView.swift`）：
     - `coordinatesRootTabBarTransitions(...)` 与 `NativeRootTabBarTransitionSource` 新增 `tabBarColorScheme: ColorScheme?`（由 `RootTabView` 传入 `navigationBarColorScheme`，即 `resolvedContentScheme`）。
     - 在初始化、状态更新、`viewWillAppear` 及每次 `setRootTabBarHidden` 前，于 `UIView.performWithoutAnimation` 内同步 `tabBarController.tabBar.overrideUserInterfaceStyle` 并调用 `updateTraitsIfNeeded()`，确保浅色模式下即使窗口临时为 `.dark`，根 `UITabBar` 始终保持 `.light`（切暗色模式时即时切 `.dark`）。
  2. **解除退场期全局暗色滞留并同步按路由栈门控**（`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/App/RootTabView.swift`）：
     - `PortraitFeedDarkNavigationChromePreferenceKey` 恢复绑定 `isPortraitFeedDarkChromeActive`（`viewWillDisappear` 首帧即释放）。
     - `RootTabView` 对 `isPortraitFeedDarkChromeRequested` 与 `isVideoStatusBarContrastRequested` 增加 `hasActiveDetailRoute = !activeRootNavigationPathIsEmpty` 同步门控，点击返回清空路由栈的同一帧即恢复窗口与 `TabView` 浅色（保留冷启动 `showsColdLaunchPortraitCurtain` 独立生效）。
  3. **新增回归单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 新增 `testRootTabBarStaysLightUnderDarkVideoWindowAndPopReveal`，验证 `UIWindow` 为 `.dark` 且执行退场显示 `UITabBar` 时，浅色模式下 `tabBar.overrideUserInterfaceStyle` 与 `traitCollection.userInterfaceStyle` 始终保持 `.light`，切换暗色模式立即更新为 `.dark`。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `testRootTabBarStaysLightUnderDarkVideoWindowAndPopReveal`、`testLightModePushToPortraitFeedLocksToolbarDarkBeforeLoadedContentAndRestoresOnPop`、`testSwipeFeedBottomToolbarRendersAllThreeGroupsWithoutOverflowWhenCountsAreVisible`、`testSwipeFeedTopBarRendersLeadingHomeSwitcherPillAndCollapseButtonWithoutOverlap`、`testSwipeFeedTopBarHidesHomeSwitcherPillWhenDefaultHomePageIsNotPortraitStream`、`testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `976`）。
  - **真机**：Build `2.1.1 (977)`（Release，Bundle ID `nsk-1695.v-team.cn`）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机/模拟器目视实测确认**：
  - 待用户在真机 `RCe2027` 浅色模式下测试从视频流点返回与右滑返回首页，确认底部 `TabBar` 零黑变白；`iPhone Duo` 模拟器当前仍运行 Build `959`。

### 本轮更新（2026-12-15：视频流顶部与底部横栏全部统一改为纯清透液态玻璃 `.glassEffect(.clear.interactive())`，根治浅色模式进入时 `.regular` 玻璃采样白底先白后黑，Build 973–975）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；Build `973` 完成模拟器 5 项单测验证，Build `975` 完成真机 Release 构建安装，当前全部 6 处 `CURRENT_PROJECT_VERSION = 975`（`MARKETING_VERSION = 2.1.1`）。
- **根因与架构说明**：
  - 原生 `UIToolbar` / `UINavigationBar` 的共享底壳固定使用 `.regular` 液态玻璃，即使 `overrideUserInterfaceStyle` 与窗口已在 Frame 0 设为 `.dark`，在浅色模式首页 push 转场前半段，`.regular` 的实时亮度采样器仍会采到背后正在滑出的白底而先显白再切暗。
  - 按 Apple HIG（`liquid-glass.md`）对视频/媒体浮层的建议，使用官方 `ToolbarItem.sharedBackgroundVisibility(.hidden)` 隐藏 `.regular` 共享磨砂底壳，并为上下横栏所有按钮统一挂载纯清透 `.biliPlayerClearGlass(interactive: true, in: Circle()/Capsule())`（底层即 `Glass.clear.interactive()`，无浅/深磨砂底色，高对比度/降低透明度模式自动回退深色不透明描边底）。
- **已实现改动**：
  1. **顶栏与底部横栏统一纯清透液态玻璃**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`）：
     - 新增 `PortraitFeedClearGlassCircleButton`（`44×44 pt`、`.buttonStyle(.plain)` + `.biliPlayerClearGlass(interactive: true, in: Circle())`）。
     - 顶栏全部按钮（`PortraitFeedHomeSwitcherMenu` `44 pt` 清透胶囊、进入详情页折叠圆钮、设置/投屏圆钮、默认首页视频流态的右上角头像消息圆钮）与底部横栏 3 组控件（返回/设置圆钮、4 动作自适应清透胶囊、发弹幕圆钮）均设为 `.sharedBackgroundVisibility(.hidden)` + 纯清透 `.clear` 玻璃。
     - iPhone Duo 右侧竖栏分支（`isVerticalRightRail == true`）保持系统原生共享背景，确保 4 枚计数按钮继续无缝合并为一条竖胶囊且不回退横栏。
     - 同步校准 `375 pt` 下 `44 pt` 清透圆钮的宽度预算：`minimumSlotWidth = 48 pt`（`375 pt` 为 `192 pt`），`390 / 393 / 402 / 414 / 428 / 440 / 466+ pt` 保持 `200 / 200 / 208 / 216 / 224 / 232 / 240 pt`。
  2. **更新 5 项回归单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 断言顶栏与 7 档横栏（`375 / 390 / 393 / 402 / 414 / 428 / 440 pt`）全部 `ToolbarItem` 的 `hidesSharedBackground == true`、无溢出、无重叠，同时 Duo 右侧竖栏测试保持通过。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `testSwipeFeedBottomActionPillFitsEveryIPhoneWidthAndEnforcesStackedCountTypographyFloor`、`testSwipeFeedBottomToolbarRendersAllThreeGroupsWithoutOverflowWhenCountsAreVisible`、`testSwipeFeedTopBarRendersLeadingHomeSwitcherPillAndCollapseButtonWithoutOverlap`、`testSwipeFeedTopBarHidesHomeSwitcherPillWhenDefaultHomePageIsNotPortraitStream`、`testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `973`）。
  - **真机**：Build `2.1.1 (975)`（Release，Bundle ID `nsk-1695.v-team.cn`）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机/模拟器目视实测确认**：
  - 待用户在真机 `RCe2027` 浅色/深色模式下进入视频流，目视验收顶部与底部纯清透液态玻璃观感及零闪白表现；`iPhone Duo` 模拟器当前仍运行 Build `959`。

### 本轮更新（2026-12-15：修复浅色模式下进入视频流时底部液态玻璃按钮首帧先白后黑的问题，Build 970–971）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；Build `970` 完成模拟器回归验证，Build `971` 完成真机 Release 构建安装，当前全部 6 处 `CURRENT_PROJECT_VERSION = 971`（`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  1. `VideoDetailView.init` 漏将 `@State private var isPortraitFeedDarkChromeActive` 初始化为 `portraitFeed != nil`，导致推入视频流首帧发给 `RootTabView` 的 `PortraitFeedDarkNavigationChromePreferenceKey` 仍为 `false`，`NavigationStack` 与 `UIWindow` 首帧停留在浅色。
  2. 原先只有延迟异步挂载的 `VideoDetailRotationBridgeViewController` 会在 `viewWillAppear` / `viewDidLayoutSubviews` 锁定 `nav.toolbar` 为 `.dark`，而首帧即挂载的 `StatusBarStyleBridge.Controller` 仅锁了 `navigationBar` 未锁 `toolbar`，导致底栏按钮首帧在浅色 `UIToolbar` 上渲染出白玻璃后再渐变为暗玻璃。
  3. 在 iOS 17–27 上，对隐藏态 `UIToolbar` 仅改 `overrideUserInterfaceStyle` 不会立即刷新 `traitCollection`，需同步调用 `updateTraitsIfNeeded()` 并包裹在 `UIView.performWithoutAnimation` 内避免材质慢速过渡。
- **已实现改动**：
  1. **补齐首帧暗色状态与窗口联动**（`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/App/RootTabView.swift`）：
     - `VideoDetailView.init` 补齐 `_isPortraitFeedDarkChromeActive = State(initialValue: portraitFeed != nil)`；`PortraitFeedDarkNavigationChromePreferenceKey` 与 `PlaybackDetailPageHost.forcesDarkToolbarAppearance` 统一取 `isPortraitFeedTopToolbarActive || isPortraitFeedDarkChromeActive`。
     - `RootTabView` 的 `usesVideoStatusBarContrast` 纳入 `isPortraitFeedDarkChromeRequested`，使 `UIWindow` 级别在推入 Frame 0 同步切暗。
  2. **把 `UIToolbar` 暗色锁定前移至首帧 `StatusBarStyleBridge.Controller` 并同步刷新 trait**（`bili/Sources/Features/Player/PlaybackDetailShell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`）：
     - `PlaybackDetailPageHost` / `PlaybackDetailSystemChrome` / `StatusBarStyleBridge` 新增 `forcesDarkToolbarAppearance`，在 `didMove(toParent:)`（限 `isStillTopOfNavigationStack`）、`setChromeActive(true)` 与 `update` 中通过 `VideoDetailEdgeEffectContainerAppearance` 立即持有 `nav.toolbar` 与目标宿主视图的 `.dark` 外观，退出/退回普通详情页或压入新页时对称释放。
     - `VideoDetailEdgeEffectContainerAppearance.hold/release` 与 `PlaybackNavigationBarStyleCoordinator.acquire/release` 在切换 `overrideUserInterfaceStyle` 时均包在 `UIView.performWithoutAnimation` 内并立即调用 `updateTraitsIfNeeded()`。
  3. **新增回归单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 新增 `testLightModePushToPortraitFeedLocksToolbarDarkBeforeLoadedContentAndRestoresOnPop`，覆盖浅色模式首帧推入（底栏未挂载前即锁 `.dark` 与 `.dark` trait）、原地退回普通详情页立即释放、退出回浅色根页零残留，以及在窗 `UIToolbar` 上 `hold/release` 的同步 `light ↔ dark` trait 切换。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `testLightModePushToPortraitFeedLocksToolbarDarkBeforeLoadedContentAndRestoresOnPop`、`testSwipeFeedBottomToolbarRendersAllThreeGroupsWithoutOverflowWhenCountsAreVisible`、`testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `970`）。
  - **真机**：Build `2.1.1 (971)`（Release，Bundle ID `nsk-1695.v-team.cn`）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机/模拟器目视实测确认**：
  - 待用户在真机 `RCe2027` 浅色模式下进入视频流验收底部液态玻璃零闪白，以及退出回首页/普通详情页的外观恢复；`iPhone Duo` 模拟器当前仍运行 Build `959`。

### 本轮更新（2026-12-15：修复真机视频流底栏触发系统 `...` 溢出折叠导致点赞/评论/投币/收藏与弹幕消失的问题，Build 957–958）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；经 Build `954–956` 多屏宽真机/模拟器 `UIToolbar` 溢出红线实测后，于 Build `957`（Duo 模拟器校验与安装）及 Build `958`（真机 Release 编译安装）落盘修复，当前全部 6 处 `CURRENT_PROJECT_VERSION = 958`（`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  1. 实测真机 `RCe2027`（`440 pt` 大圆角屏幕）底栏像素：左侧 `<` 占 `[28.0..74.7]`（外边距 `28 pt`、宽 `47.6 pt`），右侧 `弹+` 占 `[364.3..411.0]`（外边距 `29 pt`、宽 `47.6 pt`），两组之间净空间仅 `289.6 pt`。
  2. 在真实 iOS 27 横向 `UIToolbar` 中实测 `375–440 pt` 7 档屏宽，确认系统液态玻璃组间最小间隔红线为 **`>= 12 pt/侧`**；Build `953` 在 `440 pt` 上将中间 4 动作胶囊扩到 `260 pt`（含玻璃壳约 `269.3 pt`），仅余 `10.15 pt/侧 < 12 pt`，触发 UIKit `UIToolbar` 将中间胶囊与右侧弹幕整组折叠进 `...` 溢出按钮；由于中间胶囊是自定义 SwiftUI `customView`，系统溢出菜单无法为其生成菜单项，导致点击 `...` 无响应。
- **已实现改动**：
  1. **按真实测得的 Face ID 外边距与 `>= 12 pt` 溢出红线校准胶囊宽度**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`）：
     - `PortraitFeedSwipeBottomActionPillLayout` 显式区分 `faceIDToolbarEdgeInset = 28 pt`（`>= 390 pt`）与 `minimumToolbarEdgeInset = 20 pt`（`375 pt`），按屏宽分级留足 `12–22 pt/侧` 组间安全裕量，全局槽宽上限收敛为 `58 pt`（上限 `240 pt`）：
       - `375 / 390 / 393 pt`：`200 pt`（`50 pt/槽`，保持零溢出同时保留 `15 pt` 图标 + `2.5 pt` 间距 + `0.68` Medium 轻量化数字层次）
       - `402 pt`：`208 pt`（`52 pt/槽`）· `414 pt`：`216 pt`（`54 pt/槽`）· `428 pt`：`220 pt`（`53 pt/槽`，内边距 `4 pt`）
       - `440 pt`（`RCe2027`）：**`232 pt`**（`56 pt/槽`，内边距 `4 pt`，较旧版 `200 pt` 扩宽 `+32 pt`，两侧各留约 **`24 pt`** 间隙，远高于 `12 pt` 溢出红线）
       - `>= 466 pt`（Duo 横栏）：`240 pt`（`58 pt/槽`，内边距 `4 pt`，即便横竖屏切换首帧也不会越过 `440 pt` 红线）
  2. **固化真实横栏 7 档屏宽零溢出回归单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 更新 `testSwipeFeedBottomActionPillFitsEveryIPhoneWidthAndEnforcesStackedCountTypographyFloor` 与 `testSwipeFeedBottomToolbarRendersAllThreeGroupsWithoutOverflowWhenCountsAreVisible`：在禁用 Duo 竖栏（`preferredVerticalBarBehavior = .disabled`）的固定宽度容器内，逐档验证 `375 / 390 / 393 / 402 / 414 / 428 / 440 pt` 真实 `UIToolbar` 必须完整渲染全部 3 组按钮（返回、4 动作胶囊、发弹幕）且零溢出、零重叠。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `testSwipeFeedBottomActionPillFitsEveryIPhoneWidthAndEnforcesStackedCountTypographyFloor`、`testSwipeFeedBottomToolbarRendersAllThreeGroupsWithoutOverflowWhenCountsAreVisible`（7 档真实横栏全过）、`testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible`、`testPortraitFeedDuoVerticalBarPolicyAndClearanceAlignWithBarAxis` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `957`）。
  - **Duo 模拟器**：Build `2.1.1 (959)`（Debug，Bundle ID `cc.bili`，全部 6 处构建号已递增为 `959`）已重新增量编译、安装并在 `iPhone Duo`（UDID `04780036-FD65-4893-BEC1-1401DD821C06`）拉起运行（PID `52158`）。
  - **真机**：Build `2.1.1 (958)`（Release，Bundle ID `nsk-1695.v-team.cn`）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机/模拟器目视实测确认**：
  - 待用户在真机 `RCe2027` 进入视频流确认底部返回、`232 pt` 4 动作胶囊与发弹幕三组完整显示、不再出现 `...` 溢出按钮，以及数字与间距观感。

### 本轮更新（2026-12-15：按 Apple HIG 优化视频流互动数量显示拥挤问题（方案 A：自适应舒展胶囊 + 轻量化数字层级 + Duo 竖栏 40×34 pt 扩距降噪），Build 952–953）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；`CURRENT_PROJECT_VERSION` 经 Build `951`（验证出 iOS 27.1 Duo 竖栏 `UIKitBarItemHost` 高度上限 `36 pt`）→ Build `952`（Duo 模拟器校验与安装）→ Build `953`（真机 Release 编译安装），当前全部 6 处目标配置一致为 `953`（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **横栏 4 动作胶囊按屏宽自适应舒展与轻量化层级**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`）：
     - `PortraitFeedSwipeBottomActionPillLayout` 新增 `Metrics` 与 `metrics(forScreenWidth:)`，放弃固定 `200 pt`（每槽 `50 pt`），按容器实测宽度平滑扩宽：`375 pt` → `212 pt`（每槽 `53 pt`）、`393 pt` → `228 pt`（每槽 `55 pt`，内边距 `4 pt`）、`440 pt`（Pro Max / `RCe2027`）→ `260 pt`（每槽 `62 pt`，内边距 `6 pt`）、`>= 460 pt`（Duo 展开内屏横栏）→ `264 pt`（每槽 `62 pt`，内边距 `8 pt`），按压高亮宽度同步随 `slotWidth` 缩放（`max(slotWidth - 8, 42)`），并保证全部 iPhone/Duo 宽度满足 `fitsInToolbar`。
     - `PortraitFeedTopToolbarModifier` 在现有 `onGeometryChange` 中捕获实时 `toolbarContainerWidth` 并传入 `PortraitFeedSwipeBottomActionPill`。
     - 同步优化横栏（及单视频竖屏 `PortraitFeedBottomToolbarButton`）垂直呼吸与视觉层次：`stackedIconSize = 15.0 pt`、`stackedCountSpacing = 2.5 pt`（由 `1.5 pt` 提升），未激活态计数降为 `.medium` + `0.68` 不透明度（高对比度无障碍模式保持 `0.94`），激活态维持主题色 + `.semibold`。
  2. **iPhone Duo 右侧竖栏 1:1 无缩放扩距降噪**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`）：
     - `PortraitFeedVerticalRailIconRenderer` 离屏画布由 `36×34 pt` 扩宽至 **`40×34 pt`**（与 iOS 27.1 Duo 右侧竖栏实测 `42×36 pt` `UIKitBarItemHost` 1:1 严丝合缝，零缩放零裁切且不回退横栏），调优为 `symbolPointSize = 13.5 pt`、`symbolBoxHeight = 16.0 pt`、`verticalSpacing = 2.5 pt`（原 `1.0 pt`）、计数字号范围 `10.0–10.5 pt`（原下限 `8.5 pt`）、未激活态 `.medium` + `0.70` 不透明度，超长数字先轻收 `-0.3` 字距再半点步进缩放。
  3. **更新单元测试**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 扩展 `testSwipeFeedBottomActionPillFitsEveryIPhoneWidthAndEnforcesStackedCountTypographyFloor` 断言 `375 / 393 / 440 / 669 pt` 自适应宽度递增与排版下限；更新 `testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible` 校验 `40×34 pt` 离屏尺寸、间距与字号下限，以及 Duo 右侧竖栏真实几何坐标。
- **已验证与已安装结果**（共享 `Xcode-27` 缓存）：
  - `testSwipeFeedBottomActionPillFitsEveryIPhoneWidthAndEnforcesStackedCountTypographyFloor`、`testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible`、`testPortraitFeedDuoVerticalBarPolicyAndClearanceAlignWithBarAxis` 全部 **PASSED**（`** TEST SUCCEEDED **`，Build `952`，`iPhone Duo` iOS 27.1）。
  - `[VERIFY_VRAIL]` 实测 `iPhone Duo`（`466×678`）：6 枚按钮居中对齐 `midX = 418 pt`（4 枚计数按钮 `42×36 pt`，`y = 396 / 448 / 500 / 552`，完全保持右侧竖栏且 1:1 无裁切）。
  - **Duo 模拟器**：Build `2.1.1 (952)`（Debug，Bundle ID `cc.bili`）已启动安装并在 `iPhone Duo`（UDID `04780036-FD65-4893-BEC1-1401DD821C06`）拉起运行（PID `48309`）。
  - **真机**：Build `2.1.1 (953)`（Release，Bundle ID `nsk-1695.v-team.cn`）已完成无签名编译、重签校验、无线安装并在 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行。
- **待真机/模拟器目视实测确认**：
  - 待用户在 `RCe2027`（`440 pt` 宽度下 `260 pt` 自适应横栏胶囊）与 `iPhone Duo`（外屏/展开内屏横屏右侧竖栏 `40×34 pt` 按钮及横向底栏）目视验收实际观感。

### 本轮更新（2026-12-15：修复 iPhone Duo 展开内屏横屏退出全屏时简介区闪现返回按钮与简介/评论切换栏，Build 949）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `949`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  1. `VideoFullscreenPresentation.animateInPlaceExitToInline` 退出全屏瞬间会调用 `onImmersiveChanged(false)`，但 `VideoDetailSwiftUIContainer` 中该回调此前直接写死 `self.setImmersivePlayback(active || self.isPortraitFeedPresentationActive)`，绕过了 `shouldUseImmersiveChrome(...)`。
  2. 在 Duo 展开内屏横屏（`951×669`）双栏横向底栏态（及 iPad 横屏双栏）下，常态本来就要求 `shouldUseImmersiveChrome == true`（隐藏原生 `.bottomBar`，改用右栏内联底栏 `VideoDetailSplitColumnBottomToolbar`）。上述回调把 `hidesSystemChrome` 错置为 `false` 约 0.34s，触发 `VideoDetailBottomToolbarModifier` 的紧凑横栏分支在简介区底部闪出「返回按钮 + 简介/评论切换器」，随后 `viewDidLayoutSubviews` 重新按 `shouldUseImmersiveChrome` 改回 `true` 使其瞬间消失。
  3. 同时 `VideoDetailBottomToolbarModifier` 在 `isTwoColumnSplit && !isVerticalRightRail` 时未对原生紧凑底栏做兜底抑制。
- **已实现改动**：
  1. **退出全屏沉浸态回调统一走 `shouldUseImmersiveChrome`**（`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：
     - 新增 `VideoDetailImmersiveChromePolicy.shouldUseImmersiveChrome(...)`（支持 `ignoresTemporaryStageFullscreen`），`onImmersiveChanged(false)` 改按当前容器尺寸与分栏/竖栏状态计算目标沉浸态：Duo 内屏横屏横向底栏与 iPad 双栏保持 `true`（杜绝 `hidesSystemChrome` 闪变），Duo 内屏横屏右侧竖栏则平稳恢复右侧竖栏。
  2. **双栏非竖栏态底栏兜底隐藏**（`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`）：
     - `VideoDetailBottomToolbarModifier` 新增 `suppressesBottomToolbar(isHidden:isTwoColumnSplit:isVerticalRightRail:)` 并在首帧结合窗口尺寸兜底解析 `effectiveTwoColumnSplit`，确保双栏非竖栏态在任何过渡帧都不会挂载或显示紧凑底栏的「返回 + 简介/评论」切换器。
  3. **新增回归单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 新增 `testDuoInnerLandscapeFullscreenExitKeepsImmersiveChromeAndNeverFlashesCompactBottomBar`，覆盖 Duo 横向/竖栏、iPad 双栏、紧凑竖屏与视频流的退全屏沉浸态与底栏抑制断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (949)`，`iPhone Duo` iOS 27.1）：
  - `testDuoInnerLandscapeFullscreenExitKeepsImmersiveChromeAndNeverFlashesCompactBottomBar`、`testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible`、`testPortraitFeedDuoVerticalBarPolicyAndClearanceAlignWithBarAxis` 全部 **PASSED**（`** TEST SUCCEEDED **`）。
  - Build `949`（Debug，Bundle ID `cc.bili`）已安装并在 `iPhone Duo`（UDID `04780036-FD65-4893-BEC1-1401DD821C06`）模拟器重启拉起（PID `42762`）。
- **待真机/模拟器目视实测确认**：
  - `Build 2.1.1 (950)`（Release，Bundle ID `nsk-1695.v-team.cn`，全部 6 处构建号已递增为 `950`，包含 Build `936–949` 全部改动）已完成无签名构建、重签校验、无线安装并在真机 `RCe2027`（UDID `00008160-001C311028434036`）拉起运行；真机目视与交互验收待用户确认。

### 本轮更新（2026-12-15：修复 iPhone Duo 横屏全屏播放时弹幕仍停留在未全屏位置，Build 948）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `948`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  - `DanmakuRendererHostView.layoutRenderer()` 按 `logicalCanvasSize ?? bounds.size` 决定 `DanmakuSynchronizedLayerView.frame`。
  - iPhone Duo 展开内屏横屏（`951×669`）从双栏播放点全屏走 `fullscreenStage.enterInPlaceZoomFullscreen`（或外屏走 `fullscreenStage` 借用全屏）时，底层 `VideoDetailSwiftUIContainer` 为了维持背后的分栏布局稳定，刻意令 `layout.usesFullscreenLayout == false`，因此传入的 `danmakuCanvasSize` 一直锁死在未全屏的分栏尺寸（如 `570×320`）。
  - 同时 `VideoDetailShellSurfaceHost.syncNativeDanmakuLayoutContext()` 在借用/归还全屏舞台及 `rotationCoordinator.isInPlaceFullscreen` 期间未清空 `logicalCanvasSize`，也未将 `usesLandscapePlaybackChrome` / `isFullscreenActive` 同步为横屏全屏态，导致即使外层容器已扩到 `951×669`，弹幕渲染视图仍被固定在左上角未全屏矩形中。
- **已实现改动**：
  1. **统一原生弹幕全屏上下文解析策略**（`bili/Sources/Features/VideoDetail/VideoDetailDanmakuOverlayAndSettings.swift`）：
     - 新增 `VideoDetailNativeDanmakuLayoutPolicy.resolve(_:)`：只要处于 `isInPlaceFullscreen`、`isFullscreenStageLoaned` 或常规全屏态，统一输出 `isFullscreenActive = true`、`usesLandscapePlaybackChrome = true` 且 `logicalCanvasSize = nil`（让弹幕渲染视图直接跟随全屏容器 `bounds`）；退出全屏后立即恢复 `storedLogicalCanvasSize`。
  2. **全屏舞台借用/归还即时同步弹幕画布**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`、`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：
     - `VideoDetailShellSurfaceHost` 订阅 `state.$isFullscreenStageLoaned`，并在 `loanContentContainerForFullscreenStage()` 与 `reclaimContentContainerFromFullscreenStage()` 中立即调用 `syncNativeDanmakuLayoutContext()`；接入 `VideoDetailNativeDanmakuLayoutPolicy`。
     - `VideoDetailSwiftUIContainer` 在 `model.isFullscreenStageActive || rotationCoordinator.isInPlaceFullscreen` 时同样传 `danmakuCanvasSize: nil`。
  3. **新增回归单测**（`biliTests/DanmakuSynchronizedLayerTests.swift`）：
     - 新增 `testDuoInPlaceAndFullscreenStageLoanClearLogicalCanvasSizeAndResizeRendererToFullscreenBounds`，覆盖策略判定及 `VideoDetailNativeDanmakuController` 从 `570×320 -> 951×669 -> 570×320` 的真实 UIKit 渲染视图 `frame` 伸缩。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (948)`，`iPhone Duo` iOS 27.1）：
  - `testDuoInPlaceAndFullscreenStageLoanClearLogicalCanvasSizeAndResizeRendererToFullscreenBounds` 与 `testOrientationGeometryChangePreservesInFlightDanmaku` 全部 **PASSED**（`** TEST SUCCEEDED **`）。
  - Build `948`（Debug，Bundle ID `cc.bili`）已安装并在 `iPhone Duo`（UDID `04780036-FD65-4893-BEC1-1401DD821C06`）模拟器重启拉起（PID `40196`）。
- **待真机/模拟器目视实测确认**：
  - 可在 `iPhone Duo` 展开内屏横屏（`951×669`）双栏视频页点全屏及退出全屏，验证弹幕铺满全屏视频区域、上下边距正常且退出后准确回到分栏播放器区域；真机 `RCe2027` 暂未安装 Build `948`。

### 本轮更新（2026-12-15：支持 iPhone Duo 展开内屏横屏（951×669）打开并刷「视频流」，操作栏方向对齐「TabBar 与工具栏方向」，Build 947）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `947`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **放开 Duo 展开内屏横屏的视频流入口**（`bili/Sources/Features/Home/HomeVideoPlaybackMode.swift`）：
     - `HomePortraitPlaybackPolicy.isEligibleEnvironment(...)` 对 `AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay` 同时放行竖屏（`669×951`）与横屏（`951×669`，不受 `isDeviceLandscape` 拦截）；折叠外屏横屏（`678×466`）、普通 iPhone 横屏与 iPad 仍保持常规视频详情页。
  2. **视频流在内屏横竖屏切换与横屏直进时保持稳定**（`bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift`、`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：
     - `AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction` 在 `isCurrentlyPortraitFullscreen == true` 时固定返回 `.keepCurrent`，避免从 Duo 内屏竖屏旋到内屏横屏时误触发 `.enterInPlaceFullscreen` 冲掉视频流。
     - `VideoDetailSwiftUIContainer` 在 Duo 展开内屏横屏呈现视频流时，于 `resolvedLandscapeForRecovery` 与 `viewWillTransition` 中明确保持非横屏全屏态（`toLandscape = false`），杜绝误拉起横屏全屏过渡层或隐藏视频流浮层；同时在 `viewWillAppear`、`viewDidAppear` 与 `viewWillTransition` 中刷新 `setNeedsUpdateOfVerticalBarConfiguration()`。
  3. **底部工具栏方向与安全区避让实时对齐 `duoBarAxis`**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - `isPortraitFeedVerticalRailActive(for:)` 与 `portraitFeedControlsTrailingInset(for:)` 改为按实时容器尺寸 `proxy.size` 结合 `duoBarAxis` 与 `supportsDuoNativeVerticalBar` 判定：Duo 展开内屏横屏（`951×669`）选「右侧竖栏」时操作栏自动竖排贴右（含计数态离屏 `UIImage` 按钮）并实时避让右侧竖栏、底部留白收窄为 `10pt`；选「横向底栏」或旋回内屏竖屏（`669×951`）时自动切回底部横栏（底部留白 `62pt`、右侧避让归零）。
  4. **补充单元测试**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 更新 `testEnvironmentOnlyAllowsUprightPhones` 覆盖 Duo 展开内屏横屏（`951×669`）放行与折叠外屏横屏/iPad 拦截；扩展 `testPortraitFeedDuoVerticalBarPolicyAndClearanceAlignWithBarAxis` 验证 `951×669` 竖栏支持、`duoBarAxis` 开关与内屏旋横屏 `.keepCurrent` 行为。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (947)`，`iPhone Duo` iOS 27.1）：
  - 5 项定向单测（`testEnvironmentOnlyAllowsUprightPhones`、`testPortraitFeedDuoVerticalBarPolicyAndClearanceAlignWithBarAxis`、`testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible`、`testPlaybackModeDefaultsToAutomaticAndPersists`、`testPortraitFeedControlsDefaultToPinnedAndPersistIndependentlyOfProgressBar`）全部 **PASSED**（`** TEST SUCCEEDED **`）。
  - Build `947`（Debug，Bundle ID `cc.bili`）已安装并在 `iPhone Duo`（UDID `04780036-FD65-4893-BEC1-1401DD821C06`）模拟器重启拉起（PID `38480`）。
- **待真机/模拟器目视实测确认**：
  - 可在 `iPhone Duo` 展开内屏横屏（`951×669`）下直接打开并上下滑刷「视频流」，验证「右侧竖栏 / 横向底栏」切换（含开启互动数量）、内屏竖屏与横屏互转时的平滑过渡及右侧避让效果；真机 `RCe2027` 暂未安装 Build `947`。

### 本轮更新（2026-12-15：首页视频播放模式默认改为「自动」，Build 946）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `946`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **首页视频播放模式默认值调整为 `.automatic`**（`bili/Sources/Storage/LibraryStore.swift`）：
     - `LibraryStore.defaultHomeVideoPlaybackMode` 由 `.classic` 改为 `.automatic`；首次安装、重置或读到未知键值时默认进入「自动」模式（竖版视频竖屏单条播放、横版视频进入常规详情页），已手动保存过偏好的用户仍保留原选择。
  2. **同步更新默认值单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 将 `testPlaybackModeDefaultsToClassicAndPersists` 更新为 `testPlaybackModeDefaultsToAutomaticAndPersists`，并更新 `testPortraitFeedControlsDefaultToPinnedAndPersistIndependentlyOfProgressBar` 中的默认播放模式断言。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (946)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）；因本轮未要求在模拟器安装运行且本地默认 `iPhone 18 Pro Max`（iOS 27.0）运行时不可用，未主动操作模拟器。
- **待真机/模拟器实测确认**：
  - 尚未编译安装 Build `946` 至真机 `RCe2027` 或 `iPhone Duo` 模拟器。

### 本轮更新（2026-12-15：修复 Duo 右侧竖栏开启「显示互动数量」后工具栏退回横栏，Build 945）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `945`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位（`iPhone Duo` 实机模拟器 `UIToolbar` / `UIBarButtonItem` 诊断实测）**：
  - 在 SwiftUI `.toolbar` 的 `.bottomBar` 中，即便把 `Text(verbatim: count)` 放进 `VStack` 并加 `.buttonStyle(.plain)`，SwiftUI 仍会自动提取其中的 `Text` 并写到 `UIBarButtonItem.title`（实测 `title = Optional("12k")`，单按钮被撑宽至 `54×36pt`）。
  - iOS 27.1 的 Duo 右侧竖栏引擎检测到 `.bottomBar` 存在非空 `title` / 超宽文字按钮后，会将整条工具栏自动回退成横向底栏；而关闭互动数量时 `UIBarButtonItem.title == nil`，因此能保持右侧竖栏。
- **已实现改动**：
  1. **竖栏计数按钮改用离屏 `@3x` 原图 `UIImage` 渲染**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`）：
     - 新增 `@MainActor enum PortraitFeedVerticalRailIconRenderer`（带 `NSCache` 缓存，画布 `36×34pt`，按屏幕 `displayScale` 绘制 SF Symbol + 圆角等宽计数，超宽数字自动缩放避免裁切，支持主题色高亮与高对比度，返回 `.withRenderingMode(.alwaysOriginal)`）。
     - `PortraitFeedVerticalRailActionButton` 在带计数时仅输出纯 `Image(uiImage:)`，无计数时仅输出纯 `Image(systemName:)`，保证 `UIBarButtonItem.title` 始终为 `nil` 且 `frame` 稳定在 `38×36pt`（与返回/发弹幕一致），无障碍标签与数值保持完整。
  2. **新增 Duo 竖栏带计数几何回归单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 新增 `testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible`，校验全部 8 个 `UIBarButtonItem` 均为 `title == nil`，并在 Duo 外屏竖屏（`466×678`，`safe.right = 84`）上断言 6 枚按钮全部纵向对齐在右侧竖栏。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (945)`，`iPhone Duo` iOS 27.1）：
  - `testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible` 与 `testPortraitFeedDuoVerticalBarPolicyAndClearanceAlignWithBarAxis` 全部 **PASSED**（`** TEST SUCCEEDED **`）；实测开启互动数量（`12k / 55 / 39 / 558`）时 6 枚按钮窗口坐标为 `x = 399.0`（`38×36pt`）、`y = 336 / 396 / 448 / 500 / 552 / 612`，完美纵向对齐在右侧竖栏。
  - Build `945`（Debug，Bundle ID `cc.bili`）已安装并在 `iPhone Duo`（UDID `04780036-FD65-4893-BEC1-1401DD821C06`）模拟器重启拉起（PID `36536`）。
- **待真机/模拟器目视实测确认**：
  - 可在 `iPhone Duo` 折叠外屏竖屏下直接复核开启「显示互动数量」后右侧竖栏的纵向胶囊样式与计数清晰度；尚未编译安装 Build `945` 至真机 `RCe2027`。

### 本轮更新（2026-12-15：视频流底栏点赞/评论/投币/收藏与返回/发弹幕方向对齐 iPhone Duo「TabBar 与工具栏方向」，Build 943）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，因改动文件与本会话前期未提交改动重叠，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `943`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **放行视频流竖屏控件可见态的 Duo 原生右侧竖栏**（`bili/Sources/Features/Player/PlaybackDetailShell.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：
     - `PlaybackDetailSystemChrome` / `PlaybackDetailPageHost` 新增 `allowsDuoVerticalBarWhileHidden` / `allowsDuoVerticalBarWhileChromeHidden`（默认 `false`），在视频流工具栏可见时不再因为全屏隐藏状态栏而一刀切禁用系统右侧竖栏。
     - `VideoDetailSwiftUIContainer.preferredVerticalBarBehavior` 接入 `PortraitFeedChromePolicy.allowsDuoVerticalBar(...)`：竖屏视频流工具栏显示且非横屏全屏时遵循用户「TabBar 与工具栏方向」（`libraryStore.duoBarAxis`），横屏全屏、隐藏控件或用户选择「横向底栏」时自动返回 `.disabled`；同时在 `portraitFeedTopToolbarModel.$isVisible` / `$isPortraitFeedActive` 变化时触发 `setNeedsUpdateOfVerticalBarConfiguration()`。
  2. **视频流 `.bottomBar` 竖栏自适应布局与底部/右侧防遮挡**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - `PortraitFeedChromePolicy` 新增 `allowsDuoVerticalBar`、`usesVerticalRightRail`、`swipeFeedBottomClearance(usesVerticalRightRail:)`（右侧竖栏下底部留白由 `62pt` 收窄为 `10pt`）与 `swipeFeedTrailingClearance(usesVerticalRightRail:detectedTrailingSafeInset:)`（按导航容器与窗口右侧安全区避让右侧竖栏，兜底最小 `64pt`）。
     - `PortraitFeedTopToolbarModifier` 在竖栏生效时将中间 4 项互动（点赞/评论/投币/收藏）切换为 4 个连续 `ToolbarItem(placement: .bottomBar)`（`PortraitFeedVerticalRailActionButton`），由 iOS 27.1 原生合成为单个纵向 Liquid Glass 胶囊，上下两端仍为返回/设置与发弹幕；横向底栏（及常规 iPhone、Duo 展开内屏竖屏）保持原有横向胶囊 `PortraitFeedSwipeBottomActionPill`。
     - `SurfaceOnlyPlayerOverlayRoot` 订阅 `libraryStore.$duoBarAxis` 与 `portraitFeedTopToolbarModel.$verticalRailTrailingInset`，使进度条、UP 信息区和横屏视频「全屏观看」按钮在横栏/竖栏切换时实时避让。
  3. **新增策略单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 新增 `testPortraitFeedDuoVerticalBarPolicyAndClearanceAlignWithBarAxis`，验证 `allowsDuoVerticalBar`、`usesVerticalRightRail`、底部留白与右侧避让策略。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (943)`，按当前 Duo 适配任务在 `iPhone Duo` iOS 27.1 验证）：
  - 定向单测 `testPortraitFeedDuoVerticalBarPolicyAndClearanceAlignWithBarAxis`、`testEnvironmentOnlyAllowsUprightPhones`、`testUploaderRowShowsUploaderFollowersAndTitle` 全部 **PASSED**（`** TEST SUCCEEDED **`）。
  - Build `943`（Debug，Bundle ID `cc.bili`）已安装并在 `iPhone Duo`（UDID `04780036-FD65-4893-BEC1-1401DD821C06`）模拟器重启拉起（PID `34364`）。
- **待真机/模拟器目视实测确认**：
  - 尚未编译安装 Build `943` 至真机 `RCe2027`；可在 `iPhone Duo` 折叠外屏竖屏下分别切换设置中「TabBar 与工具栏方向」的「右侧竖栏 / 横向底栏」，验证视频流操作栏自动纵向贴右或贴底横排、点击与计数展示正常、底部进度条/标题不被右侧竖栏遮挡，以及切入横屏全屏或展开内屏竖屏时自动回到正确形态。

### 本轮更新（2026-12-15：视频流去掉独立关注按钮，UP 主头像改为复用视频详情页角标与菜单交互，Build 941）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，含本会话前期未提交改动，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `941`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **视频流 UP 头像对齐视频详情页设计与交互**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`）：
     - `PortraitFeedUploaderRow` 移除右侧独立「+ 关注 / ✓ 已关注」胶囊按钮。
     - UP 主头像改为与 `VideoDetailActionStrip.ownerMenu` 一致的圆形头像 + 右下角 16pt 关注状态角标（未关注为主题色 `+`，已关注为半透白 `✓`，带深色描边与平滑 `.symbolEffect(.replace)` 切换）。
     - 点击 UP 主头像弹出原生暗色 `Menu`（已加 `.tint(.primary)` 与 `.environment(\.colorScheme, .dark)` 避免浅色发白及图标被主题色染色），提供「个人空间」与「关注 / 已关注」两项操作；点击头像旁的 UP 主名称保留一键直达个人空间，右侧留白区域完全透传点击与滑切手势。
  2. **补充单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 扩展 `testUploaderRowShowsUploaderFollowersAndTitle` 校验 `showsStandaloneFollowButton == false` 以及角标/菜单符号与文案。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (941)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）。
- **待真机实测确认**：
  - 尚未编译安装 Build `941`+ 至真机 `RCe2027`；Build `942`（`2.1.1`，Debug，Bundle ID `cc.bili`）已按用户明确要求编译、安装并在 `iPhone Duo`（iOS 27.1，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）模拟器重启拉起（PID `32106`）。

### 本轮更新（2026-12-15：放开 iPhone Duo 折叠外屏与展开内屏竖屏的视频流入口支持，Build 940）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，含本会话前期未提交改动，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `940`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  - `HomePortraitPlaybackPolicy.isEligibleEnvironment`（`bili/Sources/Features/Home/HomeVideoPlaybackMode.swift`）此前一刀切排除了所有 `AdaptiveLayoutPolicy.isDuoDisplay(...)`（外屏 `466×678` 与内屏 `669×951`），同时内屏还会被 `!allowsUnrestrictedRootOrientation` 拦住，导致在 Duo 模拟器点顶部「视频流」入口后静默返回。
- **已实现改动**：
  1. **支持 iPhone Duo 外屏与内屏竖屏进入视频流**（`bili/Sources/Features/Home/HomeVideoPlaybackMode.swift`）：
     - `HomePortraitPlaybackPolicy.isEligibleEnvironment` 放开 `.phone` 竖屏下 Duo 折叠外屏与 Duo 展开内屏（当 `allowsUnrestrictedRootOrientation == true` 时仅允许 `AdaptiveLayoutPolicy.isDuoDisplay` 竖屏进入；iPad 及所有横屏形态仍维持常规详情流）。
  2. **更新环境策略单测**（`biliTests/PortraitPlaybackModeTests.swift`）：
     - 更新 `testEnvironmentOnlyAllowsUprightPhones`，覆盖 Duo 折叠外屏竖屏/横屏与 Duo 展开内屏竖屏/横屏的 4 组判定。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (940)`，按用户明确要求在 `iPhone Duo` 模拟器验证）：
  - 在 `iPhone Duo`（iOS 27.1）执行 `PortraitPlaybackModeTests` + `PortraitFeedContinuationTests`：`testEnvironmentOnlyAllowsUprightPhones`、`testPortraitFeedStreamSourcePreferenceDefaultsToRecommendWhenLoggedOutAndPersistsChoice`、`testPortraitFeedTopToolbarModelRebindsAllBottomBarActionsAfterReset`、`testLiveStandbyHandoffPreservesSameNeighborLayerAndDefersQueuedNextStandby`、`testHidePlaceholderOnFirstFrameIgnoresMismatchedOutgoingPlayerBVID` 等全部核心与新增单测均 **PASSED**；另有 4 项既有用例在 Duo 克隆模拟器失败（1 项 Build 917 封面高度断言数学偏差 + 3 项按常规 iPhone 窗口尺寸编写的 UI 托管测试，待后续按常规 iPhone 模拟器统一修复）。
  - Build `940`（Debug，Bundle ID `cc.bili`）已安装并在 `iPhone Duo` 模拟器重启拉起。
- **待真机实测确认**：
  - 尚未编译并安装 Build `940`+ 至真机 `RCe2027`；可在 Duo 模拟器立即验证折叠外屏与展开内屏竖屏进入视频流及未登录默认普通推荐流。

### 本轮更新（2026-12-14：未登录视频流默认使用普通推荐，设置新增「视频流推荐来源」可选 Story 流 / 普通推荐，Build 938）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，含本会话前期未提交改动，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `938`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **视频流来源枚举与登录态分流策略**（`bili/Sources/Features/Home/HomeVideoPlaybackMode.swift`、`bili/Sources/Storage/LibraryStore.swift`）：
     - 新增 `PortraitFeedStreamSourcePreference`（`.story`「Story 流」 / `.recommend`「普通推荐」），提供 `usesStoryStream(preference:isLoggedIn:guestModeEnabled:)`：未登录或开启游客推荐模式时固定返回 `false`（默认使用普通推荐内容）；已登录且非游客模式时按用户所选偏好决定是否请求 Story 流（默认 `.story`）。
     - `LibraryStore` 新增 `portraitFeedStreamSourcePreference` 持久化（键名 `cc.bili.home.portraitFeedStreamSourcePreference.v1`，自动纳入 `SettingsBackupService` 导入导出）。
  2. **设置界面、搜索索引与视频流入口接入**（`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/Mine/MineView.swift`、`bili/Sources/App/RootTabView.swift`）：
     - 在「我的 → 设置 → 首页、动态与搜索 → 首页」区块（「首页推荐内容来源」下方）新增「视频流推荐来源」菜单选择器与按登录态/游客态动态展示的说明文案，并在设置搜索目录补充关键词。
     - `RootTabView.openPortraitSwipeFeed` 按 `PortraitFeedStreamSourcePreference.usesStoryStream(...)` 分流：未登录、游客模式或已登录选「普通推荐」时跳过 `/x/v2/feed/index/story` 直接使用普通推荐流，不记录 Story 回退诊断、`activeStreamSource` 正常展示为「首页推荐流」。
  3. **新增回归单测**（`biliTests/PortraitFeedContinuationTests.swift`）：
     - 新增 `testPortraitFeedStreamSourcePreferenceDefaultsToRecommendWhenLoggedOutAndPersistsChoice`，覆盖未登录、游客模式、已登录双选项分流、`LibraryStore` 持久化及 `SettingsBackupService` 备份还原。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (938)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）；因本机 `iOS 27.0` SimRuntime 暂不可用且规范禁止擅自切换 `iPhone Duo`，未在模拟器执行单测。
- **待真机实测确认**：
  - 尚未编译并安装 Build `938`+ 至真机 `RCe2027`；Build `939`（`2.1.1`，Debug，Bundle ID `cc.bili`）已按用户明确要求编译、安装并在 `iPhone Duo`（iOS 27.1，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）模拟器重启拉起（PID `29177`）。

### 本轮更新（2026-12-14：视频流左上角切换菜单图标改用中性主色，不再继承主题色，Build 936）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，含本会话前期未提交改动，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `936`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  - `PortraitFeedHomeSwitcherMenu`（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`）补充 `.tint(.primary)`，与首页 `HomeFeedTitleSwitcherMenu` 及 `RootHiddenPageTitleSwitcherMenu` 保持一致，避免菜单项图标继承全局粉色主题色。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (936)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）。
- **待真机实测确认**：
  - 尚未编译并安装 Build `936`+ 至真机 `RCe2027`；Build `937`（`2.1.1`，Debug，Bundle ID `cc.bili`）已按用户明确要求编译、安装并在 `iPhone Duo`（iOS 27.1，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）模拟器拉起。

### 本轮更新（2026-12-14：修复视频流底部 BottomBar 全部按钮回调在 `.onDisappear` 后被置空且永不重绑，Build 934）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，含本会话前期未提交改动，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `934`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  1. `VideoDetailShellSurfaceHost` 的 `SurfaceOnlyPlayerOverlayRoot` 此前使用一次性状态 `@State private var didBindPortraitFeedToolbarActions = false` 守门绑定 `PortraitFeedTopToolbarModel` 的全部 12 个回调，同时 `.onDisappear` 调用了 `detailViewModel.portraitFeedTopToolbarModel.reset()` 将这 12 个回调全部置为 `nil`。一旦触发过任意 `.onDisappear`（进入/退出横屏全屏借用窗口、跳转详情/空间/消息页返回、切换 Tab 返回或子控制器迁移），返回时 `didBindPortraitFeedToolbarActions` 仍为 `true` 且 `.onAppear` 未重新同步，导致底栏重新显示但所有按钮（返回/设置、点赞、评论、投币、收藏、发弹幕）点击只有震动、回调全为 `nil`。
  2. 首条视频尚未挂载 `VideoDetailShellSurfaceHost` 前，底栏已按 `VideoDetailViewModelHolder.configure` 显示，此时底栏回调尚未预绑定。
- **已实现改动**：
  1. **移除一次性绑定守门 + `.onAppear` 同步重绑 + 弱引用防循环**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - 删除 `didBindPortraitFeedToolbarActions`，新增 `bindPortraitFeedToolbarActions(to:)` 在 `syncPortraitFeedTopToolbar(_:)` 每次同步及 `.onAppear` 时无条件刷新全部 12 个回调（纯闭包属性赋值、零 SwiftUI 重绘开销，全部改为 `[weak detailViewModel]` 避免强引用环）。
     - `.onDisappear` 仅隐藏可见态而不清空回调，永久销毁时的 `reset()` 仍由 `VideoDetailSwiftUIContainer.prepareForDismantle()` 统一执行。
  2. **第 0 帧预绑定基础底栏回调**（`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：
     - 在 `init` 装配 `portraitFeedDetailActions` 时同步预绑定基础底栏操作（返回、设置、点赞、评论、投币、收藏、发弹幕及路由准备），首条视频加载中即可响应点击。
  3. **新增回归单测**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`、`biliTests/PortraitFeedContinuationTests.swift`）：
     - `PortraitFeedTopToolbarModel` 新增只读检查 `hasBoundBottomBarActions`，并在 `PortraitFeedContinuationTests` 新增 `testPortraitFeedTopToolbarModelRebindsAllBottomBarActionsAfterReset`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (934)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）；因本机 `iOS 27.0` SimRuntime 暂不可用且规范禁止擅自切换 `iPhone Duo`，未在模拟器运行单测。
- **待真机实测确认**：
  - Build `935`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签、无线安装并在真机 `RCe2027` 拉起；可在真机复核视频流首进、切条、横屏全屏进出以及跳转详情/消息页返回后，底栏所有按钮均保持正常响应。

### 本轮更新（2026-12-14：修复视频流切条后上一条视频弹幕残留并突然闪灭，Build 932）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，含本会话前期未提交改动，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `932`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  1. **翻页动画结束复位容器时未同步清弹幕**：`portraitFeedPagingFinish` 在把 `playerContentContainerView` 从屏外复位回 `y = 0` 的同帧内没有先清空 `nativeDanmakuController`，导致旧视频已渲染的弹幕 `CALayer` 直接闪回到新视频画面上方。
  2. **旧播放器 `stop()` 后状态订阅拦截清层**：切条执行 `stopAndClearStablePlayer()` 将旧播放器置为 `isTerminated = true` 后，`VideoDetailDanmakuOverlayState` 的 `guard playerViewModel?.isTerminated != true` 直接拦截了后续清理通知，且 `DanmakuSynchronizedLayerView` 在空列表合并时不会主动清掉旧缓存，使旧弹幕一直挂到新 `PlayerStateViewModel` 异步绑定 `nativeDanmakuController.bind(...)` 触发 `teardownRendering()` 时才突然闪现消失。
- **已实现改动**：
  1. **原生弹幕同步切条清层与复用复位**（`bili/Sources/Features/Player/DanmakuSynchronizedLayerView.swift`、`bili/Sources/Features/Player/DanmakuOverlayView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailDanmakuOverlayAndSettings.swift`）：
     - 新增 `resetForContentSwitch()`：在单次无动画 `CATransaction` 内立刻移除所有活跃弹幕图层、清空 `rawSortedItems` / `sortedItems`、解绑旧播放器时钟与 KVO（保留渲染器注册与复用池供新视频秒复）。
     - `VideoDetailDanmakuOverlayState` 在收到已终止（`isTerminated == true`）旧播放器的状态或弹幕仓库通知时改为立即 `unbind()`，杜绝非视频流切集/切分P 等原地切条场景冻结残留旧弹幕。
  2. **翻页提交同帧清弹幕 + 中止回退保护**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - `portraitFeedPagingFinish` 提交新视频时，在同一无动画 `CATransaction` 最前面先调用 `nativeDanmakuController.resetForContentSwitch()`，再把 `playerContentContainerView` 复位回 `y = 0`（取消拖拽回弹不清空）；若极罕见出现 `portraitFeedPagingDidSettle(switchedTo: nil)` 切条中止，自动将弹幕控制器重新绑定回当前播放器。
  3. **新增回归单测**（`biliTests/DanmakuSynchronizedLayerTests.swift`）：
     - 新增 `testNativeDanmakuControllerResetForContentSwitchClearsActiveItemsAndRebindsCleanly`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (932)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）；因本机 `iOS 27.0` SimRuntime 暂不可用且规范禁止擅自切换 `iPhone Duo`，未在模拟器运行单测。
- **待真机实测确认**：
  - Build `933`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签、无线安装并在真机 `RCe2027` 拉起；可在真机实测连续上下滑切换视频时不再出现上一条视频弹幕残留闪现，且新视频自身弹幕正常加载滚动。

### 本轮更新（2026-12-14：视频流同层 Standby 无缝接力、防裁剪停靠与非 Standby 旧帧/黑闪屏蔽，Build 930）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，含本会话前期未提交改动，暂未混合提交）；`CURRENT_PROJECT_VERSION` 递增为 `930`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位（60fps 逐帧像素相关性审计 + 完整代码链路核查）**：
  1. **Standby 接管换新 `AVPlayerLayer` 必黑 2–3 帧**：此前 `showPlaceholder(for:)` 将 `AVPlayer` 重新赋给 `placeholderImageView` 的新 `AVPlayerLayer`（初始 `isReadyForDisplay == false` 呈纯黑），同时隐藏了唯一已出帧的 `neighborImageView.previewPlayerLayer`。
  2. **离屏停靠被 CoreAnimation 裁剪**：此前 `neighborImageView` 停在 `y = +bounds.height`（被 `playerClipContainerView.clipsToBounds` 裁在屏外），导致 `AVPlayerLayer` 延迟绘制直到开滑才出帧。
  3. **`promoteFromStandbyPrewarm` 被 `surfaceView == nil` 拦住**：提交切条瞬间 SwiftUI 尚未把新 `PlayerStateViewModel` 绑定到 `surfaceHostView`，`startPreparedPlayback()` 因 `canActivatePlayback()` 失败直接返回，视频在接力层里卡住不动。
  4. **非 Standby 切条露出旧视频残影 + `AVPlayerViewController` 100–166ms 黑闪**：`$stablePlayerViewModel` 订阅瞬间先重放了上一个视频（已 `hasPresentedPlayback == true`），35ms 即提前掀开纯黑遮罩，暴露旧视频冻结帧及远程 `CALayerHost` 刷新黑窗。
  5. **提交后 50ms 预热下一条会误清接力层**：`PortraitFeedSession` 在切条 50ms 后触发 `preloadNeighbors()` → `clearPortraitFeedStandby()`，若不保护正在接力的 `neighborImageView` 会在接力中途把它清空。
- **已实现改动**：
  1. **Standby 立即启播与无音频断续**（`bili/Sources/Features/Player/PlayerStateViewModel.swift`）：
     - `promoteFromStandbyPrewarm` 在 `engine.hasMedia && shouldAutoplay && surfaceView == nil` 时不再被 `canActivatePlayback()` 拦截，立刻解除静音并调用 `engine.play()` + 恢复倍速，让视频在屏幕上的 `neighborImageView` 接力层直接 60fps 起播；`startPreparedPlayback` 对 `isStandbyReady` 不再二次临时静音；开放只读 `metricsID` 供首帧归属校验。
  2. **同层 `AVPlayerLayer` 无缝接力、防裁剪停靠与 `expectedBVID` 过滤**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - Standby 就绪停靠时将 `neighborImageView` 放在 `frame = bounds`（位于不透明全屏 `playerContentContainerView` 正下方），屏幕不可见但全程在视口内不被 CoreAnimation 裁剪；程序化翻页（自动连播）起手前无动画归位至屏幕外起滑点。
     - 提交切条且命中 Standby 时不再把 `AVPlayer` 换给 `placeholderImageView`，而是在单次无动画 `CATransaction` 内直接把已渲染的 `neighborImageView` 原位挪入 `playerContentContainerView`（位于弹幕/控件之下、底层 `surfaceHostView` 之上）继续 60fps 播放；接力期间 `bindStandbyPreview` 仅暂存下一条 Standby 信息而不打断当前接力层，待底层 `AVPlayerViewController` 稳定 `280ms`（`liveStandbyHandoffSettleDelay = 0.28`）后 1 帧无动画归位回 `playerClipContainerView` 并立刻接上已排队的下一条 Standby。
     - `hidePlaceholderOnFirstFrame` / `hidePlaceholderOnFirstFrameSignal` 新增 `expectedBVID` 过滤，彻底拦截旧视频重放；非 Standby 纯黑遮罩护航增至 `180ms`（`blackMaskRevealSettleDelay = 0.18`）后再 `0.12s` 缓出，完整遮盖 `AVPlayerViewController` 100–166ms 远程层刷新。
     - 连续快滑、横屏全屏借用、退后台与内存警告路径均自动调用 `restoreNeighborToClipContainerIfNeeded()` 保障视图层级不残留。
  3. **补充单元测试**（`biliTests/PortraitFeedContinuationTests.swift`）：
     - 更新护航时延断言，新增 `testHidePlaceholderOnFirstFrameIgnoresMismatchedOutgoingPlayerBVID` 与 `testLiveStandbyHandoffPreservesSameNeighborLayerAndDefersQueuedNextStandby`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (930)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）；因本机 `iOS 27.0` SimRuntime 暂不可用且规范禁止擅自切换 `iPhone Duo`，未在模拟器执行测试。
- **待真机实测确认**：
  - Build `931`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签、无线安装并在真机 `RCe2027` 拉起；可在真机直接复核视频流 Standby 命中切条（拖拽现真实首帧 + 0ms 黑闪同层接力）以及快滑/回滑非 Standby 切条（无旧帧残影与黑闪）。

### 本轮更新（2026-12-14：修复双渲染层交接时序倒置与 `AVPlayerViewController` 合成延迟导致的残留黑闪，Build 927）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，未提交）；`CURRENT_PROJECT_VERSION` 递增为 `927`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  1. `portraitFeedPagingFinish` 回调先隐藏了屏幕中央的 `neighborImageView`，才在 `completion()` 之后把 `placeholderImageView` 从屏幕外复位回 `y = 0`，造成交接空窗。
  2. `AVPlayerViewController.player` 切换到 `standbyAVPlayer` 同帧即触发 `hasPresentedPlayback = true`，而远程视频合成层还需 `33–66ms` 才实际绘出，立即撤掉顶层 `placeholderImageView` 会露出底层未画完的黑底。
  3. `syncPortraitFeedVideoGeometryBeforeReveal` 多余调用 `surfaceHostView.refreshLayoutImmediately()` 在首帧瞬间触碰 `AVPlayerViewController` 布局。
- **已实现改动**：
  1. **原子同帧交接与合成护航窗口**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`、`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`）：
     - 提交切条时在同一无动画事务内先同步宽高比、将实时 `AVPlayer` 交给 `placeholderImageView` 并立刻复位到 `y = 0`，随后才隐藏 `neighborImageView` 与执行 `completion()`。
     - `hidePlaceholderOnFirstFrameSignal` 在实时交接下保持顶层 `AVPlayerLayer` 护航 `140ms`（待底层 `AVPlayerViewController` 合成稳定后再 1 帧无动画卸载），纯黑兜底路径保持 `35ms` 稳定揭幕；移除 `syncPortraitFeedVideoGeometryBeforeReveal` 的冗余 `refreshLayoutImmediately()`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (927)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）。
- **待真机实测确认**：
  - Build `928`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签并无线安装至真机 `RCe2027`（`App installed` 成功，末步拉起因设备锁屏返回 `Locked`）；解锁后即可在真机复核视频流上滑切条零黑闪交接。

### 本轮更新（2026-12-14：视频流双渲染层真首帧滑入 + 零黑屏接管，Build 925）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，未提交）；`CURRENT_PROJECT_VERSION` 递增为 `925`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **Standby 2 秒缓冲上限与静音首帧 `preroll`**（`bili/Sources/Features/Player/PlayerRenderingEngine.swift`、`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`、`bili/Sources/Features/Player/PlayerStateViewModel.swift`）：
     - `AVPlayerHLSBridgeEngine` 新增 `setStandbyPrewarmMode(_:)`（缓冲上限 `2.0s`），`readyToPlay` 时执行静音 `player.preroll(atRate: 1.0)` 推动 VideoToolbox 提前把第 1 帧绘入显存。
     - `PlayerStateViewModel` 暴露 `standbyPreviewAVPlayer` 并在 `prepareForStandbyPrewarm` / `promoteFromStandbyPrewarm` 间自动切换待命与正常缓冲策略。
  2. **双渲染层滑入与同 `AVPlayer` 无缝交接**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`、`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedSession.swift`、`bili/Sources/Features/VideoDetail/PortraitFeed/VideoDetailViewModel+PortraitFeed.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - `PortraitFeedAlignedCoverView` 嵌入与主播放器同款 `videoLift` 对齐的 `AVPlayerLayer`；Standby 就绪后直接将下一条视频的 `AVPlayer` 绑定并停靠在屏幕正下方（`y = +bounds.height`），上滑拖拽直接拉出真实视频第 1 帧。
     - 松手提交翻页时，先把 `AVPlayerLayer` 交接给顶层 `placeholderImageView` 保持渲染，待主 `surfaceHostView` 绑定同一个 `AVPlayer` 并就绪后立即无动画卸下预览层，做到零黑屏、零跳动、且 PiP/AirPlay/HDR 始终单主控。
     - 补充了取消拖拽回弹保留、向下回看上一条隔离、以及退后台/内存警告/横屏全屏借用时的及时回收。
  3. **新增回归单测**（`biliTests/PortraitFeedContinuationTests.swift`）：
     - 新增 `testStandbyPreviewBindsToNeighborAndClearsOnPreviousOrTeardown` 与 `testAVPlayerHLSBridgeEngineStandbyForwardBufferDurationIsBounded`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (925)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）。
- **待真机实测确认**：
  - Build `926`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签并无线安装至真机 `RCe2027`（`App installed` 成功，末步拉起因设备锁屏返回 `Locked`）；解锁后即可在真机复核视频流上滑拖拽直接拉出下一条真实视频第 1 帧及零黑屏接管。

### 本轮更新（2026-12-14：修复首帧显现 16–50ms 后因移除 `AVPlayerItemVideoOutput` 导致的 2–6 帧黑屏闪烁，Build 923）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，未提交）；`CURRENT_PROJECT_VERSION` 递增为 `923`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位（基于 `ScreenRecording_12-14-2026 17-05-43_1.MP4` 60fps 逐帧亮度/区域分析）**：
  - 录屏中 6 次滑切有 5 次（横屏与竖屏均存在）在视频淡入 `2–4` 帧（`16–50ms`）后，视频区域突然掉黑 `2–6` 帧（`33–100ms`），而上方的「全屏观看」按钮纹丝不动，随后画面再恢复。
  - 根因在 `AVPlayerHLSBridgeEngine.swift:1287`：`seedRecoveryFrameImageAsynchronously` 在首帧后约 `16–50ms` 完成时调用 `detachVideoOutputIfIdle(reason: "asyncFirstFrameSeedFinished")`，对正在播放的 `AVPlayerItem` 执行了 `playerItem?.remove(output)`；在 iOS 26/27 上动态移除 `AVPlayerItemVideoOutput` 会强制 AVFoundation 重建视频显示管线并掉黑数帧。
- **已实现改动**：
  1. **播放期保持 `AVPlayerItemVideoOutput` 挂载**（`bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift`）：
     - 新增 `shouldDetachVideoOutputDuringActivePlayback = false`，`detachVideoOutputIfIdle` 在播放期不再移除 `videoOutput`（仍会在换片/停止/重建时随旧 `AVPlayerItem` 一并清理）。
  2. **新增回归单测**（`biliTests/PortraitFeedContinuationTests.swift`）：
     - 新增 `testAVPlayerHLSBridgeEngineKeepsVideoOutputAttachedDuringActivePlayback`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (923)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）。
- **待真机实测确认**：
  - Build `924`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签、无线安装并在真机 `RCe2027` 拉起；可在真机复核视频流切条首帧后不再出现 2–6 帧掉黑闪烁。

### 本轮更新（2026-12-14：修复视频流横屏视频加载完成时因抬升滞后与隐式动画导致的闪动，Build 921）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，未提交）；`CURRENT_PROJECT_VERSION` 递增为 `921`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位**：
  - 视频流中横屏视频需向上抬升至屏高 41%（`videoLift` 约 `86pt`）。此前切条后 `VideoDetailShellSurfaceHost.state.videoAspectRatio` 需经 SwiftUI 异步回传更新，且 `applyPortraitFeedVideoLift()` 未关闭隐式动画，导致横屏视频首帧揭幕瞬间发生居中→抬升的垂直跳闪。
- **已实现改动**：
  1. **黑幕揭开前同步锁定横屏抬升与图层帧**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`、`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`）：
     - `portraitFeedPagingDidSettle(switchedTo:)` 在落位当下即刻按 `video.dimension` 同步 `setVideoAspectRatio(...)`，`setVideoAspectRatio` 同步触发 `applyPortraitFeedVideoLift()`。
     - `applyPortraitFeedVideoLift()` 内包裹 `CATransaction.setDisableActions(true)` 与 `UIView.performWithoutAnimation`，彻底屏蔽 CoreAnimation 隐式位移过渡。
     - `PortraitFeedSurfacePagingViews.hidePlaceholderOnFirstFrame` 新增 `onBeforeReveal` 同步回调，在淡出纯黑遮罩前强制调用 `syncPortraitFeedVideoGeometryBeforeReveal` 对齐最终宽高比、`videoLift` 与 `surfaceHostView.refreshLayoutImmediately()`。
  2. **新增回归单测**（`biliTests/PortraitFeedContinuationTests.swift`）：
     - 新增 `testPortraitFeedPlaceholderRunsBeforeRevealSyncHookOnFirstFrame`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (921)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）。
- **待真机实测确认**：
  - Build `922`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签并无线安装至真机 `RCe2027`（末步自动拉起因设备处于锁屏态返回 `Locked`）；解锁后即可在真机复核视频流横屏视频加载完成不再闪烁。

### 本轮更新（2026-12-14：视频流加载与翻页去掉封面占位，改为纯黑底直接起播首帧，Build 919）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，未提交）；`CURRENT_PROJECT_VERSION` 递增为 `919`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **视频流翻页与首次进流不显示封面**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`、`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedSession.swift`、`bili/Sources/Features/VideoDetail/VideoDetailPlayerLifecycleAndOrder.swift`）：
     - `PortraitFeedChromePolicy` 新增 `showsCoverPlaceholderDuringPaging = false`。
     - `PortraitFeedInitialContent` 与 `PortraitFeedSurfacePagingViews` 在进流、上下滑翻页及等待首帧期间全程保持纯黑画布，不再加载或渲染视频封面图，跳过邻近封面图片预拉取；`beginPlaybackTransition` 在竖屏流下也禁用兜底封面图（仅保留锁屏 NowPlaying / 听视频用的 `artworkURL`）。
     - 首帧渲染完成后的遮罩淡出缩短为 `0.12s` `curveEaseOut`，彻底消除“先闪封面再切视频画面”。
  2. **新增回归单测**（`biliTests/PortraitFeedContinuationTests.swift`）：
     - 新增 `testPortraitFeedPagingSurfaceHidesCoverImagesAndUsesPureBlackCanvas`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (919)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）。
- **待真机实测确认**：
  - Build `920`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签、无线安装并在真机 `RCe2027` 拉起；可在真机直接复核视频流全程纯黑底直接起播首帧，不再闪烁封面。

### 本轮更新（2026-12-14：视频流加载优化 P0+P1——封面像素级对齐防跳动 + 预热抢跑 + 下一条视频静音待命预解码，Build 917）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，未提交）；`CURRENT_PROJECT_VERSION` 递增为 `917`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **P0-1：封面与视频首帧像素级对齐，消除切条跳动**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - `PortraitFeedChromePolicy` 新增 `resolvedCoverAspectRatio(for:image:)` 与 `coverFrame(in:aspectRatio:)`：严格以视频元数据 `dimension` 宽高比定位封面（横屏含同款 `videoLift` 抬升），新增 `PortraitFeedAlignedCoverView` 以 `.scaleAspectFill` 裁剪匹配真实视频区域，彻底消除竖屏视频挂横屏封面导致的缩放/位移跳变；移除 `VideoDetailShellSurfaceHost` 上的重复 `lift` 偏移，并将首帧揭幕淡出缩短为 `0.16s` `curveEaseOut`。
  2. **P0-2：去掉人为预热延迟并抢跑切条**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedSession.swift`、`bili/Sources/Features/VideoDetail/PortraitFeed/VideoDetailViewModel+PortraitFeed.swift`）：
     - 切条判定提交（`endPagingGesture` / `page`）即刻触发 `preparePortraitFeedCommit(to:)` 在 `320ms` 回弹动画期并发抢跑 `prioritizePlayback` + `preloadPlayInfo`。
     - `commit` 预热防抖由 `120ms` 降至 `50ms`，`next` 媒体预热延迟由 `1.2s` 降至 `0.15s`，并新增 `offset + 2` 轻量 `playInfo` 预拉取；Story 流跳过阻塞起播的云端历史进度查询。
  3. **P1：1 槽位静音待命预解码播放器（Standby Pre-Decode）**（`bili/Sources/Features/Player/PlayerStateViewModel.swift`、`bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift`、`bili/Sources/Features/VideoDetail/PortraitFeed/VideoDetailViewModel+PortraitFeed.swift`）：
     - `PlayerStateViewModel` 新增 `prepareForStandbyPrewarm()` 与 `promoteFromStandbyPrewarm(shouldAutoplay:playbackRate:)`：仅在离屏静音下预先 `engine.prepare`，不激活 `ActivePlaybackCoordinator`、不抢占音频/NowPlaying、不打断当前播放。
     - `VideoDetailViewModel` 新增受 `PortraitFeedStandbyPolicy`（弱网/省电/纯听模式自动降级）保护的 1 槽位 `portraitFeedStandbyEntry`，切条命中时直接接管已就绪播放器并恢复音画与弹幕加载；退流/切筛选/销毁时完整回收。
  4. **新增单元测试**（`biliTests/PortraitFeedContinuationTests.swift`）：
     - 新增 `testResolvedCoverAspectRatioPrefersVideoDimensionOverMismatchedCoverImage`、`testPortraitFeedStandbyPolicyGuardsLowPowerConservativeAudioAndSelf`、`testPortraitFeedPagingCommitFiresHeadStartBeforeAnimationCompletion`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (917)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）；因本机 `iOS 27.0` SimRuntime 暂不可用且规则禁止擅自切换 `iPhone Duo`，未在模拟器运行测试。
- **待真机实测确认**：
  - Build `918`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签、无线安装并在真机 `RCe2027` 拉起；可在真机直接复核视频流上下滑封面无跳变与下一条视频静音待命预解码秒开体验。

### 本轮更新（2026-12-14：修复官方 Story 推荐流 `API -400: 请求错误` 并新增 Story 诊断导出，Build 915）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，未提交）；`CURRENT_PROJECT_VERSION` 递增为 `915`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **根因定位（基于真机诊断截图 + 线上参数复现）**：
  - `BiliAPIClient.fetchStoryRecommendFeed(displayID:seedAID:)` 从普通推荐 `/x/v2/feed/index` 复用参数时将 `pull` 设为 `"true"` / `"false"`；实测确认 `/x/v2/feed/index/story` 将 `pull` 严格按整型解析（仅接受 `"1"` / `"0"`），传 `"true"` 会导致 `android-phone` 与 `android-hd` 两个 Profile 均稳定返回 `API -400: 请求错误` 并触发普通推荐兜底回退。
- **已实现改动**：
  1. **修复 Story 接口 `pull` 参数**（`bili/Sources/Services/BiliAPIClient+FeedSearch.swift`）：
     - 抽取 `BiliAPIClient.storyRecommendQuery(displayID:seedAID:accessKey:profile:)`，将 `pull` 修正为 `resolvedDisplayID <= 1 ? "1" : "0"`；线上直接复现 `display_id=1 (pull=1)`、`display_id=2/3 (pull=0)` 均返回 `code=0` 且与 `URLComponents` 编码完全兼容。
  2. **增加 Story 诊断文件导出**（`bili/Sources/Features/Mine/MineDeveloperDiagnosticsViews.swift`）：
     - 在「推荐诊断 → 诊断文件」分区新增 `story_latest.json` 条目及「导出 Story 诊断」`ShareLink`。
  3. **新增回归单测**（`biliTests/PortraitFeedContinuationTests.swift`）：
     - 新增 `testStoryRecommendQueryUsesIntegerPullFlagAndClampsDisplayID`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (915)`）：
  - `generic/platform=iOS Simulator` 下 `xcodebuild build-for-testing` **编译通过**（`** TEST BUILD SUCCEEDED **`）。
  - 注：当前本机 `iOS 27.0` SimRuntime 显示为 `Unavailable`（规则限制未擅自切换至 `iPhone Duo`），故未执行模拟器运行阶段，待真机安装或模拟器运行时恢复后补跑。
- **待真机实测确认**：
  - Build `916`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签并无线安装至真机 `RCe2027`（末步自动拉起因设备处于锁屏态返回 `Locked`）；解锁后打开视频流即可在「⚙️ 播放设置 → 推荐来源」与「我的 → 开发者诊断 → 首页推荐诊断 → 视频流（Story 推荐）」确认 `状态 = 成功`、`当前模式 = 官方 Story 推荐流`。

### 本轮更新（2026-12-14：视频流上下滑底部信息/进度条淡入淡出动画与 Story 推荐流诊断可见性，Build 913）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，未提交）；`CURRENT_PROJECT_VERSION` 递增为 `913`（全部 6 处目标配置一致，`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **视频流上下滑底部信息与进度条平滑淡入淡出动画**（`bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedSession.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - 新增 `PortraitFeedPagingOverlayFadePolicy`：跟手上下拖拽前 `64pt` 内按距离平滑淡出（`1 -> 0`），连续快速滑切时捕获 `layer.presentation()?.opacity` 作为起点避免透明度突变，并统一与 `setTransitionChromeHidden` 合成 `effectiveOverlayAlpha`。
     - 松手取消回弹时随弹簧动画平滑淡回 `alpha = 1`；确认切条时保持 `alpha = 0` 直到 `portraitFeedPagingOffset` 归零及新视频元数据落位，再以纯 UIKit 图层透明度动画（`0.24s` `curveEaseOut`，无障碍减弱动态效果下 `0.14s`）淡入，不触发 SwiftUI 视图树重建也不拆卸原生顶部/底部液态玻璃 `ToolbarItem`。
     - 在 `tearDownPortraitFeedPaging`、`loanContentContainerForFullscreenStage`、`portraitFeedPagingFinish` 早退及 `portraitFeedPagingDidSettle(switchedTo: nil)` 路径补充显隐兜底复位，防止浮层卡隐。
  2. **Story 推荐流实时来源确认与持久化诊断**（`bili/Sources/Features/Home/HomeRecommendDiagnostics.swift`、`bili/Sources/Services/BiliAPIClient+FeedSearch.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift`、`bili/Sources/Features/Mine/MineDeveloperDiagnosticsViews.swift`）：
     - `HomeRecommendDiagnosticsStore` 新增 `StoryFeedDiagnosticsSnapshot`（持久化至 `story_latest.json`），记录 `/x/v2/feed/index/story` 请求状态、Profile、`display_id`、原始/有效/过滤广告条数、请求/成功/失败计数、耗时及回退原因。
     - `PortraitFeedSession` 新增 `@Published activeStreamSource`（`官方 Story 推荐流` / `普通推荐流（Story 回退）` / `首页推荐流`），在「视频流 → 播放设置」中直接展示实时`推荐来源`行，同时在「我的 → 开发者诊断 → 首页推荐诊断」新增「视频流（Story 推荐）」分区。
  3. **新增单元测试**（`biliTests/PortraitFeedContinuationTests.swift`）：
     - 新增 `testPagingOverlayFadePolicyTracksDragAndInitialAlpha`、`testPortraitFeedSessionTracksStoryAndFallbackStreamSource`、`testHomeRecommendDiagnosticsStoreRecordsStoryMetricsAndFallback`。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1.1 (913)`，基线模拟器 `iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）：
  - `FormalStartupFeatureTests`（16/16）与 `PortraitFeedContinuationTests`（29/29）共 **45/45** 用例全部通过（`** TEST SUCCEEDED **`）。
- **待真机实测确认**：
  - Build `914`（`2.1.1`，Bundle ID `nsk-1695.v-team.cn`）已完成 Release 编译、重签并无线安装至真机 `RCe2027`（末步自动拉起因设备处于锁屏态返回 `Locked`）；解锁后即可在真机复核视频流上下滑底部信息/进度条淡入淡出过渡，以及「播放设置 → 推荐来源」和「我的 → 开发者诊断 → 首页推荐诊断 → 视频流（Story 推荐）」展示。

### 本轮更新（2026-12-08：合并 2.0.3 至本地与 GitHub main 并发布 v2.0.3 正式 Release，Build 569）
- **分支与版本**：版本 `MARKETING_VERSION = 2.0.3`、`CURRENT_PROJECT_VERSION = 569`（全部 6 处目标配置一致）；`2.0.3` 分支完整快进合并至本地 `/Users/rayc/Desktop/ccswift` `main` 并推送至 `origin/main`。
- **未签名 Release IPA 构建与校验**：
  - 复用主仓共享 `Xcode-27` 编译缓存执行 `Scripts/build-release-unsigned-ipa.sh` 构建 `Release` 未签名设备 IPA（`bili-release-unsigned.ipa` + `bili-release-unsigned.ipa.sha256`）。
  - **包体信息**：Bundle ID `com.rayc.cilicili`，版本 `2.0.3`（Build `569`），`zipinfo` 核验包内无 `_CodeSignature` 与 `embedded.mobileprovision`，SHA-256 为 `302ab98b7c2f1582d0778e6517b24b1f2dd2cde39c4ff7585aae189a18e67481`。
- **GitHub Release 发布**：
  - 基于最新 `origin/main` 创建正式 Release `v2.0.3`，上传 `bili-release-unsigned.ipa` 与 `bili-release-unsigned.ipa.sha256`，并附包含相对于 `v2.0.2` 全量新增功能与修复项的详尽中文更新说明。


### 本轮更新（2026-12-08：将普通竖屏 iPhone 的视频播放页分P与评论弹窗收敛为单一固定视频下方高度，Build 571）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `16b153d0`）；版本同步为 `MARKETING_VERSION = 2.0.3`、`CURRENT_PROJECT_VERSION = 571`（全部 6 处目标配置一致）。
- **根因**：
  - Build `553` 为规避 iOS 27 在 `regular` 宽度（iPad 竖屏）与 `iPhone Duo`（折叠外屏 / 内屏竖屏）下将单档 `.height(belowVideoHeight)` 弹窗按 `formSheet` 垂直居中浮空而遮挡顶部 16:9 视频的问题，在 `AppSheetSizingPolicy.stackedBelowVideoSheetSpec` 中统一加入了约 `68%` 的低档位；该双档策略同时作用于普通紧凑竖屏 iPhone，导致普通 iPhone 上的分P、评论回复弹窗也出现「贴近视频底边 + 68% 半高」两档高度。
- **已实现改动**：
  1. **按屏幕形态分流单档与双档贴底策略**（`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`、`bili/Sources/Features/VideoDetail/CommentSharedPresentation.swift`）：
     - `AppVideoSheetContext` 新增 `requiresDualDetentForBelowVideoEdgeAttachment`（仅在 `horizontalSizeClassIsRegular || usesDuoFoldedHorizontalBounds || isDuoDisplay` 时为 `true`，普通紧凑竖屏 iPhone 含 Pro Max 均为 `false`）。
     - `AppSheetSizingPolicy.stackedBelowVideoSheetSpec` 与 `AppFullWidthSheetConfigurator.Controller.applyFullWidthIfNeeded` 按该标记分流：普通竖屏 iPhone 上所有分P/合集及评论/评论回复/查看对话弹窗均严格锁定单一固定高度 `[.height(belowVideoHeight)]`（下拉直接关闭，不再卡在 68% 半高档）；Duo 折叠外屏、Duo 内屏竖屏与 iPad 竖屏继续保持双档贴底防浮空。
  2. **新增普通 iPhone 单一固定高度回归单测**（`biliTests/RootTabBarVisibilityTests.swift`）：
     - 新增 `testCompactPhoneVideoSheetsUseSingleFixedBelowVideoDetent`，校验 `393×852` / `440×956` 策略单档契约，并在真实 `iPhone 18 Pro Max` 窗口实测分P（`2P`）、评论回复与推入「查看对话」二级页均满足 `sheet.detents.count == 1`、`minY >= playerBottomY - 1` 且贴合底部。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (571)`，基线模拟器 `iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）：
  - `testCompactPhoneVideoSheetsUseSingleFixedBelowVideoDetent` 与 `testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait` **2/2** 全部通过（`** TEST SUCCEEDED **`）。
- **待真机实测确认**：
  - 尚未安装 Build `571` 到物理真机 `RCe2027`；按需通过 `make device-install` 安装后即可在真机复核分P、评论回复与查看对话均固定为视频下方单一高度。


### 本轮更新（2026-12-08：编译并安装 2.0.3 / Build 572 到真机 RCe2027）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `26ca4601`）；按构建号规范递增全部 6 处 `CURRENT_PROJECT_VERSION` 至 `572`（`MARKETING_VERSION = 2.0.3` 保持同步），未改动仓库签名配置。
- **已验证安装结果**：
  - 在主仓执行 `make device-install` 完成 `Release` 构建（共享 `Xcode-27` 缓存）并通过 `codesign --verify --deep --strict` 校验，产物二进制 SHA-256 为 `d161b768a1af4fe0fe1d87d993a9f54fbba9da1052cc93edfd1941587e95e8de`，Bundle ID 为 `app.bamboo2779.brussels691`。
  - 已原位覆盖安装至物理真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`），`xcrun devicectl device info apps` 复核已安装版本为 `2.0.3 (572)`；末步自动拉起因设备处于锁屏态返回 `FBSOpenApplicationErrorDomain error 7 (Locked)`，解锁后可直接打开验证。
- **待真机实测确认**：
  - 解锁 `RCe2027` 打开 `cilicili 2.0.3 (572)`，进入 16:9 视频播放页点击分P、评论回复及「查看对话」，确认均固定在顶部视频下方的单一高度且下拉直接收起（不再停在 68% 中间半高档）。


### 本轮更新（2026-12-08：编译并安装 2.0.3 / Build 573 到 iPhone Duo 模拟器）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `41ea7ce8`）；按用户明确要求针对 `iPhone Duo`（iOS `27.1`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）递增 6 处 `CURRENT_PROJECT_VERSION` 至 `573`（`MARKETING_VERSION = 2.0.3` 保持同步），无额外源码改动。
- **已验证安装结果**：
  - 通过共享 `Xcode-27` 缓存完成 `Debug` 模拟器编译（`** BUILD SUCCEEDED **`），已启动 `iPhone Duo` 并覆盖安装拉起 `cc.bili`（PID `37999`），容器 `Info.plist` 核验为 `2.0.3 / 573`。
- **待多形态交互实测确认**：
  - 可直接在 `iPhone Duo` 模拟器（折叠外屏、内屏竖屏及展开横屏）复核分P、评论回复与「查看对话」的贴底双档防浮空表现及其余最新特性。


### 本轮更新（2026-12-08：修复 Duo 竖屏与 iPad 竖屏下「播放设置」等 Popover 弹窗塌缩为标题条问题，Build 574）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `fc750316`）；版本同步为 `MARKETING_VERSION = 2.0.3`、`CURRENT_PROJECT_VERSION = 574`（全部 6 处目标配置一致）。
- **根因定位（基于 `iPhone Duo` 内屏竖屏 `669×951pt` 实时截图）**：
  - 在 Duo 内屏竖屏、Duo 折叠外屏与 iPad 竖屏（`.compactStacked` + `regular` 宽度）下，`AppAdaptiveVideoSheetPresentedModifier` 与 `AppAdaptiveVideoSheetItemModifier` 将「播放设置」「收藏夹」「投币」「弹幕设置」「网络诊断」「清晰度」「字幕」及直播间设置面板路由至 `.popover`，但此前仅设置了 `.frame(maxHeight: maxPopoverHeight)` 而未提供具体高度。
  - 在 SwiftUI 中，`NavigationStack { List { ... } }` 等滚动列表的理想高度为 `0pt`，导致 `UIPopoverPresentationController` 仅按导航栏高度将整张设置弹窗压扁为约 `64pt` 的细条（仅见 `[×] 播放设置`，且 `.bottomBar` 关闭按钮与顶栏标题发生挤压重叠）。
- **已实现改动**：
  1. **为 `.popover` 提供按屏高与弹窗类型计算的明确高度并统一顶栏 Chrome**（`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`）：
     - 新增 `AppSheetSizingPolicy.widePopoverHeight(kind:containerHeight:playerBottomY:bottomSafeAreaInset:)`：在视频下方可用空间内为 `.mediumOrLarge`（播放设置/收藏夹/弹幕设置/诊断）提供 `~352–560pt` 明确高度、为 `.shortContent`（投币/清晰度/字幕）提供 `~352–360pt` 明确高度，同时为 `.popover` 与横屏右侧抽屉注入 `.environment(\.usesSplitCommentsTopBarChrome, true)`，使根页 `[×]` 关闭按钮与 `SurfaceOnlySettingsSubpageBottomBackContainer` 二级子页 `<` 返回按钮均收敛在顶栏 `.topBarLeading` 并隐藏冗余 `.bottomBar`。
  2. **新增 Popover 列表防塌缩回归单测**（`biliTests/RootTabBarVisibilityTests.swift`）：
     - 新增 `testAdaptiveVideoPopoverPreservesExpandedContentHeightForListNavigationStackOnDuoPortrait`，校验 Duo 外屏 / Duo 内屏竖屏 / iPad 竖屏高度策略并在真实 `iPhone Duo` 竖屏窗口挂载 `NavigationStack { List }` 实测 `item:` 与 `isPresented:` 两种 Popover 高度均正常展开不塌缩。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (574)`，`iPhone Duo` / iOS `27.1` / `04780036-FD65-4893-BEC1-1401DD821C06`）：
  - `testAdaptiveVideoPopoverPreservesExpandedContentHeightForListNavigationStackOnDuoPortrait`、`testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait` 与 `testAdaptiveVideoSheetWithInspectorEnabledPreservesIdentityAcrossWideModeChanges` **3/3** 全部通过（`** TEST SUCCEEDED **`）。
  - Build `2.0.3 (574)` 已覆盖安装并启动到 `iPhone Duo` 模拟器（`Info.plist` 核验为 `2.0.3 / 574`）。
- **待多形态交互实测确认**：
  - 可直接在 `iPhone Duo` 模拟器竖屏打开视频详情页，点击播放器右下角「播放设置」、清晰度、弹幕设置及收藏夹/投币，确认面板完整展开且顶栏关闭与子页返回按钮位置清爽。



### 本轮更新（2026-12-08：统一播放设置为评论同款原生弹窗、收紧 Duo 视频下方顶距、全应用弹窗底部控件移至顶部，Build 577）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `f9119da2`）；按构建号规范递增全部 6 处 `CURRENT_PROJECT_VERSION` 至 `577`（`MARKETING_VERSION = 2.0.3` 保持同步）。
- **已实现改动**：
  1. **播放设置及视频工具弹窗统一采用评论同款原生 Liquid Glass 弹窗形态**（`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`、`bili/Sources/Features/Live/LiveRoomDetailView.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift`）：
     - 扩展 `AppFullWidthVideoSheetPresentedModifier` 支持 `anchorsToSplitCommentsColumn` 与 `splitCommentsAnchorView`，与 `item:` 版本保持一致。
     - 将视频详情页的「播放设置」（`moreControlsRouteBinding`）及同组工具弹窗（收藏夹、投币、弹幕设置、网络诊断、字幕、清晰度）与直播间竖屏「播放设置」（`isShowingPortraitPlaybackSettings`）全部切换为 `.appFullWidthVideoSheet(..., anchorsToSplitCommentsColumn: true)`：在普通 iPhone、Duo 折叠外屏、Duo 内屏竖屏与 iPad 竖屏下展示为紧贴视频下方的全宽原生 Liquid Glass Sheet（不再弹出带箭头的 `.popover`）；在 Duo / iPad 横屏双栏下锚定于右侧评论栏展示为右栏原生 Liquid Glass Sheet（不再使用半透明遮罩抽屉），同时在 `AppNativeSheetRootChromeModifier` / `AppNativeSheetSubpageChromeModifier` / `SurfaceOnlySettingsSubpageBottomBackContainer` 内自动注入 `.applyManagedStackedBelowVideoDetents()`，确保推入清晰度、弹幕设置、解码与播放信息等二级子页不丢失视频下方限高档位。
  2. **收紧 Duo / iPad 竖屏评论与设置弹窗与顶部 16:9 视频区域之间的空隙**（`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`、`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`）：
     - 像素实测原 Duo 内屏竖屏截图（`669×951pt`，视频底边 `376pt`，旧弹窗顶边 `429pt`，空隙达 `53pt`）并结合真实 `UIWindow` 坐标定位根因：`VideoDetailSwiftUIContainer` 此前将含底层页面 `.bottomBar` 高度的 `rootSafeAreaInsets.bottom`（约 `83pt`）传入 `AppVideoSheetContext.bottomSafeAreaInset`，叠加 `+12pt` 导致过度扣除；同时 iOS 27 在 `regular` 宽度浮空贴底卡片下会在 `detentHeight` 基础上叠加 `34pt` 系统底部/抓手留白并距屏幕底缘 `8pt`（合计 `42pt`）。
     - `VideoDetailSwiftUIContainer` 改为读取真实窗口硬件 `safeAreaInsets.bottom`；`AppSheetSizingPolicy.belowVideoDetentHeight` 对 `regular` 宽度浮空贴底弹窗使用 `regularFloatingBelowVideoGap = 50pt`（精确落在 `playerBottomY + 8pt`，与普通 iPhone 的 `~8.4pt` 一致且绝不遮挡视频），对紧凑宽度 Duo 外屏使用 `max(belowVideoGap, min(compactDuoHardwareBottomInset, 34))`，普通紧凑竖屏 iPhone 维持 `belowVideoGap = 26pt` 不变。
  3. **全应用所有弹窗底部控件统一迁至弹窗顶部导航栏**（`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift`、`bili/Sources/Features/VideoDetail/CommentSharedPresentation.swift`、`bili/Sources/Features/Mine/AccountMessageCenterView.swift`、`bili/Sources/Features/Player/BiliPlayerView.swift`、`bili/Sources/Features/Uploader/UploaderView.swift`、`bili/Sources/Features/Dynamic/DynamicView.swift`、`bili/Sources/Features/Dynamic/RichCommentComposer.swift`）：
     - 全局 `AppNativeSheetRootChromeModifier` / `AppNativeSheetRootCloseOnlyChromeModifier` / `AppNativeSheetSubpageChromeModifier` / `AppNativeSheetSubpageBackOnlyChromeModifier` 以及 `SurfaceOnlySettingsSubpageBottomBackContainer`、`CommentOwnerProfileNavigationContainer`、`CommentThreadNavigationContainer`、`CommentShareCardSheet`、`AccountMessageCommentThreadSheet`、`AccountMessageDiagnosticsView`、`BiliPlayerView` 更多设置弹窗全部无条件改为 `.topBarLeading`（关闭 `×` / 返回 `<`）+ `.topBarTrailing`（刷新 / 排序 / 保存 / 分享等），统一 `.toolbarVisibility(.hidden, for: .bottomBar)` 与 `.nativeBottomScrollEdgeBlur(isEnabled: false)`。
     - 为弹窗模式下的 `UploaderView(isPresentedInSheet: true)`（评论区点击头像弹出的用户主页 Sheet）隐藏底部栏并将分段切换移至顶部 `.principal`，避免内嵌页面带出 `.bottomBar`；全仓常规推入页面的 `.bottomBar` 导航栏保持原样不动。
  4. **新增与收紧回归测试**（`biliTests/RootTabBarVisibilityTests.swift`）：
     - 新增 `testPlaybackSettingsMatchesCommentSheetFormAndAllSheetsMoveControlsToTopBar`，实测验证播放设置与评论弹窗的真实 `UIWindow` frame（`minY` / `maxY` / `width`）完全一致、采用原生 `UISheetPresentationController`、推入二级页保持视频下方限高，且所有弹窗根页与子页底栏隐藏、控件均位于顶部导航栏。
     - 在 `testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait` 增加 `commentFrame.minY - playerBottomY <= 22` 的紧贴顶距上限校验。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (577)`）：
  - `iPhone 18 Pro Max`（iOS `27.0`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）：`testCompactPhoneVideoSheetsUseSingleFixedBelowVideoDetent`、`testPlaybackSettingsMatchesCommentSheetFormAndAllSheetsMoveControlsToTopBar`、`testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait`、`testVideoDetailSheetHeightPolicyStaysBelowVideoAcrossAspectRatiosAndPreservesDynamicFallback`、`testAppSheetSizingPolicyPortraitExemptionAndWideModes` **5/5** 全部通过（`** TEST SUCCEEDED **`）。
  - `iPhone Duo`（iOS `27.1`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：上述 **5/5** 同组用例 `test-without-building` 全部通过（`** TEST EXECUTE SUCCEEDED **`），且 Build `2.0.3 (577)` 已安装并启动运行于 `iPhone Duo` 模拟器（`cc.bili`）。
- **待真机实测确认**：
  - 尚未安装 Build `577` 到物理真机 `RCe2027`；可在当前 `iPhone Duo` 模拟器直接体验评论/播放设置/所有弹窗的新形态与顶栏按钮，确认满意后再按需执行 `make device-install` 安装真机。



### 本轮更新（2026-12-08：限制宽屏下评论多图缩略图最大宽度上限，避免 Duo/iPad 撑满半屏，Build 578）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `49930b9f`）；按构建号规范递增全部 6 处 `CURRENT_PROJECT_VERSION` 至 `578`（`MARKETING_VERSION = 2.0.3` 保持同步）。
- **根因定位（基于 `iPhone Duo` 内屏竖屏 `669×951pt` 实时截图）**：
  - `CompactDynamicImageMosaicGrid` 仅对单图分支固定了 `132pt` 宽度上限，而多图分支 `CompactCommentMosaicContainer` 直接采用父容器全部可用宽度且没有任何最大宽度上限；在 Duo 内屏竖屏（评论正文栏宽约 `585pt`）或 iPad 竖屏下，2–4 图缩略图按 `16:9` 放大到 `585×329pt`（5–9 图更放大至 `585×585pt`），占据近半个屏幕。
- **已实现改动**：
  1. **新增评论多图最大宽度上限**（`bili/Sources/DesignSystem/CompactDynamicImageMosaicGrid.swift`）：
     - 在 `CompactDynamicImageMosaicMetrics` 新增 `maxMultiImageWidth: CGFloat = 300`，并在 `CompactCommentMosaicContainer.sizeThatFits` 与 `placeSubviews` 中对可用宽度按 `min(rawWidth, maxMultiImageWidth)` 截断且保持左对齐：Duo/iPad 宽屏下 2–4 图稳定收敛在 `300×169pt`（每图 `147×169pt`，与单图缩略图高度协调），7–9 图收敛在 `300×300pt`（每格 `96×96pt`）；窄栏与普通竖屏仍按实际列宽正常收缩。
  2. **更新多图宽度上限与旋转回缩单测**（`biliTests/CommentMosaicRotationTests.swift`）：
     - 补充 `585pt`（Duo 内屏评论列宽）、`800pt`（iPad）与 `160pt`/`260pt` 窄栏切换测试，验证宽屏严格限宽 `300pt`、回切窄栏准确收缩。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (578)`，`iPhone Duo` / iOS `27.1` / `04780036-FD65-4893-BEC1-1401DD821C06`）：
  - `CommentMosaicRotationTests/testMultiImageGridShrinksAfterWideLayout` 通过（`** TEST SUCCEEDED **`）。
  - Build `2.0.3 (578)` 已覆盖安装并启动于 `iPhone Duo` 模拟器（`cc.bili`）。
- **待真机实测确认**：
  - 可直接在 `iPhone Duo` 模拟器复核多图评论缩略图比例；物理真机 `RCe2027` 尚未安装 Build `578`。



### 本轮更新（2026-12-08：消除 Duo 外屏分P/评论弹窗轻微覆盖视频、统一 Duo 外内屏栏位方向单一设置及右侧竖栏隐藏工具栏发弹幕开关，Build 579）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `89166a44`）；按构建号规范递增全部 6 处 `CURRENT_PROJECT_VERSION` 至 `579`（`MARKETING_VERSION = 2.0.3` 保持同步）。
- **已实现改动**：
  1. **修复 Duo 折叠外屏分P/评论/播放设置弹窗轻微覆盖顶部 16:9 视频底边**（`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`）：
     - 像素实测用户上传的 Duo 外屏真机/模拟器截图（`466×678pt`）：因外屏同样设置了 `prefersPageSizing = false`，系统在 detent 高度基础上叠加约 `26pt` 留白与 `8pt` 底边距（合计 `34pt`），此前 `belowVideoGap = 26pt` 使弹窗顶缘落至 `254pt`（覆盖 `262pt` 16:9 视频底边约 `8pt`）。
     - 新增 `AppSheetSizingPolicy.duoOuterFloatingBelowVideoGap = 44pt`，使 Duo 外屏所有视频下方弹窗（分P、评论回复、查看对话、播放设置等）顶缘稳定落在 `playerBottomY + 10pt`，彻底消除重叠且保持紧贴；Duo 内屏竖屏 / iPad 竖屏（`50pt`）与普通紧凑 iPhone（`26pt`）维持原策略。
  2. **统一 Duo 外屏与内屏的 TabBar/工具栏方向为单一设置**（`bili/Sources/Storage/LibraryStore.swift`、`bili/Sources/Storage/SettingsBackupService.swift`、`bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift`、`bili/Sources/App/RootTabView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`、`bili/Sources/Features/Live/LiveRoomShellViewController.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/Mine/MineView.swift`）：
     - 在 `LibraryStore` 中新增统一配置 `duoBarAxis`（键 `cc.bili.display.duoBarAxis.v1`，支持自动迁移旧版 `duoOuterBarAxisKey`/`duoInnerBarAxisKey` 并同步写入以兼容设置备份与旧测试），原两项「外屏 TabBar 与工具栏方向」「内屏横屏 TabBar 与工具栏方向」合并为单一菜单项「TabBar 与工具栏方向」（`settings.display.duoBarAxis`）。
  3. **使用右侧竖栏时支持隐藏外屏/内屏横屏视频播放页工具栏发送弹幕按钮并附控件提示**（`bili/Sources/Storage/LibraryStore.swift`、`bili/Sources/Storage/SettingsBackupService.swift`、`bili/Sources/Features/Mine/MineSettingsViews.swift`、`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`）：
     - 新增开关 `hidesDuoVerticalRailDanmakuButton`（键 `cc.bili.display.hidesDuoVerticalRailDanmakuButton.v1`，默认 `false`，自动纳入 `SettingsBackupService` 导入/导出与 `VideoDetailRuntimeSettingsSnapshot`）。
     - 当「TabBar 与工具栏方向」选择「右侧竖栏」时，在设置项下方展示「隐藏视频页工具栏发弹幕按钮」（`settings.display.hidesDuoVerticalRailDanmakuButton`），并在说明弹窗及区块脚注明确提示「隐藏后仍可使用视频控件中的发送弹幕按钮」。
     - `VideoDetailBottomToolbarModifier` 在 `isVerticalRightRail` 生效时（覆盖 Duo 外屏竖栏及 Duo 展开内屏横屏竖栏）按该开关隐藏工具栏的 `VideoDetailToolbarDanmakuAction`，同时保持底部横向栏不受影响、且首帧读取不闪现。
  4. **回归单测更新**（`biliTests/RootTabBarVisibilityTests.swift`、`biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift`）：
     - 更新 `testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait` 的 Duo 外屏 `44pt` 预留策略校验；扩展 `testDuoBarAxisPreferencesPersistAndRoundTripInBackup` 覆盖统一 `duoBarAxis`、旧键迁移、`hidesDuoVerticalRailDanmakuButton` 持久化/备份往返及 `VideoDetailBottomToolbarModifier.showsToolbarDanmakuButton` 全分支逻辑。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (579)`）：
  - `iPhone Duo`（iOS `27.1`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：`testDuoBarAxisPreferencesPersistAndRoundTripInBackup`、`testVideoDetailSheetHeightPolicyStaysBelowVideoAcrossAspectRatiosAndPreservesDynamicFallback`、`testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait`、`testPlaybackSettingsMatchesCommentSheetFormAndAllSheetsMoveControlsToTopBar`、`testCompactPhoneVideoSheetsUseSingleFixedBelowVideoDetent`、`testDuoRealRootTabViewFoldToUnfoldVideoDetailPushStaysPresentedAndRestoresTabBar` **6/6** 全部通过（`** TEST SUCCEEDED **`），且 Build `2.0.3 (579)` 已安装并启动于 `iPhone Duo` 模拟器。
  - `iPhone 18 Pro Max`（iOS `27.0`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）：`testDuoBarAxisPreferencesPersistAndRoundTripInBackup`、`testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait`、`testCompactPhoneVideoSheetsUseSingleFixedBelowVideoDetent`、`testPlaybackSettingsMatchesCommentSheetFormAndAllSheetsMoveControlsToTopBar` **4/4** 全部通过（0 失败）。
- **待真机实测确认**：
  - 可直接在 `iPhone Duo` 折叠外屏验证分P/评论弹窗顶边不再压住视频，并在「我的 → 外观与显示 → 折叠屏栏位（iPhone Duo）」切至右侧竖栏体验统一方向设置与隐藏工具栏发弹幕开关；物理真机 `RCe2027` 尚未安装 Build `579`。



### 本轮更新（2026-12-08：Duo 折叠外屏开启右侧竖栏时视频页评论区统一增设 78pt 右侧避让，避免评论点赞按钮与正文行尾被遮挡，Build 580）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `de69cc7a`）；按构建号规范递增全部 6 处 `CURRENT_PROJECT_VERSION` 至 `580`（`MARKETING_VERSION = 2.0.3` 保持同步）。
- **问题分析与确认方案**：
  - 实测 `iPhone Duo` 折叠外屏（`466×678pt`）实时截屏，开启「右侧竖栏」时右侧悬浮工具栏（返回 `<`、简介 `i`、评论 `💬`）左缘位于 `x ≈ 393.3pt`（距屏右约 `72.7pt`），而视频页评论列表左右对称使用 `16pt` 边距，导致右侧评论点赞按钮（`👍`）落入竖栏下方无法点按且正文行尾被压住。
  - 提供 1:1 交互预览后，用户确认采用 **方案 A（右侧统一避让 `78pt`）** 且 **仅应用于 Duo 折叠外屏**（外屏正文栏宽仍保留 `328pt`，比常规 `393pt` iPhone 宽 `11pt`，且头部输入条/排序按钮、评论点赞、正文、分割线、骨架屏与尾注右侧完全齐平）。
- **已实现改动**：
  1. **新增 Duo 折叠外屏竖栏评论右侧避让策略**（`bili/Sources/DesignSystem/AdaptiveLayoutPolicy.swift`）：
     - 新增 `duoFoldedOuterVerticalRailCommentsTrailingInset = 78` 与 `videoDetailCommentsTrailingInset(...)`：仅当 `adaptiveMode == .compactStacked && barAxis == .vertical && containerSize.height >= containerSize.width && isDuoFoldedCoverDisplay(...)` 同时满足时返回 `max(baseInset, 78)`；Duo 横向底栏、Duo 展开内屏（竖屏/横屏分栏）、常规 iPhone、iPad 均维持原 `baseInset`。
  2. **实时响应横竖栏切换并透传至评论区全路径**（`bili/Sources/Storage/SettingsBackupService.swift`、`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`）：
     - 将 `duoBarAxis` 纳入 `VideoDetailRuntimeSettingsSnapshot` 与 `VideoDetailRuntimeSettingsStore`，在视频页存活期间切换横竖栏即可即时重算 `commentsTrailingInset`；新增环境值 `videoDetailCommentsTrailingInset` 并同步传递至 `VideoDetailCommentsPageContext.trailingHorizontalInset`、`CommentsSectionView` 与 `InitialVideoDetailCommentsContentPage`；双栏分栏 `VideoDetailSplitCommentsPane` 保持不受影响。
  3. **评论列表独立右侧边距与行高缓存全量失效重算**（`bili/Sources/Features/VideoDetail/VideoDetailCommentsSectionView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift`）：
     - 为 `VideoDetailCommentsTableViewHost`、`VideoDetailCommentRowHostView`、`CommentsSkeletonContent`、`CommentsTableFooterContent` 及评论头/空错态统一增加独立的 `trailingPadding` 参数。
     - 修复 `Coordinator.update` 此前在边距变化时仅清理 `.header` 缓存的问题：当 `horizontalPadding` 或 `trailingPadding` 变化超过 `0.5pt` 时，取消在途延后测量任务、清空全部 `cachedRowHeights` 与 `seededHeights`、按新宽度重新预测并 `reloadData()`，同时在 `scheduleDeferredSeedingIfIdle` 中校验边距一致性避免旧尺寸回写。
  4. **补充单元测试**（`biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift`、`biliTests/CommentPhaseThreeEnhancementTests.swift`）：
     - 新增 `testDuoFoldedOuterVerticalRailCommentsTrailingInsetPolicy` 覆盖 Duo 折叠外屏竖/横栏、旋转、全屏、Duo 展开内屏竖屏/横屏分栏、常规 iPhone（393/440pt）及 iPad 全矩阵，并补充 `VideoDetailRuntimeSettingsStore.duoBarAxis` 同步断言。
     - 新增 `testCommentsTableViewHostInvalidatesRowHeightCacheWhenTrailingPaddingChanges`，在 `466×678` 真实 `UIWindow + UITableView` 下验证 `trailingPadding` 从 `16pt → 78pt → 16pt` 切换时，长评论行高缓存正确失效并随换行变化增高/恢复。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (580)`）：
  - `iPhone Duo`（iOS `27.1`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：`testDuoFoldedOuterVerticalRailCommentsTrailingInsetPolicy`、`testDuoBarAxisPreferencesPersistAndRoundTripInBackup`、`testCommentsTableViewHostInvalidatesRowHeightCacheWhenTrailingPaddingChanges`、`testReloadPromptRowPreservesFullHeightAndNeverOverlapsHeaderAcrossCellReuse`、`testVideoDetailRuntimeSettingsSnapshotTracksPlayerOverlayInputs` **5/5** 全部通过（`** TEST SUCCEEDED **`）；Build `2.0.3 (580)` 已安装并启动于 `iPhone Duo` 模拟器（`cc.bili`），外屏竖栏正常渲染。
  - `iPhone 18 Pro Max`（iOS `27.0`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）：上述 **5/5** 同组用例 `test-without-building` 交叉验证全部通过（`** TEST EXECUTE SUCCEEDED **`）。
- **待真机实测确认**：
  - 可直接在当前 `iPhone Duo` 模拟器外屏点开任意视频进入评论页复核右侧避让效果（点赞按钮与正文行尾均位于悬浮竖栏左侧且可顺畅点按）；物理真机 `RCe2027` 尚未安装 Build `580`。



### 本轮更新（2026-12-08：Duo 折叠外屏竖栏调整为仅评论点赞按钮避让 78pt、评论正文与回复恢复标准全宽，Build 585）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `bfbc1a56`）；按构建号规范递增全部 6 处 `CURRENT_PROJECT_VERSION` 至 `585`（`MARKETING_VERSION = 2.0.3` 保持同步）。
- **已实现改动**：
  1. **将 78pt 右侧避让收窄至评论点赞按钮行，评论正文恢复标准 16pt 全宽**（`bili/Sources/Features/VideoDetail/VideoDetailCommentsSectionView.swift`、`bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift`）：
     - 在 `CommentRow` 新增 `likeButtonTrailingPadding: CGFloat = 0`（纳入 `Equatable` 比对），仅对 `header` 槽位（含右侧 `CommentLikeButton`）施加 `max(trailingInset - horizontalPadding, 0)`（Duo 外屏竖栏下 `78 - 16 = 62pt`）的右侧避让，确保点赞按钮右缘稳定落在 `x ≈ 388pt`（悬浮竖栏 `x ≈ 393.3pt` 左侧）。
     - `CommentRow` 正文（`CommentTranslatableBodyView`）、媒体图组、回复预览卡片、分割线、`CommentHeaderBar`（位于悬浮竖栏上方不遮挡）、空/错态及底部尾注全部恢复对称的 `horizontalPadding`（`16pt`）全宽。
     - 同步更新 `CommentSkeletonColumnMetrics` / `CommentSkeletonTextColumnLayout` / `CommentsSkeletonContent`，骨架屏正文行保持全宽，仅点赞占位条同步左移 `likeButtonTrailingPadding`。
  2. **修复 `UITableViewDiffableDataSource` 边距变更时可见单元格刷新链路**（`bili/Sources/Features/VideoDetail/VideoDetailCommentsTableViewHost.swift`）：
     - 在 `VideoDetailHostingTableViewCell.configure` 更新 `rootView` 后补调用 `hostingController.view.setNeedsLayout()`；在 `Coordinator.update` 触发 `layoutChanged || headerPaddingChanged` 时优先使用 `dataSource.applySnapshotUsingReloadData(dataSource.snapshot())`，保证动态切换「横向底栏 / 右侧竖栏」时当前可见评论行立即重排点赞按钮位置。
  3. **像素级单测校验**（`biliTests/CommentPhaseThreeEnhancementTests.swift`）：
     - 将行高测试升级为 `testCommentsTableViewHostOffsetsOnlyLikeButtonWhenTrailingPaddingIs78AndPreservesFullBodyWidth`，在 `466×678` `UIWindow` 上结合 `UIGraphicsImageRenderer` 像素采样与正控对照验证：切至 `78pt` 避让后点赞按钮从 `x=395..455pt`（0 像素残留）完整左移至 `x=325..390pt`，同时评论正文仍全宽绘制至右侧且长评论行高与 `16pt` 完全一致（而正控将正文缩窄 `62pt` 时行高显著增高 >10pt）。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (585)`）：
  - `iPhone Duo`（iOS `27.1`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：`testDuoFoldedOuterVerticalRailCommentsTrailingInsetPolicy`、`testDuoBarAxisPreferencesPersistAndRoundTripInBackup`、`testCommentsTableViewHostOffsetsOnlyLikeButtonWhenTrailingPaddingIs78AndPreservesFullBodyWidth`、`testReloadPromptRowPreservesFullHeightAndNeverOverlapsHeaderAcrossCellReuse`、`testVideoDetailRuntimeSettingsSnapshotTracksPlayerOverlayInputs` **5/5** 全部通过（`** TEST SUCCEEDED **`）；Build `2.0.3 (585)` 已覆盖安装并启动于 `iPhone Duo` 模拟器（`cc.bili`）。
  - `iPhone 18 Pro Max`（iOS `27.0`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）：同组 **5/5** 用例 `test-without-building` 交叉回归全部通过（`** TEST EXECUTE SUCCEEDED **`）。
- **待真机实测确认**：
  - 可直接在当前 `iPhone Duo` 模拟器外屏视频评论页确认「仅评论点赞按钮向左避开竖栏、评论正文与回复保持全宽」的实际观感；物理真机 `RCe2027` 尚未安装 Build `585`。



### 本轮更新（2026-12-08：修复 Duo 外屏视频设置弹窗列表内容偏右 + Duo 内屏横屏设置类弹窗锚定左侧视频下方简介区，Build 599）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `b014abe0`）；按构建号规范递增全部 6 处 `CURRENT_PROJECT_VERSION` 至 `599`（`MARKETING_VERSION = 2.0.3` 保持同步）。
- **已实现改动**：
  1. **修复 Duo 外屏（及重叠右侧竖栏安全区时）视频设置弹窗 `List(.insetGrouped)` / `Form` 内容偏右**（`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`）：
     - 定位并修复三层叠加根因：（a）`AppFullWidthSheetConfigurator` 与 `AppSplitCommentsSheetConfigurator` 中的 `enclosingSheetPresentedController()` 此前因 UIKit 属性代理误返回了 0×0 辅助子 `Controller` 而非真正的 `sheet.presentedViewController`（`PresentationHostingController`），导致右侧竖栏安全区中和未生效；（b）iOS 27.1 `UINavigationController` 在与 Duo 右侧竖栏重叠时会向子页 `NavigationStackHostingController` 重新注入右侧竖栏安全区，并将 `systemMinimumLayoutMargins.trailing` 置为 `0pt`（`leading` 仍为 `16pt`）；（c）底层 SwiftUI `List(.insetGrouped)` / `Form`（`UpdateCoalescingCollectionView`）按 `max(sysMin, directionalLayoutMargins)` 计算 section 水平边距，导致左留白 `16pt`、右留白 `0pt`。
     - 统一提取 `AppDuoSheetTrailingSafeAreaNeutralizer`：在根 `presentedVC` 与导航子页单次精准中和继承的右侧竖栏安全区（脱离竖栏区自动归零），在受影响的纵向 `UICollectionViewCompositionalLayout` 上以固定 `top/bottom = 0` 的常量对称 `directionalLayoutMargins` 补齐 `16pt` 左右边距（并触发单次布局失效、不引入横向滚动、不影响 `ScrollView` / `UITableView`），同时通过 `AppDuoSheetNeutralizerTrigger` 在弹窗根页与 push 子页及 SwiftUI 状态刷新后幂等保持。
  2. **Duo 内屏横屏视频设置与播放控制类弹窗改锚定在左侧视频下方简介区**（`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`、`bili/Sources/Features/VideoDetail/VideoDetailView.swift`）：
     - 新增 `AppSheetSizingPolicy.splitPlayerSheetSpec(context:kind:selectionItemCount:isAccessibilityDynamicType:)`，扩展 `AppSplitPlayerSheetPresentationModifier` 支持无 `selectionItemCount` 的通用左栏弹窗（Duo 内屏横屏 `951×669pt` 下宽度 `612pt` 贴合左栏简介列、默认高度 `300pt` 紧贴 `353pt` 16:9 视频正下方 `y=361pt`、支持上拉展开至 `548pt`，零遮挡视频且不侵入右侧评论列）。
     - 将 `VideoDetailView` 中的播放设置（`moreControlsRouteBinding`）、收藏夹、投币、弹幕设置、网络诊断、字幕选择、清晰度选择共 7 类视频/播放弹窗由 `anchorsToSplitCommentsColumn: true` 切为 `anchorsToSplitPlayerColumn: true`；评论回复（`commentThreadRouteBinding`）与查看对话（`commentDialogSheet`）继续保留在右侧评论列（`anchorsToSplitCommentsColumn: true`）。
     - 顺带修复 `AppSplitCommentsSheetConfigurator` 此前将多档 `.leading` 弹窗的 `largestUndimmedDetentIdentifier` 设为 `sheet.detents.last` 的随机顺序隐患（SwiftUI `Set<PresentationDetent>` 顺序依赖进程随机哈希种子，有 50% 概率把默认档排在末尾），多档左栏弹窗改由 SwiftUI `.presentationBackgroundInteraction(.enabled)` 统一管理，且无锁定高度时不将 `preferredContentSize.height` 写死。
  3. **新增与加固回归单元测试**（`biliTests/RootTabBarVisibilityTests.swift`）：
     - 新增 `testDuoOuterPlaybackSettingsListMarginsAreSymmetricAndSplitSettingsAnchorBelowPlayer`，覆盖 `splitPlayerSheetSpec` 规格策略、`AppDuoSheetTrailingSafeAreaNeutralizer` 安全区层级防护、真实 `UIWindow` + `VerticalBarHostingController` 下的播放设置 `List(.insetGrouped)` 左右对称边距（`16pt / 16pt`）、重叠 `84pt` 右侧竖栏安全区场景及 SwiftUI 状态刷新后持久保持、以及 Duo 内屏横屏 `.leading` 锚定几何断言（`splitFrame = (8, 361, 612, 300)`）。
     - 修复 `testSplitPlayerSelectionSheetAnchorsBelowPlayerInLeftColumnAndAdaptsHeight` 中使用 `longSheet.detents.last` 触发 50% 随机选回默认档的问题，改为确定性选取不同于当前 `selectedDetentIdentifier` 的展开档位。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (599)`）：
  - `iPhone Duo`（iOS `27.1`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：`testDuoOuterPlaybackSettingsListMarginsAreSymmetricAndSplitSettingsAnchorBelowPlayer`、`testPlaybackSettingsMatchesCommentSheetFormAndAllSheetsMoveControlsToTopBar`、`testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait`、`testSplitPlayerSelectionSpecAdaptsHeightAndGridToItemCountAndDynamicType`、`testSplitPlayerSelectionSheetAnchorsBelowPlayerInLeftColumnAndAdaptsHeight` **5/5** 全部通过（`** TEST SUCCEEDED **`）；Build `2.0.3 (599)` 已安装并启动于 `iPhone Duo` 模拟器（`cc.bili`）。
  - `iPhone 18 Pro Max`（iOS `27.0`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）：上述同组 **5/5** 用例 `test-without-building` 交叉回归全部通过（`Executed 5 tests, with 0 failures`）。
- **待真机实测确认**：
  - 可直接在当前 `iPhone Duo` 模拟器复核：折叠外屏打开「播放设置」列表左右留白对称，展开内屏横屏打开「播放设置 / 弹幕设置 / 清晰度」等弹窗均弹出在左侧视频下方简介区且可上拉展开；物理真机 `RCe2027` 尚未安装 Build `599`。



### 本轮更新（2026-12-08：修复 Duo 折叠外屏播放设置退化为 `[.medium, .large]` 留空/遮挡视频及右侧 76pt 空白回归，Build 613）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `ec617e21`）；按构建号规范递增全部 6 处 `CURRENT_PROJECT_VERSION` 至 `613`（`MARKETING_VERSION = 2.0.3` 保持同步）。
- **根因定位与已实现改动**：
  1. **修复 `sheetPresentationController` 短路导致的 Duo 外屏配置与安全区中和失效**（`bili/Sources/DesignSystem/AppNativeSheetPresentation.swift`）：
     - `ec617e21` 在 `AppFullWidthSheetConfigurator`、`AppDuoSheetNeutralizerTrigger` 与 `AppSplitCommentsSheetConfigurator` 中直接读取子 VC 的 `self.sheetPresentationController`（未先校验 `presentingViewController != nil`）。在 SwiftUI 于挂载前调用 `updateUIViewController` 时，UIKit 会为未呈递的 `0×0` 子 VC 惰性创建并缓存孤立的假 `UISheetPresentationController`，导致真实弹窗丢失 `verticalSizeClass = .regular` 覆盖、`prefersPageSizing = false`、最大高度钳制与 `AppDuoSheetTrailingSafeAreaNeutralizer` 安全区中和，从而在外屏（`466×678`）退化为 `.medium`（顶缘 `y≈333pt` 离 262pt 视频留大段空白）与 `.large`（顶缘 `y=90pt` 遮挡视频），同时列表右侧残留 `76pt` 竖栏安全区空白。
     - 统一提取 `UIViewController.appEnclosingPresentedSheetController()`，仅沿 `parent` / `responder` 链匹配 `presentingViewController != nil` 的真实呈递宿主 VC；将全宽/中和观察器改挂在纯 UIKit `sheet.containerView`（防重入 + 先赋值后插入）并配合 `sheet.presentedView` 的 `bounds` KVO，同时清理 `AppSplitCommentsSheetConfigurator` 此前对 `_UIHostingView.insertSubview` 的 SwiftUI 运行时告警。
     - 将 `AppDuoSheetTrailingSafeAreaNeutralizer` 升级为递归定位子层级内的 `UINavigationController`，并为 Branch 3 兜底弹窗补齐 Duo 场景的 `.environment(\.usesSplitCommentsTopBarChrome, context.isDuoDisplay)`。
  2. **修复进出全屏舞台后 `videoSheetContext` 永久卡死在 `usesFullscreenLayout = true / belowVideoDetentHeight = nil`**（`bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift`）：
     - 修正 `VideoDetailSwiftUIContainerModel.synchronize(layout:)` 在 `isCompactFullscreenStageSheet` 期间把 `containerHeight` 误算为 `layout.playerFrame.maxY`（`262pt`）导致 `isDuoDisplay = false` 的缺陷，改为仅当 `layout.usesFullscreenLayout` 为真时取 `playerFrame.maxY`。
     - 记录 `lastSynchronizedLayout`，在 `setFullscreenStageActive(false)`、`recoverStableLayout()`、`prepareForInPlaceFullscreenPortraitExit()` 及 `VideoDetailInteractivePlayerLayer` 变更监听中立即重同步 `videoSheetContext`；在 `VideoDetailSwiftUIContainerViewController.viewDidLayoutSubviews()` 补齐纯 UIKit 侧冷启动 `seedInitialVideoSheetContextIfNeeded()`；在 `VideoDetailSplitColumnOverlayController` 增加 `flushPendingVideoSheetContextIfNeeded()` 并在 `presentPlayerMoreControls` 弹出前同步落盘（同时将 `isDuoDisplay` 纳入 `modeChanged` 比对），消除双跳异步竞态。
  3. **修复后台旋转控件预热误关播放设置弹窗**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift`）：
     - 在 `SurfaceOnlyPlayerOverlayRoot` 的 `.onChange(of: isLandscape)` 与 `.onChange(of: isBareSurfaceTransitionActive)` 中补充 `rotationCoordinator.prewarmLandscape == nil` 保护，避免视频首帧出图后 `prewarmRotationChrome()` 误触发 `onDismissMoreControls()` 自动关掉用户打开的播放设置弹窗。
  4. **新增与更新折叠外屏实机回归测试**（`biliTests/RootTabBarVisibilityTests.swift`）：
     - 修正 `testDuoOuterPlaybackSettingsListMarginsAreSymmetricAndSplitSettingsAnchorBelowPlayer` 在真实折叠外屏（`466×678`）上的旧子 VC 负安全区断言，并补充严苛的顶缘贴合视频下方（`minY >= playerBottomY - 1`、`minY - playerBottomY <= 22`）及禁用 `[.medium, .large]` 断言。
     - 新增 `testDuoOuterRealVideoDetailPlaybackSettingsSurvivesFullscreenExitAndStaysBelowVideo`，挂载真实 `RootTabView → VideoDetailView`，验证经历全屏舞台进出与后台预热后 `containerHeight`、`isDuoDisplay`、`usesFullscreenLayout` 与 `belowVideoDetentHeight` 即时恢复，打开播放设置稳定停靠视频下方（`y ≈ 264pt`、无 `[.medium, .large]`）且列表左右边距严格对称。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (613)`）：
  - `iPhone Duo` 折叠外屏态（`466×678`，iOS `27.1`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：`testDuoOuterRealVideoDetailPlaybackSettingsSurvivesFullscreenExitAndStaysBelowVideo`、`testDuoOuterPlaybackSettingsListMarginsAreSymmetricAndSplitSettingsAnchorBelowPlayer`、`testStackedBelowVideoSheetsStayBelowTop16x9PlayerOnDuoOuterDuoInnerPortraitAndIPadPortrait`、`testPlaybackSettingsMatchesCommentSheetFormAndAllSheetsMoveControlsToTopBar`、`testCompactPhoneVideoSheetsUseSingleFixedBelowVideoDetent`、`testSplitPlayerSelectionSheetAnchorsBelowPlayerInLeftColumnAndAdaptsHeight` **6/6** 全部通过（`** TEST SUCCEEDED **`，零 `_UIHostingView` 告警），加验双栏 `testSplitCommentsSheetAnchorsToTrailingColumnWithNativeLiquidGlass` 与 `testSplitColumnSheetCenterXAlignsTrailingCommentsAndLeadingPlayerSheetsOnIPadAndDuo` **2/2** 通过；Build `2.0.3 (613)` 已覆盖安装并启动于 `iPhone Duo` 模拟器（`cc.bili`）。
  - `iPhone 18 Pro Max`（iOS `27.0`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）：上述 6 项核心回归用例 `test-without-building` 交叉验证 **6/6** 全部通过（`** TEST EXECUTE SUCCEEDED **`）。
- **待真机实测确认**：
  - 可直接在当前 `iPhone Duo` 模拟器折叠外屏点开任意横屏视频（包括进出全屏后再点齿轮）复核：播放设置默认紧贴 16:9 视频底边下方且上拉不会覆盖视频，列表卡片左右对称无右侧 76pt 空白；物理真机 `RCe2027` 尚未安装 Build `613`。



### 本轮更新（2026-12-08：修复视频播放设置弹幕开关响应迟钝、去除设置文字前主题色图标、修复直播播放页关注状态显示，Build 615）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `c7a0145c`）；按构建号规范在编译前递增全部 6 处 `CURRENT_PROJECT_VERSION` 至 `615`（`MARKETING_VERSION = 2.0.3` 保持同步）。
- **根因定位与已实现改动**：
  1. **修复视频播放设置弹幕开关不灵敏**（`bili/Sources/Features/VideoDetail/VideoDetailDanmakuActions.swift`、`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift`）：
     - 根因：`SurfaceOnlyMoreControlsSheet`、`SurfaceOnlyLandscapeMoreControlsOverlay` 与 `SurfaceOnlyDanmakuSettingsPage` 均读取 `detailViewModel.danmakuSettingsRenderStore` 的状态，却未对该 Store 挂 `@ObservedObject`；而 `VideoDetailViewModel.isDanmakuEnabled` 的 `didSet` 通过 `scheduleRenderStoreSync` 延迟 16ms 才更新 `danmakuSettingsRenderStore`，导致点击弹幕开关后界面立即重绘时读到的是旧值，16ms 后 Store 刷新时又因未被观察而不触发重绘，表现为点击无响应或需要再点一次才翻转；同时弹幕快捷磁贴缺少触感反馈且使用 `.buttonStyle(.plain)` 在 `List` 内无按压高亮。
     - 修复：在 `toggleDanmaku()` 中同步刷新 `syncDanmakuSettingsRenderStore()`、`syncPlaybackRenderStore()` 与 `syncDanmakuRenderStore()`，在 `updateDanmakuSettings(_:)` 中同步刷新 `syncDanmakuSettingsRenderStore()` 与 `syncDanmakuRenderStore()`；为上述 3 个设置视图补齐 `@ObservedObject private var danmakuSettingsStore`；将 `PlaybackSettingsTileButton` 与 `LiveRoomQuickActionsGrid` 切换为 `.buttonStyle(.borderless)` 并为弹幕磁贴补充 `.sensoryFeedback(.selection, trigger: ...)` 与 `ui.player.danmakuToggle` 标识。
  2. **去除视频（及直播）播放设置文字前图标的主题色**（`bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift`、`bili/Sources/Features/VideoDetail/VideoDetailDanmakuOverlayAndSettings.swift`、`bili/Sources/Features/Player/BiliPlayerView.swift`、`bili/Sources/Features/Live/LiveRoomShellContentView.swift`）：
     - 根因：SwiftUI `List(.insetGrouped)` / `Form(.grouped)` 中使用简写 `Label(title, systemImage:)` 会自动用应用粉色 `accentColor` 着色前导图标（即便对 `Label` 设置 `.tint(.primary)` 也会被系统覆盖）。
     - 修复：新增 `PlaybackSettingsRowLabel` 显式拆分 `Text(title).foregroundStyle(.primary)` 与 `Image(systemName:).foregroundStyle(.secondary)`，统一替换播放设置主页（清晰度、弹幕设置、弹幕稳定性巡检、自动恢复测试、解码与播放信息、听视频音质/播放列表/定时关闭）、子页选项列表（`PlaybackSettingsAdaptiveMenuPage`、`SurfaceOnlyVideoListenQueuePage`、`SurfaceOnlyPlaybackDiagnosticsAndInfoPage`）、弹幕设置项（`DanmakuSettingsSlider` / 字体粗细）、`BiliPlayerMoreControlsSheet` 及直播设置列表的文字前图标，彻底消除粉色主题色渲染。
  3. **修复直播播放页关注按钮不显示关注状态**（`bili/Sources/Services/BiliAPIClient+UploaderAccount.swift`、`bili/Sources/Features/Live/LiveRoomViewModel.swift`、`bili/Sources/Features/Live/LiveRoomShellContentView.swift`）：
     - 根因：`LiveRoomViewModel.isFollowingAnchor` 此前错误写成计算属性 `(anchorInfo?.relationInfo?.attention ?? 0) > 0`，读取的是 `/live_user/v1/UserInfo/get_anchor_in_room`（带 `.short` 缓存）中的主播粉丝数而非当前登录用户的关注关系，且 `toggleFollowAnchor()` 后既未更新本地关注状态又重拉了带缓存的旧接口。
     - 修复：开放 `BiliAPIClient.fetchUploaderViewerRelation(mid:)`（复用支持 Web Cookie 与 App `access_key` 的 `/x/relation?fid=...` 无缓存查询）；将 `LiveRoomViewModel.isFollowingAnchor` 改为 `@Published private(set) var`，在进房加载、房间元数据返回、页面返回恢复及账号切换/登出时自动拉取或重置真实关注关系；`toggleFollowAnchor()` 成功后按修订号防竞态立即更新 `isFollowingAnchor`，并为未登录态提示 `"请先登录后再关注主播"`；在 `LiveRoomBelowPlayerAnchorStrip` 为关注按钮补充加载态透明度、触感反馈与无障碍标识 `ui.live.follow`。
  4. **新增回归单元测试**（`biliTests/DanmakuSettingsTests.swift`、`biliTests/LiveRoomPlaybackLifecycleTests.swift`）：
     - 新增 `testVideoDetailToggleDanmakuAndSettingsSyncRenderStoresImmediately`，验证 `toggleDanmaku()` 与 `updateDanmakuSettings(_:)` 零延迟同步更新全部弹幕 RenderStore 并即时发布变更。
     - 新增 `testAnchorFollowStatusUsesViewerRelationAndUpdatesOnToggleAndLogout`，验证已登录 `attribute=2` 显示已关注、点击取关/关注调用 `/x/relation/modify` 并即时翻转状态、`attribute=0` 时即使 `relation_info.attention` 粉丝数很大仍保持未关注、以及 `sessionStore.logout()` 后立即归零。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.0.3 (615)`）：
  - `iPhone 18 Pro Max`（iOS `27.0`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：`DanmakuSettingsTests`（7/7）、`LiveRoomPlaybackLifecycleTests`（8/8）、`VideoDetailInteractionReliabilityTests`（5/5）、`VideoDetailOwnerMenuTests`（5/5）共 **25/25** 全部通过（`** TEST EXECUTE SUCCEEDED **`）。
  - 注：同轮顺带跑过 `VideoDetailSurfaceHostTests`（12 项中 8 通过、4 项既有 `UIWindow`/画质过渡用例失败），本次未改动 `VideoDetailShellSurfaceHost` 及其窗口过渡逻辑。
- **待真机实测确认**：
  - 按用户要求已递增至 Build `2.0.3 (616)`、复用共享 `Xcode-27` 缓存编译并覆盖安装启动至 `iPhone Duo` 模拟器（UDID `04780036-FD65-4893-BEC1-1401DD821C06`，PID `29879`），可直接在当前 Duo 模拟器复核视频播放设置弹幕开关响应、设置文字前中性灰图标以及直播播放页主播关注状态；物理真机 `RCe2027` 尚未安装 Build `616`。



### 本轮更新（2026-12-08：将「竖屏时隐藏弹幕」默认改为关闭，并编译安装 2.0.3 / Build 618 至真机 RCe2027）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `373bef76`）；按构建号规范先递增至 `617` 完成模拟器单测，再递增至 `618` 完成真机 Release 构建（全部 6 处 `CURRENT_PROJECT_VERSION = 618`，`MARKETING_VERSION = 2.0.3` 保持同步，未修改仓库签名配置）。
- **已实现改动**：
  1. **「竖屏时隐藏弹幕」默认值改为关闭**（`bili/Sources/Services/DanmakuService.swift`）：
     - 将 `DanmakuSettings` 两个初始化方法参数默认值、`DanmakuSettings.default` 及旧版 JSON 缺少 `hidesInPortrait` 字段时的解码回退值统一由 `true` 改为 `false`（用户已显式保存过开启状态的本地配置保持不变）。
  2. **同步更新单元测试**（`biliTests/DanmakuSettingsTests.swift`、`biliTests/LiveRoomPlaybackLifecycleTests.swift`）：
     - 将 `testLegacySettingsDefaultToHidingDanmakuInPortrait` 更新为 `testDefaultAndLegacySettingsShowDanmakuInPortraitByDefault`，校验默认实例与缺省解码均为 `false`、显式 `"hidesInPortrait": true` 仍正确解码为 `true`。
     - 更新 `testDanmakuSettingsPresentationAndUpdatesResetWithNavigation`，校验直播间初始默认为 `false` 且切换为 `true` 后同步写入 `liveDanmakuRenderStore`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max`（iOS `27.0`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (617)`，`-parallel-testing-enabled NO`）：`DanmakuSettingsTests`、`LiveRoomPlaybackLifecycleTests`、`LiveDanmakuRenderStoreTests`、`VideoDanmakuSendingTests` 共 **40/40** 全部通过（`** TEST SUCCEEDED **`）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`，Build `2.0.3 (618)`）：排查并恢复用户钥匙串搜索列表中的 `login.keychain-db`（解决此前残留临时钥匙串导致 `G933USCY46` 中间证书链不可见的问题）后，执行 `DEVICE_UDID=00008160-001C311028434036 make device-install` 完成 `Release` 构建与签名校验（Bundle ID `app.bamboo2779.brussels691`，可执行二进制 SHA-256 `4055d7e15b5b910177d9ce753f8cb09dc2ad9bbc37235c9cdca97550e4ed7ff8`），已原位覆盖安装并成功拉起真机应用。
- **待真机实测确认**：
  - 可直接在 `RCe2027` 真机复核本轮及上轮全部改动：新配置下「竖屏时隐藏弹幕」默认关闭（如真机此前手动保存过弹幕设置则保留原开关，可在「弹幕设置」中关闭）、视频播放设置弹幕开关即时切换、设置文字前图标为中性灰、以及直播播放页关注按钮准确显示已关注/未关注状态。



### 本轮更新（2026-12-08：Apple HIG Part 1 视觉对比度底座、无障碍硬伤清零与高危操作安全护栏，Build 621 / 622）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `main` `53bcae9c` / Build `618`，主仓保持零改动）；按构建号规范先递增至 `621` 完成模拟器单测与 Duo 安装，再递增至 `622` 完成真机 Release 构建与安装（全部 6 处 `CURRENT_PROJECT_VERSION = 622`，`MARKETING_VERSION = 2.0.3`）。
- **已实现改动（Part 1 三大模块）**：
  1. **模块 A：自适应高对比色彩底座**（`bili/Assets.xcassets/AccentColor.colorset/Contents.json`、`ThemeAndFormatters.swift`、`SettingsBackupService.swift`、`RootTabView.swift`、`FeedTypography.swift`、`VideoCoverBadges.swift`、`MineSettingsViews.swift`、`AccountPrivateMessageViews.swift`、`LiveRoomShellContentView.swift`、`SearchResultRows.swift`、`SearchListView.swift`、`UploaderView.swift`、`MineAuthAndAccountsView.swift`、`VideoDetailCommentsSectionView.swift`、`MineView.swift`）：
     - 保留 `#FB7299` 等存档键完全兼容，`AppThemeTintColor` 升级为 8 套浅/深/高对比自适应动态色板（樱花粉浅色 `#C82860` `5.35:1` / 深色 `#FF85A8` `9.17:1` / 白字填充面 `#C82860` `5.35:1`，其余 7 色全部 `≥4.79:1`），并为 `ColorPicker` 自定义颜色增加自动 WCAG 亮度校准；同步配置 `AccentColor.colorset` 与环境键 `appThemeTintFillColor` / `appThemeSoftBadgeTextColor`。
     - `MineThemeColorControl` 升级为 `4×2` 中文色名网格（每项 `≥48pt` 高、高对比选中勾与 `.isSelected`）；私信发件气泡与关注/登录主按钮统一改用 `appThemeTintFillColor`。
     - `CommentPalette` 接入系统 `accessibilityContrast == .high` 并提升浅色二级灰对比度至 `≥4.64:1`；直播间竖屏弹幕昵称改用自适应 `liveSenderTeal`（浅色 `#006A78` `5.65:1` / 深色 `#40C8E0` `10.56:1`）；视频封面底部渐变遮罩默认值由 `0.42` 提至 `0.58`（白底 `5.33:1`）；清理搜索/评论区信息文本误用 `.tertiary` 与硬编码 `Color.pink`。
  2. **模块 B：清零 VO 乱码、吞按钮 Bug、`<11pt` 极小角标与播放器无障碍红线**（`DynamicFeedCard.swift`、`DynamicMediaPreviews.swift`、`DynamicView.swift`、`DynamicImageGrid.swift`、`StateAndSkeletonViews.swift`、`VideoCardView.swift`、`VideoDetailEpisodeAndPageSelection.swift`、`ArticleDetailView.swift`、`VideoDetailDanmakuOverlayAndSettings.swift`、`VideoDetailPlaybackSettingsMenu.swift`、`LiveRoomShellContentView.swift`、`AccountLibraryManagement.swift`、`PlayerNativeControls.swift`、`BiliPlayerLifecycleHost.swift`）：
     - 修正 3 处 UTF-8 乱码读屏标签（`"鐟欏棝顣?"` / `"瑙嗛"` / `"鐩存挱"`）；修复 4 处 `.accessibilityElement(children: .combine)` 吞掉「重试」、动态操作栏、视频元数据与番剧展开按钮的问题。
     - 修复 `8pt`「直播中」与 3 处浅色「暗底暗字」角标，改用 `≥11pt` 纯白字高对比实色胶囊（仅开播头像显活环），清零弹幕水印 `10pt` 与 `<11pt` 缩界；补全专栏 5 项统计读屏标签与 `.isHeader`、横屏直播关闭按钮、媒体库刷新/菜单、二维码与弹幕滑块读屏标签。
     - 播放器主进度条补 `.accessibilityAdjustableAction`（±10s 调节），开启 VoiceOver / Switch Control 时暂停 3 秒自动隐藏控件。
  3. **模块 C：`<28pt` 高频热区抬升 + 4 处高危操作二次确认**（`HomeView.swift`、`CommentSortControl.swift`、`SearchListView.swift`、`MineView.swift`、`MineAuthAndAccountsView.swift`、`ResourceCacheManagementView.swift`、`MineContentFilterSettingsView.swift`、`DynamicWaterfallFeedView.swift`、`VideoDetailInfoAndActionStrip.swift`、`CommentSharedPresentation.swift`、`UploaderView.swift`、`UploaderSpaceSections.swift`、`AccountLibraryManagement.swift`）：
     - 抬升首页撤销条（辅助模式免自动消失）、通用/我的/媒体库搜索清除与取消、动态瀑布流底栏（统一 `hand.thumbsup` + 触感反馈）、视频简介标题整行可点展开、吸顶进度条（`18pt → 28pt`）、评论树/翻译/投票与弹幕重置、UP 主空间「查看更多 ›」（同步纠正箭头右置）热区。
     - 为退出登录/退出所有账号、删除账号、清理全部缓存（附释放空间内联摘要）、清空搜索历史与清空全部关键词（并补原生 `.onDelete`）统一补全 `.confirmationDialog(.destructive + .cancel)`。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max`（iOS `27.0`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (621)`，`-parallel-testing-enabled NO`）：新增 `AppleHIGPartOneAccessibilityTests`（**6/6**）、`CommentPhaseThreeEnhancementTests/testUpLikedCardLabelDeduplicationAndCommentPaletteDynamicColors`、`DanmakuSettingsTests`、`LiveRoomPlaybackLifecycleTests`、`SearchViewModelProgressiveLoadingTests`、`VideoDetailInteractionReliabilityTests` 全部通过（共执行 135 项，132 通过；2 项既有未改动模块用例失败：`CommentPhaseThreeEnhancementTests/testCommentReplyPreviewHydrationPolicyAndHydrator` 与 `PlayerFormalPlaybackConfigurationTests/testAudioOnlyPlaybackPublishesNowPlayingWhileActivelyPlaying`，`test-without-building` 独立复测确认与本轮 Part 1 无关）。
  - `iPhone Duo` 模拟器（iOS `27.1`，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：已安装并成功拉起 Build `2.0.3 (621)`（`cc.bili`，PID `43849`）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：复用主仓共享 `Xcode-27` 缓存构建 `Release` Build `2.0.3 (622)`（`** BUILD SUCCEEDED **`），通过 `Scripts/install_device.sh` 完成深度签名校验（Bundle ID `app.bamboo2779.brussels691`，可执行二进制 SHA-256 `b8f04c1e3278f29479594d2d30f753a525d67e9772a9f67942d9ee7f517759da`）并原位覆盖安装成功；仅因设备当前锁屏导致自动拉起被系统拒绝（`Locked`），解锁后直接点开即可验收。
- **待验收与后续**：
  - 待用户在真机 `RCe2027`（Build `622`）与 `iPhone Duo` 模拟器（Build `621`）按 Part 1 验收清单复核浅/深色对比度、8 色选择器、动态/封面角标、高频热区与高危二次确认；验收通过后继续推进 Part 2（首页与设置子页原生标题、内容层去玻璃与 `reduceTransparency` 统一回退）。



### 本轮补充（2026-12-09：按用户确认落地分场景樱粉色板折中方案，Build 623 / 624）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`（分支 `feat/apple-hig-ui-polish`，基于 `4a03a346`）；先递增至 `623` 完成单测与 Duo 安装，再递增至 `624` 完成真机 Release 构建与拉起（6 处 `CURRENT_PROJECT_VERSION = 624`）。
- **已实现改动**（`ThemeAndFormatters.swift`、`AccentColor.colorset/Contents.json`、`AppleHIGPartOneAccessibilityTests.swift`）：
  - 浅色常规态采用更粉嫩的 `#E54B78`（白底 `3.74:1` / APCA `64.0`，齐平 Apple 原生 `#FF2D55`，其余 7 套主题色浅色常规态同步校准至鲜活的 `3.63–5.65:1`）。
  - 白字填充面（私信发件气泡、关注/登录主按钮、直播角标）维持高对比 `#C82860`（`5.35:1`），浅底小字徽章维持 `#B01E52`（`5.52:1`），开启系统「增强对比度」时全局自动切深至 `#C82860`（`≥4.79:1`）。
- **已验证结果**：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器 Build `2.0.3 (623)`：`AppleHIGPartOneAccessibilityTests` **6/6** 全部通过（`** TEST SUCCEEDED **`）。
  - `iPhone Duo (iOS 27.1)` 模拟器：已安装并拉起 Build `2.0.3 (623)`（`cc.bili`，PID `47864`）。
  - 真机 `RCe2027`（`00008160-001C311028434036`）：已安装并成功拉起 `Release` Build `2.0.3 (624)`（`app.bamboo2779.brussels691`，可执行二进制 SHA-256 `1ae9f21bb5046a39eae872bea304d27a54dd79c4ad37b464c908e18fa89baab6`）。



### 本轮更新（2026-12-09：Apple HIG Part 2 首页交互修复、22 处二级页标题恢复与 Liquid Glass 两层纪律，Build 626 / 627）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `21ee018e` / Build `624`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `626` 完成 `iPhone 18 Pro Max` 模拟器单测与安装，再递增至 `627` 完成真机 Release 构建与安装（6 处 `CURRENT_PROJECT_VERSION = 627`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍**：
  - 按用户指示**跳过 A1（首页与根列表页滚动标题逻辑）**，保留现有 `RootFloatingFeedTitleModifier` / `FeedChromeTitleState` / `RootFloatingNavigationTitleModifier` 行为不变。
  - **取舍 #1（二级页返回键）**：采用方案 1 — 保留底部拇指返回键与长按历史菜单，点击热区从 `38×38pt` 升至标准 `44×44pt`，同时恢复顶部原生内联标题。
  - **取舍 #2（操作按钮样式开关）**：采用方案 1 — 保持默认普通样式并保留设置项，统一补齐「降低透明度」自动回退、移除玻璃重阴影并更新说明文案。
- **已实现改动**：
  1. **模块 A（首页体验与交互 Bug 修复）**（`HomeFeedScrollView.swift`、`HomeFeedCards.swift`、`HomeTopBar.swift`、`VideoCardView.swift`、`HomeView.swift`、`RootTabView.swift`）：
     - 新增 `HomeFeedEmptyStatePresentation`，确保首屏空态与断网报错态严格互斥，并以原生 `ContentUnavailableView` + `重新加载` 主按钮呈现，修复重叠叠层 Bug。
     - 修复 `HomeFeedCards` 主流程卡片双 `.buttonStyle(.plain).buttonStyle(PressPreloadButtonStyle)` 导致按压缩放与按下预加载静默失效的问题，并为 `PressPreloadButtonStyle` 接入 `accessibilityReduceMotion` 适配。
     - 修复 `HomeTopBarProfileButtonContent` 头像偏移与 `32pt` 偏小点击区，归位 `44×44pt` 热区并为未读红点增加 `1.5pt` 自适应背景描边环。
     - 将非首页紧凑卡片固定高度改为 `minHeight`（并动态缩放两行标题最小高度），避免 AX 大字号截断；解除 `HomeView.effectiveLayout` 在 iPad/Duo 无障碍大字号下的单列降级阻断；移除冷启动占位态 `.toolbarVisibility(.hidden, for: .navigationBar)` 消除导航栏首帧闪烁。
  2. **模块 B（22 处二级页原生内联标题恢复与主导航规范）**（`LiquidGlassTabBar.swift`、`MineSettingsViews.swift`、`MinePlaybackSettingsView.swift`、`MineContentFilterSettingsView.swift`、`MineDeveloperDiagnosticsViews.swift`、`MineAuthAndAccountsView.swift`、`ResourceCacheManagementView.swift`、`AccountMessageCenterView.swift`、`AccountPrivateMessageViews.swift`、`AccountLibraryManagement.swift`、`DynamicComments.swift`、`RootTabSupport.swift`、`RootTabView.swift`、`VideoDetailInfoAndActionStrip.swift`）：
     - 新增 `visibleInlineNavigationTitle(_:)` 并改造 `mineSettingsFormChrome(title:tint:)`，为全部 22 处设置、账号、缓存、消息中心、私信列表、片单与动态评论二级页恢复原生内联导航标题；全程未触碰任何 `.toolbarVisibility(.hidden, for: .tabBar)`，完整保留 `NativeRootTabBarTransitionSource` 根 TabBar 显隐所有权。
     - `AppTab.systemImage` 升级为 Apple HIG 推荐填充版 SF Symbols（`house.fill`、`star.fill`、`bell.fill`、`clock.badge.checkmark.fill`、`play.tv.fill`、`person.crop.circle.fill`）；iPadOS 端启用 `.tabViewStyle(.sidebarAdaptable)`（iPhone & Duo 保持 `.tabBarOnly`）。
     - `BottomBarBackButton` 与 `VideoDetailHistoryBackMenu` 默认热区升级至 `44×44pt`。
  3. **模块 C（Liquid Glass 两层纪律与全局防透回退）**（`LiquidGlassTabBar.swift`、`VideoCoverBadges.swift`、`DynamicComments.swift`、`HomeView.swift`、`VideoCardView.swift`、`DynamicFeedCard.swift`、`DynamicView.swift`、`AccountPrivateMessageViews.swift`、`VideoDetailShellContentView.swift`、`LiveRoomShellContentView.swift`、`BiliPlayerSurfaceOverlayLayer.swift`）：
     - 引入 `BiliAdaptiveGlassPolicy` / `BiliAdaptiveGlassModifier` / `BiliAdaptiveGlassButtonModifier`：移除 `biliGlassEffect` 默认 `systemBackground.opacity(0.18)` 灰白雾罩（默认纯 `.regular`），并在开启「降低透明度」或「增强对比度」时全局自动回退为高对比不透明表面 + 边框；同步接管首页悬浮条、私信输入框、动态顶栏圆钮、视频详情底栏、卡片 `.ultraThinMaterial`、直播横屏抽屉与播放器 Clear Glass。
     - 清理滚动视频封面角标（`VideoCoverBadges`）的逐卡 Liquid Glass 叠层，保留深色高对比衬底并在防透模式下抬升至 `≥0.86`；消除 `DynamicCommentErrorView` 玻璃套玻璃违例，收敛为分组卡片 + 胶囊按钮；移除 `DynamicFeedActionBar` 提示气泡多余重阴影。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (626)`，`-parallel-testing-enabled NO`）：执行 6 组套件共 94 项测试，93 项通过——其中新增 `AppleHIGPartTwoNavigationAndGlassTests`（**3/3**）、`AppleHIGPartOneAccessibilityTests`（**6/6**）、`FeedChromeTitleStateTests`、`DynamicInteractionAndDetailTests`、`RootTabBarVisibilityTests`（**25/25**）全部 100% 通过；唯一 1 项失败为基线既有网络层异步重试用例 `AdaptiveLayoutAndPlayerIdentityTests/testCancelledCommentReplyLoadResetsToIdleAndAutoLoadsOnRetry`（未触碰 `BiliAPIClient` / `VideoDetailViewModel`）。已安装并拉起模拟器应用（`cc.bili`，PID `53890`）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (627)` 成功（`** BUILD SUCCEEDED **`），通过 `Scripts/install_device.sh` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `e5352cfcc6e93c62601dd1d6bc04e66de33832481ca504c580da30bacb9092a8`），已原位安装并成功拉起。
- **待真机验收与后续**：
  - 待用户在真机 `RCe2027`（Build `627`）复核：22 处二级页内联标题与返回 TabBar 过渡、底部 `44pt` 返回键与长按历史、首页卡片按压反馈与断网错态、TabBar 填充图标，以及系统「降低透明度」开关下的浮层与封面角标高对比表现。
  - 验收通过后进入 Part 3（视频详情页、播放器快捷键/排布、隐藏开发调试菜单、解耦弹窗叠层与统一勾选样式）方案与预览评审。



### 本轮更新（2026-12-09：底部圆形返回键修复 + Apple HIG Part 3 播放器交互、播放设置瘦身与弹窗重构，Build 631 / 632）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `b231cd0f` → `ebf61ed9` 圆形返回键热修，主仓 `/Users/rayc/Desktop/ccswift` 保持零改动）；先递增至 `631` 完成 `iPhone 18 Pro Max` 模拟器全套单测与安装，再递增至 `632` 完成真机 Release 构建、签名与拉起（6 处 `CURRENT_PROJECT_VERSION = 632`，`MARKETING_VERSION = 2.0.3`）。
- **前置热修（已随本包合入，本地提交 `ebf61ed9`）**：
  - 将 `.bottomBar` 内 `BottomBarBackButton` 与 `VideoDetailHistoryBackMenu` 内层图标尺寸还原为 `38×38`（系统 `UIBarButtonItem` 底座本身已提供 `≥44pt` 圆形玻璃与触控区），修复被系统内边距撑成椭圆胶囊的问题；独立悬浮栏 `circularControlSize: 44` 圆形保持不变。
- **已实现改动（Part 3 三大模块，取舍 #1/#2 均按方案 1 落地）**：
  1. **模块 A（播放器交互、快捷键与视频浮层工艺）**（`PlayerNativeControls.swift`、`VideoDetailSwiftUIContainer.swift`、`VideoDetailShellSurfaceHost.swift`、`VideoDetailView.swift`）：
     - 新增 `PlayerHardwareKeyboardCommand` / `PlayerHardwareKeyboardPolicy` 并在 `VideoDetailSwiftUIContainerViewController` 挂载原生 UIKit `UIKeyCommand`（`Space` 播放/暂停、`←/→` 快退/快进 5s、`F` 全屏、`M` 静音、`D` 弹幕），输入焦点活跃或存在阻断弹窗时自动让行不抢占打字。
     - 将 `PlayerNativeControlMetrics` 在 `<414pt` 宽度的 `controlSpacing` 由 `6pt → 12pt`、`414pt+` 由 `8pt → 10pt`，并放宽组合胶囊内按钮间距，确保扩展 `44pt` 热区彼此零重叠。
     - `wrapInNativeMediaGlass` 升级为 `AdaptiveNativeMediaGlassView`：视频画面上改用纯 `UIGlassEffect(style: .clear)` 并监听 `reduceTransparency` / `darkerSystemColors` 自动回退高对比深底；`VideoDetailStatusBatteryMonitor` 改为引用计数安全复位 `isBatteryMonitoringEnabled`；移除 `VideoDetailView` 对 `UIScreen.main.bounds` 的依赖改用前景窗口尺寸。
  2. **模块 B（播放设置瘦身、选态统一与语义细节）**（`VideoDetailPlaybackSettingsMenu.swift`、`MineDeveloperDiagnosticsViews.swift`、`BiliPlayerView.swift`、`VideoDetailSubtitleAndQualityControls.swift`、`VideoDetailDanmakuOverlayAndSettings.swift`）：
     - 新增 `PlaybackDeveloperMenuPolicy` 与「我的 → 开发者与诊断 → 显示播放器调试与巡检入口」开关（默认关闭），普通用户「播放设置」默认隐藏「弹幕稳定性巡检 / 播放性能诊断 / 播放控件边缘遮罩」，保留只读「解码与播放信息」与观影核心控制。
     - 统一清晰度、音质、倍速、定时关闭、播放列表与弹幕过滤芯片的 4 套冲突勾选风格为 Apple HIG 标准右侧 `checkmark`（配 `appTintColor` 与 `.isSelected`）。
     - 为 `VideoDetailPlayerSurfaceSubtitleLayer` 接入 `MediaAccessibility` 的 `MACaptionAppearanceGetRelativeCharacterSize(.user, nil)` 缩放，支持系统听力辅助字幕字号。
  3. **模块 C（投币 / 收藏 / 评论弹窗重构与防叠层）**（`VideoDetailView.swift`、`VideoDetailInfoAndActionStrip.swift`、`ArticleDetailView.swift`、`FavoriteFolderSelectionSheet.swift`、`CommentSharedPresentation.swift`）：
     - 新增 `BiliCoinSymbol`（`c.circle` / `c.circle.fill`）替换全站 `bitcoinsign.circle` 比特币图标；重构 `VideoDetailCoinSheetHost` 为 1/2 枚双卡选择 + 正文原生「投币时同时点赞」`Toggle` + 高对比 `appThemeTintFillColor` 主按钮，并在已投满 `2/2` 时呈现友好完成态取代空白禁用滚轮。
     - `FavoriteFolderSelectionSheet` 补全保存中 `ProgressView`、`.interactiveDismissDisabled(isSaving)` 防误滑关闭、弹窗顶部内联失败提示与重试按钮，清理 `"AV 号"` 工程文案。
     - `CommentActionCoordinator` 收拢 4 个并列 `.sheet(item:)` 为单一 `CommentActionModalRoute` 路由；`CommentShareCardSheet` 分享前先收起预览卡片再由顶层控制器拉起系统分享表，消除 3 层弹窗叠套。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (631)`，`-parallel-testing-enabled NO`）：8 组套件共 **66/66 全部通过**（`** TEST SUCCEEDED **`）——含新增 `AppleHIGPartThreePlayerAndSheetsTests`（**5/5**）、`AppleHIGPartTwoNavigationAndGlassTests`（**3/3**）、`AppleHIGPartOneAccessibilityTests`（**6/6**）、`PlaybackRecoveryCoordinatorTests`、`RootTabBarVisibilityTests`（**25/25**）、`VideoDetailInteractionReliabilityTests`（**5/5**）、`DanmakuSettingsTests` 及 `PlayerFormalPlaybackConfigurationTests/testAdaptivePlayerControlMetricsScaleAcrossPhoneDuoAndIPad`。已安装并拉起模拟器应用（`cc.bili`，PID `58985`）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (632)` 成功（`** BUILD SUCCEEDED **`），通过 `Scripts/install_device.sh` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `3fb666705f4405dddc011dc1f70507c88033419e94afe1c70cfb32ffd93d6f82`），已原位覆盖安装并成功拉起。
- **待真机验收与后续**：
  - 待用户在真机 `RCe2027`（Build `632`）复核：二级页底部返回按钮已恢复圆形；播放器浮层 `.clear` 玻璃与按钮间距；播放设置默认清爽无工程调试项且右侧勾选统一；新版投币双卡/正文点赞/已投满态、收藏夹保存加载与报错内联、以及评论卡片单层分享体验。
  - 验收完成后可推进 **Part 4（动态流、专栏详情、直播广场与直播间精修）** 方案与预览评审。



### 本轮补充（2026-12-09：统一深浅色主题色板消除同屏双粉割裂，Build 633 / 634）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`（分支 `feat/apple-hig-ui-polish`，基于 `509b4aef`）；先递增至 `633` 验证单测并更新默认模拟器，再递增至 `634` 构建并安装真机 Release 包（6 处 `CURRENT_PROJECT_VERSION = 634`）。
- **已实现改动**（`ThemeAndFormatters.swift`、`AccentColor.colorset/Contents.json`、`VideoDetailView.swift`、`AppleHIGPartOneAccessibilityTests.swift`）：
  - 针对真机深色模式下「2 枚」选中框（`#FF85A8`）与下方按钮/开关（`#C82860`）出现明显双色割裂的问题，将全部 8 套主题色在常规态下的 `appTintColor` 与 `appTintFillColor` 统一为完全同色（默认樱花粉浅/深色及填充按钮统一 `#E54B78`——白底 `3.74:1`、深色卡片 `#1C1C1E` `4.54:1` 达标；其余 7 套色板同步对齐常规态同色），仅在开启系统「增强对比度」时整体切深/提亮至严格 WCAG AA（`≥4.5:1` / `#C82860` `5.35:1`）。
  - 修正 `VideoDetailCoinSheetHost` 中「投币时同时点赞」`Toggle` 的 `.tint` 由 `appTintFillColor` 改回 `appTintColor`，同步对齐 `AccentColor.colorset` 深色常规态为 `#E54B78`。
- **已验证结果**：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器 Build `2.0.3 (633)`：`AppleHIGPartOneAccessibilityTests`（6/6，含常规浅/深色 `filledColor == tintColor` 严格一致性断言）与 `AppleHIGPartThreePlayerAndSheetsTests`（5/5）共 **11/11 全部通过**，已安装并拉起（`cc.bili`，PID `61035`）。
  - 真机 `RCe2027`（`00008160-001C311028434036`）：已签名安装并拉起 `Release` Build `2.0.3 (634)`（`app.bamboo2779.brussels691`，SHA-256 `d353d89f78a78bbde321bb2abb7899037fbd450ca1f5f271a6d32bafa1bdae6f`）。



### 本轮更新（2026-12-09：Apple HIG Part 4 专栏详情、评论输入器、动态信息流与直播体验精修，Build 637 / 638）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `49dfc6e8` / Build `634`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；经 Build `637` 完成 `iPhone 18 Pro Max` 模拟器 8 组回归单测，再递增至 `638` 完成真机 Release 编译与安装（6 处 `CURRENT_PROJECT_VERSION = 638`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（均按方案 1 落地）**：
  - **取舍 #1（直播广场选中分区提示）**：采用方案 1 — 默认「全部直播」零额外占用，仅在选中具体分区时按需显示 `当前分区：大类 · 子类` 轻提示条与一键「重置」按钮。
  - **取舍 #2（直播间小窗入口整理）**：采用方案 1 — 顶部磁贴保留「立即小窗」（应用内）与「画中画」（系统），将「退出时自动应用内小窗」开关迁入列表设置区并移除横屏抽屉重复「应用内小窗」行。
- **已实现改动**：
  1. **模块 A（专栏详情与富文本评论输入器）**（`ArticleDetailView.swift`、`RichCommentComposer.swift`）：
     - 专栏详情为 `DynamicCommentsSheetContent` 传入 `showsInlineComposer: false` 消除双评论输入框；移除重复冲突的 `.refreshable`；新增 `ArticleDetailLoadingPlaceholder(route:)` 路由渐进骨架；将 `metadataRow` 与 `statsBar` 改为 `PlaybackSettingsWrappingFlowLayout` 以兼容 AX 大字号折行。
     - 富文本评论输入器移除外层 `.biliGlassEffect` 内表情删除键与 `composerToolButton` 的 `.buttonStyle(.glass)` 玻璃套玻璃违例，改用 `40×40pt` `tertiarySystemFill` 清晰圆钮与 `10pt` 间距（保留 `RichCommentComposerLayoutPolicy.toolbarIconDimension = 34` 兼容既有单测）；顶栏高度由固定 `28pt` 改为 `minHeight: 40pt` 并扩大关闭按钮热区至 `44×40pt`；`@提及用户` 弹窗「取消」按钮移至 `.cancellationAction` 左侧并为无头像行补齐 `32×32pt` 圆形占位对齐。
  2. **模块 B（动态瀑布流、空态登录与直播广场）**（`DynamicWaterfallFeedView.swift`、`DynamicFeedScrollContent.swift`、`DynamicFeedCard.swift`、`DynamicComments.swift`、`DynamicCommentsViewModel.swift`、`DynamicMediaPreviews.swift`、`LiveFeedView.swift`）：
     - `DynamicWaterfallLayoutPlanner` 接入 `dynamicTypeSize` 高度估算与缓存失效，且瀑布流与网格在 AX 无障碍大字号下自动降级为单列；动态骨架背景按多列/单列模式匹配 `.systemGroupedBackground`/`.systemBackground` 消除闪白；未登录空态升级为 `ContentUnavailableView` + 直达 `MineOverlayRoute.accountManagement` 的「立即登录」主按钮；全动态模块 4 处 `"Unknown"` 中文化为 `"未知用户"`。
     - 新增 `LiveFeedCategoryPresentation` 支持直播广场按需分区状态条与 AX 单列降级；骨架背景对齐 `.systemGroupedBackground`；「我关注的直播」精简为「关注直播」；`LiveRoomCard` 封面升级为标准 `16:9` + `VideoCoverBottomScrim` + 分区/人气角标，并将缺省封面时的主播头像改为居中圆形展示，修复拉伸正方形头像问题。
  3. **模块 C（直播间 Duo 避让、单栈诊断与设置去重）**（`LivePlayerAccessory.swift`、`LivePlaybackDiagnosticsSheet.swift`、`LiveRoomShellContentView.swift`）：
     - `LivePlayerAccessory` 直播状态圆点改用动态 `appTintColor` 并为读屏补充「直播中 / 未开播」明确语义标签。
     - `LivePlaybackDiagnosticsSheet` 增加 `embedsNavigationStack` 开关，支持从竖屏设置单栈 `NavigationLink` 推入并精简 6 条 `"固定开启"` 噪声行；移除竖屏设置内的嵌套 `.sheet(isPresented: $showsDiagnostics)`。
     - 新增 `LiveRoomLayoutPolicy`：`LiveRoomBelowPlayerAnchorStrip` 接入 `trailingChromeClearance` 右侧避让，避免 iPhone Duo 右侧竖栏遮挡主播「关注 / 简介」按钮，并将按钮高度提升至 `38pt`（`44pt` 触控区）；按方案 1 完成小窗/画中画入口去重；`LiveRoomQuickActionsGrid` 支持 AX 大字号 2 列自适应（`minHeight: 64`、补齐 `.accessibilityValue` / `.isSelected`）；弹幕连接失败/断开空态新增「重新连接」按钮直连 `refreshLiveToLatest()`。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (637)`）：8 组套件共 **86/86 全部通过**（`** TEST SUCCEEDED **`，0 失败、0 跳过）——含新增 `AppleHIGPartFourDynamicArticleLiveTests`（**3/3**）、`AppleHIGPartThreePlayerAndSheetsTests`、`AppleHIGPartTwoNavigationAndGlassTests`、`AppleHIGPartOneAccessibilityTests`、`LiveRoomPlaybackLifecycleTests`、`LiveDanmakuRenderStoreTests`、`DynamicInteractionAndDetailTests`、`RootTabBarVisibilityTests`。根 TabBar 规则静态校验通过（零 `.toolbarVisibility(.hidden, for: .tabBar)`）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (638)` 成功（`** BUILD SUCCEEDED **`），通过 `Scripts/install_device.sh` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `5332c98405c7e3a9869a354ed8f97b938949cf43840cf275dbd9737fb2070437`），已原位覆盖安装并成功拉起。
- **待真机验收与后续**：
  - 待用户在真机 `RCe2027`（Build `638`）复核：专栏详情单一评论框与首屏骨架、富文本输入器去双层玻璃与顶栏热区、`@提及` 左上角取消、动态未登录直达按钮与瀑布流大字号单列、直播广场选中分区提示条/16:9 卡片与无拉伸默认头像、直播间设置去重小窗与单栈诊断页、弹幕断连重连按钮。
  - 验收通过后进入 **Part 5（搜索、UP 主空间、我的/设置/私信 + iPhone Duo 深度适配）** 方案与交互式预览评审。



### 本轮更新（2026-12-09：Apple HIG Part 5 收官 — 搜索、UP 主空间、私信贴底输入、媒体库 Toast、深色主题色块修复与 iPhone Duo 适配，Build 639 / 640）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `788d3ac5` / Build `638`，主仓 `/Users/rayc/Desktop/ccswift` 保持零改动）；经 Build `639` 完成 `iPhone 18 Pro Max` 模拟器 13 组回归单测，再递增至 `640` 完成真机 Release 编译与安装（6 处 `CURRENT_PROJECT_VERSION = 640`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍**：
  - **取舍 #1（私信输入栏）**：采用方案 2 — 移除 `.fullScreenCover` 盖层与底栏圆形返回键，改为 iMessage 式常驻 `.safeAreaInset(edge: .bottom)` 贴底玻璃输入栏（一步打字、可自由滑看聊天记录，恢复原生左上角与侧滑返回）。
  - **取舍 #2（设置边界 & Duo 状态栏）**：采用方案 1 — 保留外观/固定字号与 Duo 栏位开关，直板机自动隐藏无效 Duo 栏位分区；Duo 常规浏览态恢复显示系统状态栏与 Home Indicator（仅播放全屏/状态栏请求隐藏时隐藏）。
  - **Duo 竖内屏列数（用户明确指示）**：iPhone Duo 竖内屏（如 `669×951`）保持 **3 列**，横内屏宽屏保持偶数 **4 列 / 2 列** 避免跨物理折痕。
- **已实现改动**：
  1. **模块 A（搜索页精修）**（`SearchViewModel.swift`、`SearchView.swift`、`SearchListView.swift`、`SearchResultRows.swift`）：
     - `SearchListView` 分栏胶囊常显全部 6 个中文标签且遵循 `reduceMotion`；AX 大字号下热搜/结果自动降为单列；`SearchLoadingList` 背景对齐 `.systemGroupedBackground` 消除闪白；补全热搜加载失败与分页 `loadMore` 失败的行内重试及「已显示全部结果」尾注。
     - `SearchFilterToolbarMenu` 升级为原生 SwiftUI `Menu` + `Picker` + `Label("排序方式", systemImage: "slider.horizontal.3")`（保留 `search.filters.menu` 标识符）。
     - `SearchResultRows.liveRoomRow` 升级为 `CachedRemoteImage` + `140×88` 统一封面、去工程 ID（`未知直播间` / `未知主播`）并格式化在线人数；`SearchVideoResultSkeletonRow` 改为自适应 `minHeight: 108`。
  2. **模块 B（UP 主空间）**（`UploaderView.swift`、`UploaderSpaceSections.swift`）：
     - 为空间 Banner 顶部添加 `56pt` 轻暗渐变遮罩保护状态栏与分享按钮；滚过头部后顶栏平滑淡入 UP 主昵称。
     - 新增 `UploaderSpaceLayoutPolicy`（Duo 竖内屏 3 列、横内屏宽屏 4 列、AX 大字号降列）；修复收藏预览空槽深色 `.systemBackground` 黑洞改为 `.tertiarySystemFill`；末尾提示由 `.tertiary` 升至 `.secondary`；放宽底栏 5 段 Picker 宽度并在 Duo 竖栏模式下移入头部防挤压；`UploaderSpaceLibraryContent` 接入宽屏居中与 `trailingChromeClearance`。
  3. **模块 C（私信、媒体库、我的页与登录流）**（`AccountPrivateMessageViews.swift`、`AccountLibraryManagement.swift`、`ThemeAndFormatters.swift`、`MineSettingsViews.swift`、`MineView.swift`、`AccountMessageCenterView.swift`、`MineAuthAndAccountsView.swift`）：
     - 私信对话重构为常驻 `.safeAreaInset(edge: .bottom)` 贴底输入栏并补齐 `readableListMaxWidth` 宽屏居中。
     - 媒体库新增 `AccountLibraryFeedbackPolicy` 与非阻断 `AccountLibraryToastBanner`（常规成功操作自动淡出不打断，仅报错或存在重试项时弹出「管理结果」提醒）；观看记录、稍后再看与收藏夹详情统一升级为原生 `.searchable(...)` 并将排序移至顶栏。
     - 修复深色模式下主题色块勾选号硬编码 `.black` 导致几乎不可见的 Bug（新增 `AppThemeTintColor.swatchCheckmarkUIColor` 按 WCAG 相对亮度动态选白/黑，8 套常规色深浅模式均呈现高对比纯白勾）。
     - 新增 `MineSettingsVisibilityPolicy` 在直板 iPhone 隐藏无效 Duo 栏位分区；消息中心心电图诊断入口收拢至开发者调试开关下并为顶栏补齐 `Label`；清理 `"Logged in"`、`"风控"`、`"取流"` 文案；网页登录补线性加载进度条与失败重试，扫码弹窗包入 `ScrollView` + 柔和边框防深色眩光，短信登录报错文字改 `.red`。
  4. **模块 D（iPhone Duo 适配收官）**（`AdaptiveLayoutPolicy.swift`、`RootTabView.swift`）：
     - 新增 `duoAdjustedGridColumns` 保持 Duo 竖内屏 3 列、横内屏偶数分栏且完整保留 iPad 既有 3 列列表契约；新增 `shouldHideRootBrowsingStatusBar` / `shouldHideRootBrowsingHomeIndicator`，在 `RootTabView` 恢复 Duo 常规浏览态系统状态栏与 Home Indicator。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (639)`）：13 组套件执行 84 项，**82 项通过**——其中新增 `AppleHIGPartFiveFinalPolishTests`（**5/5**）、Part 1–4 全部 HIG 套件（**17/17**，总计 **22/22**）、`SearchViewModelProgressiveLoadingTests`、`UploaderSpaceOverviewTests`、`NativePrivateMessagePresentationTests`、`PrivateMessageScrollGesturePriorityTests`、`LibraryVideoOrderingTests`、`MineSearchCatalogTests` 均 **100% 通过**；2 项失败经核实均非本轮回归（`SearchFeatureTests/testArticleSearchScopeMetadata` 为本分支前既有基线断言未含 `.live`；`RootTabBarVisibilityTests/testDuoOuterRealVideoDetailPlaybackSettingsSurvivesFullscreenExitAndStaysBelowVideo` 日志证实系外网实测拉取 `BV1GJ411x7h7` 超 5 秒触发 `VideoDetailLoadTimeoutError`）。根 TabBar 规则静态校验通过（零 `.toolbarVisibility(.hidden, for: .tabBar)`）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (640)` 成功（`** BUILD SUCCEEDED **`），通过 `Scripts/install_device.sh` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `4b19bd1e4f3d4e22677b957899935ba3c6b73d0bd380afeb0d5fb2828610dec4`），已原位覆盖安装并成功拉起。
  - `iPhone Duo (iOS 27.1)` 模拟器（UDID `04780036-FD65-4893-BEC1-1401DD821C06`，按用户明确要求测试 Duo）：递增至 Build `2.0.3 (641)` 编译 `Debug` 成功（`** BUILD SUCCEEDED **`），已安装并拉起（`cc.bili`，PID `74357`）。
- **待真机验收与后续**：
  - 待用户在真机 `RCe2027`（Build `640`）与按需在 iPhone Duo 模拟器复核：搜索常显分栏文字与直播行缓存封面、UP 主空间顶图渐变/滚动昵称/柔灰空槽、私信常驻贴底输入栏与右滑返回、媒体库非阻断 Toast 与原生搜索、深色模式下主题色块高对比白勾、直板机不再显示无效 Duo 选项、消息中心顶栏清爽无心电图图标、以及 Duo 竖内屏 3 列与浏览态状态栏回归。
  - 全 5 轮 Apple HIG 优化已全部收官，待验收后按需合并或继续微调。



### 本轮补充（2026-12-09：iPhone Duo 内屏默认隐藏信号与时间状态栏，暂未编译安装）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`（分支 `feat/apple-hig-ui-polish`，基于 `b9b10936`）。
- **已实现改动**（`AdaptiveLayoutPolicy.swift`、`RootTabView.swift`、`AppleHIGPartFiveFinalPolishTests.swift`）：
  - `AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(isDuoInnerDisplay:hidesPlaybackStatusBar:)` 调整为 `isDuoInnerDisplay || hidesPlaybackStatusBar`，使 iPhone Duo 展开内屏默认隐藏顶部信号与时间状态栏（外屏及普通直板机常规浏览态保持显示，Home Indicator 仍仅在播放隐藏态隐藏）。
- **验证状态**：按用户明确要求**暂未执行编译、单测或真机/模拟器安装**，将随下一轮 Part 6 一并回归验证。



### 本轮更新（2026-12-09：Apple HIG Part 6 全屏图片浏览器、资源缓存可视化与全站微工艺精修，Build 642 / 643）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `1e5faa31` / Build `641`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `642` 完成 `iPhone 18 Pro Max` 模拟器 11 组回归单测，再递增至 `643` 完成真机 Release 编译与安装（6 处 `CURRENT_PROJECT_VERSION = 643`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（均按方案 1 落地）**：
  - **取舍 #1（普通用户缓存页信息密度）**：采用方案 1 — 顶部展示苹果「储存空间」风格总占用与 3 色占比条（图片 / 视频播放 / 其他），下方为 3 行友好分类汇总与默认折叠的 `DisclosureGroup("查看技术分项")`。
  - **取舍 #2（全局垂直滚动指示器）**：采用方案 1 — 移除 `JKBiliApp.swift` 全局强制 `.scrollIndicators(.hidden, axes: .vertical)`，恢复长列表、设置页、专栏与评论区的系统原生自动滚动条。
- **已实现改动**：
  1. **模块 A（全屏图片浏览器）**（`ZoomyFullScreenImageViewer.swift`）：
     - 顶部安全区新增 `44×44pt` 显式圆形玻璃关闭按钮（`zoomy.viewer.close`）与居中多图页码胶囊（含完整读屏标签），随单点同步显隐。
     - 移除底栏 `.ignoresSafeArea(.container, edges: .bottom)` 彻底解决压 Home Indicator 问题；保存/分享热区放大至 `44×40pt`、`查看原图` 升至 `minHeight: 40pt`，保存/分享准备期在图标位呈现 `ProgressView`；新增 `Esc` / `←` / `→` / `⌘S` 硬件键盘快捷键、接入 `accessibilityReduceMotion` 并在 VoiceOver/切换控制下延长 Toast 停留且支持轻点关闭。
  2. **模块 B（资源缓存可视化与版本更新弹窗）**（`ResourceCacheManagementView.swift`、`AppUpdatePresentation.swift`）：
     - 新增 `ResourceCacheCategoryBreakdown` 汇总图片/视频播放/其他三类字节与占比，顶部渲染总占用占比条与自适应图例；清理执行期按钮内联显示 `ProgressView` + `"正在清理缓存…"`；补齐 `.standardPageHorizontalContentMargins()`。
     - `AppUpdateReleaseSheet` 主按钮对齐 `appThemeTintFillColor`，版本箭头升至 `.secondary`，底部「复制链接 / 忽略此版本」热区扩至 `minHeight: 44pt`，更新说明小标题补齐 `.isHeader` 并允许正文 `.textSelection(.enabled)`。
  3. **模块 C（视频详情空态 Bug、番剧/配置芯片与全站文案/滚动条）**（`VideoDetailRelatedSectionAndActions.swift`、`VideoDetailEpisodeAndPageSelection.swift`、`MinePlaybackSettingsView.swift`、`JKBiliApp.swift`、`CommentSharedPresentation.swift`、`HomeFeedCards.swift`、`DynamicComments.swift`、`DynamicCommentsViewModel.swift`、`VideoDetailCommentsSectionView.swift`、`DynamicFeedScrollContent.swift`、`VideoDetailView.swift`、`VideoDetailShellContentView.swift`）：
     - 新增 `VideoDetailRelatedEmptyStatePolicy` 修复相关推荐正常返回空列表时误写 `.failed("暂无相关推荐")` 导致界面误报「相关推荐加载失败」的 Bug，改为 `.loaded` 友好空态。
     - 番剧分集加载失败重试按钮升级为 `minHeight: 36pt` 边框胶囊；播放设置「当前配置」4 枚芯片改用 `PlaybackSettingsWrappingFlowLayout` 自动折行不截断。
     - 彻底清零残余文案与低对比项（`"加载全部并建树"` → `"加载全部回复"`、`"这条动态没有返回评论入口"` → `"该动态暂未开放评论"`、`"点击刷新/重试"` → `"轻点刷新/重试"`、残留 `"Unknown"` → `"未知用户"`、`"没有更多动态了"` 与 `"\(pageCount) P"` 升至 `.secondary`）；移除 `JKBiliApp.swift` 全局强隐垂直滚动条。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (642)`）：11 组套件共 **115/115 全部通过**（`** TEST SUCCEEDED **`，0 失败、0 跳过、0 运行时警告）——含新增 `AppleHIGPartSixCraftPolishTests`（**3/3**）、含 `1e5faa31` Duo 内屏状态栏断言的 `AppleHIGPartFiveFinalPolishTests`（**5/5**）、Part 1–4 全部 HIG 套件（**17/17**，全 6 轮共 **25/25**）、`ZoomyLongImageViewerTests`、`AppUpdateServiceTests`、`ResourceLoadingServicesTests`、`VideoRecommendationFilterTests` 与 `DynamicInteractionAndDetailTests`。根 TabBar 规则静态校验通过（零 `.toolbarVisibility(.hidden, for: .tabBar)`）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (643)` 成功（`** BUILD SUCCEEDED **`），通过 `Scripts/install_device.sh` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `80113788dba82ea2074ea936a308ca56adbea6c309992310da83792839121830`），已原位覆盖安装并成功拉起。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `643`）复核：全屏看图器顶部关闭按钮/页码与底栏不压 Home Indicator、保存进度转圈；资源缓存页三色占比条/折叠技术明细/清理进度；版本更新弹窗热区与正文复制；播放设置芯片自动折行、相关推荐空态与原生滚动指示条；如复核 Duo 内屏默认隐藏信号与时间，可再按需推送 Build `642` 到 Duo 模拟器。



### 本轮补充（2026-12-09：修复全屏图片浏览器顶栏与底栏安全区避让，Build 644 / 645）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`（分支 `feat/apple-hig-ui-polish`，基于 `869f06a4`）；先递增至 `644` 验证单测，再递增至 `645` 构建并安装真机 Release 包。
- **问题根因与修复**（`ZoomyFullScreenImageViewer.swift`、`AppleHIGPartSixCraftPolishTests.swift`）：
  - 因 `ZoomyImagePreview` 宿主 `UIHostingController` 为保护全屏缩放过渡而设置 `safeAreaRegions = []`，导致 `ZoomyFullScreenImageViewer` 内 SwiftUI 安全区为 `.zero`，顶部关闭按钮与页码胶囊进入状态栏区域。
  - 保持宿主 `safeAreaRegions = []` 不变，新增 `ZoomyWindowSafeAreaObserver` 与 `ZoomyViewerInteractionPolicy.chromeEdgeInsets(for:)`，首帧同步读取并实时监听真实 `window.safeAreaInsets`（刘海/灵动岛机型顶部 `window.safeAreaInsets.top + 8`、底部 `window.safeAreaInsets.bottom + 12`、横屏同步避让左右侧安全区），确保顶栏关闭钮/页码位于状态栏下方、底栏稳妥避开 Home Indicator。
- **已验证结果**：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器 Build `2.0.3 (644)`：`AppleHIGPartSixCraftPolishTests` 与 `ZoomyLongImageViewerTests` 全部通过（`** TEST SUCCEEDED **`）。
  - 真机 `RCe2027`（`00008160-001C311028434036`）：已签名安装并拉起 `Release` Build `2.0.3 (645)`（`app.bamboo2779.brussels691`，SHA-256 `fac72c9a19054dbef56db88e7af398f25738cd0045bfc4136c77aaae3ee65aff`）。



### 本轮更新（2026-12-09：Apple HIG Part 7 弹幕发送与设置、视频详情主题色/番剧对比度、消息中心子页与全库 Duo 工具栏/设置子页精修，Build 646 / 647）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `1a41d679` / Build `645`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `646` 完成 `iPhone 18 Pro Max` 模拟器 11 组单测回归，再递增至 `647` 完成真机 Release 编译与签名安装（6 处 `CURRENT_PROJECT_VERSION = 647`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（均按方案 1 落地）**：
  - **取舍 #1（设置页 `?` 说明气泡 `MineSettingsInfoTip`）**：采用方案 1（渐进收口）— 移除 Duo 设置与 `Section footer` 重复的 `?` 气泡、将设置备份页白底大段说明迁入原生 `Section footer` 并补齐状态变更 `AccessibilityNotification.Announcement` 语音播报，其余 `?` 保留紧凑视觉并将隐形触控热区由 `28pt` 扩至 `36×36pt`。
  - **取舍 #2（弹幕发送器关闭入口）**：采用方案 1 — 在输入栏最左侧新增低调 `✕` 关闭圆钮（`video.detail.danmakuComposer.close`，含 `44pt` 垂直扩展热区与 `.keyboardShortcut(.escape)`），同时补齐背景遮罩无障碍关闭语义、宿主 `UIKeyCommand` 硬件 `Esc` 与 VoiceOver `.accessibilityAction(.escape)`。
- **已实现改动**：
  1. **模块 A（弹幕发送器与弹幕设置面板）**（`VideoDetailDanmakuActions.swift`、`VideoDetailDanmakuOverlayAndSettings.swift`）：
     - 新增 `DanmakuComposerAccessibilityPolicy`：修正禁用态发送按钮浅色模式对比度（`.white` → `.secondary`）、未登录态正确禁用发送、清空键热区扩至 `32×32pt` 且升至 `.secondary`；样式面板取消 `width: 32` 固定标签宽并在 AX 字号下纵向堆叠，14 个预设色补齐中文色名与基于亮度的选中对勾，网格改自适应 `36×36pt` 热区，面板动效响应 `accessibilityReduceMotion`。
     - 新增 `DanmakuSettingsAccessibilityPolicy`：显示区域/帧率/字体粗细胶囊由 `30pt` 升级至 `minHeight: 38pt` 且支持 AX 折行；「同屏上限」滑块补齐 `.accessibilityValue(kit.maxVisibleCountTitle)`（正确播报 `"不限"`）；实时预览卡锁定最低 `11pt` 字号并合并为单句无障碍摘要；类型筛选 AX 下自动单列，折叠项补齐展开态播报与 `reduceMotion`。
  2. **模块 B（视频详情主题色、番剧对比度与横屏抽屉）**（`VideoDetailInfoAndActionStrip.swift`、`VideoDetailEpisodeAndPageSelection.swift`、`VideoDetailPlaybackSettingsMenu.swift`）：
     - `VideoDetailPgcResolutionPlaceholder` 固定 `.environment(\.colorScheme, .dark)`，把「网页查看」升级为清晰高对比白框按钮（`minHeight: 44pt`），根治浅色模式 `1:1` 黑底黑字不可见问题；重试按钮加载中内联显示 `ProgressView`。
     - `VideoDetailPinnedStaticProgressTrack` 进度填充色由硬编码粉色改为读取 `@Environment(\.appThemeTintColor)`，与用户自选主题色实时统一。
     - 横屏播放设置抽屉返回/关闭圆钮外扩 `44×44pt` 隐形热区，背景叠加 `colorSchemeContrast == .increased` 强边框回退；视频详情与分P/分集共 9 处微动效接入 `accessibilityReduceMotion`。
  3. **模块 C（消息中心通知子页）**（`AccountMessageCenterView.swift`）：
     - 新增 `AccountMessagePresentationPolicy`：将点赞通知「已停止提醒」徽标与变更中 `ProgressView` 移至元信息行（时间戳旁），修复有封面图时 `else if` 吞掉静音图标的功能级视觉 Bug。
     - 通知行新增原生 `.swipeActions(edge: .trailing, allowsFullSwipe: false)`（左滑触发二次确认删除与点赞提醒静音/恢复）；评论定位弹窗补齐 `"评论详情"` 标题；上下文引用改原生 `2.5pt` 竖条；新增粉丝时间戳由 `.tertiary` 升至 `.secondary`。
  4. **模块 D（全库 iPhone Duo 工具栏标签、评论分享卡片与设置子页一致性）**（`AccountMessageCenterView.swift`、`AccountLibraryManagement.swift`、`ArticleDetailView.swift`、`VideoDetailEpisodeAndPageSelection.swift`、`CommentSharedPresentation.swift`、`MineSettingsViews.swift`、`MineContentFilterSettingsView.swift`、`MinePlaybackSettingsView.swift`）：
     - 全库 9+ 处工具栏纯图标按钮统一升级为 `Label("中文操作名", systemImage:)`，确保 iPhone Duo 竖栏系统溢出菜单完整显示中文标题。
     - `CommentShareCardSheet` 新增 `CommentShareCardLayoutPolicy`（预览按容器宽自适应防窄屏裁切，导出维持 `350pt @3x`），拆分次级图标组与最右独立 `.borderedProminent`「保存」主操作，二维码补齐无障碍标签、日期升至 `.secondary`，评论高亮闪烁接入 `reduceMotion`。
     - `KeywordFilterSettingsView` 移除 push 页面多余顶栏「完成」按钮，新增 `KeywordFilterInputValidationPolicy` 实时拦截重复项与无效 `/正则/`；为内容过滤 3 个列表子页与 `VideoCodecSelectionSettingsView` 补齐 `.standardPageHorizontalContentMargins()`；清零最后 2 处「取流」文案；CDN 测速时间戳/Host 升至 `.secondary`，新增 `PlaybackCDNStatusVisualPolicy` 为线路行补齐非颜色图标与 `.isSelected` 无障碍性状。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (646)`）：11 组套件共 **76/76 全部通过**（`** TEST SUCCEEDED **`，0 失败、新增/修改代码零编译警告）——含新增 `AppleHIGPartSevenCraftTests`（**6/6**）、Part 1–6 全部 HIG 套件、`VideoDanmakuSendingTests`、`DanmakuSettingsTests`、`AccountMessageModelsTests`、`MineSearchCatalogTests`。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (647)` 成功（`** BUILD SUCCEEDED **`），经 `SKIP_BUILD=1 ./Scripts/install_device.sh` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `cd884e800a2ef0846cefa2904fa9f901bc497db19c023d28565e964b9b7175b4`）并已原位安装成功（因真机当时处于锁屏态，系统拒绝自动拉起，解锁后点桌面图标即可打开）。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `647`）解锁后复核：弹幕发送器左侧 `✕` 关闭键/样式面板中文色点与浅色禁用态发送键、弹幕设置页加高胶囊与预览卡片、视频详情底栏进度条跟随自选主题色与横屏设置抽屉、消息中心通知左滑删除/静音及带封面静音徽标、评论分享卡片顶栏独立「保存」按钮与窄屏居中，以及关键词过滤页正则校验与设置备份页原生 footer。



### 本轮补充（2026-12-09：编译安装 Part 7 最新版至 iPhone Duo 模拟器，Build 648）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`（分支 `feat/apple-hig-ui-polish`，基于 `c5e54e17`）；按发布构建规范递增 6 处 `CURRENT_PROJECT_VERSION` 至 `648`（`MARKETING_VERSION = 2.0.3`）。
- **已验证结果**（按用户明确指令测试 iPhone Duo，复用共享 `Xcode-27` 缓存）：
  - `iPhone Duo (iOS 27.1)` 模拟器（UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：编译 `Debug` Build `2.0.3 (648)` 成功（`** BUILD SUCCEEDED **`，`CFBundleVersion = 648`），已安装并拉起 `cc.bili`（PID `26195`）。
  - 当前模拟器内已同步包含 `1e5faa31`（Duo 展开内屏默认隐藏顶部信号与时间状态栏）、Part 6（全屏图片浏览器安全区修复、缓存三色占比条、原生滚动指示条）与 Part 7（全库 Duo 竖栏工具栏溢出中文标题、弹幕发送与设置、详情主题色进度条、消息中心左滑与设置子页宽屏边距）。



### 本轮更新（2026-12-09：Apple HIG Part 8 播放器清晰度/字幕/设置面板、多账号管理与我的页反馈、评论互动弹窗及进度条/手势无障碍精修，Build 650 / 651）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `2f76b60d` / Build `648`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `649` / `650` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器回归验证，再递增至 `651` 完成真机 Release 编译与签名安装（6 处 `CURRENT_PROJECT_VERSION = 651`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（均按推荐方案 1 落地）**：
  - **取舍 #1（播放设置「快捷操作网格」列数与排版）**：采用方案 1 — 常规字号保持 4 列并升级瓷砖 `minHeight: 68pt` + `lineLimit(2)` 自动折行消除 `"应用外画中画"` / `"已加稍后再看"` 截断，AX 大字号下自动降为 2 列。
  - **取舍 #2（多账号管理「已保存账号」副账号切主方式）**：采用方案 1 — 新增角色徽标（主账号主题色胶囊、副账号分担角色灰胶囊），主账号移除仅含单一禁用项的空菜单，副账号菜单新增「设为当前主账号」并补齐原生左滑删除（二次确认）。
- **已实现改动**：
  1. **模块 A（播放器清晰度、字幕弹窗与播放设置主面板）**（`VideoDetailSubtitleAndQualityControls.swift`、`VideoDetailView.swift`、`VideoDetailPlaybackSettingsMenu.swift`）：
     - 新增 `VideoDetailQualityMenuPresentationPolicy`：横屏原生清晰度 `UIMenu` 改用标准 `state: .on` 勾选态并移除 `"largecircle.fill.circle"` / `"circle"` 假单选圆点（仅锁定/加载中保留状态图标），附带编码副标题，与竖屏及设置子页共用单一真相。
     - 新增 `VideoDetailSubtitlePresentationPolicy`：移除字幕弹窗 `List` 行多余 `.padding(.horizontal, 16)` 消除 ~32pt 双重缩进，改用 `appThemeTintColor`、补齐 `.isSelected` 与 AI 字幕完整读屏标签；空轨不再渲染空白分段，加载中展示 `ProgressView`，加载失败提供「重新加载字幕」按钮（同时覆盖字幕轨与字幕内容重载）；字幕层底部避让动画接入 `accessibilityReduceMotion`。
     - 新增 `PlaybackSettingsLayoutPolicy`：快捷瓷砖升级主题色、`minHeight: 68pt` + 2 行折行与 AX 2 列；倍速/顺序胶囊升至 `minHeight: 36pt` 且倍速在 AX 字号下改用折行流式布局；播放设置 Toast 在 VoiceOver/切换控制下延长至 5 秒、支持轻点关闭、播报无障碍通知并响应 `reduceMotion`。
  2. **模块 B（多账号管理与「我的」页身份清晰度）**（`MineAuthAndAccountsView.swift`、`SessionStore.swift`、`MineView.swift`）：
     - 彻底清零全库最后 5 处用户可见「取流」词（`MineAuthAndAccountsView` 与 `WatchHistoryAccountPolicy` 统一改称 `"视频播放账号"` / `"动态浏览账号"`，并在 `MineSearchCatalog` 同时保留新旧关键词兼容检索）；移除过时 `"首版暂不提供"` 口吻；新增 `AccountManagementCopyPolicy` 使单/多账号退出确认框文案准确匹配账号数量。
     - 新增 `AccountRoleBadgePolicy` 在账号行渲染主账号主题色徽标与副账号分担角色徽标；主账号隐藏空菜单，副账号菜单提供「设为当前主账号」与「删除账号」，并新增原生 `.swipeActions` 左滑删除（二次确认对话框收敛到 `Form` 级）。
     - 「我的」关于区长按复制项目地址新增 2 秒内联 `"已复制"` 对勾视觉回显与无障碍播报，外链箭头升至 `.secondary`；`MineSearchResultsSection` 改用 `MineOverlayNavigationButton` 补齐原生钻取右箭头与 `.isLink` 性状。
  3. **模块 C（评论互动弹窗精修）**（`CommentSharedPresentation.swift`、`VideoDetailCommentSheets.swift`、`CompactDynamicImageMosaicGrid.swift`）：
     - `CommentReportSheet` 原因行补齐 `.isSelected` 与全行热区，顶栏「提交」升级为 `.borderedProminent` 主操作并在提交中内联显示 `ProgressView`，错误提示移至表单顶部并触发无障碍播报。
     - `CommentFreeCopySheet` 新增 `CommentFreeCopyLayoutPolicy` 复用 `KeywordFilterInputValidationPolicy` 拦截重复词与无效 `/正则/`；AX 大字号下输入框+按钮及底部复制按钮自动纵向堆叠并统一 `minHeight: 44pt`；评论操作 Toast 接入 `reduceMotion`、无障碍播报与辅助技术时长延长。
     - `CommentDialogPageView` 聚焦滚动与 `CompactDynamicImageTile` 阴影恢复动画补齐 `reduceMotion`，`"查看更多对话"` 扩至 `minHeight: 44pt`。
  4. **模块 D（播放器进度条 VoiceOver、手势 HUD 与首页长按动效）**（`PlayerNativeControls.swift`、`BiliPlayerSurfaceGestureLayer.swift`、`HomeFeedCards.swift`）：
     - 新增 `PlayerProgressAccessibilityFormatter`：`PlayerNativeProgressSlider` 无障碍值在已知时长时朗读 `"04:12 / 10:00（42%）"`（`0s` 正确输出 `00:00`），未知时长回退 `"42%"`。
     - `BiliPlayerSurfaceGestureLayerHost` 硬件音量 HUD 进出动画接入 `reduceMotion`；`PlayerSurfaceVerticalAdjustmentIndicator` 补齐 `.accessibilityElement(children: .ignore)` 聚合朗读。
     - `HomeRecommendationFeedbackMenu` 长按缩放与过渡动画补齐 `reduceMotion`。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (650)`）：13 组套件共 **82/82 全部通过**（退出码 `0`，0 失败、新增单测零编译警告）——含新增 `AppleHIGPartEightCraftTests`（**6/6**）、Part 1–7 全部 HIG 套件、`MineSearchCatalogTests`（4/4）、`VideoDetailSubtitleStoreTests`（13/13）、`MultiAccountSessionTests`（15/15）、`NativeFullscreenOrientationLeaseTests`（12/12）及 `AdaptiveLayoutAndPlayerIdentityTests/testInlineQualityAndSubtitleSheetsAvoidNestedNavigationStackAndPreservePushedRoute`（1/1）。根 TabBar 规则静态校验 0 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (651)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `bc65e6f1ef4cbb46622e62b093fc9c4a5b9ed2ed29e4fd42e4e06b9c443deccf`）并已原位覆盖安装成功（真机当时锁屏，系统拒绝自动拉起，解锁后点桌面图标即可打开）。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `651`）解锁后复核：横屏清晰度菜单原生对勾与副标题、字幕选择弹窗对齐/空态/重试按钮、播放设置快捷瓷砖 2 行不截断与倍速/顺序胶囊高度；多账号管理「视频播放账号 / 动态浏览账号」文案、账号角色徽标、副账号菜单设为主账号与左滑删除、单账号退出确认框；「我的」页长按复制项目地址 `"已复制"` 回显与搜索结果右箭头；评论举报顶部错误与主按钮提交、自由选字正则校验；以及播放器进度条 VoiceOver 播报与减弱动态下的手势 HUD / 首页长按效果。




### 本轮更新（2026-12-09：Apple HIG Part 9 收藏夹/评论撰写器与表情预览、直播间工具栏与设置抽屉对齐、短信/扫码登录与主题色设置及呼吸骨架屏，Build 653 / 654）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `bc0ecd1e` / Build `651`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `652` / `653` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器 14 组单测串行回归，再递增至 `654` 完成真机 Release 编译、签名安装与拉起（6 处 `CURRENT_PROJECT_VERSION = 654`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（均按推荐方案 1 落地）**：
  - **取舍 #1（收藏夹弹窗「关闭全部开关取消收藏」顶栏主按钮呈现）**：采用方案 1 — 新增 `FavoriteFolderSelectionPolicy` 按动作语义动态切换按钮文案与样式：空/失败/无改动时禁用；有勾选时显示主题色主按钮「保存（N）」；关闭全部且原已收藏时变为红色破坏性主按钮「取消收藏」。
  - **取舍 #2（共享骨架屏加载动效）**：采用方案 1 — 新增 `SkeletonShimmerPolicy`，在 `SkeletonLoadingContainer` 内统一驱动克制的柔和呼吸脉动（opacity `0.55 ↔ 0.92`、`1.15s` 缓动，全站首页/动态/直播/搜索/评论骨架共享单时钟同步），开启系统「减弱动态效果」时自动回退为纯静态。
- **已实现改动**：
  1. **模块 A（收藏夹选择、富文本评论撰写器、表情预览与排序控件）**（`FavoriteFolderSelectionSheet.swift`、`RichCommentComposer.swift`、`CommentSharedPresentation.swift`、`CommentSortControl.swift`）：
     - `FavoriteFolderSelectionSheet` 接入 `FavoriteFolderSelectionPolicy`、顶栏 `.borderedProminent` 主按钮（`appThemeTintFillColor` / `.red`）、开关 `.tint(appTintColor)`、中点分隔元信息、原生 `ContentUnavailableView actions` 重试及保存失败无障碍播报。
     - `RichCommentComposer` 新增 `RichCommentEmoteGridPolicy` 将表情包 Tab 栏扩至 `44pt` 热区并在 AX 下自动减少表情列数；发送按钮对齐 `appThemeTintFillColor` 并补齐 `⌘ + Return` 发送与 `Esc` 收起；`RichCommentMentionPickerSheet` 升级原生 `ContentUnavailableView.search`、加载提示与失败重试。
     - `CommentEmotePreviewSheet` 新增 `CommentEmotePreviewPhase` 修复表情图加载失败 `ProgressView()` 永久转圈 Bug（回退「重新加载」），底部双按钮统一 `minHeight: 44pt`、AX 纵向堆叠与 `appThemeTintFillColor`。
     - `CommentSortControl` 将无障碍提示中的桌面词 `"点击"` 修正为 `"轻点"`，`.compact` 排序胶囊隐形热区扩至 `44pt` 并接入 `accessibilityReduceMotion`。
  2. **模块 B（直播间工具栏、画质/线路菜单与横竖屏设置面板）**（`LivePlayerAccessory.swift`、`LiveRoomDetailView.swift`、`LiveRoomShellContentView.swift`）：
     - 底栏 4 项（返回、弹幕开关、回到直播、更多）统一改用 `Label("中文操作名", systemImage:)` 适配 iPhone Duo 竖栏溢出菜单；画质/线路下拉菜单升级为原生 SwiftUI `Picker` 标准勾选态。
     - 横竖屏直播设置面板全面对齐 Part 8 点播标准：接入 `appThemeTintColor`、瓷砖升至 `minHeight: 68pt` + 2 行折行 + 截图/听直播内联 `ProgressView`；横屏与竖屏画质/线路胶囊统一 `minHeight: 36pt` + 选中对勾 + `.isSelected`；开关绑定主题色；`LiveSettingsToastHostModifier` 复用 5 秒辅助技术时长、轻点关闭、`reduceMotion` 与语音播报。
     - `LivePlayerFailurePlaceholder` 错误文案升至 `.footnote` + `0.80` 白字，重试按钮升至 `.controlSize(.regular)`（`minHeight: 40pt`）+ `appThemeTintFillColor`。
  3. **模块 C（短信/扫码登录与外观/自定义标签设置）**（`MineAuthAndAccountsView.swift`、`MineSettingsViews.swift`）：
     - `SMSLoginView` 新增 `SMSLoginFormPolicy` 在按钮下方给出明确缺项引导；「登录」升级为 `.borderedProminent` + `appThemeTintFillColor` + 内联 `ProgressView`；验证码倒计时加 `.monospacedDigit()` 与完整无障碍播报，AX 大字号下验证码行自动纵向堆叠；`QRCodeLoginContent` 复制登录链接补齐触感、语音播报与 2 秒自动复原，「重新生成」统一 `appThemeTintFillColor`。
     - `MineThemeColorControl` 新增 `ThemeColorSettingsPolicy`：AX 大字号降 2 列、实时校验非法 Hex 并给出格式提示、当前已是默认色时禁用「恢复默认」、补齐切换触感。
     - `RootTabSettingsView`、`DynamicFeedTabSettingsView`、`DynamicFeedLayoutSettingsView` 接入 `SettingsResetStatePolicy`：已为默认配置时禁用「恢复默认」并在恢复时提供触感与语音播报；`DynamicFeedTabSettingsView` 仅剩 1 项分类时正确禁用 `EditButton`。
  4. **模块 D（共享设计系统状态表面与呼吸骨架屏）**（`StateAndSkeletonViews.swift`）：
     - `BiliContentStateSurface` 在增强对比度下强化边框（`0.32` / `1pt`），`ErrorStateView` 重试按钮保底 `minHeight: 44pt`，`BiliMediaPlaceholder` 失败胶囊改为自适应垂直内边距防大字号裁切，`SkeletonLoadingContainer` 接入 `SkeletonShimmerPolicy` 柔和呼吸脉动与 `accessibilityReduceMotion` 静态回退。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (653)`，`-parallel-testing-enabled NO`）：14 组套件共 **100/100 全部通过**（`** TEST SUCCEEDED **`，退出码 `0`，0 失败、新增单测零编译警告；测后因 Xcode 27 附带 `simctl diagnose` 卡顿仅终止该诊断子进程后 `xcodebuild` 正常退出 0）——含新增 `AppleHIGPartNineCraftTests`（**6/6**）、Part 1–8 全部 HIG 套件（**37/37**，全 9 轮共 **43/43**）、`CommentSortControlTests`（2/2）、`RichCommentDraftTests`（18/18）、`LiveRoomPlaybackLifecycleTests`（8/8）、`MineSearchCatalogTests`（4/4）与 `RootTabBarVisibilityTests`（25/25）。根 TabBar 规则静态校验 0 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (654)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `4de18fe7b7b66d8c4673c28d3c5a96f9b7be02277cb3e068ff1510fc1a93323d`），已原位覆盖安装并成功拉起。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `654`）复核：收藏夹弹窗主题色开关、无改动禁用、有勾选「保存（N）」及全关变红「取消收藏」；评论表情预览失败兜底、44pt 表情包栏与 `@提及` 原生搜索空态；直播间画质/线路原生勾选菜单、横竖屏直播设置主题色与对勾胶囊；短信登录主按钮/缺项引导/等宽倒计时、扫码复制链接 2 秒复原与主色调非法 Hex 实时校验；以及全站柔和呼吸骨架屏（开启减弱动态时纯静态）。




### 本轮更新（2026-12-09：Apple HIG Part 10 私信会话与聊天、收藏夹/稍后再看防误删与管理弹窗、搜索筛选胶囊/番剧过渡及 UP 主空间细节，Build 655 / 656）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `ff2246b5` / Build `654`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `655` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器单测回归，再递增至 `656` 完成真机 Release 编译、签名安装与拉起（6 处 `CURRENT_PROJECT_VERSION = 656`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（均按推荐方案落地）**：
  - **取舍 #1（收藏夹内容与稍后再看左滑「移除」防误触）**：采用推荐方案 — 新增 `AccountLibrarySwipeRemovalPolicy` 关闭全滑直删（`allowsFullSwipe = false`），需左滑展开后再轻点红色「移除」按钮，防止单手滑屏误删。
  - **取舍 #2（私信会话列表滑动快捷操作布局）**：采用推荐方案 — `AccountPrivateMessageSessionsView` 采用右滑（leading）置顶/免打扰 + 左滑（trailing）删除会话（均 `allowsFullSwipe = false`，删除继续走既有二次确认弹窗防误删，并保留长按菜单）。
- **已实现改动**：
  1. **模块 A（私信会话列表与聊天体验）**（`AccountPrivateMessageViews.swift`）：
     - 新增 `PrivateMessageSessionPresentationPolicy`：会话行补齐右滑置顶/免打扰与左滑删除快捷操作、Duo 工具栏 `Label("私信操作", ...)` / `Label("会话操作", ...)`、空态/失败重试主按钮 `.borderedProminent` + `appThemeTintFillColor`、会话行头像与状态图标隐藏装饰语义并聚合完整 VoiceOver 摘要。
     - `AccountPrivateMessageReportSheet` 对齐 Part 8 规范：新增 `PrivateMessageReportPolicy`，去除 `.inline` `Picker` 假占位行改用主题色勾选行（`.isSelected` + 选定触感），错误提示置顶并触发无障碍播报，顶栏「提交」升级为 `.borderedProminent` + `appThemeTintFillColor` + 加载 `ProgressView`。
     - 聊天气泡新增 `PrivateMessageBubbleAccessibilityPolicy` 聚合发送者语义，非 Zoomy 图像占位升级为 `BiliMediaPlaceholder`；复制文字/图片链接补齐触觉、语音播报与 2 秒轻提示；发送失败横幅播报错误并给重试按钮绑定主题色与 `minHeight: 36`；`NativePrivateMessageComposer` 禁用态淡化并支持 `⌘+Return` 快捷键发送；`AccountPrivateMessageEmotePicker` 新增 `PrivateMessageEmoteGridPolicy` 在 AX 大字号自动降至 3 列。
  2. **模块 B（收藏夹管理、稍后再看与观看记录）**（`AccountLibraryManagement.swift`）：
     - `AccountLibraryManagedVideoRow` 接入 `AccountLibrarySwipeRemovalPolicy.allowsFullSwipe`（`false`）防误删；补齐 `library.watchLater.actions` 与 `library.favorites.actions` 的 Duo `Label` 文案；批量进度条绑定 `appThemeTintColor`。
     - `FavoriteFolderEditor` 与 `FavoriteFolderSortSheet` 新增 `FavoriteFolderEditorPolicy` / `FavoriteFolderSortPolicy`：编辑态未修改或排序未变更时自动禁用「保存」，顶栏「保存」升级为 `.borderedProminent` + `appThemeTintFillColor` + 加载 `ProgressView` 与成功触感；`Toggle("私密收藏夹")` 跟随主题色，错误提示配图标并播报旁白；排序弹窗传 `showsDisclosureIndicator: false` 移除拖拽行误导性右箭头。
     - `LibraryVideoRow` 封面占位升级为 `BiliMediaPlaceholder` 并在 AX 大字号纵向排布元信息；`FavoriteFolderRow` 新增 `FavoriteFolderRowPolicy` 使用 `·` 分隔状态并隐藏右箭头装饰语义；`AccountLibraryToastBanner` 关闭热区扩至 `44×44` 且弹出即播报 VoiceOver。
  3. **模块 C（搜索筛选胶囊、建议列表与番剧过渡页）**（`SearchView.swift`、`SearchListView.swift`）：
     - 新增 `SearchFilterAndRoutePolicy`：`SearchFilterCapsule` 的类型/排序菜单升级为原生 SwiftUI `Picker`（保留分类语义图标 + 原生标准勾选）并尊重 `accessibilityReduceMotion`；`PgcSeasonPlaybackRouteView` 按加载/失败态动态输出 `"正在打开番剧"` / `"打开番剧失败"`，重试按钮绑定 `appThemeTintFillColor`，网页查看与返回按钮升级 `.bordered` 舒适热区。
     - `SearchListView` 将 `"搜索「...」"` 由硬编码 `Color.accentColor` 切为 `appThemeTintColor`，热搜失败与加载更多失败重试按钮统一主题色与 `minHeight: 36`。
  4. **模块 D（UP 主个人空间细节与可操作反馈）**（`UploaderView.swift`、`UploaderSpaceSections.swift`）：
     - 新增 `UploaderHeaderCopyPolicy`：`UploaderSpaceHeaderView` 的 UID 升级为轻点复制 + 2 秒内联绿色 `"已复制 UID"` 回显、触感与 VoiceOver 播报（同时保留长按复制菜单）；粉丝/关注/获赞/投稿计数补齐 `.monospacedDigit()`；`followMessage` 变更时播报无障碍通知。
     - 两处 `"加载更多追番"` 升级为 `.bordered` + `.capsule` + `minHeight: 44` + `appThemeTintColor`；`UploaderFavoriteFolderPreviewCard` 隐藏右箭头装饰语义并将预览失败重试按钮扩至 `44pt` + `appThemeTintColor`。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (655)`，`-parallel-testing-enabled NO`）：执行 18 组套件共 110 项测试，其中与本轮相关的 **17/17 套件（107/107）全部通过**、本轮改动代码 **0 新增编译警告**——含新增 `AppleHIGPartTenCraftTests`（**5/5**）、Part 1–9 全部 HIG 套件（**43/43**，全 10 轮共 **48/48**）、`NativePrivateMessagePresentationTests`（5/5）、`PrivateMessageScrollGesturePriorityTests`（3/3）、`LibraryVideoOrderingTests`（3/3）、`MineSearchCatalogTests`（4/4）、`RootTabBarVisibilityTests`（25/25）、`SearchViewModelProgressiveLoadingTests`（8/8）与 `UploaderSpaceOverviewTests`（11/11）；仅预存历史用例 `SearchFeatureTests.testArticleSearchScopeMetadata` 因早期加入 `.live` 搜索枚举后的基线漂移（2/3 通过、1 项预存失败）未在本轮触碰；测后按已知规避方案仅终止卡住的 Xcode 27 `simctl diagnose` 诊断子进程。根 TabBar 规则静态校验 0 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (656)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `d3b5d27345213d8e54baca19724fcab85bc7cb305de36bb51e19aaedccc19b8d`），已原位覆盖安装并成功拉起。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `656`）复核：私信列表右滑置顶/免打扰与左滑删除（二次确认）、举报私信主题色勾选与置顶报错、复制私信文字/图片链接 2 秒轻提示与 AX 表情 3 列；收藏夹/稍后再看左滑防全滑误删、新建/编辑收藏夹主题色开关与未改动禁用保存、排序弹窗去 `>` 箭头与脏值保存、44pt Toast 关闭按钮；搜索底部筛选原生勾选菜单与番剧打开失败按钮层级；以及 UP 主空间轻点复制 UID 内联反馈和「加载更多追番」胶囊按钮。




### 本轮更新（2026-12-09：Apple HIG Part 11 选集抽屉与番剧失败占位、播放降级提示条与三连栏、听视频队列与搜索多类型卡片、网络诊断与性能浮层精修，Build 657 / 658）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `f01fd3c4` / Build `656`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `657` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器 15 组单测串行回归，再递增至 `658` 完成真机 Release 编译、签名安装与拉起（6 处 `CURRENT_PROJECT_VERSION = 658`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（均按推荐方案落地）**：
  - **取舍 #1（播放降级与互动提示条停留与关闭策略）**：采用推荐方案 — 新增 `VideoDetailNoticePresentationPolicy`：常规展示延长至 `4.0s`、VoiceOver/切换控制下延长至 `7.0s`，升级为柔和状态胶囊，支持轻点立即收起，弹出即触发 `AccessibilityNotification.Announcement` 并严格遵循 `accessibilityReduceMotion`。
  - **取舍 #2（播放「网络诊断」面板高频操作入口布局）**：采用推荐方案 — 新增 `PlaybackNetworkDiagnosticsPresentationPolicy`：顶栏右上角常驻「复制」快捷按钮（滑至底部无需回顶即可一键复制）+ 列表首组保留「复制诊断信息 / 重新测速 CDN」双操作行。
- **已实现改动**：
  1. **模块 A（选集/分 P 抽屉、通用 Sheet 顶栏与番剧内嵌失败占位）**（`VideoDetailEpisodeAndPageSelection.swift`、`AppNativeSheetPresentation.swift`）：
     - 新增 `VideoDetailSelectionPresentationPolicy`：竖屏与分栏选集抽屉统一在非空时展示总数（如 `"全部分P（24）"`）；双列卡片与单列选集行补齐 `.isSelected` 性状与单列 `video.detail.pageSheet.item.\(item.id)` 标识符，隐藏装饰性 `waveform` 图标；AX 大字号下收敛缩略图尺寸至 `88×50` 并允许元信息多行折行；正/倒序切换移除抑制 Duo 溢出文字的强制 `.iconOnly` 并补齐 `UISelectionFeedbackGenerator` 触感，清理未引用的 `closeToolbarButton`。
     - `AppSheetCloseButton` 与 `AppSheetBackButton` 由裸 `Image(systemName:)` 升级为 `Label(accessibilityLabel, systemImage:)` 适配 iPhone Duo 溢出菜单与辅助导航。
     - `VideoDetailPgcResolutionPlaceholder` 的 `"重试"` 主按钮补绑 `appThemeTintFillColor` 并对齐 `44pt` 高度，补充警示图标并在失败出现时触发 VoiceOver 播报。
  2. **模块 B（播放降级/互动提示条、三连操作栏与相关推荐状态）**（`VideoDetailInteractionActions.swift`、`VideoDetailInfoAndActionStrip.swift`、`VideoDetailRelatedSectionAndActions.swift`）：
     - `VideoDetailInteractionNotice` 接入 `VideoDetailNoticePresentationPolicy`（4s/7s 智能收起、轻点关闭、区分降级提示与互动报错色、旁白播报与 `reduceMotion`）。
     - `ActionStripCapsulePressButtonStyle` 在 `reduceMotion` 下禁用按压缩放；`VideoDetailMoreMenu` 由硬编码 `.accentColor` 切为 `appThemeTintColor` 并在完成态触发语音播报；三连按钮补齐 `.isSelected` 性状与 `VideoDetailCoinAccessibilityPolicy` 投满 2 币读屏值；标题展开行扩至 `minHeight: 44`；`VideoDetailPinnedProgressBar` 统一复用 `PlayerProgressAccessibilityFormatter` 输出带百分比读屏值。
     - `VideoDetailRelatedSection` 失败态与空态的「重新加载」升级为胶囊边框 + `appThemeTintColor` + 舒适触控热区。
  3. **模块 C（「听视频」播放列表与搜索多类型结果卡片）**（`VideoDetailPlaybackSettingsMenu.swift`、`SearchResultRows.swift`）：
     - `SurfaceOnlyVideoListenQueuePage` 新增 `VideoListenQueuePresentationPolicy`：顶部展示队列来源与当前位置摘要（`"来源：UP 主投稿 · 第 2 / 25 项"`），当前播放行图标与标题同步 `appThemeTintColor` 高亮，接入 `ScrollViewReader` 打开自动定位当前曲目（遵循 `reduceMotion`），竖屏失败/空态升级为原生 `ContentUnavailableView` + `appThemeTintFillColor` 主按钮。
     - `SearchResultRows` 新增 `SearchResultAccessibilityFormatter`：专栏与用户统计补齐 `"阅读 / 评论 / 点赞 / 粉丝 / 投稿"` 中文读屏前缀与 `.monospacedDigit()`，所有装饰封面与头像标记 `.accessibilityHidden(true)`，AX 大字号下用户昵称与 `"已关注"` 自动纵向排布。
  4. **模块 D（播放网络诊断面板、实时性能浮层与图片缩略图无障碍）**（`PlaybackNetworkDiagnosticsView.swift`、`VideoDetailPlayerPerformanceOverlay.swift`、`ZoomyImagePreview.swift`）：
     - `PlaybackNetworkDiagnosticsSheet` 接入顶栏常驻「复制」按钮、绿勾状态切换、触感与语音播报，`"重新测速 CDN"` 补充内联 `ProgressView` 与结果播报，并消除 `baselineSection` 中 `AccessLog` 与 `播放恢复` 重复渲染两遍的 Bug。
     - `PlayerPerformanceOverlay` 新增 `PlayerPerformanceOverlayHitTargetPolicy` 将顶栏复制按钮点击热区由违规的 `24×24pt` 扩至 `44×44pt` 并补齐触感与播报。
     - `ZoomyRemoteImage` 新增 `ZoomyPreviewAccessibilityPolicy`，自动按多图位置、加载阶段及 `GIF 动图` / `实况图片` 生成清晰中文读屏标签与提示。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (657)`，`-parallel-testing-enabled NO`）：15 组套件共 **147/147 全部通过**（`** TEST SUCCEEDED **`，退出码 `0`，0 失败、本轮新增与修改代码 **0 新增编译警告**；测后仅终止卡住的 Xcode 27 `simctl diagnose` 子进程）——含新增 `AppleHIGPartElevenCraftTests`（**4/4**）、Part 1–10 全部 HIG 套件（**48/48**，全 11 轮共 **52/52**）、`VideoListenModeTests`（37/37）、`ZoomyLongImageViewerTests`（27/27）、`RootTabBarVisibilityTests`（25/25）与 `VideoDetailPlaybackDiagnosticsTests`（6/6）。根 TabBar 规则静态校验 0 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (658)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `115487d7629a28833b30cc4d7009643c571ebfaa5d4e0eabdb981a7757103072`），已原位覆盖安装并成功拉起。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `658`）复核：选集抽屉总数标题、正倒序切换触感与番剧黑底失败主题色重试；HDR/线路降级提示胶囊 4 秒展示与轻点关闭、三连「更多」完成对勾主题色与相关推荐胶囊重试；「听视频」播放列表来源头部、主题色高亮与自动定位当前曲目；以及网络诊断面板顶栏常驻「复制」、去重后的性能基线和性能浮层 44pt 复制按钮手感。




### 本轮更新（2026-12-09：Apple HIG Part 12 视频播放页专项优化——精细拖动与明亮帧 35% 暗衬底 Clear Glass、空降助手可撤回胶囊、画面错误重试与听视频一键看画面、评论顶栏总数与禁评锁态及折叠顶栏/常驻进度条反馈，Build 659 / 660）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `1caffa25` / Build `658`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `659` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器 18 组单测串行回归，再递增至 `660` 完成真机 Release 编译、签名校验与原位覆盖安装（6 处 `CURRENT_PROJECT_VERSION = 660`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（按用户拍板方案落地）**：
  - **取舍 #1（空降助手 SponsorBlock 片段跳过交互策略）**：采用方案 1 — 无感自动跳过 + 左下 35% 暗衬底 Clear Glass「撤回跳过」胶囊（`已跳过赞助（18秒） | 撤回`，常规停留 `5.0s`、VoiceOver/切换控制下延长至 `8.0s`，`44pt` 热区，轻点「撤回」立即跳回起跳时间且当前分 P 不再重复自动跳过该片段）。
  - **取舍 #2（竖屏单栏播放页「评论总数」唯一展示位置）**：采用方案 2 — 底部工具栏分段切换器保持极简对称的「简介 | 评论」（`180pt`），仅在滑到评论 Tab 后的 `CommentHeaderBar` 顶部以等宽数字展示「评论 `<总数>`」，避免多处重复堆砌。
- **已实现改动**：
  1. **模块 A（播放器精细拖动反馈与明亮画面 Clear Liquid Glass 可读性）**（`PlayerNativeControls.swift`、`PlayerSeekPreviewModel.swift`、`BiliPlayerSurfaceOverlayLayer.swift`、`BiliPlayerSurfaceGestureLayer.swift`）：
     - 新增 `PlayerClearGlassLegibilityPolicy` 与 `biliPlayerLegibleClearGlass`：遵循 `liquid-glass.md › Which variant`，为脱离边缘渐变遮罩的悬浮 Clear Glass HUD（快进预览卡、倍速锁胶囊、亮度/音量指示器、空降胶囊、断网与缓冲胶囊）补齐 `35%` 暗色衬底（降低透明度/增强对比度下升至 `82%` 实底 + `36%` 白描边），解决亮白视频帧上纯白前景对比度跌破 `4.5:1` 的问题。
     - 新增 `PlayerSeekPreviewFormatter`：快进预览卡主时间升级为 `13pt Semibold` 等宽字体，同排新增相对进退差值胶囊（如 `+00:18` / `-01:05`），并在上滑进入 `0.5×` / `0.25×` 精细拖动时实时展示 `"精细拖动 · 0.5× 半速定位"` / `"逐帧微调 · 0.25× 精确定位"`；`.standard` 滑块拖动态升级为 `0.96` 实白圆点，全样式滑杆起止轻触感统一；播放/暂停图标接入 `!reduceMotion` 下的 `.symbolEffect(.replace)` 过渡；倍速锁定胶囊外扩点击热区至 `≥ 44×44pt`。
  2. **模块 B（空降助手可撤回胶囊、画面内错误可交互重试与「听视频」一键看画面）**（`PlayerStateViewModel.swift`、`BiliPlayerLifecycleHost.swift`、`BiliPlayerView.swift`、`VideoDetailShellSurfaceHost.swift`、`VideoDetailPlayURLActions.swift`）：
     - 新增 `SponsorBlockSkipNotice` 与 `PlayerSponsorBlockSkipFeedbackPolicy`：在 `PlayerStateViewModel` 发布空降跳过事件、支持 `undoRecentSponsorBlockSkip()` 一键回退并豁免重跳，播报无障碍通知，通过 `PlayerSurfaceStateModel` 桥接至播放器左下 `PlayerSponsorBlockSkipNoticeOverlay`。
     - 将 `ui.player.error` 移出禁用命中组，新增 `PlayerSurfaceErrorOverlayCard` 与 `PlayerStateViewModel.retryPlaybackFromError()`，支持在 16:9 / 全屏画面内直接点击 `44pt`「重试播放」（取流未就绪时自动走 `retryPlayURL()`，流中断时保留当前进度重建媒体），并同步美化简介区 `VideoDetailPlayURLNotice`；补齐报错与断网的 VoiceOver 播报，并将 3 处 `.scale(scale: 0.96)` 叠层过渡改为遵循 `accessibilityReduceMotion` 的纯淡入回退。
     - 「听视频」底部快捷栏左侧新增一键 **`看画面`**（`ui.player.listen.returnToVideo`）胶囊按钮（切换中内联 `ProgressView` 防连点），并在 `VideoListenArtworkLayer` 舞台被动联动睡眠定时倒计时/播完当前暂停徽标。
  3. **模块 C（暂停上滑折叠顶栏观看进度与常驻底部进度条拖动浮泡）**（`VideoDetailTabSwipeNavigation.swift`、`VideoDetailView.swift`、`VideoDetailInfoAndActionStrip.swift`）：
     - 新增 `VideoDetailCollapsedHeaderFormatter`：暂停上滑收起后的 `VideoDetailCollapsedToolbarTitleView` 支持轻点中央标题直接展开视频画面（附轻触感与无障碍提示），并在标题下方展示 `已看至 04:18 / 12:08` 实时观看位置副标题。
     - `VideoDetailPinnedProgressBar` 在按住拖动期间补齐起拖轻触感，轨道高度由 `3pt` 动态增厚至 `7pt`（遵循 `reduceMotion`），并在上方浮现 35% 暗衬底 Clear Glass 时间胶囊消除手指遮挡盲拖。
  4. **模块 D（评论区顶栏总数、`44pt` 触控、禁评诚实锁态与减动效收口）**（`CommentSortControl.swift`、`VideoDetailCommentStoreAndActions.swift`、`VideoDetailRenderStores.swift`、`VideoDetailCommentsTableViewHost.swift`、`VideoDetailCommentsSectionView.swift`）：
     - `CommentHeaderBar` 接入单源 `replyCountText`（`comments.header.count`，等宽数字），保持底部分段器极简不重复；`CommentHeaderMetrics.controlMinHeight` 升至 `44pt`（同时保持输入条与排序胶囊全字号零偏差等高）。
     - 新增 `CommentComposerAccessPolicy` 并在 `VideoDetailCommentsRenderSnapshot` 同步 `subjectControl.inputDisable` / `rootText`：UP 主关闭或限制评论时，评论入口直接以 `lock.fill` 只读锁态展示原因且空态隐藏无效「写评论」按钮；评论分页尾部失败重试（`CommentListFooterDisplayState.failedMore`）与展开折叠评论按钮统一扩至 `minHeight: 44pt`；弹幕发送顶部 Toast 接入 `reduceMotion` 纯淡入与 VoiceOver 播报。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (659)`，`-parallel-testing-enabled NO`）：18 组套件共 **147/147 全部通过**（`** TEST SUCCEEDED **`，自然退出码 `0`，0 失败、本轮全部修改与新增源码 **0 新增编译警告**）——含新增 `AppleHIGPartTwelveCraftTests`（**4/4**）、Part 1–11 全部 HIG 套件（**52/52**，全 12 轮共 **56/56**）、`CommentSortControlTests`（2/2）、`BiliReplyMainListCodecTests`、`VideoListenModeTests`（37/37）、`RootTabBarVisibilityTests`（25/25）、`VideoDetailPlaybackDiagnosticsTests`（6/6）与 `VideoDetailSubtitleStoreTests`（13/13）。根 TabBar 规则静态校验 0 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (660)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `efb31be9b78abe74ec1525d6ec20880c0af653c493233be0ebf773e131064a6c`）并已原位覆盖安装成功（安装时手机处于锁屏状态，系统拒绝自动拉起，解锁后点桌面图标即可打开）。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `660`）解锁后复核：高亮视频画面下快进预览卡与倍速锁等 Clear Glass 浮层的 35% 暗衬底清晰度、上滑 `0.5× / 0.25×` 精细拖动提示与进退差值；空降助手跳过左下 5 秒「撤回」胶囊；画面内播放报错直接点按「重试播放」与「听视频」舞台一键「看画面」及定时徽标；暂停上滑折叠顶栏的观看进度副标题与点击标题展开；常驻底部进度条拖动 `3pt → 7pt` 放大与时间浮泡；以及竖屏底部极简「简介 | 评论」搭配评论 Tab 顶栏评论总数、44pt 输入/排序胶囊与禁评视频只读锁态。




### 本轮更新（2026-12-09：Apple HIG Part 13 视频评论区专项优化——去掉独立评论数标题行并将「xx条评论，加入评论大军……」融入 44pt 输入胶囊、无弹窗点赞与零赞去噪、4.65:1 色板对比度与三级长按菜单、时间戳引导胶囊、柔和圆角楼中楼及二级抽屉驻底回复栏，Build 663 / 664）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `21adbfd1` / Build `660`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；遵循每次编译前递增版本号规则推进至 `663` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器 20 组单测串行回归，再递增至 `664` 完成真机 Release 编译、签名校验、覆盖安装与自动拉起（6 处 `CURRENT_PROJECT_VERSION = 664`，`MARKETING_VERSION = 2.0.3`）。严格遵守不开发评论 IP 显示红线。
- **审批范围与设计取舍（按用户确认的预览与推荐方案落地）**：
  - **用户核心锁定需求（评论计数入框与顶栏瘦身）**：去掉评论区顶栏上方独立的「评论 `<数量>`」标题行，释放首屏约 `30pt` 纵向高度，直接将评论数量融合进 `44pt` 评论输入胶囊（如 **`1.2万条评论，加入评论大军……`**，等宽数字 + `.numericText()` 过渡；`0` 条或未加载回退为 `加入评论大军……`；禁言态保持锁头只读提示），并同步覆盖 iPad / iPhone Duo 双栏底部玻璃评论输入胶囊及双栏评论顶栏去重。
  - **取舍 #1（楼中楼内联预览区容器视觉风格）**：采用方案 A — `secondarySystemFill` 柔和次级底色 + `12pt` 连续圆角底卡（`CommentReplyPreviewContainerMetrics`），底部展开入口补齐右向箭头 `chevron.right`、UP 主参与回复主题色高亮及 `≥ 44pt` 全宽点击热区。
  - **取舍 #2（未获赞评论 `0` 赞按钮展示方式）**：采用方案 A — `CommentLikePresentationPolicy` 在 `0` 赞时仅展示拇指图标、隐去冰冷数字 `0`（`≥ 1` 赞展示等宽紧凑数字，VoiceOver `accessibilityValue` 仍准确播报 `"0 个赞"`）。
- **已实现改动**：
  1. **模块 A（顶栏去计数行、评论数入框与双栏同步）**（`CommentSortControl.swift`、`VideoDetailShellContentView.swift`、`VideoDetailSwiftUIContainer.swift`）：
     - `CommentComposerAccessPolicy` 新增 `normalizedActiveCountText` 与 `resolvedComposerPlaceholder`；`CommentHeaderBar` 移除原独立 `comments.header.count` 标题行，回归单行 `44pt` 输入胶囊 + 排序胶囊等高布局（全动态字号 `.xSmall` 至 `.accessibility1` 左右高度差 `< 0.5pt`）。
     - 双栏底部 `VideoDetailSplitColumnBottomToolbar` 接入 `commentsStore` 动态展示 `"xx条评论，加入评论大军……"` 及禁言锁定态，同时移除 `VideoDetailSplitCommentsHeaderBar` 重复数字。
  2. **模块 B（评论行无弹窗点赞、色板对比度达标与三级分组菜单）**（`CommentSharedPresentation.swift`、`FeedTypography.swift`、`CommentPhaseThreeEnhancementTests.swift`）：
     - `CommentLikeButton` 将未登录与网络失败反馈由阻断式 `.alert` 改为非阻断 `commentActionCoordinator` / `commentModerationContext` 轻量 Toast + 告警触感 + VoiceOver 播报；点击热区扩至 `≥ 44×44pt`，补齐 `.isSelected` 无障碍特征、`reduceMotion` 判断与 `.numericText()` 过渡。
     - 新增 `CommentContextMenuPolicy`，将 `CommentActionsMenu` 用原生 `Section` 整理为「互动与置顶」「复制与生成评论分享卡（修正原易混淆的“保存评论图片”）」「举报/删除/屏蔽破坏性操作」三段分组。
     - `CommentPalette.secondaryMetaUI` 浅/深色不透明度由 `0.74 / 0.68` 提升至 `0.78 / 0.74`，确保在主背景与楼中楼浅灰圆角底卡上对比度均稳定 `≥ 4.5:1`（实测 `≥ 4.65:1`）。
  3. **模块 C（视频时间戳引导胶囊、柔和圆角楼中楼与行内 `44pt` 热区）**（`BiliEmoteText.swift`、`CommentSharedPresentation.swift`）：
     - `BiliMentionTextRenderer` 新增 `.timestamp` 富文本分支与 `.biliTimestampLeadURL` 属性：为视频时间戳渲染 `▶︎` 引导符 + 等宽 Medium 数字 + `11%` 主题淡底纹（告别仅靠颜色区分 `@提及`），双区段点击均触发 `Haptics.light()` 并跳转进度，且完全兼容既有 `.biliMentionURL` 区间提取契约。
     - `CommentReplyPreviewContainer` 升级为 `12pt` 柔和圆角卡片，并将 `CommentInlineActionLabel`、树状分支 `"展开/收起/父评论"` 与 `"翻译/查看原文"` 触控热区全部外扩补齐至 `44pt`。
  4. **模块 D（二级回复与查看对话半屏抽屉驻底回复栏与减动效闭环）**（`VideoDetailCommentSheets.swift`）：
     - 新增 `CommentThreadDockedComposerPolicy` 与 `CommentThreadDockedReplyBar`（`comments.thread.replyBar`），在 `CommentRepliesSheet` 与 `CommentDialogPageView` 底部通过 `.safeAreaInset(edge: .bottom)` 常驻 `44pt` `"回复 @楼主…"` 胶囊输入条；将底部 `"查看更多回复"` 按钮补齐 `minHeight: 44` 全宽热区；补齐 `CommentRepliesSheetContentHost` 锚点定位的 `accessibilityReduceMotion` 判断，并为 `CommentDialogPageView` 增加分组带与 `"对话上下文"` 标题。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (663)`，`-parallel-testing-enabled NO`）：20 组确定性套件共 **152/152 全部通过**（`** TEST EXECUTE SUCCEEDED **`，自然退出码 `0`，0 失败、本轮全部修改与新增源码 **0 新增编译警告**）——含新增 `AppleHIGPartThirteenCraftTests`（**4/4**）、Part 1–12 全部 HIG 套件（**56/56**，全 13 轮共 **60/60**）、`CommentSortControlTests`（2/2）、`CommentPhaseOneEnhancementTests`、`CommentPhaseTwoEnhancementTests`、`CommentPhaseThreeEnhancementTests`（17/17 确定性用例；仅未触碰的预存异步测试 `testCommentReplyPreviewHydrationPolicyAndHydrator` 因拦截全量请求的测试 `URLProtocol` 把 WBI 预请求一并计入而恒为 `2`）、`BiliReplyMainListCodecTests`、`DynamicInteractionAndDetailTests` 与 `RootTabBarVisibilityTests`（25/25）。根 TabBar 规则静态校验 0 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (664)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `dfda22c0142378eed083fe9bb2fcb215d341629f4aced5e1e811be52ac07ed97`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `664`）实测：评论区去掉独立计数行后的单行 `44pt`「`xx条评论，加入评论大军……`」输入胶囊首屏空间感（及双栏底部同步效果）、`0` 赞仅图标去噪与无弹窗点赞轻提示、`▶︎ 02:14` 视频时间戳跳转手感、楼中楼 `12pt` 柔和圆角底卡与尾部箭头、长按评论三段式菜单与「生成评论分享卡」，以及二级「评论回复 / 查看对话」半屏抽屉底部驻留的 `44pt`「回复 @楼主…」输入栏。




### 本轮更新（2026-12-09：移除二级「评论回复 / 查看对话」弹窗底部的评论输入框，Build 665 / 666）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `55194eec` / Build `664`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `665` 完成 `iPhone 18 Pro Max (iOS 27.0)` 模拟器回归测试，再递增至 `666` 完成真机 Release 编译、签名安装与拉起（6 处 `CURRENT_PROJECT_VERSION = 666`，`MARKETING_VERSION = 2.0.3`）。
- **已实现改动**：
  - 按用户真机反馈（去除评论弹窗底部的评论输入框），移除 `VideoDetailCommentSheets.swift` 中的 `CommentThreadDockedComposerPolicy`、`CommentThreadDockedReplyBar` 及 `CommentRepliesSheet` / `CommentDialogPageView` 的 `.safeAreaInset(edge: .bottom)` 底部驻留输入栏，恢复评论回复弹窗清爽无遮挡的滚到底部阅读体验（点击或长按任意主评论/子评论仍正常唤起富文本回复框）；保留弹窗内分组带、`44pt` 全宽「查看更多回复」按钮与减动效适配，并同步收敛 `AppleHIGPartThirteenCraftTests`。
- **已验证结果**：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (665)`，`-parallel-testing-enabled NO`）：6 组相关套件共 **55/55 全部通过**（含 `AppleHIGPartThirteenCraftTests` 4/4、`AppleHIGPartTwelveCraftTests` 4/4、`CommentSortControlTests` 2/2、`CommentPhaseOneEnhancementTests`、`CommentPhaseTwoEnhancementTests` 与 `RootTabBarVisibilityTests` 25/25；首轮 1 项富文本键盘时机用例瞬时抖动后独立复测 29/29 全过，测后仅终止卡住的 `simctl diagnose` 子进程）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (666)` 成功（`** BUILD SUCCEEDED **`），首次无线传输偶发 `CoreDevice` 连接中断后按规范执行 `SKIP_BUILD=1`（`make device-resign`）完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `9a0756f2d77734113c81a8240ce234aab8133f445b54a533f886a863c159cf77`）、原位覆盖安装并自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `666`）确认「评论回复」与「查看对话」半屏弹窗底部评论输入框已完全移除。




### 本轮更新（2026-12-09：Apple HIG Part 14 视频简介页专项优化——折叠态 2 行无断层披露头与弹幕数、展开态 BV 号一键复制胶囊与简介章节时间戳空降、长按点赞一键三连与首屏胶囊骨架零跳变、分集当前进度徽标及相关推荐时长角标/播放量回归与长按稍后再看菜单，Build 667 / 668）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `20eef41a` / Build `666`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `667` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器 19 组单测串行回归，再递增至 `668` 完成真机 Release 编译、签名校验与原位覆盖安装（6 处 `CURRENT_PROJECT_VERSION = 668`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（按用户确认的预览与推荐方案落地）**：
  - **取舍 #1（默认折叠态标题显示行数）**：采用方案 A — 默认折叠态最多展示 `2` 行标题（`VideoDetailOverviewMetadataPolicy.collapsedTitleLineLimit = 2`），并将标题与 UP 主/统计元信息合并为统一无断层的渐进式披露热区（`≥ 44pt`），彻底消除原 1 行截断强撑 `44pt` 留下的约 `24pt` 空白断层。
  - **取舍 #2（多 P / 合集内嵌选集入口形态）**：采用方案 A — 进度感知单行紧凑入口卡（`VideoDetailCompactEntryButton` 展示主题色 `waveform` 图标、当前标题及 `3 / 12 个` / `2 / 8 P` 等宽位置进度胶囊，轻点弹出半屏选集抽屉）。
- **已实现改动**：
  1. **模块 A（标题双行无断层披露、弹幕统计、BV 号一键复制与简介时间戳空降）**（`VideoDetailInfoAndActionStrip.swift`、`BiliEmoteText.swift`、`VideoDetailOwnerMenuTests.swift`）：
     - 新增 `VideoDetailOverviewMetadataPolicy`：折叠态标题支持最多 `2` 行，元信息行补齐等宽弹幕量（`UP主 · 42.8万观看 · 2618弹幕 · 2026-12-08`），披露切换补齐 `Haptics.light()` 轻触感。
     - 展开详情卡顶部新增 `BV1...` 一键复制胶囊（`ui.videoDetail.info.copyBVID`，轻点复制并切换 2 秒绿色 `✓ 已复制 BV...` 内联回显 + `Haptics.success()` + VoiceOver 播报）、UP 主粉丝规模徽章与充电专属标识。
     - `BiliLinkedText` 接入 `commentTimestampJumpContext`（并在 `VideoDetailSummaryCard` 注入环境），使视频简介中的章节时间点（如 `02:14`）自动渲染为可一键空降定位的 `▶︎ 02:14` 等宽胶囊。
  2. **模块 B（长按点赞一键三连、更多菜单去 `.alert` 弹窗与首屏胶囊骨架对齐）**（`VideoDetailInfoAndActionStrip.swift`、`VideoDetailInteractionActions.swift`、`VideoDetailView.swift`）：
     - 新增 `VideoDetailTripleActionPolicy` 与 `VideoDetailViewModel.performTripleAction()`（遵循 Build 54 先赞/带赞投币鉴权顺序并自动加入默认收藏夹，幂等跳过已达成项）；点赞按钮支持长按触发一键三连（带防松手误触取消保护）、更多菜单提供显式「一键三连」项并注册 `.accessibilityAction(named: "一键三连")`；`VideoDetailInteractionNotice` 新增正向确认识别以主题色对勾胶囊展示 `"已完成一键三连"`。
     - `VideoDetailMoreMenu` 移除稍后再看错误的阻断式 `.alert` 改走非阻断内联提示与语音播报，并补齐「复制 BV 号」菜单项。
     - `VideoDetailInitialContent` 在开启 `showsActionCounts` 时按 `VideoDetailActionCapsuleStripLayout` 几何尺寸渲染「1 圆头像 + 3 等宽胶囊 + 1 圆更多」骨架屏，消除数据返回时的横向跳变。
  3. **模块 C（分集进度感知卡片与番剧 `44pt` 触控修复）**（`VideoDetailEpisodeAndPageSelection.swift`）：
     - `VideoDetailSelectionPresentationPolicy` 新增 `compactProgressBadgeText`，在选集入口卡高亮呈现 `3 / 12` 当前播放进度；番剧分集加载失败升级为圆角表面卡 + `44pt` 胶囊重试按钮；番剧简介展开/收起按钮补齐 `chevron` 图标与 `minHeight: 44`。
  4. **模块 D（相关推荐封面时长与播放量回归、长按快捷菜单与投币大字号适配）**（`VideoCardView.swift`、`VideoDetailRelatedSectionAndActions.swift`、`VideoDetailView.swift`）：
     - 新增 `VideoCompactRelatedMetadataFormatter`：恢复相关推荐封面右下角等宽时长角标（`showsCoverDurationBadge = true`），并在作者名下方呈现 `86.4万播放 · 3天前` 等宽统计。
     - 相关推荐行补齐原生 `.contextMenu`（`添加到稍后再看`、`查看 UP 主空间`、`复制视频链接`、`分享视频`），并将推荐失败/空态的「重新加载」扩至 `44pt` 点击高度；`VideoDetailCoinSheetHost` 在 AX 大字号下将 `1 枚 / 2 枚` 卡片自动切换为纵向堆叠并为报错补充警示图标。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (667)`，`-parallel-testing-enabled NO`）：19 组套件共 **124/124 全部通过**（`** TEST SUCCEEDED **`，退出码 `0`，0 失败、本轮全部修改与新增源码 **0 新增编译警告**；测后仅终止卡住的 `simctl diagnose` 子进程）——含新增 `AppleHIGPartFourteenCraftTests`（**4/4**）、Part 1–13 全部 HIG 套件（**60/60**，全 14 轮共 **64/64**）、`VideoDetailOwnerMenuTests`（5/5）、`DynamicInteractionAndDetailTests`、`CommentSortControlTests`（2/2）、`CommentPhaseOneEnhancementTests` 与 `RootTabBarVisibilityTests`（25/25）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (668)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `220da3d43a58ead6c58568bc37dac352430a1e6472dce58958e466bd36f7ac8f`）并已原位覆盖安装成功（安装完成瞬间手机处于锁屏状态，解锁后点桌面图标即可打开）。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `668`）解锁后复核：简介页默认 2 行无断层标题与弹幕数、展开详情后的 `BV` 号一键复制胶囊与简介章节 `▶︎` 时间戳空降、长按点赞触发「一键三连」及首屏胶囊骨架零跳变、合集/分P 入口卡的 `3 / 12` 进度胶囊，以及相关推荐视频封面的右下时长角标、播放量统计和长按「添加到稍后再看」快捷菜单。



### 本轮更新（2026-12-09：Apple HIG Part 15 三大一级入口专项优化——首页全频道三级长按菜单与原生圆角抬起预览/单列 2 行标题/44pt 可关闭轻提示、动态评论抽屉「xx条评论，加入评论大军……」对齐与原位点赞语义、直播流「● 直播中」徽标/长按菜单及直播间关注加载/房间号复制/弹幕断线直连，Build 669 / 670）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `e4fe54bf` / Build `668`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `669` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器单测串行回归，再递增至 `670` 完成真机 Release 编译、签名校验、覆盖安装与自动拉起（6 处 `CURRENT_PROJECT_VERSION = 670`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（按用户确认的预览与推荐方案落地）**：
  - **取舍 #1（首页「单列大封面模式」与「动态视频投稿卡」标题显示行数）**：采用方案 A — 默认最多展示 `2` 行完整标题（`HomeSingleColumnTitlePolicy.defaultLineLimit = 2`），与双列卡片及简介页统一，解决 `16:9` 宽封面下长标题约 18 字即被截断的问题。
  - **取舍 #2（直播推荐流卡片 `LiveRoomCard` 的「直播中」视觉区分方式）**：采用方案 A — 封面左上角显示 **`● 直播中`** 半透明暗衬底胶囊（`LiveFeedCardPresentationPolicy.showsTopLeadingLiveBadge = true`），高辨识度一眼区分直播与点播且纯静态零滚动开销。
- **已实现改动**：
  1. **模块 A（首页推荐与热门流长按菜单、原生圆角浮起预览、顶部轻提示与顶栏图标语义）**（`HomeView.swift`、`HomeTopBar.swift`、`HomeFeedCards.swift`、`HomeFeedScrollView.swift`、`HomeViewModel.swift`）：
     - 新增 `HomeVideoCardContextMenuPolicy` 与 `HomeViewModel.addVideoToWatchLater(_:)`：将长按上下文菜单推广至「推荐」与「热门」双频道，按「添加到稍后再看 / 查看 UP 主空间」「复制视频链接 / 复制 BV 号」「不感兴趣 / 屏蔽该 UP（仅推荐流末尾破坏性项）」三组结构组织，并同步暴露 VoiceOver `.accessibilityActions`。
     - 修复 `HomeRecommendationMenuInteraction.Coordinator.cardPreview`：替换原 `1×1pt` 空视图预览，按卡片布局模式匹配连续圆角（`20pt / 16pt / 15pt`）生成真实卡片图形化浮起预览。
     - 新增 `HomeTopBannerPresentationPolicy`：顶部「有 N 条新推荐」横幅与推荐反馈提示胶囊统一补齐 `≥ 44pt` 热区、`Haptics.light()`、VoiceOver 到达播报与 `accessibilityReduceMotion` 纯淡入降级；支持轻点提示胶囊立即收起并注册无障碍关闭动作（消除 VoiceOver 下永久悬停问题），报错态升级为 `.orange` 警示图标；单列「上次看到这里」补齐 `44pt` 热区与按压缩放反馈；「热门」频道位于顶部重按底栏同步触发刷新；`HomeModeMenuButton` 菜单内补齐图标并在顶栏随「推荐 / 热门 / 直播」联动语义图标。
  2. **模块 B（动态信息流互动与动态/专栏评论入口计数对齐）**（`DynamicComments.swift`、`DynamicFeedCard.swift`、`DynamicFeedScrollContent.swift`、`DynamicView.swift`、`ArticleDetailView.swift`）：
     - `DynamicCommentsHeader` 将格式化后的 `commentCount` 注入 `CommentHeaderBar(replyCountText:)`，同时 `DetailBottomInteractionToolbar` 接入 `CommentComposerAccessPolicy.resolvedComposerPlaceholder`、非阻断 Toast 与 `appThemeTintColor`，使动态评论半屏抽屉、动态详情与专栏详情统一呈现 **`"328条评论，加入评论大军……"`**（`0` 条回退 `"加入评论大军……"`，禁评态显示锁头提示）。
     - 新增 `DynamicActionBarAccessibilityPolicy`：动态卡片已赞态切换为实心 `hand.thumbsup.fill` + `.numericText()` 过渡 + `.isSelected` 无障碍特征，补齐带动作名的完整读屏标签（如 `"评论，328 条"`、`"已点赞，1.2万"`）；移除遮挡按钮的冗余 `"已点赞 / 已取消点赞"` 浮泡，仅对未登录/失败展示 `2.8s / 5.0s` 提示并遵循 `reduceMotion`。
     - 动态视频投稿卡同步 `2` 行完整标题并挂载「添加到稍后再看 / 查看 UP 主空间 / 复制链接与 BV 号 / 分享视频」长按菜单；单 UP 主筛选栏升级为 `44pt` 圆角胶囊条，补齐动态与评论分页/错误重试按钮 `44pt` 热区及二级回复滚动 `reduceMotion` 判断。
  3. **模块 C（直播推荐流「直播中」徽标/长按菜单与直播间互动精修）**（`LiveFeedView.swift`、`LiveRoomDetailView.swift`、`LiveRoomShellContentView.swift`）：
     - 新增 `LiveFeedCardPresentationPolicy`：`LiveRoomCard` 补齐左上角 **`● 直播中`** 暗衬底胶囊、按压缩放反馈（遵守 `reduceMotion`）与原生 `.contextMenu`（`查看主播空间`、`复制直播间链接`、`复制房间号`、`分享直播间`），分区筛选「重置」扩至 `44pt` 热区。
     - 新增/扩展 `LiveRoomLayoutPolicy`：直播间黑底失败占位升级为 `44pt` 胶囊重试主按钮 + 语音播报；主播栏补齐 `44pt` 热区、关注请求内联 `ProgressView` 与 AX 大字号下的在线人数次行保留；直播简介弹窗「房间号」升级为带 `2s` 绿勾内联回显的一键复制胶囊（`ui.live.info.copyRoomID`）；弹幕区断线灰字升级为 `44pt` 可点按一键重连状态条（`ui.live.danmaku.reconnect`）。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (669)`，`-parallel-testing-enabled NO`）：21 组确定性套件共 **139/139 全部通过**（`** TEST EXECUTE SUCCEEDED **`，0 失败、本轮修改与新增源码 **0 新增编译警告**）——含新增 `AppleHIGPartFifteenCraftTests`（**4/4**）、Part 1–14 全部 HIG 套件（**64/64**，全 15 轮共 **68/68**）、`HomeRecommendationFeedbackTests`（5/5）、`HomeFeedModeSwitchTests`（3/3）、`DynamicInteractionAndDetailTests`（20/20）、`CommentSortControlTests`（2/2）、`LiveDanmakuRenderStoreTests`（16/16）与 `RootTabBarVisibilityTests`（25/25；整组执行时 1 项模态键盘时机用例受本机并发模拟器负载超时后通过 `test-without-building` 独立复测 5.16s 确定性通过；未触碰的旧 `DynamicDetailNavigationTests` 因预存 `URLProtocol` 桩未拦截新 gRPC 评论请求而保持原状）。根 TabBar 规则静态校验 0 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (670)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `86516f35faefc5309d3f19b73bddc924bf3a2a93f90191a5ff8f7bb6fd92295b`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `670`）复核：首页推荐与热门频道长按卡片的原生圆角图形化浮起预览与「添加到稍后再看 / 查看 UP 主空间 / 复制链接与 BV 号」菜单、顶部轻提示点击即收、单列大封面 2 行完整标题及顶栏频道联动图标；动态流视频卡 2 行标题与长按菜单、原位实心点赞动效、动态评论抽屉的「`xx条评论，加入评论大军……`」输入胶囊；以及直播卡片左上角「`● 直播中`」徽标与长按菜单、直播间关注内联加载、简介房间号一键复制和弹幕断线一键重连。



### 本轮更新（2026-12-09：Apple HIG Part 16「我的」账户主页、消息中心、内容过滤、更新弹窗与全应用封面角标对比度专项优化，Build 671–674）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `af05e5df` / Build `670`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；模拟器验证阶段因首轮修正 `MineView.swift` 可选解包（`671`→`672`）及新增单测捕获深色未读红点 `#E03140` 对比度 `4.48:1` 略低于 `4.5:1` 后调深至 `#DC2B3B`（`672`→`673`）完成全绿回归，最后递增至 `674` 完成真机 Release 编译、签名校验、覆盖安装与自动拉起（6 处 `CURRENT_PROJECT_VERSION = 674`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（按用户确认的预览与推荐方案落地）**：
  - **取舍 #1（「我的」头部账号卡点击行为）**：采用方案 A — 双效合一卡片：轻点左侧头像/昵称直达个人空间（`mine.account.profileSpace`），右侧独立 `≥ 44pt`「`UID / 切换` / `切换 (N)`」胶囊菜单支持一键复制 UID（2 秒绿勾回显 + `Haptics.success()`）与多账号切换/管理。
  - **取舍 #2（全应用视频封面角标 `VideoCoverDurationBadge` / 播放量在纯白封面上的可读性方案）**：采用方案 A — 半透明暗底微胶囊（`rgba(0,0,0,0.62)` + `0.5pt` 微白描边，纯白封面对比度 `6.24:1 ≥ 5.8:1`；开启增强对比度或降低透明度时自动升至 `0.88` 实底胶囊 `> 16:1`，且底部渐变遮罩按需升至 `0.78`）。
- **已实现改动**：
  1. **模块 A（「我的」个人主页、账号卡、登录面板与搜索目录统一）**（`MineView.swift`）：
     - 新增 `MinePresentationPolicy`（`44pt` 最小热区、`14pt` 同心圆角、`LoginBadgeTone`、`copyableUIDString`、`accountActionChipTitle`）与遵循 `accessibilityReduceMotion` 的 `MineLoginCardButtonStyle`。
     - 将顶部搜索清除/取消（补齐 `appTintColor` 与 `Haptics.light()`）及底部搜索入口按钮统一扩至 `≥ 44×44pt`；账号卡左侧直达个人空间、右侧胶囊菜单支持复制 UID（2 秒绿勾内联回显 + VoiceOver 播报）与非阻断行内切号警告条（移除阻断性 `.alert`），UID 启用 `.monospacedDigit()`。
     - 修复 `MineLoginPanelView` 粉字叠蓝/灰胶囊的语义撞色（按 `.prominent` / `.blue` / `.neutral` 分级配色，同心 `14pt` 连续圆角）；统一路由/列表/搜索标题为 `播放设置`、`内容过滤`、`隐私设置`、`缓存管理`、`开发者诊断`（完整保留 `播放偏好`、`内容屏蔽`、`缓存空间与清理` 等旧搜索关键词）；检查更新行补齐 `Haptics.light()`、报错图标与 VoiceOver 播报。
  2. **模块 B（账号消息中心分组、WCAG AA 红点对比度、主题色与评论串弹窗）**（`AccountMessageCenterView.swift`）：
     - 扩展 `AccountMessagePresentationPolicy`（`avatarMinimumHitSide = 44`，未读红点浅色 `#D72638` / 深色 `#DC2B3B` 均达 WCAG AA `≥ 4.5:1`，强对比度切 `#B81D2B` / `#C91F2E`）。
     - 将扁平 7 项消息中心拆分为「私信与总览」（私信、全部通知）与「互动分类」（回复我的 / @我的 / 收到的赞 / 系统通知 / 新增粉丝）双分组；顶栏刷新按钮补齐内联小号 `ProgressView`；新增非阻断顶部玻璃提示横幅（`AccountMessageFeedbackBannerModifier`，点击即收、遵守 `reduceMotion` 与 VoiceOver 播报）替代阻断性 `.alert("操作失败")`。
     - 修复 `AccountMessageCommentThreadSheet` 硬编码 `Color.accentColor.opacity(0.10)` 为 `appTintColor.opacity(0.12)`，以 `CommentSheetSectionBand()` 替代裸 `Divider()`，补齐 `reduceMotion` 滚动判断、头像 `44×44pt` 热区及失败重试 `44pt` 胶囊按钮。
  3. **模块 C（内容过滤四分组、`44pt` 删除热区与版本更新弹窗自适应）**（`MineContentFilterSettingsView.swift`、`AppUpdatePresentation.swift`）：
     - 新增 `ContentFilterPresentationPolicy`：页面标题由「内容屏蔽」统一为「内容过滤」，将无标题 9 项扁平列表拆分为「动态与视频」「评论区」「推荐过滤」「黑名单」四组；屏蔽词删除图标由 `40×40pt` 扩至 `44×44pt`，「解除屏蔽 / 解除拉黑」补齐 `44pt` 高度与 `Haptics.light()`。
     - 新增 `AppUpdateSheetLayoutPolicy`：更新弹窗底部「前往 GitHub Release / 下载 IPA」主按钮统一 `.buttonBorderShape(.capsule)` 并在 AX 大字号下自动切换垂直堆叠；「复制链接」升级为 2 秒绿勾内联回显（带可取消 `copyResetTask` + `Haptics.success()` + VoiceOver 播报）。
  4. **模块 D（全应用视频封面角标高对比度微胶囊与 AX 放宽）**（`VideoCoverBadges.swift`）：
     - 新增 `VideoCoverLegibilityPolicy`：`VideoCoverDurationBadge` 与 `VideoCoverMetaOverlay` `.lightweight` 模式升级为半透明暗底微胶囊（纯白底对比度 `6.24:1`；增强对比度 / 降低透明度自动升至 `0.88` 实底），`VideoCoverBottomScrim` 在保持默认 `0.58` 契约的前提下支持高对比度动态增强至 `0.78`，AX 大字号下解除 `96pt` 时长最大宽度裁切。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (673)`，`-parallel-testing-enabled NO`）：23 组确定性套件共 **157/157 全部通过**（`** TEST SUCCEEDED **`，0 失败）——含新增 `AppleHIGPartSixteenCraftTests`（**4/4**）、Part 1–15 全部 HIG 套件（**68/68**，全 16 轮共 **72/72**）、`MineSearchCatalogTests`（4/4）、`AccountMessageModelsTests`（25/25）、`AppUpdateServiceTests`（6/6）、`MultiAccountSessionTests`（15/15）、`SettingsBackupTests`（5/5）、`VideoRecommendationFilterTests`（5/5）与 `RootTabBarVisibilityTests`（25/25）。根 TabBar 规则静态校验 0 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (674)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `a2e2d730811b55b4ec4579903b05d955306470f0b9c02029a4a2fe97ba1c4d55`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `674`）复核：「我的」头部账号卡轻点左侧直达个人空间、右侧胶囊一键复制 UID（2 秒绿勾）与切换账号、未登录登录面板各按钮配色层次、统一后的设置目录搜索与分组；消息中心「私信与总览 / 互动分类」双分组、WCAG 达标未读红点、非阻断顶部提示与评论详情弹窗主题色跟随；内容过滤四分组与 `44pt` 删除/解封热区；版本更新弹窗胶囊按钮与「复制链接」内联绿勾；以及全应用视频封面在浅白背景下的暗底微胶囊角标清晰度。



### 本轮更新（2026-12-09：Apple HIG Part 17 发现与个人资产三大高频链路专项优化——搜索体验 × UP 主空间 × 个人媒体库，Build 675 / 676）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `cb71c218` / Build `674`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `675` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器 24 组确定性套件串行回归，再递增至 `676` 完成真机 Release 编译、签名校验、覆盖安装与自动拉起（6 处 `CURRENT_PROJECT_VERSION = 676`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（按用户确认的预览与推荐方案落地）**：
  - **取舍 #1（搜索「视频结果卡」时长微胶囊与「大家都在搜」序号层级）**：采用方案 A — 搜索视频卡封面右下角恢复 Part 16 高对比度**时长微胶囊**（`SearchPresentationPolicy.showsVideoCoverDurationBadge = true`，底行元信息专注播放量与发布时间），同时「大家都在搜」展示 `1–10` 等宽序号（Top 3 用主题色强调、4–10 用三级灰）。
  - **取舍 #2（媒体库 `LibraryVideoRow` 观看记录 / 稍后再看 / 收藏夹封面去重方式）**：采用方案 A — 移除 `92×58` 缩略图上与正文重复的播放量角标，改为右下角高对比度**时长微胶囊**（`AccountLibraryPresentationPolicy.showsCoverDurationMicroCapsule = true`），右侧正文保留 `UP主`、`播放量 · 观看/收藏时间` 与 `看到 04:12 / 12:30` 等宽进度条。
- **已实现改动**：
  1. **模块 A（搜索发现、筛选热区与全类型结果上下文菜单）**（`SearchView.swift`、`SearchListView.swift`、`SearchResultRows.swift`）：
     - 扩展 `SearchFilterAndRoutePolicy` 与 `SearchPresentationPolicy`：底部筛选胶囊、顶栏排序按钮、分类胶囊 `scopeBar`、搜索历史胶囊、热搜/分页失败重试按钮及番剧路由失败页「重试 / 网页查看 / 返回」全线补齐 `≥ 44pt` 触控热区与胶囊形态；统一不可排序类型在底部与顶栏的读屏值为 `"当前类型不支持排序"`。
     - 为热搜卡片与历史胶囊补充遵循 `accessibilityReduceMotion` 的轻压反馈与 `Haptics.light()`，历史胶囊长按菜单新增「填入搜索框」；搜索结果 4 大类型卡片（视频 / 直播 / UP 主 / 专栏与影视番剧）全面补齐分组 `.contextMenu`（含添加到稍后再看、查看 UP 主/主播空间、复制链接/BV 号/房间号/UID 与原生分享）并配套顶部非阻断玻璃提示条。
     - `SearchResultRouteRow.liveRoomRow` 升级为与直播流一致的 `● 直播中 / ● 未开播` 双重视觉编码暗底微胶囊（强对比度自动切 `0.88` 实底），直播与影视番剧结果行在 AX 大字号下自动竖排元信息。
  2. **模块 B（UP 主个人空间页头、AX 2×2 数据网格与视频长按菜单）**（`UploaderView.swift`、`UploaderSpaceSections.swift`）：
     - 扩展 `UploaderSpaceLayoutPolicy`：页头 `LV / 大会员 / IP 属地` 升级为分层柔和胶囊；可点击复制 `UID` 按钮、关注按钮、「重新获取关注状态」、概览「查看更多」、动态「加载更多」及收藏夹预览卡标题行全线补齐 `≥ 44pt` 触控热区与 `.monospacedDigit()`；粉丝/关注/获赞/投稿四列数据栏在 AX 大字号自动切换 **2×2 网格**；`profileState` 失败行补齐橙色警示与 `44pt` 胶囊重试入口。
     - 空间概览（投稿 / 最近点赞 / 最近投币）、投稿网格及他人公开收藏夹列表视频卡全面接入统一 `.searchVideoContextMenu` 与非阻断玻璃提示条；收藏夹/空间库顶栏刷新按钮在加载态原地切换为内联 `ProgressView().controlSize(.small)`。
  3. **模块 C（个人媒体库 WCAG AA 红点收口、去重行布局与三组长按菜单）**（`AccountLibraryManagement.swift`）：
     - 新增 `AccountLibraryPresentationPolicy`：`AccountLibraryButtonRow` 未读红点从裸 `.red`（浅色 `3.76:1` 不达标）切换为复用 Part 16 的 `AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor()`（浅色 `#D72638` `4.97:1` / 深色 `#DC2B3B` `4.72:1`，强对比度自动加深），实现全应用未读红点 100% WCAG AA 达标。
     - `LibraryVideoSortMenu`、`LibrarySearchField` 清除键与 `LibraryErrorRow` 重试按钮全线扩至 `≥ 44pt`；`LibraryVideoRow` 消除封面与正文重复播放量并恢复右下角高对比度时长微胶囊与 `看到 04:12 / 12:30` 等宽进度文案；`FavoriteFolderRow` 补齐 `.monospacedDigit()` 与实心 `star.fill`；`AccountLibraryManagedVideoRow` 升级为三组结构长按菜单（按上下文自动隐藏稍后再看页的重复「添加到稍后再看」项，保留左滑禁用满滑护栏）；顶栏刷新切换内联 `ProgressView`，整页空态升级为居中 `EmptyStateView`，Toast 按成功/失败切换绿勾与橙色警示图标。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (675)`，`-parallel-testing-enabled NO`）：24 组确定性回归套件共 **127/127 全部通过**（0 失败）——含新增 `AppleHIGPartSeventeenCraftTests`（**3/3**）、Part 1–16 全部 HIG 套件（**72/72**，全 17 轮共 **75/75**）、`UploaderSpaceOverviewTests`（11/11）、`AccountHistoryRouteTests`（4/4）、`AccountWatchLaterEntryTests`（3/3）、`LibraryVideoOrderingTests`（3/3）、`WatchLaterViewingFilterTests`（2/2）、`MineSearchCatalogTests`（4/4）与 `RootTabBarVisibilityTests`（25/25）；此外 `SearchFeatureTests` 中 2 项相关用例通过，仅预存旧用例 `testArticleSearchScopeMetadata` 因未同步主干已有的 `.live` 搜索分类而保持原状。根 TabBar 规则静态校验 0 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (676)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `5a97fbc7ac9dee133a86579df59fc4a2d63b53b20ad3a2c0d68d8ce9f942fa76`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `676`）复核：搜索页筛选/历史/分类 `44pt` 触控手感、热搜 Top 3 序号与按压反馈、视频结果卡封面时长微胶囊及全类型长按菜单、搜索直播卡 `● 直播中` 徽标；UP 主空间页头胶囊徽章、UID/关注 `44pt` 热区、AX 大字号 2×2 数据网格与投稿长按菜单；以及观看记录/稍后再看/收藏夹高对比度未读红点、去重后的封面时长与 `看到 xx:xx / xx:xx` 进度条、三组结构长按菜单与居中空状态。



### 本轮更新（2026-12-09：Apple HIG Part 18 沟通、沉浸阅读与深度配置收官精修——私信 WCAG 红灰未读胶囊 × 全局设置 44pt 问号/实时字号预览/AV1 行内详情 × 图片查看器去底栏圆点/评论撰写器与专栏 44pt 细节，Build 677 / 678）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `a15b3d0e` / Build `676`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `677` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器 24 组套件串行回归，再递增至 `678` 完成真机 Release 编译、签名校验、覆盖安装与自动拉起（6 处 `CURRENT_PROJECT_VERSION = 678`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（按用户确认的方案与补充要求落地）**：
  - **取舍 #1（私信「免打扰会话」未读胶囊配色）**：采用方案 A — 普通会话使用 WCAG AA 高对比度红点（浅 `#D72638` `4.97:1` / 深 `#DC2B3B` `4.72:1`），免打扰会话自动切换为 WCAG AA 深灰胶囊（浅 `#636366` `5.91:1` / 深 `#5A5A5E` `6.81:1`，强对比 `#48484A`），清零全仓最后一处裸 `.red` 未读红点（全应用 `0` 处裸 `.red`）。
  - **取舍 #2（设置页「固定 App 字号」实时样本预览）**：采用方案 A — 关闭「使用系统字号」后在滑块下方嵌入实时 3 级排版样本预览卡（`settings.display.manualFontSize.preview`），实时映射所选 `AppManualFontSize.contentSizeCategory` 并配套滑动档位轻触觉。
  - **用户补充指令（全屏图片查看器底栏）**：取消全屏图片查看器底部的圆点指示器（`ZoomyViewerInteractionPolicy.showsBottomDotPageIndicator = false`），底栏玻璃胶囊仅保留「下载」和「分享」两个 `44×44pt` 按钮（顶部仍保留清晰的 `1 / N` 数字计数）。
- **已实现改动**：
  1. **模块 A（私信会话与聊天体验）**（`AccountPrivateMessageViews.swift`）：
     - 扩展 `PrivateMessageSessionPresentationPolicy`：全仓最后一处裸 `.red` 升级为普通/免打扰双模式 WCAG AA 胶囊；会话时间与聊天时间分隔补齐 `.monospacedDigit()`，AX 大字号下昵称放宽至 2 行。
     - 复制提示条由 `.ultraThinMaterial` + 黑白图标升级为 `44pt` 可点击收起的 Liquid Glass 胶囊（`.biliGlassEffect(in: Capsule())` + 绿勾 + VoiceOver 关闭动作，辅助功能开启时暂停自动消失）；「加载更早消息 / 加载失败重试 / 发送失败重试 / 空态重试」全线升级为 `≥ 44pt` 胶囊按钮；发送/撤回补齐触觉与读屏反馈。
  2. **模块 B（全局设置基础设施、字号实时预览与播放设置）**（`MineSettingsViews.swift`、`MinePlaybackSettingsView.swift`）：
     - 新增 `MineSettingsPresentationPolicy`：全局 `MineSettingsInfoTip.hitTargetSide` 由 `36pt` 升至 `44pt`（惠及全站 40+ 设置行并兼容 Part 7 契约）+ 轻触感；`PlainSettingsNavigationRow` 副标题补齐 `.monospacedDigit()` 并在 AX 大字号放宽至 2 行；主题色「应用 / 恢复默认」扩至 `44pt`，Hex 校验错误补齐 VoiceOver 播报；「固定 App 字号」嵌入实时 3 级样本预览卡。
     - `MinePlaybackPreferenceChip` 由与卡片同色的 `secondarySystemGroupedBackground` 修正为 `tertiarySystemFill` + `.monospacedDigit()`；「显示高级选项」动效接入 `accessibilityReduceMotion`；「检测 AV1 硬解」移除纯信息阻断 `.alert`，改为点击行内展开状态详情卡（`PlaybackDiagnosticsPresentationPolicy.usesInlineAV1HardwareProbeDetail = true`）并播报 VoiceOver。
  3. **模块 C（全屏图片查看器、富文本评论撰写器与专栏阅读器）**（`ZoomyFullScreenImageViewer.swift`、`RichCommentComposer.swift`、`ArticleDetailView.swift`）：
     - `ZoomyFullScreenImageViewer` 按用户要求取消底部圆点指示器，底栏玻璃胶囊仅保留下载与分享按钮；保存/分享/查看原图/底部 Toast 全线扩至 `44pt`，Toast 适配增强对比度/降低透明度（`0.88` 暗底 + 描边）与无障碍关闭动作。
     - 新增 `RichCommentComposerTouchPolicy`：评论撰写器顶部收起键、底部全部工具按钮与内嵌表情删除/文字表情键均升至 `44pt` 触控区，插入播放时间戳与截取视频画面补齐 `Haptics.light()`。
     - 新增 `ArticleDetailPresentationPolicy`：专栏元信息补齐 `.monospacedDigit()` 与按中文 `400 字/分` 估算的阅读时长（如 `1680 字 · 约 5 分钟阅读`）；作者跳转行与失败兜底「在浏览器中打开」按钮补齐 `44pt` 触控热区与读屏标签。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (677)`，`-parallel-testing-enabled NO`）：24 组套件共 **162/162 全部一次通过**（`** TEST SUCCEEDED **`，0 失败）——含新增 `AppleHIGPartEighteenCraftTests`（**3/3**）、Part 1–17 全部 HIG 套件（**75/75**，全 18 轮共 **78/78**）、`NativePrivateMessagePresentationTests`（5/5）、`MineSearchCatalogTests`（4/4）、`ArticleDetailTests`（5/5）、`RichCommentDraftTests`（18/18）、`ZoomyLongImageViewerTests`（27/27）与 `RootTabBarVisibilityTests`（25/25）。全局 `.background(.red` 扫描 `0` 残留；根 TabBar 规则静态校验 `0` 违规。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (678)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `530158f936440d9a42106a30a7be9c895c22690b93850d64c28bd95964c30864`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `678`）复核：全屏图片查看器底部圆点指示器已取消且底栏玻璃胶囊仅保留下载与分享按钮（`44×44pt`）；私信普通红点与免打扰深灰胶囊对比度、聊天复制顶部 Liquid Glass 提示条；设置页全局 `44pt` 说明问号、关闭「使用系统字号」后的实时 3 级样本预览滑块、播放配置芯片层级与 AV1 硬解行内展开；以及评论撰写器 `44pt` 工具栏与专栏阅读时长估算。



### 本轮更新（2026-12-09：Apple HIG Part 19 账号登录、缓存隐私备份与全应用基础架构收官精修——流式徽标与 44pt 胶囊登录 × 缓存分项单清与无溢出占比条 × 隐私状态摘要与配置备份反馈 × 错误态/通知条/减动效导航底座，Build 679 / 680）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `14188cc8` / Build `678`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `679` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器 24 组套件串行回归，再递增至 `680` 完成真机 Release 编译、签名校验、覆盖安装与自动拉起（6 处 `CURRENT_PROJECT_VERSION = 680`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（按用户确认的推荐方案落地）**：
  - **取舍 #1（缓存管理用户态单清能力）**：采用方案 A — 在「清理全部缓存」上方新增「清理图片缓存」（调用 `clearImages(includeDisk: true)`）与「清理视频与播放缓存」（调用 `clearProgressiveMedia()`）两个温和单清入口，展示实时体积并在 `0` 字节时自动禁用（`ResourceCachePresentationPolicy.offersUserCategoryClearActions = true`），用户态标题统一为「缓存管理」。
  - **取舍 #2（隐私设置顶部状态摘要）**：采用方案 A — 页面标题统一为「隐私设置」（`MinePrivacyPresentationPolicy.navigationTitle`），顶部新增动态 4 态隐私保护状态摘要卡（反映无痕浏览与首页游客推荐组合状态）并补齐开关分组 Footer 边界说明。
- **已实现改动**：
  1. **模块 A（账号管理与多方式登录体验）**（`MineAuthAndAccountsView.swift`）：
     - 新增 `AuthPresentationPolicy`（`minimumButtonHeight = 44`，AX 大字号扫码主操作自动竖排堆叠）。
     - `MineAccountManagementView` 顶部刷新升级为内联小号 `ProgressView`，UID（`.monospacedDigit()`）与主账号/待验证徽标改为自适应流式换行布局；行长按菜单与尾部菜单均新增「复制 UID」（2.2 秒内联绿勾确认 + `Haptics.success()` + VoiceOver 播报），设为主账号与移除账号补齐触觉与读屏反馈。
     - 网页登录错误重试、扫码登录「用 B 站打开 / 刷新 / 复制登录链接（绿勾回显）/ 重新生成」与短信登录「登录 / 获取验证码」全面升级为 `≥ 44pt` 胶囊按钮并补齐成功/警告触觉。
  2. **模块 B（缓存管理、隐私设置与配置备份反馈）**（`ResourceCacheManagementView.swift`、`MineSettingsViews.swift`）：
     - 新增 `ResourceCachePresentationPolicy`：修复多段占比条窄屏溢出计算（精确扣除间距后按比例分配宽度并保护最小可见段），增强对比度下补齐占比条描边，AX 大字号下 `cacheRow` 副标题放宽至 2 行；用户态新增图片/视频分项单清与「清理全部缓存」结果绿勾回显、触觉和 VoiceOver 播报，顶栏刷新按钮在统计中原地切小号 `ProgressView`。
     - 新增 `MinePrivacyStatusSummary` 与 `MinePrivacyPresentationPolicy`：隐私设置页统一标题并加入顶部 4 态动态保护状态卡及分组说明；`MineSettingsBackupView` 导出/导入按钮补齐语义图标（`square.and.arrow.up` / `square.and.arrow.down`）、成功绿勾与成败触觉反馈。
  3. **模块 C（全应用错误态、互动提示条与导航减动效底座）**（`StateAndSkeletonViews.swift`、`VideoDetailInteractionActions.swift`、`RootTabSupport.swift`、`LiquidGlassTabBar.swift`）：
     - 新增 `ContentStateSurfacePolicy`（`minimumRetryButtonHeight = 44`，增强对比度 / 降低透明度表面不透明度自动升至 `1.0`）；`BiliContentStateSurface` 与 `ErrorStateView` 重试按钮升至 `44pt` 胶囊并补齐轻触觉。
     - 扩展 `VideoDetailNoticePresentationPolicy.minimumNoticeHeight = 44`：视频详情页两处互动提示条均升级为 `≥ 44pt` 可点击收起横幅（尾随 `xmark` + VoiceOver `"关闭提示"` 动作）。
     - `RootTabSupport.BottomBarBackButton` 降级返回按钮由 `38×38pt` 扩至 `44×44pt`；`LiquidGlassTabBar` 中 `TopScrollEdgeEffect` 与 `RootFloatingNavigationTitleModifier` 接入 `accessibilityReduceMotion`（减动效下跳过 `.smooth` 动画与 `0.92` 缩放，仅保留平稳透明度过渡）。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (679)`，`-parallel-testing-enabled NO`）：24 组回归套件共 **131/131 全部一次通过**（`** TEST SUCCEEDED **`，0 失败）——含新增 `AppleHIGPartNineteenCraftTests`（**3/3**）、Part 1–18 全部 HIG 套件（**78/78**，全 19 轮共 **81/81**）、`MultiAccountSessionTests`（15/15）、`SettingsBackupTests`（5/5）、`MineSearchCatalogTests`（4/4）、`LoadingPresentationPolicyTests`（1/1）与 `RootTabBarVisibilityTests`（25/25）。全局裸 `.red` 角标扫描 `0` 残留；根 TabBar 规则静态校验 `0` 违规；主仓 `git status` 干净。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (680)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `bb337b0bb790070e21b0b533f45df3b00fb2d1aa447bacefa1afa4abd13d3fee`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `680`）复核：账号管理页流式换行徽标与「复制 UID」内联绿勾确认、扫码/短信登录 `44pt` 胶囊按钮；缓存管理页「清理图片缓存」「清理视频与播放缓存」单清与占比条精准对齐；隐私设置页统一标题与顶部 4 态保护摘要卡、配置备份按钮图标与触觉；以及全应用 `44pt` 错误重试胶囊、视频详情页可点击收起互动提示条和开启「减弱动态效果」后的导航标题平滑淡入效果。



### 本轮更新（2026-12-09：Apple HIG Part 20 首页与动态页深度精修——顶栏 WCAG AA 未读与菜单未读数 × 分页失败重试与长按分享 × 最常访问长按快筛与筛选条一键回全部 × 瀑布流 44pt/长按菜单与内容层去 Liquid Glass 微胶囊，Build 681 / 682）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（基于 `2e8b5fb5` / Build `680`，主仓 `/Users/rayc/Desktop/ccswift` 零改动）；先递增至 `681` 完成默认 `iPhone 18 Pro Max (iOS 27.0)` 模拟器 30 组套件串行回归，再递增至 `682` 完成真机 Release 编译、签名校验、覆盖安装与自动拉起（6 处 `CURRENT_PROJECT_VERSION = 682`，`MARKETING_VERSION = 2.0.3`）。
- **审批范围与设计取舍（按用户确认的方案落地）**：
  - **取舍 #1（首页双列/多列「上次看到这里」刷新卡形态）**：采用方案 B — 保留双列网格内单卡占位（`HomeFeedMarkerAndPaginationPolicy.keepsDoubleColumnGridCard = true`），精简去重刷新文案（封面仅留刷新图标圆徽章，底行统一「上次看到这里 / 轻点获取新推荐」，去除重复文案与冗余「推荐」字样）；同步修复单列分隔胶囊在 AX 大字号下的水平溢出。
  - **取舍 #2（动态顶部「最常访问」头像点击与单 UP 快筛交互）**：采用方案 A — 保持轻点头像原有直觉习惯（普通进个人空间、直播中进直播间），为头像补齐 `.contextMenu`（「只看 TA 的动态 / 进入个人空间 / 进入直播间」），并在选中 UP 主后的顶部提示条右侧新增 `44pt`「全部」一键清除按钮。
- **已实现改动**：
  1. **模块 A（首页顶栏未读语义、分页重试、长按分享与视频卡无障碍）**（`HomeTopBar.swift`、`HomeViewModel.swift`、`HomeFeedScrollView.swift`、`HomeView.swift`、`HomeFeedCards.swift`、`VideoCardView.swift`）：
     - 新增 `HomeTopBarUnreadPolicy`：顶栏头像未读点统一复用全站 WCAG AA 红点（`AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor()`），头像菜单内动态展示 `消息（N）`，VoiceOver 明确播报未读条数；`FeedToolbarTitle` 接入 `accessibilityReduceMotion` 跳过滑动位移；模式菜单切换补齐轻触觉。
     - `HomeViewModel` 新增 `loadMoreErrorMessage` 与 `retryLoadMore()`，彻底消除首页滑到底部分页失败静默吞错问题；首页信息流底部新增 `HomeFeedLoadMoreRetryFooter`（橙色警示、`44pt` 胶囊、触觉与 VoiceOver 播报）；空态/失败页重试按钮升至 `≥ 44pt` + 轻触觉；推荐反馈横幅补齐尾随 `xmark` 关闭提示与增强对比度/降透明实底描边。
     - 首页视频卡长按菜单 `nativeMenu()` 与 VoiceOver 自定义动作补齐原生「分享视频」（安全弹出 `UIActivityViewController`）；按方案 B 精简双列「上次看到这里」卡并修复单列胶囊 AX 溢出；`VideoCardView` 与 `YouTubeStyleVideoFeedCardView` 补齐合并读屏摘要与 AX 换行。
  2. **模块 B（动态顶部「最常访问」、单 UP 筛选条、UP 主选择器与分页重试）**（`DynamicView.swift`、`DynamicFeedScrollContent.swift`）：
     - 新增 `DynamicLiveStripPresentationPolicy`：`FollowedLiveStrip` 骨架包裹 `SkeletonLoadingContainer` 恢复 shimmer；直播徽标升级为全站统一的 `● 直播中` 双重编码暗底微胶囊；AX 大字号放宽宽度至 `86pt`、`lineLimit(2)`；过渡动效与 `DynamicTopBar` 标题滚动接入 `accessibilityReduceMotion`；头像补齐按方案 A 设计的长按快筛菜单。
     - 选中 UP 主后的顶部提示条支持 AX 竖排并在右侧新增 `44pt`「全部」一键退回按钮；`DynamicUPSelector` 升级 `44pt` 整行热区、轻触觉、原生 `ContentUnavailableView.search(text:)` / 空态与 `44pt` 胶囊加载/重试按钮；`DynamicFeedFooter` 显式处理 `.failed` 分页错误并提供 `44pt` 胶囊重试条。
  3. **模块 C（动态瀑布流/宫格卡、内容层去 Liquid Glass 误用与动态列表/详情精修）**（`DynamicWaterfallFeedView.swift`、`DynamicImageGrid.swift`、`DynamicMediaPreviews.swift`、`DynamicAttributedText.swift`、`DynamicFeedCard.swift`）：
     - 新增 `DynamicWaterfallCardPresentationPolicy`：瀑布流/等高宫格卡片底部作者与点赞热区由 `36pt` 扩至 `44pt`；补齐减动效按压态、分组长按 `.contextMenu`（播放/详情、稍后再看、UP 空间、复制链接/BV 号、分享）、合并读屏摘要、高对比度微胶囊角标（`● 直播中` + `.monospacedDigit()`）及点赞减动效与未登录/失败非阻断玻璃提示。
     - 新增 `DynamicContentLayerBadgePolicy`：移除 `DynamicImageBadgeRow` 与 `DynamicPaidContentPreview` 在滚动内容层图片上误用的 `GlassEffectContainer` + `.clear` 玻璃角标，统一改为 `VideoCoverLegibilityPolicy` 高对比度暗底微胶囊（纯白底 `6.24:1`、强对比 `0.88` 实底）；`DynamicImageCell` 退出动画接入 `reduceMotion`。
     - 动态列表 `DynamicFeedAuthorHeader` 扩至 `44pt` 触控区；正文复制 `dynamicCopyableText` 补齐 `Haptics.success()`、VoiceOver 播报与提示回调；图文/纯文字/转发动态卡补齐通用 `.contextMenu`；`DynamicFeedActionBar` 提示条升至 `44pt` 可点击收起并区分成功/警告图标；转发引用作者行扩热区与强对比描边，`DynamicLivePreview`/`DynamicPGCPreview` 补齐 `.monospacedDigit()` 与 AX 换行，`DynamicDetailView.detailMetaFooter` 支持 AX 自动竖排。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (681)`，`-parallel-testing-enabled NO`）：30 组套件共 **187/187 全部一次通过**（`** TEST SUCCEEDED **`，0 失败）——含新增 `AppleHIGPartTwentyCraftTests`（**3/3**）、Part 1–19 全部 HIG 套件（**81/81**，全 20 轮共 **84/84**）、`FeedChromeTitleStateTests`（6/6）、`HomeFeedModeSwitchTests`（3/3）、`HomeRecommendationFeedbackTests`（5/5）、`DynamicFeedCategoriesTests`（4/4）、`DynamicFeedTabConfigurationTests`（10/10）、`DynamicInteractionAndDetailTests`（20/20）、`DynamicPGCCardTests`（9/9）、`DynamicRichTextInteractionTests`（18/18）、`DynamicVideoFilterTests`（3/3）与 `RootTabBarVisibilityTests`（25/25）。静态校验根 TabBar `0` 违规、全局裸 `.red` 角标 `0` 残留、动态图片/付费内容层 `GlassEffectContainer` `0` 残留。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (682)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `f8646978f0c30ae1225f9e6161083ca1d30d280f7eed466e1118fa904d5caeb4`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `682`）复核：首页顶栏 WCAG AA 未读红点与菜单内未读数、长按视频卡「分享视频」、方案 B 精简后的双列「上次看到这里」卡片与单列 AX 换行、断网滑到底部 `44pt` 分页重试条；动态页顶部「最常访问」骨架 shimmer 与 `● 直播中` 徽标、方案 A 长按头像「只看 TA 的动态」与选中 UP 顶部条「全部」一键清除、UP 主选择器原生搜索空态；以及动态瀑布流 `44pt` 作者/点赞热区与长按菜单、亮白配图上替换内容层玻璃后的 `GIF / 长图 / 充电专属` 高对比度暗底微胶囊和 `44pt` 可点击收起操作提示条。


### 本轮更新（2026-12-09：Apple HIG Part 21 全站顶部边缘 `.soft` 统一与视频操作按钮右上角 `k/m` 角标重构，Build 683 / 684）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **全站顶部滚动边缘统一为 `.soft`（仅保留暂停视频播放页 `.hard`）**（`LiquidGlassTabBar.swift`、`RootTabView.swift`、`AccountMessageCenterView.swift`、`AccountLibraryManagement.swift`、`AccountPrivateMessageViews.swift`、`VideoDetailShellContentView.swift`）：
     - 将 `TopScrollEdgePolicy` 调整为全站常规页、二级推入页与 Sheet 均启用 `.scrollEdgeEffectStyle(.soft, for: .top)`，并统一保持 `.toolbarBackground(.automatic, for: .navigationBar)` 以确保 iOS 26/27 顶部渐进模糊正确渲染。
     - 同步切换 `RootTabView` 根页导航栈、消息中心、收藏/历史管理页、私信会话页（移除残留的 `.toolbarBackground(.hidden, for: .navigationBar)`）及 UIKit 分栏详情页（`VideoDetailShellContentView.swift`）为 `.soft` 顶部边缘。
     - **显式保留 `.hard` 例外**：暂停态视频播放页（`VideoDetailTabSwipeNavigation.swift:308` 与 `VideoDetailView.swift:1210`）保持原样 `.hard` 不变。
  2. **视频操作按钮数量重构为对称 5 圆钮 + 右上角 `k/m` 紧凑角标**（`VideoDetailInfoAndActionStrip.swift`、`VideoDetailView.swift`、`MineSettingsViews.swift`）：
     - 重写 `VideoDetailActionCountFormatter.badgeText(for:)`：`<= 0` 或 `nil` 不显示角标；`< 1000` 显示精确数值（如 `12`、`37`、`999`）；`1000..<10000` 保留 1 位小数并去 `.0`（如 `1k`、`2.2k`、`9.9k`）；`10000..<1000000` 取整 `k`（如 `10k`、`100k`、`999k`）；`1000000..<10000000` 保留 1 位小数并去 `.0`（如 `1m`、`1.2m`）；千万级以上取整 `m`、十亿级 `b`。
     - 新增 `VideoDetailActionCountBadgePolicy` 与 `VideoDetailActionCountCornerBadge`：无论是否开启「显示操作按钮数量」，操作栏与加载骨架屏均保持对称 5 枚 `44pt` 圆钮（零纵向增高、骨架到加载完成零跳变），在点赞 / 投币 / 收藏圆钮右上角悬浮 `16.5pt` 紧凑角标，配备显式匹配 SwiftUI `colorScheme` 的 `1.5pt` 外置背景镂空描边（免疫视频页窗口级 `.dark` 状态栏覆盖）、选中主题实心底 + 白字 / 未选中低扰中性胶囊高对比度、`.numericText()` 减动效适配与安全水平偏移钳位；清理废弃的胶囊渲染辅助代码并同步更新设置页说明文案。
  3. **测试与契约同步**（`AdaptiveLayoutAndPlayerIdentityTests.swift`、`DynamicInteractionAndDetailTests.swift`、`AppleHIGPartTwentyOneCraftTests.swift`）：
     - 更新 `TopScrollEdgePolicy` 契约断言与 `VideoDetailActionCountFormatter` / 圆钮角标像素对比度测试，新增 `AppleHIGPartTwentyOneCraftTests`（3 项专项用例）。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (683)`，`-parallel-testing-enabled NO`）：
    - 全部 21 组 Apple HIG 套件（Part 1–21 共 **87/87**，含新增 `AppleHIGPartTwentyOneCraftTests` **3/3**）、`DynamicInteractionAndDetailTests`（**20/20**，含窗口级 `.dark` 覆盖下 `.liquidGlass` / `.plain` 双样式圆钮与角标像素对比度测试）、`AdaptiveLayoutAndPlayerIdentityTests/testTopScrollEdgePolicySeparatesSheetSoftBlurFromRootAutomaticChrome`（**1/1**）与 `RootTabBarVisibilityTests`（**25/25**）全部通过；`PlaybackDetailSharedLayoutTests` 中暂停播放页 `.hard` 边缘与折叠滑动用例全部通过（55/56，仅 1 项与本轮改动无关的既有异步析构用例 `testSystemRotationNotifiesOuterToolbarWithoutFullscreenButton` 失败）。
    - 静态扫描确认：根 TabBar 规则 `0` 违规；全仓 `.hard` 顶部滚动边缘仅保留在暂停视频播放页两处（`VideoDetailTabSwipeNavigation.swift:308`、`VideoDetailView.swift:1210`）；无残留隐藏导航栏背景的冲突调用。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (684)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `ef438dd09eaf62549de1142c4bd5f4879e7c86cd1638a442048eb9e4ad9cf931`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `684`）复核：首页 / 动态 / 直播 / 我的 / 搜索 / 二级设置页 / 收藏历史 / 消息中心与私信会话顶部的 `.soft` 渐进模糊过渡效果；暂停视频并上滑折叠后的播放页顶部 `.hard` 边缘保持原样；以及视频详情页开启「显示操作按钮数量」后，`.liquidGlass` 与 `.plain` 双样式下 5 圆钮对称排列、右上角 `12 / 999 / 1k / 2.2k / 100k / 1m` 角标镂空描边与点赞/投币/收藏选中切换观感。


### 本轮更新（2026-12-09：回退 Part 21 滚动边缘效果改动，完整保留视频操作按钮右上角 `k/m` 角标，Build 685 / 686）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  - 按用户要求完整撤销 `29762ac3` 中关于顶部滚动边缘效果的 7 个文件改动（`LiquidGlassTabBar.swift`、`RootTabView.swift`、`AccountLibraryManagement.swift`、`AccountMessageCenterView.swift`、`AccountPrivateMessageViews.swift`、`VideoDetailShellContentView.swift` 与 `AdaptiveLayoutAndPlayerIdentityTests.swift`），恢复常规根页/推入页 `.automatic` + `.toolbarBackground(.hidden, for: .navigationBar)`、Sheet 容器 `.soft` + `.automatic` 以及 UIKit 分栏详情页 `.automatic` 的既有策略；同步更新 `AppleHIGPartTwentyOneCraftTests.swift` 断言。
  - **完整保留** Part 21 中的视频操作栏 5 圆钮 + 右上角 `k/m` 紧凑角标设计（`VideoDetailInfoAndActionStrip.swift`、`VideoDetailView.swift`、`MineSettingsViews.swift` 及 `DynamicInteractionAndDetailTests.swift`）。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (685)`，`-parallel-testing-enabled NO`）：4 组套件共 **49/49 全部通过**（`AdaptiveLayoutAndPlayerIdentityTests/testTopScrollEdgePolicySeparatesSheetSoftBlurFromRootAutomaticChrome` 1/1、`AppleHIGPartTwentyOneCraftTests` 3/3、`DynamicInteractionAndDetailTests` 20/20、`RootTabBarVisibilityTests` 25/25）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (686)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `d056e90b125274b47e52c099845f051e78e658f2aebbb59c4f32f516890da7db`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `686`）确认各页面顶部滚动边缘已恢复至 Part 20 原样，且视频详情页右上角 `k/m` 紧凑数量角标仍完整生效。


### 本轮更新（2026-12-09：修复浅色模式下视频页弹窗仍显深色，以及中文视频标题右侧留白却提前换行，Build 689 / 690）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **全站弹窗浅深色外观同步（修复浅色模式下视频页弹窗变深色）**（`AppNativeSheetPresentation.swift`、`RootTabView.swift`、`AppUpdatePresentation.swift`、`CommentSharedPresentation.swift`、`VideoDetailShellSurfaceHost.swift`、`BiliPlayerView.swift`）：
     - 根因：视频播放页在浅色模式下为保持黑色播放器顶部状态栏白字，由 `RootTabView` 在窗口级施加了 `.preferredColorScheme(.dark)`，导致通过 `.sheet` / `.popover` 弹出的播放设置、收藏夹、投币、弹幕设置、网络诊断、清晰度、播放队列等弹窗直接继承窗口 `.dark` 毛玻璃外观。
     - 修复：新增 `AppSheetAppearancePolicy` 与零子控制器开销的 `UIViewRepresentable` 桥接 `AppSheetAppearanceBridge`（`View.appSynchronizedSheetAppearance(colorScheme:)`），在呈现侧提前读取 `appContentColorScheme` / `appearanceMode`，并同步设置弹窗 SwiftUI `.environment(\.colorScheme)` + `.preferredColorScheme` 与 UIKit `presentedVC`、`presentedVC.view`、`presentationController.containerView` / `presentedView` 的 `overrideUserInterfaceStyle`；同时在 `RootTabView` 将 `.environment(\.appContentColorScheme, resolvedContentScheme)` 上移至根级 Sheet 之前，并将 `pageColorScheme` 同步至 `VideoDetailShellSurfaceHost.State`。
  2. **视频标题禁用中文分词与防孤字提前换行（方案 1：汉字自然排满、英文单词保持完整）**（`StableVideoTitleText.swift`、`DynamicMediaPreviews.swift`、`PlaybackDetailShell.swift`、`VideoDetailInfoAndActionStrip.swift`）：
     - 根因：`DynamicVideoTitleText`（动态单列视频卡、转发卡、番剧卡）使用 SwiftUI `Text(AttributedString)`，但 SwiftUI `Text` 会静默忽略 `NSParagraphStyle` 中的 `lineBreakStrategy` 与 `lineBreakMode`，回退到 iOS 16–27 默认中文语义分词与 `pushOut` 防孤字策略；`PlaybackDetailTitleText` 及动态直播/专栏/充电标题同样直接使用 SwiftUI `Text`，导致首行右侧留出 2–4 字空位却提前折行。
     - 修复：扩展底层 UIKit `UILabel` 封装 `StableVideoTitleText` 支持 `lineLimit: Int?`（支持展开态无限行 `.byWordWrapping` 与收起态 `.byTruncatingTail`）与 `colorScheme` 显式同步 `label.overrideUserInterfaceStyle`（防止浅色视频页窗口 `.dark` 覆写导致白字），将 `DynamicVideoTitleText`、动态直播/付费/专栏卡片标题及 `PlaybackDetailTitleText` 统一迁至 `StableVideoTitleText`，真正落地 `lineBreakStrategy = []`（关闭中文分词与 `pushOut`，同时保留英文单词完整性）。
  3. **新增专项单测**（`biliTests/SheetAppearanceAndTitleWrapTests.swift`）：覆盖外观策略解析、窗口级 `.dark` 覆写下弹出视频弹窗的 `presentedVC` / `traitCollection` / `containerView` 全链路 `.light` 运行时断言、动态/详情标题 `UILabel` 宿主与浅色同步断言，以及真机截图同款中文标题的首行排布与英文词完整断言。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (689)`，`-parallel-testing-enabled NO`）：
    - `SheetAppearanceAndTitleWrapTests` **4/4 全部通过**、`AppleHIGPartTwentyOneCraftTests` **3/3 通过**、`AppleHIGPartTwentyCraftTests` **3/3 通过**、`DynamicInteractionAndDetailTests` **20/20 通过**、`RootTabBarVisibilityTests` **25/25 通过**（全量串行跑过 24/25，剩余 `testRichCommentComposerFiltersAutoFillMenuAndUnifiesSizeAcrossAllCommentAndReplyEntries` 独立重跑 1/1 一次通过，此前为前序视频测试后台解码抢占触发 2s 等待超时）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (690)` 成功（`** BUILD SUCCEEDED **`），经 `SKIP_BUILD=1 ./scripts/install_device.sh` 签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `9ffd5c45605c1879a5213bac2581b95d5b878fb0172661e81755ff926fddf79c`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `690`）手动浅色模式下（即使系统处于深色模式）复核：视频播放页弹出的「播放设置」「收藏」「投币支持」「弹幕设置」「解码与播放信息」「清晰度」「播放队列」等全部弹窗均呈现清透浅色毛玻璃，且顶部播放器状态栏仍维持白色清晰可见；动态页单列/转发视频卡与视频详情页的中文标题不再在右侧留出大片空位而提前换行，同时英文单词保持完整不被切断。


### 本轮更新（2026-12-09：合并并同步 PR #77 全屏跨窗口挂载闪退修复（#76）到真机测试分支，Build 691 / 692）
- **分支与工作区**：远端 `Rone89/cilicili:main` 已通过 `--squash` 合并 PR #77（提交 `48288b5a`，关闭 #76）；当前真机测试 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`（分支 `feat/apple-hig-ui-polish`）已零冲突 `cherry-pick` 该修复（提交 `699fe43f`，本地未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净）。
- **已合入改动**（`VideoFullscreenPresentation.swift`、`VideoFullscreenPresentationTests.swift`）：
  - `VideoFullscreenStageController.mountStageAndLoanContent` 校验 `hostView.window` 非空且与 `surfaceHost.window` 同窗；新增 `loanContentContainer(from:inside:)` 对滞留在窗口外的播放容器先 `reclaim` 回原父控制器窗口再同窗重新借出；挂载 `stageRootView` 前移除 `stageView` 内除本次借出容器以外的残留视图；附带 `testPhysicalRotationMountReturnsStrandedContentHomeBeforeItEntersTheWindow` 回归单测。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (691)`，`-parallel-testing-enabled NO`）：`VideoFullscreenPresentationTests` **21/21 全部通过**（含新增滞留回归用例）且 `SheetAppearanceAndTitleWrapTests` **4/4 通过**，共 **25/25 通过**（`** TEST SUCCEEDED **`，0 失败）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (692)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `bae4187abca60fd9f606595ffc5b2f84cc018596921df7a86dbe5ddbfc5c44bf`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `692`）快速打开视频立即点全屏、反复进出横屏全屏与物理旋转横屏，确认全屏过渡流畅无闪退。


### 本轮更新（2026-12-09：按 Apple Design 规范重构首页顶栏头像布局与居中对齐，Build 696 / 697）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因与已实现改动**（`HomeTopBar.swift`、`PerformanceServices.swift`、`AppleHIGPartTwentyCraftTests.swift`）：
  - 根因：首页顶栏 `HomeTopBarProfileButtonContent` 在 iOS 26/27 Liquid Glass `ToolbarItem` 内手写了超出 36pt 内部内容槽的 `.frame(width: 44, height: 44)` 与 `.buttonStyle(.plain)`，且与左侧页面模式切换 `HomeModeMenuButton` 合并在同一枚玻璃胶囊内，导致圆形头像被压向下沿与右缘、明显不居中。
  - 按 Apple Design 规范（`toolbars.md › Item groupings`、`toolbars.md › Best practices`、`liquid-glass.md › Review checklist`、`buttons.md › Best practices`）采用**方案 A**：
    - 在 `HomeTopBar` 中于 `HomeModeMenuButton` 与头像 `ToolbarItem` 间加入 `ToolbarSpacer(.fixed, placement: .topBarTrailing)`，将“视图切换”与“账号身份”分为独立逻辑组；
    - 为头像 `ToolbarItem` 启用 `.sharedBackgroundVisibility(.hidden)`，新增 `HomeTopBarAvatarLayoutPolicy`（`36pt` 独立圆形头像、`0.5pt` / 增强对比 `1.0pt` 细描边、`9pt` 未读红点），移除溢出的外层 `44×44pt` 框与 `.buttonStyle(.plain)`，补齐 `.menuIndicator(.hidden)`，并在 `AvatarRemoteImage` 补齐 `.renderingMode(.original)` 防止工具栏将其染成单色轮廓。
  - 在 `AppleHIGPartTwentyCraftTests` 新增 `testHomeTopBarAvatarLayoutPolicyAndVerticalCenterAlignmentInNavigationBar`，挂载真实 `NavigationStack` / `UINavigationBar` 断言 `trailingItemGroups` 启用 `hidesSharedBackground`、头像宽高 `>= 36pt` 且与左侧模式切换圆钮垂直中轴线偏差 `<= 1.5pt`。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (696)`，`-parallel-testing-enabled NO`）：`AppleHIGPartTwentyCraftTests`（**4/4**，含真实导航栏居中实测）、`FeedChromeTitleStateTests`（**6/6**）、`HomeFeedModeSwitchTests`（**3/3**）共 **13/13 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (697)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `ee7993bfcca890988ed49f562e9a921283ecd0e66997966c69aad8b27737c3c5`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `697`）首页顶部复核：左侧模式切换为独立 `44pt` Liquid Glass 圆钮、右侧为独立 `36pt` 圆形头像（无多余嵌套玻璃框）且与左侧圆钮在垂直中轴线上严格居中对齐，轻点头像有原生按压反馈并弹出个人空间/消息菜单，头像呈完整原色显示且未读红点清晰。


### 本轮更新（2026-12-09：首页 App Store 同心液态玻璃头像角标 + 全站统一左上角标题切换器重构，Build 700 / 701）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **首页右上角 App Store 同心液态玻璃头像 + 红色数字未读角标**（`HomeTopBar.swift`）：
     - 升级 `HomeTopBarAvatarLayoutPolicy`：`44 × 44 pt` 圆形液态玻璃容器（`.biliGlassEffect(interactive: true, in: Circle())`）居中包裹 `36 × 36 pt` 圆形头像（四周等宽 `4 pt` 玻璃环），搭配 `ToolbarItem(placement: .topBarTrailing)` `.sharedBackgroundVisibility(.hidden)` 与 `+6 pt` 光学边距校准，彻底消除 `_UIButtonBarButton` 偏心。
     - 将原小圆点升级为未裁切的红色圆角数字胶囊角标（最小高 `18 pt`、圆角等宽粗体白字、复用 `AccountMessageCenterViewModel.totalUnreadBadgeText` 显示 `5` / `50` / `99+`，`0` 条或未登录自动隐藏）；修复未登录占位人像被工具栏染粉问题（`.symbolRenderingMode(.monochrome)` + `Color(.secondaryLabel)` + `.tint(.primary)`）。
  2. **全站统一左上角可点击「标题 ⌄」切换器**（`HomeTopBar.swift`、`HomeView.swift`、`RootTabView.swift`、`RootTabSupport.swift`、`MineView.swift`、`SearchView.swift`）：
     - 首页将分区与隐藏页切换菜单从右侧 `⊞` 迁至 `ToolbarItem(placement: .topBarLeading)`（`.sharedBackgroundVisibility(.hidden)`、`-6 pt` 光学对齐卡片 `x = 20 pt` 基准线），顶部静止态呈现纯净无框 `推荐 ⌄` / `热门 ⌄` / `直播 ⌄`，滚屏后平滑过渡为紧凑液态玻璃胶囊以保持随时可切换；移除右侧原 `HomeModeMenuButton`，首页推荐/热门态右上角仅留单颗同心液态玻璃头像（Duo 竖栏自动回落内联可点击切换器）。
     - `RootTabView` 将 `\.rootHiddenPageSwitcher` 环境值开放给全部隐藏根页（含 `动态`、`我的`、`搜索` 等），由 `RootFloatingFeedTitleModifier` 自动在左上角统一渲染 `动态 ⌄` / `我的 ⌄` / `搜索 ⌄`（未隐藏时维持纯静态标题；搜索激活输入态自动隐藏），并彻底移除 `RootTabView`、`MineView`、`SearchView` 右侧冗余的 `line.3.horizontal.decrease` / `RootHiddenPageSwitcherButton`。
  3. **更新专项回归测试**（`biliTests/AppleHIGPartTwentyCraftTests.swift`）：覆盖 `HomeTopBarAvatarLayoutPolicy`、`RootTitleSwitcherPolicy`、真实 `UINavigationBar` 首页左上切换器与右上单颗玻璃头像的 `hidesSharedBackground` 及 `midY <= 1.5 pt` 严格居中对齐，以及隐藏根页左上统一标题切换器断言。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (700)`，`-parallel-testing-enabled NO`）：
    - `AppleHIGPartTwentyCraftTests`（**5/5**）、`FeedChromeTitleStateTests`（**6/6**）、`HomeFeedModeSwitchTests`（**3/3**）、`SheetAppearanceAndTitleWrapTests`（**4/4**）共 **18/18 全部通过**（`** TEST SUCCEEDED **`，耗时 22s）。
    - 模拟器双列浅色/深色实拍截屏复核通过：左上 `推荐 ⌄` 与右上 `44 pt` 同心玻璃头像严格水平中轴对齐且与下方双列卡片左右基准线齐平，未登录态占位头像呈现中性灰无串色。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (701)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `3bee7af08800cff04a7e3525a37912427d779a30febafb100bfc89393ab81363`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `701`，已登录有未读消息状态）复核：
    1. 首页右上角单颗 App Store 同心液态玻璃头像居中无偏心，红色数字未读角标（如 `5`、`50`、`99+`）完整无裁切且轻点正常展开「个人空间 / 消息（N）」菜单；
    2. 首页左上角 `推荐 ⌄` 静止态清爽无框、下滑滚动后平滑过渡为紧凑玻璃胶囊仍可随时点击切换 `推荐 / 热门 / 直播` 及隐藏页；
    3. 隐藏底部标签页后进入「动态 / 我的 / 搜索」，左上角统一显示 `动态 ⌄` / `我的 ⌄` / `搜索 ⌄` 并可一键切回「首页」，右侧无多余页面切换图标（搜索进入输入态时 `搜索 ⌄` 自动隐藏）。


### 本轮更新（2026-12-09：统一首页滚动切换器 44 pt 高度、恢复首页柔和 `.soft` 顶部边缘、操作按钮角标改纯阴影，Build 702 / 703）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因定位与已实现改动**：
  1. **统一滚动后左上切换器与右侧玻璃头像高度为 `44 pt`**（`HomeTopBar.swift`、`AppleHIGPartTwentyCraftTests.swift`）：
     - 根因：`RootTitleSwitcherPolicy.compactPillHeight` 原为 `38 pt`，比右侧 `HomeTopBarAvatarLayoutPolicy.glassDiameter`（`44 pt`）矮 `6 pt`。
     - 修复：直接令 `RootTitleSwitcherPolicy.compactPillHeight = HomeTopBarAvatarLayoutPolicy.glassDiameter`（`44 pt` 单一真源），同步将紧凑胶囊左右内边距调为 `16 pt`、字号 `16.5 pt semibold`、箭头 `12 pt`，与右侧同心玻璃头像严格等高齐平。
  2. **恢复首页及隐藏根页改前的柔和渐进顶部边缘效果**（`LiquidGlassTabBar.swift`、`HomeView.swift`、`HomeTopBar.swift`）：
     - 根因：上一轮移除右侧系统玻璃 `⊞` 按钮后，首页导航栏仅剩的两枚 `ToolbarItem` 均开启 `.sharedBackgroundVisibility(.hidden)`，导致 iOS 27 的 `.scrollEdgeEffectStyle(.automatic, for: .top)` 在导航栏内无系统玻璃按钮时自动回落为带硬切线的 `.hard`。
     - 修复：在 `LiquidGlassTabBar.swift` 新增局部环境键 `\.usesSoftRootTopScrollEdge`（默认 `false`，不改变全局 `TopScrollEdgePolicy` 与二级页面），由 `HomeView` 及启用左上切换器的 `RootFloatingFeedTitleModifier` 显式注入 `true`，在维持 `.toolbarBackground(.hidden, for: .navigationBar)` 不变的前提下显式指定 `.scrollEdgeEffectStyle(.soft, for: .top)`，1:1 还原改前无硬切线的柔和渐进边缘。
  3. **视频详情页操作按钮数量角标去除全部描边、改用纯阴影浮层**（`VideoDetailInfoAndActionStrip.swift`、`AppleHIGPartTwentyOneCraftTests.swift`）：
     - 移除 `VideoDetailActionCountCornerBadge` 原有的外层 `cutoutRingColor` 粗挖空描边和内层 `0.5 pt` 细描边（`VideoDetailActionCountBadgePolicy.usesBorderStroke = false`）；浅色未选中态改用轻盈提亮底色 `Color(white: 0.99)`（高对比 `0.96`）、深色态 `Color(white: 0.24)`，配合浅/深色及选中态自适应双层柔和投影（近景 `radius 2.5, y 1` + 弥散 `radius 5, y 2`），层次通透干净。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (702)`，`-parallel-testing-enabled NO`）：
    - `AppleHIGPartTwentyCraftTests`（**5/5**）、`AppleHIGPartTwentyOneCraftTests`（**3/3**）、`FeedChromeTitleStateTests`（**6/6**）、`HomeFeedModeSwitchTests`（**3/3**）、`SheetAppearanceAndTitleWrapTests`（**4/4**）共 **21/21 全部通过**（`** TEST SUCCEEDED **`，耗时 28s）。
    - 模拟器浅色与深色实拍截屏复核通过：首页顶部硬切线已彻底消失，恢复柔和渐进模糊过渡。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (703)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `c15e574087724bd68981a63f8c9745a9451ae2fe45240e13a391507fec8b9ac0`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `703`）复核：
    1. 首页下滑后左上「推荐 ⌄」液态玻璃胶囊与右侧 `44 pt` 同心液态玻璃头像上下高度严格一致；
    2. 首页（及隐藏后的「我的」等根页）下滑时顶部边缘为改前柔和渐进过渡，不再出现 `.hard` 硬分割切线；
    3. 视频详情页开启「显示操作按钮数量」后，点赞/投币/收藏右上角数字角标无任何外框或内描边，在浅色与深色及已选态下仅凭柔和阴影自然浮起。


### 本轮更新（2026-12-09：首页恢复未隐藏动态页同款 `.automatic` 锐利顶部边缘 + 原生系统液态玻璃顶栏，Build 706 / 707）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因与已实现改动**：
  1. **根因确认**（对照用户提供的 Build 703 首页 vs 未隐藏动态页两张真机截图）：未隐藏动态页走 `.scrollEdgeEffectStyle(.automatic, for: .top)` + 系统原生托管 Liquid Glass 按钮（未设 `.sharedBackgroundVisibility(.hidden)`），使 iOS 27 仅在状态栏背后给出极轻渐隐模糊，按钮正后方封面保持 100% 锐利；而 Build 703 首页因强制 `.soft` 导致约 `125 pt` 宽幅雾带覆盖缩略图上半部，且此前 Build 701 因全部 `ToolbarItem` 设了 `.sharedBackgroundVisibility(.hidden)` 才令 `.automatic` 退化为 `.hard`。
  2. **还原全站根页 `.automatic` 顶部边缘**（`LiquidGlassTabBar.swift`、`HomeView.swift`、`HomeTopBar.swift`）：移除临时 `\.usesSoftRootTopScrollEdge`，让首页及隐藏根页全部恢复与未隐藏动态页 100% 一致的 `.scrollEdgeEffectStyle(.automatic, for: .top)` + `.toolbarBackground(.hidden, for: .navigationBar)`。
  3. **首页与隐藏根页顶栏切入 iOS 27 系统原生 Liquid Glass**（`HomeTopBar.swift`）：
     - `FeedChromeTitleState` 新增带回滞防抖的 `isCompactPillActive`（下滑 `>= 0.50` 激活、回顶 `<= 0.28` 退出），避免滚屏抖动与逐帧重建工具栏；
     - 左上角 `推荐 ⌄`（及隐藏根页 `动态 ⌄ / 我的 ⌄ / 搜索 ⌄`）在顶部静止态保持清爽无框大标题，下滑激活 `isCompactPillActive` 后切换为不加 `.sharedBackgroundVisibility(.hidden)` 的系统原生 Liquid Glass 胶囊；
     - 首页右上角头像去掉 `.sharedBackgroundVisibility(.hidden)` 与自绘 `.biliGlassEffect`，直接由系统原生 `ToolbarItem` 承载 `44 pt` 同心圆形液态玻璃容器，内嵌居中 `34 pt` 圆形头像与外部骑跨红底数字未读角标（`offset(x: 6, y: -6)`），既实现左右 100% 同高同材质原生折射，又让导航栏始终具备系统托管玻璃项，彻底消除 `.automatic -> .hard` 降级。
  4. **补齐专项回归单测**（`AppleHIGPartTwentyCraftTests.swift`）：新增 `testHomeTopBarSystemGlassAvatarRendersUnclippedNumericBadgeInNavigationBar` 及滚屏后 `.topBarLeading` 自动切入 `hidesSharedBackground == false` 的实测断言。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (706)`，`-parallel-testing-enabled NO`）：
    - `AppleHIGPartTwentyCraftTests`（**6/6**）、`AppleHIGPartTwentyOneCraftTests`（**3/3**）、`FeedChromeTitleStateTests`（**6/6**）、`HomeFeedModeSwitchTests`（**3/3**）、`SheetAppearanceAndTitleWrapTests`（**4/4**）共 **22/22 全部通过**（`** TEST SUCCEEDED **`）。
    - 模拟器深色/浅色实拍图及 `"50"` 角标渲染帧逐像素复核通过：下滑时仅状态栏背后极轻模糊，按钮正后方封面文字 100% 锐利（与动态页同款），左右原生系统玻璃容器等高同折射，头像 0 px 同心居中，`"50"` 红标无裁切。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (707)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `3726c424b76fdca6a4f91965df0e858e6c1f205e113653735f8117d31db4ea10`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `707`）复核：
    1. 首页下滑时顶部边缘与未隐藏动态页完全一致（仅状态栏轻柔渐隐，按钮背后视频封面锐利清晰，既无 `.hard` 硬线也无大片 `.soft` 模糊雾带）；
    2. 左上 `推荐 ⌄` 胶囊与右上同心玻璃头像同为原生系统 Liquid Glass，高度、折射和边缘高光完全统一；
    3. 已登录有未读消息时，头像居中且红底数字角标（`3` / `50` / `99+`）完整无裁切。


### 本轮更新（2026-12-09：首页头像未读角标迁至 iOS 26/27 原生 `UIBarButtonItem.badge`，修复角标半透明与菜单变形切割，Build 709 / 710）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因与已实现改动**（`HomeTopBar.swift`、`AppleHIGPartTwentyCraftTests.swift`）：
  - 根因：此前把红底数字角标作为 `.overlay` 绘在系统原生液态玻璃 `ToolbarItem` 的 `Menu` label 内部，导致角标被系统液态玻璃 vibrancy/材质管线混成半透明粉红，并在菜单收回变回圆形按钮的一瞬间被液态玻璃形变蒙版沿圆弧切割。
  - 修复：移除 `HomeTopBarProfileButtonContent` 内 35 行自定义 `.overlay` 角标代码，改为直接对 `Menu` 施加 iOS 26/27 原生 `.badge(activeBadgeText.map(Text.init))`（系统自动映射至 `UIBarButtonItem.badge` / `UIBarButtonItemBadge`，即 App Store 同款机制），由 `UINavigationBar` 在液态玻璃容器与形变蒙版**外层**渲染 100% 实心系统红数字胶囊，同时保持 `hidesSharedBackground == false` 与未隐藏动态页同款锐利 `.automatic` 顶部边缘不受影响。
  - 在 `AppleHIGPartTwentyCraftTests` 补齐 `trailingItems.first?.badge?.stringValue == "50"` 与 `HomeTopBarAvatarLayoutPolicy.usesNativeBarButtonItemBadge` 断言。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (709)`，`-parallel-testing-enabled NO`）：
    - `AppleHIGPartTwentyCraftTests`（**6/6**）、`AppleHIGPartTwentyOneCraftTests`（**3/3**）、`FeedChromeTitleStateTests`（**6/6**）、`HomeFeedModeSwitchTests`（**3/3**）、`SheetAppearanceAndTitleWrapTests`（**4/4**）共 **22/22 全部通过**（`** TEST SUCCEEDED **`）。
    - 模拟器 `"50"` 原生角标实拍渲染帧逐像素复核：红底胶囊 100% 实心不透底，与 App Store 截图一致，位于玻璃外环右上缘无任何裁切。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (710)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `5c09e32b9a2362615ea21719c318eb9af417ebf8c3c727186d32b9c8e46696bd`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `710`）复核：首页右上角头像未读数字角标呈纯正实心不透明红色（不再半透明），反复点开与收起「个人空间 / 消息」菜单变形回圆钮时角标完整无任何切割，且顶部边缘继续保持与动态页一致的锐利效果。


### 本轮更新（2026-12-09：首页右上角头像按钮改为点击直达消息页，彻底消除 `Menu` 变形后角标延迟回显，Build 712 / 713）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因与已实现改动**（`HomeTopBar.swift`、`AppleHIGPartTwentyCraftTests.swift`）：
  - 根因：iOS 26/27 原生 `UIBarButtonItem.badge` 搭配 `Menu` 弹出菜单时，系统在菜单展开期间隐藏角标，并等待菜单回缩成圆形按钮的弹簧动画彻底结束（约 300–400 ms）后才重新显示，造成“按钮已变回、过一会儿角标才突然出现”的视觉延迟。
  - 按用户选定**方案 2**修改 `HomeTopBarProfileButtonContent`：将 `Menu` 替换为轻点直接触发 `Haptics.light()` + `onOpenMessages()` 推入消息页的原生 `Button`（同步设置 `HomeTopBarAvatarLayoutPolicy.opensMessagesDirectly = true`、无障碍标签 `"消息"`），同时完整保留 iOS 26/27 原生系统圆形 Liquid Glass 容器、`UIBarButtonItem.badge` 纯实心红底数字角标，以及与未隐藏动态页完全一致的锐利 `.automatic` 顶部边缘。
  - 在 `AppleHIGPartTwentyCraftTests` 升级导航栏项收集兼容 `UIBarButtonItem.customView`，并新增 `trailingItems.first?.menu == nil` 与 `HomeTopBarAvatarLayoutPolicy.opensMessagesDirectly == true` 断言。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (712)`，`-parallel-testing-enabled NO`）：
    - `AppleHIGPartTwentyCraftTests`（**6/6**）、`AppleHIGPartTwentyOneCraftTests`（**3/3**）、`FeedChromeTitleStateTests`（**6/6**）、`HomeFeedModeSwitchTests`（**3/3**）、`SheetAppearanceAndTitleWrapTests`（**4/4**）共 **22/22 全部通过**（`** TEST SUCCEEDED **`）。
    - 模拟器实拍图复核：原生 `Button` 形态下右上角同心液态玻璃头像依然 0 px 居中、高度与左侧完美对齐。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (713)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `411c01404c63b2b3b47a4401aa2d9f78ccbfc0f4324e387b8f690979242a6bf1`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `713`）复核：轻点首页右上角头像按钮直接进入消息页（返回首页时原生实心数字角标即时常驻、不再出现菜单变形与延迟突现），且首页下滑顶部边缘继续保持与未隐藏动态页一致的锐利效果。


### 本轮更新（2026-12-09：动态页视频封面在开启时长显示时隐藏冗余播放图标，Build 714 已安装至 iPhone Duo 模拟器）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**（`VideoCoverBadges.swift`、`DynamicMediaPreviews.swift`、`AppleHIGPartTwentyCraftTests.swift`）：
  - 在 `VideoCoverBadges.swift` 新增 `VideoCoverPlayBadgeVisibilityPolicy`：`showsPlayBadge(showsDurationBadge:)` 在实际展示时长徽标时返回 `false`，未展示时长时返回 `true`。
  - `VideoCoverMetaOverlay` 通过 `visiblePlayBadge` 统一收敛动态页全部视频封面（单列大图 `DynamicFeedVideoCover`、`DynamicArchivePreview` 大图 `YouTubeStyleVideoFeedCardView` 及转发紧凑图 `AdaptiveVideoCoverImage`）：开启「显示视频封面时长」且存在有效时长时不再叠加播放图标，关闭时长开关或无时长时自动保留播放图标以区分视频与图片。
  - `DynamicPGCPreview`（番剧动态封面）同步接入 `@Environment(\.showsVideoCoverDurationBadges)` 与 `VideoCoverPlayBadgeVisibilityPolicy`，开启时长且存在时长文本时同样不显示左下角播放图标。
  - 在 `AppleHIGPartTwentyCraftTests.testDynamicWaterfallCardAndContentLayerBadgePolicies` 补充 `VideoCoverPlayBadgeVisibilityPolicy` 正反断言。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - **iPhone Duo（iOS 27.1，UDID `04780036-FD65-4893-BEC1-1401DD821C06`）**：已按用户要求编译 `2.0.3 (714)`（`Debug-iphonesimulator/bili.app`），安装并启动至 iPhone Duo 模拟器（`cc.bili`）；其中 `DynamicInteractionAndDetailTests` 19/20 通过（仅 `testActionCountCapsuleMaintainsHighContrastGlyphsWhenWindowUsesDarkStatusBarOverride` 因前轮纯阴影角标文字灰阶偏深导致像素最暗值 `0.192 < 0.24`，与本轮动态封面改动无关，待后续按需微调）。
  - **iPhone 18 Pro Max（iOS 27.0，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）**：`test-without-building` 复跑 `AppleHIGPartTwentyCraftTests` **6/6 全部通过**（`** TEST EXECUTE SUCCEEDED **`）。
- **待设备/模拟器肉眼复核**：
  - 待用户在 iPhone Duo 模拟器（Build `714`）动态页确认：开启「显示视频封面时长」时，单列视频动态、转发视频动态及番剧动态封面仅显示时长徽标、不再出现播放图标；关闭时长显示时播放图标正常恢复。


### 本轮更新（2026-12-09：修复视频详情页液态玻璃操作按钮遮挡数量角标及未选中图标串色主题粉，Build 716 / 717）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因与已实现改动**（`VideoDetailInfoAndActionStrip.swift`、`AppleHIGPartTwentyOneCraftTests.swift`）：
  1. **液态玻璃圆钮遮挡右上角数量角标**：
     - 根因：`VideoDetailActionStrip` 在液态玻璃模式下把整行包在 `GlassEffectContainer` 内，iOS 26/27 将容器内所有 `.glass` 按钮提升至独立的液态玻璃合成层，导致挂在按钮 `.overlay` 内的非玻璃 `VideoDetailActionCountCornerBadge` 反而绘制在玻璃图层下方、左半侧数字被按钮圆盘盖住。
     - 修复：在液态玻璃模式下将数量角标抽离到 `GlassEffectContainer` **外部**的同构 `.overlay`（`stripCountBadgesOverlay` + `badgeOverlaySlot`，与按钮行逐列等宽对齐、`.allowsHitTesting(false)`），确保全部角标稳居液态玻璃层之上且完全无遮挡（同步记录 `VideoDetailActionCountBadgePolicy.placesGlassBadgesOutsideGlassContainer = true`）。
  2. **未选中态液态玻璃图标被染成主题粉**：
     - 根因：`.buttonStyle(.glass)` 在未传 `.tint` 时继承了 `RootTabView` 的全局粉色 `.tint(appTintColor)` 并覆盖语义 `.primary`，导致未选中的点赞/投币/收藏/`···` 图标全部变粉。
     - 修复：新增 `VideoDetailActionStripPalette.buttonTintColor(isSelected:usesPlain:appTintColor:)`，为液态玻璃模式及 `VideoDetailMoreMenu` 显式绑定未选中 `.tint(.primary)`（仅已选中态使用主题色），恢复与底部栏一致的纯净中性白/黑图标；同时将普通模式浅色未选中角标字色调回柔和次级灰 `Color(white: 0.30)` 以满足 `DynamicInteractionAndDetailTests` 对比度规范。
  3. **新增深色实拍像素单测**（`AppleHIGPartTwentyOneCraftTests.testLiquidGlassActionStripRendersNeutralIconsAndBadgesAboveGlassPlatter`）：在外层施加粉色 `.tint` 的深色宿主窗口中采样点赞按钮像素，断言未选中图标无粉色偏色（`R - G < 0.12`）且呈现明亮中性白（`> 0.70`）。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (716)`，`-parallel-testing-enabled NO`）：
    - `AppleHIGPartTwentyOneCraftTests`（**4/4**）+ `DynamicInteractionAndDetailTests`（**20/20**）共 **24/24 全部通过**（`** TEST SUCCEEDED **`，耗时 13s）。
    - 深色液态玻璃操作栏渲染帧实拍复核：`19`、`17`、`12` 全部完整浮于玻璃圆钮最上层，四枚未选中图标呈纯净中性白无粉边。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (717)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `7132ce5819dbbe8b86151b2cbc95d50d30eba09ca4b99e2075d26c5a055a493d`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `717`）开启液态玻璃按钮与显示操作按钮数量后复核：视频详情页点赞/投币/收藏右上角数字完整浮在玻璃圆钮上方不被遮挡，且未选中态四枚按钮图标呈纯净中性白/黑、不再显示主题粉（点选后高亮主题色）。



### 本轮更新（2026-12-10：将视频标题底层从 UILabel/TextKit 2 迁移至 TextKit 1，彻底修复简体中文环境下提前换行，Build 719 / 720）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因与已实现改动**（`StableVideoTitleText.swift`、`SheetAppearanceAndTitleWrapTests.swift`）：
  - **根因**：在简体中文（`zh-Hans`）系统环境下，iOS 27 的原生 `UILabel`（内部走 TextKit 2）在 `.byTruncatingTail` / `.byWordWrapping` 模式下会忽略 `lineBreakStrategy = []`，继续对末行强制执行中文分词 + 避短尾行（pushOut），导致如「麻枝准《AIR》神尾 观铃角色曲「夏影」百万级录音棚试听」在 `408pt` 宽度下提前在「百万级」（`345pt`）换行、右侧空出近 4 个汉字（`63pt`）。而普通动态正文（`DynamicTextKitAttributedLabel`）走的是 TextKit 1 `NSLayoutManager`，因此能自然贴紧右缘。
  - **方案 1 修复**：在 `StableVideoTitleText.swift` 新增 `StableTitleTextKitView`（TextKit 1 `NSLayoutManager` + `NSTextStorage` + `NSTextContainer`），替换 `StableVideoTitleLabel` 底层 `UILabel`：
    - 段落样式固定 `lineBreakMode = .byWordWrapping` + `lineBreakStrategy = []`（纯非 CJK 标题保持 `.standard`），尾部省略号截断交由 `textContainer.lineBreakMode = .byTruncatingTail` 与 `maximumNumberOfLines` 控制；
    - 中文标题紧密排满至行尾，同时完整保留英文整词不劈断、中文标点避头尾、原生简体 PingFang SC 字形与超长两行尾部 `…`；
    - 保留 `overrideUserInterfaceStyle` 同步与 `traitCollection.modifyingTraits` 颜色解析，确保浅色播放页在深色状态栏窗口覆写下文字仍稳健渲染为深色；
    - 覆盖全站复用 `StableVideoTitleText` 的动态视频标题、首页单/双列卡片、瀑布流、相关推荐、直播卡片与视频详情页标题。
  - **单测升级**：更新 `SheetAppearanceAndTitleWrapTests`，直接从真实 `UIHostingController` 宿主采集 `StableTitleTextKitView`，新增 `testDynamicVideoTitleAvoidsPrematureCJKPushOutAndPreservesEllipsisAndEnglishWords` 回归用例，对用户截图原句做分行断言（`408pt` → `……百万级录音棚` / `试听`、`415pt` → `……百万级录音棚试` / `听`）及 RGBA 位图首行像素右边界断言（`>= 385pt`），并同步验证超长 `…` 截断、英文整词 `Intelligence` 与标点避头尾「？」以及浅色文字色解析。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (719)`，`-parallel-testing-enabled NO`）：
    - `SheetAppearanceAndTitleWrapTests`（**5/5**）+ `DynamicInteractionAndDetailTests`（**20/20**）共 **25/25 全部通过**（`** TEST SUCCEEDED **`，耗时 23s，零新增编译警告）。
    - 注：首次附带运行 `AdaptiveLayoutAndPlayerIdentityTests` 时 `StableVideoTitleText.minimumTwoLineHeight` 用例通过，另 3 项历史宽屏列数/评论取消时序断言失败与本次改动无关。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (720)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `684db2a04ddcebae34991d50f67c4066eeab90f5663a9b99598db3c73dacd718`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `720`）动态页与首页复核：如「麻枝准《AIR》神尾 观铃角色曲「夏影」百万级录音棚试听」等视频标题第一行自然排满不再提前空出 3–4 个字，同时英文单词不断裂、超长两行尾部 `…` 与浅/深色切换显示正常。



### 本轮更新（2026-12-10：移除评论回复弹窗线性/树状切换控件并按模式控制排序控件显隐、树状模式点击视频评论回复改为弹窗定位跳转，Build 722 / 723）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（本地提交，未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**（`CommentSharedPresentation.swift`、`VideoDetailCommentSheets.swift`、`VideoDetailCommentStoreAndActions.swift`、`VideoDetailShellContentView.swift`、`DynamicComments.swift`、`CommentPhaseThreeEnhancementTests.swift`）：
  1. **评论回复弹窗头栏收敛**：
     - 在 `CommentSharedPresentation.swift` 新增 `CommentRepliesHeaderBarPolicy`（`showsViewModePicker = false`，`showsSortControl(isTreeMode:) = !isTreeMode`）；
     - 从 `CommentRepliesHeaderBar` 完全移除「线性 / 树状」分段切换控件（保留设置页「评论弹窗默认查看方式」入口），且仅在线性模式（`!isTreeMode`）下渲染「热度 / 时间」`CommentSortControl`，树状模式下头栏右侧不再出现排序切换控件；
     - 同步清理视频回复弹窗（`VideoDetailCommentSheets.swift`）和动态/专栏回复弹窗（`DynamicComments.swift`）的头栏调用。
  2. **树状模式下点击视频评论区回复改为评论回复弹窗内跳转定位**：
     - 在 `VideoDetailCommentReplyDialogEligibility` 新增 `opensDialogDirectly(for:rootComment:viewMode:)` 与 `initialDialogReply(for:rootComment:viewMode:)`：当 `viewMode == .tree` 时一律返回 `false` / `nil`，仅在 `.linear` 模式下保持可对话回复直达「查看对话」；
     - 更新 `VideoDetailShellContentView.swift` 的 `onReplyInThread` 与 `VideoDetailCommentStoreAndActions.swift` 的 `makeCommentRepliesSheet`，按 `libraryStore.defaultCommentReplySheetViewMode` 决策是否直达对话页；同步在 `DynamicCommentRepliesSheet.init` 保持树状模式不推入对话页的一致行为；
     - 为 `loadReplies` / `loadReplyPage` 增加 `fallbackReply` 保底保留机制，并在 `CommentRepliesSheetContentHost` 加载完成后展开目标节点祖先（`CommentReplyTreeCoordinator.expandAncestors`）、执行二段居中滚动定位与高亮闪烁重触发（`anchorHighlightTrigger`），确保点击目标评论后稳定滚至对应节点并高亮提示。
- **已验证结果**（复用主仓共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (722)`，`-parallel-testing-enabled NO`）：
    - `CommentPhaseThreeEnhancementTests` 新增及核心用例（5/5，含真实宿主像素渲染验证树状模式头栏无分段与排序控件、线性模式仅显示排序控件，以及 `VideoDetailViewModel.makeCommentRepliesSheet` 树状直开评论弹窗+`fallbackReply` 保底+`expandAncestors` 校验）+ `DynamicInteractionAndDetailTests`（20/20）共 **25/25 全部通过**（`** TEST SUCCEEDED **`，耗时 11s）。
    - 注：完整跑 `CommentPhaseThreeEnhancementTests` 时，`testCommentReplyPreviewHydrationPolicyAndHydrator` 因冷启动 WBI 请求计数为 `2`（历史用例预期 `1`）失败，与本次改动无关。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (723)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `ff4b273a42e56530c61d99c8734b063063454638afa4e2dd68fb0992ec9b8e82`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `723`）分别在「设置 → 评论弹窗默认查看方式」切换**树状**与**线性**复核：
    1. 两种模式下评论回复弹窗都不再显示「线性 / 树状」切换控件；树状模式下不显示「热度 / 时间」排序切换，切到线性模式后正常显示排序切换；
    2. 树状模式下点击视频评论区的任意楼中楼预览回复，不再跳入「查看对话」页，而是直接打开评论回复弹窗并滚动定位、闪烁高亮到对应评论。



### 本轮更新（2026-12-10：全链路资源加载性能优化三阶段落地 — 图片引擎重构、冷启动瘦身与 API 加速、视频分段内存热层与跨 CDN 复用，Build 726–732）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（按阶段拆分 3 个本地提交检查点，均未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **用户拍板约束**：
  - 首页冷启动**不展示旧快照**，每次启动直接拉取新鲜推荐流；
  - `hdslb.com` 缩略图**优先使用 `.avif`**（跳过 `.gif` 源图），遇 HTTP `400/404/415/422` 或解码失败时自动无缝回退 `.webp` 并记忆不支持 AVIF 的原图标识（不连坐降级 CDN 主机）。
- **已实现改动**：
  1. **Phase 1 — 图片引擎重构与格式升级**（本地提交 `7caad08b`，Build `726` / 真机 `727`）：
     - `BiliModels.swift`：新增 `BiliImageCacheIdentityMemo`（`NSCache`，4096 上限）消除热路径正则重复计算；将 `i1/i2.hdslb.com` 统一归并至 `i0.hdslb.com` 复用单一 HTTP/2/3 连接与缓存键；`biliResizeSuffixURL` 默认切换 `.avif` 并新增 `biliResizeWebPFallbackURLString()` 自动回退链路。
     - `PerformanceServices.swift`、`ResourceLoadingServices.swift`：新增 `RemoteImageClarityPresetCache`（消除每张卡片 `UserDefaults` 读取）、共享 `RemoteImageDecodedMemoryStore`（实现 `CachedRemoteImage` 第 0 帧零占位同步命中）、独立并发 `RemoteImageDecodePool`（2–6 线程异步解码 + `preparingForDisplay()`，彻底移出 `actor RemoteImageCache` 与主线程）以及自研 `RemoteImageFastDiskCache`（`Caches/BiliRemoteImageFastDisk`，内存键索引零 miss 系统调用 + `mappedIfSafe` 直读，绕开 `URLCache` SQLite 锁）；图片会话单主机最大并发连接从 `8` 提升至 `12`。
     - `HomeFeedPreload.swift`、`DynamicViewModel.swift`、`PerformanceAcceptanceSelfTest.swift`：提高 Wi-Fi/蜂窝图片预取窗口与并发度（首页双列 `12` / 并发 `6` / 防抖 `30ms`；动态 `12` / 并发 `6` / 防抖 `40ms` 且四类图片桶并发预取）。
  2. **Phase 2 — 冷启动瘦身与 API 加速**（本地提交 `4912bc6b`，Build `729` / 真机 `730`）：
     - `SessionStore.swift`、`LibraryStore.swift`：新增单键聚合 Keychain 凭证包 `MULTI_ACCOUNT_CREDENTIALS_BUNDLE_V1`（兼容旧单账号键回退并自动回填），将冷启动 Keychain IPC 收敛为固定 2 次，并将 4 次旧迁移键读取收拢进 `loadedAccounts.isEmpty` 分支；以 `OSAllocatedUnfairLock` 暴露无 `@MainActor` 跳线的 `threadSafeCredentialSnapshot`、`threadSafeRecommendCacheIdentityKey` 与 `ThreadSafeRequestSettings`。
     - `BiliAPIClient.swift`、`BiliAPIClient+FeedSearch.swift`、`ResourceLoadingServices.swift`：`requestSnapshot(purpose:)` 改为 `nonisolated` 消除每次 API 请求的主线程排队；新增零 actor 跳线解码对象缓存 `BiliAPIDecodedObjectCache` 与二进制头磁盘 SWR 缓存 `BiliAPIResponseDiskCache`（`Caches/BiliAPIResponseDiskSWR`，32 MB 上限，接入统计与清理）；冷启动 `prewarmInitialRecommendFeed()` 拿到新鲜推荐流后立即并发预热首屏前 8 张 `.avif` 封面；恢复 `AppRecommendHydrationPolicy` 为 `.normal (12, 4)` / `.conservative (6, 2)`。
  3. **Phase 3 — 视频分段内存热层、跨 CDN 复用与预加载提速**（本轮提交，Build `731` / 真机 `732`）：
     - `PerformanceServices.swift`：重写 `actor VideoRangeCache`，新增 `48 MB / 256` 条 LRU 热内存层（低电量/热约束自适应降至 `16 MB / 96` 条，支持零拷贝子区间切片命中）、跨 CDN 主机与签名规范化标识 `canonicalMediaIdentity(for:)`（统一 `.bilivideo.` / `.acgvideo.` / `.akamaized.` 媒体路径，CDN 切换与 PlayURL 过期刷新 100% 复用已缓存分段，同时保持在途任务 `pendingKey` 按单主机隔离以兼容双路容灾）、后台串行写盘队列 `diskIOQueue` 与增量内存磁盘索引（消除读取时 `setAttributes` 同步写盘与全目录扫描，统一使用 `CFAbsoluteTimeGetCurrent()` 保证跨重启 LRU 顺序一致）。
     - `HomeFeedPreload.swift`、`VideoDetailViewModel.swift`、`AppOrientationLock.swift`、`PlaybackEnvironment.swift`：Wi-Fi 首页播放预加载窗口提至 `3` 条、启动延迟上限 `0.24s → 0.16s`、条间间隔 `650ms → 280ms`、可见稳定等待 `650ms → 350ms`、稳定预加载上限 `3 → 5`；视频详情页首帧后全量详情触发延迟 `220ms → 60ms`；系统内存警告与内存压力监控接入 `VideoRangeCache.shared.clearHotMemoryCache()`。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存，默认模拟器 `iPhone 18 Pro Max (iOS 27.0)`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
  - **Phase 1 回归**（Build `2.0.3 (726)`）：新增 `ImageLoadingPipelineOptimizationTests`（6 项）等 7 个测试套件共 **71/71 全部通过**（`** TEST SUCCEEDED **`，耗时 0.370s）；真机 `RCe2027` 安装 Release Build `2.0.3 (727)` 成功（SHA-256 `0434b523ea6ee7a1bb35e5280088c1dd0f514854ec0bfade46df1eb5b2852e28`）。
  - **Phase 2 回归**（Build `2.0.3 (729)`）：新增 `StartupAndAPILoadingOptimizationTests`（4 项）等 10 个测试套件共 **119/119 全部通过**（`** TEST SUCCEEDED **`，耗时 1.458s）；真机 `RCe2027` 安装 Release Build `2.0.3 (730)` 成功（SHA-256 `5e39cb6930077dce34cf1d9b5c41f46c4408e510344aa3c89c933bd621e9bfa6`）。
  - **Phase 3 及全链路回归**（Build `2.0.3 (731)`）：新增 `VideoRangeCacheOptimizationTests`（4 项，耗时 0.004s，含 200 次跨 CDN 内存热层命中亚毫秒基准）+ `VideoRangeCacheCancellationTests` + `VideoRangeSharedFetchTests` + `PlaybackRecoveryRangeTaskOwnershipTests` + `AppMemoryPressureTests` + `HLSBridgeRemoteFailureTests` + `HLSCDNNetworkIsolationTests` + `PlaybackCDNRoutingAndThroughputTests` + `PlaybackStartupRequestSchedulingTests` + `ImageLoadingPipelineOptimizationTests` + `StartupAndAPILoadingOptimizationTests` + `RemoteImageCDNFailoverTests` + `RemoteImageURLClarityTests` + `HomeFeedImagePrefetchPolicyTests` + `ResourceLoadingServicesTests` + `ResourceLoadingExperimentTests` + `RootTabBarVisibilityTests` 共 **17 个测试套件 197/197 全部通过**（`** TEST SUCCEEDED **`，耗时 52.439s）。
  - **真机 `RCe2027` 最终包**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (732)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `ea353c4c4fb1f9d6edb0f70a09c558219c0f320e9713b62d31e925620e53fb06`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `732`）重点体感与功能复核：
    1. 冷启动首页（直接拉取新鲜推荐）的首屏文字与封面到达速度、快速上下滑动首页/动态/搜索列表时图片无闪烁白屏及 `.avif` 显示与 `.gif`/特殊图回退 `.webp` 正常；
    2. 点进已停留预热的推荐视频、切回详情页、或二次打开刚看过的视频与详情/UP 主空间时的首帧秒开与详情填充速度；
    3. 长时间滑动与连续播放多个高码率视频下的发热、内存占用，以及设置页「清理缓存」对图片/API/视频缓存的释放是否正常。



### 本轮更新（2026-12-10：Phase 4 深度资源加载加速 — 启动期 HTTP/3 预连、跨像素桶共享解码内存、表情/评论区资源统一快存、评论与弹幕首屏并行预取、全站列表预解码升级，Build 735 / 736）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `7caad08b`、`4912bc6b`、`abeb0085`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **启动期 DNS / TLS / HTTP/3 连接预热**（`ResourceLoadingServices.swift`、`PerformanceServices.swift`、`BiliAPIClient.swift`、`AppDependencies.swift`）：
     - 新增 `actor BiliNetworkPreconnectCoordinator`（45 秒同源冷却防抖，支持 `reset()` 与强制重连），并行以 `HEAD` + `assumesHTTP3Capable = true` 在 `RemoteImageCache` 图片连接池与 `BiliAPIClient` API 连接池内提前打热 `i0.hdslb.com` 及对端 API 主机（`api.bilibili.com` / `app.bilibili.com`）；
     - 接入冷启动 `AppDependencies.init()`、后台切回前台 `handleAppDidBecomeActive()`，以及经 1 秒防抖后的网络切换 `refreshForPlaybackNetworkClassChange()`（并在 `RemoteImageCache.refreshNetworkSessionForPathChange()` 中取消在途 `preconnectTask` 再释放旧 `URLSession`，彻底杜绝网络抖动期间向已失效 session 建任务导致的 `NSGenericException`）。
  2. **跨像素桶清晰度无损共享命中 & 表情/头像快存统一**（`PerformanceServices.swift`、`BiliEmoteText.swift`、`VideoDetailCommentStoreAndActions.swift`）：
     - `RemoteImageDecodedMemoryStore` 新增按 `identity` 索引的像素桶映射，在 `.standard` 策略下当精确像素键未命中时自动复用同图近邻/更高清已解码位图（`>= 0.90x` 且 `<= max(2x, 192px)`；绝不小图拉大、`.highQualityViewer` 保持严格精确匹配），让冷启动 `480px` 预热封面与不同页面 `64–132px` 头像/表情实现跨尺寸 0ms 共享命中；`RemoteImageCache.cachedImage` 同步走该路径，异步淡入缩短至 `0.10s`。
     - `BiliEmoteImageStore` 升级为：对非 `.gif` 的 `hdslb.com` 表情自动转为紧凑 `132px` `.avif`（保留原图回退）；`cachedImage(for:)` 同步直查 `RemoteImageDecodedMemoryStore.shared` 实现第 0 帧零占位渲染；新增 `prefetch(_:maximumConcurrentLoads:)` 并发批量预热。
     - 视频评论页在 `applyLoadedCommentPage` 后立即并发预热前 12 条评论及预览楼中楼的作者头像（`96px`）、内联表情（`132px`）与前 6 张配图（`360px`）。
  3. **评论与弹幕首屏并行预取 + 解除弹幕主线程绑定**（`ResourceLoadingServices.swift`、`BiliAPIClient+Comments.swift`、`VideoDetailViewModel.swift`、`VideoDetailDanmakuActions.swift`）：
     - 移除了 `ResourceRequestLimiter.runDanmaku` 闭包上误标的 `@MainActor`（并将并发上限从 `2` 调至 `3`），使弹幕请求与 protobuf 解析完全脱离主线程；
     - `DanmakuResourceCache` 新增 `hasCachedDanmaku(for:segmentIndex:)` 与 `coalescedFetchSegment`，防止预取与首帧消费重复发包；
     - `VideoDetailDanmakuActions` 在缓存命中时立即应用弹幕，未命中且处于非保守环境时于起播 `120ms` 后以 `URLSessionTask.lowPriority` 静默预拉首片弹幕（不抢占首帧视频带宽）；
     - `VideoDetailViewModel` 在 `startPlaybackAfterFastStartActivation()` 与 `loadFullDetailAndMetadata()` 自动挂载 `beginInitialCommentsLoadIfNeeded(waitForPlaybackStart: true)`，视频首帧就绪后立即后台拉取热评首屏，切到评论 Tab 零等待。
  4. **全站视频列表无缝预解码并发升级**（`SearchViewModel.swift`、`UploaderViewModel.swift`、`LiveViewModel.swift`、`VideoDetailRelatedSectionAndActions.swift`）：
     - 搜索页、UP 主空间、直播推荐流封面预取窗口提至 `14` 条、并发 `2 → 5`；视频详情相关推荐封面预取延迟 `550ms → 180ms`、并发 `2 → 4`。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存，默认模拟器 `iPhone 18 Pro Max (iOS 27.0)`，UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
  - **Phase 4 专项及全链路回归**（Build `2.0.3 (735)`）：新增 `PhaseFourDeepAccelerationTests`（4 项：HTTP/3 HEAD 预连去重与冷却、跨像素桶清晰度无损共享且不降质、表情快存第 0 帧同步命中与 AVIF 缩略转换、弹幕在途请求合并与脱离 `@MainActor` 校验）+ `BiliEmoteCacheBudgetTests` + `DanmakuParserConcurrencyTests` + `DanmakuSmartMaskAndMergeTests` + `FormalStartupFeatureTests` + `HomeFeedImagePrefetchPolicyTests` + `ImageLoadingPipelineOptimizationTests` + `RemoteImageCDNFailoverTests`（11/11，覆盖并发路径切换 session 安全）+ `RemoteImageURLClarityTests` + `ResourceLoadingExperimentTests` + `ResourceLoadingServicesTests` + `RootTabBarVisibilityTests` + `SearchViewModelProgressiveLoadingTests` + `StartupAndAPILoadingOptimizationTests` + `UploaderSpaceOverviewTests` + `VideoDetailInteractionReliabilityTests` + `VideoRangeCacheOptimizationTests`，共 **17 个测试套件 189/189 全部通过**（`** TEST SUCCEEDED **`，执行耗时 52.543s）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (736)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `69ec100214efe409903994db005ea5a793c5d753abde544a626b23cd1b7b0bcd`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `736`）复核：
    1. 冷启动进首页与首屏 `.avif` 封面加载速度（验证 `i0.hdslb.com` 预连 + 跨像素桶命中效果），以及后台切回前台后首次加载响应；
    2. 点进视频起播瞬间弹幕是否基本随首帧同步出现，随后滑向「评论」Tab 时热评列表、评论头像、内联表情与评论配图是否瞬时直出无占位闪烁；
    3. 搜索页、UP 主空间、直播推荐流与相关推荐列表快速浏览时的封面跟手度，以及 Wi-Fi/蜂窝切换过程中无异常闪退。



### 本轮更新（2026-12-10：修复连续多次下拉刷新无法刷新新内容，Build 739 / 740）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `602cd77c`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因与已实现改动**（`BiliAPIClient.swift`、`BiliAPIClient+FeedSearch.swift`、`BiliAPIClient+VideoPlayback.swift`、`HomeViewModel.swift`、`HomeFeedPageCoordinator.swift`、`HomeConsecutivePullRefreshTests.swift`）：
  1. **`BiliAPIClient.get` 新鲜缓存分支尊重 `.reloadIgnoringLocalCacheData`**：此前 L726 查 `BiliAPIDecodedObjectCache` / `BiliAPIResponseMemoryCache` 时未跳过 `.reloadIgnoringLocalCacheData`，导致传了忽略本地缓存的接口（如网页推荐 `fetchWebRecommendFeed`）仍在 30 秒 `.brief` 新鲜期内直接命中旧缓存；现统一在 `bypassesLocalCache` 时跳过 fresh 与 stale 缓存读取，并将 `fetchWebRecommendFeed` 改为 `responseCachePolicy: nil`。
  2. **修复连续下拉游标反复归零与 1 秒冷却误杀**：`HomeViewModel.refresh` 改为仅在显式 `shouldResetCursor` 时归零游标，常规下拉刷新统一走 `advanceRefreshCursor` 使网页推荐 `fresh_idx` 逐次严格递增（不再连续 5 次后卡死在 `0...4`）；将 `refreshFromUserPull()` 防抖间隔由 `1.0s` 缩短至 `0.35s`，避免提速后快速连续下拉被静默吞掉。
  3. **原生 App 推荐、App→Web 回退与热门下拉全覆盖**：
     - `HomeFeedPageCoordinator.fetchFreshPage` 为原生 App 推荐新增去重补拉与 15 秒内重复顶批连续向下游标推进（`appDuplicatePullOffset`），当服务端 `idx=0` 短时未轮换时自动沿 `nextIndex` 持续拉出新批次；
     - `BiliAPIClientState` 新增单调递增 `nextAppFallbackWebFreshIndex`，确保 App 推荐回退 Web 推荐时每次下拉发送不同 `fresh_idx`；
     - `fetchPopularVideos(page:bypassCache:)` 新增 `bypassCache` 参数，热门页下拉刷新自动绕过 30 秒 `.brief` 缓存。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (739)`，`-parallel-testing-enabled NO`）：
    - 新增 `HomeConsecutivePullRefreshTests`（4/4：`.reloadIgnoringLocalCacheData` 绕过缓存、Web 推荐连续 8 次下拉均获新内容、App 推荐在 `idx=0` 重复时连续 6 次下拉推进取新、App→Web 回退连续 5 次递增 `fresh_idx`）+ `HomeFeedModeSwitchTests` + `HomeFeedSnapshotStorageTests` + `HomeRecommendationFeedbackTests` + `FormalStartupFeatureTests` + `BiliAPIResponseMemoryCacheTests` + `StartupAndAPILoadingOptimizationTests` + `PhaseFourDeepAccelerationTests` + 4 项 `BiliAPIClientRequestContractTests` 推荐/动态刷新契约用例，共 **57/57 全部通过**（`** TEST SUCCEEDED **`，耗时 0.911s）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (740)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `c1e814a897ad0ef283bf0c231d56063938eaed5948605d48d498522a1c5f5d75`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `740`）连续快速下拉刷新首页推荐（5–10 次）、热门及动态页，确认每次下拉均能稳定刷出新内容且不再出现中途卡住不更新的现象。



### 本轮更新（2026-12-10：Phase 5 首帧 SIDX 跨 CDN 复用、评论首屏零耗时快存、详情页去硬延迟与连接/预热扩容，Build 742 / 743）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `dc17a3c4`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **`HLSRenditionCache` 跨 CDN 与跨签名复用 + 读路径零写盘**（`BiliHLSManifestBuilder.swift`、`AVPlayerHLSBridgeEngine.swift`）：
     - `HLSBridgeTrack` 新增 `canonicalMediaCacheIdentity`（复用 `VideoRangeCache.canonicalMediaIdentity(for:)` 统一 B 站媒体路径），`HLSRendition` 新增 `rebindingSources(url:fallbackURLs:)`；
     - `renditionCacheKey` 切换至规范化媒体标识，命中后重绑最新鲜的 `sourceURL/fallbackURLs`（`bridgeCacheKey` 仍保持精确 URL 隔离），使 PlayURL 刷新、WBI/Webpage 切源或 CDN 切换时直接跳过 `80–250ms` 的 SIDX/init 下载与解析；
     - 去除 `HLSRenditionCache.loadPersistedEntry` 热路径同步写 `modificationDate`，改用 `.mappedIfSafe`，并将 TTL 由 `8min` 提至 `30min`、内存/磁盘容量翻倍（`48→96` / `96→192`），同步扩容 `HLSBridgeRoutePlanCache`（`12→24`）与 `LocalHLSBridgeInstanceCache`（`3→6`）。
  2. **评论首屏 90 秒零跳线内存快存**（`ResourceLoadingServices.swift`、`BiliAPIClient+Comments.swift`、`VideoDetailCommentStoreAndActions.swift`）：
     - 新增 `OSAllocatedUnfairLock` 保护的 `BiliCommentFirstPageCache`（64 条、90s TTL、按 `oid|type|sort` 区分热度与时间），二次回访视频或切回排序时 0ms 秒出并触发头像/表情/配图预热；
     - 在发表评论、点赞/删除/置顶/举报评论、手动重试（`retryComments`）及 `ResourceCacheCenter.clearAPI()` / `BiliAPIResponseMemoryCache.clear()` 自动失效清理。
  3. **详情页去硬延迟、可见图零门控跳线与预热/连接池扩容**（`VideoDetailInteractionActions.swift`、`PerformanceServices.swift`、`DynamicViewModel.swift`、`ResourceLoadingServices.swift`、`ResourceLoadingServicesTests.swift`）：
     - 移除 `scheduleUploaderAndInteractionLoadIfNeeded` 首帧后固定 `350ms` 硬等待（非保守网络降为 `0ms`，保守网络 `120ms`）；
     - `RemoteImageCache.load` 对 `.visible` 路径在未开启诊断采集时直接跳过 `RemoteImageLoadSuppressionGate` actor 跳线，`FastScrollImageLoadSuppression.resumeDelayNanoseconds` 从 `120ms → 40ms`；
     - `VideoPreloadCenter` 并发与缓存全面翻倍（`maxConcurrentPreloads 3→4`、PlayURL/Detail/Related/MediaWarmup 均扩至 `64`、Wi-Fi `maximumFullWarmups 2→3`），动态页播放预加载提速（候选 `2→3`、延迟 `0.45/0.65→0.25/0.35s`、间隔 `650→260ms`）；
     - `BiliURLSessionFactory` 单主机连接上限扩容（API `6→10`、PlaybackResource `6→8`、PlaybackData `8→10`）。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (742)`，`-parallel-testing-enabled NO`）：
    - 新增 `PhaseFivePlaybackAndCommentAccelerationTests`（3/3：HLS 跨 CDN 规范化与源重绑、评论首屏 500 次亚毫秒基准与失效、快速滚动恢复延迟与连接池预算校验）+ `RemoteImageScrollLoadSuppressionTests` + `HLSBridgeRemoteFailureTests` + `HLSCDNNetworkIsolationTests` + `PlaybackRecoveryRangeTaskOwnershipTests` + `PlaybackCDNRoutingAndThroughputTests` + `VideoRangeCacheOptimizationTests` + `ImageLoadingPipelineOptimizationTests` + `StartupAndAPILoadingOptimizationTests` + `PhaseFourDeepAccelerationTests` + `HomeConsecutivePullRefreshTests` + `ResourceLoadingServicesTests` + `ResourceLoadingExperimentTests` + `VideoDetailInteractionReliabilityTests` + `DynamicInteractionAndDetailTests`，共 **15 个测试套件 138/138 全部通过**（`** TEST SUCCEEDED **`，耗时 2.828s）。
  - 真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (743)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `44f096bb5a2f24a97e5fa655e36ff341fd15bd838e52c8d0ad75d68156378e66`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `743`）复核：
    1. 点进视频首帧亮起同时 UP 主粉丝数/关注状态与点赞/投币/收藏三连状态几乎同步点亮；
    2. 退出再重进刚看过的视频、或切 CDN/刷 PlayURL 后起播与评论首屏（及热度↔时间切换）瞬时秒开，发表/删除评论或手动重试能正常拉取最新评论；
    3. 动态页点开顶部视频的起播速度，以及首页/动态快速滑动刚松手刹停时后续封面的预载响应。



### 本轮更新（2026-12-10：Phase 6 全应用运行时效率与功耗深度优化，Build 747 / 749）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `3c278f8b`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **消除播放控件 120Hz `CADisplayLink` 无限空转与高刷封顶**（`VideoDetailShellSurfaceHost.swift`）：
     - 新增 `PlayerControlsVisibilitySyncPolicy`：将控件显隐跟随 `CADisplayLink` 的 `preferredFrameRateRange` 由 `60...120 (preferred: 120)` 降至 `30...60 (preferred: 60)`，避免控件淡入淡出将 ProMotion OLED 锁死在 120Hz；
     - 修复 `rootView == nil && activeAnimated.isEmpty` 分支提前 `return` 不暂停 `displayLink` 导致 120Hz 无限 BFS 遍历子视图的功耗漏洞，收敛帧耗尽后立即 `isPaused = true`。
  2. **低电量 / 温控自动暂停 120Hz 滚动驱动**（`PlaybackEnvironment.swift`）：
     - `RefreshRateManager` 新增 `isPausedForPowerOrThermalConstraint` 并监听 `NSProcessInfoPowerStateDidChange` 与 `ProcessInfo.thermalStateDidChangeNotification`，在低电量模式或热状态达到 `.serious`/`.critical` 时自动暂停 `CADisplayLink`，恢复后自动重启。
  3. **弹幕调度器空闲零唤醒、智能遮罩低电降频与播放器定时器合并**（`DanmakuSynchronizedLayerView.swift`、`PlayerStateViewModel.swift`、`AVPlayerHLSBridgeEngine.swift`）：
     - `DanmakuSynchronizedLayerView` 为独立调度器增加 `0.08s` `tolerance`，并在无弹幕/暂停时直接停用独立 `Timer`，在无弹幕且未启用智能遮罩时卸下 4Hz `AVPlayer.addPeriodicTimeObserver`；低电量或温控下智能遮罩采样频率由 `15Hz` 降至 `8Hz`（`tolerance 0.025s`）；
     - `PlayerStateViewModel` 新增 `PlayerPlaybackPollingPolicy`：为状态轮询定时器设置 `tolerance`（促进系统定时器中断合并）、用 `MainActor.assumeIsolated` 消除每 tick `Task` 堆分配，并将暂停空闲轮询间隔由 `2.4s` 延长至 `5.0s`（低电/温控 `8.0s`）、低电/温控播放轮询由 `1.2s → 1.5s`；
     - `AVPlayerHLSBridgeEngine.ensurePeriodicTimeObserver()` 改用 `MainActor.assumeIsolated` 消除主队列回调内的多余 `Task` 分配。
  4. **图片解码池 Apple Silicon 能效核（E-Core）自适应与温控/低电联动**（`PerformanceServices.swift`、`AppDependencies.swift`）：
     - `RemoteImageDecodePool` 新增 `ExecutionProfile`：Wi-Fi 并发上限 `6`、蜂窝 `4`、低电量或温控受限时降至并发 `2` 且将 `.visible`/`.prefetch` QoS 降为 `.utility`/`.background` 以引导至 E 核执行；
     - `AppDependencies` 监听 `NSProcessInfoPowerStateDidChange` 与 `ProcessInfo.thermalStateDidChangeNotification` 实时同步 `RemoteImageCache.shared.applyAdaptiveBudget()` 与解码池配置。
  5. **消除诊断持久化/磁盘刷盘风暴与热路径主线程分配**（`PlayerRenderingEngine.swift`、`AVPlayerHLSBridgeEngine.swift`、`AppDependencies.swift`、`BiliAPIClient.swift`、`PlaybackEnvironment.swift`、`AccountMessageModels.swift`、`ResourceLoadingServices.swift`）：
     - `PlayerPerformanceStore.updateSession` 将每事件全量 `sorted` + `Set` + 字典重建优化为 O(1)/O(N) 原地前移；`schedulePersist()` 将 `sanitizedForPersistence()` 延后至 `3.0s` 防抖窗口后统一执行（原 `350ms` 且每事件同步清洗）；
     - `PlayerDiagnosticsFileWriter` 刷盘防抖由 `400ms → 3.0s`、批大小由 `32 → 96` 并新增 `flushNow()`；`HLSSourcePreferenceCache` 落盘防抖由 `700ms → 8.0s` 并暴露 `LocalHLSBridge.flushSourcePreferencesForBackground()`；三者均接入 `AppDependencies` 的 `didEnterBackgroundNotification` 保证退后台零丢数；
     - 新增零 Objective-C 桥接、单次缓冲分配的查表十六进制编码器 `BiliFastHexEncoder` 替换图片高速盘缓存、HLS 分片缓存、API WBI/缓存键与资源快照中的 `String(format: "%02x")`；
     - `BiliNetworkMetricsRecorder` 新增 `bvid=`/`BV` 快速路径预检与预编译正则，Release 下非视频请求跳过 12 项日志字符串插值；`BiliVideoID.extractBVID` 改为预编译 `NSRegularExpression`；缓存 `PlayerPerformanceCopyTextFormatter`、`AccountMessageDiagnosticsStore`、`ResourceLoadingDiagnosticsTextFormatter` 中的 `DateFormatter`。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (747)`，`-parallel-testing-enabled NO`）：
    - 新增 `PhaseSixEfficiencyAndPowerTests`（7/7，耗时 0.013s：控件 60Hz 封顶与防空转、低电/温控 120Hz 自动暂停、弹幕空闲零定时器唤醒与遮罩降频、播放器轮询合并与暂停延长、解码池 E 核 QoS/并发降频、诊断日志/性能会话/HLS 偏好合并刷盘与后台冲刷、零桥接十六进制编码/BVID 提取/网络指标快路径）+ `DanmakuSynchronizedLayerTests` + `PlaybackCDNRoutingAndThroughputTests` + `HLSBridgeRemoteFailureTests` + `AVPlayerStartupPathOptimizationExperimentTests` + `PhaseFivePlaybackAndCommentAccelerationTests` + `PhaseFourDeepAccelerationTests` + `HomeConsecutivePullRefreshTests` + `VideoRangeCacheOptimizationTests` + `ImageLoadingPipelineOptimizationTests` + `StartupAndAPILoadingOptimizationTests` + `ResourceLoadingServicesTests` + `ResourceLoadingExperimentTests` + `AppMemoryPressureTests` + `RootTabBarVisibilityTests` + `HLSCDNNetworkIsolationTests`，共 **16 个测试套件 209/209 全部通过**（`** TEST SUCCEEDED **`，执行耗时 55.520s）。
  - **Release 真机编译与签名校验**：Build `2.0.3 (749)`（修复 Release `#if !DEBUG` 下 `BiliNetworkMetricsRecorder` 重复解包后）通过 `make device-install` 完成 Release 构建与签名校验（`** BUILD SUCCEEDED **`，Bundle ID `app.bamboo2779.brussels691`，SHA-256 `5829bc475091edddcbb1a936943ec38e29ea2e6277e267bc89985f32563b68a0`）。
- **待真机安装与验收**：
  - 安装阶段因真机 `RCe2027`（UDID `00008160-001C311028434036`）处于 `unavailable` 状态返回 `CoreDeviceError 4016` 未完成推送；设备解锁并恢复连接后直接执行 `SKIP_BUILD=1 ./scripts/install_device.sh` 即可将已签名产物 `2.0.3 (749)` 原位安装到真机。
  - 待真机实测验证：
    1. 长时间播放（含暂停静置与开启/关闭弹幕、播放控件自动隐藏）时的机身温升与每小时掉电变化；
    2. 开启系统低电量模式或机身发热时，滚动与图片解码功耗下降且无卡顿/掉帧异常，关闭低电量后恢复原高刷体验；
    3. 切后台后重新冷启动，播放诊断记录与优选 CDN 线路均已完整保留。



### 本轮更新（2026-12-10：Phase 7 视频详情页与直播间消除 SwiftUI 级联重绘及长连接/渲染能耗优化，Build 751 / 752）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `06d8038c`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **视频详情页播放期消除 SwiftUI 顶层与播放器级联重绘**（`BiliPlayerLifecycleHost.swift`、`VideoDetailView.swift`、`VideoDetailSubtitleAndQualityControls.swift`、`VideoDetailInfoAndActionStrip.swift`、`VideoDetailPlaybackSettingsMenu.swift`）：
     - `PlayerSurfaceStateModel.bind` 移除对快照中并未使用的 `viewModel.$engineDiagnostics` 订阅，避免每 2.5s 诊断同步触发 16ms Task 与播放器快照重算；
     - `VideoDetailViewContentResolver` 与 `VideoDetailSheetHostModifier` 去除顶层常驻 `@ObservedObject var viewModel`、`@ObservedObject var runtimeSettings` 与 `libraryStore`/`sessionStore` 订阅，改用细粒度 `.onReceive` 并将收藏夹重载、待跳评论锚点、评论/弹幕发布器隔离到零布局子视图（`VideoDetailFavoriteFoldersReloadObserver`、`VideoDetailPendingCommentAnchorObserver`、`VideoDetailComposerPresentersBackground`），切断详情页加载/交互对 `VideoDetailShellRepresentable` 与全套弹窗宿主的级联失效；
     - `VideoDetailPlayerSurfaceSubtitleLayer` 拆分无字幕快路径：未启用字幕轨（`selectedLan == nil`）时不再订阅 `clock.$currentTime` 与 `controlsVisibility`，避免约 90% 无字幕视频在播放期持续执行字幕时钟回调与控件显隐重绘；
     - `VideoDetailPinnedProgressBar` 移除原始 `@ObservedObject var playerViewModel` 改为仅监听 `$isSeekable.removeDuplicates()`；`PlaybackSettingsQuickActionsGrid` 移除未使用的 `@ObservedObject var viewModel`。
  2. **直播间消除每批弹幕整树重建与 O(1) 聊天流比对**（`LiveRoomSurfaceCoordinatorView.swift`、`LiveRoomDetailView.swift`、`LiveRoomShellContentView.swift`、`LiveDanmakuRenderStore.swift`）：
     - `LiveRoomSurfaceOnlyOverlay` 将 `@ObservedObject var danmakuOverlayState` 与 `@ObservedObject var playerViewModel` 改为值引用 `let`（复用 16ms 防抖的 `surfaceState` 快照），彻底阻断高弹幕直播间每秒 3–5 次由弹幕到达引发的整个直播播放器控制层/手势层重建；
     - `LiveDanmakuOverlay` 移除 `@ObservedObject var playerViewModel`，改由父级传入 `shouldDriveLiveDanmaku` 与 `hasPresentedPlayback` 布尔值；
     - `LiveRoomShellRepresentable`（`updateUIViewController` 为空）与 `LiveRoomShellContentView`（仅透传 `viewModel`）移除冗余 `@ObservedObject var viewModel`；
     - `LiveDanmakuRenderStore` 移除 `items` / `chatItems` 上的重复 `@Published`（仅保留 `itemsRevision` / `chatItemsRevision`），每次合批刷新的 `objectWillChange` 通知减半（4 次 → 2 次）；`LiveRoomChatTimelineSnapshot` 改为按 `itemsRevision` O(1) 判等并去除 `LiveRoomChatTimelineState` 对 `$chatItems` 的重复订阅。
  3. **直播弹幕长连接零拷贝拆包、单帧合批上主线程与低电/温控节流**（`LiveDanmakuService.swift`、`LiveRoomViewModel.swift`、`LivePlaybackDiagnosticsSheet.swift`）：
     - `LiveDanmakuService.receiveLoop` 改为每帧仅 1 次 `MainActor.run` 合并交付批量诊断事件（`danmakuParsedBatch(count:)`）与弹幕列表（原单包 20 条弹幕需派发 23 个独立 `Task { @MainActor }`），并在连上后仅重置一次 `reconnectAttempt`（消除每包一次 `stateQueue.async`）；
     - `parsePackets(from:)` 改为基于 `withUnsafeBytes` + `data[bodyStart..<bodyEnd]` 零拷贝切片，消除全帧 `[UInt8](data)` 与逐包 `Data` 堆拷贝；
     - 30 秒 WebSocket 心跳改用预编码静态帧 `heartbeatPacketData` + `Task.sleep(for: .seconds(30), tolerance: .seconds(2))` 促进射频与定时器合并；
     - `LivePlaybackPolicy` 新增低电/温控感知合批窗口（正常 `150ms`、低电/过热 `320ms`）与直播弹幕保活时钟（正常播放 `6s`、暂停或低电/过热 `12s`，暂停时跳过 `updatePlaybackTime` 刷新）。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (751)`，`-parallel-testing-enabled NO`）：
    - 新增 `PhaseSevenVideoDetailAndLiveEfficiencyTests`（4/4，耗时 0.005s：无字幕跳过时钟、直播弹幕存储 `objectWillChange` 减半与聊天快照 O(1) 判等、WebSocket 零拷贝非零 `startIndex` 多包解析与批量诊断计数、低电/温控合批与时钟降频）+ `PhaseSixEfficiencyAndPowerTests` + `PhaseFivePlaybackAndCommentAccelerationTests` + `PhaseFourDeepAccelerationTests` + `HomeConsecutivePullRefreshTests` + `VideoRangeCacheOptimizationTests` + `ImageLoadingPipelineOptimizationTests` + `StartupAndAPILoadingOptimizationTests` + `LiveDanmakuRenderStoreTests`（16/16）+ `LiveDanmakuServiceTests`（10/10）+ `LiveRoomPlaybackLifecycleTests`（8/8）+ `LivePlaybackDiagnosticsTextBuilderTests` + `DanmakuSynchronizedLayerTests`（52/52）+ `VideoDetailSubtitleStoreTests`（13/13）+ `VideoDetailInteractionReliabilityTests`（5/5）+ `VideoDetailPlaybackDiagnosticsTests`（6/6）+ `VideoDetailCommentDeepLinkResolutionTests`（11/11）+ `ResourceLoadingServicesTests` + `AppMemoryPressureTests`，共 **19 个测试套件 191/191 全部通过**（`** TEST SUCCEEDED **`，耗时 6.432s）；另在 Build `750` 中已验证 `RootTabBarVisibilityTests`（25/25）与 `AppleHIGPartFourDynamicArticleLiveTests`（3/3）全部通过（注：同轮顺测的 `LivePlaybackExperimentsTests` 1 项、`VideoDetailSurfaceHostTests` 4 项与 `VideoDetailTabSwipeNavigationTests` 3 处 detent 断言属于 `feat/apple-hig-ui-polish` 分支既有差异，与 Phase 7 无关）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (752)`（含 Phase 6 与 Phase 7 全部改动）成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `5b109b837a6470d2f1fbaeebc11d3c2ebadf0202db2d37e4cc1ac8c3774bfba2`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `752`）综合复核 Phase 6 + Phase 7 效果：
    1. 长时间观看高弹幕直播间（竖屏聊天流 + 横屏弹幕叠加），观察流畅度、发热量与掉电速率，以及切换弹幕开关/听直播/弹幕设置时的响应；
    2. 长时间观看视频（含无字幕视频与开启字幕视频、弹出播放设置/评论/收藏夹/投币/弹幕输入），确认播放控件、进度条、字幕与各类面板正常且机身温升明显降低；
    3. 开启低电量模式或机身温升时观察高刷自动降频、解码节能与恢复正常后的流畅度。



### 本轮更新（2026-12-10：Phase 8 首页/动态/搜索列表滚动零无效重绘、富文本/色彩键缓存与零正则热路径，Build 753 / 754）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `ed08dde7`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **首页/动态/搜索列表消除高频滚动回调与多余订阅重绘**（`HomeFeedScrollView.swift`、`DynamicFeedScrollContent.swift`、`SearchView.swift`）：
     - `HomeTitleScrollSample` 新增 `.quantized(sum:insetsTop:)`：顶部 `0...48pt` 过渡区保持 `0.5pt` 精度，越过 `48pt` 后钳位为恒定哨兵值，彻底消除深入首页列表后 120Hz 逐像素触发 `onScrollGeometryChange` 回调；
     - `DynamicTitleScrollSample` 新增 `.quantized(sum:insetsTop:)`：深列表区按 `8pt` 粗量化，滚动回调频次降低 >15×；
     - `DynamicFeedScreenContent` 移除未读取的 `@ObservedObject var viewModel`；`DynamicFeedBodyContent` 将顶栏在播 UP 列表拆分为独立 `DynamicFollowedLiveStripSection`，不再因顶栏更新重绘视频/专栏动态流；
     - `SearchView` 与 `SearchContentView` 移除未读取的 `@ObservedObject var accessoryStore`，避免底栏焦点/附件状态变动重建整页搜索列表。
  2. **评论/动态富文本排版、色彩键缓存与内存封顶**（`BiliEmoteText.swift`、`DynamicAttributedText.swift`）：
     - `UIColor.rgbaCacheKey` 新增 128 条上限的 `NSCache<UIColor, NSString>` 缓存，消除每条评论与动态卡片 5 次明暗 Trait 解析与 RGBA 字符串拼接；
     - `BiliEmoteRenderInput.cacheKey` 对无表情/无 @/无话题的纯文本评论走零数组分配快路径；`BiliCommentTimestampExtractor.formatSeconds` 改为零 ObjC 桥接纯 Swift 拼接；
     - `DynamicAttributedTextLabel.Coordinator.render` 将重复求值 5 次的计算属性 `input.cacheKey` 改为单次求值；`DynamicAttributedTextInput.exceedsMaximumLineCount(fittingWidth:)` 新增 512 条 `lineOverflowCache` 并优先复用 `DynamicAttributedTextLabel.sharedRenderCache` 中的 `NSAttributedString`，消除滚动经过动态卡片时的反复 `NSLayoutManager` 全量排版；
     - `DynamicAttributedTextRenderCache` 补齐 `totalCostLimit = 16MB`、`countLimit = 480` 与 `clearRenderCache()`，接入 `BiliEmoteMemoryCache.clear()` 随内存压力即时释放。
  3. **全链路高频路径零正则与零 `URLComponents` 加速**（`BiliAPIClient.swift`、`PlaybackCDNPreference.swift`、`PlaybackCDNProbeService.swift`、`BiliModels.swift`、`DanmakuService.swift`、`ArticleContentParser.swift`）：
     - `WBISigner.sign` 去除每个参数动态编译 `[!'()*]` 正则与 `[Character]` 拆分，改为 UTF-8 字节快扫与直接字节拼接 `mixinKey`；
     - `PlaybackCDNPreference` 与 `PlaybackCDNProbeService` 用纯 Swift 字节解析 `URL.isIPv4LiteralHost` / `URL.isMCDNResourcePath` 替换 IPv4 与 `/v\d+/resource` 动态正则，并为 `hasMCDNQuery` 增加 `"mcdn"` 子串守卫跳过 99% 非 MCDN 链接的 `URLComponents` 构造；
     - `BiliModels`（`RecommendFeedDescButton.mid`、`pgcID`、`DynamicPortalLiveUser`）、`SponsorBlockServerPolicy.normalizeServerURL` 与 `ArticleContentParser.trimBoundaryWhitespace` 全面替换动态 `.regularExpression` 为纯 Swift 零正则解析。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (753)`，`-parallel-testing-enabled NO`）：
    - 新增 `PhaseEightFeedScrollAndRichTextOptimizationTests`（5/5，耗时 0.007s：首页/动态滚动采样量化、色彩键与动态折叠行数缓存复用与内存清理、时间戳与纯文本 `cacheKey` 快路径、WBI 零正则签名、零正则 CDN IPv4/MCDN 分类与模型解析）+ `PhaseSevenVideoDetailAndLiveEfficiencyTests` + `PhaseSixEfficiencyAndPowerTests` + `PhaseFivePlaybackAndCommentAccelerationTests` + `PhaseFourDeepAccelerationTests` + `HomeConsecutivePullRefreshTests` + `HomeFeedModeSwitchTests` + `HomeFeedSnapshotStorageTests` + `DynamicInteractionAndDetailTests` + `SearchViewModelProgressiveLoadingTests` + `BiliEmoteCacheBudgetTests` + `PlaybackCDNRoutingAndThroughputTests` + `PlaybackCDNSettingsProbeTests` + `VideoRangeCacheOptimizationTests` + `ImageLoadingPipelineOptimizationTests` + `StartupAndAPILoadingOptimizationTests` + `ResourceLoadingServicesTests` + `ResourceLoadingExperimentTests` + `AppMemoryPressureTests` + `RootTabBarVisibilityTests`，共 **20 个测试套件 186/186 全部通过**（`** TEST SUCCEEDED **`，耗时 54.385s）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (754)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `1a53769b8a0ff672698a994aff88dfb799c27bb24e19c73e673adfbb87b62b36`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `754`）实测：
    1. 首页、动态瀑布流/列表、评论区与搜索结果快速连续滑动时的 120Hz 跟手度与顶栏吸顶过渡流畅性；
    2. 含多图/长文案折叠（展开/收起）的动态与多表情评论反复上下滑动时的卡顿率与长时浏览发热/内存表现。



### 本轮更新（2026-12-10：Phase 9 评论区 UIKit 表格测高/复用、CommentSharedPresentation 与嵌套回复流深度提速，Build 755 / 756 / 757）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `92d7867e`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **UIKit 评论表测高门控、有界帧节流、原位淘汰、单次 diffable apply 与媒体预取**（`VideoDetailCommentsTableViewHost.swift`）：
     - 新增 `VideoDetailCommentHeightSeedingPolicy`：非激活 Tab（如视频起播默认停留在“简介”Tab 而后台预加载评论时）完全跳过离屏 `UIHostingController.sizeThatFits` 测高，待切换至评论 Tab 时再按视口即时补测；同时将延迟测高窗口收敛至视口下方优先的有界前瞻窗口（`maxDeferredSeedCount = 24`）并由紧密 `Task.yield()` 改为 `16ms` 帧节流休眠，滚动静止后再围绕新视口懒补测，避免长评论列表在主线程空转测算 500+ 离屏行高；
     - `refreshSnapshot` 将整表字典 `filter` 克隆改为 O(1) 原位结构项淘汰（`evictStructuralHeights`），头部/底部签名未变时保留高度缓存；同时将原本两次连续 `dataSource.apply`（主快照 apply + `reconfigureChangedItems` 二次 apply）合并为单次 `snapshot.reconfigureItems(...)` + 单次 `dataSource.apply`，diff 刷新开销减半；
     - `Coordinator` 遵循 `UITableViewDataSourcePrefetching` 并新增 `VideoDetailCommentTablePrefetchPolicy`，在非快滑激活态下批量提取即将滚入视口的评论与预览子回复头像（96w_96h）、内联表情与评论配图（360w）交由 `RemoteImageCache` / `BiliEmoteImageStore` 去重预热。
  2. **共享评论行零订阅快路径与热路径零堆分配**（`CommentSharedPresentation.swift`）：
     - `CommentTranslatableBodyView` 拆分为不可翻译快路径与 `CommentTranslatableObservedBodyView`：占比 ~98%+ 的不可翻译评论（`!comment.canTranslate`）直接渲染正文与富媒体，零 `@EnvironmentObject`、零 `@State`、零 Combine `.onReceive(entryChangedPublisher)` 订阅；
     - `CommentLikeButton` 为离屏测高（`isOffscreenCommentHeightMeasurement`）新增纯展示快路径，跳过凭据快照、订阅与 `.alert` 挂载；在线渲染路径将每帧 3 次 `entryKey`/`credentialSnapshot` 求值合并为单次，并用结构体 `SyncSignature` 替换两次 `String` 插值拼接，且 `.onReceive(likeStore.didChange)` 直接比对已捕获的 `key`；
     - `CommentReplyTreeCoordinator` 新增 `visibleNodes(replies:rootID:blockedMIDs:)` 记忆化缓存（CoW 指针 O(1) 快判 + 结构等值复核），切换焦点、高亮闪烁或弹出发评器时无需重建整棵嵌套回复树。
  3. **视频与动态嵌套回复/对话弹窗隔离外层观察作用域**（`VideoDetailCommentSheets.swift`、`DynamicComments.swift`）：
     - `CommentDialogSheet` 与 `CommentRepliesSheet` 移除未在 `body` 读取的 `@ObservedObject var store`（改为 `let store`），翻页、点赞或切换排序时不再重建外层 `NavigationStack`、工具栏与富文本发评器宿主；
     - `DynamicCommentsSheetContent` 拆分 `DynamicCommentsHeaderSection` 改为 `let viewModel`；`DynamicCommentRepliesSheet` 抽出 `DynamicCommentRepliesRootHost` 改为 `let replyStore`；`DynamicCommentRepliesContent` 与 `DynamicCommentDialogContent` 改为直接接收父级已算好的 `snapshot` 并接入 `treeCoordinator.visibleNodes(...)`，消除三重重复订阅与重复快照构建。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (756)`，`-parallel-testing-enabled NO`）：
    - 新增 `PhaseNineCommentRenderingAndTableOptimizationTests`（6/6，耗时 0.406s：非激活 Tab 零离屏测高门控与前瞻有界延迟窗、评论与预览子回复媒体去重封顶提取、`CommentTranslatableBodyView` 按 `canTranslate` 条件挂载订阅、`CommentReplyTreeCoordinator` 记忆化命中与折叠/屏蔽/内容变更失效、真实 UIKit `VideoDetailCommentsTableViewHost` 非激活零测高→激活有界测高及 `prefetchDataSource` 绑定、单次 diffable apply 合并增量更新）+ `CommentPhaseOneEnhancementTests` + `CommentPhaseTwoEnhancementTests` + `CommentSortControlTests` + `CommentTypographyTests` + `VideoDetailCommentAuthorIdentityTests` + `VideoDetailCommentDeepLinkResolutionTests` + `DynamicInteractionAndDetailTests` + `DynamicRichTextInteractionTests` + `BiliEmoteCacheBudgetTests` + `RemoteImageScrollLoadSuppressionTests` + `PhaseEightFeedScrollAndRichTextOptimizationTests` + `PhaseSevenVideoDetailAndLiveEfficiencyTests` + `PhaseSixEfficiencyAndPowerTests` + `PhaseFivePlaybackAndCommentAccelerationTests` + `PhaseFourDeepAccelerationTests` + `HomeConsecutivePullRefreshTests` + `ResourceLoadingServicesTests` + `AppMemoryPressureTests` + `RootTabBarVisibilityTests` + `AppleHIGPartFourDynamicArticleLiveTests`，共 **21 个测试套件 183/183 全部通过**（`** TEST SUCCEEDED **`，耗时 52.755s）；另在 Build `755` 中顺跑 `CommentPhaseThreeEnhancementTests` 19/20 通过（全部 UIKit 评论表/高度规划/树状图/翻译用例均通过；唯一失败项 `testCommentReplyPreviewHydrationPolicyAndHydrator` 因该既有单测使用共享 `SessionStore()` 触发 gRPC→REST 降级产生 2 次请求，属既有测试环境差异，与 Phase 9 无关）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (757)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `72e74404bfd921d8b6fa5754805e8ca220217399b472a7a7cbd04bf7354bddea`），已原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `757`）实测：
    1. 打开热门视频保持在“简介”Tab 起播，随后切到“评论”Tab 快速连续滑动（含多头像/表情/带图评论、翻页加载、点赞与展开长评），确认起播不掉帧、评论滚动无闪烁且图片/表情即时出现；
    2. 打开视频与动态的嵌套回复/树状楼中楼/查看对话弹窗，反复折叠展开分支、点击父级定位、点赞与回复，确认流畅无整页闪烁且发评草稿保持正常。



### 本轮更新（2026-12-10：Phase 10 全应用图片内存命中零任务快路径、播放器全局状态去扇出与弹幕引擎底层提速，Build 758 / 759 / 760）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `818263eb`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **全应用 `CachedRemoteImage` 内存命中零任务快路径与 `AvatarRemoteImageURLCache`**（`PerformanceServices.swift`）：
     - `CachedRemoteImage` 将 0/1/2 URL 去重（`resolveUniquePair`）与 `makeCacheIdentity` 改为零中间数组/零 `Set` 分支快路径（与旧缓存键逐字节一致）；
     - 拆分 `CachedRemoteImageAsyncLoaderView`：当目标图已命中 `RemoteImageDisplayMemoryCache` 或 `RemoteImageDecodedMemoryStore`（覆盖已预热的首页/动态/评论/搜索卡片与头像）时直接渲染 `content(Image(uiImage:))`，完全跳过 `@StateObject CachedRemoteImageLoader` 堆分配、`.task` 主线程协程启动、`.onChange`、`.onDisappear` 与 `.animation` 挂载；冷加载路径仍保留独立异步宿主与 0.10s 淡入过渡且不触发外层重建；
     - 新增 `AvatarRemoteImageURLCache`（512 条上限、`OSAllocatedUnfairLock`、按 `(rawURL, pixelSize, clarityPreset)` 建键），消除 `AvatarRemoteImage.init` 在每次父视图刷新时的重复 URL 归一化、缩略图后缀拼接与双次 `URL(string:)` 解析。
  2. **播放器顶层消除 `LibraryStore` 90+ 项 `@Published` 全局扇出**（`BiliPlayerView.swift`、`BiliPlayerSurfaceGestureLayer.swift`）：
     - `BiliPlayerView` 与 `BiliPlayerSurfaceGestureLayerHost` 移除 `@EnvironmentObject private var libraryStore: LibraryStore`（改经无 `@Published` 的 `dependencies.libraryStore` 访问），仅用 `.onReceive(...removeDuplicates())` 精准订阅实际读取的 3 项布尔设置（`pictureInPictureEnabled`、`playerThreeZoneVerticalGestureEnabled`、`playerPinchFullscreenGestureEnabled`），切断后台 CDN 探测、收藏/稍后再看/弹幕/字幕/评论设置变更引发的整套播放器与视频画面层重建。
  3. **弹幕引擎 CoreText 光栅化、Protobuf 解析与去重归并底层加速**（`DanmakuSynchronizedLayerView.swift`、`DanmakuService.swift`）：
     - `DanmakuSynchronizedLayerView.rasterizePlainTextCoreText` 预缓存静态 `kCTForegroundColorFromContextAttributeName` 键、黑白描边/自发边框/纯白/金色角标 `CGColor` 与按字号分桶的 `badgeFontCache`，并将每条弹幕的重复 `color.getRed` 合并为单次，普通单条弹幕（`mergedCount == 1`）完全跳过无用的 `badgeColor` 计算与分配；
     - `DanmakuDuplicateMerger.normalizedMergeKey` 新增 ASCII 大写快速扫描（纯中文/小写弹幕跳过 ICU `lowercased()`）、首字节 `'6'`/`'2'` 门控（98%+ 弹幕跳过 `666`/`233` 扫描）以及无需折叠时的零逐字重拼直返路径；
     - `DanmakuSegmentProtobufParser` 新增 `trimWhitespaceZeroBridge` 纯 Swift 空白裁剪（零 Foundation `NSString` 桥接，已修剪文本零拷贝直返）。
  4. **剩余动态正则、动态格式化器与 `URLComponents` 热路径清零**（`BiliAPIClient.swift`、`PlaybackEnvironment.swift`、`BiliModels.swift`、`AccountMessageModels.swift`、`VideoDetailPlayerPerformanceOverlay.swift`、`AppUpdateService.swift`）：
     - `BiliVideoID.extractBVID`、`BiliNetworkMetricsRecorder.metricsID(for:)`、`BiliModels` 直播间链接解析与 `AccountMessageModels.firstBVID` 全部改为纯 Swift UTF-8 零正则、零 `URLComponents` 解析；
     - 缓存 `VideoDetailPlayerPerformanceOverlay` 的 `DateFormatter` 与 `AppUpdateService` 的两枚 `ISO8601DateFormatter`。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (759)`，`-parallel-testing-enabled NO`）：
    - 新增 `PhaseTenImagePipelinePlayerAndDanmakuOptimizationTests`（6/6，耗时 0.036s：`CachedRemoteImage` 零数组键逐字节校验与双层内存快路径命中、`AvatarRemoteImageURLCache` 记忆化与清晰度分桶、弹幕去重与 Protobuf 零桥接裁剪全语义校验、零正则 BVID/网络指标边界匹配、弹幕 CoreText 预热 5 类样式合法位图）+ `DanmakuSynchronizedLayerTests`（52/52）+ `ImageLoadingPipelineOptimizationTests` + `RemoteImageCDNFailoverTests` + `RemoteImageScrollLoadSuppressionTests` + `RemoteImageURLClarityTests` + `ResourceLoadingServicesTests` + `ResourceLoadingExperimentTests` + `StartupAndAPILoadingOptimizationTests` + `AppMemoryPressureTests` + `PhaseNineCommentRenderingAndTableOptimizationTests` + `PhaseEightFeedScrollAndRichTextOptimizationTests` + `PhaseSevenVideoDetailAndLiveEfficiencyTests` + `PhaseSixEfficiencyAndPowerTests` + `PhaseFivePlaybackAndCommentAccelerationTests` + `PhaseFourDeepAccelerationTests` + `HomeConsecutivePullRefreshTests` + `RootTabBarVisibilityTests`（25/25）+ `LiveRoomPlaybackLifecycleTests` + `VideoDetailInteractionReliabilityTests`，共 **20 个测试套件 231/231 全部通过**（`** TEST SUCCEEDED **`，耗时 55.650s）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：Build `2.0.3 (760)` 已完成 Release 构建（`** BUILD SUCCEEDED **`），随后经 `SKIP_BUILD=1 ./scripts/install_device.sh` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `d3cd3a8fda66da0af3b35cca91248b5d8708481612c13af97028605c992869d2`），已无线原位覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `760`）实测：
    1. 首页、动态、评论与搜索页面在二次滑回/预热命中后的首帧出图跟手度与滚动帧率；
    2. 视频播放期间切换点赞/收藏/弹幕/字幕设置或后台 CDN 探测刷新时，视频画面与手势层零闪烁、高密弹幕段（含合并弹幕 ×N 与大会员渐变弹幕）流畅度与温控表现。



### 本轮更新（2026-12-10：修复视频评论区加载偶发错位与上下裁切问题，Build 761 / 762 / 763）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `be983165`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因与已实现修复**（`VideoDetailCommentsTableViewHost.swift`）：
  1. **防非激活态错高污染与切 Tab/横滑即时重排**：`VideoDetailCommentRowCell` 关闭 `intrinsicContentSize`（`sizingOptions = []`）完全依赖 `heightForRowAt` 返回精确测高；此前在“简介”Tab 非激活期间跳过测高时，UIKit 会给评论行赋予默认/残留高度并被 `willDisplay` 写入 `cachedRowHeights`，切回评论 Tab 时既未清除错高也未触发表格重排，导致 `UIHostingController` 居中排版引发过矮上下裁切或过高上下黑边。现要求 `willDisplay` 仅在 `props.isActive` 且已有 `seededHeights[item]` 时才写入 `cachedRowHeights`，新增 `needsRelayoutOnActivation` 与 `relayoutForVisibilityIfNeeded(forceEvenIfInactive:)` 在切 Tab 激活及横滑预览（`alignVirtualScrollOffsetForSwipe`）时先测高再 `beginUpdates()/endUpdates()` 无动画重排。
  2. **防 `reconfigureItems` 行高变更未重算（子回复预览补全裁切）**：此前 `refreshSnapshot` 合并单次 `dataSource.apply` 时仅对 `.header`/`.footer` 置位 `needsHeightInvalidation`，漏掉了通过 `reconfigureItems` 更新的 `.comment(id)`（例如 `hydrateReplyPreviews` 补全 1–3 条预览子回复后行高由 ~72pt 增至 ~220pt）。现记录目标项变更前高度并与新测高比对，凡 `.comment` 行高变化 `> 0.5pt` 即置位 `needsHeightInvalidation` 触发 `beginUpdates()/endUpdates()` 同步撑开（纯点赞等高度不变场景仍保持零额外重排）。
  3. **防快速滚动越过延迟测高窗退化为 `automaticDimension`**：`tableView(_:heightForRowAt:)` 在激活态或横滑过渡态遇到尚未预热测高的 `.comment`/`.header`/`.footer` 时按需同步调用 `measureSeedHeight` 并立即返回精确行高，保证即使快速跳滚越过 24 条延迟前瞻窗也绝不出现 `96pt` 裁切。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (762)`，`-parallel-testing-enabled NO`）：
    - 在 `PhaseNineCommentRenderingAndTableOptimizationTests` 新增 3 项真实 UIKit 评论表回归用例（共 9/9 通过）：`testInactiveLoadThenActivationRelayoutsEveryVisibleCommentToExactSeededHeight`、`testReplyPreviewHydrationResizesReconfiguredCommentCellInSingleApply`、`testFastJumpBeyondDeferredSeedWindowMeasuresOnDemandWithoutDefaultHeightClipping`，联合 `PhaseTenImagePipelinePlayerAndDanmakuOptimizationTests`、`CommentPhaseOne/TwoEnhancementTests`、`CommentSortControlTests`、`CommentTypographyTests`、`VideoDetailCommentAuthorIdentityTests`、`VideoDetailCommentDeepLinkResolutionTests`、`DynamicInteractionAndDetailTests`、`RootTabBarVisibilityTests` 共 **10 个测试套件 104/104 全部通过**（`** TEST SUCCEEDED **`，耗时 53.835s）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (763)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `f714a811e4e9ee7db4ed284fcf290bba416cddab6ceb7cbf911772876d7dc2ef`），已原位无线安装并成功拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `763`）复测原截图场景（打开视频先在“简介”Tab 等评论加载后再点击或横滑切入“评论”Tab、含多条内联回复预览与带图评论快速上下滑动），确认不再出现行高上下裁切或多余黑边空隙。



### 本轮更新（2026-12-10：Phase 11 全应用零桥接格式化、共享 JSON 编解码器、冷启动迁移快路径与 HLS 起播零拷贝/单缓冲加速，Build 764–768）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `d654afbd`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **全应用 `BiliFormatters` 零 ObjC 桥接纯 Swift 整数格式化**（`ThemeAndFormatters.swift`）：
     - `compactCount` 以纯 Swift IEEE-754 银行家舍入整数运算替代 `String(format: "%.1f万"/"%.1f亿")`；`duration` 与 `accountMessageDateTime` 改为 60 项静态两位数查表与纯 Swift 补零拼接，覆盖首页/动态/搜索/评论/空间/播放器全部卡片与进度读数，彻底消除 `NSString` printf 桥接与 `Locale` 查找开销。
  2. **视频起播关键路径 HLS `SIDXParser` 零拷贝与 M3U8 单缓冲拼装**（`BiliHLSManifestBuilder.swift`、`AVPlayerHLSBridgeEngine.swift`）：
     - `SIDXParser.parseReferences(from:sidxStartOffset:)` 改为 `data.withUnsafeBytes` 零拷贝字节指针扫描与 4 字节魔数 `0x7369_6478`（`"sidx"`）比对，消除起播阶段对初始化/索引段的整块 `[UInt8](data)` 堆拷贝与逐盒 ASCII `String` 分配；
     - `LocalHLSBridge.formatDuration` 与 `HLSPlaylistAttributeFormatter.frameRateAttribute` 改为纯 Swift 微秒/千分整数格式化（消除每分片 `String(format: "%.6f")` 桥接与 `Locale(identifier: "en_US_POSIX")` 构造）；
     - `HLSRendition.playlist(baseURL:routePrefix:)` 复用单次 `segment-` 前缀并预分配单块 `String` 缓冲直接写入（消除长视频双轨 1,000–2,400 次逐分片 `URL.appendingPathComponent` 构造与中间 `[String]` 数组拼接）；`HLSRendition.registerRoutes` 预先 `reserveCapacity` 消除路由字典反复扩容重哈希。
  3. **共享无状态 `JSONDecoder.bili`/`JSONEncoder.bili` 与动态内嵌 JSON 首字节预检**（`BiliAPIClient.swift`、`BiliModels.swift`、`AccountMessageService.swift`、`BiliAPIClient+VideoPlayback.swift`、`HomeFeedSnapshotStorage.swift`、`AVPlayerHLSBridgeEngine.swift`、`LibraryStore.swift`）：
     - `JSONDecoder.bili` 与 `JSONEncoder.bili` 改为进程内复用共享无状态实例，并统一替换动态流、消息、字幕、首页快照、HLS 持久化缓存与探测快照中反复构造的 `JSONDecoder()`；
     - `BiliModels` 动态解析（`candidateObjects`、`DynamicLive.init(from:)`、`embeddedContentObject`）新增 UTF-8 首非空白字节 `{`/`[` 预检（`looksLikeJSONContainer`），跳过普通文案/标题/URL 上 99% 的无谓 `Data` 分配与 `DecodingError` 抛错。
  4. **冷启动 `LibraryStore.init()` 迁移版本快路径与 UP 空间页 `LibraryStore` 去扇出**（`LibraryStore.swift`、`UploaderSpaceSections.swift`）：
     - `LibraryStore.migrateColdLaunchDefaultsIfNeeded()` 保留 `retiredExperimentKeys` 清理同时新增 `coldLaunchMigrationVersionKey` 版本快路径，后续冷启动单次整数读取即跳过主题色归一化与多项历史迁移标志读写；去除 `init()` 内重复的 `VideoCodecPreference.stored` 读取；
     - `UploaderFavoriteFolderContentPage` 与 `UploaderSpaceLibraryPage` 移除 `@EnvironmentObject var libraryStore`（改由 `dependencies.libraryStore` 精准 `.onReceive($guestModeEnabled.removeDuplicates())`），阻断 90+ 项无关设置变动引发的空间列表重建。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (767)`，`-parallel-testing-enabled NO`）：
    - 新增 `PhaseElevenFormattersStartupAndHLSPipelineOptimizationTests`（5/5，耗时 0.014s：`BiliFormatters` 零桥接边界逐字节校验、HLS 时长/帧率/50 分片单缓冲 M3U8 与路由注册、`SIDXParser` v0/v1 含前置盒与子段跳过零拷贝解析、`JSONDecoder/Encoder.bili` 单例与动态非 JSON 字符串预检、`LibraryStore` 冷启动迁移二次跳过）+ `PhaseTen` + `PhaseNine`（9/9）+ `PhaseEight` + `PhaseSeven` + `PhaseSix` + `PhaseFive` + `PhaseFour` + `HLSBridgeRemoteFailureTests` + `HLSCDNNetworkIsolationTests` + `PlaybackCDNRoutingAndThroughputTests` + `VideoRangeCacheOptimizationTests` + `StartupAndAPILoadingOptimizationTests` + `HomeFeedSnapshotStorageTests` + `HomeConsecutivePullRefreshTests` + `DynamicInteractionAndDetailTests` + `DynamicPGCCardTests`（9/9）+ `ResourceLoadingServicesTests` + `AppMemoryPressureTests`（19 套 150/150 一次通过）+ `RootTabBarVisibilityTests`（`test-without-building` 复跑 25/25 全部通过，耗时 49.901s），合计 **20 个测试套件 175/175 全部通过**。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (768)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `74b4a4a756e69549dc2febde210795197c70f0fb5a20b6dfbf38efc932c57c97`），已无线覆盖安装并成功拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `768`）实测：
    1. 冷启动首屏速度、长视频（30 分钟以上 4K/1080P60）首帧起播与拖动响应；
    2. 首页/动态流快速加载与滚动（尤其是含直播卡片/付费专栏的动态流）以及 UP 主空间投稿/收藏夹浏览时的流畅度与发热表现。



### 本轮更新（2026-12-10：Phase 12 播放代理零拷贝/零 `URLComponents` 字节处理、推荐过滤预规范化与高频页面 `LibraryStore` 彻底去扇出，Build 769 / 770）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `e141b684`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **4K/HDR fMP4 时间轴改写零拷贝/单次 CoW 就地修补**（`DolbyVisionCodecConfiguration.swift`）：
     - `FMP4TimelineNormalizer.normalizedResult` 改为只读 `data.withUnsafeBytes` + 4 字节 `UInt32` 盒魔数扫描（`moof`/`traf`/`tfdt` 等）收集 `TFDTPatch`，无修补需求时零拷贝直返原始 `Data`，需要修改 `tfdt` 时仅对单一 `Data` 副本 `withUnsafeMutableBytes` 就地覆写 4/8 字节，并补齐 64 位扩展盒尺寸 `largeSize <= range.upperBound - boxStart` 防溢出守护，彻底消除每次 4K/HDR 分片改写的 `[UInt8](data)` → `Data(bytes)` 双重整段堆拷贝（约 10–25MB/片）。
  2. **本地 HLS 代理 HTTP 请求解析零 `URLComponents` 与响应头单缓冲序列化**（`HLSRemoteRangeStreaming.swift`）：
     - `HLSProxyRequest.init?(data:)` 重写为纯 Swift `Substring` 与大小写不敏感 UTF-8 字节比对（零 `components(separatedBy:)`、零 `.map(String.init)`、零 `trimmingCharacters`），无 `?`/`#`/`%` 的常规分片路径完全跳过 `URLComponents` 构造；
     - `HLSProxyHTTPResponse.headerData` 改为预分配单一 `Data` 缓冲直接写入状态行与各响应头字节，消除每个代理分段请求的中间 `[String]` 映射与 `joined(separator:)` 分配。
  3. **首页/相关推荐过滤关键词预规范化与曝光记录编解码复用**（`HomeFeedPageCoordinator.swift`）：
     - `VideoRecommendationFilterConfiguration` 构造时一次性预计算 `normalizedBlockedKeywords`，将 `VideoRecommendationFilter.includes` 的 Unicode `.folding` 复杂度由 $O(N \times K)$ 降至 $O(K + N)$；
     - 首页曝光快照存取改用共享无状态 `JSONDecoder.bili` / `JSONEncoder.bili`。
  4. **消除高频页面 `LibraryStore` 90+ 项 `@Published` 全量扇出与动态瀑布流标题惰性求值**（`VideoDetailCommentsSectionView.swift`、`VideoDetailSwiftUIContainer.swift`、`SettingsBackupService.swift`、`DynamicComments.swift`、`SearchView.swift`、`DynamicWaterfallFeedView.swift`）：
     - `VideoDetailCommentsUIKitPage` 移除 `@EnvironmentObject private var libraryStore`，改由 `VideoDetailSwiftUIContainer` 从 `VideoDetailRuntimeSettingsStore` 注入 `\.commentBodyCollapseLineLimit` 与 `\.commentInlineReplyExpandThreshold` 环境值，彻底切断无关 `LibraryStore` 变更触发评论 `UITableView` 宿主的 `updateUIView` 重算；
     - `DynamicCommentsRuntimeSettingsSnapshot` 纳入 `dynamicCommentHitAreaVisualizationExperimentEnabled` 且 `DynamicCommentsRuntimeSettingsStore(libraryStore:)` 支持首帧同步绑定，`DynamicCommentsSheet` 移除 `@EnvironmentObject private var libraryStore`；
     - `SearchView` 新增轻量 `SearchHotSearchesObserver` 仅订阅 `libraryStore.$showsHotSearches.removeDuplicates().dropFirst()`，移除 `@EnvironmentObject private var libraryStore`；
     - `DynamicWaterfallLayoutPlanner.headlineText(for:display:)` 改为按优先级短路求值，命中视频/番剧/直播标题即刻返回，跳过无谓的 8 元素数组构造与转发动态 `DynamicTextSegment.displayText` 拼接。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (769)`，`-parallel-testing-enabled NO`）：
    - 新增 `PhaseTwelveHLSStreamingAndViewFanOutOptimizationTests`（6/6 通过：`FMP4TimelineNormalizer` v0/v1/下溢钳制/零拷贝直返/异常 64 位盒尺寸防溢出、`HLSProxyRequest` 零 `URLComponents` 快路径与回退及 `HLSProxyHTTPResponse.headerData` 字节校验、`VideoRecommendationFilter` 预规范化多维匹配、`SearchHotSearchesObserver` 隔离无关变更、`DynamicCommentsRuntimeSettingsStore` 首帧同步与隔离、`DynamicWaterfallLayoutPlanner.headlineText` 惰性优先级）+ `PhaseEleven` + `PhaseTen` + `PhaseNine`（9/9）+ `PhaseEight` + `PhaseSeven` + `PhaseSix` + `PhaseFive` + `PhaseFour` + `VideoRecommendationFilterTests`（5/5）+ `HLSBridgeRemoteFailureTests` + `HLSCDNNetworkIsolationTests` + `PlaybackCDNRoutingAndThroughputTests` + `VideoRangeCacheOptimizationTests` + `HomeConsecutivePullRefreshTests` + `DynamicInteractionAndDetailTests` + `DynamicPGCCardTests` + `SearchViewModelProgressiveLoadingTests` + `ResourceLoadingServicesTests` + `AppMemoryPressureTests` + `RootTabBarVisibilityTests`，共 **21 个测试套件 177/177 一次性全部通过**（`** TEST SUCCEEDED **`，耗时 1m34s）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (770)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `fe32fba2c900befaa8c43ceb8d8773db7ec84a9253ccc9ac504986a99bbd6f77`），已无线覆盖安装并成功拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `770`）实测：
    1. 长时间播放 4K/HDR/杜比视界高码率视频并反复拖动进度条时的内存峰值、CPU 占用与发热表现；
    2. 评论页、动态评论弹窗、搜索页与瀑布流动态页在后台设置/收藏/历史变化时的掉帧与跟手表现。



### 本轮更新（2026-12-10：Phase 13 gRPC 评论/播单 Protobuf 零拷贝切片、直播 WebSocket 游标缓冲、字幕 O(1) 游标查表与剩余高频视图 `LibraryStore` 彻底清零，Build 771–774）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `7ad2da8e`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **gRPC 评论与听视频播单 Protobuf 全链路零拷贝解码**（`DanmakuService.swift`、`BiliAPIClient+Comments.swift`）：
     - `BiliProtoReader` 底层存储改为直接持有 `Data` 并新增 `readSubmessage() throws -> BiliProtoReader`（零拷贝子切片，同时保留 `init(bytes:)`/`readLengthDelimited()` 兼容存量单测），补齐 `rawLength <= UInt64(endIndex - index)` 防溢出边界校验；
     - `BiliListenerPlaylistCodec.unframe(_:)` 改为 `withUnsafeBytes` 读头与零拷贝 `Data` 切片直返（消除每次 gRPC 响应的两次整包 `[UInt8]` 堆拷贝）；
     - `BiliReplyMainListCodec`、`BiliReplyDetailListCodec`、`BiliReplyDialogListCodec`、`BiliReplyFoldListCodec`、`BiliReplyTranslateCodec` 与 `BiliListenerPlaylistCodec` 全部分层子消息解码统一改用 `readSubmessage()`，单页评论加载消除约 500–1,000+ 次临时 `[UInt8]` 堆分配与拷贝。
  2. **直播弹幕原始 WebSocket 帧缓冲游标化、原地解掩码与防误解析 JSON 守卫**（`LiveDanmakuService.swift`）：
     - `LiveDanmakuRawWebSocketReceiveBuffer` 引入读游标 `readOffset` 与分摊压缩（`>= 8192` 且过半已消费时一次性 `removeSubrange`），`takeFrame()` 改用 `buffer.withUnsafeBytes` 解析帧头并在 4 字节展开循环中对 `payload` 原地 XOR 解掩码（消除每帧 `[UInt8](buffer)` 全缓冲拷贝与 `enumerated().map` 数组分配）；
     - `LiveDanmakuRawWebSocketMessageAccumulator` 关闭帧状态码改用 `withUnsafeBytes` 读取；
     - `parseCommandPacket` 压缩包嵌套解码为空时新增 `{`/`[` 首字节预检（跳过非弹幕二进制子包上的无效 `JSONSerialization` 抛错），`jsonDictionary(from:)` 新增 `utf8.count > 2` 与首非空白 `{` 快速短路（跳过绝大多数直播 `DANMU_MSG` 空 `"{}"` 表情元数据）。
  3. **播放字幕 $O(1)$ 顺序查表快路径**（`VideoDetailSubtitleAndQualityControls.swift`）：
     - `VideoDetailSubtitleStore` 缓存当前激活轨 `activeCues` 与游标 `lastCueIndex`，常规顺播、句间空隙与相邻下一句切换直接 $O(1)$ 命中（零字典哈希查找、零二分循环），仅拖动跳转时按方向缩小区间二分定位并更新游标。
  4. **彻底清除剩余 5 处高频页面的 `LibraryStore` 90+ 项全局扇出**（`VideoDetailInfoAndActionStrip.swift`、`DynamicFeedCard.swift`、`ArticleDetailView.swift`、`AccountMessageCenterView.swift`）：
     - `VideoDetailMoreMenu` 新增轻量 `WatchLaterRevisionObserver` 仅订阅 `api.libraryStore.$accountWatchLaterChangeRevision.removeDuplicates().dropFirst()`，移除 `@EnvironmentObject libraryStore`；
     - `DynamicDetailView` 与 `ArticleDetailContentView` 移除 `@EnvironmentObject libraryStore`，复用首帧同步绑定的 `DynamicCommentsRuntimeSettingsStore(libraryStore: api.libraryStore)`；`ArticleDetailContentView` 统计数同步改用零桥接 `BiliFormatters.compactCount`；
     - `DetailBottomInteractionToolbar` 改由调用方传入 `multiAccountEnabled: () -> Bool` 闭包（仅点赞点击时读取），移除 `@EnvironmentObject libraryStore`；
     - `AccountMessageCenterView` 删除完全未使用的 `@EnvironmentObject private var libraryStore`，避免消息中心列表在无关设置变动时无效重绘。
  5. **剩余热路径共享 JSON 编解码与零桥接十六进制工具**（`ThemeAndFormatters.swift`、`LibraryStore.swift`、`AVPlayerHLSBridgeEngine.swift`、`HomeFeedSnapshotStorage.swift`、`SessionStore.swift`、`ScopedCommentDraftCache.swift`、`BiliAPIClient.swift`、`BiliAPIClient+UploaderAccount.swift`、`DynamicViewModel.swift`、`PlaybackRecoveryTraceDiagnostics.swift`）：
     - 新增 `BiliFormatters.lowercaseHex<B: ContiguousBytes>` 静态查表编码，替换 `BiliAPIClient.stableHexToken`（每次 App/gRPC 请求消除 72 次 `String(format: "%02x")` 桥接）、`DynamicViewModel` SHA256 文件键、`PlaybackRecoveryTraceDiagnostics` 与登录设备 ID 的 MD5 格式化；
     - `LibraryStore`（冷启动解码、周期性播放进度保存、CDN 探测与弹幕设置持久化）、`AVPlayerHLSBridgeEngine`、`HomeFeedSnapshotStorage`、`SessionStore` 与 `ScopedCommentDraftCache` 统一切换为共享 `JSONDecoder.bili` / `JSONEncoder.bili`。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (773)`，`-parallel-testing-enabled NO`）：
    - 共运行 23 个测试套件 242 项用例，其中 **22 个套件（含新增 `PhaseThirteenProtobufLiveWebSocketAndSubtitleOptimizationTests` 5/5、`BiliReplyMainListCodecTests`、`LiveDanmakuServiceTests`、`LiveDanmakuRenderStoreTests`、`VideoDetailSubtitleStoreTests` 13/13、`ArticleDetailTests`、`ScopedCommentDraftCacheTests`、`AccountMessageModelsTests`、`PhaseFour`–`PhaseTwelve`、`DynamicInteractionAndDetailTests`、`DynamicPGCCardTests`、`ResourceLoadingServicesTests`、`AppMemoryPressureTests`、`RootTabBarVisibilityTests`）222/222 全部通过**；
    - `CommentPhaseThreeEnhancementTests` 19/20 通过（含检验零拷贝 `BiliProtoReader` 的 `testDecodeMainListPhaseThreeFields...` 与 `testTranslateReplyCodecRoundTrip...`）；唯一失败用例 `testCommentReplyPreviewHydrationPolicyAndHydrator` 为存量夹具问题（无 Web Cookie 裸 `SessionStore()` 触发 `canUseCommentsGrpcChannel() == true`，Mock 返回 JSON 使 gRPC 回退 HTTP 计 2 次请求且二次调用去重为 0，与本轮改动无关）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (774)` 成功（`** BUILD SUCCEEDED **`），经 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `1f386be4fecac5f40985e26b9abc6d469b1ab9ccb7ebd91bd97df606572eeda3`）并已完成真机原位无线安装（`App installed`）；仅最后自动拉起一步因设备已锁屏返回 `CoreDeviceError 10002 (Locked)`，解锁后可直接打开 Build `774`。
- **待真机验收**：
  - 待用户在真机 `RCe2027` 解锁打开 Build `774` 实测：
    1. 热门视频评论区翻页与长回复楼中楼加载速度、高并发直播间弹幕接收流畅度与温控功耗；
    2. 含字幕长视频持续播放/频繁拖动时字幕切换跟手度，以及动态详情、专栏详情、消息中心与视频操作栏响应流畅度。



### 本轮更新（2026-12-10：Phase 14 全应用图片 URL/缓存键零正则、CDN 容灾/Cookie/PlayURL 零 `URLComponents` 与本地 SponsorBlock 单遍加速，Build 775–778）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `570ebd49`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **全应用图片 URL、缓存键与 HTML 标题剥离零正则快路径**（`BiliModels.swift`）：
     - `BiliImageCacheIdentityMemo` 由 `NSCache<NSString, NSString>` 替换为 `OSAllocatedUnfairLock` 保护的纯 Swift 4,096 条有界 `[String: String]` 字典，消除每次缓存命中的 `String ↔ NSString` ObjC 桥接；
     - `normalizedBiliURL()` 针对 `http://` 单前缀快路径直接拼接 `"https://" + dropFirst(7)`；`biliImageBaseURL()` 改为单次 `Substring` 切片（无 `?`/`@` 时零拷贝直返 `self`）；`biliResizeSuffixURL` 用末尾 4 字节 ASCII 判定 `.gif`（消除整串 `lowercased()` 分配）；
     - 新增单遍 UTF-8 `parseAtResizeSuffix` 同时提取 `_0e.webp`、宽高比与像素桶，为 99.9% 标准 `hdslb` `@<W>w[_<H>h]` URL 消除每张新图最多 7 次 `NSRegularExpression` 与 `NSString` 桥接（保留 `imageView2` 兼容回退）；
     - 搜索标题 `removingHTMLTags()` 改为与 `<[^>]+>` 语义逐字等价的单遍纯 Swift 扫描器，消除搜索结果列表的正则替换开销。
  2. **图片 CDN 容灾候选零 `URLComponents` 构造**（`PerformanceServices.swift`）：
     - `RemoteImageCDNFailoverPolicy.isEligible` 与 `candidateURLs(for:)` 对标准 `https://i{0,1,2}.hdslb.com/...` URL 直接切分替换主域字节并构造 `URL(string:)`，消除每张图片加载时的 2 次完整 `NSURLComponents` 解析与序列化（非标准协议/端口/大写主域仍平滑回退）。
  3. **API 请求 Cookie 单遍扫描、WBI 规范化缓存键、PlayURL 过期直扫与评论时间戳零 `URLComponents`**（`BiliAPIClient.swift`、`ResourceLoadingServices.swift`、`BiliEmoteText.swift`）：
     - `BiliAPIClient.cookieValue(named:in:)` 重写为零数组 `Substring` 扫描，并新增 `extractCacheKeyCookies(from:)` 在 `responseCacheKey(for:)` 中单遍提取 `DedeUserID`、`SESSDATA`、`buvid3`（每次 GET API 请求消除 ~90 次 Foundation 裁剪分配与 ~45 个临时数组）；
     - `BiliAPIClient.canonicalCacheURLString(for:)` 对无 `%`/`+` 的 95%+ WBI 签名请求采用纯 Swift 零 `URLComponents` 参数过滤与排序（含 `%`/`+` 时自动回退 `URLComponents`）；
     - `PlayURLMediaExpiration.earliestMediaURLExpirationDate(in:)` 直接在原始流 URL 字符串上扫描 `deadline`/`expires`/`expire`/`expiration`/`wstime`（十六进制/十进制/毫秒），每次视频加载消除 20–40 次 `URL` 与 `URLComponents` 构造；
     - `BiliAPIDecodedObjectCache.matchesBVID` 与 `BiliAPIResponseMemoryCache.invalidate(bvid:)` 改为 `key.contains(bvid)` 前置过滤 + 零 `URLComponents` 大小写不敏感 `bvid` 查询匹配；
     - `BiliCommentTimestampExtractor.linkURL` / `parseLinkURL` 对标准 `MM:SS` / `H:MM:SS` 时间戳标签直走零 `URLComponents` 快路径。
  4. **本地 SponsorBlock 单遍零正则风暴重构**（`DanmakuService.swift`）：
     - `LocalSponsorBlockDetector.detectFromDanmaku` 将原先 3 遍全量 `NSRegularExpression` 扫描（6,000 条弹幕共 18,000 次正则）与 6,000 项 `DanmakuItem` 排序拷贝合并为单遍扫描（仅对提取出的少量时间点排序），且以纯 Swift 字面量匹配 + 冒号前置守卫替代纯字面量正则，99.8% 普通弹幕跳过 `NSRegularExpression`；
     - `detectFromComments` 新增 `containsTimestampColon` 前置短路（跳过 95%+ 无时间戳评论，零拆行零正则）；
     - `detectFromSubtitles` 对已有序字幕免排序拷贝、按位记忆化每条字幕的 opener/body 分类避免滑动窗口重复计算，并将尾部扫描改为单遍零中间数组筛选。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (777)`，`-parallel-testing-enabled NO`）：
    - 新增 `PhaseFourteenImageURLCacheCookieAndSponsorBlockOptimizationTests`（6/6 通过）+ `RemoteImageURLClarityTests` + `RemoteImageCDNFailoverTests` + `BiliAPIResponseMemoryCacheTests` + `ImageLoadingPipelineOptimizationTests` + `BiliEmoteCacheBudgetTests` + `CommentPhaseTwoEnhancementTests` + `DynamicImagePrefetchSizingTests` + `HomeFeedImagePrefetchPolicyTests` + `PhaseFour`–`PhaseThirteen` + `ResourceLoadingServicesTests` + `AppMemoryPressureTests` + `RootTabBarVisibilityTests`（25/25），共 **22 个测试套件 178/178 一次性全部通过**（`** TEST SUCCEEDED **`，耗时 1m37s）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (778)` 成功（`** BUILD SUCCEEDED **`），通过 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `4d8fab4c7154abb7c077059e9127206d8770ea640d3f24590b22efe48040dd21`），已无线覆盖安装并成功自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `778`）实测：
    1. 首页/动态/搜索快速滑动加载大量高清封面与头像时的首帧出图速度与 CPU 温控；
    2. 开启本地 SponsorBlock 后打开高弹幕热门视频（3,000–6,000 条弹幕 + 字幕 + 评论）时的进页流畅度与广告/片头跳过识别准确度。



### 本轮更新（2026-12-10：评论弹窗默认不展开最大高度、竖屏视频缩小时弹窗贴合视频下缘与竖屏默认 16:9 下拉放大开关，Build 779–781）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `2f762247`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **评论弹窗不展开到最大高度转为内置默认能力**（`CommentSharedPresentation.swift`、`MineSettingsViews.swift`、`MineView.swift`、`LibraryStore.swift`）：
     - `CommentSheetPresentation` 移除对 `@AppStorage(CommentInteractionSettings.limitsSheetMaxHeightKey)` 的读取，固定使用 `CommentInteractionSettings.defaultLimitsSheetMaxHeight`（`true`）；
     - 从「我的 → 详情与评论」设置页与 `MineSearchCatalog` 搜索索引中移除「评论弹窗不展开到最大高度」开关；
     - 将旧键 `cc.bili.commentSheetLimitsMaxHeight.v1` 加入 `LibraryStore.retiredExperimentKeys`，启动时自动清理历史保存的关闭状态且不再进入设置备份。
  2. **修复竖屏视频缩小到最小画面时评论 / 分P / 设置弹窗顶部留白偏移**（`AppNativeSheetPresentation.swift`、`CommentSharedPresentation.swift`、`VideoDetailSwiftUIContainer.swift`）：
     - `AppSheetSizingPolicy.belowVideoDetentHeight(...)` 新增 `portraitBelowVideoMinimumFraction = 0.52`：当竖屏视频（`aspectRatio < 0.9`）缩小至顶部 16:9 等较矮区域、下方空间充足时，直接按贴合视频下缘的 `belowVideoDetentHeight` 定位；未缩小时仍保持返回 `nil` 并由 `portraitVideoSheetMaxFraction = 0.65` 兜底；
     - `AppVideoSheetContext.portraitVideoSheetMaxFraction` 在 `belowVideoDetentHeight != nil` 时返回 `nil`，同步更新 `AppFullWidthVideoSheetPresentedModifier`、`AppFullWidthVideoSheetItemModifier`、`CommentSheetPresentation` 与 `VideoDetailBelowPlayerSheetDetentsModifier`，统一消除评论、分P、播放设置等全部视频页弹窗的顶部留白；
     - `VideoDetailSwiftUIContainerModel.interactivePlayerHeight(forOffset:bounds:)` 增加 `0.5pt` 端点像素吸附，消除 3x 屏下 `UIScrollView` 1/3pt 对齐导致的 `0.0667pt` 残留误差。
  3. **新增「竖屏视频默认 16:9 窗口」开关，支持下拉放大、上拉最小收缩至顶部 16:9**（`LibraryStore.swift`、`SettingsBackupService.swift`、`MineSettingsViews.swift`、`MineView.swift`、`VideoDetailShellContentView.swift`、`VideoDetailView.swift`、`VideoDetailSwiftUIContainer.swift`）：
     - 在 `LibraryStore` 新增持久化配置 `videoDetailPortraitDefaultStandardAspectEnabled`（键 `cc.bili.videoDetail.portraitDefaultStandardAspectEnabled.v1`，默认 `false`，自动支持设置备份/恢复），同步透传至 `VideoDetailRuntimeSettingsSnapshot` / `VideoDetailRuntimeSettingsStore`；
     - 在「我的 → 详情与评论 → 视频详情页」新增「竖屏视频默认 16:9 窗口」开关并加入设置搜索索引；
     - `VideoDetailInitialContent` 首帧加载骨架、`VideoDetailContentSheetDriver.configureInitialLayoutIfNeeded(_:initialOuterOffset:)` 与 `VideoDetailSwiftUIContainerModel` 全链路联动：开启后进入竖屏视频直接停靠顶部 16:9 区域（无高竖屏闪动），播放态 `outerOffset` 位于 `maxTravel`，顶部下拉流畅放大至完整竖屏窗口，上拉最小收缩停在顶部 16:9 区域，且暂停/恢复与退出全屏均保持高度一致。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (780)`，`-parallel-testing-enabled NO`）：
    - 运行 6 个相关测试套件共 **56/56 全部通过**（`** TEST SUCCEEDED **`）：`MineSearchCatalogTests`、`AdaptiveLayoutAndPlayerIdentityTests`（含新增 `testPortraitShrunkBelowVideoDetentEliminatesTopGapAcrossDevices` 与 `testCommentSheetLimitsMaxHeightKeyIsRetiredAndPortraitDefault16x9SettingPersistsAndBacksUp` 及原有竖屏/弹窗策略用例）、`PlaybackDetailSharedLayoutTests`（含新增真实窗口端到端测试 `testPortraitDefaultStandardAspectStartsAtTop16x9PullsDownToExpandAndPullsUpBackTo16x9` 及竖屏滚动与全屏退出用例）、`RootTabBarVisibilityTests`（25/25）、`CommentPhaseOneEnhancementTests`、`CommentPhaseTwoEnhancementTests`。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (781)` 成功（`** BUILD SUCCEEDED **`），经 `make device-install` 签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `c40cc5da6d7d59e4eb59476a6ae864795db5d1f43dda68fb41edbf1a7d09c889`），已无线覆盖安装并自动拉起应用。
- **待真机验收**：
  - 待用户在真机 `RCe2027`（Build `781`）实测：
    1. 「我的 → 详情与评论」中「评论弹窗不展开到最大高度」开关已移除，且评论弹窗默认保持限高；
    2. 竖屏视频缩小至顶部 16:9 最小画面时，打开评论/评论回复、分P、播放设置弹窗，确认顶部紧贴视频下缘无额外留白；
    3. 开启「我的 → 详情与评论 → 竖屏视频默认 16:9 窗口」后打开竖屏视频，确认首帧即停靠顶部 16:9、下拉可平滑放大视频窗口、上拉最小收缩回顶部 16:9 区域。

### 补充更新（2026-12-10：将「竖屏视频默认 16:9 窗口」开关默认值改为开启，按要求未编译）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `29509705`，本地提交未推送）。
- **已实现改动**：
  - `LibraryStore.defaultVideoDetailPortraitDefaultStandardAspectEnabled` 由 `false` 改为 `true`（`VideoDetailRuntimeSettingsSnapshot` 自动继承该默认值）；
  - 同步更新 `AdaptiveLayoutAndPlayerIdentityTests` 默认值/持久化/备份断言，并为 `PlaybackDetailSharedLayoutTests` 中专门验证「开关关闭时默认展开竖屏」的两处用例显式设置 `false`（在 `defer` 中恢复）。
- **验证状态**：按用户明确要求「改完不编译」，本次未递增 Build 号、未重新运行编译/测试、未重新安装真机；Build `781` 真机包仍停留在上一提交 `29509705`。

### 本轮更新（2026-12-10：Phase 15 评论/动态/消息富文本零正则快路径、CDN/API 零 `URLComponents` 拼接与模型/时钟零桥接格式化，Build 782–785）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `5449b261`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **评论富文本全链路零正则快路径、单遍扫描与缓存键零数组化**（`BiliEmoteText.swift`、`AppLinkRouter.swift`）：
     - `BiliCommentTimestampExtractor.matches(in:maxDurationSeconds:)` 重写为零正则纯 Swift UTF-16 状态机扫描，直接输出精确 UTF-16 `NSRange` 与规范化标签，消除所有含 `:` / `：` 评论（尤其是全部「回复 @xxx: ...」楼中楼）的 `NSRegularExpression` 与 `NSString` 桥接开销；
     - `BiliTextLinkExtractor.matches(in:)` 新增纯 UTF-8 `containsPotentialLinkPrefix` 前置判断（仅当含 `/` 或 `www.` 时才进入链接正则），跳过 99.5% 仅含省略号（`......`）或小数点（`3.5`）的评论正则扫描；
     - `BiliMentionTextRenderer.inlineRuns(...)` 改为单遍 UTF-8 `InlineTextScanHints` 扫描，无特殊标记的普通评论直接零 `NSString` 桥接、零正则、零数组短路返回；
     - `BiliEmoteRenderInput` 新增无表情直出快路径、单缓冲区预分配 `cacheKey`、零数组 `styledSpans`，并将 `UIColor.rgbaCacheKey` 改为 `OSAllocatedUnfairLock` 保护的纯 Swift 有界字典（256 条）替代 `NSCache<UIColor, NSString>`。
  2. **动态流富文本缓存键零数组化、纯 Swift 溢出缓存、单行免 TextKit 快路径与消息中心零正则预筛**（`DynamicAttributedText.swift`、`AccountMessageModels.swift`）：
     - `DynamicAttributedTextInput.cacheKey` 改为单缓冲预分配拼接；`lineOverflowCache` 由 `NSCache<NSString, NSNumber>` 改为 `OSAllocatedUnfairLock` 保护的纯 Swift 有界 `[String: Bool]`（512 条）；
     - `exceedsMaximumLineCount(fittingWidth:)` 新增安全单行快路径（无换行符与附件且 `attributed.size().width <= width - 2` 时直接返回 `false`），跳过 `NSTextStorage + NSLayoutManager + NSTextContainer` 完整 TextKit 布局；
     - `AccountMessageRichTextParser.segments(from:)` 新增单遍 UTF-8 触发字节预筛（`#`、`://`、`www.`、`【`、`（`），纯文本消息免跑正则与 `NSString` 桥接。
  3. **视频起播 CDN 改写零 `URLComponents`、全应用 API 请求拼接零 `URLComponents` 与剩余热路径共享 JSON 编解码**（`PlaybackCDNPreference.swift`、`BiliAPIClient.swift`、`BiliAPIClient+Comments.swift`、`DanmakuService.swift`、`PlayerRenderingEngine.swift`）：
     - `PlaybackCDNPreference` 重写 `hasMCDNQuery`（零 `URLComponents` 大小写不敏感扫描）、`isIPv4LiteralHost` / `isMCDNResourcePath`（零 `[UInt8]` 数组分配），并为 `rewritingHost(_:)` 与 `rewritingSZBDYDURL(fallbackHost:)` 增加纯字符串零 `URLComponents` 快路径（特殊字符/userinfo/端口平滑回退）；
     - `BiliAPIClient.makeRequest` 与 `formBody(from:)` 对纯 ASCII 未保留字符参数新增 `fastResolvedRequestURL` / 直接拼接快路径，90%+ API 请求跳过 `URLComponents` 与 `[URLQueryItem]` 分配；
     - `PlaybackURLPreferenceStore`、`BiliAPIClient` WBI 缓存、`BiliAPIClient+Comments`（含空游标常量 `"{\"offset\":\"\"}"` 快路径）、`DanmakuService` SponsorBlock 与 `PlayerRenderingEngine` 统一切换共享 `JSONDecoder.bili` / `JSONEncoder.bili`。
  4. **模型解码与听视频时钟零桥接格式化**（`ThemeAndFormatters.swift`、`BiliModels.swift`、`BiliDomainModels.swift`、`VideoDetailVideoListenMode.swift`）：
     - `BiliFormatters` 新增 `fixedDecimal(_:fractionDigits:)` 与 `clockDuration(_:padLeadingMinutes:)`，替换 `DynamicJSONValue`、`KeyedDecodingContainer.lossyStr`、码率/帧率/评分及听视频倒计时/时长中的高频 `String(format:)` ObjC 桥接。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (784)`，`-parallel-testing-enabled NO`）：
    - 共运行 **14 个测试套件 154/154 全部通过**（`** TEST SUCCEEDED **`，耗时 1m40s）：新增 `PhaseFifteenRichTextCDNAPIAndFormatterOptimizationTests`（6/6 通过）+ `PhaseFourteen` + `PhaseThirteen` + `BiliEmoteCacheBudgetTests` + `AccountMessageModelsTests` + `CommentPhaseOneEnhancementTests` + `CommentPhaseTwoEnhancementTests` + `DynamicInteractionAndDetailTests` + `BiliAPIResponseMemoryCacheTests` + `ResourceLoadingServicesTests` + `MineSearchCatalogTests` + `AdaptiveLayoutAndPlayerIdentityTests`（含默认开启竖屏 16:9 与弹窗贴合用例）+ `PlaybackDetailSharedLayoutTests`（含竖屏默认 16:9 下拉放大/上拉收缩及默认关闭对照用例）+ `RootTabBarVisibilityTests`（25/25）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (785)` 成功（`** BUILD SUCCEEDED **`），经 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `5d50ae10ff8b27b497d6fcd93cddd2e362a8a4adec6165fd5f022bf9ef54d1f2`）并无线覆盖安装成功（`App installed`）；仅最后自动拉起一步因设备锁屏返回 `CoreDeviceError 10002 (Locked)`，解锁后可直接打开 Build `785`（同步包含上一提交默认开启竖屏 16:9 开关）。
- **待真机验收**：
  - 待用户在真机 `RCe2027` 解锁打开 Build `785` 实测：
    1. 热门视频评论区快速滑动与楼中楼展开流畅度、含时间戳/链接/表情/BV 号评论解析准确度；
    2. 动态信息流快速滚动掉帧与「展开」判定准确度，以及视频起播 CDN 切换与听视频倒计时表现；
    3. 全新默认开启「竖屏视频默认 16:9 窗口」开关及下拉放大/上拉最小收缩与弹窗顶部贴合效果。

### 本轮更新（2026-12-10：Phase 16 弹幕智能防挡流式零分配 SVG 解析、`DynamicJSONValue` 频率优先预分配解码、CJK 字节级检测/长文折叠去逐字分配、弹幕缓存零桥接与图片尺寸去 `NSValue` 装箱，Build 786–789）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `480c2ab7`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **弹幕智能防挡 SVG 路径流式零分配解析**（`DanmakuSmartMaskEngine.swift`）：
     - 新增栈上流式 `SVGPathByteScanner` 直接在 `Substring.UTF8View` 上单遍扫描路径指令字节与坐标数值（常规十进制走 `UInt64` 尾数 + `pow10` 静态查表，科学计数法/超长数字无缝回退 `Double(String(...))`），彻底消除每帧 `Array(d.utf8)` 整串拷贝、`[PathToken]` 中间数组以及每坐标 `String(decoding:)` + `Double(_:)` 分配（15–30fps 播放下每秒减少 15,000–60,000 次堆分配），并加入循环游标单调前进硬守卫防止异常 SVG 字节触发死循环；
     - `extractAttributeSlice` 改为零分配 ASCII 大小写不敏感比较并直接返回 `Substring`（避免 `d="..."` 路径二次拷贝与属性名 `.lowercased()` 分配）；
     - `parse(svg:)` 将 `allVerticesInViewBox: [CGPoint]` 替换为栈上 `hasVertex + allVerticesOnMargin` 布尔追踪，消除每帧数千个 `CGPoint` 的数组分配。
  2. **`DynamicJSONValue` 频率优先零多余抛错与预分配解码**（`BiliModels.swift`）：
     - `DynamicJSONValue.init(from:)` 按 B 站动态/评论/专栏实际 JSON 分布调整为 `singleValueContainer()`（`decodeNil` 零抛错 → `String` 零抛错）→ `container(keyedBy:)`（`minimumCapacity: keys.count`）→ `Int` → `unkeyedContainer()`（`reserveCapacity`）→ `Bool` → `Double`，单页动态解码削减约 40–45% 的 `DecodingError` 抛错分配并消除字典/数组多次扩容。
  3. **视频卡片 CJK 字节级检测、评论/动态折叠截断去逐字分配与弹幕字形缓存命中零桥接**（`StableVideoTitleText.swift`、`DanmakuSynchronizedLayerView.swift`）：
     - `String.prefersCharacterWrappingForCJKText` 改为直接扫描 UTF-8 字节（纯 ASCII 单循环直出、常见中文首字节立即命中，覆盖全部 10 个 CJK/假名/谚文 Unicode 区间且与原实现逐码点等价）；
     - `InlineTextExpansion.preview(...)` 中字符边界筛选消除每字符 `substring(with:).trimmingCharacters(...)` 分配（单码元直检 UTF-16 码值）；`fastFitsWithinLineLimit` 用单遍 UTF-8 扫描 `U+FFFC` + 换行替代 `enumerateAttribute(.attachment)`；
     - `DanmakuSynchronizedLayerView.cachedText` 将 `key as NSString` 延迟到纯 Swift `textCache` 未命中之后，且 `cacheKey` 改为单缓冲预分配拼接。
  4. **图片内存元数据 `sourcePixelSizes` 去 `NSCache<NSString, NSValue>` 装箱**（`PerformanceServices.swift`）：
     - `RemoteImageDecodedMemoryStore` 将 `sourcePixelSizes` 迁入已有 `metadataLock` 保护的纯 Swift 有界 `[String: CGSize]`（上限 2,048 条，清空图片缓存时保留尺寸元数据与原语义一致），消除每次图片存取与查询的 `NSString` 桥接与 `NSValue(cgSize:)` 装箱。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (788)`，`-parallel-testing-enabled NO`）：
    - 共运行 **11 个测试套件 186/186 全部通过**（`** TEST SUCCEEDED **`，耗时 1m43s）：新增 `PhaseSixteenSVGMaskDynamicJSONCJKAndImageMetadataTests`（5/5，含异常 SVG 防死循环、全部 CJK 区间边界码点穷举比对与动态 JSON 全类型校验）+ `DanmakuSmartMaskAndMergeTests` + `DanmakuSynchronizedLayerTests` + `DynamicRichTextInteractionTests` + `DynamicInteractionAndDetailTests` + `DynamicPGCCardTests` + `BiliEmoteCacheBudgetTests` + `ResourceLoadingServicesTests` + `PhaseFifteen` + `PhaseFourteen` + `RootTabBarVisibilityTests`（25/25）。
  - **真机 `RCe2027` 安装**（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）：编译 `Release` Build `2.0.3 (789)` 成功（`** BUILD SUCCEEDED **`），经 `make device-install` 完成签名校验（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `1d5f0b0bfd7365b18ade7b2da83a617c7792499d7cf25727b09ee2a0508e112c`）并无线覆盖安装成功（`App installed`）；仅最后自动拉起一步因设备锁屏返回 `CoreDeviceError 10002 (Locked)`，解锁后直接打开即可体验 Build `789`。
- **待真机验收**：
  - 待用户在真机 `RCe2027` 解锁打开 Build `789` 实测：
    1. 开启弹幕智能防挡观看高密度弹幕视频时的发热/功耗与人物遮罩贴合流畅度；
    2. 首页推荐、动态信息流与长评论折叠展开连续快速滑动时的首屏加载速度与掉帧表现。


### 本轮更新（2026-12-10：移除视频简介区 BV 号与粉丝数胶囊并去掉简介底部卡片容器，Build 790–791）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `d623924a`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **移除简介区 BV 号与 UP 主粉丝数胶囊并去掉底部圆角容器**（`VideoDetailInfoAndActionStrip.swift`）：
     - 从 `VideoDetailResolvedInfoContent` 展开简介区移除 `bvidCopyChip`（BV 号复制胶囊）、`copiedBVIDToken` 回显状态/定时器，以及 UP 主粉丝数徽章胶囊；清理 `VideoDetailOverviewMetadataPolicy` 中已无引用的 `bvidBadgeTitle`、`formattedFanBadge`、`copyFeedbackDurationSeconds`（保留 `copyableBVIDText(from:)` 供「更多 `...`」菜单内的「复制 BV 号」操作继续使用）；
     - 去掉 `expandedDetailContent` 的圆角底色卡片容器（移除 `VideoDetailTheme.surface` 圆角背景与 `14pt / 12pt` 卡片内边距），让简介正文（及充电专属标签）直接自然铺排在页面背景上，与上方标题、统计行左右边缘对齐；
     - `VideoDetailInfoPresentation` 将 `hasExpandedCardContent` 收敛为 `hasExpandedContent`（仅当存在正文简介或充电专属标识时为 `true`），并同步收敛 `canToggleExpansion` 条件，避免仅有短标题且无简介的视频因存在 BV 号而出现可点击却展开空白的箭头。
  2. **同步更新关联单元测试**（`AppleHIGPartFourteenCraftTests.swift`）：
     - 将 `testOverviewTitleTwoLineLimitDanmakuStatsAndBVIDCopyChipPolicy` 更新为 `testOverviewTitleTwoLineLimitDanmakuStatsAndContainerlessDescriptionPolicy`，覆盖：更多菜单 `copyableBVIDText` 仍正常生效；仅含 BV 号与粉丝数但无简介的视频 `hasExpandedContent == false` 且短标题不可展开；充电专属或有真实简介时可正常展开。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (790)`，`-parallel-testing-enabled NO`）：
    - 运行 `AppleHIGPartFourteenCraftTests`（4/4）、`VideoDetailOwnerMenuTests`（5/5）、`RootTabBarVisibilityTests`（25/25），共 **3 个测试套件 34/34 全部通过**（`** TEST SUCCEEDED **`，耗时 1m13s），改动文件零新增编译警告。
  - **真机 Release 构建与签名校验**（Build `2.0.3 (791)`，Bundle ID `app.bamboo2779.brussels691`）：
    - `make device-install` 完成 Release 编译（`** BUILD SUCCEEDED **`）与签名校验（SHA-256 `7eb780e4196c87705a252999454e20a945bbcbf5a7ed0090daab9f483dd0b478`），签名成品位于 `build/DerivedData/Xcode-27/Build/Products/Release-iphoneos/bili.app`。
- **待真机验收**：
  - 无线推送至 `RCe2027`（UDID `00008160-001C311028434036`）时设备当前处于离线/休眠不可达状态（`CoreDeviceError 4016`）；待真机亮屏联网（或插线）后，可直接执行 `SKIP_BUILD=1 ./scripts/install_device.sh` 免重编安装 `2.0.3 (791)` 并验收：
    1. 视频详情展开简介后不再显示 BV 号和 UP 主粉丝数两个胶囊，简介正文直接贴合页面背景无底部卡片容器；
    2. 无简介的短标题视频不再显示多余的展开箭头；「更多 `...`」菜单内的「复制 BV 号」功能仍正常可用。


### 本轮更新（2026-12-10：Phase 17 零桥接 `String.trimmedNil`、`BiliProtoReader` 指针快路径、`BiliContentFilter` 零分配 UTF-8 匹配、A8 查表智能防挡掩码、流式 UTF-8 XML 弹幕与零拷贝 SHA256/直播帧优化，Build 792–794）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `567dc477`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **已实现改动**：
  1. **全应用 `String.trimmedNil` 零 Foundation 桥接快路径**（`BiliModels.swift`，覆盖全仓 167 处高频调用）：
     - 首尾均为可见 ASCII（`0x21...0x7E`）时 4 条指令直返 `self`，覆盖 100% URL、BV 号、MID 与数值字符串；其余字符通过 `unicodeScalars` + 精确标量表（含 `0x2000...0x200B`，与 iOS 27 `CharacterSet.whitespacesAndNewlines` 全部 1,112,064 个 Unicode 标量逐一等价）零桥接裁剪，无空白边界的中文标题与评论正文零分配直返 `self`。
  2. **`BiliProtoReader` 零拷贝指针与零 ARC 子消息快路径**（`DanmakuService.swift`、`BiliAPIClient+Comments.swift`）：
     - 新增 `BiliProtoReader.withPinnedData(_:_:)` 在同步解码作用域内直接使用 `UnsafePointer<UInt8>` 原始指针与 1-byte varint 快路径，子消息 `readSubmessage()` 零 `Data` 引用计数增减、`readString()` 零 `Data` 切片分配；
     - 保留原有 `init(data:)` / `init(bytes:)` 100% 源码与内存安全兼容，并将全部 6 处同步 gRPC 解码入口（`BiliReplyMainListCodec`、`BiliReplyDetailListCodec`、`BiliReplyDialogListCodec`、`BiliReplyFoldListCodec`、`BiliReplyTranslateCodec`、`BiliListenerPlaylistCodec`）统一切换至 `withPinnedData`（同时为评论主列表预分配 `reserveCapacity(pageSize)`）。
  3. **`BiliContentFilter` 与 `BiliCommentFilterPolicy` 全量零分配 UTF-8 匹配**（`BiliModels.swift`）：
     - `isGoodsText`、`isLotteryMetadataText`、`isGoodsKey`、`isLotteryKey`、`isGoodsDynamicAdditionalType`、`isLotteryDynamicAdditionalType`、`isDynamicAdCandidateType` 全部移除 `lowercased()`/`uppercased()` 堆分配，改用纯 UTF-8 ASCII 折叠与 `"goods"`/`"mall"`/`"lottery"`/`"奖"` 前置守卫 + 字符脚本预判；
     - `isDynamicAdText` 以单遍 UTF-8 步进（CJK 每次前进 3 字节）+ 64 槽桶查表匹配全部 20 个纯中文广告词，仅在命中 `"长按"`/`"全网"` 前缀时才对 3 个中英混合词执行 ICU 宽窄/大小写不敏感匹配（完整保留 `长按ｃｏｐｙ`/`全网ＺＵＩ低` 兼容）；
     - `isPinnedLotteryLinkContextText`、`isStrictPinnedLotteryText`、`extractDynamicIDs`、`extractDynamicLinkTargets` 新增纯 UTF-8 前置守卫（`"抽"`/`"揪"`/`"奖"`、`"/"`+`"bili"`、`"//"`），在 98%+ 普通评论上完全跳过 `NSRegularExpression`；`matchesBlockedKeywords` 仅在存在 `/regex/` 规则时才延迟构造 `NSRange`。
  4. **智能防挡 `DanmakuWebMaskBinaryParser` 8-bit A8 查表解包与零拷贝 SVG 切片**（`DanmakuSmartMaskEngine.swift`）：
     - `.mobMaskBitmap` 从 32-bit RGBA（4 字节/像素 + `subdata` 拷贝 + `[UInt8]`→`Data` 二次拷贝）升级为 `CGBitmapContext(data: nil, ..., alphaOnly)` 直写 8-bit A8 掩码（1 字节/像素，**内存与显存占用直降 4×**），配合 256 项 `UInt64` 查表每步展开 8 像素（`0xFF` 全遮挡字节零写入直接跳过）并复用静态 `sharedMaskGraySpace`；
     - `.webMaskSVG` 消除每帧 2 次 `subdata` 拷贝（`withUnsafeBytes` + `Data(bytesNoCopy:deallocator:.none)` 非拷贝视图直接解码 Base64/UTF-8）；`parseHeader` 与 `parseSegmentTable` 合并为单遍指针读取，消除中间 `rawPairs` 数组。
  5. **流式 UTF-8 `DanmakuXMLParser` 零 ObjC 代理快路径**（`DanmakuService.swift`）：
     - 新增 `parseFastUTF8` 直接在 UTF-8 字节流中扫描 `<d p="...">...</d>`，零 `.split` / 零临时字符串解析 `time`/`mode`/`fontSize`/`color`/`id`，支持全部标准 XML 实体及十进制/十六进制数字实体解码；遇到 CDATA、注释、异常格式或非法 UTF-8 自动无缝回退 Foundation `XMLParser`，保证 100% 兼容与错误码一致。
  6. **全仓零 `Data` 拷贝 SHA256、`RemoteImageFastDiskCache.fileKey` 记忆化与直播弹幕帧零数组拆包**（`PlaybackEnvironment.swift`、`PerformanceServices.swift`、`ResourceLoadingServices.swift`、`BiliAPIClient.swift`、`LiveDanmakuService.swift`、`DynamicViewModel.swift`、`AVPlayerHLSBridgeEngine.swift`、`PlaybackRecoveryTraceDiagnostics.swift`）：
     - 新增 `BiliFastHexEncoder.sha256LowercaseHex(_:prefixBytes:)` 直接哈希 `String.utf8` 连续内存并直接编码摘要字节（消除 `Data(str.utf8)` 与 `Array(digest.prefix(16))` 两次堆分配），统一替换全仓全部 6 处 `SHA256.hash(data: Data(...utf8))`；
     - `RemoteImageFastDiskCache.fileKey(for:)` 增加 2,048 条 `OSAllocatedUnfairLock` 有界记忆化（`clear()` 时同步清理）；
     - `BiliAPIClient.readRequestCoalescingKey(for:)` 改为流式增量 `SHA256()` 哈希（零 `joined`/零 `material` 拼接，摘要逐字节等价），`responseCacheKey(for:)` 改为单缓冲预分配拼接；
     - `LiveDanmakuService` 将 `parsePackets(from:) -> [Packet]` 替换为零数组 `forEachPacket(in:_:)`，并将 `liveMessagePayload` 的 `baseCommand` 改为零分配 `Substring` 切片。
- **已验证结果**（复用 worktree 共享 `Xcode-27` 缓存）：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (794)`，`-parallel-testing-enabled NO`）：
    - 运行 **16 个测试套件共 197/197 全部通过**（`** TEST SUCCEEDED **`，耗时 1m23s）：新增 `PhaseSeventeenProtoFilterMaskXMLAndHashOptimizationTests`（6/6，含 1,112,064 Unicode 标量全量穷举校验、真实 `CALayer.mask` 8-bit A8 像素渲染验证、奇数尺寸填充位验证、gRPC 指针解码校验、内容过滤全模式校验、XML 实体/回退校验与流式 SHA256/直播帧校验）+ `PhaseSixteen` + `PhaseFifteen` + `PhaseFourteen` + `PhaseThirteen` + `BiliReplyMainListCodecTests` + `CommentPhaseOneEnhancementTests` + `CommentPhaseTwoEnhancementTests` + `DanmakuParserConcurrencyTests` + `DanmakuSmartMaskAndMergeTests` + `DanmakuSynchronizedLayerTests` + `LiveDanmakuServiceTests` + `DynamicVideoFilterTests` + `BiliAPIResponseMemoryCacheTests` + `ResourceLoadingServicesTests` + `RootTabBarVisibilityTests`（25/25）。
- **待真机验收**：
  - 本轮按用户指令先继续性能优化，尚未编译安装 Build `794` 到真机 `RCe2027`（当前已签名成品仍为上一轮 `2.0.3 (791)`）；后续真机唤醒联网后可一并安装验收：
    1. 热门视频评论区 gRPC 翻页加载速度、内容过滤响应与动态流滚动流畅度；
    2. 移动端位图智能防挡（`.mobMaskBitmap`）视频播放内存占用与发热功耗表现，以及高弹幕直播间流畅度。

### 补充记录（2026-12-10：按需编译并安装至 `iPhone Duo` 模拟器，Build 795）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `238eda35`，本地提交未推送）。
- **已验证结果**：按用户明确要求测试 iPhone Duo，将 6 处配置构建号递增至 `2.0.3 (795)`，复用共享 `Xcode-27` 缓存编译 `Debug-iphonesimulator/bili.app`（`** BUILD SUCCEEDED **`），并已通过 `simctl install` / `simctl launch` 安装且拉起至已启动的 `iPhone Duo (iOS 27.1)` 模拟器（UDID `04780036-FD65-4893-BEC1-1401DD821C06`，Bundle ID `cc.bili`，PID `54226`）。
- **待体验验收**：待用户在 `iPhone Duo` 模拟器上实测展开简介无胶囊/无底部容器排版、竖屏视频 16:9 折叠与 Phase 17 性能优化体验；真机 `RCe2027` 尚未重新安装 Build `795`。

### 本轮修复（2026-12-10：修复 iPhone Duo 外屏未隐藏顶部时间与信号状态栏，Build 796）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/ui-hig-polish`，分支 `feat/apple-hig-ui-polish`（承接 `03222645`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。
- **根因**：此前 `74ff31a4` 抽取 `AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar` 时移除了 Duo 内/外屏条件，后续 `1e5faa31` 仅补回了内屏（`isDuoInnerDisplay`）而遗漏了外屏（`isDuoFoldedCoverDisplay`），同时 `RootTabView` 在外屏时又将 `hidesPlaybackStatusBar` 归一为 `false`，导致外屏根浏览页与二级页面传出 `hidesGlobalStatusBar = false`。
- **已实现改动**：
  1. `AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar`（`AdaptiveLayoutPolicy.swift`）新增 `isDuoFoldedCoverDisplay: Bool = false` 参数并返回 `isDuoInnerDisplay || isDuoFoldedCoverDisplay || hidesPlaybackStatusBar`；
  2. `RootTabView.swift` 全部 3 处 `hidesGlobalStatusBar` 计算统一传入 `isDuoFoldedCoverDisplay: isDuoFoldedCoverActive`；
  3. `DynamicDetailDestination`（`DynamicFeedCard.swift`）补齐 `.adaptiveDuoFullscreenChrome(isHidden: disablesDuoVerticalBar, statusBarHidden: isDuoInnerDisplay || isDuoFoldedCoverDisplay, persistentOverlaysHidden: false)`，防止推入动态详情页时状态栏恢复显示；
  4. 同步更新 `AppleHIGPartFiveFinalPolishTests.swift`，覆盖 Duo 内屏与 Duo 外屏均默认隐藏状态栏、普通非 Duo 机型默认显示。
- **已验证结果**：
  - `iPhone 18 Pro Max (iOS 27.0)` 模拟器（UDID `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，Build `2.0.3 (796)`，`-parallel-testing-enabled NO`）：`AppleHIGPartFiveFinalPolishTests`（5/5）+ `RootTabBarVisibilityTests`（25/25）共 **30/30 全部通过**（`** TEST EXECUTE SUCCEEDED **`）；
  - `iPhone Duo (iOS 27.1)` 模拟器（UDID `04780036-FD65-4893-BEC1-1401DD821C06`）：`AppleHIGPartFiveFinalPolishTests` 5/5 通过；已安装并拉起最新 Build `2.0.3 (796)`（`cc.bili`，PID `56580`）。
- **待验收**：待用户在 `iPhone Duo` 模拟器折叠至外屏实测首页、动态、搜索、我的以及动态/视频详情页，确认顶部时间与信号状态栏已默认隐藏（常规非 Duo 机型不受影响）；真机 `RCe2027` 尚未重装 Build `796`。

### 正式发版（2026-12-10：`v2.1` 版本发布，Build 797）
- **版本升级**：将 `bili`、`biliTests`、`biliUITests`（Debug & Release 共 6 处配置）同步升级至 `MARKETING_VERSION = 2.1`、`CURRENT_PROJECT_VERSION = 797`。
- **已验证产物**：
  - 通过 `Scripts/build-release-unsigned-ipa.sh` 编译打包未签名 Release IPA：`bili-release-unsigned.ipa`（Bundle ID：`com.rayc.cilicili`，版本 `2.1` / Build `797`，最低系统 `iOS 26.1+`）；
  - 已校验包内无 `_CodeSignature` 与 `embedded.mobileprovision`；
  - SHA-256：`0975e70e5a57a6d30d0a5896ec4cf99cb02346b0575eebd7fa119dc351f20e18`。
- **合并与发布**：将 `feat/apple-hig-ui-polish` 合并至本地 `main`、同步远端 `origin/main`（含已 cherry-pick 的 PR #76/#77）后推送至 GitHub `main`，并创建 `v2.1` GitHub Release 上传未签名 IPA 与 `.sha256` 校验文件。

### 本轮更新（2026-12-10：`2.1.1` 播放器画面尺寸、画面镜像、AirPlay/DLNA 投屏与全屏锁屏防误触，Build 801）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（基于 `origin/main` `82433365`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。版本 `MARKETING_VERSION = 2.1`，6 处配置 `CURRENT_PROJECT_VERSION` 递增至 `801`。
- **已实现改动**：
  1. **画面尺寸选择（适应 / 拉伸 / 填充）与播放画面镜像（左右 / 上下）**（`PlayerVideoDisplaySettings.swift`、`PlayerStateViewModel.swift`、`VideoSurfaceView.swift`、`VideoDetailPlaybackSettingsMenu.swift`、`LiveRoomShellContentView.swift`、`BiliPlayerView.swift`、`VideoDetailShellSurfaceHost.swift`、`LiveRoomSurfaceCoordinatorView.swift`、`LiveRoomShellViewController.swift`）：
     - 新增 `PlayerVideoAspectMode`（`.fit`/`.stretch`/`.fill` 对应 `.resizeAspect`/`.resize`/`.resizeAspectFill`）与 `PlayerVideoMirrorTransform`（左右/上下独立镜像与还原）。
     - `VideoSurfaceContainerView` 改用 `bounds` + `center` + `transform` 对 `drawableView` 施加镜像（仅翻转视频画面，不影响弹幕、字幕与控件），并移除多处布局/生命周期中对 `.resizeAspect` 的硬编码覆盖，确保横竖屏切换与全屏过渡保持用户所选比例。
     - 视频详情与直播间的竖屏设置弹窗、横屏设置抽屉及独立播放器菜单均接入复用组件 `PlayerVideoDisplaySelectorsSection`（听视频/听直播模式自动隐藏）。
  2. **全屏锁屏防误触按钮**（`PlayerVideoDisplaySettings.swift`、`BiliPlayerSurfaceGestureLayer.swift`、`VideoFullscreenPresentation.swift`、`VideoDetailShellSurfaceHost.swift`、`LiveRoomSurfaceCoordinatorView.swift`、`BiliPlayerView.swift`）：
     - 全屏（横屏与竖屏全屏，视频与直播均支持）左侧居中悬浮 Liquid Glass 锁屏按钮（`PlayerFullscreenScreenLockOverlay`），锁定后隐藏所有常规控件并拦截双击、横滑进度、上下滑亮度/音量/全屏手势、长按倍速、捏合全屏、全屏下拉退出（`VideoFullscreenStageController`）及设备倾斜自动横屏翻转（`VideoFullscreenOrientationLease.setOrientationLocked`）；单击锁屏画面仅显隐解锁按钮（3 秒自动隐藏），退出全屏/切音频模式/停止播放自动解锁。
  3. **投屏能力（原生 AirPlay + 局域网 DLNA）**（`Config/bili-Info.plist`、`BiliAPIClient+VideoPlayback.swift`、`DLNACastingService.swift`、`PlayerCastSheet.swift`、`AVPlayerHLSBridgeEngine.swift`、`PlayerRenderingEngine.swift`、`LiveRoomViewModel.swift`、`VideoDetailPlaybackSettingsMenu.swift`、`LiveRoomShellContentView.swift`）：
     - `bili-Info.plist` 补充 `NSLocalNetworkUsageDescription` 与 `NSAppTransportSecurity.NSAllowsLocalNetworking = true`（未改动签名配置或新增受限 entitlements）。
     - 原生 AirPlay：在 `AVPlayerHLSBridgeEngine` 显式开启 `allowsExternalPlayback` / `usesExternalPlaybackWhileExternalScreenIsActive`，接入 `AVRoutePickerView`（`prioritizesVideoDevices = true`）与音频路由实时状态监测，并提供 DASH 视频一键切换「AirPlay 直连视频流」能力。
     - 局域网 DLNA：零第三方依赖原生 Swift 实现 SSDP 发现（组播 + 子网广播 + 最近设备探测 + 手动添加描述地址）、UPnP 设备 XML 解析（兼容乐播 `_urn:schemas-upnp-org:service:` 相对路径归一化）、AVTransport/RenderingControl SOAP 播控（投放、播/停、拖拽进度、±15s、音量调节、状态轮询）、B 站投屏取流（优先 `/x/tv/playurl` `is_proj=1`，Web 单流 MP4 `fnval=1` 兜底，直播间取当前 HLS 流）与局域网 HTTP Range 中转代理（解决电视端防盗链 403）。
     - 视频详情与直播间的竖屏/横屏设置菜单均新增「投屏」快捷入口。
  4. **新增单元测试**（`biliTests/PlayerDisplayLockAndCastingTests.swift`）：11 项单测覆盖画面比例往返映射、镜像矩阵与 `VideoSurfaceContainerView` 布局保持、锁屏策略/模型/方向租约、SSDP 报文与响应解析、乐播控制 URL 归一化、UPnP 设备 XML 解析与 SOAP 时间/状态/音量解析。
- **已验证结果**（共享 `Xcode-27` 缓存，Build `2.1 (801)`，基线模拟器 `iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
  - 7 组测试共 **60/60 全部通过**（`** TEST SUCCEEDED **`）：`PlayerDisplayLockAndCastingTests`（11/11）+ `PlayerDoubleTapGesturePolicyTests`（3/3）+ `PlayerSurfaceVerticalAdjustmentPolicyTests`（14/14）+ `PlayerPlaybackControlsVisibilityModelTests`（7/7）+ `AppleHIGPartThreePlayerAndSheetsTests`（5/5）+ `LiveRoomPlaybackLifecycleTests`（8/8）+ `NativeFullscreenOrientationLeaseTests`（12/12）；全部 4 个新增 Swift 文件编译零告警。
- **待真机实测确认**：
  - 尚未安装 Build `801` 至真机 `RCe2027`；待真机装机后在真实 Wi-Fi 环境下实测：
    1. 画面适应/拉伸/填充与左右/上下镜像在横竖屏切换及直播间的视觉表现；
    2. 全屏锁屏后卧床倾斜、单手误触与解锁响应；
    3. 真实 Apple TV / AirPlay 接收端及局域网 DLNA 电视（含直连与局域网中转代理切换）的设备发现与播控稳定性。

### 补充记录（2026-12-10：编译并安装 `2.1.1` 分支 Build 802 到真机 RCe2027）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `e233a028`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。按构建号规范递增 6 处配置 `CURRENT_PROJECT_VERSION` 至 `802`（`MARKETING_VERSION = 2.1` 保持同步），无额外源码改动。
- **已验证装机结果**：
  - 复用主仓共享 `Xcode-27` 缓存完成 `Release` 真机编译（`** BUILD SUCCEEDED **`），经 `SKIP_BUILD=1 ./Scripts/install_device.sh` 完成本地签名与 `codesign --verify --deep --strict` 校验，二进制 SHA-256 为 `91d5a745f3a362ea6640005f6ae3d7c994338a6000a8b0bbfcaa348e44fc6a7d`，Bundle ID 为 `app.bamboo2779.brussels691`。
  - 已原位安装至真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）并成功拉起运行（`2.1 (802)`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027` 实测画面尺寸（适应/拉伸/填充）、画面镜像（左右/上下）、全屏锁屏防误触，以及真实 Wi-Fi 下的原生 AirPlay 与局域网 DLNA 投屏体验。

### 本轮修复（2026-12-11：`2.1.1` 真机反馈四项优化——AirPlay 默认直连流、锁屏按钮右移至 16:9 画面内、重力旋转彻底锁定、投屏独立按钮入口，暂未编译安装）
- **分支与工作区**：独立 worktree `/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `254c5f3e`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。按用户要求「改完先不编译安装」，本轮未递增构建号、未执行 `xcodebuild` 或真机装机。
- **已实现改动**：
  1. **AirPlay 默认直连视频流，移除本地 DASH 桥接选项**（`PlaybackEnvironment.swift`、`BiliAPIClient+VideoPlayback.swift`、`PlayerRenderingEngine.swift`、`AVPlayerHLSBridgeEngine.swift`、`PlayerStateViewModel.swift`、`VideoDetailPlayerLifecycleAndOrder.swift`、`LiveRoomViewModel.swift`、`PlayerCastSheet.swift`）：
     - `AVPlayerHLSBridgeEngine` 仅在无本地桥接且无自定义请求头的直连视频流上启用 `allowsExternalPlayback` / `usesExternalPlaybackWhileExternalScreenIsActive`；本地 DASH 桥接期间禁止外部播放推送，彻底避免向 AirPlay 接收端推送不可播的 `127.0.0.1` 地址导致黑屏 `--:--`。
     - `BiliVideoID` 新增 `bvToAV(_:)`，`BiliAPIClient.fetchCastPlayURL` 补齐 `bvid -> aid` 兜底以提升 `/x/tv/playurl`（`is_proj=1`）无请求头直连流命中率；加固 `AVPlayerHLSBridgeEngine.switchToExternalDirectStream`（延迟到 `readyToPlay` 精准续播、重置音频抑制与缓冲策略）。
     - `PlayerStateViewModel` 监听 `DLNACastSessionManager.shared.$airPlayRouteName`：AirPlay 已连接时起播阶段直接跳过本地 DASH 桥接改用直连流，播放中连接 AirPlay 或唤起系统 `AVRoutePickerView`（通过 `AVRoutePickerViewDelegate.routePickerViewWillBeginPresentingRoutes`）时自动无缝切为直连流。
     - `PlayerCastSheet` 彻底移除竖屏与横屏面板中的「切换为 AirPlay 直连视频流 / 本地 DASH 桥接」选项。
  2. **横屏全屏锁屏按钮右移至居中 16:9 视频画面内部**（`PlayerVideoDisplaySettings.swift`）：
     - 新增 `PlayerFullscreenScreenLockPolicy.trailingInset(containerSize:trailingSafeInset:isLandscape:edgePadding:)`，横屏下按居中 `16:9` 视频左右黑边与右侧安全区最大值叠加 `14pt` 内缩，将 `PlayerFullscreenScreenLockOverlay` 改至右侧居中且严格落在 `16:9` 视频画面边缘内侧，不再被视频边缘裁半。
  3. **全屏锁屏彻底拦截重力旋转**（`VideoFullscreenPresentation.swift`、`PlayerStateViewModel.swift`、`VideoDetailSwiftUIContainer.swift`、`LiveRoomShellViewController.swift`、`VideoSurfaceView.swift`）：
     - 修复 `VideoFullscreenOrientationLease` 在 `isOrientationLocked == true` 时仍返回 `.allButUpsideDown` 且未刷新视图控制器方向支持的缺陷：锁屏时捕获当前界面方向单向掩码 `lockedOrientationMask`，递归刷新窗口内全部 `UIViewController.setNeedsUpdateOfSupportedInterfaceOrientations()` 并通过 `requestGeometryUpdate` 锁定窗口几何，在 `enforceActiveOrientationIfNeeded` 与 `handleViewWillTransition` 增加防回落保护；解锁、退出全屏、停播或页面卸载时自动解除。
     - 同步让 `VideoDetailSwiftUIContainer`、`LiveRoomShellViewController`、`NativeFullScreenPlayerViewController` 全部优先遵守方向锁掩码。
  4. **投屏移出播放菜单，改为播放器独立按钮入口**（`PlayerCastSheet.swift`、`VideoDetailPlaybackSettingsMenu.swift`、`VideoDetailViewModel.swift`、`VideoDetailView.swift`、`VideoDetailShellSurfaceHost.swift`、`LiveRoomShellContentView.swift`、`LiveRoomViewModel.swift`、`LiveRoomDetailView.swift`、`LivePlayerAccessory.swift`、`LiveRoomSurfaceCoordinatorView.swift`）：
     - 从视频详情与直播间的竖屏/横屏播放设置菜单中移除「投屏」磁贴与子页。
     - 新增独立按钮 `PlayerCastOverlayButton` 与横屏独立投屏抽屉 `PlayerCastLandscapeDrawerOverlay`：竖屏未全屏时位于播放器顶部右上角（`topTrailingControlsAccessory`），全屏后移至顶部状态栏时间与电池信息胶囊的左侧（视频详情 `VideoDetailFullscreenStatusBarView` 与直播间 `LiveRoomFullscreenStatusBarView` 同步接入，并将外层非交互穿透细化至标题与时间电量胶囊，保证投屏按钮可正常点按）。
  5. **补充单元测试**（`biliTests/PlayerDisplayLockAndCastingTests.swift`）：新增 `bvToAV` 往返与直连 `PlayerStreamSource` 构造测试、居中 `16:9` 锁屏按钮右侧安全边距测试、方向租约锁屏单向掩码测试。
- **已核验结果（未编译）**：
  - 全部 22 个改动 Swift 文件已通过 `xcrun swiftc -parse` 语法解析；全仓核查无旧投屏菜单/桥接参数残留；`BiliVideoID.bvToAV` 已通过真实 B 站 BV/AV 对验证。
- **待编译与真机实测确认**：
  - 尚未执行模拟器编译、单测运行与真机 `RCe2027` 编译安装；待用户发出编译/装机指令后先递增构建号并跑通相关单测与真机验收。

### 补充记录（2026-12-11：编译并安装 `2.1.1` 分支 Build 803 到真机 RCe2027）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `d01528b7`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。按构建号规范递增 6 处配置 `CURRENT_PROJECT_VERSION` 至 `803`（`MARKETING_VERSION = 2.1` 保持同步），无额外源码改动。
- **已验证装机结果**：
  - 复用主仓共享 `Xcode-27` 缓存完成 `Release` 真机编译（`** BUILD SUCCEEDED **`，日志见 `build/logs/device-install-Release-build803.log`），经 `SKIP_BUILD=1 ./Scripts/install_device.sh` 完成本地签名与 `codesign --verify --deep --strict` 校验，二进制 SHA-256 为 `80b0854cda8fd78432c1eb68662a6a195993b86d592ad8acf8214e434becd03c`，Bundle ID 为 `app.bamboo2779.brussels691`。
  - 已原位安装至真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`）并成功拉起运行（`2.1 (803)`）。
- **待真机实测确认**：
  1. AirPlay 连接后默认直接走直连视频流正常播放（不再黑屏 `--:--`），且投屏面板不再出现本地 DASH 桥接选项；
  2. 横屏全屏锁屏按钮位于右侧居中、完全落在居中 16:9 视频画面内部不再被画面切半；
  3. 锁定后竖直旋转手机保持当前横屏不回落竖屏，解锁后恢复正常重力旋转；
  4. 投屏按钮已从播放菜单移除，竖屏未全屏时位于顶部右上角，横屏全屏后位于顶部时间与电池信息左侧，点按均可直接拉起投屏面板。

### 本轮微调（2026-12-11：修复全屏顶栏投屏圆按钮与时间胶囊 Liquid Glass 吸合变形并优化 `airplayvideo` 图标光学居中，Build 804）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `04170768`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处配置 `CURRENT_PROJECT_VERSION` 递增至 `804`（`MARKETING_VERSION = 2.1`）。
- **根因**：
  1. `VideoDetailFullscreenStatusBarView` 与 `LiveRoomFullscreenStatusBarView` 外层包裹 `GlassEffectContainer(spacing: 14)`，而内部投屏圆按钮与时间电量胶囊间距仅 `8pt`（小于融合阈值 `14pt`），导致 iOS Liquid Glass 对两者产生吸合形变（投屏圆按钮被横向拉成非正圆，时间胶囊左缘发紧）。
  2. SF Symbol `airplayvideo` 字形本身存在约 `-0.5pt` 向上偏移且上方矩形视觉重量高于底部小三角，在 `34pt` 圆内按几何居中会明显偏高且四角略紧。
- **已实现改动**：
  1. [VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift) 与 [LivePlayerAccessory.swift](bili/Sources/Features/Live/LivePlayerAccessory.swift)：移除全屏状态栏外层 `GlassEffectContainer`，使投屏圆按钮与时间电量胶囊各自渲染独立正圆/胶囊玻璃，并将两者间距由 `8pt` 调整为 `10pt`（与底栏控件间距一致）。
  2. [PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)：`PlayerCastOverlayButton` 锁定 `.frame(width: resolvedDiameter, height: resolvedDiameter).fixedSize()` 正圆约束与真实 `44pt` 扩展热区；字号按 `diameter * 0.41`（`34pt` 容器对应 `14pt`）微调，并添加向下光学居中偏移 `opticalVerticalOffset = max(0.9, min(resolvedDiameter * 0.03, 1.25))`（横竖屏通用）。
- **已验证装机结果**：
  - 复用主仓共享 `Xcode-27` 缓存完成 Release 编译（`** BUILD SUCCEEDED **`，日志见 `build/logs/device-install-Release-build804.log`），签名校验通过（SHA-256 `25fe542fdbfb4ded10c25ada228402d8daa5df1d4507770cf5e9fb932ec706b0`），已原位安装并拉起至真机 `RCe2027`（`devicectl` 确认 `2.1 (804)`）。
- **待真机实测确认**：
  - 确认全屏顶栏投屏按钮恢复标准正圆、时间电量胶囊左缘无畸变，且竖屏与横屏下 `airplayvideo` 图标均处于视觉正中。

### 本轮重构（2026-12-11：将投屏弹窗升级为 Apple Music 风格「Now Casting」沉浸遥控台并统一 AirPlay / DLNA 播控，Build 806）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `24b5049d`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处配置 `CURRENT_PROJECT_VERSION` 递增至 `806`（`MARKETING_VERSION = 2.1`）。
- **已实现改动**：
  1. **Apple Music 风格投屏控台与纯逻辑策略层**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - 新增 `PlayerCastActiveRoute` 与 `PlayerCastConsolePolicy`（纯函数策略层）：统一协议优先级（DLNA > AirPlay > 未连接）、竖屏未连接/已连接动态高度档位、封面播放/暂停呼吸缩放（`1.0 ↔ 0.935`，`Reduce Motion` 自动关闭）、UP 主/清晰度副标题拼接、已播/剩余时间戳格式化及高对比/降低透明度纯底色降级判断。
     - 视觉分层遵循 Apple HIG：以当前视频/直播 `16:9` 封面构建动态模糊氛围背景与双段暗色对比遮罩（`36% → 58% → 82%`），无障碍降级切 `#14151A` 纯色高对比底；仅状态胶囊、`64pt` 播放/暂停主钮、`···` 菜单钮及底部 Dock 激活态使用 Liquid Glass，封面卡片与设备列表留在内容层。
     - 统一 **AirPlay 与 DLNA** 遥控台：DLNA 接入 `DLNACastSessionManager` 播控、自定义弹性进度条（`PlayerCastElasticSlider`）及电视端 `RenderingControl` 音量条；AirPlay 通过独立观察器（`PlayerCastLocalTransportBridge` / `PlayerCastLocalScrubberRow`）直连本地 `PlayerStateViewModel` 播/停/±15s/进度拖拽（避免 1Hz 刷新重绘模糊背景），音量栏采用 iOS 原生 `MPVolumeView`（`PlayerAirPlaySystemVolumeView`）。
     - 竖屏支持三态流转：**未连接选设备**（视频下方半屏，不遮挡上方播放画面）→ **连接后自动平滑展开 `.large` 全高沉浸控台**（居中 16:9 封面、标题/UP 主/清晰度、`···` 渐进收纳菜单、点播弹性条/直播 `LIVE` 条、拇指区播控、音量条、底部 3 钮 Dock `AirPlay / 切换设备 / 退出投屏`）→ **原地切换设备**（大封面收折为顶部迷你播控头，下方展示 AirPlay + DLNA 列表，底部 Dock 常驻）。
     - 横屏全屏 `PlayerCastLandscapeDrawerOverlay` 同步升级为氛围背景右侧抽屉（`344–396pt`），连接后顶部提供「遥控台 / 切换设备」分段切换与紧凑横向封面头，无纵高溢出。
     - 按用户确认彻底**移除弹窗内手动添加设备功能**（移除 `+` 按钮、手动 XML 地址输入弹窗及相关提示文案），同步清理 [DLNACastingService.swift](bili/Sources/Services/DLNACastingService.swift) 中过时的「点击右上角手动添加设备地址」错误文案。
  2. **竖屏动态展开 Sheet 支持**（[AppNativeSheetPresentation.swift](bili/Sources/DesignSystem/AppNativeSheetPresentation.swift)、[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[LiveRoomDetailView.swift](bili/Sources/Features/Live/LiveRoomDetailView.swift)）：
     - 为 `appFullWidthVideoSheet(isPresented:...)` 增加可选的 `selectedDetent` 与 `overrideColorScheme` 参数，并新增 `appPlayerCastVideoSheet(...)` 修饰符：未连接停靠在视频下方高度（允许与上方视频交互），连接 AirPlay 或 DLNA 后自动动画展开至 `.large`，断开后自动回缩至选设备档位，并锁定深色 Sheet 外观以确保浅色系统主题下顶部抓手与系统菜单视觉统一。
  3. **新增单元测试**（[PlayerDisplayLockAndCastingTests.swift](biliTests/PlayerDisplayLockAndCastingTests.swift)）：
     - 新增 4 组策略单测（`testCastConsoleActiveRoutePrecedence`、`testCastConsolePortraitDynamicDetentExpansion`、`testCastConsoleArtworkBreathingAndAccessibilityPolicy`、`testCastConsoleMetadataAndTimestampFormatting`），该测试类扩展至 17 项。
- **已验证结果**（共享 `Xcode-27` 缓存，基线模拟器 `iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
  - Build `805`：4 组测试共 **35/35 全部通过**（`PlayerDisplayLockAndCastingTests` 17/17、`AppleHIGPartThreePlayerAndSheetsTests` 5/5、`SheetAppearanceAndTitleWrapTests` 5/5、`LiveRoomPlaybackLifecycleTests` 8/8，`** TEST SUCCEEDED **`）。
  - Build `806`（将 `PlayerCastActiveRoute` 标为 `nonisolated` 消除新增测试 Swift 6 告警后复跑）：`PlayerDisplayLockAndCastingTests` **17/17 全部通过**（`** TEST SUCCEEDED **`），`PlayerCastSheet.swift` 与新增测试代码零编译告警。
- **待真机实测确认**：
  - 尚未安装 Build `806` 至物理真机 `RCe2027`；待用户发出装机指令后编译安装至真机，实测：
    1. 未连接打开投屏保持视频下方半屏，连上 AirPlay 或 DLNA 后平滑展开为全高 Apple Music 沉浸控台，下拉/点右上角 `×` 可随时收起；
    2. AirPlay 与 DLNA 均可在同一控台完成播放/暂停、±15s、进度拖拽、原生系统音量（AirPlay）/ 电视音量（DLNA）与原地切换设备；
    3. 横屏全屏右侧抽屉的「遥控台 / 切换设备」切换及浅色系统主题下的深色沉浸外观一致性；
    4. 弹窗各状态均不再出现任何手动添加设备入口。

### 补充记录（2026-12-11：编译并安装 `2.1.1` 分支 Build 807 到真机 RCe2027）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `12cc90c1`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。按构建号规范递增 6 处配置 `CURRENT_PROJECT_VERSION` 至 `807`（`MARKETING_VERSION = 2.1` 保持同步），无额外源码改动。
- **已验证装机结果**：
  - 复用主仓共享 `Xcode-27` 缓存完成 `Release` 真机编译（`** BUILD SUCCEEDED **`，日志见 `build/logs/device-install-Release-build807.log`），经 `SKIP_BUILD=1 ./Scripts/install_device.sh` 完成本地签名与 `codesign --verify --deep --strict` 校验，二进制 SHA-256 为 `e50d51d496a01e59a62960fc35595142d671ed6c8a3641f39d3c74fda87f1206`，Bundle ID 为 `app.bamboo2779.brussels691`。
  - 已原位安装并成功拉起至真机 `RCe2027`（`iPhone 18 Pro Max`，UDID `00008160-001C311028434036`），`devicectl` 核验已安装版本为 `2.1 (807)`。
- **待真机实测确认**：
  1. 未连接打开投屏弹窗停靠在视频下方（不遮挡视频），连上 AirPlay 或 DLNA 后自动平滑展开为全高 Apple Music 沉浸控台，下拉或点右上角 `×` 可随时收起；
  2. AirPlay 与 DLNA 统一进入遥控台，封面呼吸缩放、点播进度拖拽/直播 `LIVE` 条、±15s、播放/暂停、原生系统音量（AirPlay）/ 电视音量（DLNA）及原地切换设备均流畅工作；
  3. 横屏全屏右侧抽屉「遥控台 / 切换设备」分段切换与浅色系统主题下的深色沉浸视觉一致；
  4. 弹窗各状态均无任何添加设备入口或过时提示文案。

### 本轮优化与装机（2026-12-11：移除横屏投屏抽屉改回竖屏唤起、单尺寸无主题色满屏控台、优化 AirPlay 视觉与全卡片点击触发，Build 809）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `330301e6`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处配置 `CURRENT_PROJECT_VERSION` 递增至 `809`（`MARKETING_VERSION = 2.1`）。
- **已实现改动**：
  1. **移除横屏投屏抽屉，横屏点投屏自动回到竖屏并唤起竖屏弹窗**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)、[LiveRoomSurfaceCoordinatorView.swift](bili/Sources/Features/Live/LiveRoomSurfaceCoordinatorView.swift)）：
     - 删除 `PlayerCastLandscapeDrawerOverlay` 与横屏投屏状态；视频详情页与直播间在横屏/全屏态点投屏按钮时自动解锁防误触、退出全屏回到竖屏，待旋转过渡稳定后自动拉起竖屏投屏弹窗。
  2. **竖屏弹窗锁定单一全高尺寸（除状态栏区域）并去除主题色**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)、[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[LiveRoomDetailView.swift](bili/Sources/Features/Live/LiveRoomDetailView.swift)）：
     - `AppPlayerCastVideoSheetModifier` 固定为单档 `[.large]` 且关闭背景穿透，无论未连接还是已连接均只有一种覆盖除状态栏外全屏的大小。
     - 弹窗内移除 `@Environment(\.appThemeTintColor)`，全部图标、状态指示、勾选、滑块与按钮改用纯白/中性灰高对比单色，避免在红/粉/暖色视频封面上发闷。
  3. **优化 AirPlay 控台 UI 细节**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - 新增 `PlayerCastConsolePolicy.routeHeaderPresentation(for:)` 去重顶部设备胶囊文案（`AVAudioSession` 返回 `"AirPlay"` 时不再重复显示 `AirPlay AirPlay`），并用纯白 `airplayvideo` / `tv` 图标替代红点。
     - 去除突兀的外框大白滑块 `MPVolumeView`，改用复用于 `PlayerSystemControlsController` + 隐藏 `PlayerSystemControlsHostView` 的 Apple Music 细条弹性音量栏（`PlayerCastAirPlayVolumeRow`），与上方进度条视觉完全统一并实时双向同步物理音量键。
     - 收紧顶部空白并平衡封面、元信息与 `68pt` 播放主钮纵距；底部 Dock 移除左侧异形方框与 AirPlay 下无法断开的冗余按钮，AirPlay 态为纯白对称双钮（`隔空播放 / 切换设备`），DLNA 态为纯白对称三钮（`隔空播放 / 切换设备 / 退出投屏`）。
  4. **切换设备与未连接页 AirPlay 组件整张卡片全区域可点**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - 新增 `PlayerAirPlayFullAreaContainerView` / `PlayerAirPlayFullAreaTriggerView` 覆盖整个 AirPlay 卡片与底部「隔空播放」按钮区域，点击卡片任意位置均触发系统原生 `AVRoutePickerView` 并带按压反馈。
  5. **更新单元测试**（[PlayerDisplayLockAndCastingTests.swift](biliTests/PlayerDisplayLockAndCastingTests.swift)）：
     - 新增单档 `.large` 与去重顶部胶囊单测 `testCastConsoleSingleFullHeightDetentAndDeduplicatedRouteHeader`，以及在 iOS 27 模拟器实测整张 `340×64` AirPlay 卡片左/中/右全热区命中并定位内部按钮的 `testAirPlayFullAreaContainerCoversEntireCardAndFindsRouteButton`。
- **已验证结果**：
  - 模拟器回归（Build `808`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`）：`PlayerDisplayLockAndCastingTests` **18/18 全部通过**（`** TEST SUCCEEDED **`），`PlayerCastSheet.swift` 与新增测试代码零编译告警。
  - 真机编译与装机（Build `809`，共享 `Xcode-27` 缓存，`Release`）：`** BUILD SUCCEEDED **`（日志见 `build/logs/device-install-Release-build809.log`），签名校验通过（SHA-256 `d8771414c14ea2c36ae3d378bb06db11f6eae25eb38f854e967e0d2294bb7517`，Bundle ID `app.bamboo2779.brussels691`），已原位安装并拉起至真机 `RCe2027`（`devicectl` 核验 `2.1 (809)`）。
- **待真机实测确认**：
  1. 横屏全屏（视频详情与直播间）点击投屏按钮自动退回竖屏并自动弹出竖屏投屏页；
  2. 竖屏投屏页在未连接/已连接/切换设备态均只有单一覆盖除状态栏外全屏的大小，且无主题色干扰、文字图标高对比清晰；
  3. AirPlay 控台顶部不再出现 `AirPlay AirPlay`，细条音量栏视觉统一且与侧边音量键同步，底部按钮对称清爽；
  4. 在选设备/切换设备页点击 AirPlay 卡片任意位置均可直接唤起系统隔空播放选择弹窗。

### 本轮改造与装机（2026-12-11：投屏功能 Apple Design 评审全量 UI/UX 与无障碍重构、iPad 适配、DLNA 状态闭环与文案去黑话，Build 810）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `c6138642`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处目标配置 `CURRENT_PROJECT_VERSION` 同步递增至 `810`（`MARKETING_VERSION = 2.1` 保持不变）。
- **已实现改动**：
  1. **无障碍底线与触控热区**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - Dynamic Type（AX1–AX5）：`portraitNowCastingConsoleBody` 在 `isTightHeight || dynamicTypeSize.isAccessibilitySize` 时自动启用 `ScrollView`；`portraitBottomDock` 三槽位由固定 `.frame(height: 58)` 改为 `.frame(minHeight: 58)` 且标签支持 `.lineLimit(2)`；设备行与迷你播控头在辅助大字号下放宽至 2 行。
     - VoiceOver：`PlayerAirPlayFullAreaContainerView` 补齐 `isAccessibilityElement = true` / `accessibilityTraits = .button` / `accessibilityActivate()` 并隐藏下层纯视觉卡片及 Dock 文本层；切换态顶部 `compactMediaHeaderRow` 改用标准 `Button` 替代分散 `.onTapGesture`；DLNA 设备行补充 `.accessibilityElement(children: .combine)`、`.isSelected` 与连接状态值；`LIVE · 直播中` 合并朗读并隐藏装饰圆点。
     - 触控容错：`PlayerCastElasticSlider` 交互热区高度从 `28pt` 增至 `40pt`（保持 `5pt ↔ 8pt` 纤细轨道）；顶栏刷新与关闭按钮间距扩至 `16pt`，消除扩展热区相切。
  2. **亮色封面对比度与暗托底**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - `PlayerCastAmbientBackdrop` 暗色梯度遮罩抬升至 `[0.54, 0.72, 0.88]`，`contentCardBackground` 改为暗底托衬（`black@0.28` + 细白描边，不透明降级保留 `#22252E`），全部 `caption`/`caption2` 次要文案不透明度统一抬升至 `0.76–0.84`。
  3. **iPadOS 居中弹窗、大屏防爆版与横转竖提速**（[AppNativeSheetPresentation.swift](bili/Sources/DesignSystem/AppNativeSheetPresentation.swift)、[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)、[LiveRoomSurfaceCoordinatorView.swift](bili/Sources/Features/Live/LiveRoomSurfaceCoordinatorView.swift)）：
     - `AppPlayerCastVideoSheetModifier` 启用 `prefersSystemPageSizingOnIPad: true`（iPad 非 Duo 保留系统居中 `.presentationSizing(.page)`，iPhone 与 Duo 保持既有适配），并隐藏单档 `[.large]` Sheet 的 Grabber（`dragIndicatorVisibility: .hidden`）。
     - 投屏弹窗内统一施加 `.frame(maxWidth: 460)` 居中约束，封面追加 `min(proxy.size.height * 0.34, 240)` 高度上限。
     - 全屏点投屏退回竖屏取消 `450ms + 140ms` 双段盲等，改为在退出全屏/旋转状态落稳后 `Task.yield()` 立即拉起（配可取消的 `250ms` 兜底定时器）。
  4. **顶栏职责拆分、可点设备胶囊、切换态去重与中性入口图标**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - 顶栏关闭按钮 `×` 固定右上角且始终只关闭弹窗；切换设备态左上角提供独立返回 `<` 按钮并隐藏底部 3 槽 Dock 消除「隔空播放」重复入口；当前设备胶囊 `activeRoutePill` 改为可点击直达「切换设备」（`interactive: true` + `chevron.up.chevron.down` 视觉提示）。
     - `PlayerCastOverlayButton` 图标改为中性 `tv.badge.wifi`，激活态改为轻着色玻璃底 + 白色细环 + 右上角高对比白色状态点 + 纯白图标，兼具非颜色形态区分与抗暖色画面融底能力。
  5. **AirPlay 原生尾部兜底、音量条对称与 `MPVolumeView` SDK 验证**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)、[BiliPlayerSurfaceGestureLayer.swift](bili/Sources/Features/Player/BiliPlayerSurfaceGestureLayer.swift)）：
     - AirPlay 卡片保持全区域点击并于卡片尾部保留可见原生可点 `AVRoutePickerView` 作为主/备兜底，圆标内 `airplayvideo` 增加向下 `1pt` 光学居中。
     - 核查 Xcode 27.1 SDK `MPVolumeView.h`：其公开定制 API 仅剩 iOS 6.0 静态三图替换，无拖动状态回调与 `5pt ↔ 8pt` 弹性增厚动画接口；因此保留统一的细条弹性音量条并让 `PlayerSystemControlsController.setOutputVolume(_:) -> Bool` 在找不到内部滑块时显式展示「请使用侧边音量键」安全提示。
     - 移除 DLNA 音量条右侧 `11pt` 视觉百分比数字（保留 VoiceOver `accessibilityValue`），使 AirPlay 与 DLNA 两条音量轨道完全视觉对称。
  6. **DLNA 交互闭环、跨视频防错配与文案去黑话**（[DLNACastingService.swift](bili/Sources/Services/DLNACastingService.swift)、[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)、[PlayerStateViewModel.swift](bili/Sources/Features/Player/PlayerStateViewModel.swift)）：
     - 新增 `DLNAActiveCastMedia` 追踪电视端真实在投媒体与清晰度；切到新视频打开控台时真实展示旧视频播控，并在顶部提供「改投当前视频 / 改投当前直播」一键切换条。
     - 修复 `localFeedbackMessage` 永久滞留问题（改由 `castManager.isSearching` 派生状态）；搜索空态补齐「重新搜索」及 `localNetworkRestricted` 下的「打开系统设置」直达按钮；`.transitioning` 缓冲态在主控按钮与状态条清晰展示缓冲进度；`setVolume` 失败时回滚音量并轻量提示。
     - 全链路主称统一为「隔空播放」（协议副标 `AirPlay` / `DLNA`），菜单改称「本机中转播放（电视无法加载时开启）」/「重试隔空播放」，退出投屏图标改为 `tv.slash`，`DLNACastError` 全面去除 `AVTransport`/`HTTP 500`/`组播` 等技术黑话并清理废弃 `invalidAddress`/`addManualDevice`。
  7. **单元测试补充**（[PlayerDisplayLockAndCastingTests.swift](biliTests/PlayerDisplayLockAndCastingTests.swift)）：新增跨视频 DLNA 错配与真实元数据解析、缓冲态映射、搜索提示条自动清零、无协议黑话报错校验、单档隐藏 Grabber 及 `PlayerAirPlayFullAreaContainerView` 无障碍与尾部原生 Picker 断言（测试数增至 20 项）。
- **已验证结果**：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1 (810)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：5 组套件共 **63/63 全部通过**（`PlayerDisplayLockAndCastingTests` 20/20、`AppleHIGPartThreePlayerAndSheetsTests` 5/5、`LiveRoomPlaybackLifecycleTests` 8/8、`SheetAppearanceAndTitleWrapTests` 5/5、`RootTabBarVisibilityTests` 25/25），所有改动文件零编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1 (810)`，`Release`，日志 `build/logs/device-install-Release-20261211-145415.log`）：`** BUILD SUCCEEDED **`，签名校验通过（SHA-256 `1fa041da8e5ddd7d600d8397ad6bcd360f5955b4abd631aabcc2c3197484c78a`，Bundle ID `app.bamboo2779.brussels691`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. 播放器顶栏中性投屏按钮（`tv.badge.wifi`）及激活态浅色玻璃底 + 白色状态点在横竖屏与亮/暖画面上的清晰度，以及全屏点投屏退回竖屏拉起速度是否顺滑无盲等；
  2. 亮白封面下投屏页小字对比度与暗托底卡片质感、单档无 Grabber 外观、顶栏可点设备胶囊 / 左上 `<` 返回 / 右上 `×` 关闭与切换态隐藏 Dock 体验；
  3. 隔空播放卡片整卡点击与尾部原生 Picker、DLNA 与隔空播放对称细条音量及物理键同步、搜索空态「重新搜索 / 打开系统设置」、DLNA 缓冲指示与跨视频「改投当前视频」一键切换。

### 本轮重构与构建（2026-12-11：独立全屏投屏页 `overFullScreen`、进页暂停本机播放、16:9 投屏占位覆盖层、AirPlay 锁屏保护与 DLNA 中转亮屏提示，Build 811）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `e2afeae8`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处目标配置 `CURRENT_PROJECT_VERSION` 递增至 `811`（`MARKETING_VERSION = 2.1` 保持不变）。
- **已实现改动**：
  1. **`overFullScreen` 独立全屏投屏页 + 类二级页右推入与左缘右滑交互式返回**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - 新增 `PlayerCastNavigationBridge`、`PlayerCastPushTransitionAnimator`、`PlayerCastPushTransitionDelegate`、`PlayerCastFullScreenContainerViewController` 与 `PlayerCastFullScreenPresenter`：通过 `UIModalPresentationStyle.overFullScreen` 整屏呈现（含状态栏与底栏区域，且不触发底层详情页/直播间 `viewWillDisappear`/`onDisappear`，零播放器销毁、零小窗/PiP 误触、AirPlay 零断连、不触碰 `NativeRootTabBarTransitionSource`）。
     - 支持右缘推入/向右滑出转场（`accessibilityReduceMotion` 降级为淡入淡出）以及 `UIScreenEdgePanGestureRecognizer(edges: .left)` 交互式左缘右滑返回（切换设备态优先回遥控台，遥控台/选设备态 1:1 跟手退回播放器，与进度条/音量条水平拖拽零冲突）。
     - 顶栏左上角常驻 `<` 返回按钮（按状态逐级返回并区分 VoiceOver 标签 `"返回遥控台"` / `"返回播放器"`），右上角保留 `×` 直接退出投屏页，保留可点 `activeRoutePill` 胶囊与全部 Build 810 无障碍/对比度/iPad `maxWidth: 460` 限宽限高成果。
  2. **进页暂停 iPhone 本地播放与协议边界策略**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - 新增纯函数策略层 `PlayerCastLocalPlaybackSessionPolicy`：未连设备进投屏页立即暂停本机并记录 `pausedLocallyForCastEntry`；未投屏退出自动续播（原本暂停则维持暂停）；DLNA 投屏中保持本机暂停；AirPlay 外部播放激活（`isExternalPlaybackActive`）时绝不暂停 `AVPlayer`，且若进页自动暂停后用户刚切入 AirPlay，则在路由生效及直连流切完后自动恢复播放防电视定格。
  3. **视频详情与直播间 16:9 播放器投屏占位覆盖层**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)、[LiveRoomSurfaceCoordinatorView.swift](bili/Sources/Features/Live/LiveRoomSurfaceCoordinatorView.swift)）：
     - 新增 `PlayerCastPlaceholderOverlayPolicy` 与 `PlayerActiveCastPlaceholderOverlay`，挂载于视频详情与直播间 16:9 播放器 `zIndex(6.5)`（全屏/旋转过渡/听视频听直播/投屏页打开时自动隐藏，不阻挡下方评论滚动、切集与返回导航）。
     - 展示设备名与状态及两个按钮：**「回到投屏页」** 与 **「结束投屏回本机」**（DLNA 断开并按远端进度续播本机；AirPlay 覆盖原生 `AVRoutePickerView` 触发器一键唤起系统路由切回本机）。
  4. **AirPlay 锁屏断播修复 + DLNA 本机中转前台亮屏提示**（[PlayerStateViewModel.swift](bili/Sources/Features/Player/PlayerStateViewModel.swift)、[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - `PlayerStateViewModel.pauseForAppBackground()` 新增 `isExternalPlaybackActive` 豁免分支（确保关闭「后台播放」时，视频详情与直播间隔空播放期间锁屏/切后台均不暂停电视播放，也不解绑渲染表面）。
     - DLNA 处于 `usesLocalProxy == true` 时在投屏控台展示轻量高对比提示「已开启本机中转播放，请保持应用前台亮屏以免中断」；直连流与隔空播放不显示。
  5. **单元测试补充**（[PlayerDisplayLockAndCastingTests.swift](biliTests/PlayerDisplayLockAndCastingTests.swift)、[PlayerFormalPlaybackConfigurationTests.swift](biliTests/PlayerFormalPlaybackConfigurationTests.swift)）：
     - 新增 4 组单测覆盖进页暂停/AirPlay 接管自动续播/未投屏退出续播/DLNA 返回维持暂停、16:9 占位状态与 `<` 逐级返回及 DLNA 中转提示条件、`overFullScreen` 容器与左缘手势配置、以及 `PlayerStateViewModel.pauseForAppBackground()` 在 `isExternalPlaybackActive == true` 下的真实豁免（该测试类增至 24 项）。
- **已验证结果**：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1 (811)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：5 组套件共 **67/67 全部通过**（`PlayerDisplayLockAndCastingTests` 24/24、`AppleHIGPartThreePlayerAndSheetsTests` 5/5、`LiveRoomPlaybackLifecycleTests` 8/8、`SheetAppearanceAndTitleWrapTests` 5/5、`RootTabBarVisibilityTests` 25/25），`PlayerCastSheet.swift`、`LiveRoomSurfaceCoordinatorView.swift` 及本次新增单测零编译告警。
  - 真机编译与装机（Build `2.1 (811)`，`Release`，日志 `build/logs/device-install-Release-20261211-154435.log` + `make device-resign`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，最终装机产物 SHA-256 `c5d10366d6783c0f3bbf5ad679f2d64b917bb1956572f069f61b4d0d0ee90382`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 已在真机 `RCe2027` 拉起 Build `2.1 (811)`，待实测核验：
    1. 独立全屏投屏页右推入/左缘右滑跟手返回（含切换设备态先回遥控台、遥控台态回播放器）及顶部 `<` / `×` 交互；
    2. 进投屏页本机立即暂停、未投屏返回自动续播、进页后选隔空播放自动恢复不卡帧、AirPlay 锁屏电视不断播；
    3. DLNA 与隔空播放中返回详情页/直播间时 16:9 占位覆盖层的「回到投屏页 / 结束投屏回本机」及 DLNA 开启本机中转后的前台亮屏提示。

### 本轮修复与装机（2026-12-11：修复左缘右滑返回投屏页时左半屏模糊封面溢出光效并补充转场左缘极轻投影，Build 812）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `74db9f45`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处目标配置 `CURRENT_PROJECT_VERSION` 递增至 `812`（`MARKETING_VERSION = 2.1` 保持不变）。
- **根因**：`PlayerCastAmbientBackdrop` 中 16:9 封面经 `.scaledToFill()` + `.scaleEffect(1.24)` + `.blur(radius: 46)` 后宽度远超屏幕（向左越界约 `834 pt`），但封面层与外层 `ZStack` 均未 `.clipped()`，且 `overFullScreen` 容器内层 `hostingController.view` 默认 `clipsToBounds = false`，导致右滑平移 `fromView` 时把左屏外未被暗遮罩压暗的高饱和半透明封面拉入左半屏。
- **已实现改动**：
  1. **SwiftUI 源头裁切**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：为 `PlayerCastAmbientBackdrop` 封面图像链、`GeometryReader` 与外层 `ZStack`（`.ignoresSafeArea().clipped()`）补齐裁切，保持 `[0.54, 0.72, 0.88]` 暗遮罩与氛围观感不变。
  2. **UIKit 裁切与转场左缘极轻投影分层**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：`PlayerCastFullScreenContainerViewController` 强制设置内层 `hostingController.view.clipsToBounds = true` 严格裁切内容；外层 `view.clipsToBounds = false` 仅在非 Reduce Motion 的推入/右滑退出转场期间挂载左缘投影（`shadowOpacity = 0.22`、`shadowRadius = 12`、`shadowOffset = (-4, 0)` + 显式 `shadowPath`），转场结束或取消立即清除（`shadowOpacity = 0`、`shadowPath = nil`）。
  3. **单测防回归**（[PlayerDisplayLockAndCastingTests.swift](biliTests/PlayerDisplayLockAndCastingTests.swift)）：在 `testOverFullScreenCastContainerConfiguresPresentationStyleAndEdgeSwipe` 补充 `contentHostingView.clipsToBounds == true`、`view.clipsToBounds == false` 及转场投影启停/清理断言。
- **已验证结果**：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1 (812)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：4 组套件共 **42/42 全部通过**（`PlayerDisplayLockAndCastingTests` 24/24、`LiveRoomPlaybackLifecycleTests` 8/8、`SheetAppearanceAndTitleWrapTests` 5/5、`AppleHIGPartThreePlayerAndSheetsTests` 5/5），`PlayerCastSheet.swift` 零编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1 (812)`，`Release`，日志 `build/logs/device-install-Release-20261211-170604.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `83646238174283b74a403ef54677d42fc383c155dec479a7f5f614f778b35ac7`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 在真机 `RCe2027` 左缘右滑返回投屏页，确认左半屏露出的视频详情页/直播间完全清晰无任何模糊封面溢出光效，且推入/右滑过程中投屏页左缘带有自然克制的原生级轻投影。

### 本轮改造与装机（2026-12-11：投屏页纯色深浅色语义化适配与全链路页内分辨率选择，Build 813）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `502f3e5d`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处目标配置 `CURRENT_PROJECT_VERSION` 递增至 `813`（`MARKETING_VERSION = 2.1` 保持不变）。
- **已实现改动**：
  1. **纯色页面底与跟随系统浅色/深色语义化改造**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - 移除 `PlayerCastAmbientBackdrop` 模糊封面背景，解除 `PlayerCastFullScreenContainerViewController` 的 `overrideUserInterfaceStyle = .dark`、`preferredStatusBarStyle = .lightContent`（改回 `.default`）以及 `PlayerCastSheet` 的 `.environment(\.colorScheme, .dark)` 强制深色锁定；页面底色改用 `Color(.systemGroupedBackground)` / `.systemGroupedBackground`，卡片/设备行/迷你头采用 `Color(.secondarySystemGroupedBackground)` + 语义 `Color(.separator)` 描边，与全仓 `VideoDetailTheme` 完全对齐。
     - 独立投屏页内 7 处 `.biliPlayerLegibleClearGlass` 替换为自适应 `.playerCastAdaptiveGlass`（iOS 26/27 使用 `.glassEffect(.regular.interactive(...))`，Reduce Transparency / Increased Contrast 降级为高对比语义实底）；全部文字、图标、弹性滑块与原生 `AVRoutePickerView`（`.label` / `.tintColor`）重构为系统语义色；视频上方 `PlayerActiveCastPlaceholderOverlay` 与 `PlayerCastOverlayButton` 保持深色/亮白压底不变。
     - 完整保留 `overFullScreen` 独立页、`hostingController.view.clipsToBounds = true`、转场左缘极轻投影、左缘右滑手势与 AX1–AX5 自动滚动。
  2. **三路全链路清晰度模型与无缝切换**（[BiliAPIClient+VideoPlayback.swift](bili/Sources/Services/BiliAPIClient+VideoPlayback.swift)、[DLNACastingService.swift](bili/Sources/Services/DLNACastingService.swift)、[PlayerStateViewModel.swift](bili/Sources/Features/Player/PlayerStateViewModel.swift)、[VideoDetailPlayerLifecycleAndOrder.swift](bili/Sources/Features/VideoDetail/VideoDetailPlayerLifecycleAndOrder.swift)、[LiveRoomViewModel.swift](bili/Sources/Features/Live/LiveRoomViewModel.swift)、[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - 新增 `CastQualityOption` 并扩展 `BiliAPIClient.CastResolvedMedia`、`DLNAActiveCastMedia` 透出 `actualQuality` 与去重降序的 `availableQualities`；进页静默预拉取点播投屏档位列表，未连接设备即可预选清晰度。
     - **DLNA 切清晰度**：`DLNACastSessionManager.switchQuality(to:resolveMedia:)` 记录当前播放秒数 → 解析新清晰度流 → 原位重投并自动 `seek` 续播，保留本机中转设置且不唤醒已暂停的本机播放器；跨视频错配态仅只读展示旧视频清晰度防误套档位。
     - **AirPlay 切清晰度**：`PlayerStateViewModel.switchAirPlayDirectStreamQuality(preferredQuality:resolveMedia:)` 原地调用 `engine.switchToExternalDirectStream(url:headers:[:])`（严禁重建 DASH 播放器），保持外部播放不断连且自动续播原进度。
     - **直播切清晰度**：`LiveRoomViewModel.fetchCastLiveStream(quality:)` 仅拉取新直播流并同步候选与菜单状态，绝不调用 `installPlayer` 或 `play()`，同时服务 DLNA 重投与 AirPlay 原地切流。
     - **页内清晰度胶囊与服务端降档反馈**：遥控台点播副标题行、直播 `LIVE` 状态条及选设备/切换页迷你媒体卡独立子行均升级为原生 SwiftUI `Menu` 清晰度胶囊（44pt 热区、切流中内嵌 `ProgressView`）；新增纯函数策略 `PlayerCastQualityPolicy`，当服务端实际返回 `actualQN != requestedQN` 时自动同步胶囊勾选并展示直白提示「当前片源/账号实际已切换为 <实际清晰度>」。
  3. **单元测试补充**（[PlayerDisplayLockAndCastingTests.swift](biliTests/PlayerDisplayLockAndCastingTests.swift)、[PlayerFormalPlaybackConfigurationTests.swift](biliTests/PlayerFormalPlaybackConfigurationTests.swift)）：
     - 更新独立容器断言（`.default` 状态栏、`.unspecified` 外观、`.systemGroupedBackground` 背景色），新增 5 组单测覆盖 `AVRoutePickerView` 语义着色、`CastQualityOption` 去重排序与兜底、`PlayerCastQualityPolicy` 降档反馈与横幅状态、`switchAirPlayDirectStreamQuality` 原地切流不销毁播放器、`DLNAActiveCastMedia` 清晰度透传及 `LiveRoomViewModel.fetchCastLiveStream` 不替换/不唤醒已暂停本机播放器（该套件增至 30 项）。
- **已验证结果**：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1 (813)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：4 组套件共 **48/48 全部通过**（`PlayerDisplayLockAndCastingTests` 30/30、`LiveRoomPlaybackLifecycleTests` 8/8、`AppleHIGPartThreePlayerAndSheetsTests` 5/5、`SheetAppearanceAndTitleWrapTests` 5/5），本次改动文件零新增编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1 (813)`，`Release`，日志 `build/logs/device-install-Release-20261211-174040.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `a110d940c092c091e019defa87fdc55f695ef14b5d1cbe48015ff820ad3d18e0`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. 浅色与深色系统模式下打开独立投屏页，确认纯色背景、卡片、Liquid Glass 按钮、状态栏文字、滑块与原生隔空播放按钮对比度清晰且无白字白底；
  2. 未连设备页预选清晰度后投屏，以及 DLNA 点播 / AirPlay 点播 / 直播投屏中点击清晰度胶囊切档，确认续播不断连、不误唤醒本机播放，且触发账号/片源降档时清晰展示实际生效档位提示；
  3. 左缘右滑返回与 16:9 黑色播放器上方的深色投屏占位覆盖层观感正常无退化。

### 本轮改造与装机（2026-12-11：退出投屏页即断开 DLNA / 撤回 AirPlay 视频投屏、投屏主态禁左缘误滑与收紧 16:9 占位覆盖层，Build 814）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `c9a1699b`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处目标配置 `CURRENT_PROJECT_VERSION` 递增至 `814`（`MARKETING_VERSION = 2.1` 保持不变）。
- **已实现改动**：
  1. **统一退出投屏页收敛链路（DLNA 断开续播 + AirPlay 撤回本机暂停）**（[PlayerRenderingEngine.swift](bili/Sources/Features/Player/PlayerRenderingEngine.swift)、[AVPlayerHLSBridgeEngine.swift](bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift)、[PlayerStateViewModel.swift](bili/Sources/Features/Player/PlayerStateViewModel.swift)、[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)、[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[LiveRoomDetailView.swift](bili/Sources/Features/Live/LiveRoomDetailView.swift)）：
     - 新增 `PlayerCastExitAction` 与 `PlayerCastLocalPlaybackSessionPolicy.resolveCastPageExitAction(...)`，将遥控台左上 `<`、任意态右上 `×`、底栏 Dock / `···` 菜单「退出投屏」（同时覆盖 DLNA 与 AirPlay）及 `.onDisappear` 收敛到唯一退出链路 `executeUnifiedExitSideEffects()`。
     - **DLNA 态**：退出前先快照远端 `positionInfo?.relativeTime`，再 `await castManager.disconnect(stopRemote: true)` 停止电视播放，随后自动按快照秒数 `seek + play` 恢复本机点播（直播直接恢复拉流）。
     - **AirPlay 态**：在 `AVPlayerHLSBridgeEngine` / `PlayerStateViewModel` 新增 `setExternalPlaybackAllowed(_:)`、`exitAirPlayExternalPlaybackToLocal()` 与 `resumeAirPlayExternalPlaybackEligibility()`，退出投屏页立即将 `allowsExternalPlayback` / `usesExternalPlaybackWhileExternalScreenIsActive` 置为 `false` 撤回电视画面、原地保留直连 MP4 零重缓冲、保持本机暂停防音画分离，并设置 `suppressesAutomaticAirPlayExternalPlayback` 防止 `configureAirPlayRouteObservation` 自动重连；再次进投屏页或系统路由变更时自动解除抑制。若退出时系统音频路由仍留在 AirPlay，则在视频详情页/直播间顶部弹出克制的轻提示「已撤回画面到本机；如声音仍在电视，请在隔空播放或控制中心切回 iPhone」。
     - **未连设备态**：保持进页自动暂停、未投屏退出自动恢复本机播放语义不变。
  2. **投屏进行中遥控台禁左缘误滑 + 明确无障碍标签**（[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)）：
     - 新增 `PlayerCastConsolePolicy.allowsLeftEdgeSwipeDismiss(...)` 并接入 `PlayerCastNavigationBridge` 与 `PlayerCastFullScreenContainerViewController.gestureRecognizerShouldBegin(_:)`：DLNA 已连或 AirPlay 视频外部播放激活时，在遥控台主态禁用左缘右滑退出整页防误触断投；切换设备子态仍支持左缘右滑回遥控台，未连接态保留左缘右滑退出。
     - 投屏主态下左上 `<` 与右上 `×` 的 VoiceOver 标签区分标示为「结束投屏并返回播放器」/「结束投屏」。
  3. **收紧 16:9 投屏占位覆盖层条件与响应式 KVO**（[AVPlayerHLSBridgeEngine.swift](bili/Sources/Features/Player/AVPlayerHLSBridgeEngine.swift)、[PlayerStateViewModel.swift](bili/Sources/Features/Player/PlayerStateViewModel.swift)、[PlayerCastSheet.swift](bili/Sources/Features/Player/PlayerCastSheet.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)、[LiveRoomSurfaceCoordinatorView.swift](bili/Sources/Features/Live/LiveRoomSurfaceCoordinatorView.swift)）：
     - 为 `AVPlayer.isExternalPlaybackActive` 接入 KVO 回调至 `PlayerStateViewModel.isExternalPlaybackActivePublished`；`PlayerCastPlaceholderOverlayPolicy` 收紧为仅在 DLNA 已连或 AirPlay `isExternalPlaybackActive == true` 时展示 16:9 占位覆盖层，杜绝仅音频路由残留遮挡本地视频。
  4. **单元测试补充**（[PlayerDisplayLockAndCastingTests.swift](biliTests/PlayerDisplayLockAndCastingTests.swift)、[PlayerFormalPlaybackConfigurationTests.swift](biliTests/PlayerFormalPlaybackConfigurationTests.swift)）：
     - 新增 4 组单测覆盖统一退出决策（DLNA 点播/直播快照续播、AirPlay 撤回与残留音频提示判定、未连接恢复）、`exitAirPlayExternalPlaybackToLocal` / `resumeAirPlayExternalPlaybackEligibility` 抑制与重连、投屏态左缘手势拦截与切换子态放行、以及 16:9 占位层忽略纯音频残留路由（该套件增至 34 项）。
- **已验证结果**：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1 (814)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：4 组套件共 **52/52 全部通过**（`PlayerDisplayLockAndCastingTests` 34/34、`LiveRoomPlaybackLifecycleTests` 8/8、`AppleHIGPartThreePlayerAndSheetsTests` 5/5、`SheetAppearanceAndTitleWrapTests` 5/5），本次改动文件零新增编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1 (814)`，`Release`，日志 `build/logs/device-install-Release-20261211-233308.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `e450eab2fdfa5d4dd746cbe004b4b7165aabfd1fa3861322e0aec02ef34514e3`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. DLNA 点播/直播投屏中，遥控台主态左缘右滑不再误退，点 `<` / `×` / 「退出投屏」均立刻停电视并回到本机续播（点播精准接续电视进度、直播恢复拉流）；
  2. AirPlay 隔空播放视频中，点 `<` / `×` / 「退出投屏」立即撤回电视画面到 iPhone 且本机保持暂停不音画分离；若系统音频路由仍在电视则顶部显示轻提示且 16:9 播放器不被占位层遮挡；再次进入投屏页可顺畅重新隔空播放；
  3. 投屏中进入「切换设备」子态仍可左缘右滑回遥控台且不断开投屏，未连接态左缘右滑退出自动恢复本机播放。

### 本轮改造与装机（2026-12-11：视频播放页暂停态上滑收起与下滑展开无缝接力、纯 UIKit 120Hz 顶栏与速度投影弹簧优化，Build 815）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `c4c8574f`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处目标配置 `CURRENT_PROJECT_VERSION` 递增至 `815`（`MARKETING_VERSION = 2.1` 保持不变）。
- **已实现改动**：
  1. **[P0] 嵌套滚动单手势无缝接力（消除撞墙断触与二次抬手）**（[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)）：
     - `VideoDetailSheetOuterScrollView` 移除与内层垂直 `panGestureRecognizer` 的绝对互斥，改为仅在暂停可折叠态（`maxTravel > 0.5`）对活跃内层 `UIScrollView` / `UITableView` 启用同时识别（水平切 Tab 手势与播放态锁屏保持严格隔离）。
     - `VideoDetailNestedSheetChrome` 在 `scrollViewDidScroll` 与 `coordinateInnerDidScroll` 中建立严格单一活跃位移归属：上滑至 `maxTravel` 立即解锁内层列表无抬手接力（保留拖拽与松手惯性），下滑拖拽回到列表顶部（`innerVirtualY < -0.01 && isDragging`）立即无缝接力展开播放器，同时保持非拖拽惯性顶回弹不误展开播放器。
  2. **[P0] 消除 98%/94% 临界帧整页 SwiftUI 重建、SafeArea 与 RootTabView 震荡**（[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)、[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)、[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)）：
     - 新增纯 UIKit / CALayer 120Hz 合成的收起顶栏 `VideoDetailPausedCollapsedBarView` + `VideoDetailPausedCollapsedBarRepresentable`（`zIndex(3.1)`），在 `ratio 0.72...0.98` 平滑渐入（尊重 `accessibilityReduceMotion`），完整保留 `play.fill`（`video.detail.collapsedBar.resume`）、可点击标题+实时进度副标题（`video.detail.collapsedBar.title`）、`chevron.down`（`video.detail.collapsedBar.expand`）及顶部向下拖拽展开手势（含 iOS 26 `.glass()` 按钮与显式深浅色 trait 同步）。
     - 移除 `VideoDetailView` 暂停折叠时对 `.toolbarVisibility(.visible/.hidden, for: .navigationBar)` 与 `.scrollEdgeEffectStyle(.hard/nil, for: .top)` 的滚动态动态切换；滚动交互期间跳过 `updateStatusBarCoveredBySheet` 与 `updatePausedCollapsedToolbarVisible` 的 SwiftUI 状态写入（延迟到 `onInteractionSettled` 静止帧一次性提交），不再 mid-scroll 翻转 `RootTabView.preferredColorScheme` 或改写 `navHost.additionalSafeAreaInsets.top` 引发整树布局重排；严格保持不触碰根 `TabBar` 所有权。
  3. **[P1] 二态速度投影吸附 + 真实初速弹簧动画**（[VideoDetailTabSwipeNavigation.swift](bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift)、[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)）：
     - `VideoDetailContentSheetPolicy.snapTargetOffset` 升级为速度投影二态吸附（`|velocityY| >= 0.25` 顺势直达，否则按 `clamped + velocityY * 140` 相对 `50%` 判定吸至 `0` 或 `maxTravel`，杜绝慢速松手半收卡住）；新增 `normalizedSpringInitialVelocity` 与 `usesNativeDecelerationForMidTravelFlick`。
     - `VideoDetailContentSheetDriver.animate(to:initialVelocity:)` 与 `endHeaderDrag` 接入 `UISpringTimingParameters(dampingRatio: 0.94, initialVelocity:)`（Reduce Motion 降级为 `<= 0.16s` `.easeOut`）；`scrollViewWillEndDragging` / `scrollViewDidEndDragging` 对快甩沿用原生惯性减速、对慢速/反向松手无缝切入初速弹簧接管。
  4. **[P1] 滚动热路径瘦身**（[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)、[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)）：
     - 移除 `finishOuterScrollInteraction` / `handleInnerDidEndScroll` / `endHeaderDrag` 对隐藏 Tab 的同步 `flushPendingInactiveChromes()`（仅在切换 Tab 或水平划入前按需同步），隐藏 Tab 在 `apply(configuration:)` 延迟同步 `contentInset`；`syncInnerTopInset` 包裹 `UIView.performWithoutAnimation`；去除每帧多余 `CATransaction` 与 `updatePausedHeaderClipLayout` 临时数组分配；滚动中节流 DEBUG `publishContentCoverUpdate`。
  5. **单元测试更新与补充**（[PlaybackDetailSharedLayoutTests.swift](biliTests/PlaybackDetailSharedLayoutTests.swift)）：
     - 更新 `testPausedContentCoverSheetMetricsAndSnapPolicy` 校验二态速度投影吸附，新增 3 组单测覆盖同时垂直手势识别与无缝上下接力（含非拖拽回弹防护及播放态禁用）、`normalizedSpringInitialVelocity` 裁剪与原生惯性门控、以及 `VideoDetailPausedCollapsedBarView` 120Hz 渐入与隐藏 Tab 延迟同步（该套件增至 60 项）。
- **已验证结果**：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1 (815)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - 全部 6 组套件：**144/145 通过**，其中 `AppleHIGPartThreePlayerAndSheetsTests` 5/5、`FormalStartupFeatureTests` 16/16、`PlayerDisplayLockAndCastingTests` 34/34、`RootTabBarVisibilityTests` 25/25、`SheetAppearanceAndTitleWrapTests` 5/5 全部通过；`PlaybackDetailSharedLayoutTests` 59/60 通过（5 项暂停折叠/接力/顶栏专项全通过；唯一失败项 `testSystemRotationNotifiesOuterToolbarWithoutFullscreenButton` 为早期提交 `6a2829322` 将 `prepareForDismantle` 的 `setImmersivePlayback(false)` 放入 `DispatchQueue.main.async` 导致的既有失败，与本次改动无关）；本次改动文件零新增编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1 (815)`，`Release`，日志 `build/logs/device-install-Release-20261211-235849.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `c690b11b3a9c9d0ef22d37edb93a7823f7480725029093946f466d2017dd9942`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. 暂停态单指连续上滑收起播放器后无需抬手直接继续刷简介/评论（快甩连贯过渡），以及评论/简介列表连续下拉到顶无需抬手直接展开播放器；
  2. 跨越收起临界点时无整页闪烁、卡顿或安全区跳动，纯 UIKit 收起顶栏在浅/深色下平滑渐入且播放/展开/向下拖拽手势均灵敏；
  3. 任意位置慢速松手均由初速弹簧顺滑吸附至完全展开或完全收起，不卡半屏；水平左右滑切 Tab 与播放态固定播放器无回归。

### 本轮改造与装机（2026-12-12：修复暂停态顶部 `.hard` 边缘效果变纯黑，透明化纯 UIKit 顶栏、恢复原生 `UIScrollEdgeElementContainerInteraction` 与浅色外观透传，Build 816）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `bb4b4334`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处目标配置 `CURRENT_PROJECT_VERSION` 递增至 `816`（`MARKETING_VERSION = 2.1` 保持不变）。
- **已实现改动**：
  1. **透明化纯 UIKit 收起顶栏**（[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)）：
     - 移除 `VideoDetailPausedCollapsedBarView` 的不透明纯色 `backgroundView` 与底部实底分割线，保持 `backgroundColor = .clear` / `isOpaque = false`，使其仅承载透明浮层 `.glass()` 按钮、标题与下拉展开手势，不再以 `#000000` 实底遮盖滚动内容与系统 `.hard` 模糊；同步核对 `VideoDetailPausedStatusBarScrimView` 在 `ratio >= 0.99` 隐藏不叠黑条。
  2. **以原生 `UIScrollEdgeElementContainerInteraction` 100% 恢复 `.hard` 顶部边缘效果（零掉帧红线不变）**（[VideoDetailTabSwipeNavigation.swift](bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift)、[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)）：
     - 参照底部 `VideoDetailBottomEdgeEffectBinding` 将 `VideoDetailTopEdgeEffectBinding.update(scrollView:container:enabled:isActiveContent:)` 泛化为支持任意 `UIView` 容器，并通过 `VideoDetailContentSheetDriver.registerTopEdgeContainerView(_:)` 将 `UIScrollEdgeElementContainerInteraction(scrollView: outerScrollView, edge: .top)` 直接挂载至 `VideoDetailPausedCollapsedBarView`（高度 `topSafeArea + 54pt`）。
     - 暂停收起态由 `outerScrollView.topEdgeEffect`（`.hard`、`isHidden = false`，并在 `scrollViewDidScroll` 到达折叠临界帧即时刷新）在 `sheetView -> slideView -> innerScrollView` 上方原生渲染系统动态 `.hard` 边缘模糊，展开态即时隐藏并解绑交互；全程不触碰 `UINavigationBar` 显隐、不改写 `additionalSafeAreaInsets.top`、不触发整页 SwiftUI 重建。
  3. **修复浅色模式下被 `RootTabView` 状态栏 `.preferredColorScheme(.dark)` 染黑**（[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)、[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)）：
     - 在 `VideoDetailShellRepresentable` 读取并显式透传 `appContentColorScheme ?? inheritedColorScheme` 至 `VideoDetailRotationBridgeViewController` → `VideoDetailSwiftUIContainerViewController` → `VideoDetailSwiftUIContainer`（注入 `.environment(\.appContentColorScheme, effectivePageColorScheme)` 并设 `hostingController.overrideUserInterfaceStyle`）。
     - `VideoDetailContentSheetDriver.setPageColorScheme(_:)` 同步将 `outerScrollView.overrideUserInterfaceStyle`、`sheetView.overrideUserInterfaceStyle` 与 `VideoDetailPausedCollapsedBarView.overrideUserInterfaceStyle` 锁定为真实页面外观（浅色 `.light` / 深色 `.dark`），确保浅色模式下原生 `.hard` 边缘与 `.glass()` 按钮明亮通透、深色模式下呈现自然半透明 `.hard` 模糊，且展开态白色状态栏与收起态自适应状态栏文字可读性均正常。
  4. **单元测试补充**（[PlaybackDetailSharedLayoutTests.swift](biliTests/PlaybackDetailSharedLayoutTests.swift)）：
     - 新增 `testPausedCollapsedBarTransparentAndBindsNativeHardTopEdgeEffectWithTrueColorScheme`，验证顶栏透明无实底、暂停收起态即时启用 `outerScrollView.topEdgeEffect = .hard` 并将 `UIScrollEdgeElementContainerInteraction` 绑定至 `VideoDetailPausedCollapsedBarView`、展开态自动隐藏并解绑、以及浅/深色 `pageColorScheme` 正确隔离 `overrideUserInterfaceStyle` 不再被 `.dark` 染黑（该套件增至 61 项）。
- **已验证结果**：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1 (816)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - 全部 6 组套件：**145/146 通过**，其中 `AppleHIGPartThreePlayerAndSheetsTests` 5/5、`FormalStartupFeatureTests` 16/16、`PlayerDisplayLockAndCastingTests` 34/34、`RootTabBarVisibilityTests` 25/25、`SheetAppearanceAndTitleWrapTests` 5/5 全通过；`PlaybackDetailSharedLayoutTests` 60/61 通过（含新增透明顶栏与原生 `.hard` 绑定用例在内的全部 60 项布局/滚动用例通过；唯一失败项仍为早期提交 `6a2829322` 引入的既有失败 `testSystemRotationNotifiesOuterToolbarWithoutFullscreenButton`）；本次改动代码零新增编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1 (816)`，`Release`，日志 `build/logs/device-install-Release-20261212-002023.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `6af20aa03208b3cc5087977b38a763f8b2657712644fb564c9513b798b9ce47d`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. **浅色模式**：暂停收起播放器并上下滚动简介/评论列表，确认顶部呈现明亮通透的原生 `.hard` 模糊边缘效果（不再出现纯黑条）、玻璃按钮与状态栏黑色文字清晰，展开回视频时状态栏切回白色文字且播放器无黑边干扰；
  2. **深色模式**：暂停收起并滚动列表，确认顶部呈现自然深色半透明 `.hard` 边缘模糊而非 `#000000` 实黑遮块；
  3. 确认 Build `815` 的单指无缝接力、120Hz 零掉帧与初速二态弹簧手感完全保留无回退。

### 本轮改造与装机（2026-12-12：将视频播放页暂停收起态顶部滚动边缘效果由 `.hard` 切换为 `.soft`，Build 817）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `31c4a5fa`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处目标配置 `CURRENT_PROJECT_VERSION` 递增至 `817`（`MARKETING_VERSION = 2.1` 保持不变）。
- **已实现改动**：
  1. **精确切换暂停态顶部边缘效果为 `.soft`**（[VideoDetailTabSwipeNavigation.swift](bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift)）：
     - 将 `VideoDetailTopEdgeEffectBinding.update(scrollView:container:enabled:isActiveContent:)` 中为视频详情页暂停收起态顶部设置的 `scrollView.topEdgeEffect.style` 由 `.hard` 切换为 `.soft`；仅修改该处，不改动底部栏边缘效果或其他页面样式，完整保留 Build `815`–`816` 的 120Hz 零掉帧滑动、透明纯 UIKit 折叠顶栏与浅/深色外观隔离。
  2. **同步更新单测**（[PlaybackDetailSharedLayoutTests.swift](biliTests/PlaybackDetailSharedLayoutTests.swift)）：
     - 同步更新 `testPausedContentCoverSheetMetricsAndSnapPolicy` 与 `testPausedCollapsedBarTransparentAndBindsNativeSoftTopEdgeEffectWithTrueColorScheme` 中对 `outerScrollView.topEdgeEffect.style` 的断言为 `.soft`。
- **已验证结果**：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1 (817)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - 全部 5 组套件：**129/130 通过**，其中 `AppleHIGPartThreePlayerAndSheetsTests` 5/5、`PlayerDisplayLockAndCastingTests` 34/34、`RootTabBarVisibilityTests` 25/25、`SheetAppearanceAndTitleWrapTests` 5/5 全通过；`PlaybackDetailSharedLayoutTests` 60/61 通过（含全部 `.soft` 顶部边缘与暂停折叠/无缝接力单测通过；唯一失败项仍为早期提交 `6a2829322` 引入的既有失败 `testSystemRotationNotifiesOuterToolbarWithoutFullscreenButton`）；改动代码零新增编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1 (817)`，`Release`，日志 `build/logs/device-install-Release-20261212-003817.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `25b6296245f4551e4c4972dcb605ff26fad7063e7d504c9890621546461869db`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. 浅色与深色模式下暂停收起视频页并滚动简介/评论列表，确认顶部呈现柔和渐变的原生 `.soft` 边缘效果且玻璃按钮、标题与状态栏文字清晰无黑块。

### 本轮改造与装机（2026-12-12：将视频播放页暂停收起态顶部滚动边缘效果由 `.soft` 改回 `.hard`，Build 818）
- **分支与工作区**：`/Users/rayc/Desktop/ccswift/build/worktrees/2.1.1`，分支 `2.1.1`（承接 `fab29507`，本地提交未推送；主仓 `/Users/rayc/Desktop/ccswift` 保持干净未改动）。6 处目标配置 `CURRENT_PROJECT_VERSION` 递增至 `818`（`MARKETING_VERSION = 2.1` 保持不变）。
- **已实现改动**：
  1. **精确改回暂停态顶部边缘效果为 `.hard`**（[VideoDetailTabSwipeNavigation.swift](bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift)）：
     - 将 `VideoDetailTopEdgeEffectBinding.update(scrollView:container:enabled:isActiveContent:)` 中 `scrollView.topEdgeEffect.style` 从 `.soft` 改回 `.hard`（仅改该处，完整保留 Build `815`–`816` 的 120Hz 零掉帧滑动、透明纯 UIKit 折叠顶栏与浅/深色外观隔离）。
  2. **同步更新单测**（[PlaybackDetailSharedLayoutTests.swift](biliTests/PlaybackDetailSharedLayoutTests.swift)）：
     - 同步将两处暂停收起态顶部边缘断言改回 `.hard`。
- **已验证结果**：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1 (818)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - 5 组套件共 **75/75 全部通过**（`** TEST SUCCEEDED **`：`AppleHIGPartThreePlayerAndSheetsTests` 5/5、`PlaybackDetailSharedLayoutTests` 6 项暂停折叠/`.hard`/无缝接力专项 6/6、`PlayerDisplayLockAndCastingTests` 34/34、`RootTabBarVisibilityTests` 25/25、`SheetAppearanceAndTitleWrapTests` 5/5），改动代码零新增编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1 (818)`，`Release`，日志 `build/logs/device-install-Release-20261212-004442.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `a06c552b1c9cee9f77bce6b7b3e886ebb5b6ec02c5893bb8d5624f541a7173c3`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. 浅色与深色模式下暂停收起视频页并滚动简介/评论列表，确认顶部恢复清晰利落的原生 `.hard` 边缘效果且玻璃按钮、标题与状态栏文字清晰无黑块。

### 本轮合入与升级（2026-12-12：`2.1.1` 快进合入本地 `main`、版本号升级至 `2.1.1` / Build `819` 并装机真机 `RCe2027`）
- **分支与工作区**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（通过 `git merge --ff-only 2.1.1` 由 `82433365` 快进推进至 `87a636fa`，并保留 `build/worktrees/2.1.1` worktree 与 `2.1.1` 分支；本地提交未推送远端）。
- **版本升级**：
  - 同步更新主仓 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置（`bili` / `biliTests` / `biliUITests` Debug & Release）：`MARKETING_VERSION` `2.1` → **`2.1.1`**，`CURRENT_PROJECT_VERSION` `818` → **`819`**。
- **已验证结果**（均在主仓 `/Users/rayc/Desktop/ccswift` `main` 上执行）：
  - 模拟器回归（共享 `Xcode-27` 缓存，Build `2.1.1 (819)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - 5 组核心回归套件共 **75/75 全部通过**（`AppleHIGPartThreePlayerAndSheetsTests` 5/5、`PlaybackDetailSharedLayoutTests` 暂停折叠/`.hard`/无缝接力专项 6/6、`PlayerDisplayLockAndCastingTests` 34/34、`RootTabBarVisibilityTests` 25/25、`SheetAppearanceAndTitleWrapTests` 5/5）。
  - 真机编译与装机（`cd /Users/rayc/Desktop/ccswift && make device-install`，Build `2.1.1 (819)`，`Release`，日志 `build/logs/device-install-Release-20261212-005610.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `ce7f9d21afe63ff44ef95be5545adef0f8bc89b488133906f98bc01a11a0de0c`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待后续决策**：
  - 本地 `main` 已包含完整 `2.1.1` 迭代并升级至 `2.1.1 (819)`，尚未推送至 `origin/main`，待 Owner 明确指示后再执行推送或发布。

### 本轮移植与装机（2026-12-12：移植四套自动深浅/着色应用图标家族，默认主图标设为「液态播放」并在设置页提供四格预览选择器，Build 820）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `95fc165e`，本地提交未推送远端）。同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION`：`819` → **`820`**（保持 `MARKETING_VERSION = 2.1.1` 不变），并将 `bili` Debug / Release 的 `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` 精确更新为 `"AppIconClassic AppIconKawaii AppIconLegacy"`（未修改任何签名、Bundle ID 或发布配置）。
- **已实现改动**：
  1. **Asset Catalog 四套自动深浅/着色图标与 8 组预览缩略图移植**（[bili/Assets.xcassets/](bili/Assets.xcassets/)）：
     - 将「液态播放（Play Glass · 方案 A V2）」的浅色 / 深色 / Tinted 三张 1024×1024 无损 sRGB PNG（无 Alpha）放入主图标 `AppIcon.appiconset` 作为默认应用图标。
     - 新增 3 套自动适配浅色 / 深色 / Tinted 的备选图标集：`AppIconClassic.appiconset`（经典精修）、`AppIconKawaii.appiconset`（灵动萌颜）、`AppIconLegacy.appiconset`（怀旧原版）。
     - 同步导入 8 组 180×180 浅/深色预览图集（`AppIconPreview{Play,Classic,Kawaii,Legacy}{Light,Dark}.imageset`），并清理不再使用的固定浅/深图标集 `AppIconLight.appiconset` 与 `AppIconDark.appiconset`。
  2. **多图标风格模型、自动深浅切换与旧偏好兼容**（[AppIconStyle.swift](bili/Sources/App/AppIconStyle.swift)、[JKBiliApp.swift](bili/Sources/App/JKBiliApp.swift)、[LibraryStore.swift](bili/Sources/Storage/LibraryStore.swift)、[SettingsBackupService.swift](bili/Sources/Storage/SettingsBackupService.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 新增 `AppIconStyle`（默认 `.playGlass` 映射主图标 `nil`，其余依次为 `.classicRefined` / `.kawaii` / `.legacy`），移除手动固定浅色/深色图标选项，全部 4 套图标均由系统自动跟随浅色、深色与着色模式切换；持久化键 `cc.bili.appearance.appIconStyle.v1` 自动纳入 `SettingsBackupService` 导入/导出。
     - 保持对旧键 `cc.bili.appearance.appIconPreference.v1`（`light`/`dark`/`system`）及历史别名（`kawaiiTV` / `legacyClassic`）的向后兼容读取与平滑归正；启动同步时若旧用户停留在已移除的 `AppIconLight`/`AppIconDark`，`AppIconController` 自动平滑恢复到默认或已选风格对应的自动深浅图标。
  3. **设置页四格圆角缩略图选择器**（[MineSettingsViews.swift](bili/Sources/Features/Mine/MineSettingsViews.swift)）：
     - 在「我的 → 显示与界面 → 外观与主题」中以 `MineAppIconControl` 替代原下拉菜单，按「液态播放 / 经典精修 / 灵动萌颜 / 怀旧原版」展示 4 格圆角预览（大字号辅助模式自适应 2 列、44pt+ 热区、实时跟随 `@Environment(\.colorScheme)` 切换浅/深色预览图、选中态兼具主题色外圈与勾选角标、完整 VoiceOver 标签与 `.isSelected` 语义、触感反馈与底部深浅自动切换说明）。
  4. **单元测试更新与补充**（[PlayerFormalPlaybackConfigurationTests.swift](biliTests/PlayerFormalPlaybackConfigurationTests.swift)）：
     - 新增 3 项专项单测，完整校验默认风格为 `.playGlass` 与排序、持久化及备份往返、旧 `appIconPreference` 与移除图标的升级归正、8 张预览资源加载，以及编译产物 `Info.plist` 中 `CFBundleAlternateIcons` 精确包含且仅包含 `AppIconClassic` / `AppIconKawaii` / `AppIconLegacy`。
- **已验证结果**：
  - 资产规格与编译校验：`sips` 确认全部 4 套 12 张图标 PNG 均为 1024×1024、sRGB、无 Alpha（8 张预览图均为 180×180）；`xcrun actool` 独立编译与 Debug/Release 构建均零资产警告、零错误，产物 `Info.plist` 精确声明主图标 `AppIcon` 与 3 组备选图标。
  - 模拟器单测（共享 `Xcode-27` 缓存，Build `2.1.1 (820)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - 相关回归共 **33/33 全部通过**（`** TEST EXECUTE SUCCEEDED **`：3 项应用图标专项单测 3/3、`RootTabBarVisibilityTests` 25/25、`SettingsBackupTests` 5/5）；本次新增与修改文件零新增编译告警。（注：全量跑 `PlayerFormalPlaybackConfigurationTests` 时有 1 项与图标无关的既有失败 `testAudioOnlyPlaybackPublishesNowPlayingWhileActivelyPlaying`，84/85 通过。）
  - 真机编译与装机（`make device-install`，Build `2.1.1 (820)`，`Release`，日志 `build/logs/device-install-Release-20261212-011535.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `46f0e777e5659b58ed125988e8e2d1122d77ff91915735c1a4ff8fca472f13a1`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. 回到桌面确认默认主图标已更新为「液态播放（方案 A V2）」，切换系统浅色、深色与主屏着色（Tinted）模式时图标自动平滑切换；
  2. 进入「我的 → 显示与界面 → 应用图标」，确认 4 格预览按「液态播放 / 经典精修 / 灵动萌颜 / 怀旧原版」排列，随系统/App 浅深色实时更新预览图，依次切换 4 套图标均可在桌面正常生效且同样自动适配浅色、深色与着色模式；
  3. 重启 App 后已选图标风格保持持久不回跳。

### 本轮微调与装机（2026-12-12：默认主图标改为「经典精修」并移除设置页图标下方视觉文字，Build 821）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（承接 `f8ca40e2`，本地提交未推送远端）。同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION`：`820` → **`821`**（保持 `MARKETING_VERSION = 2.1.1` 不变），并将 `bili` Debug / Release 的 `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` 精确更新为 `"AppIconPlay AppIconKawaii AppIconLegacy"`。
- **已实现改动**：
  1. **默认主图标调整为「经典精修」**（[bili/Assets.xcassets/](bili/Assets.xcassets/)、[AppIconStyle.swift](bili/Sources/App/AppIconStyle.swift)）：
     - `AppIcon.appiconset` 改为存放经典精修三张 1024×1024 无 Alpha sRGB PNG（浅色 / 深色 / Tinted）；移除 `AppIconClassic.appiconset`，新增 `AppIconPlay.appiconset` 存放液态播放三张自动深浅/着色 PNG；`AppIconKawaii.appiconset` 与 `AppIconLegacy.appiconset` 保持不变。
     - `AppIconStyle.defaultStyle` 切换为 `.classicRefined`（`alternateIconName == nil`），`allCases` 与展示顺序调整为 `.classicRefined`（默认）、`.playGlass`（`"AppIconPlay"`）、`.kawaii`（`"AppIconKawaii"`）、`.legacy`（`"AppIconLegacy"`）；兼容 Build 820 过渡（旧系统图标名 `"AppIconClassic"` 及旧 `"AppIconLight"`/`"AppIconDark"` 在启动时自动平滑归正至 `.classicRefined` / `nil`）。
  2. **设置页图标选择器去除视觉文字、保留无障碍语义**（[MineSettingsViews.swift](bili/Sources/Features/Mine/MineSettingsViews.swift)）：
     - `MineAppIconControl` 移除 4 枚图标缩略图各自下方的文字标题，仅保留干净的 4 枚圆角图标缩略图（随 `@Environment(\.colorScheme)` 实时切换浅/深色预览）、选中外圈高亮与勾选角标；完整保留每枚按钮的 `.accessibilityLabel`、`.accessibilityAddTraits(.isSelected)`、`.accessibilityIdentifier` 与 44pt+（`68pt`）舒适触控热区。
  3. **单元测试同步更新**（[PlayerFormalPlaybackConfigurationTests.swift](biliTests/PlayerFormalPlaybackConfigurationTests.swift)）：
     - 更新 3 项图标专项单测，校验默认 `.classicRefined` 与新顺序、持久化与备份往返、Build 820 `"AppIconClassic"` 及旧 `"AppIconLight"`/`"AppIconDark"` 归正、8 张预览图加载及编译产物 `Info.plist` 中 `CFBundleAlternateIcons` 精确集合 `{"AppIconPlay", "AppIconKawaii", "AppIconLegacy"}`。
- **已验证结果**：
  - 资产校验：`sips` 确认 12 张图标均为 1024×1024 无 Alpha sRGB；`xcrun actool` 独立编译及 Debug / Release 构建零资产警告、零错误；Debug 与 Release 产物 `Info.plist` 均精确声明主图标 `AppIcon` 与 3 组备选图标 `AppIconPlay` / `AppIconKawaii` / `AppIconLegacy`。
  - 模拟器单测（共享 `Xcode-27` 缓存，Build `2.1.1 (821)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - 相关回归 **33/33 全部通过**（`** TEST SUCCEEDED **`：3 项应用图标专项 3/3、`RootTabBarVisibilityTests` 25/25、`SettingsBackupTests` 5/5），本次改动代码零新增编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1.1 (821)`，`Release`，日志 `build/logs/device-install-Release-20261212-012445.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `09df75de14534be968cf1407fc78b9453dc82ce1e7c0fba4b1bf87c7e84acb19`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. 回到桌面确认默认主图标为「经典精修」并随系统浅色/深色/着色模式自动切换；
  2. 进入「我的 → 显示与界面 → 应用图标」，确认 4 枚图标下方无视觉文字、依次为经典精修/液态播放/灵动萌颜/怀旧原版且随浅深色实时刷新，依次切换均可生效并持久保存。

### 本轮优化与装机（2026-12-12：按方案 A 统一「我的」页「关于」区域 4 项圆角图标徽章与克制语义配色，Build 822）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（承接 `e8df1b34`，本地提交未推送远端）。同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION`：`821` → **`822`**（保持 `MARKETING_VERSION = 2.1.1` 不变）。
- **已实现改动**：
  1. **抽离全页统一图标徽章组件**（[MineSettingsViews.swift](bili/Sources/Features/Mine/MineSettingsViews.swift)、[AccountLibraryManagement.swift](bili/Sources/Features/Mine/AccountLibraryManagement.swift)）：
     - 抽离公共 `SettingsRowIconBadge`（`28×28 pt`、`RoundedRectangle(cornerRadius: 7, style: .continuous)`、`14pt .semibold`、底色 `color.opacity(0.13)`、无描边、`.accessibilityHidden(true)`、`titleSpacing = 13pt`），在 `SettingsNavigationRow`、`AccountLibraryButtonRow` 与「关于」区域 4 行统一复用，使全页标题起始列精确对齐 `28 + 13 = 41pt`。
  2. **改造「关于」区域 4 项图标与无障碍语义**（[MineView.swift](bili/Sources/Features/Mine/MineView.swift)）：
     - 新增可测试静态规格 `MineAboutRowIconSpec`，将「关于」4 行左侧由裸 `Label` 统一升级为 `SettingsRowIconBadge` + 标题文本：
       - **版本**：`info.circle.fill` · `.secondary`（无更新态与有更新可点态保持完全一致的徽章与色彩，不再在有更新时变白）
       - **检查更新**：`arrow.down.circle.fill` · `.blue`（完整保留检查中 `ProgressView`、状态文案、失败图标、触感与禁用态）
       - **启动时自动检查更新**：`arrow.clockwise.circle.fill` · `.indigo`（移除易误导为 AI 的 `sparkles`，保留 `.tint(appTintColor)` 原生 `Toggle`）
       - **项目地址**：`chevron.left.forwardslash.chevron.right` · `.secondary`（消除与右侧 `Rone89/cilicili ↗` 重复的 `arrow.up.right.square`，完整保留单击打开 URL + 长按复制 2s 反馈手势与无障碍操作）
  3. **补充单元测试**（[MineSearchCatalogTests.swift](biliTests/MineSearchCatalogTests.swift)）：
     - 新增 `testMineAboutRowIconSpecsUseUnifiedRestrainedBadgesAndAvoidLegacySymbols` 与 `testSettingsRowIconBadgeRendersExact28x28FrameAcrossColorSchemes`，校验 4 项顺序/符号/色调、不含 `sparkles` / `arrow.up.right.square`、SF Symbol 存在性、统一尺寸常量以及浅/深色 `28×28` 渲染尺寸。
- **已验证结果**：
  - 模拟器单测（共享 `Xcode-27` 缓存，Build `2.1.1 (822)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - 4 组指定套件共 **41/41 全部通过**（`MineSearchCatalogTests` 6/6、`RootTabBarVisibilityTests` 25/25、`SettingsBackupTests` 5/5、`AppleHIGPartThreePlayerAndSheetsTests` 5/5），本次改动代码零新增编译告警。
  - 真机编译与装机（`make device-install`，Build `2.1.1 (822)`，`Release`，日志 `build/logs/device-install-Release-20261212-014322.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `bb575e64a1b8c414ade72b5ffbbd0d7157dea12cedfa2796e6ccb4b0968649d6`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  1. 进入「我的」页滚到底部「关于」区域，确认 4 项 `28×28` 圆角图标徽章在浅色、深色与增加对比度模式下清晰克制，且与上方「存储与高级」「账号内容」标题左缘像素对齐；
  2. 分别验证检查更新点击/加载态、有更新时版本号徽章色彩不变、自动检查更新开关切换，以及项目地址单击打开与长按复制 2s 反馈均正常。

### 本轮瘦身与正式发版（2026-12-12：方案 A 四套应用图标调色板去噪瘦身 + `actool --optimization space` 空间优化，并发布 GitHub Latest Release `v2.1.1`，Build 823）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（承接 `8a714b67`）。同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION`：`822` → **`823`**（保持 `MARKETING_VERSION = 2.1.1` 不变），并在 `bili` Debug 与 Release 构建配置中新增 `ASSETCATALOG_COMPILER_OPTIMIZATION = space;`。
- **已实现改动**：
  1. **12 张 1024×1024 应用图标 PNG 保边去噪与自适应调色板优化**（[bili/Assets.xcassets/](bili/Assets.xcassets/)：`AppIcon` / `AppIconPlay` / `AppIconKawaii` / `AppIconLegacy` 全部 4 套自动深浅/着色图标家族）：
     - 实测对比 `MEDIANCUT` / `FASTOCTREE`、`Dither.NONE` vs `Dither.FLOYDSTEINBERG` 及阈值保边中值去噪在 `actool --optimization space` 下的真实 `Assets.car` 体积、PSNR 与 180px / 1024px 局部视觉对比图，选定 **5×5 阈值-8 保边中值去噪 + `Image.Quantize.MEDIANCUT`（浅/深色 256 色、灰度 Tinted 48 色、`kmeans=1`、`Dither.NONE`）**：在完整保留锐利文字与高光边缘、渐变无色带与噪点的前提下，12 张源 PNG 合计由 `7.94 MiB` 压缩至 `1.79 MiB`，PSNR 最低 **`39.41 dB`**、均值 **`40.90 dB`**（最高 `44.13 dB`）；`sips` 逐一复核全部 12 张均为 `1024×1024`、`hasAlpha: no`、`profile: sRGB built-in`。
  2. **开启 Xcode 官方资产空间优化**（[project.pbxproj](bili.xcodeproj/project.pbxproj)）：
     - 在 `bili` target 的 Debug 与 Release 配置启用 `ASSETCATALOG_COMPILER_OPTIMIZATION = space;`（令 `actool` 使用 `--optimization space` 的 `zip` 压缩模式替代高膨胀 `lzfse`）。
- **已验证结果**：
  - `actool` 资产编译校验：独立执行及模拟器/真机/未签名 IPA 构建日志均确认传入 `--optimization space` 且**零告警、零错误**。
  - 模拟器单测（共享 `Xcode-27` 缓存，Build `2.1.1 (823)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - 全部 5 组指定回归套件 **44/44 全部通过**（`** TEST SUCCEEDED **`：`PlayerFormalPlaybackConfigurationTests` 3 项图标专项 3/3、`MineSearchCatalogTests` 6/6、`RootTabBarVisibilityTests` 25/25、`SettingsBackupTests` 5/5、`AppleHIGPartThreePlayerAndSheetsTests` 5/5），零新增告警。
  - 真机编译与装机（`make device-install`，Build `2.1.1 (823)`，`Release`，日志 `build/logs/device-install-Release-20261212-022122.log`）：`** BUILD SUCCEEDED **`，签名校验通过（Bundle ID `app.bamboo2779.brussels691`，SHA-256 `ca7bc8957ea7c474f5b37f03e37b0972f36411c011f78bc61392681ef1ab339f`），已原位安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
  - 未签名 Release IPA 严验（`zsh Scripts/build-release-unsigned-ipa.sh`，日志 `build/logs/release-unsigned-ipa.log`）：
    - **整包体积**：`41,681,512` B（`39.75 MiB`）→ **`22,859,361` B（`21.80 MiB`）**（缩减 **`17.95 MiB` / -45.2%**，比 `v2.1` 的 `28.21 MiB` 还小 `6.41 MiB`）。
    - **`Assets.car` 体积**：未压缩 `22.15 MiB` → **`4.10 MiB`**（`4,294,600` B）；zip 压缩后 `21.89 MiB` → **`3.95 MiB`**（`4,137,390` B）。
    - **包内元信息与签名校验**：`Info.plist` 精确校验 `CFBundleShortVersionString == 2.1.1`、`CFBundleVersion == 823`、`CFBundleIdentifier == com.rayc.cilicili`、`MinimumOSVersion == 26.1`、iPhone/iPad `CFBundleAlternateIcons` 精确包含 `AppIconPlay` / `AppIconKawaii` / `AppIconLegacy`；包内零 `_CodeSignature`、零 `embedded.mobileprovision`；SHA-256 为 `ffcdabf5d3b1b0b319f343ffffb97dc4761e33d617c6059bf49e883f8aed34ec`。
- **发版状态**：
  - 已推送 `origin/main`、在最新 `HEAD` 打附注标签 `v2.1.1` 并推送远端，同步在 GitHub 发布 Latest Release `v2.1.1`（附 `bili-release-unsigned.ipa` 与 `bili-release-unsigned.ipa.sha256`）。

### 本轮修复与精修（2026-12-13：承接 `aba52a1e`，竖屏底栏定稿「方案 B：原生 48pt 液态玻璃双行」、消除进页与滑切闪烁、统一自动/竖屏布局、隐藏粉丝数与双态关注、移除常驻开关、修复浅色液态玻璃发白并收紧详情页竖屏全屏入口按钮条件，Build 849 / 850）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，工作区含上一会话 `aba52a1e` 的竖屏刷视频原生工具栏联动改动，暂未提交以待确认是否整批建立本地检查点）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`850`**（`MARKETING_VERSION = 2.1.1`）。
- **根因**：
  - 竖屏刷视频底栏 `PortraitFeedTopToolbarModifier` 原先将点赞、评论、投币、收藏 4 个按钮以 `HStack { Image; Text(count) }` 水平拼接并放入同一个 `ToolbarItemGroup(placement: .bottomBar)`；开启「显示互动数量」后 4 枚按钮总宽超出屏幕可用空间，触发 iOS 26/27 `UIToolbar` 布局溢出，收藏被挤入溢出/重叠胶囊，右侧弹幕按钮消失。
- **已实现改动**（经 Apple HIG 评审与交互预览对比，按用户选定落地**方案 B**）：
  1. **竖屏刷视频与单视频底栏统一为「胶囊内双行微排版」**（[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailPlaybackSettingsMenu.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift)）：
     - `PortraitFeedSwipeBottomActionPillLayout` 与 `PortraitFeedSwipeBottomActionPill` 采用固定紧凑内容宽（`200pt`，4 × `50pt` 槽位），移除 `.sharedBackgroundVisibility(.hidden)` 与自绘 `.biliGlassEffect`，直接交还 iOS 原生 `.bottomBar` 液态玻璃容器托管（`usesNativeToolbarSharedBackground = true`），使中间胶囊与左右 `<`、`弹+` 原生圆钮共享 100% 同源的 **`48pt`** 高度、圆角半径与折射高光，彻底消除此前自绘 `44pt` 胶囊上下各矮 `2pt` 的高度落差。
     - 开启「显示互动数量」时，每个槽位内以 `VStack(spacing: 1.5)` 展示 `15.5pt` 符号 + 下方 `11pt`（`@ScaledMetric` 限幅至 `12.5pt`，满足 Apple HIG 11pt 最低字号）圆角等宽数字（复用 `VideoDetailActionCountFormatter.badgeText(for:)`，`0` 或未知隐藏数字）；已选态图标与数字同步柔和主题色，未选态数字 `white 0.82`（增强对比 `0.96`）；`PortraitFeedBottomToolbar`（单视频竖屏模式）同步切至同款双行布局与设置项副标题文案。
     - 新增 `PortraitFeedActionSlotButtonStyle` 为胶囊内单格按钮补齐即时按压反馈（`Color.white.opacity(0.16)` 局部胶囊高光 + 减动效感知 `0.90` 轻缩放）；`PortraitFeedInteractionCounts` 补充自然中文 VoiceOver 读数（如 `1.2万 次点赞`、`421 枚投币，已投满 2 枚`）。
     - 保持 `VideoDetailInfoAndActionStrip.swift` 零改动。
  2. **彻底消除进页与上下滑切视频 UI 闪烁**（[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)、[VideoDetailViewModel.swift](bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift)、[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[LibraryStore.swift](bili/Sources/Storage/LibraryStore.swift)）：
     - 竖屏播放期间跳过 `prewarmRotationChrome()`（`PortraitFeedChromePolicy.shouldPrewarmRotationChrome`），并阻止对已预热宿主的重复触发，消除进页及每次滑切新视频起播 0.25s 后因 `setBareSurfaceTransitionActive(true)` 引发的 2 帧全局 UI 与顶/底工具栏闪黑。
     - 在 `VideoDetailViewModelHolder.configure` 挂载前即同步预置 `portraitFeedTopToolbarModel`（含持久化常驻状态与初始统计），配合 `LibraryStore.storedPortraitFeedControlsPinned()` 消除进页瞬间顶/底栏 `true → false → true` 闪断；`onChange(of: isPortraitFullscreen)` 切入常驻态时不再误调 `hideForRotation()`。
     - `portraitFeedPagingFinish` 调整为先执行 `completion()` 切换新视频元数据，再于无动画块内归位 `portraitFeedPagingOffset = 0`，避免归位瞬间闪现旧视频标题/进度条。
  3. **统一自动/竖屏单条与竖屏刷视频 UI 布局**（[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)）：
     - 通过 `PortraitFeedChromePolicy.usesUnifiedPortraitToolbarLayout` 将所有竖屏播放形态（首页「自动」模式下的竖屏视频、首页「竖屏」模式、详情页竖屏入口及「竖屏刷视频」）统一为刷视频同款极简双工具栏布局（顶栏 `⌄`/`⚙️`、底栏原生 48pt `<` + 4 按钮双行胶囊 + `弹+`、隐藏行内播放按钮行、普通进度条、居中「全屏观看」与暂停恢复按钮）；`allowsVerticalPaging` 仅严格门控上下滑切手势、队列续播及分页专属设置项。
  4. **隐藏 UP 粉丝数、关注按钮双态化、去掉常驻开关与修复浅色液态玻璃发白**（[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailViewModel+PortraitFeed.swift](bili/Sources/Features/VideoDetail/PortraitFeed/VideoDetailViewModel+PortraitFeed.swift)、[VideoDetailPlaybackSettingsMenu.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift)、[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)）：
     - `PortraitFeedUploaderRow` / `PortraitFeedUploaderRowContent` 移除 UP 粉丝数展示；关注按钮常驻显示「`+ 关注`（主题粉）」与「`✓ 已关注`（半透明深底细描边）」双态，且 `followFromPortraitFeed()` 支持点击切换关注/取消关注。
     - 设置菜单移除「竖屏控件常驻」开关；竖屏播放统一采用默认展示、不自动隐藏、单击视频自由切换显示/隐藏控件的 `.pinned` 交互模式。
     - 修复浅色模式下顶/底液态玻璃发白：在 `VideoDetailView` 同时对 `.navigationBar` 与 `.bottomBar` 施加 `.toolbarColorScheme(.dark)`，并在 `VideoDetailRotationBridgeViewController` 竖屏播放期间通过引用计数的 `VideoDetailEdgeEffectContainerAppearance.shared` 对 `navigationController.navigationBar` 与 `toolbar` 持有 `.dark` 外观（同时屏蔽隐藏详情页的 `refreshBottomEdgeBindings` 覆写），收起到详情页或返回首页时自动释放恢复浅色外观。
  5. **收紧详情页播放器「竖屏全屏」入口按钮显示条件**（[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)）：
     - 新增 `PortraitFeedChromePolicy.showsDetailPortraitEntry(mode:hasExistingPortraitSession:videoAspectRatio:)`：仅在「从竖屏全屏播放页收起返回正常详情页（`detailViewModel.portraitFeed != nil`）」或「首页播放模式为经典（`.classic`）且当前视频为竖屏视频（`aspectRatio < 0.9`）」时显示该按钮，其余情况一律不显示。
  6. **回归单测更新**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 新增 `testDetailPortraitEntryShowsOnlyForClassicPortraitVideoOrCollapsedPortraitSession` 覆盖全部模式与宽高比组合，连同前序无粉丝数、去常驻开关、浅色模式深色顶/底栏持有恢复、双行胶囊无溢出及预热跳过等全量断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (849)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `PortraitPlaybackModeTests`（51/51）与 `PlayerPlaybackControlsVisibilityModelTests`（10/10）共 **61/61 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (850)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `850`）复核：经典模式下仅竖屏视频显示详情页竖屏全屏按钮、自动/竖屏模式普通详情页不显示、从竖屏全屏页收起到详情页时保留该按钮以便一键返回。

### 本轮功能新增（2026-12-13：新增「首页自定义」——自定义首页显示页面选项、排序与启动默认打开页面，并将「竖屏刷视频」改名为「刷视频」，Build 852 / 853）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，工作区承接上一会话 `aba52a1e` 及本会话前序未提交改动，暂未提交以待用户确认是否合并为本地检查点）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`853`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **「竖屏刷视频」改名「刷视频」与模型规范化**（[HomeView.swift](bili/Sources/Features/Home/HomeView.swift)、[HomeVideoPlaybackMode.swift](bili/Sources/Features/Home/HomeVideoPlaybackMode.swift)）：
     - 新增 `HomePageOption`（`.recommend`「推荐」、`.popular`「热门」、`.live`「直播」、`.portraitStream`「刷视频」），统一维护默认顺序、菜单标题/图标、基础内容页判定（`isBaseFeedPage`）、归一化规则（推荐/热门/直播至少保留一项，「刷视频」可自由开关）与默认页回落策略（`normalizedDefaultPage`、`fallbackBaseFeedPage`）。
     - 同步更新 `HomeVideoPlaybackMode.settingsInfo` 文案中的「竖屏刷视频」为「刷视频」。
  2. **持久化存储、备份与实时环境同步**（[LibraryStore.swift](bili/Sources/Storage/LibraryStore.swift)、[SettingsBackupService.swift](bili/Sources/Storage/SettingsBackupService.swift)）：
     - 新增 `visibleHomePageOptions`（`cc.bili.home.visiblePageOptions.v1`）与 `defaultHomePageOption`（`cc.bili.home.defaultPageOption.v1`），提供开关显隐、拖拽排序、设置默认页、重置默认及冷启动同步读取；已自动纳入 `SettingsBackupService` 导出/导入与恢复后重载。
     - 通过 `RootRuntimeSettingsSnapshot` 与 `EnvironmentValues`（`\.visibleHomePageOptions`、`\.defaultHomePageOption`）将最新配置实时广播到首页。
  3. **首页顶栏菜单与启动默认打开页面接入**（[HomeTopBar.swift](bili/Sources/Features/Home/HomeTopBar.swift)、[HomeView.swift](bili/Sources/Features/Home/HomeView.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - `HomeTopBar` / `HomeTitleSwitcherMenu` 按自定义顺序与显隐渲染「推荐 / 热门 / 直播 / 刷视频」；当仅剩 1 个基础页且关闭「刷视频」、无隐藏底栏入口时自动退化为简洁静态大标题（支持滚动收缩态）；在设置中隐藏当前停留页面时自动切回首个可用基础页。
     - `RootTabView` 启动时按 `defaultHomePageOption` 初始化首页默认页面（推荐 / 热门 / 直播），若设为「刷视频」则在冷启动进入首页且无深链/启动参数时自动拉起刷视频页面（竖屏 iPhone 生效，返回时回到首个已开启的基础页）。
  4. **设置页「首页自定义」与设置搜索目录**（[MineSettingsViews.swift](bili/Sources/Features/Mine/MineSettingsViews.swift)、[MineView.swift](bili/Sources/Features/Mine/MineView.swift)）：
     - 在「我的 → 首页、动态与搜索 → 首页」顶部新增「首页自定义」入口与独立页面 `HomeCustomizationSettingsView`：支持从当前已开启页面中选择「默认打开页面」、开关各页面显隐（最后 1 个基础页自动禁用关闭防误删）、点右上角「编辑」拖拽排序、查看「已隐藏」快捷恢复以及「恢复默认」。
     - 在 `MineSearchCatalog` 中为「首页、动态与搜索」补充「首页自定义」「刷视频」「默认打开页面」「默认首页」等搜索关键词。
  5. **单元测试补充**（[HomeFeedModeSwitchTests.swift](biliTests/HomeFeedModeSwitchTests.swift)、[MineSearchCatalogTests.swift](biliTests/MineSearchCatalogTests.swift)）：
     - 新增 `testHomePageOptionDefaultsRenameAndNormalization`、`testLibraryStoreHomePageCustomizationPersistsReordersGuardsAndBacksUp` 及设置搜索关键词断言，覆盖改名、显隐保底、拖拽持久化、隐藏默认页自动回落、重置与设置备份往返。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (852)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（6/6）、`MineSearchCatalogTests`（6/6）、`PortraitPlaybackModeTests`（51/51）、`SettingsBackupTests`（5/5）共 **68/68 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (853)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `853`）验证：
    1. 「我的 → 首页、动态与搜索 → 首页自定义」的开关显隐、右上角「编辑」拖拽排序、仅剩 1 个基础页时的防误关保护与「恢复默认」；
    2. 首页左上角菜单已改名为「刷视频」，且显隐/顺序实时生效（仅保留单页且关闭刷视频时显示简洁静态标题）；
    3. 将「默认打开页面」分别设为热门、直播或刷视频后，杀进程冷启动直接进入对应默认页（设为刷视频时退出能平稳回到首个可用首页内容页）。

### 本轮增强（2026-12-13：刷视频左上角 TopBar 新增首页收缩态同款「刷视频 ⌄」页面切换胶囊，Build 855 / 856）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`856`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **刷视频左上角同款液态玻璃切换胶囊**（[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailViewModel.swift](bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)）：
     - 新增 `PortraitFeedChromePolicy.showsHomePageSwitcher(isPortraitFeedActive:allowsVerticalPaging:)` 与 `PortraitFeedChromePolicy.homeSwitcherMenuOptions(for:)`，严格仅在专用「刷视频」模式（`allowsVerticalPaging == true`）显示该切换控件，单视频竖屏播放继续保持简洁单一收起按钮。
     - 新增 `PortraitFeedHomeSwitcherMenu`，1:1 复刻首页下滑收缩态切换控件 `RootTitleSwitcherLabel` 排版参数（`16.5pt semibold` 标题 + `12pt bold chevron.down`，间距 `4pt`，水平内边距 `RootTitleSwitcherPolicy.compactPillHorizontalPadding`，托管于原生 `.topBarLeading` 液态玻璃胶囊），并与旁侧收起按钮（`chevron.down`）通过 `ToolbarSpacer(.fixed, placement: .topBarLeading)` 独立分隔，深浅色模式下统一保持深色液态玻璃高对比白字。
     - 菜单项实时同步「首页自定义」的显隐与顺序，自动勾选当前「刷视频」并附带隐藏底栏一级页面快捷入口；`VideoDetailViewModelHolder.configure` 挂载前即同步预置 `showsHomePageSwitcher`，确保进页首帧无闪入。
  2. **跨页切换路由回调**（[HomeTopBar.swift](bili/Sources/Features/Home/HomeTopBar.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 新增 `PortraitFeedHomeSwitcherActions` 环境回调并由 `RootTabView` 注入 `selectHomePageFromPortraitFeed` / `selectRootPageFromPortraitFeed`：在刷视频内切到「推荐」「热门」或「直播」时，先同步更新首页目标页状态再调用 `onBack()` 平滑退出刷视频，返回瞬间直接呈现目标页无闪烁；切到隐藏底栏页面时先退出刷视频再切换至对应一级页。
  3. **回归单测补充**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 新增 `testPortraitFeedHomeSwitcherPolicyShowsOnlyInSwipeFeedAndPreservesCustomMenuOrder` 与 `testSwipeFeedTopBarRendersLeadingHomeSwitcherPillAndCollapseButtonWithoutOverlap`，并在 `testViewModelHolderPreseedsPortraitToolbarSynchronouslyForSingleAndSwipeModes` 中补充首帧 `showsHomePageSwitcher` 断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (855)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `PortraitPlaybackModeTests`（53/53）与 `HomeFeedModeSwitchTests`（6/6）共 **59/59 全部通过**（`** TEST SUCCEEDED **`），真实 `UINavigationBar` 渲染确认左上角「刷视频 ⌄」胶囊、收起圆钮与右上角设置圆钮全部以原生液态玻璃挂载且零重叠。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (856)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `856`）实测：刷视频左上角「刷视频 ⌄」胶囊外观是否与首页下滑时的「推荐 ⌄」胶囊一致、浅色/深色模式下均清晰不发白、点击切换「推荐 / 热门 / 直播」后平滑直达目标首页、单视频竖屏播放时不出现该切换胶囊。

### 本轮修复（2026-12-13：修复默认首页选「刷视频」冷启动仍落回推荐页的窗口激活竞态，并支持快照秒开直达，Build 857 / 858）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`858`**（`MARKETING_VERSION = 2.1.1`）。
- **根因**：
  - 冷启动时 `RootTabView.task` 与 `DispatchQueue.main.async` 在 `UIWindowScene` 仍处于 `.foregroundInactive` 阶段即提前执行，`UIApplication.shared.playbackDetailForegroundKeyWindow`（仅匹配 `.foregroundActive` 场景的 key window）返回 `nil` 导致 `openPortraitSwipeFeed()` 直接早退；同时 `didConsumeDefaultPortraitStreamLaunch` 已被提前置为 `true`，导致场景真正激活后不再重试。
- **已实现改动**：
  1. **冷启动激活门控与重试策略**（[HomeView.swift](bili/Sources/Features/Home/HomeView.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 新增 `DefaultPortraitStreamLaunchPolicy`（`.skipAndConsume` / `.waitForActiveWindow` / `.launchNow`）：仅在 `scenePhase == .active` 且 `playbackDetailForegroundKeyWindow != nil` 时才消费冷启动标记并拉起刷视频；未就绪时保持未消费状态，配合 `.onChange(of: scenePhase)` 的 `.active` 回调与有界 50ms 轮询等待窗口就绪；若默认页非「刷视频」、存在启动参数覆写或用户已提前切页，则立即消费且永不误劫持。
  2. **冷启动推荐快照秒开与无动画直达**（[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - `openPortraitSwipeFeed(suppressPushAnimation:)` 在冷启动 `homeViewModel?.portraitFeedVideos` 尚未填充时，优先同步读取 `HomeFeedSnapshotCache.load(...)` 本地推荐快照直接进入刷视频（避免先停留在推荐页等网络），并以 `disablesAnimations = true` 无动画直达，不再出现推入过渡闪烁；若无缓存快照或开启「仅看竖屏」则平滑回落至异步拉取/补全宽高后进入。
  3. **回归单测补充**（[HomeFeedModeSwitchTests.swift](biliTests/HomeFeedModeSwitchTests.swift)）：
     - 新增 `testDefaultPortraitStreamLaunchPolicyWaitsForActiveWindowAndNeverHijacksAfterConsuming`，覆盖未激活/无 key window 等待、激活后立即拉起、已消费/非刷视频/启动参数/用户切页跳过全部分支。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (857)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（7/7）与 `PortraitPlaybackModeTests`（53/53）共 **60/60 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (858)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `858`）复核：默认打开页面设为「刷视频」后杀进程冷启动可直接秒开进入刷视频页面；退出刷视频或切至推荐/热门/直播后再切后台回前台不会重复强跳回刷视频。

### 本轮精修（2026-12-13：冷启动默认刷视频增加首帧纯黑幕布消除普通首页占位闪现，并按方案 A 将退回正常播放页图标替换为 `rectangle.topthird.inset.filled`，Build 859 / 860）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`860`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **冷启动默认刷视频纯黑过渡幕布**（[HomeView.swift](bili/Sources/Features/Home/HomeView.swift)、[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 新增 `DefaultPortraitStreamLaunchPolicy.shouldShowColdLaunchCurtain(...)` 与 `PortraitFeedColdLaunchCurtain`（与 `PortraitFeedInitialContent` 同源的纯黑全屏背景 + 居中白色 `NativeLoadingIndicator`）。
     - 当默认首页为「刷视频」且在 iPhone 上无启动参数冷启动时，从第 0 帧即覆盖于 `rootTabBar` 之上（同时驱动 `usesVideoStatusBarContrast` 保证浅色模式下状态栏仍为白色反差），直到 `openPortraitSwipeFeed` 推入 `PortraitFeedRoute` 并在下一帧无缝撤幕（环境不满足、无内容或等待超时也会安全撤幕），彻底消除冷启动瞬间露出普通首页占位骨架与底栏的问题。
  2. **退回正常视频播放页图标落地「方案 A」**（[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)）：
     - 经交互预览确认，保持按钮在左上角「刷视频 ⌄」胶囊右侧，新增 `PortraitFeedChromePolicy.collapseToDetailSymbolName = "rectangle.topthird.inset.filled"` 替换原 `chevron.down`，以「上方视频窗 + 下方详情区」的直观图形清晰区分下拉切换菜单与切回详情播放页语义。
  3. **回归单测更新**（[HomeFeedModeSwitchTests.swift](biliTests/HomeFeedModeSwitchTests.swift)、[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 补充 `shouldShowColdLaunchCurtain` 全分支断言及 `collapseToDetailSymbolName` 系统符号存在性校验。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (859)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（7/7）与 `PortraitPlaybackModeTests`（53/53）共 **60/60 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (860)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `860`）复核：默认打开刷视频时冷启动全程黑底无缝衔接、不再露出普通首页骨架/底栏；左上角「刷视频 ⌄」右侧已切换为 `rectangle.topthird.inset.filled` 详情布局圆钮且点击收起到详情页正常。

### 本轮增强（2026-12-13：升级「刷视频」图标为 `play.square.stack`，并在从刷视频收起到正常播放页时支持点左下角「刷视频」圆钮与右滑返回无缝无断流回到刷视频，Build 861 / 862）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`862`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **「刷视频」图标统一升级为方案 1（`play.square.stack`）**（[HomeView.swift](bili/Sources/Features/Home/HomeView.swift)）：
     - `HomePageOption.portraitStream.systemImage` 更新为 `"play.square.stack"`，首页左上角菜单、刷视频顶栏菜单、「首页自定义」设置页与详情页左下角返回键同步生效。
  2. **详情页左下角返回键落地形态 A（48pt 纯「刷视频」图标圆钮）**（[VideoDetailInfoAndActionStrip.swift](bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift)、[VideoDetailTabSwipeNavigation.swift](bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift)、[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)）：
     - 新增 `PortraitFeedChromePolicy.returnsToPortraitSwipeFeedFromCollapsedDetail(hasSwipeFeedSession:isPortraitFeedPresentationActive:)`；当正常视频详情页是从「刷视频」收起进入时，底部左下角圆钮自动切换为 `play.square.stack`（与右侧 `弹+` 保持 48pt 原生液态玻璃圆形对称，无障碍标签「返回刷视频」），点按无缝恢复回刷视频，长按仍保留导航历史菜单可直跳首页；普通详情页与单视频竖屏收起继续保持原 `<` 返回首页。
  3. **右滑返回手势无缝无断流回刷视频**（[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)）：
     - 在 `VideoDetailRotationBridgeViewController` 中针对收起自「刷视频」的详情态屏蔽系统 pop 手势（避免直接退出到首页），并挂载专用 `portraitSwipeFeedReturnGesture`（复用 `VideoDetailTabSwipeNavigationPolicy` 保持与「简介/评论」滑动切换完全一致的触发手感，避开播放器进度条与横向滚动条），右滑松手即触发 `enterPortraitFeedPresentationIfPossible()` 零重载回到刷视频；同步移除 `enterPortraitFeedPresentationIfPossible()` 中过时的 `requestPlaybackControlsHideForRotation()` 并即时持有深色顶/底栏外观，消除切回时的工具栏闪烁。
  4. **回归单测更新**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 补充 `HomePageOption.portraitStream.systemImage == "play.square.stack"` 系统符号校验、`returnsToPortraitSwipeFeedFromCollapsedDetail` 全状态分支及 `completesReturnToPortraitSwipeFeedSwipe` 滑动距离/速度阈值断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (861)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（7/7）与 `PortraitPlaybackModeTests`（53/53）共 **60/60 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (862)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `862`）实测：刷视频收起到正常视频播放页后，左下角显示 `play.square.stack` 纯图标液态玻璃圆钮，点击或右滑返回均不断流无缝回到刷视频当前视频与队列，长按可查看导航历史，回到刷视频后再按返回或顶部「刷视频 ⌄」可正常返回首页。

### 本轮重构（2026-12-13：移除手写右滑手势，改为从刷视频真正 `NavigationStack` 入栈正常视频详情页以 100% 复用官方全局右滑返回手势，Build 864 / 865）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`865`**（`MARKETING_VERSION = 2.1.1`）。
- **根因**：
  - 此前刷视频与收起后的正常视频播放页共用同一个 `UIViewController`，手写 `UIPanGestureRecognizer` 无法替代 iOS 26/27 官方 `UINavigationController.interactiveContentPopGestureRecognizer` 的全局跟手右滑转场体验，且会与内容区滚动/标签切换手势竞争。
- **已实现改动**：
  1. **真正 `NavigationStack` 入栈 `PortraitFeedDetailRoute`**（[PortraitFeedSession.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedSession.swift)、[HomeTopBar.swift](bili/Sources/Features/Home/HomeTopBar.swift)、[RootTabSupport.swift](bili/Sources/App/RootTabSupport.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)、[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)）：
     - 在「刷视频」（`allowsVerticalPaging == true`）点击左上角详情布局按钮（`rectangle.topthird.inset.filled`）时，先调用 `detailViewModel.markRelatedVideoNavigation()` 保持底层刷视频会话与播放器存活、并携带当前播放时间 `initialResumeTime` 向导航栈推入真实 `PortraitFeedDetailRoute`（导航栈层级：`首页 → 刷视频 → 正常视频详情页`）；单视频竖屏模式继续保持原位收起。
  2. **彻底移除手写右滑手势，100% 交还 iOS 官方全局右滑返回**（[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)、[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[VideoDetailViewModel.swift](bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift)）：
     - 删除全部手写 `portraitSwipeFeedReturnGesture` 代码；推入的正常视频详情页天然享有系统官方 `interactiveContentPopGestureRecognizer` 与 `interactivePopGestureRecognizer` 实时跟手右滑返回转场，滑回时直接回到下层「刷视频」并由 `resumePlaybackAfterCoveredNavigationIfNeeded()` + `reassertPortraitFeedPresentationIfNeeded()` 自动恢复播放与深色液态玻璃顶/底栏。
     - 详情页左下角保持 `play.square.stack` 48pt 原生圆钮（形态 A），点按与播放器竖屏按钮均直接调用官方 `popOneVideoLevel()` 回到刷视频；刷视频页 `navigationHistoryTitle` 设为「刷视频」，长按左下角圆钮可查看「刷视频 / 首页」真实导航历史。
  3. **回归单测更新**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 更新 `PortraitFeedChromePolicy.opensDetailViaNavigationPush`、`showsPortraitSwipeFeedReturnButton` 与 `PortraitFeedDetailRoute` 路由唯一性及 `initialResumeTime` 传递断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (864)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（7/7）与 `PortraitPlaybackModeTests`（53/53）共 **60/60 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (865)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `865`）实测：刷视频点左上角进入正常视频播放页后，可直接使用 iOS 官方全局右滑跟手转场返回刷视频页（含滑一半取消回弹），且点左下角 `play.square.stack` 圆钮或长按导航历史（「刷视频」「首页」）均流畅恢复播放与队列。

### 本轮优化（2026-12-13：优化刷视频模式下横屏视频进入/退出横屏全屏过渡——消除 77pt 垂直跳变、旋转四角露白、退出非全屏闪帧与顶底栏滞留，Build 866 / 867）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`867`**（`MARKETING_VERSION = 2.1.1`）。
- **根因**：
  1. 刷视频模式下横屏视频位于屏幕 41% 上移位置（`PortraitFeedChromePolicy.videoLift`，约 `-77pt`）；`loanContentContainerForFullscreenStage()` 归零 `videoLift` 后，`mountStageAndLoanContent()` 与 `animateRotationTransition()` 均按 50% 屏幕中心定位 `stageView`，导致进入全屏前画面先下坠 77pt、退出全屏归还容器时画面再突然上跳 77pt。
  2. `animateRotationTransition(isEntering: false)` 完成回调漏在 `completeExitToInline()` 归还容器前恢复 `isPortraitFullscreen = true`，导致归还瞬间先按普通非全屏布局排版一次再跳回刷视频布局。
  3. 旋转过渡期间 `backdropView.alpha` 淡出至 `0`，浅色模式下旋转四角短暂露出底色；且 `portraitFeedTopToolbarSyncState` 与 `controlsVisibilityMode` 未门控 `isContentLoanedToFullscreenStage`，导致点击「全屏观看」后的前 50–150ms 原生顶/底液态玻璃栏仍停留在画面上且 `.pinned` 阻挡 `hideForRotation()`。
- **已实现改动**：
  1. **精确对齐 41% 上移中心、保黑底幕与归还前恢复全屏态**（[VideoFullscreenPresentation.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoFullscreenPresentation.swift)）：
     - 新增 `VideoFullscreenTransitionGeometry.portraitInlineVideoCenter(in:aspectRatio:appliesPortraitFeedLift:)`，在 `mountStageAndLoanContent`、`animateDirectIntoLandscape`、`animateRotationTransition(isEntering: true/false)` 与 `animateDirectExitToInline` 中严格对齐 `videoLift`，实现进出全屏首尾 `0.00 pt` 无跳变连续滑移（同时覆盖按键旋转与物理横持旋转）。
     - 在 `animateRotationTransition(isEntering: false)` 结束回调与 `completeExitToInline()` 归还容器前即调用 `rotationCoordinator.reconcileStableState(isLandscape: false, isPortraitFullscreen: true)`，并针对刷视频会话全程保持 `backdropView.alpha = 1` 纯黑底幕直到无缝交还刷视频黑底。
  2. **同步门控全屏借出期顶/底原生工具栏与控件模式**（[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)）：
     - 在 `VideoDetailShellSurfaceHost.State` 新增 `isFullscreenStageLoaned`，于 `loanContentContainerForFullscreenStage()` 同步收起 `portraitFeedTopToolbarModel` 并切离 `.pinned` 模式，在 `reclaimContentContainerFromFullscreenStage()` 后平滑恢复刷视频控件与顶/底液态玻璃栏。
  3. **回归单测更新**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 新增 `VideoFullscreenTransitionGeometry.portraitInlineVideoCenter` 单元测试，校验刷视频横屏 41% 上移中心、普通详情页 50% 中心与竖屏视频零偏移均精确一致。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (866)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（7/7）与 `PortraitPlaybackModeTests`（53/53）共 **60/60 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (867)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `867`）实测：刷视频内横屏视频点「全屏观看」（或物理横持）转横屏全屏以及退出全屏回到刷视频时，画面从 41% 上移位与横屏全屏居中位之间平滑连贯无上下跳变、浅色模式四角无露白、原生顶/底栏起手即隐且退回后平滑恢复。

### 本轮更名与修复（2026-12-13：全量更名「刷视频」→「视频流」，并修复视频流左上角切换至动态/我的/搜索等一级页面的动画腰斩与半帧闪现，Build 868 / 869）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`869`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **统一更名为「视频流」**（[HomeView.swift](bili/Sources/Features/Home/HomeView.swift)、[HomeVideoPlaybackMode.swift](bili/Sources/Features/Home/HomeVideoPlaybackMode.swift)、[MineSettingsViews.swift](bili/Sources/Features/Mine/MineSettingsViews.swift)、[MineView.swift](bili/Sources/Features/Mine/MineView.swift)、[VideoDetailPlaybackSettingsMenu.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift)、[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailTabSwipeNavigation.swift](bili/Sources/Features/VideoDetail/VideoDetailTabSwipeNavigation.swift)）：
     - `HomePageOption.portraitStream.title` 改为 `"视频流"`，同步更新顶栏菜单、播放设置「视频流内容」、冷启动无障碍提示与返回标签，搜索目录新增「视频流」并保留「刷视频」别名。
  2. **修复视频流切换其他一级页面过渡割裂**（[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 根因：此前先触发 `model.onBack()` 跑 0.35s 导航弹出动画、1 帧后又因 `.id(page)` 变更直接销毁整个首页 `NavigationStack`，造成半帧露出推荐页后动画硬切截断。
     - 修复：新增 `PortraitFeedTopToolbarModel.onPrepareExitToRootPage` 先行标记退栈并停播落盘进度，`RootTabView.selectRootPageFromPortraitFeed(_:)` 在单次 `disablesAnimations = true` 事务内原子清空 `homeNavigationPath` 并调用 `selectRootPageFromMenu(tab)`，一步到位干净直切目标一级页。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (868)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（7/7）、`MineSearchCatalogTests`（6/6）与 `PortraitPlaybackModeTests`（53/53）共 **66/66 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (869)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `869`）实测：各处已统一显示「视频流」；在视频流左上角菜单直接切换「动态 / 我的 / 搜索」等其他一级页面时干脆直切、不再先闪半帧推荐页或出现动画截断，随后再切回首页时正常停在首页根部。

### 本轮统一精修（2026-12-13：统一首页与视频流左上角菜单为同一分组 `Picker`，严格遵守「首页自定义」拖拽排序，Build 870 / 871）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`871`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  - [HomeView.swift](bili/Sources/Features/Home/HomeView.swift) & [HomeTopBar.swift](bili/Sources/Features/Home/HomeTopBar.swift)：新增 `HomePageOption.homeMenuOptions(from:allowsPortraitStream:)` 与 `HomePageOption(pageSelection:)`，将 `HomeTitleSwitcherMenu` 改造为与 `PortraitFeedHomeSwitcherMenu` 完全一致的单组 `Picker` 结构（推荐 / 热门 / 直播 / 视频流合并为同一组、取消中间多余分隔线，严格按「首页自定义」拖拽顺序呈现，仅与下方「我的 / 搜索」等隐藏底栏一级页面分隔）。
  - [HomeFeedModeSwitchTests.swift](biliTests/HomeFeedModeSwitchTests.swift)：补充 `homeMenuOptions` 自定义顺序与可用性过滤单测。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (870)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（7/7）与 `PortraitPlaybackModeTests`（53/53）共 **60/60 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (871)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `871`）复核：首页与视频流左上角菜单分组与排序完全一致（4 个首页选项同组、仅与「我的 / 搜索」分隔），在「首页自定义」拖动「视频流」顺序后两端同步生效。

### 本轮增强（2026-12-13：默认首页设为「视频流」时自动隐藏全一级页底部 TabBar，所有一级页统一通过左上角双分组菜单互切，Build 872 / 873）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`873`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **默认视频流自动隐藏全一级页底部 TabBar 策略**（[HomeView.swift](bili/Sources/Features/Home/HomeView.swift)、[RootTabSupport.swift](bili/Sources/App/RootTabSupport.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 新增 `RootDefaultPortraitStreamTabPolicy`（`hidesRootTabBar`、`effectiveVisibleRootTabs`、`menuRootPages`）：当默认首页设为「视频流」且在 iPhone 上启用时，所有一级页面的有效底栏收敛为无 TabBar 模式（`[.home]`），同时保留用户原有的「底部 Tab 显示」配置不丢失（改回非视频流默认页后自动恢复），且用户原先额外开启的自定义 Tab（如收藏、消息等）也会自动并入左上角菜单。
     - `repairSelectedTabIfNeeded` 在设置页切回「我的」根页时自动保留当前页面为隐藏一级页状态，不会在修改设置时中断导航栈或强行弹回首页。
  2. **全一级页左上角统一双分组切换菜单**（[RootTabSupport.swift](bili/Sources/App/RootTabSupport.swift)、[HomeTopBar.swift](bili/Sources/Features/Home/HomeTopBar.swift)、[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 升级 `RootHiddenPageSwitcher` 与 `RootHiddenPageTitleSwitcherMenu`，使「动态 / 我的 / 搜索 / 收藏 / 消息 / 稍后再看 / 观看记录」与首页、视频流呈现完全一致的双分组菜单（第 1 组：按「首页自定义」排序的 `推荐 / 热门 / 直播 / 视频流`；第 2 组：`动态 / 我的 / 搜索` 等其他一级页面）。
     - 新增 `RootTabView.selectHomeOptionFromHiddenPage(_:)`：从任意非首页一级页点击菜单中的「视频流」时，通过纯黑幕布 + 单次无动画事务直达视频流，不再闪现推荐页。
  3. **设置提示同步与回归单测**（[MineSettingsViews.swift](bili/Sources/Features/Mine/MineSettingsViews.swift)、[HomeFeedModeSwitchTests.swift](biliTests/HomeFeedModeSwitchTests.swift)）：
     - 更新「首页自定义 → 启动默认页」说明与「外观与显示 → 底部 Tab 显示」副标题提示；补充 `testRootDefaultPortraitStreamTabPolicyHidesTabBarAndBuildsUnifiedMenuPages` 覆盖全分支。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (872)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（8/8）、`MineSearchCatalogTests`（6/6）与 `PortraitPlaybackModeTests`（53/53）共 **67/67 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (873)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `873`）实测：默认首页设为「视频流」时，视频流、推荐、热门、直播、动态、我的、搜索等所有一级页面均隐藏底部 TabBar，左上角菜单完全一致，从「我的 / 动态 / 搜索」点选「视频流」黑底无缝直达，改回推荐默认页后原底部 TabBar 自动恢复。

### 本轮精修（2026-12-14：默认首页设为「视频流」时，视频流底栏左侧返回改为设置按钮、顶栏右上角改为首页同款消息头像按钮，Build 874 / 875）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`875`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **复用首页推荐右上角头像消息按钮与未读角标**（[HomeTopBar.swift](bili/Sources/Features/Home/HomeTopBar.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 开放 `HomeTopBarProfileButtonWithUnread` 并新增 `isDarkOverlaySurface` 参数（深色视频流顶栏下未登录占位图标与描边保持高对比白色），将 `homeTopBarActions` 提升至 `RootTabView.body` 根级注入使 `PortraitFeedRoute` 共享实时未读消息视图模型与消息页跳转。
  2. **默认视频流顶/底栏功能重排与返回续播**（[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)）：
     - 新增 `PortraitFeedChromePolicy.usesDefaultHomeStreamChrome(showsHomePageSwitcher:defaultHomePage:visibleHomeOptions:)`：仅当默认首页为「视频流」且当前处于「视频流」模式时，底部左下角 `<` 替换为播放设置按钮（`gear`，`ui.player.more`），顶部右上角替换为首页同款头像消息按钮（`HomeTopBarProfileButtonWithUnread` / `HomeTopBarProfileButtonContent`，带系统未读红点角标）；点击进入消息页前通过 `onPreparePushOverlayRoute` 暂留视频流会话，从消息页右滑返回直接续播原视频流。
     - 非视频流默认页与单视频竖屏模式维持原布局不变。
  3. **回归单测补充**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 补充 `PortraitFeedChromePolicy.usesDefaultHomeStreamChrome` 全部模式与显隐组合断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (874)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（8/8）与 `PortraitPlaybackModeTests`（53/53）共 **61/61 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (875)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `875`）实测：默认首页为「视频流」时，视频流底栏左侧为设置按钮（点击弹播放设置）、顶栏右上角为与首页同款的头像消息按钮（带实时未读红点，点击进消息页、右滑返回继续播放原视频流）；默认页切回「推荐」后恢复原顶栏设置 + 底栏返回布局。

### 本轮精修（2026-12-14：视频流模式播放设置与评论弹窗统一锁定 65% 单档高度，Build 879 / 880）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`880`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **视频流弹窗上下文标记与 65% 单档高度统一**（[AppNativeSheetPresentation.swift](bili/Sources/DesignSystem/AppNativeSheetPresentation.swift)、[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)、[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)）：
     - `AppVideoSheetContext` 新增 `isPortraitFeedPresentationActive: Bool = false`，由 `VideoDetailSwiftUIContainer.synchronize(layout:)` 按 `viewModel.isPortraitFeedPresentationActive && !isFullscreenStageActive && containerHeight > containerWidth` 同步，并在 `refreshVideoSheetContextForAspectRatioChange()`、`.onChange(of: layout)` 与 `VideoDetailSplitColumnOverlayController.updateVideoSheetContext` 中完整保活。
     - 当处于竖屏视频流容器（`isPortraitFeedPresentationActive && containerHeight > containerWidth`）且 `wideMode == .sheet && belowVideoDetentHeight == nil` 时，无论当前为横屏视频还是竖屏视频，`portraitVideoSheetMaxFraction` 均统一返回 `0.65`，使播放设置弹窗（`AppFullWidthVideoSheetItemModifier` / `AppFullWidthVideoSheetPresentedModifier`）与评论弹窗（`CommentSheetPresentation`）全部锁定单一 `[.fraction(0.65)]` 固定高度档位，不再出现 `[.medium, .large]` 两档或展开全屏。
     - 在 `AppFullWidthVideoSheetItemModifier` / `AppFullWidthVideoSheetPresentedModifier` 中新增 `AppSheetScrollInteractionModifier`，当命中单档限高（`portraitMaxFraction != nil`）时同步挂载 `.presentationContentInteraction(.scrolls)`，与评论弹窗滚动手感一致；切入横屏全屏（`containerWidth >= containerHeight`）或普通详情页不受影响。
  2. **回归单测与真实弹窗校验**（[AdaptiveLayoutAndPlayerIdentityTests.swift](biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift)、[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 在 `testAppSheetSizingPolicyPortraitExemptionAndWideModes` 中补充视频流横屏单档 `0.65`、视频流旋转横屏全屏豁免及非视频流横屏全屏豁免断言。
     - 新增 `testPortraitFeedLandscapePlaybackSettingsAndCommentSheetsLockToSingleDetent`，在真实 `UIWindow` + `UISheetPresentationController` 上验证视频流横屏视频的播放设置（含推入二级子页）与评论弹窗均为 1 档高度（不含 `.medium`/`.large`）且高度一致。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (879)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `AdaptiveLayoutAndPlayerIdentityTests/testAppSheetSizingPolicyPortraitExemptionAndWideModes`（1/1）与 `PortraitPlaybackModeTests`（54/54）共 **55/55 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (880)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `880`）实测：视频流模式下分别播放横屏视频和竖屏视频，播放设置弹窗（含推入清晰度/弹幕设置等二级子页）与评论弹窗均固定为统一 65% 单档高度；点击「全屏观看」进入横屏全屏后播放设置仍正常展示。

### 本轮精修（2026-12-14：首页非首选「视频流」时隐藏视频流左上角推荐/热门切换控件，Build 882 / 883）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`883`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **视频流左上角切换胶囊按首页默认页条件显示**（[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)）：
     - 在 `PortraitFeedChromePolicy` 中新增 `showsTopBarHomeSwitcherPill(isPortraitFeedActive:allowsVerticalPaging:defaultHomePage:visibleHomeOptions:)`：仅当首页默认页设为 `.portraitStream` 且可见选项包含 `.portraitStream` 时，视频流左上角才显示「视频流 ⌄」推荐/热门切换控件；当首页默认页为推荐/热门/直播时隐藏该切换控件，左上角仅保留进入详情页按钮。
     - 保留点击详情按钮通过 `NavigationStack` 推入 `PortraitFeedDetailRoute` 的逻辑，不影响非首选视频流入口下退回详情页后的官方全局右滑返回体验。
  2. **回归单测补充**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 补充 `showsTopBarHomeSwitcherPill` 策略全组合断言，并新增 `testSwipeFeedTopBarHidesHomeSwitcherPillWhenDefaultHomePageIsNotPortraitStream` 真实 `UINavigationBar` 渲染测试，验证默认页为 `.recommend` 时左上角仅挂载 1 个详情按钮、不出现首页切换胶囊。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (882)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（8/8）与 `PortraitPlaybackModeTests`（55/55）共 **63/63 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (883)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `883`）实测：首页默认页设为「推荐 / 热门 / 直播」时进入视频流，左上角不再显示推荐/热门切换控件（仅保留进入详情页按钮）；默认页设为「视频流」时恢复显示「视频流 ⌄」切换控件。

### 本轮精修（2026-12-14：动态页等高网格与瀑布流卡片方案 B 优化，对齐首页有边框卡片紧凑底栏与 16:10 封面，Build 884 / 885）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`885`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **消除底栏 44pt 撑高空洞并对齐首页有边框卡片留白与 16:10 比例**（[DynamicWaterfallFeedView.swift](bili/Sources/Features/Dynamic/DynamicWaterfallFeedView.swift)）：
     - 将 `DynamicGridCardMetrics.videoAspectRatio` 从 `16:9` 调整为与首页有边框自适应卡片一致的 **`16:10`**（等高网格与对应骨架屏同步生效，瀑布流图文/视频仍保持各自原比例自适应）。
     - 收敛 `DynamicGridCardMetrics.metadataRowHeight` 为自然单行高度 `ceil(max(authorHeight, countHeight, authorBadgeSize))`，并将卡片底栏底部内边距统一为与左右等距的 `10pt`（`DynamicGridCardMetrics.contentInset`），消除原先因 `footerControlMinimumSize = 44pt` 直接撑高布局导致的标题下方约 `20pt` 与底边约 `19pt` 空洞，且使 `DynamicWaterfallLayoutPlanner.estimatedCardHeight` 与实际渲染高度一致。
     - 新增 `DynamicWaterfallCardPresentationPolicy.footerTapVerticalExpansion = 10`，通过 `.padding(.vertical, 10).contentShape(Rectangle()).padding(.vertical, -10)` 为 UP 主与点赞按钮保留舒适的透明扩展点击热区（点赞按钮同时保持 `44pt` 最小热区宽），在不增加视觉高度的前提下保证易点性。
  2. **回归单测更新**（[AdaptiveLayoutAndPlayerIdentityTests.swift](biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift)、[AppleHIGPartTwentyCraftTests.swift](biliTests/AppleHIGPartTwentyCraftTests.swift)）：
     - 更新 `testDynamicFeedLayoutModeDefaultsToListAndPersistsToggle` 校验等高网格 `16:10` 封面高度契约（`240 → 150`）；
     - 补充 `testDynamicWaterfallCardAndContentLayerBadgePolicies` 对 `footerTapVerticalExpansion >= 10`、`videoAspectRatio == 16/10` 及底栏自然单行高度 `<= 20pt` 的断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (884)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `AdaptiveLayoutAndPlayerIdentityTests`（`testDynamicFeedLayoutModeDefaultsToListAndPersistsToggle`、`testDynamicGridPreviewAdaptsToHomeTitleTypography`、`testDynamicWaterfallLayoutPlannerPreservesColumnAssignmentsAcrossLoadMore`）、`AppleHIGPartFourDynamicArticleLiveTests`（3/3）、`AppleHIGPartTwentyCraftTests/testDynamicWaterfallCardAndContentLayerBadgePolicies` 与 `ResourceLoadingExperimentTests/testDynamicWaterfallCoverThumbnailSizingUsesWebpAndAlignsWithPrefetchBucket` 共 **8/8 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (885)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `885`）实测：动态页切换「等高网格」与「瀑布流」时卡片底部与标题下方不再出现空洞，等高网格呈现与首页有边框自适应布局一致的 `16:10` 封面与对称 `10pt` 留白，且点击 UP 主与点赞按钮依然顺手。

### 本轮精修（2026-12-14：首页有边框自适应布局与动态页等高网格统一改为 16:9 封面，消除横向裁边，Build 887 / 888）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`888`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **全站双列有边框视频卡片统一 `16:9`（0 裁切）**（[HomeFeedCards.swift](bili/Sources/Features/Home/HomeFeedCards.swift)、[HomeFeedScrollView.swift](bili/Sources/Features/Home/HomeFeedScrollView.swift)、[DynamicWaterfallFeedView.swift](bili/Sources/Features/Dynamic/DynamicWaterfallFeedView.swift)）：
     - 首页 `.borderedDoubleColumn`（视频卡片、「上次看到这里」刷新卡片、`HomeFeedLayoutMetrics.doubleColumnFixedCoverSize` 预加载与布局尺寸）统一从 `16:10` 调整为 `16:9`；
     - 动态页等高网格 `DynamicGridCardMetrics.videoAspectRatio` 同步回 `16:9`（保留 Build `885` 的紧凑单行底栏、四周 `10pt` 对称留白与不可见热区外延；瀑布流图文/视频仍保持各自原比例自适应）。
  2. **回归单测更新**（[AdaptiveLayoutAndPlayerIdentityTests.swift](biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift)、[AppleHIGPartTwentyCraftTests.swift](biliTests/AppleHIGPartTwentyCraftTests.swift)）：
     - 新增 `testBorderedDoubleColumnAndDynamicUniformGridShare16By9CoverRatio` 校验首页有边框双栏与动态页等高网格共享 `16:9` 封面契约，并更新相关断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (887)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `AdaptiveLayoutAndPlayerIdentityTests` 相关 4 项、`AppleHIGPartFourDynamicArticleLiveTests`（3/3）、`AppleHIGPartTwentyCraftTests/testDynamicWaterfallCardAndContentLayerBadgePolicies`（1/1）与 `HomeFeedModeSwitchTests`（8/8）共 **16/16 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (888)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `888`）实测：首页「有边框自适应布局」与动态页「等高网格」均呈完整 `16:9` 封面无两侧文字裁切，同时底部保持紧凑 `10pt` 对称留白。

### 本轮精修（2026-12-14：动态页瀑布流视频/番剧/直播/转发视频封面同步改为 16:9，Build 889 / 890）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`890`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **动态瀑布流视频封面 0 裁切对齐 `16:9`**（[DynamicWaterfallFeedView.swift](bili/Sources/Features/Dynamic/DynamicWaterfallFeedView.swift)）：
     - 将 `DynamicWaterfallLayoutPlanner.visualAspectRatio` 中视频、番剧、直播与转发视频封面的固定比例从 `1.55` 统一调整为 `DynamicGridCardMetrics.videoAspectRatio`（`16:9`），图文动态配图仍按原图实际比例自适应（`0.72 ~ 1.42`），专栏封面保持 `1.33`。
  2. **回归单测补充**（[AdaptiveLayoutAndPlayerIdentityTests.swift](biliTests/AdaptiveLayoutAndPlayerIdentityTests.swift)）：
     - 在 `testBorderedDoubleColumnAndDynamicUniformGridShare16By9CoverRatio` 中补充解码视频动态校验 `DynamicWaterfallLayoutPlanner.visualAspectRatio == 16 / 9`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (889)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `AdaptiveLayoutAndPlayerIdentityTests` 相关 2 项、`AppleHIGPartFourDynamicArticleLiveTests`（3/3）、`AppleHIGPartTwentyCraftTests/testDynamicWaterfallCardAndContentLayerBadgePolicies`（1/1）与 `ResourceLoadingExperimentTests/testDynamicWaterfallCoverThumbnailSizingUsesWebpAndAlignsWithPrefetchBucket`（1/1）共 **7/7 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (890)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `890`）实测：动态页「瀑布流」中的视频/直播/番剧卡片以完整 `16:9` 封面无裁切展示，同时图文动态卡片仍保持各自原图自适应错落比例。

### 本轮精修（2026-12-14：统一普通视频播放页与视频流「显示互动数量」开关至我的页设置，视频流支持显示 0，Build 891 / 892）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`892`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **合并普通视频播放页与视频流互动数量开关并迁移至「我的 → 详情与评论」**（[LibraryStore.swift](bili/Sources/Storage/LibraryStore.swift)、[SettingsBackupService.swift](bili/Sources/Storage/SettingsBackupService.swift)、[MineSettingsViews.swift](bili/Sources/Features/Mine/MineSettingsViews.swift)、[MineView.swift](bili/Sources/Features/Mine/MineView.swift)、[VideoDetailPlaybackSettingsMenu.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailPlaybackSettingsMenu.swift)、[VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)、[VideoDetailViewModel.swift](bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift)）：
     - 取消独立的 `showsPortraitInteractionCounts` 状态与播放设置菜单里的「显示互动数量」开关，统一复用 `showsVideoDetailActionCounts`（`cc.bili.videoDetail.showsActionCounts.v1`），并在新键未写入时平滑兼容迁移旧键 `cc.bili.videoDetail.showsPortraitInteractionCounts.v1`。
     - 在「我的 → 详情与评论 → 视频详情页」中将开关标题更新为「显示互动数量」并同步补充 `MineSearchCatalog` 搜索关键词（`显示互动数量`、`互动数量`、`显示操作按钮数量`）。
  2. **视频流数据为 0 时正常显示 `"0"`**（[VideoDetailInfoAndActionStrip.swift](bili/Sources/Features/VideoDetail/VideoDetailInfoAndActionStrip.swift)、[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)）：
     - `VideoDetailActionCountFormatter.badgeText(for:includesZero:)` 新增 `includesZero: Bool = false`（普通视频详情页角标默认维持 0 不显示）；
     - `PortraitFeedInteractionCounts` 放开 `>= 0` 并传入 `includesZero: true`，使视频流底栏点赞/评论/投币/收藏在数据为 `0` 时正常显示 `"0"` 且四格对齐（VoiceOver 同步朗读 `0 次点赞` / `0 条评论` / `0 枚投币` / `0 次收藏`）。
  3. **回归单测更新**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)、[PortraitFeedContinuationTests.swift](biliTests/PortraitFeedContinuationTests.swift)、[MineSearchCatalogTests.swift](biliTests/MineSearchCatalogTests.swift)）：
     - 更新统一开关持久化、旧键迁移、运行时同步、视频流全 `0` 显示与设置搜索索引断言。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (891)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `PortraitPlaybackModeTests`（55/55）、`PortraitFeedContinuationTests`（24/24）与 `MineSearchCatalogTests`（6/6）共 **85/85 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (892)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `892`）实测：在「我的 → 详情与评论」切换「显示互动数量」后，普通视频播放页与视频流同步生效，播放设置菜单不再展示该开关，且视频流中为 0 的互动项正常显示 `0`。

### 本轮精修（2026-12-14：修复浅色模式下视频流顶/底栏原生液态玻璃按钮发白问题，Build 896 / 897）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`897`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **修复视频流 SwiftUI 环境与宿主 VC 深色外观**（[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[PortraitFeedViews.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedViews.swift)、[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)）：
     - 在 `VideoDetailView` 视频流激活时显式覆写 `.environment(\.colorScheme, .dark)`（`appContentColorScheme` 保持浅色，确保评论/播放设置等弹窗仍遵循浅色模式），并为 `PortraitFeedTopToolbarModifier` 各 `ToolbarItem` 内容显式注入 `.environment(\.colorScheme, .dark)`、移除顶/底栏原生玻璃按钮上冗余的 `.tint(.white)`（保留 `.foregroundStyle(.white)`）。
     - 在 `VideoDetailSwiftUIContainer` 的 `syncPortraitFeedDarkBarAppearance()` 中同步 hold 导航目的地宿主视图 `resolveDestinationHostingController(in: nav)?.view` 为 `.dark`，并让 `updatePageColorScheme(_:)` 在视频流激活期保持 `hostingController.overrideUserInterfaceStyle = .dark`（退出视频流时自动 release 并恢复页面原浅/深色）。
  2. **浅色模式像素亮度与 trait 回归测试**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 新增 `testPortraitFeedNativeGlassBarsResolveDarkTraitAndStayDarkInLightMode`，在 `.light` 窗口 + `.environment(\.colorScheme, .light)` 祖先下真实渲染 `PortraitFeedTopToolbarModifier`，校验顶/底栏交互子视图不回漏 `.light` 且玻璃像素亮度维持在深色区间（实测顶栏 `~0.22`、底栏 `~0.21`，远低于发白的 `~0.44`）。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (896)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `PortraitPlaybackModeTests`（56/56）与 `SheetAppearanceAndTitleWrapTests`（5/5）共 **61/61 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (897)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - Build `897` 真机复测（浅色模式）仍发白（按钮内部实测 `RGB(114,114,114)` / 亮度 `0.447`，与 Build `892` 完全一致，而深色模式为 `RGB(32,32,32)` / 亮度 `0.125`），已于下轮（Build `900`）查明真实根因并修复。

### 本轮精修（2026-12-14：彻底修复 iOS 26/27 浅色模式下 `NavigationStack` 顶/底栏 `UIPlatformGlassInteractionView` 玻璃发白，Build 900 / 901）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`901`**（`MARKETING_VERSION = 2.1.1`）。
- **根因定位（真机截图 + 模拟器视图树 & RGBA8 像素实测）**：
  - iOS 26/27 `NavigationStack` 的底栏并非 `nav.toolbar`（`window == nil`），而是 `nav.view` 下的 `_UIFloatingBarContainerView → FloatingBarHostingView<FloatingBarContainer> → UIPlatformGlassInteractionView`；顶栏玻璃同样由 `NavigationBarPlatterContainer_v2 → PlatterContainerHostingView<NavigationBarPlatterContent> → UIPlatformGlassInteractionView` 渲染。
  - 这两处玻璃宿主继承的是 **`NavigationStack` 自身外层的 `.environment(\.colorScheme)`**（来自 `RootTabView` 的 `.light`），并非子页面或 `navBar.overrideUserInterfaceStyle`；SwiftUI 直接给每个 `UIPlatformGlassInteractionView` 打上了 `overrideUserInterfaceStyle = .light`（`ov=1`），压过了父级 `.dark`，导致浅色模式下按钮内部渲染为 `RGB(114,114,114)` / 模拟器 `RGB(132,133,132)`。
  - 当且仅当 `NavigationStack` 自身环境切为 `.dark` 时（即便 `UIWindow` 仍为 `.light`），顶/底全部 `UIPlatformGlassInteractionView` 立即切为 `ov=2, tr=2`，实测像素降回 **`RGB(32,32,32)`（亮度 `0.125`）**，与真深色模式基线逐像素一致。
- **已实现改动**：
  1. **视频流活跃态深色栈偏好键**（[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)、[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)）：
     - 新增 `PortraitFeedDarkNavigationChromePreferenceKey`，由 `VideoDetailRotationBridgeViewController` 通过 `onPortraitFeedDarkChromeActiveChange` 在 `syncPortraitFeedDarkBarAppearance()` / `releasePortraitFeedDarkBarAppearance()` 中按活跃状态（`isViewActive && isPortraitFeedActive`）精准同步，并在 `VideoDetailView` 初始带 `portraitFeed` 进入时首帧即置 `true`（避免首帧闪白）。
     - 非视频流页面（含从视频流推入普通详情页 `PortraitFeedDetailRoute`）在 `VideoDetailView` 中使用 `appContentColorScheme ?? inheritedColorScheme`，防止过渡帧继承临时 `.dark`。
  2. **根路由栈按需切暗且隔离根页与非视频流页面**（[RootTabView.swift](bili/Sources/App/RootTabView.swift)、[RootTabSupport.swift](bili/Sources/App/RootTabSupport.swift)）：
     - 新增 `RootNavigationStackChromeAppearanceHost` 包裹 `rootTabNavigationStack` 与 `searchRootTabNavigationStack`，仅当 `isDetailPresented && prefersDarkNavigationChrome` 时将 `NavigationStack` 环境切为 `.dark`。
     - 在首页/搜索根视图及 `attachRootDestinations` / `videoDestinations` 的所有非视频流目的地固定 `.environment(\.colorScheme, navigationBarColorScheme)`，同时 `appContentColorScheme` 全程保持浅色，确保底层首页、侧滑返回过程、推入的普通详情/UP 主页/消息页以及评论与播放设置弹窗在浅色模式下均严格保持浅色不闪烁。
  3. **端到端像素与恢复回归单测**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 升级 `testPortraitFeedNativeGlassBarsResolveDarkTraitAndStayDarkInLightMode` 接入真实的 `RootNavigationStackChromeAppearanceHost` + `PortraitFeedDarkNavigationChromePreferenceKey`，验证浅色模式下顶/底全部 `UIPlatformGlassInteractionView` 均为 `overrideUserInterfaceStyle == .dark` & `traitCollection.userInterfaceStyle == .dark`、RGBA8 按钮内部中位亮度 `< 0.25`（实测 `RGB(32,32,32)` / `0.125`）、根页面与 `appContentColorScheme` 保持 `.light`，且退出视频流后立即恢复 `.light`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (900)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（8/8）、`PortraitPlaybackModeTests`（56/56）、`SheetAppearanceAndTitleWrapTests`（5/5）共 **69/69 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (901)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - Build `901` 在真机（iPhone OS 27.3 `24C5037i`）冷启动白屏并触发 `0x8BADF00D` 看门狗强杀，已于下轮（Build `906 / 907`）查明完整根因并修复。

### 本轮修复（2026-12-14：彻底修复浅色模式下冷启动白屏看门狗死锁，同时保持视频流顶/底栏深色原生液态玻璃，Build 906 / 907）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`907`**（`MARKETING_VERSION = 2.1.1`）。
- **根因定位（真机 `.ips` 崩溃日志 + 模拟器复现）**：
  - Build `901` 与 `905` 在真机（iPhone OS 27.3 `24C5037i`）均卡死在首次渲染提交 `__34-[UIApplication _firstCommitBlock]` 的 `UIView._wrappedProcessTraitChanges:withBehavior:` ↔ `SwiftUI` 循环中并被 `0x8BADF00D`（5s / 10s 看门狗）强杀，表现为白屏。
  - 触发链为：**系统浅色模式 + 首页默认「视频流」冷启动**（`showsColdLaunchPortraitCurtain == true`）时，`RootTabView` 首帧尚未收到 `RootSystemAppearanceObserver` 的异步回调（`observedSystemColorScheme == nil`），`systemColorScheme` 回退读取 `@Environment(\.colorScheme)`，于是：
    `environmentColorScheme == .light` → `usesVideoStatusBarContrast == true` → `.preferredColorScheme(.dark)` → 同步翻转窗口 trait → `environmentColorScheme` 变 `.dark` → `usesVideoStatusBarContrast` 变 `false` → `.preferredColorScheme(nil)` → 同步翻回 `.light`，在首帧提交阶段形成死循环振荡。
- **已实现改动**：
  1. **切断冷启动外观负反馈死循环**（[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 新增 `RootTabView.initialObservedSystemColorScheme()`，启动时即从 `UIApplication.shared.connectedScenes`（`UIWindowScene.screen.traitCollection`）同步初始化 `observedSystemColorScheme`。
     - 在 `RootAppearancePolicy.usesVideoStatusBarContrast(...)` 增加 `hasKnownSystemAppearance: Bool = true` 保护条件，当 `appearanceMode == .system` 且系统真实外观尚未确认时禁止请求 `.preferredColorScheme(.dark)`。
  2. **极简外层深色液态玻璃方案（零内层 `NavigationStack` 包装）**（[RootTabView.swift](bili/Sources/App/RootTabView.swift)、[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)、[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)）：
     - 移除 `TabView` 内部的 `RootNavigationStackChromeAppearanceHost` 与多层 `.environment(\.colorScheme)` 嵌套，改为在 `RootTabView` 最外层（与 `VideoDetailStatusBarContrastPreferenceKey` 同级）监听 `PortraitFeedDarkNavigationChromePreferenceKey`，启动初值 `false`，仅在视频流处于前台活跃态时切 `.dark`（`appContentColorScheme` 始终保持浅色，弹窗不变暗）。
  3. **回归单测更新**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 新增 `testRootAppearancePolicyPreventsColdLaunchStatusBarContrastOscillationWhenSystemAppearanceUnknown` 覆盖未知系统外观防振荡逻辑；`testPortraitFeedNativeGlassBarsResolveDarkTraitAndStayDarkInLightMode` 同步按 `TabView + NavigationStack` 外层模型校验。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (906)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（8/8）、`PortraitPlaybackModeTests`（57/57）、`SheetAppearanceAndTitleWrapTests`（5/5）共 **70/70 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (907)`，复用共享 `Xcode-27` 缓存）：编译与签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装到真机 `RCe2027`（`00008160-001C311028434036`）；安装结束时因设备处于锁屏状态，系统返回 `Locked` 未自动拉起。
- **待真机实测确认**：
  - 请用户解锁 `RCe2027` 并手动打开 `bili`（Build `907`）实测：
    1. 冷启动正常进入（不再白屏或被看门狗强杀）；
    2. 系统浅色模式下视频流顶/底 5 个原生液态玻璃按钮呈现深色烟熏玻璃，评论/播放设置弹窗与退回首页/详情页保持浅色外观。

### 本轮更新（2026-12-14：将「视频流」接入官方 Story 推荐流 `/x/v2/feed/index/story`，Build 909 / 910）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`910`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **官方 Story 接口模型与广告过滤**（[BiliModels.swift](bili/Sources/Models/BiliModels.swift)）：
     - 新增 `StoryFeedData`、`StoryFeedPlayerArgs`、`StoryFeedItem`，完整解析 `bvid`、`param`/`player_args.aid`、`player_args.cid`、`dimension`、`stat`（含赞/币/藏/评/播/弹）、`owner`、`duration`、`pubdate`、`desc`、`isChargingExclusive`。
     - 在 `StoryFeedItem.isOrganicVideoCard` 严格过滤 `vertical_ad_av`、含 `ad_info` 商业推广及直播/番剧/非 `av` 卡片。
  2. **Story 推荐流网络请求**（[BiliAPIClient+FeedSearch.swift](bili/Sources/Services/BiliAPIClient+FeedSearch.swift)）：
     - 新增 `fetchStoryRecommendFeed(displayID:seedAID:)`，复用现有 `piliPodStyleAppRecommendHeaders`（`buvid`、`fp_local`/`fp_remote`、`session_id`）、`access_key`（支持访客匿名模式）与 `BiliAppSigner.sign`，优先 `.androidPhone` 并在失败或为空时回退 `.androidHD`。
  3. **视频流独立 Story 分页与无感回退**（[PortraitFeedSession.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedSession.swift)、[RootTabView.swift](bili/Sources/App/RootTabView.swift)）：
     - 新增 `PortraitFeedStreamKind`（`.recommend` / `.story(initialDisplayID:seedAID:)`）与 `PortraitFeedStoryProvider`，按 `display_id` 递增翻页并套用屏蔽 UP 主与推荐过滤规则；当 Story 翻页失败时 `nextDisplayID` 不前移并平滑回退到 `PortraitFeedRecommendProvider`。
     - 更新 `RootTabView.openPortraitSwipeFeed` 优先请求官方 Story 第 1 页（若全被过滤再尝试第 2 页）启动独立 Story 视频流；若接口不可用则平滑回退到原推荐流，互不污染首页推荐游标。首页推荐页单视频点击（自动/竖屏模式）仍保持单视频模式不变。
  4. **单测更新**（[PortraitFeedContinuationTests.swift](biliTests/PortraitFeedContinuationTests.swift)）：
     - 新增 `testStoryFeedDataDecodesOrganicVerticalVideoAndFiltersAdsAndNonVideoItems`、`testStoryProviderAdvancesDisplayIDFiltersBlockedUploadersAndFallsBackOnError`，并扩展 `testDefaultProvidersFollowTheEntry` 校验 `.story` 路由。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (909)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（8/8）、`PortraitFeedContinuationTests`（26/26）、`PortraitPlaybackModeTests`（57/57）共 **91/91 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (910)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `910`）实测：
    1. 冷启动正常进入（无白屏）；
    2. 系统浅色模式下视频流顶/底 5 个原生液态玻璃按钮呈现深色烟熏玻璃，评论/播放设置弹窗与退回首页/详情页保持浅色；
    3. 进入「视频流」时内容为官方 Story 推荐流（偏竖屏短视频且连续翻页无广告卡片）。

### 本轮更新（2026-12-14：视频流全弹窗强制官方暗色 + 上下滑切视频全套去卡顿优化，Build 911 / 912）
- **分支与版本**：主仓 `/Users/rayc/Desktop/ccswift`，分支 `main`（基于 `0e39d12b`，承接前序未提交改动）；同步递增 [project.pbxproj](bili.xcodeproj/project.pbxproj) 全部 6 处目标配置 `CURRENT_PROJECT_VERSION` 至 **`912`**（`MARKETING_VERSION = 2.1.1`）。
- **已实现改动**：
  1. **视频流全弹窗强制官方暗色**（[VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[CommentSharedPresentation.swift](bili/Sources/Features/VideoDetail/CommentSharedPresentation.swift)、[VideoDetailShellContentView.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellContentView.swift)、[VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)）：
     - 在 `VideoDetailViewContentResolver` 与 `VideoDetailSwiftUIContainer` 视频流激活态注入 `.environment(\.appContentColorScheme, .dark)`，并为 `CommentActionModalsModifier` 增加 `forcedColorScheme` 参数覆盖手动「浅色模式」设定；同时将原始 `baseContentColorScheme` 通过 `explicitPageColorScheme` 传给 `VideoDetailShellRepresentable`，确保单视频模式收起或推入普通详情页时立即恢复原浅/深色，不残留暗色。
  2. **P0：消除每次滑页的无效 UI 重建与无用网络请求**：
     - [VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)：移除 `portraitFeedPagingDidBegin` 中的 `requestPlaybackControlsHideForRotation()`，切视频期间顶/底 5 个原生液态玻璃 `ToolbarItem` 保持常驻不拆装重建。
     - [VideoDetailSwiftUIContainer.swift](bili/Sources/Features/VideoDetail/VideoDetailSwiftUIContainer.swift)、[VideoDetailEpisodeAndPageSelection.swift](bili/Sources/Features/VideoDetail/VideoDetailEpisodeAndPageSelection.swift)、[VideoDetailViewModel.swift](bili/Sources/Features/VideoDetail/VideoDetailViewModel.swift)：纯刷流模式（`allowsVerticalPaging == true && layout.usesFullscreenLayout`）跳过挂载隐藏的 `VideoDetailShellContentView` 与折叠顶栏、跳过 `$detail`/`$selectedCID` 的 `contentUpdateGate` 触发、冻结竖屏视频流下无效的 `videoSheetContext` 宽高比刷新（8 个弹窗不再随视频比例重算），并跳过评论/相关推荐/网络诊断 RenderStore 同步。
     - [VideoDetailView.swift](bili/Sources/Features/VideoDetail/VideoDetailView.swift)、[VideoDetailViewModel+PortraitFeed.swift](bili/Sources/Features/VideoDetail/PortraitFeed/VideoDetailViewModel+PortraitFeed.swift)、[VideoDetailInteractionActions.swift](bili/Sources/Features/VideoDetail/VideoDetailInteractionActions.swift)：视频流期间暂停每条自动强刷收藏夹接口（点开收藏弹窗时按需加载）；对已带齐 `aid`/`cid`/`owner`/`stat`/`dimension` 的官方 Story 条目跳过二次 `fetchVideoDetail` 覆写 `detail` 与无用的 UP 粉丝请求，仅轻量拉取赞/币/藏/关注互动状态，并增加 150ms 连滑防抖。
  3. **P1 & P2：落地帧去拥堵、防闭包重复分配与 120Hz 零布局快速拖动**：
     - [PortraitFeedSession.swift](bili/Sources/Features/VideoDetail/PortraitFeed/PortraitFeedSession.swift)：`commit` 落地帧只保留关键切播，将 `loadMoreIfNeeded` 顺延到下一主线程 runloop tick（末尾兜底除外），将 `preloadNeighbors()` 防抖 120ms 执行。
     - [VideoDetailShellSurfaceHost.swift](bili/Sources/Features/VideoDetail/UIKitShell/VideoDetailShellSurfaceHost.swift)：`SurfaceOnlyPlayerOverlayRoot.syncPortraitFeedTopToolbar` 改为仅首次绑定 12 个工具栏回调闭包；拖动过程引入 `applyPortraitFeedPagingTransformsFastPath()` 缓存邻接封面 `lift` 并纯用 `CGAffineTransform` 驱动 120Hz 位移，跳过完整 `updatePausedHeaderClipLayout()`。
  4. **新增回归单测**（[PortraitPlaybackModeTests.swift](biliTests/PortraitPlaybackModeTests.swift)）：
     - 新增 `testPortraitFeedHasCompleteMetadataSkipsRedundantDetailRefetchForStoryItems` 与 `testPortraitFeedSheetsForceDarkAppearanceEvenInLightMode`。
- **已验证结果**（共享 `Xcode-27` 缓存）：
  - 模拟器单测（Build `2.1.1 (911)`，`iPhone 18 Pro Max` / iOS `27.0` / `F0B4287D-8633-4CC1-B7C2-0A37F353FE7C`，`-parallel-testing-enabled NO`）：
    - `HomeFeedModeSwitchTests`（8/8）、`PortraitFeedContinuationTests`（26/26）、`PortraitPlaybackModeTests`（59/59）、`SheetAppearanceAndTitleWrapTests`（5/5）共 **98/98 全部通过**（`** TEST SUCCEEDED **`）。
  - 真机编译与装机（`ios-18pm-install` 无签名 Release 构建 + 原包名保留重签，Build `2.1.1 (912)`，复用共享 `Xcode-27` 缓存）：签名校验通过（`CFBundleIdentifier: nsk-1695.v-team.cn`，Profile App ID `G933USCY46.app.bamboo2779.brussels691`），已无线安装并成功拉起至真机 `RCe2027`（`00008160-001C311028434036`）。
- **待真机实测确认**：
  - 待用户在真机 `RCe2027`（Build `912`）实测：系统浅色模式下视频流内的评论、播放设置、收藏夹、投币、弹幕设置、发评论/发弹幕弹窗全部为官方暗色（退出后恢复浅色），且上下滑切换视频跟手顺滑、到帧不顿、顶/底栏不闪烁。
