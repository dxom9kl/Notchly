import AppKit

@main
struct StudioTests {
    static func main() throws {
        let w = 440, h = 220, size = CGSize(width:w,height:h)
        let c = StudioRaster.context(size)!
        c.setFillColor(StudioRaster.color(0x2054eb))
        c.fill(CGRect(x:0,y:0,width:440,height:90))
        c.setFillColor(StudioRaster.color(0xff3030))
        c.fill(CGRect(x:0,y:110,width:220,height:110))
        c.setFillColor(StudioRaster.color(0x89c7de,0.5))
        c.fill(CGRect(x:240,y:110,width:180,height:110))
        let image = c.makeImage()!
        precondition(StudioRaster.sample(image,at:.init(x:50,y:40)) == 0xff3030)
        precondition(StudioRaster.sample(image,at:.init(x:50,y:212)) == 0x2054eb)
        let out = ProcessInfo.processInfo.environment["NOTCHLY_TEST_MEDIA"].map { URL(fileURLWithPath:$0) }
        for format in StudioFormat.allCases where format.supported {
            let bytes = format.encode(image,scale:2,quality:1)!
            let type = CGImageSourceGetType(CGImageSourceCreateWithData(bytes as CFData,nil)!) as String?
            precondition(type == format.identifier,"\(format) \(String(describing:type))")
            let result = StudioRaster.image(bytes)!
            precondition(result.studioSize == size)
            let rgb = StudioRaster.sample(result,at:.init(x:42,y:35))!
            precondition(rgb>>16 > 226 && rgb&255 < 66,"orientation or color of \(format)")
            if let out { try bytes.write(to:out.appendingPathComponent("fixture."+format.ext)) }
            print("✓",format.title,bytes.count)
        }
        precondition(StudioPaint.palettes.filter { $0.count == 9 }.count == 18)
        precondition(StudioPaint.palettes.filter { $0.count == 2 }.count == 30)
        for i in 0..<48 { precondition(StudioPaint.swatch(i)?.width == 144) }
        precondition(StudioPaint.swatch(-1) == nil)
        for look in StudioLook.allCases {
            var edit = StudioCorrection()
            edit.look = look
            edit.contrast = 1.2
            edit.sharpness = 0.42
            edit.invert = true
            precondition(StudioRaster.corrected(image,edit)?.studioSize == size)
        }
        let base = StudioPage(size,scale:2)
        var page = base
        for k in StudioFrame.Kind.allCases {
            for n in 0...3 {
                for i in 0...3 {
                    page.crop = CGRect(x:27,y:34,width:100,height:80)
                    page.frame.kind = k;page.turns = n;page.flipX = i&1 == 1;page.flipY = i&2 == 2
                    let m = page.map
                    precondition(abs(m.art.width-(n%2 == 0 ? 100:80)) < 0.001)
                    let p = CGPoint(x:49,y:68)
                    let q = m.source(m.output(p))
                    precondition(hypot(q.x-p.x,q.y-p.y) < 0.00001)
                    precondition(m.art.contains(m.output(p)))
                }
            }
        }
        var layer = StudioLayer(.arrow,.zero)
        layer.points = [CGPoint(x:6,y:14),CGPoint(x:220,y:48)]
        layer.updateBounds()
        precondition(layer.hit(.init(x:113,y:31),tolerance:2))
        precondition(!layer.hit(.init(x:210,y:14),tolerance:1))
        let second = layer.fitted(to:.init(x:40,y:50,width:20,height:22))
        precondition(second.points.last == CGPoint(x:60,y:72))
        precondition(StudioCount.upper.label(28) == "AB" && StudioCount.lower.label(26) == "z")
        precondition(StudioCount.roman.label(41) == "XLI" && StudioCount.roman.label(900) == "CM")
        var edits = StudioEdits(base)
        page.layers = [layer]; edits.set(page)
        for i in 10...25 {
            page.layers[0].style.width = CGFloat(i)
            edits.set(page,group:"width")
        }
        precondition(edits.past.count == 2)
        edits.undo()
        precondition(edits.page.layers.first?.style.width == 6)
        edits.redo()
        precondition(edits.page.layers.first?.style.width == 25)
        precondition(page.duplicate([layer.id]).count == 1)
        precondition(Set(page.layers.map(\.id)).count == 2)
        let data = try JSONEncoder().encode(page)
        let restored = try JSONDecoder().decode(StudioPage.self,from:data)
        precondition(restored.valid && restored == page)
        page.crop.size.width = 990000
        let last = edits.page
        edits.set(page)
        precondition(edits.page == last)
        let canvas = StudioCanvas(image:image)
        var secured = base
        let mask = StudioLayer(.redact,CGRect(x:12,y:8,width:118,height:78))
        var lens = StudioLayer(.lens,CGRect(x:242,y:65,width:125,height:125))
        lens.focus = CGPoint(x:60,y:35)
        var blur = StudioLayer(.redact,CGRect(x:65,y:23,width:98,height:84))
        blur.style.cover = .blur
        secured.layers = [mask,blur,lens]
        let share = canvas.render(secured)!
        for p in [CGPoint(x:48,y:50),CGPoint(x:70,y:40),lens.center] {
            precondition(StudioRaster.sample(share,at:p) == mask.style.color,"privacy \(p)")
        }
        var alternative = secured
        alternative.layers = [lens,blur,mask]
        let secondShare = canvas.render(alternative)!
        precondition(StudioRaster.sample(secondShare,at:lens.center) == mask.style.color)
        let flat = StudioRaster.image(StudioFormat.png.encode(share)!)!
        precondition(StudioRaster.sample(flat,at:.init(x:42,y:33)) == mask.style.color)
        precondition(canvas.render(secured,scale:0.5)?.studioSize == CGSize(width:220,height:110))
        var art = StudioPage(.init(width:980,height:570),scale:2)
        art.frame.kind = .window
        art.frame.background = 30
        var title = StudioLayer(.text,.init(x:56,y:45,width:715,height:68))
        title.style.fontSize = 46; title.style.color = 0xffffff;title.text = "Notchly   /   Studio"
        var detail = StudioLayer(.text,.init(x:59,y:112,width:620,height:58))
        detail.style.color = 0xd6d5ea;detail.style.fontSize = 24
        detail.style.bold = false;detail.text = "Capture  ·  Annotate  ·  Share"
        art.layers = [title,detail]
        for (i,tip) in StudioTip.allCases.enumerated() {
            var l = StudioLayer(.arrow,.zero)
            let n = CGFloat(i)
            l.style.color = [0xff6536,0xff7b9b,0xf5ce68,0x73e1ce,0x84a2f4,0xc4a2ff][i]
            l.points = [CGPoint(x:84+n*142,y:297),CGPoint(x:174+n*142,y:201)]
            l.style.tip = tip; l.updateBounds()
            art.layers.append(l)
            var count = StudioLayer(.number,.init(x:90+n*142,y:338,width:60,height:60))
            count.number = i+1;count.style.color = l.style.color
            art.layers.append(count)
        }
        var label = StudioLayer(.text,.init(x:62,y:447,width:426,height:68))
        label.style.textFill = true;label.style.color = 0x272036;label.style.fillColor = 0xc5e6ff
        label.style.fontSize = 32;label.style.alignment = .center;label.text = "Made on your Mac"
        var emoji = StudioLayer(.stamp,.init(x:733,y:54,width:140,height:123))
        emoji.style.fontSize = 108;emoji.text = "🐹";emoji.angle = 0.14
        art.layers += [label,emoji]
        let board = StudioRaster.context(art.crop.size)!
        board.setFillColor(StudioRaster.color(0x171624));board.fill(art.crop)
        let boardImage = StudioCanvas(image:board.makeImage()!)
        let sample = boardImage.render(art)!
        if let out { try StudioFormat.png.encode(sample)!.write(to:out.appendingPathComponent("Studio.png")) }
        for n in 0...3 {
            art.turns = n; art.flipX = n%2 == 0
            precondition(boardImage.render(art)?.studioSize == art.map.size)
        }
        print("✓ Opaque masks with overlapping blur, detached magnifier, rotation and flattening")
        print("Studio geometry, ink, reversible edits, 8 image looks, 48 swatches and image round trips passed")
    }
}
