import AuthenticationServices
import Network
import SwiftUI
import OfflineCore

/// One system authentication session per attempt. Registered iOS clients use
/// their associated HTTPS domain. Dynamic registration requires IPv4 loopback.
@MainActor final class ChatGPTSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var browser: ASWebAuthenticationSession?
    private var listener: NWListener?
    private var pending: CheckedContinuation<URL, Error>?
    private var login: PlanLogin?
    private var timer: Task<Void,Never>?
    private var clients = [ObjectIdentifier:NWConnection]()

    static var webConfiguration: Any? {
        #if os(iOS)
        Bundle.main.object(forInfoDictionaryKey: PlanHTTPSClient.infoKey)
        #else
        nil
        #endif
    }

    func signIn(to connection: ChatGPTConnection) async throws {
        defer { login = nil }
        let https = try PlanHTTPSClient.configured(Self.webConfiguration)
        let registration = try await connection.registration(https: https)
        try Task.checkCancellation()
        let callback: URL
        #if os(iOS)
        if let https {
            let attempt = try PlanLogin(https: https, hostID: registration.host, registered: registration.client)
            login = attempt
            // The system verifies the associated domain. Never start the listener or
            // retry with another transport if the HTTPS session fails or is cancelled.
            callback = try await waitForCallback {
                let session = ASWebAuthenticationSession(
                    url: attempt.url, callback: .https(host: https.host, path: https.path)
                ) { [weak self] url, error in
                    let result = error == nil ? url : nil
                    Task { @MainActor in self?.finish(result) }
                }
                present(session)
            }
        } else {
            callback = try await loopback(registration)
        }
        #else
        callback = try await loopback(registration)
        #endif
        try Task.checkCancellation()
        guard let login else { throw PlanFailure.denied }
        try await connection.authorize(login, callback: callback)
    }

    private func present(_ session: ASWebAuthenticationSession) {
        session.presentationContextProvider = self
        browser = session
        if !session.start() { finish(nil) }
    }

    private func loopback(_ registration: ChatGPTConnection.Registration) async throws -> URL {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let local = try NWListener(using: parameters)
        listener = local
        local.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.listener === local else { return }
                switch state {
                case .ready:
                    guard let port = local.port, self.browser == nil else { return }
                    do {
                        let attempt = try registration.loopback(port: port.rawValue)
                        self.login = attempt.login
                        let session = ASWebAuthenticationSession(url: attempt.browserURL, callbackURLScheme: nil) { [weak self] _,_ in
                            Task { @MainActor in self?.finish(nil) }
                        }
                        self.present(session)
                    } catch { self.finish(nil) }
                case .failed, .cancelled: self.finish(nil)
                default: break
                }
            }
        }
        local.newConnectionHandler = { [weak self] client in
            Task { @MainActor in
                guard let self, self.pending != nil, self.clients.count < 6 else { client.cancel(); return }
                self.clients[ObjectIdentifier(client)] = client
                client.start(queue: .main)
                self.receive(client, Data())
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    self?.close(client)
                }
            }
        }
        return try await waitForCallback { local.start(queue: .main) }
    }

    private func waitForCallback(_ start: () -> Void) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                pending = continuation
                guard !Task.isCancelled else { finish(nil); return }
                timer = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(240))
                    if !Task.isCancelled { self?.finish(nil) }
                }
                start()
            }
        } onCancel: { Task { @MainActor in self.finish(nil) } }
    }

    private func close(_ client: NWConnection) {
        clients[ObjectIdentifier(client)] = nil
        client.cancel()
    }

    private func receive(_ client: NWConnection, _ buffer: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, self.pending != nil, let login = self.login, let data, error == nil,
                      buffer.count + data.count <= 16384 else { client.cancel(); return }
                let bytes = buffer + data
                guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                    if done { self.close(client) } else { self.receive(client, bytes) }
                    return
                }
                let lines = String(decoding: bytes[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                let request = (lines.first ?? "").split(separator:" ")
                guard request.count == 3, request[0] == "GET", request[1].hasPrefix("/auth/callback?"),
                      let port = self.listener?.port,
                      lines.contains(where: { $0.lowercased() == "host: 127.0.0.1:\(port.rawValue)" }),
                      let url = URL(string: "http://127.0.0.1:\(port.rawValue)" + request[1]),
                      (try? login.resolve(url)) != nil else { self.close(client); return }
                let reply = "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
                client.send(content: Data(reply.utf8), completion: .contentProcessed { _ in
                    Task { @MainActor in self.finish(url) }
                })
            }
        }
    }

    private func finish(_ callback: URL?) {
        guard let pending else { return }
        self.pending = nil
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        for client in clients.values { client.cancel() }
        clients.removeAll()
        timer?.cancel()
        browser?.cancel()
        browser = nil
        if let callback { pending.resume(returning: callback) }
        else { pending.resume(throwing: PlanFailure.denied) }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if os(iOS)
        return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? UIWindow()
        #else
        return NSApp.keyWindow ?? NSApp.mainWindow ?? NSWindow()
        #endif
    }
}
