// A window which shows a page the way a browser does, in front of Herdr. A Herdr mod
// cannot show HTML itself. view.pl builds and starts this.
//
//   herdr-viewer '{"page": file, "url": ..., "title": ..., "terminal": ..., "zoom": 1, "dark": true}'
//
// It shows the page, a file. Without one it shows the url, on a server of this machine,
// and one can move around there. Links to elsewhere open in the browser of the person.
// Esc or ⌘W closes the window, and opening another page replaces it.

import AppKit
import WebKit

struct Request: Decodable {
  var page: String?
  var url: String?
  var title: String?
  var terminal: String?
  var zoom: Double?
  var dark: Bool?
}

let opened = Notification.Name("herdr.artifacts.viewer.opened")
let escape: UInt16 = 53

@MainActor
final class Viewer: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate {
  let request: Request
  let web = WKWebView()
  var address: NSKeyValueObservation?
  var failed: URL?
  let window = NSWindow(
    contentRect: .zero, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)

  init(_ request: Request) {
    self.request = request
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let me = String(ProcessInfo.processInfo.processIdentifier)
    let center = DistributedNotificationCenter.default()
    center.postNotificationName(opened, object: me, userInfo: nil, deliverImmediately: true)
    center.addObserver(self, selector: #selector(replaced), name: opened, object: nil, suspensionBehavior: .deliverImmediately)

    NSApp.appearance = NSAppearance(named: request.dark ?? true ? .darkAqua : .aqua)
    NSApp.mainMenu = menu()

    web.navigationDelegate = self
    web.uiDelegate = self
    web.pageZoom = request.zoom ?? 1
    web.allowsMagnification = true
    web.allowsBackForwardNavigationGestures = true
    web.isInspectable = true
    window.title = request.title ?? ""
    if let page = request.page.map(URL.init(fileURLWithPath:)) {
      web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
    } else if let url = request.url.flatMap(URL.init(string:)) {
      address = web.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.showAddress() } }
      web.load(URLRequest(url: url))
    }

    window.isReleasedWhenClosed = false
    window.contentView = web
    window.addTitlebarAccessoryViewController(buttons())
    window.setFrame(place(), display: false)
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(web)
    NSApp.activate(ignoringOtherApps: true)

    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      guard event.keyCode == escape else { return event }
      self.window.close()
      return nil
    }
  }

  func showAddress() {
    let address = (failed ?? web.url)?.absoluteString ?? ""
    window.subtitle = address.replacingOccurrences(of: "^https?://", with: "", options: .regularExpression)
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  @objc func replaced(_ notification: Notification) {
    if notification.object as? String != String(ProcessInfo.processInfo.processIdentifier) { NSApp.terminate(nil) }
  }

  // The middle of the Herdr window, else of the screen.
  func place() -> NSRect {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let sizes = windows.filter { $0[kCGWindowOwnerName as String] as? String == "Herdr" && $0[kCGWindowLayer as String] as? Int == 0 }
      .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
    var around = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
    if let herdr = sizes.max(by: { $0.width * $0.height < $1.width * $1.height }), let first = NSScreen.screens.first {
      // Counted from the top of the first screen there, from its bottom here.
      let frame = NSRect(x: herdr.minX, y: first.frame.maxY - herdr.maxY, width: herdr.width, height: herdr.height)
      let screen = NSScreen.screens.max { $0.frame.intersection(frame).width < $1.frame.intersection(frame).width }
      around = frame.intersection(screen?.visibleFrame ?? frame)
    }
    let width = min(1000 * (request.zoom ?? 1), around.width * 0.94)
    let height = around.height * 0.92
    return NSRect(x: around.midX - width / 2, y: around.midY - height / 2, width: width, height: height)
  }

  func buttons() -> NSTitlebarAccessoryViewController {
    var all: [NSButton] = []
    if request.terminal != nil { all.append(NSButton(title: "スレッドへ移動", target: self, action: #selector(showThread))) }
    if request.url != nil { all.append(NSButton(title: "ブラウザーで開く", target: self, action: #selector(openInBrowser))) }
    for button in all {
      button.controlSize = .small
      button.bezelStyle = .rounded
      button.refusesFirstResponder = true
    }
    let row = NSStackView(views: all)
    row.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 10)
    row.frame.size = row.fittingSize
    let accessory = NSTitlebarAccessoryViewController()
    accessory.view = row
    accessory.layoutAttribute = .trailing
    return accessory
  }

  // Shortcuts only work for what is in the menu.
  func menu() -> NSMenu {
    let main = NSMenu()
    func add(_ title: String, _ items: [(String, Selector, String)], to target: AnyObject?) {
      let submenu = NSMenu(title: title)
      for (label, action, key) in items { submenu.addItem(withTitle: label, action: action, keyEquivalent: key).target = target }
      main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = submenu
    }
    add("Artifact", [("閉じる", #selector(NSWindow.performClose), "w"), ("終了", #selector(NSApplication.terminate), "q")], to: nil)
    add("編集", [
      ("取り消す", Selector(("undo:")), "z"), ("やり直す", Selector(("redo:")), "Z"), ("カット", #selector(NSText.cut), "x"),
      ("コピー", #selector(NSText.copy(_:)), "c"), ("ペースト", #selector(NSText.paste), "v"), ("すべてを選択", #selector(NSText.selectAll), "a"),
    ], to: nil)
    add("表示", [
      ("戻る", #selector(goBack), "["), ("進む", #selector(goForward), "]"), ("再読み込み", #selector(reload), "r"),
      ("拡大", #selector(zoomIn), "+"), ("拡大 ", #selector(zoomIn), "="),
      ("縮小", #selector(zoomOut), "-"), ("元の大きさ", #selector(zoomReset), "0"),
    ], to: self)
    return main
  }

  @objc func goBack() { web.goBack() }
  @objc func goForward() { web.goForward() }
  @objc func reload() {
    if let failed { web.load(URLRequest(url: failed)) } else { web.reload() }
  }
  @objc func zoomIn() { web.pageZoom *= 1.1 }
  @objc func zoomOut() { web.pageZoom /= 1.1 }
  @objc func zoomReset() { web.pageZoom = request.zoom ?? 1 }

  @objc func openInBrowser() {
    let shown = request.page == nil ? failed ?? web.url : nil
    if let url = shown ?? request.url.flatMap(URL.init(string:)) { NSWorkspace.shared.open(url) }
  }

  @objc func showThread() {
    let command = Process()
    command.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    command.arguments = ["herdr-app", "do", "agent.focus", "--terminal", request.terminal ?? ""]
    command.standardOutput = FileHandle.nullDevice
    command.standardError = FileHandle.nullDevice
    try? command.run()
    command.waitUntilExit()
    NSWorkspace.shared.runningApplications.first { $0.localizedName == "Herdr" }?.activate()
    window.close()
  }

  func openOutside(_ url: URL?) {
    if let url, ["http", "https", "mailto"].contains(url.scheme) { NSWorkspace.shared.open(url) }
  }

  // The site the window was opened for, by host and port.
  func isOwn(_ url: URL?) -> Bool {
    guard request.page == nil, let own = request.url.flatMap(URL.init(string:)), let url else { return false }
    return url.host == own.host && url.port == own.port
  }

  // The page itself and its anchors stay here, and so does its site if it is a live one.
  // That may also send the person elsewhere and back, to sign in.
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
    let url = action.request.url
    let stays = isOwn(url) || request.page == nil && action.navigationType != .linkActivated
    if !stays, action.targetFrame?.isMainFrame != false, let scheme = url?.scheme, !["file", "about"].contains(scheme) {
      if action.navigationType == .linkActivated { openOutside(url) }
      decisionHandler(.cancel)
    } else {
      decisionHandler(.allow)
    }
  }

  // target="_blank" and window.open()
  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if isOwn(action.request.url) { webView.load(action.request) } else { openOutside(action.request.url) }
    return nil
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    if webView.url?.scheme != "about" { failed = nil }
    if request.page == nil { showAddress() }
  }

  // The server may have been stopped.
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    let error = error as NSError
    guard error.domain == NSURLErrorDomain, error.code != NSURLErrorCancelled else { return }
    failed = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? request.url.flatMap(URL.init(string:))
    let reason = error.localizedDescription.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    webView.loadHTMLString("""
      <!DOCTYPE html><meta charset="utf-8"><style>:root { color-scheme: light dark } body { font: 15px/1.7 system-ui; margin: 3em }</style>
      <h3>ページを開けませんでした</h3><p>\(reason)</p><p>サーバーが動いているか確かめて、⌘R で読み直してください。</p>
      """, baseURL: nil)
  }

  // Servers of this machine sign their certificates themselves.
  func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    let host = challenge.protectionSpace.host
    if let trust = challenge.protectionSpace.serverTrust, ["localhost", "127.0.0.1", "::1"].contains(host) || host.hasSuffix(".localhost") {
      completionHandler(.useCredential, URLCredential(trust: trust))
    } else {
      completionHandler(.performDefaultHandling, nil)
    }
  }

  func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = parameters.allowsMultipleSelection
    panel.canChooseDirectories = parameters.allowsDirectories
    completionHandler(panel.runModal() == .OK ? panel.urls : nil)
  }

  func ask(_ message: String, cancel: Bool) -> Bool {
    let alert = NSAlert()
    alert.messageText = message
    alert.addButton(withTitle: "OK")
    if cancel { alert.addButton(withTitle: "キャンセル") }
    return alert.runModal() == .alertFirstButtonReturn
  }

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
    _ = ask(message, cancel: false)
    completionHandler()
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
    completionHandler(ask(message, cancel: true))
  }
}

guard CommandLine.arguments.count == 2,
  let request = try? JSONDecoder().decode(Request.self, from: Data(CommandLine.arguments[1].utf8)),
  request.page != nil || request.url != nil
else {
  FileHandle.standardError.write(Data("usage: herdr-viewer '{\"page\": file, \"url\": ..., ...}'\n".utf8))
  exit(2)
}

MainActor.assumeIsolated {
  let app = NSApplication.shared
  let viewer = Viewer(request)
  app.delegate = viewer
  app.setActivationPolicy(.accessory)
  app.run()
}
