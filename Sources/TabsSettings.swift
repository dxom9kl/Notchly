import SwiftUI

extension PanelOptions.Tabs.Style {
    var title: String {
        switch self {
        case .glass: tr("Скло", "Glass")
        case .pearl: tr("Перлина", "Pearl")
        case .line: tr("Лінія", "Line")
        }
    }
}

struct TabsSettings: SettingsPart {
    @ObservedObject var hub: Hub
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var tabs: PanelOptions.Tabs { hub.options.tabs }

    var body: some View {
        ZStack {
            Backdrop()
            NavPill(hub: hub, shelf: hub.shelf, downloads: hub.downloads, keys: hub.keys, preview: true)
                .foregroundStyle(.white).environment(\.colorScheme, .dark)
                .allowsHitTesting(false).accessibilityHidden(true)
                .animation(reduced || !hub.options.behavior.animations ? nil : Motion.page, value: tabs)
        }
        .frame(height: 86).clipShape(.rect(cornerRadius: 16))
        group {
            row(tr("Стиль вкладок", "Tab style")) {
                Picker(tr("Стиль вкладок", "Tab style"), selection: $hub.options.tabs.style) {
                    ForEach(PanelOptions.Tabs.Style.allCases, id: \.self) { style in
                        Text(style.title).tag(style)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 227)
            }
        }
        group {
            row(tr("Видимі вкладки", "Visible tabs"),
                tr("Вимкни непотрібні вкладки. Стрілки змінюють порядок у меню, свайпах і ⌘1–⌘9.",
                   "Turn off individual tabs below. The arrows reorder the menu, swipes and ⌘1–⌘9.")) {
                Text("\(tabs.visible.count) / \(tabs.order.count)").monospacedDigit().foregroundStyle(settingsAccent)
                Stepper(tr("Кількість вкладок", "Tab count"), value: Binding(
                    get: { hub.options.tabs.visible.count }, set: { hub.options.tabs.count($0) }
                ), in: 1...tabs.order.count).labelsHidden()
            }
            ForEach(tabs.order, id: \.self) { item in
                divider
                let on = !tabs.hidden.contains(item)
                HStack(spacing: 10) {
                    Image(systemName: item.glyph).frame(width: 26, height: 26)
                        .foregroundStyle(on ? settingsAccent : secondaryText)
                        .background(on ? settingsAccent.opacity(0.12) : surfaceColor, in: .rect(cornerRadius: 7))
                    Text(item.title)
                    Spacer()
                    if let index = NavPill.pages(hub).firstIndex(of: item) {
                        Text(verbatim: "⌘ \(index+1)").font(.system(size: 11)).foregroundStyle(secondaryText)
                    }
                    HStack(spacing: 5) {
                        step(item, -1)
                        step(item, 1)
                    }.controlSize(.small)
                    Toggle(item.title, isOn: Binding(
                        get: { !hub.options.tabs.hidden.contains(item) },
                        set: { hub.options.tabs.show(item, $0) }
                    )).labelsHidden().controlSize(.small).accessibilityLabel(item.title)
                        .disabled(on && tabs.visible.count == 1)
                }.frame(height: 40)
            }
        }
        group {
            toggle(tr("Назва активної вкладки", "Show the active tab name"), $hub.options.tabs.labels)
            divider
            toggle(tr("Кнопка закріплення", "Show pin button"), $hub.options.tabs.showPin,
                   tr("Правий клік на панелі вкладок відкриває це меню.", "Right-click the tab bar to return here."))
        }
    }

    private func step(_ item: SectionID, _ direction: Int) -> some View {
        let previous = direction < 0
        let label = previous ? tr("Посунути ліворуч", "Move left") : tr("Посунути праворуч", "Move right")
        return Button { hub.options.tabs.shift(item, by: direction) } label: {
            Image(systemName: previous ? "chevron.up" : "chevron.down").frame(width: 12)
        }.disabled((previous ? tabs.order.first : tabs.order.last) == item)
            .accessibilityLabel(item.title + " · " + label).help(label)
    }
}
