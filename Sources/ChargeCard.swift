import SwiftUI

let obCoral = Color(red: 1, green: 0.47, blue: 0.42)
private let mint = Color(red: 0.42, green: 0.87, blue: 0.62)

/// Drops out of the notch when AirPods connect and when their charge gets low.
struct ChargeCard: View {
    /// The part below the camera, at 100% of the panel size.
    static let size = CGSize(width: 424, height: 94)
    let model: AirPodsModel
    let charge: AirPodsCharge
    var liveHamster = false
    var still = false

    var body: some View {
        HStack(spacing: 13) {
            if liveHamster { LiveHamster(side: 68, mood: charge.isLow ? .asleep : .music, moves: !still) }
            else { Hamster(side: 68, headphones: true, asleep: charge.isLow) }
            VStack(alignment: .leading, spacing: 5) {
                Text(charge.isLow ? tr("Заряду мало", "Low battery") : model.rawValue)
                    .font(.system(size: 15.5, weight: .semibold))
                HStack(spacing: 5) {
                    Circle().fill(charge.isLow ? obCoral : mint).frame(width: 6, height: 6)
                    Text(note).font(.system(size: 11.5, weight: .medium)).foregroundStyle(PopupInk().opacity(0.66))
                }
            }.lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            ForEach(parts, id: \.symbol) { part in
                if let level = part.level { ChargeGauge(symbol: part.symbol, name: part.name, level: level) }
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 12)
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityElement(children: .combine)
    }

    private var note: String {
        guard charge.isLow else { return tr("Підключено", "Connected") }
        return model == .max ? tr("Час зарядити", "Time to charge", "Пора зарядить") : tr("Поклади в кейс", "Time to charge", "Положи в кейс")
    }

    private var parts: [(symbol: String, name: String, level: Int?)] {
        let pro = model == .pro
        return [("airpodsmax", tr("Заряд", "Charge"), charge.single),
                (pro ? "airpodpro.left" : "airpod.left", tr("Лівий", "Left"), charge.left),
                (pro ? "airpodpro.right" : "airpod.right", tr("Правий", "Right"), charge.right),
                (pro ? "airpodspro.chargingcase.wireless.fill" : "airpods.chargingcase.fill", tr("Кейс", "Case"), charge.box)]
    }
}

private struct ChargeGauge: View {
    let symbol: String, name: String, level: Int
    private var isLow: Bool { level <= AirPodsCharge.low }

    var body: some View {
        let labelInk = isLow ? PopupInk(obCoral, light: 0xa12731) : PopupInk()
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(PopupInk().opacity(0.15), lineWidth: 3.4)
                Circle().trim(from: 0, to: Double(level) / 100)
                    .stroke(isLow ? obCoral : obLilac, style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol).font(.system(size: symbol.contains("case") ? 14.5 : 20, weight: .medium))
                    .foregroundStyle(labelInk)
            }.frame(width: 38, height: 38).accessibilityHidden(true)
            Text(verbatim: "\(level)%").font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(labelInk)
                .opacity(isLow ? 1 : 0.88)
                .accessibilityLabel("\(name): \(level)%")
        }
    }
}
