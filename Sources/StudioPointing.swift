import AppKit

extension StudioBoardView {
    func position(_ event:NSEvent) -> CGPoint { convert(event.locationInWindow,from:nil) }
    private func pressure(_ event:NSEvent) -> CGFloat {
        if event.subtype == .tabletPoint { return max(0.05,min(1,CGFloat(event.pressure))) }
        return 1
    }
    override func mouseMoved(with event:NSEvent) {
        pointer = position(event)
        if let axis = measureKey { measure(axis) }
        else if doc.tool == .eyedropper { needsDisplay = true }
    }
    override func mouseExited(with event:NSEvent) { pointer = nil; range = nil;needsDisplay = true }
    func measure(_ axis:Int) {
        defer { needsDisplay = true }
        range = nil
        guard let pointer,let ends = StudioRuler.range(doc.prepared.image,through:viewport.source(pointer),vertical:axis == 1) else { return }
        var layer = StudioLayer(.ruler,.zero,style:doc.styles[.ruler] ?? .initial(.ruler))
        layer.points = [ends.0,ends.1]
        layer.updateBounds();range = layer
    }
    override func mouseDown(with event:NSEvent) {
        finish(true);focus()
        let point = position(event),area = viewport
        pointer = point
        let p = area.source(point)
        if space || event.buttonNumber == 2 {
            moving = (point,area.offset)
            NSCursor.closedHand.set();return
        }
        if let range {
            doc.mutate { $0.layers.append(range) }
            doc.select([range.id]);self.range = nil;measureKey = nil;return
        }
        let page = doc.page
        let flags = event.modifierFlags
        let hit = page.top(at:p,tolerance:3/area.scale)
        if event.clickCount == 2,let hit,hit.tool == .text {
            doc.select([hit.id]);write(hit,new:false);return
        }
        // With these tools a click alone draws nothing, so it can mean the picture.
        if event.clickCount == 2,doc.doubleCopies,hit == nil,doc.tool == .select || doc.tool.linear || [.rectangle,.oval,.redact,.spotlight].contains(doc.tool) {
            doc.command(.copy);return
        }
        if doc.tool == .eyedropper { doc.pick(p);return }
        let handle = doc.single.flatMap { StudioHandle.hit($0,p,zoom:area.scale) }
        let selecting = handle != nil || flags.contains(.command) ||
            (hit.map { doc.selection.contains($0.id) } == true && doc.tool != .pen && doc.tool != .marker)
        let tool = selecting ? StudioTool.select:doc.tool
        if tool == .crop || !area.image.contains(point) {
            if !doc.extend && tool == .crop && !area.image.insetBy(dx:-1,dy:-1).contains(point) { return }
            if tool != .crop && tool != .select && !doc.extend { doc.clear();return }
        }
        if tool == .text,let hit,hit.tool == .text {
            doc.select([hit.id]);write(hit,new:false);return
        }
        doc.end()
        let style = doc.styles[tool] ?? .initial(tool)
        gesture = StudioGesture(page:page,tool:tool,style:style,selected:doc.selection,at:p,
                                zoom:area.scale,shift:flags.contains(.shift),copy:flags.contains(.option),
                                stamp:doc.stamp,pressure:pressure(event),number:doc.countFrom)
        updateGesture(event)
    }
    override func otherMouseDown(with event:NSEvent) {
        if event.buttonNumber == 2 { mouseDown(with:event) }
    }
    override func otherMouseDragged(with event:NSEvent) { if moving != nil { mouseDragged(with:event) } }
    override func otherMouseUp(with event:NSEvent) { if moving != nil { mouseUp(with:event) } }
    override func mouseDragged(with event:NSEvent) {
        let pt = position(event)
        if let (start,offset) = moving {
            doc.pan = .init(x:offset.x+pt.x-start.x,y:offset.y+pt.y-start.y)
            return
        }
        updateGesture(event)
    }
    func updateGesture(_ event:NSEvent) {
        guard gesture != nil else { return }
        let point = position(event),flags = event.modifierFlags
        let p = viewport.source(point)
        let free = flags.contains(.option) || (doc.extend && doc.tool == .crop)
        let aspect = doc.aspect.map { doc.page.turns%2 == 1 ? 1/$0:$0 }
        working = gesture?.update(p,pressure:pressure(event),shift:flags.contains(.shift),free:free,aspect:aspect)
        if let gesture,gesture.mode == .create,doc.tool == .marker,doc.smartMarker,!doc.lines.isEmpty {
            let lines = StudioMarkerLine.strokes(doc.lines,from:gesture.start,to:p,style:doc.style)
            if !lines.isEmpty {
                var value = doc.page
                value.layers += lines
                working = value
            }
        }
        needsDisplay = true
    }
    override func mouseUp(with event:NSEvent) {
        if moving != nil {
            moving = nil
            doc.pan = viewport.offset
            window?.invalidateCursorRects(for:self)
            return
        }
        updateGesture(event)
        guard let drag = gesture,let next = working else { return }
        gesture = nil;working = nil;needsDisplay = true
        var output = drag.result(next)
        if drag.mode == .create,let layer = output.layers.last,layer.tool == .text,layer.text.isEmpty {
            doc.clear();write(layer,new:true);return
        }
        if doc.extend,drag.mode == .create,let box = output.layers.last?.box {
            let expanded = output.crop.union(box).integral
            if expanded.size.studioAllowed { output.crop = expanded }
        }
        doc.set(output)
        doc.selection = drag.selection.intersection(Set(doc.page.layers.map(\.id)))
        if drag.mode == .create,let latest = output.layers.last {
            if latest.tool == .number,doc.countFrom != nil { doc.countFrom = min(3999,latest.number+1) }
            if latest.tool == .marker || latest.tool == .pen { doc.clear() }
        }
        if drag.mode == .crop,drag.changed { doc.choose(.select);doc.resetView() }
    }
    override func rightMouseDown(with event:NSEvent) {
        let p = viewport.source(position(event))
        if doc.tool == .eyedropper { doc.pick(p,copy:true);return }
        if let hit = doc.page.top(at:p,tolerance:4/viewport.scale),!doc.selection.contains(hit.id) { doc.select([hit.id]) }
        let menu = NSMenu()
        func add(_ title:String,_ tag:Int) {
            let item = NSMenuItem(title:title,action:#selector(layerMenu(_:)),keyEquivalent:"")
            item.tag = tag;item.target = self;menu.addItem(item)
        }
        if !doc.selection.isEmpty {
            add(tr("Дублювати","Duplicate"),0)
            add(tr("Скопіювати шари","Copy layers","Скопировать слои"),1)
            add(tr("На передній план","Bring to front","На передний план"),2)
            add(tr("На задній план","Send to back","На задний план"),3)
            add(tr("Видалити","Delete"),4)
            menu.addItem(.separator())
        }
        if doc.canPasteLayers { add(tr("Вставити шари","Paste layers","Вставить слои"),5) }
        add(StudioAction.addImage.title,6)
        add(StudioAction.copy.title,7)
        add(StudioAction.save.title,8)
        NSMenu.popUpContextMenu(menu,with:event,for:self)
    }
    @objc private func layerMenu(_ item:NSMenuItem) {
        switch item.tag {
        case 0:doc.duplicate()
        case 1:doc.copyLayers()
        case 2:doc.order(true)
        case 3:doc.order(false)
        case 4:doc.delete()
        case 5:doc.pasteLayers()
        case 6:doc.command(.addImage)
        case 7:doc.command(.copy)
        default:doc.command(.save)
        }
    }

    override func scrollWheel(with event:NSEvent) {
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) {
            zoom(viewport.scale*exp(-event.scrollingDeltaY*0.016),at:position(event))
        } else {
            let factor:CGFloat = event.hasPreciseScrollingDeltas ? 1:16
            let offset = viewport.offset
            doc.pan = .init(x:offset.x+event.scrollingDeltaX*factor,y:offset.y+event.scrollingDeltaY*factor)
        }
    }
    override func magnify(with event:NSEvent) { zoom(viewport.scale*(1+event.magnification),at:position(event)) }
    override func smartMagnify(with event:NSEvent) {
        if doc.fit { zoom(max(1/doc.page.scale,viewport.scale*2),at:position(event)) }
        else { doc.resetView() }
    }
    func zoom(_ value:CGFloat,at point:CGPoint) {
        let (scale,offset) = viewport.zoom(to:value,at:point)
        doc.zoom = scale;doc.pan = offset;doc.fit = false
    }
    override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool {
        let location = viewport.source(convert(sender.draggingLocation,from:nil))
        let board = sender.draggingPasteboard
        if let urls = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!urls.isEmpty {
            for (i,url) in urls.prefix(8).enumerated() {
                doc.loadURL(url,CGPoint(x:location.x+CGFloat(18*i),y:location.y+CGFloat(18*i)))
            }
            return true
        }
        if let bytes = board.data(forType:.png) ?? board.data(forType:.tiff),let image = StudioRaster.image(bytes) {
            doc.add(image,at:location);return true
        }
        return false
    }
}
