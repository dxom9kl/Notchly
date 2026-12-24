import AppKit
import WebKit
import SwiftUI

/// A single immutable package in one ephemeral web view. No bridge to
/// AppKit, file URLs, cookies, shell commands, or arbitrary local files.
@MainActor
final class WidgetURLHandler:NSObject,WKURLSchemeHandler {
    static let scheme = "notchly-widget"
    let package:WidgetFiles
    let policy:String
    init(package:WidgetFiles) {
        self.package = package
        let sites = (package.recipe.network ?? []).map { "https://"+$0 }.joined(separator:" ")
        policy = """
        default-src 'none'; base-uri 'none'; form-action 'none'; frame-src 'none'; \
        script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; font-src 'self' data:; \
        img-src 'self' data: \(sites); connect-src \(sites.isEmpty ? "'none'":sites)
        """
    }

    func resource(_ url:URL) -> (Data,String)? {
        guard url.scheme == Self.scheme,url.host == "package",url.user == nil,
              url.password == nil,url.port == nil,url.path.hasPrefix("/") else { return nil }
        let name = String(url.path.dropFirst())
        guard WidgetFiles.validPath(name),let data = package.files[name] else { return nil }
        switch url.pathExtension.lowercased() {
        case "htm","html":
            let head = """
            <!doctype html><meta charset="utf-8"><meta http-equiv="x-dns-prefetch-control" content="off">
            <meta http-equiv="Content-Security-Policy" content="\(policy)">
            <style>html,body {margin:0;width:100%;height:100%;overflow:hidden;background:transparent;
            font-family:-apple-system,system-ui;color:var(--md-text);-webkit-user-select:none}
            * {box-sizing:border-box} a {color:var(--md-accent)}</style>
            """
            return (Data(head.utf8)+data,"text/html")
        case "css":return (data,"text/css")
        case "js","mjs":return (data,"text/javascript")
        case "png","webp","gif","avif":return (data,"image/"+url.pathExtension.lowercased())
        case "jpg","jpeg":return (data,"image/jpeg")
        case "svg":return (data,"image/svg+xml")
        case "json":return (data,"application/json")
        case "woff","woff2":return (data,"font/"+url.pathExtension.lowercased())
        default:return nil
        }
    }
    func webView(_ webView:WKWebView,start task:WKURLSchemeTask) {
        guard let url = task.request.url,let (data,type) = resource(url) else {
            task.didFailWithError(URLError(.fileDoesNotExist));return
        }
        task.didReceive(URLResponse(url:url,mimeType:type,expectedContentLength:data.count,textEncodingName:nil))
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView:WKWebView,stop task:WKURLSchemeTask) {}

    var script:String {
        // WebKit doesn't implement Fetch consistently for a custom scheme.
        // Only JSON resources from the approved package are made available.
        let source = package.files.filter { $0.key.hasSuffix(".json") }.mapValues { $0.base64EncodedString() }
        let json = (try? JSONEncoder().encode(source)).flatMap { String(data:$0,encoding:.utf8) } ?? "{}"
        return """
        (() => {
          const listeners = [], resources = \(json);
          const original = window.fetch.bind(window);
          window.fetch = async (input,options) => {
            const u = new URL(input instanceof Request ? input.url : input, location.href);
            if (u.protocol==='notchly-widget:' && u.host==='package') {
              const path=decodeURIComponent(u.pathname).slice(1);
              if (!Object.hasOwn(resources,path)) return new Response(null,{status:404});
              return new Response(Uint8Array.from(atob(resources[path]),c=>c.charCodeAt(0)),
                                  {headers:{'Content-Type':'application/json'}});
            }
            return original(input,options);
          };
          const api = Object.freeze({onData(fn){if (typeof fn==='function') listeners.push(fn);}});
          window.notchly=window.magicdock=api;
          let failed=false;
          window.addEventListener('error',()=>failed=true);
          window.addEventListener('unhandledrejection',()=>failed=true);
          window.__render = async (payload,theme) => {
            const root=document.documentElement;
            root.dataset.mdOrientation=theme.orientation;
            root.dataset.mdTheme=theme.mode;
            root.style.colorScheme=theme.mode;
            for (const [name,value] of Object.entries(theme.css)) root.style.setProperty('--md-'+name,value);
            for (const fn of listeners) await fn(JSON.parse(payload));
            if (failed) throw new Error('Render failed');
            return 1;
          };
        })()
        """
    }
}

struct WidgetWebStyle:Equatable {
    var dark:Bool
    var vertical:Bool
    var accent:String
    var scale:Double = 1
    var arguments:[String:Any] {
        ["orientation":vertical ? "vertical":"horizontal","mode":dark ? "dark":"light",
         "css":["accent":accent,"text":dark ? "#ffffff":"#131419",
                "text-secondary":dark ? "#ffffffad":"#14151cb0",
                "divider":dark ? "#ffffff2b":"#15161926","field":dark ? "#ffffff12":"#1516190b",
                "success":"#34c77a","failure":"#f06464","running":"#f5af42",
                "track":dark ? "#ffffff24":"#14151c1c","radius":"12px",
                "font-scale":String(min(1.4,max(0.7,scale)))]]
    }
}

@MainActor
final class WebWidgetPage:NSObject,WKNavigationDelegate {
    struct Render:Equatable {
        let payload:Data?
        let style:WidgetWebStyle
        let date:Date?
    }
    private weak var view:WKWebView?
    private var target:URL?
    private var drawing = false
    private var ready = false
    private var pending:Render?
    private var last:Render?
    private var watchdog:Task<Void,Never>?
    var onError:()->Void = {}
    var onPaint:()->Void = {}

    func makeView(files:WidgetFiles,approval:String?,panel:Bool) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.allowsAirPlayForMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        let verified = files.digest == approval
        if verified {
            let handler = WidgetURLHandler(package:files)
            config.setURLSchemeHandler(handler,forURLScheme:WidgetURLHandler.scheme)
            config.userContentController.addUserScript(.init(source:handler.script,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        }
        let web = WKWebView(frame:.zero,configuration:config)
        web.setValue(false,forKey:"drawsBackground")
        view = web
        web.navigationDelegate = self
        guard verified,let path = panel ? (files.recipe.panel ?? files.recipe.entry) : files.recipe.entry else {
            Task { @MainActor [weak self] in self?.failure() }
            return web
        }
        var components = URLComponents()
        components.scheme = WidgetURLHandler.scheme
        components.host = "package"
        components.path = "/"+path
        guard let url = components.url else { Task { @MainActor [weak self] in self?.failure() };return web }
        target = url
        arm()
        web.load(URLRequest(url:url))
        return web
    }

    func stop() {
        watchdog?.cancel()
        watchdog = nil
        view?.navigationDelegate = nil
        view?.stopLoading()
        view = nil
    }
    private func arm() {
        watchdog?.cancel()
        watchdog = Task { @MainActor [weak self] in
            do { try await Task.sleep(for:.seconds(12)) } catch { return }
            self?.failure()
        }
    }
    private func failure() {
        guard view != nil else { return }
        stop()
        onError()
    }
    func update(_ state:Render) {
        pending = state
        flush()
    }
    private func flush() {
        guard let view,ready,!drawing,let state = pending,last != state else { return }
        drawing = true
        last = state
        arm()
        let args:[String:Any] = ["payload":state.payload.flatMap { String(data:$0,encoding:.utf8) } ?? "{}",
                                 "theme":state.style.arguments]
        view.callAsyncJavaScript("return await window.__render(payload,theme)",arguments:args,in:nil,in:.page) { [weak self] result in
            guard let self,self.view != nil else { return }
            watchdog?.cancel()
            drawing = false
            guard case .success = result else { failure();return }
            onPaint()
            flush()
        }
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        ready = true
        flush()
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) { failure() }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) { failure() }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) { failure() }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                 decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        if !ready,let url = action.request.url,url == target,action.targetFrame?.isMainFrame == true {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        // A script can press a link too, but it has no mouse button.
        if action.navigationType == .linkActivated,action.buttonNumber > 0,let url = action.request.url,url.scheme == "https",
           url.host != nil,url.user == nil,url.password == nil { NSWorkspace.shared.open(url) }
    }
}

struct LocalWebWidget:NSViewRepresentable {
    let files:WidgetFiles
    let approval:String?
    let panel:Bool
    let render:WebWidgetPage.Render
    var onError:()->Void
    func makeCoordinator() -> WebWidgetPage { WebWidgetPage() }
    func makeNSView(context:Context) -> WKWebView {
        context.coordinator.onError = onError
        return context.coordinator.makeView(files:files,approval:approval,panel:panel)
    }
    func updateNSView(_ view:WKWebView,context:Context) { context.coordinator.update(render) }
    static func dismantleNSView(_ view:WKWebView,coordinator:WebWidgetPage) { coordinator.stop() }
}
