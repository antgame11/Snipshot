// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import Foundation
import Network

/// A small web server on this computer only, for checking uploads from end to end.
final class TestServer: @unchecked Sendable {
    struct Request {
        var line: String
        var headers: String
        var body: Data
        var path: String { line.split(separator: " ").dropFirst().first.map(String.init) ?? "" }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "sharex.testserver")
    private let lock = NSLock()
    private var received: [Request] = []
    private var open: [NWConnection] = []
    /// Status and body for a request. Nil leaves the request unanswered.
    var answer: @Sendable (Request) -> (Int, String)? = { _ in (404, "") }
    private(set) var port = 0

    var requests: [Request] { lock.withLock { received } }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.lock.withLock { self.open.append(connection) }
            connection.start(queue: self.queue)
            self.read(connection, Data())
        }
        port = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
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

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self, error == nil else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let length = head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                if buffer.count - end.upperBound >= length {
                    let lines = head.split(separator: "\r\n", maxSplits: 1).map(String.init)
                    let request = Request(line: lines.first ?? "", headers: lines.count > 1 ? lines[1] : "",
                                          body: Data(buffer[end.upperBound...]))
                    self.lock.withLock { self.received.append(request) }
                    guard let (status, text) = self.answer(request) else { return }
                    let reply = "HTTP/1.1 \(status) X\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)"
                    connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
            }
            if done { return connection.cancel() }
            self.read(connection, buffer)
        }
    }

    func stop() {
        lock.withLock { open }.forEach { $0.cancel() }
        listener.cancel()
    }
}
