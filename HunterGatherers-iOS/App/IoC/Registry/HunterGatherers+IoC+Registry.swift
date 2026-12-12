import SwiftIoC
import Foundation
import Relux
import ReluxRouter
import Logger
import SwiftUI
import HunterGatherersCore
import HunterGatherersGameLoop
import DeviceOrientation
import MultiplayerCore
import MultiplayerSharePlay
import ConnectionMonitor


extension HunterGatherers {
    @MainActor
    enum Registry {
        /// Our single IoC container instance.
        static let ioc = IoC(logger: IoC.Logger(enabled: false))
        
        /// Call this at app launch to configure all registrations.
        @MainActor
        static func configure() {
            registerReluxStore()
            registerReluxRootSaga()
            registerLogger()

            registerNavigationModule()
            registerGameBoardModule()
            registerGameLoopModule()
            registerOrientationModule()
            registerConnectionMonitorModule()
            registerMultiplayerModule()
            registerRelux()
        }
        
        
    }
}

// resolvers
extension HunterGatherers.Registry {
    static func optionalResolveAsync<T: Sendable>(_ type: T.Type) async -> T? where T.Type: Sendable {
        await ioc.getAsync(by: type)
    }
    
    static func resolveAsync<T: Sendable>(_ type: T.Type) async -> T {
        await ioc.getAsync(by: type)!
    }

}


// MARK: - Helpers
internal extension HunterGatherers.Registry {
    @MainActor
    static func resolve<T>(_ type: T.Type) -> T {
        guard let resolved = ioc.get(by: type) else {
            fatalError("Failed to resolve \(type)")
        }
        return resolved
    }
    
    @MainActor
    static func optionalResolve<T>(_ type: T.Type) -> T? {
        ioc.get(by: type)
    }
    
    @MainActor
    static func registerRelux() {
        ioc.register(Relux.self, lifecycle: .container, resolver: Self.buildRelux)
    }
    
    private static func buildRelux() async -> Relux {
        await Relux.init(
            logger: resolve((any Relux.Logger).self),
            appStore: resolve(Relux.Store.self),
            rootSaga: resolve(Relux.RootSaga.self)
        )
        .register { @MainActor in
                resolve(HunterGatherers.Navigation.Module.self)
                resolve(UI.GameBoard.Module.self)
                resolve(GameLoopModule.self)
                resolve(OrientationModule.self)
                resolve(ConnectionMonitorModule.self)
                resolve(MultiplayerModule.self)
        }
    }
}


private extension HunterGatherers.Registry {
    
    @MainActor
    private static func registerReluxStore() {
        ioc.register((Relux.Store).self, lifecycle: .container) {
            Relux.Store()
        }
    }
    
    @MainActor
    private static func registerReluxRootSaga() {
        ioc.register((Relux.RootSaga).self, lifecycle: .container) {
            Relux.RootSaga()
        }
    }

    
    @MainActor
    static func registerLogger() {
        ioc.register((any Relux.Logger).self, lifecycle: .container) {
            Relux.ReluxLogger()
        }
    }
}


private extension HunterGatherers.Registry {
    @MainActor
    static func registerNavigationModule() {
        ioc.register(HunterGatherers.Navigation.Module.self, lifecycle: .container) {
            HunterGatherers.Navigation.Module()
        }
    }

    @MainActor
    static func registerGameLoopModule() {
        ioc.register(GameLoopModule.self, lifecycle: .container) {
            GameLoopModule()
        }
    }

    @MainActor
    static func registerGameBoardModule() {
        ioc.register(UI.GameBoard.Module.self, lifecycle: .container) {
            UI.GameBoard.Module()
        }
    }

    @MainActor
    static func registerOrientationModule() {
        // Service - concrete implementation
        ioc.register((any OrientationServiceProtocol).self, lifecycle: .container) {
            CMMotionOrientationService()
        }

        // State - concrete implementation
        ioc.register(OrientationState.self, lifecycle: .container) {
            OrientationState()
        }

        // State - protocol type for feature modules (resolves to same instance)
        ioc.register((any OrientationStateProtocol).self, lifecycle: .container) {
            resolve(OrientationState.self)
        }

        // Saga
        ioc.register(OrientationSaga.self, lifecycle: .container) {
            OrientationSaga(service: resolve((any OrientationServiceProtocol).self))
        }

        // Module
        ioc.register(OrientationModule.self, lifecycle: .container) {
            OrientationModule(
                state: resolve(OrientationState.self),
                saga: resolve(OrientationSaga.self)
            )
        }
    }
}

private extension HunterGatherers.Registry {
    @MainActor
    static func registerConnectionMonitorModule() {
        ioc.register((any ConnectionMonitor.NetworkMonitoring).self, lifecycle: .container) {
            ConnectionMonitor.NetworkService()
        }

        ioc.register((any ConnectionMonitor.ServiceFacade).self, lifecycle: .container) {
            ConnectionMonitor.Service(networkService: resolve((any ConnectionMonitor.NetworkMonitoring).self))
        }

        ioc.register(ConnectionMonitor.State.self, lifecycle: .container) {
            ConnectionMonitor.State()
        }

        ioc.register((any NetworkConnectionMonitoring).self, lifecycle: .container) {
            ConnectionMonitorNetworkConnectionMonitor(state: resolve(ConnectionMonitor.State.self))
        }

        ioc.register(ConnectionMonitor.ConnectionMonitorSaga.self, lifecycle: .container) {
            ConnectionMonitor.ConnectionMonitorSaga(service: resolve((any ConnectionMonitor.ServiceFacade).self))
        }

        ioc.register(ConnectionMonitorModule.self, lifecycle: .container) {
            ConnectionMonitorModule(
                state: resolve(ConnectionMonitor.State.self),
                saga: resolve(ConnectionMonitor.ConnectionMonitorSaga.self)
            )
        }
    }
}

private extension HunterGatherers.Registry {
    @MainActor
    static func registerMultiplayerModule() {
        ioc.register(ClientIDProvider.self, lifecycle: .container) {
            ClientIDProvider()
        }

        ioc.register(LobbyIdentityStore.self, lifecycle: .container) {
            LobbyIdentityStore()
        }

        ioc.register(SharePlayTransport.self, lifecycle: .container) {
            SharePlayTransport()
        }

        ioc.register(RelayServerConfig.self, lifecycle: .container) {
            RelayServerConfig.default
        }

        ioc.register(RelayTransportProvider.self, lifecycle: .container) {
            RelayTransportProvider(
                config: resolve(RelayServerConfig.self),
                clientID: resolve(ClientIDProvider.self).clientID
            )
        }

        ioc.register(MultiplayerMatchStore.self, lifecycle: .container) {
            MultiplayerMatchStore()
        }

        ioc.register(MultiplayerEngine.self, lifecycle: .container) {
            MultiplayerEngine(
                transport: resolve(SharePlayTransport.self),
                localClientID: resolve(ClientIDProvider.self).clientID,
                validator: GameCommandValidator(),
                matchStore: resolve(MultiplayerMatchStore.self)
            )
        }

        ioc.register(MultiplayerState.self, lifecycle: .container) {
            MultiplayerState(localClientID: resolve(ClientIDProvider.self).clientID)
        }

        ioc.register(MultiplayerSaga.self, lifecycle: .container) {
            let relayProvider = resolve(RelayTransportProvider.self)
            let localClientID = resolve(ClientIDProvider.self).clientID
            let matchStore = resolve(MultiplayerMatchStore.self)
            return MultiplayerSaga(
                engine: resolve(MultiplayerEngine.self),
                lobbyIdentityStore: resolve(LobbyIdentityStore.self),
                matchStore: matchStore,
                networkMonitor: resolve((any NetworkConnectionMonitoring).self),
                makeSharePlayEngine: {
                    MultiplayerEngine(
                        transport: SharePlayTransport(),
                        localClientID: localClientID,
                        validator: GameCommandValidator(),
                        matchStore: matchStore
                    )
                },
                makeRelayEngine: { room in
                    MultiplayerEngine(
                        transport: try relayProvider.makeTransport(room: room),
                        localClientID: localClientID,
                        validator: GameCommandValidator(),
                        matchStore: matchStore
                    )
                }
            )
        }

        ioc.register(MultiplayerModule.self, lifecycle: .container) {
            MultiplayerModule(
                state: resolve(MultiplayerState.self),
                saga: resolve(MultiplayerSaga.self)
            )
        }
    }
}

extension HunterGatherers {
    enum Navigation {
        @MainActor
        struct Module: Relux.Module {
            let states: [any Relux.AnyState]
            let sagas: [any Relux.Saga] = []
            
            init() {
                self.states = [
                    Relux.Navigation.ModalRouter<UI.Navigation.ModalPage>(maxPages: 4)
                ]
            }
        }
    }
}
