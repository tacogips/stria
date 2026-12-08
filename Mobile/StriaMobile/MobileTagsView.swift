import SwiftUI
import StriaCore

/// Sheet showing tags for the current page and across the whole book, with
/// per-page re-extraction, whole-book extraction, and tag -> page-list jump.
struct MobileTagsSheet: View {
  let model: MobileModel
  let reader: ReaderViewModel
  @Environment(\.dismiss) private var dismiss
  @State private var currentPageTags: [String] = []
  @State private var bookTags: [DocumentTagSummary] = []
  @State private var query = ""
  @State private var extractingPage = false
  @State private var selectedTag: DocumentTagSummary?

  private var filteredBookTags: [DocumentTagSummary] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return bookTags }
    return bookTags.filter { $0.tag.localizedCaseInsensitiveContains(trimmed) }
  }

  private var progress: TagExtractionProgress? {
    model.library.tagExtractionProgress[reader.documentId]
  }

  var body: some View {
    NavigationStack {
      List {
        currentPageSection
        bookTagsSection
      }
      .listStyle(.insetGrouped)
      .scrollContentBackground(.hidden)
      .background(Flat.canvas)
      .navigationTitle("Tags")
      .navigationBarTitleDisplayMode(.inline)
      .searchable(text: $query, prompt: "Filter tags")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
      .navigationDestination(item: $selectedTag) { summary in
        MobileTagPagesView(reader: reader, summary: summary) {
          dismiss()
        }
      }
      .task(id: "\(reader.currentPage)-\(model.library.tagRevision)-\(model.syncRevision)") {
        await reload()
      }
    }
  }

  private var currentPageSection: some View {
    Section("Page \(reader.currentPage)") {
      if currentPageTags.isEmpty {
        Text("No tags extracted for this page yet.")
          .font(.callout)
          .foregroundStyle(.secondary)
      } else {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], alignment: .leading, spacing: 8) {
          ForEach(currentPageTags, id: \.self) { tag in
            Button {
              selectedTag = summaryFor(tag: tag)
            } label: {
              Text(tag)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Flat.ink, in: Capsule())
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 4)
      }
      Button {
        Task {
          extractingPage = true
          _ = await model.library.extractPageTags(documentId: reader.documentId, page: reader.currentPage)
          await reload()
          extractingPage = false
        }
      } label: {
        HStack {
          Label(currentPageTags.isEmpty ? "Extract Tags for Page \(reader.currentPage)" : "Re-run Page \(reader.currentPage)",
                systemImage: "arrow.clockwise")
          if extractingPage {
            Spacer()
            ProgressView().controlSize(.small)
          }
        }
      }
      .disabled(extractingPage || progress != nil)
    }
  }

  private var bookTagsSection: some View {
    Section {
      if let progress {
        VStack(alignment: .leading, spacing: 6) {
          ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
          HStack {
            Text("Extracting tags… \(progress.completed) / \(progress.total)")
              .font(.caption)
              .foregroundStyle(.secondary)
              .monospacedDigit()
            Spacer()
            Button("Cancel", role: .destructive) {
              model.library.cancelTagExtraction(documentId: reader.documentId)
            }
            .font(.caption.weight(.semibold))
          }
        }
        .padding(.vertical, 4)
      } else {
        Button {
          Task {
            await model.library.extractBookTags(documentId: reader.documentId)
            await reload()
          }
        } label: {
          Label("Extract Tags for All Pages", systemImage: "books.vertical")
        }
        .disabled(extractingPage || reader.pageCount == 0)
      }

      if filteredBookTags.isEmpty {
        Text(bookTags.isEmpty ? "No tags in this book yet. Run extraction for this page or the whole book." : "No matching tags.")
          .font(.callout)
          .foregroundStyle(.secondary)
      } else {
        ForEach(filteredBookTags) { summary in
          Button {
            selectedTag = summary
          } label: {
            HStack {
              Text(summary.tag)
                .foregroundStyle(.primary)
              Spacer()
              Text(summary.count == 1 ? "1 page" : "\(summary.count) pages")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
              Image(systemName: "chevron.forward")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            }
          }
          .buttonStyle(.plain)
        }
      }
    } header: {
      Text("All Book Tags (\(bookTags.count))")
    } footer: {
      Text("Extractor: \(model.library.tagExtractorDescription)")
    }
  }

  private func summaryFor(tag: String) -> DocumentTagSummary {
    if let existing = bookTags.first(where: { $0.tag.caseInsensitiveCompare(tag) == .orderedSame }) {
      return existing
    }
    return DocumentTagSummary(tag: tag, pages: [reader.currentPage])
  }

  private func reload() async {
    currentPageTags = await model.library.pageTags(documentId: reader.documentId, page: reader.currentPage)
    bookTags = await model.library.documentTags(documentId: reader.documentId)
  }
}

/// Lists every page in the book that contains the selected tag; tapping a page
/// jumps directly to it and closes the tags sheet.
private struct MobileTagPagesView: View {
  let reader: ReaderViewModel
  let summary: DocumentTagSummary
  let onNavigate: () -> Void

  var body: some View {
    List(summary.pages, id: \.self) { page in
      Button {
        reader.goToPage(page)
        onNavigate()
      } label: {
        TagPageRow(reader: reader, page: page, isCurrent: page == reader.currentPage)
      }
      .buttonStyle(.plain)
    }
    .listStyle(.plain)
    .navigationTitle(summary.tag)
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct TagPageRow: View {
  let reader: ReaderViewModel
  let page: Int
  let isCurrent: Bool
  @State private var image: CGImage?

  var body: some View {
    HStack(spacing: 12) {
      PageThumbnail(image: image, width: 42, height: 56)
      VStack(alignment: .leading, spacing: 3) {
        Text("Page \(page)")
          .font(.headline)
          .foregroundStyle(.primary)
        if isCurrent {
          Text("Current page")
            .font(.caption)
            .foregroundStyle(Flat.accent)
        }
      }
      Spacer()
      Image(systemName: "chevron.forward")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.tertiary)
    }
    .padding(.vertical, 4)
    .contentShape(Rectangle())
    .task(id: page) {
      image = try? await reader.thumbnail(page: page)
    }
  }
}
