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

    @ScaledMetric(relativeTo: .largeTitle) private var mobileTitle: CGFloat = 38

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 630 || typeSize.isAccessibilitySize
            let inset: CGFloat = compact ? 14 : 28
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 16 : 19) {
                    if compact {
                        compactHero(width: max(1, geo.size.width - 2 * inset))
                    } else {
                        desktopHero(height: max(294, min(geo.size.height * 0.53, 430)))
                    }
                    if !canOpenShared {
                        Button(action: openActiveAppleTable) {
                            Label(t("Return to your Apple lobby", "Вернуться в комнату Apple"), systemImage: "person.2.wave.2")
                        }.buttonStyle(CampButtonStyle())
                    }
                    if hasSave { savedTable }
                    VStack(alignment: .leading, spacing: 10) {
                        CampSectionTitle(title: t("Ruleset", "Набор правил"), icon: "square.3.layers.3d")
                        CampRulesetCards(selection: $ruleset, compact: compact)
                    }
                    footer
                }
                .padding(.horizontal, inset).padding(.vertical, compact ? 9 : 16)
                .frame(maxWidth: 1420).frame(maxWidth: .infinity)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .background(CampStyle.night.ignoresSafeArea()).foregroundStyle(CampStyle.paper)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: openGuide) { Label(t("Field guide", "Полевой справочник"), systemImage: "book") }
                    .accessibilityIdentifier("camp.guide").help(t("Field guide", "Полевой справочник"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: openSettings) { Label(t("Settings", "Настройки"), systemImage: "slider.horizontal.3") }
                    .accessibilityIdentifier("camp.settings").help(t("Settings", "Настройки"))
            }
        }
    }

    private var savedTable: some View {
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

    private func compactHero(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CampPanorama().scaleEffect(1.16, anchor: .trailing)
                .frame(height: min(252, width * 0.59)).clipped()
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: "Tundra Clans").font(CampStyle.heading(mobileTitle))
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(verbatim: t("Follow the rivers. Find a winter home for your clan.", "Идите вдоль рек в поисках зимовья для клана."))
                    .font(.subheadline).foregroundStyle(CampStyle.paper).fixedSize(horizontal: false, vertical: true)
                gameDetails
                let stackButtons = typeSize.isAccessibilitySize || width < 318
                let layout = stackButtons ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout { playButtons(fill: true) }.padding(.top, 5)
            }.padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 15)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CampStyle.surface, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func desktopHero(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            gameDetails
            VStack(alignment: .leading, spacing: -10) {
                Text(verbatim: "Tundra").foregroundStyle(CampStyle.paper)
                Text(verbatim: "Clans").foregroundStyle(CampStyle.gold)
            }
            .font(CampStyle.heading(height < 350 ? 61 : 73))
            .accessibilityElement(children: .ignore).accessibilityLabel("Tundra Clans").accessibilityAddTraits(.isHeader)
            Text(verbatim: t("Trace the rivers. Find a winter home for your clan in the northern valley.",
                             "Пройдите вдоль рек и найдите в северной долине зимовье для клана."))
                .font(.body).foregroundStyle(CampStyle.paper).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 342, alignment: .leading)
            HStack(spacing: 10) { playButtons(fill: false) }
        }
        .padding(.horizontal, 30).padding(.vertical, 22)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .background {
            ZStack {
                CampPanorama()
                LinearGradient(stops: [.init(color: CampStyle.night.opacity(0.96), location: 0),
                    .init(color: CampStyle.night.opacity(0.78), location: 0.29),
                    .init(color: .clear, location: 0.70)], startPoint: .leading, endPoint: .trailing)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var gameDetails: some View {
        Label(t("2–5 players · Tile strategy", "2–5 игроков · Игра на тайлах"), systemImage: "person.2")
            .font(.caption.weight(.semibold)).foregroundStyle(CampStyle.gold)
    }

    @ViewBuilder private func playButtons(fill: Bool) -> some View {
        Button(action: startLocal) {
            Label(t("Local game", "Локальная игра"), systemImage: "play.fill")
        }.buttonStyle(CampButtonStyle(primary: true, fill: fill)).disabled(!canOpenShared).accessibilityIdentifier("local.entry")
        Button(action: openShared) {
            Label(t("Shared table", "Сетевая игра"), systemImage: "globe")
        }.buttonStyle(CampButtonStyle(fill: fill)).disabled(!canOpenShared).accessibilityIdentifier("shared.entry")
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
            Section {
                Button("SharePlay", action: openSharePlay)
                Button(t("Classic Apple relay", "Классический ретранслятор Apple"), action: openRelay)
            } header: {
                Text(verbatim: t("For Apple devices only", "Только для устройств Apple"))
            }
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
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout { card(.tundra); card(.classic) }
    }

    @ViewBuilder private func cardArtwork(tundra: Bool, side: CGFloat) -> some View {
        if tundra {
            if let painting = CampTileAppearance.modern(.northern).image(for: "MEN_FOREST_S_HUNTINGTRAP_01", pixelSize: Double(side * displayScale)) {
                painting.resizable().interpolation(.high).scaledToFill()
            } else { CampMark().padding(5) }
        } else { Image(TileSkin.raster.imageName(for: "START_01")).resizable().interpolation(.high).scaledToFill() }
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
                cardArtwork(tundra: tundra, side: compact ? 54 : 74)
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
