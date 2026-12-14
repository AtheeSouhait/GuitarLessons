import SwiftUI

struct CommunityHint: View {
  @EnvironmentObject var queue: LessonQueue
  @ObservedObject var network: Community
  let link: String
  var body: some View {
    if let id = Community.video(link) {
      let n = network.items.filter { $0.video == id }.count
      Button {
        network.search(link)
        queue.page = .community
      } label: {
        Label(
          n > 0 ? "View community lessons (\(n)) · Free" : "Find a community lesson · Free",
          systemImage: "person.2")
      }.foregroundStyle(Color.mint).buttonStyle(.plain)
        .task(id: id + String(network.connected)) {
          if network.connected { network.search(link) }
        }
    }
  }
}

struct CommunityView: View {
  @EnvironmentObject var studio: Studio
  @EnvironmentObject var queue: LessonQueue
  @ObservedObject var network: Community
  @State private var publishedOnly = false
  @State private var publishing = false
  @State private var withdraw: PublicHead?
  @State private var block: PublicHead?
  @State private var report: PublicHead?
  @State private var level = "All levels"
  private var results: [PublicHead] {
    let video = Community.video(network.query)
    let words = network.query.split(whereSeparator: { $0.isWhitespace })
    return network.items.filter { h in
      if publishedOnly { return h.kind == "published" }
      if level != "All levels" && h.level != level { return false }
      if let video { return h.video == video }
      let all = [h.title, h.artist, h.technique, h.author, h.level].joined(separator: " ")
      return words.allSatisfy { all.localizedStandardContains(String($0)) }
    }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        Toggle(
          "Join the public network", isOn: Binding(get: { network.enabled }, set: network.enable)
        )
        .toggleStyle(.switch)
        Spacer()
        if network.enabled {
          Text(network.connected ? "\(network.peers) peers online" : "Connecting…").foregroundStyle(
            Color.mint)
          Button("Reconnect") {
            network.stop()
            network.start()
          }
        }
      }
      if !network.enabled {
        Group {
          Label("Find a lesson before you pay for analysis", systemImage: "person.2")
            .font(.title3.bold()).foregroundStyle(Color.gold)
          Text(
            "Search by YouTube link, song, artist or technique. Add a tab to your library and play it without the recording."
          )
          Text(
            "When you join, other computers can see your network address. Looking up a YouTube link can reveal the video. The app reconnects when you open it or wake this Mac."
          )
          Text(
            "Your library stays private. You choose what to publish. You can also give disk space to keep public lessons available when their authors go offline."
          )
        }.fixedSize(horizontal: false, vertical: true)
        Spacer()
      } else if network.connected {
        HStack {
          Picker(
            "Keep public copies",
            selection: Binding(get: { network.capacity }, set: network.setLimit)
          ) {
            Text("Off").tag(0)
            ForEach([50, 250, 500, 1000], id: \.self) { n in Text("\(n) MB").tag(n) }
          }.frame(width: 210)
          Text(
            ByteCountFormatter.string(fromByteCount: Int64(network.used), countStyle: .file)
              + " used"
          ).foregroundStyle(Color.dim)
          Spacer()
          if let d = studio.lesson {
            Button("Publish current lesson…") { publishing = true }.disabled(d.publicID != nil)
              .sheet(isPresented: $publishing) { PublishView(network: network, lesson: d).id(d.id) }
          }
        }
        Text(
          "Keeping copies shares them with others. Select Off to clear those copies. Your publications stay available while connected."
        ).font(.callout).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
        HStack {
          TextField(
            "Search or paste a YouTube link",
            text: Binding(get: { network.query }, set: network.search)
          )
          .textFieldStyle(.roundedBorder).disabled(publishedOnly)
          Picker("", selection: $level) {
            ForEach(["All levels", "Beginner", "Intermediate", "Advanced"], id: \.self) { Text($0) }
          }.labelsHidden().frame(width: 120).disabled(publishedOnly)
          Toggle("My publications", isOn: $publishedOnly)
          if !network.blocked.isEmpty {
            Menu("Blocked") {
              ForEach(network.blocked, id: \.self) { key in
                Button("Unblock " + String(key.prefix(12))) {
                  network.send(["action": "unblock", "key": key])
                  network.message = "Unblocked. Reconnect to see older offers."
                }
              }
            }.fixedSize()
          }
        }
        let matches = results
        if matches.isEmpty {
          Spacer()
          Text(
            publishedOnly
              ? "You have no publications."
              : "No matching lessons yet. Results update as peers connect."
          ).frame(maxWidth: .infinity).foregroundStyle(Color.dim)
          Spacer()
        } else {
          ScrollView {
            LazyVStack(spacing: 10) {
              ForEach(matches) { h in
                HStack {
                  VStack(alignment: .leading, spacing: 5) {
                    Text(h.title).font(.headline).lineLimit(1).help(h.title)
                    Text(h.artist + " · " + h.technique + " · " + h.level).foregroundStyle(
                      Color.gold
                    ).lineLimit(1)
                    Text(
                      h.byline + " · " + clockText(h.duration)
                        + (h.kind == "cache" ? " · Cached" : "")
                    ).font(.caption).lineLimit(1)
                    Text("https://youtu.be/" + h.video).textSelection(.enabled).font(.caption)
                      .foregroundStyle(Color.dim)
                  }
                  Spacer()
                  if h.kind == "published" {
                    Button("Stop sharing") { withdraw = h }
                  } else {
                    Menu {
                      Button("Report lesson…") { report = h }
                      Button("Block author…", role: .destructive) { block = h }
                    } label: { Image(systemName: "ellipsis.circle") }
                      .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Lesson options")
                    Button("Add to library") { network.get(h) }.disabled(!network.pending.isEmpty)
                  }
                }.padding(12).plate()
              }
            }
          }
        }
      }
      if !network.message.isEmpty {
        HStack {
          Text(network.message).foregroundStyle(Color.gold)
          Spacer()
          if let lesson = network.imported {
            Button("Open") {
              guard studio.panel == nil else {
                network.message = "Close the player dialog first."
                return
              }
              studio.open(studio.library.first { $0.id == lesson.id } ?? lesson)
              network.imported = nil
              queue.hide()
            }
          }
        }
      }
    }
    .sheet(item: $report) { item in
      VStack(alignment: .leading, spacing: 14) {
        Text("Report a lesson").font(.title2.bold())
        Text("Copy the public identifiers below. Email them with a description to support@guitar-lessons.studio. Only use GitHub for public software issues. Do not include personal information or the original recording.")
          .fixedSize(horizontal: false, vertical: true)
        let details = "Edition " + item.id + "\nAuthor key " + item.key
        Text(details).textSelection(.enabled).font(.system(.caption, design: .monospaced))
        HStack {
          Button("Copy identifiers") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(details, forType: .string)
          }
          Link("Public issues", destination: URL(string: "https://github.com/eranshir/GuitarLessons/issues")!)
          Spacer()
          Button("Done") { report = nil }.keyboardShortcut(.defaultAction)
        }
      }.padding(24).frame(width: 560)
    }
    .alert("Block this author?", isPresented: Binding(get: { block != nil },
      set: { if !$0 { block = nil } }), presenting: block) { item in
      Button("Block", role: .destructive) {
        network.pending = ""
        network.send(["action": "block", "key": item.key])
      }
      Button("Cancel", role: .cancel) {}
    } message: { item in
      Text("Hide lessons signed by " + item.byline + " and remove their volunteer copies on this Mac. Lessons you saved in your library stay there.")
    }
    .alert(
      "Stop sharing this publication?",
      isPresented: Binding(get: { withdraw != nil }, set: { if !$0 { withdraw = nil } }),
      presenting: withdraw
    ) { item in
      Button("Stop sharing", role: .destructive) {
        network.send(["action": "withdraw", "id": item.id])
      }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("This removes the publication from this Mac. Other people can still share their copies.")
    }
  }
}

private struct PublishView: View {
  @ObservedObject var network: Community
  let lesson: Lesson
  @Environment(\.dismiss) var dismiss
  @State private var link = ""
  @State private var author = ""
  @State private var technique = ""
  @State private var level = "Intermediate"
  @State private var consent = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Publish a lesson").font(.title.bold())
      Text(lesson.title + " · " + lesson.artist).foregroundStyle(Color.gold)
      TextField("YouTube link to this exact recording", text: $link)
      HStack {
        TextField("Public name or alias", text: $author)
        Picker("Level", selection: $level) {
          ForEach(["Beginner", "Intermediate", "Advanced"], id: \.self) { Text($0) }
        }.frame(width: 180)
      }
      TextField("Technique or arrangement", text: $technique)
      Text(
        "This includes the tab, tuning, timing, sections and all practice notes. Check these notes for private text. The recording, file paths, OpenAI key and costs stay on this Mac."
      ).fixedSize(horizontal: false, vertical: true)
      ScrollView {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(lesson.tips.indices, id: \.self) { i in
            let tip = lesson.tips[i]
            Text(tip.headline + " · " + tip.body).font(.callout)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.padding(10).frame(height: 110).plate()
      Text(
        "A public signature links your publications. Anyone can keep and share copies, even if you stop sharing."
      ).foregroundStyle(Color.gold).fixedSize(horizontal: false, vertical: true)
      Toggle("I have permission to publish this lesson for everyone.", isOn: $consent)
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Publish publicly") {
          if let video = Community.video(link) {
            network.publish(
              lesson, video: video, author: author, level: level, technique: technique)
            dismiss()
          }
        }.disabled(
          !network.connected || !consent || Community.video(link) == nil
            || author.trimmingCharacters(in: .whitespaces).isEmpty || technique.isEmpty)
      }
    }.textFieldStyle(.roundedBorder).padding(22).frame(width: 540).onAppear {
      link = lesson.recordingLink
      technique = lesson.detailed ? "Both hands" : lesson.mode
    }
  }
}
