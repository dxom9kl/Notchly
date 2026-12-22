import AppKit
import SwiftUI

// The colors of NotchlyMark.png, so the drawn clocks match the hamster.
private let ink = Color(.sRGB, red: 21/255, green: 19/255, blue: 26/255)
private let cream = Color(.sRGB, red: 244/255, green: 241/255, blue: 234/255)

extension ClockStyle {
    var title: String {
        switch self {
        case .sky: tr("Небо", "Sky")
        case .dial: tr("Циферблат", "Dial")
        case .hamster: tr("Хом’як", "Hamster")
        case .photo: tr("Своє фото", "Your photo")
        }
    }
}

struct HomeClock: View {
    let options: PanelOptions.Home
    let photo: NSImage?

    var body: some View {
        TimelineView(.everyMinute) { ClockFace(date: $0.date, options: options, photo: photo) }
    }
}

struct ClockFace: View {
    static let side: CGFloat = 86
    let date: Date
    let options: PanelOptions.Home
    let photo: NSImage?
    @Environment(\.locale) private var locale

    private var hour: Int { Calendar.current.component(.hour, from: date) }
    private var minute: Int { Calendar.current.component(.minute, from: date) }
    private var time: String {
        options.twelveHour ? date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "en_US")))
            : date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                       timeZone: .current, calendar: .current))
    }

    var body: some View {
        ZStack {
            switch options.clock {
            case .sky: sky
            case .dial: dial
            case .hamster: hamster
            case .photo:
                if let photo { picture(photo) } else { sky }
            }
        }
        .frame(width: Self.side, height: Self.side).clipShape(Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(time + ", " + date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale)))
    }

    // "12:42 PM" needs the same width as "12:42".
    private func digits(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> some View {
        Text(time).font(.system(size: options.twelveHour ? size * 2 / 3 : size, weight: weight, design: .rounded))
            .monospacedDigit().tracking(-0.7)
    }

    @ViewBuilder private func day(_ size: CGFloat) -> some View {
        if options.showDate {
            Text(date.formatted(.dateTime.month(.abbreviated).day().locale(locale))).font(.system(size: size, weight: .medium))
        }
    }

    // MARK: Sky

    private var skyColors: [Color] {
        switch hour {
        case 5..<9: [Color(red: 0.27, green: 0.29, blue: 0.56), Color(red: 0.95, green: 0.62, blue: 0.47)]
        case 9..<17: [Color(red: 0.16, green: 0.45, blue: 0.86), Color(red: 0.55, green: 0.79, blue: 0.96)]
        case 17..<21: [Color(red: 0.24, green: 0.17, blue: 0.45), Color(red: 0.90, green: 0.45, blue: 0.42)]
        default: [Color(red: 0.04, green: 0.06, blue: 0.17), Color(red: 0.17, green: 0.16, blue: 0.40)]
        }
    }

    private var sky: some View {
        let stars: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [(22, 20, 1.6), (61, 27, 1.2), (35, 11, 1.1),
                                                                (15, 60, 1.2), (70, 58, 1.5), (50, 74, 1.1)]
        return ZStack {
            LinearGradient(colors: skyColors, startPoint: .top, endPoint: .bottom)
            if !(5..<21).contains(hour) {
                ForEach(stars.indices, id: \.self) { index in
                    Circle().fill(.white.opacity(0.85)).frame(width: stars[index].size, height: stars[index].size)
                        .position(x: stars[index].x, y: stars[index].y)
                }
                Image(systemName: "moon.fill").font(.system(size: 11)).foregroundStyle(cream).position(x: 55, y: 15)
            }
            VStack(spacing: 1) {
                digits(21)
                day(10.5)
            }
            .foregroundStyle(.white).shadow(color: .black.opacity(0.35), radius: 2, y: 1).offset(y: 3)
        }
    }

    // MARK: Dial

    private var dial: some View {
        ZStack {
            Circle().fill(ink)
            Circle().strokeBorder(cream, lineWidth: 1.6)
            ForEach(0..<12, id: \.self) { mark in
                let quarter = mark.isMultiple(of: 3), length: CGFloat = quarter ? 7 : 4
                Capsule().fill(cream.opacity(quarter ? 1 : 0.5)).frame(width: quarter ? 2.4 : 1.4, height: length)
                    .offset(y: length / 2 - 37).rotationEffect(.degrees(Double(mark) * 30))
            }
            day(9).foregroundStyle(cream.opacity(0.6)).offset(y: 16)
            hand(width: 3.6, length: 21, angle: Double(hour) * 30 + Double(minute) / 2)
            hand(width: 2.3, length: 31, angle: Double(minute) * 6)
            Circle().fill(obLilac).frame(width: 6.5, height: 6.5)
        }
    }

    private func hand(width: CGFloat, length: CGFloat, angle: Double) -> some View {
        Capsule().fill(cream).frame(width: width, height: length)
            .offset(y: 1.5 - length / 2).rotationEffect(.degrees(angle))
    }

    // MARK: Hamster

    private var hamster: some View {
        ZStack {
            // Enlarged so that the ring in the artwork falls outside the clock.
            Image(nsImage: NotchlyMark.artwork).resizable().interpolation(.high)
                .frame(width: Self.side * 1.16, height: Self.side * 1.16).offset(y: 1)
                .frame(width: Self.side, height: Self.side)
            LinearGradient(stops: [.init(color: ink.opacity(0), location: 0.52), .init(color: ink, location: 0.73)],
                           startPoint: .top, endPoint: .bottom)
            digits(19, .bold).foregroundStyle(cream).offset(y: 24)
            Circle().strokeBorder(cream, lineWidth: 1.6)
        }
    }

    // MARK: Photo

    private func picture(_ photo: NSImage) -> some View {
        let scale = Self.side / min(photo.size.width, photo.size.height)
        let size = CGSize(width: photo.size.width * scale, height: photo.size.height * scale)
        let shift = 0.5 - options.photoPosition / 100
        return ZStack {
            Image(nsImage: photo).resizable().interpolation(.high).frame(width: size.width, height: size.height)
                .offset(x: (size.width - Self.side) * shift, y: (size.height - Self.side) * shift)
                .frame(width: Self.side, height: Self.side)
            // Keep the time low, so it doesn't cover a face in the middle of the photo.
            LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.4), .init(color: .black.opacity(0.72), location: 0.8)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                digits(18)
                day(9.5)
            }
            .foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            .offset(y: options.showDate ? 20 : 22)
            Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1)
        }
    }
}
