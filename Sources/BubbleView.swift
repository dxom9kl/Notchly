import AppKit
import SwiftUI

extension Bubble {
    var glow: Color { theme.accentRGB == 0xffffff ? obLilac : theme.accent }
}

/// The bubble: a drop of glass with files in it. A click turns it into a list.
struct BubbleView: View {
    @ObservedObject var bubble: Bubble
    let owner: BubbleController
    private let side = BubbleController.side

    var body: some View {
        let listed = bubble.listed
        let size = listed ? BubbleController.listSize(bubble.files.count) : CGSize(width: side, height: side)
        let shape = RoundedRectangle(cornerRadius: listed ? 27 : side / 2, style: .circular)
        // Hidden, it is a small drop at the mouse. A bubble that bursts gets bigger instead.
        let mouse = UnitPoint(x: 0.5 + (bubble.origin.x - bubble.middle.x) / side, y: 0.5 - (bubble.origin.y - bubble.middle.y) / side)
        let fill = min(1, CGFloat(bubble.files.count) / 10)
        let scale: CGFloat = bubble.shown ? (listed ? 1 : bubble.targeted ? 1.13 : 1 + fill * 0.07) : bubble.bursts ? 1.24 : 0.05
        let pull = listed ? CGSize.zero : bubble.pull
        let stretch = (abs(pull.width) - abs(pull.height)) / 160
        ZStack {
            BubbleSpray(pops: bubble.pops)
            ZStack {
                shape.fill(.black.opacity(0.34)).blur(radius: 15).offset(y: 8).padding(4).allowsHitTesting(false)
                ZStack {
                    shape.fill(.clear).liquidGlass(in: shape, clear: !listed || bubble.theme.optical)
                    if !listed { drops.transition(.identity) }
                }
                .meltingGlass(16)
                shape.fill(.black.opacity(listed ? 0.34 : bubble.files.isEmpty ? 0.36 : 0.2)).allowsHitTesting(false)
                shape.fill(LinearGradient(colors: [bubble.glow.opacity(listed ? 0.105 : 0.18), .clear],
                                          startPoint: .topLeading, endPoint: .bottomTrailing)).allowsHitTesting(false)
                BubbleShine(shape: shape, size: size, round: !listed, lit: bubble.targeted, glow: bubble.glow)
                if !listed && owner.animated() {
                    BubbleRipple(drop: bubble.drops, glow: bubble.glow)
                }
                // What is inside comes and goes while the glass has room for it.
                BubbleHeart(bubble: bubble, owner: owner).frame(width: side, height: side)
                    .animation(listed ? .easeOut(duration: 0.1) : .easeOut(duration: 0.2).delay(0.16)) { $0.opacity(listed ? 0 : 1).scaleEffect(listed ? 1.3 : 1) }
                    .allowsHitTesting(!listed)
                if listed {
                    BubbleList(bubble: bubble, tools: owner.tools, owner: owner).frame(width: size.width, height: size.height).clipShape(shape)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.17)), removal: .opacity.animation(.easeOut(duration: 0.07))))
                }
                if !listed { BubbleJob(tools: owner.tools) }
                knobs
            }
            .frame(width: size.width, height: size.height)
            .keyframeAnimator(initialValue: CGSize(width: 1, height: 1), trigger: owner.animated() ? bubble.drops : 0) { view, squash in
                view.scaleEffect(x: listed ? 1 : squash.width, y: listed ? 1 : squash.height)
            } keyframes: { _ in
                // The bubble swallows what falls into it.
                KeyframeTrack(\.width) { CubicKeyframe(1.13, duration: 0.09); SpringKeyframe(1, duration: 0.6, spring: .init(response: 0.26, dampingRatio: 0.38)) }
                KeyframeTrack(\.height) { CubicKeyframe(0.86, duration: 0.09); SpringKeyframe(1, duration: 0.6, spring: .init(response: 0.26, dampingRatio: 0.38)) }
            }
            .scaleEffect(x: 1 + stretch, y: 1 - stretch)
            .offset(pull)
            .scaleEffect(scale, anchor: bubble.shown || bubble.bursts ? .center : mouse)
            .opacity(bubble.shown ? 1 : 0)
        }
        .position(x: bubble.middle.x - bubble.frame.minX, y: bubble.frame.maxY - bubble.middle.y)
        .foregroundStyle(.white).tint(bubble.glow).preferredColorScheme(.dark)
        .transaction { if !owner.animated() { $0.animation = nil; $0.disablesAnimations = true } }
        .environment(\.locale, AppLanguage.current.locale)
    }

    private enum Knob: CaseIterable {
        case close, share, apps, folders, handle
        /// Where the small drop hangs, from the middle of the bubble.
        var place: CGSize {
            switch self {
            case .close: CGSize(width: 45, height: -45)
            case .share: CGSize(width: -45, height: -45)
            case .apps: CGSize(width: -60, height: 19)
            case .folders: CGSize(width: 60, height: 19)
            case .handle: CGSize(width: 0, height: 64)
            }
        }
        var size: CGSize { self == .handle ? CGSize(width: 42, height: 15) : CGSize(width: 28, height: 28) }
    }
    private func position(_ knob: Knob) -> CGSize {
        knob == .handle && bubble.aboveDock ? CGSize(width: 0, height: -64) : knob.place
    }

    private var knobsShown: Bool { bubble.hovered && bubble.arriving == 0 && !bubble.listed && !bubble.files.isEmpty && !bubble.targeted && !bubble.away }

    /// The glass of the small drops. It parts from the bubble and flows back into it.
    private var drops: some View {
        ForEach(Knob.allCases, id: \.self) { knob in
            let out = knobsShown
            let place = position(knob)
            Capsule().fill(.clear).frame(width: knob.size.width, height: knob.size.height)
                .liquidGlass(in: Capsule(), clear: true)
                .animation(Self.knobSpring) {
                    $0.offset(out ? place : CGSize(width: place.width * 0.5, height: place.height * 0.5)).opacity(out ? 1 : 0)
                }
        }
    }
    private static let knobSpring = Animation.spring(response: 0.36, dampingFraction: 0.68)

    private var knobs: some View {
        ForEach(Knob.allCases, id: \.self) { knob in
            Group {
                switch knob {
                case .close:
                    Button(action: owner.clear) { Image(systemName: "xmark").font(.system(size: 10.5, weight: .bold)).frame(width: 28, height: 28).contentShape(Circle()) }
                        .help(BubbleWords.close(bubble.hasOwn)).accessibilityLabel(tr("Прибрати бульбашку", "Close the bubble"))
                case .share:
                    Button { owner.airDrop() } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 11, weight: .bold)).offset(y: -1).frame(width: 28, height: 28).contentShape(Circle()) }
                        .help(tr("Надіслати через AirDrop", "Send via AirDrop")).accessibilityLabel(tr("Надіслати через AirDrop", "Send via AirDrop"))
                case .apps, .folders:
                    let action: BubbleAction = knob == .apps ? .apps : .folders
                    Button { owner.tool(action) } label: {
                        Image(systemName: action.symbol).font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 28).contentShape(Circle())
                    }.help(action.label).accessibilityLabel(action.label)
                case .handle:
                    Capsule().fill(.white.opacity(0.75)).frame(width: 20, height: 3.5).frame(width: 56, height: 24)
                        .overlay(FileGrip(owner: owner, files: { [] }, moves: true)).help(tr("Перетягни, щоб пересунути бульбашку", "Drag to move the bubble"))
                }
            }
            .buttonStyle(SoftAction())
            .background { Capsule().fill(.black.opacity(0.4)).frame(width: knob.size.width, height: knob.size.height) }
            .animation(Self.knobSpring) { $0.scaleEffect(knobsShown ? 1 : 0.5).opacity(knobsShown ? 1 : 0) }
            .offset(position(knob)).allowsHitTesting(knobsShown)
        }
    }
}

private struct BubbleJob: View {
    @ObservedObject var tools: BubbleTools

    var body: some View {
        Group {
            if tools.busy { DownloadRing(share: nil, side: 95, line: 2) }
            else if !tools.message.isEmpty {
                Image(systemName: tools.failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(tools.failed ? Color.orange : Color.mint)
                    .background(.black, in: Circle()).offset(y: -38)
            }
        }.allowsHitTesting(false)
    }
}

private struct BubbleRipple: View {
    let drop: Int
    let glow: Color
    var body: some View {
        Circle().stroke(LinearGradient(colors: [.white, glow], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 3)
            .keyframeAnimator(initialValue: 0.0, trigger: drop) { content, progress in
                content.scaleEffect(0.2 + 0.78 * progress).opacity(sin(.pi * progress) * 0.8)
            } keyframes: { _ in
                MoveKeyframe(0)
                CubicKeyframe(1, duration: 0.45)
            }
            .allowsHitTesting(false)
    }
}

/// Light on the glass: from the upper left, reflected below, with the colors of a soap bubble along the edge.
private struct BubbleShine: View {
    let shape: RoundedRectangle
    let size: CGSize
    let round: Bool
    /// Files hover over the bubble.
    let lit: Bool
    let glow: Color

    var body: some View {
        ZStack {
            shape.stroke(glow.opacity(lit ? 1 : 0.5), lineWidth: lit ? 11 : 7).blur(radius: lit ? 8 : 6).clipShape(shape).opacity(round ? 1 : 0.35)
            Group {
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .frame(width: size.width * 0.62, height: size.height * 0.27).blur(radius: 2).offset(y: -size.height * 0.325)
                Ellipse().fill(.white.opacity(0.5)).frame(width: size.width * 0.3, height: size.height * 0.06).blur(radius: 3.5).offset(y: size.height * 0.41)
            }.opacity(round ? 1 : 0)
            shape.stroke(AngularGradient(colors: [glow, .white, Color(red: 0.62, green: 0.86, blue: 1), .white.opacity(0.3), Color(red: 1, green: 0.72, blue: 0.86), glow.opacity(0.5), .white, glow],
                                         center: .center, angle: .degrees(20)).opacity(lit ? 1 : 0.8), lineWidth: lit ? 2.2 : 1.3)
        }.allowsHitTesting(false)
    }
}

/// What is inside the round bubble: an invitation or a pile of files.
private struct BubbleHeart: View {
    @ObservedObject var bubble: Bubble
    let owner: BubbleController

    var body: some View {
        ZStack {
            if bubble.files.isEmpty, bubble.away || bubble.bursts {
                Color.clear
            } else if bubble.files.isEmpty {
                VStack(spacing: 5) {
                    if bubble.arriving > 0 { DownloadRing(share: nil, side: 30, line: 3) }
                    else {
                        Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 25, weight: .medium)).symbolEffect(.bounce, value: bubble.targeted)
                        Text(tr("Кидай сюди", "Drop here")).font(.system(size: 11, weight: .bold))
                    }
                }.shadow(color: .black.opacity(0.5), radius: 3, y: 1).transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                FilePile(files: bubble.selection, pictures: bubble.pictures, side: 58, fanned: bubble.hovered && !bubble.targeted && !bubble.listed)
                    .scaleEffect(bubble.away ? 0.82 : 1).opacity(bubble.away ? 0.25 : 1)
                    .transition(.scale(scale: 1.5).combined(with: .opacity))
                if bubble.arriving > 0 {
                    DownloadRing(share: nil, side: 21, line: 2).offset(x: -27, y: 27)
                }
                if bubble.selection.count > 1 {
                    Text(verbatim: "\(bubble.selection.count)").font(.system(size: 12, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                        .foregroundStyle(.black).padding(.horizontal, 6).frame(minWidth: 21, minHeight: 21).background(bubble.glow, in: Capsule())
                        .offset(x: 28, y: 28).transition(.scale.combined(with: .opacity))
                }
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.7), value: bubble.files)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if !bubble.files.isEmpty && !bubble.listed {
                FileGrip(owner: owner, files: owner.selectedFiles, rim: 15, click: owner.toggleList)
                    .help(tr("Тягни звідси файли куди треба. Клік показує список, за край бульбашку можна пересунути.",
                             "Drag the files from here. A click shows the list, and the edge moves the bubble."))
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(tr("Бульбашка, файлів: \(bubble.selection.count)", "Bubble, files: \(bubble.selection.count)", "Файлов в пузырьке — \(bubble.selection.count)"))
        .accessibilityAddTraits(.isButton).accessibilityAction { owner.toggleList() }
    }
}

/// The last three files, one on another.
struct FilePile: View {
    let files: [URL]
    let pictures: [URL: NSImage]
    let side: CGFloat
    var fanned = false

    var body: some View {
        let top = Array(files.suffix(3))
        ZStack {
            ForEach(Array(top.enumerated()), id: \.element) { index, file in
                let depth = top.count - 1 - index
                FilePicture(image: pictures[file], side: side)
                    .rotationEffect(.degrees((fanned ? [0, -23, 22] : [0, -9, 8])[depth]))
                    .offset(x: (fanned ? [0, -19, 19] : [0, -7, 7])[depth], y: (fanned ? [5, -5, -4] : [0, -3, -2])[depth])
                    .animation(.spring(response: 0.32, dampingFraction: 0.76), value: fanned)
                    .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
            }
        }
    }
}

struct FilePicture: View {
    let image: NSImage?
    let side: CGFloat

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() }
            else { Image(systemName: "doc.fill").font(.system(size: side * 0.6)).foregroundStyle(.white.opacity(0.8)) }
        }.frame(width: side, height: side)
    }
}

/// Small drops that fly apart when the bubble bursts.
private struct BubbleSpray: View {
    let pops: Int

    var body: some View {
        Color.clear.frame(width: 1, height: 1).keyframeAnimator(initialValue: 0.0, trigger: pops) { view, time in
            view.overlay {
                ForEach(0..<11, id: \.self) { index in
                    let angle = Double(index) / 11 * 2 * .pi + 0.3, far = 46 + time * (26 + Double(index * 37 % 17)), dot = 5.0 + Double(index * 5 % 5)
                    Circle().fill(LinearGradient(colors: [.white, obLilac.opacity(0.7)], startPoint: .top, endPoint: .bottom)).frame(width: dot, height: dot)
                        .scaleEffect(1 - 0.75 * time).offset(x: cos(angle) * far, y: sin(angle) * far)
                }.opacity(time > 0 ? 1 - time * time : 0)
            }
        } keyframes: { _ in
            LinearKeyframe(0.01, duration: 0.01)
            CubicKeyframe(1, duration: 0.4)
            MoveKeyframe(0)
        }.allowsHitTesting(false)
    }
}

struct BubbleRow: View {
    static let height: CGFloat = 42
    @ObservedObject var bubble: Bubble
    let owner: BubbleController
    let file: URL
    @State private var hovered = false

    var body: some View {
        let temporary = bubble.workspace.owns(file)
        HStack(spacing: 9) {
            Color.clear.frame(width: 20)
            if temporary {
                Image(systemName: "doc.zipper").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(bubble.glow).frame(width: 30, height: 30)
                    .background(bubble.glow.opacity(0.14), in: .rect(cornerRadius: 8))
            } else {
                FilePicture(image: bubble.pictures[file], side: 30)
                    .onAppear { bubble.row(file, visible: true) }
                    .onDisappear { bubble.row(file, visible: false) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: bubble.displayName(file)).font(.system(size: 12.5, weight: .medium)).truncationMode(.middle)
                if temporary {
                    Text(tr("Тимчасовий ZIP", "Temporary ZIP", "Временный ZIP")).font(.system(size: 10.5)).foregroundStyle(bubble.glow)
                } else if bubble.names[file] != nil {
                    Text(verbatim: file.lastPathComponent).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55)).truncationMode(.middle)
                } else if !bubble.isOwn(file) {
                    Text(verbatim: file.deletingLastPathComponent().lastPathComponent).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
                }
            }.lineLimit(1)
            Spacer(minLength: 26)
        }
        .padding(.horizontal, 8).frame(height: Self.height - 3)
        .background(bubble.marked.contains(file) ? bubble.glow.opacity(0.17) : .white.opacity(hovered ? 0.11 : 0), in: .rect(cornerRadius: 12))
        .overlay(FileGrip(owner: owner, files: {
            bubble.marked.contains(file) ? owner.selectedFiles() : owner.current().filter { $0 == file }
        }, click: {
            if temporary {
                // Opening a ZIP would launch Archive Utility and extract another copy.
                bubble.marked = [file]
                owner.tools.dismiss()
            } else { NSWorkspace.shared.open(file) }
        }))
        .overlay(alignment: .leading) {
            let marked = bubble.marked.contains(file)
            Button {
                if marked { bubble.marked.remove(file) } else { bubble.marked.insert(file) }
                owner.tools.dismiss()
            } label: {
                Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(marked ? bubble.glow : .white.opacity(0.45))
                    .frame(width: 36, height: 34).contentShape(Rectangle())
            }.buttonStyle(SoftAction()).accessibilityLabel((marked ? tr("Зняти вибір", "Deselect", "Снять выбор") : tr("Вибрати", "Select", "Выбрать")) + " " + bubble.displayName(file))
        }
        .overlay(alignment: .trailing) {
            Button { owner.remove(file) } label: { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).frame(width: 26, height: 26).contentShape(Circle()) }
                .buttonStyle(SoftAction()).foregroundStyle(.white.opacity(hovered ? 0.85 : 0.35)).padding(.trailing, 6)
                .help(tr("Прибрати з бульбашки", "Remove from the bubble")).accessibilityLabel(tr("Прибрати \(bubble.displayName(file))", "Remove \(bubble.displayName(file))", "Убрать \(bubble.displayName(file))"))
        }
        .padding(.horizontal, 8).frame(height: Self.height)
        .onHover { hovered = $0 }
        .help(file.path)
    }
}

enum BubbleWords {
    static func close(_ own: Bool) -> String {
        own ? tr("Прибрати бульбашку. Оригінали лишаться на місці, а картинки без файлу підуть у Смітник.", "Close the bubble. Originals stay where they are, pictures without a file go to the Trash.")
            : tr("Прибрати бульбашку. Файли лишаться на місці.", "Close the bubble. The files stay where they are.")
    }

    static func count(_ number: Int) -> String {
        // 1 файл, 2 файли, 5 файлів
        let word = (11...14).contains(number % 100) ? "файлів" : [1: "файл", 2: "файли", 3: "файли", 4: "файли"][number % 10] ?? "файлів"
        let ru = word == "файл" ? "файл" : word == "файли" ? "файла" : "файлов"
        return tr("\(number) \(word)", number == 1 ? "1 file" : "\(number) files", "\(number) \(ru)")
    }
}

/// A place that files can be dragged out of. A click, a right click and moving the bubble by its edge go here too.
struct FileGrip: NSViewRepresentable {
    let owner: BubbleController
    let files: () -> [URL]
    /// The width of the edge that moves the bubble.
    var rim: CGFloat = 0
    /// Moves the bubble from everywhere.
    var moves = false
    var click: () -> Void = {}

    func makeNSView(context: Context) -> FileGripView { FileGripView() }
    func updateNSView(_ view: FileGripView, context: Context) { view.grip = self }
}

@MainActor
final class FileGripView: NSView, NSDraggingSource {
    var grip: FileGrip?
    private enum Press { case none, files, move }
    private var press = Press.none
    private var start = CGPoint.zero
    private var dragged: [URL] = []
    private var copyOnly = false
    private var sentToShelf = false
    private var dragRound = 0

    /// An internal drop is acknowledged to AppKit immediately. The source only
    /// releases its files once the shelf has published every temporary copy.
    func sendToShelf(_ urls: [URL], owner: IslandController) {
        sentToShelf = true
        let files = dragged, temporary = copyOnly, controller = owner.bubble
        let session = dragRound
        guard controller.bubble.round == session else { return }
        owner.drop(urls) { accepted in
            guard controller.bubble.round == session else { return }
            let complete = accepted == Set(urls)
            if !complete { controller.tools.shelfFailed() }
            controller.dragFinished(files, complete ? .copy : [], temporary: temporary, session: session)
        }
    }
    private var gesture = 0

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let grip, let superview else { return nil }
        if grip.moves && (!grip.owner.bubble.hovered || grip.owner.bubble.listed) { return nil }
        let place = convert(point, from: superview)
        guard bounds.contains(place) else { return nil }
        // The corners around the round bubble belong to whatever is behind it.
        return grip.rim > 0 && hypot(place.x - bounds.midX, place.y - bounds.midY) > bounds.width / 2 ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        guard let grip else { return }
        gesture &+= 1
        start = NSEvent.mouseLocation
        let place = convert(event.locationInWindow, from: nil)
        let edge = grip.rim > 0 && hypot(place.x - bounds.midX, place.y - bounds.midY) > bounds.width / 2 - grip.rim
        press = grip.moves || edge ? .move : .files
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip, press != .none else { return }
        let mouse = NSEvent.mouseLocation, step = CGSize(width: mouse.x - start.x, height: mouse.y - start.y)
        if press == .move {
            start = mouse
            grip.owner.move(by: step)
            return
        }
        guard hypot(step.width, step.height) > 4 else { return }
        press = .none
        guard !grip.owner.tools.busy else { return }
        let files = grip.files(), token = gesture
        guard !files.isEmpty else { return }
        grip.owner.tools.deliver(files) { [weak self] urls in
            guard let self, self.gesture == token, self.window?.isVisible == true,
                  NSEvent.pressedMouseButtons & 1 != 0 else { return }
            self.startDrag(grip, event: event, files: files, outgoing: urls)
        }
    }

    private func startDrag(_ grip: FileGrip, event: NSEvent, files: [URL], outgoing: [URL]) {
        dragRound = grip.owner.bubble.round
        dragged = files
        copyOnly = files != outgoing || files.contains { grip.owner.bubble.workspace.owns($0) }
        let place = convert(event.locationInWindow, from: nil)
        let items = zip(files, outgoing).map { file, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(NSRect(x: place.x - 28, y: place.y - 28, width: 56, height: 56), contents: grip.owner.bubble.pictures[file] ?? NSWorkspace.shared.icon(forFile: file.path))
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .stack
        session.animatesToStartingPositionsOnCancelOrFail = true
        grip.owner.dragBegan()
    }

    override func mouseUp(with event: NSEvent) {
        defer { press = .none }
        guard let grip else { return }
        let mouse = NSEvent.mouseLocation
        if press == .move { grip.owner.moved() }
        if press == .files, hypot(mouse.x - start.x, mouse.y - start.y) <= 4 { grip.click() }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let grip, !grip.moves else { return }
        let files = grip.files()
        guard !files.isEmpty else { return }
        NSMenu.popUpContextMenu(grip.owner.menu(for: files), with: event, for: self)
    }

    /// Other apps decide like with any file: the Finder moves it on the same disk and copies it with Option.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        !copyOnly && context == .outsideApplication ? [.copy, .move, .link, .generic] : .copy
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if !sentToShelf { grip?.owner.dragFinished(dragged, operation, temporary: copyOnly, session: dragRound) }
        sentToShelf = false
        copyOnly = false
        dragged = []
    }
}
