import Foundation

@MainActor
protocol KeyValueStoring {
    func bool(forKey key: String) -> Bool?
    func set(_ value: Bool, forKey key: String)
    func integer(forKey key: String) -> Int?
    func set(_ value: Int, forKey key: String)
    func string(forKey key: String) -> String?
    func set(_ value: String, forKey key: String)
    func hasValue(forKey key: String) -> Bool
    func removeValue(forKey key: String)
}

@MainActor
final class UserDefaultsKeyValueStore: KeyValueStoring {
    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
    }

    func bool(forKey key: String) -> Bool? {
        guard hasValue(forKey: key) else { return nil }
        return userDefaults.bool(forKey: key)
    }

    func set(_ value: Bool, forKey key: String) {
        userDefaults.set(value, forKey: key)
    }

    func integer(forKey key: String) -> Int? {
        guard hasValue(forKey: key) else { return nil }
        return userDefaults.integer(forKey: key)
    }

    func set(_ value: Int, forKey key: String) {
        userDefaults.set(value, forKey: key)
    }

    func string(forKey key: String) -> String? {
        userDefaults.string(forKey: key)
    }

    func set(_ value: String, forKey key: String) {
        userDefaults.set(value, forKey: key)
    }

    func hasValue(forKey key: String) -> Bool {
        userDefaults.object(forKey: key) != nil
    }

    func removeValue(forKey key: String) {
        userDefaults.removeObject(forKey: key)
    }
}

enum GameBoardPreferenceKey: String {
    case featureOverlayMode
    case showFriendlyFeatureIndicators
    case showConnectionIndicators
    case replicateOccupantsAcrossFeature
    case renderMode
    case tileDatabaseMode
    case tileSkin
    case ancientTileStyle
    case lastArtworkRuleset, classicTileSkin, tundraTileSkin
    case classicRenderMode, tundraRenderMode
    case sharedRuleset = "tundra.apple.ruleset"
    case lastMoveHighlightMode
    case hideMyLastMoveHighlights
    case autoZoomEnabled
    case keepScreenAwakeEnabled
    case turnHapticsEnabled
    case turnSoundsEnabled
    case turnBackgroundNotificationsEnabled
    case tileControlsEdgePriority
    case doubleTapDragZoomDirection

    // Legacy
    case showDebugIndicatorsLegacy = "showDebugIndicators"
}

@MainActor
protocol GameBoardPreferencesStoring {
    func bool(for key: GameBoardPreferenceKey) -> Bool?
    func set(_ value: Bool, for key: GameBoardPreferenceKey)
    func integer(for key: GameBoardPreferenceKey) -> Int?
    func set(_ value: Int, for key: GameBoardPreferenceKey)
    func string(for key: GameBoardPreferenceKey) -> String?
    func set(_ value: String, for key: GameBoardPreferenceKey)
    func hasValue(for key: GameBoardPreferenceKey) -> Bool
    func removeValue(for key: GameBoardPreferenceKey)
}

@MainActor
final class GameBoardPreferencesStore: GameBoardPreferencesStoring {
    private let store: any KeyValueStoring

    init(store: any KeyValueStoring = UserDefaultsKeyValueStore(userDefaults: .standard)) {
        self.store = store
    }

    func bool(for key: GameBoardPreferenceKey) -> Bool? {
        store.bool(forKey: key.rawValue)
    }

    func set(_ value: Bool, for key: GameBoardPreferenceKey) {
        store.set(value, forKey: key.rawValue)
    }

    func integer(for key: GameBoardPreferenceKey) -> Int? {
        store.integer(forKey: key.rawValue)
    }

    func set(_ value: Int, for key: GameBoardPreferenceKey) {
        store.set(value, forKey: key.rawValue)
    }

    func string(for key: GameBoardPreferenceKey) -> String? {
        store.string(forKey: key.rawValue)
    }

    func set(_ value: String, for key: GameBoardPreferenceKey) {
        store.set(value, forKey: key.rawValue)
    }

    func hasValue(for key: GameBoardPreferenceKey) -> Bool {
        store.hasValue(forKey: key.rawValue)
    }

    func removeValue(for key: GameBoardPreferenceKey) {
        store.removeValue(forKey: key.rawValue)
    }
}
