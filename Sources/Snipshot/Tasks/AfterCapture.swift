// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// The after capture tasks that copy, save and run actions.

import AppKit
import SnipshotCore

/// What the after capture tasks did with a picture.
struct AfterCaptureResult {
    var fileURL: URL?
    var fileName = ""
    /// The encoded picture, ready to upload.
    var data: Data?
    var errors: [String] = []
    var deleted = false
}

enum AfterCapture {
    struct Request {
        var image: CGImage
        var task: TaskSettings
        /// The name, without extension, for a saved or uploaded file.
        var name: String
        var folder: URL
        /// The destination picked for "Save image to file as...".
        var chosenURL: URL?
        var pasteboard: NSPasteboard
        var revealInFinder = true
        /// Asked when the file exists and the setting says to ask; returns the address to use.
        var resolveExisting: (URL) -> URL? = { FileNames.unique($0) }
    }

    static func copyImage(_ image: CGImage, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        if let png = ImageEncoder.data(image, type: .png) { item.setData(png, forType: .png) }
        if let tiff = ImageEncoder.data(image, type: .tiff) { item.setData(tiff, forType: .tiff) }
        pasteboard.writeObjects([item])
    }

    static func copy(_ text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private static func target(_ url: URL, action: FileExistAction, resolve: (URL) -> URL?) -> URL? {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        switch action {
        case .ask: return resolve(url)
        case .overwrite: return url
        case .uniqueName: return FileNames.unique(url)
        case .cancel: return nil
        }
    }

    /// Copying and saving. Actions, which take time, run between this and `finish`.
    static func save(_ request: Request) -> AfterCaptureResult {
        var result = AfterCaptureResult()
        let tasks = request.task.afterCapture

        if tasks.contains(.copyImageToClipboard) { copyImage(request.image, to: request.pasteboard) }

        guard let encoded = ImageEncoder.screenshot(request.image, settings: request.task.image) else {
            result.errors.append("The picture could not be encoded.")
            return result
        }
        result.data = encoded.data
        result.fileName = "\(request.name).\(encoded.pathExtension)"

        func write(_ data: Data, to url: URL) -> Bool {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                return true
            } catch {
                result.errors.append("Could not save the screenshot: \(error.localizedDescription)")
                return false
            }
        }

        if tasks.contains(.saveImageToFile),
           let url = target(request.folder.appendingPathComponent(result.fileName), action: request.task.image.fileExistAction,
                            resolve: request.resolveExisting),
           write(encoded.data, to: url) {
            result.fileURL = url
            result.fileName = url.lastPathComponent
        }

        if let chosen = request.chosenURL {
            let formats: [String: ImageFileFormat] = ["png": .png, "jpg": .jpeg, "jpeg": .jpeg, "gif": .gif, "bmp": .bmp,
                                                      "tif": .tiff, "tiff": .tiff]
            let format = formats[chosen.pathExtension.lowercased()] ?? .png
            if let data = ImageEncoder.encode(request.image, format: format, jpegQuality: request.task.image.jpegQuality),
               write(data, to: chosen) {
                result.fileURL = chosen
                result.fileName = chosen.lastPathComponent
                result.data = data
            }
        }

        if tasks.contains(.saveThumbnailImageToFile) {
            let settings = request.task.image
            let fits = settings.thumbnailCheckSize
                && request.image.width <= settings.thumbnailWidth && request.image.height <= settings.thumbnailHeight
            if !fits, let small = ImageEncoder.thumbnail(request.image, width: settings.thumbnailWidth, height: settings.thumbnailHeight),
               let data = ImageEncoder.encode(small, format: settings.imageFormat, jpegQuality: settings.jpegQuality) {
                let base = result.fileURL?.deletingPathExtension().lastPathComponent ?? request.name
                let folder = result.fileURL?.deletingLastPathComponent() ?? request.folder
                let url = folder.appendingPathComponent("\(base)\(settings.thumbnailName).\(settings.imageFormat.pathExtension)")
                _ = write(data, to: FileNames.unique(url))
            }
        }

        return result
    }

    /// Runs the enabled actions on a saved file, one after another.
    static func performActions(_ result: inout AfterCaptureResult, programs: [ExternalProgram],
                               runner: CommandRunner = ProcessRunner()) async {
        for program in programs where program.isActive {
            guard let input = result.fileURL, program.accepts(fileName: input.lastPathComponent), !program.path.isEmpty else { continue }
            var output = input
            if !program.outputExtension.isEmpty {
                output = FileNames.unique(input.deletingPathExtension().appendingPathExtension(
                    program.outputExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". "))))
            }
            var executable = (program.path as NSString).expandingTildeInPath
            var arguments = TaskText.arguments(program.args, input: input.path, output: output.path)
            if executable.hasSuffix(".app") {
                // Applications are opened with the file and waited for.
                arguments = ["-W", "-n", "-a", executable, "--args"] + arguments
                executable = "/usr/bin/open"
            }
            do {
                let command = try await runner.run(executable, arguments, input: "")
                if command.status != 0 {
                    result.errors.append("\(program.name) failed with code \(command.status). \(command.error.prefix(200))")
                    continue
                }
            } catch {
                result.errors.append("\(program.name) could not run: \(error.localizedDescription)")
                continue
            }
            if output != input, FileManager.default.fileExists(atPath: output.path) {
                if program.deleteInputFile { try? FileManager.default.trashItem(at: input, resultingItemURL: nil) }
                result.fileURL = output
                result.fileName = output.lastPathComponent
                result.data = nil
            } else if let changed = try? Data(contentsOf: input) {
                result.data = changed
            }
        }
    }

    /// The tasks that follow from a saved file, apart from deleting it.
    static func finish(_ result: AfterCaptureResult, tasks: AfterCaptureTask, pasteboard: NSPasteboard, revealInFinder: Bool) {
        guard let url = result.fileURL else { return }
        if tasks.contains(.copyFileToClipboard) {
            pasteboard.clearContents()
            pasteboard.writeObjects([url as NSURL])
        }
        if tasks.contains(.copyFilePathToClipboard) { copy(url.path, to: pasteboard) }
        if tasks.contains(.copyFolderPathToClipboard) { copy(url.deletingLastPathComponent().path, to: pasteboard) }
        if tasks.contains(.showInExplorer), !tasks.contains(.deleteFile), revealInFinder {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    /// "Delete file locally" runs last, after any upload has read the file. The file goes to the Trash.
    static func delete(_ result: inout AfterCaptureResult) {
        guard let url = result.fileURL else { return }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            result.fileURL = nil
            result.deleted = true
        } catch {
            result.errors.append("Could not delete the file: \(error.localizedDescription)")
        }
    }
}
