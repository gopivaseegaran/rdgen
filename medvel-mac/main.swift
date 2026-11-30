// Medvel Remote Support - a small native Mac app for Gee Apps' own MeshCentral (sa.geeapps.in).
// One window with Apple's WebKit, the Mac menus (so Cmd+C / Cmd+V work), downloads to ~/Downloads,
// file pickers, MeshCentral's pop-up windows, and the login + 2FA kept between launches.
// Pages on other sites open in the normal browser. Built by .github/workflows/medvel-remote-support-mac.yml
import Cocoa
import WebKit

let homeURL = URL(string: "https://sa.geeapps.in/")!
let homeHost = "sa.geeapps.in"
let appName = "Medvel Remote Support"

final class Browser: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, NSWindowDelegate {
    let window: NSWindow
    let web: WKWebView
    static var open: [Browser] = []

    init(configuration: WKWebViewConfiguration? = nil, url: URL? = nil, title: String = appName) {
        let cfg = configuration ?? {
            let c = WKWebViewConfiguration()
            c.websiteDataStore = .default()           // persistent: stays signed in
            c.preferences.javaScriptCanOpenWindowsAutomatically = true
            c.preferences.setValue(true, forKey: "developerExtrasEnabled")
            c.applicationNameForUserAgent = "Version/17.0 Safari/605.1.15 MedvelRemoteSupport/1.0"
            return c
        }()
        web = WKWebView(frame: .zero, configuration: cfg)
        web.allowsBackForwardNavigationGestures = true
        web.allowsMagnification = true
        web.customUserAgent = nil
        let size = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: min(1440, size.width * 0.9), height: min(920, size.height * 0.9)),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.contentView = web
        window.center()
        if Browser.open.isEmpty { _ = window.setFrameAutosaveName("MainWindow") }
        window.isReleasedWhenClosed = false
        window.delegate = self
        web.navigationDelegate = self
        web.uiDelegate = self
        if let url = url { web.load(URLRequest(url: url)) }
        window.makeKeyAndOrderFront(nil)
        Browser.open.append(self)
    }

    func windowWillClose(_ notification: Notification) {
        Browser.open.removeAll { $0 === self }
    }

    // Our site stays in the app; anything else goes to the default browser.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { decisionHandler(.download); return }
        guard let url = action.request.url else { decisionHandler(.allow); return }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" || scheme == "blob" || scheme == "data" { decisionHandler(.allow); return }
        if (scheme == "https" || scheme == "wss") && url.host?.lowercased() == homeHost { decisionHandler(.allow); return }
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        NSWorkspace.shared.open(url)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let http = response.response as? HTTPURLResponse,
           let disp = http.value(forHTTPHeaderField: "Content-Disposition"), disp.lowercased().contains("attachment") {
            decisionHandler(.download); return
        }
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        var dest = dir.appendingPathComponent(suggestedFilename)
        let base = dest.deletingPathExtension().lastPathComponent, ext = dest.pathExtension
        var n = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"); n += 1
        }
        completionHandler(dest)
    }
    func downloadDidFinish(_ download: WKDownload) {
        NSApp.requestUserAttention(.informationalRequest)
    }

    // MeshCentral opens some views (remote desktop, files, terminal) in new windows.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, let host = url.host?.lowercased(), host != homeHost, url.scheme?.hasPrefix("http") == true {
            NSWorkspace.shared.open(url); return nil
        }
        let b = Browser(configuration: configuration, url: nil, title: appName)
        return b.web
    }
    func webViewDidClose(_ webView: WKWebView) { Browser.open.first { $0.web === webView }?.window.close() }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let t = webView.title, !t.isEmpty { window.title = t == "MeshCentral" ? appName : t }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { showError(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { showError(error) }
    private func showError(_ error: Error) {
        let e = error as NSError
        if e.code == NSURLErrorCancelled || e.domain == "WebKitErrorDomain" { return }
        let html = "<html><body style='font:15px -apple-system;color:#333;text-align:center;padding-top:120px'>" +
            "<h2>Cannot reach Medvel Remote Support</h2><p>\(e.localizedDescription)</p>" +
            "<p>Check the internet connection, then press <b>Cmd+R</b>.</p></body></html>"
        web.loadHTMLString(html, baseURL: nil)
    }

    // JavaScript alert / confirm / prompt (MeshCentral uses them).
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK")
        a.beginSheetModal(for: window) { _ in completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { r in completionHandler(r == .alertFirstButtonReturn) }
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = NSAlert(); a.messageText = prompt; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24)); f.stringValue = defaultText ?? ""
        a.accessoryView = f
        a.beginSheetModal(for: window) { r in completionHandler(r == .alertFirstButtonReturn ? f.stringValue : nil) }
    }

    // File upload (MeshCentral file manager).
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        p.canChooseFiles = true
        p.beginSheetModal(for: window) { r in completionHandler(r == .OK ? p.urls : nil) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        buildMenu()
        _ = Browser(url: homeURL)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { _ = Browser(url: homeURL) }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    var current: WKWebView? { Browser.open.first { $0.window.isKeyWindow }?.web ?? Browser.open.last?.web }
    @objc func reload() { current?.reload() }
    @objc func goHome() { current?.load(URLRequest(url: homeURL)) }
    @objc func goBack() { current?.goBack() }
    @objc func goForward() { current?.goForward() }
    @objc func zoomIn() { if let w = current { w.pageZoom = min(w.pageZoom + 0.1, 3) } }
    @objc func zoomOut() { if let w = current { w.pageZoom = max(w.pageZoom - 0.1, 0.5) } }
    @objc func zoomReset() { current?.pageZoom = 1 }
    @objc func newWindow() { _ = Browser(url: homeURL) }
    @objc func openInBrowser() { NSWorkspace.shared.open(current?.url ?? homeURL) }
    @objc func openSupportPage() { NSWorkspace.shared.open(URL(string: "https://sa.geeapps.in/medvel-support")!) }

    private func item(_ t: String, _ s: Selector?, _ k: String, _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.keyEquivalentModifierMask = mods; i.target = target; return i
    }
    private func buildMenu() {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""))
        app.addItem(.separator())
        app.addItem(item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(.separator())
        app.addItem(item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q"))
        let file = NSMenu(title: "File")
        file.addItem(item("New Window", #selector(newWindow), "n", target: self))
        file.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w"))
        file.addItem(.separator())
        file.addItem(item("Open in Browser", #selector(openInBrowser), "o", [.command, .shift], target: self))
        file.addItem(item("Medvel Support Download Page", #selector(openSupportPage), "", target: self))
        let edit = NSMenu(title: "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z"))
        edit.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        let view = NSMenu(title: "View")
        view.addItem(item("Reload", #selector(reload), "r", target: self))
        view.addItem(item("Home", #selector(goHome), "h", [.command, .shift], target: self))
        view.addItem(item("Back", #selector(goBack), "[", target: self))
        view.addItem(item("Forward", #selector(goForward), "]", target: self))
        view.addItem(.separator())
        view.addItem(item("Zoom In", #selector(zoomIn), "+", target: self))
        view.addItem(item("Zoom Out", #selector(zoomOut), "-", target: self))
        view.addItem(item("Actual Size", #selector(zoomReset), "0", target: self))
        view.addItem(.separator())
        view.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        let win = NSMenu(title: "Window")
        win.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        win.addItem(item("Zoom", #selector(NSWindow.performZoom(_:)), ""))
        for (title, sub) in [("", app), ("File", file), ("Edit", edit), ("View", view), ("Window", win)] {
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: ""); top.submenu = sub; main.addItem(top)
        }
        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
