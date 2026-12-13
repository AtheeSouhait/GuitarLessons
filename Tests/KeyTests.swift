import Foundation

@main struct KeyTests {
  static func main() throws {
    if CommandLine.arguments.count == 2 {
      guard let id = UUID(uuidString: CommandLine.arguments[1]) else { fatalError() }
      let store = testStore(id)
      let value = try store.read()
      precondition(value == "test-replacement")
      return
    }
    let id = UUID()
    let store = testStore(id)
    let initiallyPresent = try store.exists()
    precondition(!initiallyPresent)
    defer { try? store.remove() }
    try store.save("  test-only\n")
    let present = try store.exists()
    let first = try store.read()
    precondition(present && first == "test-only")
    for invalid in ["  ", "two keys", "two\nkeys"] {
      do {
        try store.save(invalid)
        fatalError("Accepted invalid input")
      } catch OpenAIKey.Failure.invalid {}
    }
    let unchanged = try store.read()
    precondition(unchanged == first)
    try store.save("test-replacement")
    let other = Process()
    other.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    other.arguments = [id.uuidString]
    try other.run()
    other.waitUntilExit()
    precondition(other.terminationStatus == 0)
    try store.remove()
    let remaining = try store.exists()
    precondition(!remaining)
    do {
      _ = try store.read()
      fatalError("Found deleted key")
    } catch OpenAIKey.Failure.missing {}
    print("PASS: Keychain save, input checks, replacement, separate process read and removal")
  }
  static func testStore(_ id: UUID) -> OpenAIKey {
    OpenAIKey(service: "com.eranshir.GuitarLessons.Test." + id.uuidString)
  }
}
