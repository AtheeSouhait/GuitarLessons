import SwiftUI

struct PublicHead: Codable {
  let id, video, title, artist, author, level, technique, key: String
  let duration: Double
  var kind: String?
  var byline: String { author + " · " + String(key.prefix(8)) }
}
extension PublicHead: Identifiable {}

struct PublicScore: Codable {
  let duration: Double
  let tuning: [String]
  let capo: Int
  let events: [Event]
  let sections: [SectionMark]
  let tips: [Tip]
  let delay: Double
  let sync: [[Double]]
}
struct PeerMessage: Decodable {
  let type: String
  var items: [PublicHead]?
  var blocked: [String]?
  var peers, used: Int?
  var head: PublicHead?
  var score: PublicScore?
  var message: String?
}

extension Lesson {
  var recordingLink: String {
    if let videoID, let link = LessonInput.canonicalLink("https://youtu.be/" + videoID) {
      return link
    }
    let stem = URL(fileURLWithPath: media).deletingPathExtension().lastPathComponent
    if stem.hasPrefix("youtube-"),
      let link = LessonInput.canonicalLink("https://youtu.be/" + stem.dropFirst(8))
    {
      return link
    }
    return source.components(separatedBy: .whitespacesAndNewlines).compactMap(
      LessonInput.canonicalLink
    ).first ?? ""
  }
  var localMedia: String {
    streamID == nil ? (UserDefaults.standard.string(forKey: id + "media") ?? media) : ""
  }
}

@MainActor final class Community: ObservableObject {
  @Published private(set) var items = [PublicHead]()
  @Published private(set) var blocked = [String]()
  @Published private(set) var peers = 0
  @Published private(set) var used = 0
  @Published var message = ""
  @Published var query = ""
  @Published var pending = ""
  @Published var imported: Lesson?
  @Published private(set) var connected = false
  @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "communityEnabled")
  @Published private(set) var capacity = UserDefaults.standard.integer(forKey: "communityCacheMB")
  private var worker: Process?
  private var input: FileHandle?
  private let writer = DispatchQueue(label: "Community commands")
  private weak var studio: Studio?
  init(_ studio: Studio) { self.studio = studio }

  func enable(_ value: Bool) {
    enabled = value
    UserDefaults.standard.set(value, forKey: "communityEnabled")
    if value { start() } else { stop() }
  }
  func setLimit(_ value: Int) {
    capacity = value
    UserDefaults.standard.set(value, forKey: "communityCacheMB")
    send(["action": "limit", "mb": value])
  }
  func start() {
    guard enabled, worker == nil, !ProcessInfo.processInfo.arguments.contains("--self-test") else {
      return
    }
    let task = Process()
    let downstream = Pipe()
    let upstream = Pipe()
    guard
      let node = (Worker.tools.map { [$0.appendingPathComponent("node").path] }
        ?? ["/opt/homebrew/bin/node", "/usr/local/bin/node"]).first(where: FileManager.default.isExecutableFile),
      let resources = Bundle.main.resourceURL
    else {
      message = Worker.tools == nil ? "Install Node.js 22 or later with Homebrew to use Community." : "The Community helper is missing. Reinstall Guitar Lessons."
      return
    }
    task.executableURL = URL(fileURLWithPath: node)
    task.arguments = (Worker.tools == nil ? [] : ["--jitless"]) + [
      resources.appendingPathComponent("Network/main.js").path,
      Worker.root.appendingPathComponent("Community").path,
    ]
    task.environment = Worker.environment
    task.currentDirectoryURL = resources
    task.standardInput = upstream
    task.standardOutput = downstream
    task.standardError = FileHandle.nullDevice
    do { try task.run() } catch {
      message = error.localizedDescription
      return
    }
    signal(SIGPIPE, SIG_IGN)
    worker = task
    input = upstream.fileHandleForWriting
    message = ""
    send(["action": "start", "mb": capacity])
    if let video = Self.video(query) { send(["action": "search", "video": video]) }
    Task.detached(priority: .utility) { [weak self] in
      let file = downstream.fileHandleForReading
      var buffer = Data()
      while true {
        let chunk = file.availableData
        if chunk.isEmpty { break }
        buffer.append(chunk)
        while let i = buffer.firstIndex(of: 10) {
          let line = buffer[..<i]
          if let response = try? JSONDecoder().decode(PeerMessage.self, from: line) {
            await self?.receive(response, from: task)
          }
          buffer.removeSubrange(...i)
        }
      }
      await self?.disconnected(task)
    }
  }
  func stop() {
    let old = worker
    worker = nil
    if let input { writer.async { try? input.close() } }
    input = nil
    if old?.isRunning == true { old?.terminate() }
    items = []
    connected = false
    peers = 0
    pending = ""
    message = ""
  }
  private func disconnected(_ task: Process) {
    guard task === worker else { return }
    stop()
    message = "Community stopped. Check Node.js and the network files, then reconnect."
  }
  func send(_ request: [String: Any]) {
    guard let input, let data = try? JSONSerialization.data(withJSONObject: request) else { return }
    writer.async { try? input.write(contentsOf: data + Data([10])) }
  }
  static func video(_ text: String) -> String? {
    LessonInput.canonicalLink(text).map { String($0.suffix(11)) }
  }
  func search(_ text: String) {
    query = text
    send(["action": "search", "video": Self.video(text) ?? ""])
  }
  func get(_ item: PublicHead) {
    pending = item.id
    imported = nil
    message = "Getting the signed lesson…"
    send(["action": "get", "id": item.id])
  }
  func publish(_ d: Lesson, video: String, author: String, level: String, technique: String) {
    let score = PublicScore(
      duration: d.duration, tuning: d.tuning, capo: d.capo ?? 0, events: d.events,
      sections: d.sections, tips: d.tips, delay: studio?.offset ?? 0,
      sync: studio?.corrections ?? [])
    do {
      let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(score))
      let lesson: [String: Any] = [
        "video": video, "title": d.title, "artist": d.artist, "author": author,
        "level": level, "technique": technique, "score": body,
      ]
      send(["action": "publish", "lesson": lesson])
    } catch { message = error.localizedDescription }
  }
  private func receive(_ m: PeerMessage, from task: Process) {
    guard worker === task else { return }
    switch m.type {
    case "state":
      connected = true
      blocked = m.blocked ?? []
      items = m.items ?? []
      peers = m.peers ?? 0
      used = m.used ?? 0
    case "error":
      pending = ""
      message = m.message ?? "Could not complete this action."
    case "published": message = "Published. Other users can now keep copies."
    case "score":
      guard let head = m.head, let score = m.score, head.id == pending else { return }
      pending = ""
      do { try save(head, score) } catch { message = error.localizedDescription }
    default: break
    }
  }

  func save(_ head: PublicHead, _ score: PublicScore) throws {
    guard let studio else { return }
    if let existing = studio.library.first(where: { $0.publicID == head.id }) {
      imported = existing
      message = "Already in Library."
      return
    }
    let link = "https://youtu.be/" + head.video
    var wave = Array(repeating: 0.0, count: 480)
    for e in score.events {
      let i = min(479, max(0, Int(480 * e.time / score.duration)))
      wave[i] = max(wave[i], Double(e.notes.count) / 8)
    }
    var d = Lesson(
      id: UUID().uuidString.lowercased(), title: head.title, artist: head.artist,
      source: "Community · " + head.byline + " · " + head.technique + " · " + link,
      mode: "Community", media: "", video: true,
      duration: score.duration, tuning: score.tuning, wave: wave, events: score.events,
      sections: score.sections, tips: score.tips)
    d.capo = score.capo
    d.usage = LessonUsage()
    d.videoID = head.video
    d.publicID = head.id
    guard d.usable else { throw CocoaError(.fileReadCorruptFile) }
    try d.write()
    studio.prefs.set(score.sync, forKey: d.id + "sync")
    studio.prefs.set(score.delay, forKey: d.id + "delay")
    studio.reload()
    imported = d
    message = "Saved in Library. No Astra charge."
  }
}
