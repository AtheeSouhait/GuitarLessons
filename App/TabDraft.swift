import Foundation

struct TabDraft {
  struct State {
    var events: [Event]
    var index: Int
  }
  private(set) var current: State
  private(set) var undo = [State]()
  private(set) var redo = [State]()
  let duration: Double
  var events: [Event] { current.events }
  var index: Int { current.index }
  var event: Event { events[index] }
  var earliest: Double { index > 0 ? events[index - 1].time + 0.002 : 0 }
  var latest: Double {
    index + 1 < events.count ? events[index + 1].time - 0.002 : duration - 0.001
  }

  init(_ lesson: Lesson, _ index: Int) {
    current = State(events: lesson.events, index: index)
    duration = lesson.duration
  }
  mutating func select(_ i: Int) {
    current.index = min(events.count - 1, max(0, i))
  }
  mutating func back() {
    guard let saved = undo.popLast() else { return }
    redo.append(current)
    current = saved
  }
  mutating func forward() {
    guard let saved = redo.popLast() else { return }
    undo.append(current)
    current = saved
  }
  mutating func change(_ mutate: (inout Event) -> Void) {
    var updated = event
    mutate(&updated)
    guard updated != event else { return }
    updated.evidence = "edited"
    if updated.attack == "pluck" {
      for j in updated.notes.indices where updated.notes[j].pick == "-" {
        updated.notes[j].pick = nil
      }
    } else {
      for j in updated.notes.indices { updated.notes[j].pick = nil }
    }
    _ = replace(1, with: [updated])
  }
  @discardableResult mutating func replace(_ count: Int, with replacement: [Event]) -> Bool {
    guard count >= 1, index + count <= events.count else { return false }
    var next = events
    next.replaceSubrange(index..<(index + count), with: replacement)
    guard !next.isEmpty, next.count <= 16000,
      next.allSatisfy({
        $0.time >= 0 && $0.time < duration + 0.5 && $0.duration > 0 && !$0.notes.isEmpty
      }),
      zip(next, next.dropFirst()).allSatisfy({ $0.time <= $1.time })
    else { return false }
    undo.append(current)
    if undo.count > 60 { undo.removeFirst() }
    redo = []
    current = State(events: next, index: min(index, next.count - 1))
    return true
  }
  mutating func insert() {
    var new = event
    let interval = min(0.5, (latest - event.time) / 2)
    guard interval > 0.01 else { return }
    new.time += interval
    new.duration = min(interval, event.duration)
    new.evidence = "edited"
    if replace(1, with: [event, new]) { select(index + 1) }
  }
}

struct FixProposal: Decodable {
  let explanation: String
  var events: [Event]
}

extension Lesson {
  func revision(_ edited: [Event], usage: LessonUsage) -> Lesson {
    var copy = Lesson(
      id: UUID().uuidString.lowercased(), title: title + " · Edit", artist: artist,
      source: source + " · Edited copy", mode: mode, media: localMedia, video: video,
      duration: duration,
      tuning: tuning, wave: wave, events: edited, sections: sections, tips: tips)
    copy.usage = usage
    copy.videoID = videoID
    copy.capo = capo
    copy.tabHints = tabHints
    return copy
  }
}
