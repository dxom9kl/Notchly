import SwiftUI

extension AgentUsage.Window {
    func left(at now: Date) -> String {
        let text = SystemLoad.percent(remaining(at: now))
        return tr("Лишилося \(text)","\(text) left","осталось \(text)")
    }

    /// The length of the limit: "5 годин", "тиждень".
    var title: String {
        switch minutes {
        case AgentUsage.week: return tr("Тиждень", "Week")
        case 43_200, 44_640: return tr("Місяць", "Month")
        case 1440: return tr("Доба", "Day")
        default: break
        }
        let hours = minutes / 60
        guard minutes % 60 == 0 else { return tr("\(minutes) хв","\(minutes) min","\(minutes) мин") }
        // Ukrainian counts 1 година, 2–4 години, 5 годин.
        let word = (11...14).contains(hours % 100) ? "годин" : [1: "година", 2: "години", 3: "години", 4: "години"][hours % 10] ?? "годин"
        return tr("\(hours) \(word)", hours == 1 ? "1 hour" : "\(hours) hours", "\(hours) ч")
    }

    /// When the limit starts again, in as few words as possible.
    func reset(from now: Date) -> String? {
        guard let resets, resets > now else { return nil }
        let locale = AppLanguage.current.locale
        if resets.timeIntervalSince(now) < 20 * 3600 { return resets.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits).locale(locale)) }
        if resets.timeIntervalSince(now) < 6 * 86_400 {
            return resets.formatted(.dateTime.weekday(.abbreviated).locale(locale)) + " " + resets.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits).locale(locale))
        }
        return resets.formatted(.dateTime.day().month(.abbreviated).locale(locale))
    }
}

extension AgentUsage.Money {
    var text: String { left.formatted(.currency(code: currency).presentation(.narrow).locale(AppLanguage.current.locale)) }
}

extension AgentUsage {
    static func color(_ used: Double) -> Color { used >= 0.9 ? obCoral : used >= 0.7 ? obAmber : obLilac }

    /// How long ago the agent said this. Fresh numbers need no remark.
    func age(at now: Date) -> String? {
        let minutes = Int(now.timeIntervalSince(seen) / 60)
        if minutes < 10 { return nil }
        if minutes < 60 { return tr("\(minutes) хв тому","\(minutes) min ago","\(minutes) мин назад") }
        if minutes < 24 * 60 { return tr("\(minutes / 60) год тому","\(minutes / 60) h ago","\(minutes / 60) ч назад") }
        return seen.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.current.locale))
    }
}
