import SwiftUI
import SwiftUIRelux
import Relux
import Logger
import Foundation
import DeviceOrientationAPI
import ConnectionMonitor

@main
@MainActor
struct HunterGatherers: App {
    @StateObject private var sharedTable = SharedTablePresentation()
    @Environment(\.scenePhase) private var appPhase

    init() {
        HunterGatherers.Registry.configure()
    }

#if os(macOS)
    // Shared with UI.GameBoard.Container (same key) so the menu/⌘⌥S toggle and the sidebar stay in sync.
    @AppStorage("macSidebarVisible") private var sidebarVisible: Bool = true
#endif

    @AppStorage("tundra.shared.language") private var language = "system"
    @Environment(\.locale) private var systemLocale
    private var locale: Locale { language == "system" ? systemLocale : Locale(identifier: language) }

    var body: some Scene {
        #if os(macOS)
        Window("Tundra Clans", id: "camp.main") {
            gameWindow.frame(minWidth: 720, minHeight: 480)
        }
        .defaultSize(width: 1180, height: 790)
        .windowResizability(.contentMinSize)
        .commands { CampMacCommands(); macCommands }
        Settings {
            let module = HunterGatherers.Registry.optionalResolve(UI.GameBoard.Module.self)
            CampSettings(state: module?.states.compactMap { $0 as? UI.GameBoard.GameBoardState }.first)
                .environment(\.locale, locale)
                .frame(minWidth: 410, idealWidth: 490, minHeight: 380, idealHeight: 540)
        }
        Window(Text(verbatim: CampStyle.text(locale, "Field guide", "Полевой справочник")), id: "camp.guide") {
            CampGuide().environment(\.locale, locale).preferredColorScheme(.dark)
                .frame(minWidth: 340, minHeight: 360)
        }.defaultSize(width: 600, height: 640)
        #else
        WindowGroup { gameWindow }
        #endif
    }

    private var gameWindow: some View {
        Group {
            if isRunningUnitTests {
                Color.clear.ignoresSafeArea()
            } else {
                Relux.Resolver(splash: splash, content: appContent, resolver: resolveModules)
            }
        }
        .environment(\.locale, locale)
        .preferredColorScheme(.dark)
    }

#if os(macOS)
    @CommandsBuilder
    private var macCommands: some Commands {
        CommandGroup(after: .sidebar) {
            Button(sidebarVisible ? CampStyle.text(locale, "Hide clans sidebar", "Скрыть панель кланов") : CampStyle.text(locale, "Show clans sidebar", "Показать панель кланов")) {
                sidebarVisible.toggle()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
        }
    }
#endif

    private func splash() -> some View {
        UI.Splash()
    }

    private func appContent(relux: Relux) -> some View {
        // now relux is ready, we can use it strait forward
        EntryPoint.ContentContainer()
            .environmentObject(sharedTable)
            .onChange(of: appPhase) { _, value in sharedTable.scene(value) }
    }

    private func resolveModules() async -> Relux {
        let relux = await Registry.resolveAsync(Relux.self)
        await setupAppContext()
        return relux
    }

    /// Effects we want to process before main ui appears.
    /// We should not dispatch any actions taking long to finish,
    /// Only task which are absolutely necessary, and not from main business domain
    private func setupAppContext() async {
        // Start orientation monitoring
        await actions {
            OrientationEffect.startMonitoring
        }

        // Start network monitoring (NWPathMonitor) to observe connectivity changes.
        await actions {
            ConnectionMonitor.SideEffect.startNetworkMonitor
        }

        // Start listening for SharePlay sessions so invited devices join automatically.
        await actions {
            MultiplayerEffect.startSharePlayListening
        }
    }

    private var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}

extension UI {
    struct Splash: View {
        var body: some View {
            ZStack {
                CampStyle.night.ignoresSafeArea()
                VStack(spacing: 16) {
                    CampMark().frame(width: 46)
                    Text(verbatim: "Tundra Clans").font(CampStyle.heading(38)).foregroundStyle(CampStyle.paper)
                    ProgressView().tint(CampStyle.gold)
                }
            }
        }
    }
}
