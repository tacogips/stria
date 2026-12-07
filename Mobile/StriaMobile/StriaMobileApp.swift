import SwiftUI
import StriaCore

@main
struct StriaMobileApp: App {
  @State private var model: MobileModel?
  @State private var startupError: String?
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage(Appearance.storageKey) private var appearance = Appearance.default

  init() {
    do {
      let paths = StriaPaths(root: StriaPaths.defaultRoot(platform: .iOS))
      let config = try ConfigStore.loadOrCreate(paths: paths)
      let environment = StriaEnvironment.live(paths: paths, config: config, environment: [:], platform: .iOS)
      let store = try StriaLibrary.open(environment: environment)
      _model = State(initialValue: MobileModel(store: store))
    } catch {
      _startupError = State(initialValue: error.localizedDescription)
    }
  }

  var body: some Scene {
    WindowGroup {
      Group {
        if let model {
          MobileRootView(model: model)
            .task { await model.start() }
            .onChange(of: scenePhase) { _, phase in model.sync.setActive(phase == .active) }
            .onOpenURL { url in Task { await model.importFiles([url]) } }
        } else {
          ContentUnavailableView("Unable to Start Stria", systemImage: "exclamationmark.triangle",
                                 description: Text(startupError ?? "Could not open the library."))
        }
      }
      .preferredColorScheme(appearance.colorScheme)
      .tint(Flat.accent)
    }
  }
}

extension Appearance {
  var colorScheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
}

/// Adaptive paper surfaces and the ink and coral colors from the Stria icon.
enum Flat {
  static let panel = Color(uiColor: .systemBackground)
  static let assistantBubble = Color(uiColor: .secondarySystemBackground)
  static let border = Color(uiColor: .separator)
  static let canvas = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
      ? UIColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1)
      : UIColor(red: 0.96, green: 0.95, blue: 0.93, alpha: 1)
  })
  static let accent = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
      ? UIColor(red: 0.67, green: 0.79, blue: 0.99, alpha: 1)
      : UIColor(red: 0.13, green: 0.29, blue: 0.47, alpha: 1)
  })
  /// Deep ink blue: user bubbles, the send button and the tab capsule.
  static let ink = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
      ? UIColor(red: 0.20, green: 0.33, blue: 0.52, alpha: 1)
      : UIColor(red: 0.08, green: 0.19, blue: 0.31, alpha: 1)
  })
  /// Coral highlight: the selected tab and the needs-setup badge.
  static let coral = Color(red: 0.95, green: 0.44, blue: 0.36)
  static let cardRadius: CGFloat = 22
  static let bubbleRadius: CGFloat = 18
}
