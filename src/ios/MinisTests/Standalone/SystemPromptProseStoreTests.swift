#!/usr/bin/env swift
// [T-system-prompt-prose] Standalone test for iOS SystemPromptProseStore:
// verifies token integrity of defaultContent, assemble splice order &
// deleted-token fallbacks, charLimit enforcement, and disk I/O + caching.
//
// Run: swift src/ios/MinisTests/Standalone/SystemPromptProseStoreTests.swift
import Foundation

let iosRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
let storeFile = iosRoot.appendingPathComponent("Agent/Session/SystemPromptProseStore.swift")

let harness = #"""
import Foundation

var failures = 0
func check(_ label: String, _ cond: Bool) {
    print(cond ? "  ✅ \(label)" : "  ❌ \(label)")
    if !cond { failures += 1 }
}

func makeSegments(
    toolBullets: String = "TOOL_BULLETS_SENTINEL",
    timeAndLangLine: String = "TIME_LANG_SENTINEL",
    mountsSection: String = "MOUNTS_SENTINEL",
    minisURLNote: String = "MINIS_URL_NOTE_SENTINEL ",
    platformCommands: String = "PLATFORM_COMMANDS_SENTINEL\n",
    scheduledChildTarget: String = " | `child-of-current`",
    scheduledDelegateNote: String = "(SCHEDULED_DELEGATE_SENTINEL)\n",
    modelUseDelegateNote: String = "MODEL_DELEGATE_SENTINEL ",
    browserCLILine: String = "BROWSER_CLI_SENTINEL\n",
    settingsBrowserRule: String = " (SETTINGS_BROWSER_SENTINEL)",
    shortcutsLine: String = "SHORTCUTS_SENTINEL "
) -> SystemPromptProseStore.DynamicSegments {
    SystemPromptProseStore.DynamicSegments(
        toolBullets: toolBullets,
        timeAndLangLine: timeAndLangLine,
        mountsSection: mountsSection,
        minisURLNote: minisURLNote,
        platformCommands: platformCommands,
        scheduledChildTarget: scheduledChildTarget,
        scheduledDelegateNote: scheduledDelegateNote,
        modelUseDelegateNote: modelUseDelegateNote,
        browserCLILine: browserCLILine,
        settingsBrowserRule: settingsBrowserRule,
        shortcutsLine: shortcutsLine
    )
}

// 1. Token integrity in defaultContent
let allTokens = [
    SystemPromptProseStore.tokenToolBullets,
    SystemPromptProseStore.tokenTimeAndLangLine,
    SystemPromptProseStore.tokenMountsSection,
    SystemPromptProseStore.tokenMinisURLNote,
    SystemPromptProseStore.tokenPlatformCommands,
    SystemPromptProseStore.tokenScheduledChildTarget,
    SystemPromptProseStore.tokenScheduledDelegateNote,
    SystemPromptProseStore.tokenModelUseDelegateNote,
    SystemPromptProseStore.tokenBrowserCLILine,
    SystemPromptProseStore.tokenSettingsBrowserRule,
    SystemPromptProseStore.tokenShortcutsLine,
]
for token in allTokens {
    let occurrences = SystemPromptProseStore.defaultContent.components(separatedBy: token).count - 1
    check("defaultContent carries \(token) exactly once", occurrences == 1)
}

// 2. Assemble splices all tokens in expected order
let assembled = SystemPromptProseStore.assemble(
    prose: SystemPromptProseStore.defaultContent,
    segments: makeSegments()
)
for token in allTokens {
    check("assembled output removes \(token)", !assembled.contains(token))
}
check("tool bullets anchor preserved", assembled.contains("Available tools:\nTOOL_BULLETS_SENTINEL\nTIME_LANG_SENTINEL\n\nShared directory"))
check("mounts anchor preserved", assembled.contains("Daily memory log.\nMOUNTS_SENTINEL\nMinis manual:"))
check("minis URL note anchor preserved", assembled.contains("MINIS_URL_NOTE_SENTINEL The built-in browser"))
check("platform commands anchor preserved", assembled.contains("PLATFORM_COMMANDS_SENTINEL\nminis-open <url-or-path>:"))
check("scheduled delegate anchors preserved", assembled.contains(" | `child-of-current`. `create`") && assembled.contains("Run --help for details.\n(SCHEDULED_DELEGATE_SENTINEL)\nminis-model-use:"))
check("model-use delegate anchor preserved", assembled.contains("one specific model. MODEL_DELEGATE_SENTINEL Run `minis-model-use list`"))
check("browser CLI anchor preserved", assembled.contains("BROWSER_CLI_SENTINEL\nInteractive terminal:"))
check("settings browser rule anchor preserved", assembled.contains("Markdown links in chat (SETTINGS_BROWSER_SENTINEL).\n"))
check("shortcuts line anchor preserved", assembled.contains("SHORTCUTS_SENTINEL (Waiting or polling WITHIN"))

// 3. Deleted-token fallbacks
let withoutTools = SystemPromptProseStore.defaultContent
    .replacingOccurrences(of: SystemPromptProseStore.tokenToolBullets, with: "")
let assembledNoTools = SystemPromptProseStore.assemble(prose: withoutTools, segments: makeSegments())
check("missing TOOL_BULLETS prepends tool bullets", assembledNoTools.hasPrefix("TOOL_BULLETS_SENTINEL\n\nYou should proactively"))

let withoutShortcuts = SystemPromptProseStore.defaultContent
    .replacingOccurrences(of: SystemPromptProseStore.tokenShortcutsLine, with: "")
let assembledNoShortcuts = SystemPromptProseStore.assemble(prose: withoutShortcuts, segments: makeSegments())
check("missing non-tool token re-appends at end", assembledNoShortcuts.hasSuffix("\n\nSHORTCUTS_SENTINEL "))

let withoutModelNote = SystemPromptProseStore.defaultContent
    .replacingOccurrences(of: SystemPromptProseStore.tokenModelUseDelegateNote, with: "")
let assembledBlankNote = SystemPromptProseStore.assemble(
    prose: withoutModelNote,
    segments: makeSegments(modelUseDelegateNote: "")
)
check("missing token with blank value does not append trailing blank lines", !assembledBlankNote.hasSuffix("\n\n"))

// 4. charLimit checks
check("exact charLimit is allowed", !SystemPromptProseStore.isOverLimit(String(repeating: "x", count: SystemPromptProseStore.charLimit)))
check("charLimit + 1 is over limit", SystemPromptProseStore.isOverLimit(String(repeating: "x", count: SystemPromptProseStore.charLimit + 1)))
check("defaultContent fits within charLimit", !SystemPromptProseStore.isOverLimit(SystemPromptProseStore.defaultContent))

// 5. Disk I/O, caching, save/reset/invalidate
let tmpDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("prose-store-test-\(UUID().uuidString)", isDirectory: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

SystemPromptProseStore.invalidate()
check("absent file loads defaultContent", SystemPromptProseStore.load(in: tmpDir) == SystemPromptProseStore.defaultContent)
check("absent file isCustom == false", !SystemPromptProseStore.isCustom(in: tmpDir))

do {
    try SystemPromptProseStore.save("Custom prose {{TOOL_BULLETS}}", in: tmpDir)
    check("save updates load cache", SystemPromptProseStore.load(in: tmpDir) == "Custom prose {{TOOL_BULLETS}}")
    check("save sets isCustom == true", SystemPromptProseStore.isCustom(in: tmpDir))
    check("file exists on disk", FileManager.default.fileExists(atPath: SystemPromptProseStore.fileURL(in: tmpDir).path))

    // Out-of-band edit requires invalidate() to take effect
    try "Out-of-band edit".write(to: SystemPromptProseStore.fileURL(in: tmpDir), atomically: true, encoding: .utf8)
    check("cached value stays until invalidate", SystemPromptProseStore.load(in: tmpDir) == "Custom prose {{TOOL_BULLETS}}")
    SystemPromptProseStore.invalidate()
    check("invalidate reloads disk value", SystemPromptProseStore.load(in: tmpDir) == "Out-of-band edit")

    // Saving defaultContent or blank deletes the override file
    try SystemPromptProseStore.save(SystemPromptProseStore.defaultContent, in: tmpDir)
    check("saving defaultContent removes file", !FileManager.default.fileExists(atPath: SystemPromptProseStore.fileURL(in: tmpDir).path))
    check("isCustom false after saving defaultContent", !SystemPromptProseStore.isCustom(in: tmpDir))

    try SystemPromptProseStore.save("Another custom", in: tmpDir)
    try SystemPromptProseStore.save("   \n\t ", in: tmpDir)
    check("saving blank removes file", !FileManager.default.fileExists(atPath: SystemPromptProseStore.fileURL(in: tmpDir).path))
    check("load falls back to defaultContent after blank save", SystemPromptProseStore.load(in: tmpDir) == SystemPromptProseStore.defaultContent)

    // Idempotent reset on absent file
    try SystemPromptProseStore.reset(in: tmpDir)
    check("idempotent reset succeeds", !SystemPromptProseStore.isCustom(in: tmpDir))
} catch {
    check("unexpected file I/O error: \(error)", false)
}

print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
"""#

let tmpDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("prose-runner-\(getpid())", isDirectory: true)
try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let mainSwift = tmpDir.appendingPathComponent("main.swift")
let binPath = tmpDir.appendingPathComponent("prose_tests")
try! harness.write(to: mainSwift, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/env")
compile.arguments = ["swiftc", "-O", storeFile.path, mainSwift.path, "-o", binPath.path]
try! compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    fputs("❌ swiftc failed compiling SystemPromptProseStore.swift\n", stderr)
    exit(1)
}

let run = Process()
run.executableURL = binPath
try! run.run()
run.waitUntilExit()
exit(run.terminationStatus)
