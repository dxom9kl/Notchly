import AppKit
import SwiftUI

extension HomeBlock {
    var title: String {
        switch self {
        case .music: tr("Музика", "Music")
        case .apps: tr("Програми", "Apps")
        case .agents: tr("Ліміти ШІ", "AI limits")
        case .monitor: tr("Монітор", "Monitor")
        case .files: tr("Файли", "Files")
        case .clipboard: tr("Буфер", "Clipboard")
        case .clock: tr("Годинник", "Clock")
        case .hamster: tr("Хом’як", "Hamster")
        }
    }

    var symbol: String {
        switch self {
        case .music: SectionID.music.glyph
        case .apps: SectionID.apps.glyph
        case .agents: SectionID.agents.glyph
        case .monitor: SectionID.monitor.glyph
        case .files: SectionID.shelf.glyph
        case .clipboard: SectionID.clipboard.glyph
        case .clock: "clock.fill"
        case .hamster: "pawprint.fill"
        }
    }
}

/// The words of a group that opens. macOS opens it only with the small arrow beside them, and nobody aims at that.
struct GroupLabel: View {
    let text: String
    @Binding var isOpen: Bool

    var body: some View {
        Text(text).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .onTapGesture { withAnimation { isOpen.toggle() } }
    }
}

/// Puts a part on Home or takes it away.
struct HomeBlockTile: View {
    @Binding var home: PanelOptions.Home
    let block: HomeBlock

    var body: some View {
        let on = home.blocks.contains(block), locked = on ? home.blocks.count == 1 : home.blocks.count >= HomeBlock.places
        Button { home.toggle(block) } label: {
            VStack(spacing: 8) {
                Image(systemName: block.symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(on ? settingsAccent : .primary.opacity(0.7)).frame(height: 24)
                Text(block.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(.primary.opacity(on ? 1 : 0.75))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 11).padding(.horizontal, 3)
            .background(on ? settingsAccent.opacity(0.17) : surfaceColor, in: .rect(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(on ? settingsAccent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(SoftAction()).disabled(locked).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One place on Home. A click chooses the app for it.
struct HomeAppTile: View {
    @ObservedObject var hub: Hub
    @ObservedObject var catalog: AppCatalog
    let index: Int
    @State private var choosing = false
    @State private var hovered = false

    var body: some View {
        let apps = hub.options.home.apps
        let path = apps.indices.contains(index) ? apps[index] : nil
        let name = path.map(AppCatalog.name) ?? tr("Додати", "Add")
        Button { choosing = true } label: {
            VStack(spacing: 7) {
                if let path {
                    AppIcon(image: catalog.icons[path], side: 46, gone: !FileManager.default.fileExists(atPath: path))
                } else {
                    Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).foregroundStyle(settingsAccent)
                        .frame(width: 40, height: 40)
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                        .frame(width: 46, height: 46)
                }
                Text(name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).foregroundStyle(.primary.opacity(0.85)).padding(.horizontal, 5)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(.primary.opacity(hovered ? 0.09 : 0.055), in: .rect(cornerRadius: 11))
        }
        .buttonStyle(SoftAction())
        .overlay(alignment: .topTrailing) {
            if let path, hovered {
                Button { hub.options.home.remove(path) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 19, height: 19)
                        .foregroundStyle(.white).background(Color(white: 0.3), in: Circle())
                }
                .buttonStyle(SoftAction()).padding(5)
                .help(tr("Забрати з «Огляду»", "Remove from Home")).accessibilityLabel(tr("Забрати \(name)", "Remove \(name)", "Убрать \(name)"))
            }
        }
        .onHover { hovered = $0 }
        .help(path == nil ? tr("Додати програму", "Add an app") : tr("Вибрати іншу програму", "Choose another app"))
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
            AppPicker(catalog: catalog) {
                hub.options.home.assign($0, at: index)
                choosing = false
            }
        }
    }
}

/// A searchable list of the installed apps.
private struct AppPicker: View {
    @ObservedObject var catalog: AppCatalog
    let choose: (String) -> Void
    @State private var search = ""
    @State private var hovered: String?
    @FocusState private var typing: Bool

    var body: some View {
        let found = AppCatalog.search(catalog.entries, search, first: [])
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("Знайти програму", "Find an app"), text: $search).textFieldStyle(.plain).focused($typing)
                    .onSubmit { if let first = found.first { choose(first.id) } }
            }.font(.system(size: 13)).padding(11)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if found.isEmpty, catalog.scanned {
                        Text(tr("Програм не знайдено", "No matching apps")).foregroundStyle(secondaryText).padding(8)
                    }
                    ForEach(found) { app in
                        Button { choose(app.id) } label: {
                            HStack(spacing: 8) {
                                AppIcon(image: catalog.icons[app.id], side: 18)
                                Text(app.name).font(.system(size: 13)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8).frame(height: 27)
                            .background(.primary.opacity(hovered == app.id ? 0.12 : 0), in: .rect(cornerRadius: 6)).contentShape(Rectangle())
                        }.buttonStyle(.plain).onHover { hovered = $0 ? app.id : nil }
                    }
                }.padding(6)
            }
        }
        .frame(width: 262, height: 330)
        .onAppear {
            catalog.refresh()
            typing = true
        }
    }
}

/// The right half of a menu bar with the current settings.
struct MenuBarPreview: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var tray: MenuBarIcons
    let options: PanelOptions.MenuBar
    let animated: Bool

    var body: some View {
        let left = options.hidesIcons && !tray.revealed ? Array(tray.pinned(.left).prefix(3)) : []
        let right = options.hidesIcons && !tray.revealed ? Array(tray.pinned(.right).prefix(3)) : []
        HStack(spacing: 14) {
            UnevenRoundedRectangle(bottomTrailingRadius: 11).fill(.black).frame(width: 96)
            Spacer(minLength: 0)
            if options.hidesIcons && tray.modern && tray.allowed {
                let visible = tray.visibility.warning == nil ? tray.visibleIcons : tray.inventory
                ViewThatFits(in: .horizontal) {
                    preview(visible, max: 6)
                    preview(visible, max: 3)
                    preview(visible, max: 1)
                    EmptyView()
                }.animation(animated ? .smooth(duration: 0.20) : nil, value: visible.map(\.key))
            }
            if options.icon || options.monitor || options.hidesIcons {
                Image(nsImage: MenuBarFace.image(options: options, load: options.monitor ? monitor.load ?? SystemLoad() : nil,
                                                 left: left, right: right, microphone: tray.showingMicrophone)).fixedSize()
            }
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Image(systemName: "switch.2")
            Text(verbatim: "9:41").monospacedDigit().padding(.trailing, 15)
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
        .frame(height: 32).background(colorScheme == .dark ? Color.black.opacity(0.3) : .white.opacity(0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Backdrop()).frame(height: 84).clipShape(.rect(cornerRadius: 16))
        .animation(animated ? .smooth(duration: 0.25) : nil, value: options)
        .animation(animated ? .smooth(duration: 0.25) : nil, value: tray.revealed)
        .animation(animated ? .smooth(duration: 0.20) : nil, value: left.map(\.id))
        .animation(animated ? .smooth(duration: 0.20) : nil, value: right.map(\.id))
        .accessibilityHidden(true)
    }

    private func preview(_ icons: [MenuBarIcons.Icon], max limit: Int) -> some View {
        HStack(spacing: 9) {
            if icons.count > limit {
                Text("+\(icons.count - limit)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
            }
            ForEach(icons.prefix(limit)) { icon in
                Image(nsImage: icon.image).resizable().interpolation(.high).scaledToFit().frame(width: 19, height: 19)
            }
        }.fixedSize()
    }
}

/// Show the result of each choice before the user changes a live status item.
struct StyleTile<Sample: View>: View {
    let title: String
    let selected: Bool
    let choose: () -> Void
    @ViewBuilder var sample: () -> Sample

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 7) {
                sample().frame(height: 39).frame(maxWidth: .infinity)
                    .allowsHitTesting(false).accessibilityHidden(true)
                HStack(spacing: 4) {
                    if selected { Image(systemName: "checkmark.circle.fill") }
                    Text(title).lineLimit(1).minimumScaleFactor(0.8)
                }.font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? settingsAccent : .primary)
            }
            .padding(.vertical, 10)
            .background(selected ? settingsAccent.opacity(0.11) : surfaceColor, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? settingsAccent : Color.primary.opacity(0.08),
                                                                      lineWidth: selected ? 1.5 : 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension PanelOptions.MenuBar.Face {
    var title: String {
        switch self {
        case .classic: tr("Класика", "Classic")
        case .meters: tr("Шкали", "Meters")
        case .rings: tr("Кільця", "Rings")
        }
    }
}

struct MenuBarDesign: SettingsPart {
    @Binding var options: PanelOptions.MenuBar

    var body: some View {
        if options.monitor {
            HStack(spacing: 9) {
                ForEach(PanelOptions.MenuBar.Face.allCases, id: \.self) { face in
                    StyleTile(title: face.title, selected: options.face == face) {
                        options.face = face
                    } sample: {
                        Image(nsImage: sample(face)).fixedSize()
                    }
                }
            }
        }
        group {
            row(tr("Показники системи", "System monitor"),
                tr("Наведи курсор, щоб побачити точні значення.", "Hover over the menu bar item for exact values.")) {
                if options.monitor {
                    HStack(spacing: 6) {
                        ForEach(PanelOptions.MenuBar.Metric.allCases, id: \.self) { metric in
                            let on = !options.hiddenMetrics.contains(metric)
                            let name = metric == .temperature ? "TEMP" : metric.rawValue.uppercased()
                            Toggle(name, isOn: Binding(get: { !options.hiddenMetrics.contains(metric) },
                                                       set: { options.show(metric, $0) }))
                                .toggleStyle(.button).controlSize(.small)
                                .disabled(on && options.metrics.count == 1)
                        }
                    }
                }
                Toggle(tr("Показники системи", "System monitor"), isOn: $options.monitor)
                    .labelsHidden().controlSize(.small)
            }
            divider
            toggle(tr("Значок Notchly", "Notchly icon"), $options.icon)
            if options.icon {
                divider
                MenuMarkPicker(options:$options)
            }
            if options.hidesIcons {
                divider
                row(tr("Кнопка прихованих значків", "Drawer button")) {
                    Picker(tr("Кнопка прихованих значків", "Drawer button"), selection: $options.trigger) {
                        Image(systemName: "chevron.down").accessibilityLabel(tr("Стрілка", "Arrow")).tag(PanelOptions.MenuBar.Trigger.chevron)
                        Image(systemName: "ellipsis").accessibilityLabel(tr("Крапки", "Dots")).tag(PanelOptions.MenuBar.Trigger.dots)
                        Image(systemName: "square.grid.2x2.fill").accessibilityLabel(tr("Плитки", "Tiles")).tag(PanelOptions.MenuBar.Trigger.tiles)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 159)
                }
            }
        }
    }

    private func sample(_ face: PanelOptions.MenuBar.Face) -> NSImage {
        var look = PanelOptions.MenuBar()
        look.icon = false
        look.face = face
        return MenuBarFace.image(options: look, load: SystemLoad(processor: 0.38, memory: 0.64, temperature: 72))
    }
}
