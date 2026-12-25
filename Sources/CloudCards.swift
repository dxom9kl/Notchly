import SwiftUI
import AppKit

extension CloudDesk {
    func offer(_ scene:StudioSnapshot) {
        stage { config,folder in
            let output = try scene.render()
            return try Self.draft(output,config,folder)
        }
    }
    func offer(_ output:StudioOutput) {
        stage { config,folder in try Self.draft(output,config,folder) }
    }
    nonisolated private static func draft(_ output:StudioOutput,_ options:CloudOptions,_ folder:URL) throws -> CloudDraft {
        let png = folder.appendingPathComponent("Ready.png")
        try Task.checkCancellation()
        try output.encode(.png,quality:1).write(to:png,options:.withoutOverwriting)
        guard let picture = StudioRaster.image(png,maxSide:870) else { throw CloudError.file }
        return CloudDraft(file:try .init(png,type:.png),preview:picture,dimensions:output.image.studioSize,settings:options,staging:folder)
    }
}

struct CloudReview:View {
    @ObservedObject var desk:CloudDesk
    let draft:CloudDraft
    static let size = CGSize(width:426,height:407)
    var body:some View {
        let config = draft.settings
        VStack(alignment:.leading,spacing:13) {
            HStack(spacing:10) {
                Image(systemName:config.host.symbol).font(.system(size:16,weight:.semibold)).foregroundStyle(.cyan)
                    .frame(width:34,height:34).background(.cyan.opacity(0.13),in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:2) {
                    Text(config.host.name).font(.system(size:16,weight:.semibold))
                    Text(draft.file.type.rawValue.uppercased()+"  ·  "+size+"  ·  "+draft.file.length)
                        .font(.system(size:11.5,weight:.medium)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action:desk.cancel) { Image(systemName:"xmark.circle.fill").font(.system(size:18)).foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help(tr("Скасувати","Cancel"))
            }
            Image(decorative:draft.preview,scale:1).resizable().scaledToFit()
                .frame(maxWidth:.infinity).frame(height:155)
                .background(Color.black.opacity(0.42),in:RoundedRectangle(cornerRadius:12))
                .clipShape(RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.white.opacity(0.1),lineWidth:0.7))
            VStack(alignment:.leading,spacing:6) {
                Text(draft.file.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(path).font(.system(size:11.5,weight:.medium)).foregroundStyle(.secondary).lineLimit(2)
                    .truncationMode(.middle).textSelection(.enabled).help(path)
                let publicLink = config.host == .imgbb || (config.host == .s3 && config.publicRead)
                Label(config.visibility,systemImage:publicLink ? "globe":"lock.shield")
                    .foregroundStyle(publicLink ? Color.orange:Color.mint).font(.system(size:11.5,weight:.medium)).lineLimit(2)
            }
            Divider()
            HStack {
                Button(tr("Скасувати","Cancel"),action:desk.cancel)
                Spacer()
                Button(action:desk.approve) {
                    Label(tr("Надіслати","Upload","Отправить"),systemImage:"icloud.and.arrow.up")
                }.buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }.font(.system(size:12.5,weight:.medium)).foregroundStyle(.white)
            .padding(.horizontal,20).frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(Color(red:0.10,green:0.103,blue:0.118),in:RoundedRectangle(cornerRadius:22))
            .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(.white.opacity(0.17),lineWidth:0.8))
            .environment(\.colorScheme,.dark)
    }
    private var size:String { "\(Int(draft.dimensions.width)) × \(Int(draft.dimensions.height))" }
    private var path:String {
        if draft.settings.host == .s3,let target = try? CloudS3(draft.settings,file:draft.file) {
            return target.upload.absoluteString.removingPercentEncoding ?? target.upload.absoluteString
        }
        return draft.settings.destination
    }
}

struct CloudStatus:View {
    @ObservedObject var desk:CloudDesk
    static let size = CGSize(width:358,height:69)
    private var icon:String {
        switch desk.phase {
        case .failed:"exclamationmark.triangle.fill"
        case .sent:"checkmark.circle.fill"
        default:"icloud.and.arrow.up"
        }
    }
    private var title:String {
        switch desk.phase {
        case .failed:tr("Не надіслано","Upload failed","Ошибка отправки")
        case .sent:tr("Посилання скопійовано","Link copied","Ссылка скопирована")
        case .preparing:tr("Підготовка","Preparing","Подготовка")
        default:desk.options.host.name
        }
    }
    private var tone:Color {
        switch desk.phase {
        case .failed:.orange
        case .sent:.mint
        default:.cyan
        }
    }
    var body:some View {
        HStack(spacing:11) {
            Image(systemName:icon).font(.system(size:18,weight:.semibold)).foregroundStyle(tone)
                .frame(width:34,height:34).background(tone.opacity(0.13),in:Circle())
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:13,weight:.semibold)).lineLimit(1)
                switch desk.phase {
                case .sending:
                    HStack {
                        ProgressView(value:desk.progress).controlSize(.small).tint(.cyan)
                        Text("\(Int(desk.progress*100))%").monospacedDigit()
                    }
                case .failed(let text):Text(text).lineLimit(2).help(text)
                case .sent(let url):Text(url.host ?? "").lineLimit(1)
                default:Text(desk.options.destination).lineLimit(1)
                }
            }.foregroundStyle(.white).frame(maxWidth:.infinity,alignment:.leading)
            if case .failed = desk.phase {
                if desk.draft != nil {
                    button("arrow.clockwise",tr("Повторити","Retry","Повторить"),desk.retry)
                }
                button("gearshape",tr("Налаштування","Settings")) { desk.cancel();desk.settings() }
            }
            button("xmark",desk.phase == .sending || desk.phase == .preparing ? tr("Скасувати надсилання","Cancel upload","Отменить отправку"):tr("Закрити","Close","Закрыть"),desk.cancel)
        }
        .font(.system(size:11,weight:.medium)).padding(.horizontal,15)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(.black.opacity(0.97),in:RoundedRectangle(cornerRadius:21))
        .overlay(RoundedRectangle(cornerRadius:21).strokeBorder(.white.opacity(0.13)))
        .environment(\.colorScheme,.dark)
    }
    private func button(_ icon:String,_ name:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:11,weight:.semibold)).foregroundStyle(.white)
                .frame(width:25,height:25).background(.white.opacity(0.11),in:Circle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
