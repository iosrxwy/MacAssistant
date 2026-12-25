import CommonCrypto
import Foundation
import LocalAuthentication
import Security
import SQLite3

/// 读取本机已经登录过的 Cursor、Codex、Claude，向它们自己的用量接口查剩余额度。
/// 不换发新令牌；经钥匙串授权读取的凭据会按本机密钥加密缓存在本地（0600），避免重启或更新后重复弹窗。
public enum AIQuotaClient {
    /// 每家自己查，查完就送出。慢的那一家不再挡住已经返回的。
    /// 本机能确认登录的，会先送一条 `.loading`，界面不用干等。
    public static func load(interactiveKeychain: Bool) -> AsyncStream<AIQuotaSnapshot> {
        AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        if GrokAuth.read() != nil {
                            continuation.yield(.placeholder(.grok))
                        }
                        continuation.yield(await grok())
                    }
                    group.addTask {
                        if AntigravityCLI.executable() != nil {
                            continuation.yield(.placeholder(.antigravity))
                        }
                        continuation.yield(await antigravity())
                    }
                    group.addTask {
                        if MuseCLI.executable() != nil {
                            continuation.yield(.placeholder(.muse))
                        }
                        continuation.yield(await muse())
                    }
                    group.addTask {
                        switch CodexAuth.read() {
                        case .ready:
                            continuation.yield(.placeholder(.codex))
                            continuation.yield(await codex())
                        case .expired:
                            continuation.yield(empty(.codex, .expired))
                        case .missing:
                            continuation.yield(empty(.codex, .notSignedIn))
                        }
                    }
                    group.addTask {
                        let secrets = AIQuotaSecrets.collect(interactive: interactiveKeychain)
                        if secrets.cursorToken != nil {
                            continuation.yield(.placeholder(.cursor))
                            continuation.yield(.placeholder(.grokBot))
                        }
                        if secrets.claudeToken != nil {
                            continuation.yield(.placeholder(.claude))
                        }
                        if secrets.geminiToken != nil || (secrets.geminiProblem == .expired && GeminiCLI.executable() != nil) {
                            continuation.yield(.placeholder(.gemini))
                        }
                        await withTaskGroup(of: AIQuotaSnapshot.self) { inner in
                            inner.addTask { await cursor(secrets) }
                            inner.addTask { await grokBot(secrets) }
                            inner.addTask { await claude(secrets) }
                            inner.addTask { await gemini(secrets, interactiveKeychain: interactiveKeychain) }
                            for await snapshot in inner {
                                continuation.yield(snapshot)
                            }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private static func cursor(_ secrets: AIQuotaSecrets) async -> AIQuotaSnapshot {
        guard let token = secrets.cursorToken else {
            return empty(.cursor, secrets.cursorProblem ?? .notSignedIn)
        }
        guard let cookie = cursorCookie(token) else {
            if secrets.cursorTokenFromVault {
                AIQuotaVault.shared.removeToken(for: "cursor")
            }
            return empty(.cursor, .expired)
        }
        async let summary = request(
            url: URL(string: "https://cursor.com/api/usage-summary")!,
            method: "GET",
            token: token,
            account: nil,
            origin: "https://cursor.com",
            userAgent: browserAgent,
            cookie: cookie,
            referer: "https://cursor.com/dashboard"
        )
        // 设置页的 Cursor Models / Other Models 来自这一个只读查询。用量摘要里的合计不是这两条。
        async let period = request(
            url: URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage")!,
            method: "POST",
            token: token,
            account: nil,
            origin: nil,
            userAgent: browserAgent,
            body: Data("{}".utf8),
            extraHeaders: ["Connect-Protocol-Version": "1"]
        )
        let result = cursorSnapshot(summary: await summary, period: await period)
        if result.state == .expired, secrets.cursorTokenFromVault {
            AIQuotaVault.shared.removeToken(for: "cursor")
        }
        return result
    }

    private static func grokBot(_ secrets: AIQuotaSecrets) async -> AIQuotaSnapshot {
        guard let token = secrets.cursorToken else {
            return empty(.grokBot, secrets.cursorProblem ?? .notSignedIn)
        }
        guard let cookie = cursorCookie(token) else {
            return empty(.grokBot, .expired)
        }
        let sand = await request(
            url: URL(string: "https://cursor.com/api/dashboard/get-sand-usage-status")!,
            method: "POST",
            token: token,
            account: nil,
            origin: "https://cursor.com",
            userAgent: browserAgent,
            body: Data("{}".utf8),
            cookie: cookie,
            referer: "https://cursor.com/dashboard"
        )
        return snapshot(.grokBot, sand) { data in
            guard let parsed = AIQuotaParsing.grokBot(data) else { return nil }
            return (parsed.plan, parsed.note, parsed.windows)
        }
    }

    /// 周期接口成功时用它的两条额度。失败时退回用量摘要，登录失效才标过期。
    private static func cursorSnapshot(summary: HTTPResult, period: HTTPResult) -> AIQuotaSnapshot {
        func parsed(_ result: HTTPResult) -> (plan: String?, note: String?, windows: [AIQuotaWindow])? {
            guard case .data(let data) = result else { return nil }
            return AIQuotaParsing.cursorSummary(data)
        }
        let fromSummary = parsed(summary)
        let fromPeriod = parsed(period)
        var windows = fromPeriod?.windows ?? []
        if windows.isEmpty {
            windows = fromSummary?.windows ?? []
        } else if windows.allSatisfy({ $0.resetsAt == nil }), let reset = fromSummary?.windows.first?.resetsAt {
            windows = windows.map { window in
                AIQuotaWindow(
                    id: window.id,
                    titleKey: window.titleKey,
                    title: window.title,
                    usedFraction: window.usedFraction,
                    resetsAt: reset
                )
            }
        }
        if !windows.isEmpty {
            return AIQuotaSnapshot(
                id: .cursor,
                plan: fromPeriod?.plan ?? fromSummary?.plan,
                windows: windows,
                note: fromPeriod?.note ?? fromSummary?.note,
                state: .ready,
                fetchedAt: Date()
            )
        }
        if case .data = summary { return empty(.cursor, .failed) }
        if case .data = period { return empty(.cursor, .failed) }
        if case .unauthorized = summary { return empty(.cursor, .expired) }
        if case .unauthorized = period { return empty(.cursor, .expired) }
        if case .unavailable = summary { return empty(.cursor, .unavailable) }
        return empty(.cursor, .failed)
    }

    private static func codex() async -> AIQuotaSnapshot {
        switch CodexAuth.read() {
        case .ready(let login):
            return await codex(login)
        case .expired:
            return empty(.codex, .expired)
        case .missing:
            return empty(.codex, .notSignedIn)
        }
    }

    /// 用量和重置次数一起发。次数接口慢的时候，不把额度数字再多等一轮；若主请求失败或已带 expiries，立即取消预取。
    private static func codex(_ login: CodexLogin) async -> AIQuotaSnapshot {
        let creditsTask = Task { await resetCredits(login) }
        defer { creditsTask.cancel() }
        let response = await request(
            url: login.usageURL,
            method: "GET",
            token: login.token,
            account: login.accountID,
            origin: nil,
            userAgent: "codex-cli"
        )
        let loaded = snapshot(.codex, response) { data in
            guard let parsed = AIQuotaParsing.codex(data) else { return nil }
            return (parsed.plan, nil, parsed.windows)
        }
        guard loaded.state == .ready, case .data(let data) = response,
              var resets = AIQuotaParsing.codexResets(inUsage: data) else {
            return loaded
        }
        if resets.expiries.isEmpty,
           let detail = await creditsTask.value,
           case .data(let detailData) = detail,
           let detailed = AIQuotaParsing.codexResetCredits(detailData) {
            resets = detailed
        }
        return AIQuotaSnapshot(
            id: loaded.id,
            plan: loaded.plan,
            windows: loaded.windows,
            note: loaded.note,
            state: loaded.state,
            fetchedAt: loaded.fetchedAt,
            resets: resets
        )
    }

    private static func resetCredits(_ login: CodexLogin) async -> HTTPResult? {
        guard let detailURL = resetCreditsURL(from: login.usageURL) else { return nil }
        return await request(
            url: detailURL,
            method: "GET",
            token: login.token,
            account: login.accountID,
            origin: nil,
            userAgent: "codex-cli",
            timeout: 8
        )
    }

    /// 用量地址以 `/wham/usage` 结尾时，明细在同级的 `rate-limit-reset-credits`。只读，不兑换。
    private static func resetCreditsURL(from usage: URL) -> URL? {
        guard usage.lastPathComponent == "usage" else { return nil }
        return usage.deletingLastPathComponent().appendingPathComponent("rate-limit-reset-credits")
    }

    private static func claude(_ secrets: AIQuotaSecrets) async -> AIQuotaSnapshot {
        guard let token = secrets.claudeToken else {
            return empty(.claude, secrets.claudeProblem ?? .notSignedIn)
        }
        let response = await fetchClaudeUsage(token: token)
        if case .unauthorized = response {
            AIQuotaVault.shared.removeToken(for: "claude")
            if secrets.claudeTokenFromVault {
                switch ClaudeLogin.read(interactive: false) {
                case .ready(let freshToken, _):
                    guard freshToken != token else { return empty(.claude, .expired) }
                    let retry = await fetchClaudeUsage(token: freshToken)
                    if case .unauthorized = retry {
                        AIQuotaVault.shared.removeToken(for: "claude")
                    }
                    return snapshot(.claude, retry) { data in
                        guard let parsed = AIQuotaParsing.claude(data) else { return nil }
                        return (parsed.plan, nil, parsed.windows)
                    }
                case .needsPrompt:
                    return empty(.claude, .needsKeychain)
                case .expired:
                    return empty(.claude, .expired)
                case .missing:
                    return empty(.claude, .expired)
                }
            }
        }
        return snapshot(.claude, response) { data in
            guard let parsed = AIQuotaParsing.claude(data) else { return nil }
            return (parsed.plan, nil, parsed.windows)
        }
    }

    private static func fetchClaudeUsage(token: String) async -> HTTPResult {
        await request(
            url: URL(string: "https://api.anthropic.com/api/oauth/usage")!,
            method: "GET",
            token: token,
            account: nil,
            origin: nil,
            userAgent: "claude-cli",
            extraHeaders: ["anthropic-beta": "oauth-2025-04-20"]
        )
    }

    private static func grok() async -> AIQuotaSnapshot {
        guard let login = GrokAuth.read() else { return empty(.grok, .notSignedIn) }
        var headers = ["X-XAI-Token-Auth": "xai-grok-cli"]
        if let userID = login.userID { headers["x-userid"] = userID }
        let response = await request(
            url: URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!,
            method: "GET",
            token: login.token,
            account: nil,
            origin: nil,
            userAgent: "grok-cli",
            extraHeaders: headers
        )
        return snapshot(.grok, response) { data in
            guard let windows = AIQuotaParsing.grokBilling(data) else { return nil }
            return (nil, nil, windows)
        }
    }

    private static func gemini(_ secrets: AIQuotaSecrets, interactiveKeychain: Bool) async -> AIQuotaSnapshot {
        let token: String
        let fromVault: Bool
        if let cached = secrets.geminiToken {
            token = cached
            fromVault = secrets.geminiTokenFromVault
        } else if secrets.geminiProblem == .expired,
                  let refreshed = await GeminiLogin.refreshViaCLI(interactive: interactiveKeychain) {
            token = refreshed
            fromVault = false
        } else {
            return empty(.gemini, secrets.geminiProblem ?? .notSignedIn)
        }
        let initial = await fetchGeminiUsage(token: token)
        if case .unauthorized = initial.response {
            AIQuotaVault.shared.removeToken(for: "gemini")
            if fromVault {
                switch GeminiLogin.read(interactive: false) {
                case .ready(let freshToken, _):
                    guard freshToken != token else { return empty(.gemini, .expired) }
                    let retry = await fetchGeminiUsage(token: freshToken)
                    if case .unauthorized = retry.response {
                        AIQuotaVault.shared.removeToken(for: "gemini")
                    }
                    return snapshot(.gemini, retry.response) { data in
                        guard let windows = AIQuotaParsing.gemini(data) else { return nil }
                        return (retry.plan, nil, windows)
                    }
                case .needsPrompt:
                    return empty(.gemini, .needsKeychain)
                case .expired:
                    return empty(.gemini, .expired)
                case .missing:
                    return empty(.gemini, .expired)
                }
            }
        }
        return snapshot(.gemini, initial.response) { data in
            guard let windows = AIQuotaParsing.gemini(data) else { return nil }
            return (initial.plan, nil, windows)
        }
    }

    private static func fetchGeminiUsage(token: String) async -> (response: HTTPResult, plan: String?) {
        switch await GeminiLogin.codeAssistInfo(accessToken: token) {
        case .ready(let project, let plan):
            guard let body = try? JSONSerialization.data(withJSONObject: ["project": project]) else {
                return (.unavailable, nil)
            }
            let response = await request(
                url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!,
                method: "POST",
                token: token,
                account: nil,
                origin: nil,
                userAgent: GeminiCLI.userAgent,
                body: body
            )
            return (response, plan)
        case .unauthorized:
            return (.unauthorized, nil)
        case .unavailable:
            return (.unavailable, nil)
        }
    }

    /// 通过官方 `agy usage --json` 查询 Antigravity 额度，不接触 OAuth 令牌。
    private static func antigravity() async -> AIQuotaSnapshot {
        guard let executable = AntigravityCLI.executable() else { return empty(.antigravity, .notSignedIn) }
        guard let output = await AntigravityCLI.usage(executable) else { return empty(.antigravity, .failed) }
        guard let windows = AIQuotaParsing.antigravity(output), !windows.isEmpty else {
            return empty(.antigravity, .unavailable)
        }
        return AIQuotaSnapshot(
            id: .antigravity,
            plan: nil,
            windows: windows,
            note: nil,
            state: .ready,
            fetchedAt: Date()
        )
    }

    private static func muse() async -> AIQuotaSnapshot {
        guard let executable = MuseCLI.executable() else { return empty(.muse, .notSignedIn) }
        guard let output = await MuseCLI.usage(executable) else { return empty(.muse, .failed) }
        guard let parsed = AIQuotaParsing.muse(output), !parsed.windows.isEmpty else {
            return empty(.muse, .unavailable)
        }
        return AIQuotaSnapshot(
            id: .muse,
            plan: parsed.plan,
            windows: parsed.windows,
            note: nil,
            state: .ready,
            fetchedAt: Date()
        )
    }

    private static func snapshot(
        _ id: AIQuotaProviderID,
        _ response: HTTPResult,
        parse: (Data) -> (String?, String?, [AIQuotaWindow])?
    ) -> AIQuotaSnapshot {
        switch response {
        case .unauthorized:
            return empty(id, .expired)
        case .unavailable:
            return empty(id, .unavailable)
        case .failed:
            return empty(id, .failed)
        case .data(let data):
            guard let parsed = parse(data) else { return empty(id, .failed) }
            if parsed.2.isEmpty { return empty(id, .unavailable) }
            return AIQuotaSnapshot(
                id: id,
                plan: parsed.0,
                windows: parsed.2,
                note: parsed.1,
                state: .ready,
                fetchedAt: Date()
            )
        }
    }

    private static func empty(_ id: AIQuotaProviderID, _ state: AIQuotaState) -> AIQuotaSnapshot {
        AIQuotaSnapshot(id: id, plan: nil, windows: [], note: nil, state: state, fetchedAt: Date())
    }

    private static let browserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    private enum HTTPResult {
        case data(Data)
        case unauthorized
        case unavailable
        case failed
    }

    fileprivate static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        return URLSession(configuration: config)
    }()

    private static func request(
        url: URL,
        method: String,
        token: String,
        account: String?,
        origin: String?,
        userAgent: String,
        body: Data? = nil,
        extraHeaders: [String: String] = [:],
        cookie: String? = nil,
        referer: String? = nil,
        timeout: TimeInterval? = nil
    ) async -> HTTPResult {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if let timeout {
            request.timeoutInterval = timeout
        }
        if let cookie {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        } else {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let account, !account.isEmpty {
            request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        if let origin {
            request.setValue(origin, forHTTPHeaderField: "Origin")
        }
        if let referer = referer ?? origin {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failed }
            switch http.statusCode {
            case 200..<300:
                return data.count < 2_000_000 ? .data(data) : .failed
            case 401, 403:
                return .unauthorized
            case 404:
                return .unavailable
            default:
                return .failed
            }
        } catch {
            return .failed
        }
    }
}

// MARK: - 本机登录

struct CodexLogin: Sendable {
    var token: String
    var accountID: String?
    var usageURL: URL
}

private struct AIQuotaSecrets: Sendable {
    var cursorToken: String?
    var cursorTokenFromVault = false
    var cursorProblem: AIQuotaState?
    var claudeToken: String?
    var claudeTokenFromVault = false
    var claudeProblem: AIQuotaState?
    var geminiToken: String?
    var geminiTokenFromVault = false
    var geminiProblem: AIQuotaState?
    var codex: CodexLogin?
    var codexProblem: AIQuotaState?

    static func collect(interactive: Bool) -> AIQuotaSecrets {
        var secrets = AIQuotaSecrets()
        switch CursorLogin.read(interactive: interactive) {
        case .ready(let token, let source):
            secrets.cursorToken = token
            secrets.cursorTokenFromVault = source == .vault
        case .expired:
            secrets.cursorProblem = .expired
        case .needsPrompt:
            secrets.cursorProblem = .needsKeychain
        case .missing:
            secrets.cursorProblem = .notSignedIn
        }
        switch ClaudeLogin.read(interactive: interactive) {
        case .ready(let token, let source):
            secrets.claudeToken = token
            secrets.claudeTokenFromVault = source == .vault
        case .expired:
            secrets.claudeProblem = .expired
        case .needsPrompt:
            secrets.claudeProblem = .needsKeychain
        case .missing:
            secrets.claudeProblem = .notSignedIn
        }
        switch GeminiLogin.read(interactive: interactive) {
        case .ready(let token, let source):
            secrets.geminiToken = token
            secrets.geminiTokenFromVault = source == .vault
        case .expired:
            secrets.geminiProblem = .expired
        case .needsPrompt:
            secrets.geminiProblem = .needsKeychain
        case .missing:
            secrets.geminiProblem = .notSignedIn
        }
        switch CodexAuth.read() {
        case .ready(let login):
            secrets.codex = login
        case .expired:
            secrets.codexProblem = .expired
        case .missing:
            secrets.codexProblem = .notSignedIn
        }
        return secrets
    }
}

private enum TokenSource: Sendable {
    case live
    case vault
}

private enum TokenLookup {
    case ready(String, source: TokenSource)
    case expired
    case missing
    case needsPrompt
}

private enum CursorLogin {
    private static let safeStorageAccounts = ["Cursor", "Cursor Key"]

    static func read(interactive: Bool) -> TokenLookup {
        let stored = sqliteText(
            database: cursorDatabaseURL(),
            query: "SELECT value FROM ItemTable WHERE key = ? LIMIT 1",
            key: "cursorAuth/accessToken"
        )
        if let stored {
            if stored.hasPrefix("cursor-safe-storage:v1:") {
                var sawExpired = false
                var decryptedAccounts = Set<String>()
                // 1. 先尝试用本地加密缓存的 Cursor Safe Storage 静态密钥解密（零钥匙串弹窗，Cursor 更新 state.vscdb 后自动解出新令牌）。
                for account in safeStorageAccounts {
                    if let password = AIQuotaVault.shared.cursorSafeStorageKey(for: account),
                       let token = decryptCursor(stored, password: password) {
                        decryptedAccounts.insert(account)
                        let classified = classify(token)
                        switch classified {
                        case .ready:
                            return classified
                        case .expired:
                            sawExpired = true
                        case .missing, .needsPrompt:
                            break
                        }
                    }
                }
                // 2. 先检查明文 ~/.cursor/auth.json（零钥匙串弹窗）。
                if let cli = cliAccessToken() {
                    let classified = classify(cli)
                    switch classified {
                    case .ready:
                        return classified
                    case .expired:
                        sawExpired = true
                    case .missing, .needsPrompt:
                        break
                    }
                }
                // 3. 再检查本地加密缓存的 cursor 令牌（零钥匙串弹窗）。
                if let cached = AIQuotaVault.shared.validToken(for: "cursor") {
                    if case .ready(let token, _) = classify(cached, source: .vault) {
                        return .ready(token, source: .vault)
                    }
                }
                // 4. 仍缺失时才读钥匙串 "Cursor Safe Storage"，成功后缓存静态密钥。
                var prompted = false
                if decryptedAccounts.isEmpty {
                    for account in safeStorageAccounts {
                        switch keychainData(service: "Cursor Safe Storage", account: account, interactive: interactive) {
                        case .value(let password):
                            if let token = decryptCursor(stored, password: password) {
                                AIQuotaVault.shared.saveCursorSafeStorageKey(password, for: account)
                                let classified = classify(token)
                                switch classified {
                                case .ready:
                                    return classified
                                case .expired:
                                    sawExpired = true
                                case .missing, .needsPrompt:
                                    break
                                }
                            }
                        case .needsPrompt:
                            prompted = true
                        case .missing:
                            break
                        }
                    }
                }
                // 5. 兜底钥匙串 "cursor-access-token"。
                switch fallbackCursorToken(interactive: interactive) {
                case .ready(let token, let source):
                    return .ready(token, source: source)
                case .needsPrompt:
                    if decryptedAccounts.isEmpty {
                        prompted = true
                    }
                case .expired:
                    sawExpired = true
                case .missing:
                    break
                }
                if prompted { return .needsPrompt }
                return sawExpired ? .expired : .missing
            }
            return classify(stored)
        }
        var sawExpired = false
        if let cli = cliAccessToken() {
            let classified = classify(cli)
            switch classified {
            case .ready:
                return classified
            case .expired:
                sawExpired = true
            case .missing, .needsPrompt:
                break
            }
        }
        if let cached = AIQuotaVault.shared.validToken(for: "cursor") {
            if case .ready(let token, _) = classify(cached, source: .vault) {
                return .ready(token, source: .vault)
            }
        }
        let fallback = fallbackCursorToken(interactive: interactive)
        if case .missing = fallback, sawExpired {
            return .expired
        }
        return fallback
    }

    /// `cursor-agent` 把明文访问令牌放在 `~/.cursor/auth.json`。
    private static func cliAccessToken() -> String? {
        var roots = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor", isDirectory: true)]
        if let raw = ProcessInfo.processInfo.environment["CURSOR_CONFIG_DIR"], !raw.isEmpty {
            let expanded = NSString(string: raw).expandingTildeInPath
            if expanded.hasPrefix("/") {
                roots.insert(URL(fileURLWithPath: expanded, isDirectory: true), at: 0)
            }
        }
        for root in roots {
            let file = root.appendingPathComponent("auth.json")
            guard let data = try? Data(contentsOf: file), data.count < 1_000_000,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = json["accessToken"] as? String, token.count > 20 else { continue }
            return token
        }
        return nil
    }

    private static func fallbackCursorToken(interactive: Bool) -> TokenLookup {
        switch keychainData(service: "cursor-access-token", account: "cursor-user", interactive: interactive) {
        case .value(let data):
            guard let text = cleanToken(data) else { return .missing }
            let classified = classify(text)
            if case .ready(let token, _) = classified {
                AIQuotaVault.shared.saveToken(token, expiry: jwtExpiry(token), for: "cursor")
            }
            return classified
        case .needsPrompt:
            return .needsPrompt
        case .missing:
            return .missing
        }
    }

    private static func cursorDatabaseURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
    }
}

private enum ClaudeLogin {
    static func read(interactive: Bool) -> TokenLookup {
        var sawExpired = false
        // 1. 先读明文 ~/.claude/.credentials.json（零钥匙串弹窗）。
        let home = FileManager.default.homeDirectoryForCurrentUser
        let file = home.appendingPathComponent(".claude/.credentials.json")
        if let data = try? Data(contentsOf: file), data.count < 1_000_000, let found = claudeToken(data) {
            let classified = classify(found.token, expiry: found.expiry)
            switch classified {
            case .ready:
                return classified
            case .expired:
                sawExpired = true
            case .missing, .needsPrompt:
                break
            }
        }
        // 2. 再读本地加密缓存（零钥匙串弹窗）。
        if let cached = AIQuotaVault.shared.validToken(for: "claude") {
            if case .ready(let token, _) = classify(cached, source: .vault) {
                return .ready(token, source: .vault)
            }
        }
        // 3. 缺失或过期时才读钥匙串，成功后写入本地加密缓存。
        switch keychainData(service: "Claude Code-credentials", account: nil, interactive: interactive) {
        case .value(let data):
            if let found = claudeToken(data) {
                let classified = classify(found.token, expiry: found.expiry)
                if case .ready(let token, _) = classified {
                    AIQuotaVault.shared.saveToken(token, expiry: found.expiry ?? jwtExpiry(token), for: "claude")
                    return classified
                }
                if case .expired = classified { sawExpired = true }
            }
            return sawExpired ? .expired : .missing
        case .needsPrompt:
            return .needsPrompt
        case .missing:
            return sawExpired ? .expired : .missing
        }
    }
}

private struct GrokLogin: Sendable {
    var token: String
    var userID: String?
}

private enum GrokAuth {
    static func read() -> GrokLogin? {
        let root: URL = {
            if let raw = ProcessInfo.processInfo.environment["GROK_HOME"], !raw.isEmpty {
                let expanded = NSString(string: raw).expandingTildeInPath
                if expanded.hasPrefix("/") {
                    return URL(fileURLWithPath: expanded, isDirectory: true)
                }
            }
            return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok", isDirectory: true)
        }()
        let file = root.appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: file), data.count < 1_000_000,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let bodies = json.sorted { lhs, rhs in
            lhs.key.hasPrefix("https://auth.x.ai") && !rhs.key.hasPrefix("https://auth.x.ai")
        }.compactMap { $0.value as? [String: Any] }
        for body in bodies {
            guard let token = body["key"] as? String, token.count > 20, !token.contains(where: \.isWhitespace) else { continue }
            if let expiry = isoDate(body["expires_at"]), expiry.timeIntervalSinceNow < 60 { continue }
            let user = (body["user_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let userID = user.flatMap { value -> String? in
                guard !value.isEmpty, value.count <= 80, !value.contains(where: \.isWhitespace) else { return nil }
                return value
            }
            return GrokLogin(token: token, userID: userID)
        }
        return nil
    }

    private static func isoDate(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

private enum GeminiLogin {
    enum CodeAssistResult {
        case ready(project: String, plan: String?)
        case unauthorized
        case unavailable
    }

    private enum PostResult {
        case json([String: Any])
        case unauthorized
        case failed
    }

    /// 读取官方 Gemini CLI 缓存的访问令牌：先读明文 `~/.gemini/oauth_creds.json` 与本地加密缓存，缺失或过期时再读钥匙串（v0.73+）。
    /// 不提取 OAuth client secret，也不直接调用 OAuth 换令牌接口。
    static func read(interactive: Bool) -> TokenLookup {
        var sawExpired = false
        // 1. 先读明文 ~/.gemini/oauth_creds.json（零钥匙串弹窗）。
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/oauth_creds.json")
        if let data = try? Data(contentsOf: file), data.count < 1_000_000,
           let found = parseCredentials(data) {
            let classified = classify(found.token, expiry: found.expiry)
            switch classified {
            case .ready:
                return classified
            case .expired:
                sawExpired = true
            case .missing, .needsPrompt:
                break
            }
        }

        // 2. 再读本地加密缓存（零钥匙串弹窗）。
        if let cached = AIQuotaVault.shared.validToken(for: "gemini") {
            if case .ready(let token, _) = classify(cached, source: .vault) {
                return .ready(token, source: .vault)
            }
        }

        // 3. 缺失或过期时才读钥匙串，成功后写入本地加密缓存。
        switch keychainData(service: "gemini-cli-oauth", account: "main-account", interactive: interactive) {
        case .value(let data):
            if let found = parseCredentials(data) {
                let classified = classify(found.token, expiry: found.expiry)
                if case .ready(let token, _) = classified {
                    AIQuotaVault.shared.saveToken(token, expiry: found.expiry ?? jwtExpiry(token), for: "gemini")
                    return classified
                }
                if case .expired = classified {
                    sawExpired = true
                }
            }
            return sawExpired ? .expired : .missing
        case .needsPrompt:
            return .needsPrompt
        case .missing:
            return sawExpired ? .expired : .missing
        }
    }

    /// 令牌过期时，通过调用官方 `gemini models -o json`（只读、不消耗模型 token）让官方 CLI 自行刷新缓存凭证。
    static func refreshViaCLI(interactive: Bool) async -> String? {
        guard let executable = GeminiCLI.executable() else { return nil }
        _ = await CLIProcess.run(
            executable: executable,
            arguments: ["models", "-o", "json"],
            timeout: 15,
            maxBytes: 262_144
        )
        if case .ready(let token, _) = read(interactive: interactive) {
            return token
        }
        return nil
    }

    static func codeAssistInfo(accessToken: String) async -> CodeAssistResult {
        let payload: [String: Any] = [
            "metadata": [
                "ideType": "IDE_UNSPECIFIED",
                "platform": "PLATFORM_UNSPECIFIED",
                "pluginType": "GEMINI"
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return .unavailable
        }
        switch await post(
            url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!,
            body: body,
            contentType: "application/json",
            bearer: accessToken
        ) {
        case .unauthorized:
            return .unauthorized
        case .failed:
            return .unavailable
        case .json(let json):
            guard let project = json["cloudaicompanionProject"] as? String else { return .unavailable }
            let trimmed = project.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 120, !trimmed.contains(where: \.isWhitespace),
                  !trimmed.contains("\""), !trimmed.contains("\\") else { return .unavailable }
            let plan = tierName(json["paidTier"]) ?? tierName(json["currentTier"])
            return .ready(project: trimmed, plan: plan)
        }
    }

    private static func tierName(_ value: Any?) -> String? {
        guard let dict = value as? [String: Any],
              let name = dict["name"] as? String else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 40, !trimmed.contains("@"), !trimmed.contains("\n") else { return nil }
        return trimmed
    }

    private static func parseCredentials(_ data: Data) -> (token: String, expiry: Date?)? {
        var bytes = data
        if bytes.last == 0 { bytes.removeLast() }
        guard let json = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { return nil }
        let container = (json["token"] as? [String: Any]) ?? json
        let token = (container["accessToken"] as? String) ?? (container["access_token"] as? String)
        guard let token, token.count > 20, !token.contains(where: \.isWhitespace) else { return nil }
        let expiry = claudeExpiry(container["expiresAt"] ?? container["expiry_date"] ?? container["expires_at"])
        return (token, expiry)
    }

    private static func post(url: URL, body: Data, contentType: String, bearer: String?) async -> PostResult {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 20
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(GeminiCLI.userAgent, forHTTPHeaderField: "User-Agent")
        if let bearer {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await AIQuotaClient.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failed }
            switch http.statusCode {
            case 200..<300:
                guard data.count < 1_000_000,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failed }
                return .json(json)
            case 401, 403:
                return .unauthorized
            default:
                return .failed
            }
        } catch {
            return .failed
        }
    }
}

private enum GeminiCLI {
    static let userAgent = "GeminiCLI (darwin)"

    static func executable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var candidates = [
            "/opt/homebrew/bin/gemini",
            "/usr/local/bin/gemini",
            home.appendingPathComponent(".local/bin/gemini").path,
            home.appendingPathComponent(".volta/bin/gemini").path,
            home.appendingPathComponent(".npm-global/bin/gemini").path
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator: ":") {
                candidates.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("gemini").path)
            }
        }
        // 兼容 ~/.local/node-*/bin 和 ~/.nvm/versions/node/*/bin 等常见 Node 安装目录。
        if let localEntries = try? FileManager.default.contentsOfDirectory(
            at: home.appendingPathComponent(".local", isDirectory: true),
            includingPropertiesForKeys: nil
        ) {
            for entry in localEntries where entry.lastPathComponent.hasPrefix("node-") {
                candidates.append(entry.appendingPathComponent("bin/gemini").path)
            }
        }
        let nvmRoot = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
        if let nvmEntries = try? FileManager.default.contentsOfDirectory(
            at: nvmRoot,
            includingPropertiesForKeys: nil
        ) {
            for entry in nvmEntries.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                candidates.append(entry.appendingPathComponent("bin/gemini").path)
            }
        }
        let fnmRoot = home.appendingPathComponent(".fnm/node-versions", isDirectory: true)
        if let fnmEntries = try? FileManager.default.contentsOfDirectory(
            at: fnmRoot,
            includingPropertiesForKeys: nil
        ) {
            for entry in fnmEntries.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                candidates.append(entry.appendingPathComponent("installation/bin/gemini").path)
            }
        }
        guard let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }
        return URL(fileURLWithPath: found)
    }
}

private enum AntigravityCLI {
    static func executable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var candidates = [
            home.appendingPathComponent(".local/bin/agy").path,
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy"
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator: ":") {
                candidates.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("agy").path)
            }
        }
        guard let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }
        return URL(fileURLWithPath: found)
    }

    static func usage(_ executable: URL) async -> Data? {
        await CLIProcess.run(
            executable: executable,
            arguments: ["usage", "--json"],
            extraEnvironment: ["NO_COLOR": "1"],
            timeout: 30,
            maxBytes: 262_144
        )
    }
}

private final class CLIProcessFinish: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false

    func run(_ body: () -> Void) {
        lock.lock()
        let first = !finished
        finished = true
        lock.unlock()
        if first { body() }
    }
}

private enum CLIProcess {
    static func run(
        executable: URL,
        arguments: [String],
        extraEnvironment: [String: String] = [:],
        timeout: TimeInterval,
        maxBytes: Int
    ) async -> Data? {
        final class OutputCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            private let limit: Int
            private var overflowed = false

            init(limit: Int) {
                self.limit = limit
            }

            func append(_ chunk: Data) {
                guard !chunk.isEmpty else { return }
                lock.lock()
                if data.count + chunk.count > limit {
                    overflowed = true
                } else {
                    data.append(chunk)
                }
                lock.unlock()
            }

            func result() -> Data? {
                lock.lock()
                defer { lock.unlock() }
                guard !overflowed, data.count > 2, data.count < limit else { return nil }
                return data
            }
        }

        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        let binDir = executable.deletingLastPathComponent().path
        let existingPath = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if !existingPath.split(separator: ":").contains(Substring(binDir)) {
            environment["PATH"] = "\(binDir):\(existingPath)"
        }
        for (key, value) in extraEnvironment {
            environment[key] = value
        }
        process.environment = environment
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let gate = CLIProcessFinish()
        let collector = OutputCollector(limit: maxBytes)
        let readGroup = DispatchGroup()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let finish: @Sendable (Data?) -> Void = { data in
                    gate.run {
                        continuation.resume(returning: data)
                    }
                }
                process.terminationHandler = { _ in
                    // 等待并发读线程排空缓冲区后再返回，避免截断或与读端竞态。
                    DispatchQueue.global(qos: .utility).async {
                        _ = readGroup.wait(timeout: .now() + 1)
                        finish(collector.result())
                    }
                }
                do {
                    try process.run()
                } catch {
                    try? output.fileHandleForReading.close()
                    try? output.fileHandleForWriting.close()
                    finish(nil)
                    return
                }
                // 进程启动后立即并发排空 stdout，避免输出超过 64KB 管道缓冲导致死锁。
                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    defer {
                        try? output.fileHandleForReading.close()
                        readGroup.leave()
                    }
                    while true {
                        let chunk = output.fileHandleForReading.availableData
                        if chunk.isEmpty { break }
                        collector.append(chunk)
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning { process.terminate() }
                }
                // terminate 没把进程收掉时，补发 SIGKILL 防止孤儿进程滞留，同时保证不挂住整次刷新。
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout + 1) {
                    if process.isRunning {
                        let pid = process.processIdentifier
                        if pid > 0 { kill(pid, SIGKILL) }
                    }
                    finish(nil)
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}

private enum MuseCLI {
    static func executable() -> URL? {
        var paths = [
            "/opt/homebrew/bin/muse",
            "/usr/local/bin/muse",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/muse").path
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator: ":") {
                paths.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("muse").path)
            }
        }
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let directory = resolved.deletingLastPathComponent()
        let versionFile = directory.appendingPathComponent(".muse-version")
        if let version = try? String(contentsOf: versionFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           version.range(of: #"^\d+\.\d+\.\d+-R\d+$"#, options: .regularExpression) != nil {
            let versioned = directory.appendingPathComponent("muse-bin-\(version)").standardizedFileURL
            if versioned.deletingLastPathComponent().path == directory.standardizedFileURL.path,
               FileManager.default.isExecutableFile(atPath: versioned.path) {
                return versioned
            }
        }
        return resolved
    }

    static func usage(_ executable: URL) async -> Data? {
        await CLIProcess.run(
            executable: executable,
            arguments: ["usage", "--json"],
            extraEnvironment: [
                "MUSE_NO_AUTO_UPDATE": "1",
                "MUSE_LOGIN": "0",
                "MUSE_LAUNCHER_INSTALL": "0"
            ],
            timeout: 8,
            maxBytes: 65_536
        )
    }
}

enum CodexAuth {
    static func read() -> CodexRead {
        let root = codexHome()
        let file = root.appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: file), data.count < 1_000_000,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .missing
        }
        let tokens = json["tokens"] as? [String: Any]
        let token = (tokens?["access_token"] as? String) ?? (json["access_token"] as? String)
        guard let token, token.count > 20 else { return .missing }
        if let expiry = jwtExpiry(token), expiry.timeIntervalSinceNow < 60 {
            return .expired
        }
        let account = (tokens?["account_id"] as? String) ?? (json["account_id"] as? String)
        let accountID = account.flatMap { value -> String? in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count <= 80, !trimmed.contains(where: \.isWhitespace) else { return nil }
            return trimmed
        }
        return .ready(CodexLogin(token: token, accountID: accountID, usageURL: usageURL(in: root)))
    }

    enum CodexRead {
        case ready(CodexLogin)
        case expired
        case missing
    }

    private static func codexHome() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let raw = ProcessInfo.processInfo.environment["CODEX_HOME"], !raw.isEmpty {
            let expanded = NSString(string: raw).expandingTildeInPath
            if expanded.hasPrefix("/") {
                return URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        return home.appendingPathComponent(".codex", isDirectory: true)
    }

    static func usageURL(in root: URL) -> URL {
        let fallback = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
        let config = root.appendingPathComponent("config.toml")
        guard let text = try? String(contentsOf: config, encoding: .utf8) else { return fallback }
        for line in text.split(whereSeparator: \.isNewline) {
            let raw = line.trimmingCharacters(in: .whitespaces)
            if raw.isEmpty || raw.hasPrefix("#") { continue }
            if raw.hasPrefix("[") { break }
            let parts = raw.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0] == "chatgpt_base_url" else { continue }
            var value = parts[1]
            if let hash = value.firstIndex(of: "#") {
                value = String(value[..<hash]).trimmingCharacters(in: .whitespaces)
            }
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard let base = URL(string: value),
                  base.scheme?.lowercased() == "https",
                  base.user == nil,
                  base.password == nil,
                  let host = base.host,
                  isAllowedHost(host)
            else { continue }

            var components = URLComponents()
            components.scheme = "https"
            components.host = host
            components.port = base.port
            var segments = base.path.split(separator: "/").map(String.init)
            if !segments.contains("backend-api") {
                segments.append("backend-api")
            }
            segments.append(contentsOf: ["wham", "usage"])
            components.path = "/" + segments.joined(separator: "/")
            if let resolved = components.url {
                return resolved
            }
        }
        return fallback
    }

    private static func isAllowedHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        if lower == "chatgpt.com" || lower == "chat.openai.com" || lower == "openai.com" {
            return true
        }
        return !lower.hasPrefix(".") && lower.hasSuffix(".openai.com") && lower.count > ".openai.com".count
    }
}

// MARK: - Keychain, sqlite, decrypt

private enum KeychainValue {
    case value(Data)
    case missing
    case needsPrompt
}

private func keychainData(service: String, account: String?, interactive: Bool) -> KeychainValue {
    var query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne
    ]
    if let account {
        query[kSecAttrAccount as String] = account
    }
    if !interactive {
        let ctx = LAContext()
        ctx.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = ctx
    }
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    switch status {
    case errSecSuccess:
        guard let data = result as? Data, !data.isEmpty else { return .missing }
        return .value(data)
    case errSecItemNotFound:
        return .missing
    case errSecInteractionNotAllowed, errSecUserCanceled, errSecAuthFailed:
        return .needsPrompt
    default:
        return interactive ? .missing : .needsPrompt
    }
}

private func sqliteText(database: URL, query: String, key: String) -> String? {
    guard FileManager.default.fileExists(atPath: database.path) else { return nil }
    var db: OpaquePointer?
    guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
        if let db { sqlite3_close(db) }
        return nil
    }
    defer { sqlite3_close(db) }
    sqlite3_busy_timeout(db, 1000)
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK, let statement else {
        return nil
    }
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_text(statement, 1, key, -1, SQLITE_TRANSIENT)
    guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
    if let cString = sqlite3_column_text(statement, 0) {
        return cleanStored(String(cString: cString))
    }
    let count = Int(sqlite3_column_bytes(statement, 0))
    guard count > 0, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
    let data = Data(bytes: bytes, count: count)
    return cleanStored(String(decoding: data, as: UTF8.self))
}

private func cleanStored(_ raw: String) -> String? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2 {
        text = String(text.dropFirst().dropLast())
    }
    return text.isEmpty ? nil : text
}

private func cleanToken(_ data: Data) -> String? {
    var bytes = data
    if bytes.last == 0 { bytes.removeLast() }
    guard let text = String(data: bytes, encoding: .utf8) else { return nil }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
    guard trimmed.count >= 20, trimmed.count < 8_000, !trimmed.contains(where: \.isWhitespace) else { return nil }
    return trimmed
}

private func classify(_ token: String, expiry: Date? = nil, source: TokenSource = .live) -> TokenLookup {
    let token = sessionToken(token)
    let known = expiry ?? jwtExpiry(token)
    if let known, known.timeIntervalSinceNow < 60 { return .expired }
    return .ready(token, source: source)
}

/// Cursor 网页用量接口认的是会话 Cookie，不是 Authorization。
private func cursorCookie(_ token: String) -> String? {
    let jwt = sessionToken(token)
    guard let subject = jwtSubject(jwt) else { return nil }
    let encoded = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? subject
    return "WorkosCursorSessionToken=\(encoded)%3A%3A\(jwt)"
}

/// Cursor 有时把用户 id 和 JWT 拼成 `user::jwt`。用量接口要后面的 JWT。
private func sessionToken(_ token: String) -> String {
    guard let marker = token.range(of: "::") else { return token }
    let rest = String(token[marker.upperBound...])
    guard rest.split(separator: ".").count == 3 else { return token }
    return rest
}

private func jwtSubject(_ token: String) -> String? {
    guard let json = jwtPayload(token), let subject = json["sub"] as? String else { return nil }
    let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 128, !trimmed.contains(where: \.isWhitespace) else { return nil }
    return trimmed
}

private func jwtExpiry(_ token: String) -> Date? {
    guard let json = jwtPayload(token) else { return nil }
    let exp = (json["exp"] as? NSNumber).map(\.doubleValue)
    guard let exp, exp > 1_000_000_000 else { return nil }
    return Date(timeIntervalSince1970: exp)
}

private func jwtPayload(_ token: String) -> [String: Any]? {
    let parts = token.split(separator: ".")
    guard parts.count >= 2 else { return nil }
    var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    let remainder = payload.count % 4
    if remainder != 0 { payload += String(repeating: "=", count: 4 - remainder) }
    guard let data = Data(base64Encoded: payload),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return json
}

private func claudeToken(_ data: Data) -> (token: String, expiry: Date?)? {
    var bytes = data
    if bytes.last == 0 { bytes.removeLast() }
    guard let json = try? JSONSerialization.jsonObject(with: bytes) else { return nil }
    return findClaudeToken(json, depth: 0)
}

private func findClaudeToken(_ value: Any, depth: Int) -> (token: String, expiry: Date?)? {
    guard depth < 5, let dict = value as? [String: Any] else { return nil }
    if let nested = dict["claudeAiOauth"] {
        return findClaudeToken(nested, depth: depth + 1)
    }
    let token = (dict["accessToken"] as? String) ?? (dict["access_token"] as? String)
    if let token, token.count > 20 {
        return (token, claudeExpiry(dict["expiresAt"] ?? dict["expires_at"]))
    }
    for child in dict.values {
        if let found = findClaudeToken(child, depth: depth + 1) { return found }
    }
    return nil
}

private func claudeExpiry(_ value: Any?) -> Date? {
    guard let number = (value as? NSNumber)?.doubleValue else { return nil }
    let seconds = number > 1_000_000_000_000 ? number / 1000 : number
    guard seconds > 1_000_000_000 else { return nil }
    return Date(timeIntervalSince1970: seconds)
}

private func decryptCursor(_ stored: String, password: Data) -> String? {
    let marker = "cursor-safe-storage:v1:"
    guard stored.hasPrefix(marker) else { return nil }
    var encoded = String(stored.dropFirst(marker.count))
    let remainder = encoded.count % 4
    if remainder != 0 { encoded += String(repeating: "=", count: 4 - remainder) }
    guard let raw = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters), raw.count > 16 else {
        return nil
    }
    let payload = raw.starts(with: Data("v10".utf8)) ? raw.dropFirst(3) : raw[...]
    var secret = password
    while let last = secret.last, last == 0 || last == 10 || last == 13 {
        secret.removeLast()
    }
    guard let key = pbkdfSHA1(password: secret),
          let plain = aes128CBCDecrypt(data: Data(payload), key: key) else { return nil }
    return cleanToken(plain)
}

private func pbkdfSHA1(password: Data) -> Data? {
    let salt = Data("saltysalt".utf8)
    let passwordCount = password.count
    let saltCount = salt.count
    var key = Data(count: 16)
    let status: CCStatus = key.withUnsafeMutableBytes { keyBytes in
        password.withUnsafeBytes { passwordBytes in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBytes.bindMemory(to: Int8.self).baseAddress,
                    passwordCount,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress,
                    saltCount,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                    1003,
                    keyBytes.bindMemory(to: UInt8.self).baseAddress,
                    16
                )
            }
        }
    }
    return status == kCCSuccess ? key : nil
}

private func aes128CBCDecrypt(data: Data, key: Data) -> Data? {
    guard !data.isEmpty else { return nil }
    let iv = Data(repeating: 0x20, count: kCCBlockSizeAES128)
    let keyCount = key.count
    let inputCount = data.count
    var output = Data(count: data.count + kCCBlockSizeAES128)
    let outputCount = output.count
    var written = 0
    let status: CCStatus = output.withUnsafeMutableBytes { outputBytes in
        data.withUnsafeBytes { dataBytes in
            key.withUnsafeBytes { keyBytes in
                iv.withUnsafeBytes { ivBytes in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyBytes.baseAddress, keyCount,
                        ivBytes.baseAddress,
                        dataBytes.baseAddress, inputCount,
                        outputBytes.baseAddress, outputCount,
                        &written
                    )
                }
            }
        }
    }
    guard status == kCCSuccess, written > 0 else { return nil }
    return output.prefix(written)
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
