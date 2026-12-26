import AppKit
import SwiftUI

struct BubbleList: View {
    @ObservedObject var bubble: Bubble
    @ObservedObject var tools: BubbleTools
    let owner: BubbleController
    @State private var bytes: Int64?
    @State private var hover: BubbleAction?

    var body: some View {
        let files = bubble.selection
        VStack(spacing: 0) {
            if tools.editing {
                BubbleNameEditor(tools: tools).id(tools.page).transition(.opacity)
            } else {
                header(files)
                if tools.page == nil || tools.page == .apps {
                    BubbleMessengerRow(routes: tools.routes, owner: owner, files: files)
                        .disabled(tools.busy || bubble.arriving > 0 || files.isEmpty)
                }
                Group {
                    switch tools.page {
                    case .apps, .folders:
                        BubbleDestinations(owner: owner, routes: tools.routes, files: files, app: tools.page == .apps)
                            .id(tools.page)
                    case .convert: conversion(files)
                    default: fileRows
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .disabled(tools.busy || (tools.page != nil && bubble.arriving > 0))
                .transition(.opacity)
                actions
                footer
            }
        }
        .animation(owner.animated() ? .easeInOut(duration: 0.16) : nil, value: tools.page)
        .task { await tools.routes.refreshMessengers() }
        .task(id: files) {
            bytes = nil
            let size = await ShelfActions.totalBytes(files)
            if !Task.isCancelled { bytes = size }
        }
    }

    private func header(_ files: [URL]) -> some View {
        HStack(spacing: 10) {
            if tools.page != nil {
                roundButton("chevron.left", tr("До файлів", "Back to files", "К файлам")) { tools.page = nil }
            }
            HStack(spacing: 10) {
                if tools.page == nil {
                    FilePile(files: files, pictures: bubble.pictures, side: 27).frame(width: 34)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(tools.page?.label ?? BubbleWords.count(files.count))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    HStack(spacing: 5) {
                        Text(tools.page != nil ? BubbleWords.count(files.count) :
                            (bubble.marked.isEmpty ? dragHint(files.count) :
                                tr("Вибрано", "Selected", "Выбрано") + " \(files.count) / \(bubble.files.count)"))
                        if let bytes {
                            Text("·")
                            Text(verbatim: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                        }
                    }.font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                }.lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: 46).contentShape(Rectangle())
            .overlay(FileGrip(owner: owner, files: owner.selectedFiles, click: owner.closeList))
            if tools.page == nil && !bubble.marked.isEmpty {
                Button(tr("Всі", "All", "Все")) { bubble.marked.removeAll() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10).frame(height: 26).background(.white.opacity(0.1), in: Capsule())
                    .disabled(tools.busy)
            }
            roundButton("arrow.down.right.and.arrow.up.left", tr("Згорнути", "Collapse")) { owner.closeList() }
        }.padding(.horizontal, 15).frame(height: 56)
    }

    private func dragHint(_ count: Int) -> String {
        count == 1 ? tr("Перетягни файл звідси", "Drag the file from here") :
            tr("Перетягни всі", "Drag all", "Перетащи все")
    }

    private var fileRows: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(bubble.files, id: \.self) { BubbleRow(bubble: bubble, owner: owner, file: $0) }
                if bubble.files.count < 3 {
                    HStack(spacing: 5) {
                        Image(systemName: "plus.circle")
                        Text(tr("Перетягни сюди ще файли", "Drop more files here", "Перетащи сюда ещё файлы"))
                    }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.56))
                    .frame(maxWidth: .infinity).frame(height: bubble.files.count == 1 ? 70 : 32)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.16), style: .init(dash: [4, 4])))
                    .padding(.horizontal, 14).padding(.top, 4).allowsHitTesting(false)
                }
            }
        }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func conversion(_ files: [URL]) -> some View {
        if TransferImages.accepts(files) {
            VStack(spacing: 12) {
                HStack(spacing: 5) {
                    ForEach(TransferImages.Format.allCases, id: \.self) { format in
                        Button { tools.convert(owner.selectedFiles(), format: format) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: format == .pdf ? "doc.richtext" : "photo")
                                    .font(.system(size: 19, weight: .medium))
                                Text(verbatim: format.rawValue.uppercased()).font(.system(size: 11, weight: .semibold))
                            }.frame(maxWidth: .infinity).frame(height: 62)
                                .background(.white.opacity(0.1), in: .rect(cornerRadius: 14))
                        }.buttonStyle(SoftAction())
                    }
                }
                Text(tr("PDF об’єднає зображення в порядку списку", "PDF combines images in list order", "PDF объединит изображения по порядку списка"))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.76))
            }.padding(.horizontal, 14)
        } else {
            Button { tools.page = nil } label: {
                VStack(spacing: 9) {
                    Image(systemName: "photo.stack").font(.system(size: 23)).foregroundStyle(bubble.glow)
                    Text(tr("Вибери у списку лише зображення", "Select only images in the list", "Отметь в списке только изображения"))
                        .font(.system(size: 12, weight: .medium))
                }
            }.buttonStyle(SoftAction())
        }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            ForEach(BubbleAction.allCases, id: \.self) { action in
                let active = tools.page == action
                Button { owner.tool(action) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: action.symbol).font(.system(size: 16, weight: .medium))
                            .frame(height: 19)
                        Text(action.title).font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.82)
                    }
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(active ? bubble.glow.opacity(0.28) : .white.opacity(hover == action ? 0.13 : 0), in: .rect(cornerRadius: 14))
                    .contentShape(Rectangle())
                }
                .buttonStyle(SoftAction()).help(action.label).accessibilityLabel(action.label)
                .onHover { inside in
                    if inside { hover = action } else if hover == action { hover = nil }
                }
            }
        }
        .padding(3)
        .background(.white.opacity(0.085), in: .rect(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.12), lineWidth: 0.7).allowsHitTesting(false))
        .padding(.horizontal, 10).frame(height: 62)
        .disabled(tools.busy || bubble.arriving > 0)
    }

    private var footer: some View {
        HStack(spacing: 9) {
            if tools.busy || bubble.arriving > 0 {
                ProgressView().controlSize(.small)
                Text(tools.busy ? tools.message : tr("Отримання файлів…", "Receiving files…", "Получение файлов…"))
                Spacer()
                if tools.busy { Button(tr("Скасувати", "Cancel", "Отмена"), action: tools.cancel).buttonStyle(.plain) }
            } else if !tools.message.isEmpty {
                Image(systemName: tools.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(tools.failed ? Color.orange : Color.mint)
                Text(verbatim: tools.message).lineLimit(1).truncationMode(.middle).help(tools.message)
                Spacer(minLength: 0)
                if !tools.results.isEmpty {
                    roundButton("plus", tr("Додати результат", "Add result to bubble", "Добавить результат в пузырь"), owner.collectResults)
                    roundButton("magnifyingglass", tr("Показати у Finder", "Show in Finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting(tools.results)
                    }
                }
                roundButton("xmark", tr("Готово", "Done", "Готово"), tools.dismiss)
            } else {
                Button { owner.shelve(owner.selectedFiles()) } label: {
                    Label(tr("У «Файли»", "To Files"), systemImage: "tray.and.arrow.down")
                }.buttonStyle(.plain)
                Divider().frame(height: 12)
                Button { owner.airDrop(owner.selectedFiles()) } label: {
                    Label("AirDrop", systemImage: "dot.radiowaves.left.and.right")
                }.buttonStyle(.plain)
                Spacer(minLength: 0)
                roundButton("xmark", BubbleWords.close(bubble.hasOwn), owner.clear)
            }
        }
        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.86))
        .padding(.leading, 22).padding(.trailing, 15).padding(.bottom, 6).frame(height: 44)
    }

    private func roundButton(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .frame(width: 27, height: 27).background(.white.opacity(0.10), in: Circle())
        }.buttonStyle(SoftAction()).help(title).accessibilityLabel(title)
    }
}

/// File and app pages share a fixed row. Scrolling the list never hides
/// a messenger and changing a checkmark never changes their order.
private struct BubbleMessengerRow: View {
    @ObservedObject var routes: BubbleRoutes
    let owner: BubbleController
    let files: [URL]
    @State private var hover: URL?
    @State private var pending: URL?

    var body: some View {
        let clients = routes.messengers
        let visible = clients.count > 5 ? 4 : 5
        VStack(spacing: 5) {
            if let pending, clients.contains(pending) {
                handoff(pending)
            } else {
                choices(clients, visible: visible)
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 9).frame(height: 96)
        .animation(owner.animated() ? .easeOut(duration: 0.16) : nil, value: pending)
        .onChange(of: files) { pending = nil }
        .onChange(of: owner.tools.page) { pending = nil }
    }

    @ViewBuilder private func choices(_ clients: [URL], visible: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "paperplane.fill").font(.system(size: 11))
                .foregroundStyle(.cyan)
            Text(tr("Куди надіслати", "Send to", "Куда отправить"))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.88))
            Spacer()
            let add = tr("Додати месенджер…", "Add messenger…", "Добавить мессенджер…")
            Button { owner.tools.favorite(app: true, telegram: true) } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                    .frame(width: 20, height: 20).background(.white.opacity(0.11), in: Circle())
            }.buttonStyle(SoftAction()).help(add).accessibilityLabel(add)
        }.frame(height: 20).padding(.horizontal, 5)
        HStack(spacing: 5) {
            ForEach(clients.prefix(visible), id: \.self) { url in
                messenger(url)
            }
            if clients.count > visible {
                Menu {
                    ForEach(clients.dropFirst(visible), id: \.self) { url in
                        Menu(name(url)) { options(url) }
                    }
                } label: {
                    VStack(spacing: 4) {
                        Text(verbatim: "+\(clients.count - visible)")
                            .font(.system(size: 16, weight: .semibold, design: .rounded)).frame(height: 34)
                        Text(tr("Ще", "More", "Ещё")).font(.system(size: 10.5, weight: .medium))
                    }.frame(maxWidth: .infinity).frame(height: 62).background(.white.opacity(0.08), in: .rect(cornerRadius: 15))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden)
            }
        }.frame(height: 62)
    }

    @ViewBuilder private func handoff(_ url: URL) -> some View {
        HStack(spacing: 7) {
            Button { pending = nil } label: {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                    .frame(width: 20, height: 20).background(.white.opacity(0.11), in: Circle())
            }.buttonStyle(SoftAction()).accessibilityLabel(tr("Назад", "Back", "Назад"))
            Text(verbatim: name(url)).font(.system(size: 12, weight: .semibold, design: .rounded))
            Spacer()
        }.frame(height: 20).padding(.horizontal, 5)
        HStack(spacing: 5) {
            option("doc.on.doc", tr("Скопіювати й відкрити", "Copy and open", "Скопировать и открыть")) { open(url, copy: true) }
            option("hand.draw", tr("Перетягнути в чат", "Drag into chat", "Перетащить в чат")) { open(url, copy: false) }
        }.frame(height: 62)
    }

    private func option(_ icon: String, _ label: String, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(.cyan)
                Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.84)
            }.frame(maxWidth: .infinity).frame(height: 62).background(.white.opacity(0.09), in: .rect(cornerRadius: 15))
        }.buttonStyle(SoftAction())
    }

    private func name(_ url: URL) -> String {
        if BubbleRoutes.handoff(for: url, files: []) == .compose {
            return tr("Повідомлення", "Messages", "Сообщения")
        }
        return url.deletingPathExtension().lastPathComponent
    }

    private func messenger(_ url: URL) -> some View {
        let title = name(url)
        let manual = BubbleRoutes.handoff(for: url, files: files) == .manual
        let hint = title + " · " + BubbleWords.count(files.count)
        let active = hover == url
        let tile = VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                .frame(width: 34, height: 34)
                .shadow(color: .black.opacity(0.24), radius: 3, y: 2)
                .scaleEffect(active && owner.animated() ? 1.10 : 1)
            Text(verbatim: title).font(.system(size: 10.5, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.83).truncationMode(.tail)
        }
        .frame(maxWidth: .infinity).frame(height: 62)
        .background(LinearGradient(colors: [.white.opacity(active ? 0.20 : 0.10),
                                             .white.opacity(active ? 0.09 : 0.045)],
                                   startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(active ? 0.32 : 0.09), lineWidth: 0.7))
        .contentShape(Rectangle())
        .animation(owner.animated() ? .spring(response: 0.24, dampingFraction: 0.78) : nil, value: active)
        return Button {
            if manual { pending = url } else { open(url) }
        } label: { tile }
        .buttonStyle(SoftAction())
        .contextMenu { options(url) }
        .frame(maxWidth: .infinity)
        .help(hint).accessibilityLabel(hint)
        .onHover { inside in
            if inside { hover = url } else if hover == url { hover = nil }
        }
    }

    @ViewBuilder private func options(_ url: URL) -> some View {
        if BubbleRoutes.handoff(for: url, files: files) != .manual {
            Button(name(url)) { open(url) }
        }
        Button(tr("Скопіювати файли й відкрити", "Copy files and open", "Скопировать файлы и открыть")) {
            open(url, copy: true)
        }
        Button(tr("Відкрити для перетягування", "Open for drag and drop", "Открыть для перетаскивания")) {
            open(url, copy: false)
        }
        if routes.isExtra(url) {
            Divider()
            Button(tr("Прибрати з верхнього рядка", "Remove from top row", "Убрать из верхней строки")) {
                routes.removeTelegram(url)
            }
        }
    }

    private func open(_ url: URL, copy: Bool? = nil) {
        guard owner.bubble.arriving == 0 else { return }
        pending = nil
        let selected = owner.selectedFiles()
        guard selected == files else { return }
        if copy == false { owner.bubble.marked = Set(selected) }
        owner.tools.messageFiles(selected, app: url, copyForPaste: copy)
    }
}

/// Suggest only apps shared by every file type in this selection.
/// Launch Services lookup lives exactly as long as this page.
private struct BubbleDestinations: View {
    let owner: BubbleController
    @ObservedObject var routes: BubbleRoutes
    let files: [URL]
    let app: Bool
    @State private var suggestions = [URL]()
    @State private var loading = true

    private var pinned: [URL] { app ? routes.ordinaryApps(routes.apps) : routes.folders }
    private var otherApps: [URL] { routes.ordinaryApps(suggestions).filter { !routes.apps.contains($0) } }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 7) {
                Button { owner.tools.favorite(app: app) } label: {
                    Label(tr("Закріпити…", "Pin…", "Закрепить…"), systemImage: "star")
                        .frame(maxWidth: .infinity).frame(height: 29).background(.white.opacity(0.11), in: Capsule())
                }.buttonStyle(SoftAction())
                Button { owner.tools.route(owner.selectedFiles(), app: app) } label: {
                    Label(app ? tr("Інша програма…", "Other app…", "Другое приложение…") :
                            tr("Інша папка…", "Other folder…", "Другая папка…"), systemImage: "ellipsis.circle")
                        .frame(maxWidth: .infinity).frame(height: 29).background(.white.opacity(0.11), in: Capsule())
                }.buttonStyle(SoftAction())
            }.font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 14)
            if app && loading && pinned.isEmpty {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(tr("Пошук програм…", "Finding apps…", "Поиск приложений…"))
                        .font(.system(size: 11.5, weight: .medium))
                }.frame(maxHeight: .infinity)
            } else if pinned.isEmpty && otherApps.isEmpty {
                Text(app ? tr("Закріпи улюблені програми для швидкого доступу", "Pin apps for quick access", "Закрепи приложения для быстрого доступа") :
                        tr("Закріпи папку, щоб копіювати одним кліком", "Pin a folder for one-click copies", "Закрепи папку, чтобы копировать в один клик"))
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.68))
                    .multilineTextAlignment(.center).frame(maxWidth: 245, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(pinned, id: \.self) { target($0, favorite: true) }
                        ForEach(otherApps, id: \.self) { target($0, favorite: false) }
                    }.padding(.horizontal, 12)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .task(id: files) {
            guard app else { return }
            loading = true
            suggestions = []
            let found = await routes.suggestions(for: files)
            if !Task.isCancelled {
                suggestions = found
                loading = false
            }
        }
    }

    private func target(_ url: URL, favorite: Bool) -> some View {
        HStack(spacing: 3) {
            Button { owner.tools.route(owner.selectedFiles(), app: app, to: url) } label: {
                HStack(spacing: 9) {
                    if app {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 26, height: 26)
                    } else {
                        Image(systemName: "folder.fill").foregroundStyle(.cyan).font(.system(size: 19)).frame(width: 26)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: app ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent)
                            .font(.system(size: 12.5, weight: .medium))
                        if !app {
                            Text(verbatim: url.deletingLastPathComponent().path).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                        }
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }.padding(.leading, 9).frame(height: 39).contentShape(Rectangle())
            }.buttonStyle(SoftAction()).help(url.path)
            let title = favorite ? tr("Відкріпити", "Unpin", "Открепить") : tr("Закріпити", "Pin", "Закрепить")
            Button {
                if favorite {
                    if app { routes.removeApp(url) } else { routes.removeFolder(url) }
                } else { routes.pinApp(url) }
            } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? Color.yellow : .white.opacity(0.7))
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }.buttonStyle(SoftAction()).help(title).accessibilityLabel(title + " " + url.lastPathComponent)
        }.background(.white.opacity(0.065), in: .rect(cornerRadius: 12))
    }
}
