import Foundation

// MARK: - Local Multi-Signal SponsorBlock Detector

nonisolated struct LocalSponsorDetectionInput: Sendable {
    let viewPoints: [VideoViewPoint]
    let comments: [Comment]
    let subtitleCues: [VideoSubtitleCue]
    let danmakuItems: [DanmakuItem]
    let videoDurationSeconds: Double
    let enableChapters, enableComments, enableSubtitles, enableDanmaku: Bool
}

nonisolated enum LocalSponsorBlockDetector {
    struct CommentJumpHint: Equatable, Sendable {
        let targetSec: Double
        let likes: Int
        let isTop: Bool
        let categoryHint: SponsorBlockCategory?
        let snippet: String
    }

    private nonisolated static let timestampTokenRegex = try? NSRegularExpression(
        pattern: #"(?<![\d:])(\d{1,3})[：:](\d{2})(?:[：:](\d{2}))?(?![\d:])"#)
    private nonisolated static let rangeSeparatorRegex = try? NSRegularExpression(
        pattern: #"(?<![\d:])(\d{1,3})[：:](\d{2})(?:[：:](\d{2}))?\s*(?:-|~|～|—|–|至|到|->|→)\s*(\d{1,3})[：:](\d{2})(?:[：:](\d{2}))?(?![\d:])"#)
    private nonisolated static let sponsorLabelRegex = try? NSRegularExpression(
        pattern: #"(?i)(恰饭|硬广|软广|商单|金主|赞助|商业推广|品牌合作|广告时间|推广时间|好物推荐|带货|sponsor|paid\s*promotion|ad\s*break)"#)
    private nonisolated static let shortSponsorLabelRegex = try? NSRegularExpression(pattern: #"(?i)(广告|推广)"#)
    private nonisolated static let introLabelRegex = try? NSRegularExpression(
        pattern: #"(?i)(片头|片头动画|开场动画|开场白|前情提要|intro|opening|\bop\b)"#)
    private nonisolated static let outroLabelRegex = try? NSRegularExpression(
        pattern: #"(?i)(片尾|片尾动画|结束画面|鸣谢|致谢|尾声|outro|ending|\bed\b)"#)
    private nonisolated static let interactionLabelKeywords = ["一键三连", "求三连", "求关注", "求点赞", "互动提醒", "三连提示"]
    private nonisolated static let previewLabelKeywords = ["下期预告", "本集预告", "前情回顾", "内容回顾", "精彩回顾"]
    private nonisolated static let commentJumpKeywords = ["空降", "指路", "正片", "跳过", "恰饭", "广告", "商单", "片头", "片尾", "回来"]
    private nonisolated static let commentIntroContextRegex = try? NSRegularExpression(
        pattern: #"(?i)(片头|op|开场|前戏|正片|废话|片头曲)"#)
    private nonisolated static let commentSponsorContextRegex = try? NSRegularExpression(
        pattern: #"(?i)(恰饭|广告|商单|推广|赞助|金主|硬广|软广)"#)
    private nonisolated static let commentOutroContextRegex = try? NSRegularExpression(
        pattern: #"(?i)(片尾|ed|鸣谢|三连|结尾)"#)
    private nonisolated static let subtitleSponsorOpenerRegex = try? NSRegularExpression(
        pattern: #"(本期视频由|本视频由|感谢.{0,12}(赞助|支持|金主|爸爸)|本[期集].{0,5}(商业合作|品牌合作)|本[期集]的赞助商|本[期集].{0,8}(由|为).{0,12}(赞助|冠名)|插播一条|先给大家安利|先向大家推荐|分享一个好物|来聊聊.{0,8}这款)"#)
    private nonisolated static let subtitleSponsorBodyKeywords = [
        "评论区置顶", "置顶链接", "下方链接", "点击链接", "小程序", "领券", "优惠券", "专属优惠", "优惠码",
        "专属链接", "活动链接", "折扣", "限时", "下单", "旗舰店", "补贴", "好物", "性价比", "官网", "京东",
        "淘宝", "天猫", "拼多多",
    ]
    private nonisolated static let subtitleReturnRegex = try? NSRegularExpression(
        pattern: #"(言归正传|回到正题|回归正题|回到(视频|本期|这期)主题|话不多说|下面正式开始|进入正题|继续正片|我们继续|接着说|接着往下)"#)
    private nonisolated static let subtitleInteractionRegex = try? NSRegularExpression(
        pattern: #"(一键三连|点赞投币收藏|点赞收藏|关注.{0,6}不迷路|记得点个关注|长按点赞)"#)
    private nonisolated static let subtitleOutroRegex = try? NSRegularExpression(
        pattern: #"(下期再见|我们下期|感谢大家.{0,4}观看|谢谢观看|拜拜|下期见)"#)
    private nonisolated static let danmakuAdStartKeywords = [
        "恰饭", "硬广", "软广", "商单", "金主", "广告时间", "防不胜防", "猝不及防", "来了来了", "开始恰饭",
    ]
    private nonisolated static let danmakuAdEndKeywords = [
        "欢迎回来", "空降成功", "感谢指路", "恰完了", "正片开始", "广告结束",
    ]
    private nonisolated static let danmakuJumpHintKeywords = ["空降", "指路", "正片", "回来", "跳过", "恰完"]

    @inline(__always) private static func containsTimestampColon(_ text: String) -> Bool {
        text.utf8.contains(0x3A) || text.contains("：")
    }
    @inline(__always) private static func containsAny(_ text: String, keywords: [String]) -> Bool {
        for keyword in keywords where text.contains(keyword) { return true }
        return false
    }

    static func parseTimestampSeconds(first: String, second: String, third: String?) -> Double? {
        guard let a = Int(first), let b = Int(second) else { return nil }
        let c = (third?.isEmpty == false) ? Int(third!) : nil
        if let c {
            return (0...59).contains(b) && (0...59).contains(c) ? Double(a * 3600 + b * 60 + c) : nil
        }
        return (0...59).contains(b) ? Double(a * 60 + b) : nil
    }

    static func classifyLabel(
        text: String, startSec: Double, durationSec: Double, strictShortKeywords: Bool = true
    ) -> SponsorBlockCategory? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        if matches(sponsorLabelRegex, in: normalized) { return .sponsor }
        if !strictShortKeywords, matches(shortSponsorLabelRegex, in: normalized) { return .sponsor }
        if strictShortKeywords, matches(shortSponsorLabelRegex, in: normalized), normalized.count <= 16 { return .sponsor }
        if containsAny(normalized, keywords: interactionLabelKeywords) { return .interaction }
        if containsAny(normalized, keywords: previewLabelKeywords) { return .preview }
        let nearStart = durationSec <= 0 || startSec <= max(240, durationSec * 0.35)
        if nearStart, matches(introLabelRegex, in: normalized) { return .intro }
        let nearEnd = durationSec <= 0 || startSec >= durationSec * 0.55
        if nearEnd, matches(outroLabelRegex, in: normalized) { return .outro }
        return nil
    }

    static func detectFromViewPoints(_ viewPoints: [VideoViewPoint], duration: Double = 0) -> [SponsorBlockSegment] {
        guard !viewPoints.isEmpty else { return [] }
        let effectiveDuration = duration > 0 ? duration : (viewPoints.map(\.to).max() ?? 0)
        return viewPoints.enumerated().compactMap { index, vp in
            let start = max(0, vp.from)
            let end = vp.to
            guard end > start + 1 else { return nil }
            guard let category = classifyLabel(
                text: vp.content, startSec: start, durationSec: effectiveDuration, strictShortKeywords: true)
            else { return nil }
            let snippet = String(vp.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(28))
            return SponsorBlockSegment(
                uuid: "local_chapter_\(index)_\(Int(vp.from))_\(Int(vp.to))", category: category.rawValue,
                actionType: "skip", startTime: start, endTime: end, videoDuration: effectiveDuration, votes: 1,
                source: .localChapter, confidence: 0.74, note: "章节: \(snippet)")
        }
    }

    static func detectFromComments(
        _ comments: [Comment], duration: Double = 0
    ) -> (segments: [SponsorBlockSegment], jumpHints: [CommentJumpHint]) {
        guard !comments.isEmpty else { return ([], []) }
        var seenRPID = Set<Int>()
        let uniqueComments = comments.filter { $0.rpid == 0 || seenRPID.insert($0.rpid).inserted }
        var segments: [SponsorBlockSegment] = []
        var singleHints: [CommentJumpHint] = []

        for comment in uniqueComments {
            guard let rawMessage = comment.content?.message, containsTimestampColon(rawMessage) else { continue }
            let isTop = comment.isPinned || comment.isUpLiked
            let likes = comment.like ?? 0
            for rawLine in rawMessage.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty, containsTimestampColon(line) else { continue }
                let hasKeyword = containsAny(line, keywords: commentJumpKeywords)
                let rangeMatches = allMatches(rangeSeparatorRegex, in: line)
                if !hasKeyword && rangeMatches.isEmpty { continue }
                if !rangeMatches.isEmpty {
                    for match in rangeMatches {
                        guard let startSec = parseTimestampMatch(match, in: line, startGroup: 1),
                            let endSec = parseTimestampMatch(match, in: line, startGroup: 4),
                            endSec > startSec + 3
                        else { continue }
                        if duration > 0 && endSec > duration + 2 { continue }
                        let category: SponsorBlockCategory
                        if let classified = classifyLabel(
                            text: line, startSec: startSec, durationSec: duration, strictShortKeywords: false)
                        {
                            category = classified
                        } else if matches(commentIntroContextRegex, in: line) && startSec <= 30 {
                            category = .intro
                        } else if matches(commentSponsorContextRegex, in: line) || line.contains("跳过") {
                            category = .sponsor
                        } else {
                            continue
                        }
                        let clampedEnd = duration > 0 ? min(endSec, duration) : endSec
                        let confidence = min(0.95, 0.84 + (isTop ? 0.08 : (likes >= 50 ? 0.05 : 0)))
                        segments.append(SponsorBlockSegment(
                            uuid: "local_comment_range_\(comment.rpid)_\(Int(startSec))_\(Int(clampedEnd))",
                            category: category.rawValue, actionType: "skip", startTime: startSec, endTime: clampedEnd,
                            videoDuration: duration, votes: max(1, likes), source: .localComment, confidence: confidence,
                            note: "评论指路: \(String(line.prefix(28)))"))
                    }
                    continue
                }
                guard hasKeyword else { continue }
                let tokens = allMatches(timestampTokenRegex, in: line)
                guard tokens.count == 1, let token = tokens.first,
                    let targetSec = parseTimestampMatch(token, in: line, startGroup: 1),
                    targetSec >= 5
                else { continue }
                if duration > 0 && targetSec >= duration - 2 { continue }
                let categoryHint: SponsorBlockCategory?
                if matches(commentSponsorContextRegex, in: line) { categoryHint = .sponsor }
                else if matches(commentIntroContextRegex, in: line) { categoryHint = .intro }
                else if matches(commentOutroContextRegex, in: line) { categoryHint = .outro }
                else { categoryHint = nil }
                singleHints.append(CommentJumpHint(
                    targetSec: targetSec, likes: likes, isTop: isTop, categoryHint: categoryHint,
                    snippet: String(line.prefix(28))))
            }
        }

        var hintClusters: [[CommentJumpHint]] = []
        for hint in singleHints.sorted(by: { $0.targetSec < $1.targetSec }) {
            if let idx = hintClusters.firstIndex(where: { abs($0[0].targetSec - hint.targetSec) <= 4 }) {
                hintClusters[idx].append(hint)
            } else {
                hintClusters.append([hint])
            }
        }
        for cluster in hintClusters {
            guard let best = cluster.max(by: {
                (($0.isTop ? 10_000 : 0) + $0.likes) < (($1.isTop ? 10_000 : 0) + $1.likes)
            }) else { continue }
            let targetSec = cluster.map(\.targetSec).reduce(0, +) / Double(cluster.count)
            let hasConsensus = cluster.count >= 2 || best.isTop || best.likes >= 50
            let earlyIntroWindow = targetSec <= 150 && (duration <= 0 || targetSec <= duration * 0.35)
            guard hasConsensus && earlyIntroWindow
                && (best.categoryHint == .intro || best.snippet.contains("正片") || best.snippet.contains("空降"))
            else { continue }
            let totalVotes = max(1, cluster.reduce(0) { $0 + max(1, $1.likes) })
            segments.append(SponsorBlockSegment(
                uuid: "local_comment_intro_\(Int(targetSec))",
                category: (best.categoryHint ?? .intro).rawValue, actionType: "skip",
                startTime: 0, endTime: targetSec, videoDuration: duration, votes: totalVotes,
                source: .localComment, confidence: 0.85,
                note: "评论空降(\(cluster.count)条): \(best.snippet)"))
        }
        return (segments, singleHints)
    }

    static func detectFromDanmaku(
        _ items: [DanmakuItem], duration: Double = 0, commentJumpHints: [CommentJumpHint] = []
    ) -> [SponsorBlockSegment] {
        guard !items.isEmpty else { return [] }
        struct JumpCue { let postSec, targetSec: Double; let text: String }
        var jumpCues: [JumpCue] = []
        var adStartTimes: [Double] = []
        var adEndTimes: [Double] = []
        // Single pass over all danmaku items without sorting/copying thousands of DanmakuItem structs
        for item in items {
            let text = item.text
            guard !text.isEmpty else { continue }
            if containsTimestampColon(text), containsAny(text, keywords: danmakuJumpHintKeywords),
                let m = firstMatch(timestampTokenRegex, in: text),
                let targetSec = parseTimestampMatch(m, in: text, startGroup: 1)
            {
                let postSec = item.time
                if targetSec > postSec + 5 && targetSec - postSec <= 180
                    && (duration <= 0 || targetSec <= duration + 1)
                {
                    jumpCues.append(JumpCue(
                        postSec: postSec, targetSec: targetSec,
                        text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
                }
            }
            if containsAny(text, keywords: danmakuAdStartKeywords) { adStartTimes.append(item.time) }
            if containsAny(text, keywords: danmakuAdEndKeywords) { adEndTimes.append(item.time) }
        }
        adStartTimes.sort()
        adEndTimes.sort()
        var targetClusters: [[JumpCue]] = []
        jumpCues.sort { $0.targetSec != $1.targetSec ? $0.targetSec < $1.targetSec : $0.postSec < $1.postSec }
        for jc in jumpCues {
            if let idx = targetClusters.firstIndex(where: { abs($0[0].targetSec - jc.targetSec) <= 4 }) {
                targetClusters[idx].append(jc)
            } else {
                targetClusters.append([jc])
            }
        }
        var results: [SponsorBlockSegment] = []

        for cluster in targetClusters {
            let targetSec = cluster.map(\.targetSec).reduce(0, +) / Double(cluster.count)
            let earliestPost = cluster.map(\.postSec).min() ?? targetSec
            let matchedAdStart = adStartTimes.first { $0 >= targetSec - 165 && $0 <= earliestPost + 4 }
            let startSec = min(earliestPost, matchedAdStart ?? earliestPost)
            let hasSupport = cluster.count >= 2 || matchedAdStart != nil
            guard hasSupport && targetSec - startSec >= 6 else { continue }
            let isIntro = startSec <= 8 && targetSec <= 150
                && cluster.contains { $0.text.contains("片头") || $0.text.localizedCaseInsensitiveContains("OP") }
            let confidence: Double =
                cluster.count >= 3 ? 0.88 : ((cluster.count >= 2 && matchedAdStart != nil) ? 0.86 : 0.76)
            results.append(SponsorBlockSegment(
                uuid: "local_danmaku_jump_\(Int(startSec))_\(Int(targetSec))",
                category: (isIntro ? SponsorBlockCategory.intro : .sponsor).rawValue, actionType: "skip",
                startTime: startSec, endTime: targetSec, videoDuration: duration, votes: cluster.count,
                source: .localDanmaku, confidence: confidence,
                note: "弹幕空降(\(cluster.count)条): \(String(cluster[0].text.prefix(24)))"))
        }

        var startClusters: [[Double]] = []
        for t in adStartTimes {
            if let idx = startClusters.firstIndex(where: { abs($0[0] - t) <= 10 }) {
                startClusters[idx].append(t)
            } else {
                startClusters.append([t])
            }
        }
        for sc in startClusters where sc.count >= 2 {
            let startSec = sc[0]
            let endFromDanmaku = adEndTimes.first { $0 >= startSec + 8 && $0 <= startSec + 160 }
            let endFromComment = commentJumpHints.first { $0.targetSec >= startSec + 8 && $0.targetSec <= startSec + 160 }?
                .targetSec
            guard let endSec = endFromDanmaku ?? endFromComment else { continue }
            if results.contains(where: { abs($0.startTime - startSec) <= 6 && abs($0.endTime - endSec) <= 6 }) { continue }
            let crossValidated = endFromComment != nil
            results.append(SponsorBlockSegment(
                uuid: "local_danmaku_cluster_\(Int(startSec))_\(Int(endSec))",
                category: SponsorBlockCategory.sponsor.rawValue, actionType: "skip",
                startTime: startSec, endTime: endSec, videoDuration: duration, votes: sc.count,
                source: .localDanmaku, confidence: crossValidated ? 0.86 : 0.74,
                note: crossValidated ? "弹幕恰饭簇 + 评论指路" : "弹幕恰饭/欢迎回来簇"))
        }
        return results
    }

    static func detectFromSubtitles(_ cues: [VideoSubtitleCue], duration: Double = 0) -> [SponsorBlockSegment] {
        guard !cues.isEmpty else { return [] }
        var isAlreadySorted = true
        for idx in 1..<cues.count where cues[idx - 1].from > cues[idx].from {
            isAlreadySorted = false
            break
        }
        let sorted = isAlreadySorted ? cues : cues.sorted { $0.from < $1.from }
        let effectiveDuration = duration > 0 ? duration : (sorted.last?.to ?? 0)
        // Memoize per-cue promo classification (0=unknown, bit0=classified, bit1=opener, bit2=body)
        var promoFlags = [UInt8](repeating: 0, count: sorted.count)
        func classifyPromo(at index: Int) -> (opener: Bool, body: Bool) {
            let cached = promoFlags[index]
            if cached != 0 { return ((cached & 2) != 0, (cached & 4) != 0) }
            let content = sorted[index].content
            let opener = matches(subtitleSponsorOpenerRegex, in: content)
            let body = containsAny(content, keywords: subtitleSponsorBodyKeywords)
            promoFlags[index] = 1 | (opener ? 2 : 0) | (body ? 4 : 0)
            return (opener, body)
        }
        var results: [SponsorBlockSegment] = []
        var i = 0
        while i < sorted.count {
            let cue = sorted[i]
            let (hasOpener, hasBody) = classifyPromo(at: i)
            if !hasOpener && !hasBody {
                i += 1
                continue
            }
            let startSec = max(0, cue.from)
            var endSec = max(startSec, cue.to)
            var lastPromoSec = endSec
            var promoCount = 1
            var explicitOpener = hasOpener
            var returnedToTopic = false
            var hasPromotionalFollowup = false
            var nonPromoStreak = 0
            var j = i + 1
            while j < sorted.count {
                let next = sorted[j]
                let nextStart = next.from
                let nextEnd = next.to
                if nextStart - startSec > 165 { break }
                if matches(subtitleReturnRegex, in: next.content) {
                    endSec = nextStart
                    returnedToTopic = true
                    break
                }
                let (nextOpener, nextBody) = classifyPromo(at: j)
                if nextOpener || nextBody {
                    if nextOpener { explicitOpener = true }
                    if nextBody { hasPromotionalFollowup = true }
                    promoCount += 1
                    nonPromoStreak = 0
                    lastPromoSec = nextEnd
                    endSec = nextEnd
                } else {
                    nonPromoStreak += 1
                    if nextStart - lastPromoSec >= 12 || nonPromoStreak >= 4 {
                        endSec = lastPromoSec
                        break
                    }
                }
                j += 1
            }
            let segmentDuration = endSec - startSec
            let minDur: Double = (hasOpener && hasPromotionalFollowup && returnedToTopic) ? 4 : 8
            if segmentDuration >= minDur && segmentDuration <= 165 && (explicitOpener || promoCount >= 2) {
                results.append(SponsorBlockSegment(
                    uuid: "local_subtitle_sponsor_\(Int(startSec))_\(Int(endSec))",
                    category: SponsorBlockCategory.sponsor.rawValue, actionType: "skip",
                    startTime: startSec, endTime: endSec, videoDuration: effectiveDuration, votes: promoCount,
                    source: .localSubtitle, confidence: (explicitOpener && promoCount >= 2) ? 0.78 : 0.68,
                    note: "字幕识别: \(String(cue.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24)))"))
                i = j
                continue
            }
            i += 1
        }
        if effectiveDuration > 30 {
            let tailThreshold = effectiveDuration * 0.75
            var interactionStart: VideoSubtitleCue?
            var outroStart: VideoSubtitleCue?
            for cue in sorted where cue.from >= tailThreshold {
                if interactionStart == nil, matches(subtitleInteractionRegex, in: cue.content) {
                    interactionStart = cue
                }
                if outroStart == nil, matches(subtitleOutroRegex, in: cue.content) {
                    outroStart = cue
                }
                if interactionStart != nil && outroStart != nil { break }
            }
            if let anchor = interactionStart ?? outroStart {
                let startSec = anchor.from
                let endSec = effectiveDuration
                if endSec - startSec >= 4 && endSec - startSec <= 60 {
                    let category: SponsorBlockCategory = (interactionStart != nil && outroStart == nil) ? .interaction : .outro
                    results.append(SponsorBlockSegment(
                        uuid: "local_subtitle_tail_\(Int(startSec))", category: category.rawValue, actionType: "skip",
                        startTime: startSec, endTime: endSec, videoDuration: effectiveDuration, votes: 1,
                        source: .localSubtitle, confidence: 0.72,
                        note: "字幕结尾识别: \(String(anchor.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24)))"))
                }
            }
        }
        return results
    }

    static func detect(input: LocalSponsorDetectionInput) -> [SponsorBlockSegment] {
        let chapterSegments = input.enableChapters
            ? detectFromViewPoints(input.viewPoints, duration: input.videoDurationSeconds) : []
        let commentOutput: (segments: [SponsorBlockSegment], jumpHints: [CommentJumpHint]) = input.enableComments
            ? detectFromComments(input.comments, duration: input.videoDurationSeconds) : ([], [])
        let subtitleSegments = input.enableSubtitles
            ? detectFromSubtitles(input.subtitleCues, duration: input.videoDurationSeconds) : []
        let danmakuSegments = input.enableDanmaku
            ? detectFromDanmaku(
                input.danmakuItems, duration: input.videoDurationSeconds, commentJumpHints: commentOutput.jumpHints)
            : []
        let all = chapterSegments + commentOutput.segments + subtitleSegments + danmakuSegments
        guard !all.isEmpty else { return [] }
        return all.map { segment in
            var sources: [String] = []
            var seenSources = Set<SponsorBlockSegmentSource>()
            for other in all where other.source != segment.source && other.category == segment.category {
                let overlap = min(other.endTime, segment.endTime) - max(other.startTime, segment.startTime)
                if overlap >= 5, seenSources.insert(other.source).inserted { sources.append(other.source.displayLabel) }
            }
            guard !sources.isEmpty else { return segment }
            let note = [segment.note, "\(sources.joined(separator: "+"))印证"].compactMap { $0 }.joined(separator: " · ")
            return SponsorBlockSegment(
                uuid: segment.uuid, category: segment.category, actionType: segment.actionType,
                startTime: segment.startTime, endTime: segment.endTime, videoDuration: segment.videoDuration,
                votes: segment.votes, source: segment.source, confidence: min(0.95, segment.confidence + 0.12),
                note: note, remoteServerBaseURL: segment.remoteServerBaseURL)
        }
    }

    static func mergeSegments(
        remote: [SponsorBlockSegment],
        local: [SponsorBlockSegment],
        enabledCategories: Set<SponsorBlockCategory>,
        minimumLocalConfidence: Double = 0.72
    ) -> [SponsorBlockSegment] {
        func isCategoryEnabled(_ segment: SponsorBlockSegment) -> Bool {
            guard let cat = SponsorBlockCategory(rawValue: segment.category.lowercased()) else { return true }
            return enabledCategories.contains(cat)
        }
        let validRemote = remote.filter { $0.isSkippable && isCategoryEnabled($0) }
        let validLocal = local.filter { $0.isSkippable && isCategoryEnabled($0) && $0.confidence >= minimumLocalConfidence }
        let sortedCandidates = (validRemote + validLocal).sorted { lhs, rhs in
            if lhs.source.priority != rhs.source.priority { return lhs.source.priority > rhs.source.priority }
            if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }
            let lhsVotes = lhs.votes ?? 0
            let rhsVotes = rhs.votes ?? 0
            if lhsVotes != rhsVotes { return lhsVotes > rhsVotes }
            return lhs.startTime < rhs.startTime
        }
        var accepted: [SponsorBlockSegment] = []
        var seenUUIDs = Set<String>()
        struct Bucket: Hashable {
            let category: String
            let start, end: Int
        }
        var seenBuckets = Set<Bucket>()
        for candidate in sortedCandidates {
            guard let start = Int(exactly: candidate.startTime.rounded()),
                let end = Int(exactly: candidate.endTime.rounded()) else { continue }
            let bucketKey = Bucket(category: candidate.category.lowercased(), start: start, end: end)
            guard seenUUIDs.insert(candidate.uuid).inserted, seenBuckets.insert(bucketKey).inserted else { continue }
            let candidateLen = candidate.endTime - candidate.startTime
            let overlaps = accepted.contains { existing in
                let overlap = min(existing.endTime, candidate.endTime) - max(existing.startTime, candidate.startTime)
                guard overlap > 0 else { return false }
                let existingLen = existing.endTime - existing.startTime
                return overlap >= 5 || overlap >= min(existingLen, candidateLen) * 0.35
            }
            if !overlaps { accepted.append(candidate) }
        }
        return accepted.sorted { lhs, rhs in
            if lhs.startTime != rhs.startTime { return lhs.startTime < rhs.startTime }
            return lhs.endTime < rhs.endTime
        }
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        firstMatch(regex, in: text) != nil
    }
    private static func firstMatch(_ regex: NSRegularExpression?, in text: String) -> NSTextCheckingResult? {
        guard let regex, !text.isEmpty else { return nil }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
    }
    private static func allMatches(_ regex: NSRegularExpression?, in text: String) -> [NSTextCheckingResult] {
        guard let regex, !text.isEmpty else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
    }
    private static func parseTimestampMatch(
        _ match: NSTextCheckingResult, in text: String, startGroup: Int
    ) -> Double? {
        func groupText(_ index: Int) -> String? {
            guard match.numberOfRanges > index, match.range(at: index).location != NSNotFound,
                let range = Range(match.range(at: index), in: text)
            else { return nil }
            return String(text[range])
        }
        guard let first = groupText(startGroup), let second = groupText(startGroup + 1) else { return nil }
        return parseTimestampSeconds(first: first, second: second, third: groupText(startGroup + 2))
    }
}
