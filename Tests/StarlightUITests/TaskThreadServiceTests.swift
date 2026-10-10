import Foundation

// Standalone: swiftc -parse-as-library Sources/StarlightApp/TaskThreadService.swift Tests/StarlightUITests/TaskThreadServiceTests.swift -o /tmp/starlight-task-thread-tests && /tmp/starlight-task-thread-tests
actor ThreadCommandLog {
    private(set) var calls: [[String]] = []
    func record(_ args: [String]) { calls.append(args) }
}

@main
struct TaskThreadServiceTests {
    static func main() async throws {
        try await reusesExistingMarkerWithoutCLI()
        try await simpleEntryPointReusesMarker()
        try await createsIndependentThreadAndForwardsSource()
        try await reportsCreatedThreadWhenForwardFails()
        try await createsPrivateTopLevelThread()
        try await rejectsWrongAccount()
        try await rejectsMalformedSource()
        try await rejectsBadResponse()
        try await stripsLinksAndBoundsTitle()
        print("PASS: TaskThreadService (9 cases; no real Inline threads created)")
    }

    static func reusesExistingMarkerWithoutCLI() async throws {
        let log = ThreadCommandLog()
        let service = TaskThreadService(run: { args in await log.record(args); throw TestFailure.unexpectedCall })
        let result = try await service.thread(forTaskLine: "- [x] Ship [inline](inline://chat/665/message/139) [thread](inline://thread?id=42)", noteID: "daily-note")
        precondition(result.url == "inline://thread?id=42")
        precondition(result.marker == " [thread](inline://thread?id=42)")
        precondition(!result.shouldAppendMarker)
        let calls = await log.calls
        precondition(calls.isEmpty)
    }

    static func simpleEntryPointReusesMarker() async throws {
        let service = TaskThreadService(run: { _ in throw TestFailure.unexpectedCall })
        let result = try await service.thread(for: "- [ ] Review [thread](inline://thread?id=52)")
        precondition(result.url.absoluteString == "inline://thread?id=52" && !result.shouldAppend)
    }

    static func createsIndependentThreadAndForwardsSource() async throws {
        let log = ThreadCommandLog()
        let service = TaskThreadService(run: { args in
            await log.record(args)
            if args.contains("me") { return Data(#"{"id":1900}"#.utf8) }
            if args.contains("create") { return Data(#"{"chat":{"id":521,"parent_chat_id":null,"parent_message_id":null}}"#.utf8) }
            return Data(#"{"messages":[{"id":17}]}"#.utf8)
        })
        let result = try await service.thread(forTaskLine: "- [ ] Follow up [inline](inline://chat/665/message/139)", noteID: "n1")
        precondition(result.url == "inline://thread?id=521" && result.shouldAppendMarker)
        precondition(result.marker == " [thread](inline://thread?id=521)")
        let calls = await log.calls
        precondition(calls.count == 3)
        precondition(calls[0] == ["me", "--json", "--compact"])
        precondition(calls[1] == ["chats", "create", "--title", "Follow up", "--participant", "72100", "--json", "--compact"])
        precondition(calls[2] == ["messages", "forward", "--from-chat-id", "665", "--message-id", "139", "--to-chat-id", "521", "--json", "--compact"])
    }

    static func reportsCreatedThreadWhenForwardFails() async throws {
        let service = TaskThreadService(run: { args in
            if args.contains("me") { return Data(#"{"id":1900}"#.utf8) }
            if args.contains("create") { return Data(#"{"id":521}"#.utf8) }
            throw TaskThreadError.commandFailed("source message unavailable")
        })
        do {
            _ = try await service.thread(forTaskLine: "- [ ] Follow up [inline](inline://chat/665/message/139)", noteID: "n1")
            preconditionFailure("A failed forward must not report success")
        } catch {
            precondition(error.localizedDescription.contains("inline://thread?id=521"))
            precondition(error.localizedDescription.contains("source message unavailable"))
        }
    }

    static func createsPrivateTopLevelThread() async throws {
        let log = ThreadCommandLog()
        let service = TaskThreadService(run: { args in
            await log.record(args)
            return args.contains("me") ? Data(#"{"user":{"id":"1900"}}"#.utf8) : Data(#"{"id":"876"}"#.utf8)
        })
        let result = try await service.thread(forTaskLine: "  * [ ] Prepare brief", noteID: "n2")
        precondition(result.url == "inline://thread?id=876" && result.shouldAppendMarker)
        let calls = await log.calls
        precondition(calls[1] == ["chats", "create", "--title", "Prepare brief", "--participant", "72100", "--json", "--compact"])
        precondition(!calls[1].contains("--public"))
    }

    static func rejectsWrongAccount() async throws {
        let log = ThreadCommandLog()
        let service = TaskThreadService(run: { args in await log.record(args); return Data(#"{"id":1901}"#.utf8) })
        do {
            _ = try await service.thread(forTaskLine: "- [ ] Follow up", noteID: "n1")
            preconditionFailure("Wrong CLI account must fail")
        } catch { precondition(error.localizedDescription.contains("1900")) }
        let calls = await log.calls
        precondition(calls.count == 1)
    }

    static func rejectsMalformedSource() async throws {
        let log = ThreadCommandLog()
        let service = TaskThreadService(run: { args in await log.record(args); throw TestFailure.unexpectedCall })
        for line in ["- [ ] Call [inline](inline://chat/0/message/139)", "- [ ] Call [inline](inline://chat/665/message/oops)", "- [ ] Call [thread](inline://thread?id=oops)", "Just plain text"] {
            do {
                _ = try await service.thread(forTaskLine: line, noteID: "n1")
                preconditionFailure("Invalid task or source must fail: \(line)")
            } catch TestFailure.unexpectedCall { preconditionFailure("Invalid input must not call CLI") }
            catch { /* expected validation error */ }
        }
        let calls = await log.calls
        precondition(calls.isEmpty)
    }

    static func rejectsBadResponse() async throws {
        let service = TaskThreadService(run: { args in
            args.contains("me") ? Data(#"{"id":1900}"#.utf8) : Data(#"{"chat":{"id":0}}"#.utf8)
        })
        do {
            _ = try await service.thread(forTaskLine: "- [ ] Prepare brief", noteID: "n1")
            preconditionFailure("Invalid thread id must fail")
        } catch { precondition(String(describing: error).contains("thread")) }
    }

    static func stripsLinksAndBoundsTitle() async throws {
        let log = ThreadCommandLog()
        let service = TaskThreadService(run: { args in
            await log.record(args)
            return args.contains("me") ? Data(#"{"id":1900}"#.utf8) : Data(#"{"chat":{"id":123}}"#.utf8)
        })
        let line = "- [ ] Review [spec](https://example.org/private) " + String(repeating: "project ", count: 30)
        _ = try await service.thread(forTaskLine: line, noteID: "n1")
        let calls = await log.calls
        let title = calls[1][3]
        precondition(title.count <= 80 && title.hasPrefix("Review spec"))
        precondition(!title.contains("private") && !title.contains("https://"))
    }
}

enum TestFailure: Error { case unexpectedCall }
