import AppKit
import SwiftUI

/// Adaptive paper surfaces, chrome, and the ink accent from the Stria icon.
enum Flat {
  static let ink = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? NSColor(srgbRed: 0.24, green: 0.37, blue: 0.55, alpha: 1)
      : NSColor(srgbRed: 0.13, green: 0.29, blue: 0.47, alpha: 1)
  })
  static let canvas = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? NSColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 1)
      : NSColor(srgbRed: 0.96, green: 0.95, blue: 0.93, alpha: 1)
  })
  static let userBubble = ink
  static let userBubbleText = Color.white
  static let assistantBubble = Color(nsColor: .controlBackgroundColor)
  static let panel = Color(nsColor: .windowBackgroundColor)
  static let banner = Color(nsColor: .controlBackgroundColor)
  static let hover = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
  static let selected = Color(nsColor: .selectedContentBackgroundColor)
  static let border = Color(nsColor: .separatorColor)
  static let bubbleRadius: CGFloat = 10
}

/// A square text field with a solid 1-point border.
struct FlatTextFieldStyle: TextFieldStyle {
  // The protocol requirement is spelled with the underscore.
  // swiftlint:disable:next identifier_name
  func _body(configuration: TextField<Self._Label>) -> some View {
    configuration
      .textFieldStyle(.plain)
      .padding(6)
      .background(Flat.assistantBubble)
      .overlay(Rectangle().stroke(Flat.border, lineWidth: 1))
  }
}
