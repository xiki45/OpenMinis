import Foundation

/// [T-system-prompt-inject] Append-only prompt inject segment + preset library,
/// mirroring Android `PromptInjectStore`.
///
/// Files under the persistent memory directory (beside `SOUL.md`, `GLOBAL.md`,
/// and `SYSTEM_PROMPT.md`):
/// - `PROMPT_INJECT.md`: active inject segment spliced immediately after the
///   Soul identity section and before the prose, main agent only.
/// - `prompts/<id>.md`: preset library. Enabling a preset COPIES its body into
///   `PROMPT_INJECT.md` so prompt assembly has a single source of truth.
/// - `prompts/.active`: id of the currently active preset; cleared when the
///   inject segment is edited directly or reset, or when the active preset is
///   deleted (deletion preserves the already-copied `PROMPT_INJECT.md` body).
enum PromptInjectStore {

    static let fileName = "PROMPT_INJECT.md"
    static let presetsDirName = "prompts"
    static let activeFileName = ".active"

    private static let lock = NSLock()
    private static var cachedInject: String?
    private static var injectLoaded = false
    private static var cachedDirectoryPath: String?

    static func injectFileURL(in memoryDirectory: URL) -> URL {
        memoryDirectory.appendingPathComponent(fileName)
    }

    static func presetsDirURL(in memoryDirectory: URL) -> URL {
        memoryDirectory.appendingPathComponent(presetsDirName, isDirectory: true)
    }

    private static func presetFileURL(id: String, in memoryDirectory: URL) -> URL {
        presetsDirURL(in: memoryDirectory).appendingPathComponent("\(id).md")
    }

    private static func activeFileURL(in memoryDirectory: URL) -> URL {
        presetsDirURL(in: memoryDirectory).appendingPathComponent(activeFileName)
    }

    // MARK: - Inject segment

    /// Active inject segment, or `nil` when absent/blank. Cached per directory.
    static func loadInject(in memoryDirectory: URL) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if injectLoaded && cachedDirectoryPath == memoryDirectory.path {
            return cachedInject
        }
        let loaded = loadInjectRawUnlocked(in: memoryDirectory)
            .flatMap { isBlank($0) ? nil : $0 }
        cachedInject = loaded
        injectLoaded = true
        cachedDirectoryPath = memoryDirectory.path
        return loaded
    }

    /// Raw inject file contents on disk, or `nil` when absent/unreadable.
    static func loadInjectRaw(in memoryDirectory: URL) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loadInjectRawUnlocked(in: memoryDirectory)
    }

    private static func loadInjectRawUnlocked(in memoryDirectory: URL) -> String? {
        let url = injectFileURL(in: memoryDirectory)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              !isDir.boolValue else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Persist `text` as the inject segment verbatim. Blank clears it.
    /// Direct edits make the segment custom and clear the active-preset pointer.
    static func saveInject(_ text: String, in memoryDirectory: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        try writeInjectUnlocked(text, presetId: nil, in: memoryDirectory)
    }

    /// Delete the inject segment and clear the active-preset pointer. Idempotent.
    static func resetInject(in memoryDirectory: URL) throws {
        lock.lock()
        defer { lock.unlock() }
        try resetInjectUnlocked(in: memoryDirectory)
    }

    private static func resetInjectUnlocked(in memoryDirectory: URL) throws {
        let url = injectFileURL(in: memoryDirectory)
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                injectLoaded = false
                cachedInject = nil
                cachedDirectoryPath = nil
                throw error
            }
        }
        clearActivePointerUnlocked(in: memoryDirectory)
        cachedInject = nil
        injectLoaded = true
        cachedDirectoryPath = memoryDirectory.path
    }

    private static func writeInjectUnlocked(_ text: String, presetId: String?, in memoryDirectory: URL) throws {
        if isBlank(text) {
            try resetInjectUnlocked(in: memoryDirectory)
            return
        }
        try writeAtomically(text, to: injectFileURL(in: memoryDirectory))
        cachedInject = text
        injectLoaded = true
        cachedDirectoryPath = memoryDirectory.path
        if let presetId {
            writeActivePointerUnlocked(presetId, in: memoryDirectory)
        } else {
            clearActivePointerUnlocked(in: memoryDirectory)
        }
    }

    /// Drop the in-memory cache so the next `loadInject` re-reads disk.
    static func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        injectLoaded = false
        cachedInject = nil
        cachedDirectoryPath = nil
    }

    // MARK: - Preset library

    /// Matches `^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$` (ASCII only, max 64 chars).
    static func isValidPresetId(_ id: String) -> Bool {
        let utf8 = id.utf8
        guard !utf8.isEmpty, utf8.count <= 64 else { return false }
        var iterator = utf8.makeIterator()
        guard let first = iterator.next(), isASCIIAlnum(first) else { return false }
        while let byte = iterator.next() {
            if !isASCIIAlnum(byte) && byte != 0x5F /* _ */ && byte != 0x2D /* - */ {
                return false
            }
        }
        return true
    }

    private static func isASCIIAlnum(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39)
            || (byte >= 0x41 && byte <= 0x5A)
            || (byte >= 0x61 && byte <= 0x7A)
    }

    /// Best-effort normalization from free-form input: trimmed, lower-cased,
    /// runs of whitespace or slashes collapsed to `-`. Caller must still check
    /// `isValidPresetId(_:)`.
    static func normalizePresetId(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }
        return trimmed.replacingOccurrences(
            of: "[\\s/\\\\]+",
            with: "-",
            options: .regularExpression
        )
    }

    static func listPresetIds(in memoryDirectory: URL) -> [String] {
        let dir = presetsDirURL(in: memoryDirectory)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else {
            return []
        }
        return entries.compactMap { url -> String? in
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isFile, url.lastPathComponent.hasSuffix(".md") else { return nil }
            let id = String(url.lastPathComponent.dropLast(3))
            return isValidPresetId(id) ? id : nil
        }.sorted()
    }

    static func loadPreset(id: String, in memoryDirectory: URL) -> String? {
        guard isValidPresetId(id) else { return nil }
        let url = presetFileURL(id: id, in: memoryDirectory)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              !isDir.boolValue else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Persist `text` as preset `id`. Blank text deletes the preset.
    /// Returns `false` on an invalid id.
    @discardableResult
    static func savePreset(id: String, text: String, in memoryDirectory: URL) throws -> Bool {
        guard isValidPresetId(id) else { return false }
        lock.lock()
        defer { lock.unlock() }
        if isBlank(text) {
            _ = deletePresetUnlocked(id: id, in: memoryDirectory)
            return true
        }
        try writeAtomically(text, to: presetFileURL(id: id, in: memoryDirectory))
        return true
    }

    /// Enable preset `id`: copy its body into `PROMPT_INJECT.md` and point
    /// `.active` at `id`. Returns `false` if the preset is missing or blank,
    /// leaving the current inject segment untouched.
    @discardableResult
    static func usePreset(id: String, in memoryDirectory: URL) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let text = loadPreset(id: id, in: memoryDirectory), !isBlank(text) else {
            return false
        }
        try writeInjectUnlocked(text, presetId: id, in: memoryDirectory)
        return true
    }

    /// Delete preset `id`. If it was active, the copied inject body stays,
    /// while `.active` is cleared so the segment becomes custom.
    @discardableResult
    static func deletePreset(id: String, in memoryDirectory: URL) -> Bool {
        guard isValidPresetId(id) else { return false }
        lock.lock()
        defer { lock.unlock() }
        return deletePresetUnlocked(id: id, in: memoryDirectory)
    }

    private static func deletePresetUnlocked(id: String, in memoryDirectory: URL) -> Bool {
        let url = presetFileURL(id: id, in: memoryDirectory)
        let deleted: Bool
        if FileManager.default.fileExists(atPath: url.path) {
            deleted = (try? FileManager.default.removeItem(at: url)) != nil
        } else {
            deleted = true
        }
        if deleted && activePresetIdUnlocked(in: memoryDirectory) == id {
            clearActivePointerUnlocked(in: memoryDirectory)
        }
        return deleted
    }

    /// Currently active preset id, or `nil` for custom/none.
    static func activePresetId(in memoryDirectory: URL) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return activePresetIdUnlocked(in: memoryDirectory)
    }

    private static func activePresetIdUnlocked(in memoryDirectory: URL) -> String? {
        let url = activeFileURL(in: memoryDirectory)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              !isDir.boolValue,
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return isValidPresetId(id) ? id : nil
    }

    private static func writeActivePointerUnlocked(_ id: String, in memoryDirectory: URL) {
        let url = activeFileURL(in: memoryDirectory)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? id.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func clearActivePointerUnlocked(in memoryDirectory: URL) {
        let url = activeFileURL(in: memoryDirectory)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Pure assembly helpers

    /// Normalize a per-model fragment: trimmed, `nil` when unset or blank.
    static func normalizedUserFragment(_ fragment: String?) -> String? {
        guard let trimmed = fragment?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// `identity + inject + prose` assembly. A nil/blank `inject` returns
    /// `identitySection + prose` byte-for-byte.
    static func withInjectSegment(identitySection: String, inject: String?, prose: String) -> String {
        guard let segment = normalizedUserFragment(inject) else {
            return identitySection + prose
        }
        return identitySection + "\n\n" + segment + "\n\n" + prose
    }

    /// Swap the per-model fragment at the tail of `prompt` for a new model:
    /// strip `"\n\n" + previous` when present, then append `"\n\n" + next`
    /// when non-blank. A `nil` prompt stays `nil`.
    static func swapUserFragment(
        prompt: String?,
        previousFragment: String?,
        nextFragment: String?
    ) -> String? {
        guard var out = prompt else { return nil }
        if let previous = normalizedUserFragment(previousFragment) {
            let suffix = "\n\n" + previous
            if out.hasSuffix(suffix) {
                out.removeLast(suffix.count)
            }
        }
        if let next = normalizedUserFragment(nextFragment) {
            out += "\n\n" + next
        }
        return out
    }

    // MARK: - Helpers

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func writeAtomically(_ text: String, to target: URL) throws {
        let fm = FileManager.default
        let dir = target.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(target.lastPathComponent + ".tmp")
        try text.write(to: tmp, atomically: false, encoding: .utf8)
        do {
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: target)
            }
        } catch {
            try text.write(to: target, atomically: true, encoding: .utf8)
            try? fm.removeItem(at: tmp)
        }
    }
}
