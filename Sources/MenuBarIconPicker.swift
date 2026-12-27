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

    private var matches: [MenuBarIcons.Icon] {
        let items: [MenuBarIcons.Icon]
        if !tray.modern { items = tray.icons ?? [] }
        else if scope == 1 { items = tray.visibleIcons }
        else if scope == 2 { items = tray.hiddenIcons }
        else { items = tray.inventory }
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        group {
            if tray.modern {
                toolbar
                divider
                if tray.canUndo || tray.inactiveCount > 0 {
                    HStack(spacing: 8) {
                        if tray.inactiveCount > 0 {
                            Text(tr("Налаштування для \(tray.inactiveCount) неактивних програм збережено.",
                                    "Saved for \(tray.inactiveCount) inactive apps.", "Выбор сохранён для неактивных приложений (\(tray.inactiveCount))."))
                                .font(.system(size: 12)).foregroundStyle(secondaryText)
                        }
                        Spacer(minLength: 0)
                        if tray.canUndo {
                            Button(action: tray.undoBulkEdit) {
                                Label(tr("Повернути вибір", "Restore previous selection"), systemImage: "arrow.uturn.backward")
                            }.controlSize(.small)
                        }
                    }.padding(.vertical, 8)
                    divider
                }
                if let warning = tray.visibility.warning {
                    Label(warning, systemImage: "info.circle")
                        .font(.system(size: 12)).foregroundStyle(secondaryText)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
                    divider
                }
            }
            if tray.modern && (tray.inventory.count > 6 || scope != 0 || !filter.isEmpty) {
                HStack(spacing: 10) {
                    ShortcutSearch(query: $filter, placeholder: tr("Знайти значок", "Find an icon"))
                    Picker(tr("Показувати", "Show"), selection: $scope) {
                        Text(tr("Усі", "All")).tag(0)
                        Text(tr("Видимі", "Visible")).tag(1)
                        Text(tr("Сховані", "Hidden")).tag(2)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 208)
                }.padding(.vertical, 10)
                divider
            }
            let result = matches
            if result.isEmpty {
                Text(emptyMessage).font(.system(size: 12)).foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 14)
            } else {
                ForEach(result) { icon in
                    if tray.modern { visibilityChoice(icon) } else { choice(icon) }
                    if icon.id != result.last?.id { divider.padding(.leading, 37) }
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 9) {
            let up = tray.visibleIcons.count, down = tray.hiddenIcons.count
            if tray.visibility == .active {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityLabel(tr("Вибір застосовано", "Selection applied"))
                    .help(tr("macOS застосувала твій вибір.", "macOS applied your selection."))
            }
            Text(tray.visibility.warning == nil
                 ? tr("Видимі \(up)  ·  Сховані \(down)", "Visible \(up)  ·  Hidden \(down)", "Видимые \(up)  ·  Скрытые \(down)")
                 : tr("Вибрано для приховування · \(down)", "Selected to hide · \(down)", "Скрывать · \(down)"))
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            if tray.visibility == .applying {
                ProgressView().controlSize(.small)
            } else {
                Button(action: tray.refresh) { Image(systemName: "arrow.clockwise") }
                    .help(tr("Оновити значки", "Refresh icons"))
                    .accessibilityLabel(tr("Оновити значки", "Refresh icons"))
            }
            Button(tr("Сховати всі", "Hide all")) { setAll(true) }.disabled(up == 0)
            Button(tr("Показати всі", "Show all")) { setAll(false) }.disabled(!tray.hasSelection)
        }.controlSize(.small).frame(minHeight: 44)
    }

    private func setAll(_ hidden: Bool) {
        filter = ""
        scope = 0
        tray.setAllHidden(hidden)
    }

    private var emptyMessage: String {
        if tray.icons == nil { return tr("Шукаємо значки…", "Finding menu bar icons…") }
        if !filter.isEmpty { return tr("Нічого не знайдено", "No matching icons") }
        if !tray.modern {
            return tr("З натиснутою ⌘ перетягни значки ліворуч від розділювача.",
                      "Hold ⌘ and drag icons to the left of the divider.")
        }
        if scope == 1 { return tr("Усі значки сховано.", "All available icons are hidden.") }
        if scope == 2 { return tr("Схованих значків немає.", "No hidden icons.") }
        return tr("Запусти програму зі значком у рядку меню й онови список.",
                  "Open an app with a menu bar icon, then refresh the list.")
    }

    private func visibilityChoice(_ icon: MenuBarIcons.Icon) -> some View {
        let hidden = tray.isHidden(icon)
        return HStack(spacing: 9) {
            Image(nsImage: icon.image).resizable().interpolation(.high).scaledToFit()
                .frame(width: 27, height: 27).accessibilityHidden(true)
            Text(verbatim: icon.name).font(.system(size: 13, weight: .medium))
                .lineLimit(1).truncationMode(.middle).help(icon.name)
            Spacer(minLength: 0)
            if hidden {
                Menu {
                    Picker(tr("Показувати тимчасово","Show temporarily","Показывать временно"),
                           selection:Binding(get:{tray.rule(icon)},set:{tray.setRule($0,for:icon)})) {
                        ForEach(MenuVisibilitySelection.ShowWhen.allCases,id:\.self) { rule in
                            Text(rule.title).tag(rule)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    let rule = tray.rule(icon)
                    Label(rule == .never ? tr("Коли…","When…","Когда…"):rule.title,
                          systemImage:rule == .never ? "clock":"clock.fill")
                }.fixedSize().controlSize(.small)
                    .help(tr("Показувати значок тимчасово","Temporarily show this icon","Временно показывать значок"))
            }
            Picker(icon.name, selection: Binding(get: { tray.isHidden(icon) }, set: { tray.setHidden(icon, $0) })) {
                Text(tr("Рядок меню", "Menu bar")).tag(false)
                Text(tr("Сховано", "Hidden")).tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 184)
                .accessibilityLabel(icon.name)
        }
        .frame(minHeight: 44)
        .animation(animated ? .smooth(duration: 0.18) : nil, value: hidden)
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

extension MenuVisibility.State {
    var warning: String? {
        switch self {
        case .needsInstall:
            tr("Перемісти Notchly до /Applications і відкрий його звідти, щоб стрілка залишалася видимою.",
               "Move Notchly to /Applications and open it there so the arrow can stay visible.")
        case .unavailable:
            tr("Ця версія macOS не підтримує приховування. Значки повернуто в рядок меню.",
               "Hiding is unavailable on this macOS version. Icons have been restored.")
        case .refused:
            tr("macOS не застосувала вибір. Значки повернуто в рядок меню. Онови список, щоб спробувати знову.",
               "macOS declined the change. Icons have been restored. Refresh to try again.")
        case .camera:
            tr("Працює камера. Значки повернулися, щоб було видно системний індикатор.",
               "Camera in use. All icons are visible so you can see the system indicator.")
        case .microphone:
            tr("Працює мікрофон. Значки повернуться до свого розташування, коли мікрофон вимкнеться.",
               "Microphone in use. Your layout will return when the microphone stops.")
        case .missingIndicator:
            tr("Не вдалося підтвердити, що крапку біля стрілки видно. Системний індикатор мікрофона залишається ввімкненим.",
               "Notchly can’t confirm the blue dot is visible. The system microphone indicator stays on.")
        case .paused:
            tr("Не вдалося перевірити камеру або мікрофон. Усі значки тимчасово видно.",
               "Camera or microphone status is unavailable. All icons are visible temporarily.")
        case .applying, .active, .idle: nil
        }
    }
}

/// A drawer for hidden status items only, shared by the arrow, Monitor and Settings.
struct MenuBarPopup: View {
    @ObservedObject var tray: MenuBarIcons
    @ObservedObject var hub: Hub
    var close: () -> Void
    @State private var query = ""
    @State private var hovered: String?
    private var style: PanelOptions.MenuBar.Style { hub.options.menuBar.style }

    private static func columns(_ count: Int, _ style: PanelOptions.MenuBar.Style) -> Int {
        switch style {
        case .strip: min(10, max(1, count))
        case .grid: min(5, max(1, count))
        case .list: 1
        }
    }

    static func size(count: Int, style: PanelOptions.MenuBar.Style) -> CGSize {
        guard count > 0 else { return CGSize(width: 255, height: 118) }
        let across = columns(count, style)
        let rows = (count + across - 1) / across
        if style == .strip && rows == 1 { return CGSize(width: across * 38 + 55, height: 55) }
        let width = style == .grid ? max(244, across * 75 + 20) : style == .list ? 270 : 400
        let height = style == .grid ? min(4, rows) * 68 : min(7, rows) * 38
        return CGSize(width: width, height: height + (count > 10 ? 60 : 52))
    }

    var body: some View {
        // A temporary pause makes originals visible, but doesn't change the
        // selection. Keep these shortcuts available and explain the pause.
        let hidden = hub.options.menuBar.hidesIcons && tray.allowed ? tray.hiddenIcons : []
        let count = hidden.count
        let size = Self.size(count: count, style: style)
        let search = count > 10 ? query.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let items = search.isEmpty ? hidden : hidden.filter { $0.name.localizedCaseInsensitiveContains(search) }
        VStack(spacing: 0) {
            if count > 0, let warning = tray.visibility.warning {
                Label(warning, systemImage: "info.circle")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: max(234, size.width - 24), alignment: .leading)
                    .padding(.horizontal, 12).padding(.top, 10)
            }
            contents(hidden: hidden, items: items, search: search)
                .frame(width: size.width, height: size.height)
        }
        .tint(settingsAccent)
        .onExitCommand { if query.isEmpty { close() } else { query = "" } }
        .onAppear { tray.refresh() }
    }

    @ViewBuilder private func contents(hidden: [MenuBarIcons.Icon], items: [MenuBarIcons.Icon], search: String) -> some View {
        let count = hidden.count
        Group {
            if hidden.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "menubar.rectangle").font(.title2).foregroundStyle(.secondary)
                    Text(placeholder).font(.system(size: 12, weight: .medium)).multilineTextAlignment(.center)
                    Button(tr("Вибрати значки", "Choose icons"), action: settings).controlSize(.small)
                }.padding(.horizontal, 10)
            } else if style == .strip && count <= 10 {
                HStack(spacing: 2) {
                    ForEach(items) { item in tile(item).frame(width: 36) }
                    Divider().frame(height: 21).padding(.horizontal, 3)
                    configure
                }
            } else {
                VStack(spacing: 7) {
                    HStack(spacing: 8) {
                        if count > 10 {
                            ShortcutSearch(query: $query, placeholder: tr("Сховані значки (\(count))", "Hidden icons (\(count))", "Скрытые значки (\(count))"))
                                .onSubmit { if !search.isEmpty, let item = items.first { open(item) } }
                        } else {
                            Text(tr("Сховані значки", "Hidden icons")).font(.system(size: 12.5, weight: .semibold))
                                .padding(.leading, 6)
                            Text("\(count)").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(surfaceColor, in: Capsule())
                            Spacer()
                        }
                        configure
                    }
                    if items.isEmpty {
                        Text(tr("Нічого не знайдено", "No matching icons"))
                            .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2),
                                                     count: Self.columns(count, style)), spacing: 2) {
                                ForEach(items) { item in tile(item) }
                            }
                        }.scrollBounceBehavior(.basedOnSize)
                    }
                }.padding(9)
            }
        }
    }

    private var placeholder: String {
        if !hub.options.menuBar.hidesIcons { return tr("Увімкни приховування значків.", "Turn on hiding in Menu bar settings.") }
        if !tray.allowed { return tr("Потрібен «Універсальний доступ».", "Accessibility access is required.") }
        if let warning = tray.visibility.warning { return warning }
        if tray.icons == nil { return tr("Шукаємо значки…", "Finding menu bar icons…") }
        if tray.inactiveCount > 0 { return tr("Вибір збережено. Запусти приховану програму.", "Selection saved. Open a hidden app to see it here.") }
        return tr("Схованих значків немає", "No hidden icons")
    }

    private var configure: some View {
        Button(action: settings) {
            Image(systemName: "slider.horizontal.3").font(.system(size: 13, weight: .semibold))
                .frame(width: 27, height: 27).background(surfaceColor, in: .rect(cornerRadius: 8))
        }.buttonStyle(.plain).help(tr("Вибрати значки", "Choose icons"))
            .accessibilityLabel(tr("Вибрати значки", "Choose icons"))
    }

    private func settings() {
        close()
        hub.settingsPage = .menuBar
        hub.openSettings()
    }

    private func tile(_ item: MenuBarIcons.Icon) -> some View {
        let grid = style == .grid
        return Button { open(item) } label: {
            let layout = grid ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Image(nsImage: item.image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: grid ? 36 : 28, height: grid ? 36 : 28)
                if style != .strip {
                    Text(verbatim: item.name).font(.system(size: grid ? 10.5 : 13, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    if !grid { Spacer(minLength: 0) }
                }
                if style == .list && hovered == item.id {
                    Image(systemName: "arrow.up.forward").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, style == .list ? 8 : 2)
            .frame(maxWidth: .infinity).frame(height: grid ? 66 : 36)
            .background(hovered == item.id ? Color.primary.opacity(0.12) : .clear, in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 ? item.id : nil }
        .accessibilityLabel(item.name).help(item.name)
        .contextMenu {
            if tray.modern {
                Button(tr("Залишити в рядку меню", "Keep in menu bar")) { tray.setHidden(item, false) }
                if case .app(let path) = item.target {
                    Button(tr("Відкрити програму", "Open app")) { close(); AppCatalog.open(path) }
                }
            } else {
                ForEach(MenuBarPins.Place.allCases, id: \.self) { place in
                    Button { tray.move(item, to: place) } label: {
                        Label(place.title, systemImage: tray.place(item) == place ? "checkmark" : place.symbol)
                    }
                }
            }
        }
    }

    private func open(_ item: MenuBarIcons.Icon) {
        close()
        tray.open(item)
    }
}
