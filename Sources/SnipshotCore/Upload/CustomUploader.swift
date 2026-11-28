// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Ported from ShareX.UploadersLib/CustomUploader. Reads and writes ShareX's .sxcu files.

import Foundation

public struct CustomUploader: Codable, Equatable {
    public enum Body: String, Titled {
        case none = "None", multipart = "MultipartFormData", form = "FormURLEncoded", json = "JSON", xml = "XML", binary = "Binary"
        public var title: String {
            switch self {
            case .none: return "No body"
            case .multipart: return "Form data (multipart/form-data)"
            case .form: return "Form URL encoded (application/x-www-form-urlencoded)"
            case .json: return "JSON (application/json)"
            case .xml: return "XML (application/xml)"
            case .binary: return "Binary"
            }
        }
    }

    public static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE"]
    public static let destinationTypes = [("ImageUploader", "Image uploader"), ("TextUploader", "Text uploader"),
                                          ("FileUploader", "File uploader"), ("URLShortener", "URL shortener"),
                                          ("URLSharingService", "URL sharing service")]
    public static let currentVersion = "22.5.0"

    public var version = CustomUploader.currentVersion
    public var name = ""
    /// Comma separated, as in "ImageUploader, FileUploader".
    public var destinationType = "None"
    public var requestMethod = "POST"
    public var requestURL = ""
    public var parameters: [String: String] = [:]
    public var headers: [String: String] = [:]
    public var body = Body.multipart
    public var arguments: [String: String] = [:]
    public var fileFormName = ""
    public var data = ""
    public var url = ""
    public var thumbnailURL = ""
    public var deletionURL = ""
    public var errorMessage = ""

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case version = "Version", name = "Name", destinationType = "DestinationType", requestMethod = "RequestMethod"
        case requestURL = "RequestURL", parameters = "Parameters", headers = "Headers", body = "Body", arguments = "Arguments"
        case fileFormName = "FileFormName", data = "Data", url = "URL", thumbnailURL = "ThumbnailURL"
        case deletionURL = "DeletionURL", errorMessage = "ErrorMessage"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        func pairs(_ key: CodingKeys) throws -> [String: String] {
            try c.decodeIfPresent([String: String?].self, forKey: key)?.mapValues { $0 ?? "" } ?? [:]
        }
        version = try text(.version)
        name = try text(.name)
        destinationType = try c.decodeIfPresent(String.self, forKey: .destinationType) ?? "None"
        requestMethod = try c.decodeIfPresent(String.self, forKey: .requestMethod)?.uppercased() ?? "POST"
        requestURL = try text(.requestURL)
        parameters = try pairs(.parameters)
        headers = try pairs(.headers)
        body = try c.decodeIfPresent(Body.self, forKey: .body) ?? .none
        arguments = try pairs(.arguments)
        fileFormName = try text(.fileFormName)
        data = try text(.data)
        url = try text(.url)
        thumbnailURL = try text(.thumbnailURL)
        deletionURL = try text(.deletionURL)
        errorMessage = try text(.errorMessage)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func put(_ value: String, _ key: CodingKeys) throws { if !value.isEmpty { try c.encode(value, forKey: key) } }
        try put(version, .version)
        try put(name, .name)
        try c.encode(destinationType, forKey: .destinationType)
        try c.encode(requestMethod, forKey: .requestMethod)
        try put(requestURL, .requestURL)
        if !parameters.isEmpty { try c.encode(parameters, forKey: .parameters) }
        if !headers.isEmpty { try c.encode(headers, forKey: .headers) }
        try c.encode(body, forKey: .body)
        if body == .multipart || body == .form, !arguments.isEmpty { try c.encode(arguments, forKey: .arguments) }
        if body == .multipart { try put(fileFormName, .fileFormName) }
        if body == .json || body == .xml { try put(data, .data) }
        try put(url, .url)
        try put(thumbnailURL, .thumbnailURL)
        try put(deletionURL, .deletionURL)
        try put(errorMessage, .errorMessage)
    }

    public var title: String {
        if !name.isEmpty { return name }
        return URL(string: URLText.fixPrefix(requestURL))?.host ?? "Name"
    }

    public func supports(_ type: String) -> Bool {
        destinationType.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == type }
    }

    public mutating func setSupports(_ type: String, _ enabled: Bool) {
        let chosen = Self.destinationTypes.map(\.0).filter { $0 == type ? enabled : supports($0) }
        destinationType = chosen.isEmpty ? "None" : chosen.joined(separator: ", ")
    }

    // MARK: Files

    private static func compare(_ a: String, _ b: String) -> ComparisonResult { a.compare(b, options: .numeric) }

    /// Reads an .sxcu file, bringing files from ShareX 12.4 to 13.7 up to the current syntax.
    public static func read(_ data: Data) throws -> CustomUploader {
        var uploader: CustomUploader
        do {
            // Files written on Windows often start with a byte order mark.
            let clean = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data[...]
            uploader = try JSONDecoder().decode(CustomUploader.self, from: Data(clean))
        } catch {
            throw UploadError("This is not a custom uploader file.")
        }
        if uploader.version.isEmpty || compare(uploader.version, "12.3.1") != .orderedDescending {
            throw UploadError("Unsupported custom uploader: \(uploader.title)")
        }
        uploader.moveQueryIntoParameters()
        if compare(uploader.version, "13.7.1") != .orderedDescending { uploader.migrateOldSyntax() }
        return uploader
    }

    public func write() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    private mutating func moveQueryIntoParameters() {
        guard let question = requestURL.firstIndex(of: "?") else { return }
        for pair in requestURL[requestURL.index(after: question)...].split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                String($0).removingPercentEncoding ?? String($0)
            }
            if parameters[parts[0]] == nil { parameters[parts[0]] = parts.count > 1 ? parts[1] : "" }
        }
        requestURL = String(requestURL[..<question])
    }

    /// Turns the old `$json:path$` form into `{json:path}`.
    static func migrate(_ input: String) -> String {
        var result = ""
        var opening = true
        var characters = Array(input)[...]
        while let c = characters.popFirst() {
            if c == "$" {
                result.append(opening ? "{" : "}")
                opening.toggle()
            } else if c == "\\" {
                if let next = characters.popFirst() { result.append(next) }
            } else {
                if c == "{" || c == "}" { result.append("\\") }
                result.append(c)
            }
        }
        return result
    }

    private mutating func migrateOldSyntax() {
        requestURL = Self.migrate(requestURL)
        parameters = parameters.mapValues(Self.migrate)
        headers = headers.mapValues(Self.migrate)
        arguments = arguments.mapValues(Self.migrate)
        data = data.replacingOccurrences(of: "$input$", with: "{input}", options: .caseInsensitive)
            .replacingOccurrences(of: "$filename$", with: "{filename}", options: .caseInsensitive)
        url = Self.migrate(url)
        thumbnailURL = Self.migrate(thumbnailURL)
        deletionURL = Self.migrate(deletionURL)
        errorMessage = Self.migrate(errorMessage)
        version = Self.currentVersion
    }
}

/// Questions a custom uploader can put to the user. The defaults answer nothing.
public struct UploaderPrompts: Sendable {
    public var input: @Sendable (_ title: String, _ initial: String) -> String? = { _, _ in nil }
    public var select: @Sendable (_ values: [String]) -> String? = { $0.first }
    public var output: @Sendable (_ title: String, _ text: String) -> Void = { _, _ in }
    public init() {}
}

/// ShareX's `{function:argument|argument}` template syntax. A backslash escapes the next character.
public struct SyntaxParser {
    public var fileName = ""
    public var input = ""
    public var response: HTTPResponse?
    /// Percent encodes the file name and input.
    public var urlEncode = false
    /// Expands `%` name tokens first.
    public var useNameParser = false
    public var prompts = UploaderPrompts()

    public init() {}

    public func parse(_ text: String) throws -> String {
        if text.isEmpty { return "" }
        var source = text
        if useNameParser { source = Self.expandNames(text) }
        let characters = Array(source)
        var end = 0
        return try parse(characters, isFunction: false, start: 0, end: &end)
    }

    /// Applies the name parser to everything except escaped characters.
    static func expandNames(_ text: String) -> String {
        var parser = NameParser(.text)
        var result = ""
        var segment = ""
        var characters = Array(text)[...]
        while let c = characters.popFirst() {
            if c == "\\" {
                result += parser.parse(segment)
                segment = ""
                result.append(c)
                if let next = characters.popFirst() { result.append(next) }
            } else {
                segment.append(c)
            }
        }
        return result + parser.parse(segment)
    }

    private func parse(_ text: [Character], isFunction: Bool, start: Int, end: inout Int) throws -> String {
        var output = ""
        var escaped = false
        var i = start
        while i < text.count {
            let c = text[i]
            if !escaped {
                if c == "{" {
                    var close = 0
                    output += try parse(text, isFunction: true, start: i + 1, end: &close)
                    i = close + 1
                    continue
                } else if c == "}" || c == "|" {
                    break
                } else if c == "\\" {
                    escaped = true
                    i += 1
                    continue
                } else if isFunction && c == ":" {
                    var arguments: [String] = []
                    repeat {
                        var next = 0
                        arguments.append(try parse(text, isFunction: false, start: i + 1, end: &next))
                        i = next
                    } while i < text.count && text[i] == "|"
                    end = i
                    return try call(output, arguments)
                }
            }
            escaped = false
            output.append(c)
            i += 1
        }
        end = i
        return isFunction ? try call(output, []) : output
    }

    private func call(_ name: String, _ arguments: [String]) throws -> String {
        if name.isEmpty { throw UploadError("Function name cannot be empty.") }
        func require(_ count: Int) throws {
            if arguments.count < count { throw UploadError("Function \"\(name)\" needs at least \(count) parameter(s).") }
        }
        let responseText = response?.text ?? ""

        switch name.lowercased() {
        case "response": return responseText
        case "responseurl": return response?.url ?? ""
        case "header":
            try require(1)
            return response?.header(arguments[0]) ?? ""
        case "filename": return urlEncode ? URLText.encode(fileName) : fileName
        case "input": return urlEncode ? URLText.encode(input) : input
        case "base64":
            try require(1)
            return Data(arguments[0].utf8).base64EncodedString()
        case "random":
            try require(2)
            return arguments.randomElement()!
        case "select":
            try require(1)
            let values = arguments.filter { !$0.isEmpty }
            return values.isEmpty ? "" : prompts.select(values) ?? ""
        case "inputbox", "prompt":
            let title = arguments.first ?? "Input"
            guard let answer = prompts.input(title, arguments.count > 1 ? arguments[1] : "") else {
                throw UploadError("The upload was cancelled.")
            }
            return answer
        case "outputbox":
            try require(1)
            let text = arguments.count > 1 ? arguments[1] : arguments[0]
            if !text.isEmpty { prompts.output(arguments.count > 1 ? arguments[0] : "Output", text) }
            return ""
        case "json":
            try require(1)
            let source = arguments.count > 1 ? arguments[0] : responseText
            let path = arguments.count > 1 ? arguments[1] : arguments[0]
            if source.isEmpty || path.isEmpty { return "" }
            return try JSONPath.value(in: source, path: path)
        case "xml":
            try require(1)
            let source = arguments.count > 1 ? arguments[0] : responseText
            let path = arguments.count > 1 ? arguments[1] : arguments[0]
            if source.isEmpty || path.isEmpty { return "" }
            guard let document = try? XMLDocument(xmlString: source), let nodes = try? document.nodes(forXPath: path) else {
                throw UploadError("The XML response or XPath \"\(path)\" is not valid.")
            }
            return nodes.first?.stringValue ?? ""
        case "regex":
            try require(1)
            let source = arguments.count > 2 ? arguments[0] : responseText
            let pattern = arguments.count > 2 ? arguments[1] : arguments[0]
            let group = arguments.count > 2 ? arguments[2] : arguments.count > 1 ? arguments[1] : ""
            if source.isEmpty || pattern.isEmpty { return "" }
            guard let expression = try? NSRegularExpression(pattern: pattern) else {
                throw UploadError("\"\(pattern)\" is not a valid regular expression.")
            }
            guard let match = expression.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) else { return "" }
            var range = match.range
            if let number = Int(group) {
                range = number >= 0 && number < match.numberOfRanges ? match.range(at: number) : NSRange(location: NSNotFound, length: 0)
            } else if !group.isEmpty {
                range = match.range(withName: group)
            }
            return Range(range, in: source).map { String(source[$0]) } ?? ""
        default:
            throw UploadError("Invalid function name: \(name)")
        }
    }
}

/// The part of JSONPath that picks a single value: names, `[0]`, `['name']` and `[-1:]`.
public enum JSONPath {
    public static func value(in source: String, path: String) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: Data(source.utf8), options: .fragmentsAllowed) else {
            throw UploadError("The response is not valid JSON.", response: source)
        }
        var rest = Substring(path)
        if rest.hasPrefix("$") { rest = rest.dropFirst() }
        var current = JSON(root)

        while !rest.isEmpty {
            if rest.first == "." {
                rest = rest.dropFirst()
            } else if rest.first == "[" {
                guard let close = rest.firstIndex(of: "]") else { throw UploadError("Invalid JSON path: \(path)") }
                let inside = rest[rest.index(after: rest.startIndex)..<close].trimmingCharacters(in: .whitespaces)
                rest = rest[rest.index(after: close)...]
                if inside.count >= 2, let quote = inside.first, quote == "'" || quote == "\"", inside.last == quote {
                    current = current[String(inside.dropFirst().dropLast())]
                } else if let index = Int(inside) {
                    current = current[index]
                } else if inside.hasSuffix(":"), let offset = Int(inside.dropLast()), offset < 0 {
                    current = current[current.array.count + offset]
                } else {
                    throw UploadError("This JSON path is not supported: \(path)")
                }
            } else {
                let end = rest.firstIndex { $0 == "." || $0 == "[" } ?? rest.endIndex
                current = current[String(rest[..<end])]
                rest = rest[end...]
            }
        }

        if current.value == nil || current.value is NSNull { return "" }
        guard let text = current.string else { throw UploadError("The JSON path \"\(path)\" does not point to a single value.") }
        return text
    }
}

extension CustomUploader {
    /// What is being sent: a file (also pictures and text as files) or an input string.
    public enum Content {
        case file(Payload)
        case text(String, Payload)
        case address(String)
    }

    private func parser(input: String, fileName: String, names: Bool, prompts: UploaderPrompts) -> SyntaxParser {
        var parser = SyntaxParser()
        parser.input = input
        parser.fileName = fileName
        parser.useNameParser = names
        parser.prompts = prompts
        return parser
    }

    public func request(for content: Content, prompts: UploaderPrompts = UploaderPrompts()) throws -> URLRequest {
        if requestURL.isEmpty { throw UploadError("The request URL must be configured.") }
        var input = ""
        var payload: Payload?
        switch content {
        case .file(let file): payload = file
        case let .text(text, file): input = text; payload = file
        case .address(let address): input = address
        }
        let fileName = payload?.fileName ?? ""

        var address = parser(input: input, fileName: fileName, names: false, prompts: prompts)
        address.urlEncode = true
        let values = parser(input: input, fileName: fileName, names: true, prompts: prompts)
        func parsed(_ pairs: [String: String]) throws -> [(String, String)] {
            try pairs.sorted { $0.key < $1.key }.map { ($0.key, try values.parse($0.value)) }
        }

        let url = URLText.fixPrefix(try address.parse(requestURL))
        var bodyContent = HTTPBody.none
        switch body {
        case .none:
            break
        case .multipart:
            let fields = try parsed(arguments)
            if let payload, !fileFormName.isEmpty {
                bodyContent = .multipart(fields, files: [(fileFormName, payload)])
            } else if case .file = content {
                throw UploadError("The file form name must be configured.")
            } else {
                bodyContent = .multipart(fields, files: [])
            }
        case .form:
            bodyContent = .form(try parsed(arguments))
        case .json, .xml:
            var names = NameParser(.text)
            var text = names.parse(data)
            let isJSON = body == .json
            func escaped(_ value: String) -> String {
                if value.isEmpty { return value }
                if isJSON {
                    let encoded = (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]))
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
                    return String(encoded.dropFirst().dropLast())
                }
                return value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
                    .replacingOccurrences(of: "'", with: "&apos;")
            }
            // One pass, so placeholders inside the input are left alone.
            let replacements = ["{input}": escaped(input), "{filename}": escaped(fileName)]
            var output = ""
            while let found = replacements.keys.compactMap({ key in text.range(of: key, options: .caseInsensitive).map { (key, $0) } })
                    .min(by: { $0.1.lowerBound < $1.1.lowerBound }) {
                output += text[..<found.1.lowerBound]
                output += replacements[found.0]!
                text = String(text[found.1.upperBound...])
            }
            bodyContent = .raw(Data((output + text).utf8), contentType: isJSON ? "application/json" : "application/xml")
        case .binary:
            guard let payload else { throw UploadError("A binary body needs a file.") }
            bodyContent = .raw(payload.data, contentType: "application/octet-stream")
        }

        return try HTTPClient.request(requestMethod, url, query: try parsed(parameters),
                                      headers: Dictionary(try parsed(headers), uniquingKeysWith: { a, _ in a }), body: bodyContent)
    }

    public func result(from response: HTTPResponse, fileName: String, prompts: UploaderPrompts = UploaderPrompts()) throws -> UploadResult {
        var parser = SyntaxParser()
        parser.fileName = fileName
        parser.response = response
        parser.urlEncode = true
        parser.prompts = prompts

        guard response.isSuccess else {
            if !errorMessage.isEmpty, let message = try? parser.parse(errorMessage), !message.isEmpty {
                throw UploadError(message, response: response.text)
            }
            try response.requireSuccess()
            throw response.failure("The upload failed.")
        }

        do {
            var result = UploadResult()
            if url.isEmpty {
                result.url = response.text
            } else {
                result.url = try parser.parse(url)
                if result.url.isEmpty && url.contains("{output:") { result.isURLExpected = false }
            }
            result.thumbnailURL = try parser.parse(thumbnailURL)
            result.deletionURL = try parser.parse(deletionURL)
            result.response = response.text
            return result
        } catch let error as UploadError {
            throw UploadError("Unable to read the response of \(title): \(error.message)", response: response.text)
        }
    }

    public func upload(_ content: Content, client: HTTPClient, prompts: UploaderPrompts = UploaderPrompts()) async throws -> UploadResult {
        let response = try await client.transport.send(request(for: content, prompts: prompts), progress: client.progress)
        let fileName: String
        switch content {
        case .file(let payload): fileName = payload.fileName
        case .text(_, let payload): fileName = payload.fileName
        case .address: fileName = ""
        }
        return try result(from: response, fileName: fileName, prompts: prompts)
    }
}
