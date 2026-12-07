import SwiftUI
import StriaCore
import UniformTypeIdentifiers

struct MobileRootView: View {
  @Bindable var model: MobileModel
  var body: some View {
    NavigationStack {
      MobileLibraryView(model: model)
        .navigationDestination(isPresented: $model.showingReader) { detail }
    }
    .sheet(isPresented: $model.showingSettings) {
      MobileSettingsView(settings: model.settings, sync: model.sync, showingVendors: model.showingVendors)
    }
    .sheet(isPresented: Binding(get: { model.search.isShowingResults && !model.showingAgent }, set: { if !$0 { model.search.close() } })) {
      MobileSearchResults(model: model)
    }
    .alert("Stria", isPresented: Binding(get: { model.library.alert != nil }, set: { if !$0 { model.library.alert = nil } })) {
      Button("OK", role: .cancel) { model.library.alert = nil }
    } message: { Text(model.library.alert ?? "") }
    .onChange(of: model.showingReader) { _, showing in
      if !showing { Task { await model.closeReader() } }
    }
  }

  @ViewBuilder private var detail: some View {
    if let reader = model.reader, let agent = model.agent {
      MobileReaderView(model: model, reader: reader, agent: agent)
        .id(reader.documentId)
    } else {
      ContentUnavailableView("Select a PDF", systemImage: "doc.richtext", description: Text("Import a PDF to start reading."))
    }
  }
}

struct MobileLibraryView: View {
  @Bindable var model: MobileModel
  @State private var importing = false
  @State private var removing: LibraryRow?
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.dynamicTypeSize) private var typeSize

  private var usesGrid: Bool {
    UIDevice.current.userInterfaceIdiom == .pad && sizeClass == .regular && !typeSize.isAccessibilitySize
  }

  var body: some View {
    Group {
      if model.library.rows.isEmpty && !model.library.isImporting {
        emptyLibrary
      } else if usesGrid {
        libraryGrid
      } else {
        libraryList
      }
    }
    .background(Flat.canvas)
    .navigationTitle("Library")
    .searchable(text: Binding(get: { model.search.query }, set: { model.search.query = $0 }), prompt: "Search text in PDFs")
    .onSubmit(of: .search) { Task { await model.search.search(for: model.search.query) } }
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Button { model.settings.load(); model.showingSettings = true } label: { Image(systemName: "gearshape") }
          .accessibilityLabel("Settings")
      }
      ToolbarItem(placement: .topBarTrailing) {
        Button { importing = true } label: { Image(systemName: "plus") }.accessibilityLabel("Import PDFs")
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
      switch result {
      case .success(let urls): Task { await model.importFiles(urls) }
      case .failure(let error): model.library.alert = error.localizedDescription
      }
    }
    .confirmationDialog("Remove \(removing?.title ?? "PDF") from your library?",
                        isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
      Button("Remove PDF", role: .destructive) {
        guard let row = removing else { return }
        Task {
          if model.reader?.documentId == row.id { await model.closeReader() }
          await model.library.remove(documentId: row.id)
        }
        removing = nil
      }
    }
  }

  private var emptyLibrary: some View {
    VStack(spacing: 16) {
      libraryStatus
      ContentUnavailableView {
        Label("Your PDF Library", systemImage: "books.vertical")
          .foregroundStyle(Flat.accent)
      } description: {
        Text("Add a PDF from Files to start reading.")
      } actions: {
        Button { importing = true } label: { Label("Import PDF", systemImage: "plus") }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var libraryList: some View {
    List {
      libraryStatus
        .listRowBackground(Color.clear)
      ForEach(model.library.rows) { row in
        documentButton(row, card: false)
          .swipeActions {
            Button("Remove", role: .destructive) { removing = row }
          }
      }
    }
    .listStyle(.insetGrouped)
    .scrollContentBackground(.hidden)
  }

  private var libraryGrid: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        libraryStatus
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 178, maximum: 260), spacing: 18, alignment: .topLeading)],
                  alignment: .leading, spacing: 18) {
          ForEach(model.library.rows) { row in
            documentButton(row, card: true)
          }
        }
      }
      .frame(maxWidth: 1140, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.vertical, 18)
      .frame(maxWidth: .infinity)
    }
  }

  @ViewBuilder private var libraryStatus: some View {
    if model.sync.isSyncing {
      Label("Syncing with iCloud Drive", systemImage: "icloud").font(.footnote)
    } else if let error = model.sync.lastError {
      Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
    }
    if model.library.isImporting { ProgressView("Importing PDF…") }
  }

  private func documentButton(_ row: LibraryRow, card: Bool) -> some View {
    Button { Task { await model.open(documentId: row.id) } } label: {
      if card {
        VStack(alignment: .leading, spacing: 10) {
          PageThumbnail(image: model.library.thumbnails[row.id], width: 100, height: 132)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Flat.assistantBubble, in: RoundedRectangle(cornerRadius: 10))
          documentDetails(row)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Flat.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Flat.border.opacity(0.35)) }
      } else {
        HStack(spacing: 12) {
          PageThumbnail(image: model.library.thumbnails[row.id])
          documentDetails(row)
          Spacer(minLength: 0)
          Image(systemName: "chevron.forward")
            .font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
      }
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .contextMenu {
      Button("Remove", systemImage: "trash", role: .destructive) { removing = row }
    }
    .task(id: row.importStatus) { await model.library.loadThumbnail(documentId: row.id) }
  }

  private func documentDetails(_ row: LibraryRow) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(row.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
      Text(row.pageCount == 1 ? "1 page" : "\(row.pageCount) pages").font(.subheadline).foregroundStyle(.secondary)
      if row.isBusy {
        ProgressView("Processing PDF…").font(.caption)
      } else {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 10) { documentStatus(row) }
          VStack(alignment: .leading, spacing: 4) { documentStatus(row) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func documentStatus(_ row: LibraryRow) -> some View {
    switch row.ocrState {
    case .complete: Label("Searchable", systemImage: "checkmark.circle")
    case .notStarted: Label("Text not indexed", systemImage: "text.viewfinder")
    case .partial: Label("Text \(row.ocr.done)/\(row.pageCount)", systemImage: "text.viewfinder")
    case .hasFailures: Label("Text \(row.ocr.failed) failed", systemImage: "exclamationmark.circle")
    }
    if let counts = row.summaries, counts.done > 0 {
      Label("Summary \(counts.done)/\(row.pageCount)", systemImage: "text.alignleft")
    }
  }
}

struct PageThumbnail: View {
  let image: CGImage?
  var width: CGFloat = 48
  var height: CGFloat = 64

  var body: some View {
    Group {
      if let image {
        Image(decorative: image, scale: 1).resizable().scaledToFit()
      } else {
        Image(systemName: "doc.richtext").font(.title).foregroundStyle(.secondary)
      }
    }
    .frame(width: width, height: height)
    .background(Flat.panel, in: RoundedRectangle(cornerRadius: 4))
    .clipShape(RoundedRectangle(cornerRadius: 4))
    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Flat.border.opacity(0.55)) }
    .accessibilityHidden(true)
  }
}

struct MobileSearchResults: View {
  let model: MobileModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List(model.search.results.indices, id: \.self) { index in
        let hit = model.search.results[index]
        Button {
          dismiss()
          model.search.close()
          model.showingAgent = false
          Task { await model.open(documentId: hit.docId, page: hit.page) }
        } label: {
          HStack(alignment: .top) {
            PageThumbnail(image: model.search.thumbnails[SearchViewModel.thumbnailKey(docId: hit.docId, page: hit.page)])
            VStack(alignment: .leading) {
              Text("\(hit.title) · p. \(hit.page)").font(.headline)
              Text(highlighted(hit)).lineLimit(5)
            }
          }
        }
        .task { await model.search.loadThumbnail(docId: hit.docId, page: hit.page) }
      }
      .listStyle(.plain)
      .overlay {
        if let error = model.search.error {
          ContentUnavailableView("Search Failed", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if model.search.results.isEmpty {
          ContentUnavailableView.search(text: model.search.resultsQuery)
        }
      }
      .navigationTitle("OCR Search")
      .toolbar { Button("Done") { dismiss(); model.search.close() } }
    }
  }

  private func highlighted(_ hit: SearchResultItem) -> AttributedString {
    let segments = hit.context.isEmpty ? SearchContextBuilder.segments(fromBracketedSnippet: hit.snippet) : hit.context
    var result = AttributedString()
    for segment in segments {
      var part = AttributedString(segment.text)
      if segment.isHit { part.backgroundColor = .yellow; part.foregroundColor = .black }
      result += part
    }
    return result
  }
}
