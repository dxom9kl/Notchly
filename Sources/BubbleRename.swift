import AppKit
import SwiftUI

/// Freeze the selection at the start of an edit. Incoming drops can't join it.
struct BubbleDraft {
    let files: [URL]
    let zip: Bool
    var text: String
    var start = 1
    private let date = Date()

    init(files: [URL], names: [URL: String], zip: Bool) {
        self.files = files
        self.zip = zip
        guard let first = files.first else { text = ""; return }
        let current = names[first] ?? first.lastPathComponent
        if files.count == 1 { text = String(current.dropLast(Self.suffix(first).count)) }
        else { text = zip ? tr("Архів", "Archive", "Архив") : "{name} {n}" }
    }

    private static func suffix(_ file: URL) -> String {
        file.hasDirectoryPath || file.pathExtension.isEmpty ? "" : "." + file.pathExtension
    }

    var suffix: String { zip ? ".zip" : files.count == 1 ? Self.suffix(files[0]) : "" }

    var validText: String? {
        var base = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !suffix.isEmpty, base.lowercased().hasSuffix(suffix.lowercased()) {
            base.removeLast(suffix.count)
            base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !files.isEmpty, !base.isEmpty, base != ".", base != "..",
              base.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)) == nil,
              (base + suffix).utf8.count <= 255 else { return nil }
        return base
    }

    func preview(_ index: Int) -> String {
        guard var pattern = validText else { return "—" }
        if zip || files.count == 1 { return pattern + suffix }
        if !pattern.contains("{n}") && !pattern.contains("{name}") { pattern += " {n}" }
        return TransferNaming(pattern: pattern, start: start, date: date).name(for: files[index], index: index)
    }

    var edits: [URL: String] {
        guard !zip, validText != nil else { return [:] }
        return Dictionary(uniqueKeysWithValues: files.indices.map { (files[$0], preview($0)) })
    }
}

struct BubbleNameEditor: View {
    @ObservedObject var tools: BubbleTools
    @State private var draft: BubbleDraft

    init(tools: BubbleTools) {
        self.tools = tools
        _draft = State(initialValue: BubbleDraft(files: tools.editingFiles, names: tools.bubble.names, zip: tools.page == .zip))
    }

    private var title: String {
        draft.zip ? tr("Назва архіву", "Archive name", "Имя архива") : BubbleAction.rename.label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Button { tools.page = nil } label: {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        .frame(width: 27, height: 27).background(.white.opacity(0.1), in: Circle())
                }.buttonStyle(SoftAction()).accessibilityLabel(tr("Назад", "Back", "Назад"))
                Text(title).font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                Text(BubbleWords.count(draft.files.count)).foregroundStyle(.secondary)
            }
            HStack(spacing: 7) {
                Image(systemName: draft.zip ? "doc.zipper" : "pencil").foregroundStyle(tools.bubble.glow)
                BubbleTextInput(text: $draft.text, title: title, apply: submit, cancel: { tools.page = nil })
                    .frame(height: 23)
                if !draft.suffix.isEmpty {
                    Text(verbatim: draft.suffix).lineLimit(1).foregroundStyle(.secondary).layoutPriority(1)
                }
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background(.black.opacity(0.23), in: .rect(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(draft.validText == nil ? Color.orange : tools.bubble.glow.opacity(0.55)).allowsHitTesting(false))
            if !draft.zip && draft.files.count > 1 {
                HStack(spacing: 6) {
                    token(tr("Ім’я", "Name", "Имя"), "{name}")
                    token(tr("Номер", "Number", "Номер"), "{n}")
                    token(tr("Дата", "Date", "Дата"), "{date}")
                    Spacer(minLength: 0)
                    Text(verbatim: "№ \(draft.start)").monospacedDigit().lineLimit(1)
                    Stepper("", value: $draft.start, in: 0...9999).labelsHidden().controlSize(.small)
                }.font(.system(size: 11, weight: .medium))
            }
            previews
            if draft.validText == nil {
                Text(tr("Введи коректну назву", "Enter a valid name", "Введи допустимое имя")).foregroundStyle(.orange)
            } else if draft.zip {
                Label(tr("Архів зникне, коли закриєш бульбашку.", "The ZIP is deleted when you close the bubble.", "Архив удалится при закрытии пузыря."), systemImage: "clock")
                    .foregroundStyle(.secondary)
            } else {
                Label(tr("Зміниться лише назва для надсилання.", "Only the name used for sharing will change.", "Изменится только имя для отправки."), systemImage: "checkmark.shield")
                    .foregroundStyle(.secondary)
            }
            buttons
        }
        .font(.system(size: 11.5, weight: .medium)).padding(17)
    }

    private var previews: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(draft.files.indices, id: \.self) { index in
                    let file = draft.files[index]
                    HStack(spacing: 9) {
                        FilePicture(image: tools.bubble.pictures[file], side: 29)
                            .onAppear { tools.bubble.row(file, visible: true) }
                            .onDisappear { tools.bubble.row(file, visible: false) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: draft.zip ? tools.bubble.displayName(file) : draft.preview(index))
                                .font(.system(size: 12.5, weight: .medium))
                            if !draft.zip {
                                Text(verbatim: file.lastPathComponent).font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                        }.lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).frame(height: 42)
                    .background(.white.opacity(0.065), in: .rect(cornerRadius: 11))
                }
            }
        }.scrollBounceBehavior(.basedOnSize)
    }

    private var buttons: some View {
        HStack(spacing: 9) {
            if !draft.zip && draft.files.contains(where: { tools.bubble.names[$0] != nil }) {
                Button {
                    tools.bubble.applyNames(Dictionary(uniqueKeysWithValues: draft.files.map { ($0, $0.lastPathComponent) }))
                    tools.page = nil
                } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 32, height: 32).background(.white.opacity(0.10), in: Circle())
                }.accessibilityLabel(tr("Скинути імена", "Reset names", "Сбросить имена"))
            }
            Button { tools.page = nil } label: {
                Text(tr("Скасувати", "Cancel", "Отмена")).frame(maxWidth: .infinity).frame(height: 34)
                    .background(.white.opacity(0.1), in: Capsule())
            }
            Button(action: submit) {
                Text(draft.zip ? tr("Створити ZIP", "Create ZIP", "Создать ZIP") : tr("Застосувати", "Apply", "Применить"))
                    .foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 34)
                    .background(.white, in: Capsule())
            }.disabled(draft.validText == nil)
        }.buttonStyle(SoftAction()).font(.system(size: 12, weight: .semibold))
    }

    private func submit() { tools.commit(draft) }

    private func token(_ label: String, _ value: String) -> some View {
        Button {
            if !draft.text.isEmpty && !draft.text.hasSuffix(" ") { draft.text += " " }
            draft.text += value
        } label: {
            Text("+ " + label).lineLimit(1).padding(.horizontal, 7).frame(height: 24).background(.white.opacity(0.1), in: Capsule())
        }.buttonStyle(SoftAction())
    }
}

/// Only the name field requests keyboard focus in the nonactivating panel.
private struct BubbleTextInput: NSViewRepresentable {
    @Binding var text: String
    let title: String
    let apply: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBezeled = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.font = .systemFont(ofSize: 14, weight: .medium)
        field.textColor = .white
        field.focusRingType = .none
        field.placeholderString = title
        field.setAccessibilityLabel(title)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        DispatchQueue.main.async { [weak field] in
            guard let field, let panel = field.window as? BubblePanel, panel.editingName, panel.isVisible else { return }
            panel.makeKey()
            field.selectText(nil)
        }
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: BubbleTextInput
        init(_ parent: BubbleTextInput) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) { parent.apply(); return true }
            if selector == #selector(NSResponder.cancelOperation(_:)) { parent.cancel(); return true }
            return false
        }
    }
}
