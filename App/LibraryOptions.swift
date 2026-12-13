import SwiftUI

struct LibraryChoice {
  let id: String
  let track: Int
  let label: String
}

private struct CatalogSong: Decodable, Identifiable {
  struct Track: Decodable {
    let index: Int
    let name: String
    let usable: Bool
  }
  let id, title, artist, version: String
  let tracks: [Track]
}

struct LibraryOptions: View {
  @Binding var enabled: Bool
  @Binding var web: Bool
  @Binding var choice: LibraryChoice?
  let initialQuery: String
  @State private var browsing = false
  @ObservedObject private var tabs = TabFolders.shared
  @State private var folders = false

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Toggle("Use local tabs", isOn: $enabled)
        if tabs.info.count > 0 {
          Text(tabs.info.count.formatted()).foregroundStyle(Color.dim)
        }
        Spacer()
        Button("Folders…") { folders = true }
        if tabs.info.count > 0 {
          Button("Choose a version…") { browsing = true }
            .disabled(!enabled || tabs.busy)
        }
      }
      if enabled {
        if tabs.busy {
          Text(tabs.progress).foregroundStyle(Color.gold)
        } else if !tabs.error.isEmpty {
          Text(tabs.error).foregroundStyle(Color.gold)
        } else if let choice {
          HStack {
            Label(choice.label, systemImage: "checkmark.circle.fill").foregroundStyle(Color.mint)
              .lineLimit(2)
            Spacer()
            Button("Use automatic match") { self.choice = nil }
          }
        } else {
          Text(
            tabs.info.count == 0
              ? "Add Guitar Pro folders to use your own tabs. You can also create a lesson without tabs."
              : "The app matches the artist and song on this Mac. Astra gets a short summary of the selected guitar part."
          )
          .foregroundStyle(Color.dim)
        }
      }
      if !enabled || choice == nil {
        Toggle(
          enabled ? "Search the web if no tab matches" : "Search the web for tab hints", isOn: $web)
        if web {
          Text(
            "A web search uses the title and artist. Up to two searches cost $0.01 each, plus tokens."
          )
          .foregroundStyle(Color.dim)
        }
      }
    }.font(.callout).fixedSize(horizontal: false, vertical: true)
      .padding(12).background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
      .onAppear { tabs.load() }
      .onChange(of: tabs.revision) { _, _ in choice = nil }
      .sheet(isPresented: $folders) { FolderPanel() }
      .sheet(isPresented: $browsing) { VersionPicker(choice: $choice, query: initialQuery) }
  }
}

private struct VersionPicker: View {
  @Binding var choice: LibraryChoice?
  @State var query: String
  @Environment(\.dismiss) private var dismiss
  @State private var results = [CatalogSong]()
  @State private var selected: String?
  @State private var message = ""
  @State private var searching = false
  @FocusState private var focused: Bool
  private var song: CatalogSong? { results.first { $0.id == selected } }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("Local tabs", systemImage: "music.note.list").font(.title2.bold()).foregroundStyle(
          Color.gold)
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      TextField("Search by song or artist", text: $query).textFieldStyle(.roundedBorder)
        .controlSize(.large).focused($focused)
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 8) {
          Text("Versions").bold()
          if searching { ProgressView().controlSize(.small) }
          if !message.isEmpty { Text(message).foregroundStyle(Color.dim) }
          ScrollView {
            LazyVStack(spacing: 5) {
              ForEach(results) { row in
                Button {
                  selected = row.id
                } label: {
                  VStack(alignment: .leading, spacing: 4) {
                    Text([row.artist, row.title].filter { !$0.isEmpty }.joined(separator: " · "))
                      .font(.headline).lineLimit(2)
                    Text(row.version).font(.caption).foregroundStyle(Color.dim).lineLimit(3)
                  }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                      selected == row.id ? Color.gold.opacity(0.17) : Color.white.opacity(0.045),
                      in: RoundedRectangle(cornerRadius: 9)
                    )
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
        Divider()
        VStack(alignment: .leading, spacing: 8) {
          if let song {
            Text("\(song.tracks.count) tracks").bold()
            if song.tracks.isEmpty {
              Text("This file is in the library. The app could not read its tracks.")
                .foregroundStyle(Color.gold)
            } else {
              Text("Select a six-string guitar part for Astra.").foregroundStyle(Color.dim)
              ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                  ForEach(song.tracks, id: \.index) { track in
                    Button {
                      choice = LibraryChoice(
                        id: song.id, track: track.index, label: song.version + " · " + track.name)
                      dismiss()
                    } label: {
                      HStack {
                        Text(track.name).multilineTextAlignment(.leading)
                        Spacer()
                        if track.usable { Image(systemName: "arrow.right.circle.fill") }
                      }.padding(10).foregroundStyle(track.usable ? Color.mint : Color.dim)
                        .background(
                          Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9)
                        ).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!track.usable)
                  }
                }
              }
            }
          } else {
            Text("Choose a version to see all tracks.").foregroundStyle(Color.dim)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: 335)
      Text("Search stays on this Mac. Astra receives only musical hints from the selected track.")
        .font(.callout).foregroundStyle(Color.dim)
    }.padding(22).frame(width: 640).background(Color.bg)
      .onAppear { focused = true }
      .task(id: query) {
        results = []
        selected = nil
        message = ""
        searching = false
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
          message = "Enter a song or artist to search."
          return
        }
        do {
          try await Task.sleep(for: .milliseconds(250))
          searching = true
          let rows = try await Worker.run(
            ["action": "tabSearch", "query": String(text.prefix(400))], as: [CatalogSong].self)
          try Task.checkCancellation()
          results = rows
          selected = rows.first?.id
          if rows.isEmpty {
            message = "No matching tabs. Try a shorter title."
          } else if rows.count == 120 {
            message = "First 120 results. Type more to narrow the list."
          }
        } catch {
          guard !Task.isCancelled else { return }
          message = "Check your folders in Settings and rescan."
        }
        searching = false
      }
  }
}
