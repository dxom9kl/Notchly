import AppKit
import SwiftUI

/// The icons of a workspace in the settings. People pull them to other places, or onto the minus to take them out of the Dock.
struct DockItemsGrid:View {
    @ObservedObject var store:DockStore
    let profile:DockProfile
    /// The icon in the hand and the order that it makes. Before it is put down, nothing is saved.
    @State private var held:DockEntry?
    @State private var order = [DockEntry]()
    /// The middle of that icon, and from there to the mouse.
    @State private var middle = CGPoint.zero
    @State private var grip = CGSize.zero
    @State private var landing = false
    @State private var removing = false
    @State private var frames = [UUID:CGRect]()
    /// The places don't change while the icons do.
    @State private var cells = [CGRect]()
    @State private var minus = CGRect.null
    @Environment(\.accessibilityReduceMotion) private var reduce
    private static let space = "dock.items"

    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            LazyVGrid(columns:[.init(.adaptive(minimum:66,maximum:85),spacing:5)],alignment:.leading,spacing:6) {
                ForEach(held == nil ? profile.items:order) { item in
                    DockSettingsTile(store:store,item:item,profile:profile.id)
                        .opacity(held?.id == item.id ? 0:1)
                        .background { GeometryReader { Color.clear.preference(key:DockCells.self,value:[item.id:$0.frame(in:.named(Self.space))]) } }
                        .highPriorityGesture(pull(item))
                }
            }
            HStack {
                Text(tr("Перетягни, щоб змінити порядок. Натисни для налаштування.",
                        "Drag to reorder. Click an item to edit it.")).foregroundStyle(.secondary).font(.caption)
                Spacer()
                Label(tr("Прибрати з Dock","Remove from Dock"),systemImage:"minus.circle")
                    .font(.caption.weight(.medium)).foregroundStyle(removing ? .red:.secondary)
                    .padding(.horizontal,10).frame(height:27)
                    .background((removing ? Color.red:Color.primary).opacity(removing ? 0.18:0.04),in:Capsule())
                    .background { GeometryReader { p in
                        let frame = p.frame(in:.named(Self.space))
                        Color.clear.onAppear { minus = frame }.onChange(of:frame) { minus = $1 }
                    } }
            }
        }
        .overlay(alignment:.topLeading) {
            if let held {
                DockSettingsTile(store:store,item:held,profile:profile.id)
                    .frame(width:cells.first?.width ?? 72)
                    .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:11))
                    .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(.primary.opacity(landing ? 0:0.14)))
                    .shadow(color:.black.opacity(landing ? 0:0.3),radius:8,y:4)
                    .scaleEffect(landing ? 1:removing ? 0.8:1.07).opacity(removing ? 0.7:1)
                    .position(middle).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .coordinateSpace(name:Self.space)
        .onPreferenceChange(DockCells.self) { frames = $0 }
        .onChange(of:profile.id) { held = nil;landing = false;removing = false }
    }

    private func pull(_ item:DockEntry) -> some Gesture {
        DragGesture(minimumDistance:5,coordinateSpace:.named(Self.space)).onChanged { value in
            if held == nil || landing {
                guard let frame = frames[item.id] else { return }
                order = profile.items
                cells = order.map { frames[$0.id] ?? .null }
                grip = CGSize(width:value.startLocation.x-frame.midX,height:value.startLocation.y-frame.midY)
                held = item
                landing = false
            }
            guard held?.id == item.id else { return }
            middle = CGPoint(x:value.location.x-grip.width,y:value.location.y-grip.height)
            let over = minus.insetBy(dx:-8,dy:-8).contains(value.location)
            if over != removing { withAnimation(reduce ? nil:.easeOut(duration:0.14)) { removing = over } }
            guard !over,let to = Self.cell(near:middle,in:cells),let from = order.firstIndex(where:{ $0.id == item.id }),from != to else { return }
            withAnimation(reduce ? nil:.spring(response:0.26,dampingFraction:0.86)) { order.insert(order.remove(at:from),at:to) }
        }.onEnded { _ in put(item) }
    }

    /// The place below an icon. Far away from all of them it stays where it was last.
    static func cell(near point:CGPoint,in cells:[CGRect]) -> Int? {
        cells.indices.filter { !cells[$0].isNull && cells[$0].insetBy(dx:-cells[$0].width*0.6,dy:-cells[$0].height*0.6).contains(point) }
            .min { hypot(cells[$0].midX-point.x,cells[$0].midY-point.y) < hypot(cells[$1].midX-point.x,cells[$1].midY-point.y) }
    }

    private func put(_ item:DockEntry) {
        guard held?.id == item.id else { return }
        if removing {
            removing = false
            held = nil
            store.changeProfile(profile.id) { $0.items.removeAll { $0.id == item.id } }
            if store.editing == item.id { store.editing = nil }
            return
        }
        store.changeProfile(profile.id) { $0.arrange(order.map(\.id)) }
        guard !reduce,let i = order.firstIndex(where:{ $0.id == item.id }),cells.indices.contains(i),!cells[i].isNull else { held = nil; return }
        landing = true
        withAnimation(.easeOut(duration:0.16)) { middle = CGPoint(x:cells[i].midX,y:cells[i].midY) }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.17) {
            guard landing else { return }
            landing = false
            held = nil
        }
    }
}

private struct DockCells:PreferenceKey {
    static let defaultValue = [UUID:CGRect]()
    static func reduce(value:inout [UUID:CGRect],nextValue:() -> [UUID:CGRect]) { value.merge(nextValue()) { $1 } }
}

struct DockSettingsTile: View {
    @ObservedObject var store: DockStore
    let item: DockEntry
    let profile: UUID
    @State private var targeted = false
    @State private var image: NSImage?
    var body: some View {
        Button { store.editing = store.editing == item.id ? nil:item.id } label: {
            VStack(spacing:3) {
                Group {
                    if item.kind == .application {
                        let p = store.options.profiles.first { $0.id == profile } ?? store.options.active
                        let stamp = store.icons.stamp(item.value,profile:p)
                        DockAppArt(name:item.label,image:store.icons.photo(stamp) ?? store.tiles.current(item.value) ?? image,glyph:item.glyph,
                                   style:p.style(for:p.theme),side:33,stamp:stamp,appPath:item.value)
                    } else if let image { Image(nsImage:image).resizable().scaledToFit() }
                    else { Image(systemName:item.glyph).font(.system(size:20,weight:.medium)).symbolRenderingMode(.hierarchical) }
                }.frame(width:33,height:33)
                Text(item.label).font(.system(size:10,weight:.medium)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth:.infinity).frame(height:61)
            .background((targeted || store.editing == item.id ? Color.accentColor:Color.primary).opacity(targeted ? 0.25:store.editing == item.id ? 0.15:0.043),in:RoundedRectangle(cornerRadius:11))
            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(.tint.opacity(targeted || store.editing == item.id ? 0.7:0)))
        }.buttonStyle(DockPressStyle())
            .onDrop(of:DockTransfer.accepted,isTargeted:$targeted) { DockTransfer.receive($0,store:store,profile:profile,before:item.id) }
            .contextMenu {
                Button(tr("Прибрати з Dock","Remove from Dock")) { store.changeProfile(profile) { $0.items.removeAll { $0.id == item.id } } }
            }.help(item.label)
            .task(id:store.options.customIcons[item.value] ?? item.value) {
                guard let url = item.url, url.isFileURL else { return }
                let path = store.options.customIcons[item.value]
                let art = await Task.detached(priority:.utility) {
                    if let path,let custom = NSImage(contentsOfFile:path) { return AppCatalog.drawn(custom) }
                    return AppCatalog.picture(url.path)
                }.value
                if !Task.isCancelled { image = art }
            }
    }
}
