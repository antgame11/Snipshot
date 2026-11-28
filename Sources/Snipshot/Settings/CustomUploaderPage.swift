// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's custom uploader settings window.

import AppKit
import SnipshotCore
import UniformTypeIdentifiers

@MainActor
final class CustomUploaderPage {
    private unowned let app: AppDelegate
    private var model: AppModel { app.model }
    weak var window: SettingsWindow?
    private var selected = 0
    private var testOutput = ""
    /// What has been typed in the name=value boxes, kept as written while editing.
    private var pairText: [String: String] = [:]

    init(app: AppDelegate) { self.app = app }

    func pages() -> [SettingsPage] {
        [SettingsPage(id: "custom", title: "Custom uploader settings", icon: "custom-uploader-settings") { [unowned self] in build() }]
    }

    private var current: CustomUploader {
        model.uploads.customUploaders.indices.contains(selected) ? model.uploads.customUploaders[selected] : CustomUploader()
    }

    private func field<Value>(_ path: WritableKeyPath<CustomUploader, Value>) -> Property<Value> {
        Property(get: { [unowned self] in current[keyPath: path] }, set: { [unowned self] value in
            if model.uploads.customUploaders.indices.contains(selected) { model.uploads.customUploaders[selected][keyPath: path] = value }
        })
    }

    static func parsePairs(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { result[name] = parts.count > 1 ? String(parts[1]) : "" }
        }
        return result
    }

    private func pairs(_ label: String, _ path: WritableKeyPath<CustomUploader, [String: String]>, key: String) -> FormControl {
        let id = "\(selected)-\(key)"
        return Row(label, Input(lines: 3, get: { [unowned self] in
            let stored = current[keyPath: path]
            if let typed = pairText[id], Self.parsePairs(typed) == stored { return typed }
            return stored.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        }, set: { [unowned self] text in
            pairText[id] = text
            field(path).set(Self.parsePairs(text))
        }))
    }

    /// Adds an uploader and selects it for the destinations it is made for.
    func add(_ uploader: CustomUploader) {
        model.uploads.customUploaders.append(uploader)
        selected = model.uploads.customUploaders.count - 1
        pairText = [:]
        let index = selected
        if uploader.supports("ImageUploader"), model.uploads.customImageUploader < 0 { model.uploads.customImageUploader = index }
        if uploader.supports("TextUploader"), model.uploads.customTextUploader < 0 { model.uploads.customTextUploader = index }
        if uploader.supports("FileUploader"), model.uploads.customFileUploader < 0 { model.uploads.customFileUploader = index }
        if uploader.supports("URLShortener"), model.uploads.customURLShortener < 0 { model.uploads.customURLShortener = index }
        if uploader.supports("URLSharingService"), model.uploads.customURLSharer < 0 { model.uploads.customURLSharer = index }
        window?.rebuild()
    }

    func importFile(_ url: URL) {
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size < 1_000_000 else { throw UploadError("The file is too large to be a custom uploader.") }
            var uploader = try CustomUploader.read(Data(contentsOf: url))
            if uploader.name.isEmpty { uploader.name = url.deletingPathExtension().lastPathComponent }
            // An uploader decides where captures are sent, so adding one is always confirmed.
            let host = URL(string: URLText.fixPrefix(uploader.requestURL))?.host ?? uploader.requestURL
            guard Dialogs.confirm("Add the custom uploader \"\(uploader.title)\"?", detail: "It sends uploads to \(host).",
                                  button: "Add") else { return }
            add(uploader)
        } catch {
            Dialogs.message("Could not import \(url.lastPathComponent)", error.localizedDescription)
        }
    }

    private func remove() {
        guard model.uploads.customUploaders.indices.contains(selected),
              Dialogs.confirm("Remove \(current.title)?", button: "Remove") else { return }
        var config = model.uploads
        config.customUploaders.remove(at: selected)
        // The choices for each destination follow their uploader.
        func shift(_ index: inout Int) { if index == selected { index = -1 } else if index > selected { index -= 1 } }
        shift(&config.customImageUploader)
        shift(&config.customTextUploader)
        shift(&config.customFileUploader)
        shift(&config.customURLShortener)
        shift(&config.customURLSharer)
        model.uploads = config
        selected = max(0, selected - 1)
        pairText = [:]
        window?.rebuild()
    }

    private func test() {
        let uploader = current
        testOutput = "Testing…"
        window?.rebuild()
        let client = HTTPClient(transport: app.tasks.transport ?? URLSessionTransport(settings: model.app))
        var prompts = Dialogs.uploaderPrompts()
        prompts.select = { $0.first }
        Task { @MainActor in
            do {
                let content: CustomUploader.Content
                if uploader.supports("ImageUploader") || uploader.supports("FileUploader") {
                    let image = Dialogs.qrImage("Snipshot test upload")!
                    content = .file(Payload(fileName: "snipshot-test.png", data: ImageEncoder.data(image, type: .png)!))
                } else if uploader.supports("TextUploader") {
                    content = .text("Snipshot test upload", Payload(fileName: "snipshot-test.txt", data: Data("Snipshot test upload".utf8)))
                } else {
                    content = .address("https://example.com")
                }
                let result = try await uploader.upload(content, client: client, prompts: prompts)
                testOutput = "URL: \(result.url)\nThumbnail URL: \(result.thumbnailURL)\nDeletion URL: \(result.deletionURL)\n\nResponse:\n\(result.response.prefix(1500))"
            } catch {
                let response = (error as? UploadError)?.response ?? ""
                testOutput = "\(error.localizedDescription)\n\n\(response.prefix(1500))"
            }
            window?.rebuild()
        }
    }

    private func build() -> [FormControl] {
        let model = self.model
        selected = min(selected, max(0, model.uploads.customUploaders.count - 1))
        let has: () -> Bool = { !model.uploads.customUploaders.isEmpty }
        let body = current.body

        func chosen(_ label: String, _ type: String, _ path: WritableKeyPath<UploadersConfig, Int>) -> FormControl {
            Row(label, Combo(options: {
                [("None", -1)] + model.uploads.customUploaders.enumerated().filter { $0.element.supports(type) }
                    .map { ($0.element.title, $0.offset) }
            }, get: { model.uploads[keyPath: path] }, set: { model.uploads[keyPath: path] = $0 }))
        }

        var request: [FormControl] = [
            Row("Method:", Combo(options: { CustomUploader.methods.map { ($0, $0) } }, get: field(\.requestMethod).get,
                                 set: field(\.requestMethod).set)),
            field(\.requestURL).input("Request URL:", placeholder: "https://example.com/upload"),
            pairs("URL parameters (name=value):", \.parameters, key: "parameters"),
            pairs("Headers (name=value):", \.headers, key: "headers"),
            Row("Body:", Combo(width: 420, options: { CustomUploader.Body.allCases.map { ($0.title, $0) } }, get: field(\.body).get,
                               set: { [unowned self] value in
                                   field(\.body).set(value)
                                   DispatchQueue.main.async { self.window?.rebuild() }
                               }))
        ]
        if body == .multipart || body == .form { request.append(pairs("Arguments (name=value):", \.arguments, key: "arguments")) }
        if body == .multipart { request.append(field(\.fileFormName).input("File form name:", placeholder: "file")) }
        if body == .json || body == .xml { request.append(field(\.data).input("Data:", lines: 6)) }

        return [
            Card("Uploaders", [
                ListControl(height: 140, rows: { model.uploads.customUploaders.map(\.title) },
                            selected: { [unowned self] in selected }, select: { [unowned self] index in
                                selected = index
                                testOutput = ""
                                DispatchQueue.main.async { self.window?.rebuild() }
                            }),
                Buttons([
                    Buttons.Button("New") { [unowned self] in
                        var uploader = CustomUploader()
                        uploader.name = "New uploader"
                        uploader.destinationType = "ImageUploader, FileUploader"
                        uploader.fileFormName = "file"
                        add(uploader)
                    },
                    Buttons.Button("Duplicate", enabled: has) { [unowned self] in
                        var copy = current
                        copy.name = copy.title + " copy"
                        add(copy)
                    },
                    Buttons.Button("Remove", enabled: has) { [unowned self] in remove() },
                    Buttons.Button("Import .sxcu...") { [unowned self] in
                        for url in Dialogs.files(directories: false, multiple: true, title: "Choose custom uploader files") {
                            importFile(url)
                        }
                    },
                    Buttons.Button("Export...", enabled: has) { [unowned self] in
                        let panel = NSSavePanel()
                        panel.nameFieldStringValue = NameParser.sanitizeFileName(current.title) + ".sxcu"
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        do { try current.write().write(to: url, options: .atomic) }
                        catch { Dialogs.message("Could not export", error.localizedDescription) }
                    }
                ])
            ]),
            Card("Uploader", [
                field(\.name).input("Name:"),
                Hint("Used as:"),
                Columns(CustomUploader.destinationTypes.map { type, title in
                    Check(title.replacingOccurrences(of: " service", with: ""), get: { [unowned self] in current.supports(type) },
                          set: { [unowned self] on in
                              var uploader = current
                              uploader.setSupports(type, on)
                              field(\.destinationType).set(uploader.destinationType)
                          })
                })
            ]).enabled(when: has),
            Card("Request", request).enabled(when: has),
            Card("Response", [
                Hint("Syntax: {json:path}  {xml:xpath}  {regex:pattern|group}  {response}  {responseurl}  {header:name}. Request fields also take {filename}, {input}, {base64:text}, {random:a|b}, {select:a|b} and {inputbox:title}. Escape { } | and \\ with a backslash."),
                field(\.url).input("URL:", placeholder: "{json:data.url}"),
                field(\.thumbnailURL).input("Thumbnail URL:"),
                field(\.deletionURL).input("Deletion URL:"),
                field(\.errorMessage).input("Error message:")
            ]).enabled(when: has),
            Card("Test", [
                Buttons([Buttons.Button("Test uploader", enabled: has) { [unowned self] in test() }]),
                Hint("A test sends a small sample to the server above."),
                Hint(self.testOutput)
            ]),
            Card("Selected custom uploaders", [
                chosen("Image uploader:", "ImageUploader", \.customImageUploader),
                chosen("Text uploader:", "TextUploader", \.customTextUploader),
                chosen("File uploader:", "FileUploader", \.customFileUploader),
                chosen("URL shortener:", "URLShortener", \.customURLShortener),
                chosen("URL sharing service:", "URLSharingService", \.customURLSharer),
                Hint("To use one, also pick \"Custom\" in the Destinations menu.")
            ])
        ]
    }
}
