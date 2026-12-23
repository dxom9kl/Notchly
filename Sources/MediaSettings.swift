import SwiftUI

/// The list is built only on the Media page. Multiple copies share one audio identity.
private struct MediaApp: Identifiable, Sendable {
    let id: String
    let name: String
    let path: String

    static func sources(_ apps: [AppCatalog.Entry]) -> [Self] {
        var seen = Set<String>()
        var players: [Self] = [], others: [Self] = []
        for app in apps {
            guard let raw = Bundle(path: app.id)?.bundleIdentifier else { continue }
            let id = AudioOutputs.normalize(raw)
            guard raw == id, SourceSelection.canPlayMusic(id), seen.insert(id).inserted else { continue }
            let source = Self(id: id, name: app.name, path: app.id)
            if SourceSelection.supported.contains(id) { players.append(source) }
            else { others.append(source) }
        }
        return players + others
    }
}

struct MediaSettings: SettingsPart {
    @ObservedObject var hub: Hub
    @ObservedObject var catalog: AppCatalog
    @State private var apps: [MediaApp] = []
    @State private var query = ""
    @State private var ready = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var results: [MediaApp] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(term) || $0.id.localizedCaseInsensitiveContains(term)
        }
    }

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
        heading(tr("Сайти в Safari та Chrome", "Websites in Safari and Chrome"))
        group {
            site("YouTube", icon: "play.rectangle.fill", color: .red, enabled: $hub.options.media.youtube)
            divider
            site("YouTube Music", icon: "play.circle.fill", color: .pink, enabled: $hub.options.media.youtubeMusic)
            divider
            site(tr("Інші сайти", "Other websites"), icon: "globe", color: .blue, enabled: $hub.options.media.otherSites)
            BrowserAccess(player: hub.player)
        }
        Text(tr("Фільтри діють у дозволених нижче браузерах. Якщо macOS не надає доступу до вкладок, фільтр приховає звук браузера.",
                "Site filters apply to enabled browsers below. If macOS blocks tab access, filtering hides that browser’s audio."))
            .font(.system(size: 12)).foregroundStyle(secondaryText).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 3)
        HStack {
            heading(tr("Програми у плеєрі", "Apps in the player"))
            Spacer()
            Button(tr("Усі", "All")) { hub.options.media.selectAll(true) }
            Button(tr("Жодної", "None")) { hub.options.media.selectAll(false) }
        }.controlSize(.small)
        group {
            ShortcutSearch(query: $query, placeholder: tr("Знайти програму", "Search apps"))
                .padding(.vertical, 9)
            let choices = results
            if choices.isEmpty {
                Text(ready ? tr("Нічого не знайдено", "No matching apps") : tr("Шукаємо програми…", "Finding apps…"))
                    .foregroundStyle(secondaryText).padding(.vertical, 10)
            }
            LazyVStack(spacing: 0) {
                ForEach(choices) { app in
                    divider
                    HStack(spacing: 10) {
                        if let icon = catalog.icons[app.path] {
                            Image(nsImage: icon).resizable().frame(width: 26, height: 26)
                        } else {
                            Image(systemName: "app.dashed").frame(width: 26, height: 26).foregroundStyle(secondaryText)
                        }
                        Text(verbatim: app.name).lineLimit(1)
                        Spacer()
                        Toggle(app.name, isOn: Binding(
                            get: { hub.options.media.allows(app.id) },
                            set: { hub.options.media.set(app.id, enabled: $0) }
                        )).labelsHidden().accessibilityLabel(app.name).controlSize(.small)
                    }.frame(height: 42)
                }
            }
        }
        .onAppear { catalog.prepare([]) }
        .task(id: catalog.entries) {
            let entries = catalog.entries
            let sources = await Task.detached(priority: .utility) { MediaApp.sources(entries) }.value
            guard !Task.isCancelled else { return }
            apps = sources
            ready = catalog.scanned
        }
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
