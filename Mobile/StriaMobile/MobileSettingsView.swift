import SwiftUI
import StriaCore
import UniformTypeIdentifiers

struct MobileSettingsView: View {
  @Bindable var settings: SettingsViewModel
  let sync: SyncController
  var showingVendors = false
  @Environment(\.dismiss) private var dismiss
  @AppStorage(Appearance.storageKey) private var appearance = Appearance.default
  @AppStorage(PageNavigationPosition.storageKey) private var pageNavigationPosition = PageNavigationPosition.default
  @State private var choosingFolder = false
  @State private var vendorNavigation = false
  @State private var folderError: String?

  var body: some View {
    NavigationStack {
      List {
        defaultModelSection
        ocrSection
        summarySection
        tagSection
        VoiceInputSettingsSection(settings: settings)
        MobileAPIKeySection(settings: settings)
        Section("Agent Chat") {
          Toggle("Summarize conversations automatically", isOn: $settings.agentAutoSummarize)
          DisclosureGroup("System Prompt") {
            TextEditor(text: $settings.agentSystemPrompt).frame(minHeight: 160).accessibilityLabel("System prompt")
            Button("Reset System Prompt") { settings.resetSystemPrompt() }
          }
        }
        syncSection
        Section("Reader") {
          Picker("Page Buttons", selection: $pageNavigationPosition) {
            ForEach(PageNavigationPosition.allCases, id: \.self) { position in
              Text(position.title).tag(position)
            }
          }
        }
        Section("Appearance") {
          Picker("Appearance", selection: $appearance) {
            Text("System").tag(Appearance.system)
            Text("Light").tag(Appearance.light)
            Text("Dark").tag(Appearance.dark)
          }
        }
        if let error = settings.error { Section { Text(error).foregroundStyle(.red) } }
      }
      .listStyle(.insetGrouped)
      .scrollContentBackground(.hidden)
      .background(Flat.canvas)
      .navigationTitle("Settings")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { settings.load(); dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Save") { if settings.save() { dismiss() } } }
      }
      .navigationDestination(isPresented: $vendorNavigation) {
        VendorList(selection: $settings.ocrVendor, options: settings.ocrVendorOptions)
      }
    }
    .onAppear { vendorNavigation = showingVendors }
    .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
      do {
        let url = try result.get()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try MobileSyncFolder.save(url)
        folderError = nil
        sync.configurationChanged()
      } catch { folderError = error.localizedDescription }
    }
  }

  private var defaultModelSection: some View {
    Section {
      NavigationLink {
        VendorList(selection: $settings.defaultVendor, options: settings.defaultVendorOptions)
      } label: {
        LabeledContent("Vendor", value: SettingsViewModel.displayName(for: settings.defaultVendor))
      }
      .onChange(of: settings.defaultVendor) { _, _ in settings.applyDefaultModelSuggestions() }
      if SettingsViewModel.needsModel(settings.defaultVendor) {
        ModelField(settings: settings, vendor: settings.defaultVendor, model: $settings.defaultModel)
      }
    } header: {
      Text("Default AI Model")
    } footer: {
      Text("Used automatically for AI Chat, Tag Extraction, Page Summaries, and OCR unless overridden below.")
    }
  }

  private var tagSection: some View {
    Section {
      NavigationLink {
        VendorList(selection: $settings.tagVendor, options: settings.tagVendorOptions)
      } label: {
        LabeledContent("Vendor", value: overrideVendorLabel(settings.tagVendor))
      }
      .onChange(of: settings.tagVendor) { _, _ in settings.applyTagSuggestions() }
      if SettingsViewModel.needsModel(settings.tagVendor) {
        ModelField(settings: settings, vendor: settings.tagVendor, model: $settings.tagModel)
      }
    } header: {
      Text("Tag Extraction")
    } footer: {
      Text("Leave unset to use the Default AI Model (or on-device keyword extraction if no default model is configured).")
    }
  }

  private func overrideVendorLabel(_ vendor: String) -> String {
    if vendor == SettingsViewModel.notConfigured, settings.defaultVendor != SettingsViewModel.notConfigured {
      return "Default (\(SettingsViewModel.displayName(for: settings.defaultVendor)))"
    }
    return SettingsViewModel.displayName(for: vendor)
  }

  private var ocrSection: some View {
    Section("OCR") {
      NavigationLink {
        VendorList(selection: $settings.ocrVendor, options: settings.ocrVendorOptions)
      } label: {
        LabeledContent("Vendor", value: overrideVendorLabel(settings.ocrVendor))
      }
      .onChange(of: settings.ocrVendor) { _, _ in
        settings.ocrAPIKeyEnvironment = SettingsViewModel.suggestedAPIKeyEnvironment(for: settings.ocrVendor) ?? ""
        settings.applySuggestions(ocr: true)
      }
      if SettingsViewModel.needsModel(settings.ocrVendor) {
        ModelField(settings: settings, vendor: settings.ocrVendor, model: $settings.ocrModel)
      }
      Toggle("Run automatically on import", isOn: $settings.ocrAutoRunOnImport)
      DisclosureGroup("Advanced OCR Options") {
        Stepper("Format retries: \(settings.ocrFormatRetries)", value: $settings.ocrFormatRetries, in: 0...5)
        TextEditor(text: $settings.ocrPrompt).frame(minHeight: 140).accessibilityLabel("OCR prompt")
        Button("Reset OCR Prompt") { settings.resetOCRPrompt() }
      }
    }
  }

  private var summarySection: some View {
    Section("Page Summaries") {
      NavigationLink {
        VendorList(selection: $settings.summaryVendor, options: settings.summaryVendorOptions)
      } label: {
        LabeledContent("Vendor", value: overrideVendorLabel(settings.summaryVendor))
      }
      .onChange(of: settings.summaryVendor) { _, _ in settings.applySummarySuggestions() }
      if SettingsViewModel.needsModel(settings.summaryVendor) {
        ModelField(settings: settings, vendor: settings.summaryVendor, model: $settings.summaryModel)
      }
      Picker("Language", selection: $settings.summaryLanguage) {
        ForEach(settings.summaryLanguageOptions, id: \.self) { Text(PageSummaryLanguage.displayName($0)).tag($0) }
      }
      Toggle("Run automatically after OCR", isOn: $settings.summaryAutoRun)
      DisclosureGroup("Summary Prompt") {
        TextEditor(text: $settings.summaryPrompt).frame(minHeight: 140).accessibilityLabel("Summary prompt")
        Button("Reset Summary Prompt") { settings.resetSummaryPrompt() }
      }
    }
  }

  private var syncSection: some View {
    Section("iCloud Sync") {
      Toggle("Sync with iCloud Drive", isOn: $settings.syncEnabled)
      Group {
        Toggle("PDFs", isOn: $settings.syncDocuments)
        Toggle("OCR text and tags", isOn: $settings.syncOCR).disabled(!settings.syncDocuments)
        Toggle("Page summaries", isOn: $settings.syncSummaries).disabled(!settings.syncDocuments)
        Toggle("Chat history", isOn: $settings.syncChats)
        Stepper("Interval: \(settings.syncIntervalMinutes) minutes", value: $settings.syncIntervalMinutes, in: 1...120)
      }.disabled(!settings.syncEnabled)
      Text(folderName).font(.caption).foregroundStyle(.secondary)
      Button("Choose iCloud Drive Folder…") { choosingFolder = true }
      Button("Use Default iCloud Folder") {
        UserDefaults.standard.removeObject(forKey: MobileSyncFolder.bookmarkKey)
        folderError = nil
        sync.configurationChanged()
      }
      Text("Stria uses its own iCloud folder automatically. Choosing a different folder is optional.")
        .font(.caption).foregroundStyle(.secondary)
      if sync.isSyncing { ProgressView("Syncing…") }
      if let date = sync.lastSyncAt { Text("Last synced \(RelativeAge.string(from: date))").font(.caption) }
      if let report = sync.lastReport {
        Text(reportText(report)).font(.caption)
        if report.pending > 0 { Text("\(report.pending) downloads pending").font(.caption) }
      }
      if let error = folderError ?? sync.lastError { Text(error).font(.caption).foregroundStyle(.orange) }
      Button("Sync Now") {
        if settings.save() { Task { await sync.syncNow() } }
      }.disabled(!settings.syncEnabled || sync.isSyncing)
    }
  }

  private var folderName: String {
    if let location = try? MobileSyncFolder.resolve() { return location.url.lastPathComponent }
    return "Default: Stria in iCloud Drive"
  }

  private func reportText(_ report: SyncReport) -> String {
    "\(report.documents.pushed + report.documents.pulled) PDFs, \(report.ocr.pushed + report.ocr.pulled) pages, "
      + "\(report.summaries.pushed + report.summaries.pulled) summaries, \(report.chats.pushed + report.chats.pulled) chats"
  }
}

/// The mobile list deliberately offers only vendors available on iOS.
struct VendorList: View {
  @Binding var selection: String
  let options: [String]

  var body: some View {
    List(options, id: \.self) { vendor in
      Button { selection = vendor } label: {
        HStack {
          Text(SettingsViewModel.displayName(for: vendor)).foregroundStyle(.primary)
          Spacer()
          if vendor == selection { Image(systemName: "checkmark").accessibilityLabel("Selected") }
        }
      }.accessibilityAddTraits(vendor == selection ? .isSelected : [])
    }
    .listStyle(.plain)
    .navigationTitle("Vendor")
  }
}

struct ModelField: View {
  let settings: SettingsViewModel
  let vendor: String
  @Binding var model: String

  var body: some View {
    HStack {
      TextField("Model", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled()
      Menu("Models") {
        ForEach(settings.modelOptions(for: vendor, current: model), id: \.self) { option in
          Button(option) { model = option }
        }
      }
    }
  }
}
