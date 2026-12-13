import SwiftUI

/// A physical site always exposes one ordinary native button. A choice between pieces stays
/// attached to that button, including when its circular badge contains more than one glyph.
struct CampRoleSiteButton<Context: Equatable, Badge: View>: View {
    let context: Context
    let identifier: String
    let optionPrefix: String
    let value: String
    let choices: [CampSiteChoice]
    @Binding var picker: CampSiteChoices<Context>
    let current: () -> Bool
    let choose: (String) -> Void
    @ViewBuilder let badge: () -> Badge
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize

    private var presented: Binding<Bool> {
        Binding(
            get: { picker.site == identifier && picker.openedFor == context },
            set: { if !$0 { dismiss() } })
    }

    private func dismiss() {
        if picker.site == identifier, picker.openedFor == context { picker.cancel() }
    }

    var body: some View {
        let label = choices.map(\.title).joined(separator: " / ")
        Button {
            if let id = picker.activate(choices, site: identifier, in: context, current: current()) {
                choose(id)
            }
        } label: {
            badge()
        }
        .buttonStyle(CampTilePressStyle())
        .disabled(
            choices.isEmpty || (choices.count == 1 && choices.first?.enabled == false)
                || (picker.site != nil && picker.site != identifier)
        )
        .help(Text(verbatim: label))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityAddTraits(choices.contains(where: \.selected) ? [.isSelected] : [])
        .accessibilityIdentifier(identifier)
        .popover(isPresented: presented, attachmentAnchor: .rect(.bounds)) {
            let panel = CampSiteChoicePanel(
                choices: choices, prefix: optionPrefix,
                select: { id in
                    if let picked = picker.select(
                        id, from: choices, site: identifier, in: context, current: current())
                    {
                        choose(picked)
                    }
                }, cancel: dismiss)
            #if os(iOS)
                if textSize.isAccessibilitySize {
                    ScrollView { panel }.presentationDetents([.medium, .large]).presentationCompactAdaptation(
                        .sheet)
                } else {
                    panel.fixedSize(horizontal: false, vertical: true).presentationCompactAdaptation(.popover)
                }
            #else
                panel
            #endif
        }
        .onChange(of: context) { previous, _ in
            if picker.site == identifier, picker.openedFor == previous { picker.cancel() }
        }
        .onChange(of: choices.map(\.id)) { _, _ in dismiss() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { dismiss() } }
    }
}

private struct CampSiteChoicePanel: View {
    let choices: [CampSiteChoice]
    let prefix: String
    let select: (String) -> Void
    let cancel: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var keyboardChoice: String?
    @AccessibilityFocusState private var spokenChoice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: CampStyle.text(locale, "Choose a role", "Выберите роль"))
                .font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(choices) { option in
                Button {
                    select(option.id)
                } label: {
                    HStack(spacing: 9) {
                        if option.role == "recall" {
                            Image(systemName: "arrow.uturn.backward").frame(width: 24, height: 24)
                        } else {
                            CampRoleGlyph(role: option.role).frame(width: 24, height: 24)
                        }
                        Text(verbatim: option.title).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 3)
                        if option.selected { Image(systemName: "checkmark") }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.bordered).disabled(!option.enabled)
                .focused($keyboardChoice, equals: option.id)
                .accessibilityFocused($spokenChoice, equals: option.id)
                .accessibilityLabel(Text(verbatim: option.title))
                .accessibilityAddTraits(option.selected ? [.isSelected] : [])
                .accessibilityIdentifier(prefix + ".option." + option.role)
            }
            Button(role: .cancel, action: cancel) {
                Text(verbatim: CampStyle.text(locale, "Cancel", "Отмена")).frame(minHeight: 44)
            }
            .keyboardShortcut(.cancelAction)
            .focused($keyboardChoice, equals: "cancel")
            .accessibilityFocused($spokenChoice, equals: "cancel")
            .accessibilityIdentifier(prefix + ".cancel")
        }
        .foregroundStyle(.primary)
        .padding(12)
        .frame(minWidth: 170, idealWidth: 200, maxWidth: textSize.isAccessibilitySize ? .infinity : 240)
        .task {
            await Task.yield()
            guard !Task.isCancelled else { return }
            let initial = choices.first(where: \.enabled)?.id ?? "cancel"
            keyboardChoice = initial
            spokenChoice = initial
        }
    }
}
