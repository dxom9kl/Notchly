import Foundation
import CoreGraphics

@main
struct LanguageTests {
    static func main() throws {
        // This is a separate command-line process, outside the app's preferences domain.
        let defaults = UserDefaults.standard
        let key = "interfaceLanguage"
        let previous = defaults.object(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        defaults.removeObject(forKey: key)
        precondition(AppLanguage.current == .uk)
        defaults.set("unknown", forKey: key)
        precondition(AppLanguage.current == .uk)

        var prompts = [AppLanguage: [String: String]]()
        for language in [AppLanguage.en, .uk] {
            AppLanguage.current = language
            precondition(defaults.string(forKey: key) == language.rawValue)
            precondition(AppLanguage.current == language)
            precondition(AppLanguage.current.locale.language.languageCode?.identifier == language.rawValue)
            precondition(tr("Панель", "Panel") == (language == .uk ? "Панель" : "Panel"))
            // Language and label length must not change the panel's size or tab identity.
            for page in SectionID.allCases {
                let height: CGFloat = [.overview, .shelf, .music].contains(page) ? 165 : 223
                precondition(SectionID.panel(around: CGSize(width: SectionID.contentWidth, height: page.contentHeight)) == CGSize(width: 514, height: height))
                precondition(SectionID(rawValue: page.rawValue) == page && !page.title.isEmpty)
            }
            // The player grows for the lyrics and for the list of devices.
            precondition(MusicView.player.height(rows: 3) == 114 && MusicView.lyrics.height(rows: 3) == 172 && MusicView.words.height(rows: 1) == 172)
            precondition(MusicView.outputs.height(rows: 1) == 163 && MusicView.outputs.height(rows: 3) == 235)
            precondition(SectionID.music.title == (language == .en ? "Music" : "Музика"))
            let file = URL(fileURLWithPath: "Resources/\(language.rawValue).lproj/InfoPlist.strings")
            let data = try Data(contentsOf: file)
            prompts[language] = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
        }
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: URL(fileURLWithPath: "Info.plist")), format: nil)
        let permissions = (info as? [String: Any] ?? [:]).keys.filter { $0.hasSuffix("UsageDescription") }
        precondition(Set(permissions) == Set(["NSAppleEventsUsageDescription",
            "NSCalendarsFullAccessUsageDescription",
            "NSRemindersFullAccessUsageDescription",
            "NSContactsUsageDescription",
            "NSMicrophoneUsageDescription",
            "NSCameraUsageDescription",
            "NSAudioCaptureUsageDescription"]))
        for key in permissions {
            guard let uk = prompts[.uk]?[key], let en = prompts[.en]?[key], uk != en, !uk.isEmpty, !en.isEmpty
            else { fatalError("Missing permission translation for \(key)") }
        }
        print("PASS — language switching, saved language, locales, tab dimensions, permission descriptions")
    }
}
