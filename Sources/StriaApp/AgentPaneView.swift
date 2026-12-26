import AppKit
import SwiftUI
import StriaCore

/// The right pane has Chat, History, and Summary tabs.
/// History lists past questions for this page or PDF. Picking a history
/// entry reopens its thread in the Chat tab and jumps to its page.
struct AgentPaneView: View {
  @Bindable var agent: AgentPaneViewModel
  let reader: ReaderViewModel
  let library: LibraryViewModel
  var configRevision = 0
  var onClose: (() -> Void)?
  /// Searches every PDF (a page tag in the Summary tab).
  var onSearch: (String) -> Void = { _ in }
  @State private var tab: Tab = .chat
  @FocusState private var inputFocused: Bool
  @State private var sendKey = ControlMSendMonitor()
  @Environment(\.scenePhase) private var scenePhase

  enum Tab: Hashable { case chat, history, summary }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        IconSegmentedControl(selection: $tab, segments: [
          IconSegment(value: Tab.chat, symbol: "bubble.left.and.bubble.right", help: "Chat: ask about this PDF"),
          IconSegment(value: Tab.history, symbol: "clock.arrow.circlepath", help: "History: earlier questions and answers"),
          IconSegment(value: Tab.summary, symbol: "doc.plaintext", help: "Summary: this page's tags and summary")
        ], size: .compact)
        Spacer()
        Button { agent.newChat(); agent.requestInputFocus() } label: {
          Image(systemName: "square.and.pencil")
            .font(IconSegmentedControlSize.compact.symbolFont)
            .frame(width: IconSegmentedControlSize.compact.segmentWidth, height: IconSegmentedControlSize.compact.segmentHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(agent.inFlight)
        .help("Start a new conversation (n or Cmd-Shift-N)")
        .accessibilityLabel("New Chat")
        Button {
          Task { if await agent.resumePreviousChat() { agent.requestInputFocus() } }
        } label: {
          Image(systemName: "arrow.uturn.backward.circle")
            .font(IconSegmentedControlSize.compact.symbolFont)
            .frame(width: IconSegmentedControlSize.compact.segmentWidth, height: IconSegmentedControlSize.compact.segmentHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(agent.inFlight)
        .help("Resume the previous chat about this PDF; repeat for older ones (r or Cmd-Shift-R)")
        .accessibilityLabel("Resume Previous Chat")
        if let onClose {
          Button(action: onClose) { Image(systemName: "xmark") }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Hide the agent pane")
            .accessibilityLabel("Hide Agent")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      Divider()
      tabContent
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    .onAppear {
      if agent.focusInputRequest > 0 { tab = .chat; inputFocused = true }
    }
    .onAppear { sendKey.install { inputFocused && !sendDisabled ? (agent.submit(), true).1 : false } }
    .onDisappear { sendKey.remove() }
    .onChange(of: scenePhase) { _, phase in if phase == .active { agent.refreshCredentialStatus() } }
    .onChange(of: agent.requestedTab) { _, requested in
      guard let requested else { return }
      switch requested {
      case .chat: tab = .chat
      case .history: tab = .history
      case .summary: tab = .summary
      }
      agent.requestedTab = nil
    }
    .onChange(of: agent.focusInputRequest) { _, _ in
      tab = .chat
      inputFocused = true
    }
  }

  @ViewBuilder private var tabContent: some View {
    VStack(spacing: 0) {
      switch tab {
      case .chat:
        if showsChatTitle {
          chatTitleBar
          Divider()
        }
        if let notice = agent.notice {
          Label(notice, systemImage: "exclamationmark.circle")
            .font(.callout)
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        if agent.isNewChat {
          Spacer(minLength: 0)
        } else {
          transcript
        }
        composer
      case .history:
        history
      case .summary:
        PageSummaryPane(library: library, reader: reader, configRevision: configRevision, onTag: onSearch)
      }
    }
  }

  private var showsChatTitle: Bool {
    agent.currentThread != nil || agent.transcript.contains { $0.role == .user }
  }

  /// The open conversation's title, a button that asks the AI for a new
  /// one, and a jump to the page where the chat started.
  private var chatTitleBar: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(agent.chatTitle)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(agent.threadId == nil ? .secondary : .primary)
        .lineLimit(1)
        .truncationMode(.tail)
        .help(agent.chatTitle)
        .frame(maxWidth: .infinity, alignment: .leading)
      if agent.isTitlingCurrentChat {
        ProgressView().controlSize(.small)
          .help("Writing a title…")
      } else {
        Button { Task { await agent.retitle() } } label: {
          Image(systemName: "wand.and.stars")
        }
        .buttonStyle(.plain)
        .disabled(agent.threadId == nil || agent.inFlight || agent.selection == nil)
        .help(agent.currentThread?.title == nil ? "Ask the AI to title this chat" : "Ask the AI for a new title")
        .accessibilityLabel("Regenerate Title")
      }
      if let page = agent.conversationStartPage {
        Button { agent.goToConversationStart() } label: {
          Label("p.\(page)", systemImage: "flag")
            .labelStyle(.titleAndIcon)
            .font(.caption)
        }
        .buttonStyle(.plain)
        .help("Go to page \(page), where this chat started (s or Cmd-Shift-J)")
        .accessibilityLabel("Go to Chat Start Page")
      }
      Button {
        agent.newChat()
        agent.requestInputFocus()
      } label: {
        Label("Clear", systemImage: "square.and.pencil")
          .labelStyle(.titleAndIcon)
          .font(.caption)
      }
      .buttonStyle(.plain)
      .disabled(agent.inFlight)
      .help("Clear this chat and start a new conversation")
      .accessibilityLabel("Clear Chat")
    }
    .padding(.horizontal)
    .padding(.vertical, 4)
  }

  /// Vendor and model controls stacked along the composer's bottom edge.
  /// API vendors without a usable key are disabled with the reason.
  private var modelSelector: some View {
    VStack(alignment: .leading, spacing: 4) {
      Menu {
        let subscriptionVendors = agent.vendorOptions.filter { KnownVendors.cliVendors.contains($0) }
        let apiVendors = agent.vendorOptions.filter { KnownVendors.apiKeyVendors.contains($0) }
        if !subscriptionVendors.isEmpty {
          Section("Subscription (CLI via agent-gateway)") {
            ForEach(subscriptionVendors, id: \.self) { vendor in
              vendorMenuButton(vendor)
            }
          }
        }
        if !apiVendors.isEmpty {
          Section("API Key") {
            ForEach(apiVendors, id: \.self) { vendor in
              vendorMenuButton(vendor)
            }
          }
        }
      } label: {
        HStack(spacing: 4) {
          if let vendor = agent.selectedVendor {
            if KnownVendors.cliVendors.contains(vendor) {
              Text("\(SettingsViewModel.displayName(for: vendor)) · Subscription")
            } else {
              Text(SettingsViewModel.displayName(for: vendor))
            }
          } else {
            Text("Choose vendor…")
          }
        }
      }
      .menuStyle(.borderlessButton)
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .help("Vendor that answers the question")
      if let vendor = agent.selectedVendor {
        Picker("Model", selection: Binding(
          get: { agent.selectedModel ?? "" },
          set: { model in Task { await agent.select(model: model) } }
        )) {
          ForEach(agent.modelOptions(for: vendor), id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Model for this vendor")
      }
    }
    .font(.caption)
  }

  private func vendorMenuButton(_ vendor: String) -> some View {
    let availability = agent.availability(of: vendor)
    return Button {
      Task { await agent.select(vendor: vendor) }
    } label: {
      switch availability {
      case .ready: Text(SettingsViewModel.displayName(for: vendor))
      case .unavailableOnThisPlatform: Text(KnownVendors.platformUnavailableReason)
      case .needsCredentialName: Text("\(SettingsViewModel.displayName(for: vendor)) (no API key variable in Settings)")
      case .missingKey(let name): Text("\(SettingsViewModel.displayName(for: vendor)) (\(name) not set)")
      }
    }
    .disabled(!availability.isReady)
  }

  /// Shown above the composer when the selection cannot be used.
  @ViewBuilder private var selectionWarning: some View {
    if let warning = agent.configurationWarning {
      VStack(alignment: .leading, spacing: 6) {
        Label(warning, systemImage: "exclamationmark.triangle")
          .foregroundStyle(.orange)
        SettingsLink { Text("Open Settings…") }
      }
      .font(.callout)
      .padding(.horizontal)
      .padding(.top, 6)
    }
  }

  private var scopePicker: some View {
    HStack(spacing: 8) {
      IconSegmentedControl(selection: $agent.scope, segments: [
        IconSegment(value: AgentScope.page, symbol: "doc", help: "This page: the agent sees the page you are on"),
        IconSegment(value: AgentScope.nearby, symbol: "doc.on.doc", help: "Nearby pages: this page and its neighbours"),
        IconSegment(value: AgentScope.document, symbol: "books.vertical", help: "Whole PDF: the most relevant pages of the document")
      ], size: .compact)
      Image(systemName: "info.circle")
        .font(IconSegmentedControlSize.compact.symbolFont)
        .foregroundStyle(.secondary)
        .help(agent.scopeDescription)
        .accessibilityLabel(agent.scopeDescription)
    }
    .fixedSize()
  }

  private var transcript: some View {
    ScrollViewReader { proxy in
      ScrollView {
        // Eager layout avoids a macOS sheet sizing loop when reopening long answers.
        VStack(spacing: 12) {
          ForEach(agent.transcript, id: \.id) { message in
            MessageView(message: message, documentId: reader.documentId) {
              reader.goToPage($0)
            }
            .id(message.id)
          }
          if agent.inFlight {
            StreamingAnswerView(text: agent.streamingAnswer ?? "")
              .id("streaming")
          }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .onAppear {
        if let id = agent.transcript.last?.id { proxy.scrollTo(id, anchor: .bottom) }
      }
      .onChange(of: agent.threadId) { _, _ in
        if let id = agent.transcript.last?.id { proxy.scrollTo(id, anchor: .bottom) }
      }
      .onChange(of: agent.transcript.count) { _, _ in
        if let id = agent.transcript.last?.id { proxy.scrollTo(id, anchor: .bottom) }
      }
      .onChange(of: agent.streamingAnswer) { _, answer in
        if answer != nil { proxy.scrollTo("streaming", anchor: .bottom) }
      }
    }
  }

  /// A wide, tall input box: the text on top, and along its bottom edge the
  /// vendor / model selector and the send (arrow) or cancel button at the
  /// right. Return inserts a new line; Cmd-Return sends.
  private var composer: some View {
    VStack(spacing: 0) {
      selectionWarning
        .id(configRevision)
      VStack(spacing: 0) {
        ZStack(alignment: .topLeading) {
          TextEditor(text: $agent.input)
            .font(.body)
            .scrollContentBackground(.hidden)
            .focused($inputFocused)
            .frame(minHeight: 78, idealHeight: 112, maxHeight: 160)
            .accessibilityLabel("Question")
          if agent.input.isEmpty {
            Text(questionPlaceholder)
              .foregroundStyle(.secondary)
              .padding(.top, 1)
              .padding(.leading, 5)
              .allowsHitTesting(false)
          }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        if let capture = reader.activeCapture {
          HStack {
            Toggle(isOn: $agent.includeActiveCapture) {
              Label("Include capture (p. \(capture.page))", systemImage: "camera.viewfinder")
                .font(.caption)
            }
            .toggleStyle(.checkbox)
            Spacer()
          }
          .padding(.horizontal, 10)
          .padding(.top, 4)
        }
        HStack(spacing: 8) {
          modelSelector
            .id(configRevision)
          scopePicker
          VoiceInputButton(agent: agent)
          if agent.inFlight {
            Button { agent.cancel() } label: {
              Image(systemName: "stop.circle.fill").font(.title2)
            }
            .buttonStyle(.plain)
            .help("Stop waiting for this answer (Cmd-.)")
            .accessibilityLabel("Cancel")
          } else {
            Button { agent.submit() } label: {
              Image(systemName: "arrow.up.circle.fill").font(.title2)
            }
            .buttonStyle(.plain)
            .foregroundStyle(sendDisabled ? Color.secondary : Flat.userBubble)
            .disabled(sendDisabled)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Send the question (Cmd-Return or Ctrl-M); i or Cmd-L focuses this box")
            .accessibilityLabel("Send")
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
      }
      .background(Flat.assistantBubble, in: RoundedRectangle(cornerRadius: Flat.bubbleRadius))
      .overlay(RoundedRectangle(cornerRadius: Flat.bubbleRadius)
        .stroke(inputFocused ? Flat.userBubble : Flat.border, lineWidth: inputFocused ? 1.5 : 1))
      .padding(.horizontal, 10)
      .padding(.vertical, 10)
    }
  }

  private var questionPlaceholder: String {
    switch agent.scope {
    case .page: "Ask about this page"
    case .nearby: "Ask about these pages"
    case .document: "Ask about this PDF"
    }
  }

  private var sendDisabled: Bool {
    agent.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !agent.canSend
  }

  private var history: some View {
    VStack(alignment: .leading, spacing: 4) {
      IconSegmentedControl(selection: $agent.historyMode, segments: [
        IconSegment(value: HistoryMode.page, symbol: "doc", help: "History for this page"),
        IconSegment(value: HistoryMode.document, symbol: "books.vertical", help: "History for this whole PDF")
      ])
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal)
      .onChange(of: agent.historyMode) { _, _ in Task { await agent.reloadHistory() } }

      if agent.threads.isEmpty {
        ContentUnavailableView("No Conversations Yet", systemImage: "clock",
                               description: Text(agent.historyMode == .page ? "Nothing has been asked about this page." : "Nothing has been asked about this PDF."))
      } else {
        List(agent.threads) { thread in
          Button {
            Task { await agent.selectThread(thread) }
            tab = .chat
          } label: {
            ThreadRow(thread: thread, isSummarizing: agent.summarizingThreadIDs.contains(thread.threadId))
          }
          .buttonStyle(.plain)
          .disabled(agent.inFlight)
          .contextMenu {
            Button(thread.summary == nil ? "Summarize" : "Summarize Again") {
              Task { await agent.summarize(threadId: thread.threadId) }
            }
            .disabled(agent.summarizingThreadIDs.contains(thread.threadId) || agent.selection == nil)
            Button(thread.title == nil ? "Write Title" : "Write New Title") {
              Task { await agent.retitle(threadId: thread.threadId) }
            }
            .disabled(agent.titlingThreadIDs.contains(thread.threadId) || agent.selection == nil)
          }
        }
        .listStyle(.plain)
      }
    }
    .padding(.top, 8)
    .task { await agent.reloadHistory() }
  }
}

/// One transcript bubble. `[<docId> p.<n>]` markers for the open document
/// are rendered inline as "p. n" links that scroll the PDF to that page;
/// markers for other documents stay as text.
private struct MessageView: View {
  let message: ChatMessageRecord
  let documentId: String
  let onCitation: (Int) -> Void

  private var isUser: Bool { message.role == .user }

  /// Chat-app layout: the user's questions sit on the right in the accent
  /// colour, the assistant's answers on the left.
  var body: some View {
    HStack(alignment: .bottom, spacing: 0) {
      if isUser { Spacer(minLength: 40) }
      VStack(alignment: .leading, spacing: 6) {
        Text(isUser ? "You" : "Assistant")
          .font(.caption.bold())
          .foregroundStyle(.secondary)
        Text(Self.attributedContent(message.content, documentId: documentId))
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          .foregroundStyle(message.status == .error ? Color.red : Color.primary)
          .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == Self.citationScheme, let page = Int(url.host() ?? "") else { return .systemAction }
            onCitation(page)
            return .handled
          })
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(10)
      .background(Flat.assistantBubble, in: RoundedRectangle(cornerRadius: Flat.bubbleRadius))
      .overlay(RoundedRectangle(cornerRadius: Flat.bubbleRadius)
        .stroke(isUser ? Flat.userBubble : Flat.border, lineWidth: isUser ? 1.5 : 1))
      if !isUser { Spacer(minLength: 40) }
    }
    .padding(.horizontal)
  }

  private static let citationScheme = "stria-page"

  static func attributedContent(_ content: String, documentId: String) -> AttributedString {
    var result = AttributedString()
    var cursor = content.startIndex
    for marker in CitationParser.markers(in: content) {
      result += AttributedString(String(content[cursor..<marker.range.lowerBound]))
      if marker.docId == documentId, let url = URL(string: "\(citationScheme)://\(marker.page)") {
        var link = AttributedString("p. \(marker.page)")
        link.link = url
        link.foregroundColor = .accentColor
        link.underlineStyle = .single
        result += link
      } else {
        result += AttributedString(String(content[marker.range]))
      }
      cursor = marker.range.upperBound
    }
    result += AttributedString(String(content[cursor...]))
    return result
  }
}

/// The assistant bubble while an answer is still arriving.
private struct StreamingAnswerView: View {
  let text: String

  var body: some View {
    HStack(alignment: .bottom, spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          Text("Assistant").font(.caption.bold()).foregroundStyle(.secondary)
          ProgressView().controlSize(.mini)
        }
        if !text.isEmpty {
          Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
      }
      .padding(10)
      .background(Flat.assistantBubble, in: RoundedRectangle(cornerRadius: Flat.bubbleRadius))
      .overlay(RoundedRectangle(cornerRadius: Flat.bubbleRadius).stroke(Flat.border, lineWidth: 1))
      Spacer(minLength: 40)
    }
    .padding(.horizontal)
  }
}

/// A conversation in the History tab: its title and summary, then the question that
/// started it, the page, the number of messages and when it last changed.
private struct ThreadRow: View {
  let thread: ThreadOverview
  let isSummarizing: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        if let page = thread.pageNumber {
          Text("p. \(page)").font(.caption.bold()).foregroundStyle(.secondary)
        }
        Text("\(thread.messageCount) messages").font(.caption).foregroundStyle(.secondary)
        Spacer()
        Text(RelativeAge.string(from: thread.updatedAt)).font(.caption2).foregroundStyle(.tertiary)
      }
      Text(thread.displayTitle)
        .font(.headline)
        .lineLimit(2)
      summary
      Text(thread.firstQuestion)
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(2)
        .help("First question: \(thread.firstQuestion)")
    }
    .padding(.vertical, 4)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
  }

  @ViewBuilder private var summary: some View {
    if let text = thread.summary {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(text).lineLimit(4)
        if isSummarizing {
          ProgressView().controlSize(.mini)
        } else if !thread.isSummaryCurrent {
          Image(systemName: "clock.badge.exclamationmark").font(.caption).foregroundStyle(.secondary)
            .help("Newer messages are not in this summary yet; right-click > Summarize Again")
        }
      }
    } else if isSummarizing {
      HStack(spacing: 6) {
        ProgressView().controlSize(.mini)
        Text("Summarizing…").foregroundStyle(.secondary)
      }
    } else {
      Text("No summary yet (right-click > Summarize)").font(.callout).foregroundStyle(.tertiary)
    }
  }
}

/// Ctrl-M sends the chat message (terminal habit: Ctrl-M is Return). The
/// handler decides, so it only fires while the chat input has focus.
@MainActor
final class ControlMSendMonitor {
  private var monitor: Any?

  func install(_ handler: @escaping @MainActor () -> Bool) {
    remove()
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      guard flags == .control, event.charactersIgnoringModifiers?.lowercased() == "m" else { return event }
      return handler() ? nil : event
    }
  }

  func remove() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
  }
}
