import CoreGraphics
import Foundation
import Observation
import PDFKit

public enum SidebarMode: Equatable, Sendable {
  case contents
  case thumbnails
}

/// A zoom command for the PDF view, consumed once per id like `PageNavigation`.
public struct ZoomRequest: Equatable, Sendable {
  public enum Kind: Equatable, Sendable { case zoomIn, zoomOut, actualSize, fitWidth }
  public let id: UUID
  public let kind: Kind
}

/// A scroll command for the PDF view, consumed once per id.
public struct ScrollRequest: Equatable, Sendable {
  public enum Kind: Equatable, Sendable { case pageDown, pageUp, lineDown, lineUp }
  public let id: UUID
  public let kind: Kind
}

/// A flattened outline node with a stable id ("0.2.1" = path of indices), so
/// views can select, expand and scroll to the current section.
public struct OutlineRow: Identifiable, Equatable, Sendable {
  public let id: String
  public let title: String
  public let page: Int?
  public let children: [OutlineRow]
  public var optionalChildren: [OutlineRow]? { children.isEmpty ? nil : children }

  public static func make(_ nodes: [OutlineNode], prefix: String = "") -> [OutlineRow] {
    nodes.enumerated().map { index, node in
      let id = prefix.isEmpty ? String(index) : "\(prefix).\(index)"
      return OutlineRow(id: id, title: node.title, page: node.page, children: make(node.children, prefix: id))
    }
  }

  /// Ids of every ancestor of `id` ("0.2.1" -> ["0", "0.2"]).
  public static func ancestorIDs(of id: String) -> [String] {
    let parts = id.split(separator: ".")
    guard parts.count > 1 else { return [] }
    return (1..<parts.count).map { parts.prefix($0).joined(separator: ".") }
  }
}

/// One programmatic navigation request. The id makes a repeated request for
/// the same page distinguishable, so the PDF view never has to clear state.
public struct PageNavigation: Equatable, Sendable {
  public let id: UUID
  public let page: Int
}

/// A snapshot of the currently visible PDF viewport, pinned for side-by-side
/// comparison and optional AI chat context.
public struct PageCapture: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let documentId: String
  public let page: Int
  public let imageURL: URL
  public let createdAt: Date
  public var lastReferencedAt: Date

  public init(id: UUID = UUID(), documentId: String, page: Int, imageURL: URL,
              createdAt: Date = Date(), lastReferencedAt: Date? = nil) {
    self.id = id
    self.documentId = documentId
    self.page = page
    self.imageURL = imageURL
    self.createdAt = createdAt
    self.lastReferencedAt = lastReferencedAt ?? createdAt
  }
}

@MainActor
@Observable
public final class ReaderViewModel {
  public let documentId: String
  public private(set) var title = ""
  public private(set) var pageCount = 0
  public private(set) var currentPage = 1
  public private(set) var navigation: PageNavigation?
  public var requestedPage: Int? { navigation?.page }
  public private(set) var zoom: ZoomRequest?
  public private(set) var scroll: ScrollRequest?
  public private(set) var captureRequest: UUID?
  public private(set) var captures: [PageCapture] = []
  public var activeCaptureID: UUID?
  public var activeCapture: PageCapture? { captures.first { $0.id == activeCaptureID } }
  public private(set) var outline: [OutlineNode] = []
  public private(set) var outlineRows: [OutlineRow] = []
  public private(set) var recentOutlineRowIDs: [String] = []
  public private(set) var currentOutlineNodeID: String?
  public private(set) var pdfDocument: PDFDocument?
  public var sidebarMode: SidebarMode = .contents
  public var pageFieldText = "1"

  private let library: StriaLibrary
  private let debounce: Duration
  private var readingSaveTask: Task<Void, Never>?

  public init(library: StriaLibrary, documentId: String, debounce: Duration = .seconds(1)) {
    self.library = library
    self.documentId = documentId
    self.debounce = debounce
  }

  public func open() async throws {
    let record = try await library.document(id: documentId)
    let url = library.originalURL(documentId: documentId)
    // PDFDocument(url:) parses the file; keep that off the main actor so the
    // library stays responsive while a large PDF opens.
    let loaded = await Task.detached(priority: .userInitiated) { LoadedPDFDocument(PDFDocument(url: url)) }.value
    guard let pdf = loaded.document else {
      throw StriaError.invalidPDF("Could not load the original PDF for \(documentId)")
    }
    title = record.title
    pageCount = record.pageCount
    pdfDocument = pdf
    outline = try await library.outline(documentId: documentId)
    if outline.isEmpty, record.importStatus == .rendering {
      outline = OutlineExtractor.extract(from: pdf)
    }
    outlineRows = OutlineRow.make(outline)
    let initialPage = min(max(record.lastReadPage ?? 1, 1), max(pageCount, 1))
    currentPage = initialPage
    pageFieldText = String(initialPage)
    navigation = PageNavigation(id: UUID(), page: initialPage)
    updateOutlineSelection()
  }

  public func close() async {
    await flushReadingPosition()
    pdfDocument = nil
  }

  public func pageDidChange(to page: Int) {
    guard pageCount > 0 else { return }
    currentPage = min(max(page, 1), pageCount)
    pageFieldText = String(currentPage)
    updateOutlineSelection()
    readingSaveTask?.cancel()
    let documentId = self.documentId
    let pageToSave = currentPage
    let library = self.library
    readingSaveTask = Task {
      do {
        try await Task.sleep(for: debounce)
        try await library.setLastReadPage(documentId: documentId, page: pageToSave)
      } catch is CancellationError {
        return
      } catch {
        return
      }
      readingSaveTask = nil
    }
  }

  public func goToPage(_ page: Int) {
    guard pageCount > 0 else { return }
    navigation = PageNavigation(id: UUID(), page: min(max(page, 1), pageCount))
  }

  public func requestZoom(_ kind: ZoomRequest.Kind) {
    zoom = ZoomRequest(id: UUID(), kind: kind)
  }

  public func requestScroll(_ kind: ScrollRequest.Kind) {
    scroll = ScrollRequest(id: UUID(), kind: kind)
  }

  public func requestCapture() {
    captureRequest = UUID()
  }

  @discardableResult
  public func addCapture(page: Int, pngData: Data) throws -> PageCapture {
    let id = UUID()
    let directory = library.paths.cache.appendingPathComponent("captures/\(documentId)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let fileURL = directory.appendingPathComponent("\(id.uuidString).png")
    try pngData.write(to: fileURL, options: .atomic)
    let clampedPage = pageCount > 0 ? min(max(page, 1), pageCount) : max(page, 1)
    let now = Date()
    let capture = PageCapture(id: id, documentId: documentId, page: clampedPage, imageURL: fileURL,
                              createdAt: now, lastReferencedAt: now)
    captures.insert(capture, at: 0)
    return capture
  }

  public func selectCapture(_ id: UUID?) {
    guard let id else { activeCaptureID = nil; return }
    guard let index = captures.firstIndex(where: { $0.id == id }) else { return }
    var capture = captures.remove(at: index)
    capture.lastReferencedAt = Date()
    captures.insert(capture, at: 0)
    activeCaptureID = id
  }

  public func selectOutlineRow(_ row: OutlineRow) {
    recentOutlineRowIDs.removeAll { $0 == row.id }
    recentOutlineRowIDs.insert(row.id, at: 0)
    if let page = row.page { goToPage(page) }
  }

  /// Flattened navigable outline rows ordered by most recently referenced first,
  /// followed by remaining rows in document order.
  public var outlineRowsByRecency: [OutlineRow] {
    var flat: [OutlineRow] = []
    Self.flattenOutlineRows(outlineRows, into: &flat)
    let navigable = flat.filter { $0.page != nil }
    guard !recentOutlineRowIDs.isEmpty else { return navigable }
    let byID = Dictionary(uniqueKeysWithValues: navigable.map { ($0.id, $0) })
    var ordered: [OutlineRow] = []
    var seen = Set<String>()
    for id in recentOutlineRowIDs {
      if let row = byID[id], seen.insert(id).inserted {
        ordered.append(row)
      }
    }
    for row in navigable where seen.insert(row.id).inserted {
      ordered.append(row)
    }
    return ordered
  }

  private static func flattenOutlineRows(_ rows: [OutlineRow], into result: inout [OutlineRow]) {
    for row in rows {
      result.append(row)
      flattenOutlineRows(row.children, into: &result)
    }
  }

  public func toggleCapture(_ id: UUID) {
    if activeCaptureID == id {
      activeCaptureID = nil
    } else {
      selectCapture(id)
    }
  }

  public func removeCapture(_ id: UUID) {
    guard let index = captures.firstIndex(where: { $0.id == id }) else { return }
    let removed = captures.remove(at: index)
    if activeCaptureID == id { activeCaptureID = nil }
    try? FileManager.default.removeItem(at: removed.imageURL)
  }

  public func commitPageField() {
    let trimmed = pageFieldText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let page = Int(trimmed) else {
      pageFieldText = String(currentPage)
      return
    }
    goToPage(page)
    pageFieldText = String(requestedPage ?? currentPage)
  }

  public func nextPage() {
    guard currentPage < pageCount else { return }
    goToPage(currentPage + 1)
  }

  public func previousPage() {
    guard currentPage > 1 else { return }
    goToPage(currentPage - 1)
  }

  public func flushReadingPosition() async {
    guard let task = readingSaveTask else { return }
    task.cancel()
    readingSaveTask = nil
    do { try await library.setLastReadPage(documentId: documentId, page: currentPage) } catch { }
  }

  /// Read only the requested stored image; opening a reader never expands pages.
  public func thumbnail(page: Int) async throws -> CGImage? {
    try Task.checkCancellation()
    if let image = try await library.pageThumbnail(documentId: documentId, page: page, maxPixel: 240) {
      return image
    }
    // An import may not have stored this page yet. Use a short-lived document
    // rather than sharing the reader's PDFKit objects with a background task.
    let url = library.originalURL(documentId: documentId)
    let task = Task.detached(priority: .utility) {
      try Task.checkCancellation()
      return try autoreleasepool { () throws -> CGImage? in
        guard let document = PDFDocument(url: url), let pdfPage = document.page(at: page - 1) else { return nil }
        return try PageRenderer.render(page: pdfPage, dpi: 72, maxPixelDimension: 240)
      }
    }
    return try await withTaskCancellationHandler {
      try await task.value
    } onCancel: {
      task.cancel()
    }
  }

  private func updateOutlineSelection() {
    currentOutlineNodeID = Self.outlineNodeID(in: outline, page: currentPage)
  }

  static func outlineNodeID(in nodes: [OutlineNode], page: Int) -> String? {
    var candidates: [(id: String, page: Int)] = []
    collectOutline(nodes, prefix: "", into: &candidates)
    return candidates.last(where: { $0.page <= page })?.id
  }

  private static func collectOutline(_ nodes: [OutlineNode], prefix: String, into result: inout [(id: String, page: Int)]) {
    for (index, node) in nodes.enumerated() {
      let id = prefix.isEmpty ? String(index) : "\(prefix).\(index)"
      if let page = node.page { result.append((id, page)) }
      collectOutline(node.children, prefix: id, into: &result)
    }
  }
}

/// Carries a freshly parsed `PDFDocument` back to the main actor. PDFKit
/// objects are not `Sendable`; nothing else touches the document before it
/// is handed over, so the transfer is safe.
private final class LoadedPDFDocument: @unchecked Sendable {
  let document: PDFDocument?
  init(_ document: PDFDocument?) { self.document = document }
}
