import AVFoundation
import SwiftUI

// Developer smoke test. Mute only this test player's output.
@MainActor func runChecks(_ st: Studio) {
  Task {
    func check(_ ok: Bool, _ label: String) {
      print(ok ? "PASS" : "FAIL", label)
      if !ok { exit(1) }
    }
    func delay(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    let peak = try? TabAudio().renderCheck()
    check((peak ?? 0) > 0.001, "Guitar bank renders a note")
    st.player.isMuted = true
    guard let d = st.lesson, d.sections.count > 1, d.duration > 8 else {
      print("Need a test lesson with sections")
      exit(2)
    }
    await delay(650)
    check(st.player.currentItem?.status == .readyToPlay, "Player ready")
    st.select(1)
    for _ in 0..<40 {
      if abs(st.player.currentTime().seconds - st.a) < 0.05 { break }
      await delay(50)
    }
    check(abs(st.player.currentTime().seconds - st.a) < 0.05, "Seek to section")
    st.step(1)
    await delay(220)
    check(st.time > st.a && abs(st.player.currentTime().seconds - st.time) < 0.05, "Next note")
    if let change = st.current?.hand.nextShift.compactMap({ $0 }).first {
      st.practiceShift(change)
      await delay(350)
      let target = st.stamp(d.events[change].time)
      check(
        st.a < target && st.b > target && st.speed == 0.6 && st.loop && st.playing,
        "Loop the next hand shift")
      st.pause()
      st.toggleLoop()
    }
    st.select(0)
    st.seek(2)
    st.setA()
    st.seek(2.6)
    st.setB()
    st.setSpeed(0.6)
    await delay(250)
    st.toggle()
    await delay(480)
    check(st.playing && st.time > 2.07 && st.time < 2.52, "Time-stretched playback")
    await delay(850)
    check(st.time >= 1.98 && st.time < 2.55 && st.loop && st.playing, "Loop returns to A")
    st.pause()
    st.toggleLoop()
    st.seek(4)
    check(st.savePoint(at: 3.5), "Insert sync point")
    check(abs(st.stamp(3.5) - 4) < 0.001 && abs(st.scoreTime - 3.5) < 0.001, "Two-way timing")
    check(!st.savePoint(at: 6), "Reject crossing points")
    st.resetPoints()
    st.adjust(0.4)
    check(abs(st.scoreTime - 3.6) < 0.001, "Delay control")
    st.adjust(0)
    st.seek(d.duration - 0.35)
    st.setSpeed(1)
    await delay(220)
    st.toggle()
    await delay(950)
    check(!st.playing, "End of recording")
    st.select(0)
    st.pause()
    // Let SwiftUI redraw both outgoing and incoming views. The last event
    // in the long score cannot index the shorter score's grip array.
    let study = FirstLight.lesson
    st.open(study)
    st.seek(study.events.last!.time)
    await delay(180)
    guard let outgoing = st.current else { exit(1) }
    var chord = study.events[0]
    chord.notes.append(study.events[1].notes[0])
    let short = study.revision([chord], usage: LessonUsage())
    st.open(short)
    st.seek(0)
    await delay(180)
    check(
      st.current?.hand.grips.first?.fingers.count == 2
        && st.current?.hand.grips.count == 1
        && outgoing.hand.grips.count == study.events.count
        && !outgoing.hand.cue(study.events.count - 1).isEmpty,
      "Switch from a long lesson to a single chord")
    st.open(study)
    await delay(180)
    check(st.current?.hand.grips.first?.fingers.count == 1, "Restore single-note fingering")
    st.open(d)
    await delay(180)
    check(st.current?.hand.grips.count == d.events.count, "Restore the recording and its grips")
    print("Playback checks complete")
    exit(0)
  }
}
