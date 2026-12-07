import Foundation
import StriaCore
import Testing

@Suite @MainActor struct AgentPaneViewModelTests {
@Test func agentPaneDescribesScopesAndSendsSuccessfulAsk() async throws {
  try await withAppModelDataRoot { paths in
    let fakeAgent = FakeAgentService()
    let (library, source) = try makeAppModelFixture(paths: paths, pageTexts: ["one", "two", "three"], agent: fakeAgent)
    let imported = try await library.importDocument(at: source, runOCR: false)
    let reader = ReaderViewModel(library: library, documentId: imported.document.id)
    try await reader.open()
    let pane = AgentPaneViewModel(library: library, reader: reader)
    #expect(pane.isNewChat)
    reader.pageDidChange(to: 2)
    #expect(pane.scopeDescription == "Sees page 2")
    pane.scope = .nearby
    reader.pageDidChange(to: 1)
    #expect(pane.scopeDescription == "Sees pages 1-2")
    pane.scope = .document
    #expect(pane.scopeDescription == "Sees up to 4 relevant pages of fixture, including page 1")

    pane.scope = .page
    reader.pageDidChange(to: 2)
    pane.input = "What is here?"
    await pane.send()
    #expect(pane.threadId != nil)
    #expect(pane.transcript.count == 2)
    #expect(pane.threads.count == 1)
    #expect(pane.threads.first?.firstQuestion == "What is here?")
    #expect(pane.threads.first?.messageCount == 2)
    #expect(pane.input.isEmpty)
    #expect(!pane.isNewChat)
    pane.newChat()
    #expect(pane.isNewChat)
    #expect(pane.threads.count == 1)
    await reader.close()
  }
}

@Test func agentPaneShowsPersistedFailureAndUnavailableNotice() async throws {
  try await withAppModelDataRoot { paths in
    let fakeAgent = FakeAgentService()
    await fakeAgent.enqueue(.failure(.failed("provider failed")))
    await fakeAgent.enqueue(.failure(.unavailable("credentials unavailable")))
    let (library, source) = try makeAppModelFixture(paths: paths, pageTexts: ["one"], agent: fakeAgent)
    let imported = try await library.importDocument(at: source, runOCR: false)
    let reader = ReaderViewModel(library: library, documentId: imported.document.id)
    try await reader.open()
    let pane = AgentPaneViewModel(library: library, reader: reader)
    pane.input = "fail"
    await pane.send()
    #expect(pane.threadId != nil)
    #expect(pane.transcript.last?.status == .error)
    #expect(pane.transcript.last?.content.contains("provider failed") == true)
    #expect(pane.notice == nil)
    let historyBeforeUnavailable = try await library.history(documentId: imported.document.id)

    pane.newChat()
    pane.input = "unavailable"
    await pane.send()
    #expect(pane.notice?.contains("credentials unavailable") == true)
    #expect(pane.transcript.isEmpty)
    #expect(try await library.history(documentId: imported.document.id) == historyBeforeUnavailable)
    #expect(try await library.store.agentRuns(documentId: imported.document.id).count == 1)
    await reader.close()
  }
}

@Test func agentPaneCitationPagesAndHistorySelectionNavigate() async throws {
  try await withAppModelDataRoot { paths in
    let (library, source) = try makeAppModelFixture(paths: paths, pageTexts: ["1", "2", "3", "4"])
    let imported = try await library.importDocument(at: source, runOCR: false)
    let reader = ReaderViewModel(library: library, documentId: imported.document.id)
    try await reader.open()
    let pane = AgentPaneViewModel(library: library, reader: reader)
    let message = ChatMessageRecord(
      id: 1, threadId: "thread", role: .assistant, status: .ok,
      content: "[\(imported.document.id) p.3] [ffffffffffffffff p.2] [\(imported.document.id) p.3]",
      documentId: imported.document.id, pageNumber: 4, createdAt: Date()
    )
    #expect(pane.citationPages(in: message) == [3])
    let thread = ThreadOverview(threadId: "thread", documentId: imported.document.id, pageNumber: 4, firstQuestion: "q",
                                summary: nil, isSummaryCurrent: false, messageCount: 1, lastMessageId: 1, updatedAt: Date())
    await pane.selectThread(thread)
    #expect(reader.requestedPage == 4)
    #expect(pane.threadId == "thread")
    await reader.close()
  }
}

@Test func pendingQuestionIsShownThenReplacedOrRemoved() async throws {
  try await withAppModelDataRoot { paths in
    let fakeAgent = FakeAgentService()
    await fakeAgent.enqueue(.failure(.unavailable("no credentials")))
    let (library, source) = try makeAppModelFixture(paths: paths, pageTexts: ["one"], agent: fakeAgent)
    let imported = try await library.importDocument(at: source, runOCR: false)
    let reader = ReaderViewModel(library: library, documentId: imported.document.id)
    try await reader.open()
    let pane = AgentPaneViewModel(library: library, reader: reader, historyDebounce: .milliseconds(10))
    pane.input = "first"
    await pane.send()
    #expect(pane.transcript.isEmpty)
    #expect(pane.notice == "no credentials")

    pane.input = "second"
    pane.submit()
    // Image preparation is lazy and may take longer under a parallel test run.
    for _ in 0..<500 where pane.transcript.last?.role != .assistant {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(pane.transcript.map(\.role) == [.user, .assistant])
    #expect(pane.transcript.allSatisfy { $0.id != AgentPaneViewModel.pendingMessageID })

    pane.historyMode = .page
    pane.scheduleHistoryReload()
    pane.scheduleHistoryReload()
    for _ in 0..<500 where pane.threads.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(pane.threads.count == 1)
    await reader.close()
  }
}

@Test func conversationsAreSummarizedFromTheFirstQuestion() async throws {
  try await withAppModelDataRoot { paths in
    let fakeAgent = FakeAgentService()
    var config = StriaConfig.testing
    config.agent.autoSummarize = true
    let (library, source) = try makeAppModelFixture(paths: paths, pageTexts: ["one", "two"], agent: fakeAgent, config: config)
    let imported = try await library.importDocument(at: source, runOCR: false)
    let reader = ReaderViewModel(library: library, documentId: imported.document.id)
    try await reader.open()
    let pane = AgentPaneViewModel(library: library, reader: reader)
    await fakeAgent.enqueue(.success("first answer"))
    await fakeAgent.enqueue(.success("Title: \"Page one contents\"."))
    await fakeAgent.enqueue(.success("```\nThe user asked about page one.\n```"))
    pane.input = "What is on page one?"
    await pane.send()
    #expect(pane.chatTitle == "What is on page one?")
    let thread = try #require(pane.threadId)
    for _ in 0..<100 where pane.threads.first?.summary == nil { try await Task.sleep(for: .milliseconds(20)) }
    #expect(pane.currentThread?.title == "Page one contents")
    #expect(pane.chatTitle == "Page one contents")
    #expect(pane.threads.first?.title == "Page one contents")
    let requests = await fakeAgent.requests
    #expect(requests.map(\.systemPrompt).suffix(2) == [AgentDefaults.titlePrompt, AgentDefaults.summaryPrompt])
    let overview = try #require(pane.threads.first)
    #expect(overview.summary == "The user asked about page one.")
    #expect(overview.isSummaryCurrent)
    #expect(overview.firstQuestion == "What is on page one?")
    let summaryRequest = try #require(await fakeAgent.requests.last)
    #expect(summaryRequest.systemPrompt == AgentDefaults.summaryPrompt)
    #expect(summaryRequest.contextPages.isEmpty)
    #expect(summaryRequest.question.contains("User: What is on page one?"))
    #expect(summaryRequest.question.contains("Assistant: first answer"))

    // A manual re-summary with a failing vendor keeps the old summary.
    await fakeAgent.enqueue(.failure(.failed("down")))
    await pane.summarize(threadId: thread)
    #expect(pane.threads.first?.summary == "The user asked about page one.")
    #expect(pane.notice?.contains("down") == true)

    // Regenerating the title replaces it; a failure keeps the old one.
    await fakeAgent.enqueue(.success("Page one, revisited"))
    await pane.retitle()
    #expect(pane.chatTitle == "Page one, revisited")
    await fakeAgent.enqueue(.failure(.failed("offline")))
    await pane.retitle()
    #expect(pane.chatTitle == "Page one, revisited")
    #expect(pane.notice == "Could not title the conversation: offline")
    // A follow-up keeps the title and only refreshes the summary.
    let before = await fakeAgent.requests.count
    await fakeAgent.enqueue(.success("second answer"))
    await fakeAgent.enqueue(.success("Updated summary."))
    pane.input = "And page two?"
    await pane.send()
    for _ in 0..<100 where pane.threads.first?.summary != "Updated summary." { try await Task.sleep(for: .milliseconds(20)) }
    #expect(await fakeAgent.requests.count == before + 2)
    #expect(pane.chatTitle == "Page one, revisited")
    pane.newChat()
    #expect(pane.chatTitle == "New Chat")
    await reader.close()
  }
}

@Test func previousChatsResumeNewestFirstAndKnowTheirStartPage() async throws {
  try await withAppModelDataRoot { paths in
    let (library, source) = try makeAppModelFixture(paths: paths, pageTexts: ["1", "2", "3"])
    let imported = try await library.importDocument(at: source, runOCR: false)
    let reader = ReaderViewModel(library: library, documentId: imported.document.id)
    try await reader.open()
    let pane = AgentPaneViewModel(library: library, reader: reader)
    #expect(await pane.resumePreviousChat() == false)
    #expect(pane.notice == "No earlier conversation about this PDF.")

    reader.pageDidChange(to: 1)
    pane.input = "older"
    await pane.send()
    let older = try #require(pane.threadId)
    pane.newChat()
    reader.pageDidChange(to: 3)
    pane.input = "newer"
    await pane.send()
    let newer = try #require(pane.threadId)
    reader.pageDidChange(to: 2)
    pane.input = "follow-up on another page"
    await pane.send()
    #expect(pane.conversationStartPage == 3)
    pane.goToConversationStart()
    #expect(reader.requestedPage == 3)

    pane.newChat()
    #expect(pane.conversationStartPage == nil)
    #expect(await pane.resumePreviousChat())
    #expect(pane.threadId == newer)
    #expect(await pane.resumePreviousChat())
    #expect(pane.threadId == older)
    #expect(pane.conversationStartPage == 1)
    #expect(await pane.resumePreviousChat() == false)
    #expect(pane.notice == "No older conversation about this PDF.")
    #expect(pane.threadId == older)
    await reader.close()
  }
}

@Test func reopeningBookPreservesConversationSessionAndReadingPosition() async throws {
  try await withAppModelDataRoot { paths in
    let fakeAgent = FakeAgentService()
    await fakeAgent.enqueue(.success("Answer one"))
    await fakeAgent.enqueue(.success("Answer two"))
    let (library, sourceA) = try makeAppModelFixture(paths: paths, pageTexts: ["A1", "A2", "A3"], agent: fakeAgent)
    let sourceB = paths.root.appendingPathComponent("book-b.pdf")
    try SamplePDFFactory.makePDF(at: sourceB, pages: ["B1", "B2"])
    let docA = try await library.importDocument(at: sourceA, runOCR: false).document
    let docB = try await library.importDocument(at: sourceB, runOCR: false).document

    let app = AppModel(library: library, debounce: .seconds(5))
    await app.open(documentId: docA.id)
    let readerA = try #require(app.reader)
    let agentA = try #require(app.agent)
    readerA.pageDidChange(to: 2)
    agentA.input = "First question about A"
    await agentA.send()
    let threadA = try #require(agentA.threadId)
    #expect(agentA.transcript.count == 2)

    // Return to book list and open another book, then return to Book A.
    await app.showLibrary()
    await app.open(documentId: docB.id)
    let agentB = try #require(app.agent)
    #expect(agentB.isNewChat)
    agentB.input = "Question about B"
    await agentB.send()
    let threadB = try #require(agentB.threadId)
    #expect(threadB != threadA)

    await app.showLibrary()
    await app.open(documentId: docA.id)
    let reopenedReader = try #require(app.reader)
    let reopenedAgent = try #require(app.agent)
    #expect(reopenedReader.currentPage == 2)
    #expect(reopenedReader.requestedPage == 2)
    #expect(reopenedAgent.threadId == threadA)
    #expect(reopenedAgent.transcript.count == 2)
    #expect(!reopenedAgent.isNewChat)

    // Follow-up in reopened Book A continues the same session with prior history.
    reopenedAgent.input = "Follow-up about A"
    await reopenedAgent.send()
    #expect(reopenedAgent.threadId == threadA)
    #expect(reopenedAgent.transcript.count == 4)
    let lastRequest = try #require(await fakeAgent.requests.last)
    #expect(lastRequest.history.map(\.content) == ["First question about A", "Answer one"])

    // Explicit New Chat clears draft input and persists across book list round-trip.
    reopenedAgent.input = "unsent draft"
    reopenedAgent.newChat()
    #expect(reopenedAgent.input.isEmpty)
    await app.showLibrary()
    await app.open(documentId: docA.id)
    let afterNewChat = try #require(app.agent)
    #expect(afterNewChat.isNewChat)
    #expect(afterNewChat.threadId == nil)

    // Resuming a thread persists it again.
    #expect(await afterNewChat.resumePreviousChat())
    #expect(afterNewChat.threadId == threadA)
    await app.showLibrary()
    await app.open(documentId: docA.id)
    #expect(app.agent?.threadId == threadA)

    await app.showLibrary()
    _ = try await library.store.deleteDocument(id: docA.id)
    #expect(try await library.lastActiveThread(documentId: docA.id) == .unset)
  }
}

@Test func failedNewChatDoesNotLeakThreadIdAndExistingThreadSurvivesError() async throws {
  try await withAppModelDataRoot { paths in
    let fakeAgent = FakeAgentService()
    await fakeAgent.enqueue(.failure(.unavailable("missing key")))
    await fakeAgent.enqueue(.success("ok answer"))
    await fakeAgent.enqueue(.failure(.unavailable("temporary outage")))
    let (library, source) = try makeAppModelFixture(paths: paths, pageTexts: ["one"], agent: fakeAgent)
    let doc = try await library.importDocument(at: source, runOCR: false).document
    let reader = ReaderViewModel(library: library, documentId: doc.id)
    try await reader.open()
    let pane = AgentPaneViewModel(library: library, reader: reader)

    // Failure on a brand-new chat restores threadId to nil so isNewChat stays true.
    pane.input = "will fail"
    await pane.send()
    #expect(pane.threadId == nil)
    #expect(pane.isNewChat)
    #expect(pane.transcript.isEmpty)

    // After a real exchange, a subsequent unavailable error keeps the thread intact.
    pane.input = "real question"
    await pane.send()
    let activeThread = try #require(pane.threadId)
    #expect(pane.transcript.count == 2)

    pane.input = "follow-up during outage"
    await pane.send()
    #expect(pane.threadId == activeThread)
    #expect(pane.transcript.count == 2)
    #expect(pane.notice == "temporary outage")

    // Refreshing after sync reloads the open transcript without losing the session.
    await pane.refreshAfterSync()
    #expect(pane.threadId == activeThread)
    #expect(pane.transcript.count == 2)
    await reader.close()
  }
}

@Test func unsetPreferenceRestoresLatestSyncedThread() async throws {
  try await withAppModelDataRoot { paths in
    let (library, source) = try makeAppModelFixture(paths: paths, pageTexts: ["one", "two"])
    let doc = try await library.importDocument(at: source, runOCR: false).document
    let response = try await library.ask(AskRequest(question: "synced question", context: .page(docId: doc.id, page: 1)))
    #expect(try await library.lastActiveThread(documentId: doc.id) == .unset)

    let reader = ReaderViewModel(library: library, documentId: doc.id)
    try await reader.open()
    let pane = AgentPaneViewModel(library: library, reader: reader)
    await pane.restoreLastConversation()
    #expect(pane.threadId == response.threadId)
    #expect(pane.transcript.count == 2)
    await reader.close()
  }
}

@Test func capturesSupportSwitchingAndMidChatContextUpdates() async throws {
  try await withAppModelDataRoot { paths in
    let fakeAgent = FakeAgentService()
    let (library, source) = try makeAppModelFixture(paths: paths, pageTexts: ["P1", "P2", "P3"], agent: fakeAgent)
    let doc = try await library.importDocument(at: source, runOCR: false).document
    let reader = ReaderViewModel(library: library, documentId: doc.id)
    try await reader.open()
    let pane = AgentPaneViewModel(library: library, reader: reader)

    let captureA = try reader.addCapture(page: 1, pngData: Data([0x89, 0x50, 0x4E, 0x47]))
    let captureB = try reader.addCapture(page: 2, pngData: Data([0x89, 0x50, 0x4E, 0x47, 0x01]))
    #expect(reader.captures.count == 2)
    #expect(FileManager.default.fileExists(atPath: captureA.imageURL.path))
    #expect(reader.activeCapture == nil)

    // Turn 1: starts on page 1 without capture.
    reader.pageDidChange(to: 1)
    pane.scope = .page
    pane.input = "Turn 1 on page 1"
    await pane.send()
    let threadId = try #require(pane.threadId)
    let firstRequest = try #require(await fakeAgent.requests.last)
    #expect(firstRequest.contextPages.map(\.page) == [1])
    #expect(firstRequest.captures.isEmpty)

    // Turn 2 (mid-chat): move to page 3, open Capture A, enable capture context.
    reader.pageDidChange(to: 3)
    reader.toggleCapture(captureA.id)
    #expect(reader.activeCapture?.id == captureA.id)
    pane.includeActiveCapture = true
    #expect(pane.scopeDescription == "Sees page 3, plus capture (p. 1)")
    pane.input = "Compare with capture A"
    await pane.send()
    #expect(pane.threadId == threadId)
    let secondRequest = try #require(await fakeAgent.requests.last)
    #expect(secondRequest.contextPages.contains { $0.page == 3 })
    #expect(secondRequest.captures.map(\.imagePath) == [captureA.imageURL])
    #expect(secondRequest.history.count == 2)

    // Turn 3 (mid-chat): switch directly to Capture B and change scope to nearby.
    reader.toggleCapture(captureB.id)
    #expect(reader.activeCapture?.id == captureB.id)
    pane.scope = .nearby
    pane.input = "Now compare with capture B"
    await pane.send()
    #expect(pane.threadId == threadId)
    let thirdRequest = try #require(await fakeAgent.requests.last)
    #expect(thirdRequest.captures.map(\.imagePath) == [captureB.imageURL])
    #expect(thirdRequest.history.count == 4)

    // Turn 4 (mid-chat): close capture -> no capture attached even with flag enabled.
    reader.toggleCapture(captureB.id)
    #expect(reader.activeCapture == nil)
    pane.input = "Without capture"
    await pane.send()
    let fourthRequest = try #require(await fakeAgent.requests.last)
    #expect(fourthRequest.captures.isEmpty)

    // Removing a capture deletes its file and clears activeCaptureID.
    reader.selectCapture(captureA.id)
    reader.removeCapture(captureA.id)
    #expect(reader.activeCapture == nil)
    #expect(reader.captures.map(\.id) == [captureB.id])
    #expect(!FileManager.default.fileExists(atPath: captureA.imageURL.path))
    await reader.close()
  }
}
}
