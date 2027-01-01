import Foundation

nonisolated enum BiliURLSessionFactory {
    static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    static let webUserAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    static let imageUserAgent = mobileUserAgent
    static let responseCompressionHeader = "zstd, br, gzip, deflate"
    static let preconnectImageURL = URL(string: "https://i0.hdslb.com/bfs/static/jinkela/long/images/favicon.ico")!
    static let preconnectAPIURL = URL(string: "https://api.bilibili.com/")!
    static let preconnectAppAPIURL = URL(string: "https://app.bilibili.com/")!
    static let sharedMediaDownloadSession: URLSession = makeImageSession()
    private static let apiURLCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 96 * 1024 * 1024,
        directory: URL.cachesDirectory.appending(path: "BiliAPICache", directoryHint: .isDirectory))
    static let legacyImageURLCacheDirectoryURL = URL.cachesDirectory.appending(
        path: "BiliRemoteImageCache", directoryHint: .isDirectory)
    static let imageURLCache = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: legacyImageURLCacheDirectoryURL)
    static func makeAPISession(delegate: URLSessionDelegate? = nil) -> URLSession {
        URLSession(configuration: makeAPIConfiguration(), delegate: delegate, delegateQueue: nil)
    }
    static func makeAPIConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .useProtocolCachePolicy
        config.urlCache = apiURLCache
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 10
        config.waitsForConnectivity = true
        config.networkServiceType = .responsiveData
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 40
        config.httpAdditionalHeaders = ["User-Agent": mobileUserAgent, "Accept": "application/json, text/plain, */*",
            "Accept-Encoding": responseCompressionHeader, "Accept-Language": "zh-CN,zh;q=0.9"]
        return config
    }
    static func makeImageSession() -> URLSession { URLSession(configuration: makeImageConfiguration()) }
    static func makeImageConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        // Image disk persistence is owned exclusively by RemoteImageFastDiskCache (keyed by canonical identity)
        // to avoid double disk writes and duplicate 32 MiB compressed memory caching inside URLCache.
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 12
        config.waitsForConnectivity = true
        config.networkServiceType = .responsiveData
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 24
        config.httpAdditionalHeaders = imageHeaders()
        return config
    }
    static func makePlaybackResourceSession(delegateQueue: OperationQueue? = nil) -> URLSession {
        URLSession(
            configuration: makeEphemeralConfig(
                maxConnections: 8, waits: true, serviceType: .video, requestTimeout: 12, resourceTimeout: 60,
                headers: playbackHeaders(referer: "https://www.bilibili.com/", cookieHeader: nil)),
            delegate: nil, delegateQueue: delegateQueue)
    }
    static func makePlaybackDataSession() -> URLSession {
        URLSession(configuration: makePlaybackDataConfiguration(), delegate: nil, delegateQueue: nil)
    }
    static func makePlaybackDataConfiguration() -> URLSessionConfiguration {
        makeEphemeralConfig(maxConnections: 10, serviceType: .video, requestTimeout: 8, resourceTimeout: 20,
            headers: playbackHeaders(referer: "https://www.bilibili.com/", cookieHeader: nil))
    }
    static func makePlaybackStreamingConfiguration() -> URLSessionConfiguration {
        makeEphemeralConfig(maxConnections: 8, serviceType: .video, requestTimeout: 6, resourceTimeout: 28,
            headers: playbackHeaders(referer: "https://www.bilibili.com/", cookieHeader: nil))
    }
    static func makeWebPageStreamingConfiguration() -> URLSessionConfiguration {
        let config = makeAPIConfiguration()
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 20
        return config
    }
    static let sharedRedirectResolutionSession: URLSession = URLSession(
        configuration: makeEphemeralConfig(
            maxConnections: 2, serviceType: .responsiveData, requestTimeout: 4, resourceTimeout: 8),
        delegate: nil, delegateQueue: nil)
    static func makePlaybackProbeSession() -> URLSession {
        URLSession(
            configuration: makeEphemeralConfig(
                maxConnections: 8, serviceType: .responsiveData, requestTimeout: 0.8, resourceTimeout: 2, headers: [
                    "User-Agent": mobileUserAgent, "Accept": "*/*", "Accept-Encoding": responseCompressionHeader,
                    "Accept-Language": "zh-CN,zh;q=0.9", "Referer": "https://www.bilibili.com/", ]),
            delegate: nil, delegateQueue: nil)
    }
    private static func makeEphemeralConfig(maxConnections: Int, waits: Bool = false,
        serviceType: NSURLRequest.NetworkServiceType, requestTimeout: TimeInterval, resourceTimeout: TimeInterval,
        headers: [String: String]? = nil) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = maxConnections
        config.waitsForConnectivity = waits
        config.networkServiceType = serviceType
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        if let headers { config.httpAdditionalHeaders = headers }
        return config
    }
    static func apiCacheStatistics() -> URLCacheStatistics {
        URLCacheStatistics(memoryUsage: apiURLCache.currentMemoryUsage, memoryCapacity: apiURLCache.memoryCapacity,
            diskUsage: apiURLCache.currentDiskUsage + BiliAPIResponseDiskCache.shared.currentDiskUsage,
            diskCapacity: apiURLCache.diskCapacity + BiliAPIResponseDiskCache.shared.capacityBytes)
    }
    static func clearAPIURLCache(_ cache: URLCache = apiURLCache) {
        cache.removeAllCachedResponses()
    }
    static func clearAPIMemoryCache(_ cache: URLCache = apiURLCache) {
        let previousCapacity = cache.memoryCapacity
        guard previousCapacity > 0 else { return }
        cache.memoryCapacity = 0
        cache.memoryCapacity = previousCapacity
    }
    static func removeLegacyImageURLCacheDirectoryIfExists() {
        imageURLCache.removeAllCachedResponses()
        if FileManager.default.fileExists(atPath: legacyImageURLCacheDirectoryURL.path) {
            try? FileManager.default.removeItem(at: legacyImageURLCacheDirectoryURL)
        }
    }
    static func derivedOrigin(from referer: String) -> String {
        let trimmed = referer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let components = URLComponents(string: trimmed),
            let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = components.host?.lowercased(), !host.isEmpty
        else { return "https://www.bilibili.com" }
        if let port = components.port, !((scheme == "http" && port == 80) || (scheme == "https" && port == 443)) {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }
    static func apiHeaders(referer: String, userAgent: String?, cookieHeader: String) -> [String: String] {
        ["User-Agent": userAgent ?? mobileUserAgent, "Referer": referer, "Origin": derivedOrigin(from: referer),
            "Accept": "application/json, text/plain, */*", "Accept-Language": "zh-CN,zh;q=0.9",
            "Accept-Encoding": responseCompressionHeader, "Cookie": cookieHeader]
    }
    static func imageHeaders() -> [String: String] {
        ["Referer": "https://www.bilibili.com/", "User-Agent": imageUserAgent,
            "Accept": "image/avif,image/webp,image/apng,image/*,*/*;q=0.8", "Accept-Language": "zh-CN,zh;q=0.9"]
    }
    static func playbackHeaders(referer: String, cookieHeader: String?) -> [String: String] {
        var headers = ["User-Agent": mobileUserAgent, "Referer": referer, "Accept": "*/*",
            "Accept-Language": "zh-CN,zh;q=0.9"]
        if let cookieHeader, !cookieHeader.isEmpty { headers["Cookie"] = cookieHeader }
        return headers
    }
}
