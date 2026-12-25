import SwiftUI

extension SettingsPage {
    static func matching(_ query:String) -> [SettingsPage] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return allCases }
        return allCases.filter { page in
            let label = page.title+" "+page.keywords
            return terms.allSatisfy { label.localizedCaseInsensitiveContains($0) }
        }
    }
    private static var indicatorTerms:String {
        "ярк яркость яркости яскравість яскравості brightness громкость громкости гучність гучності volume клавиши клавіші hotkeys"
    }
    // Search for the setting as well as the page that contains it.
    var keywords: String {
        switch self {
        case .access: "accessibility permissions privacy microphone camera доступ разрешения дозволи микрофон камера запись екрана экрана " + Self.indicatorTerms
        case .dockMotion: "liquid spring popup window previews minimize genie движение эффекты сворачивание"
        case .dockWorkshop: "custom icons packs стили значков иконки"
        case .dockDisplays: "screens multiple displays мониторы екран"
        case .dockPets: "cat dog hamster хомяк хом’як кот пес"
        case .dockSpaces: "разделы горячие клавиши сочетания spaces shortcut key apps profiles groups applications программы папки приложения профили"
        case .dockClock: "часы время таймер дата годинник час время циферблат clock time face world"
        case .dockWeather: "weather city погода город місто"
        case .dockCalendar: "calendar reminders календарь календар нагадування напоминания"
        case .dockPaste: "clipboard paste history буфер обмена обміну история історія"
        case .dockTerminal: "terminal shell command терминал консоль команда"
        case .dockMetrics: "metrics processor memory traffic монитор процессор память сеть пам’ять мережа CPU RAM"
        case .dockDeveloper: "GitHub commits developer коммиты разработка програмування"
        case .appearance: tr("розмір чолки кути матеріал прозорість скло", "size notch corner radius material opacity glass shade")
        case .compact: tr("камера значки ширина музика хвиля заряд завантаження гучність живий хом’як", "camera icons width music waveform charging downloads volume live hamster pet") + " AirPods"
        case .popups: Self.indicatorTerms+" выключить включить положение расположение место placement сверху снизу верх низ знизу зверху top bottom " + tr("гучність звук яскравість екран клавіатура підсвітка картки завантаження анімація мова введення заряд ліміти", "volume mute brightness display keyboard light backlight cards hud downloads notification indicator charging limits playback keys input source pixels smooth ring duration") + " AirPods"
        case .tabs: tr("порядок меню навігація значки сторінки закріпити кількість стиль", "navigation pages bottom order rearrange icons pin number style pearl line glass")
        case .home: tr("програми файли годинник час дата фото блоки хом’як", "apps files clock time date photo blocks hamster pet")
        case .behavior: tr("вібрація наведення затримка анімації сторінка", "haptics vibration hover delay animations start page")
        case .bubble: tr("файли струшування", "files shake")
        case .dock: tr("програми папки посилання робочі простори монітори край масштаб збільшення наведення хвиля показувати системний dock macos розмір значків довжина ховати автоматично повний екран місце запущені смітник finder стан кнопка додати клік активна підписи сповіщення бейджі енергія акумулятор знімки", "pinned apps folders add running workspaces displays position hide auto magnification hover pointer wave zoom show macOS screen edge icon size maximum length auto-hide full screen reserve space finder trash status add button click active labels hover notification badges save battery screenshots")
        case .dockThemes: tr("іконки стилі колір анімація хом’як", "icons themes size effects pets hamster colors materials animation")
        case .dockWidgets: DockWidget.allCases.map(\.label).joined(separator:" ") + " widgets gallery"
        case .windows: tr("вікна перегляд перемикання", "option tab switcher previews keyboard windows") + " ⌥Tab"
        case .media: tr("музика браузер відтворення програми звук хвиля пауза фільтри", "music browser playback apps sound wave pause filters sources") + " YouTube Music Apple Spotify Safari Chrome"
        case .shots: "запись экран видео выделение монтаж редактор текст перевод захват скриншот снимок область облако отправка скролл запись экрана микрофон зйомка запис відео переклад хмара studio gif record recording cloud export video scroll webp subtitles S3 Drive ImgBB " + tr("скріншот скрін знімок екран область вікно текст малювати стрілка маркер гарячі клавіші папка буфер", "screenshot capture area window screen text OCR draw arrow highlighter shortcut hotkey folder clipboard")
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
    @Binding var expanded:Bool
    @State private var search = ""
    @State private var hovered: SettingsPage?
    @FocusState private var searching: Bool
    @Namespace private var selection

    private var results: [SettingsPage] {
        SettingsPage.matching(search)
    }

    private func section(_ item: SettingsPage) -> String? {
        switch item {
        case .dockThemes: return tr("Оформлення","Personalization")
        case .dockSpaces: return tr("Функції","Features")
        case .media: return tr("Параметри віджетів","Widget settings")
        case .shots: return "Notchly"
        case .about: return tr("Додатково","Advanced")
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Spacer()
                SettingsSidebarButton(expanded:$expanded,motion:animated)
            }.frame(height:52).padding(.trailing,8)
            searchField.padding(.horizontal,10).padding(.top,9)
            if search.isEmpty {
                identity.padding(.horizontal,10).padding(.bottom,20).padding(.top,18)
            }
            ScrollViewReader { reader in
                ScrollView {
                    let pages = results
                    VStack(alignment:.leading,spacing:0) {
                        if pages.isEmpty {
                            Text(tr("Нічого не знайдено", "No matching settings"))
                                .foregroundStyle(secondaryText).padding(10)
                        }
                        ForEach(pages,id:\.self) { item in
                            if search.isEmpty,let title = section(item) {
                                Text(title).font(.system(size:11.5,weight:.semibold)).foregroundStyle(.secondary)
                                    .padding(.leading,4).frame(height:19).padding(.top,13)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            link(to:item).id(item)
                        }
                        languages.padding(.top,12)
                    }
                    .padding(.horizontal,10).padding(.bottom,18)
                    .padding(.top,search.isEmpty ? 0:12)
                    .frame(maxWidth:.infinity,alignment:.leading)
                }.scrollBounceBehavior(.basedOnSize)
                    .onChange(of:page,initial:true) { _,target in
                        if !search.isEmpty && !results.contains(target) { search = "" }
                        reader.scrollTo(target,anchor:nil)
                    }
            }
        }
        .frame(width:230)
        .background(SettingsPaint.sidebar)
    }
    private var identity:some View {
        HStack(spacing:12) {
            NotchlyMark(side:34).frame(width:34,height:34)
            VStack(alignment:.leading,spacing:2) {
                Text("Notchly").font(.system(size:13.5,weight:.semibold))
                Text(verbatim:VersionBadge.version.isEmpty ? advancedTitle:"v"+VersionBadge.version).font(.system(size:11.5)).foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(.horizontal,8).frame(height:38)
    }
    private var languages:some View {
        Menu {
            Picker(tr("Мова","Language"),selection:$language) {
                ForEach(AppLanguage.allCases,id:\.self) { Text($0.name).tag($0) }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing:8) {
                Image(systemName:"globe").frame(width:20)
                Text(language.name)
                Spacer()
                Image(systemName:"chevron.up.chevron.down").font(.system(size:10,weight:.semibold))
            }.padding(.horizontal,9).frame(height:30).contentShape(Rectangle())
        }.menuIndicator(.hidden).menuStyle(.borderlessButton)
            .foregroundStyle(secondaryText).help(tr("Змінити мову","Change language"))
    }

    private func select(_ item: SettingsPage) {
        search = ""
        searching = false
        page = item
    }

    private func link(to item: SettingsPage) -> some View {
        let selected = item == page
        return Button { select(item) } label: {
            HStack(spacing:7) {
                PreferenceBadge(page:item)
                Text(item.title).font(.system(size:13.5,weight:selected ? .semibold:.medium))
                    .foregroundStyle(selected ? Color.white:Color.primary).lineLimit(1).minimumScaleFactor(0.86)
                Spacer(minLength:0)
            }
            .padding(.horizontal,9).frame(height:32)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius:8).fill(SettingsPaint.accent)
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
        .font(.system(size:13.5)).padding(.horizontal,10).frame(height:28)
        .background(.primary.opacity(0.15),in:Capsule())
        .overlay(Capsule().strokeBorder(searching ? SettingsPaint.accent:SettingsPaint.line,lineWidth:1))
    }
}
