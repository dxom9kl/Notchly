import SwiftUI

private extension SettingsPage {
    // Search for the setting as well as the page that contains it.
    var keywords: String {
        switch self {
        case .appearance: tr("розмір чолки кути матеріал прозорість скло", "size notch corner radius material opacity glass shade")
        case .compact: tr("камера значки ширина музика хвиля заряд завантаження гучність живий хом’як", "camera icons width music waveform charging downloads volume live hamster pet") + " AirPods"
        case .popups: tr("гучність звук яскравість екран клавіатура підсвітка картки завантаження анімація мова введення заряд ліміти", "volume mute brightness display keyboard light backlight cards hud downloads notification indicator charging limits playback keys input source pixels smooth ring duration") + " AirPods"
        case .tabs: tr("порядок меню навігація значки сторінки закріпити кількість стиль", "navigation pages bottom order rearrange icons pin number style pearl line glass")
        case .home: tr("програми файли годинник час дата фото блоки хом’як", "apps files clock time date photo blocks hamster pet")
        case .behavior: tr("вібрація наведення затримка анімації сторінка", "haptics vibration hover delay animations start page")
        case .bubble: tr("файли струшування", "files shake")
        case .dock: tr("програми папки посилання робочі простори монітори край масштаб", "pinned apps folders add running workspaces displays position hide auto magnification")
        case .dockThemes: tr("іконки стилі колір анімація хом’як", "icons themes size effects pets hamster colors materials animation")
        case .dockWidgets: DockWidget.allCases.map(\.label).joined(separator:" ") + " widgets gallery"
        case .windows: tr("вікна перегляд перемикання", "option tab switcher previews keyboard windows") + " ⌥Tab"
        case .media: tr("музика браузер відтворення програми звук хвиля пауза фільтри", "music browser playback apps sound wave pause filters sources") + " YouTube Music Apple Spotify Safari Chrome"
        case .shots: tr("скріншот скрін знімок екран область вікно текст малювати стрілка маркер гарячі клавіші папка буфер", "screenshot capture area window screen text OCR draw arrow highlighter shortcut hotkey folder clipboard")
        case .agents: tr("активність сповіщення ліміти ШІ ключі запитання текст", "activity notifications AI limits keys balances questions hover privacy badge") + " Agents Pro Claude Code Codex API DeepSeek Kimi MiniMax OpenRouter"
        case .menuBar: tr("сховати приховані видимі значки монітор процесор пам’ять температура вікно доступ стиль стрілка", "hide hidden visible icons monitor CPU RAM processor memory temperature popup grid list accessibility style meters rings arrow restore")
        case .about: tr("версія оновлення клавіатура клавіші", "version updates keyboard shortcuts")
        }
    }
}

/// Keep search, hover and keyboard focus local to the sidebar. The preview needn't redraw for each keystroke.
struct SettingsSidebar: View {
    @Binding var page: SettingsPage
    @Binding var language: AppLanguage
    let animated: Bool
    @State private var search = ""
    @State private var hovered: SettingsPage?
    @FocusState private var searching: Bool
    @Namespace private var selection

    private var results: [SettingsPage] {
        let terms = search.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return SettingsPage.allCases }
        return SettingsPage.allCases.filter { item in
            let label = item.title + " " + item.keywords
            return terms.allSatisfy { label.localizedCaseInsensitiveContains(String($0)) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                NotchlyMark(side: 40).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notchly").font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(verbatim: "by xom9k  ·  " + VersionBadge.version)
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(secondaryText)
                }
            }.padding(.horizontal, 6)
            searchField.padding(.vertical, 14)
            ScrollView {
                let pages = results
                VStack(alignment: .leading, spacing: 2) {
                    if pages.isEmpty {
                        Text(tr("Нічого не знайдено", "No matching settings"))
                            .foregroundStyle(secondaryText).padding(10)
                    }
                    ForEach(pages, id: \.self) { item in
                        if search.isEmpty {
                            switch item {
                            case .appearance: heading(tr("Панель", "Panel"))
                            case .dock: heading(tr("Нижня панель", "Desktop")).padding(.top, 9)
                            case .media: heading(tr("Функції", "Features")).padding(.top, 9)
                            case .about: Divider().padding(.vertical, 8).padding(.horizontal, 8)
                            default: EmptyView()
                            }
                        }
                        link(to: item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(animated ? .smooth(duration: 0.2) : nil, value: page)
            }
            .scrollBounceBehavior(.basedOnSize)
            Divider().padding(.horizontal, 8).padding(.vertical, 8)
            Menu {
                Picker(tr("Мова", "Language"), selection: $language) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text($0.name).tag($0) }
                }.pickerStyle(.inline)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "globe").frame(width: 20)
                    Text(language.name)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }.padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
            }
            .menuIndicator(.hidden).menuStyle(.borderlessButton)
            .foregroundStyle(secondaryText).help(tr("Змінити мову", "Change language"))
        }
        .padding(.horizontal, 12).padding(.top, 37).padding(.bottom, 12)
        .frame(width: 206)
        .background(LinearGradient(colors: [settingsAccent.opacity(0.10), Color.primary.opacity(0.025)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(secondaryText)
            .padding(.leading, 9).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }

    private func select(_ item: SettingsPage) {
        search = ""
        searching = false
        page = item
    }

    private func link(to item: SettingsPage) -> some View {
        let selected = item == page
        return Button { select(item) } label: {
            HStack(spacing: 9) {
                Image(systemName: item.symbol).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 22, height: 22)
                    .background(item.color.gradient, in: .rect(cornerRadius: 6))
                Text(item.title).fontWeight(selected ? .semibold : .medium).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(height: 34)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9).fill(settingsAccent.opacity(0.16))
                        .matchedGeometryEffect(id: "selection", in: selection)
                } else if hovered == item {
                    RoundedRectangle(cornerRadius: 9).fill(surfaceColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            if over { hovered = item } else if hovered == item { hovered = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var searchField: some View {
        let label = tr("Пошук налаштувань", "Search settings")
        return HStack(spacing: 6) {
            Button { searching = true } label: { Image(systemName: "magnifyingglass") }
                .keyboardShortcut("f").accessibilityLabel(label).buttonStyle(.plain)
            TextField(label, text: $search).textFieldStyle(.plain).focused($searching)
                .onSubmit { if let first = results.first { select(first) } }
                .onExitCommand { search = ""; searching = false }
            if !search.isEmpty {
                Button { search = ""; searching = true } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel(tr("Очистити пошук", "Clear search"))
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 9).frame(height: 29)
        .background(surfaceColor, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? settingsAccent : .clear, lineWidth: 1.5))
    }
}
