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

    var body: some Scene {
        WindowGroup {
            Group {
                if isRunningUnitTests {
                    Color.clear
                        .ignoresSafeArea()
                } else {
                    Relux.Resolver(
                        splash: splash,
                        content: appContent,
                        resolver: resolveModules
                    )
                }
            }
            #if os(macOS)
            .frame(minWidth: 820, minHeight: 540)
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1200, height: 800)
        .windowResizability(.contentMinSize)
        .commands { macCommands }
        #endif
    }

#if os(macOS)
    @CommandsBuilder
    private var macCommands: some Commands {
        CommandGroup(after: .sidebar) {
            Button(sidebarVisible ? "Hide Scores Sidebar" : "Show Scores Sidebar") {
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
            .onChange(of: appPhase) { _, value in sharedTable.scene(active: value == .active) }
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
            #if os(iOS)
            ProgressView()
                .navigationBarBackButtonHidden()
                .navigationBarHidden(true)
            #else
            // macOS has no navigation bar chrome to hide.
            ProgressView()
            #endif
        }
    }
}
