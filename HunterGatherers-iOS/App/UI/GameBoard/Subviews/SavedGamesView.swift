import SwiftUI

extension UI.GameBoard.PlayerSetupView {
    struct SavedGamesView: View {
        let hasSavedHotseatGame: Bool
        let onContinueHotseat: () -> Void
        let onDiscardHotseat: () -> Void
        @Environment(\.locale) private var locale
        @State private var discard = false
        private func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CampSectionTitle(title: t("Saved game", "Сохранённая партия"), icon: "archivebox")
                    if hasSavedHotseatGame {
                        Text(verbatim: t("Your local table", "Ваш локальный стол"))
                            .font(.system(.title, design: .serif, weight: .medium))
                        Text(verbatim: t("Continue from the last saved move on this device.", "Продолжите с последнего хода, сохранённого на этом устройстве."))
                            .foregroundStyle(CampStyle.muted)
                        Button(action: onContinueHotseat) {
                            Label(t("Continue game", "Продолжить партию"), systemImage: "play.fill")
                        }.buttonStyle(CampButtonStyle(primary: true))
                        Button(t("Discard saved game", "Удалить сохранение"), role: .destructive) { discard = true }
                    } else {
                        Text(verbatim: t("Your next local game will be saved here.", "Здесь будет сохранена ваша следующая локальная партия."))
                    }
                }
                .padding(22).frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
            }
            .foregroundStyle(CampStyle.paper).background(CampStyle.night.ignoresSafeArea())
            .navigationTitle(t("Saved game", "Сохранённая партия")).platformNavigationBarTitleDisplayMode(.inline)
            .confirmationDialog(t("Discard the saved game?", "Удалить сохранённую партию?"), isPresented: $discard, titleVisibility: .visible) {
                Button(t("Discard", "Удалить"), role: .destructive, action: onDiscardHotseat)
                Button(t("Keep game", "Оставить партию"), role: .cancel) {}
            } message: { Text(verbatim: t("The moves on this table will be lost.", "История ходов этого стола будет удалена.")) }
        }
    }
}
