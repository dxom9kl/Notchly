import SwiftUI

struct IconMonogram:View {
    let stamp:IconStamp
    let name:String
    let image:NSImage?
    let glyph:String
    let side:CGFloat
    private var radius:CGFloat {
        switch stamp.tile {
        case .round:side/2
        case .rounded:side*0.215
        case .square:side*0.07
        case .clear:0
        }
    }
    @ViewBuilder private var mark: some View {
        switch stamp.mark {
        case .native,.picture:
            if let image {
                Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName:glyph).resizable().scaledToFit().padding(side*0.16)
            }
        case .letter:
            Text(stamp.text.isEmpty ? String(name.prefix(1)).uppercased():stamp.text)
                .font(.system(size:side*0.51,weight:.semibold,design:.rounded))
                .lineLimit(1).minimumScaleFactor(0.44).padding(.horizontal,side*0.065)
        case .symbol:
            Image(systemName:stamp.symbol).resizable().scaledToFit()
                .symbolRenderingMode(.monochrome).padding(side*0.18)
        case .outline:
            if let image {
                Image(nsImage:DockIconPixels.shared.image(image,pixel:false)).renderingMode(.template)
                    .resizable().interpolation(.high).scaledToFit().padding(side*0.046)
            } else {
                Image(systemName:glyph).font(.system(size:side*0.5))
            }
        }
    }
    var body:some View {
        let native = stamp.mark == .native
        let paper = stamp.tile != .clear && !native
        let extent = paper ? side*0.89:side
        let tile = RoundedRectangle(cornerRadius:radius,style:.continuous)
        let ink = Color(dock:stamp.ink)
        ZStack {
            if paper {
                tile.fill(Color(dock:stamp.paper))
                if stamp.shine {
                    tile.fill(LinearGradient(colors:[.white.opacity(0.28),.white.opacity(0.035),.clear,.black.opacity(0.12)],startPoint:.topLeading,endPoint:.bottomTrailing))
                }
            }
            mark.foregroundStyle(ink)
                .padding(stamp.mark == .picture && paper ? side*0.025:0)
            if stamp.border && !native {
                tile.strokeBorder(ink.opacity(0.72),lineWidth:max(0.6,side*0.032))
            }
        }.frame(width:extent,height:extent).clipShape(tile)
            .shadow(color:.black.opacity(paper ? 0.21:0),radius:side*0.023,y:1)
            .frame(width:side,height:side)
    }
}
