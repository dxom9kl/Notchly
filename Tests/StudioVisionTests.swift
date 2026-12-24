import AppKit
import CoreImage

@main
struct StudioVisionTests {
    static func image() -> CGImage {
        let size = CGSize(width:1200,height:700)
        let ctx = StudioRaster.context(size)!
        ctx.setFillColor(CGColor(gray:1,alpha:1));ctx.fill(CGRect(origin:.zero,size:size))
        ctx.translateBy(x:0,y:size.height);ctx.scaleBy(x:1,y:-1)
        var style = StudioStyle.initial(.text)
        style.color = 0x000000;style.fontSize = 62
        StudioCanvas.text("Notchly Studio",style:style,in:CGRect(x:78,y:36,width:1044,height:120),on:ctx)
        style.fontSize = 47
        StudioCanvas.text("Local preview 2048",style:style,in:CGRect(x:81,y:134,width:1044,height:100),on:ctx)
        for (i,message) in ["https://example.org/notchly","Plain text"].enumerated() {
            let qr = CIFilter(name:"CIQRCodeGenerator",parameters:["inputMessage":Data(message.utf8),"inputCorrectionLevel":"M"])!
            let raw = qr.outputImage!
            let cg = StudioRaster.ci.createCGImage(raw,from:raw.extent)!
            ctx.interpolationQuality = .none
            StudioRaster.draw(cg,in:CGRect(x:115+490*i,y:288,width:326,height:326),on:ctx)
        }
        return ctx.makeImage()!
    }
    static func main() async throws {
        if CommandLine.arguments.dropFirst().first == StudioVision.flag {
            // Simulate a framework flushing a diagnostic to stdout on exit,
            // after the worker has sent its JSON, as seen on a virtual Mac.
            atexit { FileHandle.standardOutput.write(Data("Example diagnostic on exit\n".utf8)) }
            StudioVision.run()
        }
        let frame = image()
        if let path = ProcessInfo.processInfo.environment["NOTCHLY_TEST_MEDIA"] {
            try StudioFormat.png.encode(frame)!.write(to:URL(fileURLWithPath:path).appendingPathComponent("VisionFixture.png"))
        }
        let result = try await StudioVision.scan(frame)
        guard result.text.localizedCaseInsensitiveContains("studio") else { throw StudioFailure.input }
        precondition(Set(result.codes.map(\.value)) == ["https://example.org/notchly","Plain text"])
        precondition(result.codes.compactMap(\.url).count == 1)
        precondition(StudioReading.Code(value:"file:///example",box:.zero).url == nil)
        precondition(StudioReading.Code(value:"custom-action://run",box:.zero).url == nil)
        let blank = StudioRaster.context(.init(width:224,height:224))!.makeImage()!
        let empty = try await StudioVision.scan(blank,privateAreas:true,fast:true)
        precondition(empty.empty)
        var page = StudioPage(frame.studioSize)
        precondition(result.markers(page).count >= 2)
        precondition(result.covers([.code],page:page).count == 2)
        precondition(StudioPrivacy.matches("user@example.org",selected:[.contact]))
        precondition(StudioPrivacy.matches("192.0.2.10",selected:[.network]))
        precondition(StudioPrivacy.matches("Test password",selected:[.confidential]))
        precondition(StudioPrivacy.matches("passport example",selected:[.document]))
        precondition(StudioPrivacy.matches("IBAN demo",selected:[.finance]))
        precondition(!StudioPrivacy.matches("Sample 42",selected:StudioPrivacy.normal))
        let example = StudioReading(lines:[.init(text:"One",box:.init(x:215,y:54,width:230,height:30))],
                                  faces:[CGRect(x:24,y:55,width:28,height:24)],bodies:[CGRect(x:1,y:26,width:103,height:187)])
        precondition(example.covers([.face,.person],page:page).count == 1)
        for count in 0...3 {
            page.turns = count;page.flipX = count%2 == 1;page.flipY = count%3 == 2
            let labels = example.labels(["Демонстрация"],page:page)
            precondition(labels.count == 1 && labels[0].translated == true && labels[0].valid)
            let center = page.map.output(labels[0].center)
            precondition(abs(center.x-330)<1 && abs(center.y-69)<1)
        }
        let measured = StudioReading.pixels(CGRect(x:0.25,y:0.25,width:0.25,height:0.5),CGSize(width:2048,height:1024))
        precondition(measured == CGRect(x:512,y:256,width:512,height:512))
        print("StudioVisionTests: native Vision helper, \(result.lines.count) lines, two QR codes, blank input, privacy groups, rotated translation blocks")
    }
}
