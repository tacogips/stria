import SwiftUI
import StriaCore

struct LeftPaneView: View {
  @Bindable var reader: ReaderViewModel
  @State private var expandedIDs: Set<String> = []

  var body: some View {
    VStack(spacing: 0) {
      IconSegmentedControl(selection: $reader.sidebarMode, segments: sidebarSegments)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)

      Group {
        switch reader.sidebarMode {
        case .contents:
          contents
        case .thumbnails:
          ThumbnailListView(reader: reader)
        }
      }
    }
  }

  private let sidebarSegments = [
    IconSegment(value: SidebarMode.contents, symbol: "list.bullet.indent", help: "Contents: the PDF's table of contents"),
    IconSegment(value: SidebarMode.thumbnails, symbol: "square.grid.2x2", help: "Thumbnails: small images of every page")
  ]

  @ViewBuilder private var contents: some View {
    if reader.outlineRows.isEmpty {
      ScrollViewReader { proxy in
        List(1...max(reader.pageCount, 1), id: \.self, selection: pageSelection) { page in
          Text("Page \(page)").id(page)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .onChange(of: reader.currentPage) { _, page in proxy.scrollTo(page) }
      }
    } else {
      VStack(spacing: 0) {
        MacRecentOutlineStrip(rows: reader.outlineRowsByRecency, currentOutlineNodeID: reader.currentOutlineNodeID) { row in
          reader.selectOutlineRow(row)
        }
        Divider()
        ScrollViewReader { proxy in
          List(selection: outlineSelection) {
            ForEach(reader.outlineRows) { row in
              OutlineRowView(row: row, expandedIDs: $expandedIDs)
            }
          }
          .listStyle(.plain)
          .scrollContentBackground(.hidden)
          .onAppear { revealCurrentSection(proxy) }
          .onChange(of: reader.currentOutlineNodeID) { _, _ in revealCurrentSection(proxy) }
        }
      }
    }
  }

  /// Selecting a row navigates; the selection itself always mirrors the
  /// current section, as Preview's sidebar does.
  private var outlineSelection: Binding<String?> {
    Binding(
      get: { reader.currentOutlineNodeID },
      set: { id in
        guard let id, let row = Self.row(for: id, in: reader.outlineRows) else { return }
        reader.selectOutlineRow(row)
      }
    )
  }

  private var pageSelection: Binding<Int?> {
    Binding(get: { reader.currentPage }, set: { if let page = $0 { reader.goToPage(page) } })
  }

  private func revealCurrentSection(_ proxy: ScrollViewProxy) {
    guard let id = reader.currentOutlineNodeID else { return }
    expandedIDs.formUnion(OutlineRow.ancestorIDs(of: id))
    DispatchQueue.main.async { withAnimation { proxy.scrollTo(id, anchor: .center) } }
  }

  private static func row(for id: String, in rows: [OutlineRow]) -> OutlineRow? {
    for row in rows {
      if row.id == id { return row }
      if let found = Self.row(for: id, in: row.children) { return found }
    }
    return nil
  }
}

private struct MacRecentOutlineStrip: View {
  let rows: [OutlineRow]
  let currentOutlineNodeID: String?
  let onSelect: (OutlineRow) -> Void
  @State private var expanded = false
  @State private var stripWidth: CGFloat = 0

  private static let chipSlotWidth: CGFloat = 88
  private static let moreSlotWidth: CGFloat = 34
  private static let horizontalPadding: CGFloat = 20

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
            columns: [GridItem(.adaptive(minimum: 76, maximum: 130), spacing: 6)],
            alignment: .leading,
            spacing: 6
          ) {
            ForEach(rows) { row in chip(row) }
            moreButton
          }
        } else {
          HStack(spacing: 6) {
            let visible = hasOverflow ? Array(rows.prefix(collapsedCapacity)) : rows
            ForEach(visible) { row in chip(row) }
            if hasOverflow { moreButton }
            Spacer(minLength: 0)
          }
        }
      }
      .padding(.horizontal, 10)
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

  private func chip(_ row: OutlineRow) -> some View {
    let selected = row.id == currentOutlineNodeID
    return Button { onSelect(row) } label: {
      Text(row.title)
        .font(.caption.weight(selected ? .semibold : .medium))
        .lineLimit(1)
        .truncationMode(.tail)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .frame(maxWidth: 104, alignment: .leading)
        .background(selected ? Flat.userBubble : Flat.panel, in: Capsule())
        .overlay { Capsule().stroke(Flat.border.opacity(0.5), lineWidth: 1) }
    }
    .buttonStyle(.plain)
  }

  private var moreButton: some View {
    Button {
      withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
    } label: {
      Image(systemName: expanded ? "chevron.up" : "ellipsis")
        .font(.caption.weight(.bold))
        .foregroundStyle(expanded ? Color.white : Color.accentColor)
        .frame(width: 26, height: 24)
        .background(expanded ? Flat.userBubble : Flat.panel, in: Capsule())
        .overlay { Capsule().stroke(Flat.border.opacity(0.5), lineWidth: 1) }
    }
    .buttonStyle(.plain)
    .help(expanded ? "Show fewer outline items" : "Show more outline items")
  }
}

/// A recursive outline row whose expansion state is shared, so the current
/// section's ancestors can be opened programmatically.
private struct OutlineRowView: View {
  let row: OutlineRow
  @Binding var expandedIDs: Set<String>

  var body: some View {
    if row.children.isEmpty {
      label.tag(row.id).id(row.id)
    } else {
      DisclosureGroup(isExpanded: Binding(
        get: { expandedIDs.contains(row.id) },
        set: { if $0 { expandedIDs.insert(row.id) } else { expandedIDs.remove(row.id) } }
      )) {
        ForEach(row.children) { child in
          OutlineRowView(row: child, expandedIDs: $expandedIDs)
        }
      } label: {
        label
      }
      .tag(row.id)
      .id(row.id)
    }
  }

  private var label: some View {
    Text(row.title)
      .lineLimit(1)
      .foregroundStyle(row.page == nil ? Color.secondary : Color.primary)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}
