import Combine
import Foundation
import os

nonisolated struct AppSemanticVersion: Comparable, Hashable, Sendable {
    let numbers: [Int]
    let prereleaseIdentifiers: [String]
    let displayString: String

    init?(_ rawValue: String) {
        var trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }

        let withoutBuildMetadata = trimmed.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init) ?? trimmed
        let parts = withoutBuildMetadata.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let corePart = String(parts[0])
        let rawSegments = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard !rawSegments.isEmpty else { return nil }

        var parsedNumbers: [Int] = []
        parsedNumbers.reserveCapacity(rawSegments.count)
        for segment in rawSegments {
            guard !segment.isEmpty, segment.allSatisfy(\.isNumber), let value = Int(segment) else { return nil }
            parsedNumbers.append(value)
        }

        let prerelease: [String]
        if parts.count > 1 {
            let suffix = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            prerelease = suffix.isEmpty ? [] : suffix.split(separator: ".").map(String.init)
        } else {
            prerelease = []
        }

        self.numbers = parsedNumbers
        self.prereleaseIdentifiers = prerelease
        self.displayString = withoutBuildMetadata
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        let count = max(lhs.numbers.count, rhs.numbers.count)
        for index in 0..<count {
            let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if left != right { return left < right }
        }

        if lhs.prereleaseIdentifiers.isEmpty && rhs.prereleaseIdentifiers.isEmpty { return false }
        if lhs.prereleaseIdentifiers.isEmpty { return false }
        if rhs.prereleaseIdentifiers.isEmpty { return true }

        let preCount = max(lhs.prereleaseIdentifiers.count, rhs.prereleaseIdentifiers.count)
        for index in 0..<preCount {
            if index >= lhs.prereleaseIdentifiers.count { return true }
            if index >= rhs.prereleaseIdentifiers.count { return false }
            let left = lhs.prereleaseIdentifiers[index]
            let right = rhs.prereleaseIdentifiers[index]
            if left == right { continue }
            let leftInt = Int(left)
            let rightInt = Int(right)
            switch (leftInt, rightInt) {
            case (let l?, let r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return left.localizedStandardCompare(right) == .orderedAscending
            }
        }
        return false
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    func hash(into hasher: inout Hasher) {
        var normalized = numbers
        while normalized.count > 1 && normalized.last == 0 {
            normalized.removeLast()
        }
        hasher.combine(normalized)
        hasher.combine(prereleaseIdentifiers)
    }
}

nonisolated struct AppUpdateRelease: Equatable, Identifiable, Codable, Sendable {
    let tagName: String
    let version: String
    let title: String
    let releaseNotes: String
    let releasePageURL: URL
    let ipaAssetName: String?
    let ipaDownloadURL: URL?
    let ipaFileSizeBytes: Int64?
    let publishedAt: Date?
    let isPrerelease: Bool

    var id: String { tagName }

    var formattedVersionTitle: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty { return trimmedTitle }
        return tagName.hasPrefix("v") || tagName.hasPrefix("V") ? tagName : "v\(version)"
    }

    var formattedIPAFileSize: String? {
        guard let bytes = ipaFileSizeBytes, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

nonisolated enum AppUpdateFetchOutcome: Equatable, Sendable {
    case updated(release: AppUpdateRelease, eTag: String?)
    case notModified
    case noPublishedRelease
}

nonisolated enum AppUpdateFetchError: LocalizedError, Equatable, Sendable {
    case rateLimited
    case invalidResponse(statusCode: Int)
    case decodingFailed
    case networkFailure(String)

    var errorDescription: String? {
        switch self {
        case .rateLimited:
            return "GitHub 请求频率受限，请稍后再试"
        case .invalidResponse(let statusCode):
            return "GitHub 返回异常状态（HTTP \(statusCode)）"
        case .decodingFailed:
            return "解析版本信息失败"
        case .networkFailure(let message):
            return message.isEmpty ? "网络连接失败，请检查网络后重试" : message
        }
    }
}

nonisolated protocol AppUpdateFetching: Sendable {
    func fetchLatestRelease(cachedETag: String?) async throws -> AppUpdateFetchOutcome
}

nonisolated struct GitHubReleaseAPIResponse: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let name: String
        let size: Int64?
        let browserDownloadURL: String

        enum CodingKeys: String, CodingKey {
            case name
            case size
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String?
    let draft: Bool?
    let prerelease: Bool?
    let publishedAt: String?
    let assets: [Asset]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case publishedAt = "published_at"
        case assets
    }

    func toAppUpdateRelease(fallbackPageURL: URL) -> AppUpdateRelease? {
        guard draft != true, prerelease != true else { return nil }
        let normalizedTag = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTag.isEmpty, let semantic = AppSemanticVersion(normalizedTag) else { return nil }

        let resolvedPageURL = htmlURL.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            ?? fallbackPageURL
        let ipaAsset = Self.preferredIPAAsset(from: assets ?? [])
        let ipaURL = ipaAsset.flatMap { URL(string: $0.browserDownloadURL.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let parsedDate = publishedAt.flatMap(Self.parseISO8601Date)

        return AppUpdateRelease(
            tagName: normalizedTag,
            version: semantic.displayString,
            title: (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? normalizedTag : (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            releaseNotes: (body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            releasePageURL: resolvedPageURL,
            ipaAssetName: ipaURL == nil ? nil : ipaAsset?.name,
            ipaDownloadURL: ipaURL,
            ipaFileSizeBytes: ipaURL == nil ? nil : ipaAsset?.size,
            publishedAt: parsedDate,
            isPrerelease: prerelease == true
        )
    }

    static func preferredIPAAsset(from assets: [Asset]) -> Asset? {
        let ipaAssets = assets.filter { $0.name.lowercased().hasSuffix(".ipa") }
        if let preferred = ipaAssets.first(where: { $0.name.lowercased().contains("release") }) {
            return preferred
        }
        return ipaAssets.first
    }

    static func parseISO8601Date(_ raw: String) -> Date? {
        isoFormatterState.withLockUnchecked { state in
            if let date = state.fractional.date(from: raw) { return date }
            return state.standard.date(from: raw)
        }
    }

    private struct ISOFormatterState {
        let fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()
        let standard: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter
        }()
    }
    private static let isoFormatterState = OSAllocatedUnfairLock(uncheckedState: ISOFormatterState())
}

nonisolated enum GitHubWebReleaseParser {
    private struct LatestJSONResponse: Decodable {
        let tagName: String?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
        }
    }

    struct AtomEntry: Equatable, Sendable {
        let tagName: String
        let title: String
        let updatedAt: Date?
        let releaseNotesMarkdown: String
    }

    static func extractTagName(fromLatestResponseData data: Data, finalURL: URL?) -> String? {
        if let decoded = try? JSONDecoder().decode(LatestJSONResponse.self, from: data),
           let rawTag = decoded.tagName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTag.isEmpty
        {
            return rawTag
        }
        return extractTagName(fromReleaseTagURL: finalURL)
    }

    static func extractTagName(fromReleaseTagURL url: URL?) -> String? {
        guard let url else { return nil }
        let components = url.pathComponents
        guard let releasesIndex = components.firstIndex(of: "releases"),
              releasesIndex + 2 < components.count,
              components[releasesIndex + 1] == "tag"
        else {
            return nil
        }
        let raw = components[(releasesIndex + 2)...].joined(separator: "/")
        let trimmed = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func parseExpandedAssets(_ html: String, baseURL: URL) -> [GitHubReleaseAPIResponse.Asset] {
        var assets: [GitHubReleaseAPIResponse.Asset] = []
        var seenURLs = Set<String>()
        let itemRegex = try? NSRegularExpression(pattern: "<li\\b[^>]*>[\\s\\S]*?</li>", options: [.caseInsensitive])
        let hrefRegex = try? NSRegularExpression(
            pattern: #"href="((?:https://[^"\s]+)?/[^"\s]+/releases/download/[^"\s]+)""#,
            options: [.caseInsensitive]
        )
        let sizeRegex = try? NSRegularExpression(
            pattern: #">(\d+(?:\.\d+)?)\s*(Bytes?|B|KB|KiB|MB|MiB|GB|GiB)<"#,
            options: [.caseInsensitive]
        )
        guard let hrefRegex else { return [] }

        let nsHTML = html as NSString
        let blocks: [NSRange]
        if let itemRegex {
            let liMatches = itemRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
            blocks = liMatches.isEmpty ? [NSRange(location: 0, length: nsHTML.length)] : liMatches.map(\.range)
        } else {
            blocks = [NSRange(location: 0, length: nsHTML.length)]
        }

        for blockRange in blocks {
            let linkMatches = hrefRegex.matches(in: html, range: blockRange)
            guard !linkMatches.isEmpty else { continue }
            let blockSizeBytes: Int64?
            if linkMatches.count == 1, let sizeRegex,
               let sizeMatch = sizeRegex.firstMatch(in: html, range: blockRange),
               sizeMatch.numberOfRanges >= 3
            {
                let valueStr = nsHTML.substring(with: sizeMatch.range(at: 1))
                let unitStr = nsHTML.substring(with: sizeMatch.range(at: 2))
                blockSizeBytes = parseHumanFileSize(value: valueStr, unit: unitStr)
            } else {
                blockSizeBytes = nil
            }

            for match in linkMatches where match.numberOfRanges >= 2 {
                let rawHref = decodeHTMLEntities(nsHTML.substring(with: match.range(at: 1)))
                guard let resolvedURL = URL(string: rawHref, relativeTo: baseURL)?.absoluteURL else { continue }
                let absolute = resolvedURL.absoluteString
                guard seenURLs.insert(absolute).inserted else { continue }
                let fileName = resolvedURL.lastPathComponent.removingPercentEncoding ?? resolvedURL.lastPathComponent
                guard !fileName.isEmpty else { continue }
                assets.append(
                    GitHubReleaseAPIResponse.Asset(
                        name: fileName,
                        size: blockSizeBytes,
                        browserDownloadURL: absolute
                    )
                )
            }
        }
        return assets
    }

    static func parseAtomFeed(_ data: Data, matchingTag targetTag: String) -> AtomEntry? {
        let delegate = AtomFeedXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.entries.first { $0.tagName == targetTag }
    }

    static func convertReleaseHTMLToMarkdown(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let replacements: [(String, String)] = [
            (#"<pre[^>]*>\s*<code[^>]*>"#, "\n"),
            (#"</code>\s*</pre>"#, "\n"),
            (#"<h1[^>]*>"#, "\n# "),
            (#"<h2[^>]*>"#, "\n## "),
            (#"<h3[^>]*>"#, "\n### "),
            (#"<h[4-6][^>]*>"#, "\n#### "),
            (#"</h[1-6]>"#, "\n"),
            (#"<li[^>]*>"#, "\n- "),
            (#"</li>"#, "\n"),
            (#"<br\s*/?>"#, "\n"),
            (#"<hr\s*/?>"#, "\n"),
            (#"</p>|</div>|</ul>|</ol>"#, "\n"),
            (#"<(?:strong|b)(?:\s+[^>]*)?>"#, "**"),
            (#"</(?:strong|b)>"#, "**"),
            (#"<code(?:\s+[^>]*)?>"#, "`"),
            (#"</code>"#, "`"),
            (#"<[^>]+>"#, ""),
        ]
        for (pattern, template) in replacements {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                text = regex.stringByReplacingMatches(
                    in: text,
                    range: NSRange(location: 0, length: (text as NSString).length),
                    withTemplate: template
                )
            }
        }
        text = decodeHTMLEntities(text)
        let lines = text.components(separatedBy: "\n").map { rawLine -> String in
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed == "-" || trimmed == "*" { return "" }
            return trimmed
        }
        var cleaned: [String] = []
        cleaned.reserveCapacity(lines.count)
        for line in lines where !line.isEmpty {
            cleaned.append(line)
        }
        return cleaned.joined(separator: "\n")
    }

    private static func parseHumanFileSize(value: String, unit: String) -> Int64? {
        guard let numeric = Double(value), numeric > 0 else { return nil }
        let multiplier: Double
        switch unit.lowercased() {
        case "b", "byte", "bytes": multiplier = 1
        case "kb", "kib": multiplier = 1_024
        case "mb", "mib": multiplier = 1_024 * 1_024
        case "gb", "gib": multiplier = 1_024 * 1_024 * 1_024
        default: return nil
        }
        return Int64((numeric * multiplier).rounded())
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        var output = input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        if let numericRegex = try? NSRegularExpression(pattern: #"&#(x?[0-9a-fA-F]+);"#) {
            let matches = numericRegex.matches(in: output, range: NSRange(location: 0, length: (output as NSString).length))
            for match in matches.reversed() where match.numberOfRanges >= 2 {
                let ns = output as NSString
                let token = ns.substring(with: match.range(at: 1))
                let scalarValue: UInt32?
                if token.hasPrefix("x") || token.hasPrefix("X") {
                    scalarValue = UInt32(token.dropFirst(), radix: 16)
                } else {
                    scalarValue = UInt32(token, radix: 10)
                }
                if let scalarValue, let scalar = UnicodeScalar(scalarValue),
                   let range = Range(match.range, in: output)
                {
                    output.replaceSubrange(range, with: String(scalar))
                }
            }
        }
        return output.replacingOccurrences(of: "&amp;", with: "&")
    }

    private final class AtomFeedXMLDelegate: NSObject, XMLParserDelegate {
        private(set) var entries: [AtomEntry] = []
        private var inEntry = false
        private var currentElement = ""
        private var currentID = ""
        private var currentTitle = ""
        private var currentUpdated = ""
        private var currentContent = ""
        private var currentLinkHref: String?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            currentElement = elementName
            if elementName == "entry" {
                inEntry = true
                currentID = ""
                currentTitle = ""
                currentUpdated = ""
                currentContent = ""
                currentLinkHref = nil
            } else if inEntry, elementName == "link", let href = attributeDict["href"], !href.isEmpty {
                currentLinkHref = href
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard inEntry else { return }
            switch currentElement {
            case "id": currentID += string
            case "title": currentTitle += string
            case "updated": currentUpdated += string
            case "content": currentContent += string
            default: break
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            if elementName == "entry", inEntry {
                inEntry = false
                let tagFromLink = currentLinkHref.flatMap { URL(string: $0) }
                    .flatMap { GitHubWebReleaseParser.extractTagName(fromReleaseTagURL: $0) }
                let tagFromID = currentID.trimmingCharacters(in: .whitespacesAndNewlines)
                    .split(separator: "/").last.map(String.init)
                if let tagName = tagFromLink ?? tagFromID, !tagName.isEmpty {
                    let trimmedTitle = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let parsedDate = GitHubReleaseAPIResponse.parseISO8601Date(
                        currentUpdated.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    let markdown = GitHubWebReleaseParser.convertReleaseHTMLToMarkdown(currentContent)
                    entries.append(
                        AtomEntry(
                            tagName: tagName,
                            title: trimmedTitle.isEmpty ? tagName : trimmedTitle,
                            updatedAt: parsedDate,
                            releaseNotesMarkdown: markdown
                        )
                    )
                }
            }
            if currentElement == elementName {
                currentElement = ""
            }
        }
    }
}

nonisolated enum AppUpdatePolicy {
    static let defaultRepositoryOwner = "Rone89"
    static let defaultRepositoryName = "cilicili"
    static let defaultCooldownInterval: TimeInterval = 6 * 60 * 60

    static var latestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(defaultRepositoryOwner)/\(defaultRepositoryName)/releases/latest")!
    }

    static var releasesFallbackPageURL: URL {
        URL(string: "https://github.com/\(defaultRepositoryOwner)/\(defaultRepositoryName)/releases/latest")!
    }

    static func isNewer(remoteVersion: String, than currentVersion: String) -> Bool {
        guard let remote = AppSemanticVersion(remoteVersion),
              let current = AppSemanticVersion(currentVersion)
        else { return false }
        return remote > current
    }

    static func shouldRunAutomaticCheck(
        isEnabled: Bool,
        lastCheckedAt: Date?,
        now: Date = Date(),
        cooldown: TimeInterval = defaultCooldownInterval
    ) -> Bool {
        guard isEnabled else { return false }
        guard let lastCheckedAt else { return true }
        return now.timeIntervalSince(lastCheckedAt) >= cooldown
    }

    static func shouldPresentUpdateSheet(
        for release: AppUpdateRelease,
        currentVersion: String,
        ignoredTag: String?,
        isAutomatic: Bool
    ) -> Bool {
        guard isNewer(remoteVersion: release.version, than: currentVersion) else { return false }
        if isAutomatic, let ignoredTag, ignoredTag == release.tagName {
            return false
        }
        return true
    }

    static func allowsAutomaticCheckInCurrentProcess(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if environment["XCTestConfigurationFilePath"] != nil { return false }
        let blockedPrefixes = ["--ui-test", "--start-detail", "--start-live-room", "--start-uploader-mid", "--subtitle-fixture"]
        if arguments.contains(where: { arg in blockedPrefixes.contains(where: { arg.hasPrefix($0) }) }) {
            return false
        }
        return true
    }
}

nonisolated final class GitHubReleaseUpdateFetcher: AppUpdateFetching, Sendable {
    private let session: URLSession
    private let endpointURL: URL
    private let fallbackPageURL: URL
    private let userAgent: String

    init(
        session: URLSession? = nil,
        endpointURL: URL = AppUpdatePolicy.latestReleaseAPIURL,
        fallbackPageURL: URL = AppUpdatePolicy.releasesFallbackPageURL,
        appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0"
    ) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 12
            configuration.timeoutIntervalForResource = 18
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
        self.endpointURL = endpointURL
        self.fallbackPageURL = fallbackPageURL
        self.userAgent = "cilicili-iOS/\(appVersion)"
    }

    func fetchLatestRelease(cachedETag: String?) async throws -> AppUpdateFetchOutcome {
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let cachedETag, !cachedETag.isEmpty {
            request.setValue(cachedETag, forHTTPHeaderField: "If-None-Match")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw AppUpdateFetchError.networkFailure("网络请求失败，请检查网络或代理设置后重试")
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateFetchError.invalidResponse(statusCode: -1)
        }

        switch http.statusCode {
        case 304:
            return .notModified
        case 404:
            return .noPublishedRelease
        case 403, 429:
            return try await fetchLatestReleaseFromWebFallback()
        case 200...299:
            let payload: GitHubReleaseAPIResponse
            do {
                payload = try JSONDecoder().decode(GitHubReleaseAPIResponse.self, from: data)
            } catch {
                throw AppUpdateFetchError.decodingFailed
            }
            guard let release = payload.toAppUpdateRelease(fallbackPageURL: fallbackPageURL) else {
                return .noPublishedRelease
            }
            let eTag = http.value(forHTTPHeaderField: "ETag")
            return .updated(release: release, eTag: eTag)
        default:
            throw AppUpdateFetchError.invalidResponse(statusCode: http.statusCode)
        }
    }

    private func fetchLatestReleaseFromWebFallback() async throws -> AppUpdateFetchOutcome {
        var latestRequest = URLRequest(url: fallbackPageURL)
        latestRequest.httpMethod = "GET"
        latestRequest.timeoutInterval = 12
        latestRequest.cachePolicy = .reloadIgnoringLocalCacheData
        latestRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        latestRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: latestRequest)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw AppUpdateFetchError.rateLimited
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateFetchError.rateLimited
        }

        switch http.statusCode {
        case 404:
            return .noPublishedRelease
        case 403, 429:
            throw AppUpdateFetchError.rateLimited
        case 200...299:
            break
        default:
            throw AppUpdateFetchError.rateLimited
        }

        guard let tagName = GitHubWebReleaseParser.extractTagName(
            fromLatestResponseData: data,
            finalURL: http.url
        ) else {
            return .noPublishedRelease
        }
        guard let semantic = AppSemanticVersion(tagName) else {
            return .noPublishedRelease
        }

        let releasesBaseString = fallbackPageURL
            .deletingLastPathComponent()
            .absoluteString
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedTag = tagName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tagName
        let releasePageURL = URL(string: "\(releasesBaseString)/tag/\(encodedTag)") ?? fallbackPageURL
        let expandedAssetsURL = URL(string: "\(releasesBaseString)/expanded_assets/\(encodedTag)")
        let atomFeedURL = URL(string: "\(releasesBaseString).atom")
        let webOriginURL = URL(string: "\(fallbackPageURL.scheme ?? "https")://\(fallbackPageURL.host ?? "github.com")")
            ?? fallbackPageURL

        async let assetsResult = fetchOptionalWebAssets(url: expandedAssetsURL, baseURL: webOriginURL)
        async let atomEntryResult = fetchOptionalAtomEntry(url: atomFeedURL, matchingTag: tagName)
        let (assets, atomEntry) = await (assetsResult, atomEntryResult)

        let preferredIPA = GitHubReleaseAPIResponse.preferredIPAAsset(from: assets)
        let ipaURL = preferredIPA.flatMap { URL(string: $0.browserDownloadURL) }
        let release = AppUpdateRelease(
            tagName: tagName,
            version: semantic.displayString,
            title: atomEntry?.title ?? tagName,
            releaseNotes: atomEntry?.releaseNotesMarkdown ?? "",
            releasePageURL: releasePageURL,
            ipaAssetName: ipaURL == nil ? nil : preferredIPA?.name,
            ipaDownloadURL: ipaURL,
            ipaFileSizeBytes: ipaURL == nil ? nil : preferredIPA?.size,
            publishedAt: atomEntry?.updatedAt,
            isPrerelease: false
        )
        return .updated(release: release, eTag: nil)
    }

    private func fetchOptionalWebAssets(url: URL?, baseURL: URL) async -> [GitHubReleaseAPIResponse.Asset] {
        guard let url else { return [] }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8)
        else {
            return []
        }
        return GitHubWebReleaseParser.parseExpandedAssets(html, baseURL: baseURL)
    }

    private func fetchOptionalAtomEntry(url: URL?, matchingTag tagName: String) async -> GitHubWebReleaseParser.AtomEntry? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/atom+xml, application/xml;q=0.9", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode)
        else {
            return nil
        }
        return GitHubWebReleaseParser.parseAtomFeed(data, matchingTag: tagName)
    }
}

@MainActor final class AppUpdateStore: ObservableObject {
    enum CheckState: Equatable {
        case idle
        case checking
        case upToDate(checkedAt: Date)
        case updateAvailable(AppUpdateRelease)
        case failed(String)
    }

    private enum StorageKey {
        static let autoCheckEnabled = "cc.bili.appUpdate.autoCheckEnabled.v1"
        static let lastCheckedAt = "cc.bili.appUpdate.lastCheckedAt.v1"
        static let ignoredTag = "cc.bili.appUpdate.ignoredTag.v1"
        static let cachedETag = "cc.bili.appUpdate.cachedETag.v1"
        static let cachedRelease = "cc.bili.appUpdate.cachedRelease.v1"
    }

    @Published var autoCheckEnabled: Bool {
        didSet { userDefaults.set(autoCheckEnabled, forKey: StorageKey.autoCheckEnabled) }
    }
    @Published private(set) var state: CheckState = .idle
    @Published private(set) var availableUpdate: AppUpdateRelease?
    @Published var presentedUpdate: AppUpdateRelease?
    @Published private(set) var ignoredTag: String?
    @Published private(set) var lastCheckedAt: Date?

    let currentVersion: String
    let currentBuild: String

    private let fetcher: any AppUpdateFetching
    private let userDefaults: UserDefaults
    private let cooldownInterval: TimeInterval
    private let allowsAutomaticCheckInProcess: () -> Bool
    private var cachedETag: String?
    private var cachedRelease: AppUpdateRelease?
    private var isCheckInFlight = false

    var hasAvailableUpdate: Bool { availableUpdate != nil }
    var hasUnignoredAvailableUpdate: Bool {
        guard let availableUpdate else { return false }
        return ignoredTag != availableUpdate.tagName
    }
    var isChecking: Bool {
        if case .checking = state { return true }
        return false
    }

    init(
        fetcher: any AppUpdateFetching = GitHubReleaseUpdateFetcher(),
        userDefaults: UserDefaults = .standard,
        currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
        currentBuild: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
        cooldownInterval: TimeInterval = AppUpdatePolicy.defaultCooldownInterval,
        allowsAutomaticCheckInProcess: @escaping () -> Bool = { AppUpdatePolicy.allowsAutomaticCheckInCurrentProcess() }
    ) {
        self.fetcher = fetcher
        self.userDefaults = userDefaults
        self.currentVersion = currentVersion
        self.currentBuild = currentBuild
        self.cooldownInterval = cooldownInterval
        self.allowsAutomaticCheckInProcess = allowsAutomaticCheckInProcess

        if userDefaults.object(forKey: StorageKey.autoCheckEnabled) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = userDefaults.bool(forKey: StorageKey.autoCheckEnabled)
        }

        let storedTimestamp = userDefaults.double(forKey: StorageKey.lastCheckedAt)
        self.lastCheckedAt = storedTimestamp > 0 ? Date(timeIntervalSince1970: storedTimestamp) : nil
        self.ignoredTag = userDefaults.string(forKey: StorageKey.ignoredTag)
        self.cachedETag = userDefaults.string(forKey: StorageKey.cachedETag)

        if let data = userDefaults.data(forKey: StorageKey.cachedRelease),
           let decoded = try? JSONDecoder().decode(AppUpdateRelease.self, from: data)
        {
            self.cachedRelease = decoded
            if AppUpdatePolicy.isNewer(remoteVersion: decoded.version, than: currentVersion) {
                self.availableUpdate = decoded
                self.state = .updateAvailable(decoded)
            } else {
                // Local build is now at or ahead of the cached release; clear any stale ignored marker for it.
                if self.ignoredTag == decoded.tagName {
                    self.ignoredTag = nil
                    userDefaults.removeObject(forKey: StorageKey.ignoredTag)
                }
            }
        }
    }

    func checkForUpdatesIfNeededOnLaunch(now: Date = Date()) async {
        guard allowsAutomaticCheckInProcess() else { return }
        guard AppUpdatePolicy.shouldRunAutomaticCheck(
            isEnabled: autoCheckEnabled,
            lastCheckedAt: lastCheckedAt,
            now: now,
            cooldown: cooldownInterval
        ) else { return }
        await performCheck(isAutomatic: true, now: now)
    }

    func checkForUpdatesManually(now: Date = Date()) async {
        await performCheck(isAutomatic: false, now: now)
    }

    func presentAvailableUpdate() {
        guard let availableUpdate else { return }
        presentedUpdate = availableUpdate
    }

    func dismissPresentedUpdate() {
        presentedUpdate = nil
    }

    func ignoreVersion(_ release: AppUpdateRelease) {
        ignoredTag = release.tagName
        userDefaults.set(release.tagName, forKey: StorageKey.ignoredTag)
        if presentedUpdate?.tagName == release.tagName {
            presentedUpdate = nil
        }
    }

    func clearIgnoredVersion() {
        ignoredTag = nil
        userDefaults.removeObject(forKey: StorageKey.ignoredTag)
    }

    private func performCheck(isAutomatic: Bool, now: Date) async {
        guard !isCheckInFlight else { return }
        isCheckInFlight = true
        defer { isCheckInFlight = false }

        let previousState = state
        if !isAutomatic {
            state = .checking
        }

        let eTagToSend = cachedRelease != nil ? cachedETag : nil
        do {
            let outcome = try await fetcher.fetchLatestRelease(cachedETag: eTagToSend)
            lastCheckedAt = now
            userDefaults.set(now.timeIntervalSince1970, forKey: StorageKey.lastCheckedAt)

            let resolvedRelease: AppUpdateRelease?
            switch outcome {
            case .updated(let release, let eTag):
                persistCachedRelease(release, eTag: eTag)
                resolvedRelease = release
            case .notModified:
                resolvedRelease = cachedRelease
            case .noPublishedRelease:
                clearCachedRelease()
                resolvedRelease = nil
            }

            if let release = resolvedRelease,
               AppUpdatePolicy.isNewer(remoteVersion: release.version, than: currentVersion)
            {
                availableUpdate = release
                state = .updateAvailable(release)
                if AppUpdatePolicy.shouldPresentUpdateSheet(
                    for: release,
                    currentVersion: currentVersion,
                    ignoredTag: ignoredTag,
                    isAutomatic: isAutomatic
                ) {
                    presentedUpdate = release
                }
            } else {
                availableUpdate = nil
                state = .upToDate(checkedAt: now)
                if let resolvedRelease, ignoredTag == resolvedRelease.tagName {
                    clearIgnoredVersion()
                }
            }
        } catch is CancellationError {
            state = previousState
        } catch {
            if isAutomatic {
                state = previousState
            } else {
                let message = (error as? LocalizedError)?.errorDescription ?? "检查更新失败，请稍后再试"
                state = .failed(message)
            }
        }
    }

    private func persistCachedRelease(_ release: AppUpdateRelease, eTag: String?) {
        cachedRelease = release
        cachedETag = eTag
        if let eTag, !eTag.isEmpty {
            userDefaults.set(eTag, forKey: StorageKey.cachedETag)
        } else {
            userDefaults.removeObject(forKey: StorageKey.cachedETag)
        }
        if let encoded = try? JSONEncoder().encode(release) {
            userDefaults.set(encoded, forKey: StorageKey.cachedRelease)
        }
    }

    private func clearCachedRelease() {
        cachedRelease = nil
        cachedETag = nil
        userDefaults.removeObject(forKey: StorageKey.cachedETag)
        userDefaults.removeObject(forKey: StorageKey.cachedRelease)
    }
}
