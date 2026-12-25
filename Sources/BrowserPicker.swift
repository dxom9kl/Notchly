import SwiftUI
import AppKit

struct BrowserPicker:SettingsPart {
    @ObservedObject var store:DockStore
    let profile:UUID
    let entry:DockEntry
    let browser:DockBrowser
    @State var choices:[DockBrowser.Profile]?
    @State private var loading = false
    private var current:String? { entry.options["profile"] }
    private var stale:Bool {
        guard let choices,let current else { return false }
        return !choices.contains { choice in
            choice.id == current && (entry.options["profileID"].map { $0 == choice.identity } ?? true)
        }
    }
    var body:some View {
        row(tr("Профіль браузера","Browser profile","Профиль браузера"),
            tr("Лише назви папок. Вкладки та історія залишаються у браузері.",
               "Only folder names are listed. Tabs and history stay in your browser.",
               "Только имена папок. Вкладки и история остаются в браузере.")) {
            Button(action:discover) {
                Label(choices == nil ? tr("Вибрати…","Choose…","Выбрать…"):tr("Оновити","Refresh"),systemImage:choices == nil ? "person.crop.circle":"arrow.clockwise")
            }.disabled(loading)
        }
        if let choices {
            if stale {
                Text(tr("Профіль видалено або замінено. Вибери знову.","Profile removed or replaced. Choose again.",
                        "Профиль удалён или заменён. Выбери заново.")).font(.callout).foregroundStyle(.orange)
            }
            if choices.isEmpty {
                Text(tr("Немає локальних профілів у стандартній папці.","No local profiles in the default folder.",
                        "В стандартной папке нет локальных профилей.")).foregroundStyle(.secondary).padding(.bottom,9)
            }
            choice(nil)
            ForEach(choices) { person in choice(person) }
        } else if let name = entry.profileLabel {
            HStack {
                Text(name).font(.callout)
                Spacer()
                Button(tr("Скинути","Reset")) { select(nil,copy:false) }.controlSize(.small)
            }.padding(.bottom,10)
        }
    }
    private func discover() {
        loading = true
        Task {
            choices = await Task.detached(priority:.utility) { [browser] in browser.profiles() }.value
            loading = false
        }
    }
    private func select(_ choice:DockBrowser.Profile?,copy:Bool) {
        var changed = false
        store.changeProfile(profile) { space in changed = space.browser(entry.id,profile:choice,copy:copy) }
        if !changed { store.notify(tr("Цей профіль уже в Dock.","This profile is already pinned.","Этот профиль уже закреплён.")) }
    }
    private func choice(_ choice:DockBrowser.Profile?) -> some View {
        let active = current == choice?.id && !stale
        let other = store.options.profiles.first(where:{ $0.id == profile })?.items.contains { item in
            item.id != entry.id && item.pinKey == entry.assigning(choice,asCopy:false).pinKey
        } ?? false
        return VStack(spacing:0) {
            divider
            HStack(spacing:11) {
                if let badge = choice?.badge { BrowserBadge(name:badge,side:23) }
                else { Image(systemName:"app").frame(width:23) }
                Text(choice?.id ?? tr("Останній використаний","Last used","Последний использованный")).font(.callout)
                Spacer(minLength:8)
                if active {
                    Image(systemName:"checkmark.circle.fill").foregroundStyle(.tint)
                } else if other {
                    Text(tr("У Dock","In Dock","В Dock")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Button(tr("Вибрати","Select","Выбрать")) { select(choice,copy:false) }
                    Button(tr("Закріпити окремо","Pin separately","Закрепить отдельно")) { select(choice,copy:true) }
                }
            }.padding(.vertical,8).controlSize(.small)
        }
    }
}

struct BrowserBadge:View {
    let name:String
    let side:CGFloat
    private let colors:[UInt32] = [0x1377ce,0x9a48d5,0xd4662d,0x199675,0xe43866,0x4449ba]
    var body:some View {
        Text(name).font(.system(size:side*0.56,weight:.bold,design:.rounded)).lineLimit(1)
            .minimumScaleFactor(0.44).foregroundStyle(.white)
            .frame(width:side,height:side)
            .background(Color(dock:colors[(Int(name) ?? 0)%colors.count]),in:Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.72),lineWidth:max(0.65,side*0.06)))
            .shadow(color:.black.opacity(0.3),radius:1.3,y:1)
    }
}
