import Foundation

// Compile only in the isolated test bundle created by Tests/queue_check.sh.
@main struct QueueChecks {
  @MainActor static func main() async throws {
    func check(_ result: Bool, _ label: String) {
      print(result ? "PASS" : "FAIL", label)
      if !result { exit(1) }
    }
    for page in PolicyPanel.Page.allCases {
      let sections = page.sections
      check(sections.first == "# " + page.title && sections.count > 5,
            "Read the bundled " + page.title)
      let base = URL(string: "https://guitar-lessons.studio/")!
      for paragraph in sections {
        let text = try AttributedString(markdown: paragraph, baseURL: base)
        for run in text.runs {
          if let link = run.link { check(link.scheme == "https", "Resolve policy link over HTTPS") }
        }
      }
    }
    let st = Studio()
    let queue = st.queue
    let link = "https://youtu.be/one_Song-01"
    check(
      LessonInput.canonicalLink("https://www.youtube.com/watch?v=one_Song-01&list=random") == link,
      "Discard tracking and playlist")
    check(
      LessonInput.canonicalLink("https://example.org/watch?v=one_Song-01") == nil,
      "Reject non-video source")
    let automatic = LessonInput(action: "astra", link: link, webHints: true, libraryHints: true)
    let pinned = LessonInput(
      action: "astra", link: link, track: 3, libraryHints: true, libraryID: "fixture")
    check(
      automatic.request["libraryHints"] as? Bool == true
        && automatic.request["webHints"] as? Bool == true, "Automatic hint policy reaches worker")
    check(
      pinned.request["track"] as? Int == 3 && pinned.request["libraryID"] as? String == "fixture"
        && pinned != automatic, "YouTube track override reaches worker")
    let legacyData = try JSONEncoder().encode(LessonInput(action: "astra", link: link))
    let legacy = try JSONDecoder().decode(LessonInput.self, from: legacyData)
    check(
      legacy.libraryHints == nil && !legacy.webHints, "Old queued jobs retain their search policy")
    let clock = Date(timeIntervalSince1970: 1000)
    var job = LessonJob(
      id: UUID(), input: LessonInput(action: "astra"), name: "Test", state: .running, started: clock
    )
    job.updateEstimate("120", now: clock)
    check(
      job.timing(clock.addingTimeInterval(30)) == "0:30 elapsed · ~1:30 left · ~2:00 total",
      "Countdown and total")
    check(
      job.timing(clock.addingTimeInterval(150)).contains("Updating"),
      "Overrun does not show a false zero")
    let original = st.lesson?.id
    let first = LessonInput(action: "local", media: "First")
    let later = LessonInput(action: "local", media: "Last")
    let cancelled = LessonInput(action: "astra", link: link)
    queue.submit(first)
    check(!queue.submit(first), "No duplicate active imports")
    queue.submit(cancelled, key: "temporary-placeholder")
    queue.submit(LessonInput(action: "local", media: "Failure"))
    queue.submit(later)
    check(queue.running?.input == first && queue.waiting == 3, "One running, three waiting")
    let stored = try String(
      contentsOf: Worker.root.appendingPathComponent("Queue.json"), encoding: .utf8)
    check(!stored.contains("temporary-placeholder"), "No key in queue file")
    let restored = LessonQueue(studio: st)
    check(
      restored.jobs.count == 4 && restored.jobs.allSatisfy { $0.state == .paused },
      "Relaunch pauses pending work")
    queue.remove(queue.jobs[1].id)
    for _ in 0..<200 {
      if queue.running == nil { break }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    check(queue.jobs.map(\.state) == [.ready, .failed, .ready], "Failure advances to next lesson")
    check(queue.jobs.map(\.name) == ["First", "Failure", "Last"], "First-in first-out order")
    check(
      st.lesson?.id == original && st.library.count == 2, "Refresh library without opening results")
    queue.submit(LessonInput(action: "local", media: "Stop"))
    queue.submit(LessonInput(action: "local", media: "After stop"))
    try await Task.sleep(nanoseconds: 350_000_000)
    queue.stop(queue.jobs[3].id)
    for _ in 0..<130 {
      if queue.running == nil { break }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    check(
      queue.jobs[3].state == .stopped && queue.jobs[4].state == .ready,
      "Stop active job and run next")
    check(queue.jobs[4].usage?.tokens == 120, "Usage shown for the correct job")
    let bass = Note(string: 6, fret: 0, tech: "")
    let treble = Note(string: 2, fret: 3, tech: "")
    let down = Event(
      time: 0, duration: 1, notes: [treble, bass], bar: 1, chord: "D", attack: "down")
    var up = down
    up.attack = "up"
    up.time = 2
    let tuning = ["E4", "B", "G", "D", "A", "D"]
    let plan = GuitarVoice.plan([down, up], tuning: tuning, capo: 2, stamp: { $0 + 0.2 })
    check(plan.map(\.pitch) == [40, 64, 64, 40], "Drop D, capo and stroke order")
    check(
      plan[0].start == 0.2 && plan[1].start > 0.2 && plan[2].start < plan[3].start, "Timed strum")
    let head = PublicHead(
      id: "sample-hash", video: "one_Song-01", title: "Shared", artist: "Test", author: "Teacher",
      level: "Beginner", technique: "Strum", key: "abc", duration: 8)
    let score = PublicScore(
      duration: 8, tuning: tuning, capo: 2, events: [down, up],
      sections: [SectionMark(time: 0, name: "Intro")],
      tips: [Tip(time: 0, headline: "Start", body: "Play", chord: "D")], delay: 0.1,
      sync: [[1, 1.05]])
    try st.community.save(head, score)
    try st.community.save(head, score)
    let d = st.community.imported!
    check(
      st.library.count == 4 && d.media.isEmpty && d.recordedUsage.tokens == 0,
      "Import once without media or charges")
    st.open(d)
    check(
      !st.tabOnly && st.stream?.id == head.video && st.player.currentItem == nil
        && abs(st.stamp(1) - 1.15) < 0.0001,
      "Open the YouTube player and restore timing without a local file")
    st.receiveYouTube(state: 1, seconds: 1.25)
    check(st.playing && st.time == 1.25, "Stream clock drives practice")
    st.a = 1
    st.b = 2
    st.loop = true
    st.receiveYouTube(state: 1, seconds: 2.1)
    check(st.time == 1 && st.playing, "Stream loops back to A")
    st.receiveYouTube(state: 2, seconds: 1.6)
    st.switchSource(true)
    st.receiveYouTube(state: 1, seconds: 2)
    check(
      st.stream == nil && !st.playing && st.time == 1.6, "Ignore previous YouTube clock in tab mode"
    )
    st.switchSource(false)
    st.streamFailed("Embedding unavailable")
    check(
      st.tabOnly && st.stream == nil && st.streamError != nil, "Offline fallback preserves the tab")
    var legacyLesson = d
    legacyLesson.videoID = nil
    legacyLesson.media = "/Media/" + d.id + ".mp4"
    var revision = d.revision(d.events, usage: LessonUsage())
    revision.videoID = nil
    revision.source = "Astra"
    revision.media = legacyLesson.media
    let restoredLessons = Lesson.resolveStreams(
      [revision, legacyLesson], directory: URL(fileURLWithPath: "/Media"))
    check(
      restoredLessons.allSatisfy { $0.streamID == head.video && $0.media.isEmpty },
      "Old revisions inherit their shared YouTube source")
    check(YouTubeStream.page(id: "invalid").isEmpty, "Reject malformed player IDs")
    var draft = TabDraft(d, 0)
    draft.change { $0.notes[0].fret = 5 }
    draft.insert()
    check(draft.events.count == 3 && draft.event.notes[0].fret == 5, "Manual edit and insert")
    draft.back()
    draft.back()
    check(draft.events == d.events, "Undo to original")
    draft.forward()
    check(draft.replace(1, with: [down]) && draft.events[1] == up, "Replace only selection")
    check(!draft.replace(2, with: []), "Reject empty proposal")
    let copy = d.revision(draft.events, usage: LessonUsage())
    try copy.write()
    st.reload()
    check(
      copy.id != d.id && st.library.count == 5 && copy.publicID == nil,
      "Edited copy has a separate identity")

    let study = FirstLight.lesson
    check(
      study.usable && study.events.count == 64 && study.media.isEmpty
        && study.recordedUsage.tokens == 0, "Offline study has eight bars and no charges")
    check(
      study.tip(2.99).chord == "Am" && study.tip(3).chord == "C"
        && study.tip(0.375).chord == "Am",
      "The fretboard shape follows the downbeat and a seek back into the picking pattern")
    var sparse = study
    sparse.events[1].chord = ""
    sparse.tips = [Tip(time: 0, headline: "", body: "", chord: "")]
    check(sparse.tip(0.375).chord == "Am", "Keep the shape between chord labels")
    sparse.events[0].chord = ""
    check(sparse.tip(0.375).chord.isEmpty, "Leave the shape blank without chord information")
    let notes = GuitarVoice.plan(study.events, tuning: study.tuning, capo: 0, stamp: { $0 })
    check(
      notes.prefix(8).map(\.pitch) == [45, 57, 60, 64, 52, 60, 57, 60],
      "Welcome sample plays the first bar in A minor")
    let count = st.library.count
    st.showWelcome()
    check(
      st.welcoming && !st.playing && st.library.count == count,
      "Replay welcome without adding the study")
    try st.startStudy()
    st.seek(8)
    try st.startStudy()
    check(
      st.tabOnly && st.time == 0 && !st.welcoming && st.library.count == count + 1
        && st.lesson?.id == study.id, "Open the study from the start without duplicates")
    check(!Studio().welcoming, "Skip the welcome screen on the next launch")
    st.showHeld = true
    let am = st.current!.hand.heldFrets(0, at: 0)
    check(
      am.count == 3
        && (0..<8).allSatisfy { i in
          st.current!.hand.heldFrets(i, at: study.events[i].time) == am
        }, "First Light holds A minor across all eight picks")
    st.seek(3)
    let c = st.current!.hand.heldFrets(8, at: 3)
    check(
      c.count == 3 && c != am && c.contains { $0.string == 5 && $0.fret == 3 },
      "Switch the grip to C on the downbeat")
    st.seek(0.375)
    st.showHeld = false
    check(
      st.current!.hand.heldFrets(1, at: st.scoreTime).isEmpty && !Studio().showHeld,
      "Remember the held frets preference")
    st.showHeld = true
    check(
      st.time == 0.375 && st.lesson!.events == study.events
        && st.current!.hand.heldFrets(1, at: st.time) == am,
      "Restore the shape without changing the tab or playback time")

    let sample = try PortableLesson(study, sync: [], delay: 0, includeText: true).encoded()
    try sample.write(to: URL(fileURLWithPath: "first-light.glesson"))
    if FileManager.default.fileExists(atPath: "reference.glesson") {
      let reference = try PortableLesson.read(URL(fileURLWithPath: "reference.glesson"))
      check(try reference.encoded() == sample, "The website and the Mac use the same study")
    }
    let file = try PortableLesson.decode(sample)
    try st.importLesson(file)
    check(
      st.lesson?.id != study.id && st.tabOnly && st.message == nil && st.stream == nil
        && st.lesson?.events == study.events
        && st.lesson?.tips.first?.body == study.tips.first?.body,
      "Open a new offline copy with the same timing, notes and tips")
    let saved = st.lesson!.id
    let custom = PortableLesson(study, sync: [[1, 1.2]], delay: 0.04, includeText: false)
    try st.importLesson(PortableLesson.decode(custom.encoded()))
    check(
      st.library.contains(where: { $0.id == saved }) && st.stamp(1) == 1.24
        && st.lesson!.tips[0].body.isEmpty
        && st.lesson!.sections.first?.name == "Section 1",
      "Keep timing corrections and omit private text")
    var privateStudy = study
    privateStudy.media = "/private/secret.wav"
    privateStudy.videoID = "one_Song-01"
    privateStudy.source = "private source"
    let safe = try PortableLesson(privateStudy, sync: [], delay: 0, includeText: false).encoded()
    let raw = String(decoding: safe, as: UTF8.self)
    check(
      !["private", "one_Song-01", "usage", "media", "tokens", study.id, study.tips[0].body]
        .contains(where: raw.contains),
      "Exclude private fields from the file")
    func reject(_ data: Data) -> Bool { (try? PortableLesson.decode(data)) == nil }
    for (from, to) in [
      ("\"version\":1", "\"version\":2"), ("\"fret\":0", "\"fret\":55"),
      ("\"tech\":\"\"", "\"tech\":\"\",\"path\":\"/tmp\""), ("\"time\":0.375", "\"time\":40"),
      ("\"sync\":[]", "\"sync\":[[1,3],[2,2]]"), ("\"finger\":0", "\"finger\":-3"),
    ] {
      check(
        reject(Data(raw.replacingOccurrences(of: from, with: to).utf8)),
        "Reject invalid field " + from)
    }
    check(
      reject(Data(repeating: 32, count: PortableLesson.limit + 1)) && reject(sample.dropLast()),
      "Reject oversized or incomplete lessons")
  }
}
