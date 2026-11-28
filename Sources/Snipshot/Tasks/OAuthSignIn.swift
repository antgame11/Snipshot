// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Signing in with OAuth 2: in the browser, then back through a local address or a pasted code.

import AppKit
import CryptoKit
import Network
import SnipshotCore

/// Listens on this computer only, for the single request that carries the sign in code back.
final class LoopbackListener: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "sharex.oauth")
    private var onCode: ((Result<String, Error>) -> Void)?
    private let state: String

    init(state: String) throws {
        self.state = state
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the port.
    func start(onCode: @escaping (Result<String, Error>) -> Void) async throws -> Int {
        self.onCode = onCode
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak self] newState in
                // The handler runs on one queue and answers once.
                switch newState {
                case .ready:
                    self?.listener.stateUpdateHandler = nil
                    continuation.resume(returning: Int(self?.listener.port?.rawValue ?? 0))
                case .failed(let error):
                    self?.listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self, let data, let line = String(decoding: data, as: UTF8.self).split(separator: "\r\n").first else {
                return connection.cancel()
            }
            let parts = line.split(separator: " ")
            let items = parts.count > 1 ? URLComponents(string: "http://127.0.0.1\(parts[1])")?.queryItems ?? [] : []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            var result: Result<String, Error>?
            // Anything without our state value is ignored.
            if value("state") == self.state {
                if let code = value("code") {
                    result = .success(code)
                } else {
                    result = .failure(UploadError("The sign in was refused: \(value("error") ?? "unknown error")"))
                }
            }
            let message: String
            if case .success = result { message = "Signed in. You can close this page and return to Snipshot." }
            else { message = "Snipshot did not accept this request." }
            let reply = "HTTP/1.1 \(result == nil ? "400 Bad Request" : "200 OK")\r\nContent-Type: text/plain; charset=utf-8\r\n"
                + "Content-Length: \(message.utf8.count)\r\nConnection: close\r\n\r\n\(message)"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            if let result {
                let callback = self.onCode
                self.onCode = nil
                self.listener.cancel()
                callback?(result)
            }
        }
    }

    func stop() {
        onCode = nil
        listener.cancel()
    }
}

@MainActor
final class OAuthSignIn {
    private unowned let model: AppModel
    private var listener: LoopbackListener?
    private var verifier = ""
    private var redirect: String?
    /// A short description of progress or failure, by provider.
    private(set) var status: [OAuthProvider: String] = [:]
    var onChange: (() -> Void)?

    init(model: AppModel) { self.model = model }

    private static func randomText() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func report(_ provider: OAuthProvider, _ text: String) {
        status[provider] = text
        DebugLog.write("\(provider.title): \(text)")
        onChange?()
    }

    func connect(_ provider: OAuthProvider, open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        let account = model.uploads[keyPath: provider.account]
        guard !account.clientID.isEmpty else { return report(provider, "Enter the client ID first.") }
        listener?.stop()
        listener = nil
        verifier = Self.randomText()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomText()
        redirect = nil

        Task { @MainActor in
            do {
                if provider.usesLocalRedirect {
                    let listener = try LoopbackListener(state: state)
                    self.listener = listener
                    let port = try await listener.start { result in
                        Task { @MainActor in
                            switch result {
                            case .success(let code): self.finish(provider, code: code)
                            case .failure(let error): self.report(provider, error.localizedDescription)
                            }
                        }
                    }
                    // Microsoft registers desktop applications under "localhost".
                    redirect = provider == .oneDrive ? "http://localhost:\(port)/" : "http://127.0.0.1:\(port)/"
                }
                let address = provider.authorizationURL(clientID: account.clientID, redirect: redirect, state: state,
                                                        challenge: challenge)
                guard let url = URL(string: address) else { return report(provider, "The sign in address is not valid.") }
                open(url)
                report(provider, provider.usesLocalRedirect ? "Waiting for the browser…" : "Allow access, then paste the code below.")
            } catch {
                report(provider, "Could not start the sign in: \(error.localizedDescription)")
            }
        }
    }

    func finish(_ provider: OAuthProvider, code: String) {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return report(provider, "Enter the code first.") }
        let account = model.uploads[keyPath: provider.account]
        let client = HTTPClient(transport: URLSessionTransport(settings: model.app))
        let redirect = self.redirect, verifier = self.verifier.isEmpty ? nil : self.verifier
        report(provider, "Signing in…")
        Task { @MainActor in
            do {
                let result = try await provider.exchange(code: code, redirect: redirect, verifier: verifier, account: account, client: client)
                model.uploads[keyPath: provider.account] = result
                report(provider, "Connected.")
            } catch {
                report(provider, "Sign in failed: \(error.localizedDescription)")
            }
        }
    }

    func disconnect(_ provider: OAuthProvider) {
        var account = model.uploads[keyPath: provider.account]
        account.accessToken = ""
        account.refreshToken = ""
        account.expires = 0
        model.uploads[keyPath: provider.account] = account
        report(provider, "Disconnected.")
    }
}
