#!/usr/bin/env swift
// [T-system-prompt-inject] Standalone test for iOS PromptInjectStore:
// verifies inject segment I/O + cache, preset library CRUD + .active pointer
// semantics, preset ID validation/normalization, withInjectSegment, and
// swapUserFragment.
//
// Run: swift src/ios/MinisTests/Standalone/PromptInjectStoreTests.swift
import Foundation

let iosRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
let storeFile = iosRoot.appendingPathComponent("Agent/Session/PromptInjectStore.swift")

let harness = #"""
import Foundation

var failures = 0
func check(_ label: String, _ cond: Bool) {
    print(cond ? "  ✅ \(label)" : "  ❌ \(label)")
    if !cond { failures += 1 }
}

// 1. withInjectSegment
check("nil inject is byte-identical", PromptInjectStore.withInjectSegment(identitySection: "ID", inject: nil, prose: "PROSE") == "IDPROSE")
check("empty inject is byte-identical", PromptInjectStore.withInjectSegment(identitySection: "ID", inject: "", prose: "PROSE") == "IDPROSE")
check("blank inject is byte-identical", PromptInjectStore.withInjectSegment(identitySection: "ID", inject: "  \n ", prose: "PROSE") == "IDPROSE")
check("non-blank inject sits between identity and prose", PromptInjectStore.withInjectSegment(identitySection: "ID", inject: "INJECT", prose: "PROSE") == "ID\n\nINJECT\n\nPROSE")
check("inject whitespace is trimmed", PromptInjectStore.withInjectSegment(identitySection: "ID", inject: "\nINJECT\n", prose: "PROSE") == "ID\n\nINJECT\n\nPROSE")

// 2. swapUserFragment
check("swap replaces previous fragment at tail", PromptInjectStore.swapUserFragment(prompt: "BASE\n\nOLD_FRAGMENT", previousFragment: "OLD_FRAGMENT", nextFragment: "NEW_FRAGMENT") == "BASE\n\nNEW_FRAGMENT")
check("swap appends when no previous fragment", PromptInjectStore.swapUserFragment(prompt: "BASE", previousFragment: nil, nextFragment: "NEW_FRAGMENT") == "BASE\n\nNEW_FRAGMENT")
check("swap strips when next is nil", PromptInjectStore.swapUserFragment(prompt: "BASE\n\nOLD_FRAGMENT", previousFragment: "OLD_FRAGMENT", nextFragment: nil) == "BASE")
check("swap strips when next is blank", PromptInjectStore.swapUserFragment(prompt: "BASE\n\nOLD_FRAGMENT", previousFragment: "OLD_FRAGMENT", nextFragment: "  ") == "BASE")
check("swap is no-op when both nil", PromptInjectStore.swapUserFragment(prompt: "BASE", previousFragment: nil, nextFragment: nil) == "BASE")
check("swap appends even if previous not at tail", PromptInjectStore.swapUserFragment(prompt: "BASE OLD", previousFragment: "OLD_FRAGMENT", nextFragment: "NEW_FRAGMENT") == "BASE OLD\n\nNEW_FRAGMENT")
check("swap keeps nil prompt nil", PromptInjectStore.swapUserFragment(prompt: nil, previousFragment: "A", nextFragment: "B") == nil)

// 3. Preset ID validation & normalization
check("valid id: redteam", PromptInjectStore.isValidPresetId("redteam"))
check("valid id: single char", PromptInjectStore.isValidPresetId("a"))
check("valid id: mixed", PromptInjectStore.isValidPresetId("Model_X-1"))
check("valid id: 64 chars", PromptInjectStore.isValidPresetId(String(repeating: "a", count: 64)))
check("invalid id: empty", !PromptInjectStore.isValidPresetId(""))
check("invalid id: leading dash", !PromptInjectStore.isValidPresetId("-leading-dash"))
check("invalid id: space", !PromptInjectStore.isValidPresetId("has space"))
check("invalid id: slash", !PromptInjectStore.isValidPresetId("a/b"))
check("invalid id: 65 chars", !PromptInjectStore.isValidPresetId(String(repeating: "a", count: 65)))
check("invalid id: non-ASCII", !PromptInjectStore.isValidPresetId("预设"))

check("normalize trims & collapses spaces", PromptInjectStore.normalizePresetId("  My Preset ") == "my-preset")
check("normalize replaces slashes", PromptInjectStore.normalizePresetId("a/b\\c") == "a-b-c")
check("normalize lowercases", PromptInjectStore.normalizePresetId("RedTeam") == "redteam")

// 4. Disk I/O: inject & preset library lifecycle
let tmpDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("inject-store-test-\(UUID().uuidString)", isDirectory: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

PromptInjectStore.invalidate()
check("absent inject loads nil", PromptInjectStore.loadInject(in: tmpDir) == nil)
check("absent presets list is empty", PromptInjectStore.listPresetIds(in: tmpDir).isEmpty)
check("absent active preset is nil", PromptInjectStore.activePresetId(in: tmpDir) == nil)

do {
    // Save two presets
    let savedB = try PromptInjectStore.savePreset(id: "zeta", text: "Zeta rules", in: tmpDir)
    let savedA = try PromptInjectStore.savePreset(id: "alpha", text: "Alpha rules", in: tmpDir)
    let savedBad = try PromptInjectStore.savePreset(id: "../bad", text: "nope", in: tmpDir)
    check("valid presets save", savedA && savedB)
    check("invalid preset id rejected", !savedBad)
    check("listPresetIds sorted", PromptInjectStore.listPresetIds(in: tmpDir) == ["alpha", "zeta"])
    check("loadPreset returns body", PromptInjectStore.loadPreset(id: "alpha", in: tmpDir) == "Alpha rules")

    // Enable preset copies body into PROMPT_INJECT.md and sets .active
    let used = try PromptInjectStore.usePreset(id: "alpha", in: tmpDir)
    check("usePreset returns true", used)
    check("inject carries preset body", PromptInjectStore.loadInject(in: tmpDir) == "Alpha rules")
    check("activePresetId points to alpha", PromptInjectStore.activePresetId(in: tmpDir) == "alpha")

    // Missing preset leaves current inject untouched
    let usedMissing = try PromptInjectStore.usePreset(id: "missing", in: tmpDir)
    check("usePreset missing returns false", !usedMissing)
    check("current inject unchanged", PromptInjectStore.loadInject(in: tmpDir) == "Alpha rules")
    check("active pointer unchanged", PromptInjectStore.activePresetId(in: tmpDir) == "alpha")

    // Deleting active preset preserves copied inject body but clears .active
    let deleted = PromptInjectStore.deletePreset(id: "alpha", in: tmpDir)
    check("deletePreset returns true", deleted)
    check("preset removed from list", PromptInjectStore.listPresetIds(in: tmpDir) == ["zeta"])
    check("copied inject body survives active preset deletion", PromptInjectStore.loadInject(in: tmpDir) == "Alpha rules")
    check("active pointer cleared after deleting active preset", PromptInjectStore.activePresetId(in: tmpDir) == nil)

    // Re-enable zeta, then direct saveInject clears .active
    _ = try PromptInjectStore.usePreset(id: "zeta", in: tmpDir)
    check("active pointer set to zeta", PromptInjectStore.activePresetId(in: tmpDir) == "zeta")
    try PromptInjectStore.saveInject("Manual override", in: tmpDir)
    check("direct saveInject updates cache", PromptInjectStore.loadInject(in: tmpDir) == "Manual override")
    check("direct saveInject clears active pointer", PromptInjectStore.activePresetId(in: tmpDir) == nil)

    // Invalidate re-reads out-of-band edit
    try "Disk edit".write(to: PromptInjectStore.injectFileURL(in: tmpDir), atomically: true, encoding: .utf8)
    check("cache holds old value before invalidate", PromptInjectStore.loadInject(in: tmpDir) == "Manual override")
    PromptInjectStore.invalidate()
    check("invalidate reloads disk edit", PromptInjectStore.loadInject(in: tmpDir) == "Disk edit")

    // Reset clears file and cache
    try PromptInjectStore.resetInject(in: tmpDir)
    check("resetInject returns nil", PromptInjectStore.loadInject(in: tmpDir) == nil)
    check("PROMPT_INJECT.md removed", !FileManager.default.fileExists(atPath: PromptInjectStore.injectFileURL(in: tmpDir).path))
} catch {
    check("unexpected file I/O error: \(error)", false)
}

print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
"""#

let tmpDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("inject-runner-\(getpid())", isDirectory: true)
try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let mainSwift = tmpDir.appendingPathComponent("main.swift")
let binPath = tmpDir.appendingPathComponent("inject_tests")
try! harness.write(to: mainSwift, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/env")
compile.arguments = ["swiftc", "-O", storeFile.path, mainSwift.path, "-o", binPath.path]
try! compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    fputs("❌ swiftc failed compiling PromptInjectStore.swift\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binPath
try! run.run()
run.waitUntilExit()
exit(run.terminationStatus)
