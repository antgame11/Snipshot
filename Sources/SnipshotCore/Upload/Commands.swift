// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// FTP, FTPS, SFTP, email and shared folder uploads, using the tools macOS includes.

import Foundation

public struct CommandResult {
    public var status: Int32
    public var output: String
    public var error: String
    public init(status: Int32 = 0, output: String = "", error: String = "") {
        self.status = status
        self.output = output
        self.error = error
    }
}

public protocol CommandRunner: Sendable {
    func run(_ path: String, _ arguments: [String], input: String) async throws -> CommandResult
}

public struct ProcessRunner: CommandRunner {
    public init() {}

    private final class Box: @unchecked Sendable {
        let process = Process()
    }

    public func run(_ path: String, _ arguments: [String], input: String) async throws -> CommandResult {
        let box = Box()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let process = box.process
                        process.executableURL = URL(fileURLWithPath: path)
                        process.arguments = arguments
                        // Output goes to files so that a chatty command cannot fill a pipe and stall.
                        let temporary = FileManager.default.temporaryDirectory
                        let outURL = temporary.appendingPathComponent("sharex-out-\(UUID().uuidString)")
                        let errURL = temporary.appendingPathComponent("sharex-err-\(UUID().uuidString)")
                        FileManager.default.createFile(atPath: outURL.path, contents: nil)
                        FileManager.default.createFile(atPath: errURL.path, contents: nil)
                        defer {
                            try? FileManager.default.removeItem(at: outURL)
                            try? FileManager.default.removeItem(at: errURL)
                        }
                        process.standardOutput = try FileHandle(forWritingTo: outURL)
                        process.standardError = try FileHandle(forWritingTo: errURL)
                        let pipe = Pipe()
                        process.standardInput = pipe
                        try process.run()
                        try? pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                        try? pipe.fileHandleForWriting.close()
                        process.waitUntilExit()
                        continuation.resume(returning: CommandResult(
                            status: process.terminationStatus,
                            output: (try? String(contentsOf: outURL, encoding: .utf8)) ?? "",
                            error: (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            if box.process.isRunning { box.process.terminate() }
        }
    }
}

enum ResultPath {
    /// Name tokens and `%host` in a folder or address pattern.
    static func expand(_ pattern: String, host: String, kind: NameParser.Kind) -> String {
        var parser = NameParser(kind)
        return parser.parse(pattern.replacingOccurrences(of: "%host", with: host))
    }

    /// The web address of an uploaded file, after FTPAccount.GetUriPath.
    static func url(fileName: String, host: String, subFolder: String, homePath: String, addSubFolder: Bool, noExtension: Bool,
                    scheme: BrowserProtocol) -> String {
        var name = noExtension ? (fileName as NSString).deletingPathExtension : fileName
        name = URLText.encode(name)
        var home = expand(homePath, host: host, kind: .url)
        if let range = home.range(of: "://") { home = String(home[range.upperBound...]) }
        let folder = URLText.encodePath(subFolder)
        var address: String
        if home.isEmpty {
            let base = host.hasPrefix("ftp.") ? String(host.dropFirst(4)) : host
            address = URLText.combine(base, addSubFolder ? folder : "", name)
        } else if home.hasSuffix("=") {
            // The name completes a query string, as in "host/view.php?file=".
            address = home + (addSubFolder && !folder.isEmpty ? folder.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" : "") + name
        } else {
            address = URLText.combine(home, addSubFolder ? folder : "", name)
        }
        return address.isEmpty ? "" : "\(scheme.rawValue)://\(address)"
    }
}

public struct FTPUploader {
    public let account: FTPAccount
    public let runner: CommandRunner

    public init(account: FTPAccount, runner: CommandRunner = ProcessRunner()) {
        self.account = account
        self.runner = runner
    }

    public var subFolder: String {
        NameParser.sanitizePath(ResultPath.expand(account.subFolderPath, host: account.host, kind: .text))
    }

    public func resultURL(fileName: String, subFolder: String) -> String {
        ResultPath.url(fileName: fileName, host: account.host, subFolder: subFolder, homePath: account.httpHomePath,
                       addSubFolder: account.httpHomePathAutoAddSubFolderPath, noExtension: account.httpHomePathNoExtension,
                       scheme: account.browserProtocol)
    }

    /// Quotes a value for curl's config file and sftp's batch commands.
    static func quoted(_ text: String) throws -> String {
        if text.contains(where: \.isNewline) { throw UploadError("Names and passwords cannot contain line breaks.") }
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func checkHost() throws {
        let host = account.host
        if host.isEmpty { throw UploadError("The FTP account has no host.") }
        if host.hasPrefix("-") || account.username.hasPrefix("-") || host.contains(where: { $0.isWhitespace || "/@\"'".contains($0) }) {
            throw UploadError("\"\(host)\" is not a valid host name.")
        }
    }

    /// The curl settings, passed on standard input so the password stays out of the process list.
    func curlConfiguration(localPath: String, remotePath: String) throws -> String {
        let scheme = account.protocolType == .ftps && account.implicitEncryption ? "ftps" : "ftp"
        var lines = [
            "url = \(try Self.quoted("\(scheme)://\(account.host):\(account.port)/\(URLText.encodePath(remotePath))"))",
            "user = \(try Self.quoted("\(account.username):\(account.password)"))",
            "upload-file = \(try Self.quoted(localPath))",
            "ftp-create-dirs", "silent", "show-error", "connect-timeout = 30"
        ]
        if account.protocolType == .ftps { lines.append("ssl-reqd") }
        if !account.isActive { lines.append("ftp-pasv") } else { lines.append("ftp-port = \"-\"") }
        return lines.joined(separator: "\n") + "\n"
    }

    public func upload(_ payload: Payload) async throws -> UploadResult {
        try checkHost()
        let folder = subFolder
        let remote = URLText.combine(folder, payload.fileName)
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("sharex-ftp-\(UUID().uuidString)")
        try payload.data.write(to: temporary, options: .atomic)
        defer { try? FileManager.default.removeItem(at: temporary) }

        let result: CommandResult
        if account.protocolType == .sftp {
            if !account.password.isEmpty && account.keyPath.isEmpty {
                throw UploadError("SFTP here signs in with an SSH key. Set a key file or use ssh-agent, and leave the password empty.")
            }
            var arguments = ["-q", "-b", "-", "-o", "BatchMode=yes", "-o", "ConnectTimeout=30",
                             "-o", "StrictHostKeyChecking=accept-new", "-P", String(account.port == 21 ? 22 : account.port)]
            if !account.keyPath.isEmpty { arguments += ["-i", (account.keyPath as NSString).expandingTildeInPath] }
            arguments.append(account.username.isEmpty ? account.host : "\(account.username)@\(account.host)")
            var batch = ""
            var path = ""
            for part in folder.split(separator: "/") {
                path += (path.isEmpty ? "" : "/") + part
                // A leading dash lets the command fail when the folder exists.
                batch += "-mkdir \(try Self.quoted(path))\n"
            }
            batch += "put \(try Self.quoted(temporary.path)) \(try Self.quoted(remote))\n"
            result = try await runner.run("/usr/bin/sftp", arguments, input: batch)
        } else {
            result = try await runner.run("/usr/bin/curl", ["-q", "--config", "-"],
                                          input: curlConfiguration(localPath: temporary.path, remotePath: remote))
        }

        guard result.status == 0 else {
            throw UploadError("The \(account.protocolType.title) upload failed: "
                + result.error.trimmingCharacters(in: .whitespacesAndNewlines), response: result.error)
        }
        return UploadResult(url: resultURL(fileName: payload.fileName, subFolder: folder))
    }
}

public struct SharedFolderUploader {
    public let account: SharedFolderAccount

    public init(account: SharedFolderAccount) { self.account = account }

    public func upload(_ payload: Payload) throws -> UploadResult {
        if account.rootPath.isEmpty { throw UploadError("The shared folder account has no folder.") }
        let root = (account.rootPath as NSString).expandingTildeInPath
        let host = (root as NSString).lastPathComponent
        let sub = NameParser.sanitizePath(ResultPath.expand(account.subFolderPath, host: host, kind: .text))
        let folder = URL(fileURLWithPath: root).appendingPathComponent(sub)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(NameParser.sanitizeFileName(payload.fileName))
        try payload.data.write(to: target, options: .atomic)
        if account.httpHomePath.isEmpty { return UploadResult(url: target.absoluteString) }
        return UploadResult(url: ResultPath.url(fileName: target.lastPathComponent, host: host, subFolder: sub,
                                                homePath: account.httpHomePath,
                                                addSubFolder: account.httpHomePathAutoAddSubFolderPath,
                                                noExtension: account.httpHomePathNoExtension, scheme: account.browserProtocol))
    }
}

public struct EmailUploader {
    public let config: UploadersConfig
    public let runner: CommandRunner

    public init(config: UploadersConfig, runner: CommandRunner = ProcessRunner()) {
        self.config = config
        self.runner = runner
    }

    private static func header(_ text: String) -> String {
        let clean = text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        return clean.allSatisfy(\.isASCII) ? clean : "=?UTF-8?B?\(Data(clean.utf8).base64EncodedString())?="
    }

    func message(to: String, attachment: Payload?, body: String, boundary: String) -> String {
        let encoded: (Data) -> String = { $0.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]) }
        var text = "From: \(Self.header(config.emailFrom))\r\nTo: \(Self.header(to))\r\nSubject: \(Self.header(config.emailSubject))\r\n"
        text += "MIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=\"\(boundary)\"\r\n\r\n"
        text += "--\(boundary)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n"
        text += encoded(Data(body.utf8)) + "\r\n"
        if let attachment {
            let name = Self.header(attachment.fileName.replacingOccurrences(of: "\"", with: "'"))
            text += "--\(boundary)\r\nContent-Type: \(attachment.mimeType); name=\"\(name)\"\r\n"
            text += "Content-Disposition: attachment; filename=\"\(name)\"\r\nContent-Transfer-Encoding: base64\r\n\r\n"
            text += encoded(attachment.data) + "\r\n"
        }
        return text + "--\(boundary)--\r\n"
    }

    public func send(attachment: Payload?, body: String? = nil) async throws {
        let to = config.emailTo.trimmingCharacters(in: .whitespaces)
        if config.emailServer.isEmpty || config.emailFrom.isEmpty || to.isEmpty {
            throw UploadError("Email needs a server, a sender and a recipient. Set them under Destination settings.")
        }
        if [config.emailServer, config.emailFrom, to].contains(where: { $0.contains(where: \.isNewline) }) {
            throw UploadError("Email addresses cannot contain line breaks.")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sharex-mail-\(UUID().uuidString)")
        try Data(message(to: to, attachment: attachment, body: body ?? config.emailBody,
                         boundary: "sharex-\(UUID().uuidString)").utf8).write(to: file, options: .atomic)
        defer { try? FileManager.default.removeItem(at: file) }

        let implicit = config.emailPort == 465
        var lines = [
            "url = \(try FTPUploader.quoted("\(implicit ? "smtps" : "smtp")://\(config.emailServer):\(config.emailPort)"))",
            "user = \(try FTPUploader.quoted("\(config.emailFrom):\(config.emailPassword)"))",
            "mail-from = \(try FTPUploader.quoted(config.emailFrom))",
            "upload-file = \(try FTPUploader.quoted(file.path))",
            "silent", "show-error", "connect-timeout = 30"
        ]
        for address in to.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            lines.append("mail-rcpt = \(try FTPUploader.quoted(address.trimmingCharacters(in: .whitespaces)))")
        }
        // The password is never sent over an unencrypted connection.
        if !implicit { lines.append("ssl-reqd") }
        let result = try await runner.run("/usr/bin/curl", ["-q", "--config", "-"], input: lines.joined(separator: "\n") + "\n")
        guard result.status == 0 else {
            throw UploadError("The email could not be sent: \(result.error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }
}
