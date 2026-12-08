import Foundation
import NaturalLanguage
import PDFKit

/// Aggregated tag entry across all pages of a document.
public struct DocumentTagSummary: Identifiable, Equatable, Hashable, Sendable {
  public var id: String { tag.lowercased() }
  public let tag: String
  public let pages: [Int]
  public var count: Int { pages.count }

  public init(tag: String, pages: [Int]) {
    self.tag = tag
    self.pages = pages
  }
}

/// Progress of a whole-book tag extraction run.
public struct TagExtractionProgress: Equatable, Sendable {
  public var completed: Int
  public var total: Int

  public init(completed: Int, total: Int) {
    self.completed = completed
    self.total = total
  }
}

/// Extracts key words from page text (Japanese, English, and mixed technical text)
/// using Apple's on-device NaturalLanguage tagger.
public enum PageTagExtractor {
  private static let englishStopwords: Set<String> = [
    "the", "and", "for", "with", "that", "this", "from", "are", "was", "were", "have", "has", "had",
    "not", "but", "you", "your", "can", "will", "into", "about", "more", "than", "then", "also",
    "such", "only", "when", "where", "which", "while", "what", "who", "how", "why", "all", "any",
    "each", "other", "some", "most", "many", "much", "very", "just", "over", "under", "between",
    "through", "during", "before", "after", "above", "below", "same", "both", "few", "own", "here",
    "there", "these", "those", "their", "them", "they", "been", "being", "does", "did", "doing",
    "would", "should", "could", "might", "must", "shall", "may", "page", "figure", "table", "section",
    "chapter", "example", "using", "used", "use", "make", "made", "one", "two", "three", "first", "second"
  ]

  private static let japaneseStopwords: Set<String> = [
    "こと", "もの", "ため", "これ", "それ", "あれ", "ここ", "そこ", "どこ", "よう", "とき", "場合",
    "など", "ほか", "ところ", "わけ", "はず", "まま", "ほう", "うち", "あと", "まえ", "すべて",
    "それぞれ", "これら", "それら", "ページ", "図", "表", "章", "節", "例", "次", "前", "後",
    "上", "下", "中", "内", "外", "方", "点", "的", "性", "化", "者", "等", "他", "各", "全"
  ]

  public static func extract(from text: String, limit: Int = 8) -> [String] {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, limit > 0 else { return [] }

    let tagger = NLTagger(tagSchemes: [.nameTypeOrLexicalClass])
    tagger.string = trimmed
    let options: NLTagger.Options = [.omitWhitespace, .omitPunctuation, .joinNames]
    let range = trimmed.startIndex..<trimmed.endIndex

    var scores: [String: Double] = [:]
    var displayForms: [String: String] = [:]
    var firstSeen: [String: Int] = [:]
    var position = 0

    tagger.enumerateTags(in: range, unit: .word, scheme: .nameTypeOrLexicalClass, options: options) { tag, tokenRange in
      defer { position += 1 }
      let raw = String(trimmed[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
      guard isCandidate(raw) else { return true }
      let weight: Double
      switch tag {
      case .personalName, .placeName, .organizationName:
        weight = 2.0
      case .noun, .otherWord, .other, nil:
        weight = 1.0
      case .adjective where raw.first?.isUppercase == true:
        weight = 1.0
      default:
        return true
      }

      let key = raw.lowercased()
      if displayForms[key] == nil {
        displayForms[key] = raw
        firstSeen[key] = position
      }
      scores[key, default: 0] += weight
      return true
    }

    return scores
      .sorted { lhs, rhs in
        if lhs.value != rhs.value { return lhs.value > rhs.value }
        return (firstSeen[lhs.key] ?? 0) < (firstSeen[rhs.key] ?? 0)
      }
      .prefix(limit)
      .compactMap { displayForms[$0.key] }
  }

  private static func isCandidate(_ token: String) -> Bool {
    guard !token.isEmpty else { return false }
    if token.allSatisfy({ $0.isNumber || $0.isPunctuation || $0.isSymbol }) { return false }
    let hasJapanese = token.unicodeScalars.contains { scalar in
      (0x3040...0x30FF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value)
    }
    if hasJapanese {
      guard token.count >= 2 else { return false }
      if japaneseStopwords.contains(token) { return false }
      let onlyHiragana = token.unicodeScalars.allSatisfy { (0x3040...0x309F).contains($0.value) }
      if onlyHiragana && token.count <= 2 { return false }
      return true
    }
    let lowered = token.lowercased()
    guard lowered.count >= 3 else { return false }
    return !englishStopwords.contains(lowered)
  }
  public static let aiSystemPrompt = """
    Extract up to 8 key terms or topic tags from the provided document page text. \
    Preserve the original language (Japanese or English). \
    Respond with ONLY a JSON array of short strings, e.g. ["term1", "term2"]. No markdown fences or commentary.
    """

  public static func parseAITags(from reply: String, limit: Int = 8) -> [String] {
    let cleaned = reply
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "```json", with: "")
      .replacingOccurrences(of: "```", with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    var rawTags: [String] = []
    if let start = cleaned.firstIndex(of: "["), let end = cleaned.lastIndex(of: "]"), start <= end {
      let slice = String(cleaned[start...end])
      if let data = slice.data(using: .utf8), let decoded = try? JSONDecoder().decode([String].self, from: data) {
        rawTags = decoded
      }
    }
    if rawTags.isEmpty {
      rawTags = cleaned
        .components(separatedBy: CharacterSet(charactersIn: ",\n"))
        .map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-*•\"'[]"))) }
    }
    var seen = Set<String>()
    var result: [String] = []
    for tag in rawTags {
      let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, trimmed.count <= 48 else { continue }
      let key = trimmed.lowercased()
      if seen.insert(key).inserted {
        result.append(trimmed)
        if result.count >= limit { break }
      }
    }
    return result
  }
}

extension StriaLibrary {
  /// Extracts and saves key-word tags for a single page. Uses the configured
  /// tag AI model (falling back to the default AI model) when available, and
  /// falls back to on-device NaturalLanguage extraction otherwise.
  @discardableResult
  public func extractPageTags(documentId: String, page: Int, limit: Int = 8) async throws -> [String] {
    let info = try await store.pageInfo(documentId: documentId, page: page)
    let sourceText: String
    if let ocr = info?.ocrText, !ocr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      sourceText = ocr
    } else {
      let url = originalURL(documentId: documentId)
      sourceText = await Task.detached(priority: .userInitiated) {
        PDFDocument(url: url)?.page(at: page - 1)?.string ?? ""
      }.value
    }
    let tags = await extractTags(from: sourceText, limit: limit)
    try await store.setPageTags(documentId: documentId, page: page, tags: tags)
    return tags
  }

  /// Extracts and saves key-word tags page-by-page across the entire document.
  @discardableResult
  public func extractBookTags(
    documentId: String,
    limit: Int = 8,
    onProgress: (@Sendable (TagExtractionProgress) -> Void)? = nil
  ) async throws -> Int {
    let pages = try await store.pageNumbers(documentId: documentId)
    let total = pages.count
    guard total > 0 else { return 0 }
    let infos = try await store.pageInfos(documentId: documentId)
    let ocrByPage = Dictionary(uniqueKeysWithValues: infos.map { ($0.pageNumber, $0.ocrText) })
    let url = originalURL(documentId: documentId)

    let textsByPage: [(Int, String)] = try await Task.detached(priority: .userInitiated) {
      let pdf = PDFDocument(url: url)
      var results: [(Int, String)] = []
      results.reserveCapacity(total)
      for pageNumber in pages {
        try Task.checkCancellation()
        let text: String
        if let ocr = ocrByPage[pageNumber] ?? nil, !ocr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          text = ocr
        } else {
          text = pdf?.page(at: pageNumber - 1)?.string ?? ""
        }
        results.append((pageNumber, text))
      }
      return results
    }.value

    for (index, entry) in textsByPage.enumerated() {
      try Task.checkCancellation()
      let tags = await extractTags(from: entry.1, limit: limit)
      try await store.setPageTags(documentId: documentId, page: entry.0, tags: tags)
      onProgress?(TagExtractionProgress(completed: index + 1, total: total))
    }
    return total
  }

  private func extractTags(from text: String, limit: Int) async -> [String] {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let config = environment.config
    if let selection = config.effectiveTagSelection,
       KnownVendors.isAvailableOnThisPlatform(selection.vendor, platform: environment.platform) {
      let settings = ServiceSettings(
        vendor: selection.vendor,
        model: selection.model,
        apiKeyEnvironment: config.agent.credential(for: selection.vendor),
        timeoutSeconds: config.tags.timeoutSeconds
      )
      let request = AgentRequest(
        question: String(trimmed.prefix(12_000)),
        systemPrompt: PageTagExtractor.aiSystemPrompt,
        contextPages: [],
        history: [],
        settings: settings
      )
      if let answer = try? await environment.agentService.ask(request) {
        let aiTags = PageTagExtractor.parseAITags(from: answer.text, limit: limit)
        if !aiTags.isEmpty { return aiTags }
      }
    }
    return PageTagExtractor.extract(from: trimmed, limit: limit)
  }

  public func documentTags(documentId: String) async throws -> [DocumentTagSummary] {
    try await store.documentTagIndex(documentId: documentId)
  }

  public func pageTags(documentId: String, page: Int) async throws -> [String] {
    try await store.pageInfo(documentId: documentId, page: page)?.ocrTags ?? []
  }
}
