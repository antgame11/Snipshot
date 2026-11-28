// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Sends a file, picture, text or address to the chosen destination.

import Foundation

/// What sharing an address means for a service: a page to open, or nothing left to do.
public enum ShareOutcome: Equatable {
    case open(String)
    case done
}

public final class UploadService {
    public var config: UploadersConfig
    public var client: HTTPClient
    public var runner: CommandRunner
    public var prompts = UploaderPrompts()
    /// ShareX's "text format" setting, used by Paste2 and Pastebin.
    public var textFormat = "text"
    /// Overrides the account or custom uploader picked in Destination settings.
    public var ftpOverride: Int?
    public var customOverride: Int?
    /// Called after a sign in is refreshed, so the new token can be saved.
    public var onTokenRefresh: ((OAuthProvider, OAuthAccount) -> Void)?
    /// How long to wait between checks while Streamable processes a video.
    public var pollInterval: Duration = .seconds(1)

    public init(config: UploadersConfig, client: HTTPClient, runner: CommandRunner = ProcessRunner()) {
        self.config = config
        self.client = client
        self.runner = runner
    }

    private enum DataKind { case image, text, file }

    private func need(_ value: String, _ what: String) throws -> String {
        if value.isEmpty { throw UploadError("\(what) is missing. Set it under Destination settings.") }
        return value
    }

    private func token(_ provider: OAuthProvider) async throws -> String {
        let account = config[keyPath: provider.account]
        let fresh = try await provider.refreshed(account, client: client)
        if fresh != account {
            config[keyPath: provider.account] = fresh
            onTokenRefresh?(provider, fresh)
        }
        return fresh.accessToken
    }

    private func bearer(_ token: String) -> [String: String] { ["Authorization": "Bearer \(token)"] }

    private func custom(_ selected: Int, type: String) throws -> CustomUploader {
        let index = customOverride ?? selected
        guard config.customUploaders.indices.contains(index) else {
            throw UploadError("No custom uploader is selected for this destination. Choose one in Custom uploader settings.")
        }
        let uploader = config.customUploaders[index]
        guard uploader.supports(type) else {
            throw UploadError("\(uploader.title) is not set up for this destination type.")
        }
        return uploader
    }

    /// A multipart upload of one file followed by success checking.
    private func post(_ url: String, field: String, payload: Payload, fields: [(String, String)] = [],
                      headers: [String: String] = [:], method: String = "POST") async throws -> HTTPResponse {
        try await client.send(method, url, headers: headers, body: .multipart(fields, files: [(field, payload)])).requireSuccess()
    }

    private func result(_ response: HTTPResponse, url: String?, thumbnail: String? = nil, deletion: String? = nil) throws -> UploadResult {
        guard let url, !url.isEmpty else { throw response.failure("The answer held no link.") }
        var result = UploadResult(url: url, thumbnailURL: thumbnail ?? "", deletionURL: deletion ?? "")
        result.response = response.text
        return result
    }

    private func nameParsedFolder(_ pattern: String) -> String {
        var parser = NameParser(.filePath)
        return parser.parse(pattern.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    // MARK: Images

    public func uploadImage(_ payload: Payload, to destination: ImageDestination, fileDestination: FileDestination) async throws -> UploadResult {
        switch destination {
        case .imgur:
            var fields: [(String, String)] = []
            let headers: [String: String]
            if config.imgurUseAccount {
                headers = bearer(try await token(.imgur))
                if !config.imgurAlbum.isEmpty { fields.append(("album", config.imgurAlbum)) }
            } else {
                headers = ["Authorization": "Client-ID \(try need(config.imgur.clientID, "The Imgur client ID"))"]
            }
            let isVideo = ["mp4", "webm", "mov", "avi", "mkv"].contains((payload.fileName as NSString).pathExtension.lowercased())
            let response = try await post("https://api.imgur.com/3/upload", field: isVideo ? "video" : "image", payload: payload,
                                          fields: fields, headers: headers)
            let data = try response.json()["data"]
            guard let id = data["id"].string else { throw response.failure("Imgur did not accept the upload.") }
            var url = "https://imgur.com/\(id)"
            if config.imgurDirectLink {
                let gifv = data["gifv"].string ?? ""
                url = config.imgurUseGIFV && !gifv.isEmpty ? gifv
                    : (data["link"].string ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
            }
            return try result(response, url: url, thumbnail: "https://i.imgur.com/\(id)\(config.imgurThumbnail.rawValue).jpg",
                              deletion: data["deletehash"].string.map { "https://imgur.com/delete/\($0)" })
        case .chevereto:
            let address = URLText.fixPrefix(try need(config.cheveretoUploadURL, "The Chevereto upload URL"))
            let response = try await post(address, field: "source", payload: payload,
                                          fields: [("key", config.cheveretoAPIKey), ("format", "json")])
            let image = try response.json()["image"]
            return try result(response, url: image[config.cheveretoDirectURL ? "url" : "url_viewer"].string,
                              thumbnail: image["thumb"]["url"].string)
        case .vgyme:
            let fields = config.vgymeUserKey.isEmpty ? [] : [("userkey", config.vgymeUserKey)]
            let response = try await post("https://vgy.me/upload", field: "file", payload: payload, fields: fields)
            let json = try response.json()
            if json["error"].bool == true { throw response.failure("vgy.me did not accept the upload.") }
            return try result(response, url: json["image"].string, deletion: json["delete"].string)
        case .custom:
            return try await custom(config.customImageUploader, type: "ImageUploader")
                .upload(.file(payload), client: client, prompts: prompts)
        case .fileUploader:
            return try await uploadFile(payload, to: fileDestination, kind: .image)
        }
    }

    // MARK: Text

    public func uploadText(_ text: String, fileName: String, to destination: TextDestination,
                           fileDestination: FileDestination) async throws -> UploadResult {
        if text.isEmpty { throw UploadError("There is no text to upload.") }
        let payload = Payload(fileName: fileName, data: Data(text.utf8))
        switch destination {
        case .pastebin:
            var fields = [("api_dev_key", try need(config.pastebinKey, "The Pastebin developer key")), ("api_option", "paste"),
                          ("api_paste_code", text), ("api_paste_name", config.pastebinTitle),
                          ("api_paste_format", config.pastebinSyntax),
                          ("api_paste_private", config.pastebinPrivacy.rawValue),
                          ("api_paste_expire_date", config.pastebinExpiration.rawValue)]
            if !config.pastebinUserKey.isEmpty { fields.append(("api_user_key", config.pastebinUserKey)) }
            let response = try await client.send("POST", "https://pastebin.com/api/api_post.php",
                                                 body: .multipart(fields, files: [])).requireSuccess()
            let answer = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard answer.hasPrefix("http") else { throw UploadError("Pastebin: \(answer)", response: answer) }
            let id = answer.split(separator: "/").last.map(String.init) ?? ""
            return try result(response, url: config.pastebinRawURL ? "https://pastebin.com/raw/\(id)" : answer)
        case .paste2:
            let response = try await client.send("POST", "https://paste2.org/", body: .multipart(
                [("code", text), ("lang", textFormat), ("description", ""), ("parent", "")], files: [])).requireSuccess()
            return try result(response, url: response.url)
        case .pasteEe:
            let key = try need(config.pasteEeKey, "The Paste.ee key")
            let body: [String: Any] = ["encrypted": config.pasteEeEncrypt, "description": "", "expiration": "never",
                                       "sections": [["name": "", "syntax": "autodetect", "contents": text]]]
            let response = try await client.send("POST", "https://api.paste.ee/v1/pastes", headers: ["X-Auth-Token": key],
                                                 body: .json(body)).requireSuccess()
            return try result(response, url: try response.json()["link"].string)
        case .gist:
            let base = config.gistCustomURL.isEmpty ? "https://api.github.com" : config.gistCustomURL
            let body: [String: Any] = ["description": "", "public": config.gistPublic, "files": [fileName: ["content": text]]]
            let response = try await client.send("POST", URLText.combine(base, "gists"),
                                                 headers: ["Authorization": "token \(try need(config.gistToken, "The GitHub token"))"],
                                                 body: .json(body)).requireSuccess()
            let json = try response.json()
            let raw = (json["files"].value as? [String: Any])?.values.first.map { JSON($0)["raw_url"].string } ?? nil
            return try result(response, url: config.gistRawURL ? raw : json["html_url"].string)
        case .hastebin:
            let domain = config.hastebinDomain.isEmpty ? "https://hastebin.com" : config.hastebinDomain
            let response = try await client.send("POST", URLText.combine(domain, "documents"),
                                                 body: .raw(payload.data, contentType: "text/plain; charset=utf-8")).requireSuccess()
            guard let key = try response.json()["key"].string, !key.isEmpty else { throw response.failure("Hastebin returned no key.") }
            var url = URLText.combine(domain, key)
            var syntax = config.hastebinSyntax
            let ext = (fileName as NSString).pathExtension.lowercased()
            if config.hastebinUseFileExtension, !ext.isEmpty, ext != "txt" { syntax = ext }
            if !syntax.isEmpty { url += "." + syntax }
            return try result(response, url: url)
        case .oneTimeSecret:
            var headers: [String: String] = [:]
            if !config.oneTimeSecretUsername.isEmpty, !config.oneTimeSecretKey.isEmpty {
                headers["Authorization"] = HTTPClient.basicAuth(config.oneTimeSecretUsername, config.oneTimeSecretKey)
            }
            let response = try await client.send("POST", "https://onetimesecret.com/api/v1/share", headers: headers,
                                                 body: .multipart([("secret", text)], files: [])).requireSuccess()
            let key = try response.json()["secret_key"].string
            return try result(response, url: key.map { URLText.combine("https://onetimesecret.com/secret/", $0) })
        case .custom:
            return try await custom(config.customTextUploader, type: "TextUploader")
                .upload(.text(text, payload), client: client, prompts: prompts)
        case .fileUploader:
            return try await uploadFile(payload, to: fileDestination, kind: .text)
        }
    }

    // MARK: Files

    public func uploadFile(_ payload: Payload, to destination: FileDestination) async throws -> UploadResult {
        try await uploadFile(payload, to: destination, kind: .file)
    }

    private func uploadFile(_ payload: Payload, to destination: FileDestination, kind: DataKind) async throws -> UploadResult {
        let name = payload.fileName
        switch destination {
        case .dropbox:
            return try await dropbox(payload)
        case .ftp:
            let selected = ftpOverride ?? (kind == .image ? config.ftpImage : kind == .text ? config.ftpText : config.ftpFile)
            guard config.ftpAccounts.indices.contains(selected) else {
                throw UploadError("No FTP account is selected. Add one under Destination settings.")
            }
            return try await FTPUploader(account: config.ftpAccounts[selected], runner: runner).upload(payload)
        case .oneDrive:
            return try await oneDrive(payload)
        case .googleDrive:
            return try await googleDrive(payload)
        case .puush:
            let response = try await post("https://puush.me/api/up", field: "f", payload: payload,
                                          fields: [("k", try need(config.puushKey, "The puush API key")), ("z", HTTPClient.userAgent)])
            let values = response.text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard values.count > 1, let status = Int(values[0]), status >= 0 else {
                throw response.failure("puush did not accept the upload.")
            }
            return try result(response, url: values[1])
        case .box:
            return try await box(payload)
        case .amazonS3:
            return try await amazonS3(payload)
        case .azureStorage:
            return try await azure(payload)
        case .backblazeB2:
            return try await backblaze(payload)
        case .ownCloud:
            return try await ownCloud(payload)
        case .immich:
            return try await immich(payload)
        case .pushbullet:
            return try await pushbullet(payload)
        case .lambda:
            let response = try await post("https://lbda.net/api/upload", field: "file", payload: payload,
                                          fields: [("api_key", try need(config.lambdaKey, "The Lambda API key"))], method: "PUT")
            let url = try response.json()["url"].string
            return try result(response, url: url.map { config.lambdaURL + $0 })
        case .imgFish:
            let headers = config.imgFishKey.isEmpty ? [:] : ["x-api-key": config.imgFishKey]
            let response = try await post("https://img.fish/up", field: "file", payload: payload, headers: headers)
            let json = try response.json()
            if let error = json["error"].string, !error.isEmpty { throw UploadError("img.fish: \(error)", response: response.text) }
            return try result(response, url: json["link"].string, deletion: json["destroy"].string)
        case .pomf:
            let response = try await post(URLText.fixPrefix(try need(config.pomfUploadURL, "The Pomf upload URL")),
                                          field: "files[]", payload: payload)
            let json = try response.json()
            guard json["success"].bool == true, var url = json["files"][0]["url"].string else {
                throw response.failure("The Pomf server did not accept the upload.")
            }
            if !url.contains("://"), !config.pomfResultURL.isEmpty {
                url = URLText.combine(URLText.fixPrefix(config.pomfResultURL), url)
            }
            return try result(response, url: url)
        case .uguu:
            let response = try await post("https://uguu.se/upload.php?output=text", field: "files[]", payload: payload)
            return try result(response, url: response.text.trimmingCharacters(in: .whitespacesAndNewlines))
        case .seafile:
            return try await seafile(payload)
        case .streamable:
            return try await streamable(payload)
        case .sul:
            let key = try need(config.sulKey, "The s-ul API key")
            let response = try await post("https://s-ul.eu/api/v1/upload", field: "file", payload: payload,
                                          fields: [("wizard", "true"), ("key", key), ("client", "sharex-native")])
            let json = try response.json()
            guard let scheme = json["protocol"].string, !scheme.isEmpty, let domain = json["domain"].string,
                  let file = json["filename"].string else {
                throw UploadError("s-ul: \(json["error"].string ?? "invalid answer")", response: response.text)
            }
            return try result(response, url: scheme + domain + "/" + file + (json["extension"].string ?? ""),
                              deletion: "https://s-ul.eu/delete.php?key=\(key)&file=\(file)")
        case .lobFile:
            let response = try await post("https://lobfile.com/api/v3/upload", field: "file", payload: payload,
                                          fields: [("api_key", try need(config.lobFileKey, "The LobFile API key"))])
            let json = try response.json()
            guard json["success"].bool == true else {
                throw UploadError("LobFile: \(json["error"].string ?? "upload failed")", response: response.text)
            }
            return try result(response, url: json["url"].string)
        case .transfersh:
            let response = try await post("https://transfer.sh", field: "file", payload: payload)
            return try result(response, url: response.text.trimmingCharacters(in: .whitespacesAndNewlines))
        case .plik:
            return try await plik(payload)
        case .sharedFolder:
            let selected = kind == .image ? config.sharedFolderImage : kind == .text ? config.sharedFolderText : config.sharedFolderFile
            guard config.sharedFolders.indices.contains(selected) else {
                throw UploadError("No shared folder is selected. Add one under Destination settings.")
            }
            return try SharedFolderUploader(account: config.sharedFolders[selected]).upload(payload)
        case .email:
            try await EmailUploader(config: config, runner: runner).send(attachment: payload)
            var done = UploadResult()
            done.isURLExpected = false
            return done
        case .custom:
            _ = name
            return try await custom(config.customFileUploader, type: "FileUploader")
                .upload(.file(payload), client: client, prompts: prompts)
        }
    }

    private func dropbox(_ payload: Payload) async throws -> UploadResult {
        if payload.data.count > 150_000_000 { throw UploadError("Dropbox takes files up to 150 MB here.") }
        let access = try await token(.dropbox)
        let folder = nameParsedFolder(config.dropboxUploadPath)
        let path = "/" + URLText.combine(folder, payload.fileName)
        // Dropbox-API-Arg and the arg parameter carry the same JSON; ShareX uses the parameter.
        let argument = try JSONSerialization.data(withJSONObject: ["path": path, "mode": "overwrite", "autorename": false, "mute": true],
                                                  options: [.sortedKeys, .withoutEscapingSlashes])
        let response = try await client.send("POST", "https://content.dropboxapi.com/2/files/upload",
                                             query: [("arg", String(data: argument, encoding: .utf8)!)], headers: bearer(access),
                                             body: .raw(payload.data, contentType: "application/octet-stream")).requireSuccess()
        let stored = try response.json()["path_display"].string ?? path
        guard config.dropboxShareLink else {
            var done = UploadResult()
            done.isURLExpected = false
            return done
        }
        var link = try await client.send("POST", "https://api.dropboxapi.com/2/sharing/create_shared_link_with_settings",
                                         headers: bearer(access),
                                         body: .json(["path": stored, "settings": ["requested_visibility": "public"]]))
        var url: String?
        if link.isSuccess {
            url = try link.json()["url"].string
        } else if link.text.contains("shared_link_already_exists") {
            link = try await client.send("POST", "https://api.dropboxapi.com/2/sharing/list_shared_links", headers: bearer(access),
                                         body: .json(["path": stored, "direct_only": true])).requireSuccess()
            url = try link.json()["links"][0]["url"].string
        } else {
            try link.requireSuccess()
        }
        if config.dropboxDirectLink, let address = url, var parts = URLComponents(string: address) {
            parts.host = "dl.dropboxusercontent.com"
            parts.queryItems = parts.queryItems?.filter { $0.name != "dl" }
            url = parts.string
        }
        return try result(link, url: url)
    }

    private func googleDrive(_ payload: Payload) async throws -> UploadResult {
        let access = try await token(.googleDrive)
        var metadata: [String: Any] = ["name": payload.fileName]
        if !config.googleDriveFolderID.isEmpty { metadata["parents"] = [config.googleDriveFolderID] }
        let boundary = "sharex-\(UUID().uuidString)"
        var body = Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
        body.append(try JSONSerialization.data(withJSONObject: metadata, options: .sortedKeys))
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: \(payload.mimeType)\r\n\r\n".utf8))
        body.append(payload.data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let response = try await client.send(
            "POST", "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,webViewLink,webContentLink&supportsAllDrives=true",
            headers: bearer(access), body: .raw(body, contentType: "multipart/related; boundary=\(boundary)")).requireSuccess()
        let file = try response.json()
        guard let id = file["id"].string else { throw response.failure("Google Drive returned no file.") }
        if config.googleDrivePublic {
            try await client.send("POST", "https://www.googleapis.com/drive/v3/files/\(URLText.encode(id))/permissions?supportsAllDrives=true",
                                  headers: bearer(access),
                                  body: .json(["role": "reader", "type": "anyone", "allowFileDiscovery": "False"])).requireSuccess()
        }
        var url = file["webViewLink"].string
        if config.googleDriveDirectLink, let content = file["webContentLink"].string, var parts = URLComponents(string: content) {
            parts.queryItems = parts.queryItems?.filter { $0.name != "export" }
            url = parts.string
        }
        return try result(response, url: url)
    }

    private func oneDrive(_ payload: Payload) async throws -> UploadResult {
        let access = try await token(.oneDrive)
        let folder = config.oneDriveFolderID.isEmpty ? "me/drive/root" : "me/drive/items/\(URLText.encode(config.oneDriveFolderID))"
        let session = try await client.send(
            "POST", "https://graph.microsoft.com/v1.0/\(folder):/\(URLText.encode(payload.fileName)):/createUploadSession",
            headers: bearer(access), body: .json(["item": ["@microsoft.graph.conflictBehavior": "replace"]])).requireSuccess()
        guard let uploadURL = try session.json()["uploadUrl"].string else { throw session.failure("OneDrive gave no upload address.") }
        if payload.data.isEmpty { throw UploadError("OneDrive does not take empty files.") }
        // Segments are a multiple of 320 KiB, as OneDrive requires.
        let segment = 320 * 1024 * 32
        var position = 0
        var response = session
        while position < payload.data.count {
            let end = min(position + segment, payload.data.count)
            let part = payload.data.subdata(in: payload.data.startIndex + position..<payload.data.startIndex + end)
            response = try await client.send("PUT", uploadURL,
                                             headers: ["Content-Range": "bytes \(position)-\(end - 1)/\(payload.data.count)"],
                                             body: .raw(part, contentType: "application/octet-stream"))
            if !response.isSuccess {
                _ = try? await client.send("DELETE", uploadURL)
                try response.requireSuccess()
            }
            position = end
        }
        let info = try response.json()
        guard config.oneDriveShareLink else { return try result(response, url: info["webUrl"].string) }
        guard let id = info["id"].string else { throw response.failure("OneDrive returned no file.") }
        let link = try await client.send("POST", "https://graph.microsoft.com/v1.0/me/drive/items/\(URLText.encode(id))/createLink",
                                         headers: bearer(access),
                                         body: .json(["type": config.oneDriveDirectLink ? "embed" : "view", "scope": "anonymous"]))
            .requireSuccess()
        return try result(link, url: try link.json()["link"]["webUrl"].string)
    }

    private func box(_ payload: Payload) async throws -> UploadResult {
        let access = try await token(.box)
        let response = try await post("https://upload.box.com/api/2.0/files/content", field: "filename", payload: payload,
                                      fields: [("parent_id", config.boxFolderID.isEmpty ? "0" : config.boxFolderID)],
                                      headers: bearer(access))
        let entry = try response.json()["entries"][0]
        guard let id = entry["id"].string else { throw response.failure("Box returned no file.") }
        guard config.boxShare else {
            return try result(response, url: "https://app.box.com/files/0/f/\(entry["parent"]["id"].string ?? "0")/1/f_\(id)")
        }
        let link = try await client.send("PUT", "https://api.box.com/2.0/files/\(URLText.encode(id))", headers: bearer(access),
                                         body: .json(["shared_link": ["access": config.boxAccess.rawValue]])).requireSuccess()
        return try result(link, url: try link.json()["shared_link"]["url"].string)
    }

    private func pushbullet(_ payload: Payload) async throws -> UploadResult {
        let headers = ["Authorization": HTTPClient.basicAuth(try need(config.pushbulletKey, "The Pushbullet access token"), "")]
        let request = try await client.send("POST", "https://api.pushbullet.com/v2/upload-request", headers: headers,
                                            body: .multipart([("file_name", payload.fileName)], files: [])).requireSuccess()
        let info = try request.json()
        let data = info["data"]
        guard let uploadURL = info["upload_url"].string, let fileURL = info["file_url"].string else {
            throw request.failure("Pushbullet gave no upload address.")
        }
        let fields = [("awsaccesskeyid", "awsaccesskeyid"), ("acl", "acl"), ("key", "key"), ("signature", "signature"),
                      ("policy", "policy"), ("content-type", "content-type")].compactMap { name, key in
            data[key].string.map { (name, $0) }
        }
        _ = try await post(uploadURL, field: "file", payload: payload, fields: fields)
        var push = [("file_name", payload.fileName), ("type", "file"), ("file_url", fileURL), ("body", "Sent via Snipshot"),
                    ("file_type", info["file_type"].string ?? payload.mimeType)]
        if !config.pushbulletDevice.isEmpty { push.append(("device_iden", config.pushbulletDevice)) }
        let sent = try await client.send("POST", "https://api.pushbullet.com/v2/pushes", headers: headers,
                                         body: .multipart(push, files: [])).requireSuccess()
        return try result(sent, url: try sent.json()["iden"].string.map { "https://www.pushbullet.com/pushes?push_iden=\($0)" })
    }

    private func ownCloud(_ payload: Payload) async throws -> UploadResult {
        let host = URLText.fixPrefix(try need(config.ownCloudHost, "The ownCloud host"))
        let headers = ["Authorization": HTTPClient.basicAuth(try need(config.ownCloudUsername, "The ownCloud user name"),
                                                            try need(config.ownCloudPassword, "The ownCloud password")),
                       "OCS-APIREQUEST": "true"]
        let folder = config.ownCloudPath.isEmpty ? "/" : config.ownCloudPath
        let path = URLText.combine(folder, payload.fileName)
        let url = URLText.combine(host, "remote.php/webdav", URLText.encodePath(folder), URLText.encode(payload.fileName))
        let response = try await client.send("PUT", url, headers: headers,
                                             body: .raw(payload.data, contentType: payload.mimeType)).requireSuccess()
        guard config.ownCloudCreateShare else {
            var done = UploadResult()
            done.isURLExpected = false
            return done
        }
        var fields = [("path", path), ("shareType", "3"), ("permissions", "1")]
        if config.ownCloudExpiryDays > 0, let date = Calendar(identifier: .gregorian)
            .date(byAdding: .day, value: config.ownCloudExpiryDays, to: Date()) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-M-d"
            fields.append(("expireDate", formatter.string(from: date)))
        }
        _ = response
        let share = try await client.send("POST", URLText.combine(host, "ocs/v1.php/apps/files_sharing/api/v1/shares?format=json"),
                                          headers: headers, body: .multipart(fields, files: [])).requireSuccess()
        let ocs = try share.json()["ocs"]
        guard ocs["meta"]["statuscode"].int == 100, var link = ocs["data"]["url"].string else {
            throw UploadError("ownCloud sharing failed: \(ocs["meta"]["message"].string ?? "unknown error")", response: share.text)
        }
        let isImage = ["jpg", "jpeg", "png", "gif", "bmp", "tif", "tiff", "webp"].contains((path as NSString).pathExtension.lowercased())
        if config.ownCloudPreviewLinks && isImage {
            link += "/preview"
        } else if config.ownCloudDirectLink {
            link += config.ownCloud81Compatibility ? "/download" : "&download"
            if config.ownCloudAppendFileName { link = URLText.combine(link, URLText.encode(payload.fileName)) }
        }
        return try result(share, url: link)
    }

    private func immich(_ payload: Payload) async throws -> UploadResult {
        var address = try need(config.immichURL, "The Immich server address")
        while address.hasSuffix("/") { address.removeLast() }
        address = URLText.fixPrefix(address)
        var web = address
        if web.lowercased().hasSuffix("/api/assets") { web = String(web.dropLast(11)) }
        else if web.lowercased().hasSuffix("/api") { web = String(web.dropLast(4)) }
        let headers = ["Accept": "application/json", "x-api-key": try need(config.immichKey, "The Immich API key")]
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = formatter.string(from: Date())
        let fields = [("deviceAssetId", "Snipshot-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())"),
                      ("deviceId", "Snipshot"), ("fileCreatedAt", now), ("fileModifiedAt", now), ("isFavorite", "false"),
                      ("filename", payload.fileName)]
        let response = try await post(URLText.combine(web, "api", "assets"), field: "assetData", payload: payload,
                                      fields: fields, headers: headers)
        guard let id = try response.json()["id"].string, !id.isEmpty else { throw response.failure("Immich returned no asset.") }
        guard config.immichShareLink else { return try result(response, url: URLText.combine(web, "photos", id)) }
        let link = try await client.send("POST", URLText.combine(web, "api", "shared-links"), headers: headers, body: .json([
            "type": "INDIVIDUAL", "assetIds": [id], "allowUpload": false, "allowDownload": true,
            "showMetadata": config.immichShowMetadata
        ] as [String: Any])).requireSuccess()
        return try result(link, url: try link.json()["key"].string.map { URLText.combine(web, "share", $0) })
    }

    private func seafile(_ payload: Payload) async throws -> UploadResult {
        let api = URLText.fixPrefix(try need(config.seafileURL, "The Seafile API address"))
        let headers = ["Authorization": "Token \(try need(config.seafileToken, "The Seafile token"))"]
        let repository = try need(config.seafileRepository, "The Seafile library ID")
        var path = config.seafilePath.isEmpty ? "/" : config.seafilePath
        if !path.hasSuffix("/") { path += "/" }
        let link = try await client.send("GET", URLText.combine(api, "repos/\(repository)/upload-link/?format=json"),
                                         headers: headers).requireSuccess()
        let target = link.text.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n\r"))
        let response = try await post(target, field: "file", payload: payload,
                                      fields: [("filename", payload.fileName), ("parent_dir", path)], headers: headers)
        guard config.seafileCreateShare && !config.seafileEncryptedLibrary else {
            var done = UploadResult()
            done.isURLExpected = false
            return done
        }
        _ = response
        var fields = [("p", path + payload.fileName), ("share_type", "download")]
        if !config.seafileSharePassword.isEmpty { fields.append(("password", config.seafileSharePassword)) }
        if config.seafileExpiryDays > 0 { fields.append(("expire", String(config.seafileExpiryDays))) }
        let share = try await client.send("PUT", URLText.combine(api, "repos", repository, "file/shared-link/"),
                                          headers: headers, body: .form(fields)).requireSuccess()
        var url = share.header("Location")
        if config.seafileRawURL, let address = url, var parts = URLComponents(string: address) {
            parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "raw" } + [URLQueryItem(name: "raw", value: "1")]
            url = parts.string
        }
        return try result(share, url: url)
    }

    private func streamable(_ payload: Payload) async throws -> UploadResult {
        var headers: [String: String] = [:]
        if !config.streamableEmail.isEmpty, !config.streamablePassword.isEmpty {
            headers["Authorization"] = HTTPClient.basicAuth(config.streamableEmail, config.streamablePassword)
        }
        let response = try await post("https://api.streamable.com/upload", field: "file", payload: payload, headers: headers)
        guard let code = try response.json()["shortcode"].string, !code.isEmpty else {
            throw response.failure("Streamable did not accept the video.")
        }
        // Wait, for up to ten minutes, until the video has been processed.
        for _ in 0..<600 {
            let status = try await client.send("GET", "https://api.streamable.com/videos/\(URLText.encode(code))").requireSuccess()
            let json = try status.json()
            guard let state = json["status"].int else { throw status.failure("Streamable gave no status.") }
            if state > 2 { throw status.failure("Streamable could not process the video.") }
            if state == 2 {
                let direct = json["files"]["mp4"]["url"].string
                var url = (config.streamableDirectURL ? direct : nil) ?? json["url"].string ?? ""
                if url.hasPrefix("//") { url = "https:" + url }
                return try result(status, url: URLText.fixPrefix(url))
            }
            try await Task.sleep(for: pollInterval)
        }
        throw UploadError("Streamable took too long to process the video.")
    }

    private func plik(_ payload: Payload) async throws -> UploadResult {
        var base = URLText.fixPrefix(try need(config.plikURL, "The Plik server address"))
        while base.hasSuffix("/") { base.removeLast() }
        var headers = config.plikKey.isEmpty ? [:] : ["X-PlikToken": config.plikKey]
        let metadata: [String: Any] = [
            "files": ["0": ["fileName": payload.fileName, "fileType": payload.mimeType, "fileSize": payload.data.count]],
            "removable": config.plikRemovable, "oneShot": config.plikOneShot,
            "ttl": config.plikHours > 0 ? Int(config.plikHours * 3600) : -1
        ]
        let created = try await client.send("POST", base + "/upload", headers: headers, body: .json(metadata)).requireSuccess()
        let json = try created.json()
        guard let id = json["id"].string, let token = json["uploadToken"].string,
              let file = (json["files"].value as? [String: Any])?.values.first.map({ JSON($0) }), let fileID = file["id"].string else {
            throw created.failure("Plik did not create the upload.")
        }
        headers["x-uploadtoken"] = token
        let sent = try await post("\(base)/file/\(id)/\(fileID)/\(URLText.encode(payload.fileName))", field: "file",
                                  payload: payload, headers: headers)
        return try result(sent, url: "\(base)/file/\(id)/\(fileID)/\(URLText.encode(file["fileName"].string ?? payload.fileName))")
    }

    // MARK: URL shorteners

    public func shorten(_ url: String, with destination: URLShortenerDestination) async throws -> String {
        if url.isEmpty { throw UploadError("There is no address to shorten.") }
        func text(_ response: HTTPResponse) throws -> String {
            let answer = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard answer.hasPrefix("http") else { throw UploadError("The shortener answered: \(answer.prefix(300))", response: answer) }
            return answer
        }
        func field(_ response: HTTPResponse, _ name: String) throws -> String {
            guard let value = try response.json()[name].string, !value.isEmpty else {
                throw response.failure("The shortener returned no address.")
            }
            return value
        }
        switch destination {
        case .bitly:
            var body = ["long_url": url]
            if !config.bitlyDomain.isEmpty { body["domain"] = config.bitlyDomain }
            let response = try await client.send("POST", "https://api-ssl.bitly.com/v4/shorten",
                                                 headers: bearer(try need(config.bitlyToken, "The bit.ly access token")),
                                                 body: .json(body)).requireSuccess()
            return try field(response, "link")
        case .isgd, .vgd:
            let api = destination == .isgd ? "https://is.gd/create.php" : "https://v.gd/create.php"
            return try text(await client.send("GET", api, query: [("format", "simple"), ("url", url)]).requireSuccess())
        case .tinyurl:
            return try text(await client.send("GET", "https://tinyurl.com/api-create.php", query: [("url", url)]).requireSuccess())
        case .yourls:
            var fields: [(String, String)] = []
            if !config.yourlsSignature.isEmpty {
                fields.append(("signature", config.yourlsSignature))
            } else if !config.yourlsUsername.isEmpty, !config.yourlsPassword.isEmpty {
                fields += [("username", config.yourlsUsername), ("password", config.yourlsPassword)]
            }
            fields += [("action", "shorturl"), ("url", url), ("format", "simple")]
            return try text(await client.send("POST", URLText.fixPrefix(try need(config.yourlsURL, "The YOURLS API address")),
                                              body: .multipart(fields, files: [])).requireSuccess())
        case .qrnet:
            return try field(await client.send("GET", "http://qr.net/api/short", query: [("longurl", url)]).requireSuccess(), "url")
        case .polr:
            var query: [(String, String)] = []
            if !config.polrKey.isEmpty { query.append((config.polrUseAPIv1 ? "apikey" : "key", config.polrKey)) }
            if config.polrUseAPIv1 { query.append(("action", "shorten")) }
            query.append(("url", url))
            if config.polrSecret && !config.polrUseAPIv1 { query.append(("is_secret", "true")) }
            return try text(await client.send("GET", URLText.fixPrefix(try need(config.polrHost, "The Polr address")),
                                              query: query).requireSuccess())
        case .kutt:
            var body: [String: Any] = ["target": url, "reuse": config.kuttReuse]
            if !config.kuttPassword.isEmpty { body["password"] = config.kuttPassword }
            if !config.kuttDomain.isEmpty { body["domain"] = config.kuttDomain }
            let host = config.kuttHost.isEmpty ? "https://kutt.it" : config.kuttHost
            let response = try await client.send("POST", URLText.combine(host, "api/v2/links"),
                                                 headers: ["X-API-KEY": try need(config.kuttKey, "The Kutt API key")],
                                                 body: .json(body)).requireSuccess()
            return try field(response, "link")
        case .zeroWidth:
            let api = config.zeroWidthURL.isEmpty ? "https://api.zws.im" : config.zeroWidthURL
            let headers = config.zeroWidthToken.isEmpty ? [:] : bearer(config.zeroWidthToken)
            let response = try await client.send("POST", api, headers: headers, body: .json(["url": url])).requireSuccess()
            let json = try response.json()
            if let full = json["url"].string, !full.isEmpty { return full }
            return URLText.combine("https://zws.im", try field(response, "short"))
        case .custom:
            let uploader = try custom(config.customURLShortener, type: "URLShortener")
            let result = try await uploader.upload(.address(url), client: client, prompts: prompts)
            if result.url.isEmpty { throw UploadError("The custom shortener returned no address.", response: result.response) }
            return result.url
        }
    }

    // MARK: URL sharing

    public func share(_ url: String, with destination: SharingDestination) async throws -> ShareOutcome {
        if url.isEmpty { throw UploadError("There is no address to share.") }
        let formats: [SharingDestination: String] = [
            .facebook: "https://www.facebook.com/sharer/sharer.php?u={0}",
            .reddit: "https://www.reddit.com/submit?url={0}",
            .pinterest: "https://pinterest.com/pin/create/button/?url={0}&media={0}",
            .tumblr: "https://www.tumblr.com/share?v=3&u={0}",
            .linkedIn: "https://www.linkedin.com/shareArticle?url={0}",
            .vk: "https://vk.com/share.php?url={0}",
            .googleLens: "https://lens.google.com/uploadbyurl?url={0}",
            .bingVisualSearch: "https://www.bing.com/images/search?view=detailv2&iss=sbi&q=imgurl:{0}"
        ]
        if let format = formats[destination] {
            return .open(format.replacingOccurrences(of: "{0}", with: URLText.encode(url)))
        }
        switch destination {
        case .email:
            return .open("mailto:\(URLText.encode(config.emailTo))?body=\(URLText.encode(url))")
        case .pushbullet:
            var fields = [("type", "link"), ("title", "Snipshot: URL share"), ("url", url), ("body", url)]
            if !config.pushbulletDevice.isEmpty { fields.append(("device_iden", config.pushbulletDevice)) }
            try await client.send("POST", "https://api.pushbullet.com/v2/pushes",
                                  headers: ["Authorization": HTTPClient.basicAuth(
                                    try need(config.pushbulletKey, "The Pushbullet access token"), "")],
                                  body: .multipart(fields, files: [])).requireSuccess()
            return .done
        default:
            let uploader = try custom(config.customURLSharer, type: "URLSharingService")
            let result = try await uploader.upload(.address(url), client: client, prompts: prompts)
            return result.url.hasPrefix("http") ? .open(result.url) : .done
        }
    }
}
