import SwiftUI
import StriaCore

/// The Settings window (Cmd-,): OCR and agent vendor, model and credential
/// variable, and whether OCR runs automatically after import.
struct SettingsView: View {
  @Bindable var settings: SettingsViewModel
  let sync: SyncController
  @AppStorage(Appearance.storageKey) private var appearance = Appearance.default
  @State private var section: SettingsSection = .text

  private enum SettingsSection: Hashable { case general, text, agent }

  /// A scrolling form with the Save / Revert bar pinned below it, so the
  /// buttons stay reachable at any window height; the window is resizable.
  var body: some View {
    VStack(spacing: 0) {
      TabView(selection: $section) {
        generalForm.tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsSection.general)
        textForm.tabItem { Label("PDF Text", systemImage: "doc.text") }.tag(SettingsSection.text)
        agentForm.tabItem { Label("Agent", systemImage: "bubble.left.and.bubble.right") }.tag(SettingsSection.agent)
      }
      Divider()
      footer
    }
    .frame(minWidth: 520, idealWidth: 580, minHeight: 420, idealHeight: 640)
    .onAppear { settings.load() }
  }

  private var footer: some View {
    HStack {
      if let error = settings.error {
        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout).lineLimit(2)
      } else if let savedAt = settings.savedAt {
        Text("Saved \(RelativeAge.string(from: savedAt))").font(.callout).foregroundStyle(.secondary)
      }
      Spacer()
      Button("Revert") { settings.load() }
      Button("Save") { settings.save() }
        .keyboardShortcut(.defaultAction)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(Flat.panel)
  }

  private var generalForm: some View {
    Form {
      SyncSettingsSection(settings: settings, sync: sync)
      Section("Appearance") {
        Picker("Theme", selection: $appearance) {
          ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        Text("Light is the default. Shift+D in the reader toggles light and dark.").font(.caption).foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped)
  }

  private var textForm: some View {
    Form {
      defaultModelSection
      Section("OCR") {
        Picker("Vendor", selection: $settings.ocrVendor) {
          Text(settings.defaultVendor == SettingsViewModel.notConfigured
               ? SettingsViewModel.displayName(for: SettingsViewModel.notConfigured)
               : "Default (\(SettingsViewModel.displayName(for: settings.defaultVendor)))")
            .tag(SettingsViewModel.notConfigured)
          Text(SettingsViewModel.displayName(for: KnownVendors.pdfTextLayer))
            .tag(KnownVendors.pdfTextLayer)
          VendorPickerGroups(options: settings.ocrVendorOptions)
        }
        .pickerStyle(.menu)
        .onChange(of: settings.ocrVendor) { _, _ in settings.applySuggestions(ocr: true) }
        if SettingsViewModel.needsModel(settings.ocrVendor) {
          ModelField(settings: settings, vendor: settings.ocrVendor, model: $settings.ocrModel) {
            await settings.fetchModels(ocr: true)
          }
        }
        if SettingsViewModel.requiresAPIKey(settings.ocrVendor) {
          TextField("API key environment variable", text: $settings.ocrAPIKeyEnvironment,
                    prompt: Text(SettingsViewModel.suggestedAPIKeyEnvironment(for: settings.ocrVendor) ?? "NAME"))
          Text("The variable's name only. Its value is read from the environment the app was launched from and never stored.")
            .font(.caption).foregroundStyle(.secondary)
        }
        Toggle("Run OCR automatically after import", isOn: $settings.ocrAutoRunOnImport)
        Stepper("Concurrent pages: \(settings.ocrConcurrency)", value: $settings.ocrConcurrency, in: 1...8)
        Stepper("Retries for a malformed reply: \(settings.ocrFormatRetries)", value: $settings.ocrFormatRetries, in: 0...5)
        Text("""
          Model vendors must answer with a JSON object holding the page text ("body") and its key terms, people and \
          events ("tags"). Another reply is asked again after 2, 4, 8… seconds; when the retries run out the page \
          is marked failed.
          """)
          .font(.caption).foregroundStyle(.secondary)
      }
      Section {
        TextEditor(text: $settings.ocrPrompt)
          .font(.system(.body, design: .monospaced))
          .frame(minHeight: 120, maxHeight: 240)
          .overlay(Rectangle().stroke(Flat.border, lineWidth: 1))
        HStack {
          Text(settings.ocrPromptIsDefault ? "Using the default prompt." : "Custom prompt.")
            .font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button("Reset to Default") { settings.resetOCRPrompt() }
            .disabled(settings.ocrPromptIsDefault)
        }
      } header: {
        Text("OCR Prompt")
      } footer: {
        Text("""
          Sent with each page image. A reply of exactly \(OCRDefaults.noTextSentinel) is stored as a page without text. \
          Changes apply to the next OCR run; use Run OCR to redo pages already OCRed.
          """)
      }
      PageSummarySettingsSection(settings: settings)
      tagExtractionSection
    }
    .formStyle(.grouped)
  }

  private var defaultModelSection: some View {
    Section {
      Picker("Vendor", selection: $settings.defaultVendor) {
        Text(SettingsViewModel.displayName(for: SettingsViewModel.notConfigured))
          .tag(SettingsViewModel.notConfigured)
        VendorPickerGroups(options: settings.defaultVendorOptions)
      }
      .pickerStyle(.menu)
      .onChange(of: settings.defaultVendor) { _, _ in settings.applyDefaultModelSuggestions() }
      if SettingsViewModel.needsModel(settings.defaultVendor) {
        ModelField(settings: settings, vendor: settings.defaultVendor, model: $settings.defaultModel) {
          await settings.fetchModels(vendor: settings.defaultVendor,
                                     apiKeyEnvironment: settings.credentials[settings.defaultVendor] ?? "")
        }
      }
      if KnownVendors.cliVendors.contains(settings.defaultVendor) {
        Text("Uses your local \(SettingsViewModel.displayName(for: settings.defaultVendor)) subscription login via agent-gateway.")
          .font(.caption).foregroundStyle(.secondary)
      }
    } header: {
      Text("Default AI Model")
    } footer: {
      Text("""
        Used automatically for AI Chat, Tag Extraction, Page Summaries, and OCR unless overridden below. \
        On Mac, you can choose either a Subscription CLI (Claude Code, Codex, Cursor) via agent-gateway or an API vendor.
        """)
    }
  }

  private var tagExtractionSection: some View {
    Section {
      Picker("Vendor", selection: $settings.tagVendor) {
        Text(settings.defaultVendor == SettingsViewModel.notConfigured
             ? SettingsViewModel.displayName(for: SettingsViewModel.notConfigured)
             : "Default (\(SettingsViewModel.displayName(for: settings.defaultVendor)))")
          .tag(SettingsViewModel.notConfigured)
        VendorPickerGroups(options: settings.tagVendorOptions)
      }
      .pickerStyle(.menu)
      .onChange(of: settings.tagVendor) { _, _ in settings.applyTagSuggestions() }
      if SettingsViewModel.needsModel(settings.tagVendor) {
        ModelField(settings: settings, vendor: settings.tagVendor, model: $settings.tagModel) {
          await settings.fetchModels(vendor: settings.tagVendor,
                                     apiKeyEnvironment: settings.credentials[settings.tagVendor] ?? "")
        }
      }
    } header: {
      Text("Tag Extraction")
    } footer: {
      Text("Leave unset to use the Default AI Model (or on-device keyword extraction if no default model is configured).")
    }
  }

  private var agentForm: some View {
    Form {
      APIKeySettingsSection(settings: settings)
      VoiceInputSettingsSection(settings: settings)
      Section {
        ForEach(SettingsViewModel.credentialVendors, id: \.self) { vendor in
          HStack {
            TextField(SettingsViewModel.displayName(for: vendor), text: Binding(
              get: { settings.credentials[vendor] ?? "" },
              set: { settings.credentials[vendor] = $0 }
            ), prompt: Text(SettingsViewModel.suggestedAPIKeyEnvironment(for: vendor) ?? "VARIABLE_NAME"))
            .textFieldStyle(FlatTextFieldStyle())
            let name = settings.credentials[vendor] ?? ""
            if name.trimmingCharacters(in: .whitespaces).isEmpty {
              Text("no variable").font(.caption).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
            } else if settings.environmentHasValue(name) {
              Label("set", systemImage: "checkmark").font(.caption).foregroundStyle(.green).frame(width: 90, alignment: .trailing)
            } else {
              Label("not set", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).frame(width: 90, alignment: .trailing)
            }
          }
        }
      } header: {
        Text("Agent API Keys")
      } footer: {
        Text("""
          The name of the environment variable used by each API vendor. Values can come from a saved Keychain key or \
          from the environment Stria was launched from. The vendor and model for a question are chosen in the chat pane; \
          CLI vendors (Claude Code, Codex, Cursor) use their own login.
          """)
      }
      Section {
        TextEditor(text: $settings.agentSystemPrompt)
          .font(.system(.body, design: .monospaced))
          .frame(minHeight: 120, maxHeight: 240)
          .overlay(Rectangle().stroke(Flat.border, lineWidth: 1))
        HStack {
          Text(settings.systemPromptIsDefault ? "Using the default prompt." : "Custom prompt.")
            .font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button("Reset to Default") { settings.resetSystemPrompt() }
            .disabled(settings.systemPromptIsDefault)
        }
        Toggle("Title and summarize conversations after each answer", isOn: $settings.agentAutoSummarize)
      } header: {
        Text("System Prompt")
      } footer: {
        Text("Sent with every question. Stria adds the retrieved pages and the question after it.")
      }
    }
    .formStyle(.grouped)
  }
}

/// Model picker limited to the chosen vendor's models, with "Custom…" for
/// any other id and, for API vendors, a live refresh from the vendor. The
/// option list is computed once per vendor (or fetch), not on every render,
/// so choosing an entry applies without a visible delay.
struct ModelField: View {
  @Bindable var settings: SettingsViewModel
  let vendor: String
  @Binding var model: String
  /// Fetches the vendor's live model list (with the right key variable).
  let fetch: () async -> Void
  @State private var custom = false
  @State private var options: [String] = []

  private var fetchedCount: Int { settings.fetchedModels[vendor]?.count ?? 0 }

  private var selection: Binding<String> {
    Binding(
      get: { custom ? SettingsViewModel.customModel : (options.contains(model) ? model : SettingsViewModel.customModel) },
      set: { value in
        if value == SettingsViewModel.customModel {
          custom = true
          model = ""
        } else {
          custom = false
          model = value
        }
      }
    )
  }

  var body: some View {
    Picker("Model", selection: selection) {
      ForEach(options, id: \.self) { Text($0).tag($0) }
      Divider()
      Text("Custom…").tag(SettingsViewModel.customModel)
    }
    .pickerStyle(.menu)
    .onAppear { refreshOptions() }
    .onChange(of: vendor) { _, _ in
      custom = false
      refreshOptions()
    }
    .onChange(of: fetchedCount) { _, _ in refreshOptions() }
    if custom || (!model.isEmpty && !options.contains(model)) {
      TextField("Model id", text: $model, prompt: Text("model id as the vendor names it"))
        .textFieldStyle(FlatTextFieldStyle())
    }
    if settings.canFetchModels(for: vendor) {
      HStack {
        Button(settings.isFetchingModels ? "Fetching…" : "Fetch models from vendor") {
          Task { await fetch() }
        }
        .disabled(settings.isFetchingModels)
        if let error = settings.modelFetchError {
          Text(error).font(.caption).foregroundStyle(.red).lineLimit(2)
        } else if fetchedCount > 0 {
          Text("\(fetchedCount) models").font(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }

  private func refreshOptions() {
    options = settings.modelOptions(for: vendor, current: custom ? "" : model)
  }
}

/// Groups selectable gateway vendors into Subscription (CLI via agent-gateway)
/// and API Key sections on macOS.
struct VendorPickerGroups: View {
  let options: [String]

  private var subscriptionVendors: [String] {
    options.filter { KnownVendors.cliVendors.contains($0) }
  }

  private var apiVendors: [String] {
    options.filter { KnownVendors.apiKeyVendors.contains($0) }
  }

  var body: some View {
    if !subscriptionVendors.isEmpty {
      Section("Subscription (CLI via agent-gateway)") {
        ForEach(subscriptionVendors, id: \.self) { vendor in
          Text(SettingsViewModel.displayName(for: vendor)).tag(vendor)
        }
      }
    }
    if !apiVendors.isEmpty {
      Section("API Key") {
        ForEach(apiVendors, id: \.self) { vendor in
          Text(SettingsViewModel.displayName(for: vendor)).tag(vendor)
        }
      }
    }
  }
}
