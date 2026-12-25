import SwiftUI

/// The list is built only on the Media page. Multiple copies share one audio identity.
private struct MediaApp: Identifiable, Sendable {
    let id: String
    let name: String
    let path: String

    static func sources(_ apps: [AppCatalog.Entry]) -> [Self] {
        var seen = Set<String>()
        return apps.compactMap { app in
            guard let id = Bundle(path: app.id)?.bundleIdentifier,
                  SourceSelection.browsers.contains(id) || MusicPlayers.contains(id, name: app.name, path: app.id),
                  seen.insert(id).inserted else { return nil }
            return Self(id: id, name: id == "com.apple.Music" ? "Apple Music" : app.name, path: app.id)
        }
    }
}

struct MediaSettings: SettingsPart {
    @ObservedObject var hub: Hub
    @ObservedObject var catalog: AppCatalog
    @State private var apps: [MediaApp] = []
    @State private var ready = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var players: [MediaApp] { apps.filter { !SourceSelection.browsers.contains($0.id) } }
    private var browsers: [MediaApp] { apps.filter { SourceSelection.browsers.contains($0.id) } }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(MediaOptions.Wave.allCases, id: \.self) { style in tile(style) }
        }
        if !hub.options.compact.music {
            group {
                toggle(tr("Музика біля камери", "Music beside the camera"), $hub.options.compact.music,
                       tr("Увімкни, щоб бачити хвилю біля камери.", "Turn this on to see the waveform beside the camera."))
            }
        }
        heading(tr("У панелі Dock","In the Dock","В панели Dock"))
        group {
            toggle(tr("Значок джерела","Show app badge","Значок приложения"),$hub.options.media.dock.source,
                   tr("Поверх обкладинки","Over the cover art","Поверх обложки"))
            divider
            toggle(tr("Текст замість виконавця","Lyrics instead of artist","Строка вместо исполнителя"),$hub.options.media.dock.line,
                   tr("З локального файлу .lrc під час відтворення.","Show the current line from an attached .lrc.","Текущая строка из прикреплённого файла .lrc."))
            divider
            Picker(tr("Розташування тексту","Lyrics layout","Текст песни"),selection:$hub.options.media.dock.words) {
                Text(tr("Знизу","Below","Снизу")).tag(MediaOptions.Tile.Words.below)
                Text(tr("Поруч","Beside","Рядом")).tag(MediaOptions.Tile.Words.beside)
                Text(tr("Лише текст","Lyrics only","Только текст")).tag(MediaOptions.Tile.Words.alone)
            }.pickerStyle(.segmented).padding(.vertical,10)
        }
        heading(tr("Музичні плеєри", "Music players"))
        group {
            toggle(tr("Лише музичні плеєри","Music players only","Только музыкальные плееры"),$hub.options.media.playersOnly,
                   tr("Фільтри сайтів збережуться.","Keeps site preferences for later.","Выбор сайтов сохранится."))
            divider
            toggle(tr("Залишати трек на паузі","Keep paused track","Оставлять трек на паузе"),$hub.options.media.keepPaused,
                   tr("Поки відкрито Music або Spotify.","While Music or Spotify is open.","Пока открыты Music или Spotify."))
        }
        group {
            if players.isEmpty {
                Text(ready ? tr("Музичних плеєрів не знайдено.", "No music players found.") : tr("Шукаємо плеєри…", "Finding players…"))
                    .foregroundStyle(secondaryText).padding(.vertical, 12)
            }
            ForEach(players) { app in
                if app.id != players.first?.id { divider }
                source(app)
            }
        }
        group {
            toggle(tr("Інші програми", "Other apps"), $hub.options.media.otherApps,
                   tr("Показувати й програми, яких немає у списку, наприклад VLC, Podcasts чи Firefox.",
                      "Also show apps that aren’t listed, such as VLC, Podcasts or Firefox."))
        }
        .disabled(hub.options.media.playersOnly)
        .onAppear { catalog.prepare([]) }
        .task(id: catalog.entries) {
            let entries = catalog.entries
            let sources = await Task.detached(priority: .utility) { MediaApp.sources(entries) }.value
            guard !Task.isCancelled else { return }
            apps = sources
            ready = catalog.scanned
        }
        heading(tr("Браузери й сайти", "Browsers and websites"))
        group {
            ForEach(browsers) { app in
                source(app)
                divider
            }
            site("YouTube", icon: "play.rectangle.fill", color: .red, enabled: $hub.options.media.youtube)
            divider
            site("YouTube Music", icon: "play.circle.fill", color: .pink, enabled: $hub.options.media.youtubeMusic)
            divider
            site(tr("Інші сайти", "Other websites"), icon: "globe", color: .blue, enabled: $hub.options.media.otherSites)
            BrowserAccess(player: hub.player)
        }.disabled(hub.options.media.playersOnly)
        Text(tr("Фільтри діють у вибраних браузерах. Без доступу до вкладок фільтр приховує звук браузера.",
                "Filters apply to enabled browsers. With tab access blocked, a site filter hides that browser’s audio."))
            .font(.system(size: 12)).foregroundStyle(secondaryText).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 3)
    }

    private func source(_ app: MediaApp) -> some View {
        HStack(spacing: 10) {
            AppIcon(image: catalog.icons[app.path], side: 26)
            Text(verbatim: app.name).lineLimit(1)
            Spacer()
            Toggle(app.name, isOn: Binding(
                get: { hub.options.media.allows(app.id) },
                set: { hub.options.media.set(app.id, enabled: $0) }
            )).labelsHidden().accessibilityLabel(app.name).controlSize(.small)
        }.frame(height: 43)
    }

    private func site(_ title: String, icon: String, color: Color, enabled: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(color)
                .frame(width: 26, height: 26).background(color.opacity(0.12), in: .rect(cornerRadius: 7))
            Text(title)
            Spacer()
            Toggle(title, isOn: enabled).labelsHidden().accessibilityLabel(title).controlSize(.small)
        }.frame(height: 43)
    }

    private func tile(_ style: MediaOptions.Wave) -> some View {
        let selected = hub.options.media.wave == style
        let animate = selected && hub.options.compact.wave && hub.options.behavior.animations && !reduced
        return Button { hub.options.media.wave = style } label: {
            VStack(spacing: 0) {
                ZStack {
                    let colors = style.colors.map { Color(nsColor: $0) }
                    LinearGradient(colors: colors.map { $0.opacity(0.26) }, startPoint: .bottomLeading, endPoint: .topTrailing)
                        .background(Color(white: 0.06))
                    SoundWave(moves: animate, style: style)
                        .scaleEffect(1.38).frame(width: 67, height: 38).background(.black, in: Capsule())
                }.frame(height: 65)
                HStack(spacing: 6) {
                    Text(style.title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? settingsAccent : secondaryText.opacity(0.48))
                }.padding(.horizontal, 12).frame(height: 34)
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(.rect(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? settingsAccent : surfaceColor, lineWidth: selected ? 2 : 1))
            .contentShape(.rect(cornerRadius: 13))
        }.buttonStyle(SoftAction()).accessibilityLabel(style.title)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct BrowserAccess: SettingsPart {
    @ObservedObject var player: Player
    var body: some View {
        switch player.browserStatus {
        case .normal: EmptyView()
        case .blocked:
            divider
            row(tr("Доступ до браузера обмежено", "Browser access is blocked"),
                tr("Дозволь Notchly керувати браузером у розділі «Автоматизація».",
                   "Allow Notchly to access the browser under Automation.")) {
                Button(tr("Відкрити…", "Open…"), action: player.permissions).controlSize(.small)
            }
        case .basic:
            divider
            Label(tr("Браузер не повідомляє про паузу на YouTube. Notchly чекає, доки зупиниться звук, тож можливе запізнення.",
                     "The browser isn’t sharing YouTube playback state. Pause detection may lag until audio stops."),
                  systemImage: "clock")
                .font(.system(size: 12)).foregroundStyle(secondaryText).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 10)
        case .filtered:
            divider
            Label(tr("Звук браузера приховано фільтром.", "Browser audio hidden by your filters."),
                  systemImage: "eye.slash.fill")
                .font(.system(size: 12)).foregroundStyle(settingsAccent).padding(.vertical, 10)
        }
    }
}
