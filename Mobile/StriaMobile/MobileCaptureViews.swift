import SwiftUI
import StriaCore
import UIKit

/// Compact top strip of captured viewport thumbnails ordered by most recently
/// referenced. When captures overflow one row, only the first row is shown with
/// a "more" icon to expand all captures into multiple rows.
struct MobileCaptureStrip: View {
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
          if hasOverflow {
            moreButton
          }
          Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .padding(.leading, 12)
      }
      Button(action: onHide) {
        Image(systemName: "chevron.up")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(width: 30, height: 30)
          .background(Flat.assistantBubble, in: Circle())
      }
      .buttonStyle(.plain)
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
      .foregroundStyle(expanded ? Color.white : Flat.accent)
      .frame(width: 36, height: 46)
      .background(expanded ? Flat.ink : Flat.assistantBubble, in: RoundedRectangle(cornerRadius: 6))
      .overlay {
        RoundedRectangle(cornerRadius: 6)
          .stroke(Flat.border.opacity(0.5), lineWidth: 1)
      }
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
        CaptureThumbnailImage(url: capture.imageURL)
          .frame(width: 36, height: 46)
          .clipShape(RoundedRectangle(cornerRadius: 6))
          .overlay {
            RoundedRectangle(cornerRadius: 6)
              .stroke(selected ? Flat.coral : Flat.border.opacity(0.6), lineWidth: selected ? 2 : 1)
          }
        Text("p.\(capture.page)")
          .font(.system(size: 9, weight: .bold))
          .monospacedDigit()
          .foregroundStyle(.white)
          .padding(.horizontal, 4)
          .padding(.vertical, 1)
          .background((selected ? Flat.coral : Flat.ink).opacity(0.9), in: Capsule())
          .offset(x: 2, y: 2)
      }
      .padding(.trailing, 2)
      .padding(.bottom, 2)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(selected ? "Close capture from page \(capture.page)" : "Compare capture from page \(capture.page)")
    .contextMenu {
      Button(selected ? "Close Compare" : "Compare", systemImage: "rectangle.split.1x2") {
        reader.toggleCapture(capture.id)
      }
      Button("Go to Page \(capture.page)", systemImage: "arrow.uturn.left") {
        reader.goToPage(capture.page)
      }
      Button("Delete Capture", systemImage: "trash", role: .destructive) {
        reader.removeCapture(capture.id)
      }
    }
  }
}

/// Small floating pill shown when the capture strip is hidden.
struct MobileCaptureRevealPill: View {
  let count: Int
  let onShow: () -> Void

  var body: some View {
    Button(action: onShow) {
      HStack(spacing: 4) {
        Image(systemName: "photo.stack")
        Text("\(count)")
          .monospacedDigit()
      }
      .font(.caption.weight(.semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(Flat.ink.opacity(0.9), in: Capsule())
      .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Show \(count) captures")
  }
}

/// Top-half comparison pane displaying the selected screen capture.
struct MobileCapturePane: View {
  let reader: ReaderViewModel
  let capture: PageCapture

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Label("Capture · p. \(capture.page)", systemImage: "camera.viewfinder")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .monospacedDigit()
        Spacer()
        Button {
          reader.goToPage(capture.page)
        } label: {
          Label("p. \(capture.page)", systemImage: "arrow.uturn.left")
            .font(.caption.weight(.medium))
            .foregroundStyle(Flat.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Flat.accent.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Jump to page \(capture.page)")
        Button {
          reader.removeCapture(capture.id)
        } label: {
          Image(systemName: "trash")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Delete capture")
        Button {
          reader.selectCapture(nil)
        } label: {
          Image(systemName: "xmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: 28, height: 28)
            .background(Flat.assistantBubble, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close capture comparison")
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(Flat.panel)
      Divider()
      ZoomableCaptureImage(url: capture.imageURL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Flat.canvas)
    }
  }
}

private struct CaptureThumbnailImage: View {
  let url: URL
  @State private var image: UIImage?

  var body: some View {
    Group {
      if let image {
        Image(uiImage: image)
          .resizable()
          .scaledToFill()
      } else {
        Color.secondary.opacity(0.15)
          .overlay { Image(systemName: "photo").font(.caption2).foregroundStyle(.secondary) }
      }
    }
    .task(id: url) {
      image = UIImage(contentsOfFile: url.path)
    }
  }
}

/// Interactive capture viewer supporting pinch-to-zoom and panning inside the top half.
private struct ZoomableCaptureImage: UIViewRepresentable {
  let url: URL

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> UIScrollView {
    let scrollView = UIScrollView()
    scrollView.delegate = context.coordinator
    scrollView.minimumZoomScale = 1
    scrollView.maximumZoomScale = 4
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.showsVerticalScrollIndicator = false
    scrollView.bouncesZoom = true
    scrollView.backgroundColor = .clear

    let imageView = UIImageView()
    imageView.contentMode = .scaleAspectFit
    imageView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.addSubview(imageView)
    NSLayoutConstraint.activate([
      imageView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
      imageView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
      imageView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
      imageView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
      imageView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
      imageView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
    ])
    context.coordinator.imageView = imageView
    return scrollView
  }

  func updateUIView(_ scrollView: UIScrollView, context: Context) {
    guard context.coordinator.loadedURL != url else { return }
    context.coordinator.loadedURL = url
    context.coordinator.imageView?.image = UIImage(contentsOfFile: url.path)
    scrollView.setZoomScale(1, animated: false)
  }

  final class Coordinator: NSObject, UIScrollViewDelegate {
    weak var imageView: UIImageView?
    var loadedURL: URL?

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
  }
}
