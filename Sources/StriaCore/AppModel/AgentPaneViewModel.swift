import Foundation
import Observation

public enum AgentScope: CaseIterable, Equatable, Sendable {
  case page
  case nearby
  case document
}

/// The agent pane's tabs, for requests from outside the pane.
public enum AgentPaneTab: Hashable, Sendable { case chat, history, summary }

public enum HistoryMode: Equatable, Sendable {
  case page
  case document
}

/// Whether a vendor can be used right now.
public enum VendorAvailability: Equatable, Sendable {
  case ready
  case unavailableOnThisPlatform
  /// An API vendor whose credential variable name is not configured.
  case needsCredentialName
  /// An API vendor whose variable is configured but not set in this process.
  case missingKey(String)

  public var isReady: Bool { self == .ready }
}

@MainActor
@Observable
public final class AgentPaneViewModel {
  public var onLocalChange: (() -> Void)?
  public var scope: AgentScope = .page
  public var includeActiveCapture = false
  public var input = ""
  public var speechInput: SpeechInputController?
  public var dictationState: DictationState { speechInput?.state ?? .idle }
  public var voiceEngineName: String { library.environment.config.voice.engine }

  public func toggleDictation() {
    guard !inFlight else { return }
    requestedTab = .chat
    requestInputFocus()
    speechInput?.toggle()
  }

  public func cancelDictation() { speechInput?.cancel() }
  public private(set) var threadId: String?
  public private(set) var transcript: [ChatMessageRecord] = []
  public private(set) var inFlight = false
  /// The partial answer while a request streams; nil otherwise.
  public private(set) var streamingAnswer: String?
  /// The vendor and model used for the next question (chosen in the composer).
  public private(set) var selectedVendor: String?
  public private(set) var selectedModel: String?
  /// Bumped to ask the view to focus the input field (the `/` shortcut).
  public private(set) var focusInputRequest = 0

  public func requestInputFocus() { focusInputRequest += 1 }
  /// Set to switch the pane to a tab (the view clears it).
  public var requestedTab: AgentPaneTab?
  public var notice: String?
  public var historyMode: HistoryMode = .page
  /// Conversations for the History tab (summary + first question).
  public private(set) var threads: [ThreadOverview] = []
  /// Threads whose summary is being written right now.
  public private(set) var summarizingThreadIDs: Set<String> = []
  /// Threads whose title is being written right now.
  public private(set) var titlingThreadIDs: Set<String> = []
  /// The open conversation's overview (title, summary); nil for a new chat.
  public private(set) var currentThread: ThreadOverview?
  private let library: StriaLibrary
  private let reader: ReaderViewModel
  private let processEnvironment: [String: String]
  private var credentialRevision = 0
  private var sendTask: Task<Void, Never>?
  private var historyReloadTask: Task<Void, Never>?
  private var activeThreadSaveTask: Task<Void, Never>?
  private let historyDebounce: Duration

  public init(library: StriaLibrary, reader: ReaderViewModel, historyDebounce: Duration = .milliseconds(300),
              processEnvironment: [String: String] = ProcessInfo.processInfo.environment,
              speechEngineFactory: ((StriaConfig.VoiceConfig) throws -> any SpeechTranscriptionEngine)? = nil) {
    self.library = library
    self.reader = reader
    self.historyDebounce = historyDebounce
    self.processEnvironment = processEnvironment
    // Start from config (agent or default AI model); loadSelection() replaces it with the last chat choice.
    let initialSelection = library.environment.config.effectiveAgentSelection
    selectedVendor = initialSelection?.vendor
    selectedModel = initialSelection?.model
    speechInput = SpeechInputController(
      config: { library.environment.config.voice },
      makeEngine: speechEngineFactory ?? { voice in
        if voice.engine == "apple" { return AppleSpeechEngine() }
        var config = library.environment.config
        config.voice = voice
        return try VendorSpeechEngine(config: config, cache: library.environment.paths.cache,
                                      credentialEnvironment: CredentialEnvironment(environment: processEnvironment,
                                        platform: library.environment.platform, store: library.environment.credentialStore))
      },
      readInput: { [weak self] in self?.input ?? "" }, writeInput: { [weak self] in self?.input = $0 },
      notice: { [weak self] in self?.notice = $0 }, submit: { [weak self] in self?.submit() },
      focus: { [weak self] in self?.requestInputFocus() }
    )
  }

  public static let vendorOptions = KnownVendors.selectable
  public var vendorOptions: [String] { KnownVendors.selectable(on: library.environment.platform) }

  /// Restores the last selection from SQLite (falling back to config or default AI model).
  public func loadSelection() async {
    if let stored = try? await library.lastAgentSelection() {
      selectedVendor = stored.vendor
      selectedModel = stored.model
    } else if let fallback = library.environment.config.effectiveAgentSelection {
      selectedVendor = fallback.vendor
      selectedModel = fallback.model
    }
  }

  public func availability(of vendor: String) -> VendorAvailability {
    _ = credentialRevision
    guard KnownVendors.isAvailableOnThisPlatform(vendor, platform: library.environment.platform) else { return .unavailableOnThisPlatform }
    guard KnownVendors.apiKeyVendors.contains(vendor) else { return .ready }
    guard let name = library.environment.config.agent.credential(for: vendor) else { return .needsCredentialName }
    let merged = try? CredentialEnvironment(environment: processEnvironment, platform: library.environment.platform,
                                            store: library.environment.credentialStore)
      .merged(credentials: [vendor: name])
    guard let value = merged?[name], !value.isEmpty else { return .missingKey(name) }
    return .ready
  }

  public func refreshCredentialStatus() { credentialRevision += 1 }

  public func modelOptions(for vendor: String) -> [String] {
    var models = ModelCatalog.models(for: vendor)
    if vendor == selectedVendor, let model = selectedModel, !model.isEmpty, !models.contains(model) { models.append(model) }
    return models
  }

  /// Picks a vendor (only when it is usable) with its default model, and remembers it.
  public func select(vendor: String) async {
    guard availability(of: vendor).isReady else { return }
    selectedVendor = vendor
    selectedModel = ModelCatalog.defaultModel(for: vendor)
    await persistSelection()
  }

  public func select(model: String) async {
    guard selectedVendor != nil else { return }
    selectedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
    await persistSelection()
  }

  public var selection: AgentSelection? {
    guard let vendor = selectedVendor, let model = selectedModel, !model.isEmpty else { return nil }
    return AgentSelection(vendor: vendor, model: model)
  }

  public var canSend: Bool {
    guard let vendor = selectedVendor else { return false }
    return selection != nil && availability(of: vendor).isReady && !inFlight && !dictationState.isActive
  }

  private func persistSelection() async {
    try? await library.setLastAgentSelection(selection ?? selectedVendor.map { AgentSelection(vendor: $0, model: nil) })
  }

  /// Starts `send()` as a cancellable task (the view's Send button).
  public func submit() {
    guard !inFlight, sendTask == nil else { return }
    sendTask = Task { [weak self] in
      await self?.send()
      self?.sendTask = nil
    }
  }

  /// Cancels the in-flight question; nothing is persisted for it.
  public func cancel() {
    sendTask?.cancel()
  }

  /// Restores the last active conversation for this PDF when reopening it,
  /// without changing the reader's restored reading position.
  public func restoreLastConversation() async {
    guard !inFlight else { return }
    let preference = (try? await library.lastActiveThread(documentId: reader.documentId)) ?? .unset
    let targetThreadId: String?
    switch preference {
    case .newChat:
      targetThreadId = nil
    case .thread(let id):
      targetThreadId = id
    case .unset:
      targetThreadId = (try? await library.threadOverviews(documentId: reader.documentId, page: nil, limit: 1))?.first?.threadId
    }
    guard let targetThreadId else {
      threadId = nil
      transcript = []
      currentThread = nil
      return
    }
    let messages = (try? await library.threadMessages(threadId: targetThreadId)) ?? []
    guard !messages.isEmpty else {
      threadId = nil
      transcript = []
      currentThread = nil
      return
    }
    threadId = targetThreadId
    transcript = messages
    currentThread = try? await library.threadOverview(threadId: targetThreadId)
  }

  public func flushPendingState() async {
    await activeThreadSaveTask?.value
  }

  public func refreshAfterSync() async {
    await reloadHistory()
    if !inFlight, threadId != nil {
      await reloadTranscript()
    }
  }

  /// Reloads history after a short pause; page changes while scrolling
  /// collapse into one query, and "This PDF" mode needs none.
  public func scheduleHistoryReload() {
    guard historyMode == .page else { return }
    historyReloadTask?.cancel()
    historyReloadTask = Task { [weak self, historyDebounce] in
      try? await Task.sleep(for: historyDebounce)
      guard !Task.isCancelled else { return }
      await self?.reloadHistory()
    }
  }

  public var vendorConfigured: Bool { selection != nil }

  public var isNewChat: Bool { threadId == nil && transcript.isEmpty && !inFlight }

  /// A visible setup warning, even before the user attempts to send a question.
  public var configurationWarning: String? {
    guard let vendor = selectedVendor else { return "Choose a vendor and model. Configure API keys in Settings." }
    switch availability(of: vendor) {
    case .unavailableOnThisPlatform: return KnownVendors.platformUnavailableReason
    case .needsCredentialName, .missingKey:
      return "Add an API key for \(SettingsViewModel.displayName(for: vendor)) in Settings to start chatting."
    case .ready:
      return selection == nil ? "Choose a model for \(SettingsViewModel.displayName(for: vendor)) to start chatting." : nil
    }
  }

  public var scopeDescription: String {
    let page = reader.currentPage
    let base: String
    switch scope {
    case .page:
      base = "Sees page \(page)"
    case .nearby:
      let config = library.environment.config.agent
      let cap = min(max(config.maxImages, 1), 10)
      let low = max(1, page - config.neighborPages)
      let high = min(reader.pageCount, page + config.neighborPages)
      let pages = (low...high).sorted {
        let leftDistance = abs($0 - page)
        let rightDistance = abs($1 - page)
        return leftDistance == rightDistance ? $0 < $1 : leftDistance < rightDistance
      }.prefix(cap).sorted()
      if let first = pages.first, let last = pages.last {
        base = first == last ? "Sees page \(first)" : "Sees pages \(first)-\(last)"
      } else {
        base = "Sees page \(page)"
      }
    case .document:
      base = "Sees up to \(library.environment.config.agent.maxImages) relevant pages of \(reader.title), including page \(page)"
    }
    if includeActiveCapture, let capture = reader.activeCapture {
      return "\(base), plus capture (p. \(capture.page))"
    }
    return base
  }

  public func send() async {
    let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !question.isEmpty, !inFlight, !dictationState.isActive else { return }
    guard let selection, availability(of: selection.vendor).isReady else {
      if let vendor = selectedVendor, availability(of: vendor) == .unavailableOnThisPlatform {
        notice = KnownVendors.platformUnavailableReason
        return
      }
      notice = selectedVendor == nil ? "Choose a vendor and model first." : "The selected vendor needs an API key; see Settings."
      return
    }
    defer { onLocalChange?() }
    inFlight = true
    notice = nil
    let previousThreadId = threadId
    let requestThreadId = previousThreadId ?? UUID().uuidString
    threadId = requestThreadId
    let context: AskContext
    switch scope {
    case .page:
      context = .page(docId: reader.documentId, page: reader.currentPage)
    case .nearby:
      context = .nearby(docId: reader.documentId, page: reader.currentPage)
    case .document:
      context = .document(docId: reader.documentId, anchorPage: reader.currentPage)
    }

    streamingAnswer = ""
    // Show the question immediately; the persisted record replaces it.
    transcript.append(ChatMessageRecord(id: Self.pendingMessageID, threadId: requestThreadId, role: .user, status: .ok,
                                        content: question, documentId: reader.documentId, pageNumber: reader.currentPage,
                                        createdAt: Date()))
    let captures: [CapturedImageContext]
    if includeActiveCapture, let capture = reader.activeCapture {
      captures = [CapturedImageContext(docId: capture.documentId, title: reader.title, page: capture.page, imagePath: capture.imageURL)]
    } else {
      captures = []
    }
    let request = AskRequest(question: question, context: context, threadId: requestThreadId,
                             selection: selection, captures: captures) { [weak self] chunk in
      Task { @MainActor in self?.appendStreamedChunk(chunk) }
    }
    do {
      _ = try await library.ask(request)
      input = ""
      await persistActiveThread(.thread(requestThreadId))
      await reloadTranscript()
      await reloadHistory()
      if library.environment.config.agent.autoSummarize {
        // Title a new conversation once, then refresh its summary, in the background.
        let selection = self.selection
        let needsTitle = currentThread?.title == nil
        Task { [weak self] in
          if needsTitle { await self?.retitle(threadId: requestThreadId, selection: selection) }
          await self?.summarize(threadId: requestThreadId, selection: selection)
        }
      }
    } catch let error as StriaError where error.code == .serviceFailed {
      await persistActiveThread(.thread(requestThreadId))
      await reloadTranscript()
      await reloadHistory()
    } catch is CancellationError {
      transcript.removeAll { $0.id == Self.pendingMessageID }
      threadId = previousThreadId
      notice = "Cancelled"
    } catch let error as StriaError where error.code == .serviceUnavailable {
      transcript.removeAll { $0.id == Self.pendingMessageID }
      threadId = previousThreadId
      notice = error.message
    } catch {
      transcript.removeAll { $0.id == Self.pendingMessageID }
      threadId = previousThreadId
      notice = error.localizedDescription
    }
    streamingAnswer = nil
    inFlight = false
  }

  /// Id of the not-yet-persisted user message shown while a question is in flight.
  public static let pendingMessageID: Int64 = -1

  private func appendStreamedChunk(_ chunk: String) {
    guard inFlight else { return }
    streamingAnswer = (streamingAnswer ?? "") + chunk
  }

  public func send(suggestion: String) async {
    input = suggestion
    await send()
  }

  public func newChat() {
    guard !inFlight else { return }
    cancelDictation()
    input = ""
    threadId = nil
    transcript = []
    currentThread = nil
    notice = nil
    scheduleActiveThreadSave(.newChat)
  }

  /// The header title: the AI title, else the first question, else "New Chat".
  public var chatTitle: String {
    if let currentThread { return currentThread.displayTitle }
    if let question = transcript.first(where: { $0.role == .user }) { return ThreadOverview.fallbackTitle(question.content) }
    return "New Chat"
  }

  public var isTitlingCurrentChat: Bool { threadId.map(titlingThreadIDs.contains) ?? false }

  /// Asks the agent for a new title for a conversation (the open one by
  /// default). Failures keep the previous title and show a notice.
  public func retitle(threadId: String? = nil, selection: AgentSelection? = nil) async {
    guard let target = threadId ?? self.threadId, !titlingThreadIDs.contains(target) else { return }
    titlingThreadIDs.insert(target)
    defer { titlingThreadIDs.remove(target); onLocalChange?() }
    do {
      _ = try await library.titleThread(threadId: target, selection: selection ?? self.selection)
    } catch {
      if target == self.threadId {
        notice = "Could not title the conversation: " + ((error as? StriaError)?.message ?? error.localizedDescription)
      }
    }
    if target == self.threadId { currentThread = try? await library.threadOverview(threadId: target) }
    await reloadHistory()
  }

  public func reloadHistory() async {
    do {
      threads = try await library.threadOverviews(
        documentId: reader.documentId,
        page: historyMode == .page ? reader.currentPage : nil
      )
    } catch {
      threads = []
    }
  }

  /// Opens a conversation from the History tab and jumps to its page.
  public func selectThread(_ thread: ThreadOverview) async {
    guard !inFlight else { return }
    cancelDictation()
    notice = nil
    threadId = thread.threadId
    await reloadTranscript()
    await persistActiveThread(.thread(thread.threadId))
    if thread.documentId == reader.documentId, let page = thread.pageNumber { reader.goToPage(page) }
  }

  /// The page of this PDF where the open conversation's first question was asked.
  public var conversationStartPage: Int? {
    guard let first = transcript.first(where: { $0.role == .user }), first.documentId == reader.documentId else { return nil }
    return first.pageNumber
  }

  /// Jumps the reader to the page where the open conversation started.
  public func goToConversationStart() {
    if let page = conversationStartPage { reader.goToPage(page) }
  }

  /// Reopens an earlier conversation about this PDF to continue it: the most
  /// recent one from a new chat, then each older one on repeated use.
  @discardableResult
  public func resumePreviousChat() async -> Bool {
    guard !inFlight else { return false }
    let candidates: [ThreadOverview]
    do {
      candidates = try await library.threadOverviews(documentId: reader.documentId, page: nil)
    } catch {
      notice = (error as? StriaError)?.message ?? error.localizedDescription
      return false
    }
    let previous: ThreadOverview?
    if let threadId, let index = candidates.firstIndex(where: { $0.threadId == threadId }) {
      previous = candidates.indices.contains(index + 1) ? candidates[index + 1] : nil
    } else {
      previous = candidates.first
    }
    guard let previous else {
      notice = candidates.isEmpty ? "No earlier conversation about this PDF." : "No older conversation about this PDF."
      return false
    }
    notice = nil
    await selectThread(previous)
    return true
  }

  /// Writes (or rewrites) a conversation's summary with the chat's current
  /// vendor and model. Failures leave the previous summary in place.
  public func summarize(threadId: String, selection: AgentSelection? = nil) async {
    guard !summarizingThreadIDs.contains(threadId) else { return }
    summarizingThreadIDs.insert(threadId)
    defer { summarizingThreadIDs.remove(threadId); onLocalChange?() }
    do {
      _ = try await library.summarizeThread(threadId: threadId, selection: selection ?? self.selection)
    } catch {
      if threadId == self.threadId {
        notice = "Could not summarize the conversation: " + ((error as? StriaError)?.message ?? error.localizedDescription)
      }
    }
    if threadId == self.threadId { currentThread = try? await library.threadOverview(threadId: threadId) }
    await reloadHistory()
  }

  public func citationPages(in message: ChatMessageRecord) -> [Int] {
    var seen = Set<Int>()
    return CitationParser.markers(in: message.content).compactMap { marker in
      guard marker.docId == reader.documentId, seen.insert(marker.page).inserted else { return nil }
      return marker.page
    }
  }

  private func persistActiveThread(_ preference: ActiveThreadPreference) async {
    activeThreadSaveTask?.cancel()
    activeThreadSaveTask = nil
    try? await library.setLastActiveThread(documentId: reader.documentId, preference: preference)
  }

  private func scheduleActiveThreadSave(_ preference: ActiveThreadPreference) {
    activeThreadSaveTask?.cancel()
    let documentId = reader.documentId
    let library = self.library
    activeThreadSaveTask = Task {
      try? await library.setLastActiveThread(documentId: documentId, preference: preference)
    }
  }

  private func reloadTranscript() async {
    guard let threadId else { transcript = []; currentThread = nil; return }
    do { transcript = try await library.threadMessages(threadId: threadId) } catch { transcript = [] }
    currentThread = try? await library.threadOverview(threadId: threadId)
  }
}
