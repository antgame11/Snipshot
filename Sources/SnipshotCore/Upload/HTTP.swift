// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import Foundation
import UniformTypeIdentifiers

/// What an upload produced.
public struct UploadResult: Equatable {
    public var url = ""
    public var thumbnailURL = ""
    public var deletionURL = ""
    public var shortenedURL = ""
    public var response = ""
    /// False when the uploader finishes without a link on purpose.
    public var isURLExpected = true

    public init(url: String = "", thumbnailURL: String = "", deletionURL: String = "") {
        self.url = url
        self.thumbnailURL = thumbnailURL
        self.deletionURL = deletionURL
    }
}

public struct UploadError: LocalizedError, Equatable {
    public let message: String
    public var response: String
    public init(_ message: String, response: String = "") {
        self.message = message
        self.response = response
    }
    public var errorDescription: String? { message }
}

/// A file, picture or text to send.
public struct Payload {
    public var fileName: String
    public var data: Data

    public init(fileName: String, data: Data) {
        self.fileName = fileName
        self.data = data
    }

    public var mimeType: String { Self.mimeType(for: fileName) }

    public static func mimeType(for fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension
        return UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
    }
}

public struct HTTPResponse {
    public var status: Int
    public var headers: [String: String]
    public var data: Data
    public var url: String

    public init(status: Int, headers: [String: String] = [:], data: Data = Data(), url: String = "") {
        self.status = status
        self.headers = headers
        self.data = data
        self.url = url
    }

    public var isSuccess: Bool { (200..<300).contains(status) }
    public var text: String { String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? "" }

    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// The response's JSON object, or an error carrying the response.
    public func json() throws -> JSON {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else {
            throw failure("The server did not answer with JSON.")
        }
        return JSON(object)
    }

    public func failure(_ message: String) -> UploadError {
        UploadError("\(message) (HTTP \(status))", response: text)
    }

    @discardableResult
    public func requireSuccess() throws -> HTTPResponse {
        guard isSuccess else {
            let detail = text.trimmingCharacters(in: .whitespacesAndNewlines)
            throw failure(detail.isEmpty ? "The upload failed." : "The upload failed: \(detail.prefix(300))")
        }
        return self
    }
}

/// Read-only access to decoded JSON: `json["data"]["link"].string`.
public struct JSON {
    public let value: Any?
    public init(_ value: Any?) { self.value = value }
    public subscript(_ key: String) -> JSON { JSON((value as? [String: Any])?[key]) }
    public subscript(_ index: Int) -> JSON {
        let array = value as? [Any]
        return JSON(array.flatMap { index >= 0 && index < $0.count ? $0[index] : nil })
    }
    public var array: [JSON] { (value as? [Any])?.map(JSON.init) ?? [] }
    public var string: String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "True" : "False") : number.stringValue
        }
        return nil
    }
    public var int: Int? { (value as? NSNumber)?.intValue ?? (value as? String).flatMap { Int($0) } }
    public var bool: Bool? { (value as? NSNumber)?.boolValue }
}

public enum HTTPBody {
    case none
    case raw(Data, contentType: String)
    case form([(String, String)])
    case json(Any)
    /// Fields first and the file last, as ShareX sends them.
    case multipart([(String, String)], files: [(field: String, payload: Payload)])
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest, progress: (@Sendable (Double) -> Void)?) async throws -> HTTPResponse
}

public struct URLSessionTransport: HTTPTransport {
    private let configuration: URLSessionConfiguration

    public init(settings: ApplicationSettings = ApplicationSettings()) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.httpCookieStorage = nil
        switch settings.proxyMethod {
        case .none:
            configuration.connectionProxyDictionary = [:]
        case .manual where !settings.proxyHost.isEmpty && settings.proxyPort > 0:
            configuration.connectionProxyDictionary = [
                "HTTPEnable": 1, "HTTPProxy": settings.proxyHost, "HTTPPort": settings.proxyPort,
                "HTTPSEnable": 1, "HTTPSProxy": settings.proxyHost, "HTTPSPort": settings.proxyPort
            ]
        default:
            break
        }
        self.configuration = configuration
        proxyCredential = settings.proxyMethod == .manual && !settings.proxyUsername.isEmpty
            ? URLCredential(user: settings.proxyUsername, password: settings.proxyPassword, persistence: .forSession) : nil
    }

    private let proxyCredential: URLCredential?

    private final class Delegate: NSObject, URLSessionTaskDelegate {
        let progress: (@Sendable (Double) -> Void)?
        let proxyCredential: URLCredential?
        init(progress: (@Sendable (Double) -> Void)?, proxyCredential: URLCredential?) {
            self.progress = progress
            self.proxyCredential = proxyCredential
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData: Int64, totalBytesSent: Int64,
                        totalBytesExpectedToSend: Int64) {
            if totalBytesExpectedToSend > 0 { progress?(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            if challenge.protectionSpace.isProxy(), let proxyCredential, challenge.previousFailureCount == 0 {
                completionHandler(.useCredential, proxyCredential)
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        }
    }

    public func send(_ request: URLRequest, progress: (@Sendable (Double) -> Void)?) async throws -> HTTPResponse {
        let delegate = Delegate(progress: progress, proxyCredential: proxyCredential)
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = request
        let result: (Data, URLResponse)
        if let body = request.httpBody {
            request.httpBody = nil
            result = try await session.upload(for: request, from: body, delegate: delegate)
        } else {
            result = try await session.data(for: request, delegate: delegate)
        }
        guard let http = result.1 as? HTTPURLResponse else { throw UploadError("The server's answer was not HTTP.") }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields { headers["\(key)"] = "\(value)" }
        return HTTPResponse(status: http.statusCode, headers: headers, data: result.0, url: http.url?.absoluteString ?? "")
    }
}

public enum URLText {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
    }

    /// Encodes each part of a path but keeps the slashes.
    public static func encodePath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false).map { encode(String($0)) }.joined(separator: "/")
    }

    public static func query(_ url: String, _ parameters: [(String, String)]) -> String {
        guard !parameters.isEmpty else { return url }
        let text = parameters.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
        return url + (url.contains("?") ? "&" : "?") + text
    }

    /// Adds `https://` to an address without a scheme.
    public static func fixPrefix(_ url: String, scheme: String = "https://") -> String {
        url.isEmpty || url.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*://", options: .regularExpression) != nil ? url : scheme + url
    }

    /// Joins parts with single slashes.
    public static func combine(_ parts: String...) -> String {
        var result = ""
        for part in parts where !part.isEmpty {
            if result.isEmpty {
                result = part
            } else {
                while result.hasSuffix("/") { result.removeLast() }
                result += "/" + part.drop(while: { $0 == "/" })
            }
        }
        return result
    }
}

/// Builds and sends requests with ShareX's body formats.
public struct HTTPClient {
    public static let userAgent = "Snipshot/15.0"
    public let transport: HTTPTransport
    public var progress: (@Sendable (Double) -> Void)?

    public init(transport: HTTPTransport, progress: (@Sendable (Double) -> Void)? = nil) {
        self.transport = transport
        self.progress = progress
    }

    public static func request(_ method: String, _ url: String, query: [(String, String)] = [], headers: [String: String] = [:],
                               body: HTTPBody = .none, boundary: String? = nil) throws -> URLRequest {
        let full = URLText.query(url, query)
        guard let target = URL(string: full), let scheme = target.scheme?.lowercased(), ["http", "https"].contains(scheme),
              target.host != nil else {
            throw UploadError("\"\(full)\" is not a web address.")
        }
        var request = URLRequest(url: target)
        request.httpMethod = method
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        switch body {
        case .none:
            break
        case let .raw(data, contentType):
            request.httpBody = data
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        case let .form(fields):
            request.httpBody = Data(fields.map { "\(URLText.encode($0.0))=\(URLText.encode($0.1))" }.joined(separator: "&").utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        case let .json(object):
            request.httpBody = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        case let .multipart(fields, files):
            let boundary = boundary ?? "--------------------" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            var data = Data()
            func quoted(_ text: String) -> String {
                text.replacingOccurrences(of: "\"", with: "%22").replacingOccurrences(of: "\r", with: "%0D")
                    .replacingOccurrences(of: "\n", with: "%0A")
            }
            for (name, value) in fields {
                data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(quoted(name))\"\r\n\r\n\(value)\r\n".utf8))
            }
            for (field, payload) in files {
                data.append(Data(("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(quoted(field))\"; "
                    + "filename=\"\(quoted(payload.fileName))\"\r\nContent-Type: \(payload.mimeType)\r\n\r\n").utf8))
                data.append(payload.data)
                data.append(Data("\r\n".utf8))
            }
            data.append(Data("--\(boundary)--\r\n".utf8))
            request.httpBody = data
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        }

        // Headers given by the caller win over the ones set above.
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    public func send(_ method: String, _ url: String, query: [(String, String)] = [], headers: [String: String] = [:],
                     body: HTTPBody = .none) async throws -> HTTPResponse {
        try await transport.send(Self.request(method, url, query: query, headers: headers, body: body), progress: progress)
    }

    public static func basicAuth(_ user: String, _ password: String) -> String {
        "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }
}
