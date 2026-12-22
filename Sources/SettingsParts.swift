import AppKit
import SwiftUI

/// One place on Home. A click chooses the app for it.
struct HomeAppTile: View {
    @ObservedObject var hub: Hub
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
                    Image(nsImage: hub.apps.icon(path)).resizable().interpolation(.high).frame(width: 46, height: 46)
                } else {
                    Image(systemName: "plus").font(.system(size: 17, weight: .semibold)).foregroundStyle(obLilac)
                        .frame(width: 40, height: 40)
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.3), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                        .frame(width: 46, height: 46)
                }
                Text(name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 5)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(.white.opacity(hovered ? 0.09 : 0.055), in: .rect(cornerRadius: 11))
        }
        .buttonStyle(SoftAction())
        .overlay(alignment: .topTrailing) {
            if let path, hovered {
                Button { hub.options.home.remove(path) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 19, height: 19)
                        .background(Color(white: 0.3), in: Circle())
                }
                .buttonStyle(SoftAction()).padding(5)
                .help(tr("Забрати з «Огляду»", "Remove from Home")).accessibilityLabel(tr("Забрати \(name)", "Remove \(name)"))
            }
        }
        .onHover { hovered = $0 }
        .help(path == nil ? tr("Додати програму", "Add an app") : tr("Вибрати іншу програму", "Choose another app"))
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
            AppPicker(catalog: hub.apps) {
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
                    ForEach(found) { app in
                        Button { choose(app.id) } label: {
                            HStack(spacing: 8) {
                                Image(nsImage: catalog.icon(app.id)).resizable().interpolation(.high).frame(width: 18, height: 18)
                                Text(app.name).font(.system(size: 13)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8).frame(height: 27)
                            .background(.white.opacity(hovered == app.id ? 0.12 : 0), in: .rect(cornerRadius: 6)).contentShape(Rectangle())
                        }.buttonStyle(.plain).onHover { hovered = $0 ? app.id : nil }
                    }
                }.padding(6)
            }
        }
        .frame(width: 262, height: 330).foregroundStyle(.white).preferredColorScheme(.dark)
        .onAppear {
            catalog.refresh()
            typing = true
        }
    }
}

/// The right half of a menu bar with the current settings.
struct MenuBarPreview: View {
    @ObservedObject var monitor: SystemMonitor
    let options: PanelOptions.MenuBar
    private let others = ["paperplane.fill", "message.fill", "drop.fill", "moon.stars.fill", "shield.lefthalf.filled", "command"]

    var body: some View {
        HStack(spacing: 14) {
            UnevenRoundedRectangle(bottomTrailingRadius: 11).fill(.black).frame(width: 96)
            Spacer(minLength: 0)
            if !options.hidesIcons {
                ForEach(others, id: \.self) { Image(systemName: $0) }
            }
            if options.icon || options.monitor {
                Image(nsImage: MenuBarFace.image(icon: options.icon, load: options.monitor ? monitor.load ?? SystemLoad() : nil))
            }
            Image(systemName: "battery.75percent")
            Image(systemName: "wifi")
            Image(systemName: "switch.2")
            Text(verbatim: "9:41").monospacedDigit().padding(.trailing, 15)
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
        .frame(height: 32).background(.black.opacity(0.3))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Backdrop()).frame(height: 84).clipShape(.rect(cornerRadius: 16))
        .animation(.easeInOut(duration: 0.25), value: options)
        .accessibilityHidden(true)
    }
}
