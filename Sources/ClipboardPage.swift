import AppKit
import SwiftUI

struct ClipboardPage: View {
    @ObservedObject var clipboard: Clipboard
    let keys: KeyPilot
    @State private var copied: UUID?

    var body: some View {
        VStack(spacing: 8) {
            PageHeader(symbol: SectionID.clipboard.glyph, title: SectionID.clipboard.title) {
                if clipboard.clips.contains(where: { !$0.pinned }) {
                    Button(action: clipboard.clear) { Image(systemName: "trash").font(.system(size: 11.5, weight: .medium)) }
                        .buttonStyle(SoftAction()).foregroundStyle(.white.opacity(0.7))
                        .help(tr("Очистити історію. Закріплене залишиться.", "Clear the history. Pinned cards stay."))
                        .accessibilityLabel(tr("Очистити історію", "Clear history")).keySpot("clip.clear", round: 6, act: clipboard.clear).padding(.trailing, 4)
                }
                if clipboard.recording {
                    Button { clipboard.pause(!clipboard.paused) } label: {
                        Image(systemName:clipboard.paused ? "play.fill":"pause.fill").foregroundStyle(clipboard.paused ? Color.orange:Color.white)
                    }.buttonStyle(.plain).help(clipboard.paused ? tr("Продовжити","Resume","Продолжить"):tr("Пауза","Pause"))
                }
                Text(clipboard.paused ? tr("Пауза","Paused","Пауза"):tr("Запам’ятовувати", "Keep history")).foregroundStyle(.white.opacity(0.6))
                    .contentShape(Rectangle()).onTapGesture { clipboard.setRecording(!clipboard.recording) }.accessibilityHidden(true)
                Toggle(tr("Запам’ятовувати скопійоване", "Keep clipboard history"),
                       isOn: Binding(get: { clipboard.recording }, set: clipboard.setRecording))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini).keySpot("clip.record", round: 9) { clipboard.setRecording(!clipboard.recording) }
            }
            if clipboard.clips.isEmpty { empty } else {
                KeyScroll(keys: keys, grid: KeyGrid(ids: clipboard.clips.map { "clip:\($0.id)" }, columns: max(1, clipboard.clips.count)), axis: .horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(clipboard.clips) { clip in
                            ClipCard(clipboard: clipboard, clip: clip, copied: $copied)
                                .keySpot("clip:\(clip.id)", round: 13, mark: clip.picture == nil ? { clipboard.togglePin(clip) } : nil, drop: { clipboard.remove(clip) }) {
                                    if clipboard.copy(clip) { copied = clip.id }
                                }.id("clip:\(clip.id)")
                        }
                    }
                }
            }
        }
        .frame(width: 466, height: SectionID.clipboard.contentHeight, alignment: .top)
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { copied = nil }
        }
    }

    private var empty: some View {
        VStack(spacing: 7) {
            Image(systemName: "list.clipboard").font(.system(size: 24)).foregroundStyle(obLilac)
            Text(clipboard.recording ? tr("Скопіюй щось, і воно з’явиться тут", "Copy something and it appears here")
                 : tr("Notchly може пам’ятати, що ти копіюєш", "Notchly can remember what you copy")).font(.system(size: 14, weight: .semibold))
            Text(clipboard.denied
                 ? tr("Дозволь Notchly доступ до буфера обміну в Системних параметрах і ввімкни знову.",
                      "Allow Notchly to use the clipboard in System Settings, then turn this on again.")
                 : tr("Історія живе лише в пам’яті Mac і зникає, коли ти вимкнеш її або закриєш Notchly. Паролі з менеджерів паролів сюди не потрапляють.",
                      "The history lives only in memory and disappears when you turn it off or quit Notchly. Passwords from password managers stay out."))
                .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.74)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).frame(width: 390)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A copied picture. It is made small in the background, because a picture of a whole display has many megabytes.
struct ClipPicture: View {
    let clip: Clip
    @State private var image: CGImage?
    private static var ready:NSCache<NSUUID,CGImage> { Clipboard.previews }

    var body: some View {
        Color.clear
            .overlay {
                if let image = Self.ready.object(forKey: clip.id as NSUUID) ?? image { Image(decorative: image, scale: 2).filling() }
            }
            .task(id: clip.id) {
                image = nil
                guard Self.ready.object(forKey: clip.id as NSUUID) == nil, let data = clip.picture else { return }
                let small = await Task.detached(priority: .userInitiated) { Clip.small(data) }.value
                guard let small, !Task.isCancelled else { return }
                Self.ready.setObject(small, forKey: clip.id as NSUUID)
                image = small
            }
    }
}

private struct ClipCard: View {
    @ObservedObject var clipboard: Clipboard
    let clip: Clip
    @Binding var copied: UUID?
    @State private var hovered = false

    var body: some View {
        let done = copied == clip.id
        Button {
            if clipboard.copy(clip) { copied = clip.id }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                HStack(spacing: 5) {
                    if clip.pinned {
                        Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(obLilac)
                    } else if let app = clip.app {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app)).resizable().frame(width: 14, height: 14)
                    }
                    Text(clip.pinned ? tr("Закріплено", "Pinned") : Self.age(clip.date)).lineLimit(1)
                }
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 10).frame(height: 24)
            }
            .frame(width: 128, height: 138)
            .background(.white.opacity(hovered ? 0.05 : 0), in: .rect(cornerRadius: 13)).tile(in: .rect(cornerRadius: 13))
            .overlay {
                if clipboard.missing == clip.id {
                    Label(tr("Недоступно","Unavailable","Недоступно"),systemImage:"exclamationmark.circle")
                        .font(.caption).foregroundStyle(.orange).frame(maxWidth:.infinity,maxHeight:.infinity).background(.black.opacity(0.85))
                } else if done {
                    VStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 22))
                        Text(tr("Скопійовано", "Copied")).font(.system(size: 11.5, weight: .semibold))
                    }.foregroundStyle(obLilac)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.82))
                }
            }
            .clipShape(.rect(cornerRadius: 13))
        }
        .buttonStyle(SoftAction())
        .overlay(alignment: .bottomTrailing) {
            if hovered && !done {
                HStack(spacing: 1) {
                    if clip.picture == nil {
                        action(clip.pinned ? "pin.slash.fill" : "pin.fill", clip.pinned ? tr("Відкріпити", "Unpin") : tr("Закріпити назавжди", "Keep this card")) { clipboard.togglePin(clip) }
                    }
                    action("xmark", tr("Забрати", "Remove")) { clipboard.remove(clip) }
                }.padding(3).background(.black.opacity(0.75), in: Capsule()).padding(4)
            }
        }
        .onHover { hovered = $0 }
        .help(clip.picture == nil ? String(clip.text.prefix(600)) : tr("Скопійоване зображення", "Copied picture"))
        .accessibilityLabel(clip.picture == nil ? String(clip.text.prefix(200)) : tr("Зображення", "Picture"))
        .accessibilityHint(tr("Копіює ще раз", "Copies it again"))
    }

    @ViewBuilder private var content: some View {
        switch clip.kind {
        case .file,.folder:
            VStack(spacing:8) {
                Image(systemName:clip.kind == .folder ? "folder.fill":"doc.fill").font(.system(size:31)).foregroundStyle(obBlue)
                Text(clip.text).lineLimit(3).font(.caption)
            }.padding(9)
        case .picture:
            ClipPicture(clip: clip).frame(width: 128, height: 114)
        case .color:
            let value = Clip.hex(clip.text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
                .overlay {
                    Text(clip.text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()).font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle((value >> 16 & 255) * 3 + (value >> 8 & 255) * 6 + (value & 255) > 1400 ? .black : .white)
                }
        case .link:
            let url = URL(string: clip.text.trimmingCharacters(in: .whitespacesAndNewlines))
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "link").font(.system(size: 13, weight: .bold)).foregroundStyle(obBlue)
                Text(url?.host?.replacingOccurrences(of: "www.", with: "") ?? "").font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
                Text(url.map { $0.path + ($0.query.map { "?" + $0 } ?? "") } ?? "").font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55)).lineLimit(3)
            }.padding(10)
        case .text:
            Text(clip.text.prefix(400).trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(size: 11.5)).lineSpacing(1.5)
                .foregroundStyle(.white.opacity(0.92)).lineLimit(6).multilineTextAlignment(.leading).padding(10)
        }
    }

    private func action(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 9.5, weight: .bold)).frame(width: 22, height: 18).contentShape(Rectangle())
        }.buttonStyle(SoftAction()).help(label).accessibilityLabel(label)
    }

    private static func age(_ date: Date) -> String {
        let minutes = Int(Date().timeIntervalSince(date) / 60)
        if minutes < 1 { return tr("Щойно", "Just now") }
        return minutes < 60 ? tr("\(minutes) хв тому", "\(minutes) min ago", "\(minutes) мин назад") : date.formatted(.dateTime.hour().minute().locale(AppLanguage.current.locale))
    }
}

/// The line above a page: what it is and its few controls.
struct PageHeader<Controls: View>: View {
    let symbol, title: String
    @ViewBuilder let controls: Controls

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(obLilac)
            Text(title).foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 6)
            controls
        }.font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 4).frame(height: 22)
    }
}
