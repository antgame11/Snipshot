// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// What ShareX's UploadManager.cs, TaskManager.cs and WorkerTask.cs do with captures and uploads.

import AppKit
import CoreImage
import SnipshotCore
import UniformTypeIdentifiers

enum TaskState: Equatable {
    case queued
    case working(Double)
    case failed(String)
    case stopped
}

private enum DataKind {
    case image, text, file
}

/// Something to upload or shorten.
private enum Content {
    case image(Payload)
    case text(String, Payload)
    case file(Payload)
    case address(String)
}

@MainActor
final class TaskRunner {
    private unowned let app: AppDelegate
    private var model: AppModel { app.model }
    private var history: HistoryStore { app.history }

    /// Tasks that are not finished, or that failed, by history item.
    private(set) var states: [UUID: TaskState] = [:]
    private var running: [UUID: Task<Void, Never>] = [:]
    private var waiting: [(id: UUID, run: () async -> Void)] = []
    private var active = 0
    private var startTimes: [UUID: Date] = [:]
    var transport: HTTPTransport?
    var runner: CommandRunner = ProcessRunner()
    /// Where captures and links are copied. Checks use a private one.
    var pasteboard = NSPasteboard.general
    /// Checks leave Finder alone.
    var revealInFinder = true
    private var sounds: [String: NSSound] = [:]
    /// When the sounds started so far will have finished.
    private var soundsEnd = Date.distantPast
    /// Takes the place of the speakers in checks.
    var soundOutput: ((URL) -> Void)?

    init(app: AppDelegate) { self.app = app }

    var isUploading: Bool { !running.isEmpty }

    // MARK: Sounds and messages

    enum Sound: String {
        case capture = "CaptureSound", completed = "TaskCompletedSound", action = "ActionCompletedSound", error = "ErrorSound"
    }

    func play(_ sound: Sound, task: TaskSettings) {
        let general = task.general
        var custom = ""
        switch sound {
        case .capture:
            if !general.playSoundAfterCapture { return }
            if general.useCustomCaptureSound { custom = general.customCaptureSoundPath }
        case .completed:
            if !general.playSoundAfterUpload { return }
            if general.useCustomTaskCompletedSound { custom = general.customTaskCompletedSoundPath }
        case .action:
            if !general.playSoundAfterAction { return }
            if general.useCustomActionSound { custom = general.customActionSoundPath }
        case .error:
            if !general.playSoundAfterUpload { return }
            if general.useCustomErrorSound { custom = general.customErrorSoundPath }
        }
        let url = custom.isEmpty ? Resources.folder.appendingPathComponent("\(sound.rawValue).wav")
            : URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        if let soundOutput { return soundOutput(url) }
        guard let player = sounds[url.path] ?? NSSound(contentsOf: url, byReference: false) else {
            return DebugLog.write("Could not play \(url.lastPathComponent)")
        }
        sounds[url.path] = player
        // One sound follows another, as the chime follows the capture's click, without falling far behind.
        let wait = min(max(0, soundsEnd.timeIntervalSinceNow), 1.5)
        soundsEnd = Date().addingTimeInterval(wait + player.duration)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            player.stop()
            player.play()
        }
    }

    private func report(_ message: String) {
        DebugLog.write(message)
        app.main.showToast(message)
    }

    private func notifyCompleted(_ id: UUID, task: TaskSettings, message: String = "") {
        guard task.general.showToastNotificationAfterTaskCompleted, let item = history.item(id) else { return }
        let text = message.isEmpty ? TaskText.format(task.advanced.balloonTipContentFormat, item: item) : message
        app.notifications.show(item: item, text: text, settings: task.general)
    }

    // MARK: After capture

    /// `isCapture` is false for a picture that came from the clipboard or a file.
    func captured(_ image: CGImage, task: TaskSettings, processName: String, windowTitle: String, isCapture: Bool = true) {
        if isCapture { play(.capture, task: task) }
        let name = model.fileName(for: task, processName: processName, windowTitle: windowTitle, width: image.width,
                                  height: image.height)
        var request = AfterCapture.Request(image: image, task: task, name: name,
                                           folder: model.destinationFolder(for: task, processName: processName, windowTitle: windowTitle),
                                           pasteboard: pasteboard)
        request.resolveExisting = { Dialogs.resolveExisting($0) }
        if task.afterCapture.contains(.saveImageToFileWithDialog) {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png, .jpeg, .gif, .bmp, .tiff]
            panel.nameFieldStringValue = "\(name).\(task.image.imageFormat.pathExtension)"
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK { request.chosenURL = panel.url }
        }

        var result = AfterCapture.save(request)
        var item = HistoryItem(name: result.fileName.isEmpty ? name : result.fileName, type: .image)
        item.processName = processName
        item.windowTitle = windowTitle
        item.filePath = result.fileURL?.path
        item.persist = model.app.historySaveTasks
        item = history.add(item)
        if result.fileURL == nil { app.main.thumbnails.store(image, for: item.id) }
        app.main.itemsChanged()

        let id = item.id
        Task { @MainActor in
            if task.afterCapture.contains(.performActions) {
                await AfterCapture.performActions(&result, programs: task.actions, runner: runner)
                if let url = result.fileURL {
                    history.update(id) {
                        $0.filePath = HistoryStore.normalized(url.path)
                        $0.name = url.lastPathComponent
                    }
                }
            }
            AfterCapture.finish(result, tasks: task.afterCapture, pasteboard: request.pasteboard,
                                revealInFinder: request.revealInFinder)
            if task.afterCapture.contains(.scanQRCode) { Dialogs.showScannedCodes(in: image) }

            if !result.errors.isEmpty { report(result.errors.joined(separator: " ")) }

            if task.afterCapture.contains(.uploadImageToHost) {
                let data = result.data ?? result.fileURL.flatMap { try? Data(contentsOf: $0) }
                if let data {
                    let payload = Payload(fileName: result.fileName, data: data)
                    removeLocalFile(&result, of: id, image: image, task: task)
                    enqueue(.image(payload), item: id, task: task)
                    return
                }
                report("There was nothing to upload.")
            }
            // ShareX chimes when a task ends with a file, even one it then deletes.
            if result.fileURL != nil { play(.completed, task: task) }
            removeLocalFile(&result, of: id, image: image, task: task)
            app.main.itemsChanged()
            notifyCompleted(id, task: task, message: result.fileURL?.path ?? "Copied to clipboard")
        }
    }

    // MARK: After recording

    /// Lists a finished recording and runs the after capture tasks that apply to a file.
    func recorded(_ url: URL, task: TaskSettings, processName: String, windowTitle: String) {
        var item = HistoryItem(filePath: url.path, name: url.lastPathComponent, type: .file)
        item.processName = processName
        item.windowTitle = windowTitle
        item.persist = model.app.historySaveTasks
        item = history.add(item)
        app.main.itemsChanged()

        let id = item.id
        Task { @MainActor in
            var result = AfterCaptureResult(fileURL: url, fileName: url.lastPathComponent)
            if task.afterCapture.contains(.performActions) {
                await AfterCapture.performActions(&result, programs: task.actions, runner: runner)
                // Recordings are read from their files, so an action's changes need no copy here.
                result.data = nil
                if let changed = result.fileURL, changed != url {
                    history.update(id) {
                        $0.filePath = HistoryStore.normalized(changed.path)
                        $0.name = changed.lastPathComponent
                    }
                }
            }
            AfterCapture.finish(result, tasks: task.afterCapture, pasteboard: pasteboard, revealInFinder: revealInFinder)
            if !result.errors.isEmpty { report(result.errors.joined(separator: " ")) }

            if task.afterCapture.contains(.uploadImageToHost), let file = result.fileURL, uploadsAllowed() {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if confirmLargeFile(size, name: file.lastPathComponent),
                   let data = try? Data(contentsOf: file, options: .mappedIfSafe) {
                    let payload = Payload(fileName: file.lastPathComponent, data: data)
                    // GIFs go to the image uploader and videos to the file uploader, as in ShareX.
                    let content: Content = kind(of: file.lastPathComponent, task: task) == .image ? .image(payload) : .file(payload)
                    deleteRecording(&result, of: id, task: task)
                    enqueue(content, item: id, task: task)
                    return
                }
            }
            play(.completed, task: task)
            deleteRecording(&result, of: id, task: task)
            app.main.itemsChanged()
            notifyCompleted(id, task: task, message: result.fileURL?.path ?? "Deleted")
        }
    }

    private func deleteRecording(_ result: inout AfterCaptureResult, of id: UUID, task: TaskSettings) {
        guard task.afterCapture.contains(.deleteFile) else { return }
        AfterCapture.delete(&result)
        if result.deleted {
            history.update(id) { $0.filePath = nil }
            app.main.itemsChanged()
        }
    }

    /// "Delete file locally", keeping the picture on screen for as long as ShareX runs.
    private func removeLocalFile(_ result: inout AfterCaptureResult, of id: UUID, image: CGImage, task: TaskSettings) {
        guard task.afterCapture.contains(.deleteFile) else { return }
        AfterCapture.delete(&result)
        if result.deleted {
            app.main.thumbnails.store(image, for: id)
            history.update(id) { $0.filePath = nil }
            app.main.itemsChanged()
        }
    }

    // MARK: Starting uploads

    private func uploadsAllowed() -> Bool {
        if model.app.disableUpload {
            report("Uploads are disabled in Application settings.")
            return false
        }
        return true
    }

    /// Adds a history item for a new upload and starts it.
    private func start(_ content: Content, name: String, filePath: String?, type: HistoryItem.Kind, task: TaskSettings) {
        var item = HistoryItem(filePath: filePath, name: name, type: type)
        item.persist = model.app.historySaveTasks
        item = history.add(item)
        app.main.itemsChanged()
        enqueue(content, item: item.id, task: task)
    }

    private func confirmLargeFile(_ size: Int, name: String) -> Bool {
        let limit = model.app.showLargeFileSizeWarning
        guard limit > 0, size > limit * 1_000_000 else { return true }
        return Dialogs.confirm("\(name) is \(TaskText.byteSize(size, binary: model.app.binaryUnits)). Upload it?", button: "Upload")
    }

    func uploadFiles(_ urls: [URL], task: TaskSettings) {
        guard uploadsAllowed() else { return }
        var files: [URL] = []
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue {
                let found = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                           options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let file = found?.nextObject() as? URL {
                    if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(file) }
                }
            } else {
                files.append(url)
            }
        }
        if files.isEmpty { return report("There are no files to upload.") }
        if model.app.showMultiUploadWarning, files.count > 10,
           !Dialogs.confirm("Upload \(files.count) files?", button: "Upload") { return }
        for file in files { upload(file: file, task: task) }
    }

    private func upload(file: URL, task: TaskSettings) {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard confirmLargeFile(size, name: file.lastPathComponent) else { return }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            return report("Could not read \(file.lastPathComponent).")
        }
        var name = file.lastPathComponent
        if task.upload.fileUploadUseNamePattern {
            let ext = file.pathExtension
            name = model.fileName(for: task) + (ext.isEmpty ? "" : ".\(ext)")
        }
        if task.upload.fileUploadReplaceProblematicCharacters {
            name = name.replacingOccurrences(of: #"[^A-Za-z0-9._\-]"#, with: "_", options: .regularExpression)
        }
        let payload = Payload(fileName: name, data: data)
        let kind = kind(of: file.lastPathComponent, task: task)
        // An item already listed for this file is updated rather than listed twice.
        let path = HistoryStore.normalized(file.path)
        let existing = history.items.first { $0.filePath == path }
        let content: Content
        switch kind {
        case .image:
            if task.advanced.processImagesDuringFileUpload, let image = ThumbnailCache.decodeFull(path: file.path) {
                return captured(image, task: processingTask(task), processName: "", windowTitle: "",
                                isCapture: false)
            }
            content = .image(payload)
        case .text:
            content = .text(String(decoding: data, as: UTF8.self), payload)
        default:
            content = .file(payload)
        }
        if let existing, states[existing.id] == nil {
            history.update(existing.id) { $0.inMainWindow = true }
            app.main.itemsChanged()
            enqueue(content, item: existing.id, task: task)
        } else {
            start(content, name: file.lastPathComponent, filePath: file.path,
                  type: kind == .image ? .image : kind == .text ? .text : .file, task: task)
        }
        if task.advanced.useAfterCaptureTasksDuringFileUpload, task.afterCapture.contains(.copyFilePathToClipboard) {
            AfterCapture.copy(file.path, to: pasteboard)
        }
    }

    private func processingTask(_ task: TaskSettings) -> TaskSettings {
        var copy = task
        copy.afterCapture.insert(.uploadImageToHost)
        return copy
    }

    private func kind(of name: String, task: TaskSettings) -> DataKind {
        let ext = (name as NSString).pathExtension.lowercased()
        func list(_ text: String) -> [String] {
            text.lowercased().split { $0 == "," || $0 == " " }.map(String.init)
        }
        if list(task.advanced.imageExtensions).contains(ext) { return .image }
        if list(task.advanced.textExtensions).contains(ext) { return .text }
        return .file
    }

    func uploadText(_ text: String, task: TaskSettings) {
        guard uploadsAllowed(), !text.isEmpty else { return }
        let name = "\(model.fileName(for: task)).\(task.advanced.textFileExtension)"
        let payload = Payload(fileName: name, data: Data(text.utf8))
        var path: String?
        if task.advanced.textTaskSaveAsFile {
            let url = FileNames.unique(model.destinationFolder(for: task).appendingPathComponent(name))
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try payload.data.write(to: url, options: .atomic)
                path = url.path
            } catch {
                report("Could not save the text: \(error.localizedDescription)")
            }
        }
        start(.text(text, payload), name: path.map { ($0 as NSString).lastPathComponent } ?? name, filePath: path, type: .text, task: task)
    }

    func uploadImage(_ image: CGImage, task: TaskSettings) {
        guard uploadsAllowed() else { return }
        if task.advanced.processImagesDuringClipboardUpload {
            return captured(image, task: processingTask(task), processName: "", windowTitle: "", isCapture: false)
        }
        var copy = task
        copy.afterCapture = [.saveImageToFile, .uploadImageToHost]
        captured(image, task: copy, processName: "", windowTitle: "", isCapture: false)
    }

    /// Uploads whatever is on the clipboard: files, a picture, an address or text.
    func uploadClipboard(task: TaskSettings) {
        guard uploadsAllowed() else { return }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return uploadFiles(urls, task: task)
        }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return uploadImage(image, task: task)
        }
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else {
            return report("The clipboard holds nothing to upload.")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.isWebAddress(trimmed) {
            if task.upload.clipboardUploadURLContents { return downloadAndUpload(trimmed, task: task) }
            if task.upload.clipboardUploadShortenURL { return shorten(trimmed, task: task) }
            if task.upload.clipboardUploadShareURL { return share(trimmed, with: task.destinations.sharing, task: task) }
        }
        uploadText(text, task: task)
    }

    static func isWebAddress(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text) else { return false }
        return (url.scheme == "http" || url.scheme == "https") && url.host != nil
    }

    func downloadAndUpload(_ address: String, task: TaskSettings) {
        guard uploadsAllowed() else { return }
        guard Self.isWebAddress(address) else { return report("\"\(address)\" is not a web address.") }
        let transport = transport ?? URLSessionTransport(settings: model.app)
        Task { @MainActor in
            do {
                let response = try await transport.send(HTTPClient.request("GET", address), progress: nil).requireSuccess()
                var name = NameParser.sanitizeFileName((URL(string: address)?.lastPathComponent ?? "").removingPercentEncoding ?? "")
                if (name as NSString).pathExtension.isEmpty {
                    let type = response.header("Content-Type")?.split(separator: ";").first.map(String.init) ?? ""
                    let ext = UTType(mimeType: type)?.preferredFilenameExtension ?? "bin"
                    name = "\(name.isEmpty ? model.fileName(for: task) : name).\(ext)"
                }
                let url = FileNames.unique(model.destinationFolder(for: task).appendingPathComponent(name))
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try response.data.write(to: url, options: .atomic)
                upload(file: url, task: task)
            } catch {
                report("The download failed: \(error.localizedDescription)")
            }
        }
    }

    func shorten(_ address: String, task: TaskSettings) {
        guard uploadsAllowed(), !address.isEmpty else { return }
        var item = HistoryItem(name: address, type: .url)
        item.url = address
        item.persist = model.app.historySaveTasks
        item = history.add(item)
        app.main.itemsChanged()
        enqueue(.address(address), item: item.id, task: task)
    }

    /// Shortens the address of an item already uploaded.
    func shorten(item id: UUID, with destination: URLShortenerDestination, task: TaskSettings) {
        guard uploadsAllowed(), let item = history.item(id), !item.url.isEmpty else { return }
        run(id, task: task) { [self] service in
            let short = try await service.shorten(item.url, with: destination)
            history.update(id) { $0.shortenedURL = short }
            AfterCapture.copy(short, to: pasteboard)
            return "\(short) copied to clipboard"
        }
    }

    func share(_ address: String, with destination: SharingDestination, task: TaskSettings) {
        guard uploadsAllowed() else { return }
        let service = service(for: task, item: nil)
        Task { @MainActor in
            do {
                if case .open(let page) = try await service.share(address, with: destination), let url = URL(string: page) {
                    NSWorkspace.shared.open(url)
                } else {
                    report("Shared with \(destination.title).")
                }
            } catch {
                report("Sharing failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Running

    private func service(for task: TaskSettings, item: UUID?) -> UploadService {
        let progress: (@Sendable (Double) -> Void)? = item.map { id -> @Sendable (Double) -> Void in
            return { [weak self] value in
                Task { @MainActor in
                    guard let self, case .working(let old) = self.states[id], value - old > 0.01 || value >= 1 else { return }
                    self.states[id] = .working(value)
                    self.app.main.statesChanged()
                }
            }
        }
        let client = HTTPClient(transport: transport ?? URLSessionTransport(settings: model.app), progress: progress)
        let service = UploadService(config: model.uploads, client: client, runner: runner)
        service.textFormat = task.advanced.textFormat
        service.ftpOverride = task.overrideFTP ? task.ftpIndex : nil
        service.customOverride = task.overrideCustomUploader ? task.customUploaderIndex : nil
        service.prompts = Dialogs.uploaderPrompts()
        service.onTokenRefresh = { [weak self] provider, account in
            Task { @MainActor in self?.model.uploads[keyPath: provider.account] = account }
        }
        return service
    }

    private func enqueue(_ content: Content, item id: UUID, task: TaskSettings) {
        run(id, task: task) { [self] service in
            try await perform(content, item: id, task: task, service: service)
        }
    }

    /// Queues work for an item, within the limit on simultaneous uploads.
    private func run(_ id: UUID, task: TaskSettings, _ body: @escaping @MainActor (UploadService) async throws -> String) {
        guard states[id] == nil || isFinished(states[id]) else { return }
        states[id] = .queued
        startTimes[id] = Date()
        if task.advanced.autoClearClipboard { pasteboard.clearContents() }
        let work: () async -> Void = { [self] in
            states[id] = .working(0)
            app.main.statesChanged()
            var attempt = 0
            while true {
                do {
                    let message = try await body(service(for: task, item: id))
                    try Task.checkCancellation()
                    states[id] = nil
                    play(.completed, task: task)
                    notifyCompleted(id, task: task, message: message)
                } catch {
                    if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                        states[id] = .stopped
                    } else if attempt < model.app.maxUploadFailRetry, error is URLError {
                        // Only failures to reach the server are tried again, so nothing is sent twice.
                        attempt += 1
                        DebugLog.write("Retrying after: \(error.localizedDescription)")
                        continue
                    } else {
                        let response = (error as? UploadError)?.response ?? ""
                        states[id] = .failed(response.isEmpty ? error.localizedDescription
                                             : "\(error.localizedDescription)\n\n\(response.prefix(2000))")
                        play(.error, task: task)
                        report("Upload failed: \(error.localizedDescription)")
                    }
                }
                break
            }
            app.main.itemsChanged()
        }
        waiting.append((id, work))
        app.main.statesChanged()
        startWaiting()
    }

    private func isFinished(_ state: TaskState?) -> Bool {
        switch state {
        case .failed, .stopped: return true
        default: return false
        }
    }

    private func startWaiting() {
        let limit = model.app.uploadLimit
        while !waiting.isEmpty, limit <= 0 || active < limit {
            let next = waiting.removeFirst()
            active += 1
            running[next.id] = Task { @MainActor in
                await next.run()
                running[next.id] = nil
                active -= 1
                startWaiting()
            }
        }
    }

    /// Uploads or shortens, then runs the after upload tasks. Returns the notification text.
    private func perform(_ content: Content, item id: UUID, task: TaskSettings, service: UploadService) async throws -> String {
        let destinations = task.destinations
        var result: UploadResult
        var host: String

        func filtered(_ name: String) -> UploaderFilter? { task.upload.uploaderFilters.first { $0.matches(fileName: name) } }
        func customTitle(_ index: Int) -> String {
            let chosen = task.overrideCustomUploader ? task.customUploaderIndex : index
            let list = model.uploads.customUploaders
            return list.indices.contains(chosen) ? list[chosen].title : "Custom uploader"
        }
        func hostName(_ file: FileDestination) -> String {
            file == .custom ? customTitle(model.uploads.customFileUploader) : file.title
        }
        /// A filter sends files with its extensions to its own uploader.
        func filteredUpload(_ filter: UploaderFilter, _ payload: Payload) async throws -> (UploadResult, String)? {
            switch filter.kind {
            case .file:
                guard let destination = FileDestination(rawValue: filter.uploader) else { return nil }
                return (try await service.uploadFile(payload, to: destination), hostName(destination))
            case .image:
                guard let destination = ImageDestination(rawValue: filter.uploader) else { return nil }
                return (try await service.uploadImage(payload, to: destination, fileDestination: destinations.imageFile), destination.title)
            case .text:
                guard let destination = TextDestination(rawValue: filter.uploader) else { return nil }
                return (try await service.uploadText(String(decoding: payload.data, as: UTF8.self), fileName: payload.fileName,
                                                     to: destination, fileDestination: destinations.textFile), destination.title)
            }
        }

        switch content {
        case .image(let payload):
            if let filter = filtered(payload.fileName), let done = try await filteredUpload(filter, payload) {
                (result, host) = done
            } else {
                result = try await service.uploadImage(payload, to: destinations.image, fileDestination: destinations.imageFile)
                host = destinations.image == .fileUploader ? hostName(destinations.imageFile)
                    : destinations.image == .custom ? customTitle(model.uploads.customImageUploader) : destinations.image.title
            }
        case let .text(text, payload):
            if let filter = filtered(payload.fileName), let done = try await filteredUpload(filter, payload) {
                (result, host) = done
            } else {
                result = try await service.uploadText(text, fileName: payload.fileName, to: destinations.text,
                                                      fileDestination: destinations.textFile)
                host = destinations.text == .fileUploader ? hostName(destinations.textFile)
                    : destinations.text == .custom ? customTitle(model.uploads.customTextUploader) : destinations.text.title
            }
        case .file(let payload):
            if let filter = filtered(payload.fileName), let done = try await filteredUpload(filter, payload) {
                (result, host) = done
            } else {
                result = try await service.uploadFile(payload, to: destinations.file)
                host = hostName(destinations.file)
            }
        case .address(let address):
            let short = try await service.shorten(address, with: destinations.shortener)
            result = UploadResult(url: address)
            result.shortenedURL = short
            host = destinations.shortener == .custom ? customTitle(model.uploads.customURLShortener) : destinations.shortener.title
        }
        try Task.checkCancellation()

        var url = TaskText.replaceURL(result.url, settings: task.upload)
        if task.advanced.resultForceHTTPS, url.hasPrefix("http://") { url = "https://" + url.dropFirst(7) }
        if url.isEmpty && result.isURLExpected { throw UploadError("The upload returned no address.", response: result.response) }
        history.update(id) {
            $0.url = url
            $0.thumbnailURL = result.thumbnailURL
            $0.deletionURL = result.deletionURL
            $0.shortenedURL = result.shortenedURL
            $0.host = host
        }
        if model.app.historyCheckURL, url.isEmpty { history.update(id) { $0.persist = false } }
        DebugLog.write("Uploaded to \(host): \(url)")
        guard !url.isEmpty else { return "Sent to \(host)" }

        let after = task.afterUpload
        if case .address = content {} else if after.contains(.useURLShortener)
                    || (task.advanced.autoShortenURLLength > 0 && url.count > task.advanced.autoShortenURLLength) {
            do {
                let short = try await service.shorten(url, with: destinations.shortener)
                history.update(id) { $0.shortenedURL = short }
            } catch {
                report("The link could not be shortened: \(error.localizedDescription)")
            }
        }
        guard let item = history.item(id) else { return url }

        if after.contains(.shareURL) { share(item.link, with: destinations.sharing, task: task) }
        let clipboard = TaskText.format(task.advanced.clipboardContentFormat, item: item,
                                        uploadSeconds: Date().timeIntervalSince(startTimes[id] ?? Date()))
        if after.contains(.copyURLToClipboard) || { if case .address = content { return true } else { return false } }() {
            AfterCapture.copy(clipboard, to: pasteboard)
        }
        if after.contains(.openURL), let target = URL(string: TaskText.format(task.advanced.openURLFormat, item: item)),
           target.scheme?.hasPrefix("http") == true {
            NSWorkspace.shared.open(target)
        }
        if after.contains(.showQRCode) { Dialogs.showQRCode(item.link) }
        if after.contains(.showAfterUploadWindow) {
            Dialogs.showAfterUpload(item, autoClose: task.advanced.autoCloseAfterUploadForm)
        }
        return TaskText.format(task.advanced.balloonTipContentFormat, item: item)
    }

    func stop(_ ids: [UUID]) {
        for id in ids {
            if let position = waiting.firstIndex(where: { $0.id == id }) {
                waiting.remove(at: position)
                states[id] = .stopped
            }
            running[id]?.cancel()
        }
        app.main.statesChanged()
    }

    func stopAll() { stop(waiting.map(\.id) + Array(running.keys)) }

    func forget(_ ids: Set<UUID>) {
        stop(Array(ids))
        ids.forEach { states[$0] = nil }
    }

    /// Waits for every queued upload, for checks.
    func waitUntilIdle() async {
        while !running.isEmpty || !waiting.isEmpty {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
