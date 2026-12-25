import AppKit

@main @MainActor
struct StudioBoardTests {
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let clip = NSPasteboard.withUniqueName()
        defer { clip.releaseGlobally() }
        let source = StudioRaster.context(.init(width:720,height:480))!
        source.setFillColor(StudioRaster.color(0xffffff))
        source.fill(.init(x:0,y:0,width:720,height:480))
        source.setFillColor(StudioRaster.color(0x307acf))
        source.fill(.init(x:88,y:215,width:210,height:178))
        let cg = source.makeImage()!
        let doc = StudioDocument(image:cg,name:"Test",scale:2)
        doc.pasteboard = clip
        let sample = CGPoint(x:164,y:157)
        let horizontal = StudioRuler.range(cg,through:sample,vertical:false)!
        let vertical = StudioRuler.range(cg,through:sample,vertical:true)!
        precondition(horizontal.0.x == 88 && horizontal.1.x == 298 && vertical.0.y == 87 && vertical.1.y == 265)
        let board = StudioBoardView(doc)
        let view = NSWindow(contentRect:.init(x:0,y:0,width:850,height:638),styleMask:.borderless,backing:.buffered,defer:false)
        view.isReleasedWhenClosed = false
        view.contentView = board
        view.display()
        view.makeFirstResponder(board)
        func mouse(_ kind:NSEvent.EventType,_ point:CGPoint,click:Int = 1) -> NSEvent {
            let whereInWindow = board.convert(board.viewport.point(point),to:nil)
            return NSEvent.mouseEvent(with:kind,location:whereInWindow,modifierFlags:[],timestamp:0,
                                      windowNumber:view.windowNumber,context:nil,eventNumber:0,clickCount:click,pressure:1)!
        }
        func key(_ code:UInt16,_ modifiers:NSEvent.ModifierFlags = []) {
            let input = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:modifiers,timestamp:1,windowNumber:view.windowNumber,
                                         context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:code)!
            board.keyDown(with:input)
        }
        func stroke(_ a:CGPoint,_ b:CGPoint) {
            board.mouseDown(with:mouse(.leftMouseDown,a))
            board.mouseDragged(with:mouse(.leftMouseDragged,b))
            board.mouseUp(with:mouse(.leftMouseUp,b))
        }
        let end = CGPoint(x:600,y:325)
        key(15)
        stroke(sample,end)
        precondition(doc.page.layers.count == 1 && doc.page.layers.first?.tool == .rectangle)
        key(8,.command);key(9,.command)
        precondition(doc.page.layers.count == 2 && doc.page.layers[0].id != doc.page.layers[1].id)
        clip.clearContents()
        precondition(!doc.canPasteLayers)
        key(0,.command);key(51)
        precondition(doc.page.layers.isEmpty)
        key(6,.command)
        precondition(doc.page.layers.count == 2)
        key(6,[.command,.shift])
        precondition(doc.page.layers.isEmpty)
        key(17)
        stroke(sample,end)
        let input = board.input!
        input.insertText("Привіт 👋\nТест",replacementRange:NSRange(location:0,length:0))
        let previous = doc.edits.past.count
        precondition(input.undoManager?.canUndo == true)
        input.undoManager?.undo()
        precondition(input.string.isEmpty && doc.edits.past.count == previous)
        input.undoManager?.redo()
        board.finish(true)
        precondition(doc.page.layers.last?.text == "Привіт 👋\nТест")
        let text = doc.page.layers.last!
        board.mouseDown(with:mouse(.leftMouseDown,text.center,click:2))
        precondition(board.input?.string == text.text)
        board.input?.string = "Other"
        board.finish(false)
        precondition(doc.page.layers.last == text)
        doc.undo();precondition(doc.page.layers.isEmpty)
        doc.redo();precondition(doc.page.layers.count == 1)
        doc.add(cg,at:.init(x:-12,y:-34))
        precondition(doc.page.crop.minY == -34 && doc.page.layers.first == text)
        doc.undo()
        precondition(doc.page.crop == cg.studioBounds)
        doc.redo()
        precondition(doc.canvas.render(doc.page) != nil)
        let other = StudioDocument(image:cg,name:"Other")
        precondition(other.page.layers.isEmpty && !other.dirty && doc.dirty)
        doc.choose(.pen)
        doc.choose(.eyedropper)
        doc.pick(sample)
        precondition(doc.tool == .pen && doc.style.color == 0x307acf)
        let lines = [100,170,240].map { StudioMarkerLine(box:.init(x:100,y:$0,width:408,height:40),words:[]) }
        let marked = StudioMarkerLine.strokes(lines,from:.init(x:301,y:265),to:.init(x:120,y:110),style:.initial(.marker))
        precondition(marked.count == 3 && marked.allSatisfy(\.valid))
        var state = other.page
        for direction in 0...3 {
            state.turns = direction;state.flipX = direction%2 == 1;state.frame.kind = .window
            let viewport = StudioViewport(bounds:board.bounds,page:state,zoom:2.2,pan:.init(x:24,y:-12))
            let anchor = CGPoint(x:312,y:285),before = viewport.source(anchor)
            let (scale,offset) = viewport.zoom(to:3.4,at:anchor)
            let after = StudioViewport(bounds:board.bounds,page:state,zoom:scale,pan:offset).source(anchor)
            precondition(hypot(before.x-after.x,before.y-after.y) < 0.001)
        }
        board.discard()
        view.contentView = nil
        view.close()
        print("StudioBoardTests passed: native mouse and key events, text undo, Unicode, layers, ruler, smart marker, eyedropper and zoom")
    }
}
