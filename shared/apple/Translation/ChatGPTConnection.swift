import Foundation
import Security
import OfflineCore

private struct PlanRecord: Codable, Sendable {
    struct Grant: Codable, Sendable {
        let access, refresh: String
        let scopes: Set<String>
        let expires: Date
    }
    var host = "urn:uuid:" + UUID().uuidString.lowercased()
    var client: String?
    var subject: String?
    var grant: Grant?
    // Kept with the verified dynamic registration when its renewable grant expires.
    // This is an optional account selector, never proof of a current session.
    var idToken: String?
    // Absent in older records. A registered mobile client cannot use a loopback redirect.
    var usedHTTPS: Bool?
}

private enum PlanStore {
    private static var query: [String:Any] {
        protectedQuery(service: (Bundle.main.bundleIdentifier ?? "Kat") + ".chatgpt", account: "primary")
    }
    static func protectedQuery(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecUseDataProtectionKeychain as String: true]
    }
    static func protectedFields(_ bytes: Data) -> [String: Any] {
        [kSecValueData as String: bytes,
         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
    }

    static func read() throws -> PlanRecord? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw PlanFailure.credentialStoreFailure(status) }
        guard let bytes = item as? Data, let record = try? JSONDecoder().decode(PlanRecord.self, from: bytes) else {
            // A malformed or unavailable protected record is not an empty account.
            // Preserve it rather than silently replacing or logging it.
            throw PlanFailure.credentialStorage
        }
        return record
    }

    static func write(_ value: PlanRecord) throws {
        guard let bytes = try? JSONEncoder().encode(value) else { throw PlanFailure.credentialStorage }
        let fields = protectedFields(bytes)
        let status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            let added = SecItemAdd(query.merging(fields) { _, b in b } as CFDictionary, nil)
            guard added == errSecSuccess else { throw PlanFailure.credentialStoreFailure(added) }
        } else if status != errSecSuccess { throw PlanFailure.credentialStoreFailure(status) }
    }
}

#if os(macOS) && KAT_DIRECT_UPDATES
/// Packaging acceptance only. This executes before account/history/GUI
/// initialization, shares the real protected query configuration, and can
/// address only a UUID-scoped synthetic service, never the account record.
enum MacDirectKeychainCanary {
    static func runIfRequested(_ arguments: [String]) -> Int32? {
        guard arguments.count >= 2, arguments[1] == "--kat-direct-keychain-canary" else { return nil }
        guard arguments.count == 4, let uuid = UUID(uuidString: arguments[3]),
              Bundle.main.bundleIdentifier == "org.openoffline.translator.mac" else { return 64 }
        let id = uuid.uuidString.lowercased()
        let query = PlanStore.protectedQuery(service: "org.openoffline.translator.mac.keychain-canary." + id, account: "synthetic")
        let first = Data(("Kat canary v1 " + id).utf8), second = Data(("Kat canary v2 " + id).utf8)
        func read() -> (OSStatus, Data?) {
            var request = query; request[kSecReturnData as String] = true
            var value: CFTypeRef?
            let status = SecItemCopyMatching(request as CFDictionary, &value)
            return (status, value as? Data)
        }
        func verified(_ bytes: Data) -> Bool {
            let (status, value) = read()
            return status == errSecSuccess && value == bytes
        }
        func failed(_ step: String, _ status: OSStatus) -> Int32 {
            print("Direct DP canary \(step): FAIL (\(status))")
            return 1
        }
        switch arguments[2] {
        case "create":
            let (before, _) = read()
            guard before == errSecItemNotFound else { return failed("initial absence", before) }
            let added = SecItemAdd(query.merging(PlanStore.protectedFields(first)) { _, b in b } as CFDictionary, nil)
            guard added == errSecSuccess else { return failed("create", added) }
            guard verified(first) else {
                _ = SecItemDelete(query as CFDictionary); return failed("first read", read().0)
            }
            let changed = SecItemUpdate(query as CFDictionary, PlanStore.protectedFields(second) as CFDictionary)
            guard changed == errSecSuccess, verified(second) else {
                _ = SecItemDelete(query as CFDictionary); return failed("update/read", changed)
            }
            print("Direct DP canary add/read/update PASS")
            return 0
        case "verify-delete":
            guard verified(second) else { return failed("relaunch read", read().0) }
            let removed = SecItemDelete(query as CFDictionary)
            guard removed == errSecSuccess else { return failed("delete", removed) }
            let (after, _) = read()
            guard after == errSecItemNotFound else { return failed("final absence", after) }
            print("Direct DP canary relaunch/read/delete/absence PASS")
            return 0
        default: return 64
        }
    }
}
#endif

private final class PlanTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// One local account. Only the provider receives requests. No API key, browser cookies or app backend.
actor ChatGPTConnection {
    static let shared = ChatGPTConnection()
    private let session: URLSession
    private var version = 0
    private var refreshing: Task<PlanRecord.Grant, Error>?
    private let catalogLifetime: TimeInterval = 300
    private var catalog: (date: Date, bytes: Data)?
    private var upcoming: (id: UUID, started: Date, work: Task<Data, Error>)?

    private var freshCatalog: Data? {
        guard let catalog, catalog.date.timeIntervalSinceNow > -catalogLifetime else { return nil }
        return catalog.bytes
    }

    private func discardCatalog() {
        upcoming?.work.cancel()
        upcoming = nil
        catalog = nil
    }
    private let temporary: Bool
    private var memory: PlanRecord?

    init(temporary: Bool = false) {
        self.temporary = temporary
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 85
        config.waitsForConnectivity = false
        session = URLSession(configuration: config, delegate: PlanTransport(), delegateQueue: nil)
    }

    private func read() throws -> PlanRecord {
        if temporary { return memory ?? PlanRecord() }
        return try PlanStore.read() ?? PlanRecord()
    }

    private func save(_ value: PlanRecord) throws {
        if temporary { memory = value }
        else { try PlanStore.write(value) }
    }

    func connected() -> Bool { (try? read().grant) != nil }

    struct Registration: Sendable, CustomStringConvertible {
        let host: String
        let client: String?
        fileprivate let idTokenHint: String?
        var description: String { "ChatGPT registration (redacted)" }

        func loopback(port: UInt16) throws -> (login: PlanLogin, browserURL: URL) {
            let login = try PlanLogin(port: port, hostID: host, registered: client)
            return (login, login.authorizationURL(idTokenHint: idTokenHint))
        }
    }

    func registration(https: PlanHTTPSClient? = nil) throws -> Registration {
        let value = try read()
        guard value.grant == nil else { throw PlanFailure.denied }
        guard value.usedHTTPS != true || https != nil else { throw PlanFailure.denied }
        try save(value)
        let returning = https == nil && value.client?.isEmpty == false && value.subject?.isEmpty == false
        return Registration(host: value.host, client: value.client, idTokenHint: returning ? value.idToken : nil)
    }

    private func call(_ route: String, token: String? = nil, form: [String:String]? = nil, body: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        var req = URLRequest(url: URL(string: route)!)
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let form {
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data(PlanLogin.form(form).utf8)
        } else if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            req.httpBody = body
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw PlanFailure.network }
        if http.statusCode != 200, form?["grant_type"] == "refresh_token" {
            throw PlanLogin.refreshError(status: http.statusCode, data: data)
        }
        if http.statusCode == 400 && form != nil { throw PlanFailure.denied }
        guard http.statusCode == 200 else { throw PlanFailure.status(http.statusCode) }
        guard data.count <= 8_000_000 else { throw PlanFailure.tooLarge }
        return data
    }

    func authorize(_ login: PlanLogin, callback: URL) async throws {
        let pair = try login.resolve(callback)
        var record = try read()
        guard record.client == login.registered, record.grant == nil else { throw PlanFailure.denied }
        record.client = pair.client
        if login.https != nil {
            // Exchange validates identity and plan access before committing a new client.
            record.usedHTTPS = true
        } else {
            guard record.usedHTTPS != true else { throw PlanFailure.denied }
            try save(record)
        }
        version += 1
        discardCatalog()
        _ = try await exchange(record, version: version, login: login, code: pair.code)
    }

    private func exchange(_ old: PlanRecord, version expected: Int, login: PlanLogin? = nil, code: String? = nil) async throws -> PlanRecord.Grant {
        struct Response: Decodable {
            let access_token, token_type: String
            let id_token, refresh_token, scope: String?
            let expires_in: Double
        }
        guard let client = old.client else { throw PlanFailure.signedOut }
        var values = ["client_id":client, "resource":PlanLogin.resource]
        if let login, let code {
            values["grant_type"] = "authorization_code"
            values["code"] = code
            values["redirect_uri"] = login.redirect
            values["code_verifier"] = login.verifier
        } else if let grant = old.grant {
            values["grant_type"] = "refresh_token"
            values["refresh_token"] = grant.refresh
        } else { throw PlanFailure.signedOut }
        // Fetch public keys first so a transient discovery outage cannot lose a rotating refresh token.
        let keys = try await call(PlanLogin.auth + "/.well-known/jwks.json")
        guard version == expected else { throw CancellationError() }
        let bytes = try await call(PlanLogin.auth + "/api/accounts/oauth/token", form: values)
        let token = try JSONDecoder().decode(Response.self, from: bytes)
        guard token.token_type.lowercased() == "bearer", token.expires_in > 0, !token.access_token.isEmpty,
              let refresh = token.refresh_token ?? old.grant?.refresh, !refresh.isEmpty else { throw PlanFailure.invalid }
        let scopes = token.scope.map { Set($0.split(separator: " ").map(String.init)) } ?? old.grant?.scopes ?? []
        guard scopes.isSuperset(of: ["chatgpt.tokens.use.direct","resource.invoke"]) else {
            throw PlanFailure.noPermission
        }
        var value = old
        if let jwt = token.id_token {
            let sub = try PlanLogin.identity(token: jwt, client: client, nonce: login?.nonce, keys: keys)
            guard old.subject == nil || old.subject == sub else { throw PlanFailure.denied }
            value.subject = sub
            // A refresh may omit the ID token. Only replace it after validating a new one.
            value.idToken = value.usedHTTPS == true ? nil : jwt
        } else if login != nil || old.subject == nil { throw PlanFailure.denied }
        try Task.checkCancellation()
        guard version == expected else { throw CancellationError() }
        let grant = PlanRecord.Grant(access: token.access_token, refresh: refresh, scopes: scopes,
                                     expires: Date().addingTimeInterval(token.expires_in))
        value.grant = grant
        try save(value)
        return grant
    }

    private func current(rejected: String? = nil) async throws -> PlanRecord.Grant {
        if let refreshing { return try await refreshing.value }
        var value = try read()
        guard let grant = value.grant else { throw PlanFailure.signedOut }
        if grant.expires.timeIntervalSinceNow > 60 && grant.access != rejected { return grant }
        let expected = version
        let job = Task { [value] in try await exchange(value, version: expected) }
        refreshing = job
        defer { if expected == version { refreshing = nil } }
        do { return try await job.value }
        catch PlanFailure.signedOut {
            if version == expected { value.grant = nil; try save(value) }
            throw PlanFailure.signedOut
        }
    }

    func disconnect() async throws -> Bool {
        version += 1
        refreshing?.cancel()
        refreshing = nil
        discardCatalog()
        var value = try read()
        let refresh = value.grant?.refresh
        guard value.grant != nil || value.idToken != nil else { return true }
        value.grant = nil
        value.idToken = nil
        try save(value)
        guard let token = refresh, let client = value.client else { return true }
        let form = ["token":token, "token_type_hint":"refresh_token", "client_id":client]
        for attempt in 0...1 {
            do {
                _ = try await call(PlanLogin.auth + "/api/accounts/oauth/revoke", form: form)
                return true
            } catch {
                if attempt == 0 { try? await Task.sleep(for: .seconds(1)) }
            }
        }
        return false
    }

    /// Only catalog metadata is requested during a recording. The translation
    /// itself remains gated by the final transcript and the captured mode.
    func prepareVoiceCatalog(for microphone: MicrophoneTranslation) {
        guard !Task.isCancelled, freshCatalog == nil else { return }
        if let job = upcoming, job.started.timeIntervalSinceNow > -catalogLifetime { return }
        upcoming?.work.cancel()
        let expected = version
        let id = UUID()
        let work = Task {
            try Task.checkCancellation()
            guard expected == version, await microphone.mayPrepare else { throw CancellationError() }
            let grant = try await current()
            guard await microphone.mayPrepare, expected == version else { throw CancellationError() }
            try Task.checkCancellation()
            return try await call(PlanLogin.resource + "/models", token: grant.access)
        }
        upcoming = (id, Date(), work)
        Task {
            do {
                let bytes = try await work.value
                guard upcoming?.id == id, expected == version else { return }
                catalog = (Date(), bytes)
                upcoming = nil
            } catch {
                // A failed speculative fetch must not poison the next recording.
                if upcoming?.id == id { upcoming = nil }
            }
        }
    }

    func translate(_ input: PlanInput, source: SpeechLanguage?, target: SpeechLanguage, tone: TranslationTone = .natural,
                   fastText: Bool = false, preview: PlanRouter.Preview? = nil) async throws -> PlanTranslation {
        let started = ProcessInfo.processInfo.systemUptime
        let expected = version
        let grant = try await current()
        guard expected == version else { throw CancellationError() }
        do {
            return try await perform(input, source: source, target: target, tone: tone, grant: grant, expected: expected, started: started, fastText: fastText, preview: preview)
        } catch PlanFailure.signedOut {
            // A 401 can arrive before local expiry. Refresh once, without replaying timeouts or partial replies.
            try Task.checkCancellation()
            guard expected == version else { throw CancellationError() }
            discardCatalog()
            let renewed = try await current(rejected: grant.access)
            guard expected == version else { throw CancellationError() }
            do { return try await perform(input, source: source, target: target, tone: tone, grant: renewed, expected: expected, started: started, fastText: fastText, preview: preview) }
            catch PlanFailure.signedOut { throw PlanFailure.noPermission }
        }
    }

    /// Read the SSE stream for timing, but keep the completed response as the
    /// only authoritative output. The same ephemeral, redirect-denying session
    /// and HTTP failure policy are used; a partial response never succeeds.
    private func response(_ body: Data, token: String, preview: PlanRouter.Preview?) async throws -> (data: Data, firstText: Double?, seconds: Double, completionTail: Double?) {
        try Task.checkCancellation()
        var req = URLRequest(url: URL(string: PlanLogin.resource + "/responses")!)
        req.httpMethod = "POST"
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.httpBody = body
        let started = ProcessInfo.processInfo.systemUptime
        let (stream, response) = try await session.bytes(for: req)
        defer { stream.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw PlanFailure.network }
        guard http.statusCode == 200 else { throw PlanFailure.status(http.statusCode) }
        var result = Data(), firstText: Double?, completed: Double?
        var presentation = OnlineTextPreviewStream()
        for try await line in stream.lines {
            try Task.checkCancellation()
            guard line.utf8.count + 1 <= 8_000_000 - result.count else { throw PlanFailure.tooLarge }
            if firstText == nil && PlanWire.isTextDelta(line) {
                firstText = ProcessInfo.processInfo.systemUptime - started
            }
            let completionLine = completed == nil && PlanWire.isCompletionLine(line)
            if completionLine {
                completed = ProcessInfo.processInfo.systemUptime - started
            }
            result.append(contentsOf: line.utf8); result.append(10)
            if let preview {
                let elapsed = ProcessInfo.processInfo.systemUptime-started
                let update = completed == nil ? presentation.receive(line, elapsed: elapsed) :
                    (completionLine ? presentation.flush(elapsed: elapsed) : .unchanged)
                if case .show(let text) = update { await preview(text) }
            }
        }
        try Task.checkCancellation()
        let elapsed = ProcessInfo.processInfo.systemUptime-started
        return (result, firstText, elapsed, completed.map { max(0, elapsed-$0) })
    }

    private func perform(_ input: PlanInput, source: SpeechLanguage?, target: SpeechLanguage,
                         tone: TranslationTone, grant: PlanRecord.Grant, expected: Int,
                         started: Double, fastText: Bool, preview: PlanRouter.Preview?) async throws -> PlanTranslation {
        do {
            let catalogStarted = ProcessInfo.processInfo.systemUptime
            let models: Data
            if let freshCatalog {
                models = freshCatalog
            } else if case .transcript = input, let job = upcoming, job.started.timeIntervalSinceNow > -catalogLifetime {
                models = try await job.work.value
                try Task.checkCancellation()
                guard expected == version else { throw CancellationError() }
            } else {
                models = try await call(PlanLogin.resource + "/models", token: grant.access)
                guard expected == version else { throw CancellationError() }
                catalog = (Date(), models)
            }
            let catalogSeconds = ProcessInfo.processInfo.systemUptime-catalogStarted
            let measureText: Bool
            switch input {
            case .text, .pairedText: measureText = true
            default: measureText = false
            }
            let (input, model, effort) = try PlanWire.select(input, source: source, target: target, catalog: models, fastText: fastText)
            let body = try PlanWire.request(input, source: source, target: target, model: model, tone: tone, reasoningEffort: effort)
            // Preserve the established microphone and image transport path.
            if !measureText {
                let bytes = try await call(PlanLogin.resource + "/responses", token: grant.access, body: body)
                guard expected == version else { throw CancellationError() }
                return try PlanWire.result(bytes, input: input, source: source)
            }
            let preparation = max(0, ProcessInfo.processInfo.systemUptime-started-catalogSeconds)
            let result = try await response(body, token: grant.access, preview: preview)
            guard expected == version else { throw CancellationError() }
            let parseStarted = ProcessInfo.processInfo.systemUptime
            let translated = try PlanWire.result(result.data, input: input, source: source)
            let timing = PlanNetworkTiming(model: model, reasoningEffort: effort, preparationSeconds: preparation,
                catalogSeconds: catalogSeconds, firstTextSeconds: result.firstText, responseSeconds: result.seconds,
                decodeSeconds: ProcessInfo.processInfo.systemUptime-parseStarted, completionTailSeconds: result.completionTail)
            return PlanTranslation(language: translated.language, blocks: translated.blocks, networkTiming: timing)
        } catch PlanFailure.unavailable {
            discardCatalog()
            throw PlanFailure.unavailable
        }
    }
}
