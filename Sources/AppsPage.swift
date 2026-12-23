import AppKit
import SwiftUI

struct AppsPage: View {
    @ObservedObject var catalog: AppCatalog
    @ObservedObject var hub: Hub
    @State private var search = ""
    @State private var failed = false
    @FocusState private var typing: Bool

    var body: some View {
        let found = AppCatalog.search(catalog.entries, search, first: hub.options.home.apps)
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.55))
                    TextField(tr("Знайти програму", "Find an app"), text: $search).textFieldStyle(.plain).focused($typing)
                        .onSubmit { if let first = found.first { choose(first.id) } }
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5)) }
                            .buttonStyle(.plain).help(tr("Очистити", "Clear"))
                    }
                }
                .font(.system(size: 12.5)).padding(.horizontal, 11).frame(height: 28)
                .tile(in: Capsule())
                .simultaneousGesture(TapGesture().onEnded { NotificationCenter.default.post(name: .init("NotchlyKeyboard"), object: nil) })
                if catalog.choosing {
                    Label(tr("Вибери програму для «Огляду»", "Choose an app for Home"), systemImage: "house.fill")
                        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(obLilac).fixedSize()
                    Button { catalog.choosing = false; hub.go(.overview) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24) }
                        .buttonStyle(SoftAction()).help(tr("Скасувати", "Cancel"))
                } else if failed {
                    Text(tr("Не вдалося відкрити", "Couldn’t open it")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(obAmber)
                }
            }.frame(height: 28)
            if found.isEmpty {
                Text(catalog.scanned ? tr("Такої програми немає", "No matching apps") : tr("Шукаю програми…", "Finding apps…"))
                    .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).frame(maxHeight: .infinity)
            } else {
                KeyScroll(keys: hub.keys, grid: KeyGrid(ids: found.map { "app:" + $0.id }, columns: 7)) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                        ForEach(found) { app in
                            AppCell(app: app, icon: catalog.icons[app.id], onHome: hub.options.home.apps.contains(app.id), hasRoom: hub.options.home.hasRoom,
                                    choosing: catalog.choosing, open: { choose(app.id) }, pin: { hub.options.home.toggle(app.id) })
                                .keySpot("app:" + app.id, round: 12) { choose(app.id) }.id("app:" + app.id)
                        }
                    }
                }.id(search)
            }
        }
        .onChange(of: search) { hub.keys.leave() }
        .frame(width: 466, height: SectionID.apps.contentHeight, alignment: .top)
        .onAppear {
            catalog.refresh(first: hub.options.home.apps)
            typing = true
        }
    }

    private func choose(_ path: String) {
        failed = false
        if catalog.choosing {
            hub.options.home.add(path)
            hub.go(.overview)
        } else {
            AppCatalog.open(path) { failed = true }
        }
    }
}

private struct AppCell: View {
    let app: AppCatalog.Entry
    let icon: NSImage?
    let onHome: Bool, hasRoom: Bool, choosing: Bool
    let open: () -> Void, pin: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: 3) {
                AppIcon(image: icon, side: 38)
                Text(app.name).font(.system(size: 10, weight: .medium)).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(.white.opacity(0.85)).padding(.horizontal, 3)
            }
            .frame(maxWidth: .infinity).frame(height: 62)
            .background(.white.opacity(hovered ? 0.09 : 0), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(SoftAction()).disabled(choosing && onHome).help(app.name)
        .overlay(alignment: .topTrailing) {
            if !choosing, onHome || (hovered && hasRoom) {
                Button(action: pin) {
                    Image(systemName: "house.fill").font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(onHome ? .black : .white).frame(width: 18, height: 18)
                        .background(onHome ? obLilac : Color(white: 0.26), in: Circle())
                }
                .buttonStyle(SoftAction()).padding(2)
                .help(onHome ? tr("Забрати з «Огляду»", "Remove from Home") : tr("Додати на «Огляд»", "Add to Home"))
                .accessibilityLabel(onHome ? tr("Забрати з «Огляду»", "Remove from Home") : tr("Додати на «Огляд»", "Add to Home"))
            }
        }
        .onHover { hovered = $0 }
    }
}

/// An empty tile stands in for an icon that isn't ready yet, a question mark for an app that is gone.
struct AppIcon: View {
    let image: NSImage?
    let side: CGFloat
    var gone = false

    var body: some View {
        if gone {
            Image(systemName: "questionmark.app.dashed").font(.system(size: side * 0.78, weight: .light))
                .foregroundStyle(.white.opacity(0.5)).frame(width: side, height: side)
        } else if let image {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: side, height: side)
        } else {
            RoundedRectangle(cornerRadius: side * 0.23).fill(.white.opacity(0.09)).padding(side * 0.09).frame(width: side, height: side)
        }
    }
}

/// The chosen apps in the middle of Home and a place for the next one.
struct HomeApps: View {
    @ObservedObject var hub: Hub
    @ObservedObject var catalog: AppCatalog

    var body: some View {
        let apps = hub.options.home.apps
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 8), count: 3), spacing: 8) {
            ForEach(apps, id: \.self) { path in
                let exists = FileManager.default.fileExists(atPath: path)
                let name = AppCatalog.name(path) + (exists ? "" : tr(" немає на цьому Mac. Натисни, щоб забрати.", " isn’t on this Mac. Click to remove it."))
                Button { exists ? AppCatalog.open(path) : hub.options.home.remove(path) } label: {
                    AppIcon(image: catalog.icons[path], side: 36, gone: !exists)
                }
                .buttonStyle(SoftAction()).help(name).accessibilityLabel(name)
                .keySpot("home.app:" + path) { exists ? AppCatalog.open(path) : hub.options.home.remove(path) }
                .contextMenu {
                    Button(tr("Показати у Finder", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                    Button(tr("Забрати з «Огляду»", "Remove from Home")) { hub.options.home.remove(path) }
                }
            }
            if hub.options.home.hasRoom {
                let choose = {
                    if !hub.options.tabs.hidden.contains(.apps) { catalog.choosing = true }
                    hub.visit(.apps)
                }
                Button(action: choose) {
                    Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                        .frame(width: 32, height: 32)
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1.2, dash: [3.5, 3])))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(SoftAction()).help(tr("Додати програму", "Add an app")).accessibilityLabel(tr("Додати програму", "Add an app")).keySpot("home.add", act: choose)
            }
        }.frame(width: 124)
    }
}
