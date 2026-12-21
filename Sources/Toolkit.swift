import AppKit
import SwiftUI
@preconcurrency import AVFoundation
import Darwin
import EventKit
@preconcurrency import WebKit

private let kitLilac = Color(red: 0.73, green: 0.64, blue: 1)
private let kitInputFill = Color.white.opacity(0.08)
private let kitWidth: CGFloat = 466
private let kitHeight = SectionID.tools.contentHeight
private let kitBodyHeight = kitHeight - 36
private let kitSecondary = Color.white.opacity(0.65)
private var kitLocale: Locale { AppLanguage.current.locale }
private func kitNotify(_ name: String, _ flag: Bool? = nil) {
    NotificationCenter.default.post(name: Notification.Name("Notchly" + name), object: flag)
}

enum KitTool: CaseIterable {
    case notes, apps, clip, web, counter, dates, mirror, speed, water, until

    var title: String {
        switch self {
        case .notes: tr("Нотатки", "Notes")
        case .apps: tr("Програми", "Apps")
        case .clip: tr("Буфер обміну", "Clipboard")
        case .web: tr("Вебпошук", "Search")
        case .counter: tr("Лічильник", "Counter")
        case .dates: tr("Календар", "Calendar")
        case .mirror: tr("Дзеркало", "Mirror")
        case .speed: tr("Мережа", "Network")
        case .water: tr("Вода", "Water")
        case .until: tr("До події", "Countdown")
        }
    }

    var style: (symbol: String, color: Color, caption: String) {
        switch self {
        case .counter: return ("plus.forwardslash.minus", Color(red: 1, green: 0.63, blue: 0.42), tr("Облік дій", "Count activities"))
        case .until: return ("calendar.badge.clock", Color(red: 0.71, green: 0.74, blue: 1), tr("Відлік днів", "Count down to an event"))
        case .notes: return ("note.text", Color(red: 1, green: 0.79, blue: 0.38), tr("Швидкий запис", "Quick note"))
        case .apps: return ("square.grid.2x2.fill", kitLilac, tr("Запуск", "Open an app"))
        case .clip: return ("doc.on.clipboard.fill", Color(red: 0.3, green: 0.84, blue: 0.72), tr("Історія тексту", "Clipboard history"))
        case .web: return ("safari.fill", Color(red: 0.43, green: 0.68, blue: 1), tr("Закладки", "Bookmarks"))
        case .dates: return ("calendar", Color(red: 1, green: 0.48, blue: 0.56), tr("Огляд місяця", "Month view"))
        case .mirror: return ("camera.fill", Color(red: 1, green: 0.61, blue: 0.81), tr("Наживо", "Live camera preview"))
        case .speed: return ("waveform.path.ecg", Color(red: 0.61, green: 0.88, blue: 0.48), tr("Швидкість", "Network speed"))
        case .water: return ("drop.fill", Color(red: 0.3, green: 0.8, blue: 1), tr("Склянки за день", "Daily water intake"))
        }
    }
}

@MainActor
final class Toolkit: ObservableObject {
    fileprivate let camera = KitCamera()
    @Published fileprivate var section: KitTool? {
        didSet { if section != .mirror { camera.stop() } }
    }
    @Published fileprivate var notes = UserDefaults.standard.string(forKey: "kit.notes") ?? "" {
        didSet { UserDefaults.standard.set(notes, forKey: "kit.notes") }
    }
    @Published fileprivate var bookmarks = UserDefaults.standard.stringArray(forKey: "kit.bookmarks") ?? [] {
        didSet { UserDefaults.standard.set(bookmarks, forKey: "kit.bookmarks") }
    }
    @Published fileprivate var favorites = UserDefaults.standard.stringArray(forKey: "kit.favorites") ?? [] {
        didSet { UserDefaults.standard.set(favorites, forKey: "kit.favorites") }
    }
    @Published fileprivate var history = [String]()
    @Published fileprivate var recording = false
    @Published fileprivate var clipboardDenied = false
    private var lastChange = 0
    private var monitor: Timer?

    init() {}

    func open(_ tool: KitTool) { section = tool }

    func grid() { section = nil }

    // The panel restores the current tool on hover. Camera use still needs a fresh click.
    func dismiss() { camera.stop() }

    fileprivate func setRecording(_ enabled: Bool) {
        monitor?.invalidate()
        monitor = nil
        clipboardDenied = false
        recording = enabled
        if !enabled { history.removeAll(); return }
        let board = NSPasteboard.general
        lastChange = board.changeCount
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny {
            requestPasteboardSetting()
            return
        }
        monitor = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.readNewText() }
        }
        monitor?.tolerance = 0.15
    }

    private func requestPasteboardSetting() {
        setRecording(false)
        clipboardDenied = true
    }

    private func readNewText() {
        guard recording else { return }
        let board = NSPasteboard.general
        guard lastChange != board.changeCount else { return }
        lastChange = board.changeCount
        let formats = board.types ?? []
        guard formats.contains(.string), !formats.contains(.fileURL),
              !formats.contains(where: {
                  let type = $0.rawValue.lowercased()
                  return type.contains("transient") || type.contains("concealed") ||
                      type.contains("autogenerated") || type.contains("password")
              }) else { return }
        let text = board.string(forType: .string)
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny || board.accessBehavior == .ask {
            requestPasteboardSetting()
            return
        }
        guard let text, board.changeCount == lastChange, recording,
              text.utf8.count <= 100_000, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        history = [text] + history.filter { $0 != text }.prefix(19)
    }

    fileprivate func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        lastChange = board.changeCount
    }
}

private struct KitHover: ButtonStyle {
    let base: Color
    var radius: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        Hit(label: configuration.label, pressed: configuration.isPressed, base: base, radius: radius)
    }
    private struct Hit: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let base: Color
        let radius: CGFloat
        @State var hovered = false
        var body: some View {
            label.background(base, in: RoundedRectangle(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).fill(.white.opacity(pressed ? 0.14 : hovered ? 0.065 : 0)))
                .contentShape(RoundedRectangle(cornerRadius: radius))
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.12), value: hovered)
        }
    }
}

private struct KitIcon: View {
    let symbol: String
    let label: String
    var tint = Color.white
    let action: () -> Void
    init(_ symbol: String, _ label: String, tint: Color = .white, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.tint = tint
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint).frame(width: 30, height: 30)
        }
        .buttonStyle(KitHover(base: .clear, radius: 15))
        .help(label).accessibilityLabel(label)
    }
}

private struct KitInput: View {
    let placeholder: String
    var icon = "magnifyingglass"
    @Binding var text: String
    let submit: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(kitSecondary)
            TextField(placeholder, text: $text).textFieldStyle(.plain)
                .font(.system(size: 13)).onSubmit(submit)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(kitSecondary) }
                    .buttonStyle(.plain).help(tr("Очистити", "Clear"))
            }
        }
        .padding(.horizontal, 12).frame(height: 30)
        .background(kitInputFill, in: Capsule())
        .simultaneousGesture(TapGesture().onEnded { kitNotify("Keyboard") })
    }
}

struct ToolkitPage: View {
    @ObservedObject var kit: Toolkit
    var body: some View {
        Group {
            if let section = kit.section {
                switch section {
                case .dates: KitMonth(goBack: kit.grid)
                case .web: KitWeb(kit: kit)
                default:
                    VStack(spacing: 6) {
                        HStack(spacing: 9) {
                            KitIcon("chevron.left", tr("До інструментів", "Back to tools"), action: kit.grid)
                            Text(section.title).font(.system(size: 14, weight: .semibold))
                            Spacer(minLength: 4)
                            options(section)
                        }.frame(height: 30)
                        Group {
                            switch section {
                            case .notes: notes
                            case .apps: KitApps(kit: kit)
                            case .clip: KitClipboard(kit: kit)
                            case .mirror: KitMirror(camera: kit.camera)
                            case .water: KitWater()
                            case .speed: KitNetwork()
                            case .counter: KitCounter()
                            case .until: KitCountdown()
                            case .dates, .web: EmptyView()
                            }
                        }
                        .frame(width: kitWidth, height: kitBodyHeight)
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 5), spacing: 8) {
                    ForEach(KitTool.allCases, id: \.self) { item in
                        Button { kit.open(item) } label: {
                            VStack(spacing: 7) {
                                Image(systemName: item.style.symbol).font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(item.style.color).frame(width: 33, height: 33)
                                    .background(item.style.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                                    .overlay(alignment: .topTrailing) {
                                        if item == .clip && kit.recording {
                                            Text(String(kit.history.count)).font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.black).frame(width: 18, height: 16)
                                                .background(item.style.color, in: Capsule()).offset(x: 9, y: -4)
                                        }
                                    }
                                Text(item == .clip ? tr("Буфер", "Clipboard") : item.title).font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1).minimumScaleFactor(0.93)
                            }
                            .frame(maxWidth: .infinity).frame(height: 82)
                        }.buttonStyle(KitHover(base: .clear, radius: 15))
                            .help(item.style.caption)
                    }
                }
            }
        }.frame(width: kitWidth, height: kitHeight)
            .foregroundStyle(Color.white).tint(kitLilac)
            .onDisappear { kit.camera.stop() }
    }

    @ViewBuilder private func options(_ section: KitTool) -> some View {
        switch section {
        case .counter, .until, .notes:
            Text(tr("Зберігається на Mac", "Saved on this Mac")).font(.caption).foregroundStyle(kitSecondary)
            if section == .notes {
                KitIcon("doc.on.doc", tr("Скопіювати запис", "Copy note")) { kit.copy(kit.notes) }.disabled(kit.notes.isEmpty)
            }
        case .clip:
            if kit.recording {
                KitIcon("trash", tr("Очистити історію", "Clear history")) { kit.history.removeAll() }
            }
            Toggle(tr("Історія", "History"), isOn: Binding(get: { kit.recording }, set: kit.setRecording))
                .toggleStyle(.switch).controlSize(.small)
        case .web, .dates: EmptyView()
        case .speed:
            Text(tr("Wi-Fi та Ethernet · остання хвилина", "Wi-Fi and Ethernet · last minute")).font(.caption).foregroundStyle(kitSecondary)
        case .apps:
            Text(tr("Зірочка закріплює програму вгорі", "Star an app to pin it to the top")).font(.caption).foregroundStyle(kitSecondary)
        case .mirror:
            Text(tr("Лише перегляд · без запису", "Live preview · no recording")).font(.caption).foregroundStyle(kitSecondary)
        case .water:
            Text(tr("1 склянка · 250 мл", "1 glass · 250 mL")).font(.caption).foregroundStyle(kitSecondary)
        }
    }

    private var notes: some View {
        TextEditor(text: $kit.notes)
            .font(.system(size: 14)).scrollContentBackground(.hidden).lineSpacing(3)
            .overlay(alignment: .topLeading) {
                if kit.notes.isEmpty {
                    Text(tr("Запиши ідею, поки пам’ятаєш…", "Jot down an idea…")).font(.system(size: 14))
                        .foregroundStyle(kitSecondary).padding(.leading, 5).allowsHitTesting(false)
                }
            }
            .padding(12)
            .simultaneousGesture(TapGesture().onEnded { kitNotify("Keyboard") })
    }
}

private struct KitClipboard: View {
    @ObservedObject var kit: Toolkit
    @State private var copied: String?
    private var hint: String {
        if kit.clipboardDenied {
            return tr("Дозволь доступ до буфера обміну для «Notchly» в Системних параметрах і ввімкни історію знову.",
                      "Allow Notchly to access the clipboard in System Settings, then turn history back on.")
        }
        return tr("До 20 записів у пам’яті Mac. Вимкнення очищає історію.\nКонфіденційний текст без позначки теж може зберегтися.",
                  "Keeps up to 20 items in memory until you turn history off.\nSensitive text may be saved if it isn’t marked as private.")
    }
    var body: some View {
        if kit.history.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 21)).foregroundStyle(KitTool.clip.style.color)
                Text(kit.recording ? tr("Скопіюй текст, щоб додати його сюди", "Copy text to add it here") : tr("Історію вимкнено", "Clipboard history is off"))
                    .font(.system(size: 15, weight: .semibold))
                Text(hint)
                    .multilineTextAlignment(.center).foregroundStyle(kitSecondary).font(.system(size: 12))
                    .lineSpacing(2).frame(width: 432)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(kit.history, id: \.self) { snippet in
                        HStack(spacing: 6) {
                            Button {
                                kit.copy(snippet)
                                copied = snippet
                            } label: {
                                HStack {
                                    Text(String(snippet.prefix(180))).lineLimit(1).truncationMode(.tail)
                                    Spacer()
                                    Image(systemName: copied == snippet ? "checkmark" : "doc.on.doc").foregroundStyle(kitLilac)
                                }.padding(.horizontal, 12).frame(height: 38)
                            }.buttonStyle(KitHover(base: .clear)).help(tr("Скопіювати", "Copy"))
                            KitIcon("xmark", tr("Забрати з історії", "Remove from history")) { kit.history.removeAll { $0 == snippet } }
                        }
                    }
                }
            }.task(id: copied) {
                guard copied != nil else { return }
                try? await Task.sleep(for: .seconds(1.3))
                if !Task.isCancelled { copied = nil }
            }
        }
    }
}

private struct KitWebView: NSViewRepresentable {
    let page: WKWebView
    func makeNSView(context: Context) -> WKWebView { page }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

@MainActor private final class KitBrowser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var page: WKWebView?
    @Published private(set) var address: URL?
    @Published private(set) var loading = false
    @Published private(set) var back = false
    @Published private(set) var forward = false
    @Published var error: String?

    static func allowed(_ url: URL?) -> Bool {
        guard let url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, let host = url.host, host.contains(".")
        else { return false }
        return true
    }

    func visit(_ url: URL) {
        guard Self.allowed(url) else { error = tr("Доступні лише вебадреси HTTP та HTTPS.", "Use an HTTP or HTTPS address."); return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        let browser = WKWebView(frame: .zero, configuration: config)
        browser.navigationDelegate = self
        browser.uiDelegate = self
        browser.pageZoom = 0.8
        address = url
        loading = true
        error = nil
        page = browser
        browser.load(URLRequest(url: url))
    }

    func close() {
        page?.navigationDelegate = nil
        page?.uiDelegate = nil
        page?.stopLoading()
        page = nil
        address = nil
        loading = false
        back = false
        forward = false
        error = nil
    }
    func stopOrRefresh() {
        if loading {
            page?.stopLoading()
            loading = false
        } else if let address {
            error = nil
            loading = true
            page?.load(URLRequest(url: address))
        }
    }

    private func update(_ view: WKWebView) {
        if let url = view.url, Self.allowed(url) { address = url }
        back = view.canGoBack
        forward = view.canGoForward
    }
    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame != nil, !action.shouldPerformDownload, Self.allowed(action.request.url)
        else { decisionHandler(.cancel); return }
        decisionHandler(.allow)
    }
    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard Self.allowed(response.response.url), response.canShowMIMEType else {
            if response.isForMainFrame {
                loading = false
                error = tr("Цей вміст не підтримується. Відкрий його у браузері.", "Open this content in your browser to view it.")
            }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ view: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        completionHandler(nil)
    }
    func webView(_ view: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
    func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        error = nil
        loading = true
        update(view)
    }
    func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) { update(view) }
    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        update(view)
    }
    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError failure: Error) {
        loading = false
        update(view)
        if (failure as NSError).code != NSURLErrorCancelled {
            error = tr("Не вдалося завантажити сторінку. Перевір мережу або відкрий сайт у браузері.",
                       "Couldn’t load the page. Check your connection or open it in your browser.")
        }
    }
    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError failure: Error) {
        webView(view, didFail: navigation, withError: failure)
    }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        loading = false
        error = tr("Показ сторінки перервано. Онови її, щоб продовжити.", "The page closed unexpectedly. Reload it to continue.")
    }
}

private struct KitWeb: View {
    @ObservedObject var kit: Toolkit
    @StateObject private var browser = KitBrowser()
    @State private var query = ""
    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var address: URL? {
        let input = trimmed
        guard !input.isEmpty, !input.contains(where: { $0.isWhitespace }) else { return nil }
        let raw = input.contains("://") ? input : "https://" + input
        guard let url = URL(string: raw), KitBrowser.allowed(url) else { return nil }
        return url
    }
    private func open(_ url: URL) {
        guard KitBrowser.allowed(url) else { browser.error = tr("Перевір адресу сайту.", "Check the web address."); return }
        if NSWorkspace.shared.open(url) { kitNotify("Close") } else { browser.error = tr("Не вдалося відкрити браузер.", "Couldn’t open the browser.") }
    }
    private func submit(inside: Bool) {
        guard !trimmed.isEmpty else { return }
        if let address {
            if inside { browser.visit(address) } else { open(address) }
            return
        }
        if trimmed.contains("://") || (!trimmed.contains(" ") && URLComponents(string: trimmed)?.scheme != nil) {
            browser.error = tr("Введи адресу сайту HTTP чи HTTPS або пошуковий запит.", "Enter an HTTP or HTTPS address or a search term.")
            return
        }
        var site = URLComponents(string: "https://duckduckgo.com/")
        site?.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        // A literal + is a space in many web form query strings.
        let escaped = site?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        site?.percentEncodedQuery = escaped
        if let url = site?.url {
            if inside { browser.visit(url) } else { open(url) }
        }
    }
    @ViewBuilder private func bookmark(_ url: URL) -> some View {
        let marked = kit.bookmarks.contains(url.absoluteString)
        KitIcon(marked ? "bookmark.fill" : "bookmark",
                marked ? tr("Видалити закладку", "Remove bookmark") : tr("Додати до закладок", "Add bookmark"), tint: kitLilac) {
            if marked { kit.bookmarks.removeAll { $0 == url.absoluteString } }
            else { kit.bookmarks.insert(url.absoluteString, at: 0) }
        }
    }
    var body: some View {
        ZStack {
            if let page = browser.page { mini(page) }
            else {
                VStack(spacing: 6) {
                    HStack(spacing: 9) {
                        KitIcon("chevron.left", tr("До інструментів", "Back to tools"), action: kit.grid)
                        Text(KitTool.web.title).font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text(tr("DuckDuckGo · у панелі або браузері", "DuckDuckGo · in Notchly or your browser")).font(.caption).foregroundStyle(kitSecondary)
                    }.frame(height: 30)
                    search.frame(width: kitWidth, height: kitBodyHeight)
                }
            }
        }
        .frame(width: kitWidth, height: kitHeight)
        .onDisappear { browser.close() }
    }
    private func mini(_ page: WKWebView) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                KitIcon("chevron.left", tr("Назад", "Back")) { page.goBack() }.disabled(!browser.back).opacity(browser.back ? 1 : 0.4)
                KitIcon("chevron.right", tr("Уперед", "Forward")) { page.goForward() }.disabled(!browser.forward).opacity(browser.forward ? 1 : 0.4)
                KitIcon(browser.loading ? "xmark" : "arrow.clockwise",
                        browser.loading ? tr("Зупинити", "Stop") : tr("Оновити", "Reload"), action: browser.stopOrRefresh)
                if browser.loading { ProgressView().controlSize(.small) }
                if let url = browser.address {
                    Text(url.host ?? url.absoluteString).font(.system(size: 12, weight: .medium))
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity)
                        .help(url.absoluteString)
                    bookmark(url)
                    KitIcon("arrow.up.right", tr("Відкрити в браузері", "Open in browser")) { open(url) }
                }
                KitIcon("xmark.circle.fill", tr("Закрити сторінку", "Close page"), action: browser.close)
            }.frame(height: 30)
            KitWebView(page: page)
                .frame(width: kitWidth, height: kitHeight - 34)
                .overlay {
                    if let error = browser.error {
                        Text(error).font(.system(size: 12)).foregroundStyle(kitSecondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .simultaneousGesture(TapGesture().onEnded { kitNotify("Keyboard") })
        }
    }
    private var search: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                KitInput(placeholder: tr("Запит або адреса сайту", "Search or enter an address"), text: $query) { submit(inside: false) }
                if let address { bookmark(address) }
                Button { submit(inside: true) } label: {
                    Label(tr("У Notchly", "In Notchly"), systemImage: "rectangle.inset.filled")
                        .font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 30)
                        .foregroundStyle(kitLilac)
                }.buttonStyle(KitHover(base: .clear, radius: 15)).disabled(trimmed.isEmpty)
                    .help(tr("Відкрити в тимчасовому вікні в панелі", "Open a temporary page in Notchly"))
                KitIcon("arrow.up.right", tr("Відкрити в браузері", "Open in browser")) { submit(inside: false) }.disabled(trimmed.isEmpty)
            }
            if let error = browser.error {
                Text(error).foregroundStyle(.orange).onChange(of: query) { browser.error = nil }
            }
            if kit.bookmarks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bookmark").font(.system(size: 20)).foregroundStyle(KitTool.web.style.color)
                    Text(tr("Щоб зберегти сайт, введи адресу й натисни значок закладки.", "Enter an address and click the bookmark icon to save a site."))
                        .font(.system(size: 12)).foregroundStyle(kitSecondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(kit.bookmarks, id: \.self) { link in
                            HStack {
                                Button { if let url = URL(string: link) { open(url) } } label: {
                                    Label(link, systemImage: "bookmark.fill").lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                }.buttonStyle(KitHover(base: .clear)).help(link)
                                KitIcon("rectangle.inset.filled", tr("Відкрити в панелі", "Open in Notchly")) {
                                    if let url = URL(string: link) { browser.visit(url) }
                                }
                                KitIcon("xmark", tr("Видалити закладку", "Remove bookmark")) { kit.bookmarks.removeAll { $0 == link } }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct KitApps: View {
    @ObservedObject var kit: Toolkit
    @State private var search = ""
    @State private var apps: [Entry] = []
    @State private var error = false
    @State private var scanned = false
    private struct Entry: Identifiable {
        let id: String
        let name: String
    }
    private var results: [Entry] {
        let pinned = Set(kit.favorites)
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = apps.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) || ($0.id as NSString).lastPathComponent.localizedCaseInsensitiveContains(term) }
        return matching.filter { pinned.contains($0.id) } + matching.filter { !pinned.contains($0.id) }
    }
    private nonisolated static func scan() -> [Entry] {
        let fs = FileManager.default
        var entries = Set(["/System/Library/CoreServices/Finder.app"])
        func visit(_ root: URL, deep: Bool) {
            guard let children = try? fs.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: .skipsHiddenFiles) else { return }
            for url in children {
                if url.pathExtension.lowercased() == "app" { entries.insert(url.path) }
                else if deep, let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
                        values.isDirectory == true, values.isPackage != true {
                    visit(url, deep: false)
                }
            }
        }
        for root in [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                     fs.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] {
            visit(root, deep: true)
        }
        return entries.map { path in
            let name = fs.displayName(atPath: path)
            return Entry(id: path, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private func launch(_ entry: Entry) {
        error = false
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: entry.id), configuration: .init()) { result, _ in
            DispatchQueue.main.async {
                if result != nil { kitNotify("Close") } else { error = true }
            }
        }
    }
    var body: some View {
        let items = results
        VStack(spacing: 8) {
            KitInput(placeholder: tr("Знайти програму", "Find an app"), text: $search) {
                if let first = results.first { launch(first) }
            }
            if error { Text(tr("Не вдалося відкрити програму", "Couldn’t open the app")).foregroundStyle(.orange) }
            if items.isEmpty {
                Text(scanned ? tr("Програму не знайдено", "No matching apps") : tr("Шукаємо програми…", "Finding apps…"))
                    .foregroundStyle(kitSecondary).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(items) { app in
                            let pinned = kit.favorites.contains(app.id)
                            HStack(spacing: 4) {
                                Button { launch(app) } label: {
                                    HStack(spacing: 9) {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.id))
                                            .resizable().frame(width: 28, height: 28)
                                        Text(app.name).lineLimit(1)
                                        Spacer(minLength: 0)
                                    }.padding(.horizontal, 7).frame(height: 40)
                                }.buttonStyle(KitHover(base: .clear)).help(app.id)
                                KitIcon(pinned ? "star.fill" : "star", pinned ? tr("Відкріпити", "Unpin") : tr("Закріпити", "Pin"),
                                        tint: pinned ? .yellow : kitSecondary) {
                                    if pinned { kit.favorites.removeAll { $0 == app.id } }
                                    else { kit.favorites.append(app.id) }
                                }
                            }
                        }
                    }
                }.id(search)
            }
        }.task {
            let entries = await Task.detached(priority: .userInitiated) { Self.scan() }.value
            if !Task.isCancelled { apps = entries; scanned = true }
        }
    }
}

@MainActor private final class KitCamera: ObservableObject {
    @Published var active = false
    @Published var waiting = false
    enum Problem {
        case denied, unavailable
        var message: String {
            switch self {
            case .denied:
                tr("Дозволь доступ до камери в розділі «Приватність і безпека» Системних параметрів.",
                   "Allow camera access in System Settings under Privacy & Security.")
            case .unavailable:
                tr("Камера недоступна. Перевір підключення й спробуй ще раз.",
                   "Camera unavailable. Check the connection and try again.")
            }
        }
    }
    @Published var problem: Problem?
    // Session configuration, startup and shutdown are serialized on the capture queue.
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "obriy.mirror.capture", qos: .userInitiated)
    private var request = UUID()

    func start() {
        guard !active, !waiting else { return }
        let ticket = UUID()
        request = ticket
        problem = nil
        waiting = true
        Task { [weak self] in
            let ask = AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
            if ask { kitNotify("Hold", true) }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            if ask { kitNotify("Hold", false) }
            guard let self, ticket == request else { return }
            guard allowed else {
                waiting = false
                problem = .denied
                return
            }
            queue.async { [weak self, session] in
                if session.inputs.isEmpty,
                   let camera = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: camera),
                   session.canAddInput(input) {
                    session.addInput(input)
                }
                if !session.inputs.isEmpty { session.startRunning() }
                let success = session.isRunning
                DispatchQueue.main.async { [weak self] in
                    guard let self, request == ticket else { return }
                    waiting = false
                    active = success
                    if !success { problem = .unavailable }
                }
            }
        }
    }

    func stop() {
        guard active || waiting else { return }
        request = UUID()
        active = false
        waiting = false
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
            for input in session.inputs { session.removeInput(input) }
        }
    }
}

private struct KitPreview: NSViewRepresentable {
    let session: AVCaptureSession
    let active: Bool
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer = preview
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.isHidden = !active
        if active, let link = (nsView.layer as? AVCaptureVideoPreviewLayer)?.connection, link.isVideoMirroringSupported {
            link.automaticallyAdjustsVideoMirroring = false
            link.isVideoMirrored = true
        }
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        (nsView.layer as? AVCaptureVideoPreviewLayer)?.session = nil
    }
}

private struct KitMirror: View {
    @ObservedObject var camera: KitCamera
    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                KitPreview(session: camera.session, active: camera.active)
                if camera.waiting { ProgressView() }
                else if !camera.active { Image(systemName: "person.crop.rectangle").font(.system(size: 38)).foregroundStyle(KitTool.mirror.style.color) }
            }
            .frame(width: 242, height: kitBodyHeight).clipShape(RoundedRectangle(cornerRadius: 18))
            VStack(spacing: 10) {
                Text(camera.problem?.message ?? tr("Камера вимкнеться, коли ти закриєш дзеркало.", "The camera turns off when you close the mirror."))
                    .multilineTextAlignment(.center).foregroundStyle(kitSecondary).font(.system(size: 13))
                Button {
                    if camera.active { camera.stop() } else { camera.start() }
                } label: {
                    Label(camera.active ? tr("Вимкнути", "Turn off") : tr("Увімкнути камеру", "Turn on camera"),
                          systemImage: camera.active ? "video.slash.fill" : "video.fill")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 16).frame(height: 34)
                }.buttonStyle(KitHover(base: kitLilac, radius: 17)).disabled(camera.waiting)
            }.padding(.horizontal, 5).frame(maxWidth: .infinity)
        }.onDisappear { camera.stop() }
    }
}

private struct KitWater: View {
    @AppStorage("kit.water.day") private var day = 0.0
    @AppStorage("kit.water.amount") private var amount = 0
    private var color: Color { KitTool.water.style.color }
    private func adjust(_ change: Int) {
        let today = Calendar.current.startOfDay(for: .now).timeIntervalSince1970
        amount = max(0, (day == today ? amount : 0) + change)
        day = today
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            let count = day == Calendar.current.startOfDay(for: tick.date).timeIntervalSince1970 ? amount : 0
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    ForEach(0..<8, id: \.self) { i in
                        Image(systemName: i < count ? "drop.fill" : "drop")
                            .font(.system(size: 24)).foregroundStyle(i < count ? color : color.opacity(0.25))
                    }
                }
                HStack(spacing: 30) {
                    KitIcon("minus", tr("Відняти склянку", "Remove a glass")) { adjust(-1) }.disabled(count == 0).opacity(count == 0 ? 0.35 : 1)
                    Text(tr("\(count * 250) мл", "\(count * 250) mL")).font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit().frame(minWidth: 160)
                    KitIcon("plus", tr("Додати склянку", "Add a glass"), tint: color) { adjust(1) }
                }
                Text(tr("Сьогодні · \(count) із 8 склянок", "Today · \(count) of 8 glasses")).foregroundStyle(kitSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct KitNetwork: View {
    private struct Sample {
        var down: Double = 0
        var up: Double = 0
    }
    private struct Totals {
        let down, up: UInt32
        static func read() -> [String: Totals] {
            var head: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&head) == 0, let head else { return [:] }
            defer { freeifaddrs(head) }
            var output: [String: Totals] = [:]
            var node: UnsafeMutablePointer<ifaddrs>? = head
            while let row = node?.pointee {
                node = row.ifa_next
                guard let address = row.ifa_addr, address.pointee.sa_family == AF_LINK,
                      let raw = row.ifa_data, let name = row.ifa_name else { continue }
                let id = String(cString: name)
                guard id.hasPrefix("en"), row.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
                let data = raw.loadUnaligned(as: if_data.self)
                output[id] = Totals(down: data.ifi_ibytes, up: data.ifi_obytes)
            }
            return output
        }
    }
    @State private var points: [Sample] = []
    @State private var available = true
    private var incoming: Color { KitTool.speed.style.color }
    private func rate(_ bytes: Double) -> String {
        if bytes >= 1e9 { return String(format: tr("%.2f ГБ/с", "%.2f GB/s"), locale: kitLocale, bytes / 1e9) }
        if bytes >= 1e6 { return String(format: tr("%.2f МБ/с", "%.2f MB/s"), locale: kitLocale, bytes / 1e6) }
        return String(format: tr("%.1f КБ/с", "%.1f KB/s"), locale: kitLocale, bytes / 1000)
    }
    private func value(_ label: String, _ symbol: String, _ bytes: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(label, systemImage: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(color)
            Text(points.isEmpty || !available ? "—" : rate(bytes)).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
        }
    }
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 11) {
                value(tr("Отримано", "Download"), "arrow.down", points.last?.down ?? 0, incoming)
                value(tr("Надіслано", "Upload"), "arrow.up", points.last?.up ?? 0, kitLilac)
            }.frame(width: 150, height: kitBodyHeight)
            Canvas { context, size in
                let ceiling = max(1000, points.map { max($0.up, $0.down) }.max() ?? 0)
                for i in 0...4 {
                    let y = size.height * CGFloat(i) / 4
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(line, with: .color(.white.opacity(0.12)), lineWidth: 1)
                }
                for down in [true, false] {
                    var path = Path()
                    let color = down ? incoming : kitLilac
                    for (i, sample) in points.enumerated() {
                        let x = size.width * Double(60 - points.count + i) / 59
                        let y = size.height * (1 - (down ? sample.down : sample.up) / ceiling)
                        let point = CGPoint(x: x, y: y)
                        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        if i == points.count - 1 {
                            context.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(color))
                        }
                    }
                    context.stroke(path, with: .color(color), lineWidth: 2)
                }
            }
            .overlay {
                if !available { Text(tr("Немає активних інтерфейсів", "No active connections")).foregroundStyle(kitSecondary) }
                else if points.isEmpty { Text(tr("Вимірювання…", "Measuring…")).foregroundStyle(kitSecondary) }
            }
            .padding(18)
        }.task {
            var previous = Totals.read()
            var time = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
                let current = Totals.read()
                let now = ProcessInfo.processInfo.systemUptime
                let elapsed = max(0.1, now - time)
                available = !current.isEmpty
                var sample = Sample()
                for (id, value) in current {
                    guard let last = previous[id] else { continue }
                    // BSD interface counters wrap at 2^32 bytes.
                    sample.down += Double(value.down &- last.down) / elapsed
                    sample.up += Double(value.up &- last.up) / elapsed
                }
                points = Array(points.suffix(59)) + [sample]
                previous = current
                time = now
            }
        }
    }
}

private struct KitCounter: View {
    @AppStorage("kit.counterLabel") private var title = ""
    @AppStorage("kit.counterValue") private var value = 0
    @State private var confirming = false
    var body: some View {
        VStack(spacing: 5) {
            KitInput(placeholder: tr("Що рахуємо?", "What are you counting?"), icon: "pencil", text: $title) { }
                .frame(width: 260)
            HStack(spacing: 24) {
                KitIcon("minus", tr("Відняти один", "Subtract one")) { value -= 1 }.disabled(value <= 0)
                Text("\(value)").font(.system(size: 39, weight: .semibold, design: .rounded))
                    .monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: 180)
                KitIcon("plus", tr("Додати один", "Add one"), tint: KitTool.counter.style.color) { value += 1 }
                    .disabled(value >= 999_999_999)
            }
            HStack(spacing: 16) {
                if confirming {
                    Button(tr("Скасувати", "Cancel")) { confirming = false }.buttonStyle(.plain)
                    Button(tr("Обнулити", "Reset")) { value = 0; confirming = false }.buttonStyle(.plain).foregroundStyle(.red)
                } else {
                    Button(tr("Скинути лічильник", "Reset counter")) { confirming = true }
                        .buttonStyle(.plain).foregroundStyle(kitSecondary).disabled(value == 0)
                }
            }.font(.system(size: 12, weight: .medium)).frame(height: 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct KitCountdown: View {
    @AppStorage("kit.countdownLabel") private var title = ""
    @AppStorage("kit.countdownDate") private var stored = 0.0
    private let calendar = Calendar(identifier: .gregorian)
    private var target: Binding<Date> {
        Binding(get: { stored == 0 ? Date.now : Date(timeIntervalSince1970: stored) },
                set: { stored = calendar.startOfDay(for: $0).timeIntervalSince1970 })
    }
    private func unit(_ count: Int) -> String {
        if AppLanguage.current == .en { return count == 1 ? "day" : "days" }
        if 11...14 ~= count % 100 { return "днів" }
        switch count % 10 { case 1: return "день"; case 2...4: return "дні"; default: return "днів" }
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: tick.date),
                                               to: calendar.startOfDay(for: target.wrappedValue)).day ?? 0
            HStack(spacing: 16) {
                VStack(spacing: 8) {
                    Text(days == 0 ? tr("Сьогодні", "Today") : "\(abs(days)) \(unit(abs(days)))")
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(KitTool.until.style.color)
                        .lineLimit(1).minimumScaleFactor(0.72)
                    Text(days < 0 ? tr("після події", "since the event") : days > 0 ? tr("до події", "until the event") : tr("день події", "event day"))
                        .font(.system(size: 13)).foregroundStyle(kitSecondary)
                }
                .frame(width: 210, height: kitBodyHeight)
                VStack(alignment: .leading, spacing: 16) {
                    KitInput(placeholder: tr("Назва події", "Event name"), icon: "pencil", text: $title) { }
                    HStack {
                        Text(tr("Дата", "Date")).foregroundStyle(kitSecondary)
                        Spacer()
                        DatePicker(tr("Дата", "Date"), selection: target, displayedComponents: .date)
                            .datePickerStyle(.field).labelsHidden().environment(\.locale, kitLocale)
                            .simultaneousGesture(TapGesture().onEnded { kitNotify("Keyboard") })
                    }.padding(.horizontal, 6)
                }.padding(.trailing, 16)
            }
        }
        .onAppear {
            if stored == 0 { target.wrappedValue = calendar.date(byAdding: .day, value: 1, to: .now) ?? .now }
        }
    }
}

private struct KitEvent: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let time: String
}

// Keep EventKit objects on one executor. Only value snapshots are passed to SwiftUI.
private actor KitCalendarReader {
    private lazy var store = EKEventStore()

    func request() async throws -> Bool { try await store.requestFullAccessToEvents() }

    func fetch(for date: Date) -> [KitEvent] {
        let calendar = Calendar.current
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let day = calendar.dateInterval(of: .day, for: date) else { return [] }
        let query = store.predicateForEvents(withStart: day.start, end: day.end, calendars: nil)
        let events = store.events(matching: query)
            .filter { $0.status != .canceled && $0.startDate < day.end && $0.endDate >= day.start }
            .sorted { $0.startDate < $1.startDate }
        return events.map { item in
            let clock = Date.FormatStyle().hour().minute().locale(kitLocale)
            let label = item.isAllDay ? tr("Увесь день", "All day") : item.startDate < day.start ? tr("Триває", "Ongoing") : item.startDate.formatted(clock)
            return KitEvent(title: item.title?.isEmpty == false ? item.title : tr("Без назви", "Untitled"), time: label)
        }
    }
}

private struct KitMonth: View {
    let goBack: () -> Void
    @State private var reader = KitCalendarReader()
    @State private var selected = Date.now
    @State private var events: [KitEvent] = []
    @State private var unavailable = false
    @State private var prompting = false
    @State private var fetching = false
    @State private var revision = 0
    @AppStorage("kit.calendarEnabled") private var connected = false
    private let calendar = Calendar(identifier: .gregorian)
    private var weekdays: [String] {
        AppLanguage.current == .en
            ? ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
            : ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Нд"]
    }
    private var color: Color { KitTool.dates.style.color }

    private func shift(_ months: Int) {
        selected = calendar.date(byAdding: .month, value: months, to: selected) ?? selected
    }
    private func requestCalendar() {
        guard !prompting else { return }
        prompting = true
        kitNotify("Hold", true)
        Task { @MainActor in
            defer { kitNotify("Hold", false); prompting = false }
            let granted = (try? await reader.request()) == true
            unavailable = !granted
            connected = granted
            revision += 1
        }
    }
    private func refresh() async {
        events = []
        fetching = false
        guard connected else { return }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            connected = false
            unavailable = true
            return
        }
        let day = selected
        fetching = true
        let upcoming = await reader.fetch(for: day)
        guard !Task.isCancelled, connected, day == selected else { return }
        fetching = false
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            connected = false
            unavailable = true
            return
        }
        unavailable = false
        events = upcoming
    }
    var body: some View {
        VStack(spacing: 6) {
            toolbar.frame(height: 30)
            HStack(spacing: 8) {
                month.frame(width: 218, height: kitBodyHeight)
                agenda.frame(width: 240, height: kitBodyHeight)
            }
        }
        .task(id: revision) { await refresh() }
        .onChange(of: selected) { events = []; revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            if connected { revision += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if connected { revision += 1 }
        }
    }
    private var toolbar: some View {
        let label = selected.formatted(Date.FormatStyle().month(.wide).year().locale(kitLocale))
        return HStack(spacing: 6) {
            KitIcon("chevron.left", tr("До інструментів", "Back to tools"), action: goBack)
            KitIcon("arrow.left", tr("Попередній місяць", "Previous month")) { shift(-1) }
            Text(label.prefix(1).uppercased() + label.dropFirst())
                .font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(width: 120)
            KitIcon("arrow.right", tr("Наступний місяць", "Next month")) { shift(1) }
            Button(tr("Сьогодні", "Today")) { selected = .now }.font(.system(size: 12)).buttonStyle(.plain).foregroundStyle(color)
            Spacer(minLength: 0)
            Button(tr("Відкрити Календар ↗", "Open Calendar ↗")) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                    NSWorkspace.shared.open(url)
                    kitNotify("Close")
                }
            }.font(.system(size: 12)).buttonStyle(.plain).foregroundStyle(kitLilac)
        }
    }

    private var month: some View {
        let start = calendar.dateInterval(of: .month, for: selected)?.start ?? selected
        let days = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let leading = (calendar.component(.weekday, from: start) + 5) % 7
        let rowHeight = 108.0 / CGFloat((leading + days + 6) / 7)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 7), spacing: 0) {
            ForEach(weekdays, id: \.self) { name in
                Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(kitSecondary).frame(height: 16)
            }
            ForEach(0..<(leading + days), id: \.self) { index in
                let number = index - leading + 1
                if number < 1 { Color.clear.frame(height: rowHeight) }
                else {
                    let date = calendar.date(byAdding: .day, value: number - 1, to: start) ?? start
                    let picked = calendar.isDate(date, inSameDayAs: selected)
                    Button { selected = date } label: {
                        Text(String(number)).font(.system(size: 11, weight: picked ? .bold : .medium))
                            .frame(width: 26, height: rowHeight - 1)
                            .foregroundStyle(picked ? .black : index % 7 > 4 ? color : .white)
                            .background(picked ? color : Color.clear, in: Capsule())
                            .overlay(Capsule().strokeBorder(!picked && calendar.isDateInToday(date) ? color : .clear, lineWidth: 1))
                            .frame(height: rowHeight).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.padding(.horizontal, 8)
    }
    private var agenda: some View {
        VStack(spacing: 4) {
            HStack {
                Text(selected.formatted(Date.FormatStyle().weekday(.wide).day().month(.wide).locale(kitLocale)))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer()
                if connected {
                    KitIcon("eye.slash", tr("Вимкнути показ подій", "Hide events")) {
                        connected = false
                        events = []
                        revision += 1
                    }
                }
            }.frame(height: 26)
            if connected {
                if fetching { ProgressView().frame(maxHeight: .infinity) }
                else if events.isEmpty { Text(tr("Подій немає", "No events")).foregroundStyle(kitSecondary).frame(maxHeight: .infinity) }
                else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(events) { item in
                                HStack(spacing: 6) {
                                    Text(item.time).monospacedDigit().font(.system(size: 11)).foregroundStyle(color).frame(width: 68, alignment: .leading)
                                    Text(item.title).font(.system(size: 12)).lineLimit(1).help(item.title)
                                }.frame(height: 22)
                            }
                        }
                    }
                }
            } else {
                Spacer(minLength: 0)
                Text(unavailable ? tr("Надай доступ до календарів у параметрах приватності macOS.", "Allow calendar access in macOS privacy settings.") :
                        tr("Покажи події вибраного дня. Notchly лише читає їх.", "Show events for the selected day. Notchly only reads your events."))
                    .multilineTextAlignment(.center).foregroundStyle(kitSecondary).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Button(action: requestCalendar) {
                    Text(unavailable ? tr("Спробувати ще раз", "Try again") : tr("Під’єднати Календар", "Connect Calendar"))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 13).frame(height: 29)
                }.buttonStyle(KitHover(base: kitLilac, radius: 15)).disabled(prompting)
                Spacer(minLength: 0)
            }
        }.padding(.horizontal, 11).padding(.vertical, 7)
    }
}
