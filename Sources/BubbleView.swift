import AppKit
import SwiftUI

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
        let scale = bubble.shown ? (bubble.targeted && !listed ? 1.13 : 1) : bubble.bursts ? 1.24 : 0.05
        ZStack {
            BubbleSpray(pops: bubble.pops)
            ZStack {
                shape.fill(.black.opacity(0.34)).blur(radius: 15).offset(y: 8).padding(4).allowsHitTesting(false)
                ZStack {
                    shape.fill(.clear).liquidGlass(in: shape, clear: !listed)
                    if !listed { drops.transition(.identity) }
                }
                .meltingGlass(16)
                shape.fill(.black.opacity(listed ? 0.34 : bubble.files.isEmpty ? 0.36 : 0.2)).allowsHitTesting(false)
                BubbleShine(shape: shape, size: size, round: !listed, lit: bubble.targeted)
                // What is inside comes and goes while the glass has room for it.
                BubbleHeart(bubble: bubble, owner: owner).frame(width: side, height: side)
                    .animation(listed ? .easeOut(duration: 0.1) : .easeOut(duration: 0.2).delay(0.16)) { $0.opacity(listed ? 0 : 1).scaleEffect(listed ? 1.3 : 1) }
                    .allowsHitTesting(!listed)
                if listed {
                    BubbleList(bubble: bubble, owner: owner).frame(width: size.width, height: size.height).clipShape(shape)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.17)), removal: .opacity.animation(.easeOut(duration: 0.07))))
                }
                knobs
            }
            .frame(width: size.width, height: size.height)
            .keyframeAnimator(initialValue: CGSize(width: 1, height: 1), trigger: owner.animated() ? bubble.drops : 0) { view, squash in
                view.scaleEffect(x: squash.width, y: squash.height)
            } keyframes: { _ in
                // The bubble swallows what falls into it.
                KeyframeTrack(\.width) { CubicKeyframe(1.13, duration: 0.09); SpringKeyframe(1, duration: 0.6, spring: .init(response: 0.26, dampingRatio: 0.38)) }
                KeyframeTrack(\.height) { CubicKeyframe(0.86, duration: 0.09); SpringKeyframe(1, duration: 0.6, spring: .init(response: 0.26, dampingRatio: 0.38)) }
            }
            .scaleEffect(scale, anchor: bubble.shown || bubble.bursts ? .center : mouse)
            .opacity(bubble.shown ? 1 : 0)
        }
        .position(x: bubble.middle.x - bubble.frame.minX, y: bubble.frame.maxY - bubble.middle.y)
        .foregroundStyle(.white).tint(obLilac).preferredColorScheme(.dark)
        .environment(\.locale, AppLanguage.current.locale)
    }

    private enum Knob: CaseIterable {
        case close, share, handle
        /// Where the small drop hangs, from the middle of the bubble.
        var place: CGSize {
            switch self {
            case .close: CGSize(width: 45, height: -45)
            case .share: CGSize(width: -45, height: -45)
            case .handle: CGSize(width: 0, height: 64)
            }
        }
        var size: CGSize { self == .handle ? CGSize(width: 42, height: 15) : CGSize(width: 28, height: 28) }
    }
    private var knobsShown: Bool { bubble.hovered && !bubble.listed && !bubble.files.isEmpty && !bubble.targeted && !bubble.away }

    /// The glass of the small drops. It parts from the bubble and flows back into it.
    private var drops: some View {
        ForEach(Knob.allCases, id: \.self) { knob in
            let out = knobsShown
            Capsule().fill(.clear).frame(width: knob.size.width, height: knob.size.height)
                .liquidGlass(in: Capsule(), clear: true)
                .animation(Self.knobSpring) {
                    $0.offset(out ? knob.place : CGSize(width: knob.place.width * 0.5, height: knob.place.height * 0.5)).opacity(out ? 1 : 0)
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
                case .handle:
                    Capsule().fill(.white.opacity(0.75)).frame(width: 20, height: 3.5).frame(width: 56, height: 24)
                        .overlay(FileGrip(owner: owner, files: { [] }, moves: true)).help(tr("Перетягни, щоб пересунути бульбашку", "Drag to move the bubble"))
                }
            }
            .buttonStyle(SoftAction())
            .background { Capsule().fill(.black.opacity(0.4)).frame(width: knob.size.width, height: knob.size.height) }
            .animation(Self.knobSpring) { $0.scaleEffect(knobsShown ? 1 : 0.5).opacity(knobsShown ? 1 : 0) }
            .offset(knob.place).allowsHitTesting(knobsShown)
        }
    }
}

/// Light on the glass: from the upper left, reflected below, with the colors of a soap bubble along the edge.
private struct BubbleShine: View {
    let shape: RoundedRectangle
    let size: CGSize
    let round: Bool
    /// Files hover over the bubble.
    let lit: Bool

    var body: some View {
        ZStack {
            shape.stroke(obLilac.opacity(lit ? 1 : 0.5), lineWidth: lit ? 11 : 7).blur(radius: lit ? 8 : 6).clipShape(shape).opacity(round ? 1 : 0.35)
            Group {
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .frame(width: size.width * 0.62, height: size.height * 0.27).blur(radius: 2).offset(y: -size.height * 0.325)
                Ellipse().fill(.white.opacity(0.5)).frame(width: size.width * 0.3, height: size.height * 0.06).blur(radius: 3.5).offset(y: size.height * 0.41)
            }.opacity(round ? 1 : 0)
            shape.stroke(AngularGradient(colors: [obLilac, .white, Color(red: 0.62, green: 0.86, blue: 1), .white.opacity(0.3), Color(red: 1, green: 0.72, blue: 0.86), obLilac.opacity(0.5), .white, obLilac],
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
                FilePile(files: bubble.files, pictures: bubble.pictures, side: 58)
                    .scaleEffect(bubble.away ? 0.82 : 1).opacity(bubble.away ? 0.25 : 1)
                    .transition(.scale(scale: 1.5).combined(with: .opacity))
                if bubble.files.count > 1 || bubble.arriving > 0 {
                    Text(verbatim: "\(bubble.files.count + bubble.arriving)").font(.system(size: 12, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                        .foregroundStyle(.black).padding(.horizontal, 6).frame(minWidth: 21, minHeight: 21).background(obLilac, in: Capsule())
                        .offset(x: 28, y: 28).transition(.scale.combined(with: .opacity))
                }
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.7), value: bubble.files)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if !bubble.files.isEmpty {
                FileGrip(owner: owner, files: owner.current, rim: 15, click: owner.toggleList)
                    .help(tr("Тягни звідси файли куди треба. Клік показує список, за край бульбашку можна пересунути.",
                             "Drag the files from here. A click shows the list, and the edge moves the bubble."))
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(tr("Бульбашка, файлів: \(bubble.files.count)", "Bubble, files: \(bubble.files.count)", "Файлов в пузырьке — \(bubble.files.count)"))
        .accessibilityAddTraits(.isButton).accessibilityAction { owner.toggleList() }
    }
}

/// The last three files, one on another.
private struct FilePile: View {
    let files: [URL]
    let pictures: [URL: NSImage]
    let side: CGFloat

    var body: some View {
        let top = Array(files.suffix(3))
        ZStack {
            ForEach(Array(top.enumerated()), id: \.element) { index, file in
                let depth = top.count - 1 - index
                FilePicture(image: pictures[file], side: side)
                    .rotationEffect(.degrees([0, -9, 8][depth])).offset(x: [0, -7, 7][depth], y: [0, -3, -2][depth])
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

/// All files with their names. Every one can be dragged on its own.
private struct BubbleList: View {
    @ObservedObject var bubble: Bubble
    let owner: BubbleController

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                FilePile(files: bubble.files, pictures: bubble.pictures, side: 27).frame(width: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(BubbleWords.count(bubble.files.count)).font(.system(size: 13, weight: .semibold))
                    Text(bubble.files.count > 1 ? tr("Тягни звідси всі разом", "Drag them all from here") : tr("Тягни файл звідси", "Drag the file from here"))
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.62))
                }.lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 13).frame(height: 52).contentShape(Rectangle())
            .overlay(FileGrip(owner: owner, files: owner.current, click: owner.closeList))
            .overlay(alignment: .trailing) {
                Button(action: owner.closeList) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 10.5, weight: .bold)).frame(width: 27, height: 27)
                        .background(.white.opacity(0.12), in: Circle())
                }.buttonStyle(SoftAction()).padding(.trailing, 12).help(tr("Згорнути в бульбашку", "Back to a bubble")).accessibilityLabel(tr("Згорнути", "Collapse"))
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(bubble.files, id: \.self) { BubbleRow(bubble: bubble, owner: owner, file: $0) }
                }
            }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 7) {
                action(tr("У «Файли»", "To Files"), "tray.and.arrow.down") { owner.shelve() }
                action("AirDrop", "dot.radiowaves.left.and.right") { owner.airDrop() }
                Button(action: owner.clear) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 32, height: 32).background(.white.opacity(0.12), in: Circle())
                }.buttonStyle(SoftAction()).help(BubbleWords.close(bubble.hasOwn)).accessibilityLabel(tr("Прибрати бульбашку", "Close the bubble"))
            }.padding(.horizontal, 12).frame(height: 52)
        }
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title)
            }.font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 32).background(.white.opacity(0.12), in: Capsule())
        }.buttonStyle(SoftAction())
    }
}

struct BubbleRow: View {
    static let height: CGFloat = 42
    @ObservedObject var bubble: Bubble
    let owner: BubbleController
    let file: URL
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 9) {
            FilePicture(image: bubble.pictures[file], side: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: file.lastPathComponent).font(.system(size: 12.5, weight: .medium)).truncationMode(.middle)
                Text(verbatim: file.deletingLastPathComponent().lastPathComponent).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
                    .opacity(file.path.hasPrefix(bubble.folder.path) ? 0 : 1)
            }.lineLimit(1)
            Spacer(minLength: 26)
        }
        .padding(.horizontal, 8).frame(height: Self.height - 3)
        .background(.white.opacity(hovered ? 0.11 : 0), in: .rect(cornerRadius: 12))
        .overlay(FileGrip(owner: owner, files: { owner.current().filter { $0 == file } }, click: { NSWorkspace.shared.open(file) }))
        .overlay(alignment: .trailing) {
            Button { owner.remove(file) } label: { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).frame(width: 26, height: 26).contentShape(Circle()) }
                .buttonStyle(SoftAction()).foregroundStyle(.white.opacity(hovered ? 0.85 : 0.35)).padding(.trailing, 6)
                .help(tr("Прибрати з бульбашки", "Remove from the bubble")).accessibilityLabel(tr("Прибрати \(file.lastPathComponent)", "Remove \(file.lastPathComponent)", "Убрать \(file.lastPathComponent)"))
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

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let grip, let superview else { return nil }
        let place = convert(point, from: superview)
        guard bounds.contains(place) else { return nil }
        // The corners around the round bubble belong to whatever is behind it.
        return grip.rim > 0 && hypot(place.x - bounds.midX, place.y - bounds.midY) > bounds.width / 2 ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        guard let grip else { return }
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
        dragged = grip.files()
        guard !dragged.isEmpty else { return }
        let place = convert(event.locationInWindow, from: nil)
        let items = dragged.map { file in
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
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
        context == .outsideApplication ? [.copy, .move, .link, .generic] : .copy
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        grip?.owner.dragFinished(dragged, operation)
        dragged = []
    }
}
