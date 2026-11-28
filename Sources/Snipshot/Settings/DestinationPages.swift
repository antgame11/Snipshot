// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's destination settings window: one page of account settings per service.

import AppKit
import SnipshotCore

@MainActor
final class DestinationPages {
    private unowned let app: AppDelegate
    private var model: AppModel { app.model }
    weak var window: SettingsWindow?
    private var selectedFTP = 0
    private var selectedFolder = 0
    private var pastedCode = ""
    private var testResult = ""

    init(app: AppDelegate) { self.app = app }

    private var uploads: Property<UploadersConfig> {
        let model = app.model
        return Property(get: { model.uploads }, set: { model.uploads = $0 })
    }

    private func text(_ label: String, _ path: WritableKeyPath<UploadersConfig, String>, placeholder: String = "") -> FormControl {
        uploads.at(path).input(label, placeholder: placeholder)
    }

    private func secret(_ label: String, _ path: WritableKeyPath<UploadersConfig, String>) -> FormControl {
        uploads.at(path).input(label, secure: true)
    }

    private func check(_ title: String, _ path: WritableKeyPath<UploadersConfig, Bool>) -> FormControl {
        uploads.at(path).check(title)
    }

    private func oauth(_ provider: OAuthProvider, help: String) -> FormControl {
        let account = uploads.at(provider.account)
        let signIn = app.signIn
        var controls: [FormControl] = [
            Hint(help),
            account.at(\.clientID).input("Client ID:"),
            account.at(\.clientSecret).input("Client secret:", secure: true),
            Buttons([
                Buttons.Button("Connect...", enabled: { !account.get().clientID.isEmpty }) { signIn.connect(provider) },
                Buttons.Button("Disconnect", enabled: { account.get().isConnected }) { signIn.disconnect(provider) }
            ])
        ]
        if !provider.usesLocalRedirect {
            controls.append(Row("Code from the browser:", Input(get: { [unowned self] in pastedCode },
                                                                set: { [unowned self] in pastedCode = $0 })))
            controls.append(Buttons("Complete sign in") { [unowned self] in
                signIn.finish(provider, code: pastedCode)
                pastedCode = ""
            })
        }
        controls.append(Hint(signIn.status[provider] ?? (account.get().isConnected ? "Connected." : "Not connected.")))
        return Card("\(provider.title) account", controls)
    }

    func pages() -> [SettingsPage] {
        var pages: [SettingsPage] = []
        func group(_ id: String, _ title: String, _ icon: String, _ note: String) {
            pages.append(SettingsPage(id: id, title: title, icon: icon) { [Hint(note, size: 13)] })
        }
        func page(_ id: String, _ title: String, _ build: @escaping (DestinationPages) -> [FormControl]) {
            pages.append(SettingsPage(id: id, title: title, icon: "destinations", depth: 1) { [unowned self] in build(self) })
        }

        group("image", "Image uploaders", "image", "Choose a service on the left. vgy.me works without an account.")
        page("imgur", "Imgur") { p in [
            p.oauth(.imgur, help: "Register an application at api.imgur.com/oauth2/addclient. Anonymous uploads need only its client ID."),
            Card("Imgur", [
                p.check("Upload to my account instead of anonymously", \.imgurUseAccount),
                p.text("Album ID:", \.imgurAlbum).enabled { p.model.uploads.imgurUseAccount },
                p.check("Use direct link", \.imgurDirectLink), p.check("Use GIFV links", \.imgurUseGIFV),
                p.uploads.at(\.imgurThumbnail).combo("Thumbnail type:")
            ])
        ] }
        page("chevereto", "Chevereto") { p in [Card("Chevereto", [
            p.text("Upload URL:", \.cheveretoUploadURL, placeholder: "https://example.com/api/1/upload"),
            p.secret("API key:", \.cheveretoAPIKey), p.check("Use direct link", \.cheveretoDirectURL)
        ])] }
        page("vgyme", "vgy.me") { p in [Card("vgy.me", [p.secret("User key (optional):", \.vgymeUserKey)])] }

        group("text", "Text uploaders", "file-text", "Paste2 needs no settings.")
        page("pastebin", "Pastebin") { p in [Card("Pastebin", [
            p.secret("Developer API key:", \.pastebinKey), p.secret("User key (optional):", \.pastebinUserKey),
            p.text("Paste title:", \.pastebinTitle), p.uploads.at(\.pastebinPrivacy).combo("Exposure:"),
            p.uploads.at(\.pastebinExpiration).combo("Expiration:"), p.text("Syntax:", \.pastebinSyntax),
            p.check("Use raw URL", \.pastebinRawURL)
        ])] }
        page("pasteee", "Paste.ee") { p in [Card("Paste.ee", [p.secret("Application key:", \.pasteEeKey),
                                                              p.check("Encrypt paste", \.pasteEeEncrypt)])] }
        page("gist", "GitHub Gist") { p in [Card("GitHub Gist", [
            Hint("Create a personal access token with the \"gist\" scope on GitHub."),
            p.secret("Access token:", \.gistToken), p.check("Public gist", \.gistPublic), p.check("Use raw URL", \.gistRawURL),
            p.text("Custom API URL:", \.gistCustomURL, placeholder: "https://api.github.com")
        ])] }
        page("hastebin", "Hastebin") { p in [Card("Hastebin", [
            p.text("Server:", \.hastebinDomain), p.text("Syntax highlighting:", \.hastebinSyntax),
            p.check("Use file extension for highlighting", \.hastebinUseFileExtension)
        ])] }
        page("onetimesecret", "OneTimeSecret") { p in [Card("OneTimeSecret", [
            p.text("User name (optional):", \.oneTimeSecretUsername), p.secret("API key (optional):", \.oneTimeSecretKey)
        ])] }

        group("file", "File uploaders", "file-upload", "Uguu and transfer.sh need no settings.")
        page("dropbox", "Dropbox") { p in [
            p.oauth(.dropbox, help: "Create an app at dropbox.com/developers/apps with files.content.write and sharing.write access."),
            Card("Dropbox", [p.text("Upload path:", \.dropboxUploadPath), p.check("Create shareable link", \.dropboxShareLink),
                             p.check("Use direct link", \.dropboxDirectLink)])
        ] }
        page("ftp", "FTP") { p in p.ftp() }
        page("onedrive", "OneDrive") { p in [
            p.oauth(.oneDrive, help: "Register an app in Microsoft Entra with the redirect URI http://localhost (mobile and desktop platform)."),
            Card("OneDrive", [p.text("Folder ID (empty for the root):", \.oneDriveFolderID),
                              p.check("Create shareable link", \.oneDriveShareLink), p.check("Use direct link", \.oneDriveDirectLink)])
        ] }
        page("googledrive", "Google Drive") { p in [
            p.oauth(.googleDrive, help: "In Google Cloud, enable the Drive API and create an OAuth client of type Desktop app."),
            Card("Google Drive", [p.check("Make files public", \.googleDrivePublic), p.check("Use direct link", \.googleDriveDirectLink),
                                  p.text("Folder ID (optional):", \.googleDriveFolderID)])
        ] }
        page("puush", "puush") { p in [Card("puush", [p.secret("API key:", \.puushKey)])] }
        page("box", "Box") { p in [
            p.oauth(.box, help: "Create a Box app using user authentication, with the redirect URI http://127.0.0.1."),
            Card("Box", [p.text("Folder ID:", \.boxFolderID), p.check("Create shared link", \.boxShare),
                         p.uploads.at(\.boxAccess).combo("Access level:")])
        ] }
        page("s3", "Amazon S3") { p in [Card("Amazon S3 and compatible storage", [
            p.text("Access key ID:", \.s3AccessKey), p.secret("Secret access key:", \.s3SecretKey), p.text("Endpoint:", \.s3Endpoint),
            p.text("Region (optional):", \.s3Region), p.text("Bucket:", \.s3Bucket), p.text("Upload path:", \.s3ObjectPrefix),
            p.check("Use path style requests", \.s3UsePathStyle), p.check("Use custom domain", \.s3UseCustomDomain),
            p.text("Custom domain:", \.s3CustomDomain).enabled { p.model.uploads.s3UseCustomDomain },
            Row("Storage class:", Combo(options: { ["STANDARD", "STANDARD_IA", "ONEZONE_IA", "INTELLIGENT_TIERING", "REDUCED_REDUNDANCY"]
                .map { ($0, $0) } }, get: { p.model.uploads.s3StorageClass }, set: { p.model.uploads.s3StorageClass = $0 })),
            p.check("Set public-read ACL", \.s3PublicACL), p.check("Sign the file contents", \.s3SignedPayload)
        ])] }
        page("azure", "Azure Storage") { p in [Card("Azure Storage", [
            p.text("Account name:", \.azureAccount), p.secret("Access key:", \.azureKey), p.text("Container:", \.azureContainer),
            p.text("Environment:", \.azureEnvironment), p.text("Upload path:", \.azureUploadPath),
            p.text("Custom domain:", \.azureCustomDomain), p.text("Cache control:", \.azureCacheControl)
        ])] }
        page("b2", "Backblaze B2") { p in [Card("Backblaze B2", [
            p.text("Key ID:", \.b2KeyID), p.secret("Application key:", \.b2Key), p.text("Bucket name:", \.b2Bucket),
            p.text("Upload path:", \.b2UploadPath), p.check("Use custom URL", \.b2UseCustomURL),
            p.text("Custom URL:", \.b2CustomURL).enabled { p.model.uploads.b2UseCustomURL }
        ])] }
        page("owncloud", "ownCloud / Nextcloud") { p in [Card("ownCloud / Nextcloud", [
            p.text("Host:", \.ownCloudHost), p.text("User name:", \.ownCloudUsername), p.secret("Password:", \.ownCloudPassword),
            p.text("Upload folder:", \.ownCloudPath), p.check("Create share link", \.ownCloudCreateShare),
            p.check("Direct link", \.ownCloudDirectLink), p.check("Server is version 8.1 or later", \.ownCloud81Compatibility),
            p.check("Use preview links for images", \.ownCloudPreviewLinks), p.check("Add file name to the link", \.ownCloudAppendFileName),
            p.uploads.at(\.ownCloudExpiryDays).number("Link expires after days (0: never):", 0...3650)
        ])] }
        page("immich", "Immich") { p in [Card("Immich", [
            p.text("Server URL:", \.immichURL), p.secret("API key:", \.immichKey), p.check("Create shareable link", \.immichShareLink),
            p.check("Show metadata on shared links", \.immichShowMetadata)
        ])] }
        page("pushbullet", "Pushbullet") { p in [Card("Pushbullet", [
            p.secret("Access token:", \.pushbulletKey), p.text("Device ID (empty: all):", \.pushbulletDevice)
        ])] }
        page("lambda", "Lambda") { p in [Card("Lambda", [p.secret("API key:", \.lambdaKey), p.text("Result URL:", \.lambdaURL)])] }
        page("imgfish", "img.fish") { p in [Card("img.fish", [p.secret("API key (optional):", \.imgFishKey)])] }
        page("pomf", "Pomf") { p in [Card("Pomf", [p.text("Upload URL:", \.pomfUploadURL), p.text("Result URL:", \.pomfResultURL)])] }
        page("seafile", "Seafile") { p in [Card("Seafile", [
            p.text("API URL:", \.seafileURL, placeholder: "https://example.com/api2/"), p.secret("Auth token:", \.seafileToken),
            p.text("Library ID:", \.seafileRepository), p.text("Folder:", \.seafilePath),
            p.check("Library is encrypted", \.seafileEncryptedLibrary), p.check("Create shareable URL", \.seafileCreateShare),
            p.check("Use raw URL", \.seafileRawURL), p.uploads.at(\.seafileExpiryDays).number("Link expires after days (0: never):", 0...3650),
            p.secret("Share password (optional):", \.seafileSharePassword)
        ])] }
        page("streamable", "Streamable") { p in [Card("Streamable", [
            p.text("Email:", \.streamableEmail), p.secret("Password:", \.streamablePassword), p.check("Use direct URL", \.streamableDirectURL)
        ])] }
        page("sul", "s-ul") { p in [Card("s-ul", [p.secret("API key:", \.sulKey)])] }
        page("lobfile", "LobFile") { p in [Card("LobFile", [p.secret("API key:", \.lobFileKey)])] }
        page("plik", "Plik") { p in [Card("Plik", [
            p.text("Server URL:", \.plikURL), p.secret("Token (optional):", \.plikKey), p.check("Removable", \.plikRemovable),
            p.check("One download only", \.plikOneShot),
            Row("Keep for hours (0: default):", NumberInput(0...87600, get: { Int(p.model.uploads.plikHours) },
                                                            set: { p.model.uploads.plikHours = Double($0) }))
        ])] }
        page("sharedfolder", "Shared folder") { p in p.sharedFolders() }
        page("email", "Email") { p in [Card("Email", [
            p.text("SMTP server:", \.emailServer), p.uploads.at(\.emailPort).number("Port:", 1...65535),
            p.text("From:", \.emailFrom), p.secret("Password:", \.emailPassword), p.text("To:", \.emailTo),
            p.text("Subject:", \.emailSubject), p.uploads.at(\.emailBody).input("Message:", lines: 4),
            Hint("The connection is always encrypted (STARTTLS, or TLS on port 465). Providers such as Gmail need an app password.")
        ])] }

        group("shortener", "URL shorteners", "short-link", "is.gd, v.gd, tinyurl.com and qr.net need no settings.")
        page("bitly", "bit.ly") { p in [Card("bit.ly", [p.secret("Access token:", \.bitlyToken), p.text("Domain (optional):", \.bitlyDomain)])] }
        page("yourls", "yourls.org") { p in [Card("YOURLS", [
            p.text("API URL:", \.yourlsURL), p.secret("Signature:", \.yourlsSignature),
            p.text("User name:", \.yourlsUsername), p.secret("Password:", \.yourlsPassword)
        ])] }
        page("polr", "Polr") { p in [Card("Polr", [
            p.text("API URL:", \.polrHost), p.secret("API key:", \.polrKey), p.check("Secret links", \.polrSecret),
            p.check("Use API v1", \.polrUseAPIv1)
        ])] }
        page("kutt", "Kutt") { p in [Card("Kutt", [
            p.text("Host:", \.kuttHost), p.secret("API key:", \.kuttKey), p.secret("Link password (optional):", \.kuttPassword),
            p.text("Domain (optional):", \.kuttDomain), p.check("Reuse existing links", \.kuttReuse)
        ])] }
        page("zws", "Zero Width Shortener") { p in [Card("Zero Width Shortener", [
            p.text("API URL:", \.zeroWidthURL), p.secret("Token (optional):", \.zeroWidthToken)
        ])] }
        return pages
    }

    // MARK: Account lists

    private func ftp() -> [FormControl] {
        let model = self.model
        selectedFTP = min(selectedFTP, max(0, model.uploads.ftpAccounts.count - 1))
        let has: () -> Bool = { !model.uploads.ftpAccounts.isEmpty }
        func field<Value>(_ path: WritableKeyPath<FTPAccount, Value>) -> Property<Value> {
            Property(get: { [unowned self] in
                model.uploads.ftpAccounts.indices.contains(selectedFTP)
                    ? model.uploads.ftpAccounts[selectedFTP][keyPath: path] : FTPAccount()[keyPath: path]
            }, set: { [unowned self] value in
                if model.uploads.ftpAccounts.indices.contains(selectedFTP) { model.uploads.ftpAccounts[selectedFTP][keyPath: path] = value }
            })
        }
        func chosen(_ label: String, _ path: WritableKeyPath<UploadersConfig, Int>) -> FormControl {
            Row(label, Combo(options: { model.uploads.ftpAccounts.enumerated().map { ($0.element.name, $0.offset) } },
                             get: { model.uploads[keyPath: path] }, set: { model.uploads[keyPath: path] = $0 }))
        }
        return [
            Card("Accounts", [
                ListControl(height: 110, rows: { model.uploads.ftpAccounts.map { "\($0.name)  —  \($0.host)" } },
                            selected: { [unowned self] in selectedFTP }, select: { [unowned self] in selectedFTP = $0 }),
                Buttons([
                    Buttons.Button("Add") { [unowned self] in
                        model.uploads.ftpAccounts.append(FTPAccount())
                        selectedFTP = model.uploads.ftpAccounts.count - 1
                        window?.rebuild()
                    },
                    Buttons.Button("Duplicate", enabled: has) { [unowned self] in
                        model.uploads.ftpAccounts.append(model.uploads.ftpAccounts[selectedFTP])
                        selectedFTP = model.uploads.ftpAccounts.count - 1
                        window?.rebuild()
                    },
                    Buttons.Button("Remove", enabled: has) { [unowned self] in
                        model.uploads.ftpAccounts.remove(at: selectedFTP)
                        window?.rebuild()
                    },
                    Buttons.Button("Test upload", enabled: has) { [unowned self] in test() }
                ]),
                Hint(self.testResult)
            ]),
            Card("Account", [
                field(\.name).input("Name:"), field(\.protocolType).combo("Protocol:"), field(\.host).input("Host:"),
                field(\.port).number("Port:", 1...65535), field(\.username).input("Username:"),
                field(\.password).input("Password:", secure: true),
                field(\.isActive).check("Active mode").enabled { field(\.protocolType).get() != .sftp },
                field(\.implicitEncryption).check("Implicit TLS encryption").enabled { field(\.protocolType).get() == .ftps },
                field(\.keyPath).input("SSH key file:", placeholder: "~/.ssh/id_ed25519").enabled { field(\.protocolType).get() == .sftp },
                Hint("SFTP signs in with an SSH key or ssh-agent. Password sign in is not available for SFTP."),
                field(\.subFolderPath).input("Remote folder:", placeholder: "public_html/%y/%mo"),
                field(\.browserProtocol).combo("URL protocol:"), field(\.httpHomePath).input("URL path:", placeholder: "example.com/files"),
                field(\.httpHomePathAutoAddSubFolderPath).check("Add the remote folder to the URL"),
                field(\.httpHomePathNoExtension).check("Leave the extension out of the URL"),
                Hint("URL preview: \(FTPUploader(account: model.uploads.ftpAccounts.indices.contains(self.selectedFTP) ? model.uploads.ftpAccounts[self.selectedFTP] : FTPAccount()).resultURL(fileName: "example.png", subFolder: model.uploads.ftpAccounts.indices.contains(self.selectedFTP) ? FTPUploader(account: model.uploads.ftpAccounts[self.selectedFTP]).subFolder : ""))")
            ]).enabled(when: has),
            Card("Account used for", [chosen("Images:", \.ftpImage), chosen("Text:", \.ftpText), chosen("Files:", \.ftpFile)])
        ]
    }

    private func test() {
        guard model.uploads.ftpAccounts.indices.contains(selectedFTP) else { return }
        let uploader = FTPUploader(account: model.uploads.ftpAccounts[selectedFTP])
        testResult = "Uploading a small test file…"
        window?.rebuild()
        Task { @MainActor in
            do {
                let result = try await uploader.upload(Payload(fileName: "snipshot-test.txt", data: Data("Snipshot test upload\n".utf8)))
                testResult = "The test upload worked: \(result.url)"
            } catch {
                testResult = error.localizedDescription
            }
            window?.rebuild()
        }
    }

    private func sharedFolders() -> [FormControl] {
        let model = self.model
        selectedFolder = min(selectedFolder, max(0, model.uploads.sharedFolders.count - 1))
        let has: () -> Bool = { !model.uploads.sharedFolders.isEmpty }
        func field<Value>(_ path: WritableKeyPath<SharedFolderAccount, Value>) -> Property<Value> {
            Property(get: { [unowned self] in
                model.uploads.sharedFolders.indices.contains(selectedFolder)
                    ? model.uploads.sharedFolders[selectedFolder][keyPath: path] : SharedFolderAccount()[keyPath: path]
            }, set: { [unowned self] value in
                if model.uploads.sharedFolders.indices.contains(selectedFolder) {
                    model.uploads.sharedFolders[selectedFolder][keyPath: path] = value
                }
            })
        }
        func chosen(_ label: String, _ path: WritableKeyPath<UploadersConfig, Int>) -> FormControl {
            Row(label, Combo(options: { model.uploads.sharedFolders.enumerated().map { ($0.element.name, $0.offset) } },
                             get: { model.uploads[keyPath: path] }, set: { model.uploads[keyPath: path] = $0 }))
        }
        return [
            Card("Folders", [
                ListControl(height: 110, rows: { model.uploads.sharedFolders.map { "\($0.name)  —  \($0.rootPath)" } },
                            selected: { [unowned self] in selectedFolder }, select: { [unowned self] in selectedFolder = $0 }),
                Buttons([
                    Buttons.Button("Add folder...") { [unowned self] in
                        guard let url = Dialogs.files(directories: true, multiple: false, title: "Choose the shared folder").first else { return }
                        var account = SharedFolderAccount()
                        account.name = url.lastPathComponent
                        account.rootPath = url.path
                        model.uploads.sharedFolders.append(account)
                        selectedFolder = model.uploads.sharedFolders.count - 1
                        window?.rebuild()
                    },
                    Buttons.Button("Remove", enabled: has) { [unowned self] in
                        model.uploads.sharedFolders.remove(at: selectedFolder)
                        window?.rebuild()
                    }
                ])
            ]),
            Card("Folder", [
                field(\.name).input("Name:"), field(\.rootPath).input("Folder:"), field(\.subFolderPath).input("Sub folder:"),
                field(\.browserProtocol).combo("URL protocol:"), field(\.httpHomePath).input("URL path:"),
                field(\.httpHomePathAutoAddSubFolderPath).check("Add the sub folder to the URL"),
                field(\.httpHomePathNoExtension).check("Leave the extension out of the URL")
            ]).enabled(when: has),
            Card("Folder used for", [chosen("Images:", \.sharedFolderImage), chosen("Text:", \.sharedFolderText),
                                     chosen("Files:", \.sharedFolderFile)])
        ]
    }
}
