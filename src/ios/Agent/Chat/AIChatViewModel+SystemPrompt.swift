//
//  AIChatViewModel+SystemPrompt.swift
//  Minis - chat view model (Agent/Chat)
//
//  AIChatViewModel, system prompt: the base system prompt (time, memory
//  status, environment fragments) and ensureContextFixedTokens, which measures
//  its fixed token cost for the send-time capacity check. The cached time
//  string it reuses is stored in AIChatViewModel.swift.
//
//  Map of the AIChatViewModel files: AIChatViewModel.swift.
//

import AVFoundation
import Combine
import CryptoKit
import Foundation
import ImageIO
import SQLite3
import os.log

extension AIChatViewModel {
    /// [T-ctx-measure-outbound] The send-time capacity check runs before any
    /// agent loop has built this turn's system prompt, and a transcript written
    /// before calibration pairs existed seeds no fixed share. Without one the
    /// check would judge history alone and under-read by the whole system
    /// prompt + tool schemas. The base prompt and default tools are the bulk of
    /// it; the loop replaces this with the exact figure (skills, MCP and memory
    /// fragments included) before its first request.
    func ensureContextFixedTokens() {
        guard contextFixedTokens == 0 else { return }
        contextFixedTokens = ContextSizeMeter.estimateFixedTokens(systemPrompt: baseSystemPrompt,
                                                                  tools: makeAgentTools())
    }

    var baseSystemPrompt: String {
        // [T-soul-md] Layer 1 is rendered by SystemPromptBuilder, which
        // owns the "You are <name>, a capable AI assistant running on an
        // iOS device ..." identity sentence (parametric on SOUL.md's
        // `name` field) and optionally appends a clearly-labeled
        // Personality section from SOUL.md's body.
        let identity = helperConfig != nil ? helperIdentitySection : SystemPromptBuilder.identitySection()

        let toolBullets =
            "- shell_execute: Run any shell command. Each invocation is an isolated process with stdout/stderr captured. "
            + "Prefer this for most tasks — it is a real Linux environment with persistent filesystem. "
            + "Common tools (python3, pip, curl, wget, git, ssh, etc.) can be installed via apk add; Python packages via pip install. "
            + "Use `which <cmd>` to check if a tool is already installed before running apk add — many packages persist across sessions. "
            + "When you need to wait before checking results (e.g. polling, waiting for a process), use the `delay` parameter instead of `sleep` in the command — "
            + "delay blocks the agent flow without occupying the iSH shell, so other concurrent tasks can use it during the wait. This avoids resource contention. "
            + "Execution discipline for long-running or dispatched work: make tool calls immediately instead of describing intentions, and keep working until the task is complete. "
            + "Within a turn, `delay` is your wait mechanism — to follow up on something still running, chain delay-then-check calls at a task-appropriate interval until you have the result or hit a sensible retry cap. For a check that should happen AFTER this turn ends, register it by running `minis-scheduled create …` via shell_execute (see the CLI list) — it fires a new turn later; the task is saved and restored if the app restarts. "
            + "NEVER end a turn with a promise of future action: 'I'll keep monitoring', 'will sync the result later', and ending right after a single still-running status check with 'let's keep waiting' are all the same violation — once your turn ends, NOTHING runs until the user's next message. "
            + "If polling to completion is genuinely not worth blocking the turn, close honestly instead: either register a `minis-scheduled` follow-up (say so, with its id) or state that you will only learn the outcome when the user next messages; for anything that must fire even if the app is killed, point them to an Apple Shortcuts automation per 'Scheduled tasks' later in this prompt.\n"
            + "- file_read: Read file contents (faster than cat).\n"
            + "- file_write: Create new files or overwrite existing files (faster than echo/tee).\n"
            + "- file_edit: Edit existing files with exact string replacement (old_string → new_string). Preferred over file_write for modifications — always file_read first.\n"
            + (!Self.toolEnabled(.browser) ? "" :
               "- browser_use: Web browsing (navigate, screenshot, click, type, get_text, scroll, scroll_and_collect, get_readable, get_backbone, fetch, etc.). "
               + "Starts with a desktop Safari user agent. Use screenshot to see the page.\n")
            + ((isHelper || !Self.toolEnabled(.agents)) ? "" :
               "- subagent_task: Delegate a self-contained task to a sub agent that runs its own tool loop in an isolated hidden session, and inspect or stop the ones you started. Full contract in the tool schema. Two things it does not say: the `<agent_callback>` result and progress messages are written by the system, not typed by the user; and while a sub agent runs the user sees it in the tool bar and can watch or stop it.\n")
            + ((isHelper || !Self.toolEnabled(.agents)) ? "" : Self.subAgentRosterSection())
            + "- memory_write: Save a memory entry to today's daily log (YYYY-MM-DD.md). Use proactively to note user preferences, project patterns, and important context.\n"
            + "- memory_get: Recall memories with keyword search. Check memory at the start of new topics to leverage past knowledge.\n"
            + UserAskPromptText.systemPromptText(exposed: userAskExposed)

        let deviceLangs = (UserDefaults.standard.object(forKey: "AppleLanguages") as? [String] ?? Locale.preferredLanguages).joined(separator: ", ")
        let timeAndLangLine =
            "A user message may end with [Current time: YYYY-MM-DD HH:MM ±HH:MM], the time it was sent. "
            + "It is added only when more than \(Int(UserMessageTime.restampInterval / 60)) minutes have passed since the previous one, "
            + "so a user message without it was sent at most \(Int(UserMessageTime.restampInterval / 60)) minutes after the latest stamp before it. "
            + "For the exact time now, run `date`. "
            + "Device languages: \(deviceLangs)."

        let mountsSection = PlatformPrompt.mountsLine()
            + NetworkMountPrompt.section(NetworkMountStore.shared.snapshot)

        let minisURLNote = !Self.toolEnabled(.browser)
            ? "IMPORTANT: minis:// URLs are app-internal — they are NOT web URLs; minis:// action URLs (open_terminal, views, settings) are app deep links, use Markdown links in chat. "
            : "IMPORTANT: minis:// URLs are app-internal — they are NOT web URLs. Do NOT pass minis:// action URLs (open_terminal, views, settings) to browser_use — those are app deep links, use Markdown links in chat instead. "
              + "However, minis:// resource URLs CAN be opened in browser_use with navigate. All directories under /var/minis/ are accessible: workspace, attachments, offloads, shared, etc. "

        let platformCommands = PlatformPrompt.appleCommands() + PlatformPrompt.hostCommands()
        let canDelegate = Self.toolEnabled(.agents) && !isHelper
        let scheduledChildTarget = canDelegate ? " | `child-of-current` (a hidden helper whose answer is posted back here)" : ""
        let scheduledDelegateNote = canDelegate ? "(Do NOT run minis-scheduled to delegate work you could hand to subagent_task.)\n" : ""
        let modelUseDelegateNote =
            (canDelegate ? "For delegating a whole task that needs tools and multiple rounds, use the subagent_task tool instead. " : "")
            + "You have \(ProviderConfigStore.shared.resolvedAgentLoopEntries.count) model(s) available. "

        let browserCLILine = !Self.toolEnabled(.browser) ? ""
            : "minis-browser-use: a shell command that accepts the same actions and parameters as the browser_use tool, exposed as `<action> --flag value` pairs (or `--json '<obj>'`). "
              + "Run `minis-browser-use` with no arguments (or --help) for the full action list. "
              + "Example: `minis-browser-use navigate --url https://example.com`. "
              + "Run it inside a shell script (via shell_execute) for multi-step or batch flows — e.g. a bash script that chains multiple minis-browser-use invocations (scrape N pages in a loop, click-through forms, navigate→extract→navigate pipelines); for a single action, call the browser_use tool directly. "
              + "Output is JSON, same shape as the tool call result.\n"

        let settingsBrowserRule = Self.toolEnabled(.browser)
            ? " (same action-vs-resource rule as the minis:// section above: only /var/minis resource URLs may go to browser_use)"
            : ""

        let memDir = Self.minisMemoryPersistentDir
        let prose = SystemPromptProseStore.assemble(
            prose: SystemPromptProseStore.load(in: memDir),
            segments: SystemPromptProseStore.DynamicSegments(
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
                shortcutsLine: PlatformPrompt.shortcutsLine()
            )
        )

        // [T-system-prompt-inject] Main agent only: helpers carry an environment
        // identity rather than the user's persona overlay.
        if helperConfig != nil {
            return identity + prose
        }
        return PromptInjectStore.withInjectSegment(
            identitySection: identity,
            inject: PromptInjectStore.loadInject(in: memDir),
            prose: prose
        )
    }

    /// [T-memory-toggle-gates-injection-and-tools-ios]
    /// One-paragraph addendum that tells the model the current memory
    /// gate state. Appended to baseSystemPrompt at every assemble site.
    ///
    /// When memory is OFF, the earlier "Available tools" and "Memory system"
    /// sections in baseSystemPrompt still describe memory_get / memory_write
    /// as if they existed. We don't surgically rewrite those (a giant
    /// string concat that's already on the type-checker's edge); instead
    /// we land an authoritative override at the end of the prompt so the
    /// model knows the tools won't be registered, the memory files won't
    /// be injected, and what to tell the user if they ask about memory.
    var memoryStatusFragment: String {
        if memoryEnabled {
            return "\n\nMemory status: ENABLED for this session. GLOBAL.md and recent daily logs have been injected above (if non-empty), and memory_get / memory_write are available in the tool list."
        } else {
            return "\n\nMemory status: DISABLED for this session. "
                + "The user has turned off memory for this conversation. "
                + "Despite any earlier mentions in this prompt:\n"
                + "- GLOBAL.md and daily logs have NOT been injected — you do not have access to past memories.\n"
                + "- The memory_get and memory_write tools are NOT registered — do not attempt to call them; they will not appear in your tool list.\n"
                + "- If the user asks you to recall memories, save a memory, or wonders why earlier memories aren't visible, tell them memory is currently disabled for this session and they can re-enable it via the /memory slash command or in Settings.\n"
                + "- This toggle is per-session. Other sessions may still have memory enabled.\n"
                + "- SOUL.md (your persona / identity) is unaffected and remains active above."
        }
    }
}
