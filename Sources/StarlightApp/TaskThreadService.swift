import Foundation
import CoreFoundation

struct TaskThreadResult: Equatable {
    let url: String
    /// Append `marker` to the same Markdown task line only when this is true.
    let shouldAppendMarker: Bool
    let marker: String
}

enum TaskThreadError: LocalizedError {
    case invalidTask
    case invalidNoteID
    case invalidMarker(String)
    case wrongAccount
    case invalidResponse(String)
    case commandFailed(String)
    case forwardFailed(threadURL: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .invalidTask: return "Select a Markdown checkbox task."
        case .invalidNoteID: return "The task's note ID is missing."
        case .invalidMarker(let name): return "Invalid Inline \(name) marker on this task."
        case .wrongAccount: return "Inline CLI must be logged in as Dena (user 1900)."
        case .invalidResponse(let name): return "Inline returned an invalid \(name) response."
        case .commandFailed(let detail): return "Inline CLI failed: \(detail)"
        case .forwardFailed(let threadURL, let reason):
            return "Thread created at \(threadURL), but forwarding the source message failed: \(reason)"
        }
    }
}

/// Creates one chat for a checkbox task; the caller persists `marker` in the note.
/// The injected runner is for offline tests; the default runs Dena's logged-in CLI.
struct TaskThreadService {
    typealias Runner = @Sendable ([String]) async throws -> Data
    private let run: Runner

    init(run: @escaping Runner = { try await TaskThreadService.runCLI($0) }) {
        self.run = run
    }

    /// Simple UI entry point; if `shouldAppend`, append ` [thread](\(url.absoluteString))`.
    func thread(for line: String) async throws -> (url: URL, shouldAppend: Bool) {
        let result = try await createOrReuse(for: line)
        guard let url = URL(string: result.url) else { throw TaskThreadError.invalidResponse("thread URL") }
        return (url, result.shouldAppendMarker)
    }

    func thread(forTaskLine line: String, noteID: String) async throws -> TaskThreadResult {
        guard !noteID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TaskThreadError.invalidNoteID }
        return try await createOrReuse(for: line)
    }

    private func createOrReuse(for line: String) async throws -> TaskThreadResult {
        guard let task = Self.capture(#"^[ \t]*[-+*][ \t]+\[[ xX]\][ \t]*(.*)$"#, in: line)?.first else {
            throw TaskThreadError.invalidTask
        }
        // A persisted marker is authoritative; never create another chat on repeat clicks.
        if let existing = Self.capture(#"\[thread\]\(inline://thread\?id=([0-9]+)\)"#, in: task) {
            guard let id = Self.positiveID(existing[0]) else { throw TaskThreadError.invalidMarker("thread") }
            return Self.result(id: id, shouldAppend: false)
        }
        if task.contains("[thread](") || task.contains("inline://thread?") {
            throw TaskThreadError.invalidMarker("thread")
        }

        var source: (String, String)?
        if let ids = Self.capture(#"\[inline\]\(inline://chat/([0-9]+)/message/([0-9]+)\)"#, in: task) {
            guard let chat = Self.positiveID(ids[0]), let message = Self.positiveID(ids[1]) else {
                throw TaskThreadError.invalidMarker("source")
            }
            source = (chat, message)
        } else if task.contains("[inline](") || task.contains("inline://chat/") {
            throw TaskThreadError.invalidMarker("source")
        }

        let title = Self.title(from: task)
        let identity = try await run(["me", "--json", "--compact"])
        guard let user = Self.id(in: identity, nestedKey: "user") else {
            throw TaskThreadError.invalidResponse("account")
        }
        guard user == "1900" else { throw TaskThreadError.wrongAccount }

        // A home thread requires a participant. Invite Dena's existing
        // Ataraxia bot, so she can discuss the task with her agent privately.
        let response = try await run(["chats", "create", "--title", title,
                                      "--participant", "72100", "--json", "--compact"])
        guard let id = Self.id(in: response, nestedKey: "chat") else {
            throw TaskThreadError.invalidResponse("thread")
        }
        if let (chat, message) = source {
            // Linked tasks get their own discussion, with the original message
            // forwarded into it. They are never reply threads on the source.
            do {
                _ = try await run(["messages", "forward", "--from-chat-id", chat,
                                   "--message-id", message, "--to-chat-id", id,
                                   "--json", "--compact"])
            } catch {
                throw TaskThreadError.forwardFailed(threadURL: "inline://thread?id=\(id)",
                                                    reason: error.localizedDescription)
            }
        }
        return Self.result(id: id, shouldAppend: true)
    }

    private static func result(id: String, shouldAppend: Bool) -> TaskThreadResult {
        let url = "inline://thread?id=\(id)"
        return TaskThreadResult(url: url, shouldAppendMarker: shouldAppend,
                                marker: " [thread](\(url))")
    }

    private static func capture(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
        return (1..<match.numberOfRanges).map { (text as NSString).substring(with: match.range(at: $0)) }
    }

    private static func positiveID(_ value: Any?) -> String? {
        let digits: String
        if let value = value as? String { digits = value }
        else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { digits = number.stringValue }
        else { return nil }
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber),
              let id = Int64(digits), id > 0 else { return nil }
        return String(id)
    }

    private static func id(in data: Data, nestedKey: String) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let nested = root[nestedKey] as? [String: Any] {
            return positiveID(nested["id"])
        }
        return positiveID(root["id"])
    }

    private static func title(from task: String) -> String {
        var text = task.replacingOccurrences(of: #"\[(inline|thread)\]\(inline://[^)]*\)"#,
                                              with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#,
                                         with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                   .trimmingCharacters(in: .whitespacesAndNewlines)
        let short = String(text.prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
        return short.isEmpty ? "Starlight task" : short
    }

    private static func runCLI(_ arguments: [String]) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/Users/dena/.local/bin/inline")
                process.arguments = arguments
                var environment = ProcessInfo.processInfo.environment
                environment.removeValue(forKey: "INLINE_TOKEN")
                process.environment = environment
                let output = Pipe()
                process.standardOutput = output
                process.standardError = output
                do {
                    try process.run()
                    // Drain before waiting so even a large CLI error cannot fill the pipe.
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        let detail = String(decoding: data.prefix(600), as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        throw TaskThreadError.commandFailed(detail.isEmpty ? "exit \(process.terminationStatus)" : detail)
                    }
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
