import SwiftUI

extension NotchCard.Kind {
    var title: String {
        switch self {
        case .volume: tr("Гучність", "Volume")
        case .display: tr("Яскравість екрана", "Display brightness")
        case .keyboard: tr("Підсвітка клавіатури", "Keyboard light")
        case .input: tr("Мова введення", "Input source")
        case .media: tr("Клавіші плеєра", "Playback keys")
        case .airpods: tr("Заряд AirPods", "AirPods charge")
        case .power: tr("Живлення", "Charging")
        case .download: tr("Завантаження", "Download")
        case .agent: tr("Ліміт агента", "Agent limit")
        case .shot: tr("Знімок екрана", "Screenshot")
        case .question: tr("Запитання агента", "Agent question")
        }
    }

    /// Examples are pure values, with no key presses, actual downloads or
    /// changes to system settings. They use the same view as incoming cards.
    var example: NotchCard {
        switch self {
        case .volume: .volume(.init(share: 0.62))
        case .display: .brightness(.display, 78)
        case .keyboard: .brightness(.keyboard, 43)
        case .input: .input("English")
        case .media: .media(.next)
        case .power: .power(.init(level: 64, watts: 67, minutes: 39))
        case .download: .download(.init(url: URL(fileURLWithPath: "/Notchly.zip"), size: 6_812_374))
        case .airpods: .airpods(.init(model: .pro, charge: .init(left: 82, right: 76, box: 92)))
        case .shot: .shot(.init(title: tr("Знімок скопійовано", "Screenshot copied"), detail: "1280 × 800  ·  Notchly", image: ShotNews.example))
        case .agent: .agent(.init(agent: .codex, window: .init(minutes: 300, share: 0.92, resets: nil), kind: .low))
        case .question: .question([.example])
        }
    }
}

extension PanelOptions.Popups.Style {
    var title: String {
        switch self {
        case .pixels: tr("Пікселі", "Pixels")
        case .smooth: tr("Плавна", "Smooth")
        case .ring: tr("Кільце", "Ring")
        }
    }
}

struct PopupSettings: SettingsPart {
    @ObservedObject var hub: Hub
    @ObservedObject var tray: MenuBarIcons
    @State private var selected = NotchCard.Kind.volume
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var options: PanelOptions.Popups { hub.options.popups }
    private var still: Bool { reduced || !hub.options.behavior.animations }

    var body: some View {
        preview
        HStack(spacing: 9) {
            ForEach(PanelOptions.Popups.Style.allCases, id: \.self) { style in
                StyleTile(title: style.title, selected: !options.illustrations && options.style == style) {
                    // The big cards have a look of their own.
                    hub.options.popups.style = style
                    hub.options.popups.illustrations = false
                } sample: {
                    sample(style)
                }
            }
        }
        group {
            row(tr("Тривалість", "Duration")) {
                Picker(tr("Тривалість", "Duration"), selection: $hub.options.popups.duration) {
                    Text(tr("Стисло", "Short")).tag(PanelOptions.Popups.Duration.brief)
                    Text(tr("Звично", "Default")).tag(PanelOptions.Popups.Duration.regular)
                    Text(tr("Довше", "Long")).tag(PanelOptions.Popups.Duration.long)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 226)
            }
            divider
            toggle(tr("Картки з ілюстраціями", "Detailed cards"), $hub.options.popups.illustrations,
                   tr("Великі картки з хом’яком для AirPods, живлення, завантажень і лімітів, а гучність обабіч камери.",
                      "Big cards with the hamster for AirPods, charging, downloads and limits, and the volume beside the camera."))
        }
        heading(tr("Системні індикатори", "System indicators"))
        group {
            toggle(tr("Гучність і тиша", "Volume and mute"), $hub.options.compact.volume)
            divider
            toggle(NotchCard.Kind.display.title, $hub.options.popups.display,
                   tr("Для вбудованого дисплея Mac.", "For the built-in Mac display."))
            divider
            toggle(NotchCard.Kind.keyboard.title, $hub.options.popups.keyboard,
                   tr("Для клавіатури MacBook із підсвіткою.", "For backlit MacBook keyboards."))
            divider
            toggle(NotchCard.Kind.media.title, $hub.options.popups.transport,
                   tr("Клавіші залишаються у плеєра.", "Playback stays under the player’s control."))
            divider
            toggle(NotchCard.Kind.input.title, $hub.options.popups.inputSource,
                   tr("Показувати назву розкладки, коли її змінено.", "Show the selected layout when it changes."))
        }
        .onAppear { tray.checkAccess() }
        if !tray.allowed && (options.display || options.keyboard || options.transport || hub.options.compact.volume) {
            accessibilityRequest(tray, detail:
                tr("Без нього гучність видно двічі, а яскравість і клавіші плеєра в чолці не з’являються.",
                   "Without it the volume shows up twice, and the brightness and playback keys don’t appear in the notch."))
        }
        heading(tr("Картки Notchly", "Notchly cards"))
        group {
            toggle(NotchCard.Kind.airpods.title, $hub.options.compact.airpods,
                   tr("Також показувати заряд поруч із камерою.", "Also show the battery level beside the camera."))
            divider
            toggle(NotchCard.Kind.power.title, $hub.options.compact.power)
            divider
            toggle(tr("Завантаження з браузера", "Browser downloads"), $hub.options.compact.downloads,
                   tr("Також показувати прогрес і додавати файли на полицю.", "Also show progress and add downloads to Files."))
            divider
            toggle(tr("Знімки екрана", "Screenshots"), $hub.options.shots.card)
            divider
            toggle(tr("Попередження про ліміти", "Agent limit alerts"), $hub.options.agents.cards)
        }
    }

    private var preview: some View {
        let card = selected.example
        return VStack(spacing: 14) {
            Group {
                if case .volume(let level) = card, options.illustrations {
                    VolumeStrip(level: level, camera: 70).frame(height: 30)
                } else {
                    NotchCardView(card: card, still: true, options: options).padding(.top, 23)
                }
            }
                .background(.black, in: Island(radius: 24))
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
                .accessibilityHidden(true)
                .id(selected)
                .transition(.opacity)
            HStack(spacing: 12) {
                Picker(tr("Приклад", "Example"), selection: $selected) {
                    ForEach(NotchCard.Kind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }.labelsHidden().frame(width: 178)
                Button { hub.showCard(card) } label: {
                    Label(tr("Показати в чолці", "Preview in notch"), systemImage: "play.fill")
                }
            }.controlSize(.regular).environment(\.colorScheme, .dark)
        }
        .padding(.bottom, 15).frame(maxWidth: .infinity)
        .background(Backdrop()).clipShape(.rect(cornerRadius: 16))
        .animation(still ? nil : Motion.page, value: selected)
        .animation(still ? nil : Motion.status, value: options.style)
    }

    @ViewBuilder private func sample(_ style: PanelOptions.Popups.Style) -> some View {
        HStack(spacing: 9) {
            if style == .ring {
                Circle().stroke(obBlue.opacity(0.22), lineWidth: 2.5)
                    .overlay(Circle().trim(from: 0, to: 0.62).stroke(obBlue, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)))
                    .frame(width: 20, height: 20)
            } else {
                PopupMeter(style: style, tint: obBlue, fraction: 0.62)
                    .frame(maxWidth: 64).frame(height: style == .pixels ? 6 : 4)
            }
            Text(verbatim: "62%").font(.system(size: 11, weight: .semibold, design: .rounded)).fixedSize()
        }.foregroundStyle(.white)
            .padding(.horizontal, 12).frame(maxWidth: 126).frame(height: 36)
            .background(.black, in: .rect(cornerRadius: 11)).padding(.horizontal, 8)
    }
}
