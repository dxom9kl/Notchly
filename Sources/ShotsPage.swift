import AppKit
import SwiftUI

/// The last pictures of the screen and the buttons for a new one.
struct ShotsPage: View {
    @ObservedObject var shots: Shots
    @ObservedObject var hub: Hub
    @State private var copied: String?

    var body: some View {
        VStack(spacing: 8) {
            PageHeader(symbol: SectionID.shots.glyph, title: SectionID.shots.title) {
                start(.area, "viewfinder", tr("Область", "Area"), hub.options.shots.area)
                start(.screen, "display", tr("Екран", "Screen"), hub.options.shots.screen)
                start(.words, "text.viewfinder", tr("Текст", "Text"), hub.options.shots.words)
            }
            if shots.items.isEmpty { empty } else {
                KeyScroll(keys: hub.keys, grid: KeyGrid(ids: shots.items.map { "shot:" + $0.id }, columns: max(1, shots.items.count)), axis: .horizontal, top: shots.items.first.map { "shot:" + $0.id }) {
                    LazyHStack(spacing: 8) {
                        ForEach(shots.items) { shot in
                            ShotCell(shots: shots, shot: shot, copied: $copied)
                                .keySpot("shot:" + shot.id, round: 13, mark: { shots.edit(shot) }, drop: { shots.remove(shot) }) { shots.copy(shot); copied = shot.id }
                                .id("shot:" + shot.id)
                        }
                    }
                }
            }
        }
        .frame(width: SectionID.contentWidth, height: SectionID.shots.contentHeight, alignment: .top)
        .onAppear(perform: shots.look)
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { copied = nil }
        }
    }

    private func start(_ kind: CaptureKind, _ symbol: String, _ title: String, _ keys: KeyCombo) -> some View {
        Button { shots.capture(kind) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(obLilac)
                Text(title).font(.system(size: 11.5, weight: .semibold))
            }.padding(.horizontal, 10).frame(height: 22).tile(in: Capsule()).contentShape(Capsule())
        }.buttonStyle(SoftAction()).help(title + "  " + keys.label).keySpot("shots." + symbol, first: kind == .area, round: 11) { shots.capture(kind) }
    }

    private var empty: some View {
        VStack(spacing: 7) {
            Image(systemName: shots.allowed ? "camera.viewfinder" : "lock.display").font(.system(size: 25)).foregroundStyle(obLilac)
            Text(shots.allowed ? tr("Зніми область, вікно або весь екран", "Capture an area, a window or the screen") : tr("Notchly ще не може знімати екран", "Notchly can’t capture the screen yet"))
                .font(.system(size: 14, weight: .semibold))
            Text(shots.allowed ? tr("Малюй на знімку, ховай зайве й копіюй. Останні знімки чекатимуть тут, їх можна перетягувати в інші програми.",
                                    "Draw on it, hide details and copy it. The last ones wait here, ready to be dragged into other apps.")
                 : tr("macOS один раз попросить дозвіл «Запис екрана». Знімки лишаються на твоєму Mac.", "macOS asks for the Screen Recording permission once. Your screenshots stay on this Mac."))
                .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.74)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(width: 390)
            let act = { shots.allowed ? shots.capture(.area) : shots.ask() }
            Button(action: act) {
                HStack(spacing: 7) {
                    Text(shots.allowed ? tr("Зробити знімок", "Take a screenshot") : tr("Дозволити…", "Allow…"))
                    if shots.allowed { Text(verbatim: hub.options.shots.area.label).foregroundStyle(.black.opacity(0.5)) }
                }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.black).padding(.horizontal, 14).frame(height: 27).background(.white, in: Capsule()).contentShape(Capsule())
            }.buttonStyle(SoftAction()).keySpot("shots.first", round: 14, act: act).padding(.top, 2)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One picture. A click copies it, and it can be dragged out like a file.
private struct ShotCell: View {
    @ObservedObject var shots: Shots
    let shot: Shot
    @Binding var copied: String?
    @State private var hovered = false
    @State private var image: CGImage?
    private static let ready = NSCache<NSString, CGImage>()
    private static let width: CGFloat = 172

    var body: some View {
        let done = copied == shot.id, picture = Self.ready.object(forKey: shot.id as NSString) ?? image
        VStack(alignment: .leading, spacing: 0) {
            Color.black.opacity(0.25)
                .overlay { if let picture { Image(decorative: picture, scale: 2).interpolation(.high).filling() } }
                .frame(width: Self.width, height: 114)
            HStack(spacing: 5) {
                Text(Self.age(shot.date))
                Spacer(minLength: 2)
                Text(verbatim: "\(Int(shot.size.width)) × \(Int(shot.size.height))").monospacedDigit()
            }
            .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 24)
        }
        .frame(width: Self.width, height: 138)
        .background(.white.opacity(hovered ? 0.05 : 0), in: .rect(cornerRadius: 13)).tile(in: .rect(cornerRadius: 13))
        .overlay {
            if done {
                VStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 22))
                    Text(tr("Скопійовано", "Copied")).font(.system(size: 11.5, weight: .semibold))
                }.foregroundStyle(obLilac).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.82))
            }
        }
        .clipShape(.rect(cornerRadius: 13))
        .overlay(ShotGrip(shots: shots, shot: shot, image: picture) { shots.copy(shot); copied = shot.id })
        .overlay(alignment: .topTrailing) {
            if hovered && !done {
                HStack(spacing: 1) {
                    action("pencil.tip", tr("Малювати", "Draw")) { shots.edit(shot) }
                    action("pin.fill", tr("Закріпити поверх вікон", "Pin above all windows")) { shots.pin(shot) }
                    action("folder", tr("Показати у Finder", "Show in Finder")) { shots.reveal(shot) }
                    action("trash", tr("У Смітник", "Move to Trash")) { shots.remove(shot) }
                }.padding(3).background(.black.opacity(0.78), in: Capsule()).padding(6)
            }
        }
        .onHover { hovered = $0 }
        .task(id: shot.id) {
            guard Self.ready.object(forKey: shot.id as NSString) == nil else { return }
            let url = shot.url
            let small = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                                                       kCGImageSourceThumbnailMaxPixelSize: 520] as CFDictionary)
            }.value
            guard let small, !Task.isCancelled else { return }
            Self.ready.setObject(small, forKey: shot.id as NSString)
            image = small
        }
        .help(shot.url.lastPathComponent)
        .accessibilityElement(children: .ignore).accessibilityLabel(shot.url.deletingPathExtension().lastPathComponent).accessibilityAddTraits(.isButton)
        .accessibilityAction { shots.copy(shot); copied = shot.id }
    }

    private func action(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).frame(width: 25, height: 20).contentShape(Rectangle())
        }.buttonStyle(SoftAction()).help(label).accessibilityLabel(label)
    }
    private static func age(_ date: Date) -> String {
        let minutes = Int(Date().timeIntervalSince(date) / 60)
        if minutes < 1 { return tr("Щойно", "Just now") }
        if minutes < 60 { return tr("\(minutes) хв тому", "\(minutes) min ago") }
        let locale = AppLanguage.current.locale
        return Calendar.current.isDateInToday(date) ? date.formatted(.dateTime.hour().minute().locale(locale)) : date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
    }
}

/// Clicks, drags and the menu of a picture. SwiftUI doesn't say when a drag is over, and until then the panel has to stay open.
private struct ShotGrip: NSViewRepresentable {
    let shots: Shots, shot: Shot, image: CGImage?
    let click: () -> Void
    func makeNSView(context: Context) -> ShotGripView { ShotGripView() }
    func updateNSView(_ view: ShotGripView, context: Context) { view.grip = self }
}

private final class ShotGripView: NSView, NSDraggingSource {
    var grip: ShotGrip?
    private var start: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseUp(with event: NSEvent) {
        if start != nil { grip?.click() }
        start = nil
    }
    override func mouseDragged(with event: NSEvent) {
        let place = event.locationInWindow
        guard let grip, let start, hypot(place.x - start.x, place.y - start.y) > 4 else { return }
        self.start = nil
        guard FileManager.default.fileExists(atPath: grip.shot.url.path) else { return grip.shots.look() }
        let point = convert(place, from: nil), item = NSDraggingItem(pasteboardWriter: grip.shot.url as NSURL)
        let width: CGFloat = 104, height = width * min(1.4, grip.shot.size.height / max(1, grip.shot.size.width))
        item.setDraggingFrame(CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height),
                              contents: grip.image.map { NSImage(cgImage: $0, size: CGSize(width: width, height: height)) } ?? NSWorkspace.shared.icon(forFile: grip.shot.url.path))
        NotificationCenter.default.post(name: .init("NotchlyHold"), object: true)
        beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        NotificationCenter.default.post(name: .init("NotchlyHold"), object: false)
    }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for (title, action) in [(tr("Скопіювати", "Copy"), #selector(copyShot)), (tr("Малювати", "Draw"), #selector(editShot)), (tr("Закріпити поверх вікон", "Pin above all windows"), #selector(pinShot)),
                                (tr("Показати у Finder", "Show in Finder"), #selector(revealShot)), (tr("У Смітник", "Move to Trash"), #selector(removeShot))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func copyShot() { grip?.click() }
    @objc private func editShot() { grip.map { $0.shots.edit($0.shot) } }
    @objc private func pinShot() { grip.map { $0.shots.pin($0.shot) } }
    @objc private func revealShot() { grip.map { $0.shots.reveal($0.shot) } }
    @objc private func removeShot() { grip.map { $0.shots.remove($0.shot) } }
}

/// Drops out of the notch when a picture has flown into it.
struct ShotCard: View {
    let news: ShotNews
    let still: Bool
    @State private var done = false

    var body: some View {
        HStack(spacing: 15) {
            ShotSample(news: news, width: 92, height: 62)
                .overlay(alignment: .bottomTrailing) {
                    if news.kind != .failed {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 19, weight: .bold)).symbolRenderingMode(.palette)
                            .foregroundStyle(.black, obGreen).background(.black, in: Circle().inset(by: -2)).offset(x: 6, y: 5)
                            .scaleEffect(done ? 1 : 0.1).opacity(done ? 1 : 0)
                    }
                }
                .scaleEffect(done || still ? 1 : 0.8)
            VStack(alignment: .leading, spacing: 4) {
                Text(news.title).font(.system(size: 14.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                Group {
                    if news.kind == .picture {
                        // The name of the folder stands there only if it fits.
                        ViewThatFits(in: .horizontal) {
                            Text(verbatim: news.detail)
                            Text(verbatim: news.detail.components(separatedBy: "  ·  ")[0])
                        }
                    } else { Text(verbatim: news.detail) }
                }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.66)).lineLimit(news.kind == .words ? 2 : 1)
            }
            Spacer(minLength: 4)
            if news.kind == .picture {
                HStack(spacing: 4) {
                    Text(SectionID.shots.title)
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
                }
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(obLilac).fixedSize()
                .padding(.horizontal, 11).frame(height: 27).background(obLilac.opacity(0.16), in: Capsule())
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 12)
        .frame(width: ChargeCard.size.width, height: ChargeCard.size.height)
        .accessibilityElement(children: .combine)
        .onAppear { withAnimation(still ? nil : .spring(response: 0.42, dampingFraction: 0.68).delay(0.12)) { done = true } }
    }
}

/// The picture, the color or a sign for text.
struct ShotSample: View {
    let news: ShotNews
    let width: CGFloat, height: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: height * 0.17)
        ZStack {
            switch news.kind {
            case .picture:
                Color.white.opacity(0.08)
                if let image = news.image { Image(nsImage: image).interpolation(.high).filling() }
            case .color: Color(nsColor: Self.color(news.detail))
            case .words:
                obLilac.opacity(0.16)
                Image(systemName: "text.viewfinder").font(.system(size: height * 0.42, weight: .medium)).foregroundStyle(obLilac)
            case .failed:
                obCoral.opacity(0.16)
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: height * 0.36)).foregroundStyle(obCoral)
            }
        }
        .frame(width: width, height: height).clipShape(shape).overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 1))
    }
    private static func color(_ hex: String) -> NSColor {
        let value = Clip.hex(hex) ?? 0
        return NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

/// How to take pictures and what happens to them.
struct ShotSettings: SettingsPart {
    @ObservedObject var hub: Hub
    @ObservedObject var shots: Shots
    @StateObject private var listener = KeyListener()

    var body: some View {
        ShotLesson()
        if !shots.allowed {
            group {
                row(tr("Запис екрана", "Screen Recording"), tr("Без цього дозволу macOS не дає знімати екран. Після нього Notchly перезапуститься.",
                                                                "macOS lets nobody capture the screen without it. Notchly restarts afterwards.")) {
                    Button(tr("Дозволити…", "Allow…"), action: shots.ask)
                }
            }
        }
        heading(tr("Гарячі клавіші", "Shortcuts"))
        group {
            shortcut(tr("Область або вікно", "Area or window"), tr("Екран завмирає, і ти вибираєш, що зняти.", "The screen freezes and you choose what to capture."), .area, \.area)
            divider
            shortcut(tr("Весь екран", "Whole screen"), nil, .screen, \.screen)
            divider
            shortcut(tr("Текст з екрана", "Text on the screen"), tr("Копіює слова з картинки, відео чи вікна.", "Copies words out of a picture, a video or a window."), .words, \.words)
        }
        heading(tr("Після знімка", "Afterwards"))
        group {
            toggle(tr("Малювати на знімку", "Draw on it"), $hub.options.shots.draws,
                   tr("Стрілки, текст, маркер і приховування. Без цього знімок готовий, щойно відпустиш мишку.",
                      "Arrows, text, a highlighter and hidden details. Without it a screenshot is ready when you release the mouse."))
            divider
            toggle(tr("Копіювати в буфер", "Copy to the clipboard"), $hub.options.shots.copies).disabled(!hub.options.shots.saves)
            divider
            toggle(tr("Зберігати файл", "Save a file"), $hub.options.shots.saves).disabled(!hub.options.shots.copies)
            if hub.options.shots.saves {
                divider
                row(tr("Папка", "Folder"), (shots.folder.path as NSString).abbreviatingWithTildeInPath) {
                    Button(tr("Показати", "Show")) { show() }
                    Button(tr("Вибрати…", "Choose…"), action: choose)
                }
            }
            divider
            toggle(tr("Показувати картку в чолці", "Show a card in the notch"), $hub.options.shots.card)
        }
        .onAppear(perform: shots.look)
    }

    private func shortcut(_ title: String, _ detail: String?, _ name: HotKeys.Name, _ path: WritableKeyPath<PanelOptions.Shots, KeyCombo>) -> some View {
        let combo = hub.options.shots[keyPath: path], taken = combo.belongsToSystem || hub.refusedKeys.contains(name)
        return row(title, taken ? tr("Цю комбінацію вже займає macOS або інша програма.", "macOS or another app already uses these keys.") : detail) {
            KeyRecorder(combo: Binding(get: { combo }, set: { new in
                // The same keys can't do two things.
                for other in [\PanelOptions.Shots.area, \.screen, \.words] where other != path && new.isSet && hub.options.shots[keyPath: other] == new { hub.options.shots[keyPath: other] = .none }
                hub.options.shots[keyPath: path] = new
            }), name: name, listener: listener)
        }
    }
    private func show() {
        try? FileManager.default.createDirectory(at: shots.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(shots.folder)
    }
    private func choose() {
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.canCreateDirectories = true
        dialog.prompt = tr("Вибрати", "Choose")
        if dialog.runModal() == .OK, let url = dialog.url { hub.options.shots.folder = url.path }
    }
}

/// Hears the next shortcut. Meanwhile the old ones rest, otherwise they would work instead of being heard.
/// It lets the keys go by itself when its window is closed, or nothing would reach Notchly any more.
@MainActor
final class KeyListener: ObservableObject {
    @Published private(set) var name: HotKeys.Name?
    private var monitor: Any?

    func start(_ name: HotKeys.Name, _ heard: @escaping (KeyCombo) -> Void) {
        stop()
        self.name = name
        NotificationCenter.default.post(name: .init("NotchlyKeysRest"), object: true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { stop() } else if let new = KeyCombo(code: event.keyCode, flags: event.modifierFlags) { heard(new); stop() } else { NSSound.beep() }
            return nil
        }
    }
    func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        name = nil
        NotificationCenter.default.post(name: .init("NotchlyKeysRest"), object: false)
    }
    deinit {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        NotificationCenter.default.post(name: .init("NotchlyKeysRest"), object: false)
    }
}

/// Shows a shortcut and learns a new one.
struct KeyRecorder: View {
    @Binding var combo: KeyCombo
    let name: HotKeys.Name
    @ObservedObject var listener: KeyListener

    var body: some View {
        let on = listener.name == name
        HStack(spacing: 6) {
            Button { on ? listener.stop() : listener.start(name) { combo = $0 } } label: {
                Text(on ? tr("Натисни клавіші…", "Press the keys…") : combo.isSet ? combo.label : tr("Не задано", "Not set"))
                    .font(.system(size: 13, weight: .semibold, design: on ? .default : .rounded)).foregroundStyle(on || combo.isSet ? AnyShapeStyle(settingsAccent) : AnyShapeStyle(secondaryText))
                    .padding(.horizontal, 13).frame(minWidth: 86).frame(height: 28)
                    .background(settingsAccent.opacity(on ? 0.2 : 0.1), in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(settingsAccent, lineWidth: on ? 1.5 : 0)).contentShape(Rectangle())
            }.buttonStyle(.plain).help(tr("Змінити комбінацію", "Change the shortcut"))
            Button { listener.stop(); combo = .none } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(secondaryText) }
                .buttonStyle(.plain).opacity(combo.isSet ? 1 : 0).disabled(!combo.isSet).help(tr("Прибрати комбінацію", "Remove the shortcut")).accessibilityLabel(tr("Прибрати комбінацію", "Remove the shortcut"))
        }.onDisappear(perform: listener.stop)
    }
}

/// A small picture of how it works: an area, a mark and the tools.
private struct ShotLesson: View {
    var body: some View {
        ZStack {
            Backdrop()
            RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.10)).frame(width: 214, height: 92).overlay {
                ZStack {
                    VStack(alignment: .leading, spacing: 7) {
                        Capsule().fill(.white.opacity(0.75)).frame(width: 78, height: 7)
                        Capsule().fill(.white.opacity(0.3)).frame(width: 128, height: 5)
                        Capsule().fill(.white.opacity(0.3)).frame(width: 104, height: 5)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(16)
                    ArrowSample().fill(Color(nsColor: Ink.red.color)).shadow(radius: 2)
                    Rectangle().strokeBorder(obLilac, lineWidth: 1.5)
                    ForEach(Array(Grip.allCases.enumerated()), id: \.offset) { _, grip in
                        Circle().fill(.white).overlay(Circle().strokeBorder(obLilac, lineWidth: 1.2)).frame(width: 7, height: 7)
                            .position(grip.place(on: CGRect(x: 0, y: 0, width: 214, height: 92)))
                    }
                }
            }.offset(y: -15)
            HStack(spacing: 11) {
                ForEach([Mark.Kind.arrow, .box, .pen, .marker, .text, .number, .blur], id: \.self) { kind in
                    Image(systemName: kind.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(kind == .arrow ? obLilac : .white)
                }
                Text(tr("Готово", "Done")).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.black).padding(.horizontal, 9).frame(height: 19).background(.white, in: Capsule())
            }.padding(.horizontal, 12).frame(height: 28).background(.black.opacity(0.66), in: Capsule()).offset(y: 55)
        }
        .foregroundStyle(.white).frame(height: 164).clipShape(.rect(cornerRadius: 16)).accessibilityHidden(true)
    }
    private struct ArrowSample: Shape {
        func path(in rect: CGRect) -> Path { Path(MarkPainter.arrow(from: CGPoint(x: rect.maxX - 22, y: rect.maxY - 15), to: CGPoint(x: rect.midX + 14, y: rect.midY - 1), line: 4)) }
    }
}
