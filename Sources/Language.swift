import Foundation

enum AppLanguage: String, CaseIterable {
    case uk, en, ru

    var name: String { self == .uk ? "Українська" : self == .ru ? "Русский" : "English" }
    /// The language of Notchly with the 12 or 24 hours of macOS.
    var locale: Locale {
        var parts = Locale.Components(identifier: self == .uk ? "uk_UA" : self == .ru ? "ru_RU" : "en_US")
        parts.hourCycle = Locale.current.hourCycle
        return Locale(components: parts)
    }

    static var current: Self {
        get {
            if let key = UserDefaults.standard.string(forKey:"interfaceLanguage") { return Self(rawValue:key) ?? .uk }
            if Bundle.main.object(forInfoDictionaryKey:"NotchlyPreview") as? Bool == true {
                return Locale.preferredLanguages.first.flatMap { Self(rawValue:String($0.prefix(2))) } ?? .en
            }
            return .uk
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "interfaceLanguage") }
    }
}

/// All app-owned strings use the same choice, including AppKit menus outside SwiftUI.
func tr(_ uk: String, _ en: String, _ ru:String? = nil) -> String {
    switch AppLanguage.current {
    case .en: return en
    case .uk: return uk
    case .ru: return ru ?? Russian.table[en] ?? en
    }
}

private enum Russian {
    static let table:[String:String] = {
        guard let url = Bundle.main.url(forResource:"Russian",withExtension:"json"),
              let data = try? Data(contentsOf:url),
              let values = try? JSONDecoder().decode([String:String].self,from:data) else { return [:] }
        return values
    }()
}
