import AppKit
import SwiftUI
import StriaCore

/// Compact top strip of captured viewport thumbnails on macOS ordered by most
/// recently referenced. Overflows past one row collapse behind a "more" icon.
struct MacCaptureStrip: View {
  let reader: ReaderViewModel
  let onHide: () -> Void
  @State private var expanded = false
  @State private var stripWidth: CGFloat = 0

  private static let itemSlotWidth: CGFloat = 48
  private static let moreSlotWidth: CGFloat = 38
  private static let controlsChromeWidth: CGFloat = 58

  private var availableRowWidth: CGFloat { max(0, stripWidth - Self.controlsChromeWidth) }
  private var allFitCapacity: Int { max(1, Int((availableRowWidth + 8) / Self.itemSlotWidth)) }
  private var hasOverflow: Bool { stripWidth > 0 && reader.captures.count > allFitCapacity }
  private var collapsedCapacity: Int {
    max(1, Int((max(0, availableRowWidth - Self.moreSlotWidth) + 8) / Self.itemSlotWidth))
  }

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      if expanded && hasOverflow {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 40, maximum: 44), spacing: 8)],
          alignment: .leading,
          spacing: 8
        ) {
          ForEach(reader.captures) { capture in
            captureIcon(capture)
          }
          moreButton
        }
        .padding(.vertical, 6)
        .padding(.leading, 12)
      } else {
        HStack(spacing: 8) {
          let visible = hasOverflow ? Array(reader.captures.prefix(collapsedCapacity)) : reader.captures
          ForEach(visible) { capture in
            captureIcon(capture)
          }
          if hasOverflow { moreButton }
          Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .padding(.leading, 12)
      }
      Button(action: onHide) {
        Image(systemName: "chevron.up")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(width: 26, height: 26)
          .background(Flat.assistantBubble, in: Circle())
      }
      .buttonStyle(.plain)
      .help("Hide captures")
      .accessibilityLabel("Hide captures")
      .padding(.top, 10)
      .padding(.trailing, 10)
    }
    .background(
      GeometryReader { proxy in
        Color.clear
          .onAppear { stripWidth = proxy.size.width }
          .onChange(of: proxy.size.width) { _, width in stripWidth = width }
      }
    )
    .background(Flat.panel.opacity(0.95))
    .overlay(alignment: .bottom) { Divider() }
    .onChange(of: reader.captures.count) { _, _ in
      if !hasOverflow { expanded = false }
    }
  }

  private var moreButton: some View {
    let remaining = max(0, reader.captures.count - collapsedCapacity)
    return Button {
      withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
    } label: {
      VStack(spacing: 2) {
        Image(systemName: expanded ? "chevron.up" : "ellipsis")
          .font(.caption.weight(.bold))
        if !expanded && remaining > 0 {
          Text("+\(remaining)")
            .font(.system(size: 9, weight: .semibold))
            .monospacedDigit()
        }
      }
      .foregroundStyle(expanded ? Color.white : Color.accentColor)
      .frame(width: 36, height: 46)
      .background(expanded ? Flat.userBubble : Flat.assistantBubble, in: RoundedRectangle(cornerRadius: 6))
      .overlay { RoundedRectangle(cornerRadius: 6).stroke(Flat.border.opacity(0.6), lineWidth: 1) }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(expanded ? "Show fewer captures" : "Show \(remaining) more captures")
  }

  private func captureIcon(_ capture: PageCapture) -> some View {
    let selected = reader.activeCaptureID == capture.id
    return Button {
      reader.toggleCapture(capture.id)
    } label: {
      ZStack(alignment: .bottomTrailing) {
        MacCaptureThumbnailImage(url: capture.imageURL)
          .frame(width: 36, height: 46)
          .clipShape(RoundedRectangle(cornerRadius: 6))
          .overlay {
            RoundedRectangle(cornerRadius: 6)
              .stroke(selected ? Color.accentColor : Flat.border.opacity(0.6), lineWidth: selected ? 2 : 1)
          }
        Text("p.\(capture.page)")
          .font(.system(size: 9, weight: .bold))
          .monospacedDigit()
          .foregroundStyle(.white)
          .padding(.horizontal, 4)
          .padding(.vertical, 1)
          .background((selected ? Color.accentColor : Flat.userBubble).opacity(0.9), in: Capsule())
          .offset(x: 2, y: 2)
      }
      .padding(.trailing, 2)
      .padding(.bottom, 2)
    }
    .buttonStyle(.plain)
    .help(selected ? "Close capture from page \(capture.page)" : "Compare capture from page \(capture.page)")
    .contextMenu {
      Button(selected ? "Close Compare" : "Compare") { reader.toggleCapture(capture.id) }
      Button("Go to Page \(capture.page)") { reader.goToPage(capture.page) }
      Divider()
      Button("Delete Capture", role: .destructive) { reader.removeCapture(capture.id) }
    }
  }
}

struct MacCaptureRevealPill: View {
  let count: Int
  let onShow: () -> Void

  var body: some View {
    Button(action: onShow) {
      HStack(spacing: 4) {
        Image(systemName: "photo.stack")
        Text("\(count)").monospacedDigit()
      }
      .font(.caption.weight(.semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(Flat.userBubble.opacity(0.8), in: Capsule())
    }
    .buttonStyle(.plain)
    .help("Show \(count) captures")
    .accessibilityLabel("Show \(count) captures")
  }
}

struct MacCapturePane: View {
  let reader: ReaderViewModel
  let capture: PageCapture
  @State private var image: NSImage?

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Label("Capture · p. \(capture.page)", systemImage: "camera.viewfinder")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .monospacedDigit()
        Spacer()
        Button { reader.goToPage(capture.page) } label: {
          Label("p. \(capture.page)", systemImage: "arrow.uturn.left")
            .font(.caption.weight(.medium))
        }
        .buttonStyle(.borderless)
        .help("Jump to page \(capture.page)")
        Button { reader.removeCapture(capture.id) } label: {
          Image(systemName: "trash").font(.caption)
        }
        .buttonStyle(.borderless)
        .help("Delete capture")
        Button { reader.selectCapture(nil) } label: {
          Image(systemName: "xmark").font(.caption.weight(.semibold))
        }
        .buttonStyle(.borderless)
        .help("Close capture comparison")
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(Flat.panel)
      Divider()
      Group {
        if let image {
          Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(8)
        } else {
          ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .background(Flat.canvas)
    }
    .task(id: capture.imageURL) {
      image = NSImage(contentsOf: capture.imageURL)
    }
  }
}

private struct MacCaptureThumbnailImage: View {
  let url: URL
  @State private var image: NSImage?

  var body: some View {
    Group {
      if let image {
        Image(nsImage: image)
          .resizable()
          .scaledToFill()
      } else {
        Color.secondary.opacity(0.15)
          .overlay { Image(systemName: "photo").font(.caption2).foregroundStyle(.secondary) }
      }
    }
    .task(id: url) {
      image = NSImage(contentsOf: url)
    }
  }
}
