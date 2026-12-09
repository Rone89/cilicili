import Combine
import Foundation
import os

nonisolated enum LoginCredentialKind: String, Codable, Sendable {
    case unknown, web, appQRCodeTV, appSMS
}

nonisolated enum BiliAccountPurpose: String, Codable, CaseIterable, Sendable {
    case main, playback, dynamicFeed, interaction, historyRead, historyWrite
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
    var historyPolicy: WatchHistoryAccountPolicy
}

nonisolated struct StoredBiliAccountCredentials: Codable, Equatable, Sendable {
    var cookieHeader: String
    var accessKey: String?
    var credentialKind: LoginCredentialKind
}

@MainActor final class SessionStore: ObservableObject {
    @Published private(set) var credentialStorageError: String? = nil
    @Published private(set) var sessdata: String?
    @Published private(set) var accessKey: String?
    @Published private(set) var loginCredentialKind: LoginCredentialKind
    @Published private(set) var user: NavUserInfo?
    @Published private(set) var playbackCredentialVersion = 0
    @Published private(set) var playbackAccountCredentialVersion = 0
    @Published private(set) var dynamicFeedAccountCredentialVersion = 0
    @Published private(set) var interactionAccountCredentialVersion = 0
    @Published private(set) var historyAccountCredentialVersion = 0
    @Published private(set) var accountConfigurationVersion = 0
    @Published private(set) var accounts: [BiliAccountSummary]
    @Published private(set) var mainAccountMID: Int?
    @Published private(set) var playbackAccountMID: Int?
    @Published private(set) var dynamicFeedAccountMID: Int?
    @Published private(set) var interactionAccountMID: Int?
    @Published private(set) var historyAccountPolicy: WatchHistoryAccountPolicy
    private let keychain: KeychainStore
    private let sessdataKey = "SESSDATA"
    private let accessKeyKey = "ACCESS_KEY"
    private let loginCookieHeaderKey = "LOGIN_COOKIE_HEADER"
    private let loginCredentialKindKey = "LOGIN_CREDENTIAL_KIND"
    private let accountRegistryKey = "MULTI_ACCOUNT_REGISTRY_V1"
    private let accountCredentialsBundleKey = "MULTI_ACCOUNT_CREDENTIALS_BUNDLE_V1"
    private let buvidKey = "buvid3"
    private var loginCookieHeader: String?
    private var credentialsByMID: [Int: StoredBiliAccountCredentials]
    private struct ThreadSafeState: Sendable {
        var credentialsByMID: [Int: StoredBiliAccountCredentials] = [:]
        var mainAccountMID, playbackAccountMID, dynamicFeedAccountMID, interactionAccountMID: Int?
        var historyAccountPolicy: WatchHistoryAccountPolicy = .main
        var loginCookieHeader, sessdata: String?
        var loginCredentialKind: LoginCredentialKind = .unknown
        var playbackCredentialVersion = 0
        var playbackAccountCredentialVersion = 0
        var dynamicFeedAccountCredentialVersion = 0
        var interactionAccountCredentialVersion = 0
        var historyAccountCredentialVersion = 0
        var fallbackBuvid3: String = ""
    }
    private let threadSafeState = OSAllocatedUnfairLock(initialState: ThreadSafeState())
    init(keychain: KeychainStore? = nil) {
        let keychain = keychain ?? KeychainStore()
        self.keychain = keychain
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
                if values["buvid3"]?.isEmpty != false { values["buvid3"] = Self.generatedBuvid3() }
                loadedCredentials[legacyMID] = StoredBiliAccountCredentials(
                    cookieHeader: Self.cookieHeader(from: values), accessKey: legacyAccessKey, credentialKind: legacyKind)
                loadedAccounts = [BiliAccountSummary(mid: legacyMID, name: nil, face: nil, credentialKind: legacyKind)]
                didMigrateLegacyAccount = true
            }
        }
        let validMIDs = Set(loadedAccounts.map(\.mid))
        let validOrNil = { (mid: Int?) in mid.flatMap { validMIDs.contains($0) ? $0 : nil } }
        let resolvedMainMID = validOrNil(storedRegistry?.mainAccountMID) ?? loadedAccounts.first?.mid
        let resolvedPlaybackMID = validOrNil(storedRegistry?.playbackAccountMID) ?? resolvedMainMID
        let resolvedDynamicFeedMID = validOrNil(storedRegistry?.dynamicFeedAccountMID) ?? resolvedMainMID
        let resolvedInteractionMID = validOrNil(storedRegistry?.interactionAccountMID) ?? resolvedMainMID
        let mainCredentials = resolvedMainMID.flatMap { loadedCredentials[$0] }
        let mainSummary = resolvedMainMID.flatMap { mid in loadedAccounts.first(where: { $0.mid == mid }) }
        self.accounts = loadedAccounts
        self.mainAccountMID = resolvedMainMID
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
            sr.mainAccountMID != resolvedMainMID || sr.playbackAccountMID != resolvedPlaybackMID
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
        playbackAccountCredentialVersion &+= 1
        dynamicFeedAccountCredentialVersion &+= 1
        interactionAccountCredentialVersion &+= 1
        historyAccountCredentialVersion &+= 1
        accountConfigurationVersion &+= 1
    }
    func retryCredentialStorage() {
        let restored = SessionStore(keychain: keychain)
        credentialStorageError = restored.credentialStorageError
        guard credentialStorageError == nil else { return }
        accounts = restored.accounts
        credentialsByMID = restored.credentialsByMID
        mainAccountMID = restored.mainAccountMID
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
    func anonymousCookieHeader() -> String { "buvid3=\(Self.cookieValues(in: cookieHeader())["buvid3"] ?? buvid3())" }
    func appAccessKey() -> String? { accessKey?.trimmedNil }
    func recommendCacheIdentityKey(guestModeEnabled: Bool) -> String {
        if guestModeEnabled { return "guest-\(buvid3())" }
        let credentialSuffix = "login-\(loginCredentialKind.rawValue)"
        if let mid = Self.cookieValue(named: "DedeUserID", in: cookieHeader()) {
            return "mid-\(mid)|\(credentialSuffix)"
        }
        return isLoggedIn ? "auth-cookie|\(credentialSuffix)" : "anon-\(buvid3())"
    }
    nonisolated func threadSafeCredentialSnapshot(for purpose: BiliAccountPurpose, multiAccountEnabled: Bool)
        -> BiliAccountCredentialSnapshot
    {
        let s = threadSafeState.withLock { $0 }
        let effectivePurpose: BiliAccountPurpose = multiAccountEnabled ? purpose : .main
        let valid: (Int?) -> Int? = { mid in (mid != nil && s.credentialsByMID[mid!] != nil) ? mid : nil }
        let resolution: (mid: Int?, version: Int, isEnabled: Bool)
        switch effectivePurpose {
        case .main: resolution = (s.mainAccountMID, s.playbackCredentialVersion, true)
        case .playback: resolution = (valid(s.playbackAccountMID) ?? s.mainAccountMID, s.playbackAccountCredentialVersion, true)
        case .dynamicFeed:
            resolution = (valid(s.dynamicFeedAccountMID) ?? s.mainAccountMID, s.dynamicFeedAccountCredentialVersion, true)
        case .interaction:
            resolution = (valid(s.interactionAccountMID) ?? s.mainAccountMID, s.interactionAccountCredentialVersion, true)
        case .historyRead:
            resolution = (
                s.historyAccountPolicy == .playback ? valid(s.playbackAccountMID) ?? s.mainAccountMID : s.mainAccountMID,
                s.historyAccountCredentialVersion, true)
        case .historyWrite:
            if s.historyAccountPolicy == .disabled {
                resolution = (nil, s.historyAccountCredentialVersion, false)
            } else {
                resolution = (
                    s.historyAccountPolicy == .playback
                        ? valid(s.playbackAccountMID) ?? s.mainAccountMID : s.mainAccountMID,
                    s.historyAccountCredentialVersion, true)
            }
        }
        guard resolution.isEnabled, let mid = resolution.mid, let credentials = s.credentialsByMID[mid] else {
            let mainHeader = Self.resolvedCookieHeader(
                from: s.loginCookieHeader, fallbackSESSDATA: s.sessdata, fallbackBuvid3: s.fallbackBuvid3)
            let buvid = Self.cookieValues(in: mainHeader)["buvid3"] ?? s.fallbackBuvid3
            let anon = "buvid3=\(buvid)"
            return BiliAccountCredentialSnapshot(accountMID: nil, cookieHeader: anon, anonymousCookieHeader: anon,
                accessKey: nil, credentialKind: .unknown, isLoggedIn: false, csrfToken: nil,
                version: resolution.version, isPurposeEnabled: false)
        }
        let header = Self.resolvedCookieHeader(
            from: credentials.cookieHeader,
            fallbackSESSDATA: Self.cookieValue(named: "SESSDATA", in: credentials.cookieHeader),
            fallbackBuvid3: s.fallbackBuvid3)
        let buvid = Self.cookieValue(named: "buvid3", in: header) ?? s.fallbackBuvid3
        return BiliAccountCredentialSnapshot(
            accountMID: mid, cookieHeader: header, anonymousCookieHeader: "buvid3=\(buvid)",
            accessKey: credentials.accessKey?.trimmedNil, credentialKind: credentials.credentialKind,
            isLoggedIn: Self.cookieValue(named: "SESSDATA", in: header)?.isEmpty == false,
            csrfToken: Self.cookieValue(named: "bili_jct", in: header), version: resolution.version,
            isPurposeEnabled: true)
    }
    nonisolated func threadSafeRecommendCacheIdentityKey(guestModeEnabled: Bool) -> String {
        let s = threadSafeState.withLock { $0 }
        if guestModeEnabled { return "guest-\(s.fallbackBuvid3)" }
        let credentialSuffix = "login-\(s.loginCredentialKind.rawValue)"
        let header = Self.resolvedCookieHeader(
            from: s.loginCookieHeader, fallbackSESSDATA: s.sessdata, fallbackBuvid3: s.fallbackBuvid3)
        if let mid = Self.cookieValue(named: "DedeUserID", in: header) {
            return "mid-\(mid)|\(credentialSuffix)"
        }
        return (s.sessdata?.isEmpty == false) ? "auth-cookie|\(credentialSuffix)" : "anon-\(s.fallbackBuvid3)"
    }
    private func syncThreadSafeSnapshot() {
        let fallbackBuvid = buvid3()
        let next = ThreadSafeState(
            credentialsByMID: credentialsByMID, mainAccountMID: mainAccountMID, playbackAccountMID: playbackAccountMID,
            dynamicFeedAccountMID: dynamicFeedAccountMID, interactionAccountMID: interactionAccountMID,
            historyAccountPolicy: historyAccountPolicy, loginCookieHeader: loginCookieHeader, sessdata: sessdata,
            loginCredentialKind: loginCredentialKind, playbackCredentialVersion: playbackCredentialVersion,
            playbackAccountCredentialVersion: playbackAccountCredentialVersion,
            dynamicFeedAccountCredentialVersion: dynamicFeedAccountCredentialVersion,
            interactionAccountCredentialVersion: interactionAccountCredentialVersion,
            historyAccountCredentialVersion: historyAccountCredentialVersion, fallbackBuvid3: fallbackBuvid)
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
            accountRegistryKey, accountCredentialsBundleKey, sessdataKey, accessKeyKey, loginCookieHeaderKey,
            loginCredentialKindKey,
        ] {
            try? keychain.delete(key)
        }
        credentialStorageError = nil
        credentialsByMID = [:]
        accounts = []
        mainAccountMID = nil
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
        if let existing = UserDefaults.standard.string(forKey: buvidKey), !existing.isEmpty { return existing }
        let newValue = Self.generatedBuvid3()
        UserDefaults.standard.set(newValue, forKey: buvidKey)
        return newValue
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
        if mergedCookies["buvid3"]?.isEmpty != false { mergedCookies["buvid3"] = Self.generatedBuvid3() }
        let credentials = StoredBiliAccountCredentials(cookieHeader: Self.cookieHeader(from: mergedCookies),
            accessKey: cookies["access_key"]?.trimmedNil ?? (replacesSession ? nil : existing?.accessKey),
            credentialKind: credentialKind)
        try persistAccountCredentials(credentials, for: mid)
        credentialsByMID[mid] = credentials
        if let index = accounts.firstIndex(where: { $0.mid == mid }) {
            accounts[index].credentialKind = credentialKind
        } else { accounts.append(BiliAccountSummary(mid: mid, name: nil, face: nil, credentialKind: credentialKind)) }
        accounts.sort { $0.mid < $1.mid }
        if mainAccountMID == nil || makeMain { mainAccountMID = mid }
        if playbackAccountMID == nil { playbackAccountMID = mainAccountMID }
        if dynamicFeedAccountMID == nil { dynamicFeedAccountMID = mainAccountMID }
        if interactionAccountMID == nil { interactionAccountMID = mainAccountMID }
        if mainAccountMID == mid {
            syncPublishedMainAccount()
            try mirrorMainCredentialsToLegacyKeys()
            playbackCredentialVersion &+= 1
        }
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
    private func credentialSnapshot(mid: Int, credentials: StoredBiliAccountCredentials, version: Int,
        isPurposeEnabled: Bool) -> BiliAccountCredentialSnapshot {
        let header = resolvedCookieHeader(from: credentials.cookieHeader,
            fallbackSESSDATA: Self.cookieValue(named: "SESSDATA", in: credentials.cookieHeader))
        let buvid = Self.cookieValue(named: "buvid3", in: header) ?? buvid3()
        return BiliAccountCredentialSnapshot(
            accountMID: mid, cookieHeader: header, anonymousCookieHeader: "buvid3=\(buvid)",
            accessKey: credentials.accessKey?.trimmedNil, credentialKind: credentials.credentialKind,
            isLoggedIn: Self.cookieValue(named: "SESSDATA", in: header)?.isEmpty == false,
            csrfToken: Self.cookieValue(named: "bili_jct", in: header), version: version,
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
            interactionAccountMID: interactionAccountMID, historyPolicy: historyAccountPolicy)
        if let value = String(data: try JSONEncoder.bili.encode(registry), encoding: .utf8) {
            try keychain.save(value, for: accountRegistryKey)
        }
    }
    private func persistAccountCredentials(_ credentials: StoredBiliAccountCredentials, for mid: Int) throws {
        try keychain.save(credentials.cookieHeader, for: "MULTI_ACCOUNT_\(mid)_COOKIE_HEADER")
        try keychain.save(credentials.credentialKind.rawValue, for: "MULTI_ACCOUNT_\(mid)_CREDENTIAL_KIND")
        if let accessKey = credentials.accessKey?.trimmedNil {
            try keychain.save(accessKey, for: "MULTI_ACCOUNT_\(mid)_ACCESS_KEY")
        } else { try keychain.delete("MULTI_ACCOUNT_\(mid)_ACCESS_KEY") }
    }
    private func deleteAccountCredentials(for mid: Int) throws {
        try keychain.delete("MULTI_ACCOUNT_\(mid)_COOKIE_HEADER")
        try keychain.delete("MULTI_ACCOUNT_\(mid)_ACCESS_KEY")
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
            credentialKind: loadCredentialKind(from: keychain, key: "MULTI_ACCOUNT_\(mid)_CREDENTIAL_KIND"))
    }
    private static func loadCredentialKind(from keychain: KeychainStore, key: String) -> LoginCredentialKind {
        (try? keychain.read(key)).flatMap(LoginCredentialKind.init(rawValue:)) ?? .unknown
    }
    private static func navUserInfo(from summary: BiliAccountSummary) -> NavUserInfo {
        NavUserInfo(
            isLogin: true, face: summary.face, uname: summary.name, mid: summary.mid, wbiImg: nil,
            vipStatus: summary.isVIP.map { $0 ? 1 : 0 })
    }
    private static func generatedBuvid3() -> String { UUID().uuidString.lowercased() + "infoc" }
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
    private nonisolated static func cookieHeader(from values: [String: String]) -> String {
        loginCookieNames.compactMap { name in
            values[name]?.emptyToNil.map { "\(name)=\($0)" }
        }.joined(separator: "; ")
    }
}
