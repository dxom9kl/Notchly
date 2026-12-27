import SwiftUI

@MainActor
struct QuickControlsBar: View {
    @ObservedObject var hub: Hub
    @ObservedObject var quick: QuickControls
    @ObservedObject var desktop: DesktopWidgets
    @ObservedObject var sound: SoundOutputs
    let close: () -> Void
    @ObservedObject private var awake = AwakeController.shared
    @Environment(\.colorScheme) private var scheme
    private enum Page { case controls, editing, output }
    @State private var page: Page = .controls
    #if NOTCHLY_TEST_FIXTURES
    @AppStorage("notchly.awake.look") private var look: AwakeLook = .glass
    var previewEditing = false
    var previewAudio: some View {
        var preview = self
        preview.previewEditing = false
        preview._page = State(initialValue: .output)
        return preview.awakeSurface(look, hub: hub)
    }
    #endif

    private typealias Pin = QuickControls.Pin
    private var currentOutput: String? { sound.devices.first { $0.id == sound.current }?.name }
    private var outputTitle: String { tr("Вивід звуку", "Sound output", "Вывод звука") }

    var body: some View {
        VStack(spacing: 6) {
            if page == .output {
                outputPicker
            } else {
                header
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                    if page == .editing {
                        ForEach(Pin.allCases) { item in pinChoice(item) }
                    } else {
                        ForEach(quick.pins) { pin in control(pin) }
                    }
                }
            }
        }
        .frame(width: 242)
        .buttonStyle(SoftAction())
        #if NOTCHLY_TEST_FIXTURES
        .onAppear { if previewEditing { page = .editing } }
        #endif
        .onDisappear { page = .controls }
    }

    // An active mode can still be stopped after its shortcut is unpinned.
    private var header: some View {
        let editing = page == .editing
        let title = editing ? tr("Вибери 1–4 дії", "Choose 1–4 controls", "Выбери 1–4 действия")
                            : tr("Швидкі дії", "Quick controls", "Быстрые действия")
        let customize = editing ? tr("Готово", "Done", "Готово") : tr("Налаштувати", "Customize", "Настроить")
        let stopShow = quick.presenting && !quick.pins.contains(.presentation)
        let stopFocus = quick.focusEnd != nil && !quick.pins.contains(.focus)
        return HStack(spacing: 5) {
            Text(title).font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.9).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if stopShow { offButton(.presentation) }
            if stopFocus { offButton(.focus, showTime: !stopShow) }
            Button { page = editing ? .controls : .editing } label: {
                Image(systemName: editing ? "checkmark.circle.fill" : "pencil.circle")
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(Color.awakeLilac(scheme))
                    .frame(width: 24, height: 24)
            }
            .accessibilityLabel(customize).help(customize)
        }
    }

    private func pinChoice(_ item: Pin) -> some View {
        let pinned = quick.pins.contains(item)
        return Button { quick.pin(item) } label: {
            HStack(spacing: 4) {
                glyph(item, size: 12).frame(width: 16)
                Text(item.label).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: pinned ? "checkmark.circle.fill" : "plus.circle")
                    .foregroundStyle(pinned ? ink(item) : Color.primary)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 28)
            .quickTile(ink(item), selected: pinned, radius: 10)
        }
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(pinned ? .isSelected : [])
        .disabled(pinned ? quick.pins.count == 1 : quick.pins.count >= 4)
    }

    private func control(_ pin: Pin) -> some View {
        let selected = isOn(pin)
        return Button { activate(pin) } label: {
            HStack(spacing: 0) {
                glyph(pin, size: 15).frame(width: 20).padding(.trailing, 6)
                if pin == .focus, let end = quick.focusEnd {
                    Text(end, style: .timer).monospacedDigit().fixedSize()
                } else { Text(pin.label) }
                Spacer(minLength: 3)
                if pin == .sound {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                } else if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(ink(pin))
                }
            }
            .font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.95)
            .padding(.horizontal, 9).frame(maxWidth: .infinity).frame(height: 45)
            .quickTile(ink(pin), selected: selected, radius: 14)
        }
        .disabled((pin == .awake && awake.lowBattery) ||
                  (pin == .desktop && quick.presenting && !desktop.pins.isEmpty))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(pin.label).accessibilityHint(hint(pin)).help(hint(pin))
        .accessibilityValue(pin == .sound ? (currentOutput ?? "") : "")
    }

    private func offButton(_ pin: Pin, showTime: Bool = false) -> some View {
        Button { activate(pin) } label: {
            HStack(spacing: 4) {
                glyph(pin, size: 11).frame(width: 14)
                if showTime, let end = quick.focusEnd {
                    Text(end, style: .timer).font(.system(size: 11, weight: .medium)).monospacedDigit()
                }
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .padding(.horizontal, 6).frame(height: 23).fixedSize()
            .quickTile(ink(pin), selected: true, radius: 12)
        }
        .help(hint(pin)).accessibilityLabel(hint(pin))
    }

    @ViewBuilder private var outputPicker: some View {
        let back = tr("Назад", "Back", "Назад")
        let refresh = tr("Оновити пристрої", "Refresh devices", "Обновить устройства")
        HStack(spacing: 5) {
            Button { page = .controls } label: {
                Image(systemName: "chevron.left").frame(width: 24, height: 24)
            }
            .accessibilityLabel(back).help(back)
            Text(outputTitle).foregroundStyle(.primary).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { sound.look() } label: {
                Image(systemName: "arrow.clockwise").frame(width: 24, height: 24)
            }
            .accessibilityLabel(refresh).help(refresh)
        }
        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(ink(.sound))

        Group {
            if sound.devices.isEmpty {
                Text(tr("Немає пристроїв виводу", "No output devices", "Нет устройств вывода"))
                    .font(.system(size: 12, weight: .medium))
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(sound.devices) { device in
                            let selected = sound.current == device.id
                            Button {
                                if !selected { sound.select(device) }
                                page = .controls
                            } label: {
                                HStack(spacing: 7) {
                                    glyph(.sound, size: 13, symbol: device.symbol).frame(width: 18)
                                    Text(verbatim: device.name)
                                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                        .multilineTextAlignment(.leading).lineLimit(2).truncationMode(.middle)
                                    Spacer(minLength: 2)
                                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(ink(.sound)) }
                                }
                                .padding(.horizontal, 9).frame(minHeight: 28)
                                .quickTile(ink(.sound), selected: selected, radius: 10)
                            }
                            .help(Text(verbatim: device.name))
                            .accessibilityLabel(Text(verbatim: device.name))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity).frame(height: 96)
    }

    private func ink(_ pin: Pin) -> Color {
        switch pin {
        case .awake, .focus, .desktop: Color.awakeLilac(scheme)
        case .presentation, .sound, .monitor: Color.awakeBlue(scheme)
        }
    }

    private func glyph(_ pin: Pin, size: CGFloat, symbol: String? = nil) -> some View {
        let name: String = switch pin {
        case .presentation: "rectangle.on.rectangle.fill"
        case .focus: "moon.stars.fill"
        case .sound: sound.symbol
        default: pin.glyph
        }
        return Image(systemName: symbol ?? name)
            .renderingMode(.template)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(ink(pin).gradient)
            .accessibilityHidden(true)
    }

    private func isOn(_ pin: Pin) -> Bool {
        switch pin {
        case .awake: awake.active
        case .presentation: quick.presenting
        case .focus: quick.focusEnd != nil
        case .desktop: !desktop.pins.isEmpty && !desktop.hidden && !quick.presenting
        case .monitor: hub.options.menuBar.monitor
        case .sound: page == .output
        }
    }

    private func activate(_ pin: Pin) {
        switch pin {
        case .awake: quick.toggleAwake()
        case .presentation: quick.togglePresentation()
        case .focus: quick.setFocus(minutes: quick.focusEnd == nil ? 25 : 0)
        case .desktop:
            if desktop.pins.isEmpty {
                close()
                hub.settingsPage = .dockWidgets
                hub.openSettings()
            } else { desktop.hidden.toggle() }
        case .monitor: hub.options.menuBar.monitor.toggle()
        case .sound:
            sound.look()
            page = .output
        }
    }

    private func hint(_ pin: Pin) -> String {
        switch pin {
        case .awake:
            if awake.lowBattery { return awake.summary }
            return awake.active ? tr("Зупинити Awake", "Stop Awake", "Остановить Awake")
                : tr("Повторити останній таймер Awake", "Repeat the last Awake timer", "Повторить последний таймер Awake")
        case .presentation:
            return quick.presenting ? tr("Завершити показ", "End presentation", "Завершить показ")
                : tr("Приховати сповіщення й віджети. Заряджання та індикатори залишаться видимими.",
                     "Hide notifications and widgets. Charging and hardware indicators stay visible.",
                     "Скрыть уведомления и виджеты. Зарядка и системные индикаторы останутся видны.")
        case .focus:
            return quick.focusEnd != nil ? tr("Завершити фокус", "End focus", "Завершить фокус")
                : tr("Приглушити сповіщення Notchly на 25 хвилин", "Quiet Notchly notifications for 25 minutes", "Приглушить уведомления Notchly на 25 минут")
        case .sound:
            return currentOutput.map { outputTitle + " · " + $0 } ?? outputTitle
        case .desktop:
            if desktop.pins.isEmpty { return tr("Додати віджети на стіл", "Add desktop widgets", "Добавить виджеты на рабочий стол") }
            if quick.presenting { return tr("Віджети приховані під час показу", "Widgets are hidden during presentations", "Виджеты скрыты на время показа") }
            return desktop.hidden ? tr("Показати віджети", "Show desktop widgets", "Показать виджеты")
                : tr("Приховати віджети", "Hide desktop widgets", "Скрыть виджеты")
        case .monitor:
            return isOn(pin) ? tr("Приховати датчики в меню", "Hide menu bar meters", "Скрыть датчики в строке меню")
                : tr("Показати датчики в меню", "Show menu bar meters", "Показать датчики в строке меню")
        }
    }
}

private extension View {
    func quickTile(_ tint: Color, selected: Bool, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(tint.opacity(selected ? 0.17 : 0), in: shape)
            .awakeTile(in: shape)
    }
}
