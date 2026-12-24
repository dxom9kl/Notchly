import SwiftUI
import AppKit

struct FilmButton:View {
    let icon:String
    let label:String
    var selected = false
    var tone:Color = .primary
    var width:CGFloat = 28
    var height:CGFloat = 25
    var filled = false
    var pressed:()->Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.studioSkin) private var skin
    var body:some View {
        Button(action:pressed) {
            Image(systemName:icon)
                .font(.system(size:12.5,weight:.semibold)).foregroundStyle(selected ? StudioInk.on(skin.accent):tone)
                .frame(width:width,height:height)
                .background(selected ? StudioInk.rgb(skin.accent):Color.primary.opacity(hovered ? 0.16:filled ? 0.089:0),
                            in:RoundedRectangle(cornerRadius:6,style:.continuous))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label).opacity(enabled ? 1:0.38)
        .onHover { hovered = $0 }
    }
}

struct FilmEditor:View {
    @ObservedObject var doc:FilmDocument
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        let skin = doc.delivery.center.options.skin
        VStack(spacing:0) {
            FilmHeader(doc:doc).disabled(doc.busy)
            Divider()
            HStack(spacing:0) {
                FilmStage(doc:doc,transport:doc.transport)
                if let pane = doc.pane {
                    Divider()
                    FilmInspector(doc:doc,pane:pane)
                        .frame(width:264)
                        .background(StudioInk.rgb(skin.panel))
                        .transition(.move(edge:.trailing).combined(with:.opacity))
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .clipped()
                .animation(reduce ? nil:.snappy(duration:0.25,extraBounce:0.01),value:doc.pane == nil)
            Divider()
            VStack(spacing:3) {
                FilmRuler(doc:doc,player:doc.transport)
                FilmTracks(doc:doc).padding(.horizontal,-3)
                FilmFooter(doc:doc,player:doc.transport,cloud:doc.delivery.center.cloud).padding(.top,3)
            }.padding(.horizontal,17).padding(.top,8).padding(.bottom,13).disabled(doc.busy)
                .background(StudioInk.rgb(skin.canvas))
                .foregroundStyle(StudioInk.on(skin.canvas))
                .environment(\.colorScheme,StudioInk.scheme(skin.canvas))
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .foregroundStyle(StudioInk.on(skin.panel))
            .font(.system(size:12.5,weight:.medium))
            .background(StudioInk.rgb(skin.panel))
            .environment(\.studioSkin,skin)
            .environment(\.colorScheme,StudioInk.scheme(skin.panel))
            .tint(StudioInk.rgb(skin.accent))
    }
}

private struct FilmHeader:View {
    @ObservedObject var doc:FilmDocument
    var body:some View {
        HStack(spacing:5) {
            HStack(spacing:6) {
                Image(systemName:doc.source.isGIF ? "photo.on.rectangle.angled":"film").foregroundStyle(.secondary)
                Text(doc.filename).lineLimit(1).truncationMode(.middle).font(.system(size:12.7,weight:.semibold))
                if doc.dirty { Circle().fill(.primary.opacity(0.4)).frame(width:5,height:5) }
            }.frame(minWidth:68,maxWidth:248,alignment:.leading)
                .help(doc.source.url.path)
            Spacer(minLength:0)
            HStack(spacing:2) {
                FilmButton(icon:"arrow.uturn.backward",label:tr("Скасувати правку","Undo","Отменить")) {
                    doc.undo()
                }.disabled(!doc.history.canUndo)
                FilmButton(icon:"arrow.uturn.forward",label:tr("Повторити","Redo","Повторить")) {
                    doc.undo(true)
                }.disabled(!doc.history.canRedo)
            }
            Divider().frame(height:15)
            HStack(spacing:2) {
                FilmButton(icon:"crop",label:tr("Обрізати","Crop"),selected:doc.cropping) { doc.cropMode(!doc.cropping) }
                ForEach([FilmEffect.cut,.rate,.hold,.zoom,.title,.mask,.caption]) { item in
                    FilmButton(icon:item.symbol,label:item.title,selected:doc.focus?.effect == item && doc.pane == .clip) { doc.add(item) }
                }
            }
            Divider().frame(height:15)
            HStack(spacing:1) {
                ForEach([FilmPane.look,.pointer,.camera,.audio,.captions]) { item in
                    FilmButton(icon:item.icon,label:item.title,selected:doc.pane == item) { doc.choose(item) }
                }
                FilmButton(icon:"sidebar.right",label:FilmPane.clip.title,selected:doc.pane == .clip) { doc.choose(.clip) }
            }
        }.padding(.leading,80).padding(.trailing,12).frame(height:39)
    }
}

private struct FilmRuler:View {
    @ObservedObject var doc:FilmDocument
    @ObservedObject var player:FilmTransport
    var body:some View {
        HStack(spacing:6) {
            Text(FilmSession.clock(player.time,precise:true)).fontWeight(.semibold)
            Text("/ "+FilmSession.clock(doc.duration,precise:true)).foregroundStyle(.secondary)
            Spacer(minLength:8)
            Text(FilmSession.clock(player.offset,precise:true)+" / "+FilmSession.clock(player.timeline.duration,precise:true))
                .foregroundStyle(.secondary)
                .help(tr("Час після монтажу","Time after edits","Время после монтажа"))
            Divider().frame(height:12)
            if doc.source.sounds>0 {
                FilmButton(icon:"waveform",label:tr("Хвиля","Waveform","Волна"),selected:doc.showWave,width:23,height:21) {
                    doc.showWave.toggle()
                }
            }
            FilmButton(icon:"minus.magnifyingglass",label:tr("Зменшити","Zoom out","Уменьшить"),width:19,height:21) {
                doc.scale = max(1,doc.scale/1.5)
            }
            Slider(value:$doc.scale,in:1...10).controlSize(.mini).frame(width:70)
            FilmButton(icon:"plus.magnifyingglass",label:tr("Збільшити","Zoom in","Увеличить"),width:19,height:21) {
                doc.scale = min(10,doc.scale*1.5)
            }
            FilmButton(icon:"arrow.left.and.right.square",label:tr("Умістити","Fit","Вписать"),width:19,height:21) {
                doc.scale = 1
            }
        }.font(.system(size:11.5,weight:.medium)).monospacedDigit().frame(height:22)
            .overlay {
                HStack(spacing:1) {
                    FilmButton(icon:"backward.end.fill",label:tr("Попередня правка","Previous edit","Предыдущая правка")) { player.jump(forward:false) }
                    FilmButton(icon:"backward.frame.fill",label:tr("Попередній кадр","Previous frame","Предыдущий кадр")) { player.advance(-doc.snap) }
                    FilmButton(icon:"forward.frame.fill",label:tr("Наступний кадр","Next frame","Следующий кадр")) { player.advance(doc.snap) }
                    FilmButton(icon:"forward.end.fill",label:tr("Наступна правка","Next edit","Следующая правка")) { player.jump(forward:true) }
                }.foregroundStyle(.primary.opacity(0.75))
            }
    }
}

private struct FilmFooter:View {
    @ObservedObject var doc:FilmDocument
    @ObservedObject var player:FilmTransport
    @ObservedObject var cloud:CloudDesk
    @Environment(\.studioSkin) private var skin
    var body:some View {
        ViewThatFits(in:.horizontal) {
            content(wide:true).fixedSize(horizontal:true,vertical:false).frame(maxWidth:.infinity)
            content(wide:false)
        }
    }
    private func content(wide:Bool) -> some View {
        HStack(spacing:wide ? 11:7) {
            FilmButton(icon:player.playing ? "pause.fill":"play.fill",label:player.playing ? tr("Пауза","Pause","Пауза"):tr("Відтворити","Play"),
                       selected:true,width:42,height:32) {
                if doc.cropping { doc.cropMode(false) }
                player.toggle()
            }
            FilmButton(icon:player.muted || doc.source.sounds == 0 ? "speaker.slash.fill":"speaker.wave.2.fill",
                       label:tr("Звук","Audio","Звук"),width:38,height:32,filled:true) { player.mute() }
                .disabled(doc.source.sounds == 0)
            HStack(spacing:1) {
                forFormat(.mp4)
                forFormat(.gif)
            }.padding(3).background(.primary.opacity(0.088),in:RoundedRectangle(cornerRadius:8))
            if wide { Text(estimated).font(.system(size:11.4,weight:.medium)).foregroundStyle(.secondary) }
            dimensions(wide)
            quality
            Spacer(minLength:wide ? 26:4)
            HStack(spacing:0) {
                action(tr("Зберегти","Save"),"externaldrive",wide) { doc.render(.save) }
                Divider().frame(height:16)
                Menu {
                    Button(tr("Зберегти як…","Save as…")) { doc.render(.saveAs) }
                    Button(tr("Зберегти проєкт…","Save project…","Сохранить проект…")) { doc.projectCopy() }
                    Button(tr("Зберегти субтитри…","Export SRT…","Сохранить SRT…")) { doc.captionsFile() }
                        .disabled(!doc.edit.blocks.contains { $0.effect == .caption })
                } label:{ Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold)) }
                    .menuIndicator(.hidden).menuStyle(.borderlessButton).frame(width:24)
            }.background(.primary.opacity(0.105),in:RoundedRectangle(cornerRadius:7))
            if cloud.canSendMovies {
                action(tr("Надіслати","Upload","Отправить"),"icloud.and.arrow.up",wide) { doc.upload() }
                    .background(.primary.opacity(0.1),in:RoundedRectangle(cornerRadius:7))
            }
            action(tr("Поділитися","Share","Поделиться"),"square.and.arrow.up",wide && !cloud.canSendMovies) { doc.render(.share) }
                .background(.primary.opacity(0.1),in:RoundedRectangle(cornerRadius:7))
            FilmButton(icon:"folder",label:tr("Показати у Finder","Show in Finder"),width:36,height:32,filled:true) { doc.reveal() }
            action(tr("Скопіювати","Copy"),"doc.on.doc",true) { doc.render(.copy) }
                .background(.primary.opacity(0.1),in:RoundedRectangle(cornerRadius:7))
        }.font(.system(size:12,weight:.semibold)).lineLimit(1).frame(height:33)
    }
    private func action(_ label:String,_ icon:String,_ title:Bool,_ onClick:@escaping ()->Void) -> some View {
        Button(action:onClick) {
            HStack(spacing:7) {
                Image(systemName:icon)
                if title { Text(label) }
            }.padding(.horizontal,title ? 13:11).frame(height:32).contentShape(Rectangle())
        }.buttonStyle(.plain).help(label)
    }
    private func forFormat(_ item:FilmContainer) -> some View {
        Button { doc.configure { $0.format = item } } label:{
            Text(item.rawValue.uppercased()).font(.system(size:11.5,weight:.semibold)).frame(width:47,height:26)
                .foregroundStyle(doc.profile.format == item ? StudioInk.on(skin.accent):Color.primary)
                .background(doc.profile.format == item ? StudioInk.rgb(skin.accent):Color.clear,in:RoundedRectangle(cornerRadius:5))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var estimated:String {
        let p = doc.profile
        let s = doc.size
        let bytes = player.timeline.duration*Double(p.bitRate(s))/8/1_000_000
        if p.format == .gif { return tr("Цикл","Loop","Зациклено") }
        return String(format:"≈ %.1f MB",bytes)+"  ·  "+doc.source.rateLabel(p.cadence)
    }
    private func dimensions(_ wide:Bool) -> some View {
        Menu {
            Picker("",selection:doc.encoding(\.longSide)) {
                let full = doc.profile.output(doc.source.size,doc.edit,preview:Int.max)
                Text("\(Int(full.width)) × \(Int(full.height)) · "+tr("Оригінал","Original","Исходный")).tag(0)
                ForEach(doc.sides,id:\.self) { limit in
                    let out = doc.profile.output(doc.source.size,doc.edit,preview:limit)
                    Text("\(Int(out.width)) × \(Int(out.height))").tag(limit)
                }
            }.labelsHidden()
        } label:{ Text("\(Int(doc.size.width)) × \(Int(doc.size.height))") }
        .menuStyle(.borderlessButton).fixedSize().font(.system(size:11.6,weight:.medium))
    }
    @ViewBuilder private var quality:some View {
        if doc.profile.format == .gif {
            Menu {
                Picker("",selection:doc.encoding(\.gifFPS)) {
                    ForEach([10,15,20,25,30],id:\.self) { fps in Text("\(fps) fps").tag(fps) }
                }.labelsHidden()
            } label:{ Text("\(doc.profile.gifFPS) fps") }.menuStyle(.borderlessButton).fixedSize()
        } else {
            Menu {
                Picker("",selection:doc.encoding(\.quality)) {
                    ForEach(FilmQuality.allCases,id:\.self) { level in Text(name(level)).tag(level) }
                }.labelsHidden()
                Divider()
                Picker("",selection:doc.encoding(\.fps)) {
                    ForEach(Array(Set(FilmSession.rates+[doc.source.suggestedRate])).sorted(),id:\.self) { n in Text(doc.source.rateLabel(n)).tag(n) }
                }.labelsHidden()
            } label:{ Text(name(doc.profile.quality)) }.menuStyle(.borderlessButton).fixedSize()
        }
    }
    private func name(_ level:FilmQuality) -> String {
        switch level {
        case .compact:tr("Менше","Smaller","Компактно")
        case .balanced:tr("Баланс","Balanced","Баланс")
        case .high:tr("Висока","High","Высокое")
        }
    }
}
