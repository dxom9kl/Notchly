import WebKit
import AppKit

@main @MainActor
struct LocalWebTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TestBlock-\(UUID())")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        let cases = ["widget.json":#"{"id":"check","name":"Check","view":"web","entry":"index.html","panel":"index.html"}"#,
            "list.json":#"{"name":"Test"}"#,
            "test.js":"""
             magicdock.onData(async data => {
               const list = await (await fetch('./list.json')).json();
               const missing = await fetch('../not-there.json');
               document.body.textContent = list.name+' '+data.title+' '+missing.status;
             })
             """,
            "index.html":"<body><script src='test.js'></script></body>"]
        for (name,data) in cases { try Data(data.utf8).write(to:dir.appendingPathComponent(name)) }
        let files = try WidgetFiles.read(dir)
        let handler = WidgetURLHandler(package:files)
        precondition(handler.policy.contains("connect-src 'none'"))
        precondition(handler.resource(URL(string:"notchly-widget://other/index.html")!) == nil)
        precondition(handler.resource(URL(string:"file:///index.html")!) == nil)
        precondition(handler.resource(URL(string:"notchly-widget://package/widget.js")!) == nil)
        precondition(handler.resource(URL(string:"notchly-widget://package/index.html")!)?.1 == "text/html")
        let denied = WebWidgetPage()
        let refused = denied.makeView(files:files,approval:"revoked",panel:false)
        precondition(refused.url == nil && refused.configuration.userContentController.userScripts.isEmpty)
        denied.stop()
        try await render(files,false,true)
        let paths = ["Resources/Widgets",ProcessInfo.processInfo.environment["NOTCHLY_EXAMPLES"]].compactMap { $0 }
        for path in paths {
            let folder = URL(fileURLWithPath:path,isDirectory:true)
            for id in ["countdown","github-actions"] {
                let item = try WidgetFiles.read(folder.appendingPathComponent(id))
                precondition((item.recipe.network ?? []).isEmpty)
                for panel in [false,true] { try await render(item,panel,false) }
            }
        }
        print("LocalWebTests: offline pages, JSON, approval, two themes and \(paths.count*4) example surfaces passed")
    }
    static func render(_ files:WidgetFiles,_ panel:Bool,_ fixture:Bool) async throws {
        let page = WebWidgetPage()
        var painted = 0,error = false
        page.onPaint = { painted += 1 }
        page.onError = { error = true }
        let web = page.makeView(files:files,approval:files.digest,panel:panel)
        defer { page.stop() }

        precondition(!web.configuration.websiteDataStore.isPersistent)
        for n in 1...2 {
            let dark = n == 1
            web.frame = .init(origin:.zero,size:panel ? files.recipe.dimensions:(dark ? CGSize(width:48,height:152):CGSize(width:152,height:48)))
            let args = #"{"title":"OK <b>🧪</b>","repo":"owner/project","runs":[{"name":"CI","conclusion":"success","status":"completed","url":"https://example.org","createdAt":"2026-01-01T00:00:00Z"}]}"#
            page.update(.init(payload:Data(args.utf8),style:.init(dark:dark,vertical:dark,accent:"#367dfd"),date:nil))
            for _ in 0..<240 {
                if error || painted >= n { break }
                try await Task.sleep(for:.milliseconds(60))
            }
            precondition(!error && painted == n,"\(files.recipe.id) panel=\(panel) render \(n)")
            let result = try await web.evaluateJavaScript("document.body.innerText.trim()") as? String
            if result?.isEmpty != false {
                let graphics = try await web.evaluateJavaScript("Array.from(document.querySelectorAll('svg,i,.run')).some(e=>e.getBoundingClientRect().width>0 && e.getBoundingClientRect().height>0)") as? Bool
                precondition(graphics == true,"\(files.recipe.id) panel=\(panel) content")
            }
            if fixture { precondition(result == "Test OK <b>🧪</b> 404") }
            let mode = try await web.evaluateJavaScript("document.documentElement.dataset.mdTheme") as? String
            precondition(mode == (dark ? "dark":"light"))
        }
    }
}
