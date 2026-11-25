import Foundation

/// Bilibili 视频标识解析与转换工具：
/// - 严格匹配 12 位 Base58 `BV1...` 标识，避免从推荐流 `uri` 跟踪参数里误抽假 BVID。
/// - 实现官方 2023+ `av2bv` 无损编码（兼容 `aid >= 2^32`），并确保任何残余 `av<aid>` 不会以 `bvid=` 参数发出。
nonisolated enum BiliVideoID {
    private static let xorCode: UInt64 = 23_442_827_791_579
    private static let maxAID: UInt64 = 1 << 51
    private static let base: UInt64 = 58
    private static let alphabet: [Character] = Array(
        "FcwAPNKTMug3GV5Lj7EJnHpWsx4tb8haYeviqBz6rkCy12mUSDQX9RdoZf"
    )
    private static let strictBVIDPattern =
        #"(?<![A-Za-z0-9])BV1[1-9A-HJ-NP-Za-km-z]{9}(?![A-Za-z0-9])"#

    /// 从 URI 或自由文本中严格提取合法的 12 位 `BV1...` 标识。
    static func extractBVID(from text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        guard let range = text.range(of: strictBVIDPattern, options: .regularExpression) else {
            return nil
        }
        return String(text[range])
    }

    /// 使用 B 站官方 2023+ 算法将正整数 `aid` 转换为标准 12 位 `BV1...`。
    static func avToBV(_ aid: Int) -> String? {
        guard aid > 0 else { return nil }
        let unsignedAID = UInt64(aid)
        guard unsignedAID < maxAID else { return nil }
        var chars: [Character] = ["B", "V", "1", "0", "0", "0", "0", "0", "0", "0", "0", "0"]
        var index = 11
        var value = (maxAID | unsignedAID) ^ xorCode
        while value != 0, index >= 3 {
            chars[index] = alphabet[Int(value % base)]
            value /= base
            index -= 1
        }
        chars.swapAt(3, 9)
        chars.swapAt(4, 7)
        return String(chars)
    }

    /// 解析合成标识 `av<正整数>` 中的 `aid`。
    static func parseSyntheticAVID(_ identifier: String) -> Int? {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 2 else { return nil }
        guard trimmed.prefix(2).caseInsensitiveCompare("av") == .orderedSame else { return nil }
        let digits = trimmed.dropFirst(2)
        guard !digits.isEmpty,
              digits.allSatisfy(\.isNumber),
              let aid = Int(digits),
              aid > 0
        else { return nil }
        return aid
    }

    /// 将合成 `av<aid>` 归一化为可播放的标准 `BV1...`；已是 BVID 或无法转换时保持原值。
    static func canonicalPlayableID(_ identifier: String) -> String {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if let aid = parseSyntheticAVID(trimmed), let bvid = avToBV(aid) {
            return bvid
        }
        return trimmed
    }

    /// 为播放地址接口（`/x/player/wbi/playurl`、`/x/player/playurl`）生成正确的视频标识参数。
    static func playURLIdentifierQueryItem(for identifier: String) -> (key: String, value: String) {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if let aid = parseSyntheticAVID(trimmed) {
            if let bvid = avToBV(aid) {
                return ("bvid", bvid)
            }
            return ("avid", String(aid))
        }
        return ("bvid", trimmed)
    }

    /// 为 `/x/web-interface/view` 等接受 `bvid` / `aid` 的接口生成正确的视频标识参数。
    static func webViewIdentifierQueryItem(for identifier: String) -> (key: String, value: String) {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if let aid = parseSyntheticAVID(trimmed) {
            if let bvid = avToBV(aid) {
                return ("bvid", bvid)
            }
            return ("aid", String(aid))
        }
        return ("bvid", trimmed)
    }
}
