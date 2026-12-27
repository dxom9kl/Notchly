import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// One event feeds one card, including when it comes from the settings preview.
enum NotchCard: Equatable {
    case airpods(AirPods.Pair), power(PowerState), download(Downloads.File), agent(AgentReminder.News), shot(ShotNews)
    case volume(VolumeLevel), brightness(LightSource, Int), media(MediaCommand), input(String)
    case question([AgentQuestion]), sessions(Agent, multiple: Bool)

    typealias Kind = PanelOptions.Popups.Kind
    var kind: Kind {
        switch self {
        case .airpods: .airpods
        case .power: .power
        case .download: .download
        case .agent: .agent
        case .shot: .shot
        case .question, .sessions: .question
        case .volume: .volume
        case .brightness(let source, _): source == .display ? .display : .keyboard
        case .media: .media
        case .input: .input
        }
    }
    var isIndicator: Bool {
        switch self {
        case .volume, .brightness, .media, .input: true
        default: false
        }
    }

    func usesPanelSurface(_ options: PanelOptions.Popups) -> Bool {
        kind == .question || (!isIndicator && options.illustrations)
    }

    // Carry the layout in the value so both windows size their hit areas
    // before the content is shown, even as live sessions come and go.
    static func projectPreview(_ agent: Agent, in sessions: [AgentLiveSession]) -> Self? {
        let count = sessions.lazy.filter { $0.isProject(for: agent) }.prefix(2).count
        return count == 0 ? nil : .sessions(agent, multiple: count > 1)
    }

    var seconds: Double {
        switch self {
        case .airpods: 4.5
        case .power: 5.6
        case .download: 5
        case .agent, .question, .sessions: 6
        case .shot: 4.4
        case .volume, .brightness, .media, .input: 1.6
        }
    }

    static let compactSize = CGSize(width: 368, height: 66)

    func size(_ options: PanelOptions.Popups) -> CGSize {
        if case .sessions(_, let multiple) = self { return AgentSessionCard.size(multiple: multiple) }
        if case .question = self { return AgentQuestionCard.size }
        if !isIndicator && options.illustrations { return ChargeCard.size }
        return isIndicator ? CGSize(width: 296, height: 55) : Self.compactSize
    }
}

struct NotchCardView: View {
    let card: NotchCard
    let still: Bool
    var options = PanelOptions.Popups()
    var liveHamster = true

    var body: some View {
        if case .question(let questions) = card {
            AgentQuestionCard(questions: questions, still: still, liveHamster: liveHamster)
        } else if case .sessions(let agent, let multiple) = card {
            AgentSessionCard(agent: agent, multiple: multiple, still: still)
        } else if case .power(let state) = card, liveHamster || options.illustrations {
            // A compact HUD style should not turn off the live hamster.
            PowerCard(state: state, still: still, compact: !options.illustrations)
        } else if !card.isIndicator && options.illustrations {
            switch card {
            case .airpods(let pair):
                if let charge = pair.charge { ChargeCard(model: pair.model, charge: charge, liveHamster: liveHamster, still: still) }
            case .download(let file): DownloadCard(file: file, still: still)
            case .agent(let news): AgentNewsCard(news: news, still: still)
            case .shot(let news): ShotCard(news: news, still: still)
            default: EmptyView()
            }
        } else {
            PopupCard(card: card, style: options.style, still: still)
                .frame(width: card.size(options).width, height: card.size(options).height)
        }
    }
}

/// The volume on both sides of the camera, or on one line where there is no camera.
struct VolumeStrip: View {
    static let side: CGFloat = 130
    let level: VolumeLevel
    let camera: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: level.symbol).font(.system(size: 13, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                    .frame(width: 21, alignment: .leading)
                Text(level.muted ? tr("Без звуку", "Muted") : tr("Гучність", "Volume")).font(.system(size: 13, weight: .medium))
                    .contentTransition(.opacity).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }.padding(.leading, 20).frame(width: Self.side)
            Color.clear.frame(width: camera)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Capsule().fill(.white.opacity(0.2)).frame(width: 66, height: 5)
                    .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(level.percent == 0 ? 0 : 5, 66 * CGFloat(level.percent) / 100), height: 5) }
                Text(verbatim: String(level.percent)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                    .contentTransition(.numericText(value: Double(level.percent))).frame(width: 25, alignment: .trailing)
            }.padding(.trailing, 20).frame(width: Self.side)
        }
        .animation(.easeOut(duration: 0.13), value: level)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Гучність", "Volume")).accessibilityValue("\(level.percent)%")
    }
}

/// A file has arrived. A click opens it on the Files page.
private struct DownloadCard: View {
    let file: Downloads.File
    let still: Bool
    @State private var done = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(obBlue.opacity(0.10))
                Circle().stroke(PopupInk().opacity(0.13), lineWidth: 3.5)
                Circle().trim(from: 0, to: done ? 1 : 0.7)
                    .stroke(obBlue, style: StrokeStyle(lineWidth: 3.5, lineCap: .round)).rotationEffect(.degrees(-90))
                Image(nsImage: FileIcon.image(file.url)).resizable().interpolation(.high).frame(width: 38, height: 38)
            }
            .frame(width: 64, height: 64)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 19, weight: .bold)).symbolRenderingMode(.palette)
                    .foregroundStyle(.black, obGreen).background(.black, in: Circle().inset(by: -2))
                    .scaleEffect(done ? 1 : 0.1).opacity(done ? 1 : 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(file.url.lastPathComponent).font(.system(size: 14.5, weight: .semibold)).lineLimit(2).truncationMode(.middle)
                Text(([tr("Завантажено", "Downloaded")] + (file.size.map { [FileIcon.size($0)] } ?? [])).joined(separator: " · "))
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(PopupInk().opacity(0.66))
            }
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Text(SectionID.shelf.title)
                Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold))
            }
            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(PopupInk(obLilac, light: 0x493184)).fixedSize()
            .padding(.horizontal, 11).frame(height: 27).background(obLilac.opacity(0.16), in: Capsule())
        }
        .padding(.horizontal, 28).padding(.bottom, 12)
        .frame(width: ChargeCard.size.width, height: ChargeCard.size.height)
        .accessibilityElement(children: .combine)
        .onAppear { withAnimation(still ? nil : .spring(response: 0.5, dampingFraction: 0.7).delay(0.25)) { done = true } }
    }
}

/// Pictures and sizes of files without opening them.
enum FileIcon {
    static func image(_ url: URL) -> NSImage {
        NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data)
    }

    static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(AppLanguage.current.locale))
    }
}

/// The progress of a download as a ring. Without a known size a piece of it runs around.
struct DownloadRing: View {
    let share: Double?
    var side: CGFloat = 18
    var line: CGFloat = 2.6
    var arrow = true
    @State private var turns = false

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.2), lineWidth: line)
            Circle().trim(from: 0, to: share.map { max(0.02, $0) } ?? 0.28)
                .stroke(obBlue, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(share == nil && turns ? 270 : -90))
                .animation(share == nil ? .linear(duration: 1).repeatForever(autoreverses: false) : .linear(duration: 0.3), value: turns)
                .animation(.linear(duration: 0.3), value: share)
            if arrow { Image(systemName: "arrow.down").font(.system(size: side * 0.46, weight: .heavy)).foregroundStyle(obBlue) }
        }
        .frame(width: side - line, height: side - line).frame(width: side, height: side)
        .onAppear { turns = share == nil }
        .onChange(of: share == nil) { _, unknown in turns = unknown }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Завантаження", "Download") + (share.map { " \(Int($0 * 100))%" } ?? ""))
    }
}
