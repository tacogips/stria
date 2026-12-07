import Foundation

/// Curated model IDs for chat, PDF OCR, and summaries. The first entry is
/// the suggested default for a new vendor selection. Settings can merge
/// live API results and keep a saved or custom model ID.
public enum ModelCatalog {
  public static let updatedAt = "2026-11-22"

  private static let claude = [
    "claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5-2", "claude-haiku-5-5"
  ]
  private static let gpt = [
    "gpt-6-luna", "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-6.1-sol", "gpt-6-sol", "gpt-6-astra"
  ]
  private static let gemini = [
    "gemini-3.5-flash-lite", "gemini-4-hydrogen", "gemini-4-neon", "gemini-4-carbon", "gemini-4-argon", "gemini-3.8-flash"
  ]

  private static let vendors: [String: [String]] = [
    "anthropic": claude,
    "claude-code": claude,
    "openai": gpt,
    "codex": gpt,
    "gemini": gemini,
    // OpenRouter uses its own IDs for Claude releases.
    "openrouter": [
      "anthropic/claude-opus-5.5", "anthropic/claude-sonnet-5.5", "anthropic/claude-fable-5.2", "anthropic/claude-haiku-5.5"
    ] + gpt.map { "openai/\($0)" } + gemini.map { "google/\($0)" },
    "cursor": ["composer-2.5"],
    "cursor-api": ["composer-2.5"]
  ]

  public static func models(for vendor: String) -> [String] {
    vendors[vendor] ?? []
  }

  /// The vendor's first curated model, or nil when it has no list.
  public static func defaultModel(for vendor: String) -> String? {
    models(for: vendor).first
  }

  /// Vendors whose model list can be fetched live (API vendors with a key).
  public static func supportsListing(_ vendor: String) -> Bool {
    ["openai", "anthropic", "gemini", "openrouter"].contains(vendor)
  }
}
