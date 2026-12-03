import Foundation
import Darwin

public struct Note: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let isDaily: Bool
    public let modifiedAt: Date
    // Copies share an editing session; separately opened/listed notes do not.
    fileprivate let revisionID = UUID()

    public static func == (lhs: Note, rhs: Note) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.isDaily == rhs.isDaily && lhs.modifiedAt == rhs.modifiedAt
    }
}

public enum NoteStoreError: LocalizedError {
    case invalidTitle
    case titleAlreadyExists
    case externalChange
    public var errorDescription: String? {
        switch self {
        case .invalidTitle: return "Use a short note title without /, \\, :, brackets, or |. Titles cannot be empty or start with a dot."
        case .titleAlreadyExists: return "A note with that title already exists."
        case .externalChange: return "This file changed outside Starlight. Your text is still in the editor. Copy it before reopening the note to avoid losing either version."
        }
    }
}

public final class NoteStore {
    public let directory: URL
    private let fm = FileManager.default
    private var lastRead: [UUID: Data] = [:]
    public init(directory: URL) throws {
        self.directory = directory.standardizedFileURL
        try fm.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }
    public func list() throws -> [Note] {
        let roots = [directory, directory.appendingPathComponent("Daily", isDirectory: true)]
        return try roots.filter { fm.fileExists(atPath: $0.path) }.flatMap {
            try fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey])
        }
            .filter {
                guard $0.pathExtension.lowercased() == "md", !$0.lastPathComponent.hasPrefix(".") else { return false }
                let values = try $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return values.isRegularFile == true && values.isSymbolicLink != true
            }
            .map { try note(at: $0) }
            .sorted { $0.modifiedAt == $1.modifiedAt ? $0.id < $1.id : $0.modifiedAt > $1.modifiedAt }
    }
    public func daily(date: Date = Date()) throws -> Note {
        try withWriterLock {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.calendar = Calendar(identifier: .gregorian)
            format.timeZone = .current
            format.dateFormat = "yyyy-MM-dd"
            let folder = directory.appendingPathComponent("Daily", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(format.string(from: date) + ".md")
            try createExclusively(at: url)
            return try openedNote(at: url)
        }
    }
    public func resolve(title: String) throws -> Note? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return try list().first { $0.title.compare(title, options: [.caseInsensitive]) == .orderedSame }
    }
    public func create(title: String) throws -> Note {
        try withWriterLock {
            let title = try validatedTitle(title)
            if let existing = try resolve(title: title) {
                _ = try read(existing)
                return existing
            }
            let url = directory.appendingPathComponent(title + ".md")
            try createExclusively(at: url)
            return try openedNote(at: url)
        }
    }
    public func rename(_ note: Note, to proposedTitle: String) throws -> Note {
        try withWriterLock {
            let title = try validatedTitle(proposedTitle)
            guard !note.isDaily else { throw NoteStoreError.invalidTitle }
            if title == note.title { return note }
            let oldURL = directory.appendingPathComponent(note.id)
            let newURL = directory.appendingPathComponent(title + ".md")
            let current = try Data(contentsOf: oldURL)
            guard lastRead[note.revisionID] == current else { throw NoteStoreError.externalChange }
            guard try resolve(title: title) == nil else { throw NoteStoreError.titleAlreadyExists }
            try fm.moveItem(at: oldURL, to: newURL)
            lastRead[note.revisionID] = nil
            return try openedNote(at: newURL)
        }
    }
    /// Recoverable from the Trash; nothing is deleted outright.
    public func trash(_ note: Note) throws {
        try withWriterLock {
            try fm.trashItem(at: directory.appendingPathComponent(note.id), resultingItemURL: nil)
            lastRead[note.revisionID] = nil
        }
    }
    /// Removes a note only while its file is still empty; returns whether it did.
    @discardableResult
    public func deleteIfEmpty(_ note: Note) throws -> Bool {
        try withWriterLock {
            let url = directory.appendingPathComponent(note.id)
            guard try Data(contentsOf: url).isEmpty else { return false }
            try fm.removeItem(at: url)
            lastRead[note.revisionID] = nil
            return true
        }
    }
    private func validatedTitle(_ proposedTitle: String) throws -> String {
        let title = proposedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet(charactersIn: "/\\:[]|").union(.controlCharacters)
        guard !title.isEmpty, !title.hasPrefix("."), title.utf8.count <= 180,
              title.rangeOfCharacter(from: forbidden) == nil else { throw NoteStoreError.invalidTitle }
        return title
    }
    public func read(_ note: Note) throws -> String {
        let data = try Data(contentsOf: directory.appendingPathComponent(note.id))
        guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        // Reading intentionally reopens this session, not other editors' baselines.
        lastRead[note.revisionID] = data
        return text
    }
    /// Returns the text now on disk. It differs from `text` only when an outside
    /// edit to another part of the note was merged in.
    @discardableResult
    public func save(_ text: String, for note: Note) throws -> String {
        try withWriterLock {
            let url = directory.appendingPathComponent(note.id)
            guard let previous = lastRead[note.revisionID] else { throw NoteStoreError.externalChange }
            let current = try Data(contentsOf: url)
            var data = Data(text.utf8)
            if previous != current && data != current {
                guard let base = String(data: previous, encoding: .utf8),
                      let theirs = String(data: current, encoding: .utf8),
                      let merged = Self.merge(base: base, ours: text, theirs: theirs) else {
                    throw NoteStoreError.externalChange
                }
                data = Data(merged.utf8)
            }
            if data != current { try data.write(to: url, options: .atomic) }
            lastRead[note.revisionID] = data
            return String(decoding: data, as: UTF8.self)
        }
    }
    /// Combines two edits of `base` when they change separate parts of it, such
    /// as a to-do an agent appended while the user typed above it. Edits that
    /// overlap or meet at the same spot return nil.
    static func merge(base: String, ours: String, theirs: String) -> String? {
        let base = Array(base)
        func edit(_ other: [Character]) -> (start: Int, end: Int, replacement: ArraySlice<Character>) {
            var start = 0
            while start < base.count, start < other.count, base[start] == other[start] { start += 1 }
            var tail = 0
            while tail < base.count - start, tail < other.count - start,
                  base[base.count - 1 - tail] == other[other.count - 1 - tail] { tail += 1 }
            return (start, base.count - tail, other[start..<(other.count - tail)])
        }
        var first = edit(Array(ours)), second = edit(Array(theirs))
        if first.start > second.start { swap(&first, &second) }
        guard first.end < second.start else { return nil }
        return String(base[..<first.start] + first.replacement + base[first.end..<second.start]
                      + second.replacement + base[second.end...])
    }
    // Keep this sidecar in place: unlinking it could split writers across locks.
    // Advisory locking coordinates Starlight writers, not arbitrary external apps.
    private func withWriterLock<T>(_ body: () throws -> T) throws -> T {
        let fd = open(directory.appendingPathComponent(".starlight.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
    private func openedNote(at url: URL) throws -> Note {
        let note = try note(at: url)
        _ = try read(note)
        return note
    }
    private func createExclusively(at url: URL) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        if fd >= 0 { close(fd); return }
        guard errno == EEXIST else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteFileExists)
        }
    }
    private func note(at url: URL) throws -> Note {
        let values = try url.resourceValues(forKeys: [.contentModificationDateKey])
        let daily = url.deletingLastPathComponent().lastPathComponent == "Daily"
        return Note(id: (daily ? "Daily/" : "") + url.lastPathComponent, title: url.deletingPathExtension().lastPathComponent, isDaily: daily, modifiedAt: values.contentModificationDate ?? .distantPast)
    }
}
