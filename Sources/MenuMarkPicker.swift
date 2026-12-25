import SwiftUI

struct MenuMarkPicker:View {
    @Binding var options:PanelOptions.MenuBar
    @State private var editing = false
    @State private var draft = ""
    private var custom:Bool { options.symbol.map { !MenuBarFace.marks.contains($0) } ?? false }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                mark(nil)
                ForEach(MenuBarFace.marks,id:\.self) { name in mark(name) }
                Button {
                    editing.toggle()
                    draft = options.symbol ?? ""
                } label: {
                    Image(systemName:"ellipsis").frame(width:32,height:32)
                        .background(.primary.opacity(custom || editing ? 0.17:0.04),in:RoundedRectangle(cornerRadius:8))
                }.buttonStyle(.plain).help(tr("Власний символ","Custom symbol","Свой символ"))
            }
            if editing || custom {
                HStack(spacing:10) {
                    Text("SF Symbol").font(.callout)
                    TextField("camera.viewfinder",text:$draft).textFieldStyle(.roundedBorder)
                        .onSubmit { apply() }
                    if let image = MenuBarFace.mark(draft) {
                        Image(nsImage:image).renderingMode(.template).frame(width:26)
                    } else {
                        Image(systemName:"questionmark.circle").foregroundStyle(.orange)
                            .help(tr("Такого символу немає","Symbol not found","Символ не найден"))
                    }
                    Button(tr("Застосувати","Apply")) { apply() }.disabled(MenuBarFace.mark(draft) == nil)
                }.onAppear { if custom { draft = options.symbol ?? "" } }
            }
        }.padding(.vertical,10)
    }
    private func apply() {
        guard MenuBarFace.mark(draft) != nil else { return }
        options.symbol = draft
        editing = false
    }
    private func mark(_ name:String?) -> some View {
        let selected = name == options.symbol
        return Button {
            options.symbol = name
            editing = false
        } label:{
            Group {
                if let symbol = MenuBarFace.mark(name) { Image(nsImage:symbol).renderingMode(.template) }
                else { NotchlyMark(side:21) }
            }.frame(width:32,height:32)
                .background((selected ? Color.accentColor:Color.primary).opacity(selected ? 0.22:0.04),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(.tint.opacity(selected ? 0.9:0)))
        }.buttonStyle(.plain).help(name ?? "Notchly")
            .accessibilityLabel(name ?? "Notchly")
            .accessibilityAddTraits(selected ? .isSelected:[])
    }
}
