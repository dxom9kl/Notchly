import AppKit
import Combine
import UniformTypeIdentifiers

enum BubbleAction: Int, CaseIterable {
    case apps, folders, rename, convert, zip

    var title: String {
        switch self {
        case .apps: tr("Програми", "Apps", "Программы")
        case .folders: tr("Папки", "Folders", "Папки")
        case .rename: tr("Імена", "Rename", "Имена")
        case .convert: tr("Формат", "Convert", "Формат")
        case .zip: "ZIP"
        }
    }

    var label: String {
        switch self {
        case .apps: tr("Відкрити у програмі", "Open in app", "Открыть в приложении")
        case .folders: tr("Скопіювати в папку", "Copy to folder", "Скопировать в папку")
        case .rename: tr("Імена для надсилання", "Names for sharing", "Имена для отправки")
        case .convert: tr("Конвертувати зображення", "Convert images", "Конвертировать изображения")
        case .zip: tr("Створити ZIP…", "Create ZIP…", "Создать ZIP…")
        }
    }

    var symbol: String {
        switch self {
        case .apps: "square.grid.2x2"
        case .folders: "folder"
        case .rename: "character.cursor.ibeam"
        case .convert: "photo.on.rectangle.angled"
        case .zip: "doc.zipper"
        }
    }
}

/// A transfer belongs to the bubble even when its list is folded away.
/// Each action captures its files before showing a picker or awaiting a worker.
@MainActor
final class BubbleTools: ObservableObject {
    let routes: BubbleRoutes
    let bubble: Bubble
    var onEditing: (Bool) -> Void = { _ in }
    var editing: Bool { page == .rename || page == .zip }
    private(set) var editingFiles: [URL] = []
    @Published var page: BubbleAction? {
        didSet {
            if !editing { editingFiles = [] }
            if oldValue != page { onEditing(editing) }
        }
    }
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var results: [URL] = []
    @Published private(set) var failed = false
    private(set) var choosing = false
    private var task: Task<Void, Never>?
    private var sharing: NSSharingService?
    private(set) var dragTarget: URL?

    /// Keep the selection while the user picks a conversation in the target
    /// app. Clicking elsewhere or dismissing the hint ends the handoff.
    func keepsListOpen(in frontmost: URL?) -> Bool {
        if choosing || busy { return true }
        guard let dragTarget, let frontmost else { return false }
        return frontmost.standardizedFileURL.path == dragTarget.standardizedFileURL.path
    }

    init(routes: BubbleRoutes, bubble: Bubble) {
        self.routes = routes
        self.bubble = bubble
    }

    func dismiss() {
        guard !busy else { return }
        message = ""
        dragTarget = nil
        results = []
        failed = false
    }

    func cancel() { task?.cancel() }

    func shelfFailed() {
        dismiss()
        failed = true
        message = tr("Не вдалося додати до «Файлів»", "Couldn’t add to Files", "Не удалось добавить в «Файлы»")
    }

    func choose(_ action: BubbleAction, files: [URL]) {
        guard !files.isEmpty, !busy, !choosing else { return }
        dismiss()
        if action == .rename || action == .zip { editingFiles = files }
        page = page == action ? nil : action
    }

    func commit(_ draft: BubbleDraft) {
        guard !busy, editing, let title = draft.validText, draft.files == editingFiles,
              draft.zip == (page == .zip) else { return }
        let current = Set(bubble.checked())
        guard draft.files.allSatisfy(current.contains) else {
            page = nil
            failed = true
            message = tr("Файл зник. Перевір вибір", "File missing. Check your selection", "Файл пропал. Проверь выбор")
            bubble.received()
            return
        }
        if draft.zip {
            run("ZIP", success: "") { [bubble] in
                let archive = try await bubble.workspace.zip(draft.files, names: bubble.names, title: title)
                guard !Task.isCancelled, bubble.workspace.owns(archive) else {
                    bubble.workspace.remove(archive)
                    throw CancellationError()
                }
                bubble.add([archive], first: true)
                bubble.marked = [archive]
                bubble.received()
                return []
            }
        } else {
            bubble.applyNames(draft.edits)
            page = nil
        }
    }

    /// Each consumer receives URLs only at the moment of handoff. The user
    /// can edit names any number of times without writing to disk.
    func deliver(_ files: [URL], _ body: @escaping @MainActor ([URL]) -> Void) {
        guard !busy, !files.isEmpty else { return }
        guard files.contains(where: { bubble.names[$0] != nil }) else { body(files); return }
        run(tr("Підготовка", "Preparing", "Подготовка"), success: "") { [bubble] in
            let urls = try await bubble.workspace.prepare(files, names: bubble.names)
            try Task.checkCancellation()
            body(urls)
            return []
        }
    }

    /// Pinning a destination never sends files to it.
    func favorite(app: Bool, telegram: Bool = false) {
        guard let url = destination(app: app, prompt: tr("Закріпити", "Pin", "Закрепить")) else { return }
        if app && telegram {
            if routes.addTelegram(url) { dismiss() }
            else {
                failed = true
                message = tr("Вибери локальну програму", "Choose a local app", "Выбери локальное приложение")
            }
            return
        }
        if app { routes.pinApp(url) } else { routes.pinFolder(url) }
        let saved = app ? routes.apps : routes.folders
        if !saved.contains(where: { $0.path == url.resolvingSymlinksInPath().path }) {
            failed = true
            message = app ? tr("Вибери локальну програму", "Choose a local app", "Выбери локальное приложение") :
                tr("Вибери локальну папку", "Choose a local folder", "Выбери локальную папку")
        } else { dismiss() }
    }

    func route(_ files: [URL], app: Bool, to url: URL? = nil) {
        guard !files.isEmpty, !busy, !choosing else { return }
        let prompt = app ? tr("Відкрити", "Open", "Открыть") : tr("Копіювати", "Copy", "Копировать")
        guard let target = url ?? destination(app: app, prompt: prompt) else { return }
        if app {
            run(prompt) { [routes, bubble] in
                let outgoing = try await bubble.workspace.prepare(files, names: bubble.names)
                try await routes.open(outgoing, in: target)
                return []
            }
        } else {
            copy(files, to: target)
        }
    }

    func messageFiles(_ files: [URL], app: URL, copyForPaste: Bool? = nil) {
        guard !busy, !choosing, !files.isEmpty, routes.messengers.contains(app) else { return }
        if let copyForPaste {
            let hint = copyForPaste ? tr("Вибери чат і натисни ⌘V", "Choose a chat and press ⌘V", "Выбери чат и нажми ⌘V") :
                tr("Перетягни файли в чат", "Drag the files into a chat", "Перетащи файлы в чат")
            run(app.deletingPathExtension().lastPathComponent, success: hint) { [weak self, bubble] in
                let outgoing = copyForPaste ? try await bubble.workspace.prepare(files, names: bubble.names) : files
                let target = try await BubbleRoutes.validate(outgoing, in: app)
                try Task.checkCancellation()
                let opened = try await NSWorkspace.shared.openApplication(at: target, configuration: .init())
                try Task.checkCancellation()
                if copyForPaste {
                    let board = NSPasteboard.general
                    board.clearContents()
                    guard board.writeObjects(outgoing as [NSURL]) else { throw CocoaError(.fileWriteUnknown) }
                } else {
                    self?.dragTarget = opened.bundleURL ?? target
                }
                return []
            }
        } else {
            switch BubbleRoutes.handoff(for: app, files: files) {
            case .direct: route(files, app: true, to: app)
            case .compose:
                guard let service = NSSharingService(named: .composeMessage), service.canPerform(withItems: files) else {
                    return messageFiles(files, app: app, copyForPaste: false)
                }
                dismiss()
                deliver(files) { [weak self] outgoing in
                    self?.sharing = service
                    service.perform(withItems: outgoing)
                }
            case .manual: messageFiles(files, app: app, copyForPaste: false)
            }
        }
    }

    func copy(_ files: [URL], to folder: URL) {
        run(tr("Копіювання", "Copying", "Копирование")) { [bubble] in
            let outgoing = try await bubble.workspace.prepare(files, names: bubble.names)
            defer { for (source, copy) in zip(files, outgoing) where source != copy { bubble.workspace.remove(copy) } }
            return try await TransferCopies.copy(outgoing, to: folder)
        }
    }

    func convert(_ files: [URL], format: TransferImages.Format) {
        guard TransferImages.accepts(files),
              let folder = destination(app: false, prompt: tr("Зберегти", "Save", "Сохранить")) else { return }
        run(format.rawValue.uppercased()) { [bubble] in
            let outgoing = try await bubble.workspace.prepare(files, names: bubble.names)
            defer { for (source, copy) in zip(files, outgoing) where source != copy { bubble.workspace.remove(copy) } }
            return try await TransferImages.convert(outgoing, to: folder, format: format)
        }
    }

    private func destination(app: Bool, prompt: String) -> URL? {
        guard !busy, !choosing else { return nil }
        choosing = true
        defer { choosing = false }
        return pick(app: app, prompt: prompt)
    }

    private func pick(app: Bool, prompt: String) -> URL? {
        let picker = NSOpenPanel()
        picker.canChooseFiles = app
        picker.canChooseDirectories = !app
        picker.canCreateDirectories = !app
        picker.treatsFilePackagesAsDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = prompt
        picker.title = prompt
        if app {
            picker.allowedContentTypes = [.application]
            picker.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        }
        picker.level = .popUpMenu
        NSApp.activate(ignoringOtherApps: true)
        return picker.runModal() == .OK ? picker.url : nil
    }

    private func run(_ title: String, success: String? = nil, _ operation: @escaping @MainActor () async throws -> [URL]) {
        guard !busy else { return }
        dismiss()
        page = nil
        busy = true
        message = title + "…"
        task = Task { [weak self] in
            guard let self else { return }
            defer { busy = false; task = nil }
            do {
                try Task.checkCancellation()
                results = try await operation()
                guard !failed else { return }
                message = results.isEmpty ? (success ?? tr("Відкрито", "Opened", "Открыто")) :
                    (results.count == 1 ? results[0].lastPathComponent : BubbleWords.count(results.count))
            } catch let partial as TransferPartial {
                results = partial.completed
                failed = true
                message = tr("Збережено", "Saved", "Сохранено") + " \(results.count) · " + partial.underlying.localizedDescription
            } catch is CancellationError {
                message = tr("Скасовано", "Cancelled", "Отменено")
            } catch {
                failed = true
                message = Self.explanation(error)
            }
        }
    }

    private static func explanation(_ error: Error) -> String {
        guard let failure = error as? TransferImages.Failure else { return error.localizedDescription }
        switch failure {
        case .multipleFrames: return tr("Потрібні статичні зображення", "Choose still images", "Выбери статичные изображения")
        case .tooLarge: return tr("Зображення завелике", "Image too large", "Изображение слишком большое")
        case .unreadable: return tr("Не вдалося прочитати зображення", "Couldn’t read image", "Не удалось прочитать изображение")
        case .encoding: return tr("Спробуй інший формат", "Try another format", "Попробуй другой формат")
        }
    }
}
