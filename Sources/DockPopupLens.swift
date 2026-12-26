import AppKit
import SwiftUI

/// An optical surface in popup-local points. The visible perimeter is still
/// the original animated shoulder. A rectangular distance field has a seam
/// wherever two edges are equally near, so use a single larger circular one.
struct DockPopupOptics:Equatable {
    let circle:CGRect
    var radius:CGFloat { circle.width/2 }
    var amount:CGFloat { -min(136,0.30*radius) }

    init?(card:CGRect,edge:DockEdge) {
        guard min(card.width,card.height) >= 100 else { return nil }
        // Put the optical axis slightly towards the Dock, away from the
        // middle of the text. The bend eases as it approaches the join.
        let dx = card.width * (edge == .bottom ? -0.05 : edge == .left ? -0.21:0.21)
        let dy = card.height * (edge == .bottom ? 0.21:-0.05)
        let reach = hypot(card.width/2+abs(dx),card.height/2+abs(dy))
        let r = ceil(reach + DockOpening.padding + 4)
        // Bound the compositor's intermediate surface on oversized panels.
        guard r <= 768 else { return nil }
        circle = CGRect(x:card.midX+dx-r,y:card.midY+dy-r,width:2*r,height:2*r)
    }
}

/// The system continues to sample the live backdrop. No pixels are read by
/// the app. Only the popup's background is hosted here, never its controls.
struct DockPopupLens<S:Shape>:View {
    let card:CGRect
    let edge:DockEdge
    let material:DockMaterial<S>
    @State private var unavailable = false

    var body:some View {
        if #available(macOS 26,*),!unavailable,DockMaterial<S>.clearVariant(material.theme),
           let optics = DockPopupOptics(card:card,edge:edge) {
            DockLensHost(optics:optics,theme:material.theme) { unavailable = true }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            material
        }
    }
}

@available(macOS 26,*)
private struct DockLensHost:NSViewRepresentable {
    let optics:DockPopupOptics
    let theme:DockTheme
    let fallback:()->Void

    func makeNSView(context:Context) -> Host {
        let host = Host(rootView:DockMaterial(theme:theme,shape:Path(ellipseIn:optics.circle)))
        host.sizingOptions = []
        return host
    }

    func updateNSView(_ host:Host,context:Context) {
        host.fallback = fallback
        guard host.optics != optics || host.rootView.theme != theme else { return }
        host.optics = optics
        host.rootView = DockMaterial(theme:theme,shape:Path(ellipseIn:optics.circle))
    }

    final class Host:NSHostingView<DockMaterial<Path>> {
        var optics:DockPopupOptics?
        var fallback:(()->Void)?
        private weak var surface: CALayer?
        private weak var adjustedFilter: NSObject?
        private static let height = "inputInnerRefractionHeight"
        private static let amount = "inputInnerRefractionAmount"

        override func hitTest(_ point:NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            _ = configureLens()
        }

        override func viewWillDraw() {
            super.viewWillDraw()
            _ = configureLens()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // Wait for the first SwiftUI layout before deciding that a
            // particular version of macOS doesn't expose these inputs.
            DispatchQueue.main.async { [weak self] in
                guard let self,self.window != nil else { return }
                self.layoutSubtreeIfNeeded()
                if !self.configureLens() { self.fallback?() }
            }
        }

        private func configureLens() -> Bool {
            guard let layer,let optics else { return false }
            // layout() and viewWillDraw() often visit the same native effect
            // within one frame. A new backing layer or replacement filter
            // must still go through the full capability check.
            if let surface, let adjustedFilter, matchesSize(surface, optics),
               let filters = surface.filters, filters.count == 1,
               (filters.first as? NSObject) === adjustedFilter,
               (adjustedFilter.value(forKey:Self.height) as? NSNumber)?.doubleValue == optics.radius,
               (adjustedFilter.value(forKey:Self.amount) as? NSNumber)?.doubleValue == optics.amount {
                var parent:CALayer? = surface
                while let current = parent {
                    if current === layer { return true }
                    parent = current.superlayer
                }
            }
            surface = nil
            adjustedFilter = nil
            return configure(layer,for:optics)
        }

        private func matchesSize(_ layer:CALayer,_ optics:DockPopupOptics) -> Bool {
            abs(layer.bounds.width-optics.circle.width) < 1.5 &&
            abs(layer.bounds.height-optics.circle.height) < 1.5
        }

        // Undocumented Core Animation inputs. Inspect only our own small
        // hosting tree. Never mutate a filter shared with another surface.
        private func configure(_ layer:CALayer,for optics:DockPopupOptics) -> Bool {
            let height = Self.height
            let amount = Self.amount
            if matchesSize(layer,optics),
               var filters = layer.filters,filters.count == 1,let source = filters.first as? NSObject,
               source.responds(to:NSSelectorFromString("inputKeys")),
               let keys = source.value(forKey:"inputKeys") as? [String],
               keys.contains(height),keys.contains(amount),
               let current = source.value(forKey:height) as? NSNumber,
               let strength = source.value(forKey:amount) as? NSNumber {
                if current.doubleValue == optics.radius && strength.doubleValue == optics.amount {
                    surface = layer
                    adjustedFilter = source
                    return true
                }
                guard let copy = (source as? NSCopying)?.copy(with:nil) as? NSObject,
                      copy !== source else { return false }
                copy.setValue(optics.radius,forKey:height)
                copy.setValue(optics.amount,forKey:amount)
                filters[0] = copy
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.filters = filters
                CATransaction.commit()
                surface = layer
                adjustedFilter = copy
                return true
            }
            for child in layer.sublayers ?? [] where configure(child,for:optics) { return true }
            return false
        }
    }
}
