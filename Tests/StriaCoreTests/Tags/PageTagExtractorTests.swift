import Foundation
@testable import StriaCore
import Testing

@Suite @MainActor struct PageTagExtractorTests {
  @Test func extractsKeyWordsFromEnglishAndJapaneseText() {
    let english = PageTagExtractor.extract(
      from: "Swift concurrency uses actors and tasks. Actors protect mutable state in Swift concurrency."
    )
    #expect(english.contains { $0.caseInsensitiveCompare("Swift") == .orderedSame })
    #expect(english.contains { $0.caseInsensitiveCompare("concurrency") == .orderedSame })
    #expect(english.contains { $0.caseInsensitiveCompare("actors") == .orderedSame })
    #expect(!english.contains { $0.caseInsensitiveCompare("the") == .orderedSame })

    let japanese = PageTagExtractor.extract(
      from: "機械学習と深層学習の基礎。機械学習では最適化アルゴリズムを学ぶ。"
    )
    #expect(!japanese.isEmpty)
    #expect(japanese.contains { $0.contains("機械") || $0.contains("学習") || $0.contains("最適化") })
  }

  @Test func extractsAndRerunsPerPageAndAcrossWholeBook() async throws {
    try await withAppModelDataRoot { paths in
      let (library, source) = try makeAppModelFixture(
        paths: paths,
        pageTexts: [
          "Transformer architecture introduces attention mechanisms for sequence modeling.",
          "Attention mechanisms allow parallel training in Transformer models.",
          "SQLite stores indexed documents and full-text search tables."
        ]
      )
      let doc = try await library.importDocument(at: source, runOCR: false).document
      let viewModel = LibraryViewModel(library: library)
      await viewModel.refresh()

      // Per-page extraction and re-run.
      let page1Tags = await viewModel.extractPageTags(documentId: doc.id, page: 1)
      #expect(!page1Tags.isEmpty)
      #expect(await viewModel.pageTags(documentId: doc.id, page: 1) == page1Tags)

      // Whole-book extraction across every page.
      await viewModel.extractBookTags(documentId: doc.id)
      let allTags = await viewModel.documentTags(documentId: doc.id)
      #expect(!allTags.isEmpty)

      let transformer = try #require(allTags.first { $0.tag.caseInsensitiveCompare("Transformer") == .orderedSame })
      #expect(transformer.pages == [1, 2])
      let sqlite = try #require(allTags.first { $0.tag.caseInsensitiveCompare("SQLite") == .orderedSame })
      #expect(sqlite.pages == [3])

      // Re-running a single page replaces its stored tags cleanly.
      try await library.store.setPageTags(documentId: doc.id, page: 3, tags: ["CustomTag"])
      #expect(await viewModel.pageTags(documentId: doc.id, page: 3) == ["CustomTag"])
      let rerunPage3 = await viewModel.extractPageTags(documentId: doc.id, page: 3)
      #expect(rerunPage3.contains { $0.caseInsensitiveCompare("SQLite") == .orderedSame })
      #expect(!rerunPage3.contains("CustomTag"))
    }
  }

  @Test func defaultAIModelFallbacksAndDedicatedTagModelOverride() async throws {
    try await withAppModelDataRoot { paths in
      let fakeAgent = FakeAgentService()
      await fakeAgent.enqueue(.success("[\"DefaultTag1\", \"DefaultTag2\"]"))
      await fakeAgent.enqueue(.success("[\"DedicatedTag\"]"))

      var config = StriaConfig.defaults
      config.defaultModel = .init(vendor: "gemini", model: "gemini-2.5-flash")
      let (library, source) = try makeAppModelFixture(
        paths: paths,
        pageTexts: ["Sample document text about distributed consensus."],
        agent: fakeAgent,
        config: config
      )
      let doc = try await library.importDocument(at: source, runOCR: false).document

      // Default AI Model supplies fallback for chat, summary, OCR, and tags.
      #expect(config.effectiveAgentSelection == AgentSelection(vendor: "gemini", model: "gemini-2.5-flash"))
      #expect(config.effectiveSummarySelection == AgentSelection(vendor: "gemini", model: "gemini-2.5-flash"))
      #expect(config.effectiveOCRSelection == AgentSelection(vendor: "gemini", model: "gemini-2.5-flash"))
      #expect(config.effectiveTagSelection == AgentSelection(vendor: "gemini", model: "gemini-2.5-flash"))

      let reader = ReaderViewModel(library: library, documentId: doc.id)
      try await reader.open()
      let pane = AgentPaneViewModel(library: library, reader: reader)
      await pane.loadSelection()
      #expect(pane.selectedVendor == "gemini")
      #expect(pane.selectedModel == "gemini-2.5-flash")

      // Tag extraction uses the Default AI Model when tags.vendor is unset.
      let defaultTags = try await library.extractPageTags(documentId: doc.id, page: 1)
      #expect(defaultTags == ["DefaultTag1", "DefaultTag2"])
      let firstRequest = try #require(await fakeAgent.requests.last)
      #expect(firstRequest.settings.vendor == "gemini")
      #expect(firstRequest.settings.model == "gemini-2.5-flash")

      // Setting a dedicated Tag model in Settings overrides the default model.
      let settings = SettingsViewModel(library: library, processEnvironment: [:])
      #expect(settings.defaultVendor == "gemini")
      #expect(settings.defaultModel == "gemini-2.5-flash")
      settings.tagVendor = "openai"
      settings.tagModel = "gpt-5.4-mini"
      #expect(settings.save())

      let overrideTags = try await library.extractPageTags(documentId: doc.id, page: 1)
      #expect(overrideTags == ["DedicatedTag"])
      let secondRequest = try #require(await fakeAgent.requests.last)
      #expect(secondRequest.settings.vendor == "openai")
      #expect(secondRequest.settings.model == "gpt-5.4-mini")
      await reader.close()
    }
  }
}
