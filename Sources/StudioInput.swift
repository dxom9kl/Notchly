import AppKit

final class StudioTextView:NSTextView {
    var end:(Bool)->Void = { _ in }
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 53 { end(false);return }
        if [36,76].contains(event.keyCode),event.modifierFlags.contains(.command) { end(true);return }
        super.keyDown(with:event)
    }
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { end(true) }
        return result
    }
}

extension StudioBoardView {
    func write(_ item:StudioLayer,new:Bool) {
        guard !item.locked,!item.hidden,item.tool == .text else { return }
        finish(true)
        insertText = new
        writing = item
        let text = StudioTextView(frame:.zero)
        input = text
        text.isRichText = false
        text.isEditable = true
        text.isSelectable = true
        text.allowsUndo = true
        text.drawsBackground = true
        text.backgroundColor = NSColor(white:0.08,alpha:0.94)
        text.textColor = .white
        text.insertionPointColor = .white
        text.textContainerInset = NSSize(width:5,height:5)
        text.wantsLayer = true
        text.layer?.borderWidth = 1.4
        text.layer?.borderColor = NSColor.systemBlue.cgColor
        text.layer?.cornerRadius = 6
        text.textContainer?.widthTracksTextView = true
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.string = item.text
        text.end = { [weak self] save in self?.finish(save) }
        align(text,item)
        addSubview(text)
        window?.makeFirstResponder(text)
        text.selectAll(nil)
        needsDisplay = true
    }
    func align(_ text:StudioTextView,_ item:StudioLayer) {
        let frame = viewport.frame(item.box)
        let top = max(1,min(frame.minY,bounds.height-55))
        let size = min(76,max(13,item.style.fontSize*viewport.scale))
        text.font = NSFont(name:item.style.font,size:size) ?? .systemFont(ofSize:size,weight:item.style.bold ? .bold:.regular)
        let width = min(max(10,bounds.width-10),max(185,frame.width+18))
        let x = max(0,min(frame.minX,bounds.width-width-4))
        text.minSize = NSSize(width:width,height:min(max(45,frame.height),bounds.height-top))
        text.maxSize = NSSize(width:width,height:max(50,bounds.height-top))
        text.frame = CGRect(x:x,y:top,width:width,height:max(45,min(frame.height+12,bounds.height-top)))
    }
    func finish(_ commit:Bool) {
        guard let text = input,var layer = writing else { return }
        let content = text.string
        text.end = { _ in }
        input = nil;writing = nil
        text.removeFromSuperview()
        needsDisplay = true
        guard commit else { return }
        if content.isEmpty {
            if !insertText { doc.mutate { $0.layers.removeAll { $0.id == layer.id } } }
            return
        }
        guard content.utf8.count <= 100000 else { doc.note(tr("Текст задовгий.","Text is too long.","Слишком длинный текст."));return }
        layer.text = content
        let style = layer.style
        let font = NSFont(name:style.font,size:style.fontSize) ?? NSFont.systemFont(ofSize:style.fontSize,weight:style.bold ? .bold:.regular)
        let pad:CGFloat = style.textFill ? 16:0
        let rect = (content as NSString).boundingRect(with:.init(width:max(1,layer.box.width-pad),height:50000),
                                                      options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:font])
        layer.box.size.height = max(layer.box.height,ceil(rect.height)+pad+4)
        let added = insertText
        doc.mutate { page in
            if added { page.layers.append(layer) }
            else if let i = page.layers.firstIndex(where:{ $0.id == layer.id }) { page.layers[i] = layer }
            if self.doc.extend { page.crop = page.crop.union(layer.box).integral }
        }
        doc.tool = .select
        doc.selection = [layer.id]
    }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if window?.firstResponder === self,handleKey(event) { return true }
        return super.performKeyEquivalent(with:event)
    }
    override func keyDown(with event:NSEvent) {
        if !handleKey(event) { super.keyDown(with:event) }
    }
    override func keyUp(with event:NSEvent) {
        if event.keyCode == 49 { space = false;window?.invalidateCursorRects(for:self) }
        if [18,19].contains(event.keyCode) { measureKey = nil;range = nil;needsDisplay = true }
        if (123...126).contains(event.keyCode) { doc.end() }
    }
    override func resignFirstResponder() -> Bool {
        space = false;moving = nil;measureKey = nil;range = nil
        return super.resignFirstResponder()
    }
    private func handleKey(_ event:NSEvent) -> Bool {
        let flags = event.modifierFlags,shift = flags.contains(.shift)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags.contains(.command) {
            if event.keyCode == doc.undoKey {
                if shift { doc.redo() } else { doc.undo() }
                return true
            }
            switch event.keyCode {
            case 1: doc.command(shift ? .project:.save)
            case 8:
                if !shift && !doc.selection.isEmpty { doc.copyLayers() }
                else { doc.command(.copy) }
            case 7: doc.copyLayers();doc.delete()
            case 9:
                if !shift && doc.canPasteLayers { doc.pasteLayers() }
                else { doc.command(.paste) }
            case 0:doc.selectAll()
            case 2:doc.duplicate()
            case 31:doc.command(.open)
            case 13:doc.command(.close)
            case 35:doc.command(.pin)
            case 29:doc.resetView()
            case 18:zoom(1/doc.page.scale,at:CGPoint(x:bounds.midX,y:bounds.midY))
            case 24,27:
                zoom(viewport.scale*(event.keyCode == 24 ? 1.25:0.8),at:CGPoint(x:bounds.midX,y:bounds.midY))
            case 15:doc.rotate(shift ? -1:1)
            case 36,76:doc.command(.copy)
            default:return false
            }
            return true
        }
        if flags.contains(.control) || flags.contains(.option) { return false }
        let step:CGFloat = shift ? 10:1
        switch event.keyCode {
        case 53:
            if gesture != nil { gesture = nil;working = nil;needsDisplay = true }
            else if !doc.selection.isEmpty { doc.clear() }
            else if doc.tool != .select { doc.choose(.select) }
            else { doc.command(.close) }
        case 49: space = true;window?.invalidateCursorRects(for:self)
        case 51,117:doc.delete()
        case 123:doc.move(-step,0)
        case 124:doc.move(step,0)
        case 125:doc.move(0,step)
        case 126:doc.move(0,-step)
        case 18,19:
            measureKey = event.keyCode == 18 ? 1:2
            measure(measureKey ?? 1)
        case 36,76:
            if let selected = doc.single,selected.tool == .text { write(selected,new:false) }
            else { doc.command(.copy) }
        default:
            let latin:[UInt16:String] = [0:"a",1:"s",2:"d",3:"f",4:"h",5:"g",6:"z",7:"x",8:"c",9:"v",11:"b",
                                         12:"q",13:"w",14:"e",15:"r",16:"y",17:"t",31:"o",32:"u",34:"i",35:"p",
                                         37:"l",38:"j",40:"k",45:"n",46:"m"]
            guard let tool = doc.tools.first(where:{ (doc.keys[$0] ?? $0.key) == (latin[event.keyCode] ?? key) }) else { return false }
            doc.choose(tool)
        }
        return true
    }
}
