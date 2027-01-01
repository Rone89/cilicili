import CryptoKit
import Foundation
import OSLog
import Security

nonisolated enum BiliRiskControlIdentity: Sendable {
    private static let auroraKey = Array("ad1va46a7lza".utf8)
    private static let webTicketKey = SymmetricKey(data: Data("XgwSnGZ1p".utf8))
    private static let pngIENDBytes: [UInt8] = [0, 0, 0, 0, 73, 69, 78, 68]

    static func generateAppBuvid(randomBytes: [UInt8]? = nil) -> String {
        let bytes: [UInt8]
        if let randomBytes, randomBytes.count >= 16 {
            bytes = Array(randomBytes.prefix(16))
        } else if let randomBytes, !randomBytes.isEmpty {
            var padded = [UInt8]()
            padded.reserveCapacity(16)
            while padded.count < 16 { padded.append(contentsOf: randomBytes) }
            bytes = Array(padded.prefix(16))
        } else {
            var generated = [UInt8](repeating: 0, count: 16)
            if SecRandomCopyBytes(kSecRandomDefault, generated.count, &generated) != errSecSuccess {
                generated = (0..<16).map { _ in UInt8.random(in: 0...255) }
            }
            bytes = generated
        }
        let md5Str = BiliFormatters.lowercaseHex(Insecure.MD5.hash(data: Data(bytes))).uppercased()
        let chars = Array(md5Str)
        return "XY\(chars[2])\(chars[12])\(chars[22])\(md5Str)"
    }

    static func isValidAppBuvid(_ value: String) -> Bool {
        value.range(of: #"^XY[0-9A-F]{35}$"#, options: .regularExpression) != nil
    }

    static func generateWebUUID(now: Date = Date(), randomBytes: [UInt8]? = nil) -> String {
        let uuidString: String
        if let randomBytes, randomBytes.count >= 16 {
            let tuple = (
                randomBytes[0], randomBytes[1], randomBytes[2], randomBytes[3],
                randomBytes[4], randomBytes[5], randomBytes[6], randomBytes[7],
                randomBytes[8], randomBytes[9], randomBytes[10], randomBytes[11],
                randomBytes[12], randomBytes[13], randomBytes[14], randomBytes[15]
            )
            uuidString = UUID(uuid: tuple).uuidString.uppercased()
        } else {
            uuidString = UUID().uuidString.uppercased()
        }
        let ms = abs(Int64(now.timeIntervalSince1970 * 1000))
        let suffix = String(format: "%05lld", ms % 100_000)
        return "\(uuidString)\(suffix)infoc"
    }

    static func isValidWebUUID(_ value: String) -> Bool {
        value.range(
            of: #"^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}[0-9]{5}infoc$"#,
            options: .regularExpression) != nil
    }

    static func generateBLSID(now: Date = Date(), randomHex: String? = nil) -> String {
        let prefix: String
        if let randomHex, randomHex.count >= 8 {
            prefix = String(randomHex.prefix(8)).uppercased()
        } else {
            var bytes = [UInt8](repeating: 0, count: 4)
            if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
                bytes = (0..<4).map { _ in UInt8.random(in: 0...255) }
            }
            prefix = BiliFormatters.lowercaseHex(bytes).uppercased()
        }
        let ms = max(0, Int64(now.timeIntervalSince1970 * 1000))
        return "\(prefix)_\(String(ms, radix: 16, uppercase: true))"
    }

    static func isValidBLSID(_ value: String) -> Bool {
        value.range(of: #"^[0-9A-F]{8}_[0-9A-F]+$"#, options: .regularExpression) != nil
    }

    static func auroraEid(for mid: String) -> String {
        let trimmed = mid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "0" else { return "" }
        let input = Array(trimmed.utf8)
        var xored = [UInt8]()
        xored.reserveCapacity(input.count)
        for index in input.indices {
            xored.append(input[index] ^ auroraKey[index % auroraKey.count])
        }
        var encoded = Data(xored).base64EncodedString()
        while encoded.hasSuffix("=") {
            encoded.removeLast()
        }
        return encoded
    }

    static func webTicketHexSign(timestamp: Int64) -> String {
        let message = Data("ts\(timestamp)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: webTicketKey)
        return BiliFormatters.lowercaseHex(mac)
    }

    static func makeExClimbWuzhiPayloadJSON(randomBytes: [UInt8]? = nil) -> String {
        let bytes: [UInt8]
        if let randomBytes, randomBytes.count >= 36 {
            bytes = Array(randomBytes.prefix(36))
        } else if let randomBytes, !randomBytes.isEmpty {
            var padded = [UInt8]()
            padded.reserveCapacity(36)
            while padded.count < 36 {
                padded.append(contentsOf: randomBytes)
            }
            bytes = Array(padded.prefix(36))
        } else {
            var generated = [UInt8](repeating: 0, count: 36)
            if SecRandomCopyBytes(kSecRandomDefault, generated.count, &generated) != errSecSuccess {
                generated = (0..<36).map { _ in UInt8.random(in: 0...255) }
            }
            bytes = generated
        }
        var pngTail = [UInt8]()
        pngTail.reserveCapacity(44)
        pngTail.append(contentsOf: bytes.prefix(32))
        pngTail.append(contentsOf: pngIENDBytes)
        pngTail.append(contentsOf: bytes.suffix(4))
        let base64 = Data(pngTail).base64EncodedString()
        let randPngEnd = String(base64.suffix(50))
        let payloadObject: [String: Any] = [
            "3064": 1,
            "39c8": "333.1387.fp.risk",
            "3c43": [
                "adca": "Win32",
                "bfe9": randPngEnd,
            ],
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payloadObject, options: [.sortedKeys]),
            let json = String(data: data, encoding: .utf8)
        {
            return json
        }
        return #"{"3064":1,"39c8":"333.1387.fp.risk","3c43":{"adca":"Win32","bfe9":"\#(randPngEnd)"}}"#
    }

    static func stableFingerprintHex(seed: String, length: Int) -> String {
        guard length > 0 else { return "" }
        var output = String()
        output.reserveCapacity(length)
        var round = 0
        while output.count < length {
            let material = round == 0 ? seed : "\(seed)#\(round)"
            let digest = SHA256.hash(data: Data(material.utf8))
            output.append(BiliFormatters.lowercaseHex(digest))
            round += 1
        }
        return String(output.prefix(length))
    }
}

private nonisolated struct FingerSPIPayload: Decodable, Sendable {
    let b3: String?
    let b4: String?
    enum CodingKeys: String, CodingKey {
        case b3 = "b_3"
        case b4 = "b_4"
    }
}

private nonisolated struct WebTicketPayload: Decodable, Sendable {
    let ticket: String?
    let createdAt: Int64?
    let ttl: Int64?
    enum CodingKeys: String, CodingKey {
        case ticket
        case createdAt = "created_at"
        case ttl
    }
}

nonisolated extension BiliAPIClient {
    private static let webTicketRefreshLeadTime: TimeInterval = 6 * 60 * 60
    private static let riskLogger = Logger(subsystem: "cc.bili", category: "RiskControl")

    func fetchFingerSPI() async -> [String: String] {
        let context = await transportRequestContext(purpose: .main)
        let cookieHeader = context.isLoggedIn ? context.cookieHeader : context.anonymousCookieHeader
        do {
            let request = try await makeRequest(
                base: baseURL, path: "/x/frontend/finger/spi", query: [:],
                referer: "https://www.bilibili.com/", userAgent: Self.webUserAgent,
                cookieHeader: cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData)
            let (data, _) = try await data(for: request, priority: URLSessionTask.defaultPriority, retryPolicy: .api)
            guard !data.isEmpty else { return [:] }
            let response: BiliResponse<FingerSPIPayload> = try await Self.decode(
                data, priority: URLSessionTask.defaultPriority)
            guard response.code == 0, let payload = response.payload else { return [:] }
            var cookies = [String: String]()
            if let b3 = payload.b3?.trimmedNil { cookies["buvid3"] = b3 }
            if let b4 = payload.b4?.trimmedNil { cookies["buvid4"] = b4 }
            if !cookies.isEmpty {
                cookies["b_nut"] = String(Int64(Date().timeIntervalSince1970))
            }
            return cookies
        } catch {
            return [:]
        }
    }

    func fetchWebTicket(csrf: String, now: Date = Date(), cookieHeader: String? = nil) async -> [String: String] {
        let timestamp = Int64(now.timeIntervalSince1970)
        let hexSign = BiliRiskControlIdentity.webTicketHexSign(timestamp: timestamp)
        let query = [
            "key_id": "ec02",
            "hexsign": hexSign,
            "context[ts]": String(timestamp),
            "csrf": csrf,
        ]
        do {
            var request = try await makeRequest(
                base: baseURL,
                path: "/bapis/bilibili.api.ticket.v1.Ticket/GenWebTicket",
                query: query,
                referer: "https://www.bilibili.com/",
                userAgent: Self.webUserAgent,
                cookieHeader: cookieHeader,
                cachePolicy: .reloadIgnoringLocalCacheData)
            request.httpMethod = "POST"
            request.httpBody = Data()
            let (data, _) = try await data(for: request, priority: URLSessionTask.defaultPriority, retryPolicy: .api)
            guard !data.isEmpty else { return [:] }
            let response: BiliResponse<WebTicketPayload> = try await Self.decode(
                data, priority: URLSessionTask.defaultPriority)
            guard response.code == 0, let payload = response.payload,
                let ticket = payload.ticket?.trimmedNil
            else {
                Self.riskLogger.notice(
                    "GenWebTicket rejected code=\(response.code, privacy: .public) hasTicket=\(response.payload?.ticket?.trimmedNil != nil, privacy: .public)"
                )
                return [:]
            }
            let createdAt = payload.createdAt ?? timestamp
            let ttl = payload.ttl ?? 259_200
            return [
                "bili_ticket": ticket,
                "bili_ticket_expires": String(createdAt + ttl),
            ]
        } catch {
            Self.riskLogger.notice("GenWebTicket error")
            return [:]
        }
    }

    func activateBuvidWithExClimbWuzhi() async -> Bool {
        let context = await transportRequestContext(purpose: .main)
        let cookieHeader = context.isLoggedIn ? context.cookieHeader : context.anonymousCookieHeader
        do {
            var request = try await makeRequest(
                base: baseURL, path: "/x/internal/gaia-gateway/ExClimbWuzhi", query: [:],
                referer: "https://www.bilibili.com/", userAgent: Self.webUserAgent,
                cookieHeader: cookieHeader, cachePolicy: .reloadIgnoringLocalCacheData)
            request.httpMethod = "POST"
            request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            let bodyObject = ["payload": BiliRiskControlIdentity.makeExClimbWuzhiPayloadJSON()]
            request.httpBody = try JSONSerialization.data(withJSONObject: bodyObject, options: [])
            let (data, _) = try await data(for: request, priority: URLSessionTask.defaultPriority, retryPolicy: .api)
            guard !data.isEmpty else { return false }
            let response: BiliResponse<EmptyPayload> = try await Self.decode(
                data, priority: URLSessionTask.defaultPriority)
            return response.code == 0
        } catch {
            return false
        }
    }

    func ensureRiskControlSessionReady(force: Bool = false) async {
        while true {
            let taskID = UUID()
            let (task, isOwner) = await state.joinOrStartRiskControlTask(id: taskID) {
                Task<Void, Never> { [self] in
                    await self.performRiskControlSessionBootstrap(force: force)
                    await self.state.clearInFlightRiskControlTask(id: taskID)
                }
            }
            await task.value
            if isOwner || !force { return }
        }
    }

    func ensureRiskControlSessionReadyIfNeededForWrite() async {
        guard autoEnsureRiskControlBeforeWrite else { return }
        let context = await transportRequestContext(purpose: .main)
        let mid = Self.cookieValue(named: "DedeUserID", in: context.cookieHeader)
        let cookies = sessionStore.threadSafeCookieSnapshot(forAccountMID: mid)
        let buvid3 = cookies["buvid3"] ?? ""
        let activationKey = "\(mid ?? "anon")|\(buvid3)"
        let needsSPI = !SessionStore.isStandardBuvid3(buvid3)
            || cookies["buvid4"]?.trimmedNil == nil
            || cookies["b_nut"]?.trimmedNil == nil
        let needsWebIDs = cookies["_uuid"]?.trimmedNil == nil || cookies["b_lsid"]?.trimmedNil == nil
        let needsTicket = Self.needsWebTicketRefresh(cookies: cookies, now: Date())
        let isActivated = await state.isRiskControlActivated(for: activationKey)
        if !needsSPI && !needsWebIDs && !needsTicket && isActivated {
            return
        }
        await ensureRiskControlSessionReady(force: false)
    }

    private func performRiskControlSessionBootstrap(force: Bool) async {
        let now = Date()
        let initialContext = await transportRequestContext(purpose: .main)
        let mid = Self.cookieValue(named: "DedeUserID", in: initialContext.cookieHeader)
        var cookies = sessionStore.threadSafeCookieSnapshot(forAccountMID: mid)

        var spiAttempted = false
        var spiOK = false
        let needsSPI = force
            || !SessionStore.isStandardBuvid3(cookies["buvid3"] ?? "")
            || cookies["buvid4"]?.trimmedNil == nil
            || cookies["b_nut"]?.trimmedNil == nil
        if needsSPI {
            spiAttempted = true
            let spiCookies = await fetchFingerSPI()
            if !spiCookies.isEmpty {
                spiOK = true
                var toMerge = spiCookies
                let latestCookies = sessionStore.threadSafeCookieSnapshot(forAccountMID: mid)
                if let existingBNut = latestCookies["b_nut"]?.trimmedNil, !existingBNut.isEmpty {
                    toMerge["b_nut"] = existingBNut
                }
                await sessionStore.mergeDeviceFingerprintCookies(toMerge, forAccountMID: mid)
                cookies = sessionStore.threadSafeCookieSnapshot(forAccountMID: mid)
            }
        }

        var missingWebIDs = [String: String]()
        if cookies["_uuid"]?.trimmedNil == nil {
            missingWebIDs["_uuid"] = BiliRiskControlIdentity.generateWebUUID(now: now)
        }
        if cookies["b_lsid"]?.trimmedNil == nil {
            missingWebIDs["b_lsid"] = BiliRiskControlIdentity.generateBLSID(now: now)
        }
        if !missingWebIDs.isEmpty {
            await sessionStore.mergeDeviceFingerprintCookies(missingWebIDs, forAccountMID: mid)
            cookies = sessionStore.threadSafeCookieSnapshot(forAccountMID: mid)
        }

        // Re-read context after merging SPI and web IDs so GenWebTicket sends the freshest cookies.
        let postSPIContext = await transportRequestContext(purpose: .main)
        var ticketAttempted = false
        var ticketOK = false
        if force || Self.needsWebTicketRefresh(cookies: cookies, now: now) {
            ticketAttempted = true
            let csrf = postSPIContext.csrfToken ?? cookies["bili_jct"] ?? ""
            let ticketCookieHeader =
                postSPIContext.isLoggedIn ? postSPIContext.cookieHeader : postSPIContext.anonymousCookieHeader
            let ticketCookies = await fetchWebTicket(csrf: csrf, now: now, cookieHeader: ticketCookieHeader)
            if !ticketCookies.isEmpty {
                ticketOK = true
                await sessionStore.mergeResponseCookies(ticketCookies, forAccountMID: mid)
                cookies = sessionStore.threadSafeCookieSnapshot(forAccountMID: mid)
            }
        }

        var wuzhiAttempted = false
        var wuzhiOK = false
        let finalBuvid3 = cookies["buvid3"] ?? ""
        let activationKey = "\(mid ?? "anon")|\(finalBuvid3)"
        let alreadyActivated = await state.isRiskControlActivated(for: activationKey)
        if force || !alreadyActivated {
            wuzhiAttempted = true
            if await activateBuvidWithExClimbWuzhi() {
                wuzhiOK = true
                await state.markRiskControlActivated(for: activationKey)
            }
        }
        Self.riskLogger.notice(
            "bootstrap force=\(force, privacy: .public) spiAttempted=\(spiAttempted, privacy: .public) spiOK=\(spiOK, privacy: .public) ticketAttempted=\(ticketAttempted, privacy: .public) ticketOK=\(ticketOK, privacy: .public) wuzhiAttempted=\(wuzhiAttempted, privacy: .public) wuzhiOK=\(wuzhiOK, privacy: .public) hasBuvid3=\(SessionStore.isStandardBuvid3(cookies["buvid3"] ?? ""), privacy: .public) hasBuvid4=\(cookies["buvid4"]?.trimmedNil != nil, privacy: .public) hasBNut=\(cookies["b_nut"]?.trimmedNil != nil, privacy: .public) hasTicket=\(cookies["bili_ticket"]?.trimmedNil != nil, privacy: .public) hasUUID=\(cookies["_uuid"]?.trimmedNil != nil, privacy: .public) hasBLSID=\(cookies["b_lsid"]?.trimmedNil != nil, privacy: .public)"
        )
    }

    static func needsWebTicketRefresh(cookies: [String: String], now: Date) -> Bool {
        guard let ticket = cookies["bili_ticket"]?.trimmedNil, !ticket.isEmpty else { return true }
        guard let expiresRaw = cookies["bili_ticket_expires"]?.trimmedNil,
            let expiresTimestamp = TimeInterval(expiresRaw)
        else { return true }
        return expiresTimestamp - now.timeIntervalSince1970 < webTicketRefreshLeadTime
    }

    func captureResponseCookies(from response: URLResponse, for request: URLRequest) async {
        guard let httpResponse = response as? HTTPURLResponse,
            let url = response.url ?? request.url,
            Self.isBilibiliCookieDomain(url.host)
        else { return }
        let headers = httpResponse.allHeaderFields.reduce(into: [String: String]()) { result, field in
            let key = (field.key as? String) ?? String(describing: field.key)
            let value = (field.value as? String) ?? String(describing: field.value)
            result[key] = value
        }
        let parsedCookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        guard !parsedCookies.isEmpty else { return }
        let writeback = parsedCookies.reduce(into: [String: String]()) { result, cookie in
            guard cookie.domain.localizedCaseInsensitiveContains("bilibili.com"),
                SessionStore.responseWritebackCookieNames.contains(cookie.name),
                let value = cookie.value.trimmedNil
            else { return }
            result[cookie.name] = value
        }
        guard !writeback.isEmpty else { return }
        let requestCookieHeader = request.value(forHTTPHeaderField: "Cookie") ?? ""
        let requestAccountMID = Self.cookieValue(named: "DedeUserID", in: requestCookieHeader)
        await sessionStore.mergeResponseCookies(writeback, forAccountMID: requestAccountMID)
    }

    static func isBilibiliCookieDomain(_ host: String?) -> Bool {
        guard let normalized = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !normalized.isEmpty
        else { return false }
        return normalized == "bilibili.com" || normalized.hasSuffix(".bilibili.com")
    }
}
