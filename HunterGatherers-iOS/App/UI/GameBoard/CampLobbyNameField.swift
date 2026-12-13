import SwiftUI

struct CampLobbyNameField: View {
    let name: String
    let accentColor: Color
    let onCommit: (String) -> Void
    @Environment(\.locale) private var locale
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(CampStyle.text(locale, "Clan name", "Название клана"), text: $draft)
            .focused($focused)
            .textFieldStyle(.roundedBorder)
            .tint(accentColor)
            .onAppear { draft = name }
            .onChange(of: name) { _, value in if !focused { draft = value } }
            .onChange(of: focused) { _, value in if !value { commit() } }
            .onSubmit { commit() }
    }

    private func commit() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty && value != name { onCommit(value) }
    }
}
