import PDFKit
import SwiftUI
import StriaCore

enum PageNavigationPosition: String, CaseIterable, Sendable {
  case bottomLeft
  case bottomRight

  static let storageKey = "mobilePageNavigationPosition"
  static let `default` = PageNavigationPosition.bottomRight

  var title: String {
    switch self {
    case .bottomLeft: "Bottom Left"
    case .bottomRight: "Bottom Right"
    }
  }

  var alignment: Alignment {
    switch self {
    case .bottomLeft: .bottomLeading
    case .bottomRight: .bottomTrailing
    }
  }

  var oppositeAlignment: Alignment {
    switch self {
    case .bottomLeft: .bottomTrailing
    case .bottomRight: .bottomLeading
    }
  }
}

/// PDFKit owns scrolling; the core reader owns navigation and reading position.
struct MobilePDFView: UIViewRepresentable {
  let reader: ReaderViewModel

  func makeCoordinator() -> Coordinator { Coordinator(reader: reader) }

  func makeUIView(context: Context) -> PDFView {
    let view = PDFView()
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    view.displayDirection = .vertical
    view.backgroundColor = UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1)
        : UIColor(red: 0.91, green: 0.90, blue: 0.88, alpha: 1)
    }
    context.coordinator.observe(view)
    return view
  }

  func updateUIView(_ view: PDFView, context: Context) {
    if view.document !== reader.pdfDocument {
      context.coordinator.setDocument(reader.pdfDocument, on: view)
    }
    context.coordinator.applyPendingNavigation()
    context.coordinator.applyPendingCapture(on: view)
  }

  static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
    coordinator.stop()
    view.document = nil
  }

  /// Applies navigation requests once per request id. Requests are held until
  /// the `PDFView` is in a window with a non-zero layout, because `go(to:)` on
  /// an unlaid-out `PDFView` with `autoScales` is reset by the first layout
  /// pass and would otherwise lose the restored reading position.
  @MainActor
  final class Coordinator: NSObject {
    let reader: ReaderViewModel
    var navigationID: UUID?
    private var captureRequestID: UUID?
    private weak var view: PDFView?
    private var isLoadingDocument = false
    private var isApplyingNavigation = false
    private var retryScheduled = false
    private var retryCount = 0

    init(reader: ReaderViewModel) { self.reader = reader }

    func observe(_ view: PDFView) {
      self.view = view
      NotificationCenter.default.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: view)
    }

    func setDocument(_ document: PDFDocument?, on view: PDFView) {
      isLoadingDocument = true
      view.document = document
      view.autoScales = true
      navigationID = nil
      retryCount = 0
      isLoadingDocument = false
    }

    func applyPendingNavigation() {
      guard let navigation = reader.navigation, navigationID != navigation.id else { return }
      guard let view, view.window != nil, view.bounds.width > 0, view.bounds.height > 0 else {
        scheduleRetry()
        return
      }
      guard let document = view.document, let page = document.page(at: navigation.page - 1) else { return }
      isApplyingNavigation = true
      view.layoutIfNeeded()
      view.go(to: page)
      let currentIndex = view.currentPage.map { document.index(for: $0) }
      let landed = currentIndex == navigation.page - 1
      isApplyingNavigation = false
      if landed || retryCount >= 10 {
        navigationID = navigation.id
        retryCount = 0
        reader.pageDidChange(to: navigation.page)
      } else {
        retryCount += 1
        scheduleRetry()
      }
    }

    func applyPendingCapture(on view: PDFView) {
      guard let requestID = reader.captureRequest, captureRequestID != requestID else { return }
      captureRequestID = requestID
      guard view.bounds.width > 0, view.bounds.height > 0 else { return }
      let renderer = UIGraphicsImageRenderer(bounds: view.bounds)
      let image = renderer.image { _ in
        view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
      }
      if let data = image.pngData() {
        _ = try? reader.addCapture(page: reader.currentPage, pngData: data)
      }
    }

    private func scheduleRetry() {
      guard !retryScheduled else { return }
      retryScheduled = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
        self?.retryScheduled = false
        self?.applyPendingNavigation()
      }
    }

    @objc private func pageChanged() {
      guard !isLoadingDocument, !isApplyingNavigation else { return }
      if let navigation = reader.navigation, navigationID != navigation.id { return }
      guard let view, let page = view.currentPage, let document = view.document else { return }
      let index = document.index(for: page)
      if index != NSNotFound { reader.pageDidChange(to: index + 1) }
    }

    func stop() {
      NotificationCenter.default.removeObserver(self, name: .PDFViewPageChanged, object: view)
      view = nil
    }
  }
}

struct MobileReaderView: View {
  @Bindable var model: MobileModel
  @Bindable var reader: ReaderViewModel
  let agent: AgentPaneViewModel
  @State private var availableWidth: CGFloat = 0
  @AppStorage("mobileContentsVisible") private var contentsVisible = true
  @State private var contentsSheet = false
  @State private var goToPage = false
  @State private var ocr = false
  @State private var tagsSheet = false
  @State private var keyboardVisible = false
  @State private var capturesStripHidden = false
  @AppStorage(PageNavigationPosition.storageKey) private var pageNavigationPosition = PageNavigationPosition.default
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    GeometryReader { geometry in
      HStack(spacing: 0) {
        if showsContentsInline {
          MobileContentsPane(reader: reader, dismissOnSelection: false) {
            withAnimation(.easeInOut(duration: 0.2)) { contentsVisible = false }
          }
          .frame(width: availableWidth >= 1100 ? 214 : 192)
          Divider()
        }
        VStack(spacing: 0) {
          if !reader.captures.isEmpty && !capturesStripHidden && !(showsAgentBelow && keyboardVisible) {
            MobileCaptureStrip(reader: reader) {
              capturesStripHidden = true
            }
          }
          if let activeCapture = reader.activeCapture, !(showsAgentBelow && keyboardVisible) {
            MobileCapturePane(reader: reader, capture: activeCapture)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
          }
          MobilePDFView(reader: reader)
            .overlay(alignment: .topTrailing) {
              if !reader.captures.isEmpty && capturesStripHidden && !(showsAgentBelow && keyboardVisible) {
                MobileCaptureRevealPill(count: reader.captures.count) {
                  capturesStripHidden = false
                }
                .padding(.top, 10)
                .padding(.trailing, 12)
              }
            }
            .overlay(alignment: .bottom) {
              if !(showsAgentBelow && keyboardVisible) {
                pageControls.padding(.bottom, showsAgentBelow ? 20 : 12)
              }
            }
            .overlay(alignment: pageNavigationPosition.alignment) {
              if !(showsAgentBelow && keyboardVisible) {
                verticalPageNavigation
                  .padding(.horizontal, 16)
                  .padding(.bottom, showsAgentBelow ? 20 : 12)
              }
            }
            .overlay(alignment: pageNavigationPosition.oppositeAlignment) {
              if !(showsAgentBelow && keyboardVisible) {
                bottomAgentButton
                  .padding(.horizontal, 16)
                  .padding(.bottom, showsAgentBelow ? 20 : 12)
              }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          if showsAgentBelow {
            MobileAgentView(model: model, reader: reader, agent: agent, compact: true) {
              model.showingAgent = false
            }
            .background(Flat.panel)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: Flat.cardRadius, topTrailingRadius: Flat.cardRadius))
            .shadow(color: .black.opacity(0.12), radius: 12, y: -2)
            .padding(.top, -8)
            .frame(height: agentBelowHeight(for: geometry.size.height))
          }
        }
        if showsAgentInline {
          Divider()
          MobileAgentView(model: model, reader: reader, agent: agent)
            .frame(width: min(440, max(320, availableWidth * 0.36)))
        }
      }
      .onAppear { availableWidth = geometry.size.width }
      .onChange(of: geometry.size.width) { _, width in availableWidth = width }
    }
    .background(Flat.panel)
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
      keyboardVisible = true
    }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
      keyboardVisible = false
    }
    .navigationTitle(reader.title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        if isPad && availableWidth >= 740 {
          Button(action: showContents) {
            Image(systemName: canShowContentsInline ? "sidebar.leading" : "list.bullet")
          }
          .accessibilityLabel(showsContentsInline ? "Hide Contents" : "Show Contents")
          Button { ocr = true } label: {
            Image(systemName: "text.viewfinder")
          }
          .accessibilityLabel("Run OCR")
        } else {
          Menu {
            Button("Contents", systemImage: "list.bullet", action: showContents)
            Button("Run OCR", systemImage: "text.viewfinder") { ocr = true }
          } label: {
            Image(systemName: "ellipsis")
          }
          .accessibilityLabel("Reading Tools")
        }
        Button {
          capturesStripHidden = false
          reader.requestCapture()
        } label: {
          Image(systemName: "camera.viewfinder")
        }
        .accessibilityLabel("Capture Visible Screen")
        Button { tagsSheet = true } label: {
          Image(systemName: "tag")
        }
        .accessibilityLabel("Tags")
      }
    }
    .sheet(isPresented: $contentsSheet) { MobileContentsView(reader: reader) }
    .sheet(isPresented: $tagsSheet) { MobileTagsSheet(model: model, reader: reader) }
    .sheet(isPresented: $goToPage) {
      NavigationStack {
        Form {
          TextField("Page number", text: $reader.pageFieldText).keyboardType(.numberPad)
          Button("Go to Page") { reader.commitPageField(); goToPage = false }
        }
        .navigationTitle("Go to Page")
        .toolbar { Button("Cancel") { goToPage = false } }
      }
      .presentationDetents([.medium])
    }
    .sheet(isPresented: $ocr) {
      if let row = model.library.rows.first(where: { $0.id == reader.documentId }) {
        MobileRunSheet(row: row, currentPage: reader.currentPage, settings: model.settings, library: model.library, summary: false)
      }
    }
    .onDisappear { agent.cancelDictation() }
    .onChange(of: reader.currentPage) { _, _ in agent.scheduleHistoryReload() }
  }

  private func showContents() {
    if canShowContentsInline {
      withAnimation(.easeInOut(duration: 0.2)) { contentsVisible.toggle() }
    } else {
      contentsSheet = true
    }
  }

  private func agentBelowHeight(for availableHeight: CGFloat) -> CGFloat {
    guard keyboardVisible else { return availableHeight * 0.52 }
    return min(availableHeight, max(availableHeight * 0.85, 320))
  }

  private var pageControls: some View {
    Button { goToPage = true } label: {
      Text("\(reader.currentPage) / \(reader.pageCount)")
        .font(.footnote.weight(.semibold))
        .monospacedDigit()
        .padding(.horizontal, 14)
        .frame(minWidth: 56, minHeight: 38)
        .contentShape(Rectangle())
    }
    .accessibilityLabel("Go to page, \(reader.currentPage) of \(reader.pageCount)")
    .foregroundStyle(.white)
    .buttonStyle(.plain)
    .background(Flat.ink.opacity(0.60), in: Capsule())
    .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
  }

  private var verticalPageNavigation: some View {
    VStack(spacing: 0) {
      pageArrow("Previous page", symbol: "chevron.up", offset: -1)
      Divider()
        .background(Color.white.opacity(0.25))
        .frame(width: 24)
      pageArrow("Next page", symbol: "chevron.down", offset: 1)
    }
    .foregroundStyle(.white)
    .buttonStyle(.plain)
    .background(Flat.ink.opacity(0.60), in: Capsule())
    .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
  }

  private var bottomAgentButton: some View {
    Button { model.showingAgent.toggle() } label: {
      Image(systemName: model.showingAgent ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
        .font(.subheadline.weight(.semibold))
        .frame(width: 44, height: 44)
        .contentShape(Circle())
    }
    .foregroundStyle(.white)
    .buttonStyle(.plain)
    .background(Flat.ink.opacity(0.60), in: Circle())
    .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
    .accessibilityLabel(model.showingAgent ? "Hide Agent" : "Show Agent")
  }

  private func pageArrow(_ label: String, symbol: String, offset: Int) -> some View {
    let target = reader.currentPage + offset
    let disabled = !(1...max(1, reader.pageCount)).contains(target) || reader.pageCount == 0
    return Button { reader.goToPage(target) } label: {
      Image(systemName: symbol)
        .font(.subheadline.weight(.semibold))
        .frame(width: 44, height: 44)
        .opacity(disabled ? 0.35 : 1)
        .contentShape(Rectangle())
    }
    .accessibilityLabel(label)
    .disabled(disabled)
  }

  private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
  private var canShowContentsInline: Bool {
    isPad && !typeSize.isAccessibilitySize && availableWidth >= (showsAgentInline ? 1100 : 740)
  }
  private var showsContentsInline: Bool { canShowContentsInline && contentsVisible }
  private var showsAgentBelow: Bool { model.showingAgent && !showsAgentInline }
  private var showsAgentInline: Bool {
    isPad && !typeSize.isAccessibilitySize && availableWidth >= 780 && model.showingAgent
  }
}

struct MobileContentsView: View {
  let reader: ReaderViewModel
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      MobileContentsPane(reader: reader, dismissOnSelection: true)
      .navigationTitle("Contents")
      .toolbar { Button("Done") { dismiss() } }
    }
  }
}

struct MobileContentsPane: View {
  let reader: ReaderViewModel
  let dismissOnSelection: Bool
  var onClose: (() -> Void)?
  @Environment(\.dismiss) private var dismiss
  @State private var thumbnails = false

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Picker("Contents", selection: $thumbnails) {
          Text("Outline").tag(false)
          Text("Pages").tag(true)
        }
        .pickerStyle(.segmented)
        if let onClose {
          MobileToolbarIcon(symbol: "xmark", label: "Hide contents", diameter: 28, action: onClose)
        }
      }
      .padding(.horizontal, 12)
      .padding(.top, 10)
      .padding(.bottom, 8)
      if thumbnails {
        ScrollView {
          LazyVStack {
            ForEach(1...max(reader.pageCount, 1), id: \.self) { page in
              MobilePageThumbnail(reader: reader, page: page, selected: reader.currentPage == page) { navigate(page) }
            }
          }.padding()
        }
      } else if reader.outlineRows.isEmpty {
        ContentUnavailableView("No Outline", systemImage: "list.bullet", description: Text("Use Pages to browse thumbnails."))
      } else {
        MobileRecentOutlineStrip(rows: reader.outlineRowsByRecency, currentOutlineNodeID: reader.currentOutlineNodeID) { row in
          selectOutline(row)
        }
        Divider()
        List {
          OutlineGroup(reader.outlineRows, children: \.optionalChildren) { row in
            Button { selectOutline(row) } label: {
              HStack {
                Text(row.title).lineLimit(1)
                Spacer()
                if let page = row.page { Text("\(page)").foregroundStyle(.secondary) }
              }
            }.disabled(row.page == nil)
          }
        }.listStyle(.plain)
      }
    }
    .background(Flat.canvas)
    .task {
      if reader.outlineRows.isEmpty { thumbnails = true }
    }
  }

  private func selectOutline(_ row: OutlineRow) {
    reader.selectOutlineRow(row)
    if dismissOnSelection { dismiss() }
  }

  private func navigate(_ page: Int) {
    reader.goToPage(page)
    if dismissOnSelection { dismiss() }
  }
}

/// Single-row strip of outline items sorted by most recently referenced, with a
/// "more" icon to expand into multiple rows when items overflow one row.
private struct MobileRecentOutlineStrip: View {
  let rows: [OutlineRow]
  let currentOutlineNodeID: String?
  let onSelect: (OutlineRow) -> Void
  @State private var expanded = false
  @State private var stripWidth: CGFloat = 0

  private static let chipSlotWidth: CGFloat = 92
  private static let moreSlotWidth: CGFloat = 36
  private static let horizontalPadding: CGFloat = 24

  private var availableRowWidth: CGFloat { max(0, stripWidth - Self.horizontalPadding) }
  private var allFitCapacity: Int { max(1, Int((availableRowWidth + 6) / Self.chipSlotWidth)) }
  private var hasOverflow: Bool { stripWidth > 0 && rows.count > allFitCapacity }
  private var collapsedCapacity: Int {
    max(1, Int((max(0, availableRowWidth - Self.moreSlotWidth) + 6) / Self.chipSlotWidth))
  }

  var body: some View {
    if !rows.isEmpty {
      Group {
        if expanded && hasOverflow {
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 80, maximum: 140), spacing: 6)],
            alignment: .leading,
            spacing: 6
          ) {
            ForEach(rows) { row in outlineChip(row) }
            moreButton
          }
        } else {
          HStack(spacing: 6) {
            let visible = hasOverflow ? Array(rows.prefix(collapsedCapacity)) : rows
            ForEach(visible) { row in outlineChip(row) }
            if hasOverflow { moreButton }
            Spacer(minLength: 0)
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.bottom, 8)
      .background(
        GeometryReader { proxy in
          Color.clear
            .onAppear { stripWidth = proxy.size.width }
            .onChange(of: proxy.size.width) { _, width in stripWidth = width }
        }
      )
      .onChange(of: rows.count) { _, _ in
        if !hasOverflow { expanded = false }
      }
    }
  }

  private func outlineChip(_ row: OutlineRow) -> some View {
    let selected = row.id == currentOutlineNodeID
    return Button { onSelect(row) } label: {
      Text(row.title)
        .font(.caption.weight(selected ? .semibold : .medium))
        .lineLimit(1)
        .truncationMode(.tail)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: 110, alignment: .leading)
        .background(selected ? Flat.ink : Flat.panel, in: Capsule())
        .overlay { Capsule().stroke(Flat.border.opacity(0.45), lineWidth: 1) }
    }
    .buttonStyle(.plain)
  }

  private var moreButton: some View {
    Button {
      withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
    } label: {
      Image(systemName: expanded ? "chevron.up" : "ellipsis")
        .font(.caption.weight(.bold))
        .foregroundStyle(expanded ? Color.white : Flat.accent)
        .frame(width: 28, height: 26)
        .background(expanded ? Flat.ink : Flat.panel, in: Capsule())
        .overlay { Capsule().stroke(Flat.border.opacity(0.45), lineWidth: 1) }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(expanded ? "Show fewer outline items" : "Show more outline items")
  }
}

private struct MobilePageThumbnail: View {
  let reader: ReaderViewModel
  let page: Int
  let selected: Bool
  let navigate: () -> Void
  @State private var image: CGImage?

  var body: some View {
    Button(action: navigate) {
      VStack {
        if let image {
          Image(decorative: image, scale: 1).resizable().scaledToFit().frame(height: 140)
        } else {
          Image(systemName: "doc.richtext").frame(height: 140)
        }
        Text("Page \(page)").font(.footnote.weight(selected ? .semibold : .regular))
      }
      .frame(maxWidth: .infinity)
      .padding(8)
      .background(selected ? Flat.accent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? [.isSelected] : [])
    .accessibilityLabel("Open page \(page)")
    .task(id: page) { image = try? await reader.thumbnail(page: page) }
    .onDisappear { image = nil }
  }
}
