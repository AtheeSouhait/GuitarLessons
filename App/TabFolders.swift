import SwiftUI

struct TabInventory: Decodable {
  var folders: [String] = []
  var count = 0
  var unreadable = 0
  var skipped = 0
}

@MainActor final class TabFolders: ObservableObject {
  static let shared = TabFolders()
  @Published private(set) var info = TabInventory()
  @Published private(set) var progress = ""
  @Published private(set) var error = ""
  @Published private(set) var revision = 0
  var busy: Bool { !progress.isEmpty }

  func load() {
    guard revision == 0, !busy else { return }
    run(["action": "tabStatus"])
  }

  func scan(_ folders: [String]) {
    guard !busy else { return }
    run(["action": "tabScan", "folders": folders])
  }

  private func run(_ request: [String: Any]) {
    error = ""
    progress = "Checking folders…"
    Task {
      defer { progress = "" }
      do {
        info = try await Worker.run(
          request, as: TabInventory.self, progress: { [weak self] in self?.progress = $0 })
        revision += 1
      } catch {
        self.error = error.localizedDescription
      }
    }
  }

  func add() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = true
    panel.prompt = "Add folders"
    panel.message = "Choose folders that contain Guitar Pro files. The app also checks subfolders."
    guard panel.runModal() == .OK else { return }
    scan(info.folders + panel.urls.map { $0.path })
  }
}

struct TabFolderSettings: View {
  @ObservedObject private var tabs = TabFolders.shared
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("Guitar Pro folders", systemImage: "folder").font(.headline)
        Spacer()
        if tabs.busy {
          ProgressView().controlSize(.small)
          Text(tabs.progress).font(.callout).foregroundStyle(Color.gold)
        } else if !tabs.info.folders.isEmpty {
          Text("\(tabs.info.count.formatted()) distinct tabs").foregroundStyle(Color.mint)
        }
      }
      Text(
        "Optional. The app searches these folders and their subfolders. The files stay on this Mac. Astra can receive a short musical summary of a matching track."
      )
      .font(.callout).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
      if !tabs.info.folders.isEmpty {
        ScrollView {
          VStack(spacing: 4) {
            ForEach(tabs.info.folders, id: \.self) { path in
              HStack {
                Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(
                  .middle
                ).help(path)
                Spacer()
                Button {
                  tabs.scan(tabs.info.folders.filter { $0 != path })
                } label: {
                  Image(systemName: "minus.circle")
                }.buttonStyle(.plain).help("Remove folder. Keep the original files.")
                  .accessibilityLabel("Remove \(path)")
              }.frame(height: 26)
            }
          }.padding(.horizontal, 8)
        }.frame(height: CGFloat(min(4, tabs.info.folders.count) * 30)).background(
          .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8)
        ).disabled(tabs.busy)
        if tabs.info.unreadable > 0 || tabs.info.skipped > 0 {
          Text(
            "\(tabs.info.unreadable) incomplete or unreadable tabs · \(tabs.info.skipped) skipped items"
          ).font(.callout).foregroundStyle(Color.gold)
        }
      }
      if !tabs.error.isEmpty {
        Text(tabs.error).foregroundStyle(Color.gold).fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Button("Add folders…") { tabs.add() }
        if !tabs.info.folders.isEmpty {
          Button("Rescan") { tabs.scan(tabs.info.folders) }
          Text("Rescan after you change files.").font(.callout).foregroundStyle(Color.dim)
        }
        if !tabs.error.isEmpty {
          Button("Clear index") { tabs.scan([]) }.help(
            "Forget all folders. Keep the original files.")
        }
      }.disabled(tabs.busy)
    }.onAppear { tabs.load() }
  }
}

struct FolderPanel: View {
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(alignment: .trailing, spacing: 16) {
      TabFolderSettings()
      Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
    }.padding(22).frame(width: 540).background(Color.bg)
  }
}
