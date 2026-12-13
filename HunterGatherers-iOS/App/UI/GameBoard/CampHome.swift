import SwiftUI
import HunterGatherersGameLoop

struct CampHome: View {
    @Binding var ruleset: String
    let hasSave: Bool
    let canOpenShared: Bool
    let openActiveAppleTable: () -> Void
    let startLocal: () -> Void
    let openShared: () -> Void
    let resume: () -> Void
    let savedGames: () -> Void
    let openGuide: () -> Void
    let openSettings: () -> Void
    let openSharePlay: () -> Void
    let openRelay: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    private func t(_ en: String, _ ru: String) -> String { CampStyle.text(locale, en, ru) }

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 630 || typeSize.isAccessibilitySize
            ScrollView {
                VStack(alignment: .leading, spacing: narrow ? 18 : 24) {
                    bar(compact: narrow)
                    hero(narrow: narrow, windowHeight: geo.size.height)
                    if !canOpenShared {
                        Button(action: openActiveAppleTable) {
                            Label(t("Return to your Apple lobby", "Вернуться в комнату Apple"), systemImage: "person.2.wave.2")
                        }.buttonStyle(CampButtonStyle())
                    }
                    if hasSave {
                        HStack(spacing: 12) {
                            Button(action: resume) {
                                Label(t("Continue saved game", "Продолжить сохранённую партию"), systemImage: "play.circle")
                            }.buttonStyle(CampButtonStyle()).disabled(!canOpenShared).accessibilityIdentifier("local.resume")
                            Spacer(minLength: 0)
                            Button(action: savedGames) {
                                CampUtilityLabel(title: t("Saved game", "Сохранённая партия"), icon: "archivebox", compact: true)
                            }.buttonStyle(.plain)
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        CampSectionTitle(title: t("Ruleset", "Набор правил"), icon: "square.3.layers.3d")
                        CampRulesetCards(selection: $ruleset, compact: narrow)
                    }
                    footer
                }
                .padding(.horizontal, narrow ? 16 : 32)
                .padding(.vertical, narrow ? 12 : 20)
                .frame(maxWidth: 1420)
                .frame(maxWidth: .infinity)
            }
        }
        .background(CampStyle.night.ignoresSafeArea())
        .foregroundStyle(CampStyle.paper)
    }

    private func bar(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 12) {
            CampMark().frame(width: compact ? 24 : 30)
            Text(verbatim: "Tundra Clans").font(.system(.title3, design: .serif, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.82)
            Spacer(minLength: 4)
            Button(action: openGuide) {
                CampUtilityLabel(title: t("Field guide", "Полевой справочник"), icon: "book", compact: compact)
            }.buttonStyle(.plain).accessibilityIdentifier("camp.guide")
            Button(action: openSettings) {
                CampUtilityLabel(title: t("Settings", "Настройки"), icon: "slider.horizontal.3", compact: true)
            }.buttonStyle(.plain).accessibilityIdentifier("camp.settings")
        }
    }

    private func hero(narrow: Bool, windowHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: narrow ? 12 : 16) {
            if narrow { Spacer(minLength: 117) }
            Label(t("2–5 players · Tile strategy", "2–5 игроков · Игра на тайлах"), systemImage: "person.2")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CampStyle.gold)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(CampStyle.night.opacity(0.85), in: Capsule())
            Group {
                if narrow {
                    Text(verbatim: "Tundra Clans").font(CampStyle.heading(48)).minimumScaleFactor(0.68)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                } else {
                    VStack(alignment: .leading, spacing: -13) {
                        Text(verbatim: "Tundra").foregroundStyle(CampStyle.paper)
                        Text(verbatim: "Clans").foregroundStyle(CampStyle.gold)
                    }.font(CampStyle.heading(windowHeight < 650 ? 64 : 82))
                }
            }.accessibilityElement(children: .ignore).accessibilityLabel("Tundra Clans").accessibilityAddTraits(.isHeader)
            Text(verbatim: t("Trace a river, shelter your clan, and find a place to winter in the northern valley.",
                "Следуйте вдоль рек, ставьте хижины и найдите в северной долине место для первой зимовки."))
                .font(.body).foregroundStyle(CampStyle.paper).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: narrow ? 390 : 354, alignment: .leading)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { playButtons }
                VStack(alignment: .leading, spacing: 8) { playButtons }
            }
        }
        .padding(narrow ? 20 : 38)
        .frame(maxWidth: .infinity, minHeight: narrow ? 350 : max(330, min(windowHeight * 0.53, 430)), alignment: .leading)
        .background {
            ZStack {
                CampPanorama()
                if narrow {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: CampStyle.night.opacity(0.16), location: 0.28),
                        .init(color: CampStyle.night.opacity(0.74), location: 0.53),
                        .init(color: CampStyle.night.opacity(0.96), location: 0.86)],
                        startPoint: .top, endPoint: .bottom)
                } else {
                    LinearGradient(stops: [.init(color: CampStyle.night.opacity(0.95), location: 0),
                        .init(color: CampStyle.night.opacity(0.77), location: 0.28),
                        .init(color: CampStyle.night.opacity(0.06), location: 0.70)],
                        startPoint: .leading, endPoint: .trailing)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: narrow ? 16 : 20))
    }

    @ViewBuilder private var playButtons: some View {
        Button(action: startLocal) {
            Label(t("Local game", "Локальная партия"), systemImage: "play.fill")
        }.buttonStyle(CampButtonStyle(primary: true)).disabled(!canOpenShared).accessibilityIdentifier("local.entry")
        Button(action: openShared) {
            Label(t("Shared table", "Сетевая партия"), systemImage: "globe")
        }.buttonStyle(CampButtonStyle()).disabled(!canOpenShared).accessibilityIdentifier("shared.entry")
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { appleWays; Spacer(minLength: 16); credit }
            VStack(alignment: .leading, spacing: 10) { appleWays; credit }
        }
        .padding(.top, 4)
        .overlay(alignment: .top) { Rectangle().fill(CampStyle.line).frame(height: 1) }
    }

    private var appleWays: some View {
        Menu {
            Button("SharePlay", action: openSharePlay)
            Button(t("Classic Apple relay", "Классический сервер Apple"), action: openRelay)
        } label: {
            Label(t("More ways to play", "Другие способы игры"), systemImage: "person.2.wave.2")
                .foregroundStyle(CampStyle.paper).padding(.vertical, 9)
        }.menuStyle(.button).buttonStyle(.plain)
    }

    private var credit: some View {
        Text(verbatim: t("Game by Ivan Oparin and Alesia Cherniavskaia", "Авторы игры — Ivan Oparin и Alesia Cherniavskaia"))
            .font(.footnote).foregroundStyle(CampStyle.muted)
    }
}

struct CampRulesetCards: View {
    @Binding var selection: String
    var compact: Bool
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout { card(.tundra); card(.classic) }
    }

    private func card(_ mode: GameRuleset) -> some View {
        let tundra = mode == .tundra
        let selected = selection == mode.rawValue
        let name = tundra ? "Tundra Clans" : "HG Classic"
        let note = tundra ? CampStyle.text(locale, "Your first hut becomes a winter camp.", "Первая хижина становится зимовьем.")
            : CampStyle.text(locale, "Original tiles, menhirs and scoring.", "Исходные тайлы, менгиры и подсчёт очков.")
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { selection = mode.rawValue }
        } label: {
            HStack(spacing: compact ? 12 : 15) {
                Image((tundra ? TileSkin.northern : TileSkin.raster).imageName(for: tundra ? "MEN_FOREST_S_HUNTINGTRAP_01" : "START_01"))
                    .resizable().interpolation(.high).scaledToFill()
                    .frame(width: compact ? 54 : 74, height: compact ? 54 : 74)
                    .clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: name).font(.system(.title3, design: .serif, weight: .medium)).foregroundStyle(CampStyle.paper)
                    Text(verbatim: note).font(.subheadline).foregroundStyle(CampStyle.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? CampStyle.gold : CampStyle.muted)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? CampStyle.raised : CampStyle.surface, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(selected ? CampStyle.gold : CampStyle.controlEdge, lineWidth: selected ? 2 : 1) }
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(tundra ? "rules.tundra" : "rules.classic")
    }
}
