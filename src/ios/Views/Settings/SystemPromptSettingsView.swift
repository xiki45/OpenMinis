import SwiftUI

/// [T-system-prompt-prose] [T-system-prompt-inject]
/// Settings screen for customizing the runtime agent system prompt:
/// 1. Append-only Inject segment (`PROMPT_INJECT.md`), main agent only.
/// 2. Preset library (`memory/prompts/<id>.md` + `.active` pointer).
/// 3. Full static prose override (`SYSTEM_PROMPT.md`, absence = built-in default).
struct SystemPromptSettingsView: View {
    @State private var injectText: String = ""
    @State private var savedInjectText: String = ""
    @State private var activePresetId: String? = nil
    @State private var presetIds: [String] = []
    @State private var isProseCustom: Bool = false

    @State private var errorMessage: String? = nil
    @State private var statusBanner: String? = nil

    @State private var showClearInjectConfirm: Bool = false
    @State private var presetPendingDelete: String? = nil

    @State private var editorTarget: PresetEditorTarget? = nil
    @State private var showSaveAsPresetSheet: Bool = false
    @State private var saveAsPresetName: String = ""

    private var memoryDir: URL { AIChatViewModel.minisMemoryPersistentDir }

    private var isInjectDirty: Bool {
        injectText != savedInjectText
    }

    private var isInjectOverLimit: Bool {
        SystemPromptProseStore.isOverLimit(injectText)
    }

    var body: some View {
        Form {
            injectSection
            presetsSection
            fullProseSection

            if let statusBanner {
                Section {
                    Label(statusBanner, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(AppLocalized("System Prompt"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.immediately)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(AppLocalized("Save")) {
                    saveInject()
                }
                .disabled(!isInjectDirty || isInjectOverLimit)
            }
        }
        .onAppear(perform: reload)
        .sheet(item: $editorTarget) { target in
            PresetEditorSheet(
                initialId: target.presetId,
                initialText: target.text,
                isNew: target.isNew,
                onSaved: { savedId in
                    reload()
                    statusBanner = String(format: AppLocalized("Saved preset \"%@\"."), savedId)
                }
            )
        }
        .sheet(isPresented: $showSaveAsPresetSheet) {
            SaveAsPresetSheet(
                presetName: $saveAsPresetName,
                bodyText: injectText,
                onSaved: { savedId in
                    reload()
                    statusBanner = String(format: AppLocalized("Saved preset \"%@\"."), savedId)
                }
            )
        }
        .alert(
            AppLocalized("Clear Inject Segment"),
            isPresented: $showClearInjectConfirm
        ) {
            Button(AppLocalized("Clear"), role: .destructive) {
                clearInject()
            }
            Button(AppLocalized("Cancel"), role: .cancel) {}
        } message: {
            Text(AppLocalized("This deletes PROMPT_INJECT.md and clears any active preset selection."))
        }
        .alert(
            AppLocalized("Delete Preset"),
            isPresented: Binding(
                get: { presetPendingDelete != nil },
                set: { if !$0 { presetPendingDelete = nil } }
            )
        ) {
            Button(AppLocalized("Delete"), role: .destructive) {
                if let id = presetPendingDelete {
                    deletePreset(id)
                }
                presetPendingDelete = nil
            }
            Button(AppLocalized("Cancel"), role: .cancel) {
                presetPendingDelete = nil
            }
        } message: {
            if let id = presetPendingDelete, id == activePresetId {
                Text(AppLocalized("The active inject text remains in PROMPT_INJECT.md as a custom segment, while the preset file is removed."))
            } else {
                Text(AppLocalized("Remove this preset from the library?"))
            }
        }
    }

    // MARK: - Sections

    private var injectSection: some View {
        Section {
            HStack {
                Text(AppLocalized("Status"))
                    .foregroundStyle(.secondary)
                Spacer()
                if let active = activePresetId {
                    Text(String(format: AppLocalized("Preset: %@"), active))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.blue)
                } else if !savedInjectText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(AppLocalized("Custom"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                } else {
                    Text(AppLocalized("None"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            TextEditor(text: $injectText)
                .font(.system(.footnote, design: .monospaced))
                .frame(minHeight: 150)

            HStack {
                Text("\(injectText.count) / \(SystemPromptProseStore.charLimit)")
                    .font(.caption)
                    .foregroundStyle(isInjectOverLimit ? .red : .secondary)
                Spacer()
                if !injectText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(AppLocalized("Save as Preset")) {
                        saveAsPresetName = activePresetId ?? ""
                        showSaveAsPresetSheet = true
                    }
                    .font(.caption)
                }
            }

            if !savedInjectText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(role: .destructive) {
                    showClearInjectConfirm = true
                } label: {
                    Label(AppLocalized("Clear Inject Segment"), systemImage: "trash")
                }
            }
        } header: {
            Text(AppLocalized("Inject Segment"))
        } footer: {
            Text(AppLocalized("Spliced right after the Soul identity and before the built-in system prompt (main agent only). Preferred over full prose edits because it rides cleanly across app updates."))
        }
    }

    private var presetsSection: some View {
        Section {
            if presetIds.isEmpty {
                Text(AppLocalized("No saved presets yet."))
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            } else {
                ForEach(presetIds, id: \.self) { id in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(id)
                                    .font(.body.monospaced())
                                if id == activePresetId {
                                    Text(AppLocalized("Active"))
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            if let preview = presetPreview(id) {
                                Text(preview)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Button(AppLocalized("Apply")) {
                            applyPreset(id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        let body = PromptInjectStore.loadPreset(id: id, in: memoryDir) ?? ""
                        editorTarget = PresetEditorTarget(presetId: id, text: body, isNew: false)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            presetPendingDelete = id
                        } label: {
                            Label(AppLocalized("Delete"), systemImage: "trash")
                        }
                        Button {
                            let body = PromptInjectStore.loadPreset(id: id, in: memoryDir) ?? ""
                            editorTarget = PresetEditorTarget(presetId: id, text: body, isNew: false)
                        } label: {
                            Label(AppLocalized("Edit"), systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                }
            }

            Button {
                editorTarget = PresetEditorTarget(presetId: "", text: "", isNew: true)
            } label: {
                Label(AppLocalized("New Preset"), systemImage: "plus.circle")
            }
        } header: {
            Text(AppLocalized("Preset Library"))
        } footer: {
            Text(AppLocalized("Stored under memory/prompts/<id>.md. Applying a preset copies its content into PROMPT_INJECT.md. Tap a preset to edit, or swipe to delete."))
        }
    }

    private var fullProseSection: some View {
        Section {
            NavigationLink {
                SystemPromptProseEditorView()
            } label: {
                HStack {
                    Label(AppLocalized("Full System Prompt Prose"), systemImage: "doc.plaintext")
                    Spacer()
                    Text(isProseCustom ? AppLocalized("Custom") : AppLocalized("Default"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isProseCustom ? .orange : .secondary)
                }
            }
        } header: {
            Text(AppLocalized("Advanced"))
        } footer: {
            Text(AppLocalized("Override the full static system prompt in SYSTEM_PROMPT.md. Keep {{TOKEN}} placeholders in place so live tool lists and dynamic rules are spliced automatically."))
        }
    }

    // MARK: - Actions

    private func reload() {
        errorMessage = nil
        let loadedInject = PromptInjectStore.loadInjectRaw(in: memoryDir) ?? ""
        injectText = loadedInject
        savedInjectText = loadedInject
        activePresetId = PromptInjectStore.activePresetId(in: memoryDir)
        presetIds = PromptInjectStore.listPresetIds(in: memoryDir)
        isProseCustom = SystemPromptProseStore.isCustom(in: memoryDir)
    }

    private func presetPreview(_ id: String) -> String? {
        guard let text = PromptInjectStore.loadPreset(id: id, in: memoryDir) else { return nil }
        let singleLine = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        return singleLine.isEmpty ? nil : singleLine
    }

    private func saveInject() {
        guard !isInjectOverLimit else { return }
        errorMessage = nil
        do {
            try PromptInjectStore.saveInject(injectText, in: memoryDir)
            reload()
            statusBanner = AppLocalized("Saved inject segment.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearInject() {
        errorMessage = nil
        do {
            try PromptInjectStore.resetInject(in: memoryDir)
            reload()
            statusBanner = AppLocalized("Cleared inject segment.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func applyPreset(_ id: String) {
        errorMessage = nil
        do {
            let applied = try PromptInjectStore.usePreset(id: id, in: memoryDir)
            if applied {
                reload()
                statusBanner = String(format: AppLocalized("Applied preset \"%@\"."), id)
            } else {
                errorMessage = AppLocalized("Preset is empty or missing.")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deletePreset(_ id: String) {
        errorMessage = nil
        _ = PromptInjectStore.deletePreset(id: id, in: memoryDir)
        reload()
        statusBanner = String(format: AppLocalized("Deleted preset \"%@\"."), id)
    }
}

// MARK: - Full Prose Editor

private struct SystemPromptProseEditorView: View {
    @State private var proseText: String = ""
    @State private var savedProseText: String = ""
    @State private var isCustom: Bool = false
    @State private var errorMessage: String? = nil
    @State private var statusBanner: String? = nil
    @State private var showResetConfirm: Bool = false

    private var memoryDir: URL { AIChatViewModel.minisMemoryPersistentDir }

    private var isDirty: Bool {
        proseText != savedProseText
    }

    private var isOverLimit: Bool {
        SystemPromptProseStore.isOverLimit(proseText)
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(AppLocalized("Status"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(isCustom ? AppLocalized("Custom") : AppLocalized("Default"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isCustom ? .orange : .secondary)
                }

                TextEditor(text: $proseText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 360)

                HStack {
                    Text("\(proseText.count) / \(SystemPromptProseStore.charLimit)")
                        .font(.caption)
                        .foregroundStyle(isOverLimit ? .red : .secondary)
                    Spacer()
                }
            } header: {
                Text(AppLocalized("SYSTEM_PROMPT.md"))
            } footer: {
                Text(AppLocalized("Dynamic {{TOKEN}} placeholders are filled at runtime. If a placeholder is deleted, its capability block is automatically re-attached so live tool notices are not lost."))
            }

            if isCustom {
                Section {
                    Button(role: .destructive) {
                        showResetConfirm = true
                    } label: {
                        Label(AppLocalized("Restore Default"), systemImage: "arrow.uturn.backward")
                    }
                }
            }

            if let statusBanner {
                Section {
                    Label(statusBanner, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(AppLocalized("Full System Prompt Prose"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.immediately)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(AppLocalized("Save")) {
                    save()
                }
                .disabled(!isDirty || isOverLimit)
            }
        }
        .onAppear(perform: reload)
        .alert(
            AppLocalized("Restore Default System Prompt"),
            isPresented: $showResetConfirm
        ) {
            Button(AppLocalized("Restore Default"), role: .destructive) {
                reset()
            }
            Button(AppLocalized("Cancel"), role: .cancel) {}
        } message: {
            Text(AppLocalized("This deletes SYSTEM_PROMPT.md and restores the built-in system prompt prose."))
        }
    }

    private func reload() {
        errorMessage = nil
        let effective = SystemPromptProseStore.load(in: memoryDir)
        proseText = effective
        savedProseText = effective
        isCustom = SystemPromptProseStore.isCustom(in: memoryDir)
    }

    private func save() {
        guard !isOverLimit else { return }
        errorMessage = nil
        do {
            try SystemPromptProseStore.save(proseText, in: memoryDir)
            reload()
            statusBanner = AppLocalized("Saved system prompt prose.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reset() {
        errorMessage = nil
        do {
            try SystemPromptProseStore.reset(in: memoryDir)
            reload()
            statusBanner = AppLocalized("Restored default system prompt.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Preset Sheets

private struct PresetEditorTarget: Identifiable {
    let id = UUID()
    let presetId: String
    let text: String
    let isNew: Bool
}

private struct PresetEditorSheet: View {
    let initialId: String
    let initialText: String
    let isNew: Bool
    let onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var idInput: String = ""
    @State private var bodyText: String = ""
    @State private var errorMessage: String? = nil

    private var memoryDir: URL { AIChatViewModel.minisMemoryPersistentDir }

    private var normalizedId: String {
        isNew ? PromptInjectStore.normalizePresetId(idInput) : initialId
    }

    private var isOverLimit: Bool {
        SystemPromptProseStore.isOverLimit(bodyText)
    }

    private var canSave: Bool {
        PromptInjectStore.isValidPresetId(normalizedId)
            && !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isOverLimit
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(AppLocalized("Preset ID")) {
                    if isNew {
                        TextField("e.g. concise-coder", text: $idInput)
                            .font(.system(.body, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !idInput.isEmpty && !PromptInjectStore.isValidPresetId(normalizedId) {
                            Text(AppLocalized("Use ASCII letters, digits, '-' or '_' (starting with a letter or digit, max 64 chars)."))
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    } else {
                        Text(initialId)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextEditor(text: $bodyText)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 220)
                    Text("\(bodyText.count) / \(SystemPromptProseStore.charLimit)")
                        .font(.caption)
                        .foregroundStyle(isOverLimit ? .red : .secondary)
                } header: {
                    Text(AppLocalized("Prompt Content"))
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(isNew ? AppLocalized("New Preset") : AppLocalized("Edit Preset"))
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(AppLocalized("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppLocalized("Save")) { save() }
                        .disabled(!canSave)
                }
            }
            .onAppear {
                idInput = initialId
                bodyText = initialText
            }
        }
    }

    private func save() {
        let id = normalizedId
        guard PromptInjectStore.isValidPresetId(id), !isOverLimit else { return }
        do {
            _ = try PromptInjectStore.savePreset(id: id, text: bodyText, in: memoryDir)
            onSaved(id)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct SaveAsPresetSheet: View {
    @Binding var presetName: String
    let bodyText: String
    let onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String? = nil

    private var memoryDir: URL { AIChatViewModel.minisMemoryPersistentDir }

    private var normalizedId: String {
        PromptInjectStore.normalizePresetId(presetName)
    }

    private var canSave: Bool {
        PromptInjectStore.isValidPresetId(normalizedId)
            && !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !SystemPromptProseStore.isOverLimit(bodyText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. concise-coder", text: $presetName)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !presetName.isEmpty && !PromptInjectStore.isValidPresetId(normalizedId) {
                        Text(AppLocalized("Use ASCII letters, digits, '-' or '_' (starting with a letter or digit, max 64 chars)."))
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text(AppLocalized("Preset ID"))
                } footer: {
                    Text(AppLocalized("Saves the current inject text into memory/prompts/<id>.md."))
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(AppLocalized("Save as Preset"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(AppLocalized("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AppLocalized("Save")) {
                        do {
                            let id = normalizedId
                            _ = try PromptInjectStore.savePreset(id: id, text: bodyText, in: memoryDir)
                            onSaved(id)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}
