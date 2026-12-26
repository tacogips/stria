import AppKit
import SwiftUI
import StriaCore
import UniformTypeIdentifiers

struct RootView: View {
  @Bindable var model: AppModel
  @State private var isPresentingOpenPanel = false

  var body: some View {
    Group {
      switch model.route {
      case .library:
        LibraryView(model: model, onImport: presentOpenPanel)
      case .reader:
        if let reader = model.reader, let agent = model.agent {
          ReaderView(model: model, reader: reader, agent: agent)
        } else {
          ProgressView("Opening document…")
        }
      }
    }
    .focusedSceneValue(\.striaImport, presentOpenPanel)
    .focusedSceneValue(\.striaLibrary, { Task { await model.showLibrary() } })
    .task {
      await model.library.refresh()
      // Development aid for STRIA_SNAPSHOT_DIR runs: open the most recent PDF.
      if ProcessInfo.processInfo.environment["STRIA_SNAPSHOT_OPEN"] != nil, let first = model.library.rows.first {
        await model.open(documentId: first.id)
      }
    }
  }

  /// Uses a native `NSOpenPanel` sheet instead of SwiftUI's `.fileImporter`,
  /// which is slow and prone to missed presentations in a non-sandboxed macOS app.
  private func presentOpenPanel() {
    guard !isPresentingOpenPanel else { return }
    isPresentingOpenPanel = true
    let panel = NSOpenPanel()
    panel.title = "Import PDFs"
    panel.prompt = "Import"
    panel.allowedContentTypes = [.pdf]
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    let handleResult: (NSApplication.ModalResponse) -> Void = { response in
      isPresentingOpenPanel = false
      guard response == .OK, !panel.urls.isEmpty else { return }
      beginImport(panel.urls)
    }
    if let window = NSApp.keyWindow ?? NSApp.mainWindow {
      panel.beginSheetModal(for: window, completionHandler: handleResult)
    } else {
      panel.begin(completionHandler: handleResult)
    }
  }

  private func beginImport(_ urls: [URL]) {
    let scopedURLs = urls.filter { $0.startAccessingSecurityScopedResource() }
    let unscopedURLs = urls.filter { !scopedURLs.contains($0) }
    model.library.importFiles(scopedURLs + unscopedURLs)
    Task {
      await model.library.waitForImports()
      scopedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
    }
  }
}
