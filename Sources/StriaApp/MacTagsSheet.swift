import SwiftUI
import StriaCore

/// macOS sheet showing current-page tags, per-page re-run, whole-book tag
/// extraction, and a searchable book-wide tag browser jumping to matching pages.
struct MacTagsSheet: View {
  let library: LibraryViewModel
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
    library.tagExtractionProgress[reader.documentId]
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Tags").font(.headline)
        Spacer()
        Text(library.tagExtractorDescription)
          .font(.caption)
          .foregroundStyle(.secondary)
        Button("Done") { dismiss() }
          .keyboardShortcut(.cancelAction)
      }
      .padding(12)
      Divider()
      NavigationSplitView {
        VStack(spacing: 0) {
          HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Filter tags", text: $query)
              .textFieldStyle(.plain)
          }
          .padding(8)
          .background(Flat.assistantBubble, in: RoundedRectangle(cornerRadius: 6))
          .padding(10)

          List(selection: $selectedTag) {
            Section("Page \(reader.currentPage)") {
              if currentPageTags.isEmpty {
                Text("No tags for this page yet.").font(.caption).foregroundStyle(.secondary)
              } else {
                FlowLayout(spacing: 6) {
                  ForEach(currentPageTags, id: \.self) { tag in
                    Button(tag) {
                      selectedTag = summaryFor(tag: tag)
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Flat.userBubble, in: Capsule())
                  }
                }
                .padding(.vertical, 4)
              }
              Button {
                Task {
                  extractingPage = true
                  _ = await library.extractPageTags(documentId: reader.documentId, page: reader.currentPage)
                  await reload()
                  extractingPage = false
                }
              } label: {
                Label(currentPageTags.isEmpty ? "Extract Page \(reader.currentPage)" : "Re-run Page \(reader.currentPage)",
                      systemImage: "arrow.clockwise")
              }
              .disabled(extractingPage || progress != nil)
            }

            Section("All Book Tags (\(bookTags.count))") {
              if let progress {
                VStack(alignment: .leading, spacing: 6) {
                  ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
                  HStack {
                    Text("Extracting… \(progress.completed)/\(progress.total)")
                      .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Cancel") { library.cancelTagExtraction(documentId: reader.documentId) }
                      .font(.caption)
                  }
                }
              } else {
                Button {
                  Task {
                    await library.extractBookTags(documentId: reader.documentId)
                    await reload()
                  }
                } label: {
                  Label("Extract All Pages", systemImage: "books.vertical")
                }
                .disabled(extractingPage || reader.pageCount == 0)
              }

              ForEach(filteredBookTags) { summary in
                HStack {
                  Text(summary.tag).lineLimit(1)
                  Spacer()
                  Text("\(summary.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
                .tag(summary)
              }
            }
          }
          .listStyle(.sidebar)
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 260)
      } detail: {
        if let selectedTag {
          VStack(alignment: .leading, spacing: 0) {
            HStack {
              Text(selectedTag.tag).font(.headline)
              Spacer()
              Text(selectedTag.count == 1 ? "1 page" : "\(selectedTag.count) pages")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(12)
            Divider()
            List(selectedTag.pages, id: \.self) { page in
              Button {
                reader.goToPage(page)
                dismiss()
              } label: {
                HStack {
                  Text("Page \(page)")
                    .font(.body.weight(page == reader.currentPage ? .semibold : .regular))
                  if page == reader.currentPage {
                    Text("Current")
                      .font(.caption)
                      .foregroundStyle(.secondary)
                  }
                  Spacer()
                  Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
            .listStyle(.plain)
          }
        } else {
          ContentUnavailableView("Select a Tag", systemImage: "tag",
                                 description: Text("Choose a tag to view its pages and jump directly to them."))
        }
      }
    }
    .frame(minWidth: 560, idealWidth: 640, minHeight: 420, idealHeight: 520)
    .task(id: "\(reader.currentPage)-\(library.tagRevision)") {
      await reload()
    }
  }

  private func summaryFor(tag: String) -> DocumentTagSummary {
    if let existing = bookTags.first(where: { $0.tag.caseInsensitiveCompare(tag) == .orderedSame }) {
      return existing
    }
    return DocumentTagSummary(tag: tag, pages: [reader.currentPage])
  }

  private func reload() async {
    currentPageTags = await library.pageTags(documentId: reader.documentId, page: reader.currentPage)
    bookTags = await library.documentTags(documentId: reader.documentId)
    if let current = selectedTag,
       let refreshed = bookTags.first(where: { $0.id == current.id }) {
      selectedTag = refreshed
    }
  }
}
