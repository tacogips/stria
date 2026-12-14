import Testing
@testable import StriaCore

@Test func commandReportsVersion() throws {
  let command = StriaCommand(arguments: ["--version"])
  #expect(try command.run() == Version.current)
}

@Test func commandReportsUsage() throws {
  let command = StriaCommand(arguments: ["--help"])
  #expect(try command.run().contains("Usage: stria"))
}

@Test func commandRejectsUnknownFlags() throws {
  let command = StriaCommand(arguments: ["--unknown"])
  do {
    _ = try command.run()
    Issue.record("Expected an unknown argument error")
  } catch StriaCommand.Error.unknownArgument(let argument) {
    #expect(argument == "--unknown")
  } catch {
    Issue.record("Unexpected error: \(error)")
  }
}
