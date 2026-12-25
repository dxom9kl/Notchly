import SwiftUI
import AppKit

@MainActor
final class DisplayNumbers {
    static let shared = DisplayNumbers()
    private var panels:[NSPanel] = []
    private var done:Task<Void,Never>?
    static func name(_ screen:NSScreen) -> String {
        let index = NSScreen.screens.firstIndex(of:screen).map { "\($0+1)   " } ?? ""
        return index + screen.localizedName
    }
    func show() {
        end()
        for (i,screen) in NSScreen.screens.enumerated() {
            let rect = screen.visibleFrame
            let box = CGRect(x:rect.midX-95,y:rect.midY-75,width:190,height:150)
            let panel = NSPanel(contentRect:box,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.isReleasedWhenClosed = false
            panel.ignoresMouseEvents = true
            panel.level = .floating
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.sharingType = .none
            panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            panel.contentView = NSHostingView(rootView:DisplayNumber(index:i+1,title:screen.localizedName))
            panel.setFrame(box,display:false)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        done = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(2200)) } catch { return }
            self?.end()
        }
    }
    func end() {
        done?.cancel()
        done = nil
        panels.forEach { $0.orderOut(nil);$0.close() }
        panels.removeAll()
    }
}

struct DisplayNumber:View {
    let index:Int
    let title:String
    var body:some View {
        VStack(spacing:5) {
            Text(String(index)).font(.system(size:68,weight:.semibold,design:.rounded))
            Text(title).lineLimit(1).font(.system(size:13,weight:.medium)).truncationMode(.middle)
        }.foregroundStyle(.white).padding(.horizontal,12).frame(width:190,height:150)
        .background(Color.black.opacity(0.83),in:RoundedRectangle(cornerRadius:28))
        .overlay(RoundedRectangle(cornerRadius:28).strokeBorder(.white.opacity(0.19),lineWidth:0.75))
    }
}
