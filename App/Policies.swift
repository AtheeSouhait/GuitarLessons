import SwiftUI

// Read the same documents as the website without a connection or a tracking request.
struct PolicyPanel: View {
  enum Page: String, CaseIterable {
    case privacy, terms, community
    var title: String {
      switch self {
      case .privacy: "Privacy policy"
      case .terms: "Terms of service"
      case .community: "Community"
      }
    }

    var sections: [String] {
      guard let source = Bundle.main.url(forResource: rawValue, withExtension: "md"),
        let text = try? String(contentsOf: source, encoding: .utf8)
      else { return ["This copy is incomplete. Reinstall Guitar Lessons to restore the documents."] }
      return text.components(separatedBy: "\n\n").map {
        $0.trimmingCharacters(in: .whitespacesAndNewlines)
      }.filter { !$0.isEmpty }
    }
  }

  @State private var page = Page.privacy
  @Environment(\.dismiss) private var dismiss
  private let base = URL(string: "https://guitar-lessons.studio/")!

  var body: some View {
    VStack(spacing: 0) {
      Picker("Document", selection: $page) {
        ForEach(Page.allCases, id: \.self) { Text($0.title).tag($0) }
      }.labelsHidden().pickerStyle(.segmented).padding(18)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          ForEach(page.sections, id: \.self) { line in
            if line.hasPrefix("# ") {
              Text(String(line.dropFirst(2))).font(.title.bold()).accessibilityAddTraits(.isHeader)
            } else if line.hasPrefix("## ") {
              Text(String(line.dropFirst(3))).font(.title3.bold()).padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            } else {
              Text((try? AttributedString(markdown: line, baseURL: base)) ?? AttributedString(line))
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
          }
        }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(26)
      }.id(page)
      Divider()
      HStack {
        Text("Included with this version of Guitar Lessons").font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }.padding(16)
    }.frame(minWidth: 530, idealWidth: 640, minHeight: 420, idealHeight: 580)
      .environment(\.openURL, OpenURLAction { url in
        if url.host == base.host, let target = Page(rawValue: url.lastPathComponent) {
          page = target
          return .handled
        }
        return url.scheme == "https" ? .systemAction : .discarded
      })
  }
}
