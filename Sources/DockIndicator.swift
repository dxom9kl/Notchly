import SwiftUI
import AppKit

/// One card definition drives the live Dock and the example in Settings.
struct DockIndicator:View {
    let card:NotchCard
    let options:PanelOptions.Popups
    let still:Bool
    var hamster = false
    @Environment(\.dockPopupTheme) private var theme
    var slim:Bool { options.narrowIndicators && card.isIndicator }
    var size:CGSize {
        if slim && (card.kind == .input || card.kind == .media) { return .init(width:208,height:35) }
        if slim {
            let width:CGFloat = options.style == .ring ? 205:262
            return .init(width:width + (card.kind == .keyboard ? 48:0),height:35)
        }
        return card.size(options)
    }
    var body:some View {
        Group {
            if slim { control }
            else { NotchCardView(card:card,still:still,options:options,liveHamster:hamster) }
        }
        .frame(width:size.width,height:size.height)
        .foregroundStyle(CardInk())
    }
    @ViewBuilder private var control:some View {
        let info = PopupContent.make(card,theme:theme)
        if let percent = info.percent {
            level(info,min(100,max(0,percent)))
        } else {
            HStack(spacing:8) {
                Image(systemName:info.symbol).font(.system(size:14,weight:.semibold))
                    .foregroundStyle(info.tint)
                    .contentTransition(still ? .identity:.symbolEffect(.replace))
                Text(verbatim:info.title)
                    .font(.system(size:13,weight:.semibold,design:.rounded))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .contentTransition(still ? .identity:.opacity)
            }
            .padding(.horizontal,13)
            .animation(still ? nil:.smooth(duration:0.14),value:info.title)
            .accessibilityElement(children:.combine)
        }
    }

    private func level(_ info:PopupContent,_ value:Int) -> some View {
        let tint = info.tint
        let fraction = CGFloat(value)/100
        return HStack(spacing:9) {
            ZStack {
                if options.style == .ring {
                    Circle().stroke(tint.opacity(0.32),lineWidth:2)
                    Circle().trim(from:0,to:fraction).stroke(tint,style:.init(lineWidth:2,lineCap:.round))
                        .rotationEffect(.degrees(-90)).opacity(value > 0 ? 1:0)
                }
                Image(systemName:info.symbol)
                    .font(.system(size:options.style == .ring ? 10:13,weight:.semibold))
                    .contentTransition(still ? .identity:.symbolEffect(.replace))
            }.frame(width:options.style == .ring ? 22:17,height:22)
            Text(verbatim:info.title).font(.system(size:12.5,weight:.semibold,design:.rounded))
                .lineLimit(1).minimumScaleFactor(0.77)
            Spacer(minLength:0)
            if options.style != .ring {
                PopupMeter(style:options.style,tint:tint,fraction:fraction)
                    .frame(width:61,height:options.style == .smooth ? 4:6)
            }
            Text(verbatim:String(value)+"%")
                .font(.system(size:11.5,weight:.semibold,design:.rounded)).monospacedDigit()
                .contentTransition(.numericText(value:Double(value)))
                .foregroundStyle(PopupInk()).opacity(0.86).frame(width:36,alignment:.trailing)
        }.padding(.leading,14).padding(.trailing,13)
        .animation(still ? nil:.smooth(duration:0.13),value:value)
        .accessibilityElement(children:.combine)
    }
}

/// A question remains a pixel glyph until hovered or clicked. Only a
/// completed turn is allowed to open the wider confirmation by itself.
struct DockAgentIndicator:View {
    let activity:AgentActivity
    let moves:Bool
    let hamster:Bool
    private var confirmation:Bool { activity.completed && !activity.both }
    private var side:CGFloat { max(43,activity.side) }
    var size:CGSize { confirmation ? CGSize(width:258,height:55):CGSize(width:2*side+20,height:35) }
    var body:some View {
        Group {
            if confirmation {
                let agent:Agent = activity.codex.visible ? .codex:.claude
                let status = activity.codex.visible ? activity.codex:activity.claude
                HStack(spacing:11) {
                    if hamster {
                        LiveHamster(side:29,mood:.happy,moves:moves).frame(width:29,height:29)
                    } else {
                        AgentPixels(agent:agent,moves:false).frame(width:23,height:23)
                    }
                    VStack(alignment:.leading,spacing:2) {
                        Text(tr("Готово","Done")).font(.system(size:13,weight:.semibold,design:.rounded))
                        HStack(spacing:5) {
                            AgentPixels(agent:agent,moves:false).frame(width:12,height:12)
                            Text(status.count == 0 ?
                                 tr("Завдання завершено","Task completed","Задача завершена"):
                                 tr("Ще працюють","Still working","Ещё работают")+" · "+String(status.count))
                        }.font(.system(size:11,weight:.medium,design:.rounded)).foregroundStyle(PopupInk()).opacity(0.72)
                    }.lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength:0)
                    if !status.windows.isEmpty { AgentQuota(agent:agent,status:status,ring:false) }
                    Image(systemName:"checkmark.circle.fill")
                        .symbolRenderingMode(.palette).foregroundStyle(.white,Color(dock:0x23c85b))
                        .font(.system(size:24,weight:.medium))
                        .symbolEffect(.bounce,value:moves && confirmation)
                }.padding(.horizontal,14)
                .accessibilityElement(children:.combine).accessibilityHint(agent.name)
            } else {
                AgentStrip(activity:activity,camera:0,side:side,moves:moves,liveHamster:hamster)
            }
        }
        .frame(width:size.width,height:size.height)
        .foregroundStyle(CardInk())
    }
}

struct DockIndicatorLayout {
    let opening:DockOpening
    let theme:DockTheme
    let factor:CGFloat
    init(size:CGSize,area:CGRect,tray:CGRect?,scale:CGFloat,style:DockPopupStyle,theme:DockTheme,
         alignment:PanelOptions.Popups.Alignment) {
        let mode:DockPopupStyle = tray == nil ? .floating:style
        let layout = PanelOptions.Popups.Placement(area:area,tray:tray,size:size,scale:scale,side:alignment,joined:mode == .liquid)
        opening = DockOpening(style:mode,edge:.bottom,source:layout.source,frame:layout.frame,tray:tray)
        factor = layout.factor
        self.theme = theme
    }
}

/// The preview uses the same geometry and join as the live panel. Widget
/// tiles are in sample mode and never start monitoring from Settings.
struct IndicatorSample:View {
    let hub:Hub
    @ObservedObject var store:DockStore
    let card:NotchCard
    let options:PanelOptions.Popups
    var activity:AgentActivity?
    var progress:CGFloat = 1
    var closing = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var screen:String {
        let kind:NotchCard.Kind = activity == nil ? card.kind:.agent
        return kind.display(in:options,agent:store.options.agentDisplay,connected:Set(NSScreen.screens.map(\.dockKey)),
                            fallback:NSScreen.notchlyDisplay?.dockKey ?? "")
    }
    var theme:DockTheme { store.popupTheme(on:screen) }
    private var strip:DockAgentIndicator? {
        activity.map { DockAgentIndicator(activity:$0,moves:false,hamster:true) }
    }
    private var notice:DockIndicator { DockIndicator(card:card,options:options,still:true,hamster:hub.options.compact.liveHamster) }
    private var size:CGSize { strip?.size ?? notice.size }
    var body:some View {
        GeometryReader { proxy in
            let canvas = CGRect(origin:.zero,size:proxy.size)
            let joined = store.options.popover == .liquid
            let rail = CGRect(x:17,y:8,width:max(10,canvas.width-34),height:50)
            let layout = DockIndicatorLayout(size:size,area:canvas,tray:rail,scale:1,
                      style:store.options.popover,theme:theme,alignment:options.bottomAlignment)
            let entry = layout.opening
            ZStack(alignment:.topLeading) {
                row(rail,opening:entry).position(x:rail.midX,y:canvas.height-rail.midY)
                if joined {
                    face(layout)
                        .modifier(DockExtrusion(opening:entry,theme:theme,reduced:reduce,closing:closing,progress:progress,previewTray:rail))
                        .position(x:entry.outer.midX,y:canvas.height-entry.outer.midY)
                } else {
                    face(layout)
                        .background { DockCardFinish(theme:theme,corner:theme.popupCorner,source:entry.lensSource(previewTray:rail)) }
                        .modifier(DockFlyMotion(opening:entry,reduced:reduce,corner:theme.popupCorner,progress:progress))
                        .position(x:entry.frame.midX,y:canvas.height-entry.frame.midY)
                }
            }.frame(width:canvas.width,height:canvas.height)
        }
        .frame(height:size.height+90)
        .environment(\.dockPopupTheme,theme)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    private func face(_ layout:DockIndicatorLayout) -> some View {
        Group { if let strip { strip } else { notice } }
            .environment(\.colorScheme,theme.bright ? .light:.dark)
            .scaleEffect(layout.factor)
            .frame(width:layout.opening.frame.width,height:layout.opening.frame.height)
            .animation(nil,value:closing)
    }
    private func row(_ rail:CGRect,opening:DockOpening) -> some View {
        let profile = store.options.profile(on:screen)
        let list = store.slots(profile,catalog:hub.apps).filter { !$0.divider && $0.role != .add }
        // Wide widgets keep their width, so there is room for fewer of them.
        var room = rail.width-10
        let shown = list.prefix { room -= max(37,33*$0.width+4); return room >= 0 }
        return HStack(spacing:0) {
            ForEach(shown,id:\.id) { slot in
                Group {
                    if let entry = slot.entry,let widget = entry.widget {
                        DockWidgetTile(hub:hub,entry:entry,widget:widget,theme:theme,size:CGSize(width:33*max(1,slot.width),height:33),live:false,sample:true)
                            .frame(width:33*max(1,slot.width),height:33)
                    } else {
                        DockAppArt(name:slot.name,image:slot.image,glyph:slot.glyph,style:profile.style(for:theme),side:34,foreground:theme.foreground,stamp:slot.stamp,appPath:slot.appPath)
                    }
                }.frame(maxWidth:max(46,33*slot.width+8))
            }
        }
        .padding(.horizontal,7)
        .frame(width:rail.width,height:rail.height)
        .foregroundStyle(theme.plateInk)
        .environment(\.colorScheme,theme.bright ? .light:.dark)
        .shadow(color:.black.opacity(0.22),radius:7,y:3)
        .background {
            if theme.translucent,let join = DockJoin(opening,DockRise(progress,reduced:reduce,closing:closing)) {
                DockJoinedGlass(join:join,theme:theme,card:false,preview:true)
            } else {
                DockSurface(theme:theme,animate:false,backdrop:false,glass:.preview(rail,above:rail))
            }
        }
    }
}
