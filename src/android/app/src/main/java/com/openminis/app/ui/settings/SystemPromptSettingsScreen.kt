package com.openminis.app.ui.settings

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openminis.app.R
import androidx.compose.material3.OutlinedTextField
import androidx.compose.ui.Alignment
import com.openminis.app.agent.PromptInjectStore
import com.openminis.app.agent.SystemPromptProseStore
import com.openminis.app.ui.components.MinisButton
import com.openminis.app.ui.components.MinisOutlinedButton
import com.openminis.app.ui.components.MinisTextButton
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * [T-system-prompt-prose] Settings page for the editable static prose of the
 * agent's system prompt (the `SYSTEM_PROMPT.md` override consulted by
 * `SystemPromptProseStore` at prompt-build time).
 *
 * Scope is deliberately narrow: only the paragraph-level guidance (runtime
 * notes, shared-directory listing, minis:// scheme, file-creation rules,
 * tool-call style, tone-and-style, Android framework commands, environment
 * variables, scheduled tasks) can be edited here. The SOUL identity block,
 * the skill/MCP fragments and the runtime-context suffix are assembled by
 * the app; the tool bullet list and the other dynamic segments live behind
 * `{{TOKEN}}` anchors in the text and are spliced back in at build time
 * (see `SystemPromptProseStore.assemble`).
 *
 * [T-system-prompt-inject] Below the prose editor sit the phase-2 surfaces:
 * the append-only inject segment editor (saved immediately) and the preset
 * library (enable / save-as / delete), both backed by [PromptInjectStore].
 *
 * Layout mirrors [SoulSettingsScreen]: one section with a monospace editor,
 * a character counter against `SystemPromptProseStore.CHAR_LIMIT`, a "Reset
 * to Default" that deletes the override file, and an unsaved-changes guard
 * on the way out. Unlike SOUL.md there is no injection-pattern rejection
 * and no language-aware cap — this file IS the system prompt, authored by
 * the device owner (see the trust-boundary note in SystemPromptProseStore).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SystemPromptSettingsScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var body by remember { mutableStateOf("") }
    var loaded by remember { mutableStateOf(false) }
    var showRestoreDialog by remember { mutableStateOf(false) }
    var showDiscardDialog by remember { mutableStateOf(false) }
    var saveError by remember { mutableStateOf<String?>(null) }

    // [T-system-prompt-prose] What was loaded from disk, kept so "has the user
    // changed anything" is a value comparison rather than a boolean set by
    // every onValueChange (type a character, delete it, and a flag would
    // still report dirty). Null until the initial load completes, so the
    // screen never opens already dirty.
    var baseline by remember { mutableStateOf<String?>(null) }

    // [T-system-prompt-inject] Inject segment editor state. Unlike the prose
    // above (app-bar Save, deferred), the inject segment saves immediately
    // from its own buttons — it is a small overlay, and presets act on the
    // saved segment, so a deferred save would make preset state lie.
    var injectBody by remember { mutableStateOf("") }
    var injectBaseline by remember { mutableStateOf("") }
    var injectLoaded by remember { mutableStateOf(false) }
    var presetIds by remember { mutableStateOf<List<String>>(emptyList()) }
    var activePresetId by remember { mutableStateOf<String?>(null) }
    var presetName by remember { mutableStateOf("") }
    var presetNameInvalid by remember { mutableStateOf(false) }
    var presetPendingDelete by remember { mutableStateOf<String?>(null) }
    var presetPendingOverwrite by remember { mutableStateOf<String?>(null) }

    fun refreshLibrary() {
        scope.launch {
            val snapshot = withContext(Dispatchers.IO) {
                PromptInjectStore.listPresetIds(context) to PromptInjectStore.activePresetId(context)
            }
            presetIds = snapshot.first
            activePresetId = snapshot.second
        }
    }

    fun reloadInjectFromDisk() {
        scope.launch {
            val raw = withContext(Dispatchers.IO) { PromptInjectStore.loadInjectRaw(context) ?: "" }
            injectBody = raw
            injectBaseline = raw
            injectLoaded = true
            refreshLibrary()
        }
    }

    LaunchedEffect(Unit) {
        val initial = withContext(Dispatchers.IO) {
            SystemPromptProseStore.loadRaw(context) ?: SystemPromptProseStore.DEFAULT_CONTENT
        }
        body = initial
        baseline = initial
        loaded = true
        reloadInjectFromDisk()
    }

    val overLimit by remember(body) {
        derivedStateOf { SystemPromptProseStore.isOverLimit(body) }
    }
    val isProseDirty = loaded && baseline != null && body != baseline
    val isInjectDirty = injectLoaded && injectBody != injectBaseline
    val isAnyDirty = isProseDirty || isInjectDirty

    val save: () -> Unit = {
        scope.launch {
            try {
                withContext(Dispatchers.IO) { SystemPromptProseStore.save(context, body) }
                baseline = body
                // Stay on screen if the inject editor still has unsaved edits so
                // saving the prose never silently discards them.
                if (!isInjectDirty) onBack()
            } catch (t: Throwable) {
                saveError = t.message ?: "save failed"
            }
        }
        Unit
    }

    fun commitSavePreset(id: String) {
        scope.launch {
            try {
                val updatedActive = withContext(Dispatchers.IO) {
                    PromptInjectStore.savePreset(context, id, injectBody)
                    // Keep PROMPT_INJECT.md in sync when overwriting the active preset.
                    val isActive = PromptInjectStore.activePresetId(context) == id
                    if (isActive) {
                        PromptInjectStore.usePreset(context, id)
                    }
                    isActive
                }
                presetName = ""
                if (updatedActive) reloadInjectFromDisk() else refreshLibrary()
            } catch (t: Throwable) {
                saveError = t.message ?: "save failed"
            }
        }
    }

    // Leaving with unsaved edits asks first. One lambda feeds both the app
    // bar's back arrow and the system back gesture so they cannot disagree.
    val attemptBack: () -> Unit = {
        if (isAnyDirty) showDiscardDialog = true else onBack()
    }
    BackHandler(enabled = isAnyDirty) { showDiscardDialog = true }

    SettingsScaffold(
        title = stringResource(R.string.system_prompt_settings_title),
        onBack = attemptBack,
        actions = {
            // Save lives in the app bar, where a top-level commit action
            // belongs and where it stays reachable without scrolling the
            // (long) prompt editor to the bottom.
            MinisTextButton(
                onClick = save,
                enabled = loaded && isProseDirty && !overLimit,
            ) { Text(stringResource(R.string.system_prompt_save)) }
        },
    ) {
        SettingsSection(
            header = stringResource(R.string.system_prompt_section_prose),
            footer = stringResource(R.string.system_prompt_prose_footer),
        ) {
            Column(modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) {
                // [T-android-editor-keyboard-overlap] Mirrors SoulSettingsScreen:
                // the page scrolls and pads for the keyboard (SettingsScaffold);
                // this field asks it to keep the caret's line in view.
                com.openminis.app.ui.components.DocumentEditorField(
                    value = body,
                    onValueChange = { body = it },
                    modifier = Modifier.fillMaxWidth(),
                    textStyle = MaterialTheme.typography.bodyMedium.copy(
                        fontFamily = FontFamily.Monospace,
                    ),
                    placeholder = stringResource(R.string.system_prompt_prose_placeholder),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp),
                    outlined = true,
                    ownScroll = false,
                    minHeight = 240.dp,
                )
                Spacer(Modifier.height(6.dp))
                val warnColor: Color =
                    if (overLimit) Color(0xFFFF3B30)
                    else MaterialTheme.colorScheme.onSurfaceVariant
                val indicatorText: String = if (overLimit) {
                    stringResource(
                        R.string.system_prompt_over_limit,
                        body.length,
                        SystemPromptProseStore.CHAR_LIMIT,
                    )
                } else {
                    stringResource(
                        R.string.system_prompt_count_chars,
                        body.length,
                        SystemPromptProseStore.CHAR_LIMIT,
                    )
                }
                Text(
                    text = indicatorText,
                    fontSize = 12.sp,
                    color = warnColor,
                )
                Spacer(Modifier.height(8.dp))
                // [T-system-prompt-prose] Scoped directly inside the prose
                // section so it is unmistakable that Reset only affects prose,
                // not the inject segment or preset library below.
                MinisOutlinedButton(
                    onClick = { showRestoreDialog = true },
                    modifier = Modifier.fillMaxWidth(),
                ) { Text(stringResource(R.string.system_prompt_restore_default)) }
            }
        }

        // [T-system-prompt-inject] Append segment, saved immediately.
        SettingsSection(
            header = stringResource(R.string.system_prompt_section_inject),
            footer = stringResource(R.string.system_prompt_inject_footer),
        ) {
            Column(modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) {
                com.openminis.app.ui.components.DocumentEditorField(
                    value = injectBody,
                    onValueChange = { injectBody = it },
                    modifier = Modifier.fillMaxWidth(),
                    textStyle = MaterialTheme.typography.bodyMedium.copy(
                        fontFamily = FontFamily.Monospace,
                    ),
                    placeholder = stringResource(R.string.system_prompt_inject_placeholder),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp),
                    outlined = true,
                    ownScroll = false,
                    minHeight = 140.dp,
                )
                Spacer(Modifier.height(6.dp))
                val injectOverLimit = SystemPromptProseStore.isOverLimit(injectBody)
                Text(
                    text = if (injectOverLimit) {
                        stringResource(
                            R.string.system_prompt_over_limit,
                            injectBody.length,
                            SystemPromptProseStore.CHAR_LIMIT,
                        )
                    } else {
                        stringResource(
                            R.string.system_prompt_count_chars,
                            injectBody.length,
                            SystemPromptProseStore.CHAR_LIMIT,
                        )
                    },
                    fontSize = 12.sp,
                    color = if (injectOverLimit) Color(0xFFFF3B30)
                    else MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    MinisButton(
                        onClick = {
                            scope.launch {
                                try {
                                    withContext(Dispatchers.IO) {
                                        PromptInjectStore.saveInject(context, injectBody)
                                    }
                                    injectBaseline = injectBody
                                    activePresetId = null
                                } catch (t: Throwable) {
                                    saveError = t.message ?: "save failed"
                                }
                            }
                        },
                        enabled = injectLoaded && injectBody != injectBaseline && !injectOverLimit,
                    ) { Text(stringResource(R.string.system_prompt_inject_save)) }
                    MinisOutlinedButton(
                        onClick = {
                            scope.launch {
                                try {
                                    withContext(Dispatchers.IO) {
                                        PromptInjectStore.resetInject(context)
                                    }
                                    injectBody = ""
                                    injectBaseline = ""
                                    activePresetId = null
                                } catch (t: Throwable) {
                                    saveError = t.message ?: "save failed"
                                }
                            }
                        },
                        enabled = injectLoaded && (injectBody.isNotBlank() || injectBaseline.isNotBlank()),
                    ) { Text(stringResource(R.string.system_prompt_inject_clear)) }
                }
            }
        }

        // [T-system-prompt-inject] Preset library.
        SettingsSection(
            header = stringResource(R.string.system_prompt_section_presets),
            footer = stringResource(R.string.system_prompt_presets_footer),
        ) {
            Column(modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) {
                if (presetIds.isEmpty()) {
                    Text(
                        text = stringResource(R.string.system_prompt_no_presets),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                presetIds.forEach { id ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = id,
                            style = MaterialTheme.typography.bodyMedium.copy(
                                fontFamily = FontFamily.Monospace,
                            ),
                            modifier = Modifier.weight(1f),
                        )
                        if (id == activePresetId) {
                            Text(
                                text = stringResource(R.string.system_prompt_preset_active),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.primary,
                            )
                        } else {
                            MinisTextButton(
                                onClick = {
                                    scope.launch {
                                        try {
                                            val used = withContext(Dispatchers.IO) {
                                                PromptInjectStore.usePreset(context, id)
                                            }
                                            if (used) reloadInjectFromDisk()
                                        } catch (t: Throwable) {
                                            saveError = t.message ?: "save failed"
                                        }
                                    }
                                },
                            ) { Text(stringResource(R.string.system_prompt_preset_use)) }
                        }
                        MinisTextButton(
                            onClick = { presetPendingDelete = id },
                        ) { Text(stringResource(R.string.system_prompt_preset_delete)) }
                    }
                }
                Spacer(Modifier.height(8.dp))
                Row(
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    OutlinedTextField(
                        value = presetName,
                        onValueChange = {
                            presetName = it
                            presetNameInvalid = false
                        },
                        label = { Text(stringResource(R.string.system_prompt_preset_name_placeholder)) },
                        singleLine = true,
                        isError = presetNameInvalid,
                        modifier = Modifier.weight(1f),
                    )
                    MinisButton(
                        onClick = {
                            val id = PromptInjectStore.normalizePresetId(presetName)
                            if (!PromptInjectStore.isValidPresetId(id)) {
                                presetNameInvalid = true
                            } else if (id in presetIds) {
                                presetPendingOverwrite = id
                            } else {
                                commitSavePreset(id)
                            }
                        },
                        enabled = injectLoaded && injectBody.isNotBlank() &&
                            !SystemPromptProseStore.isOverLimit(injectBody),
                    ) { Text(stringResource(R.string.system_prompt_preset_create)) }
                }
                if (presetNameInvalid) {
                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = stringResource(R.string.system_prompt_preset_invalid_name),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
            }
        }
    }

    // Unsaved-changes guard. Dismissing by tapping outside keeps the edits —
    // the conservative reading of an ambiguous gesture.
    if (showDiscardDialog) {
        AlertDialog(
            onDismissRequest = { showDiscardDialog = false },
            title = { Text(stringResource(R.string.system_prompt_discard_confirm_title)) },
            text = { Text(stringResource(R.string.system_prompt_discard_confirm_body)) },
            confirmButton = {
                MinisTextButton(onClick = {
                    showDiscardDialog = false
                    onBack()
                }) { Text(stringResource(R.string.system_prompt_discard_confirm)) }
            },
            dismissButton = {
                MinisTextButton(onClick = { showDiscardDialog = false }) {
                    Text(stringResource(R.string.system_prompt_discard_cancel))
                }
            },
        )
    }

    // [T-system-prompt-prose] Restore deletes the override file so the shipped
    // default prose resumes, then reloads the editor from DEFAULT_CONTENT.
    // Baseline is moved with it: disk no longer holds an override, so the
    // screen should read clean afterwards and leaving must not prompt.
    if (showRestoreDialog) {
        AlertDialog(
            onDismissRequest = { showRestoreDialog = false },
            title = { Text(stringResource(R.string.system_prompt_restore_confirm_title)) },
            text = { Text(stringResource(R.string.system_prompt_restore_confirm_body)) },
            confirmButton = {
                MinisButton(onClick = {
                    showRestoreDialog = false
                    scope.launch {
                        try {
                            withContext(Dispatchers.IO) {
                                SystemPromptProseStore.reset(context)
                            }
                            body = SystemPromptProseStore.DEFAULT_CONTENT
                            baseline = SystemPromptProseStore.DEFAULT_CONTENT
                        } catch (t: Throwable) {
                            saveError = t.message ?: "reset failed"
                        }
                    }
                }) { Text(stringResource(R.string.system_prompt_restore_default)) }
            },
            dismissButton = {
                MinisOutlinedButton(onClick = { showRestoreDialog = false }) {
                    Text(stringResource(R.string.system_prompt_cancel))
                }
            },
        )
    }

    // [T-system-prompt-inject] Preset overwrite confirm.
    presetPendingOverwrite?.let { id ->
        AlertDialog(
            onDismissRequest = { presetPendingOverwrite = null },
            title = { Text(stringResource(R.string.system_prompt_preset_overwrite_confirm_title)) },
            text = { Text(stringResource(R.string.system_prompt_preset_overwrite_confirm_body, id)) },
            confirmButton = {
                MinisButton(onClick = {
                    presetPendingOverwrite = null
                    commitSavePreset(id)
                }) { Text(stringResource(R.string.system_prompt_preset_overwrite)) }
            },
            dismissButton = {
                MinisOutlinedButton(onClick = { presetPendingOverwrite = null }) {
                    Text(stringResource(R.string.system_prompt_cancel))
                }
            },
        )
    }

    // [T-system-prompt-inject] Preset deletion confirm.
    presetPendingDelete?.let { id ->
        AlertDialog(
            onDismissRequest = { presetPendingDelete = null },
            title = { Text(stringResource(R.string.system_prompt_preset_delete_confirm_title)) },
            text = { Text(stringResource(R.string.system_prompt_preset_delete_confirm_body, id)) },
            confirmButton = {
                MinisButton(onClick = {
                    presetPendingDelete = null
                    scope.launch {
                        try {
                            val wasActive = withContext(Dispatchers.IO) {
                                val was = PromptInjectStore.activePresetId(context) == id
                                PromptInjectStore.deletePreset(context, id)
                                was
                            }
                            if (wasActive) reloadInjectFromDisk() else refreshLibrary()
                        } catch (t: Throwable) {
                            saveError = t.message ?: "delete failed"
                        }
                    }
                }) { Text(stringResource(R.string.system_prompt_preset_delete)) }
            },
            dismissButton = {
                MinisOutlinedButton(onClick = { presetPendingDelete = null }) {
                    Text(stringResource(R.string.system_prompt_cancel))
                }
            },
        )
    }

    saveError?.let { err ->
        AlertDialog(
            onDismissRequest = { saveError = null },
            title = { Text(stringResource(R.string.system_prompt_save_error_title)) },
            text = { Text(err) },
            confirmButton = {
                MinisButton(onClick = { saveError = null }) {
                    Text(stringResource(R.string.system_prompt_ok))
                }
            },
        )
    }
}
