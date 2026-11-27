import AppKit
import Foundation
import WebKit

final class LocalForm: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    let url: URL
    let localPassword: String
    let marker: URL
    var window: NSWindow?

    init(url: URL, localPassword: String, marker: URL) {
        self.url = url
        self.localPassword = localPassword
        self.marker = marker
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let edit = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        edit.submenu = NSMenu(title: "编辑")
        edit.submenu?.addItem(withTitle: "粘贴", action: Selector(("paste:")), keyEquivalent: "v")
        edit.submenu?.addItem(withTitle: "全选", action: Selector(("selectAll:")), keyEquivalent: "a")
        menu.addItem(edit)
        NSApp.mainMenu = menu

        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .nonPersistent()
        conf.userContentController.add(self, name: "ready")
        let password = String(data: try! JSONEncoder().encode(localPassword), encoding: .utf8)!
        let script = """
        (() => {
          if (location.origin !== 'http://127.0.0.1:5244') return;
          let tries = 0, started = false;
          const timer = setInterval(() => {
            if (++tries > 160) clearInterval(timer);
            const field = document.getElementById('cookie');
            if (location.pathname.startsWith('/@manage/storages/edit/') && field) {
              clearInterval(timer);
              field.scrollIntoView({block:'center'});
              field.focus({preventScroll:true});
              window.webkit.messageHandlers.ready.postMessage(true);
              return;
            }
            const username = document.querySelector('input[name=username]');
            const password = document.querySelector('input[name=password]');
            if (location.pathname !== '/@login' || started || !username || !password) return;
            started = true;
            username.value = 'admin';
            password.value = \(password);
            for (const item of [username, password]) item.dispatchEvent(new Event('input', {bubbles:true}));
            password.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', bubbles:true}));
          }, 125);
        })();
        """
        conf.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: conf)
        web.navigationDelegate = self
        let rect = NSRect(x: 0, y: 0, width: 1040, height: 790)
        let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "OpenList 本机授权 · 127.0.0.1:5244"
        window.contentView = web
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        web.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        decisionHandler(url?.scheme == "http" && url?.host == "127.0.0.1" && url?.port == 5244 ? .allow : .cancel)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        try? Data("ready\n".utf8).write(to: marker, options: .atomic)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let args = CommandLine.arguments
let password = readLine()!
let app = NSApplication.shared
let delegate = LocalForm(url: URL(string: args[1])!, localPassword: password, marker: URL(fileURLWithPath: args[2]))
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
