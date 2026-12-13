import AppKit
import UniformTypeIdentifiers

/// An unsigned score. Never decode a private Lesson from an exchange file.
struct PortableLesson: Codable {
  let version: Int
  let title, artist: String
  let score: PublicScore
  static let limit = 4 * 1024 * 1024
  enum Problem: LocalizedError {
    case version, invalid, size
    var errorDescription: String? {
      switch self {
      case .version: return "This app supports version 1 lesson files only."
      case .size: return "The lesson must be a regular file up to 4 MiB."
      case .invalid: return "Check the lesson format, timing, string numbers and frets."
      }
    }
  }

  init(_ d: Lesson, sync: [[Double]], delay: Double, includeText: Bool) {
    version = 1
    title = d.title
    artist = d.artist
    score = PublicScore(
      duration: d.duration, tuning: d.tuning, capo: d.capo ?? 0, events: d.events,
      sections: includeText
        ? d.sections
        : d.sections.enumerated().map {
          SectionMark(time: $1.time, name: "Section \($0 + 1)")
        },
      tips: includeText
        ? d.tips
        : d.tips.map {
          Tip(time: $0.time, headline: "Follow the tab", body: "", chord: $0.chord)
        }, delay: delay, sync: sync)
  }

  private func validate() throws {
    func text(_ s: String?, _ max: Int) -> Bool {
      guard let s else { return true }
      return s.unicodeScalars.count <= max
        && !s.unicodeScalars.contains {
          switch $0.value {
          case 0...8, 11...31, 127, 0x202A...0x202E, 0x2066...0x2069: return true
          default: return false
          }
        }
    }
    let s = score
    func ordered<T>(_ items: [T], _ max: Int, _ key: KeyPath<T, Double>) -> Bool {
      guard (1...max).contains(items.count) else { return false }
      var last = 0.0
      for item in items {
        let time = item[keyPath: key]
        guard time >= last, time < s.duration else { return false }
        last = time
      }
      return true
    }
    guard version == 1 else { throw Problem.version }
    guard text(title, 240), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      text(artist, 160), (0.75...900).contains(s.duration), (0...36).contains(s.capo),
      (4...8).contains(s.tuning.count),
      s.tuning.allSatisfy({ $0.wholeMatch(of: #/[A-Ga-g][#b♭♯]?[0-7]?/#) != nil }),
      ordered(s.events, 16000, \.time), ordered(s.sections, 512, \.time),
      ordered(s.tips, 2048, \.time),
      s.sections.allSatisfy({ text($0.name, 160) }),
      s.tips.allSatisfy({ text($0.headline, 180) && text($0.body, 4096) && text($0.chord, 80) }),
      abs(s.delay) < s.duration, s.sync.count <= 1024
    else { throw Problem.invalid }
    var last = [0.0, 0.0]
    for pair in s.sync {
      guard pair.count == 2, (0...1).allSatisfy({ pair[$0] > last[$0] && pair[$0] < s.duration })
      else { throw Problem.invalid }
      last = pair
    }
    for e in s.events {
      guard (0.000001...901).contains(e.duration), (0...100000).contains(e.bar),
        text(e.chord, 80), text(e.attack, 24), text(e.evidence, 24),
        (1...s.tuning.count).contains(e.notes.count),
        Set(e.notes.map(\.string)).count == e.notes.count
      else { throw Problem.invalid }
      for n in e.notes {
        guard (1...s.tuning.count).contains(n.string), (0...36).contains(n.fret),
          (0...5).contains(n.finger ?? 0), text(n.tech, 24), text(n.pick, 8)
        else { throw Problem.invalid }
      }
    }
  }

  func encoded() throws -> Data {
    try validate()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(self)
    guard data.count <= Self.limit else { throw Problem.size }
    return data
  }

  static func decode(_ data: Data) throws -> Self {
    guard data.count <= limit else { throw Problem.size }
    guard String(data: data, encoding: .utf8) != nil, !data.contains(0),
      let file = try? JSONDecoder().decode(Self.self, from: data)
    else { throw Problem.invalid }
    // Codable ignores unknown keys. Require the whole tree to match the typed fields.
    let clean = try file.encoded()
    guard let original = try JSONSerialization.jsonObject(with: data) as? NSDictionary,
      original.isEqual(try JSONSerialization.jsonObject(with: clean))
    else { throw Problem.invalid }
    return file
  }

  static func read(_ url: URL) throws -> Self {
    guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
    else { throw Problem.size }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    return try decode(file.read(upToCount: limit + 1) ?? Data())
  }

  func lesson() throws -> Lesson {
    try validate()
    var wave = Array(repeating: 0.0, count: 480)
    for e in score.events {
      let i = min(479, Int(480 * e.time / score.duration))
      wave[i] = max(wave[i], Double(e.notes.count) / 8)
    }
    var d = Lesson(
      id: UUID().uuidString.lowercased(), title: title, artist: artist,
      source: "Portable lesson", mode: "Imported tab", media: "", video: false,
      duration: score.duration, tuning: score.tuning, wave: wave, events: score.events,
      sections: score.sections, tips: score.tips)
    d.capo = score.capo
    d.usage = LessonUsage()
    guard d.usable else { throw Problem.invalid }
    return d
  }
}

extension Studio {
  func importLesson(_ file: PortableLesson) throws {
    let d = try file.lesson()
    try d.write()
    prefs.set(file.score.sync, forKey: d.id + "sync")
    prefs.set(file.score.delay, forKey: d.id + "delay")
    reload()
    open(d)
  }

  func chooseLessonFile() {
    pause()
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "glesson") ?? .data]
    panel.message = "Open a .glesson file as a new offline lesson."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do { try importLesson(PortableLesson.read(url)) } catch { NSAlert(error: error).runModal() }
  }

  func exportLessonFile() {
    guard let d = lesson else { return }
    pause()
    let panel = NSSavePanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "glesson") ?? .data]
    panel.nameFieldStringValue = d.title.replacingOccurrences(of: "/", with: "-") + ".glesson"
    panel.message =
      "Save the title, artist, tab and timing without the recording. Check these details before sharing."
    let include = NSButton(
      checkboxWithTitle: "Include section names and practice notes", target: nil, action: nil)
    include.sizeToFit()
    panel.accessoryView = include
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let file = PortableLesson(
        d, sync: corrections, delay: offset, includeText: include.state == .on)
      try file.encoded().write(to: url, options: .atomic)
    } catch { NSAlert(error: error).runModal() }
  }
}
