import AVFoundation
import Combine
import Darwin
import Foundation
import Network
import OSLog

// MARK: - DLNA Models

nonisolated struct DLNADevice: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let friendlyName: String
    let manufacturer: String?
    let modelName: String?
    let locationURL: URL
    let avTransportControlURL: URL
    let renderingControlURL: URL?

    var hostIP: String { locationURL.host ?? locationURL.absoluteString }

    var subtitleText: String {
        let model = modelName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let model, !model.isEmpty, model != friendlyName {
            return "\(model) · \(hostIP)"
        }
        return hostIP
    }
}

nonisolated enum DLNATransportState: String, Equatable, Sendable {
    case playing = "PLAYING"
    case paused = "PAUSED_PLAYBACK"
    case transitioning = "TRANSITIONING"
    case stopped = "STOPPED"
    case noMedia = "NO_MEDIA_PRESENT"
    case unknown = "UNKNOWN"

    var displayTitle: String {
        switch self {
        case .playing: "投屏播放中"
        case .paused: "投屏已暂停"
        case .transitioning: "设备缓冲中…"
        case .stopped: "已停止"
        case .noMedia: "未加载媒体"
        case .unknown: "已连接"
        }
    }

    init(rawState: String) {
        let normalized = rawState.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self = Self(rawValue: normalized) ?? .unknown
    }
}

nonisolated struct DLNAPositionInfo: Equatable, Sendable {
    let relativeTime: TimeInterval
    let duration: TimeInterval

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(relativeTime / duration, 0), 1)
    }
}

nonisolated struct CastQualityOption: Identifiable, Equatable, Hashable, Sendable {
    let qn: Int
    let title: String
    let badge: String?

    var id: Int { qn }

    init(qn: Int, title: String, badge: String? = nil) {
        self.qn = qn
        self.title = title
        self.badge = badge
    }

    static func defaultVODTitle(for quality: Int) -> String {
        switch quality {
        case 127: return "8K 超高清"
        case 126: return "杜比视界"
        case 125: return "HDR 真彩"
        case 120: return "4K 超清"
        case 116: return "1080P 60帧"
        case 112: return "1080P 高码率"
        case 80: return "1080P 高清"
        case 74: return "720P 60帧"
        case 64: return "720P 高清"
        case 32: return "480P 清晰"
        case 16: return "360P 流畅"
        default: return "清晰度 \(quality)"
        }
    }

    static func normalized(_ options: [CastQualityOption]) -> [CastQualityOption] {
        var byQN: [Int: CastQualityOption] = [:]
        for option in options where option.qn > 0 {
            let trimmedTitle = option.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = trimmedTitle.isEmpty ? defaultVODTitle(for: option.qn) : trimmedTitle
            let trimmedBadge = option.badge?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedBadge = (trimmedBadge?.isEmpty == false) ? trimmedBadge : nil
            if let existing = byQN[option.qn] {
                if existing.badge == nil, resolvedBadge != nil {
                    byQN[option.qn] = CastQualityOption(qn: option.qn, title: existing.title, badge: resolvedBadge)
                }
            } else {
                byQN[option.qn] = CastQualityOption(qn: option.qn, title: resolvedTitle, badge: resolvedBadge)
            }
        }
        return byQN.values.sorted { $0.qn > $1.qn }
    }

    static func vodOptions(
        from data: PlayURLData,
        fallbackQuality: Int? = nil,
        fallbackTitle: String? = nil
    ) -> [CastQualityOption] {
        var collected: [CastQualityOption] = []
        var supportMap: [Int: PlaySupportFormat] = [:]
        if let formats = data.supportFormats {
            for format in formats {
                if let qn = format.quality, qn > 0, supportMap[qn] == nil {
                    supportMap[qn] = format
                }
            }
        }

        if let qualities = data.acceptQuality {
            let descriptions = data.acceptDescription ?? []
            for (index, qn) in qualities.enumerated() where qn > 0 {
                let rawDesc = descriptions.indices.contains(index)
                    ? descriptions[index].trimmingCharacters(in: .whitespacesAndNewlines)
                    : ""
                let support = supportMap[qn]
                let title = !rawDesc.isEmpty ? rawDesc : (support?.title ?? defaultVODTitle(for: qn))
                collected.append(CastQualityOption(qn: qn, title: title, badge: support?.badge))
            }
        } else if let formats = data.supportFormats {
            for format in formats {
                if let qn = format.quality, qn > 0 {
                    collected.append(
                        CastQualityOption(qn: qn, title: format.title ?? defaultVODTitle(for: qn), badge: format.badge)
                    )
                }
            }
        }

        let effectiveFallbackQN = data.quality ?? fallbackQuality
        if let qn = effectiveFallbackQN, qn > 0, !collected.contains(where: { $0.qn == qn }) {
            let support = supportMap[qn]
            let cleanedFallbackTitle = fallbackTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (cleanedFallbackTitle?.isEmpty == false ? cleanedFallbackTitle : nil)
                ?? support?.title
                ?? defaultVODTitle(for: qn)
            collected.append(CastQualityOption(qn: qn, title: resolvedTitle, badge: support?.badge))
        }

        return normalized(collected)
    }
}

nonisolated struct DLNAActiveCastMedia: Equatable, Sendable {
    let mediaKey: String
    let title: String
    let authorName: String?
    let qualityTitle: String?
    let actualQuality: Int?
    let availableQualities: [CastQualityOption]
    let coverURL: URL?
    let coverFallbackURL: URL?
    let isLive: Bool

    init(
        mediaKey: String,
        title: String,
        authorName: String?,
        qualityTitle: String?,
        actualQuality: Int? = nil,
        availableQualities: [CastQualityOption] = [],
        coverURL: URL?,
        coverFallbackURL: URL?,
        isLive: Bool
    ) {
        self.mediaKey = mediaKey
        self.title = title
        self.authorName = authorName
        self.qualityTitle = qualityTitle
        self.actualQuality = actualQuality
        self.availableQualities = availableQualities
        self.coverURL = coverURL
        self.coverFallbackURL = coverFallbackURL
        self.isLive = isLive
    }
}

nonisolated enum DLNACastError: LocalizedError, Equatable, Sendable {
    case unsupportedDevice
    case soapFault(statusCode: Int, detail: String?)
    case localNetworkRestricted
    case noLocalWiFiInterface
    case proxyStartFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedDevice:
            "这台设备暂不支持视频投屏"
        case .soapFault:
            "电视暂时无法播放此视频，可在右上角「···」开启「本机中转播放」后重试"
        case .localNetworkRestricted:
            "未获得本地网络权限，请在系统设置中开启后重试"
        case .noLocalWiFiInterface:
            "未连接到 Wi-Fi，请将手机与电视连接至同一 Wi-Fi 后重试"
        case .proxyStartFailed:
            "本机中转播放启动失败，请检查 Wi-Fi 连接后重试"
        }
    }
}

// MARK: - Protocol Helpers (Pure & Unit-Testable)

nonisolated enum DLNACastingProtocolHelpers {
    static let avTransportServiceType = "urn:schemas-upnp-org:service:AVTransport:1"
    static let renderingControlServiceType = "urn:schemas-upnp-org:service:RenderingControl:1"
    static let ssdpMulticastHost = "239.255.255.250"
    static let ssdpPort: UInt16 = 1900

    static func ssdpSearchPayloads() -> [Data] {
        let targets = [
            "urn:schemas-upnp-org:device:MediaRenderer:1",
            avTransportServiceType,
            "ssdp:all",
        ]
        return targets.map { st in
            let request = [
                "M-SEARCH * HTTP/1.1",
                "HOST: \(ssdpMulticastHost):\(ssdpPort)",
                "MAN: \"ssdp:discover\"",
                "MX: 2",
                "ST: \(st)",
                "USER-AGENT: iOS/26 UPnP/1.1 cilicili/2.1",
                "",
                "",
            ].joined(separator: "\r\n")
            return Data(request.utf8)
        }
    }

    static func parseSSDPResponse(_ data: Data) -> (location: URL, usn: String?, st: String?)? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        var locationValue: String?
        var usnValue: String?
        var stValue: String?
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "location":
                if locationValue == nil, !value.isEmpty { locationValue = value }
            case "usn":
                if usnValue == nil, !value.isEmpty { usnValue = value }
            case "st":
                if stValue == nil, !value.isEmpty { stValue = value }
            default:
                break
            }
        }
        guard let locationValue, let url = URL(string: locationValue),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return nil }
        return (url, usnValue, stValue)
    }

    /// Normalizes legacy Lebo / UPnP control URLs (matching PiliPlus `normalizeLegacyDlnaControlUrls`).
    static func resolveControlURL(_ rawPath: String, baseURL: URL) -> URL? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized: String
        if trimmed.hasPrefix("_urn:schemas-upnp-org:service:") {
            normalized = "./\(trimmed)"
        } else {
            normalized = trimmed
        }
        if normalized.lowercased().hasPrefix("http://") || normalized.lowercased().hasPrefix("https://") {
            return URL(string: normalized)
        }
        if normalized.hasPrefix("/") {
            var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: true)
            components?.path = normalized
            components?.query = nil
            components?.fragment = nil
            return components?.url
        }
        return URL(string: normalized, relativeTo: baseURL)?.absoluteURL
    }

    static func parseDeviceDescriptionXML(_ data: Data, locationURL: URL) -> DLNADevice? {
        let parserDelegate = UPnPDeviceXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = parserDelegate
        guard parser.parse() else { return nil }

        let baseURL = parserDelegate.urlBase.flatMap { URL(string: $0) } ?? locationURL
        guard let avService = parserDelegate.services.first(where: {
            $0.serviceType.localizedCaseInsensitiveContains("AVTransport")
        }),
            let avControlURL = resolveControlURL(avService.controlURL, baseURL: baseURL)
        else { return nil }

        let renderingControlURL = parserDelegate.services
            .first(where: { $0.serviceType.localizedCaseInsensitiveContains("RenderingControl") })
            .flatMap { resolveControlURL($0.controlURL, baseURL: baseURL) }

        let friendlyName = parserDelegate.friendlyName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (friendlyName?.isEmpty == false) ? friendlyName! : (locationURL.host ?? "DLNA 设备")
        let udn = parserDelegate.udn?.trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceID = (udn?.isEmpty == false) ? udn! : locationURL.absoluteString

        let manufacturer = parserDelegate.manufacturer?.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = parserDelegate.modelName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return DLNADevice(
            id: deviceID,
            friendlyName: resolvedName,
            manufacturer: manufacturer?.isEmpty == false ? manufacturer : nil,
            modelName: modelName?.isEmpty == false ? modelName : nil,
            locationURL: locationURL,
            avTransportControlURL: avControlURL,
            renderingControlURL: renderingControlURL
        )
    }

    static func xmlEscape(_ string: String) -> String {
        var result = string
        result = result.replacingOccurrences(of: "&", with: "&amp;")
        result = result.replacingOccurrences(of: "<", with: "&lt;")
        result = result.replacingOccurrences(of: ">", with: "&gt;")
        result = result.replacingOccurrences(of: "\"", with: "&quot;")
        result = result.replacingOccurrences(of: "'", with: "&apos;")
        return result
    }

    static func buildDIDLLiteMetadata(uri: URL, title: String, mimeType: String, isLive: Bool) -> String {
        let escapedTitle = xmlEscape(title.isEmpty ? "cilicili" : title)
        let escapedURI = xmlEscape(uri.absoluteString)
        let escapedMime = xmlEscape(mimeType)
        let upnpClass = isLive ? "object.item.videoItem.videoBroadcast" : "object.item.videoItem"
        return """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" \
        xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">\
        <item id="0" parentID="-1" restricted="1">\
        <dc:title>\(escapedTitle)</dc:title>\
        <upnp:class>\(upnpClass)</upnp:class>\
        <res protocolInfo="http-get:*:\(escapedMime):*">\(escapedURI)</res>\
        </item>\
        </DIDL-Lite>
        """
    }

    static func buildSOAPEnvelope(serviceType: String, action: String, body: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>\
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
        s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">\
        <s:Body>\
        <u:\(action) xmlns:u="\(serviceType)">\(body)</u:\(action)>\
        </s:Body>\
        </s:Envelope>
        """
    }

    static func formatDLNATime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.isFinite ? seconds.rounded(.down) : 0))
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, secs)
    }

    static func parseDLNATime(_ raw: String) -> TimeInterval? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.uppercased() != "NOT_IMPLEMENTED" else { return nil }
        let parts = trimmed.split(separator: ":")
        guard parts.count == 3,
              let h = Double(parts[0]),
              let m = Double(parts[1]),
              let s = Double(parts[2]),
              h >= 0, m >= 0, s >= 0
        else { return nil }
        return h * 3600 + m * 60 + s
    }

    static func parsePositionInfoXML(_ data: Data) -> DLNAPositionInfo? {
        let values = SimpleXMLElementExtractor.extract(from: data, keys: ["RelTime", "TrackDuration"])
        guard let relRaw = values["RelTime"], let rel = parseDLNATime(relRaw) else { return nil }
        let duration = values["TrackDuration"].flatMap(parseDLNATime) ?? 0
        return DLNAPositionInfo(relativeTime: rel, duration: duration)
    }

    static func parseTransportInfoXML(_ data: Data) -> DLNATransportState? {
        let values = SimpleXMLElementExtractor.extract(from: data, keys: ["CurrentTransportState"])
        guard let stateRaw = values["CurrentTransportState"] else { return nil }
        return DLNATransportState(rawState: stateRaw)
    }

    static func parseVolumeXML(_ data: Data) -> Int? {
        let values = SimpleXMLElementExtractor.extract(from: data, keys: ["CurrentVolume"])
        guard let raw = values["CurrentVolume"], let value = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return nil }
        return min(max(value, 0), 100)
    }

    static func localWiFiIPv4Info() -> (address: String, broadcast: String?)? {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else { return nil }
        defer { freeifaddrs(ifaddrPointer) }

        var fallback: (String, String?)?
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let ptr = cursor {
            let interface = ptr.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp, !isLoopback, let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostBuffer,
                    socklen_t(hostBuffer.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                ) == 0 {
                    let ip = String(cString: hostBuffer)
                    let name = String(cString: interface.ifa_name)
                    var broadcastIP: String?
                    if let dstAddr = interface.ifa_dstaddr, (flags & IFF_BROADCAST) != 0 {
                        var bBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        if getnameinfo(
                            dstAddr,
                            socklen_t(dstAddr.pointee.sa_len),
                            &bBuffer,
                            socklen_t(bBuffer.count),
                            nil,
                            0,
                            NI_NUMERICHOST
                        ) == 0 {
                            broadcastIP = String(cString: bBuffer)
                        }
                    }
                    if name == "en0" { return (ip, broadcastIP) }
                    if name.hasPrefix("en"), fallback == nil { fallback = (ip, broadcastIP) }
                }
            }
            cursor = interface.ifa_next
        }
        return fallback
    }
}

private nonisolated final class UPnPDeviceXMLParser: NSObject, XMLParserDelegate {
    struct ServiceRecord {
        let serviceType: String
        let controlURL: String
    }

    var urlBase: String?
    var friendlyName: String?
    var manufacturer: String?
    var modelName: String?
    var udn: String?
    var services: [ServiceRecord] = []

    private var elementStack: [String] = []
    private var currentText = ""
    private var insideService = false
    private var currentServiceType = ""
    private var currentControlURL = ""

    func parser(
        _: XMLParser, didStartElement elementName: String, namespaceURI _: String?,
        qualifiedName _: String?, attributes _: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        elementStack.append(localName)
        currentText = ""
        if localName == "service" {
            insideService = true
            currentServiceType = ""
            currentControlURL = ""
        }
    }

    func parser(_: XMLParser, foundCharacters string: String) {
        currentText.append(string)
    }

    func parser(
        _: XMLParser, didEndElement elementName: String, namespaceURI _: String?, qualifiedName _: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let value = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if insideService {
            if localName == "serviceType" {
                currentServiceType = value
            } else if localName == "controlURL" {
                currentControlURL = value
            } else if localName == "service" {
                if !currentServiceType.isEmpty, !currentControlURL.isEmpty {
                    services.append(ServiceRecord(serviceType: currentServiceType, controlURL: currentControlURL))
                }
                insideService = false
            }
        } else {
            let parent = elementStack.dropLast().last
            if localName == "URLBase", urlBase == nil, !value.isEmpty {
                urlBase = value
            } else if parent == "device" {
                switch localName {
                case "friendlyName" where friendlyName == nil && !value.isEmpty:
                    friendlyName = value
                case "manufacturer" where manufacturer == nil && !value.isEmpty:
                    manufacturer = value
                case "modelName" where modelName == nil && !value.isEmpty:
                    modelName = value
                case "UDN" where udn == nil && !value.isEmpty:
                    udn = value
                default:
                    break
                }
            }
        }

        if !elementStack.isEmpty { elementStack.removeLast() }
        currentText = ""
    }
}

private nonisolated final class SimpleXMLElementExtractor: NSObject, XMLParserDelegate {
    private let targetKeys: Set<String>
    private var captured: [String: String] = [:]
    private var currentKey: String?
    private var currentText = ""

    private init(keys: Set<String>) {
        self.targetKeys = keys
    }

    nonisolated static func extract(from data: Data, keys: [String]) -> [String: String] {
        let extractor = SimpleXMLElementExtractor(keys: Set(keys))
        let parser = XMLParser(data: data)
        parser.delegate = extractor
        _ = parser.parse()
        return extractor.captured
    }

    func parser(
        _: XMLParser, didStartElement elementName: String, namespaceURI _: String?,
        qualifiedName _: String?, attributes _: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if targetKeys.contains(localName) {
            currentKey = localName
            currentText = ""
        } else {
            currentKey = nil
        }
    }

    func parser(_: XMLParser, foundCharacters string: String) {
        if currentKey != nil { currentText.append(string) }
    }

    func parser(
        _: XMLParser, didEndElement elementName: String, namespaceURI _: String?, qualifiedName _: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if currentKey == localName {
            captured[localName] = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            currentKey = nil
            currentText = ""
        }
    }
}

// MARK: - SOAP Client

private nonisolated final class DLNASOAPClient: Sendable {
    private let session: URLSession

    nonisolated init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    nonisolated func fetchDeviceDescription(from locationURL: URL) async throws -> DLNADevice {
        var request = URLRequest(url: locationURL)
        request.timeoutInterval = 4
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw DLNACastError.unsupportedDevice
        }
        guard let device = DLNACastingProtocolHelpers.parseDeviceDescriptionXML(data, locationURL: locationURL) else {
            throw DLNACastError.unsupportedDevice
        }
        return device
    }

    nonisolated func setAVTransportURI(
        on device: DLNADevice, uri: URL, title: String, mimeType: String, isLive: Bool
    ) async throws {
        let metadata = DLNACastingProtocolHelpers.buildDIDLLiteMetadata(
            uri: uri, title: title, mimeType: mimeType, isLive: isLive)
        let escapedURI = DLNACastingProtocolHelpers.xmlEscape(uri.absoluteString)
        let bodyWithMeta =
            "<InstanceID>0</InstanceID><CurrentURI>\(escapedURI)</CurrentURI>"
            + "<CurrentURIMetaData>\(DLNACastingProtocolHelpers.xmlEscape(metadata))</CurrentURIMetaData>"
        do {
            _ = try await sendSOAP(
                to: device.avTransportControlURL,
                serviceType: DLNACastingProtocolHelpers.avTransportServiceType,
                action: "SetAVTransportURI",
                body: bodyWithMeta
            )
        } catch DLNACastError.soapFault {
            // Some legacy TV renderers reject DIDL-Lite metadata; retry with empty metadata.
            let bodyPlain = "<InstanceID>0</InstanceID><CurrentURI>\(escapedURI)</CurrentURI><CurrentURIMetaData></CurrentURIMetaData>"
            _ = try await sendSOAP(
                to: device.avTransportControlURL,
                serviceType: DLNACastingProtocolHelpers.avTransportServiceType,
                action: "SetAVTransportURI",
                body: bodyPlain
            )
        }
    }

    nonisolated func play(on device: DLNADevice) async throws {
        _ = try await sendSOAP(
            to: device.avTransportControlURL,
            serviceType: DLNACastingProtocolHelpers.avTransportServiceType,
            action: "Play",
            body: "<InstanceID>0</InstanceID><Speed>1</Speed>"
        )
    }

    nonisolated func pause(on device: DLNADevice) async throws {
        _ = try await sendSOAP(
            to: device.avTransportControlURL,
            serviceType: DLNACastingProtocolHelpers.avTransportServiceType,
            action: "Pause",
            body: "<InstanceID>0</InstanceID>"
        )
    }

    nonisolated func stop(on device: DLNADevice) async throws {
        _ = try await sendSOAP(
            to: device.avTransportControlURL,
            serviceType: DLNACastingProtocolHelpers.avTransportServiceType,
            action: "Stop",
            body: "<InstanceID>0</InstanceID>"
        )
    }

    nonisolated func seek(on device: DLNADevice, to seconds: TimeInterval) async throws {
        let target = DLNACastingProtocolHelpers.formatDLNATime(seconds)
        _ = try await sendSOAP(
            to: device.avTransportControlURL,
            serviceType: DLNACastingProtocolHelpers.avTransportServiceType,
            action: "Seek",
            body: "<InstanceID>0</InstanceID><Unit>REL_TIME</Unit><Target>\(target)</Target>"
        )
    }

    nonisolated func getPositionInfo(on device: DLNADevice) async throws -> DLNAPositionInfo? {
        let data = try await sendSOAP(
            to: device.avTransportControlURL,
            serviceType: DLNACastingProtocolHelpers.avTransportServiceType,
            action: "GetPositionInfo",
            body: "<InstanceID>0</InstanceID>"
        )
        return DLNACastingProtocolHelpers.parsePositionInfoXML(data)
    }

    nonisolated func getTransportInfo(on device: DLNADevice) async throws -> DLNATransportState? {
        let data = try await sendSOAP(
            to: device.avTransportControlURL,
            serviceType: DLNACastingProtocolHelpers.avTransportServiceType,
            action: "GetTransportInfo",
            body: "<InstanceID>0</InstanceID>"
        )
        return DLNACastingProtocolHelpers.parseTransportInfoXML(data)
    }

    nonisolated func getVolume(on device: DLNADevice) async throws -> Int? {
        guard let controlURL = device.renderingControlURL else { return nil }
        let data = try await sendSOAP(
            to: controlURL,
            serviceType: DLNACastingProtocolHelpers.renderingControlServiceType,
            action: "GetVolume",
            body: "<InstanceID>0</InstanceID><Channel>Master</Channel>"
        )
        return DLNACastingProtocolHelpers.parseVolumeXML(data)
    }

    nonisolated func setVolume(on device: DLNADevice, volume: Int) async throws {
        guard let controlURL = device.renderingControlURL else { return }
        let clamped = min(max(volume, 0), 100)
        _ = try await sendSOAP(
            to: controlURL,
            serviceType: DLNACastingProtocolHelpers.renderingControlServiceType,
            action: "SetVolume",
            body: "<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredVolume>\(clamped)</DesiredVolume>"
        )
    }

    nonisolated private func sendSOAP(
        to url: URL, serviceType: String, action: String, body: String
    ) async throws -> Data {
        let envelope = DLNACastingProtocolHelpers.buildSOAPEnvelope(
            serviceType: serviceType, action: action, body: body)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 6
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(serviceType)#\(action)\"", forHTTPHeaderField: "SOAPAction")
        request.httpBody = Data(envelope.utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DLNACastError.soapFault(statusCode: 0, detail: nil)
        }
        guard (200...299).contains(http.statusCode) else {
            let fault = SimpleXMLElementExtractor.extract(from: data, keys: ["errorDescription", "faultstring"])
            let detail = fault["errorDescription"] ?? fault["faultstring"]
            throw DLNACastError.soapFault(statusCode: http.statusCode, detail: detail)
        }
        return data
    }
}

// MARK: - Local LAN HTTP Range Proxy (for Bilibili Referer/User-Agent headers)

private nonisolated final class DLNALocalMediaProxyServer: @unchecked Sendable {
    private nonisolated final class StreamRelayState: @unchecked Sendable {
        static let maxBufferedBytes = 512 * 1024
        static let resumeThresholdBytes = 256 * 1024
        let connection: NWConnection
        let method: String
        let mimeType: String
        weak var task: URLSessionDataTask?
        private struct Counters: Sendable {
            var pendingBytes = 0
            var isSuspended = false
            var isFinished = false
            var isCancelled = false
        }
        private let counters = OSAllocatedUnfairLock(initialState: Counters())

        init(connection: NWConnection, method: String, mimeType: String, task: URLSessionDataTask) {
            self.connection = connection
            self.method = method
            self.mimeType = mimeType
            self.task = task
        }

        func markCancelled() {
            let taskToCancel = counters.withLock { c -> URLSessionDataTask? in
                guard !c.isCancelled else { return nil }
                c.isCancelled = true
                c.isSuspended = false
                return task
            }
            taskToCancel?.cancel()
            connection.cancel()
        }

        func enqueueChunk(_ data: Data) {
            guard !data.isEmpty else { return }
            let action = counters.withLock { c -> (shouldSend: Bool, shouldSuspend: Bool) in
                guard !c.isCancelled else { return (false, false) }
                c.pendingBytes += data.count
                let shouldSuspend = !c.isSuspended && c.pendingBytes >= Self.maxBufferedBytes
                if shouldSuspend { c.isSuspended = true }
                return (true, shouldSuspend)
            }
            guard action.shouldSend else { return }
            if action.shouldSuspend { task?.suspend() }
            let byteCount = data.count
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                self?.didProcessChunk(byteCount: byteCount, error: error)
            })
        }

        private func didProcessChunk(byteCount: Int, error: NWError?) {
            if error != nil {
                markCancelled()
                return
            }
            let action = counters.withLock { c -> (shouldResume: Bool, shouldClose: Bool) in
                guard !c.isCancelled else { return (false, false) }
                c.pendingBytes = max(0, c.pendingBytes - byteCount)
                let shouldResume = c.isSuspended && c.pendingBytes <= Self.resumeThresholdBytes
                if shouldResume { c.isSuspended = false }
                let shouldClose = c.isFinished && c.pendingBytes == 0
                return (shouldResume, shouldClose)
            }
            if action.shouldResume { task?.resume() }
            if action.shouldClose { connection.cancel() }
        }

        func markUpstreamCompleted(error: Error?) {
            let shouldCloseNow = counters.withLock { c -> Bool in
                if c.isCancelled { return false }
                c.isFinished = true
                return error != nil || c.pendingBytes == 0
            }
            if shouldCloseNow { connection.cancel() }
        }
    }

    private nonisolated final class ProxySessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let relays = OSAllocatedUnfairLock(initialState: [Int: StreamRelayState]())

        func register(_ relay: StreamRelayState, for taskIdentifier: Int) {
            relays.withLock { $0[taskIdentifier] = relay }
        }

        func cancelAndRemove(taskIdentifier: Int) {
            let relay = relays.withLock { $0.removeValue(forKey: taskIdentifier) }
            relay?.markCancelled()
        }

        func cancelAll() {
            let all = relays.withLock { map -> [StreamRelayState] in
                let values = Array(map.values)
                map.removeAll()
                return values
            }
            all.forEach { $0.markCancelled() }
        }

        func urlSession(
            _: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            guard let relay = relays.withLock({ $0[dataTask.taskIdentifier] }) else {
                completionHandler(.cancel)
                return
            }
            guard let http = response as? HTTPURLResponse else {
                let badGateway = "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                relay.connection.send(content: Data(badGateway.utf8), completion: .contentProcessed { _ in
                    relay.connection.cancel()
                })
                _ = relays.withLock { $0.removeValue(forKey: dataTask.taskIdentifier) }
                completionHandler(.cancel)
                return
            }
            let statusPhrase = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            var headerLines = [
                "HTTP/1.1 \(http.statusCode) \(statusPhrase)",
                "Content-Type: \(http.value(forHTTPHeaderField: "Content-Type") ?? relay.mimeType)",
                "Accept-Ranges: bytes",
                "Connection: close",
            ]
            if let length = http.value(forHTTPHeaderField: "Content-Length") {
                headerLines.append("Content-Length: \(length)")
            }
            if let contentRange = http.value(forHTTPHeaderField: "Content-Range") {
                headerLines.append("Content-Range: \(contentRange)")
            }
            let headerPayload = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
            if relay.method == "HEAD" {
                _ = relays.withLock { $0.removeValue(forKey: dataTask.taskIdentifier) }
                relay.connection.send(content: headerPayload, completion: .contentProcessed { _ in
                    relay.connection.cancel()
                })
                completionHandler(.cancel)
                return
            }
            relay.enqueueChunk(headerPayload)
            completionHandler(.allow)
        }

        func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard let relay = relays.withLock({ $0[dataTask.taskIdentifier] }) else {
                dataTask.cancel()
                return
            }
            relay.enqueueChunk(data)
        }

        func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard let relay = relays.withLock({ $0.removeValue(forKey: task.taskIdentifier) }) else { return }
            relay.markUpstreamCompleted(error: error)
        }
    }

    private let queue = DispatchQueue(label: "cc.bili.dlna.lan-proxy", qos: .userInitiated)
    private let upstreamURL: URL
    private let headers: [String: String]
    private let mimeType: String
    private let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    private let filename: String
    private var listener: NWListener?
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var activeStreamTaskIDs: [ObjectIdentifier: Int] = [:]
    private let sessionDelegate: ProxySessionDelegate
    private let urlSession: URLSession
    private var isStopped = false

    nonisolated init(upstreamURL: URL, headers: [String: String], mimeType: String, isLive: Bool) {
        self.upstreamURL = upstreamURL
        self.headers = headers
        self.mimeType = mimeType
        self.filename = isLive ? "stream.m3u8" : "video.mp4"
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 0
        let delegate = ProxySessionDelegate()
        let delegateQueue = OperationQueue()
        delegateQueue.name = "cc.bili.dlna.lan-proxy.delegate"
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .userInitiated
        self.sessionDelegate = delegate
        self.urlSession = URLSession(configuration: config, delegate: delegate, delegateQueue: delegateQueue)
    }

    deinit {
        stop()
    }

    nonisolated func start() async throws -> URL {
        guard let lanInfo = DLNACastingProtocolHelpers.localWiFiIPv4Info() else {
            throw DLNACastError.noLocalWiFiInterface
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let newListener = try NWListener(using: parameters, on: .any)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self, !self.isStopped else {
                    newListener.cancel()
                    continuation.resume(throwing: DLNACastError.proxyStartFailed("服务已停止"))
                    return
                }
                self.listener = newListener
                let resumeGate = OSAllocatedUnfairLock(initialState: false)
                newListener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        let shouldResume = resumeGate.withLock { flag -> Bool in
                            guard !flag else { return false }
                            flag = true
                            return true
                        }
                        guard shouldResume else { return }
                        guard let port = newListener.port?.rawValue,
                              let url = URL(string: "http://\(lanInfo.address):\(port)/cast/\(self.token)/\(self.filename)")
                        else {
                            continuation.resume(throwing: DLNACastError.proxyStartFailed("端口分配失败"))
                            return
                        }
                        continuation.resume(returning: url)
                    case .failed(let error):
                        let shouldResume = resumeGate.withLock { flag -> Bool in
                            guard !flag else { return false }
                            flag = true
                            return true
                        }
                        guard shouldResume else { return }
                        continuation.resume(throwing: DLNACastError.proxyStartFailed(error.localizedDescription))
                    default:
                        break
                    }
                }
                newListener.newConnectionHandler = { [weak self] connection in
                    self?.handleConnection(connection)
                }
                newListener.start(queue: self.queue)
            }
        }
    }

    nonisolated func stop() {
        queue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            self.isStopped = true
            self.listener?.cancel()
            self.listener = nil
            self.activeStreamTaskIDs.removeAll()
            self.sessionDelegate.cancelAll()
            self.activeConnections.values.forEach { $0.cancel() }
            self.activeConnections.removeAll()
            self.urlSession.invalidateAndCancel()
        }
    }

    nonisolated private func handleConnection(_ connection: NWConnection) {
        guard !isStopped else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        activeConnections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state {
                self?.cleanupConnection(id)
            } else if case .failed = state {
                self?.cleanupConnection(id)
            }
        }
        connection.start(queue: queue)
        receiveHTTPHeader(on: connection, id: id, buffer: Data())
    }

    nonisolated private func cleanupConnection(_ id: ObjectIdentifier) {
        queue.async { [weak self] in
            guard let self else { return }
            if let taskID = self.activeStreamTaskIDs.removeValue(forKey: id) {
                self.sessionDelegate.cancelAndRemove(taskIdentifier: taskID)
            }
            self.activeConnections.removeValue(forKey: id)
        }
    }

    nonisolated private func receiveHTTPHeader(on connection: NWConnection, id: ObjectIdentifier, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var next = buffer
            if let data { next.append(data) }
            if let range = next.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = Data(next[..<range.upperBound])
                self.dispatchRequest(headerData: headerData, on: connection, id: id)
            } else if isComplete || next.count > 65_536 {
                connection.cancel()
            } else {
                self.receiveHTTPHeader(on: connection, id: id, buffer: next)
            }
        }
    }

    nonisolated private func dispatchRequest(headerData: Data, on connection: NWConnection, id: ObjectIdentifier) {
        guard let text = String(data: headerData, encoding: .utf8) else {
            connection.cancel()
            return
        }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            connection.cancel()
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            connection.cancel()
            return
        }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1])
        let expectedPath = "/cast/\(token)/\(filename)"
        guard path == expectedPath, method == "GET" || method == "HEAD" else {
            sendSimpleStatus("404 Not Found", on: connection)
            return
        }
        var rangeHeader: String?
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if key == "range" {
                    rangeHeader = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        streamUpstream(method: method, rangeHeader: rangeHeader, to: connection, connectionID: id)
    }

    nonisolated private func sendSimpleStatus(_ status: String, on connection: NWConnection) {
        let response = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    nonisolated private func streamUpstream(
        method: String, rangeHeader: String?, to connection: NWConnection, connectionID: ObjectIdentifier
    ) {
        var request = URLRequest(url: upstreamURL)
        request.httpMethod = method
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let rangeHeader, !rangeHeader.isEmpty {
            request.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }
        let dataTask = urlSession.dataTask(with: request)
        let relay = StreamRelayState(connection: connection, method: method, mimeType: mimeType, task: dataTask)
        sessionDelegate.register(relay, for: dataTask.taskIdentifier)
        activeStreamTaskIDs[connectionID] = dataTask.taskIdentifier
        dataTask.resume()
    }
}

// MARK: - SSDP Discovery Engine

private nonisolated final class DLNASSDPDiscoveryEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cc.bili.dlna.ssdp", qos: .userInitiated)
    private var socketFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var resendTimers: [DispatchWorkItem] = []
    private var seenLocations = Set<String>()

    deinit { stop() }

    nonisolated func start(
        onLocationFound: @escaping @Sendable (URL) -> Void,
        onError: @escaping @Sendable (DLNACastError) -> Void
    ) {
        stop()
        queue.async { [weak self] in
            guard let self else { return }
            self.seenLocations.removeAll()
            let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else {
                onError(.localNetworkRestricted)
                return
            }
            var reuse: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
            var broadcast: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))
            var ttl: UInt8 = 4
            setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))
            let flags = fcntl(fd, F_GETFL, 0)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

            var bindAddr = sockaddr_in()
            bindAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            bindAddr.sin_family = sa_family_t(AF_INET)
            bindAddr.sin_port = in_port_t(0)
            bindAddr.sin_addr = in_addr(s_addr: INADDR_ANY)
            let bindResult = withUnsafePointer(to: &bindAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bindResult == 0 else {
                Darwin.close(fd)
                onError(.localNetworkRestricted)
                return
            }

            self.socketFD = fd
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: self.queue)
            source.setEventHandler { [weak self] in
                self?.drainIncomingPackets(onLocationFound: onLocationFound)
            }
            source.setCancelHandler {
                Darwin.close(fd)
            }
            self.readSource = source
            source.resume()

            let broadcastHost = DLNACastingProtocolHelpers.localWiFiIPv4Info()?.broadcast
            self.sendSearchWave(broadcastHost: broadcastHost, onError: onError)

            for delay in [0.8, 2.2] {
                let item = DispatchWorkItem { [weak self] in
                    self?.sendSearchWave(broadcastHost: broadcastHost, onError: nil)
                }
                self.resendTimers.append(item)
                self.queue.asyncAfter(deadline: .now() + delay, execute: item)
            }
        }
    }

    nonisolated func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.resendTimers.forEach { $0.cancel() }
            self.resendTimers.removeAll()
            if let source = self.readSource {
                self.readSource = nil
                self.socketFD = -1
                source.cancel()
            } else if self.socketFD >= 0 {
                Darwin.close(self.socketFD)
                self.socketFD = -1
            }
        }
    }

    nonisolated private func sendSearchWave(broadcastHost: String?, onError: (@Sendable (DLNACastError) -> Void)?) {
        guard socketFD >= 0 else { return }
        let payloads = DLNACastingProtocolHelpers.ssdpSearchPayloads()
        var multicastSuccess = false
        var lastErrno: Int32 = 0

        for payload in payloads {
            if sendDatagram(payload, toHost: DLNACastingProtocolHelpers.ssdpMulticastHost, port: DLNACastingProtocolHelpers.ssdpPort) {
                multicastSuccess = true
            } else {
                lastErrno = errno
            }
            if let broadcastHost, !broadcastHost.isEmpty {
                _ = sendDatagram(payload, toHost: broadcastHost, port: DLNACastingProtocolHelpers.ssdpPort)
            }
        }
        if !multicastSuccess, let onError {
            if lastErrno == EPERM || lastErrno == EACCES || lastErrno == ENETUNREACH || lastErrno == EHOSTUNREACH {
                onError(.localNetworkRestricted)
            }
        }
    }

    nonisolated private func sendDatagram(_ data: Data, toHost host: String, port: UInt16) -> Bool {
        guard socketFD >= 0 else { return false }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return false }
        let sent = data.withUnsafeBytes { rawBuffer in
            withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.sendto(
                        socketFD,
                        rawBuffer.baseAddress,
                        data.count,
                        0,
                        sockPtr,
                        socklen_t(MemoryLayout<sockaddr_in>.size)
                    )
                }
            }
        }
        return sent >= 0
    }

    nonisolated private func drainIncomingPackets(onLocationFound: @escaping @Sendable (URL) -> Void) {
        guard socketFD >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            var sender = sockaddr_storage()
            var senderLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let count = withUnsafeMutablePointer(to: &sender) { senderPtr in
                senderPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.recvfrom(socketFD, &buffer, buffer.count, 0, sockPtr, &senderLen)
                }
            }
            guard count > 0 else { break }
            let packet = Data(buffer[0..<count])
            if let parsed = DLNACastingProtocolHelpers.parseSSDPResponse(packet) {
                let key = parsed.location.absoluteString
                if seenLocations.insert(key).inserted {
                    onLocationFound(parsed.location)
                }
            }
        }
    }
}

// MARK: - Cast Session Manager (AirPlay Route Monitor + DLNA Controller)

@MainActor final class DLNACastSessionManager: ObservableObject {
    static let shared = DLNACastSessionManager()
    private static let recentLocationsDefaultsKey = "cc.bili.dlna.recentDeviceLocations.v1"
    private static let logger = Logger(subsystem: "cc.bili", category: "DLNACast")

    @Published private(set) var isSearching = false
    @Published private(set) var devices: [DLNADevice] = []
    @Published private(set) var searchError: DLNACastError?
    @Published private(set) var searchErrorMessage: String?

    @Published private(set) var activeDevice: DLNADevice?
    @Published private(set) var activeCastMedia: DLNAActiveCastMedia?
    @Published private(set) var transportState: DLNATransportState = .unknown
    @Published private(set) var positionInfo: DLNAPositionInfo?
    @Published private(set) var volume: Int = 50
    @Published private(set) var isConnecting = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var castTitle: String = ""
    @Published private(set) var isCastLive = false
    @Published var usesLocalProxy = false

    @Published private(set) var airPlayRouteName: String?
    var isAirPlayRouteActive: Bool { airPlayRouteName != nil }
    var isAnyCastActive: Bool { activeDevice != nil || isAirPlayRouteActive }

    private let discoveryEngine = DLNASSDPDiscoveryEngine()
    private let soapClient = DLNASOAPClient()
    private var localProxyServer: DLNALocalMediaProxyServer?
    private var activeMedia: BiliAPIClient.CastResolvedMedia?
    private var discoveryTimeoutTask: Task<Void, Never>?
    private var statusPollTask: Task<Void, Never>?
    private var routeChangeObserver: NSObjectProtocol?

    private init() {
        refreshAirPlayRouteStatus()
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshAirPlayRouteStatus() }
        }
    }

    func refreshAirPlayRouteStatus() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if let airPlayOutput = outputs.first(where: { $0.portType == .airPlay }) {
            airPlayRouteName = airPlayOutput.portName
        } else {
            airPlayRouteName = nil
        }
    }

    func startDiscovery() {
        stopDiscovery()
        searchError = nil
        searchErrorMessage = nil
        isSearching = true
        if let activeDevice, !devices.contains(where: { $0.id == activeDevice.id }) {
            devices = [activeDevice]
        }

        // Probe recently used devices immediately in parallel with SSDP.
        for saved in storedRecentLocations() {
            guard let url = URL(string: saved) else { continue }
            probeDeviceDescription(at: url)
        }

        discoveryEngine.start(
            onLocationFound: { [weak self] locationURL in
                Task { @MainActor [weak self] in
                    self?.probeDeviceDescription(at: locationURL)
                }
            },
            onError: { [weak self] error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.devices.isEmpty {
                        self.searchError = error
                        self.searchErrorMessage = error.localizedDescription
                    }
                }
            }
        )

        discoveryTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.stopDiscovery()
        }
    }

    func stopDiscovery() {
        discoveryTimeoutTask?.cancel()
        discoveryTimeoutTask = nil
        discoveryEngine.stop()
        isSearching = false
    }

    func cast(
        media: BiliAPIClient.CastResolvedMedia,
        startTime: TimeInterval,
        to device: DLNADevice,
        metadata: DLNAActiveCastMedia? = nil,
        overrideLocalProxy: Bool? = nil
    ) async throws {
        isConnecting = true
        statusMessage = "正在连接到 \(device.friendlyName)…"
        defer { isConnecting = false }

        if let previous = activeDevice, previous.id != device.id {
            try? await soapClient.stop(on: previous)
        }
        stopLocalProxy()

        let shouldProxy = overrideLocalProxy ?? (usesLocalProxy || media.requiresHeaderProxyByDefault)
        usesLocalProxy = shouldProxy
        let targetURI: URL
        if shouldProxy {
            let proxy = DLNALocalMediaProxyServer(
                upstreamURL: media.url,
                headers: media.headers,
                mimeType: media.mimeType,
                isLive: media.isLive
            )
            targetURI = try await proxy.start()
            localProxyServer = proxy
        } else {
            targetURI = media.url
        }

        try await soapClient.setAVTransportURI(
            on: device,
            uri: targetURI,
            title: media.title,
            mimeType: media.mimeType,
            isLive: media.isLive
        )
        try await soapClient.play(on: device)

        if !media.isLive, startTime > 3 {
            // Give the renderer a brief moment to initialize before seeking to phone position.
            try? await Task.sleep(nanoseconds: 700_000_000)
            try? await soapClient.seek(on: device, to: startTime)
        }

        activeDevice = device
        activeMedia = media
        let resolvedQualityTitle = media.qualityTitle ?? metadata?.qualityTitle
        let resolvedActualQuality = media.actualQuality ?? metadata?.actualQuality
        let resolvedAvailableQualities = media.availableQualities.isEmpty
            ? (metadata?.availableQualities ?? [])
            : media.availableQualities
        if let metadata {
            activeCastMedia = DLNAActiveCastMedia(
                mediaKey: metadata.mediaKey,
                title: metadata.title.isEmpty ? media.title : metadata.title,
                authorName: metadata.authorName,
                qualityTitle: resolvedQualityTitle,
                actualQuality: resolvedActualQuality,
                availableQualities: resolvedAvailableQualities,
                coverURL: metadata.coverURL,
                coverFallbackURL: metadata.coverFallbackURL,
                isLive: media.isLive
            )
        } else {
            activeCastMedia = DLNAActiveCastMedia(
                mediaKey: media.url.absoluteString,
                title: media.title,
                authorName: nil,
                qualityTitle: resolvedQualityTitle,
                actualQuality: resolvedActualQuality,
                availableQualities: resolvedAvailableQualities,
                coverURL: nil,
                coverFallbackURL: nil,
                isLive: media.isLive
            )
        }
        castTitle = media.title
        isCastLive = media.isLive
        transportState = .playing
        statusMessage = nil
        rememberRecentLocation(device.locationURL)

        if let currentVol = try? await soapClient.getVolume(on: device) {
            volume = currentVol
        }
        startStatusPolling()
    }

    func switchQuality(
        to preferredQuality: Int,
        resolveMedia: @escaping (_ preferredQuality: Int) async throws -> BiliAPIClient.CastResolvedMedia
    ) async throws -> BiliAPIClient.CastResolvedMedia {
        guard let device = activeDevice else {
            throw DLNACastError.unsupportedDevice
        }
        let resumeTime = isCastLive ? 0 : (positionInfo?.relativeTime ?? 0)
        let existingMetadata = activeCastMedia
        let preservedLocalProxy = usesLocalProxy
        let media = try await resolveMedia(preferredQuality)
        let shouldProxy = preservedLocalProxy || media.requiresHeaderProxyByDefault
        try await cast(
            media: media,
            startTime: resumeTime,
            to: device,
            metadata: existingMetadata,
            overrideLocalProxy: shouldProxy
        )
        return media
    }

    func toggleLocalProxyAndRecast() async {
        guard let device = activeDevice, let media = activeMedia else { return }
        let resumeTime = positionInfo?.relativeTime ?? 0
        let nextProxyState = !usesLocalProxy
        let existingMetadata = activeCastMedia
        do {
            try await cast(
                media: media,
                startTime: resumeTime,
                to: device,
                metadata: existingMetadata,
                overrideLocalProxy: nextProxyState
            )
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func togglePlayPause() async {
        guard let device = activeDevice else { return }
        do {
            if transportState == .playing {
                try await soapClient.pause(on: device)
                transportState = .paused
            } else {
                try await soapClient.play(on: device)
                transportState = .playing
            }
            statusMessage = nil
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func seek(to seconds: TimeInterval) async {
        guard let device = activeDevice, !isCastLive else { return }
        let clamped = max(0, seconds)
        do {
            try await soapClient.seek(on: device, to: clamped)
            if let existing = positionInfo {
                positionInfo = DLNAPositionInfo(relativeTime: clamped, duration: existing.duration)
            }
            statusMessage = nil
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func seek(by delta: TimeInterval) async {
        let base = positionInfo?.relativeTime ?? 0
        let maxDuration = positionInfo?.duration ?? .greatestFiniteMagnitude
        let target = min(max(base + delta, 0), maxDuration > 0 ? maxDuration : .greatestFiniteMagnitude)
        await seek(to: target)
    }

    @discardableResult
    func setVolume(_ newVolume: Int) async -> Bool {
        guard let device = activeDevice else { return false }
        let previousVolume = volume
        let clamped = min(max(newVolume, 0), 100)
        volume = clamped
        do {
            try await soapClient.setVolume(on: device, volume: clamped)
            if statusMessage == "当前电视暂不支持远程调节音量" {
                statusMessage = nil
            }
            return true
        } catch {
            volume = previousVolume
            statusMessage = "当前电视暂不支持远程调节音量"
            Self.logger.error("dlnaSetVolume failed error=\(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func disconnect(stopRemote: Bool = true) async {
        stopStatusPolling()
        let deviceToStop = activeDevice
        activeDevice = nil
        activeCastMedia = nil
        activeMedia = nil
        transportState = .unknown
        positionInfo = nil
        statusMessage = nil
        castTitle = ""
        isCastLive = false
        stopLocalProxy()
        if stopRemote, let deviceToStop {
            try? await soapClient.stop(on: deviceToStop)
        }
    }

    private func probeDeviceDescription(at locationURL: URL) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let device = try await soapClient.fetchDeviceDescription(from: locationURL)
                await MainActor.run {
                    self.insertOrUpdateDevice(device)
                    self.searchError = nil
                    self.searchErrorMessage = nil
                }
            } catch {
                // Ignore non-MediaRenderer UPnP devices (routers, NAS, printers, etc.).
            }
        }
    }

    private func insertOrUpdateDevice(_ device: DLNADevice) {
        if let index = devices.firstIndex(where: { $0.id == device.id || $0.locationURL == device.locationURL }) {
            devices[index] = device
        } else {
            devices.append(device)
            devices.sort { $0.friendlyName.localizedStandardCompare($1.friendlyName) == .orderedAscending }
        }
    }

    private func startStatusPolling() {
        stopStatusPolling()
        statusPollTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, let device = self.activeDevice {
                async let pos = try? self.soapClient.getPositionInfo(on: device)
                async let state = try? self.soapClient.getTransportInfo(on: device)
                if let resolvedPos = await pos {
                    self.positionInfo = resolvedPos
                }
                if let resolvedState = await state {
                    self.transportState = resolvedState
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func stopStatusPolling() {
        statusPollTask?.cancel()
        statusPollTask = nil
    }

    private func stopLocalProxy() {
        localProxyServer?.stop()
        localProxyServer = nil
    }

    private func storedRecentLocations() -> [String] {
        UserDefaults.standard.stringArray(forKey: Self.recentLocationsDefaultsKey) ?? []
    }

    private func rememberRecentLocation(_ url: URL) {
        var list = storedRecentLocations().filter { $0 != url.absoluteString }
        list.insert(url.absoluteString, at: 0)
        if list.count > 6 { list = Array(list.prefix(6)) }
        UserDefaults.standard.set(list, forKey: Self.recentLocationsDefaultsKey)
    }
}
