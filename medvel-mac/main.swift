// Medvel Remote Support - a small native Mac app for Gee Apps' own MeshCentral (sa.geeapps.in).
// One window with Apple's WebKit, the Mac menus (so Cmd+C / Cmd+V work), downloads to ~/Downloads,
// file pickers, MeshCentral's pop-up windows, and the login + 2FA kept between launches.
// Saved login: the password is kept in the Mac's Keychain and only filled in after Touch ID (or the
// Mac password / Apple Watch) - see LoginHelper. 2FA codes are never stored.
// Pages on other sites open in the normal browser. Built by .github/workflows/medvel-remote-support-mac.yml
import Cocoa
import WebKit
import LocalAuthentication
import Security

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
            c.applicationNameForUserAgent = "Version/17.0 Safari/605.1.15 MedvelRemoteSupport/1.1"
            LoginHelper.shared.install(on: c)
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

// ---- Saved password -------------------------------------------------------------------------
// The password sits in the login Keychain as a generic password ("Medvel Remote Support
// (sa.geeapps.in)" in Keychain Access). The app reads it only after Touch ID, the Mac password or
// an Apple Watch says it is you (LocalAuthentication). It is filled into MeshCentral's own login
// form; nothing is sent anywhere else.
enum Vault {
    static let service = "Medvel Remote Support (sa.geeapps.in)"
    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }
    @discardableResult static func save(_ user: String, _ pass: String) -> Bool {
        delete()
        var q = base
        q[kSecAttrAccount as String] = user
        q[kSecAttrLabel as String] = service
        q[kSecValueData as String] = Data(pass.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static var savedUser: String? {
        var q = base
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? [String: Any] else { return nil }
        return d[kSecAttrAccount as String] as? String
    }
    static func load() -> (user: String, pass: String)? {
        var q = base
        q[kSecReturnAttributes as String] = true
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? [String: Any],
              let u = d[kSecAttrAccount as String] as? String,
              let data = d[kSecValueData as String] as? Data,
              let p = String(data: data, encoding: .utf8) else { return nil }
        return (u, p)
    }
    static func delete() { SecItemDelete(base as CFDictionary) }
}

enum Unlock {
    /// Touch ID; falls back to Apple Watch or the Mac's password when Touch ID cannot be used.
    static func ask(_ reason: String, _ done: @escaping (Bool) -> Void) {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Type it myself"
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { done(false); return }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }
    static var hasTouchID: Bool {
        let ctx = LAContext(); var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) && ctx.biometryType == .touchID
    }
}

final class LoginHelper: NSObject, WKScriptMessageHandler {
    static let shared = LoginHelper()
    private var pending: (user: String, pass: String)?
    private var autoTried = false        // one automatic attempt per launch
    private var savedFailed = false
    private let defaults = UserDefaults.standard

    var autoSignIn: Bool {
        get { defaults.object(forKey: "autoSignIn") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoSignIn") }
    }
    private var neverSave: Bool {
        get { defaults.bool(forKey: "neverSavePassword") }
        set { defaults.set(newValue, forKey: "neverSavePassword") }
    }

    // Runs in MeshCentral's pages: notices the login form, remembers what was typed when it is
    // submitted, and offers window.__mrsFill for the app to sign in with.
    private static let script = """
    (function () {
      if (window.__mrsReady) return; window.__mrsReady = true;
      function vis(e) { return e && e.offsetParent !== null; }
      function pw() { return Array.prototype.slice.call(document.querySelectorAll('input[type=password]')).filter(vis)[0]; }
      function userFor(p) {
        var u = document.getElementById('username'); if (vis(u)) return u;
        var scope = p.form || document;
        return Array.prototype.slice.call(scope.querySelectorAll('input')).filter(function (e) {
          return vis(e) && (e.type === 'text' || e.type === 'email');
        })[0];
      }
      function post(m) { try { window.webkit.messageHandlers.mrs.postMessage(m); } catch (e) {} }
      function grab() {
        var p = pw(); if (!p || !p.value) return;
        var u = userFor(p); post({ t: 'creds', u: u ? u.value : '', p: p.value });
      }
      document.addEventListener('submit', grab, true);
      document.addEventListener('click', function (e) {
        if (e.target.closest && e.target.closest('button, input[type=submit], input[type=button]')) grab();
      }, true);
      document.addEventListener('keydown', function (e) { if (e.key === 'Enter') grab(); }, true);
      window.__mrsFill = function (user, pass) {
        var p = pw(); if (!p) return 'no-form';
        var u = userFor(p);
        function set(el, v) {
          el.focus(); el.value = v;
          el.dispatchEvent(new Event('input', { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
        }
        if (u) set(u, user); set(p, pass);
        var scope = p.form || document;
        var b = scope.querySelector('button[type=submit], input[type=submit]');
        if (b) b.click(); else if (p.form) { p.form.requestSubmit ? p.form.requestSubmit() : p.form.submit(); }
        return 'ok';
      };
      setTimeout(function () {
        post({ t: 'page', login: !!pw(), failed: /login failed|invalid (user|password)/i.test(document.body ? document.body.innerText : '') });
      }, 400);
    })();
    """

    func install(on c: WKWebViewConfiguration) {
        c.userContentController.addUserScript(
            WKUserScript(source: LoginHelper.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        c.userContentController.add(self, name: "mrs")
    }

    func userContentController(_ ucc: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, m.frameInfo.securityOrigin.host.lowercased() == homeHost,
              let body = m.body as? [String: Any], let t = body["t"] as? String, let web = m.webView else { return }
        if t == "creds" {
            if let u = body["u"] as? String, let p = body["p"] as? String, !p.isEmpty { pending = (u, p) }
            return
        }
        guard t == "page" else { return }
        let onLogin = body["login"] as? Bool ?? false
        let failed = body["failed"] as? Bool ?? false
        if onLogin {
            if failed {
                pending = nil
                if autoTried && !savedFailed && Vault.savedUser != nil { savedFailed = true; offerForget(web) }
                return
            }
            if autoSignIn && !autoTried && Vault.savedUser != nil { autoTried = true; signIn(web) }
        } else if let p = pending {
            pending = nil              // the password got past the login page: worth keeping
            offerSave(p.user, p.pass, web)
        }
    }

    func signIn(_ web: WKWebView) {
        guard let user = Vault.savedUser else { return }
        Unlock.ask("sign in to Medvel Remote Support as \(user)") { ok in
            guard ok, let c = Vault.load() else { return }
            web.evaluateJavaScript("window.__mrsFill && window.__mrsFill(\(LoginHelper.js(c.user)), \(LoginHelper.js(c.pass)))")
        }
    }

    /// From the menu: try again even if this launch already tried.
    func signInNow(_ web: WKWebView?) {
        guard let web = web else { return }
        guard Vault.savedUser != nil else {
            alert(web, "No saved password yet",
                  "Sign in once with your user name and password, then choose Save when the app offers it.")
            return
        }
        autoTried = true; savedFailed = false
        signIn(web)
    }

    func forget(_ web: WKWebView?) {
        guard let user = Vault.savedUser else {
            if let w = web { alert(w, "No saved password", "There is no password saved in this app.") }
            return
        }
        let a = NSAlert()
        a.messageText = "Remove the saved password for \(user)?"
        a.informativeText = "You will type the password yourself until you save it again."
        a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { Vault.delete(); neverSave = false }
    }

    private func offerSave(_ user: String, _ pass: String, _ web: WKWebView) {
        if let s = Vault.load(), s.user == user, s.pass == pass { return }
        if neverSave { return }
        let updating = Vault.savedUser != nil
        let a = NSAlert()
        a.messageText = updating ? "Update the saved password?" : "Save your password?"
        a.informativeText = "Medvel Remote Support can keep the password for \(user.isEmpty ? "this account" : user) in your Mac's Keychain. "
            + "Next time \(Unlock.hasTouchID ? "Touch ID" : "your Mac password") signs you in. Your 2FA code is still typed by you."
        a.addButton(withTitle: updating ? "Update" : "Save")
        a.addButton(withTitle: "Not Now")
        if !updating { a.addButton(withTitle: "Never for This App") }
        let done: (NSApplication.ModalResponse) -> Void = { r in
            if r == .alertFirstButtonReturn { Vault.save(user, pass); self.savedFailed = false }
            else if r == .alertThirdButtonReturn { self.neverSave = true }
        }
        if let w = web.window { a.beginSheetModal(for: w, completionHandler: done) } else { done(a.runModal()) }
    }

    private func offerForget(_ web: WKWebView) {
        let a = NSAlert()
        a.messageText = "The saved password did not work"
        a.informativeText = "It may have been changed. Remove it? After you sign in with the new one, the app offers to save it."
        a.addButton(withTitle: "Remove"); a.addButton(withTitle: "Keep")
        let done: (NSApplication.ModalResponse) -> Void = { r in if r == .alertFirstButtonReturn { Vault.delete() } }
        if let w = web.window { a.beginSheetModal(for: w, completionHandler: done) } else { done(a.runModal()) }
    }

    private func alert(_ web: WKWebView, _ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.addButton(withTitle: "OK")
        if let w = web.window { a.beginSheetModal(for: w, completionHandler: nil) } else { a.runModal() }
    }

    static func js(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), let t = String(data: d, encoding: .utf8) else { return "''" }
        return String(t.dropFirst().dropLast())   // ["…"] -> "…", safely escaped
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
    @objc func signInTouchID() { LoginHelper.shared.signInNow(current) }
    @objc func forgetPassword() { LoginHelper.shared.forget(current) }
    @objc func toggleAutoSignIn(_ sender: NSMenuItem) {
        LoginHelper.shared.autoSignIn.toggle()
        sender.state = LoginHelper.shared.autoSignIn ? .on : .off
    }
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
        let account = NSMenu(title: "Account")
        account.addItem(item(Unlock.hasTouchID ? "Sign In with Touch ID" : "Sign In with Saved Password", #selector(signInTouchID), "l", [.command, .shift], target: self))
        let auto = item("Sign In Automatically When the App Opens", #selector(toggleAutoSignIn(_:)), "", target: self)
        auto.state = LoginHelper.shared.autoSignIn ? .on : .off
        account.addItem(auto)
        account.addItem(.separator())
        account.addItem(item("Forget Saved Password…", #selector(forgetPassword), "", target: self))
        let win = NSMenu(title: "Window")
        win.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        win.addItem(item("Zoom", #selector(NSWindow.performZoom(_:)), ""))
        for (title, sub) in [("", app), ("File", file), ("Edit", edit), ("View", view), ("Account", account), ("Window", win)] {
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
