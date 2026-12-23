import SwiftUI

extension MenuBarPins.Place {
    var title: String {
        switch self {
        case .left: tr("Ліворуч", "Left")
        case .popup: tr("У вікні", "Popup")
        case .right: tr("Праворуч", "Right")
        }
    }
    var symbol: String {
        switch self {
        case .left: "arrow.left"
        case .popup: "square.grid.2x2"
        case .right: "arrow.right"
        }
    }
}

extension PanelOptions.MenuBar.Style {
    var title: String {
        switch self {
        case .strip: tr("Значки", "Icons")
        case .grid: tr("Сітка", "Grid")
        case .list: tr("Список", "List")
        }
    }
    var symbol: String {
        switch self {
        case .strip: "circle.grid.3x3.fill"
        case .grid: "square.grid.2x2.fill"
        case .list: "list.bullet"
        }
    }
}

struct ShortcutSearch: View {
    @Binding var query: String
    var placeholder: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder, text: $query).textFieldStyle(.plain)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel(tr("Очистити пошук", "Clear search"))
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(surfaceColor, in: .rect(cornerRadius: 8))
    }
}

struct MenuBarIconPicker: SettingsPart {
    @ObservedObject var tray: MenuBarIcons
    let animated: Bool
    @State private var filter = ""
    @State private var scope = 0
    @State private var expanded = false

    private var matches: [MenuBarIcons.Icon] {
        let items = scope == 1 ? tray.icons ?? [] : scope == 2 ? tray.pinnedIcons : tray.menuItems
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        group {
            HStack(spacing: 10) {
                ShortcutSearch(query: $filter, placeholder: tr("Знайти програму", "Search apps"))
                Picker(tr("Показувати", "Show"), selection: $scope) {
                    Text(tr("Усі", "All")).tag(0)
                    Text(tr("Сховані", "Hidden")).tag(1)
                    Text(tr("Закріплені", "Pinned")).tag(2)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 211)
            }.padding(.vertical, 11)
            divider
            let result = matches
            if result.isEmpty {
                if !filter.isEmpty { hint(tr("Нічого не знайдено", "No matching apps")) }
                else if scope == 2 { hint(tr("Вибери бік для програми на вкладці «Усі».", "Choose Left or Right for an app under All.")) }
                else if scope == 1 && !tray.allowed {
                    hint(tr("Для меню потрібен «Універсальний доступ». Ярлики доступні у вкладці «Усі».",
                            "Hidden menus need Accessibility. You can still add shortcuts from All."))
                } else if scope == 1 && tray.revealed {
                    hint(tr("Поверни розділювач, щоб оновити список.", "Hide the originals again to update this list."))
                } else if scope == 1 && tray.icons != nil {
                    hint(tr("З натиснутою ⌘ перемісти оригінали ліворуч від розділювача.",
                            "Hold ⌘ and drag the originals to the left of the divider."))
                } else {
                    hint(tr("Шукаємо програми…", "Finding apps…"))
                }
            } else {
                let visible = expanded || !filter.isEmpty ? result : Array(result.prefix(7))
                LazyVStack(spacing: 0) {
                    ForEach(visible) { icon in
                        choice(icon)
                        if icon.id != visible.last?.id { divider.padding(.leading, 37) }
                    }
                }
                if result.count > 7 && filter.isEmpty {
                    divider
                    Button { expanded.toggle() } label: {
                        Label(expanded ? tr("Згорнути", "Show fewer") : tr("Показати всі (\(result.count))", "Show all (\(result.count))"),
                              systemImage: expanded ? "chevron.up" : "chevron.down")
                    }.buttonStyle(.plain).foregroundStyle(settingsAccent).padding(.vertical, 12)
                }
            }
        }
        .onChange(of: scope) { expanded = false }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(secondaryText)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 14)
    }

    private func choice(_ icon: MenuBarIcons.Icon) -> some View {
        let location = tray.place(icon)
        return HStack(spacing: 9) {
            Image(nsImage: icon.image).resizable().interpolation(.high).scaledToFit()
                .frame(width: 28, height: 28).accessibilityHidden(true)
            Text(verbatim: icon.name).font(.system(size: 12.5, weight: .medium))
                .lineLimit(1).truncationMode(.middle).help(icon.name)
            Spacer(minLength: 0)
            if location != .popup {
                let side = tray.pinned(location)
                if side.count > 1 {
                    HStack(spacing: 5) {
                        Button { tray.shift(icon, by: -1) } label: { Image(systemName: "chevron.left") }
                            .disabled(side.first?.key == icon.key).help(tr("Посунути ліворуч", "Move left"))
                        Button { tray.shift(icon, by: 1) } label: { Image(systemName: "chevron.right") }
                            .disabled(side.last?.key == icon.key).help(tr("Посунути праворуч", "Move right"))
                    }.controlSize(.small)
                }
            }
            Picker(icon.name, selection: Binding(get: { tray.place(icon) }, set: { tray.move(icon, to: $0) })) {
                ForEach(MenuBarPins.Place.allCases, id: \.self) { place in Text(place.title).tag(place) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 201)
            .accessibilityLabel(icon.name)
        }
        .frame(minHeight: 44)
        .animation(animated ? .smooth(duration: 0.18) : nil, value: location)
    }
}

/// The same popup can be reached from the status item, Monitor and Settings.
struct MenuBarPopup: View {
    @ObservedObject var tray: MenuBarIcons
    @ObservedObject var hub: Hub
    var close: () -> Void
    @State private var query = ""
    @State private var showAll = true
    @State private var hovered: String?
    private var style: PanelOptions.MenuBar.Style { hub.options.menuBar.style }

    private var results: [MenuBarIcons.Icon] {
        var seen = Set<String>()
        let candidates = tray.pinnedIcons + (showAll ? tray.menuItems : tray.icons ?? [])
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return candidates.filter { item in
            guard text.isEmpty || item.name.localizedCaseInsensitiveContains(text) else { return false }
            return seen.insert(item.key).inserted
        }
    }

    var body: some View {
        let items = results
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ShortcutSearch(query: $query, placeholder: tr("Пошук програм", "Search apps"))
                    .onSubmit { if !query.isEmpty, let first = items.first { open(first) } }
                Button {
                    showAll.toggle()
                } label: {
                    Image(systemName: showAll ? "square.grid.2x2" : "pin.fill")
                        .frame(width: 29, height: 29).background(surfaceColor, in: .rect(cornerRadius: 8))
                }.buttonStyle(.plain)
                    .help(showAll ? tr("Лише сховані й закріплені", "Hidden and pinned only") : tr("Усі програми", "All apps"))
                    .accessibilityLabel(showAll ? tr("Показати сховані й закріплені", "Show hidden and pinned") : tr("Показати всі", "Show all apps"))
                Button {
                    close()
                    hub.settingsPage = .menuBar
                    hub.openSettings()
                } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 29, height: 29)
                        .background(surfaceColor, in: .rect(cornerRadius: 8))
                }.buttonStyle(.plain).help(advancedTitle).accessibilityLabel(advancedTitle)
            }
            if items.isEmpty {
                Text(query.isEmpty ? tr("Тут з’являться сховані й закріплені значки.", "Hidden and pinned icons will appear here.")
                                   : tr("Нічого не знайдено", "No matching apps"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3),
                                             count: style == .strip ? 8 : style == .grid ? 5 : 1), spacing: 4) {
                        ForEach(items) { item in tile(item) }
                    }.padding(.trailing, 4)
                }.id(showAll).scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(12).frame(width: 362, height: style == .strip ? 196 : 286)
        .tint(settingsAccent)
        .onExitCommand { if query.isEmpty { close() } else { query = "" } }
        .onAppear { tray.refresh(); hub.apps.prepare([]) }
    }

    private func tile(_ item: MenuBarIcons.Icon) -> some View {
        let grid = style == .grid
        let pinned = tray.isPinned(item)
        return Button { open(item) } label: {
            let layout = grid ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Image(nsImage: item.image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: grid ? 36 : 28, height: grid ? 36 : 28)
                if style != .strip {
                    Text(item.name).font(.system(size: grid ? 10.5 : 13, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    if !grid { Spacer(minLength: 0) }
                }
                if style == .list && pinned {
                    Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(settingsAccent)
                }
            }
            .padding(.horizontal, style == .list ? 8 : 2)
            .frame(maxWidth: .infinity).frame(height: grid ? 66 : 37)
            .background(hovered == item.id ? Color.primary.opacity(0.12) : pinned ? settingsAccent.opacity(0.10) : .clear,
                        in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 ? item.id : nil }
        .accessibilityLabel(item.name).help(item.name)
        .contextMenu {
            ForEach(MenuBarPins.Place.allCases, id: \.self) { place in
                Button { tray.move(item, to: place) } label: {
                    Label(place.title, systemImage: tray.place(item) == place ? "checkmark" : place.symbol)
                }
            }
        }
    }

    private func open(_ item: MenuBarIcons.Icon) {
        close()
        tray.open(item)
    }
}
