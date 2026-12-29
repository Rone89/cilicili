import AVFoundation
import CoreText
import OSLog
import UIKit
import os

extension DanmakuSynchronizedLayerView {
    // MARK: - Smart Person Mask (Cloud 15Hz / On-Device Vision 10Hz)
    func syncSmartMaskConfiguration() {
        guard clockMode == .avPlayer, let configuration, configuration.isEnabled,
            configuration.hasPresentedPlayback, configuration.settings.danmakuKit.enablesSmartMask
        else {
            maskLoader.configure(maskInfo: nil)
            detachSmartMaskLayer()
            return
        }
        maskLoader.configure(maskInfo: configuration.danmakuMaskInfo)
    }
    var resolvedSmartMaskMode: ActiveSmartMaskMode {
        guard clockMode == .avPlayer, isRenderingActive, activeTimelineLayer != nil, let configuration else {
            return .disabled
        }
        guard configuration.settings.danmakuKit.enablesSmartMask else { return .disabled }
        guard !activeEntries.isEmpty else { return .disabled }
        let environment = PlaybackEnvironment.current
        guard !environment.isThermallyConstrained, !environment.isLowPowerModeEnabled else { return .disabled }
        if configuration.danmakuMaskInfo?.normalizedURL != nil, !maskLoader.hasFailedPermanently {
            return .cloud
        }
        return .disabled
    }
    func updateSmartMaskActivity() {
        let mode = resolvedSmartMaskMode
        let modeChanged = mode != lastAppliedMaskMode
        if modeChanged {
            lastAppliedMaskFramePTS = nil
            lastAppliedMaskMode = mode
        }
        guard mode != .disabled else {
            detachSmartMaskLayer()
            return
        }
        if clockMode == .avPlayer, let player = playbackPlayer { syncPlayerSchedulerActivity(for: player) }
        syncSmartMaskSegmentsIfNeeded()
    }
    func refreshSmartMaskFrameIfNeeded() {
        syncSmartMaskSegmentsIfNeeded()
    }
    private func ensureSmartMaskLayers() -> (host: CALayer, shape: CAShapeLayer, bitmap: CALayer) {
        if let existingHost = maskHostLayer, let existingShape = maskShapeLayer, let existingBitmap = maskBitmapLayer {
            return (existingHost, existingShape, existingBitmap)
        }
        let nullActions: [String: CAAction] = [
            "bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "transform": NSNull(),
            "affineTransform": NSNull(), "path": NSNull(), "contents": NSNull(),
            "hidden": NSNull(), "mask": NSNull(),
        ]
        let newHost = CALayer()
        newHost.actions = nullActions
        var bars: [CALayer] = []
        for _ in 0..<4 {
            let bar = CALayer()
            bar.actions = nullActions
            bar.backgroundColor = UIColor.black.cgColor
            newHost.addSublayer(bar)
            bars.append(bar)
        }
        let newShape = CAShapeLayer()
        newShape.actions = nullActions
        newShape.anchorPoint = .zero
        newShape.fillColor = UIColor.black.cgColor
        newShape.fillRule = .evenOdd
        newHost.addSublayer(newShape)

        let newBitmap = CALayer()
        newBitmap.actions = nullActions
        newBitmap.contentsGravity = .resize
        newBitmap.minificationFilter = .linear
        newBitmap.magnificationFilter = .linear
        newHost.addSublayer(newBitmap)

        maskHostLayer = newHost
        maskOuterBars = bars
        maskShapeLayer = newShape
        maskBitmapLayer = newBitmap
        return (newHost, newShape, newBitmap)
    }
    private func updateSmartMaskGeometryLayout(
        host: CALayer, shape: CAShapeLayer, bitmap: CALayer,
        pictureRect: CGRect, vectorViewBox: CGSize?, usesBitmap: Bool
    ) {
        let maskContentsScale: CGFloat = 1
        host.contentsScale = maskContentsScale
        shape.contentsScale = maskContentsScale
        bitmap.contentsScale = maskContentsScale
        host.frame = bounds
        if maskOuterBars.count == 4 {
            maskOuterBars[0].frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(0, pictureRect.minY))
            maskOuterBars[1].frame = CGRect(
                x: 0, y: pictureRect.maxY, width: bounds.width, height: max(0, bounds.height - pictureRect.maxY))
            maskOuterBars[2].frame = CGRect(
                x: 0, y: pictureRect.minY, width: max(0, pictureRect.minX), height: pictureRect.height)
            maskOuterBars[3].frame = CGRect(
                x: pictureRect.maxX, y: pictureRect.minY, width: max(0, bounds.width - pictureRect.maxX),
                height: pictureRect.height)
        }
        if usesBitmap {
            if !shape.isHidden { shape.isHidden = true }
            if bitmap.isHidden { bitmap.isHidden = false }
            bitmap.frame = pictureRect
        } else if let viewBox = vectorViewBox {
            if !bitmap.isHidden { bitmap.isHidden = true }
            if shape.isHidden { shape.isHidden = false }
            let cw = max(viewBox.width, 1)
            let ch = max(viewBox.height, 1)
            shape.setAffineTransform(.identity)
            shape.bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
            shape.position = pictureRect.origin
            shape.setAffineTransform(
                CGAffineTransform(scaleX: pictureRect.width / cw, y: pictureRect.height / ch))
        }
    }
    func syncSmartMaskSegmentsIfNeeded(at explicitTime: TimeInterval? = nil) {
        let workStart = DanmakuStabilityInspector.beginMainThreadWorkSample()
        defer { DanmakuStabilityInspector.endMainThreadWorkSample(workStart) }
        guard resolvedSmartMaskMode == .cloud, let containerLayer, bounds.width > 0, bounds.height > 0 else {
            detachSmartMaskLayer()
            return
        }
        let now = explicitTime ?? resolvedPlaybackTime()
        let prepared = maskLoader.prepareSegments(around: now)
        guard !prepared.isEmpty else { return }
        let currentAspect = configuration?.videoAspectRatio
        let currentPictureRect = configuration?.pictureFrameOverride
        let layoutGeometryChanged = lastAppliedMaskBounds != bounds
            || lastAppliedMaskAspectRatio != currentAspect
            || lastAppliedMaskPictureRect != currentPictureRect
        let attachmentMatches = lastAppliedMaskWasAllOpaque
            ? (containerLayer.mask == nil)
            : (maskHostLayer != nil && containerLayer.mask === maskHostLayer)
        if lastAppliedMaskSegmentsVersion == prepared.version && !layoutGeometryChanged && attachmentMatches {
            return
        }
        let snapshot = maskLoader.loadedSegmentsSnapshot(around: now, segIdx: prepared.segIdx)
        guard !snapshot.segments.isEmpty else { return }
        if snapshot.segments.values.allSatisfy(\.isAllFullOpaque) {
            detachSmartMaskLayer()
            lastAppliedMaskSegmentsVersion = snapshot.version
            lastAppliedMaskWasAllOpaque = true
            lastAppliedMaskBounds = bounds
            lastAppliedMaskAspectRatio = currentAspect
            lastAppliedMaskPictureRect = currentPictureRect
            return
        }
        let (host, shape, bitmap) = ensureSmartMaskLayers()
        let pictureRect = currentPictureRect
            ?? DanmakuVideoViewport.aspectFit(in: bounds, aspectRatio: currentAspect)
        let usesBitmap = snapshot.segments.values.first?.isBitmapSegment ?? false
        let vectorViewBox = snapshot.segments.values.compactMap(\.vectorViewBox).first
        let nextIndices = Set(snapshot.segments.keys)
        let segmentsChanged = nextIndices != installedSmartMaskSegmentIndices
        let geometryChanged = layoutGeometryChanged
            || activeSmartMaskVectorViewBox != vectorViewBox
            || activeSmartMaskUsesBitmap != usesBitmap
        let attachmentChanged = containerLayer.mask !== host
        guard segmentsChanged || geometryChanged || attachmentChanged else {
            lastAppliedMaskSegmentsVersion = snapshot.version
            lastAppliedMaskWasAllOpaque = false
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if segmentsChanged {
            for oldIndex in installedSmartMaskSegmentIndices where snapshot.segments[oldIndex] == nil {
                let key = Self.smartMaskAnimationKey(for: oldIndex)
                shape.removeAnimation(forKey: key)
                bitmap.removeAnimation(forKey: key)
            }
            for (index, segment) in snapshot.segments where !installedSmartMaskSegmentIndices.contains(index) {
                guard let timing = DanmakuMaskKeyframePolicy.timing(
                    startSeconds: segment.startSeconds,
                    endSeconds: segment.endSeconds,
                    frameTimestamps: segment.frames.map(\.ptsSeconds))
                else { continue }
                let key = Self.smartMaskAnimationKey(for: index)
                if segment.isBitmapSegment {
                    let images: [CGImage] = segment.frames.compactMap { frame in
                        if case .bitmap(let image, _, _) = frame.content { return image }
                        return nil
                    }
                    guard images.count == segment.frames.count else { continue }
                    let anim = CAKeyframeAnimation(keyPath: "contents")
                    anim.values = images
                    anim.keyTimes = timing.keyTimes.map { NSNumber(value: $0) }
                    anim.calculationMode = .discrete
                    anim.beginTime = timing.beginTime
                    anim.duration = timing.duration
                    anim.fillMode = .removed
                    anim.isRemovedOnCompletion = false
                    bitmap.add(anim, forKey: key)
                } else {
                    let paths: [CGPath] = segment.frames.compactMap { frame in
                        if case .vector(let path, let vb, let isOpaque) = frame.content {
                            return isOpaque ? CGPath(rect: CGRect(origin: .zero, size: vb), transform: nil) : path
                        }
                        return nil
                    }
                    guard paths.count == segment.frames.count else { continue }
                    let anim = CAKeyframeAnimation(keyPath: "path")
                    anim.values = paths
                    anim.keyTimes = timing.keyTimes.map { NSNumber(value: $0) }
                    anim.calculationMode = .discrete
                    anim.beginTime = timing.beginTime
                    anim.duration = timing.duration
                    anim.fillMode = .removed
                    anim.isRemovedOnCompletion = false
                    shape.add(anim, forKey: key)
                }
            }
            installedSmartMaskSegmentIndices = nextIndices
            let fallbackFrame = snapshot.currentFrame
                ?? snapshot.segments.values.min(by: { $0.index < $1.index })?.frames.first
            if let fallbackFrame {
                switch fallbackFrame.content {
                case .vector(let path, let vb, let isOpaque):
                    shape.path = isOpaque ? CGPath(rect: CGRect(origin: .zero, size: vb), transform: nil) : path
                    lastAppliedMaskFramePTS = fallbackFrame.ptsMilliseconds
                case .bitmap(let image, _, _):
                    bitmap.contents = image
                    lastAppliedMaskFramePTS = fallbackFrame.ptsMilliseconds
                }
            }
        }
        activeSmartMaskVectorViewBox = vectorViewBox
        activeSmartMaskUsesBitmap = usesBitmap
        updateSmartMaskGeometryLayout(
            host: host, shape: shape, bitmap: bitmap,
            pictureRect: pictureRect, vectorViewBox: vectorViewBox, usesBitmap: usesBitmap)
        if containerLayer.mask !== host { containerLayer.mask = host }
        CATransaction.commit()
        lastAppliedMaskSegmentsVersion = snapshot.version
        lastAppliedMaskWasAllOpaque = false
        lastAppliedMaskBounds = bounds
        lastAppliedMaskAspectRatio = currentAspect
        lastAppliedMaskPictureRect = currentPictureRect
    }
    private static func smartMaskAnimationKey(for segmentIndex: Int) -> String {
        "danmaku.mask.seg.\(segmentIndex)"
    }
    func applySmartMaskFrame(_ frame: DanmakuMaskDecodedFrame) {
        guard let containerLayer, bounds.width > 0, bounds.height > 0 else { return }
        if frame.isFullOpaque {
            detachSmartMaskLayer()
            lastAppliedMaskFramePTS = frame.ptsMilliseconds
            lastAppliedMaskBounds = bounds
            lastAppliedMaskAspectRatio = configuration?.videoAspectRatio
            lastAppliedMaskPictureRect = configuration?.pictureFrameOverride
            return
        }
        let (host, shape, bitmap) = ensureSmartMaskLayers()
        let pictureRect = configuration?.pictureFrameOverride
            ?? DanmakuVideoViewport.aspectFit(in: bounds, aspectRatio: configuration?.videoAspectRatio)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in installedSmartMaskSegmentIndices {
            let key = Self.smartMaskAnimationKey(for: index)
            shape.removeAnimation(forKey: key)
            bitmap.removeAnimation(forKey: key)
        }
        installedSmartMaskSegmentIndices.removeAll()
        lastAppliedMaskSegmentsVersion = nil
        lastAppliedMaskWasAllOpaque = false
        switch frame.content {
        case .vector(let path, let viewBox, _):
            activeSmartMaskVectorViewBox = viewBox
            activeSmartMaskUsesBitmap = false
            updateSmartMaskGeometryLayout(
                host: host, shape: shape, bitmap: bitmap,
                pictureRect: pictureRect, vectorViewBox: viewBox, usesBitmap: false)
            shape.path = path
        case .bitmap(let image, _, _):
            activeSmartMaskVectorViewBox = nil
            activeSmartMaskUsesBitmap = true
            updateSmartMaskGeometryLayout(
                host: host, shape: shape, bitmap: bitmap,
                pictureRect: pictureRect, vectorViewBox: nil, usesBitmap: true)
            bitmap.contents = image
        }
        if containerLayer.mask !== host { containerLayer.mask = host }
        CATransaction.commit()
        lastAppliedMaskFramePTS = frame.ptsMilliseconds
        lastAppliedMaskBounds = bounds
        lastAppliedMaskAspectRatio = configuration?.videoAspectRatio
        lastAppliedMaskPictureRect = configuration?.pictureFrameOverride
    }
    func detachSmartMaskLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskShapeLayer?.removeAllAnimations()
        maskBitmapLayer?.removeAllAnimations()
        maskShapeLayer?.path = nil
        maskBitmapLayer?.contents = nil
        if let containerLayer, containerLayer.mask != nil {
            containerLayer.mask = nil
        }
        CATransaction.commit()
        installedSmartMaskSegmentIndices.removeAll()
        lastAppliedMaskSegmentsVersion = nil
        lastAppliedMaskWasAllOpaque = false
        activeSmartMaskVectorViewBox = nil
        activeSmartMaskUsesBitmap = false
        lastAppliedMaskFramePTS = nil
        lastAppliedMaskBounds = .zero
        lastAppliedMaskPictureRect = nil
    }
    func resolveLayoutParameters(for configuration: DanmakuOverlayConfiguration) -> SyncLayoutParameters {
        let settings = configuration.settings.normalized
        let overrideFrame = configuration.contentFrameOverride.map { $0.intersection(bounds) }
            .flatMap { $0.isNull || $0.height < 1 ? nil : $0 }
        let contentFrame = overrideFrame ?? DanmakuVideoViewport.insetContentFrame(
            in: bounds, aspectRatio: configuration.videoAspectRatio, topInset: configuration.topInset,
            bottomInset: configuration.bottomInset, settings: settings.danmakuKit)
        let displayAreaFraction = CGFloat(settings.danmakuKit.displayArea.fraction)
        let font = DanmakuRenderPolicy.font(
            for: DanmakuItem(id: "probe", time: 0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "0"),
            viewportWidth: max(viewportWidth, 1), scale: settings.danmakuKit.fontScale, weight: .regular)
        let laneHeight = max(CGFloat(settings.danmakuKit.trackHeight), font.lineHeight + 8)
        let scrollLaneCount = max(1, Int((contentFrame.height * displayAreaFraction) / laneHeight))
        // A short portrait band can fit only one lane. Keep the classic two-lane minimum elsewhere.
        let preferredStaticCount = max(2, scrollLaneCount / 3)
        let staticCount = overrideFrame == nil ? preferredStaticCount : min(preferredStaticCount, scrollLaneCount)
        return SyncLayoutParameters(
            laneHeight: overrideFrame == nil ? laneHeight : min(laneHeight, contentFrame.height),
            scrollLaneCount: scrollLaneCount, staticLaneCount: staticCount,
            contentFrame: contentFrame, opacity: CGFloat(min(max(settings.danmakuKit.opacity, 0.25), 1)))
    }
    func reconcileActiveEntriesForFilterPolicyChange(
        configuration: DanmakuOverlayConfiguration, parameters: SyncLayoutParameters) {
        activeEntries = activeEntries.filter { entry in
            guard entry.item.isSelfSent || DanmakuRenderPolicy.supports(entry.item, settings: configuration.settings)
            else {
                recycleLayer(entry.layer)
                return false
            }
            return true
        }
        rebuildAllocatorFromActiveEntries(parameters: parameters)
        materializedAheadIds = Set(activeEntries.map(\.item.id))
        if isRenderingActive, activeTimelineLayer != nil {
            let now = resolvedPlaybackTime()
            positionCursor(at: now)
            scheduleItems(through: now + Self.schedulingLookAhead, currentTime: now)
        }
    }
    func rebuildAllocatorIfNeeded(parameters: SyncLayoutParameters) {
        laneAllocator = DanmakuSyncLaneAllocator(
            laneCount: parameters.scrollLaneCount, staticLaneCount: parameters.staticLaneCount)
    }
    func applyContainerOpacity(parameters: SyncLayoutParameters) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer?.opacity = Float(parameters.opacity)
        CATransaction.commit()
    }
    func resolvedPlaybackTime() -> Double {
        switch clockMode {
        case .avPlayer:
            if hasPlayerTimeAnchor && (playerClockIsPlaying || debugPlayerClockSnapshotProvider != nil) {
                return currentPlayerLogicalTime(at: CACurrentMediaTime())
            }
            return resolvedPlayerSnapshot().mediaTime
        case .standalone: return currentStandaloneLogicalTime(at: CACurrentMediaTime())
        }
    }
    func lowerBound(of time: Double) -> Int {
        var lower = 0
        var upper = sortedItems.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if sortedItems[middle].time < time { lower = middle + 1 } else { upper = middle }
        }
        return lower
    }
    nonisolated static func cacheKey(
        for item: DanmakuItem, viewportWidth: CGFloat, settings: DanmakuSettings, scale: CGFloat = 3,
        usesSingleStroke: Bool = false
    ) -> String {
        let widthBucket = viewportWidth > 640 ? 1 : 0
        let scaleBucket = Int((max(scale, 1) * 100).rounded())
        var base = String()
        base.reserveCapacity(item.text.utf8.count + (item.inlineEmotes.isEmpty ? 52 : 100))
        base.append(item.text)
        base.append("|")
        base.append(String(item.color))
        base.append("|")
        base.append(String(Int(item.fontSize)))
        base.append("|")
        base.append(String(item.mode))
        base.append("|")
        base.append(String(widthBucket))
        base.append("|")
        base.append(String(describing: settings.danmakuKit.fontWeight))
        base.append("|")
        base.append(String(Double(settings.danmakuKit.fontScale)))
        base.append("|s")
        base.append(String(scaleBucket))
        if usesSingleStroke { base.append("|ss1") }
        if item.colorful != 0 {
            base.append("|c")
            base.append(String(item.colorful))
        }
        if item.isSelfSent { base.append("|self") }
        if item.mergedCount > 1 {
            base.append("|x")
            base.append(String(item.mergedCount))
        }
        if !item.inlineEmotes.isEmpty {
            base.append("|")
            let sorted = item.inlineEmotes.sorted { $0.key < $1.key }
            for (index, entry) in sorted.enumerated() {
                if index > 0 { base.append(",") }
                base.append(entry.key)
                base.append("=")
                base.append(entry.value.url)
            }
        }
        return base
    }
    private func referencedEmoteURLs(for item: DanmakuItem) -> [URL] {
        guard !item.inlineEmotes.isEmpty else { return [] }
        var seen = Set<URL>()
        return item.inlineEmotes.compactMap { token, emote in
            guard !token.isEmpty, item.text.contains(token), let urlString = emote.displayURL,
                let url = URL(string: urlString), seen.insert(url).inserted else { return nil }
            return url
        }
    }
    private func emoteSnapshots(for urls: [URL]) -> (snapshots: [URL: DanmakuEmoteBitmap], missingURLs: [URL]) {
        var snapshots: [URL: DanmakuEmoteBitmap] = [:]
        var missingURLs: [URL] = []
        for url in urls {
            if let image = cachedEmoteImageProvider(url), let cgImage = image.cgImage {
                snapshots[url] = DanmakuEmoteBitmap(cgImage: cgImage, scale: image.scale)
            } else { missingURLs.append(url) }
        }
        return (snapshots, missingURLs)
    }
    func resolvedUsesSingleStroke(for configuration: DanmakuOverlayConfiguration) -> Bool {
        let env = PlaybackEnvironment.current
        return DanmakuGlyphRasterPolicy.usesSimplifiedSingleStroke(
            isPowerConstrained: env.isLowPowerModeEnabled || env.isThermallyConstrained,
            isLoadShedding: isEffectiveLoadShedding(for: configuration))
    }
    func cachedText(for item: DanmakuItem, configuration: DanmakuOverlayConfiguration) -> DanmakuSyncCachedText
    {
        let settings = configuration.settings.normalized
        let width = max(viewportWidth, 1)
        let usesSingleStroke = resolvedUsesSingleStroke(for: configuration)
        let key = Self.cacheKey(
            for: item, viewportWidth: width, settings: settings, scale: resolvedDisplayScale,
            usesSingleStroke: usesSingleStroke)
        if let cached = textCache.object(forKey: key) {
            if cached.missingEmoteURLs.isEmpty { return cached }
            if !cached.missingEmoteURLs.contains(where: { cachedEmoteImageProvider($0) != nil }) {
                requestEmoteImages(Array(cached.missingEmoteURLs))
                return cached
            }
            textCache.removeObject(forKey: key)
        }
        let nsKey: NSString? = item.inlineEmotes.isEmpty ? (key as NSString) : nil
        if let nsKey,
            let shared = DanmakuSharedTextGlyphCache.object(forKey: nsKey)
        {
            let sharedCost = shared.image.bytesPerRow * shared.image.height
            if sharedCost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
                textCache.setObject(shared, forKey: key, cost: sharedCost)
            }
            return shared
        }
        debugSynchronousTextRasterizationCount += 1
        let snapshots = emoteSnapshots(for: referencedEmoteURLs(for: item)).snapshots
        let built = Self.buildTextGlyph(item: item, viewportWidth: width, fontWeight: settings.danmakuKit.fontWeight,
            fontScale: settings.danmakuKit.fontScale, scale: resolvedDisplayScale, cachedEmotes: snapshots,
            usesSingleStroke: usesSingleStroke,
            placeholderProvider: { BiliEmoteImageStore.shared.placeholderImage(size: $0) })
        let result = built.cached
        let cost = result.image.bytesPerRow * result.image.height
        if cost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
            textCache.setObject(result, forKey: key, cost: cost)
            if let nsKey {
                DanmakuSharedTextGlyphCache.setObject(result, forKey: nsKey, cost: cost)
            }
        }
        if !built.missingImageURLs.isEmpty {
            for url in built.missingImageURLs { incompleteCacheKeysByURL[url, default: []].insert(key) }
            requestEmoteImages(built.missingImageURLs)
        }
        return result
    }
    private func finishPrewarmTask(id: UUID, keys: [String]) {
        activePrewarmTasks.removeValue(forKey: id)
        for key in keys { inFlightPrewarmKeys.remove(key) }
        drainPendingPrewarmBatchesIfPossible()
    }
    private func drainPendingPrewarmBatchesIfPossible() {
        while activePrewarmTasks.count < Self.maximumConcurrentPrewarmTasks, !pendingPrewarmBatches.isEmpty {
            let next = pendingPrewarmBatches.removeFirst()
            launchPrewarmBatch(next.jobs, priority: next.priority)
        }
    }
    private func dispatchPrewarmBatch(_ jobs: [DanmakuPrewarmRawJob], priority: TaskPriority) {
        let queuedKeys = jobs.map(\.key)
        for key in queuedKeys { inFlightPrewarmKeys.insert(key) }
        debugDispatchedPrewarmBatchCount &+= 1
        if activePrewarmTasks.count >= Self.maximumConcurrentPrewarmTasks {
            if priority == .userInitiated {
                pendingPrewarmBatches.insert((jobs: jobs, priority: priority), at: 0)
            } else {
                pendingPrewarmBatches.append((jobs: jobs, priority: priority))
            }
            while pendingPrewarmBatches.count > Self.maximumPendingPrewarmBatches {
                let dropped = pendingPrewarmBatches.removeLast()
                for job in dropped.jobs { inFlightPrewarmKeys.remove(job.key) }
            }
            return
        }
        launchPrewarmBatch(jobs, priority: priority)
    }
    private func launchPrewarmBatch(_ jobs: [DanmakuPrewarmRawJob], priority: TaskPriority) {
        let queuedKeys = jobs.map(\.key)
        let taskID = UUID()
        let cache = textCache
        let countLock = backgroundPrewarmCountLock
        let abortLock = prewarmAbortedExpiredCountLock
        let gate = prewarmClockGate
        let capturedGen = gate.currentGeneration()
        activePrewarmTasks[taskID] = Task.detached(priority: priority) { [weak self] in
            for job in jobs {
                if Task.isCancelled || !gate.isCurrent(capturedGen) { break }
                guard gate.shouldRasterize(generation: capturedGen, itemTime: job.item.time) else {
                    abortLock.withLock { $0 += 1 }
                    continue
                }
                if cache.object(forKey: job.key) != nil { continue }
                guard let built = Self.buildTextGlyphIfNeeded(
                    item: job.item, viewportWidth: job.viewportWidth, fontWeight: job.fontWeight,
                    fontScale: job.fontScale, scale: job.scale, cachedEmotes: job.emotes,
                    usesSingleStroke: job.usesSingleStroke,
                    shouldContinue: { !Task.isCancelled && gate.shouldRasterize(generation: capturedGen, itemTime: job.item.time) })
                else {
                    abortLock.withLock { $0 += 1 }
                    if !gate.isCurrent(capturedGen) { break }
                    continue
                }
                let cost = built.cached.image.bytesPerRow * built.cached.image.height
                countLock.withLock { $0 += 1 }
                if cost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
                    cache.setObject(built.cached, forKey: job.key, cost: cost)
                    if job.item.inlineEmotes.isEmpty {
                        DanmakuSharedTextGlyphCache.setObject(built.cached, forKey: job.key as NSString, cost: cost)
                    }
                }
            }
            await MainActor.run { [weak self] in
                self?.finishPrewarmTask(id: taskID, keys: queuedKeys)
            }
        }
    }
    func isTextCached(for item: DanmakuItem, settings: DanmakuSettings, usesSingleStroke: Bool = false) -> Bool {
        let key = Self.cacheKey(
            for: item, viewportWidth: max(viewportWidth, 1), settings: settings, scale: resolvedDisplayScale,
            usesSingleStroke: usesSingleStroke)
        if textCache.object(forKey: key) != nil { return true }
        return item.inlineEmotes.isEmpty && DanmakuSharedTextGlyphCache.object(forKey: key as NSString) != nil
    }
    func prewarmUrgentImminentItems(
        startingAt startIndex: Int, currentTime: Double, through horizon: Double,
        configuration: DanmakuOverlayConfiguration
    ) {
        let actionableFloor = lowerBound(of: max(0, currentTime - 0.35))
        var index = max(0, startIndex, actionableFloor)
        guard index < sortedItems.count else { return }
        let settings = configuration.settings.normalized
        let width = max(viewportWidth, 1)
        let scale = resolvedDisplayScale
        let usesSingleStroke = resolvedUsesSingleStroke(for: configuration)
        let nowClock = ContinuousClock.now
        var jobs: [DanmakuPrewarmRawJob] = []
        var emoteURLsToPrefetch: [URL] = []
        var seenPrefetchURLs = Set<URL>()
        var seenKeys = Set<String>()
        while index < sortedItems.count, sortedItems[index].time <= horizon,
            jobs.count < Self.maximumUrgentBackfillPrewarmCount
        {
            let item = sortedItems[index]
            index += 1
            guard !materializedAheadIds.contains(item.id),
                DanmakuRenderPolicy.supports(item, settings: settings)
            else { continue }
            let key = Self.cacheKey(
                for: item, viewportWidth: width, settings: settings, scale: scale,
                usesSingleStroke: usesSingleStroke)
            guard !inFlightPrewarmKeys.contains(key), seenKeys.insert(key).inserted else { continue }
            if textCache.object(forKey: key) != nil { continue }
            if item.inlineEmotes.isEmpty,
                let shared = DanmakuSharedTextGlyphCache.object(forKey: key as NSString)
            {
                let sharedCost = shared.image.bytesPerRow * shared.image.height
                if sharedCost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
                    textCache.setObject(shared, forKey: key, cost: sharedCost)
                }
                continue
            }
            let lookup = emoteSnapshots(for: referencedEmoteURLs(for: item))
            if !lookup.missingURLs.isEmpty {
                var shouldDefer = false
                for url in lookup.missingURLs where !(failedEmoteCooldownByURL[url].map { $0 > nowClock } ?? false) {
                    shouldDefer = true
                    if seenPrefetchURLs.insert(url).inserted { emoteURLsToPrefetch.append(url) }
                }
                if shouldDefer { continue }
            }
            jobs.append(DanmakuPrewarmRawJob(
                key: key, item: item, viewportWidth: width, fontWeight: settings.danmakuKit.fontWeight,
                fontScale: settings.danmakuKit.fontScale, scale: scale,
                usesSingleStroke: usesSingleStroke, emotes: lookup.snapshots))
        }
        if !emoteURLsToPrefetch.isEmpty { requestEmoteImages(emoteURLsToPrefetch) }
        guard !jobs.isEmpty else { return }
        dispatchPrewarmBatch(jobs, priority: .userInitiated)
    }
    func prewarmUpcomingTextCache(
        after startHorizon: Double, through endHorizon: Double, currentTime: Double? = nil,
        configuration: DanmakuOverlayConfiguration, maximumActiveCount: Int? = nil) {
        guard endHorizon > startHorizon, !sortedItems.isEmpty else { return }
        let settings = configuration.settings.normalized
        let width = max(viewportWidth, 1)
        let scale = resolvedDisplayScale
        let usesSingleStroke = resolvedUsesSingleStroke(for: configuration)
        var hasher = Hasher()
        hasher.combine(width)
        hasher.combine(scale)
        hasher.combine(settings.danmakuKit.fontWeight)
        hasher.combine(settings.danmakuKit.fontScale)
        hasher.combine(usesSingleStroke)
        let signature = hasher.finalize()
        let effectiveStart = (lastPrewarmSignature == signature ? lastPrewarmedHorizon : nil)
            .map { max(startHorizon, $0) } ?? startHorizon
        guard endHorizon > effectiveStart else { return }

        let resolvedCurrentTime = currentTime ?? startHorizon
        let resolvedMaxActive = maximumActiveCount ?? DanmakuRenderPolicy.maximumActiveCount(
            width: width, settings: settings, rate: configuration.playbackRate,
            loadShedding: configuration.isLoadShedding)
        let prewarmWindowBudget = min(
            max(resolvedMaxActive + 24, Self.maximumPrewarmWindowItemsFloor),
            Self.maximumPrewarmWindowItemsCeiling)
        var upcomingAccountedCount = 0
        var scanIndex = max(cursor, lowerBound(of: max(0, resolvedCurrentTime)))
        while scanIndex < sortedItems.count, sortedItems[scanIndex].time < effectiveStart,
            upcomingAccountedCount < prewarmWindowBudget
        {
            let upcomingItem = sortedItems[scanIndex]
            scanIndex += 1
            if DanmakuRenderPolicy.supports(upcomingItem, settings: settings) {
                upcomingAccountedCount += 1
            }
        }
        guard upcomingAccountedCount < prewarmWindowBudget else { return }

        let nowClock = ContinuousClock.now
        var index = lowerBound(of: effectiveStart)
        var jobs: [DanmakuPrewarmRawJob] = []
        var emoteURLsToPrefetch: [URL] = []
        var seenPrefetchURLs = Set<URL>()
        var seenKeys = Set<String>()
        var lastVisitedTime = effectiveStart
        var earliestDeferredTime: Double?
        var reachedWindowBudget = false
        while index < sortedItems.count, sortedItems[index].time <= endHorizon,
            jobs.count < Self.maximumPrewarmItemsPerPass
        {
            if upcomingAccountedCount >= prewarmWindowBudget {
                reachedWindowBudget = true
                break
            }
            let item = sortedItems[index]
            lastVisitedTime = item.time
            index += 1
            guard DanmakuRenderPolicy.supports(item, settings: settings) else { continue }
            upcomingAccountedCount += 1
            let key = Self.cacheKey(
                for: item, viewportWidth: width, settings: settings, scale: scale,
                usesSingleStroke: usesSingleStroke)
            if inFlightPrewarmKeys.contains(key) {
                if textCache.object(forKey: key) == nil {
                    earliestDeferredTime = min(earliestDeferredTime ?? item.time, item.time)
                }
                continue
            }
            guard seenKeys.insert(key).inserted else { continue }
            if textCache.object(forKey: key) != nil { continue }
            if item.inlineEmotes.isEmpty,
                let shared = DanmakuSharedTextGlyphCache.object(forKey: key as NSString)
            {
                let sharedCost = shared.image.bytesPerRow * shared.image.height
                if sharedCost <= DanmakuGlyphRasterPolicy.maxCacheableSingleGlyphBytes {
                    textCache.setObject(shared, forKey: key, cost: sharedCost)
                }
                continue
            }
            let lookup = emoteSnapshots(for: referencedEmoteURLs(for: item))
            if !lookup.missingURLs.isEmpty {
                var shouldDeferPlaceholderPrewarm = false
                for url in lookup.missingURLs where !(failedEmoteCooldownByURL[url].map { $0 > nowClock } ?? false) {
                    shouldDeferPlaceholderPrewarm = true
                    if seenPrefetchURLs.insert(url).inserted { emoteURLsToPrefetch.append(url) }
                }
                if shouldDeferPlaceholderPrewarm {
                    earliestDeferredTime = min(earliestDeferredTime ?? item.time, item.time)
                    continue
                }
            }
            jobs.append(DanmakuPrewarmRawJob(
                    key: key, item: item, viewportWidth: width, fontWeight: settings.danmakuKit.fontWeight,
                    fontScale: settings.danmakuKit.fontScale, scale: scale,
                    usesSingleStroke: usesSingleStroke, emotes: lookup.snapshots))
        }
        lastPrewarmSignature = signature
        let rawHorizon = (jobs.count < Self.maximumPrewarmItemsPerPass && !reachedWindowBudget)
            ? endHorizon : lastVisitedTime
        lastPrewarmedHorizon = earliestDeferredTime.map { min(rawHorizon, $0) } ?? rawHorizon
        if !emoteURLsToPrefetch.isEmpty { requestEmoteImages(emoteURLsToPrefetch) }
        guard !jobs.isEmpty else { return }
        if let firstJobTime = jobs.first?.item.time,
            firstJobTime - resolvedCurrentTime > Self.prewarmCoalesceLeadThreshold,
            jobs.count < Self.minimumCoalescedPrewarmBatchCount
        {
            lastPrewarmedHorizon = earliestDeferredTime.map { min($0, firstJobTime) } ?? firstJobTime
            return
        }
        dispatchPrewarmBatch(jobs, priority: .utility)
    }
    private func requestEmoteImages(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let now = ContinuousClock.now
        for url in urls where activeEmoteLoadTasks[url] == nil {
            if let retryAfter = failedEmoteCooldownByURL[url], retryAfter > now { continue }
            if cachedEmoteImageProvider(url) != nil { continue }
            let loader = loadEmoteImageHandler
            activeEmoteLoadTasks[url] = Task { [weak self] in
                let loaded = await loader(url)
                await MainActor.run { [weak self] in self?.handleEmoteImageLoaded(for: url, image: loaded) }
            }
        }
    }
    private func handleEmoteImageLoaded(for url: URL, image: UIImage?) {
        activeEmoteLoadTasks[url] = nil
        lastPrewarmedHorizon = nil
        let dependentKeys = incompleteCacheKeysByURL.removeValue(forKey: url) ?? []
        guard image != nil else {
            failedEmoteCooldownByURL[url] = ContinuousClock.now + Self.emoteRetryCooldown
            if isRenderingActive, let configuration {
                let now = lastObservedPlaybackTime ?? resolvedPlaybackTime()
                prewarmUpcomingTextCache(after: now, through: now + Self.prewarmLookAhead, configuration: configuration)
            }
            return }
        failedEmoteCooldownByURL.removeValue(forKey: url)
        for key in dependentKeys { textCache.removeObject(forKey: key) }
        if let configuration, !activeEntries.isEmpty {
            var didBeginTransaction = false
            for index in activeEntries.indices where activeEntries[index].missingEmoteURLs.contains(url) {
                let updated = cachedText(for: activeEntries[index].item, configuration: configuration)
                activeEntries[index].missingEmoteURLs = updated.missingEmoteURLs
                if !didBeginTransaction {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    didBeginTransaction = true
                }
                activeEntries[index].layer.configure(
                    image: updated.image, size: updated.size, contentsScale: updated.contentsScale)
            }
            if didBeginTransaction { CATransaction.commit() }
        }
        if isRenderingActive, let configuration {
            let now = lastObservedPlaybackTime ?? resolvedPlaybackTime()
            prewarmUpcomingTextCache(after: now, through: now + Self.prewarmLookAhead, configuration: configuration)
        }
    }
    func cancelEmoteLoads() {
        for task in activeEmoteLoadTasks.values { task.cancel() }
        activeEmoteLoadTasks.removeAll()
    }
    private nonisolated static let sharedColorSpace: CGColorSpace =
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private nonisolated(unsafe) static let sharedVIPGradient: CGGradient? = {
        let gradientColors: [CGColor] = [
            UIColor(red: 1.0, green: 0.42, blue: 0.62, alpha: 1.0).cgColor,
            UIColor(red: 1.0, green: 0.60, blue: 0.38, alpha: 1.0).cgColor,
            UIColor(red: 1.0, green: 0.82, blue: 0.40, alpha: 1.0).cgColor,
        ]
        return CGGradient(colorsSpace: sharedColorSpace, colors: gradientColors as CFArray, locations: [0.0, 0.52, 1.0])
    }()
    nonisolated static func buildTextGlyph(
        item: DanmakuItem, viewportWidth: CGFloat, fontWeight: DanmakuFontWeightOption, fontScale: Double,
        scale: CGFloat, cachedEmotes: [URL: DanmakuEmoteBitmap], usesSingleStroke: Bool = false,
        placeholderProvider: ((CGFloat) -> UIImage)? = nil
    ) -> (cached: DanmakuSyncCachedText, missingImageURLs: [URL]) {
        if let result = buildTextGlyphIfNeeded(
            item: item, viewportWidth: viewportWidth, fontWeight: fontWeight, fontScale: fontScale,
            scale: scale, cachedEmotes: cachedEmotes, usesSingleStroke: usesSingleStroke,
            placeholderProvider: placeholderProvider, shouldContinue: nil)
        {
            return result
        }
        return (DanmakuSyncCachedText(
            image: cachedFallbackClearImage, size: CGSize(width: 1, height: 1),
            contentsScale: max(scale, 1), missingEmoteURLs: []), [])
    }
    fileprivate nonisolated static func buildTextGlyphIfNeeded(
        item: DanmakuItem, viewportWidth: CGFloat, fontWeight: DanmakuFontWeightOption, fontScale: Double,
        scale: CGFloat, cachedEmotes: [URL: DanmakuEmoteBitmap], usesSingleStroke: Bool = false,
        placeholderProvider: ((CGFloat) -> UIImage)? = nil,
        shouldContinue: (@Sendable () -> Bool)? = nil
    ) -> (cached: DanmakuSyncCachedText, missingImageURLs: [URL])? {
        if let shouldContinue, !shouldContinue() { return nil }
        let resolvedWidth = max(viewportWidth, 1)
        let font = DanmakuRenderPolicy.font(
            for: item, viewportWidth: resolvedWidth, scale: fontScale, weight: fontWeight)
        let color = UIColor(
            red: CGFloat((item.color >> 16) & 0xFF) / 255, green: CGFloat((item.color >> 8) & 0xFF) / 255,
            blue: CGFloat(item.color & 0xFF) / 255, alpha: 1)
        if item.inlineEmotes.isEmpty {
            let plainHorizontalPadding: CGFloat = item.isSelfSent ? 16 : 6
            let plainVerticalPadding: CGFloat = item.isSelfSent ? 10 : 6
            guard let cgImage = rasterizePlainTextCoreText(
                text: item.text, font: font, color: color, scale: scale,
                horizontalPadding: plainHorizontalPadding, verticalPadding: plainVerticalPadding,
                isVIPGradientColorful: item.isVIPGradientColorful, isSelfSent: item.isSelfSent,
                mergedCount: item.mergedCount, usesSingleStroke: usesSingleStroke,
                shouldContinue: shouldContinue)
            else { return nil }
            return (DanmakuSyncCachedText(
                image: cgImage.image, size: cgImage.size, contentsScale: cgImage.contentsScale,
                missingEmoteURLs: []), [])
        }
        let horizontalPadding: CGFloat = item.isSelfSent ? 16 : 12
        let verticalPadding: CGFloat = item.isSelfSent ? 8 : 6
        let textShadow = NSShadow()
        textShadow.shadowColor = UIColor.black.withAlphaComponent(0.86)
        textShadow.shadowOffset = CGSize(width: 1, height: 1)
        textShadow.shadowBlurRadius = 0
        let rendered = DanmakuEmoteAttributedTextRenderer.render(
            item.text, emotes: item.inlineEmotes, font: font, color: color, shadow: textShadow,
            cachedImageForURL: { cachedEmotes[$0]?.uiImage }, placeholderImageForSize: placeholderProvider)
        if let shouldContinue, !shouldContinue() { return nil }
        let composedAttributed: NSAttributedString
        if item.mergedCount > 1 {
            let mutable = NSMutableAttributedString(attributedString: rendered.attributedText)
            let badgeFont = UIFont.monospacedDigitSystemFont(ofSize: max(11, font.pointSize * 0.76), weight: .bold)
            let badgeColor: UIColor = (item.color & 0xFF_FF_FF) == 0xFF_FF_FF && !item.isVIPGradientColorful
                ? UIColor(red: 1.0, green: 0.88, blue: 0.42, alpha: 1.0) : color
            mutable.append(NSAttributedString(
                string: " ×\(item.mergedCount)",
                attributes: [
                    .font: badgeFont, .foregroundColor: badgeColor, .shadow: textShadow,
                    .baselineOffset: font.pointSize * 0.14,
                ]))
            composedAttributed = mutable
        } else {
            composedAttributed = rendered.attributedText
        }
        let textSize = composedAttributed.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
        let rawSize = CGSize(width: ceil(max(textSize.width, font.pointSize) + horizontalPadding),
            height: ceil(max(textSize.height, font.lineHeight) + verticalPadding))
        let canvas = DanmakuGlyphRasterPolicy.resolveCanvas(
            logicalWidth: rawSize.width, logicalHeight: rawSize.height, requestedScale: scale)
        if let shouldContinue, !shouldContinue() { return nil }
        let cgImage = rasterizeTextGlyph(attributedText: composedAttributed, size: canvas.logicalSize,
            scale: canvas.effectiveScale, isVIPGradientColorful: item.isVIPGradientColorful,
            isSelfSent: item.isSelfSent)
        return (DanmakuSyncCachedText(
                image: cgImage, size: canvas.logicalSize, contentsScale: canvas.effectiveScale,
                missingEmoteURLs: Set(rendered.missingImageURLs)),
            rendered.missingImageURLs)
    }
    nonisolated static func debugRasterizePlainTextForTesting(
        text: String, fontSize: CGFloat = 25, scale: CGFloat = 3, usesSingleStroke: Bool = false,
        shouldContinue: (@Sendable () -> Bool)? = nil
    ) -> (image: CGImage, size: CGSize, contentsScale: CGFloat)? {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        return rasterizePlainTextCoreText(
            text: text, font: font, color: .white, scale: scale,
            horizontalPadding: 6, verticalPadding: 6,
            isVIPGradientColorful: false, isSelfSent: false,
            mergedCount: 1, usesSingleStroke: usesSingleStroke,
            shouldContinue: shouldContinue)
    }
    private nonisolated static let fgColorFromContextKey = NSAttributedString.Key(
        kCTForegroundColorFromContextAttributeName as String)
    private nonisolated static let blackHaloOuterCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [0, 0, 0, 0.32]) ?? UIColor.black.withAlphaComponent(0.32).cgColor
    private nonisolated static let blackHaloInnerCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [0, 0, 0, 0.84]) ?? UIColor.black.withAlphaComponent(0.84).cgColor
    private nonisolated static let whiteHaloOuterCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1, 1, 1, 0.32]) ?? UIColor.white.withAlphaComponent(0.32).cgColor
    private nonisolated static let whiteHaloInnerCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1, 1, 1, 0.84]) ?? UIColor.white.withAlphaComponent(0.84).cgColor
    private nonisolated static let selfSentBorderCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1, 1, 1, 0.92]) ?? UIColor.white.withAlphaComponent(0.92).cgColor
    private nonisolated static let whiteFillCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1, 1, 1, 1]) ?? UIColor.white.cgColor
    private nonisolated static let goldBadgeFillCGColor: CGColor =
        CGColor(colorSpace: sharedColorSpace, components: [1.0, 0.88, 0.42, 1.0])
        ?? UIColor(red: 1.0, green: 0.88, blue: 0.42, alpha: 1.0).cgColor
    private nonisolated static let badgeFontCache = OSAllocatedUnfairLock(initialState: [Int: UIFont]())
    private nonisolated static func cachedBadgeFont(forPointSize pointSize: CGFloat) -> UIFont {
        let resolvedSize = max(11, pointSize * 0.76)
        let bucket = Int((resolvedSize * 10).rounded())
        return badgeFontCache.withLock { cache in
            if let existing = cache[bucket] { return existing }
            let font = UIFont.monospacedDigitSystemFont(ofSize: resolvedSize, weight: .bold)
            if cache.count >= 32 { cache.removeAll(keepingCapacity: true) }
            cache[bucket] = font
            return font
        }
    }
    private nonisolated static func rasterizePlainTextCoreText(
        text: String, font: UIFont, color: UIColor, scale: CGFloat,
        horizontalPadding: CGFloat, verticalPadding: CGFloat,
        isVIPGradientColorful: Bool, isSelfSent: Bool, mergedCount: Int = 1,
        usesSingleStroke: Bool = false, shouldContinue: (@Sendable () -> Bool)? = nil
    ) -> (image: CGImage, size: CGSize, contentsScale: CGFloat)? {
        let fgKey = fgColorFromContextKey
        let attributes: [NSAttributedString.Key: Any] = [.font: font, fgKey: true]
        let attributed: NSAttributedString
        let badgeStartUTF16: Int
        if mergedCount > 1 {
            let mutable = NSMutableAttributedString(string: text, attributes: attributes)
            badgeStartUTF16 = mutable.length
            let badgeFont = cachedBadgeFont(forPointSize: font.pointSize)
            mutable.append(NSAttributedString(
                string: " ×\(mergedCount)",
                attributes: [.font: badgeFont, fgKey: true, .baselineOffset: font.pointSize * 0.14]))
            attributed = mutable
        } else {
            badgeStartUTF16 = text.utf16.count
            attributed = NSAttributedString(string: text, attributes: attributes)
        }
        let line = CTLineCreateWithAttributedString(attributed)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        if let shouldContinue, !shouldContinue() { return nil }
        if ascent + descent <= 0 {
            ascent = font.ascender
            descent = -font.descender
        }
        let textHeight = max(ascent + descent, font.lineHeight)
        let canvas = DanmakuGlyphRasterPolicy.resolveCanvas(
            logicalWidth: max(lineWidth, font.pointSize) + horizontalPadding,
            logicalHeight: textHeight + verticalPadding,
            requestedScale: scale)
        let resolvedScale = canvas.effectiveScale
        let clampedSize = canvas.logicalSize
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let cgContext = CGContext(
            data: nil, width: canvas.pixelWidth, height: canvas.pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: sharedColorSpace, bitmapInfo: bitmapInfo)
        else {
            return (cachedFallbackClearImage, clampedSize, resolvedScale)
        }
        cgContext.scaleBy(x: resolvedScale, y: resolvedScale)
        cgContext.setAllowsAntialiasing(true)
        cgContext.setShouldAntialias(true)
        cgContext.setAllowsFontSmoothing(true)
        cgContext.setShouldSmoothFonts(true)
        cgContext.setAllowsFontSubpixelPositioning(true)
        cgContext.setShouldSubpixelPositionFonts(true)
        cgContext.setAllowsFontSubpixelQuantization(true)
        cgContext.setShouldSubpixelQuantizeFonts(true)
        if isSelfSent {
            let rect = CGRect(origin: .zero, size: clampedSize).insetBy(dx: 1.5, dy: 1.5)
            let borderPath = CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
            cgContext.saveGState()
            cgContext.setStrokeColor(selfSentBorderCGColor)
            cgContext.setLineWidth(1.25)
            cgContext.addPath(borderPath)
            cgContext.strokePath()
            cgContext.restoreGState()
        }
        let originX = ((horizontalPadding * 0.5) * resolvedScale).rounded() / resolvedScale
        let rawBaselineY = max((clampedSize.height - (ascent + descent)) * 0.5, 0) + descent
        let baselineY = (rawBaselineY * resolvedScale).rounded() / resolvedScale
        let outerStrokeWidth = min(max(font.pointSize * 0.145, 2.4), 3.4)
        let innerStrokeWidth = min(max(font.pointSize * 0.08, 1.3), 1.8)
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1
        let usesWhiteHalo: Bool
        if isVIPGradientColorful {
            usesWhiteHalo = false
        } else {
            color.getRed(&r, green: &g, blue: &b, alpha: nil)
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            usesWhiteHalo = luminance < 0.15
        }
        cgContext.saveGState()
        cgContext.setTextDrawingMode(.stroke)
        cgContext.setLineJoin(.round)
        cgContext.setLineCap(.round)
        if usesSingleStroke {
            cgContext.setLineWidth(innerStrokeWidth * 1.25)
            cgContext.setStrokeColor(usesWhiteHalo ? whiteHaloInnerCGColor : blackHaloInnerCGColor)
            cgContext.textPosition = CGPoint(x: originX, y: baselineY)
            CTLineDraw(line, cgContext)
        } else {
            cgContext.setLineWidth(outerStrokeWidth)
            cgContext.setStrokeColor(usesWhiteHalo ? whiteHaloOuterCGColor : blackHaloOuterCGColor)
            cgContext.textPosition = CGPoint(x: originX, y: baselineY)
            CTLineDraw(line, cgContext)
            cgContext.setLineWidth(innerStrokeWidth)
            cgContext.setStrokeColor(usesWhiteHalo ? whiteHaloInnerCGColor : blackHaloInnerCGColor)
            cgContext.textPosition = CGPoint(x: originX, y: baselineY)
            CTLineDraw(line, cgContext)
        }
        cgContext.restoreGState()
        if isVIPGradientColorful, let gradient = sharedVIPGradient {
            cgContext.saveGState()
            cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            cgContext.textPosition = CGPoint(x: originX, y: baselineY)
            cgContext.setTextDrawingMode(.fill)
            cgContext.setFillColor(whiteFillCGColor)
            CTLineDraw(line, cgContext)
            cgContext.setBlendMode(.sourceAtop)
            let textRect = CGRect(x: originX, y: 0, width: max(lineWidth, 1), height: clampedSize.height)
            cgContext.drawLinearGradient(
                gradient, start: CGPoint(x: textRect.minX, y: textRect.midY),
                end: CGPoint(x: textRect.maxX, y: textRect.midY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            cgContext.endTransparencyLayer()
            cgContext.restoreGState()
        } else {
            let fillCGColor = color.cgColor
            if mergedCount > 1 {
                let isNearWhite = r > 0.92 && g > 0.92 && b > 0.92
                let badgeCGColor = isNearWhite ? goldBadgeFillCGColor : fillCGColor
                let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
                cgContext.saveGState()
                cgContext.textPosition = CGPoint(x: originX, y: baselineY)
                cgContext.setTextDrawingMode(.fill)
                for run in runs {
                    let runRange = CTRunGetStringRange(run)
                    let isBadgeRun = runRange.location >= badgeStartUTF16
                    cgContext.setFillColor(isBadgeRun ? badgeCGColor : fillCGColor)
                    CTRunDraw(run, cgContext, CFRange(location: 0, length: 0))
                }
                cgContext.restoreGState()
            } else {
                cgContext.saveGState()
                cgContext.textPosition = CGPoint(x: originX, y: baselineY)
                cgContext.setTextDrawingMode(.fill)
                cgContext.setFillColor(fillCGColor)
                CTLineDraw(line, cgContext)
                cgContext.restoreGState()
            }
        }
        return (cgContext.makeImage() ?? cachedFallbackClearImage, clampedSize, resolvedScale)
    }
    private nonisolated static let cachedFallbackClearImage: CGImage = {
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        if let ctx = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: sharedColorSpace,
            bitmapInfo: bitmapInfo), let img = ctx.makeImage()
        {
            return img
        }
        return UIGraphicsImageRenderer(size: .init(width: 1, height: 1)).image { _ in }.cgImage!
    }()
    private nonisolated static func fallbackClearImage() -> CGImage { cachedFallbackClearImage }
    private nonisolated static func rasterizeTextGlyph(
        attributedText: NSAttributedString, size clampedSize: CGSize, scale: CGFloat, isVIPGradientColorful: Bool,
        isSelfSent: Bool) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        let rect = CGRect(origin: .zero, size: clampedSize)
        let textRect = isSelfSent ? rect.insetBy(dx: 8, dy: 4) : rect
        let image = UIGraphicsImageRenderer(size: clampedSize, format: format).image { context in
            let cgContext = context.cgContext
            if isSelfSent {
                let borderPath = UIBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 5)
                cgContext.saveGState()
                UIColor.white.withAlphaComponent(0.92).setStroke()
                borderPath.lineWidth = 1.25
                borderPath.stroke()
                cgContext.restoreGState()
            }
            attributedText.draw(in: textRect)
            guard isVIPGradientColorful, let gradient = sharedVIPGradient else { return }
            let unshadowed = NSMutableAttributedString(attributedString: attributedText)
            unshadowed.removeAttribute(.shadow, range: NSRange(location: 0, length: unshadowed.length))
            cgContext.saveGState()
            cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            unshadowed.draw(in: textRect)
            cgContext.setBlendMode(.sourceAtop)
            cgContext.drawLinearGradient(gradient, start: CGPoint(x: textRect.minX, y: textRect.midY),
                end: CGPoint(x: textRect.maxX, y: textRect.midY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            cgContext.endTransparencyLayer()
            cgContext.restoreGState()
        }
        return image.cgImage ?? fallbackClearImage()
    }
}
