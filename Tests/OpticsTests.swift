import AppKit
import Metal
@main
struct OpticsTests {
    static func main() async {
        let modes = DockTheme.allCases.filter { DockOptics($0,dark:true) != nil }
        precondition(modes == [.aurora,.clear,.frost,.prism,.spectrum])
        let vivid = DockOptics(.spectrum,dark:true)!
        precondition(vivid.split == 0.22 && vivid.saturation == 2.2)
        precondition(DockOptics(.frost,dark:false)!.edge == 0)
        if MTLCreateSystemDefaultDevice() == nil { print("No GPU. Verified five material definitions only.");return }
        let dest = ProcessInfo.processInfo.environment["NOTCHLY_TEST_MEDIA"].map { URL(fileURLWithPath:$0) }
        for dark in [false,true] {
            var rendered = Set<Data>()
            for t in modes {
                guard let glass = await DockRefraction.shared.render(t,underlay:.swatch,dark:dark,corner:9) else { fatalError("GPU render \(t)") }
                precondition(glass.width == 194 && glass.height == 78)
                let again = await DockRefraction.shared.render(t,underlay:.swatch,dark:dark,corner:9)
                precondition(glass === again)
                let bitmap = NSBitmapImageRep(cgImage:glass)
                let data = bitmap.representation(using:.png,properties:[:])!
                precondition(bitmap.colorAt(x:80,y:34)!.alphaComponent > 0.98)
                precondition(bitmap.colorAt(x:0,y:0)!.alphaComponent < 0.02)
                rendered.insert(data)
                if let dest {
                    try! data.write(to:dest.appendingPathComponent(t.id+(dark ? "-dark":"-light")+".png"))
                }
            }
            precondition(rendered.count == 5)
        }
        await DockRefraction.shared.clear()
        print("PASS 10 Metal renders, alpha, optical presets and warm texture cache")
    }
}
