import AppKit
import SwiftUI
import SwiftTerm

/// Only a deliberate click on the terminal widget or its assigned hotkey
/// starts the user's local shell. Hidden panels can retain the same PTY.
@MainActor
final class DockTerminal: ObservableObject, @preconcurrency TerminalViewDelegate, @preconcurrency LocalProcessTerminalViewDelegate {
    @Published private(set) var status: Int32?
    @Published private(set) var running = false
    @Published private(set) var title = ""
    @Published private(set) var dimensions = ""
    private(set) var view: LocalProcessTerminalView?
    private var previous: [String:String] = [:]
    typealias Launch = @MainActor (LocalProcessTerminalView,String,URL) -> Void
    private let launch:Launch
    private(set) var directoryURL:URL?
    init(launch:@escaping Launch = { term,shell,path in
        term.startProcess(executable:shell,args:["-l"],currentDirectory:path.path)
    }) {
        self.launch = launch
    }
    func handleEscape(_ responder:NSResponder?) -> Bool {
        guard running,let view,responder === view else { return false }
        view.send(source:view,data:[0x1B])
        return true
    }
    func dismiss(keep:Bool) {
        if !keep { stop() }
    }
    static let shells = ["/bin/zsh","/bin/bash","/bin/sh","/bin/ksh"].filter { FileManager.default.isExecutableFile(atPath:$0) }
    static func directory(_ p:[String:String]) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let path = p["terminal.cwd"],path.hasPrefix("/") else { return home }
        var dir:ObjCBool = false
        guard FileManager.default.fileExists(atPath:path,isDirectory:&dir),dir.boolValue else { return home }
        return URL(fileURLWithPath:path,isDirectory:true)
    }
    static func size(_ p:[String:String]) -> CGSize {
        switch p["terminal.size"] {
        case "small": return CGSize(width:510,height:310)
        case "wide": return CGSize(width:964,height:565)
        default:return CGSize(width:745,height:435)
        }
    }
    func start(_ prefs:[String:String]) {
        guard !running else { apply(prefs); return }
        let shell = prefs["terminal.shell"].flatMap { Self.shells.contains($0) ? $0:nil } ?? "/bin/zsh"
        if view != nil { stop() }
        let term = LocalProcessTerminalView(frame:CGRect(origin:.zero,size:Self.size(prefs)))
        status = nil
        title = URL(fileURLWithPath:shell).lastPathComponent
        view = term
        term.terminalDelegate = self
        term.processDelegate = self
        previous = [:]
        apply(prefs)
        let path = Self.directory(prefs)
        directoryURL = path
        launch(term,shell,path)
        running = term.process.running
        if !running { status = 1 }
    }
    func apply(_ p:[String:String]) {
        guard let term = view,previous != p || previous.isEmpty else { return }
        let f = CGFloat(min(26,max(10,Int(p["terminal.font"] ?? "") ?? 13)))
        term.font = .monospacedSystemFont(ofSize:f,weight:.regular)
        term.optionAsMetaKey = p["terminal.meta"] == "1"
        let blink = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && p["terminal.blink"] == "1"
        let cursor = p["terminal.cursor"] ?? "Bar"
        term.getTerminal().setCursorStyle(CursorStyle(tagName:(blink ? "blink":"steady")+cursor) ?? .steadyBar)
        switch p["terminal.palette"] {
        case "day":
            term.nativeBackgroundColor = NSColor(srgbRed:0.94,green:0.94,blue:0.91,alpha:1)
            term.nativeForegroundColor = NSColor(srgbRed:0.12,green:0.14,blue:0.17,alpha:1)
        case "green":
            term.nativeBackgroundColor = .black
            term.nativeForegroundColor = NSColor(srgbRed:0.56,green:0.94,blue:0.69,alpha:1)
        default:
            term.nativeBackgroundColor = NSColor(srgbRed:0.067,green:0.071,blue:0.10,alpha:1)
            term.nativeForegroundColor = NSColor(srgbRed:0.92,green:0.94,blue:1,alpha:1)
        }
        previous = p
    }
    func stop() {
        view?.processDelegate = nil
        view?.terminalDelegate = nil
        if let process = view?.process,process.running { let shell = process.shellPid;view?.terminate();Self.end(shell) }
        view?.removeFromSuperview(); view = nil
        running = false; status = nil
        dimensions = "";title = "";directoryURL = nil;previous = [:]
    }
    /// Shells ignore the polite signal. They end when their terminal hangs up, and with them what runs in it.
    private nonisolated static func end(_ shell:pid_t) {
        guard shell > 0 else { return }
        kill(-shell,SIGHUP);kill(shell,SIGHUP)
        DispatchQueue.global(qos:.utility).async {
            var code:Int32 = 0
            for _ in 0..<40 { if waitpid(shell,&code,WNOHANG) != 0 { return };usleep(50_000) }
            kill(-shell,SIGKILL);kill(shell,SIGKILL);waitpid(shell,&code,0)
        }
    }
    func sizeChanged(source:TerminalView,newCols:Int,newRows:Int) {
        guard let v = view,source === v else { return }
        v.sizeChanged(source:source,newCols:newCols,newRows:newRows)
        let text = "\(newCols) × \(newRows)"
        DispatchQueue.main.async { [weak self,weak v] in
            guard let self,let v,view === v else { return }
            dimensions = text
        }
    }
    func sizeChanged(source:LocalProcessTerminalView,newCols:Int,newRows:Int) {}
    func send(source:TerminalView,data:ArraySlice<UInt8>) { if source === view { view?.send(source:source,data:data) } }
    func setTerminalTitle(source:LocalProcessTerminalView,title:String) { if source === view { self.title = String(title.prefix(70)) } }
    func setTerminalTitle(source:TerminalView,title:String) { if source === view { self.title = String(title.prefix(70)) } }
    func hostCurrentDirectoryUpdate(source:TerminalView,directory:String?) {}
    func scrolled(source:TerminalView,position:Double) {}
    func rangeChanged(source:TerminalView,startY:Int,endY:Int) {}
    func processTerminated(source:TerminalView,exitCode:Int32?) {
        guard source === view else { return }
        // The number comes as the system keeps it: the code of the exit, or the signal that ended it.
        running = false; status = exitCode.map { $0 & 0x7f == 0 ? $0 >> 8 & 0xff:128+($0 & 0x7f) } ?? 1
    }
    func requestOpenLink(source:TerminalView,link:String,params:[String:String]) {
        guard let url = URL(string:link),["https","http"].contains(url.scheme?.lowercased() ?? "") else { return }
        NSWorkspace.shared.open(url)
    }
    // Copy/paste come from user gestures in the text view. Terminal output
    // never reads or writes the shared system pasteboard.
    func clipboardRead(source:TerminalView) -> Data? { nil }
    func clipboardCopy(source:TerminalView,content:Data) {}
    func iTermContent(source:TerminalView,content:ArraySlice<UInt8>) {}
    func bell(source:TerminalView) {}
}

private struct DockConsole: NSViewRepresentable {
    let terminal: LocalProcessTerminalView
    func makeNSView(context:Context) -> NSView {
        let slot = NSView()
        terminal.removeFromSuperview()
        terminal.autoresizingMask = [.width,.height]
        slot.frame = terminal.frame
        slot.addSubview(terminal)
        DispatchQueue.main.async { [weak terminal] in
            if let terminal { terminal.window?.makeFirstResponder(terminal) }
        }
        return slot
    }
    func updateNSView(_ nsView:NSView,context:Context) {}
    static func dismantleNSView(_ nsView:NSView,coordinator:()) {
        nsView.subviews.forEach { $0.removeFromSuperview() }
    }
}

struct DockTerminalPanel: View {
    @ObservedObject var terminal: DockTerminal
    @ObservedObject var store:DockStore
    @State private var confirming = false
    var body:some View {
        VStack(spacing:8) {
            if let view = terminal.view {
                DockConsole(terminal:view).id(ObjectIdentifier(view))
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .padding(9)
                    .background(Color(nsColor:view.nativeBackgroundColor),in:RoundedRectangle(cornerRadius:10))
            }
            HStack {
                Circle().fill(terminal.running ? Color.mint:Color.secondary).frame(width:7,height:7)
                Text(terminal.title).lineLimit(1).truncationMode(.middle)
                if let status = terminal.status { Text("· \(status)") }
                Spacer(minLength:6)
                Text(terminal.dimensions).foregroundStyle(.secondary)
                Button(tr("Зовнішній","External")) {
                    let path = terminal.directoryURL ?? DockTerminal.directory(store.options.preferences)
                    let id = store.options.preferences["terminal.external"] ?? "com.apple.Terminal"
                    if ["com.apple.Terminal","com.googlecode.iterm2","com.mitchellh.ghostty","dev.warp.Warp-Stable"].contains(id),
                       let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) {
                        NSWorkspace.shared.open([path],withApplicationAt:app,configuration:NSWorkspace.OpenConfiguration(),completionHandler:nil)
                    }
                }
                if terminal.running {
                    Button(tr("Завершити","End session")) { confirming = true }
                } else {
                    Button(tr("Почати","Start session")) { terminal.start(store.options.preferences) }
                }
            }.font(.caption).buttonStyle(.borderless)
        }
        .confirmationDialog(tr("Завершити локальну сесію оболонки?", "End the local shell session?"),isPresented:$confirming,titleVisibility:.visible) {
            Button(tr("Завершити","End session"),role:.destructive) { terminal.stop() }
            Button(tr("Скасувати","Cancel"),role:.cancel) {}
        }
    }
}

struct DockTerminalOptions:SettingsPart {
    @ObservedObject var store:DockStore
    var body:some View {
        divider
        row(tr("Оболонка","Shell"),tr("Папка й оболонка зміняться з новою сесією.","Applies to the next session.")) {
            Picker("",selection:store.textBinding("terminal.shell","/bin/zsh")) {
                ForEach(DockTerminal.shells,id:\.self) { Text($0).tag($0) }
            }.labelsHidden().fixedSize()
        }
        divider
        row(tr("Початкова папка","Starting folder"),DockTerminal.directory(store.options.preferences).path) {
            Button(tr("Обрати…","Choose…")) {
                let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
                if panel.runModal() == .OK { store.options.preferences["terminal.cwd"] = panel.url?.path }
            }
        }
        divider
        row(tr("Вікно","Window")) {
            Picker("",selection:store.textBinding("terminal.size","medium")) {
                Text("S").tag("small"); Text("M").tag("medium"); Text("L").tag("wide")
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker("",selection:store.textBinding("terminal.palette","night")) {
                Text(tr("Ніч","Night")).tag("night"); Text(tr("Світла","Day")).tag("day"); Text("CRT").tag("green")
            }.labelsHidden().fixedSize()
        }
        divider
        row(tr("Розмір шрифту","Font size")) {
            Picker("",selection:store.textBinding("terminal.font","13")) {
                ForEach(10...26,id:\.self) { Text("\($0) pt").tag(String($0)) }
            }.labelsHidden().fixedSize()
        }
        divider
        row(tr("Курсор","Cursor")) {
            Picker("",selection:store.textBinding("terminal.cursor","Bar")) {
                Text("▌").tag("Bar"); Text("▊").tag("Block"); Text("▁").tag("Underline")
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Toggle(tr("Блимання","Blink"),isOn:store.flagBinding("terminal.blink"))
        }
        divider
        row(tr("Зовнішній термінал","External terminal")) {
            Picker("",selection:store.textBinding("terminal.external","com.apple.Terminal")) {
                Text("Terminal").tag("com.apple.Terminal");Text("iTerm").tag("com.googlecode.iterm2")
                Text("Ghostty").tag("com.mitchellh.ghostty");Text("Warp").tag("dev.warp.Warp-Stable")
            }.labelsHidden().fixedSize()
        }
        divider; toggle(tr("Option як Meta","Option as Meta"),store.flagBinding("terminal.meta"))
        divider; toggle(tr("Залишати сесію після згортання","Keep session when hidden"),store.flagBinding("terminal.keep",true))
        divider; toggle(tr("Показувати за ⌃ ⌥ T","Show with ⌃ ⌥ T"),store.flagBinding("terminal.keys"))
    }
}
