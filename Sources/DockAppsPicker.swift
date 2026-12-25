import SwiftUI

struct DockAppsPicker:View {
    @ObservedObject var store:DockStore
    @ObservedObject var apps:AppCatalog
    let profile:UUID
    @State private var query = ""
    @State private var onlyPins = false
    @Environment(\.dismiss) private var dismiss
    private var workspace:DockProfile? { store.options.profiles.first { $0.id == profile } }

    var body:some View {
        let pins = workspace?.items.filter { $0.kind == .application && $0.options["profile"] == nil } ?? []
        let kept = Set(pins.map(\.value))
        let entries = apps.entries.filter {
            (!onlyPins || kept.contains($0.id)) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
        VStack(spacing:14) {
            HStack {
                Text(workspace?.name ?? "Dock").font(.title3.bold()).lineLimit(1)
                Spacer()
                Toggle(tr("У Dock","In Dock","В Dock")+" · \(kept.count)",isOn:$onlyPins)
                    .toggleStyle(.button).controlSize(.small)
            }
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(tr("Пошук програм","Search apps","Поиск приложений"),text:$query).textFieldStyle(.plain)
                if !query.isEmpty { Button { query = "" } label:{ Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain) }
            }.padding(9).background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
            ScrollView {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:5),spacing:8) {
                    ForEach(entries) { app in
                        cell(app,kept:kept.contains(app.id))
                    }
                }
            }.overlay {
                if !apps.scanned { ProgressView().controlSize(.small) }
                else if entries.isEmpty {
                    Text(tr("Програм не знайдено.","No matching applications.","Приложения не найдены.")).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(tr("Інша програма…","Other app…","Другое приложение…")) { store.selectFiles(profile:profile,onlyApps:true) }
                Spacer()
                Button(tr("Готово","Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:544,height:481).onAppear { apps.prepare(pins.map(\.value)) }
    }
    private func cell(_ app:AppCatalog.Entry,kept:Bool) -> some View {
        Button {
            store.changeProfile(profile) { p in
                if kept { p.items.removeAll { $0.kind == .application && $0.value == app.id && $0.options["profile"] == nil } }
                else { p.add(.app(app.id)) }
            }
        } label: {
            VStack(spacing:6) {
                let space = workspace ?? store.options.active
                let stamp = store.icons.stamp(app.id,profile:space)
                DockAppArt(name:app.name,image:store.icons.photo(stamp) ?? apps.icons[app.id],
                           glyph:"app.fill",style:space.style(for:space.theme),side:44,foreground:.primary,stamp:stamp,appPath:app.id)
                Text(app.name).font(.system(size:11,weight:.medium)).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth:.infinity).frame(height:82)
                .background((kept ? Color.accentColor:Color.primary).opacity(kept ? 0.16:0.04),in:RoundedRectangle(cornerRadius:12))
                .overlay(alignment:.topTrailing) {
                    if kept {
                        Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette)
                            .foregroundStyle(.white,Color.accentColor).padding(5)
                    }
                }
        }.buttonStyle(DockPressStyle()).help(app.name)
            .accessibilityLabel(app.name).accessibilityAddTraits(kept ? .isSelected:[])
    }
}
