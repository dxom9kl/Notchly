import SwiftUI

/// Content is shared between the live surface and the settings preview.
struct PopupContent {
    var title: String
    var detail: String?
    var symbol: String
    var tint: Color
    var percent: Int?

    static func make(_ card: NotchCard, theme:DockTheme? = nil) -> Self {
        var content = base(card)
        guard let theme,card.isIndicator else { return content }
        if theme.bright { content.tint = Color(dock:0x34336d) }
        else if theme.accentRGB != 0xffffff { content.tint = theme.accent }
        return content
    }

    private static func base(_ card: NotchCard) -> Self {
        switch card {
        case .question, .sessions:
            return .init(title: tr("Запитання", "Question"), symbol: "questionmark", tint: obLilac)
        case .volume(let level):
            return .init(title: level.muted ? tr("Без звуку", "Muted") : tr("Гучність", "Volume"),
                         symbol: level.symbol, tint: level.muted ? obCoral : obBlue, percent: level.percent)
        case .brightness(let source, let value):
            if source == .keyboard {
                return .init(title: tr("Підсвітка клавіш", "Keyboard light"), symbol: "light.max",
                             tint: obLilac, percent: value)
            }
            return .init(title: tr("Яскравість", "Brightness"), symbol: value < 50 ? "sun.min.fill" : "sun.max.fill",
                         tint: obAmber, percent: value)
        case .input(let language):
            return .init(title: language, symbol: "globe", tint: obBlue)
        case .media(let command):
            switch command {
            case .previous: return .init(title: tr("Попередня", "Previous track"), symbol: "backward.fill", tint: obLilac)
            case .next: return .init(title: tr("Наступна", "Next track"), symbol: "forward.fill", tint: obLilac)
            case .playPause: return .init(title: tr("Старт і пауза", "Play / pause"), symbol: "playpause.fill", tint: obLilac)
            }
        case .power(let state):
            let title = state.isFull ? tr("Заряджено", "Fully charged") : state.isCharging
                ? tr("Заряджання", "Charging") : tr("Живлення підключено", "Power connected")
            let watts = state.watts.map { tr("\($0) Вт","\($0) W","\($0) Вт") }
            let time = state.minutes.map { tr("\(PowerScene.duration($0)) до повного заряду","\(PowerScene.duration($0)) to full","До полной зарядки \(PowerScene.duration($0))") }
            let detail = [watts, time].compactMap { $0 }.joined(separator: " · ")
            return .init(title: title, detail: detail.isEmpty ? nil : detail, symbol: "bolt.fill",
                         tint: obGreen, percent: state.level)
        case .airpods(let pair):
            let charge = pair.charge
            let parts = [charge?.left.map { tr("Л \($0)%","L \($0)%","Л \($0)%") },
                         charge?.right.map { tr("П \($0)%","R \($0)%","П \($0)%") },
                         charge?.box.map { tr("Кейс \($0)%","Case \($0)%","Футляр \($0)%") }].compactMap { $0 }
            let low = charge?.isLow == true
            return .init(title: low ? tr("Низький заряд", "Low battery") : pair.model.rawValue,
                         detail: parts.isEmpty ? nil : parts.joined(separator: "   "),
                         symbol: pair.model == .max ? "airpodsmax" : pair.model == .pro ? "airpodspro" : "airpods",
                         tint: low ? obCoral : obLilac, percent: charge?.lowest)
        case .download(let file):
            let detail = [tr("Завантажено", "Downloaded"), file.size.map(FileIcon.size)].compactMap { $0 }.joined(separator: " · ")
            return .init(title: file.url.lastPathComponent, detail: detail, symbol: "arrow.down", tint: obGreen, percent: 100)
        case .shot(let news):
            return .init(title: news.title, detail: news.detail, symbol: news.kind == .words ? "text.viewfinder" : news.kind == .color ? "eyedropper" : news.kind == .failed ? "exclamationmark.triangle.fill" : "camera.viewfinder",
                         tint: news.kind == .failed ? obCoral : obLilac)
        case .agent(let news):
            let title: String
            switch news.kind {
            case .low: title = tr("залишок ліміту", "Remaining limit")
            case .out: title = tr("ліміт вичерпано", "Limit reached")
            case .back: title = tr("ліміт оновився", "Limit reset")
            }
            let now = Date()
            let time = news.kind == .back ? nil : news.window.reset(from: now).map { tr("оновиться \($0)","resets \($0)","обновление \($0)") }
            return .init(title: news.agent.name + " · " + title, detail: [news.window.title, time].compactMap { $0 }.joined(separator: " · "),
                         symbol: "sparkles", tint: news.kind == .back ? obGreen : obCoral,
                         percent: Int((news.window.remaining(at: now) * 100).rounded()))
        }
    }
}

/// The notch always has a black background, even in light system appearance.
struct PopupInk: ShapeStyle {
    let normal: Color
    let light: UInt32

    init(_ normal: Color = .white, light: UInt32 = 0x1b2235) {
        self.normal = normal
        self.light = light
    }

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.dockPopupTheme?.bright == true ? Color(dock: light) : normal
    }
}

struct PopupCard: View {
    let card: NotchCard
    let style: PanelOptions.Popups.Style
    let still: Bool
    @Environment(\.dockPopupTheme) private var theme

    var body: some View {
        let info = PopupContent.make(card,theme:theme)
        let fraction = CGFloat(info.percent ?? 0) / 100
        HStack(spacing: 12) {
            ZStack {
                if style == .ring, info.percent != nil {
                    Circle().stroke(info.tint.opacity(0.21), lineWidth: 3)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(info.tint.gradient, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90)).opacity(fraction > 0 ? 1 : 0)
                } else if style == .ring {
                    Circle().stroke(info.tint.opacity(0.55), lineWidth: 2)
                } else if info.percent == nil && style == .pixels {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(info.tint.opacity(0.16))
                } else {
                    Circle().fill(info.tint.opacity(0.14))
                }
                if case .agent(let news) = card {
                    AgentIcon(agent: news.agent, side: 20)
                } else if case .shot(let news) = card, news.kind == .picture || news.kind == .color {
                    ShotSample(news: news, width: 34, height: 34)
                } else {
                    Image(systemName: info.symbol)
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(PopupInk(info.tint, light: 0x34336d))
                        .contentTransition(still ? .identity : .symbolEffect(.replace))
                }
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: info.title)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85)
                        if let detail = info.detail {
                            Text(verbatim: detail)
                                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                .foregroundStyle(PopupInk().opacity(0.7)).lineLimit(1).minimumScaleFactor(0.82)
                        }
                    }
                    if info.percent != nil || info.detail != nil { Spacer(minLength: 1) }
                    if case .download = card {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(obGreen)
                    } else if let percent = info.percent {
                        Text(verbatim: "\(percent)%")
                            .font(.system(size: style == .ring ? 20 : 15, weight: .semibold, design: .rounded))
                            .monospacedDigit().contentTransition(.numericText(value: Double(percent)))
                            .foregroundStyle(PopupInk(info.tint, light: 0x34336d)).fixedSize()
                    }
                }
                if info.percent != nil && style != .ring {
                    PopupMeter(style: style, tint: info.tint, fraction: fraction)
                        .frame(height: style == .pixels ? 6 : 4)
                }
            }
        }
        .foregroundStyle(PopupInk())
        .padding(.top, 4).padding(.bottom, 13).padding(.horizontal, 32)
        .animation(still ? nil : .smooth(duration: 0.16), value: info.percent)
        .accessibilityElement(children: .combine)
    }
}

/// A static track and a single interpolated mask. No timer or continuous
/// animation is needed between presses, even for the segmented design.
struct PopupMeter: View {
    let style: PanelOptions.Popups.Style
    let tint: Color
    let fraction: CGFloat
    @Environment(\.dockPopupTheme) private var theme

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(PopupInk().opacity(0.18))
                LinearGradient(colors: [tint.opacity(0.72), tint, theme?.bright == true ? Color(dock: 0x34336d) : .white.opacity(0.92)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: geo.size.width * min(1, max(0, fraction)))
            }
            .mask {
                if style == .pixels {
                    Canvas { context, size in
                        let count = max(1, Int(size.width / 5))
                        let pitch = size.width / CGFloat(count)
                        var shape = Path()
                        for i in 0..<count {
                            let rect = CGRect(x: CGFloat(i) * pitch, y: 0, width: pitch - 1.55, height: size.height)
                            shape.addRoundedRect(in: rect, cornerSize: CGSize(width: 1.4, height: 1.4))
                        }
                        context.fill(shape, with: .color(.white))
                    }
                } else { Capsule() }
            }
        }
    }
}
