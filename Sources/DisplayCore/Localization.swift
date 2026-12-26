import Foundation
import Observation
import os

public enum InterfaceLanguage: String, Codable, CaseIterable, Sendable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    public static let defaultsKey = "interface.language.v1"
    public static func load(_ defaults: UserDefaults) -> Self {
        Self(rawValue: defaults.string(forKey: defaultsKey) ?? "") ?? .system
    }

    public func resolved(preferredLanguages: [String]) -> Self {
        guard self == .system else { return self }
        for identifier in preferredLanguages {
            let language = identifier.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
            if language == "zh" { return .simplifiedChinese }
            if language == "en" { return .english }
        }
        return .english
    }

    public var displayName: String {
        switch self {
        case .system: return L("System", "跟随系统")
        case .english: return "English"
        case .simplifiedChinese: return "简体中文"
        }
    }
}

/// The app chooses its preference before constructing the store. Helpers and
/// headless protocol tests retain their original message language by default.
/// SwiftUI tracks the language even when a label comes from a computed property.
/// Background errors can read the same snapshot without a main-actor hop.
public enum L10n {
    private struct Snapshot: Equatable, Sendable {
        let preference: InterfaceLanguage
        let language: InterfaceLanguage
    }

    private final class State: Observable, Sendable {
        let registrar = ObservationRegistrar()
        let storage = OSAllocatedUnfairLock(
            initialState: Snapshot(
                preference: .simplifiedChinese,
                language: .simplifiedChinese))
        var value: Snapshot {
            registrar.access(self, keyPath: \.value)
            return storage.withLock { $0 }
        }

        func replace(_ value: Snapshot) {
            guard storage.withLock({ $0 != value }) else { return }
            registrar.withMutation(of: self, keyPath: \.value) {
                storage.withLock { $0 = value }
            }
        }
    }

    private static let state = State()
    public static var preference: InterfaceLanguage { state.value.preference }
    public static var isEnglish: Bool { state.value.language == .english }
    public static var locale: Locale { Locale(identifier: state.value.language.rawValue) }

    public static func use(_ preference: InterfaceLanguage, preferredLanguages: [String] = Locale.preferredLanguages) {
        state.replace(
            Snapshot(
                preference: preference,
                language: preference.resolved(preferredLanguages: preferredLanguages)))
    }
}

/// Select before evaluating interpolations. Device names and values never pass
/// through a translation table and the unselected label has no runtime work.
public func L(_ english: @autoclosure () -> String, _ chinese: @autoclosure () -> String) -> String {
    if L10n.isEnglish { return english() }
    return chinese()
}
