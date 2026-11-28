// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import CoreGraphics
import Foundation
import Testing
@testable import SnipshotCore

private func folder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("sharex-tests-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

/// Answers requests from a script and remembers what was asked.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    var answers: [HTTPResponse]
    init(_ answers: [HTTPResponse]) { self.answers = answers }
    func send(_ request: URLRequest, progress: (@Sendable (Double) -> Void)?) async throws -> HTTPResponse {
        requests.append(request)
        return answers.isEmpty ? HTTPResponse(status: 500) : answers.removeFirst()
    }
}

final class FakeRunner: CommandRunner, @unchecked Sendable {
    var calls: [(path: String, arguments: [String], input: String)] = []
    var result = CommandResult()
    func run(_ path: String, _ arguments: [String], input: String) async throws -> CommandResult {
        calls.append((path, arguments, input))
        return result
    }
}

private func ok(_ text: String, headers: [String: String] = [:], url: String = "") -> HTTPResponse {
    HTTPResponse(status: 200, headers: headers, data: Data(text.utf8), url: url)
}

private func service(_ config: UploadersConfig, _ answers: [HTTPResponse]) -> (UploadService, FakeTransport) {
    let transport = FakeTransport(answers)
    return (UploadService(config: config, client: HTTPClient(transport: transport)), transport)
}

private func body(_ request: URLRequest) -> String { String(decoding: request.httpBody ?? Data(), as: UTF8.self) }

private let picture = Payload(fileName: "shot 1.png", data: Data("PNGDATA".utf8))

@Suite struct SettingsTests {
    @Test func missingKeysTakeDefaults() throws {
        let json = #"{"theme":"light","uploadLimit":2}"#
        let settings = try JSONFile.decode(Data(json.utf8), default: ApplicationSettings())
        #expect(settings.theme == .light)
        #expect(settings.uploadLimit == 2)
        #expect(settings.thumbnailWidth == 200)
    }

    @Test func objectsInsideArraysAreCompleted() throws {
        let json = #"{"hotkeys":[{"keys":{"keyCode":21},"task":{"job":"printScreen","image":{"jpegQuality":50}}}]}"#
        let config = try JSONFile.decode(Data(json.utf8), default: HotkeysConfig())
        #expect(config.hotkeys.count == 1)
        #expect(config.hotkeys[0].task.job == .printScreen)
        #expect(config.hotkeys[0].task.image.jpegQuality == 50)
        #expect(config.hotkeys[0].task.image.autoUseJPEGSize == 2048)
        #expect(config.hotkeys[0].keys.modifiers == 0)
        let uploads = try JSONFile.decode(Data(#"{"ftpAccounts":[{"host":"h"}],"customUploaders":[{"Name":"x","Version":"15.0.0"}]}"#.utf8),
                                          default: UploadersConfig())
        #expect(uploads.ftpAccounts[0].port == 21)
        #expect(uploads.customUploaders[0].name == "x")
    }

    @Test func roundTripAndCorruptFiles() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("config.json")
        var config = UploadersConfig()
        config.ftpAccounts = [FTPAccount()]
        config.dropbox.accessToken = "secret"
        try JSONFile.save(config, to: url, secret: true)
        #expect(JSONFile.load(url, default: UploadersConfig()).value == config)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try Data("{".utf8).write(to: url)
        let loaded = JSONFile.load(url, default: UploadersConfig())
        #expect(loaded.problem != nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func overridesResolve() {
        var defaults = TaskSettings()
        defaults.afterCapture = [.saveImageToFile]
        defaults.image.jpegQuality = 10
        var task = TaskSettings(job: .printScreen)
        #expect(task.isUsingDefaultSettings)
        #expect(task.resolved(with: defaults).afterCapture == [.saveImageToFile])
        task.useDefaultImageSettings = false
        task.image.jpegQuality = 70
        #expect(task.resolved(with: defaults).image.jpegQuality == 70)
        #expect(!task.isUsingDefaultSettings)
    }

    @Test func hotkeys() {
        #expect(KeyCombination(keyCode: 21, modifiers: KeyCombination.control | KeyCombination.option).title == "⌃⌥4")
        #expect(KeyCombination(keyCode: 105).isUsable)
        #expect(!KeyCombination(keyCode: 0, modifiers: KeyCombination.shift).isUsable)
        #expect(!KeyCombination().isValid)
    }
}

@Suite struct NameTests {
    let date = Date(timeIntervalSince1970: 1_795_000_000)

    func parse(_ pattern: String, _ kind: NameParser.Kind = .text, increment: Int = 0) -> String {
        var parser = NameParser(kind)
        parser.date = date
        parser.timeZone = TimeZone(identifier: "UTC")!
        parser.autoIncrement = increment
        parser.processName = "My App"
        parser.windowTitle = "a/b: c"
        return parser.parse(pattern)
    }

    @Test func dates() {
        #expect(parse("%y-%mo-%d %h:%mi:%s") == "2026-11-18 11:06:40")
        #expect(parse("%yy %mon2 %w2 %unix") == "26 November Wednesday 1795000000")
        #expect(parse("%h%pm") == "11AM")
    }

    @Test func names() {
        #expect(parse("%pn", .fileName) == "My_App")
        #expect(parse("%t", .fileName) == "ab_c")
        #expect(parse("%ra{10}").count == 10)
        let digits = parse("%rn{4}").allSatisfy { $0.isNumber }
        #expect(digits)
        #expect(parse("%guid").count == 36)
        #expect(parse("100%") == "100%")
        #expect(parse("%rf{/etc/hosts}") == "")
        #expect(NameParser.sanitizePath("../a\\b//./c") == "a/b/c")
    }

    @Test func increments() {
        #expect(parse("%i", increment: 4) == "5")
        #expect(parse("%i{4}", increment: 4) == "0005")
        #expect(parse("%ix", increment: 254) == "ff")
        #expect(parse("%ib{2,4}", increment: 4) == "0101")
        var parser = NameParser()
        _ = parser.parse("%ra")
        #expect(parser.autoIncrement == 0)
        _ = parser.parse("%i")
        #expect(parser.autoIncrement == 1)
    }
}

@Suite struct CustomUploaderTests {
    func parser() -> SyntaxParser {
        var parser = SyntaxParser()
        parser.fileName = "a b.png"
        parser.response = HTTPResponse(status: 200, headers: ["Location": "https://x/y"],
                                       data: Data(#"{"data":{"links":[{"url":"https://e/1"}],"id":7}}"#.utf8), url: "https://r")
        return parser
    }

    @Test func functions() throws {
        let p = parser()
        #expect(try p.parse("https://h/{json:data.id}.png") == "https://h/7.png")
        #expect(try p.parse("{json:$.data.links[0]['url']}") == "https://e/1")
        #expect(try p.parse("{header:location}|ignored") == "https://x/y")
        #expect(try p.parse(#"{regex:"id":(\\d+)|1}"#) == "7")
        #expect(try p.parse("{base64:{filename}}") == Data("a b.png".utf8).base64EncodedString())
        #expect(try p.parse(#"\{literal\}"#) == "{literal}")
        #expect(try p.parse("{responseurl}") == "https://r")
        #expect(try p.parse("{xml:<a><b>c</b></a>|/a/b}") == "c")
        #expect(try ["x", "y"].contains(p.parse("{random:x|y}")))
        #expect(throws: UploadError.self) { try p.parse("{nonsense}") }
    }

    let sample = """
        {"Version":"15.0.0","Name":"Test","DestinationType":"ImageUploader, FileUploader","RequestMethod":"POST",
         "RequestURL":"example.com/up?token=abc","Headers":{"X-Key":"k"},"Body":"MultipartFormData",
         "Arguments":{"title":"{filename}"},"FileFormName":"file","URL":"{json:url}","DeletionURL":"{json:del}",
         "ErrorMessage":"{json:error}"}
        """

    @Test func readsRequestsAndResponds() async throws {
        let uploader = try CustomUploader.read(Data([0xEF, 0xBB, 0xBF]) + Data(sample.utf8))
        #expect(uploader.supports("FileUploader") && !uploader.supports("TextUploader"))
        #expect(uploader.parameters == ["token": "abc"])
        let transport = FakeTransport([ok(#"{"url":"https://example.com/i.png","del":"https://example.com/d"}"#)])
        let result = try await uploader.upload(.file(picture), client: HTTPClient(transport: transport))
        #expect(result.url == "https://example.com/i.png")
        #expect(result.deletionURL == "https://example.com/d")
        let request = transport.requests[0]
        #expect(request.url?.absoluteString == "https://example.com/up?token=abc")
        #expect(request.value(forHTTPHeaderField: "X-Key") == "k")
        #expect(body(request).contains("name=\"title\"\r\n\r\nshot 1.png\r\n"))
        #expect(body(request).contains("name=\"file\"; filename=\"shot 1.png\"\r\nContent-Type: image/png\r\n\r\nPNGDATA"))
        let failing = FakeTransport([HTTPResponse(status: 403, data: Data(#"{"error":"nope"}"#.utf8))])
        await #expect(throws: UploadError("nope", response: #"{"error":"nope"}"#)) {
            try await uploader.upload(.file(picture), client: HTTPClient(transport: failing))
        }
    }

    @Test func jsonBodyEscapesInput() throws {
        var uploader = CustomUploader()
        uploader.requestURL = "https://e.com/{input}"
        uploader.body = .json
        uploader.data = #"{"text":"{input}","name":"{filename}"}"#
        let request = try uploader.request(for: .text("a \"quote\" {filename}\n", Payload(fileName: "t.txt", data: Data())))
        #expect(body(request) == #"{"text":"a \"quote\" {filename}\n","name":"t.txt"}"#)
        #expect(request.url?.absoluteString.hasPrefix("https://e.com/a%20%22quote%22") == true)
    }

    @Test func writesAndMigrates() throws {
        let first = try CustomUploader.read(Data(sample.utf8))
        #expect(try CustomUploader.read(first.write()) == first)
        let old = #"{"Version":"13.0.0","RequestURL":"https://e.com","URL":"https://e.com/$json:id$","Body":"None"}"#
        #expect(try CustomUploader.read(Data(old.utf8)).url == "https://e.com/{json:id}")
        #expect(throws: UploadError.self) { try CustomUploader.read(Data(#"{"RequestURL":"x"}"#.utf8)) }
    }
}

@Suite struct ServiceTests {
    @Test func imgur() async throws {
        var config = UploadersConfig()
        config.imgur.clientID = "cid"
        let (uploads, transport) = service(config, [ok(#"{"success":true,"data":{"id":"abc","link":"https://i.imgur.com/abc.png","deletehash":"del"}}"#)])
        let result = try await uploads.uploadImage(picture, to: .imgur, fileDestination: .dropbox)
        #expect(result.url == "https://i.imgur.com/abc.png")
        #expect(result.thumbnailURL == "https://i.imgur.com/abcm.jpg")
        #expect(result.deletionURL == "https://imgur.com/delete/del")
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Client-ID cid")
    }

    @Test func missingKeysAreExplained() async {
        let (uploads, transport) = service(UploadersConfig(), [])
        await #expect(throws: UploadError.self) { try await uploads.uploadImage(picture, to: .imgur, fileDestination: .dropbox) }
        await #expect(throws: UploadError.self) { try await uploads.uploadFile(picture, to: .dropbox) }
        await #expect(throws: UploadError.self) { try await uploads.uploadFile(picture, to: .custom) }
        #expect(transport.requests.isEmpty)
    }

    @Test func serverErrorsAreReported() async {
        let (uploads, _) = service(UploadersConfig(), [HTTPResponse(status: 500, data: Data("boom".utf8))])
        await #expect(throws: UploadError.self) { try await uploads.uploadFile(picture, to: .uguu) }
    }

    @Test func textServices() async throws {
        var config = UploadersConfig()
        config.pastebinKey = "k"
        config.pastebinRawURL = true
        config.gistToken = "t"
        let (uploads, transport) = service(config, [
            ok("https://pastebin.com/XyZ"), ok(#"{"html_url":"https://gist.github.com/1","files":{}}"#), ok(#"{"key":"qq"}"#)])
        #expect(try await uploads.uploadText("hi", fileName: "a.swift", to: .pastebin, fileDestination: .dropbox).url
                == "https://pastebin.com/raw/XyZ")
        #expect(try await uploads.uploadText("hi", fileName: "a.swift", to: .gist, fileDestination: .dropbox).url
                == "https://gist.github.com/1")
        #expect(try await uploads.uploadText("hi", fileName: "a.swift", to: .hastebin, fileDestination: .dropbox).url
                == "https://hastebin.com/qq.swift")
        #expect(body(transport.requests[2]) == "hi")
    }

    @Test func shorteners() async throws {
        let (uploads, transport) = service(UploadersConfig(), [ok("https://is.gd/abc"), ok("Error: bad"), ok(#"{"short":"zz"}"#)])
        #expect(try await uploads.shorten("https://e.com/?a=1&b=2", with: .isgd) == "https://is.gd/abc")
        #expect(transport.requests[0].url?.absoluteString
                == "https://is.gd/create.php?format=simple&url=https%3A%2F%2Fe.com%2F%3Fa%3D1%26b%3D2")
        await #expect(throws: UploadError.self) { try await uploads.shorten("https://e.com", with: .isgd) }
        #expect(try await uploads.shorten("https://e.com", with: .zeroWidth) == "https://zws.im/zz")
    }

    @Test func sharing() async throws {
        let (uploads, _) = service(UploadersConfig(), [])
        #expect(try await uploads.share("https://a.com/x y", with: .reddit)
                == .open("https://www.reddit.com/submit?url=https%3A%2F%2Fa.com%2Fx%20y"))
    }

    @Test func dropboxRefreshesAndShares() async throws {
        var config = UploadersConfig()
        config.dropbox.clientID = "id"
        config.dropbox.accessToken = "old"
        config.dropbox.refreshToken = "r"
        config.dropbox.expires = 1
        config.dropboxDirectLink = true
        let (uploads, transport) = service(config, [
            ok(#"{"access_token":"new","expires_in":14400}"#), ok(#"{"path_display":"/ShareX/shot 1.png"}"#),
            ok(#"{"url":"https://www.dropbox.com/scl/fi/a/shot.png?rlkey=k&dl=0"}"#)])
        var saved: OAuthAccount?
        uploads.onTokenRefresh = { saved = $1 }
        let result = try await uploads.uploadFile(picture, to: .dropbox)
        #expect(result.url == "https://dl.dropboxusercontent.com/scl/fi/a/shot.png?rlkey=k")
        #expect(saved?.accessToken == "new" && saved?.refreshToken == "r")
        #expect(transport.requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer new")
    }

    @Test func ownCloud() async throws {
        var config = UploadersConfig()
        config.ownCloudHost = "cloud.example.com"
        config.ownCloudUsername = "u"
        config.ownCloudPassword = "p"
        config.ownCloudDirectLink = true
        let (uploads, transport) = service(config, [
            HTTPResponse(status: 201), ok(#"{"ocs":{"meta":{"statuscode":100},"data":{"url":"https://cloud.example.com/s/t"}}}"#)])
        let result = try await uploads.uploadFile(picture, to: .ownCloud)
        #expect(result.url == "https://cloud.example.com/s/t/download")
        #expect(transport.requests[0].httpMethod == "PUT")
        #expect(transport.requests[0].url?.absoluteString == "https://cloud.example.com/remote.php/webdav/shot%201.png")
    }

    @Test func amazonSignatureMatchesPublishedExample() {
        // "GET Object" from Amazon's Signature Version 4 documentation.
        let empty = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        let header = AWSSignature.authorization(
            method: "GET", canonicalURI: "/test.txt", query: "",
            headers: ["Host": "examplebucket.s3.amazonaws.com", "Range": "bytes=0-9", "x-amz-content-sha256": empty,
                      "x-amz-date": "20130524T000000Z"],
            payloadHash: empty, accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
            region: "us-east-1", timeStamp: "20130524T000000Z")
        #expect(header.hasSuffix("Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41"))
        #expect(AWSSignature.region(endpoint: "s3.eu-west-2.amazonaws.com") == "eu-west-2")
        #expect(AWSSignature.region(endpoint: "s3.amazonaws.com") == "us-east-1")
    }

    @Test func amazonUpload() async throws {
        var config = UploadersConfig()
        config.s3AccessKey = "a"
        config.s3SecretKey = "s"
        config.s3Bucket = "bucket"
        config.s3ObjectPrefix = "x"
        let (uploads, transport) = service(config, [ok("")])
        let result = try await uploads.uploadFile(picture, to: .amazonS3)
        #expect(transport.requests[0].url?.absoluteString == "https://bucket.s3.amazonaws.com/x/shot%201.png")
        #expect(transport.requests[0].value(forHTTPHeaderField: "x-amz-acl") == "public-read")
        #expect(result.url == "https://s3.amazonaws.com/bucket/x/shot%201.png")
    }

    @Test func backblazeRetries() async throws {
        var config = UploadersConfig()
        config.b2KeyID = "i"
        config.b2Key = "k"
        config.b2Bucket = "b"
        config.b2UploadPath = "p"
        let upload = ok(#"{"uploadUrl":"https://up.example.com/u","authorizationToken":"ut"}"#)
        let (uploads, transport) = service(config, [
            ok(#"{"apiUrl":"https://api.example.com","downloadUrl":"https://dl.example.com","authorizationToken":"t","allowed":{"bucketId":"bid"}}"#),
            upload, HTTPResponse(status: 503), upload, ok(#"{"fileName":"p/shot 1.png"}"#)])
        let result = try await uploads.uploadFile(picture, to: .backblazeB2)
        #expect(result.url == "https://dl.example.com/file/b/p/shot%201.png")
        #expect(transport.requests.count == 5)
        #expect(transport.requests[4].value(forHTTPHeaderField: "X-Bz-File-Name") == "p/shot%201.png")
    }

    @Test func ftpKeepsPasswordOffTheCommandLine() async throws {
        var account = FTPAccount()
        account.host = "ftp.example.com"
        account.username = "me"
        account.password = "p\"w\\"
        account.subFolderPath = "shots"
        var config = UploadersConfig()
        config.ftpAccounts = [account]
        let runner = FakeRunner()
        let (uploads, _) = service(config, [])
        uploads.runner = runner
        let result = try await uploads.uploadFile(picture, to: .ftp)
        #expect(result.url == "http://example.com/shots/shot%201.png")
        #expect(runner.calls[0].arguments == ["-q", "--config", "-"])
        #expect(runner.calls[0].input.contains(#"user = "me:p\"w\\""#))
        #expect(runner.calls[0].input.contains("url = \"ftp://ftp.example.com:21/shots/shot%201.png\""))
        runner.result = CommandResult(status: 67, error: "denied")
        await #expect(throws: UploadError.self) { try await uploads.uploadFile(picture, to: .ftp) }
        account.host = "-oProxyCommand=x"
        await #expect(throws: UploadError.self) { try await FTPUploader(account: account, runner: runner).upload(picture) }
    }

    @Test func sharedFolder() async throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        var account = SharedFolderAccount()
        account.rootPath = root.path
        account.subFolderPath = "../up"
        account.httpHomePath = "files.example.com"
        account.browserProtocol = .https
        let result = try SharedFolderUploader(account: account).upload(picture)
        #expect(result.url == "https://files.example.com/up/shot%201.png")
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("up/shot 1.png").path))
    }

    @Test func emailRequiresEncryption() async throws {
        var config = UploadersConfig()
        config.emailFrom = "a@example.com"
        config.emailTo = "b@example.com, c@example.com"
        let runner = FakeRunner()
        try await EmailUploader(config: config, runner: runner).send(attachment: picture)
        let input = runner.calls[0].input
        #expect(input.contains("ssl-reqd"))
        #expect(input.components(separatedBy: "mail-rcpt").count == 3)
    }

    @Test func oauth() async throws {
        let url = OAuthProvider.googleDrive.authorizationURL(clientID: "c", redirect: "http://127.0.0.1:5/", state: "s", challenge: "h")
        #expect(url.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A5%2F") && url.contains("code_challenge=h"))
        let transport = FakeTransport([ok(#"{"access_token":"a","refresh_token":"r","expires_in":10}"#)])
        let account = try await OAuthProvider.box.exchange(code: "z", redirect: nil, verifier: nil, account: OAuthAccount(),
                                                           client: HTTPClient(transport: transport), now: Date(timeIntervalSince1970: 100))
        #expect(account.expires == 110 && account.refreshToken == "r")
        #expect(body(transport.requests[0]).contains("grant_type=authorization_code"))
    }

    @Test func webAddressesOnly() {
        #expect(throws: UploadError.self) { try HTTPClient.request("GET", "file:///etc/passwd") }
    }
}

@Suite struct HistoryTests {
    private func file(_ url: URL, age: TimeInterval = 0) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("image".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
    }

    @Test func scanClearAndDelete() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let shots = root.appendingPathComponent("shots"), history = root.appendingPathComponent("history.json")
        try file(shots.appendingPathComponent("2026-10/old.png"), age: 100)
        try file(shots.appendingPathComponent("2026-11/new.jpg"), age: 10)
        try file(shots.appendingPathComponent("notes.txt"))
        let store = HistoryStore(historyURL: history, screenshotsFolder: shots)
        #expect(store.mainItems().map(\.name) == ["new.jpg", "old.png"])
        #expect(store.mainItems(limit: 1).count == 1)

        // Cleared from the main window but still in the history.
        store.removeFromMain([store.items[0].id])
        var reopened = HistoryStore(historyURL: history, screenshotsFolder: shots)
        #expect(reopened.items.count == 2 && reopened.mainItems().map(\.name) == ["old.png"])

        reopened.delete([reopened.items[0].id])
        reopened = HistoryStore(historyURL: history, screenshotsFolder: shots)
        #expect(reopened.items.map(\.name) == ["old.png"])
        #expect(FileManager.default.fileExists(atPath: shots.appendingPathComponent("2026-11/new.jpg").path))

        try FileManager.default.removeItem(at: shots.appendingPathComponent("2026-10/old.png"))
        #expect(reopened.rescan())
        #expect(reopened.mainItems().isEmpty && reopened.items.count == 1)
    }

    @Test func uploadsOutliveFilesAndMemoryItemsDoNot() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = root.appendingPathComponent("history.json"), shots = root.appendingPathComponent("shots")
        let store = HistoryStore(historyURL: history, screenshotsFolder: shots)
        var uploaded = HistoryItem(name: "gone.png")
        uploaded.url = "https://e.com/gone.png"
        store.add(uploaded)
        store.add(HistoryItem(name: "memory.png"))
        var temporary = HistoryItem(name: "unsaved", type: .url)
        temporary.url = "https://e.com"
        temporary.persist = false
        store.add(temporary)
        #expect(store.items.count == 3)
        #expect(HistoryStore(historyURL: history, screenshotsFolder: shots).items.map(\.name) == ["gone.png"])
    }

    @Test func readsTheEarlierFormat() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let history = root.appendingPathComponent("history.json")
        let old = #"{"items":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"a.png","date":1000,"filePath":"/nowhere/a.png"}],"removed":["/x"]}"#
        try Data(old.utf8).write(to: history)
        let store = HistoryStore(historyURL: history, screenshotsFolder: root.appendingPathComponent("none"))
        #expect(store.items.count == 1 && store.items[0].inMainWindow && store.problem == nil)
    }

    @Test func filterAndStats() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        func item(_ name: String, daysAgo: Double, app: String = "", type: HistoryItem.Kind = .image) -> HistoryItem {
            var item = HistoryItem(name: name, date: now.addingTimeInterval(-daysAgo * 86400), type: type)
            item.processName = app
            return item
        }
        let items = [item("a.png", daysAgo: 0, app: "Safari"), item("b.gif", daysAgo: 1, app: "Safari"),
                     item("c.txt", daysAgo: 2, type: .text), item("d.png", daysAgo: 10), item("e.png", daysAgo: 10.01)]
        let stats = HistoryStats.calculate(items, now: now, calendar: calendar)
        #expect(stats.total.images == 3 && stats.total.recordings == 1 && stats.total.others == 1)
        #expect(stats.streak == 3 && stats.longestStreak == 3 && stats.busiestDayCount == 2)
        #expect(stats.past7Days == 3 && stats.previous7Days == 2)
        #expect(stats.apps == [HistoryStats.Entry(name: "Safari", count: 2)])
        #expect(stats.fileTypes.first == HistoryStats.Entry(name: "PNG", count: 3))
        var filter = HistoryFilter()
        filter.text = "safari gif"
        #expect(items.filter(filter.matches).map(\.name) == ["b.gif"])
        filter = HistoryFilter()
        filter.type = .text
        #expect(items.filter(filter.matches).count == 1)
    }
}

@Suite struct EncodingTests {
    @Test func formatsAndAutomaticJPEG() {
        let context = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = context.makeImage()!
        var settings = ImageTaskSettings()
        for format in ImageFileFormat.allCases {
            settings.imageFormat = format
            #expect(ImageEncoder.screenshot(image, settings: settings)?.pathExtension == format.pathExtension)
        }
        settings.imageFormat = .png
        settings.autoUseJPEGSize = 0
        #expect(ImageEncoder.screenshot(image, settings: settings)?.pathExtension == "jpg")
        #expect(ImageEncoder.thumbnail(image, width: 32, height: 0)?.height == 24)
        #expect(ImageEncoder.thumbnail(image, width: 10, height: 10)?.width == 10)
    }

    @Test func uniqueNames() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("a.png")
        try Data().write(to: url)
        #expect(FileNames.unique(url).lastPathComponent == "a (2).png")
    }
}
