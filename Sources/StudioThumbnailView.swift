import AppKit
import SwiftUI

struct StudioThumbnailView:View {
    @ObservedObject var item:StudioThumbnail
    @State var hovered = false
    @Environment(\.accessibilityReduceMotion) private var quiet
    var body:some View {
        ZStack(alignment:.bottom) {
            RoundedRectangle(cornerRadius:17).fill(.black.opacity(0.92))
            Image(decorative:item.output.image,scale:1)
                .resizable().interpolation(.high).aspectRatio(contentMode:item.fit ? .fit:.fill)
                .frame(width:item.size.width-8,height:item.size.height-8)
                .clipped().clipShape(.rect(cornerRadius:13)).padding(4)
            if item.busy { ProgressView().controlSize(.small).padding().frame(maxHeight:.infinity) }
            if hovered {
                VStack(spacing:3) {
                    HStack {
                        button("xmark",tr("Закрити","Close"),item.dismiss)
                        Spacer()
                        Menu { actions } label:{ Image(systemName:"ellipsis").frame(width:22,height:22) }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden)
                            .frame(width:24,height:24).background(.black.opacity(0.74),in:Circle())
                            .help(tr("Дії","Actions","Действия"))
                    }
                    Spacer(minLength:0)
                    if item.size.height >= 83 {
                        HStack(spacing:6) {
                            button("pencil",tr("Редагувати","Edit","Изменить"),item.edit)
                            button(item.copied ? "checkmark":"doc.on.doc",tr("Скопіювати","Copy"),item.copy)
                            button("pin",tr("Закріпити","Pin"),item.pin)
                            if item.size.width >= 160 { button("square.and.arrow.up",tr("Поділитися","Share"),item.share) }
                        }.padding(3).background(.black.opacity(0.71),in:Capsule())
                    }
                }.padding(9).transition(.opacity)
            } else {
                Text("\(item.output.image.width) × \(item.output.image.height)")
                    .monospacedDigit().font(.system(size:10,weight:.medium))
                    .padding(.vertical,4).padding(.horizontal,8).background(.black.opacity(0.63),in:Capsule()).padding(.bottom,9)
            }
        }
        .frame(width:item.size.width,height:item.size.height)
        .overlay(RoundedRectangle(cornerRadius:17).strokeBorder(.white.opacity(0.30),lineWidth:0.8))
        .font(.system(size:11.5,weight:.semibold)).foregroundStyle(.white).contentShape(Rectangle())
        .onHover { value in
            withAnimation(quiet ? nil:.easeOut(duration:0.12)) { hovered = value }
            item.hover(value)
        }
        .onTapGesture { item.edit() }.onDrag { item.drag }
        .contextMenu { actions }
    }

    private func button(_ icon:String,_ label:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:icon).frame(width:24,height:24).background(.black.opacity(0.66),in:Circle()).contentShape(Circle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
    @ViewBuilder private var actions:some View {
        Button(StudioAction.copy.title,action:item.copy)
        Button(StudioAction.save.title) { item.save(ask:false) }
        Button(tr("Зберегти як…","Save as…")) { item.save(ask:true) }
        Button(tr("Редагувати","Edit","Изменить"),action:item.edit)
        Button(StudioAction.pin.title,action:item.pin)
        Button(StudioCommand.recognition.title,action:item.read)
        Button("Quick Look",action:item.quickLook)
        if let file = item.file {
            Button(tr("Показати у Finder","Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            Menu(tr("Відкрити в","Open with","Открыть в")) {
                ForEach(Array(NSWorkspace.shared.urlsForApplications(toOpen:file).prefix(12)),id:\.self) { url in
                    Button(url.deletingPathExtension().lastPathComponent) { item.openWith(url) }
                }
            }
        }
        Divider()
        Button(tr("Ліворуч на 90°","Rotate left","Повернуть влево")) { item.change(-1) }
        Button(tr("Праворуч на 90°","Rotate right","Повернуть вправо")) { item.change(1) }
        Button(tr("Віддзеркалити горизонтально","Flip horizontally","Отразить по горизонтали")) { item.change(flipX:true) }
        Button(tr("Віддзеркалити вертикально","Flip vertically","Отразить по вертикали")) { item.change(flipY:true) }
        Divider()
        if let cloud = item.center?.cloud,cloud.active {
            Button(StudioAction.upload.title) { cloud.offer(item.output) }
        }
        Button(StudioAction.share.title,action:item.share)
        if item.file != nil { Button(tr("До Смітника","Move to Trash"),role:.destructive,action:item.trash) }
        Button(tr("Закрити","Close"),action:item.dismiss)
    }
}
