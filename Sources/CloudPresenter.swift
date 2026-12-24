import AppKit
import SwiftUI

@MainActor
final class CloudPresenter {
    private var panel:StudioFloatingPanel?
    private let desk:CloudDesk
    /// The upper edge of the Dock on a display, if one stands there.
    var floor:(NSScreen)->CGFloat? = { _ in nil }
    var id:CGWindowID? { panel.map { CGWindowID(clamping:$0.windowNumber) } }
    init(_ desk:CloudDesk) {
        self.desk = desk
        desk.changed = { [weak self] in self?.present($0) }
    }
    func dismiss() { panel?.remove();panel = nil }
    func present(_ phase:CloudPhase) {
        dismiss()
        guard phase != .idle,let screen = NSScreen.screens.first(where:{ $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame
        let window:StudioFloatingPanel
        if phase == .review,let draft = desk.draft {
            let size = CloudReview.size
            let rect = CGRect(x:bounds.midX-size.width/2,y:bounds.midY-size.height/2,width:size.width,height:size.height)
            window = StudioFloatingPanel(frame:rect,content:CloudReview(desk:desk,draft:draft),key:true)
            window.keys = { [weak desk] event in
                if event.keyCode != 53 { return false }
                desk?.cancel();return true
            }
            window.makeKeyAndOrderFront(nil)
        } else {
            let size = CloudStatus.size
            let y = desk.options.bottom ? (floor(screen) ?? bounds.minY)+14:bounds.maxY-size.height-12
            let rect = CGRect(x:bounds.midX-size.width/2,y:y,width:size.width,height:size.height)
            window = StudioFloatingPanel(frame:rect,content:CloudStatus(desk:desk))
            window.orderFrontRegardless()
        }
        panel = window
    }
}
