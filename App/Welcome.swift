import SwiftUI

enum FirstLight {
  static let id = "a8359148-f7ae-4785-ae41-cab3675e9d99"
  static let beat = 0.375
  static let lesson: Lesson = {
    // An original eight-bar fingerpicking exercise in A minor, 80 bpm.
    let shapes: [(String, [Int], [Int], Int, String)] = [
      (
        "Am", [0, 1, 2, 2, 0, 0], [0, 1, 3, 2, 0, 0], 5,
        "Rest your thumb on string 5. Pick the next three strings with your index, middle and ring fingers."
      ),
      (
        "C", [0, 1, 0, 2, 3, 0], [0, 1, 0, 2, 3, 0], 5,
        "Keep your index on string 2. Move your ring finger to fret 3 on string 5."
      ),
      (
        "G", [3, 0, 0, 0, 2, 3], [4, 0, 0, 0, 1, 2], 6,
        "Move your thumb to string 6 for the bass. Keep the high G ringing."
      ),
      (
        "Em", [0, 0, 0, 2, 2, 0], [0, 0, 0, 3, 2, 0], 6,
        "Let the top three strings ring. Return your thumb to string 4 halfway through the bar."
      ),
      (
        "Am", [0, 1, 2, 2, 0, 0], [0, 1, 3, 2, 0, 0], 5,
        "Keep the bass steady as the melody moves down from string 1."
      ),
      (
        "C", [0, 1, 0, 2, 3, 0], [0, 1, 0, 2, 3, 0], 5,
        "Hold the C shape through the bar. Keep each note clear."
      ),
      (
        "Em", [0, 0, 0, 2, 2, 0], [0, 0, 0, 3, 2, 0], 6,
        "Release your index and let the open treble strings ring."
      ),
      (
        "Am", [0, 1, 2, 2, 0, 0], [0, 1, 3, 2, 0, 0], 5,
        "Finish softly on A minor. Let the final notes fade together."
      ),
    ]
    var hits = [Event]()
    var cues = [Tip]()
    for (bar, shape) in shapes.enumerated() {
      let (name, frets, fingers, bass, cue) = shape
      let pattern = bar < 4 ? [bass, 3, 2, 1, 4, 2, 3, 2] : [bass, 1, 2, 3, 4, 3, 2, 1]
      cues.append(
        Tip(
          time: Double(bar) * 8 * beat,
          headline: bar == 0 ? "Start with your thumb" : "Move to " + name, body: cue, chord: name))
      for (step, string) in pattern.enumerated() {
        let note = Note(
          string: string, fret: frets[string - 1], tech: "", finger: fingers[string - 1],
          pick: ["a", "m", "i", "p", "p", "p"][string - 1])
        hits.append(
          Event(
            time: Double(bar * 8 + step) * beat,
            duration: bar == 7 ? 1.1 : min(1.1, Double(8 - step) * beat),
            notes: [note], bar: bar + 1, chord: name, attack: "pluck", evidence: "exercise"))
      }
    }
    var d = Lesson(
      id: id, title: "First Light", artist: "Guitar Lessons",
      source: "Original fingerpicking study · A minor · 80 bpm", mode: "Practice study", media: "",
      video: false, duration: 25, tuning: ["E", "B", "G", "D", "A", "E"],
      wave: hits.flatMap { [$0.notes[0].string > 3 ? 0.95 : 0.61, 0.38, 0.26, 0.14] }, events: hits,
      sections: [
        SectionMark(time: 0, name: "Picking pattern"), SectionMark(time: 12, name: "Variation"),
      ], tips: cues)
    d.usage = LessonUsage()
    return d
  }()
}

extension Studio {
  func showWelcome() {
    pause()
    queue.hide()
    welcoming = true
  }

  func finishWelcome() {
    instrument.stop()
    UserDefaults.standard.set(true, forKey: "didFinishWelcome")
    welcoming = false
  }

  func startStudy() throws {
    let study = FirstLight.lesson
    if !library.contains(where: { $0.id == study.id }) {
      try study.write()
      reload()
    }
    finishWelcome()
    open(study)
    setSpeed(1)
    seek(0)
  }
}

struct Welcome: View {
  @EnvironmentObject var st: Studio
  @Environment(\.accessibilityReduceMotion) private var reduced
  @StateObject private var key = KeyEntry()
  @State private var page = 0
  @State private var current: Int?
  @State private var error = ""
  @State private var confirmSkip = false
  @State private var skipTour = false
  @FocusState private var focused: Bool
  private var activeString: Int? {
    current.flatMap { FirstLight.lesson.events[$0].notes.first?.string }
  }

  var body: some View {
    GeometryReader { box in
      let inset = min(120, max(54, box.size.width * 0.075))
      let column = min(475, max(410, box.size.width * 0.415))
      ZStack(alignment: .leading) {
        Color(rgb: 0x101619)
        WelcomeArt(string: activeString, beat: current ?? -1)
          .frame(width: box.size.width * 0.59, height: box.size.height)
          .frame(maxWidth: .infinity, alignment: .trailing)
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(
              width: 48, height: 48)
            Text("Guitar Lessons").font(.system(size: 19, weight: .semibold)).tracking(-0.4)
            Spacer()
            Button {
              skip(true)
            } label: {
              HStack(spacing: 8) {
                Text(st.lesson == nil ? "Skip intro" : "Go to player")
                Image(systemName: "arrow.up.right")
              }.font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).frame(height: 35)
                .background(.black.opacity(0.72), in: Capsule()).overlay(
                  Capsule().stroke(.white.opacity(0.25))
                )
                .contentShape(Capsule())
            }.buttonStyle(.plain)
          }.padding(.leading, inset - 6).padding(.trailing, 40)
          Spacer(minLength: 18)
          VStack(alignment: .leading, spacing: 0) {
            Group {
              switch page {
              case 0: introduction
              case 1: setup
              default: destinations
              }
            }.id(page).transition(reduced ? .identity : .opacity.combined(with: .offset(y: 7)))
            if !error.isEmpty {
              Text(error).font(.callout).foregroundStyle(Color.gold).padding(.top, 10)
            }
          }.frame(width: column, alignment: .leading).padding(.leading, inset)
          Spacer(minLength: 18)
          HStack(spacing: 12) {
            if page > 0 {
              Button {
                move(page - 1)
              } label: {
                Label("Back", systemImage: "arrow.left").font(.system(size: 14, weight: .medium))
              }.buttonStyle(.plain)
              Divider().frame(height: 16)
            }
            HStack(spacing: 6) {
              ForEach(0..<3, id: \.self) { i in
                Capsule().fill(page == i ? Color.gold : .white.opacity(0.23))
                  .frame(width: page == i ? 32 : 12, height: 5)
              }
            }.accessibilityElement().accessibilityLabel("Step \(page+1) of 3")
            Text(["Welcome", "OpenAI setup", "Start playing"][page])
              .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.dim)
          }.frame(height: 24).padding(.leading, inset)
        }.padding(.top, 32).padding(.bottom, 40)
      }.foregroundStyle(Color.ink)
    }.onDisappear {
      stop()
      key.reset()
    }
    .alert("Discard the key you entered?", isPresented: $confirmSkip) {
      Button("Keep editing", role: .cancel) {}
      Button("Discard", role: .destructive) {
        key.reset()
        if skipTour { st.finishWelcome() } else { move(2) }
      }
    } message: {
      Text("You can add a key later in Settings.")
    }
  }

  func heading(_ first: String, _ second: String, size: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: -3) {
      Text(first)
      Text(second).italic().foregroundStyle(Color.gold)
    }.font(.system(size: size, weight: .medium, design: .serif)).tracking(-1.6).lineLimit(1)
      .minimumScaleFactor(0.72).accessibilityElement(children: .combine)
  }
  func paragraph(_ text: String) -> some View {
    Text(text).font(.system(size: 17)).lineSpacing(4).foregroundStyle(Color(rgb: 0xc5cace))
      .fixedSize(horizontal: false, vertical: true)
  }

  var introduction: some View {
    VStack(alignment: .leading, spacing: 23) {
      heading("Play the songs", "you love.", size: 64)
      paragraph(
        "Follow the tab, see where to put your fingers and slow down tricky passages. Start with a few notes."
      )
      HStack(spacing: 16) {
        Button {
          listen()
        } label: {
          Image(systemName: current == nil ? "play.fill" : "stop.fill").font(.system(size: 18))
            .frame(width: 48, height: 48).foregroundStyle(Color.mint).background(
              Color.mint.opacity(0.11), in: Circle()
            )
            .overlay(Circle().stroke(Color.mint.opacity(0.45))).contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(
          current == nil ? "Play First Light" : "Stop preview")
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text("First Light").font(.system(size: 15, weight: .semibold))
            Spacer()
            Text(current == nil ? "Click a note to hear it" : "A minor  ·  80 bpm").font(
              .system(size: 12)
            ).foregroundStyle(Color.dim)
          }
          WelcomeTab(current: current) { listen($0) }
        }
      }.padding(18).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12)))
      Button {
        move(1)
      } label: {
        Label("Get started", systemImage: "arrow.right")
      }
      .buttonStyle(WelcomeButton()).keyboardShortcut(.defaultAction)
    }
  }

  var setup: some View {
    VStack(alignment: .leading, spacing: 18) {
      heading("Learn with", "Astra.", size: 52)
      paragraph(
        "Astra listens to your recording and makes a timed tab with fingering, picking and strumming tips."
      )
      if key.saved {
        Label("OpenAI key saved in Keychain", systemImage: "checkmark.circle.fill")
          .font(.headline).foregroundStyle(Color.mint)
        Text("Guitar Lessons will use your saved key. You can change it in Settings.").font(
          .system(size: 15)
        ).foregroundStyle(Color.dim)
      } else {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text("OpenAI API key").font(.headline)
            Text("Optional").font(.callout).foregroundStyle(Color.dim)
            Spacer()
            Link(destination: KeyEntry.managementURL) {
              Label("Get a key", systemImage: "arrow.up.right").foregroundStyle(Color.mint)
            }
          }
          HStack {
            Image(systemName: "key").foregroundStyle(Color.dim)
            SecureField("Paste your key", text: $key.draft).textFieldStyle(.plain).font(
              .system(size: 16)
            )
            .focused($focused).onSubmit { if !key.empty { save() } }
          }.padding(.horizontal, 15).frame(height: 48).background(
            .black.opacity(0.24), in: RoundedRectangle(cornerRadius: 10)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 10).stroke(focused ? Color.gold : .white.opacity(0.27)))
          Label("Save your key in macOS Keychain on this Mac.", systemImage: "lock.fill").font(
            .callout
          ).foregroundStyle(Color.dim)
          if !key.message.isEmpty { Text(key.message).foregroundStyle(Color.gold).font(.callout) }
        }
      }
      Text(
        "For a full lesson, the app sends the full audio and selected video frames to OpenAI. OpenAI bills API use separately from ChatGPT. Setup is free."
      )
      .font(.system(size: 14)).lineSpacing(3).foregroundStyle(Color(rgb: 0xb7bfc3)).fixedSize(
        horizontal: false, vertical: true)
      HStack(spacing: 20) {
        Button {
          save()
        } label: {
          Label(key.saved ? "Continue" : "Save & continue", systemImage: "arrow.right")
        }.buttonStyle(WelcomeButton()).disabled(!key.ready)
        if !key.saved {
          Button("Continue without a key") { skip(false) }
            .buttonStyle(.plain).foregroundStyle(Color.ink).font(.system(size: 14, weight: .medium))
        }
      }
      if !key.saved {
        Text("You can play and edit tabs locally. Add a key later in Settings.").font(.callout)
          .foregroundStyle(Color.dim)
      }
    }
  }

  var destinations: some View {
    VStack(alignment: .leading, spacing: 16) {
      heading("Where will", "you start?", size: 52)
      if key.saved {
        Label("Key saved in macOS Keychain", systemImage: "checkmark.circle.fill").foregroundStyle(
          Color.mint)
      } else {
        Text("You can use these options without an OpenAI key.").foregroundStyle(Color.dim)
      }
      destination(
        "New lesson",
        key.saved
          ? "Paste a YouTube link or choose a file." : "Estimate chords or notes on this Mac.",
        "plus", .gold
      ) {
        st.finishWelcome()
        st.queue.show(.add)
      }
      destination("Play First Light", "Try the full fingerpicking study offline.", "guitars", .mint)
      {
        do { try st.startStudy() } catch { self.error = error.localizedDescription }
      }
      destination(
        "Explore Community", "Find shared lessons on the optional network.", "person.2",
        Color(rgb: 0xabc6fd)
      ) {
        st.finishWelcome()
        st.queue.show(.community)
      }
    }
  }

  func destination(
    _ name: String, _ subtitle: String, _ symbol: String, _ color: Color,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 16) {
        Image(systemName: symbol).frame(width: 40, height: 40).font(
          .system(size: 19, weight: .medium)
        ).foregroundStyle(color)
          .background(color.opacity(0.1), in: Circle())
        VStack(alignment: .leading, spacing: 4) {
          Text(name).font(.system(size: 17, weight: .semibold))
          Text(subtitle).font(.system(size: 14)).foregroundStyle(Color(rgb: 0xc1c6c9)).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundStyle(Color.dim)
      }.padding(16).contentShape(Rectangle())
    }.buttonStyle(WelcomeRow())
  }

  func stop() {
    st.instrument.stop()
    current = nil
  }
  func move(_ target: Int) {
    stop()
    focused = false
    error = ""
    withAnimation(reduced ? nil : .easeInOut(duration: 0.20)) { page = target }
  }
  func skip(_ tour: Bool) {
    if !key.empty {
      skipTour = tour
      confirmSkip = true
      return
    }
    if tour { st.finishWelcome() } else { move(2) }
  }
  func save() {
    if !key.saved { key.save() }
    if key.saved { move(2) }
  }
  func listen(_ index: Int? = nil) {
    let playing = current != nil
    stop()
    if playing && index == nil { return }
    error = ""
    let d = FirstLight.lesson
    let first = index ?? 0
    let last = index.map { $0 + 1 } ?? 8
    let plan = GuitarVoice.plan(
      Array(d.events[first..<last]), tuning: d.tuning, capo: 0, stamp: { $0 })
    do {
      try st.instrument.play(
        plan, strings: 6, from: d.events[first].time, to: d.events[last - 1].time + 0.85, speed: 1,
        tick: { time in
          let i = min(last - 1, d.index(time))
          if current != i { current = i }
        }, finish: { current = nil })
    } catch {
      self.error = "Cannot open the guitar sound. Check the audio output on this Mac."
    }
  }
}

private struct WelcomeTab: View {
  let current: Int?
  let play: (Int) -> Void
  var body: some View {
    GeometryReader { box in
      let strings = ["e", "B", "G", "D", "A", "E"]
      let gap = (box.size.height - 14) / 5
      let column = (box.size.width - 24) / 8
      ZStack(alignment: .topLeading) {
        ForEach(0..<6, id: \.self) { i in
          Text(strings[i]).font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.dim)
            .position(x: 4, y: 7 + gap * Double(i))
          Rectangle().fill(.white.opacity(0.23)).frame(width: box.size.width - 19, height: 0.7)
            .position(x: (box.size.width + 19) / 2, y: 7 + gap * Double(i))
        }
        ForEach(0..<8, id: \.self) { i in
          let note = FirstLight.lesson.events[i].notes[0]
          let selected = current == i
          Button {
            play(i)
          } label: {
            Text("\(note.fret)").font(.system(size: 13, weight: .bold, design: .monospaced))
              .foregroundStyle(selected ? Color.bg : Color.ink).frame(width: 20, height: 20)
              .background(selected ? Color.gold : Color(rgb: 0x202629), in: Circle())
              .frame(width: column, height: 26).contentShape(Rectangle())
          }.buttonStyle(.plain).position(
            x: 22 + (Double(i) + 0.5) * column, y: 7 + Double(note.string - 1) * gap
          )
          .accessibilityLabel("Note \(i+1), string \(note.string), fret \(note.fret)")
        }
      }
    }.frame(height: 81)
  }
}

private struct WelcomeButton: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.labelStyle(WelcomeActionLabel()).font(.system(size: 16, weight: .semibold))
      .padding(.horizontal, 22).frame(height: 48).foregroundStyle(Color.bg)
      .background(
        Color.gold.opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.44),
        in: RoundedRectangle(cornerRadius: 12)
      )
      .contentShape(Rectangle())
  }
}
private struct WelcomeActionLabel: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 18) {
      configuration.title
      configuration.icon
    }
  }
}
private struct WelcomeRow: ButtonStyle {
  @State private var hover = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.background(
      .white.opacity(configuration.isPressed ? 0.14 : (hover ? 0.1 : 0.045)),
      in: RoundedRectangle(cornerRadius: 15)
    )
    .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(hover ? 0.32 : 0.11)))
    .onHover { hover = $0 }
  }
}
