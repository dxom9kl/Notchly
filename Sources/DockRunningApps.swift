import AppKit
import SwiftUI

struct DockRunningApps: View {
    @ObservedObject var store: DockStore
    let catalog: AppCatalog
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hiddenOnly = false

    struct Item: Identifiable {
        let key: String
        let name: String
        var app: NSRunningApplication?
        var pinned = false
        var multiple = false
        // Visibility is shared across launches. A quit action belongs to one instance.
        var id: String { app.map { "pid.\($0.processIdentifier)" } ?? "saved."+key }
    }

    /// The bar can omit a running app or move it into overflow. Include it here
    /// either way, and retain a way to undo a rule while the app is closed.
    var items: [Item] {
        let slots = store.slots(store.options.active,catalog:catalog,allowLoading:false,originals:true)
        let pins = slots.filter(\.pinned).compactMap(\.app)
        var saved = store.options.hiddenRunningApps
        var seen = Set<pid_t>()
        let apps = (pins + store.running + store.hiddenAccessories).filter {
            $0.dockCanQuit && seen.insert($0.processIdentifier).inserted
        }
        let counts = Dictionary(grouping:apps,by:\.dockRunningKey).mapValues(\.count)
        var rows = apps.compactMap { app -> Item? in
            guard let url = app.bundleURL else { return nil }
            let key = app.dockRunningKey
            saved[key] = nil
            return Item(key:key,name:app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                        app:app,pinned:pins.contains(app),multiple:(counts[key] ?? 0) > 1)
        }
        rows += saved.map { Item(key:$0.key,name:$0.value) }
        return rows.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    var body: some View {
        let hidden = store.options.hiddenRunningApps
        let results = items.filter {
            (!hiddenOnly || hidden[$0.key] != nil) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
        VStack(alignment:.leading,spacing:14) {
            Text(tr("Програми в Dock","Apps in Dock","Приложения в Dock")).font(.title2.bold())
            Text(tr("Вимкни значок, щоб залишити програму у фоні. Закріплені значки завжди видно.",
                    "Turn off an icon to leave the app running in the background. Pinned icons stay visible.",
                    "Выключи значок, чтобы оставить приложение в фоне. Закреплённые значки всегда видны."))
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:10) {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField(tr("Пошук програм","Search apps","Поиск приложений"),text:$query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel(tr("Очистити","Clear","Очистить"))
                    }
                }.padding(9).background(.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
                Toggle(tr("Приховані","Hidden","Скрытые")+" · \(hidden.count)",isOn:$hiddenOnly)
                    .toggleStyle(.button).fixedSize()
            }
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(results) { item in
                        row(item)
                        if item.id != results.last?.id { Divider().padding(.leading,44) }
                    }
                }.padding(.horizontal,12)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:12))
            .overlay {
                if results.isEmpty {
                    Text(hiddenOnly && hidden.isEmpty
                         ? tr("Немає прихованих значків","No hidden icons","Нет скрытых значков")
                         : tr("Програм не знайдено.","No matching applications.","Приложения не найдены."))
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                if let message = store.message {
                    Text(message).foregroundStyle(.orange).lineLimit(2)
                } else {
                    Toggle(tr("Запущені програми","Running apps"),isOn:$store.options.showRunning)
                        .toggleStyle(.switch).controlSize(.small)
                }
                Spacer()
                Button(tr("Готово","Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:490,height:480)
    }

    private func row(_ item:Item) -> some View {
        let hidden = store.options.hiddenRunningApps[item.key] != nil
        let title = tr("Показувати значок","Show icon","Показывать значок")+" · "+item.name
        return HStack(spacing:12) {
            Group {
                if let icon = item.app?.icon {
                    Image(nsImage:icon).resizable().interpolation(.high)
                } else {
                    Image(systemName:"app.dashed").resizable().padding(3).foregroundStyle(.secondary)
                }
            }.frame(width:30,height:30).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:2) {
                Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                if item.multiple, let app = item.app {
                    Text("PID \(String(app.processIdentifier))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                } else if item.app == nil {
                    Text(tr("Не запущено","Not running","Не запущено")).font(.caption).foregroundStyle(.secondary)
                } else if item.pinned && hidden {
                    Text(tr("Приховано без закріплення","Hidden when unpinned","Скрывается после открепления"))
                        .font(.caption).foregroundStyle(.secondary)
                } else if hidden {
                    Text(tr("Значок приховано","Icon hidden","Значок скрыт")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength:0)
            if let app = item.app {
                Button(tr("Вийти","Quit")) { store.quit(app) }.controlSize(.small)
                    .accessibilityLabel(tr("Вийти","Quit")+" · "+item.name)
            }
            if item.pinned && !hidden {
                Image(systemName:"pin.fill").foregroundStyle(.secondary).frame(width:36)
                    .help(tr("Закріплено","Pinned","Закреплено"))
                    .accessibilityLabel(tr("Закріплено","Pinned","Закреплено"))
            } else {
                Toggle(title,isOn:Binding(
                    get:{ store.options.hiddenRunningApps[item.key] == nil },
                    set:{ store.options.setRunningIcon($0,key:item.key,name:item.name) }
                )).labelsHidden().toggleStyle(.switch).controlSize(.small).frame(width:36)
                    .accessibilityLabel(title).help(title)
            }
        }.frame(height:50)
    }
}
