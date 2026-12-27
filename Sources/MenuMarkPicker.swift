import SwiftUI

private func markAccent(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(red: 0.64, green: 0.84, blue: 1)
                    : Color(red: 0.10, green: 0.36, blue: 0.65)
}

/// Shared by the quick menu and Settings. The same value is persisted as for custom SF Symbols.
struct AwakeMarkPicker: View {
    @Binding var symbol: String?
    var active = true
    var remainingFraction: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered: AwakeMark?

    @ViewBuilder private func plate(selected: Bool, hot: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let accent = Color.awakeBlue(scheme)
        let dark = scheme == .dark
        ZStack {
            Color.clear.awakeTile(in: shape)
            if selected {
                shape.fill(LinearGradient(colors: [accent.opacity(dark ? 0.18 : 0.12), accent.opacity(0.045)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            shape.fill(Color.primary.opacity(hot ? 0.06 : 0))
            shape.strokeBorder(selected ? accent.opacity(0.74) : Color.primary.opacity(contrast == .increased ? 0.38 : 0.1),
                               lineWidth: selected ? 1.4 : 0.7)
        }
    }

    var body: some View {
        let state = AwakeMark.State(active: active, remainingFraction: remainingFraction)
        HStack(spacing: 5) {
            ForEach(AwakeMark.allCases, id: \.self) { mark in
                let selected = mark.rawValue == symbol
                Button {
                    symbol = mark.rawValue
                } label: {
                    Image(nsImage: mark.preview(state))
                        .renderingMode(.template)
                        .foregroundStyle(selected ? Color.awakeBlue(scheme) : Color.primary.opacity(0.91))
                        .scaleEffect(hovered == mark && !reduced ? 1.09 : 1)
                        .frame(minWidth: 32, maxWidth: .infinity)
                        .frame(height: 36)
                        .background { plate(selected: selected, hot: hovered == mark).allowsHitTesting(false) }
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hovered = mark }
                    else if hovered == mark { hovered = nil }
                }
                .help(mark.title)
                .accessibilityLabel(mark.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: hovered)
        .animation(reduced ? nil : .easeOut(duration: 0.18), value: symbol)
    }
}

struct MenuMarkPicker:View {
    @Binding var options:PanelOptions.MenuBar
    @Environment(\.colorScheme) private var scheme
    @State private var editing = false
    @State private var draft = ""
    private var custom:Bool {
        options.symbol.map { AwakeMark(rawValue: $0) == nil && !MenuBarFace.marks.contains($0) } ?? false
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            AwakeMarkPicker(symbol: Binding(get: { options.symbol }, set: {
                options.symbol = $0
                editing = false
            }), remainingFraction: 0.65)
            .frame(maxWidth: 336)
            HStack(spacing:6) {
                mark(nil)
                ForEach(MenuBarFace.marks,id:\.self) { name in mark(name) }
                Button {
                    editing.toggle()
                    draft = options.symbol.flatMap { AwakeMark(rawValue: $0) == nil ? $0 : nil } ?? ""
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
                        Image(systemName:"questionmark.circle").foregroundStyle(.secondary)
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
                .background((selected ? markAccent(scheme):Color.primary).opacity(selected ? 0.13:0.04),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(markAccent(scheme).opacity(selected ? 0.74:0)))
        }.buttonStyle(.plain).help(name ?? "Notchly")
            .accessibilityLabel(name ?? "Notchly")
            .accessibilityAddTraits(selected ? .isSelected:[])
    }
}
