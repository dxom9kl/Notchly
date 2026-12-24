import AppKit
import SwiftUI

enum SettingsPaint {
    static let accent = Color(nsColor:.controlAccentColor)
    static let window = pair(0x201e24,0xf5f4f6)
    static let sidebar = pair(0x28262d,0xe9e8ed)
    static let group = pair(0x252329,0xffffff)
    static let inset = pair(0x1a191e,0xefeff1)
    static let line = Color.primary.opacity(0.075)
    static func pair(_ dark:UInt32,_ light:UInt32) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            let c = appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark:light
            return NSColor(srgbRed:CGFloat((c >> 16)&255)/255,green:CGFloat((c >> 8)&255)/255,blue:CGFloat(c & 255)/255,alpha:1)
        })
    }
}

@MainActor
private enum SettingsIcons {
    static var cache:[String:NSImage] = [:]
    static func load(_ key:String) -> NSImage? {
        if let hit = cache[key] { return hit }
        guard let file = Bundle.main.url(forResource:key,withExtension:"svg",subdirectory:"Phosphor"),
              let image = NSImage(contentsOf:file) else { return nil }
        image.isTemplate = true
        cache[key] = image
        return image
    }
}

struct PreferenceBadge:View {
    let page:SettingsPage
    var size:CGFloat = 20
    var body:some View {
        let color = page.color
        let scale = size > 35 ? 0.61:0.76
        let body = RoundedRectangle(cornerRadius:size*0.26,style:.continuous)
        ZStack {
            body.fill(color)
            body.fill(LinearGradient(colors:[.white.opacity(0.105),.black.opacity(0.20)],startPoint:.top,endPoint:.bottom))
            body.strokeBorder(.white.opacity(0.055),lineWidth:0.7)
            Group {
                if let icon = SettingsIcons.load(page.icon) {
                    Image(nsImage:icon).renderingMode(.template).resizable().interpolation(.high)
                } else {
                    Image(systemName:page.symbol).resizable().scaledToFit().padding(1)
                }
            }.frame(width:size*scale,height:size*scale).foregroundStyle(.white)
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

struct SettingsIntroduction:View {
    let page: SettingsPage
    var body:some View {
        VStack(spacing:0) {
            PreferenceBadge(page:page,size:56)
            Text(page.title).font(.system(size:20,weight:.bold))
                .accessibilityAddTraits(.isHeader).padding(.top,8)
            if !page.caption.isEmpty {
                Text(page.caption).font(.system(size:12.5,weight:.medium))
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true).frame(maxWidth:460).padding(.top,8)
            }
        }.frame(maxWidth:.infinity).padding(.top,page == .dockWidgets ? 13:20)
    }
}

struct SettingsNavigation {
    var back:[SettingsPage] = []
    var forward:[SettingsPage] = []
    private var visiting:SettingsPage?
    mutating func changed(_ previous:SettingsPage,_ next:SettingsPage) {
        defer { visiting = nil }
        guard next != previous, next != visiting else { return }
        back.append(previous)
        if back.count > 80 { back.removeFirst() }
        forward.removeAll()
    }
    mutating func step(_ current: SettingsPage, back goBack:Bool) -> SettingsPage {
        if goBack,let next = back.popLast() {
            forward.append(current); visiting = next; return next
        }
        if !goBack,let next = forward.popLast() {
            back.append(current); visiting = next; return next
        }
        return current
    }
}

struct SettingsToolbar:View {
    @Binding var page:SettingsPage
    @Binding var navigation:SettingsNavigation
    @Binding var expanded:Bool
    let motion:Bool
    private func arrow(_ back:Bool) -> some View {
        let inactive = back ? navigation.back.isEmpty:navigation.forward.isEmpty
        return Button {
            page = navigation.step(page,back:back)
        } label: {
            Image(systemName:back ? "chevron.left":"chevron.right")
                .font(.system(size:15.5,weight:.medium))
                .frame(width:35,height:35).contentShape(Circle())
        }.buttonStyle(.plain)
            .disabled(inactive).keyboardShortcut(back ? "[":"]",modifiers:.command)
            .accessibilityLabel(back ? tr("Назад","Back"):tr("Уперед","Forward"))
    }
    var body:some View {
        HStack(spacing:12) {
            if !expanded {
                SettingsSidebarButton(expanded:$expanded,motion:motion).padding(.leading,76)
            }
            HStack(spacing:1) { arrow(true); arrow(false) }
                .padding(.horizontal,1)
                .frame(height:36).modifier(SettingsChromeControl())
            Text(page.title).font(.system(size:15,weight:.semibold)).lineLimit(1)
            Spacer(minLength:0)
        }.frame(height:52).padding(.horizontal,8)
    }
}

struct SettingsSidebarButton:View {
    @Binding var expanded:Bool
    let motion:Bool
    var body:some View {
        Button {
            withAnimation(motion ? .smooth(duration:0.24):nil) { expanded.toggle() }
        } label: {
            Image(systemName:"sidebar.leading").font(.system(size:16,weight:.medium))
                .frame(width:36,height:36).modifier(SettingsChromeControl())
        }.buttonStyle(.plain).keyboardShortcut("s",modifiers:[.command,.control])
            .accessibilityLabel(tr("Бічна панель","Toggle sidebar"))
    }
}

struct SettingsChromeControl:ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content:Content) -> some View {
        if #available(macOS 26,*),scheme == .dark { content.background(.primary.opacity(0.105),in:Capsule()).glassEffect(.regular.interactive(),in:Capsule()) }
        else {
            content.background(.primary.opacity(0.115),in:Capsule())
                .overlay(Capsule().strokeBorder(SettingsPaint.line))
        }
    }
}
