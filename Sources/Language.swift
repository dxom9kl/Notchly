import Foundation

enum AppLanguage: String, CaseIterable {
    case uk, en

    var name: String { self == .uk ? "Українська" : "English" }
    var locale: Locale { Locale(identifier: self == .uk ? "uk_UA" : "en_US") }

    static var current: Self {
        get { Self(rawValue: UserDefaults.standard.string(forKey: "interfaceLanguage") ?? "") ?? .uk }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "interfaceLanguage") }
    }
}

/// All app-owned strings use the same choice, including AppKit menus outside SwiftUI.
func tr(_ uk: String, _ en: String) -> String {
    AppLanguage.current == .uk ? uk : en
}
