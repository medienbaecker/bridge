import SwiftUI

struct PagesView: View {
    let library: Library
    @AppStorage("scope") private var scopeID = "waiting"
    @State private var query = ""
    @State private var opened: [Entry] = []
    @State private var choosing = false
    @Environment(\.scenePhase) private var phase

    private var scope: Scope? { library.scopes.first { $0.id == scopeID } ?? library.scopes.first }

    private var shown: [Entry] {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return library.pages(in: scope) }
        return library.pages(in: library.scopes.first { $0.id == "all" }).filter { $0.title.localizedStandardContains(words) || $0.project.localizedStandardContains(words) }
    }

    var body: some View {
        NavigationStack(path: $opened) {
            List {
                ForEach(shown) { entry in
                    NavigationLink(value: entry) { Row(entry: entry, project: query.isEmpty && scope?.isProject == true ? nil : entry.project) }
                        .navigationLinkIndicatorVisibility(.hidden)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(entry.crossed ? "Uncross" : "Cross off") { withAnimation { library.cross(entry) } }
                                .tint(Color(uiColor: .systemGray))
                            Button("Remove", role: .destructive) { withAnimation { library.remove(entry) } }
                        }
                }
            }
            .listStyle(.plain)
            .overlay { empty }
            .opacity(library.reach == .asleep || library.reach == .closed ? 0.3 : 1)
            .blur(radius: library.reach == .asleep || library.reach == .closed ? 2 : 0)
            .allowsHitTesting(library.reach != .asleep && library.reach != .closed)
            .overlay { unreachable }
            .refreshable { await library.load() }
            .navigationTitle(query.isEmpty ? scope?.name ?? "" : "All")
            .searchable(text: $query, prompt: "Page or project")
            .toolbar {
                ToolbarItem(placement: .bottomBar) { scopes }
                ToolbarSpacer(.fixed, placement: .bottomBar)
                DefaultToolbarItem(kind: .search, placement: .bottomBar)
            }
            .overlay(alignment: .bottom) { undo }
            .navigationDestination(for: Entry.self) { entry in
                if let url = library.url(of: entry) { PageView(url: url, server: library.server, title: entry.title) }
            }
        }
        .task { await library.listen() }
        .onChange(of: phase) { if phase == .active { Task { await library.load() } } }
    }

    private var scopes: some View {
        Button("Lists", systemImage: "sidebar.left") { choosing = true }
            .sheet(isPresented: $choosing) {
                Lists(scopes: library.scopes, selection: $scopeID)
                    .presentationDetents([.medium, .large])
            }
            .onChange(of: scopeID) { query = "" }
    }

    @ViewBuilder private var empty: some View {
        if library.reach != .loading && shown.isEmpty {
            if query.isEmpty { ContentUnavailableView("Nothing here.", systemImage: "tray") } else { ContentUnavailableView.search(text: query) }
        }
    }

    @ViewBuilder private var unreachable: some View {
        switch library.reach {
        case .asleep: ContentUnavailableView("The Mac is asleep", systemImage: "moon", description: Text("Pages come back when it wakes."))
        case .closed: ContentUnavailableView("Bridge isn’t open on the Mac", systemImage: "moon", description: Text("Pages come back when it opens."))
        default: EmptyView()
        }
    }

    @ViewBuilder private var undo: some View {
        if let undo = library.undo {
            HStack(spacing: 16) {
                Text(undo.label)
                Button("Undo") { withAnimation { library.revert() } }.bold()
            }
            .padding(.leading, 20)
            .padding(.trailing, 16)
            .frame(height: 48)
            .glassEffect()
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: undo) {
                try? await Task.sleep(for: .seconds(5))
                withAnimation { if library.undo == undo { library.undo = nil } }
            }
        }
    }

    static func symbol(_ icon: String) -> String {
        ["waiting": "tray", "all": "tray.2", "earlier": "clock", "folder": "folder", "doc": "doc"][icon] ?? "folder"
    }
}

struct Lists: View {
    let scopes: [Scope]
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section { ForEach(scopes.filter { !$0.isProject }, content: row) }
                Section("Projects") { ForEach(scopes.filter(\.isProject), content: row) }
            }
            .navigationTitle("Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(role: .close) { dismiss() } }
        }
    }

    private func row(_ scope: Scope) -> some View {
        Button {
            selection = scope.id
            dismiss()
        } label: {
            HStack {
                Label { Text(scope.name).foregroundStyle(Color.primary) } icon: { Image(systemName: PagesView.symbol(scope.icon)) }
                Spacer()
                if scope.count > 0 { Text(scope.count, format: .number).foregroundStyle(Color.secondary).monospacedDigit() }
                if scope.id == selection { Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold) }
            }
        }
        .accessibilityAddTraits(scope.id == selection ? .isSelected : [])
    }
}

struct Row: View {
    let entry: Entry
    let project: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(entry.title)
                    .strikethrough(entry.crossed)
                    .foregroundStyle(entry.crossed ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if entry.state == "unread" { Circle().fill(Self.colour(entry.agent)).frame(width: 8, height: 8) }
                Text(Self.ago(entry.presented))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            if let project {
                Text(project)
                    .font(.subheadline)
                    .foregroundStyle(entry.crossed ? .tertiary : .secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(["unread": "unread", "sent": "sent"][entry.state] ?? "")
    }

    static let agents: [(light: UInt32, dark: UInt32)] = [
        (0xff2d55, 0xff375f), (0x34c759, 0x30d158), (0xaf52de, 0xbf5af2), (0x30b0c7, 0x40c8e0),
        (0xff3b30, 0xff453a), (0x5856d6, 0x5e5ce6), (0x00c7be, 0x63e6e2), (0xa2845e, 0xac8e68),
    ]

    static func colour(_ agent: Int) -> Color {
        guard agents.indices.contains(agent - 1) else { return .accentColor }
        let pair = agents[agent - 1]
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: pair.dark) : UIColor(hex: pair.light) })
    }

    static func ago(_ date: Date, from now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}
