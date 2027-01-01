import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// Only these Finder documents go to the lightweight viewer. In particular,
/// a Studio project, an animated GIF and an audio file have their own routes.
enum VideoFormat:String, CaseIterable {
    case mp4, m4v, mov

    static let playbackKey = "video.finderPlayback"
    var name:String { rawValue.uppercased() }
    var type:UTType? {
        switch self {
        case .mp4: return .mpeg4Movie
        case .m4v: return UTType("com.apple.m4v-video")
        case .mov: return .quickTimeMovie
        }
    }

    /// Finder assigns a type as a whole, including the QT and MPG4 aliases.
    var extensions:[String] { type?.tags[.filenameExtension] ?? [rawValue] }
    private static let supported = Set(allCases.flatMap(\.extensions).map { $0.lowercased() })

    static func accepts(_ url:URL) -> Bool {
        url.isFileURL && !url.hasDirectoryPath && supported.contains(url.pathExtension.lowercased())
    }

    /// Finder and AVFoundation disagree on .mpg4. Pass the container hint
    /// for this alias only and keep the original file URL in both windows.
    static func asset(_ url:URL,precise:Bool = false) -> AVURLAsset {
        var options = [String:Any]()
        if precise { options[AVURLAssetPreferPreciseDurationAndTimingKey] = true }
        if url.isFileURL,url.pathExtension.lowercased() == "mpg4" {
            options[AVURLAssetOverrideMIMETypeKey] = "video/mp4"
        }
        return AVURLAsset(url:url,options:options)
    }

    /// Launch Services may ask for consent separately for each type. A
    /// declined request must not hide the result for the other formats.
    @MainActor
    static func assign(_ selection:Set<VideoFormat>, to app:URL,
                       current:(UTType) -> URL?, set:(URL,UTType) async throws -> Void) async -> [VideoFormat] {
        var failed = [VideoFormat]()
        for format in allCases where selection.contains(format) {
            guard let type = format.type else { failed.append(format);continue }
            guard current(type)?.standardizedFileURL != app.standardizedFileURL else { continue }
            do {
                try await set(app,type)
                if current(type)?.standardizedFileURL != app.standardizedFileURL { failed.append(format) }
            } catch { failed.append(format) }
        }
        return failed
    }
}

@MainActor
enum VideoDefaults {
    static var title:String {
        tr("Відкривати за замовчуванням…","Open by default…","Открывать по умолчанию…")
    }

    private static var assigning = false

    static func choose() {
        guard !assigning, let window = NSApp.keyWindow, window.attachedSheet == nil else { return }
        let workspace = NSWorkspace.shared
        let app = Bundle.main.bundleURL.standardizedFileURL
        let alert = NSAlert()
        alert.messageText = tr("Відкривати відео в Notchly","Open videos in Notchly","Открывать видео в Notchly")
        alert.informativeText = tr("Вибери формати для подвійного клацання у Finder. Праворуч указано поточну програму.",
            "Choose which videos to open by double-clicking in Finder. The current app is shown on the right.",
            "Выбери форматы для двойного клика в Finder. Справа указано текущее приложение.")
        var choices = [(VideoFormat,NSButton)]()
        let rows = VideoFormat.allCases.map { format -> [NSView] in
            let current = format.type.flatMap { workspace.urlForApplication(toOpen:$0) }
            let assigned = current?.standardizedFileURL == app
            let title = format.extensions.map { $0.uppercased() }.joined(separator:" / ")
            let check = NSButton(checkboxWithTitle:title,target:nil,action:nil)
            check.state = format.type == nil ? .off:.on
            check.isEnabled = !assigned && format.type != nil
            let label = NSTextField(labelWithString:assigned ? "Notchly" : current?.deletingPathExtension().lastPathComponent ?? "—")
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = current?.path
            check.setAccessibilityHelp(label.stringValue)
            choices.append((format,check))
            return [check,label]
        }
        let list = NSGridView(views:rows)
        list.rowSpacing = 10
        list.column(at:0).width = 122
        list.column(at:1).xPlacement = .trailing
        list.frame.size = NSSize(width:290,height:list.fittingSize.height + 8)
        alert.accessoryView = list
        let isComplete = choices.allSatisfy { !$0.1.isEnabled }
        alert.addButton(withTitle:isComplete ? tr("Готово","Done","Готово") : tr("Призначити","Apply","Назначить"))
        if !isComplete { alert.addButton(withTitle:tr("Скасувати","Cancel","Отмена")) }
        alert.beginSheetModal(for:window) { response in
            guard response == .alertFirstButtonReturn, !isComplete else { return }
            let selection = Set(choices.compactMap { format,check in
                check.isEnabled && check.state == .on ? format:nil
            })
            guard !selection.isEmpty else { return }
            assigning = true
            Task { @MainActor in
                defer { assigning = false }
                let failed = await VideoFormat.assign(selection,to:app,current:{ workspace.urlForApplication(toOpen:$0) }) {
                    try await workspace.setDefaultApplication(at:$0,toOpen:$1)
                }
                guard !failed.isEmpty else { return }
                let warning = NSAlert()
                warning.messageText = tr("Не вдалося змінити програму","Couldn’t change the default app","Не удалось изменить приложение") + " · " + failed.map(\.name).joined(separator:", ")
                warning.informativeText = tr("У Finder вибери файл, натисни ⌘I та зміни програму для всіх файлів цього типу.",
                    "Select a file in Finder, press ⌘I, then use Open with and Change All.",
                    "Выбери файл в Finder, нажми ⌘I и смени приложение для всех файлов этого типа.")
                if window.isVisible { _ = await warning.beginSheetModal(for:window) }
            }
        }
    }
}
