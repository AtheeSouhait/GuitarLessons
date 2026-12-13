import AVFoundation

struct GuitarVoice {
  let start, end: Double
  let string, pitch, velocity: Int
  let effect: String
  var slide = 0
  var slideEnd = 0.0

  static func openPitch(_ name: String, string: Int) -> Int {
    let standard = [64, 59, 55, 50, 45, 40, 35, 30][string - 1]
    let label = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "♯", with: "#")
      .replacingOccurrences(of: "♭", with: "b")
    guard let first = label.first,
      var pc = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][String(first).uppercased()]
    else { return standard }
    if label.contains("#") { pc += 1 }
    if label.contains("b") { pc -= 1 }
    if let digit = label.last?.wholeNumberValue, digit <= 7 { return (digit + 1) * 12 + pc }
    return pc + 12 * Int((Double(standard - pc) / 12).rounded())
  }

  static func plan(_ events: [Event], tuning: [String], capo: Int, stamp: (Double) -> Double)
    -> [Self]
  {
    let open = tuning.enumerated().map { openPitch($0.element, string: $0.offset + 1) }
    var notes = [Self]()
    var prior = [Int: Int]()
    for (i, e) in events.enumerated() {
      let order = e.attack == "up" ? Array(e.pickingOrder.reversed()) : e.pickingOrder
      let rake = e.attack == "down" || e.attack == "up" || (e.attack == nil && order.count >= 3)
      let t = stamp(e.time)
      let duration = max(0.04, stamp(e.time + e.duration) - t)
      for (k, n) in order.enumerated() where open.indices.contains(n.string - 1) {
        let muted = n.tech == "×" || e.attack == "mute"
        let spread = rake ? min(0.013, duration * 0.42 / Double(order.count)) : 0.001
        let start = t + spread * Double(k)
        let pitch = open[n.string - 1] + capo + n.fret + (n.tech == "◇" ? 12 : 0)
        let accent = (n.pick == "p" ? 6 : 0) + (i % 4 == 0 ? 4 : 0)
        var connected = e.attack == "legato"
        if let previous = prior[n.string], start - notes[previous].end < 0.15 {
          let last = notes[previous]
          if last.effect == "/" && abs(pitch - last.pitch) <= 12 && start > last.start {
            notes[previous].slide = pitch - last.pitch
            notes[previous].slideEnd = start
            connected = true
          }
          if last.effect == "h/p" { connected = true }
        }
        prior[n.string] = notes.count
        let strength = muted ? 42 : connected ? 54 : e.attack == "up" ? 66 : 78
        let velocity = strength + accent + (i * 7 + n.string * 5) % 9 - 4 - k * 2
        let end =
          muted
          ? start + 0.046
          : n.tech == "PM" ? start + min(0.11, duration) : max(start + 0.045, t + duration)
        notes.append(
          Self(
            start: start, end: end, string: n.string, pitch: min(127, max(0, pitch)),
            velocity: velocity, effect: n.tech))
      }
    }
    return notes.sorted { $0.start < $1.start }
  }
}

@MainActor final class TabAudio {
  private let engine = AVAudioEngine()
  private let room = AVAudioUnitReverb()
  private var voices = [AVAudioUnitSampler]()
  private var playing = [Int: GuitarVoice]()
  private var task: Task<Void, Never>?
  private var invalidated = false
  private var observer: NSObjectProtocol?

  func prepare(_ count: Int) throws {
    guard let url = Bundle.main.url(forResource: "guitar", withExtension: "sf2") else {
      throw CocoaError(.fileNoSuchFile)
    }
    if voices.isEmpty {
      engine.attach(room)
      room.loadFactoryPreset(.smallRoom)
      room.wetDryMix = 9
      engine.connect(engine.mainMixerNode, to: room, format: nil)
      engine.connect(room, to: engine.outputNode, format: nil)
      engine.mainMixerNode.outputVolume = 0.65
      observer = NotificationCenter.default.addObserver(
        forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
      ) { [weak self] _ in
        Task { @MainActor in self?.invalidated = true }
      }
    }
    if voices.count < count || invalidated {
      engine.stop()
      while voices.count < count {
        let sampler = AVAudioUnitSampler()
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
        voices.append(sampler)
      }
      invalidated = true
      for (i, sampler) in voices.enumerated() {
        try sampler.loadSoundBankInstrument(
          at: url, program: 0, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
        sampler.pan = Float(i) * 0.055 - 0.14
      }
      invalidated = false
    }
    if !engine.isRunning { try engine.start() }
  }

  func stop() {
    task?.cancel()
    task = nil
    for (s, n) in playing {
      voices[s - 1].stopNote(UInt8(n.pitch), onChannel: 0)
      voices[s - 1].globalTuning = 0
    }
    playing.removeAll()
  }
  private func sound(_ n: GuitarVoice) {
    let sampler = voices[n.string - 1]
    if let old = playing[n.string] {
      if n.effect == "tie" && old.pitch == n.pitch {
        playing[n.string] = n
        return
      }
      sampler.stopNote(UInt8(old.pitch), onChannel: 0)
    }
    sampler.globalTuning = 0
    sampler.startNote(UInt8(n.pitch), withVelocity: UInt8(clamping: n.velocity), onChannel: 0)
    playing[n.string] = n
  }

  func play(
    _ notes: [GuitarVoice], strings: Int, from: Double, to: Double, speed: Double,
    tick: @escaping (Double) -> Void = { _ in }, finish: @escaping () -> Void
  ) throws {
    stop()
    try prepare(strings)
    let origin = ProcessInfo.processInfo.systemUptime
    task = Task { [weak self] in
      var cursor = 0
      var last = -1.0
      while !Task.isCancelled, let self {
        let elapsed = ProcessInfo.processInfo.systemUptime - origin
        let now = from + elapsed * speed
        if now >= to || !engine.isRunning {
          stop()
          finish()
          return
        }
        while cursor < notes.count && notes[cursor].start <= now {
          let n = notes[cursor]
          cursor += 1
          if n.start >= from - 0.002 && n.end > now { sound(n) }
        }
        for (s, n) in playing {
          let sampler = voices[s - 1]
          if max(n.end, n.slideEnd) <= now {
            sampler.stopNote(UInt8(n.pitch), onChannel: 0)
            sampler.globalTuning = 0
            playing[s] = nil
          } else if n.slide != 0 {
            let length = min(0.12, (n.slideEnd - n.start) * 0.65)
            let x = min(1, max(0, 1 - (n.slideEnd - now) / length))
            sampler.globalTuning = Float(100 * Double(n.slide) * x * x * (3 - 2 * x))
          } else if n.effect == "b" || n.effect == "~" {
            let phase = (now - n.start) / (n.end - n.start)
            let bend = n.effect == "b" ? 100 * min(1, phase * 3) : 13 * sin((now - n.start) * 34)
            sampler.globalTuning = Float(bend)
          }
        }
        if elapsed - last >= 0.019 {
          tick(now)
          last = elapsed
        }
        try? await Task.sleep(nanoseconds: 3_000_000)
      }
    }
  }

  // Exercise the actual bundled instrument without sending sound to the speakers.
  func renderCheck() throws -> Float {
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
    try prepare(6)
    sound(GuitarVoice(start: 0, end: 1, string: 3, pitch: 55, velocity: 84, effect: ""))
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
    var peak: Float = 0
    for _ in 0..<6 {
      if try engine.renderOffline(4096, to: buffer) == .success {
        for i in 0..<Int(buffer.frameLength) {
          peak = max(peak, abs(buffer.floatChannelData![0][i]))
        }
      }
    }
    stop()
    engine.stop()
    return peak
  }
}

extension Studio {
  func switchSource(_ useTab: Bool) {
    switchSource(useTab, resumePlayback: true)
  }
  func switchSource(_ useTab: Bool, resumePlayback: Bool) {
    guard tabOnly != useTab else { return }
    let resume = resumePlayback && playing
    pause()
    if let id = lesson?.streamID {
      if useTab {
        stream?.stop()
        stream = nil
        if speed > 1 { speed = 1 }
      } else {
        connectStream(id)
      }
    }
    tabOnly = useTab
    seek(time)
    if resume { toggle() }
  }
  func playTab() {
    guard let d = lesson else { return }
    let notes = GuitarVoice.plan(d.events, tuning: d.tuning, capo: d.capo ?? 0, stamp: stamp)
    do {
      try instrument.play(
        notes, strings: d.tuning.count, from: time, to: loop ? b : d.duration, speed: speed,
        tick: { [weak self] now in self?.time = now }
      ) { [weak self] in
        guard let self, self.playing, self.tabOnly else { return }
        if self.loop {
          self.seek(self.a)
        } else {
          self.time = d.duration
          self.pause()
        }
      }
      soundError = nil
    } catch {
      pause()
      soundError = "Cannot play the guitar sound. Check the sound bank and audio output."
    }
  }
}
