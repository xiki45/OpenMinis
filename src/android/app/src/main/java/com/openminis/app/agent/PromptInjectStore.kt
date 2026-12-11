package com.openminis.app.agent

import android.content.Context
import com.openminis.app.data.model.LLMModel
import com.openminis.app.logging.AppLogger
import java.io.File

/**
 * [T-system-prompt-inject] The append-only prompt segment + preset library,
 * phase 2 of the editable-system-prompt work (see [SystemPromptProseStore]
 * for phase 1, the full-prose replacement).
 *
 * Files, all under `<filesDir>/minis-global/memory/` beside SOUL.md /
 * GLOBAL.md / SYSTEM_PROMPT.md (so the backup exporter that walks that
 * directory carries them):
 *   - `PROMPT_INJECT.md` — the active inject segment. Spliced in by
 *     `ChatViewModel.buildSystemPrompt()` immediately after the SOUL
 *     identity section and before the prose, main agent only (a helper's
 *     identity section is an environment description, not a persona, so
 *     the persona overlay must not be stamped onto it).
 *   - `prompts/<id>.md` — the preset library ("rulesets" in dsh-purge
 *     terminology). Enabling a preset COPIES its body into
 *     `PROMPT_INJECT.md`, mirroring dsh-purge's rules -> prompt-inject.md
 *     flow: at prompt-build time there is exactly one source of truth.
 *   - `prompts/.active` — the enabled preset's id, maintained by this
 *     store so the Settings picker and `system_prompt.active_preset`
 *     agree. Editing the inject segment directly (Settings save or
 *     minis-config) makes it custom and clears the pointer; deleting the
 *     active preset keeps the copied inject body but clears the pointer.
 *
 * Why append instead of replace: a full-prose override freezes at the
 * version it was copied from and goes stale on every upstream rebase
 * (the 1.14 -> 1.15 drift that stranded the old prose attempt), while an
 * append segment rides on top of whatever prose ships. Editing a 21k
 * document in a phone editor is also miserable; editing a paragraph is
 * not.
 *
 * Trust boundary matches [SystemPromptProseStore]: owner-authored text,
 * no injection-pattern scrub, capped only by
 * [SystemPromptProseStore.CHAR_LIMIT] at the write surfaces. The
 * agent-facing path is the SENSITIVE `system_prompt.inject` /
 * `system_prompt.active_preset` minis-config fields.
 *
 * The override-file pattern follows dsh-purge's `prompt-inject.md` +
 * rulesets (https://github.com/YuJunZhiXue/dsh-purge); no dsh-purge
 * prompt text is included.
 */
object PromptInjectStore {

    private const val TAG = "PromptInject"
    private const val FILE_NAME = "PROMPT_INJECT.md"
    private const val PRESETS_DIR_NAME = "prompts"
    private const val ACTIVE_FILE_NAME = ".active"
    private const val MEMORY_SUBDIR = "minis-global/memory"

    private val PRESET_ID_REGEX = Regex("^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$")

    fun injectFileLocation(context: Context): File =
        File(File(context.filesDir, MEMORY_SUBDIR), FILE_NAME)

    fun presetsDirLocation(context: Context): File =
        File(File(context.filesDir, MEMORY_SUBDIR), PRESETS_DIR_NAME)

    private fun presetFile(context: Context, id: String): File =
        File(presetsDirLocation(context), "$id.md")

    private fun activeFileLocation(context: Context): File =
        File(presetsDirLocation(context), ACTIVE_FILE_NAME)

    // -- Inject segment ----------------------------------------------------

    /**
     * In-memory copy, for the same reason as [SystemPromptProseStore]:
     * `buildSystemPrompt()` runs on the main thread twice per send, so the
     * file is read at most once per process (plus once per save/reset,
     * which refresh the cache). Out-of-band edits take effect on the next
     * process start.
     */
    @Volatile
    private var cachedInject: String? = null

    @Volatile
    private var injectLoaded: Boolean = false

    /** The active inject segment, or null when absent/blank. Never reads disk twice. */
    fun loadInject(context: Context): String? {
        if (injectLoaded) return cachedInject
        return synchronized(this) {
            if (injectLoaded) {
                cachedInject
            } else {
                val loaded = loadInjectRaw(context)?.takeIf { it.isNotBlank() }
                cachedInject = loaded
                injectLoaded = true
                loaded
            }
        }
    }

    /** Raw inject file text, or null when absent/unreadable. */
    fun loadInjectRaw(context: Context): String? {
        val file = injectFileLocation(context)
        if (!file.isFile) return null
        return try {
            file.readText()
        } catch (t: Throwable) {
            AppLogger.warning(TAG, "inject load failed: ${t.message}")
            null
        }
    }

    /**
     * Persist [text] as the inject segment (verbatim; no scrub — see class
     * doc). Blank clears it. A direct edit makes the segment custom, so the
     * active-preset pointer is cleared. Length validation is the callers'
     * job ([SystemPromptProseStore.CHAR_LIMIT] at the Settings / config
     * surface).
     */
    fun saveInject(context: Context, text: String) {
        synchronized(this) {
            writeInjectLocked(context, text, presetId = null)
        }
    }

    /** Delete the inject segment and the active-preset pointer. Idempotent. */
    fun resetInject(context: Context) {
        synchronized(this) {
            resetInjectLocked(context)
        }
    }

    private fun resetInjectLocked(context: Context) {
        val file = injectFileLocation(context)
        if (file.exists() && !file.delete()) {
            AppLogger.warning(TAG, "inject reset failed: could not delete ${file.absolutePath}")
            injectLoaded = false
            cachedInject = null
            throw java.io.IOException("Could not delete ${file.name}")
        }
        clearActivePointer(context)
        cachedInject = null
        injectLoaded = true
    }

    private fun writeInjectLocked(context: Context, text: String, presetId: String?) {
        if (text.isBlank()) {
            resetInjectLocked(context)
            return
        }
        val target = injectFileLocation(context)
        target.parentFile?.mkdirs()
        val tmp = File(target.parentFile, "${target.name}.tmp")
        tmp.writeText(text)
        if (!tmp.renameTo(target)) {
            target.writeText(text)
            tmp.delete()
        }
        cachedInject = text
        injectLoaded = true
        if (presetId == null) {
            clearActivePointer(context)
        } else {
            writeActivePointer(context, presetId)
        }
    }

    /** Drop the in-memory cache; the next [loadInject] re-reads disk. */
    fun invalidate() {
        synchronized(this) {
            injectLoaded = false
            cachedInject = null
        }
    }

    // -- Preset library ----------------------------------------------------

    fun isValidPresetId(id: String): Boolean = PRESET_ID_REGEX.matches(id)

    /**
     * Best-effort id from free-form input (the Settings name field):
     * trimmed, lower-cased, whitespace/slashes collapsed to `-`. The
     * result still has to pass [isValidPresetId] before any write.
     */
    fun normalizePresetId(input: String): String =
        input.trim().lowercase().replace(Regex("[\\s/\\\\]+"), "-")

    fun listPresetIds(context: Context): List<String> {
        val dir = presetsDirLocation(context)
        if (!dir.isDirectory) return emptyList()
        return dir.listFiles()
            ?.filter { it.isFile && it.name.endsWith(".md") }
            ?.map { it.name.removeSuffix(".md") }
            ?.filter { isValidPresetId(it) }
            ?.sorted()
            ?: emptyList()
    }

    fun loadPreset(context: Context, id: String): String? {
        if (!isValidPresetId(id)) return null
        val file = presetFile(context, id)
        if (!file.isFile) return null
        return try {
            file.readText()
        } catch (t: Throwable) {
            AppLogger.warning(TAG, "preset load failed: ${t.message}")
            null
        }
    }

    /**
     * Persist [text] as preset [id] (caller supplies an already-validated
     * id). Blank text deletes the preset instead of storing an empty file
     * that could never be enabled. Returns false on an invalid id; true
     * when the preset now holds [text] (or was deleted by a blank write).
     */
    fun savePreset(context: Context, id: String, text: String): Boolean {
        if (!isValidPresetId(id)) return false
        synchronized(this) {
            if (text.isBlank()) {
                deletePresetLocked(context, id)
                return true
            }
            val target = presetFile(context, id)
            target.parentFile?.mkdirs()
            val tmp = File(target.parentFile, "${target.name}.tmp")
            tmp.writeText(text)
            if (!tmp.renameTo(target)) {
                target.writeText(text)
                tmp.delete()
            }
            return true
        }
    }

    /**
     * Enable preset [id]: copy its body into the inject segment and point
     * `.active` at it. Returns false when the preset does not exist (or
     * is blank), leaving the current inject segment untouched.
     */
    fun usePreset(context: Context, id: String): Boolean {
        synchronized(this) {
            val text = loadPreset(context, id)?.takeIf { it.isNotBlank() } ?: return false
            writeInjectLocked(context, text, presetId = id)
            return true
        }
    }

    /**
     * Delete preset [id] from the library. If it was the active preset the
     * copied inject body STAYS (the file is a copy, not a link) but the
     * pointer is cleared — the segment becomes custom.
     */
    fun deletePreset(context: Context, id: String): Boolean {
        if (!isValidPresetId(id)) return false
        synchronized(this) {
            return deletePresetLocked(context, id)
        }
    }

    private fun deletePresetLocked(context: Context, id: String): Boolean {
        val file = presetFile(context, id)
        val deleted = !file.exists() || file.delete()
        if (deleted && activePresetId(context) == id) {
            clearActivePointer(context)
        }
        return deleted
    }

    /** The enabled preset's id, or null meaning "custom / none". */
    fun activePresetId(context: Context): String? {
        val file = activeFileLocation(context)
        if (!file.isFile) return null
        val id = try {
            file.readText().trim()
        } catch (t: Throwable) {
            AppLogger.warning(TAG, "active preset load failed: ${t.message}")
            null
        }
        return id?.takeIf { isValidPresetId(it) }
    }

    private fun writeActivePointer(context: Context, id: String) {
        val target = activeFileLocation(context)
        target.parentFile?.mkdirs()
        try {
            target.writeText(id)
        } catch (t: Throwable) {
            AppLogger.warning(TAG, "active preset write failed: ${t.message}")
        }
    }

    private fun clearActivePointer(context: Context) {
        val file = activeFileLocation(context)
        if (file.exists() && !file.delete()) {
            AppLogger.warning(TAG, "active preset clear failed: could not delete ${file.absolutePath}")
        }
    }

    // -- Pure assembly helpers (unit-tested) -------------------------------

    /** Normalised per-model fragment for [model]: trimmed, null when unset/blank. */
    fun userFragmentOf(model: LLMModel): String? =
        model.userPromptFragment?.trim()?.takeIf { it.isNotEmpty() }

    /**
     * `identity + inject + prose` assembly. A null/blank [inject] returns
     * `identitySection + prose` byte-for-byte (the pre-feature shape).
     */
    fun withInjectSegment(identitySection: String, inject: String?, prose: String): String {
        val segment = inject?.trim()?.takeIf { it.isNotEmpty() } ?: return identitySection + prose
        return identitySection + "\n\n" + segment + "\n\n" + prose
    }

    /**
     * Swap the per-model fragment at the tail of [prompt] for a new model:
     * strip `"\n\n" + previous` when present, then append `"\n\n" + next`
     * when non-blank. Both fragments are normalised (trimmed) by the
     * caller via [userFragmentOf]; blank values are treated as absent.
     * A null prompt stays null.
     */
    fun swapUserFragment(prompt: String?, previousFragment: String?, nextFragment: String?): String? {
        if (prompt == null) return null
        val previous = previousFragment?.trim()?.takeIf { it.isNotEmpty() }
        val next = nextFragment?.trim()?.takeIf { it.isNotEmpty() }
        var out = prompt
        if (previous != null) {
            val suffix = "\n\n" + previous
            if (out.endsWith(suffix)) {
                out = out.removeSuffix(suffix)
            }
        }
        return if (next != null) out + "\n\n" + next else out
    }
}
