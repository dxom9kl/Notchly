import SwiftUI
import AppKit

/// Calculate usage at the preferred icon size. The rendered bar may already
/// have shrunk icons and moved entries into overflow.
struct DockAvailability:View {
    @ObservedObject var store:DockStore
    let hub:Hub
    @State private var screens = NSScreen.screens
    private var usage:(Int,Int,Int) {
        let options = store.options
        let preferred = screens.first {
            options.profile(on:$0.dockKey).id == options.selected &&
            options.shows(screen:$0.dockKey,main:$0 == screens.first,builtIn:$0.internalPanel)
        } ?? screens.first
        let area = preferred?.visibleFrame ?? CGRect(x:0,y:0,width:1440,height:880)
        let edge = preferred.flatMap { options.locations[$0.dockKey]?.edge } ?? options.edge
        let items = store.slots(options.active,catalog:hub.apps,allowLoading:false)
        let widths = items.map(\.width)
        let g = DockGeometry(area:area,edge:edge,size:options.size,length:options.length,zoom:options.magnification,hover:options.hover,spans:widths)
        let room = max(1,(edge.vertical ? area.height:area.width)*options.length-12)
        let available = max(1,room-DockGeometry.reserve(room,size:options.size,zoom:options.magnification,hover:options.hover))
        let total = 2*g.pad+widths.reduce(0) { $0+(options.size*$1).rounded()+g.gap }-g.gap
        return (Int((total/available*100).rounded()),Int(max(0,available-total)/(options.size+g.gap)),g.missing)
    }
    var body:some View {
        let value = usage
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(tr("Місце в Dock","Dock space"))
                Spacer()
                Text("\(value.0)%").font(.system(size:12,weight:.semibold)).monospacedDigit().foregroundStyle(.secondary)
            }.font(.system(size:13.5,weight:.semibold))
            GeometryReader { g in
                ZStack(alignment:.leading) {
                    Capsule().fill(.primary.opacity(0.10))
                    Capsule().fill(value.0 > 100 ? Color.orange:SettingsPaint.accent)
                        .frame(width:max(0,min(1,CGFloat(value.0)/100))*g.size.width)
                }
            }.frame(height:6)
            if value.2 > 0 {
                Text(tr("У додатковому меню \(value.2)","\(value.2) in the overflow menu","В дополнительном меню \(value.2)")).foregroundStyle(.orange)
            } else {
                Text(tr("Поміститься ще близько \(value.1) значків.","Room for about \(value.1) more icons.","Ещё поместится значков: примерно \(value.1).")).foregroundStyle(.secondary)
            }
        }.font(.system(size:11.5)).padding(12)
            .background(SettingsPaint.group,in:RoundedRectangle(cornerRadius:10,style:.continuous))
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)) { _ in screens = NSScreen.screens }
    }
}

struct DockFlow:Layout {
    var gap:CGFloat = 6
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) -> CGSize {
        arrangement(proposal.width,subviews).1
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        let layout = arrangement(bounds.width,subviews)
        for (item,box) in zip(subviews,layout.0) {
            item.place(at:CGPoint(x:bounds.minX+box.minX,y:bounds.minY+box.minY),anchor:.topLeading,proposal:.init(box.size))
        }
    }
    private func arrangement(_ span:CGFloat?,_ subviews:Subviews) -> ([CGRect],CGSize) {
        var x:CGFloat = 0,y:CGFloat = 0,row:CGFloat = 0
        var boxes:[CGRect] = []
        var widest:CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x+size.width > (span ?? .infinity) {
                x = 0; y += row+gap; row = 0
            }
            boxes.append(CGRect(origin:.init(x:x,y:y),size:size))
            widest = max(widest,x+size.width)
            x += size.width+gap
            row = max(row,size.height)
        }
        return (boxes,CGSize(width:span ?? widest,height:y+row))
    }
}

extension DockGroup {
    var glyph:String {
        switch self {
        case .time: "clock.fill"
        case .timers: "timer"
        case .calendar: "calendar"
        case .daily: "drop.fill"
        case .people: "person.2.fill"
        case .media: "music.note"
        case .controls: "switch.2"
        case .capture: "camera.viewfinder"
        case .tools: "wrench.and.screwdriver.fill"
        case .weather: "cloud.sun.fill"
        case .system: "cpu"
        case .actions: "doc.on.doc.fill"
        case .paste: "list.clipboard.fill"
        case .developer: "chevron.left.forwardslash.chevron.right"
        }
    }
}
