import SwiftUI

struct PinWidgetAction: View {
    let entry: DockEntry
    let profile: DockProfile
    @ObservedObject private var desktop = DesktopWidgets.shared

    var body: some View {
        if let pin = desktop.pins.first(where:{ $0.entry.id == entry.id }) {
            Button { desktop.remove(pin.id) } label: {
                Label(tr("Прибрати з робочого столу","Remove from desktop","Убрать с рабочего стола"),systemImage:"pin.slash")
            }
        } else {
            Button { desktop.pin(entry,profile:profile) } label: {
                Label(tr("На робочий стіл","Pin to desktop","На рабочий стол"),systemImage:"pin")
            }
        }
    }
}

struct DesktopWidgetSettings: SettingsPart {
    let profile: DockProfile
    @ObservedObject private var desktop = DesktopWidgets.shared
    @State private var expanded = false
    private var title: String { tr("Робочий стіл","Desktop widgets","Виджеты на рабочем столе") }
    private var add: String { tr("Додати","Add","Добавить") }
    private var info: String {
        if desktop.presentationHidden { return tr("Приховано на час показу","Hidden during presentation","Скрыты на время показа") }
        return tr("Перетягуй віджети по столу. Правий клік по віджету в Dock закріпить його копію.",
                  "Drag widgets on the desktop. Right-click a Dock widget to pin a copy.",
                  "Перетаскивай виджеты по рабочему столу. Закрепить копию можно правым кликом по виджету в Dock.")
    }
    var body: some View {
        group {
            row(title,info) {
                if !desktop.pins.isEmpty {
                    Toggle(tr("Показувати","Show","Показывать"),isOn:Binding(get:{ !desktop.hidden },set:{desktop.hidden = !$0}))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(desktop.presentationHidden)
                }
                Menu {
                    ForEach(DockGroup.allCases) { group in
                        Menu(group.title) {
                            ForEach(DockWidget.allCases.filter { $0.group == group }) { widget in
                                Button {
                                    desktop.pin(.widget(widget),profile:profile)
                                    expanded = true
                                } label: { Label(widget.label,systemImage:widget.symbol) }
                            }
                        }
                    }
                } label: { Label(add,systemImage:"plus") }.fixedSize()
            }
            if !desktop.pins.isEmpty {
                divider
                DisclosureGroup(isExpanded:$expanded) {
                    ForEach(desktop.pins) { pin in
                        HStack(spacing:10) {
                            Image(systemName:pin.entry.glyph).frame(width:22).foregroundStyle(settingsAccent)
                            Text(pin.entry.label).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Slider(value:Binding(get:{pin.scale},set:{desktop.resize(pin.id,scale:$0)}),
                                   in:0.65...2,step:0.05)
                                .frame(width:110).accessibilityLabel(tr("Розмір","Size","Размер"))
                            Text("\(Int((pin.scale*100).rounded()))%").monospacedDigit().frame(width:43)
                            Button { desktop.reveal(pin.id) } label: { Image(systemName:"scope") }
                                .help(tr("Знайти","Locate","Найти")).disabled(desktop.presentationHidden)
                            Button { desktop.remove(pin.id) } label: { Image(systemName:"minus.circle") }
                                .help(tr("Прибрати з робочого столу","Remove from desktop","Убрать с рабочего стола"))
                        }.controlSize(.small).padding(.vertical,4)
                    }
                } label: {
                    Text(tr("Закріплено","Pinned","Закреплено")+" · \(desktop.pins.count)").font(.callout)
                }.padding(.vertical,9)
            }
        }
    }
}
