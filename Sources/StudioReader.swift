import AppKit
import SwiftUI

extension StudioCenter {
    func cancelRead(_ id:UUID) {
        activeReadTokens[id] = nil
        activeReads.removeValue(forKey:id)?.cancel()
        if let doc = documents[id]?.doc,doc.cancel != nil { doc.cancel = nil;doc.busy = false }
    }

    func scan(_ editor:StudioEditorWindow,mode:StudioReadMode,markers:Bool = false,fast:Bool? = nil) {
        let doc = editor.doc,id = doc.id
        cancelRead(id)
        let stamp = doc.contentStamp
        let scene = StudioSnapshot(doc)
        let key = StudioReadKey(revision:stamp,fast:(fast ?? options.fast) && !markers,privateAreas:!markers)
        if fast == nil,let previous = editor.lastReading,previous.key == key {
            showReading(previous.value,editor:editor,scene:scene,mode:mode,markers:markers,stamp:stamp)
            return
        }
        editor.lastReading = nil
        let token = UUID()
        activeReadTokens[id] = token
        doc.busy = true
        doc.cancel = { [weak self] in self?.cancelRead(id) }
        activeReads[id] = Task { @MainActor [weak self,weak doc] in
            defer {
                if self?.activeReadTokens[id] == token {
                    self?.activeReads[id] = nil
                    self?.activeReadTokens[id] = nil
                    doc?.busy = false;doc?.cancel = nil
                }
            }
            do {
                let photo = try await Task.detached(priority:.userInitiated) { try scene.render() }.value
                try Task.checkCancellation()
                let result = try await StudioVision.scan(photo.image,privateAreas:key.privateAreas,fast:key.fast)
                guard !Task.isCancelled,let self,let doc,doc.contentStamp == stamp,
                      self.activeReadTokens[id] == token else { return }
                editor.lastReading = (key,result)
                self.showReading(result,editor:editor,scene:scene,mode:mode,markers:markers,stamp:stamp)
            } catch { if !Task.isCancelled { self?.report(error,to:doc) } }
        }
    }

    private func showReading(_ result:StudioReading,editor:StudioEditorWindow,scene:StudioSnapshot,
                             mode:StudioReadMode,markers:Bool,stamp:Int) {
        if markers {
            let doc = editor.doc
            doc.lines = result.markers(scene.page)
            if doc.lines.isEmpty { doc.note(tr("Тексту немає. Можна малювати вручну.","No text detected. Freehand drawing is available.","Текст не найден. Можно выделять вручную.")) }
        } else {
            present(result,scene:scene,mode:mode,editor:editor,stamp:stamp)
        }
    }

    func quickRead(_ image:CGImage,scale:CGFloat = 1,fast:Bool? = nil,target:String? = nil) {
        readerJob?.cancel()
        let token = UUID()
        readerToken = token
        busy = true
        let speed = fast ?? options.fast
        let preference = target == nil ? options.text:.window
        let scene = StudioSnapshot(page:.init(image.studioSize,scale:scale),source:.init(image:image),
                                   name:tr("Знімок","Screenshot"))
        if preference != .copy {
            let wait = HStack(spacing:12) {
                ProgressView().controlSize(.small)
                Text(tr("Розпізнавання…","Recognizing…","Распознавание…"))
                Spacer()
                Button(tr("Скасувати","Cancel")) { [weak self] in
                    self?.readerJob?.cancel();self?.reader?.orderOut(nil)
                }
            }.padding(20)
            reader?.orderOut(nil)
            reader = Self.window(title:"Notchly",preferred:.init(width:420,height:76),minimum:.init(width:320,height:70),content:wait)
            bring(reader)
        }
        readerJob = Task { @MainActor [weak self] in
            defer {
                if self?.readerToken == token { self?.busy = false;self?.readerToken = nil;self?.readerJob = nil }
            }
            do {
                let result = try await StudioVision.scan(image,privateAreas:preference != .copy,fast:speed)
                guard let self,!Task.isCancelled else { return }
                if preference != .copy {
                    guard reader?.isVisible == true else { return }
                    present(result,scene:scene,mode:target == nil ? .text:.translation,target:target)
                }
                if preference != .window,!result.combined.isEmpty { copyText(result.combined) }
                // Without the window nothing else says that it worked.
                if preference == .copy,!result.combined.isEmpty { wordsCopied(result.combined) }
                if preference == .copy && result.combined.isEmpty {
                    note(tr("Текст і коди не знайдено.","No text or codes found.","Текст и коды не найдены."))
                }
            } catch {
                guard !Task.isCancelled,self?.readerToken == token else { return }
                self?.reader?.orderOut(nil);self?.report(StudioFailure.input)
            }
        }
    }

    func present(_ reading:StudioReading,scene:StudioSnapshot,mode:StudioReadMode,
                 editor:StudioEditorWindow? = nil,stamp:Int = 0,target:String? = nil) {
        reader?.orderOut(nil)
        let requiresEditor = editor != nil
        let root = StudioReadingPanel(reading:reading,page:scene.page,online:options.online,
            copy:{ [weak self] text in self?.copyText(text) },
            apply:{ [weak self,weak editor] layers in
                guard let self,!layers.isEmpty else { return }
                if requiresEditor && (editor == nil || editor?.doc.contentStamp != stamp) {
                    self.reader?.orderOut(nil)
                    self.note(tr("Знімок змінився. Повтори розпізнавання.","Image changed. Recognize it again.","Снимок изменился. Повтори распознавание."))
                    return
                }
                let destination = editor ?? self.edit(scene)
                let doc = destination.doc
                doc.mutate { page in
                    if layers.contains(where:{ $0.translated == true }) { page.layers.removeAll { $0.translated == true } }
                    page.layers.append(contentsOf:layers)
                }
                doc.select(Set(layers.map(\.id)))
                self.reader?.orderOut(nil);self.bring(destination.window)
            },
            retry:{ [weak self,weak editor] quick in
                self?.reader?.orderOut(nil)
                if let editor { self?.scan(editor,mode:mode,fast:quick) }
                else if !requiresEditor { self?.quickRead(scene.source.image,scale:scene.page.scale,fast:quick,target:target) }
            },
            close:{ [weak self] in self?.reader?.close();self?.reader = nil },mode:mode,target:target ?? AppLanguage.current.rawValue)
        reader = Self.window(title:"Notchly  ·  "+tr("Текст і QR","Text and QR","Текст и QR"),
                             preferred:.init(width:590,height:500),minimum:.init(width:490,height:402),content:root)
        bring(reader)
    }
}
