import Foundation

public enum ActiveThreadPreference: Equatable, Sendable {
  case unset
  case newChat
  case thread(String)
}

public struct StriaLibrary: Sendable {
  public let environment: StriaEnvironment
  public let store: StriaStore
  public var paths: StriaPaths { environment.paths }

  public static func open(environment: StriaEnvironment, storeOptions: StoreOptions = .init()) throws -> StriaLibrary {
    try environment.paths.ensureDirectories()
    let store = try StriaStore(databaseURL: environment.paths.database, options: storeOptions, clock: environment.clock)
    return StriaLibrary(environment: environment, store: store)
  }

  private init(environment: StriaEnvironment, store: StriaStore) {
    self.environment = environment
    self.store = store
  }

  /// The vendor and model the user last chose in the chat, kept in SQLite so
  /// the next session starts with them.
  public func lastAgentSelection() async throws -> AgentSelection? {
    guard let vendor = try await store.meta(AgentSelection.vendorKey), !vendor.isEmpty else { return nil }
    return AgentSelection(vendor: vendor, model: try await store.meta(AgentSelection.modelKey))
  }

  public func setLastAgentSelection(_ selection: AgentSelection?) async throws {
    try await store.setMeta(AgentSelection.vendorKey, selection?.vendor)
    try await store.setMeta(AgentSelection.modelKey, selection?.model)
  }

  public static func activeThreadMetaKey(documentId: String) -> String {
    "agent.lastThread.\(documentId)"
  }

  public func lastActiveThread(documentId: String) async throws -> ActiveThreadPreference {
    guard let value = try await store.meta(Self.activeThreadMetaKey(documentId: documentId)) else {
      return .unset
    }
    return value.isEmpty ? .newChat : .thread(value)
  }

  public func setLastActiveThread(documentId: String, preference: ActiveThreadPreference) async throws {
    let key = Self.activeThreadMetaKey(documentId: documentId)
    switch preference {
    case .unset:
      try await store.setMeta(key, nil)
    case .newChat:
      try await store.setMeta(key, "")
    case .thread(let threadId):
      try await store.setMeta(key, threadId)
    }
  }

  /// Validates and writes the configuration, then makes it current for every
  /// later call in this process.
  public func saveConfig(_ config: StriaConfig) throws {
    try ConfigStore.save(config, paths: paths)
    environment.updateConfig(config)
  }
}
