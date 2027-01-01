import Combine
import Foundation
import os

nonisolated enum LoginCredentialKind: String, Codable, Sendable {
    case unknown, web, appQRCodeTV, appSMS
}

nonisolated enum BiliAccountPurpose: String, Codable, CaseIterable, Sendable {
    case main, recommend, playback, dynamicFeed, interaction, historyRead, historyWrite
}

nonisolated enum WatchHistoryAccountPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case main, playback, disabled
    var id: Self { self }
    var title: String {
        switch self {
        case .main: "主账号"
        case .playback: "视频播放账号"
        case .disabled: "不上传记录"
        }
    }
    var detail: String {
        switch self {
        case .main: "续播和观看记录使用主账号"
        case .playback: "续播和观看记录使用视频播放账号"
        case .disabled: "不上传新进度，历史列表仍显示主账号已有记录"
        }
    }
}

nonisolated struct BiliAccountSummary: Codable, Hashable, Identifiable, Sendable {
    let mid: Int
    var name, face: String?
    var credentialKind: LoginCredentialKind
    var isVIP: Bool? = nil
    var id: Int { mid }
    var displayName: String { name?.trimmedNil ?? "UID \(mid)" }
}

nonisolated struct BiliAccountCredentialSnapshot: Equatable, Sendable {
    let accountMID: Int?
    let cookieHeader, anonymousCookieHeader: String
    let accessKey: String?
    let credentialKind: LoginCredentialKind
    let isLoggedIn: Bool
    let csrfToken: String?
    let version: Int
    let isPurposeEnabled: Bool
}

nonisolated enum MultiAccountSessionError: LocalizedError {
    case missingSession, missingUserID, accountNotFound, cannotRemoveMainAccount
    var errorDescription: String? {
        switch self {
        case .missingSession: "登录信息中缺少 SESSDATA"
        case .missingUserID: "登录信息中缺少用户 UID"
        case .accountNotFound: "没有找到这个账号"
        case .cannotRemoveMainAccount: "请先选择其他主账号，再删除当前主账号"
        }
    }
}

nonisolated struct StoredBiliAccountRegistry: Codable, Sendable {
    var accounts: [BiliAccountSummary]
    var mainAccountMID, playbackAccountMID, dynamicFeedAccountMID, interactionAccountMID: Int?
    var recommendAccountMID: Int? = nil
    var historyPolicy: WatchHistoryAccountPolicy
}

nonisolated struct StoredBiliAccountCredentials: Codable, Equatable, Sendable {
    var cookieHeader: String
    var accessKey: String?
    var credentialKind: LoginCredentialKind
    var refreshToken: String? = nil
    var accessKeyExpiresAt: Int? = nil
}

nonisolated struct AppAccountTokenMetadata: Equatable, Sendable {
    let mid: Int
    let accessKey: String
    let refreshToken: String?
    let expiresAt: Int?
    let credentialKind: LoginCredentialKind
}

@MainActor final class SessionStore: ObservableObject {
    @Published private(set) var credentialStorageError: String? = nil
    @Published private(set) var sessdata: String?
    @Published private(set) var accessKey: String?
    @Published private(set) var loginCredentialKind: LoginCredentialKind
    @Published private(set) var user: NavUserInfo?
    @Published private(set) var playbackCredentialVersion = 0
    @Published private(set) var recommendAccountCredentialVersion = 0
    @Published private(set) var playbackAccountCredentialVersion = 0
    @Published private(set) var dynamicFeedAccountCredentialVersion = 0
    @Published private(set) var interactionAccountCredentialVersion = 0
    @Published private(set) var historyAccountCredentialVersion = 0
    @Published private(set) var accountConfigurationVersion = 0
    @Published private(set) var accounts: [BiliAccountSummary]
    @Published private(set) var mainAccountMID: Int?
    @Published private(set) var recommendAccountMID: Int?
    @Published private(set) var playbackAccountMID: Int?
    @Published private(set) var dynamicFeedAccountMID: Int?
    @Published private(set) var interactionAccountMID: Int?
    @Published private(set) var historyAccountPolicy: WatchHistoryAccountPolicy
    private let keychain: KeychainStore
    private let defaults: UserDefaults
    private let sessdataKey = "SESSDATA"
    private let accessKeyKey = "ACCESS_KEY"
    private let refreshTokenKey = "REFRESH_TOKEN"
    private let loginCookieHeaderKey = "LOGIN_COOKIE_HEADER"
    private let loginCredentialKindKey = "LOGIN_CREDENTIAL_KIND"
    private let accountRegistryKey = "MULTI_ACCOUNT_REGISTRY_V1"
    private let accountCredentialsBundleKey = "MULTI_ACCOUNT_CREDENTIALS_BUNDLE_V1"
    private let buvidKey = "buvid3"
    private let anonymousDeviceCookiesKey = "cc.bili.session.deviceFingerprintCookies.v1"
    private var anonymousDeviceCookies: [String: String]
    private var loginCookieHeader: String?
    private var credentialsByMID: [Int: StoredBiliAccountCredentials]
    private struct ThreadSafeState: Sendable {
        var snapshotsByPurpose: [BiliAccountPurpose: BiliAccountCredentialSnapshot] = [:]
        var mainSnapshot: BiliAccountCredentialSnapshot = BiliAccountCredentialSnapshot(
            accountMID: nil, cookieHeader: "", anonymousCookieHeader: "",
            accessKey: nil, credentialKind: .unknown, isLoggedIn: false, csrfToken: nil,
            version: 0, isPurposeEnabled: false)
        var anonymousDeviceCookies: [String: String] = [:]
        var cookiesByMID: [String: [String: String]] = [:]
        var mainMIDString: String? = nil
        var recommendCacheIdentityKeyGuest: String = ""
        var recommendCacheIdentityKeyNormal: String = ""
        var recommendCacheIdentityKeyMultiAccount: String = ""
    }
    private let threadSafeState = OSAllocatedUnfairLock(initialState: ThreadSafeState())
    init(keychain: KeychainStore? = nil, defaults: UserDefaults = .standard) {
        let keychain = keychain ?? KeychainStore()
        self.keychain = keychain
        self.defaults = defaults
        var loadedDeviceCookies = Self.loadAnonymousDeviceCookies(from: defaults, key: anonymousDeviceCookiesKey)
        if let existingBuvid = defaults.string(forKey: buvidKey)?.trimmedNil {
            if Self.isStandardBuvid3(existingBuvid) {
                if loadedDeviceCookies["buvid3"].map(Self.isStandardBuvid3) != true {
                    loadedDeviceCookies["buvid3"] = existingBuvid
                }
            } else if Self.isLegacyGeneratedBuvid3(existingBuvid) {
                let upgraded = Self.generatedBuvid3()
                defaults.set(upgraded, forKey: buvidKey)
                loadedDeviceCookies["buvid3"] = upgraded
            }
        }
        self.anonymousDeviceCookies = loadedDeviceCookies
        let initialFailureCount = keychain.failureCount
        let storedRegistry = Self.loadRegistry(from: keychain, key: accountRegistryKey)
        let storedBundle = storedRegistry != nil
            ? Self.loadCredentialsBundle(from: keychain, key: accountCredentialsBundleKey) : nil
        var loadedCredentials = [Int: StoredBiliAccountCredentials]()
        var loadedAccounts = storedRegistry?.accounts ?? []
        var needsBundleBackfill = false
        for account in loadedAccounts {
            if let bundled = storedBundle?[account.mid],
                Self.cookieValue(named: "SESSDATA", in: bundled.cookieHeader)?.isEmpty == false
            {
                loadedCredentials[account.mid] = bundled
            } else if let credentials = Self.loadCredentials(for: account.mid, from: keychain) {
                loadedCredentials[account.mid] = credentials
                needsBundleBackfill = true
            }
        }
        loadedAccounts.removeAll { loadedCredentials[$0.mid] == nil }
        var didMigrateLegacyAccount = false
        if loadedAccounts.isEmpty {
            let legacyHeader = try? keychain.read(loginCookieHeaderKey)
            let legacySESSDATA = (try? keychain.read(sessdataKey)) ?? Self.cookieValue(named: "SESSDATA", in: legacyHeader)
            let legacyAccessKey = try? keychain.read(accessKeyKey)
            let legacyKind = Self.loadCredentialKind(from: keychain, key: loginCredentialKindKey)
            if let legacySESSDATA, !legacySESSDATA.isEmpty,
                let legacyMID = Self.cookieValue(named: "DedeUserID", in: legacyHeader).flatMap(Int.init), legacyMID > 0 {
                var values = Self.cookieValues(in: legacyHeader)
                values["SESSDATA"] = legacySESSDATA
                if values["buvid3"]?.isEmpty != false || values["buvid3"].map(Self.isLegacyGeneratedBuvid3) == true {
                    values["buvid3"] = loadedDeviceCookies["buvid3"] ?? Self.generatedBuvid3()
                }
                for name in Self.deviceFingerprintCookieNames where values[name]?.isEmpty != false {
                    if let cached = loadedDeviceCookies[name]?.trimmedNil { values[name] = cached }
                }
                loadedCredentials[legacyMID] = StoredBiliAccountCredentials(
                    cookieHeader: Self.cookieHeader(from: values), accessKey: legacyAccessKey, credentialKind: legacyKind)
                loadedAccounts = [BiliAccountSummary(mid: legacyMID, name: nil, face: nil, credentialKind: legacyKind)]
                didMigrateLegacyAccount = true
            }
        }
        let validMIDs = Set(loadedAccounts.map(\.mid))
        let validOrNil = { (mid: Int?) in mid.flatMap { validMIDs.contains($0) ? $0 : nil } }
        let resolvedMainMID = validOrNil(storedRegistry?.mainAccountMID) ?? loadedAccounts.first?.mid
        let resolvedRecommendMID = validOrNil(storedRegistry?.recommendAccountMID) ?? resolvedMainMID
        let resolvedPlaybackMID = validOrNil(storedRegistry?.playbackAccountMID) ?? resolvedMainMID
        let resolvedDynamicFeedMID = validOrNil(storedRegistry?.dynamicFeedAccountMID) ?? resolvedMainMID
        let resolvedInteractionMID = validOrNil(storedRegistry?.interactionAccountMID) ?? resolvedMainMID
        let mainCredentials = resolvedMainMID.flatMap { loadedCredentials[$0] }
        let mainSummary = resolvedMainMID.flatMap { mid in loadedAccounts.first(where: { $0.mid == mid }) }
        self.accounts = loadedAccounts
        self.mainAccountMID = resolvedMainMID
        self.recommendAccountMID = resolvedRecommendMID
        self.playbackAccountMID = resolvedPlaybackMID
        self.dynamicFeedAccountMID = resolvedDynamicFeedMID
        self.interactionAccountMID = resolvedInteractionMID
        self.historyAccountPolicy = storedRegistry?.historyPolicy ?? .main
        self.credentialsByMID = loadedCredentials
        self.loginCookieHeader = mainCredentials?.cookieHeader
        self.sessdata = Self.cookieValue(named: "SESSDATA", in: mainCredentials?.cookieHeader)
        self.accessKey = mainCredentials?.accessKey
        self.loginCredentialKind = mainCredentials?.credentialKind ?? .unknown
        self.user = mainSummary.map(Self.navUserInfo)
        let credentialLoadFailed = keychain.failureCount != initialFailureCount
        if !credentialLoadFailed, didMigrateLegacyAccount, let resolvedMainMID,
            let credentials = loadedCredentials[resolvedMainMID] {
            try? persistAccountCredentials(credentials, for: resolvedMainMID)
            try? persistCredentialsBundle()
            try? persistRegistry()
        } else if !credentialLoadFailed, let sr = storedRegistry,
            sr.mainAccountMID != resolvedMainMID || sr.recommendAccountMID != resolvedRecommendMID
                || sr.playbackAccountMID != resolvedPlaybackMID
                || sr.dynamicFeedAccountMID != resolvedDynamicFeedMID
                || sr.interactionAccountMID != resolvedInteractionMID || sr.accounts != loadedAccounts {
            try? persistRegistry()
            if needsBundleBackfill || storedBundle == nil { try? persistCredentialsBundle() }
        } else if !credentialLoadFailed, !loadedCredentials.isEmpty, (needsBundleBackfill || storedBundle == nil) {
            try? persistCredentialsBundle()
        }
        self.credentialStorageError = credentialLoadFailed ? keychain.lastFailure?.localizedDescription : nil
        syncThreadSafeSnapshot()
    }
    private func bumpAllVersions() {
        playbackCredentialVersion &+= 1
        recommendAccountCredentialVersion &+= 1
        playbackAccountCredentialVersion &+= 1
        dynamicFeedAccountCredentialVersion &+= 1
        interactionAccountCredentialVersion &+= 1
        historyAccountCredentialVersion &+= 1
        accountConfigurationVersion &+= 1
    }
    func retryCredentialStorage() {
        let restored = SessionStore(keychain: keychain, defaults: defaults)
        credentialStorageError = restored.credentialStorageError
        guard credentialStorageError == nil else { return }
        accounts = restored.accounts
        credentialsByMID = restored.credentialsByMID
        anonymousDeviceCookies = restored.anonymousDeviceCookies
        mainAccountMID = restored.mainAccountMID
        recommendAccountMID = restored.recommendAccountMID
        playbackAccountMID = restored.playbackAccountMID
        dynamicFeedAccountMID = restored.dynamicFeedAccountMID
        interactionAccountMID = restored.interactionAccountMID
        historyAccountPolicy = restored.historyAccountPolicy
        loginCookieHeader = restored.loginCookieHeader
        sessdata = restored.sessdata
        accessKey = restored.accessKey
        loginCredentialKind = restored.loginCredentialKind
        user = restored.user
        bumpAllVersions()
        syncThreadSafeSnapshot()
    }
    var isLoggedIn: Bool { sessdata?.isEmpty == false }
    func accountSummary(mid: Int?) -> BiliAccountSummary? {
        mid.flatMap { target in accounts.first(where: { $0.mid == target }) }
    }
    func cookieHeader() -> String { resolvedCookieHeader(from: loginCookieHeader, fallbackSESSDATA: sessdata) }
    func anonymousCookieHeader() -> String {
        var values = anonymousDeviceCookies
        let activeBuvid = Self.cookieValues(in: cookieHeader())["buvid3"]
        if let activeBuvid, !activeBuvid.isEmpty,
            (values["buvid3"]?.isEmpty != false || Self.isStandardBuvid3(activeBuvid)
                || !Self.isLegacyGeneratedBuvid3(activeBuvid))
        {
            values["buvid3"] = activeBuvid
        } else if values["buvid3"]?.isEmpty != false {
            values["buvid3"] = buvid3()
        }
        return Self.cookieHeader(from: values, allowedNames: Self.deviceFingerprintCookieNames)
    }
    func appAccessKey() -> String? { accessKey?.trimmedNil }
    func recommendCacheIdentityKey(guestModeEnabled: Bool, multiAccountEnabled: Bool = false) -> String {
        if guestModeEnabled { return "guest-\(buvid3())" }
        let snapshot = credentialSnapshot(for: .recommend, multiAccountEnabled: multiAccountEnabled)
        let credentialSuffix = "login-\(snapshot.credentialKind.rawValue)"
        if let mid = snapshot.accountMID ?? Self.cookieValue(named: "DedeUserID", in: snapshot.cookieHeader).flatMap(Int.init) {
            return "mid-\(mid)|\(credentialSuffix)"
        }
        return snapshot.isLoggedIn ? "auth-cookie|\(credentialSuffix)" : "anon-\(buvid3())"
    }
    nonisolated func threadSafeCredentialSnapshot(for purpose: BiliAccountPurpose, multiAccountEnabled: Bool)
        -> BiliAccountCredentialSnapshot
    {
        let effectivePurpose: BiliAccountPurpose = multiAccountEnabled ? purpose : .main
        return threadSafeState.withLock { s in
            s.snapshotsByPurpose[effectivePurpose] ?? s.mainSnapshot
        }
    }
    nonisolated func threadSafeRecommendCacheIdentityKey(guestModeEnabled: Bool, multiAccountEnabled: Bool = false) -> String {
        threadSafeState.withLock { s in
            if guestModeEnabled { return s.recommendCacheIdentityKeyGuest }
            return multiAccountEnabled ? s.recommendCacheIdentityKeyMultiAccount : s.recommendCacheIdentityKeyNormal
        }
    }
    nonisolated func threadSafeRequestCredentials(
        for purpose: BiliAccountPurpose, multiAccountEnabled: Bool, guestModeEnabled: Bool
    ) -> (account: BiliAccountCredentialSnapshot, recommendCacheIdentityKey: String) {
        let effectivePurpose: BiliAccountPurpose = multiAccountEnabled ? purpose : .main
        return threadSafeState.withLock { s in
            let account = s.snapshotsByPurpose[effectivePurpose] ?? s.mainSnapshot
            let key: String =
                if guestModeEnabled {
                    s.recommendCacheIdentityKeyGuest
                } else if multiAccountEnabled {
                    s.recommendCacheIdentityKeyMultiAccount
                } else {
                    s.recommendCacheIdentityKeyNormal
                }
            return (account, key)
        }
    }
    nonisolated func threadSafeCookieSnapshot(forAccountMID mid: String? = nil) -> [String: String] {
        threadSafeState.withLock { s in
            let targetMID = mid?.trimmedNil ?? s.mainMIDString
            if let targetMID, let accountCookies = s.cookiesByMID[targetMID] {
                var merged = s.anonymousDeviceCookies
                for (key, value) in accountCookies where !value.isEmpty {
                    if key == "buvid3", Self.isStandardBuvid3(merged[key] ?? ""), !Self.isStandardBuvid3(value) {
                        continue
                    }
                    merged[key] = value
                }
                return merged
            }
            return s.anonymousDeviceCookies
        }
    }
    private func syncThreadSafeSnapshot() {
        let fallbackBuvid = buvid3()
        let effectiveDeviceCookies = resolvedEffectiveDeviceCookies(fallbackBuvid: fallbackBuvid)
        let mainHeader = Self.resolvedCookieHeader(
            from: loginCookieHeader, fallbackSESSDATA: sessdata, fallbackBuvid3: fallbackBuvid)
        let mainBuvid = Self.cookieValues(in: mainHeader)["buvid3"] ?? fallbackBuvid
        var anonValues = effectiveDeviceCookies
        if !mainBuvid.isEmpty,
            anonValues["buvid3"]?.isEmpty != false || Self.isStandardBuvid3(mainBuvid)
                || !Self.isLegacyGeneratedBuvid3(mainBuvid)
        {
            anonValues["buvid3"] = mainBuvid
        }
        let anonHeader = Self.cookieHeader(from: anonValues, allowedNames: Self.deviceFingerprintCookieNames)
        var cookiesByMID = [String: [String: String]](minimumCapacity: credentialsByMID.count)
        for (mid, creds) in credentialsByMID {
            cookiesByMID[String(mid)] = Self.cookieValues(in: creds.cookieHeader)
        }
        var snapshotsByPurpose = [BiliAccountPurpose: BiliAccountCredentialSnapshot](
            minimumCapacity: BiliAccountPurpose.allCases.count)
        for purpose in BiliAccountPurpose.allCases {
            let resolution = accountResolution(for: purpose)
            if resolution.isEnabled, let mid = resolution.mid, let credentials = credentialsByMID[mid] {
                snapshotsByPurpose[purpose] = Self.buildCredentialSnapshot(
                    mid: mid, credentials: credentials, version: resolution.version, isPurposeEnabled: true,
                    fallbackBuvid: fallbackBuvid, effectiveDeviceCookies: effectiveDeviceCookies)
            } else {
                snapshotsByPurpose[purpose] = BiliAccountCredentialSnapshot(
                    accountMID: nil, cookieHeader: anonHeader, anonymousCookieHeader: anonHeader,
                    accessKey: nil, credentialKind: .unknown, isLoggedIn: false, csrfToken: nil,
                    version: resolution.version, isPurposeEnabled: false)
            }
        }
        let mainSnapshot = snapshotsByPurpose[.main] ?? BiliAccountCredentialSnapshot(
            accountMID: nil, cookieHeader: anonHeader, anonymousCookieHeader: anonHeader,
            accessKey: nil, credentialKind: .unknown, isLoggedIn: false, csrfToken: nil,
            version: playbackCredentialVersion, isPurposeEnabled: false)
        let guestKey = "guest-\(fallbackBuvid)"
        let credentialSuffix = "login-\(loginCredentialKind.rawValue)"
        let normalKey: String
        if let mid = Self.cookieValue(named: "DedeUserID", in: mainHeader) {
            normalKey = "mid-\(mid)|\(credentialSuffix)"
        } else {
            normalKey = (sessdata?.isEmpty == false) ? "auth-cookie|\(credentialSuffix)" : "anon-\(fallbackBuvid)"
        }
        let recommendSnapshot = snapshotsByPurpose[.recommend] ?? mainSnapshot
        let recommendKey: String
        if let mid = recommendSnapshot.accountMID {
            recommendKey = "mid-\(mid)|login-\(recommendSnapshot.credentialKind.rawValue)"
        } else {
            recommendKey =
                recommendSnapshot.isLoggedIn
                ? "auth-cookie|login-\(recommendSnapshot.credentialKind.rawValue)" : "anon-\(fallbackBuvid)"
        }
        let next = ThreadSafeState(
            snapshotsByPurpose: snapshotsByPurpose,
            mainSnapshot: mainSnapshot,
            anonymousDeviceCookies: effectiveDeviceCookies,
            cookiesByMID: cookiesByMID,
            mainMIDString: mainAccountMID.map(String.init),
            recommendCacheIdentityKeyGuest: guestKey,
            recommendCacheIdentityKeyNormal: normalKey,
            recommendCacheIdentityKeyMultiAccount: recommendKey)
        threadSafeState.withLock { $0 = next }
    }
    func credentialSnapshot(for purpose: BiliAccountPurpose, multiAccountEnabled: Bool) -> BiliAccountCredentialSnapshot
    {
        let resolution = accountResolution(for: multiAccountEnabled ? purpose : .main)
        guard resolution.isEnabled, let mid = resolution.mid, let credentials = credentialsByMID[mid] else {
            let anon = anonymousCookieHeader()
            return BiliAccountCredentialSnapshot(accountMID: nil, cookieHeader: anon, anonymousCookieHeader: anon,
                accessKey: nil, credentialKind: .unknown, isLoggedIn: false, csrfToken: nil,
                version: resolution.version, isPurposeEnabled: false)
        }
        return credentialSnapshot(
            mid: mid, credentials: credentials, version: resolution.version, isPurposeEnabled: true)
    }
    func credentialSnapshot(forAccountMID mid: Int) -> BiliAccountCredentialSnapshot? {
        credentialsByMID[mid].map {
            credentialSnapshot(mid: mid, credentials: $0, version: accountConfigurationVersion, isPurposeEnabled: true)
        }
    }
    func accountCacheIdentityKey(for purpose: BiliAccountPurpose, multiAccountEnabled: Bool) -> String {
        let s = credentialSnapshot(for: purpose, multiAccountEnabled: multiAccountEnabled)
        return "\(purpose.rawValue)|mid-\(s.accountMID ?? 0)|credential-\(s.version)|enabled-\(s.isPurposeEnabled)"
    }
    func csrfToken() -> String? { Self.cookieValue(named: "bili_jct", in: cookieHeader()) }
    func saveSESSDATA(_ value: String) throws {
        guard let trimmed = value.trimmedNil else {
            try logout()
            return
        }
        guard let mainAccountMID else { throw MultiAccountSessionError.missingUserID }
        _ = try upsertAccount(cookies: ["SESSDATA": trimmed, "DedeUserID": String(mainAccountMID)],
            credentialKind: loginCredentialKind, makeMain: true)
    }
    func saveLoginCookies(_ cookies: [HTTPCookie], credentialKind: LoginCredentialKind? = nil) throws {
        try saveLoginCookies(
            cookies.reduce(into: [String: String]()) { $0[$1.name] = $1.value }, credentialKind: credentialKind)
    }
    func saveLoginCookies(_ cookies: [String: String], credentialKind: LoginCredentialKind? = nil) throws {
        _ = try upsertAccount(cookies: cookies, credentialKind: credentialKind ?? loginCredentialKind, makeMain: true)
    }
    @discardableResult func saveAdditionalAccount(_ cookies: [HTTPCookie], credentialKind: LoginCredentialKind = .web)
        throws -> BiliAccountSummary {
        try upsertAccount(
            cookies: cookies.reduce(into: [String: String]()) { $0[$1.name] = $1.value },
            credentialKind: credentialKind, makeMain: accounts.isEmpty)
    }
    func updateUser(_ user: NavUserInfo?) {
        guard let mainAccountMID else {
            self.user = user
            return
        }
        updateAccountUser(mid: mainAccountMID, user: user)
    }
    func updateAccountUser(mid: Int, user: NavUserInfo?) {
        guard let index = accounts.firstIndex(where: { $0.mid == mid }) else { return }
        if let user {
            accounts[index].name = user.uname
            accounts[index].face = user.face
            if let vipStatus = user.vipStatus { accounts[index].isVIP = vipStatus == 1 }
        }
        if mainAccountMID == mid { self.user = user ?? Self.navUserInfo(from: accounts[index]) }
        accountConfigurationVersion &+= 1
        try? persistRegistry()
    }
    var isInteractionAccountVIP: Bool {
        if let targetMID = interactionAccountMID ?? mainAccountMID,
            let account = accounts.first(where: { $0.mid == targetMID }) {
            if let isVIP = account.isVIP { return isVIP }
            if targetMID == mainAccountMID, let user { return user.isVIP }
        }
        return user?.isVIP ?? false
    }
    func selectMainAccount(mid: Int) throws {
        guard credentialsByMID[mid] != nil else { throw MultiAccountSessionError.accountNotFound }
        guard mainAccountMID != mid else { return }
        mainAccountMID = mid
        if recommendAccountMID == nil {
            recommendAccountMID = mid
            recommendAccountCredentialVersion &+= 1
        }
        if playbackAccountMID == nil {
            playbackAccountMID = mid
            playbackAccountCredentialVersion &+= 1
        }
        if dynamicFeedAccountMID == nil {
            dynamicFeedAccountMID = mid
            dynamicFeedAccountCredentialVersion &+= 1
        }
        if interactionAccountMID == nil {
            interactionAccountMID = mid
            interactionAccountCredentialVersion &+= 1
        }
        syncPublishedMainAccount()
        accountConfigurationVersion &+= 1
        playbackCredentialVersion &+= 1
        historyAccountCredentialVersion &+= 1
        syncThreadSafeSnapshot()
        try persistRegistry()
        try mirrorMainCredentialsToLegacyKeys()
    }
    private func selectRoleAccount(mid: Int, midKeyPath: ReferenceWritableKeyPath<SessionStore, Int?>,
        versionKeyPath: ReferenceWritableKeyPath<SessionStore, Int>, bumpsHistory: Bool = false) throws {
        guard credentialsByMID[mid] != nil else { throw MultiAccountSessionError.accountNotFound }
        guard self[keyPath: midKeyPath] != mid else { return }
        self[keyPath: midKeyPath] = mid
        self[keyPath: versionKeyPath] &+= 1
        if bumpsHistory { historyAccountCredentialVersion &+= 1 }
        accountConfigurationVersion &+= 1
        syncThreadSafeSnapshot()
        try persistRegistry()
    }
    func selectRecommendAccount(mid: Int) throws {
        try selectRoleAccount(
            mid: mid, midKeyPath: \.recommendAccountMID, versionKeyPath: \.recommendAccountCredentialVersion)
    }
    func selectPlaybackAccount(mid: Int) throws {
        try selectRoleAccount(mid: mid, midKeyPath: \.playbackAccountMID,
            versionKeyPath: \.playbackAccountCredentialVersion, bumpsHistory: true)
    }
    func selectDynamicFeedAccount(mid: Int) throws {
        try selectRoleAccount(
            mid: mid, midKeyPath: \.dynamicFeedAccountMID, versionKeyPath: \.dynamicFeedAccountCredentialVersion)
    }
    func selectInteractionAccount(mid: Int) throws {
        try selectRoleAccount(
            mid: mid, midKeyPath: \.interactionAccountMID, versionKeyPath: \.interactionAccountCredentialVersion)
    }
    func setHistoryAccountPolicy(_ policy: WatchHistoryAccountPolicy) throws {
        guard historyAccountPolicy != policy else { return }
        historyAccountPolicy = policy
        historyAccountCredentialVersion &+= 1
        accountConfigurationVersion &+= 1
        syncThreadSafeSnapshot()
        try persistRegistry()
    }
    func removeAccount(mid: Int) throws {
        guard credentialsByMID[mid] != nil else { throw MultiAccountSessionError.accountNotFound }
        guard mainAccountMID != mid else { throw MultiAccountSessionError.cannotRemoveMainAccount }
        credentialsByMID[mid] = nil
        accounts.removeAll { $0.mid == mid }
        try deleteAccountCredentials(for: mid)
        ScopedCommentDraftCache.shared.remove(accountMID: mid)
        if recommendAccountMID == mid {
            recommendAccountMID = mainAccountMID
            recommendAccountCredentialVersion &+= 1
        }
        if playbackAccountMID == mid {
            playbackAccountMID = mainAccountMID
            playbackAccountCredentialVersion &+= 1
        }
        if dynamicFeedAccountMID == mid {
            dynamicFeedAccountMID = mainAccountMID
            dynamicFeedAccountCredentialVersion &+= 1
        }
        if interactionAccountMID == mid {
            interactionAccountMID = mainAccountMID
            interactionAccountCredentialVersion &+= 1
        }
        historyAccountCredentialVersion &+= 1
        accountConfigurationVersion &+= 1
        syncThreadSafeSnapshot()
        try persistCredentialsBundle()
        try persistRegistry()
    }
    func logout() throws {
        let allMIDs = Set(credentialsByMID.keys).union(accounts.map(\.mid))
        for mid in allMIDs {
            try? deleteAccountCredentials(for: mid)
            ScopedCommentDraftCache.shared.remove(accountMID: mid)
        }
        for key in [
            accountRegistryKey, accountCredentialsBundleKey, sessdataKey, accessKeyKey, refreshTokenKey,
            loginCookieHeaderKey, loginCredentialKindKey,
        ] {
            try? keychain.delete(key)
        }
        credentialStorageError = nil
        credentialsByMID = [:]
        accounts = []
        mainAccountMID = nil
        recommendAccountMID = nil
        playbackAccountMID = nil
        dynamicFeedAccountMID = nil
        interactionAccountMID = nil
        historyAccountPolicy = .main
        sessdata = nil
        accessKey = nil
        loginCookieHeader = nil
        loginCredentialKind = .unknown
        user = nil
        bumpAllVersions()
        syncThreadSafeSnapshot()
    }
    func buvid3() -> String {
        if let existing = defaults.string(forKey: buvidKey)?.trimmedNil, !existing.isEmpty {
            if !Self.isLegacyGeneratedBuvid3(existing) { return existing }
        }
        if let deviceBuvid = anonymousDeviceCookies["buvid3"]?.trimmedNil,
            Self.isStandardBuvid3(deviceBuvid)
        {
            defaults.set(deviceBuvid, forKey: buvidKey)
            return deviceBuvid
        }
        let newValue = Self.generatedBuvid3()
        defaults.set(newValue, forKey: buvidKey)
        anonymousDeviceCookies["buvid3"] = newValue
        persistAnonymousDeviceCookies()
        return newValue
    }
    func mergeDeviceFingerprintCookies(_ cookies: [String: String], forAccountMID mid: String? = nil) {
        mergeScopedCookies(
            cookies, allowedNames: Self.deviceFingerprintCookieNames, forAccountMID: mid,
            alsoUpdateAnonymousDeviceStore: true)
    }
    func mergeResponseCookies(_ cookies: [String: String], forAccountMID mid: String?) {
        let hasAccountMID = mid?.trimmedNil != nil
        mergeScopedCookies(
            cookies,
            allowedNames: hasAccountMID ? Self.responseWritebackCookieNames : Self.deviceFingerprintCookieNames,
            forAccountMID: mid,
            alsoUpdateAnonymousDeviceStore: !hasAccountMID)
    }
    private func mergeScopedCookies(
        _ cookies: [String: String], allowedNames: Set<String>, forAccountMID mid: String?,
        alsoUpdateAnonymousDeviceStore: Bool
    ) {
        let filtered = cookies.reduce(into: [String: String]()) { result, pair in
            guard allowedNames.contains(pair.key), let value = pair.value.trimmedNil else { return }
            result[pair.key] = value
        }
        guard !filtered.isEmpty else { return }
        var didChangeDeviceStore = false
        var didChangeAccountStore = false
        var targetAccountMID: Int?
        var updatedAccountCredentials: StoredBiliAccountCredentials?
        if let midString = mid?.trimmedNil {
            // Strict account routing: never fall back to mainAccountMID for in-flight responses.
            guard let parsedMID = Int(midString), parsedMID > 0,
                var accountCredentials = credentialsByMID[parsedMID]
            else { return }
            var currentValues = Self.cookieValues(in: accountCredentials.cookieHeader)
            var accountChanged = false
            for (name, incomingValue) in filtered {
                let existingValue = currentValues[name]
                if name == "buvid3" {
                    if let existingValue, Self.isStandardBuvid3(existingValue), !Self.isStandardBuvid3(incomingValue) {
                        continue
                    }
                    if existingValue != incomingValue {
                        currentValues[name] = incomingValue
                        accountChanged = true
                    }
                    if Self.isStandardBuvid3(incomingValue) {
                        if anonymousDeviceCookies["buvid3"] != incomingValue {
                            anonymousDeviceCookies["buvid3"] = incomingValue
                            didChangeDeviceStore = true
                        }
                        if defaults.string(forKey: buvidKey) != incomingValue {
                            defaults.set(incomingValue, forKey: buvidKey)
                        }
                    }
                } else if existingValue != incomingValue {
                    currentValues[name] = incomingValue
                    accountChanged = true
                }
            }
            if accountChanged {
                accountCredentials.cookieHeader = Self.cookieHeader(from: currentValues)
                credentialsByMID[parsedMID] = accountCredentials
                if mainAccountMID == parsedMID {
                    loginCookieHeader = accountCredentials.cookieHeader
                }
                targetAccountMID = parsedMID
                updatedAccountCredentials = accountCredentials
                didChangeAccountStore = true
            }
        }
        if alsoUpdateAnonymousDeviceStore || mid?.trimmedNil == nil {
            for (name, incomingValue) in filtered where Self.deviceFingerprintCookieNames.contains(name) {
                let existingValue = anonymousDeviceCookies[name]
                if name == "buvid3" {
                    if let existingValue, Self.isStandardBuvid3(existingValue), !Self.isStandardBuvid3(incomingValue) {
                        continue
                    }
                    if existingValue != incomingValue {
                        anonymousDeviceCookies[name] = incomingValue
                        didChangeDeviceStore = true
                    }
                    if Self.isStandardBuvid3(incomingValue), defaults.string(forKey: buvidKey) != incomingValue {
                        defaults.set(incomingValue, forKey: buvidKey)
                    }
                } else if existingValue != incomingValue {
                    anonymousDeviceCookies[name] = incomingValue
                    didChangeDeviceStore = true
                }
            }
        }
        guard didChangeDeviceStore || didChangeAccountStore else { return }
        if didChangeDeviceStore { persistAnonymousDeviceCookies() }
        if didChangeAccountStore, let targetAccountMID, let updatedAccountCredentials {
            if credentialStorageError == nil {
                try? persistAccountCredentials(updatedAccountCredentials, for: targetAccountMID)
                try? persistCredentialsBundle()
                if mainAccountMID == targetAccountMID {
                    try? mirrorMainCredentialsToLegacyKeys()
                }
            }
        }
        // Intentionally do NOT bump playbackCredentialVersion so response cookies never wipe feed/play caches.
        syncThreadSafeSnapshot()
    }
    private func upsertAccount(cookies: [String: String], credentialKind: LoginCredentialKind, makeMain: Bool) throws
        -> BiliAccountSummary {
        guard credentialStorageError == nil else { throw KeychainError.recoveryRequired }
        guard let mid = cookies["DedeUserID"]?.trimmedNil.flatMap(Int.init) ?? mainAccountMID, mid > 0 else {
            throw MultiAccountSessionError.missingUserID
        }
        let existing = credentialsByMID[mid]
        let incomingSESSDATA = cookies["SESSDATA"]?.trimmedNil
        let replacesSession =
            incomingSESSDATA.map { $0 != Self.cookieValue(named: "SESSDATA", in: existing?.cookieHeader) } ?? false
        var mergedCookies = Self.cookieValues(in: existing?.cookieHeader)
        if replacesSession { Self.accountBoundCookieNames.forEach { mergedCookies[$0] = nil } }
        for name in Self.loginCookieNames {
            if let value = cookies[name]?.trimmedNil { mergedCookies[name] = value }
        }
        if let incomingSESSDATA { mergedCookies["SESSDATA"] = incomingSESSDATA }
        guard mergedCookies["SESSDATA"]?.trimmedNil != nil else { throw MultiAccountSessionError.missingSession }
        mergedCookies["DedeUserID"] = String(mid)
        if mergedCookies["buvid3"]?.isEmpty != false
            || mergedCookies["buvid3"].map(Self.isLegacyGeneratedBuvid3) == true
        {
            if let deviceBuvid = anonymousDeviceCookies["buvid3"]?.trimmedNil, Self.isStandardBuvid3(deviceBuvid) {
                mergedCookies["buvid3"] = deviceBuvid
            } else {
                mergedCookies["buvid3"] = Self.generatedBuvid3()
            }
        } else if let incomingBuvid = mergedCookies["buvid3"], Self.isStandardBuvid3(incomingBuvid) {
            if anonymousDeviceCookies["buvid3"] != incomingBuvid {
                anonymousDeviceCookies["buvid3"] = incomingBuvid
                persistAnonymousDeviceCookies()
            }
            if defaults.string(forKey: buvidKey) != incomingBuvid {
                defaults.set(incomingBuvid, forKey: buvidKey)
            }
        }
        for name in Self.deviceFingerprintCookieNames where mergedCookies[name]?.isEmpty != false {
            if let cached = anonymousDeviceCookies[name]?.trimmedNil { mergedCookies[name] = cached }
        }
        let incomingAccessKey = cookies["access_key"]?.trimmedNil
        let resolvedAccessKey = incomingAccessKey ?? (replacesSession ? nil : existing?.accessKey)
        let incomingRefreshToken = cookies["refresh_token"]?.trimmedNil
        let resolvedRefreshToken = incomingRefreshToken ?? (replacesSession ? nil : existing?.refreshToken)
        let incomingExpiresAt: Int? = {
            if let expiresAt = cookies["access_key_expires_at"]?.trimmedNil.flatMap(Int.init), expiresAt > 0 {
                return expiresAt
            }
            if let expiresIn = cookies["access_key_expires_in"]?.trimmedNil.flatMap(Int.init), expiresIn > 0 {
                return Int(Date().timeIntervalSince1970) + expiresIn
            }
            return nil
        }()
        let resolvedExpiresAt = incomingExpiresAt ?? (replacesSession ? nil : existing?.accessKeyExpiresAt)
        let credentials = StoredBiliAccountCredentials(cookieHeader: Self.cookieHeader(from: mergedCookies),
            accessKey: resolvedAccessKey, credentialKind: credentialKind,
            refreshToken: resolvedRefreshToken, accessKeyExpiresAt: resolvedExpiresAt)
        try persistAccountCredentials(credentials, for: mid)
        credentialsByMID[mid] = credentials
        if let index = accounts.firstIndex(where: { $0.mid == mid }) {
            accounts[index].credentialKind = credentialKind
        } else { accounts.append(BiliAccountSummary(mid: mid, name: nil, face: nil, credentialKind: credentialKind)) }
        accounts.sort { $0.mid < $1.mid }
        if mainAccountMID == nil || makeMain { mainAccountMID = mid }
        if recommendAccountMID == nil { recommendAccountMID = mainAccountMID }
        if playbackAccountMID == nil { playbackAccountMID = mainAccountMID }
        if dynamicFeedAccountMID == nil { dynamicFeedAccountMID = mainAccountMID }
        if interactionAccountMID == nil { interactionAccountMID = mainAccountMID }
        if mainAccountMID == mid {
            syncPublishedMainAccount()
            try mirrorMainCredentialsToLegacyKeys()
            playbackCredentialVersion &+= 1
        }
        if recommendAccountMID == mid { recommendAccountCredentialVersion &+= 1 }
        if playbackAccountMID == mid { playbackAccountCredentialVersion &+= 1 }
        if dynamicFeedAccountMID == mid { dynamicFeedAccountCredentialVersion &+= 1 }
        if interactionAccountMID == mid { interactionAccountCredentialVersion &+= 1 }
        historyAccountCredentialVersion &+= 1
        accountConfigurationVersion &+= 1
        syncThreadSafeSnapshot()
        try persistCredentialsBundle()
        try persistRegistry()
        return accountSummary(mid: mid)!
    }
    private func accountResolution(for purpose: BiliAccountPurpose) -> (mid: Int?, version: Int, isEnabled: Bool) {
        let valid = { (m: Int?) -> Int? in (m != nil && self.credentialsByMID[m!] != nil) ? m : nil }
        switch purpose {
        case .main: return (mainAccountMID, playbackCredentialVersion, true)
        case .recommend: return (valid(recommendAccountMID) ?? mainAccountMID, recommendAccountCredentialVersion, true)
        case .playback: return (valid(playbackAccountMID) ?? mainAccountMID, playbackAccountCredentialVersion, true)
        case .dynamicFeed:
            return (valid(dynamicFeedAccountMID) ?? mainAccountMID, dynamicFeedAccountCredentialVersion, true)
        case .interaction:
            return (valid(interactionAccountMID) ?? mainAccountMID, interactionAccountCredentialVersion, true)
        case .historyRead:
            return (historyAccountPolicy == .playback ? valid(playbackAccountMID) ?? mainAccountMID : mainAccountMID,
                historyAccountCredentialVersion, true)
        case .historyWrite:
            guard historyAccountPolicy != .disabled else { return (nil, historyAccountCredentialVersion, false) }
            return (historyAccountPolicy == .playback ? valid(playbackAccountMID) ?? mainAccountMID : mainAccountMID,
                historyAccountCredentialVersion, true)
        }
    }
    private func resolvedEffectiveDeviceCookies(fallbackBuvid: String) -> [String: String] {
        var effectiveDeviceCookies = anonymousDeviceCookies
        if effectiveDeviceCookies["buvid3"]?.isEmpty != false {
            effectiveDeviceCookies["buvid3"] = fallbackBuvid
        }
        return effectiveDeviceCookies
    }
    private func credentialSnapshot(mid: Int, credentials: StoredBiliAccountCredentials, version: Int,
        isPurposeEnabled: Bool) -> BiliAccountCredentialSnapshot {
        let fallbackBuvid = buvid3()
        return Self.buildCredentialSnapshot(
            mid: mid, credentials: credentials, version: version, isPurposeEnabled: isPurposeEnabled,
            fallbackBuvid: fallbackBuvid,
            effectiveDeviceCookies: resolvedEffectiveDeviceCookies(fallbackBuvid: fallbackBuvid))
    }
    private nonisolated static func buildCredentialSnapshot(
        mid: Int, credentials: StoredBiliAccountCredentials, version: Int, isPurposeEnabled: Bool,
        fallbackBuvid: String, effectiveDeviceCookies: [String: String]
    ) -> BiliAccountCredentialSnapshot {
        let header = Self.resolvedCookieHeader(
            from: credentials.cookieHeader,
            fallbackSESSDATA: Self.cookieValue(named: "SESSDATA", in: credentials.cookieHeader),
            fallbackBuvid3: fallbackBuvid)
        let parsedCookies = Self.cookieValues(in: header)
        let buvid = parsedCookies["buvid3"] ?? fallbackBuvid
        var purposeAnon = effectiveDeviceCookies
        purposeAnon["buvid3"] = buvid
        return BiliAccountCredentialSnapshot(
            accountMID: mid, cookieHeader: header,
            anonymousCookieHeader: Self.cookieHeader(from: purposeAnon, allowedNames: Self.deviceFingerprintCookieNames),
            accessKey: credentials.accessKey?.trimmedNil, credentialKind: credentials.credentialKind,
            isLoggedIn: parsedCookies["SESSDATA"]?.isEmpty == false,
            csrfToken: parsedCookies["bili_jct"], version: version,
            isPurposeEnabled: isPurposeEnabled)
    }
    private func resolvedCookieHeader(from header: String?, fallbackSESSDATA: String?) -> String {
        Self.resolvedCookieHeader(from: header, fallbackSESSDATA: fallbackSESSDATA, fallbackBuvid3: buvid3())
    }
    private nonisolated static func resolvedCookieHeader(
        from header: String?, fallbackSESSDATA: String?, fallbackBuvid3: String
    ) -> String {
        var values = Self.cookieValues(in: header)
        if let fallbackSESSDATA = fallbackSESSDATA?.trimmedNil { values["SESSDATA"] = fallbackSESSDATA }
        if values["buvid3"]?.isEmpty != false { values["buvid3"] = fallbackBuvid3 }
        return Self.cookieHeader(from: values)
    }
    private func syncPublishedMainAccount() {
        guard let mainAccountMID, let credentials = credentialsByMID[mainAccountMID] else {
            sessdata = nil
            accessKey = nil
            loginCookieHeader = nil
            loginCredentialKind = .unknown
            user = nil
            return
        }
        loginCookieHeader = credentials.cookieHeader
        sessdata = Self.cookieValue(named: "SESSDATA", in: credentials.cookieHeader)
        accessKey = credentials.accessKey
        loginCredentialKind = credentials.credentialKind
        user = accountSummary(mid: mainAccountMID).map(Self.navUserInfo)
    }
    private func persistRegistry() throws {
        guard credentialStorageError == nil else { throw KeychainError.recoveryRequired }
        let registry = StoredBiliAccountRegistry(accounts: accounts, mainAccountMID: mainAccountMID,
            playbackAccountMID: playbackAccountMID, dynamicFeedAccountMID: dynamicFeedAccountMID,
            interactionAccountMID: interactionAccountMID, recommendAccountMID: recommendAccountMID,
            historyPolicy: historyAccountPolicy)
        if let value = String(data: try JSONEncoder.bili.encode(registry), encoding: .utf8) {
            try keychain.save(value, for: accountRegistryKey)
        }
    }
    func appTokenMetadata(forAccountMID mid: Int? = nil) -> AppAccountTokenMetadata? {
        guard let targetMID = mid ?? mainAccountMID,
            let credentials = credentialsByMID[targetMID],
            let accessKey = credentials.accessKey?.trimmedNil
        else { return nil }
        return AppAccountTokenMetadata(
            mid: targetMID, accessKey: accessKey, refreshToken: credentials.refreshToken?.trimmedNil,
            expiresAt: credentials.accessKeyExpiresAt, credentialKind: credentials.credentialKind)
    }
    func updateAccessKeyExpiresAt(_ expiresAt: Int, forAccountMID mid: Int) {
        guard expiresAt > 0, var credentials = credentialsByMID[mid],
            credentials.accessKeyExpiresAt != expiresAt
        else { return }
        credentials.accessKeyExpiresAt = expiresAt
        credentialsByMID[mid] = credentials
        try? persistCredentialsBundle()
    }
    func applyRefreshedAppSession(
        forAccountMID mid: Int, accessKey newAccessKey: String, refreshToken newRefreshToken: String?,
        expiresAt newExpiresAt: Int?, cookies refreshedCookies: [String: String]
    ) {
        guard let trimmedAccessKey = newAccessKey.trimmedNil, var credentials = credentialsByMID[mid] else { return }
        var mergedCookies = Self.cookieValues(in: credentials.cookieHeader)
        let allowedRefreshCookies = Set(["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid", "b_nut"])
        for (name, value) in refreshedCookies where allowedRefreshCookies.contains(name) {
            if let trimmed = value.trimmedNil { mergedCookies[name] = trimmed }
        }
        mergedCookies["DedeUserID"] = String(mid)
        credentials.cookieHeader = Self.cookieHeader(from: mergedCookies)
        credentials.accessKey = trimmedAccessKey
        if let trimmedRefresh = newRefreshToken?.trimmedNil { credentials.refreshToken = trimmedRefresh }
        if let newExpiresAt, newExpiresAt > 0 { credentials.accessKeyExpiresAt = newExpiresAt }
        credentialsByMID[mid] = credentials
        try? persistAccountCredentials(credentials, for: mid)
        try? persistCredentialsBundle()
        if mainAccountMID == mid {
            syncPublishedMainAccount()
            try? mirrorMainCredentialsToLegacyKeys()
        }
        syncThreadSafeSnapshot()
    }
    func markAccessKeyInvalidated(forAccountMID mid: Int, expectedAccessKey: String) {
        guard var credentials = credentialsByMID[mid],
            credentials.accessKey?.trimmedNil == expectedAccessKey
        else { return }
        credentials.accessKey = nil
        credentials.accessKeyExpiresAt = nil
        credentialsByMID[mid] = credentials
        try? persistAccountCredentials(credentials, for: mid)
        try? persistCredentialsBundle()
        if mainAccountMID == mid {
            syncPublishedMainAccount()
            try? mirrorMainCredentialsToLegacyKeys()
        }
        syncThreadSafeSnapshot()
    }
    private func persistAccountCredentials(_ credentials: StoredBiliAccountCredentials, for mid: Int) throws {
        try keychain.save(credentials.cookieHeader, for: "MULTI_ACCOUNT_\(mid)_COOKIE_HEADER")
        try keychain.save(credentials.credentialKind.rawValue, for: "MULTI_ACCOUNT_\(mid)_CREDENTIAL_KIND")
        if let accessKey = credentials.accessKey?.trimmedNil {
            try keychain.save(accessKey, for: "MULTI_ACCOUNT_\(mid)_ACCESS_KEY")
        } else { try keychain.delete("MULTI_ACCOUNT_\(mid)_ACCESS_KEY") }
        if let refreshToken = credentials.refreshToken?.trimmedNil {
            try keychain.save(refreshToken, for: "MULTI_ACCOUNT_\(mid)_REFRESH_TOKEN")
        } else { try keychain.delete("MULTI_ACCOUNT_\(mid)_REFRESH_TOKEN") }
    }
    private func deleteAccountCredentials(for mid: Int) throws {
        try keychain.delete("MULTI_ACCOUNT_\(mid)_COOKIE_HEADER")
        try keychain.delete("MULTI_ACCOUNT_\(mid)_ACCESS_KEY")
        try keychain.delete("MULTI_ACCOUNT_\(mid)_REFRESH_TOKEN")
        try keychain.delete("MULTI_ACCOUNT_\(mid)_CREDENTIAL_KIND")
    }
    private func mirrorMainCredentialsToLegacyKeys() throws {
        guard let mainAccountMID, let credentials = credentialsByMID[mainAccountMID] else { return }
        try keychain.save(Self.cookieValue(named: "SESSDATA", in: credentials.cookieHeader) ?? "", for: sessdataKey)
        try keychain.save(credentials.cookieHeader, for: loginCookieHeaderKey)
        try keychain.save(credentials.credentialKind.rawValue, for: loginCredentialKindKey)
        if let accessKey = credentials.accessKey?.trimmedNil {
            try keychain.save(accessKey, for: accessKeyKey)
        } else { try keychain.delete(accessKeyKey) }
        if let refreshToken = credentials.refreshToken?.trimmedNil {
            try keychain.save(refreshToken, for: refreshTokenKey)
        } else { try keychain.delete(refreshTokenKey) }
    }
    private func persistCredentialsBundle() throws {
        guard credentialStorageError == nil else { throw KeychainError.recoveryRequired }
        if credentialsByMID.isEmpty {
            try? keychain.delete(accountCredentialsBundleKey)
            return
        }
        if let value = String(data: try JSONEncoder.bili.encode(credentialsByMID), encoding: .utf8) {
            try keychain.save(value, for: accountCredentialsBundleKey)
        }
    }
    private static func loadCredentialsBundle(from keychain: KeychainStore, key: String)
        -> [Int: StoredBiliAccountCredentials]?
    {
        guard let raw = try? keychain.read(key), let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder.bili.decode([Int: StoredBiliAccountCredentials].self, from: data)
    }
    private static func loadRegistry(from keychain: KeychainStore, key: String) -> StoredBiliAccountRegistry? {
        guard let raw = try? keychain.read(key), let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder.bili.decode(StoredBiliAccountRegistry.self, from: data)
    }
    private static func loadCredentials(for mid: Int, from keychain: KeychainStore) -> StoredBiliAccountCredentials? {
        guard let header = try? keychain.read("MULTI_ACCOUNT_\(mid)_COOKIE_HEADER"),
            cookieValue(named: "SESSDATA", in: header)?.isEmpty == false
        else { return nil }
        return StoredBiliAccountCredentials(
            cookieHeader: header, accessKey: try? keychain.read("MULTI_ACCOUNT_\(mid)_ACCESS_KEY"),
            credentialKind: loadCredentialKind(from: keychain, key: "MULTI_ACCOUNT_\(mid)_CREDENTIAL_KIND"),
            refreshToken: try? keychain.read("MULTI_ACCOUNT_\(mid)_REFRESH_TOKEN"))
    }
    private static func loadCredentialKind(from keychain: KeychainStore, key: String) -> LoginCredentialKind {
        (try? keychain.read(key)).flatMap(LoginCredentialKind.init(rawValue:)) ?? .unknown
    }
    private static func navUserInfo(from summary: BiliAccountSummary) -> NavUserInfo {
        NavUserInfo(
            isLogin: true, face: summary.face, uname: summary.name, mid: summary.mid, wbiImg: nil,
            vipStatus: summary.isVIP.map { $0 ? 1 : 0 })
    }
    private static func generatedBuvid3() -> String {
        "\(UUID().uuidString.uppercased())\(String(format: "%05d", Int.random(in: 0..<100_000)))infoc"
    }
    nonisolated static func isStandardBuvid3(_ value: String) -> Bool {
        let pattern = #"^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}[0-9]{5}infoc$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }
    nonisolated static func isLegacyGeneratedBuvid3(_ value: String) -> Bool {
        let pattern = #"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}infoc$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }
    private func persistAnonymousDeviceCookies() {
        let filtered = anonymousDeviceCookies.reduce(into: [String: String]()) { result, pair in
            if Self.deviceFingerprintCookieNames.contains(pair.key), let value = pair.value.trimmedNil {
                result[pair.key] = value
            }
        }
        if filtered.isEmpty {
            defaults.removeObject(forKey: anonymousDeviceCookiesKey)
        } else {
            defaults.set(filtered, forKey: anonymousDeviceCookiesKey)
        }
    }
    private static func loadAnonymousDeviceCookies(from defaults: UserDefaults, key: String) -> [String: String] {
        guard let raw = defaults.dictionary(forKey: key) as? [String: String] else { return [:] }
        return raw.reduce(into: [String: String]()) { result, pair in
            if deviceFingerprintCookieNames.contains(pair.key), let value = pair.value.trimmedNil {
                result[pair.key] = value
            }
        }
    }
    nonisolated static let deviceFingerprintCookieNames: Set<String> = [
        "buvid3", "buvid4", "b_nut", "buvid_fp", "buvid_fp_plain", "_uuid", "b_lsid",
    ]
    nonisolated static let responseWritebackCookieNames: Set<String> = deviceFingerprintCookieNames.union([
        "bili_ticket", "bili_ticket_expires",
    ])
    nonisolated private static let loginCookieNames = [
        "buvid3", "buvid4", "b_nut", "buvid_fp", "buvid_fp_plain", "_uuid", "b_lsid", "bili_ticket",
        "bili_ticket_expires", "DedeUserID", "DedeUserID__ckMd5", "SESSDATA", "bili_jct", "sid", "CURRENT_FNVAL",
        "CURRENT_QUALITY"]
    nonisolated private static let accountBoundCookieNames: Set<String> = [
        "SESSDATA", "DedeUserID", "DedeUserID__ckMd5", "bili_jct", "sid", "bili_ticket", "bili_ticket_expires"]
    private nonisolated static func cookieValue(named name: String, in header: String?) -> String? {
        cookieValues(in: header)[name]
    }
    private nonisolated static func cookieValues(in header: String?) -> [String: String] {
        guard let header else { return [:] }
        return header.split(separator: ";").reduce(into: [String: String]()) { values, item in
            let pair = item.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if pair.count == 2, !pair[0].isEmpty, !pair[1].isEmpty { values[pair[0]] = pair[1] }
        }
    }
    private nonisolated static func cookieHeader(from values: [String: String], allowedNames: Set<String>? = nil)
        -> String
    {
        loginCookieNames.compactMap { name in
            if let allowedNames, !allowedNames.contains(name) { return nil }
            return values[name]?.emptyToNil.map { "\(name)=\($0)" }
        }.joined(separator: "; ")
    }
}
