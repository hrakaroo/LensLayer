import AppKit
import Foundation

struct FeedSettings: Codable, Equatable {
    var endpoint = ""
    var bookmark: Data?
    var filename = ""
    var interval = 30
    var paused = false
    var sample = """
        {
          "symbol": "ACME",
          "price": 142.35
        }
        """
    var path = "$.price"
    var template = "{{value}}"
    var color = "Mint"
    var background = true
    var decimals: Int?
}

struct FeedError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Parsed off the capture queue. The picker also supports keys with dots via JSON Pointer.
struct JSONDocument: @unchecked Sendable {
    let root: Any
    let preview: String
    let fields: [String]
    static let limit = 1_048_576

    init(_ bytes: Data) throws {
        guard bytes.count <= Self.limit else { throw FeedError("JSON exceeds 1 MB.") }
        guard let parsed = try? JSONSerialization.jsonObject(with: bytes, options: .fragmentsAllowed) else {
            throw FeedError("Invalid JSON.")
        }
        root = parsed
        // Keep the source's decimal notation and key order intact.
        preview = String(decoding: bytes.prefix(4000), as: UTF8.self) + (bytes.count > 4000 ? "…" : "")
        var fields = [String]()
        func walk(_ object: Any, _ path: String, _ pointer: String, _ depth: Int) {
            guard depth < 16, fields.count < 80, path.utf8.count <= 512 else { return }
            if let dict = object as? [String: Any] {
                for key in dict.keys.sorted().prefix(80) where fields.count < 80 {
                    let part = key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(
                        of: "/", with: "~1")
                    let ptr = pointer + "/" + part
                    let dotted =
                        !key.isEmpty && key.rangeOfCharacter(from: CharacterSet(charactersIn: ".[]")) == nil
                    walk(dict[key]!, dotted && path.first == "$" ? path + "." + key : ptr, ptr, depth + 1)
                }
            } else if let list = object as? [Any] {
                for (i, item) in list.prefix(80).enumerated() where fields.count < 80 {
                    let ptr = pointer + "/\(i)"
                    walk(item, path.first == "$" ? path + "[\(i)]" : ptr, ptr, depth + 1)
                }
            } else if !(object is NSNull) {
                fields.append(path)
            }
        }
        walk(parsed, "$", "", 0)
        self.fields = fields
    }

    func value(_ path: String, decimals: Int? = nil) throws -> String {
        var object = root
        var keys = [String]()
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { throw FeedError("Enter a field path.") }
        if path.hasPrefix("/") {
            keys = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map {
                $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
            }
        } else {
            var rest = path[...]
            if rest.first == "$" { rest = rest.dropFirst() }
            while !rest.isEmpty {
                if rest.first == "[" {
                    guard let end = rest.firstIndex(of: "]"),
                        let idx = Int(rest[rest.index(after: rest.startIndex)..<end]), idx >= 0
                    else { throw FeedError("Expected [index].") }
                    keys.append(String(idx))
                    rest = rest[rest.index(after: end)...]
                } else {
                    if rest.first == "." { rest = rest.dropFirst() }
                    let key = rest.prefix { !".[]".contains($0) }
                    guard !key.isEmpty else { throw FeedError("Invalid field path.") }
                    keys.append(String(key))
                    rest = rest.dropFirst(key.count)
                }
            }
        }
        for key in keys {
            if let dict = object as? [String: Any], let next = dict[key] {
                object = next
            } else if let array = object as? [Any], let index = Int(key), array.indices.contains(index) {
                object = array[index]
            } else {
                throw FeedError("Field not found.")
            }
        }
        if let string = object as? String { return string }
        if let number = object as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            if let decimals {
                return String(
                    format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), min(8, max(0, decimals)),
                    number.doubleValue)
            }
            return number.stringValue
        }
        if object is NSNull { throw FeedError("Field is null.") }
        throw FeedError("Choose a single value inside this object or array.")
    }
}

private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum JSONReader {
    static func endpoint(_ text: String) throws -> URL {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            let host = url.host, !host.isEmpty, url.user == nil, url.password == nil
        else {
            throw FeedError("Enter an HTTP or HTTPS URL without credentials.")
        }
        return url
    }
    static func http(_ text: String) async throws -> JSONDocument {
        let url = try endpoint(text)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config, delegate: RedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw FeedError("Expected HTTP response.") }
        guard (200...299).contains(http.statusCode) else {
            throw FeedError("HTTP \(http.statusCode). Check the endpoint.")
        }
        guard response.expectedContentLength <= JSONDocument.limit else { throw FeedError("JSON exceeds 1 MB.") }
        var data = Data()
        for try await byte in bytes {
            guard data.count < JSONDocument.limit else { throw FeedError("JSON exceeds 1 MB.") }
            data.append(byte)
        }
        return try JSONDocument(data)
    }

    static func file(_ url: URL) throws -> JSONDocument {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw FeedError("Choose a regular file.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try JSONDocument(handle.read(upToCount: JSONDocument.limit + 1) ?? Data())
    }

    static func read(_ kind: NodeKind, _ settings: FeedSettings) async throws -> JSONDocument {
        switch kind {
        case .http: return try await http(settings.endpoint)
        case .sample: return try JSONDocument(Data(settings.sample.utf8))
        case .file:
            guard let bookmark = settings.bookmark else { throw FeedError("Choose a JSON file.") }
            var stale = false
            let url = try URL(
                resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil,
                bookmarkDataIsStale: &stale)
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            return try file(url)
        default: throw FeedError("Invalid source.")
        }
    }
}

struct FeedStatus {
    var document: JSONDocument?
    var value: String?
    var image: CGImage?
    var error: String?
    var updated: Date?
    var preview: String {
        if let error { return error }
        if let value { return String(value.prefix(4000)) }
        return document?.preview ?? "Refreshing…"
    }
}

/// Source lifetimes follow the active workflow. Results and rendered badges never enter saved JSON.
final class Feeds {
    private struct Job {
        let token: UUID
        let settings: FeedSettings
        let task: Task<Void, Never>
    }
    private var jobs = [UUID: Job]()
    private var current: UUID?
    private(set) var status = [UUID: FeedStatus]()
    var changed: (() -> Void)?
    func cancel() {
        jobs.values.forEach { $0.task.cancel() }
        jobs.removeAll()
        status.removeAll()
        styles.removeAll()
        current = nil
    }
    func sync(_ graph: Workflow, refresh: UUID? = nil) {
        if current != graph.id {
            cancel()
            current = graph.id
        }
        let sources = graph.nodes.filter { $0.kind.outputType == .json }
        for id in Array(jobs.keys) where !sources.contains(where: { $0.id == id }) {
            jobs.removeValue(forKey: id)?.task.cancel()
        }
        status = status.filter { graph.node($0.key) != nil }
        for n in sources {
            let settings = n.options
            let id = n.id
            let previous = jobs[id]?.settings
            if previous == settings, refresh != id { continue }
            jobs.removeValue(forKey: id)?.task.cancel()
            if settings.paused || (n.kind == .http && settings.endpoint.isEmpty)
                || (n.kind == .file && settings.bookmark == nil)
            {
                status[id] = FeedStatus(error: settings.paused ? "Paused" : "Configure source")
                continue
            }
            // Refreshing the same source should keep its badge visible until the result arrives.
            if previous?.endpoint != settings.endpoint || previous?.bookmark != settings.bookmark
                || previous?.sample != settings.sample || status[id]?.document == nil
            {
                status[id] = FeedStatus()
            }
            let token = UUID()
            let task = Task { @MainActor [weak self] in
                repeat {
                    let result: FeedStatus
                    do {
                        let doc = try await JSONReader.read(n.kind, settings)
                        result = FeedStatus(document: doc, updated: Date())
                    } catch {
                        result = FeedStatus(error: error.localizedDescription)
                    }
                    guard !Task.isCancelled, self?.jobs[id]?.token == token else { return }
                    self?.status[id] = result
                    self?.changed?()
                    if !n.kind.polling { return }
                    do { try await Task.sleep(for: .seconds(settings.interval)) } catch { return }
                } while !Task.isCancelled
            }
            jobs[id] = Job(token: token, settings: settings, task: task)
        }
        evaluate(graph)
    }

    func evaluate(_ graph: Workflow) {
        for n in graph.nodes where n.kind == .extract {
            guard let input = n.input, let doc = status[input]?.document else {
                status[n.id] = FeedStatus(error: "Waiting for JSON")
                continue
            }
            do {
                status[n.id] = FeedStatus(value: try doc.value(n.options.path, decimals: n.options.decimals))
            } catch { status[n.id] = FeedStatus(error: error.localizedDescription) }
        }
        for n in graph.nodes where n.kind == .text {
            let o = n.options
            let value = n.input.flatMap { status[$0]?.value }
            guard !o.template.contains("{{value}}") || value != nil else {
                status[n.id] = FeedStatus(error: "Waiting for value")
                continue
            }
            let label = String(
                String(o.template.prefix(320)).replacingOccurrences(
                    of: "{{value}}", with: String((value ?? "").prefix(160))
                ).prefix(
                    160)
            )
            .components(separatedBy: .newlines).joined(separator: " ")
            guard !label.isEmpty else {
                status[n.id] = FeedStatus(error: "Empty text")
                continue
            }
            if status[n.id]?.value == label, styles[n.id] == o { continue }
            styles[n.id] = o
            status[n.id] = FeedStatus(value: label, image: Self.badge(label, o))
        }
        styles = styles.filter { graph.node($0.key)?.kind == .text }
    }
    private var styles = [UUID: FeedSettings]()
    var images: [UUID: CGImage] { status.compactMapValues(\.image) }

    private static func badge(_ text: String, _ settings: FeedSettings) -> CGImage {
        let color: NSColor
        switch settings.color {
        case "White": color = .white
        case "Gold": color = .systemYellow
        case "Coral": color = .systemRed
        default: color = NSColor(srgbRed: 0.4, green: 0.95, blue: 0.8, alpha: 1)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 68, weight: .bold), .foregroundColor: color,
            .paragraphStyle: style,
        ]
        let width = min(3000, ceil((text as NSString).size(withAttributes: attrs).width) + 72)
        return Samples.draw(CGSize(width: width, height: 128)) {
            if settings.background {
                NSColor(srgbRed: 0.035, green: 0.05, blue: 0.085, alpha: 0.88).setFill()
                NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: width, height: 128), xRadius: 24, yRadius: 24)
                    .fill()
            }
            (text as NSString).draw(in: NSRect(x: 36, y: 20, width: width - 70, height: 86), withAttributes: attrs)
        }
    }
}
