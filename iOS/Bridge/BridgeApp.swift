import SwiftUI

@main
struct BridgeApp: App {
    @AppStorage("server") private var server = ""

    var body: some Scene {
        WindowGroup {
            if let url = URL(string: server), url.host() != nil {
                PagesView(library: Library(server: url)).id(server)
            } else {
                ConnectView(server: $server)
            }
        }
    }
}

struct ConnectView: View {
    @Binding var server: String
    @State private var address = ""
    @FocusState private var focused: Bool

    private var url: URL? {
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        let full = trimmed.contains("://") ? trimmed : "https://" + trimmed
        return URL(string: full).flatMap { $0.host() == nil ? nil : $0 }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://mac.example.ts.net:8443", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .onSubmit(connect)
                } footer: {
                    Text("The address under “Serve pages to other devices” in Bridge’s settings on your Mac.")
                }
            }
            .navigationTitle("Your Mac")
            .onAppear { focused = true }
            .toolbar {
                Button("Connect", action: connect).disabled(url == nil)
            }
        }
    }

    private func connect() {
        if let url { server = url.absoluteString }
    }
}
