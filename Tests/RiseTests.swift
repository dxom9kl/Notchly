import Foundation

@main struct RiseTests {
    static func main() {
        var peak:CGFloat = 0
        for n in 0...1200 {
            let p = CGFloat(n)/1200
            let m = DockRise(p), close = DockRise(p,closing:true), quiet = DockRise(p,reduced:true)
            peak = max(peak,m.along)
            precondition(quiet.across == 1 && quiet.along == 1 && quiet.ink == p)
            precondition(m.across > 0 && m.along >= 0 && m.ink <= m.face && m.face <= 1)
            precondition(close.ink <= close.face && close.along <= 1 && close.across <= 1)
            for x:CGFloat in [0.05,0.5,0.95] {
                let rect = m.box(span:320,depth:219,focus:x,margin:24)
                precondition(abs(rect.maxY-243) < 0.001)
                precondition(abs(rect.minX+rect.width*x-24-320*x) < 0.001)
            }
        }
        precondition(peak > 1.02 && peak < 1.026)
        let measured = DockRise(0.10/DockRise.duration)
        precondition(abs(measured.across-0.844) < 0.001 && abs(measured.along-0.644) < 0.001)
        precondition(DockRise(0).ink == 0 && DockRise(1).along == 1 && DockRise(1).across == 1)
        print("PASS 1201 samples, 3 origins, motion, dismissal and reduced movement")
    }
}
