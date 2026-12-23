import SwiftUI

/// macOS owns the original status items. Notchly can offer a shortcut to a
/// hidden app without taking over its menu or simulating a drag.
struct MenuBarIconPicker: SettingsPart {
    @ObservedObject var tray: MenuBarIcons
    let animated: Bool
    @State private var hover: String?
    @State private var filter = ""

    var body: some View {
        group {
            row(tr("Ярлики в рядку меню", "Menu bar shortcuts"),
                tr("Вибери програми, які можна буде відкрити вгорі, поки їхні значки сховано.",
                   "Choose which apps to open from the menu bar while their original icons are hidden.")) {
                Button(action: tray.refresh) {
                    Label(tr("Оновити", "Refresh"), systemImage: "arrow.clockwise")
                }.disabled(tray.revealed)
            }
            divider
            if tray.revealed {
                hint(tr("Поверни значки ліворуч від розділювача з натиснутою ⌘, щоб сховати їх знову.",
                        "Hold ⌘ and drag icons to the left of the divider to hide them again."))
            } else if tray.missingDivider {
                row(tr("Не вдалося знайти розділювач", "Couldn’t locate the divider"),
                    tr("Віднови його положення, щоб знову сховати значки.", "Restore its position to hide icons again.")) {
                    Button(tr("Відновити", "Restore"), action: tray.restoreDivider)
                }
            } else if let icons = tray.icons {
                if icons.isEmpty {
                    row(tr("Схованих значків не знайдено", "No hidden icons found"),
                        tr("Покажи значки й перетягни їх із натиснутою ⌘ ліворуч або поверни розділювач праворуч.",
                           "Reveal the icons and ⌘-drag them to the left, or move the divider back to the right.")) {
                        Button(tr("Відновити розділювач", "Reset divider"), action: tray.restoreDivider)
                    }
                } else {
                    let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
                    let matches = icons.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
                    if icons.count > 6 || !filter.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField(tr("Пошук серед значків", "Search hidden icons"), text: $filter)
                                .textFieldStyle(.plain)
                                .onExitCommand { filter = "" }
                            if !filter.isEmpty {
                                Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).accessibilityLabel(tr("Очистити пошук", "Clear search"))
                            }
                        }
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(surfaceColor, in: .rect(cornerRadius: 8)).padding(.top, 12)
                    }
                    if matches.isEmpty { hint(tr("Значків не знайдено", "No matching icons")) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 164), spacing: 8)], spacing: 8) {
                        ForEach(matches) { icon in choice(icon) }
                    }.padding(.vertical, 12)
                }
            } else {
                ProgressView(tr("Шукаємо значки…", "Finding icons…")).controlSize(.small).padding(.vertical, 12)
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(secondaryText)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
    }

    private func choice(_ icon: MenuBarIcons.Icon) -> some View {
        let active = tray.isPinned(icon)
        return Button { tray.togglePin(icon) } label: {
            HStack(spacing: 7) {
                Image(nsImage: icon.image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: 28, height: 28).accessibilityHidden(true)
                Text(icon.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? settingsAccent : Color.secondary)
                    .font(.system(size: 15, weight: .medium)).accessibilityHidden(true)
            }
            .padding(.leading, 6).padding(.trailing, 10).frame(height: 42)
            .background(active ? settingsAccent.opacity(0.14) : Color.primary.opacity(hover == icon.id ? 0.09 : 0.04),
                        in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? settingsAccent.opacity(0.65) : .clear))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 ? icon.id : nil }
        .animation(animated ? .smooth(duration: 0.18) : nil, value: active)
        .help(icon.name)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityHint(active ? tr("Забрати ярлик", "Remove shortcut") : tr("Додати ярлик", "Add shortcut"))
    }
}
