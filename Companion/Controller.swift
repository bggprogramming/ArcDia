import AppKit
import Carbon.HIToolbox
import Security

private weak var hotkeyOwner: Controller?
private let bundleID = "company.thebrowser.dia"
func browser() -> NSRunningApplication? {
  let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
  guard apps.count == 1, let a = apps.first, a.bundleURL?.path == "/Applications/Dia.app" else {
    return nil
  }
  return a
}
func verified(_ app: NSRunningApplication) -> Bool {
  var requirement: SecRequirement?
  var guest: SecCode?
  let req =
    "anchor apple generic and identifier \"company.thebrowser.dia\" and certificate leaf[subject.OU] = \"S6N382Y83G\""
  let attrs = [kSecGuestAttributePid: app.processIdentifier] as CFDictionary
  guard SecRequirementCreateWithString(req as CFString, [], &requirement) == errSecSuccess,
    let requirement,
    SecCodeCopyGuestWithAttributes(nil, attrs, [], &guest) == errSecSuccess, let guest,
    SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
  else { return false }
  return true
}
struct Plane {
  let id: Int
  let rect: NSRect
}
func plane(_ pid: pid_t) -> Plane? {
  guard let screen = NSScreen.screens.first,
    let info = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [Object]
  else { return nil }
  for row in info
  where (row[kCGWindowOwnerPID as String] as? pid_t) == pid
    && row[kCGWindowLayer as String] as? Int == 0
  {
    guard let r = row[kCGWindowBounds as String] as? [String: CGFloat], let x = r["X"],
      let y = r["Y"], let w = r["Width"], let h = r["Height"],
      let id = row[kCGWindowNumber as String] as? Int
    else { continue }
    guard w > 650, h > 380 else { return nil }
    return Plane(id: id, rect: Box(x: x, y: screen.frame.maxY - y - h, width: w, height: h))
  }
  return nil
}

final class Popup: NSPanel {
  var isSearch = false
  var leave: (() -> Void)?
  override var canBecomeKey: Bool { isSearch }
  override var canBecomeMain: Bool { false }
  override func resignKey() {
    super.resignKey()
    if isSearch { leave?() }
  }
  init(_ view: NSView, _ search: Bool) {
    super.init(
      contentRect: Box(x: 0, y: 0, width: 255, height: 420),
      styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
    isSearch = search
    isReleasedWhenClosed = false
    level = .floating
    hidesOnDeactivate = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = search
    isFloatingPanel = true
    animationBehavior = .none
    collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
    contentView = view
    acceptsMouseMovedEvents = true
    title = search ? "ArcLook Search" : "ArcLook Sidebar"
  }
}
final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let side = Sidebar(), bar = SearchView(), art = SiteArt(), client = Client()
  lazy var rail = Popup(side, false)
  lazy var panel = Popup(bar, true)
  var status: NSStatusItem!
  var hotKey: EventHotKeyRef?
  var monitor: Timer?
  var binding: Plane?, pid: pid_t = 0, revision = 0
  var visible = false, reading = false, acting = false, fetchAll = false
  var nextRead = Date.distantPast, fullRead = Date.distantPast
  var width: CGFloat = UserDefaults.standard.double(forKey: "railWidth")
  var allowHotKey = !UserDefaults.standard.bool(forKey: "useNativeNewTab")

  var state = "Connect to a regular Dia window"
  func applicationDidFinishLaunching(_ note: Notification) {
    NSApp.setActivationPolicy(.accessory)
    width = width > 0 ? min(450, max(185, width)) : 254
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    status.button?.image = NSImage(
      systemSymbolName: "sidebar.left", accessibilityDescription: "ArcLook")
    status.button?.toolTip = "ArcLook"
    status.menu = NSMenu()
    status.menu?.delegate = self
    hotkeyOwner = self
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, _ in
        hotkeyOwner?.shortcut()
        return noErr
      }, 1, &type, nil, nil)
    side.art = art
    bar.art = art
    art.refresh = { [weak self] in
      self?.side.needsDisplay = true
      self?.bar.needsDisplay = true
    }
    side.act = { [weak self] action in self?.handle(action) }
    side.dragWidth = { [weak self] value in
      guard let self else { return }
      self.width = min(450, max(185, value))
      UserDefaults.standard.set(Double(self.width), forKey: "railWidth")
      self.position()
    }
    bar.act = side.act
    bar.cancel = { [weak self] in self?.dismiss() }
    bar.go = { [weak self] q in
      guard let self, let (u, _) = targetURL(q) else {
        NSSound.beep()
        return
      }
      self.action("new", self.side.snap.profile, "", u)
    }
    bar.layoutPanel = { [weak self] in self?.positionSearch() }
    panel.leave = { [weak self] in self?.dismiss() }
    monitor = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
      self?.tick()
    }
    let nc = NSWorkspace.shared.notificationCenter
    nc.addObserver(
      self, selector: #selector(changed), name: NSWorkspace.didActivateApplicationNotification,
      object: nil)
    nc.addObserver(
      self, selector: #selector(changed), name: NSWorkspace.activeSpaceDidChangeNotification,
      object: nil)
    welcome()
  }
  @objc func changed() { tick() }
  func welcome() {
    let a = NSAlert()
    a.messageText = "Bring back the Arc sidebar"
    a.informativeText =
      "Connect the front regular Dia window. ArcLook uses macOS Automation to read tab titles and URLs, switch tabs and profiles, and open or close tabs. It can match folders from your Arc sidebar and use saved site icons locally. Nothing patches Dia.\n\nKeep the native sidebar visible. Drag the right edge of ArcLook to fit. Use the menu bar sidebar icon to hide it or quit."
    a.addButton(withTitle: "Connect to Dia")
    a.addButton(withTitle: "Quit")
    let options = NSButton(
      checkboxWithTitle: "Use local Arc themes, folder names and cached Dia icons", target: nil,
      action: nil)
    options.sizeToFit()
    options.state = .on
    a.accessoryView = options
    NSApp.activate(ignoringOtherApps: true)
    if a.runModal() == .alertFirstButtonReturn {
      art.useSaved = options.state == .on
      attach()
    } else {
      NSApp.terminate(nil)
    }
  }
  func applicationWillTerminate(_ notification: Notification) { setKey(false) }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func entry(_ title: String, _ action: Selector? = nil) {
      let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
      it.target = self
      menu.addItem(it)
    }
    entry("ArcLook  ·  " + state)
    menu.addItem(.separator())
    if visible { entry("Search tabs", #selector(shortcut)) }
    entry("Connect front Dia window", #selector(attach))
    if binding != nil { entry("Hide sidebar and disconnect", #selector(disconnect)) }
    entry(allowHotKey ? "Give ⌘T back to Dia" : "Use ⌘T for ArcLook", #selector(toggleKey))
    entry(
      art.useSaved ? "Turn off local artwork and folders" : "Use Arc folders and local site icons",
      #selector(toggleArt))
    entry("Reset sidebar width", #selector(resetWidth))
    menu.addItem(.separator())
    entry("Quit ArcLook", #selector(quit))
  }
  @objc func resetWidth() {
    width = 254
    UserDefaults.standard.removeObject(forKey: "railWidth")
    position()
  }
  @objc func quit() { NSApp.terminate(nil) }
  @objc func toggleKey() {
    allowHotKey.toggle()
    UserDefaults.standard.set(!allowHotKey, forKey: "useNativeNewTab")
    setKey(visible && allowHotKey)
  }
  @objc func toggleArt() {
    art.useSaved.toggle()
    art.clear()
    side.styles = art.useSaved ? .fromDisk() : ArcStyles()
    side.needsDisplay = true
  }
  @objc func disconnect() {
    revision += 1
    binding = nil
    hide()
    side.snap = Snapshot()
    bar.snap = Snapshot()
    side.styles = ArcStyles()
    side.folded.removeAll()
    art.clear()
    state = "Disconnected"
    reading = false
    acting = false
  }
  func problem(_ message: String) {
    disconnect()
    state = "Disconnected"
    let a = NSAlert()
    a.messageText = "ArcLook couldn’t connect"
    a.informativeText = message
    a.addButton(withTitle: "OK")
    NSApp.activate(ignoringOtherApps: true)
    a.runModal()
  }
  @objc func attach() {
    disconnect()
    guard let app = browser(), verified(app), let front = plane(app.processIdentifier) else {
      problem(
        "Open the official Dia in Applications and show a regular browser window with the sidebar visible."
      )
      return
    }
    pid = app.processIdentifier
    let rev = revision
    state = "Connecting…"
    app.activate(options: [])
    if art.useSaved { side.styles = ArcStyles.fromDisk() }
    client.request("attach", Snapshot()) { [weak self] res in
      guard let self, self.revision == rev else { return }
      guard let snap = res.snapshot, res.state == "attached" else {
        let reason =
          res.state == "error -1743"
          ? "Allow ArcLook to control Dia in System Settings → Privacy & Security → Automation, then reconnect."
          : "Choose a regular Dia window in sidebar mode, close Settings and reconnect. ("
            + res.state + ")"
        self.problem(reason)
        return
      }
      guard plane(self.pid)?.id == front.id else {
        self.problem("The active window changed. Try connecting again.")
        return
      }
      self.side.snap = snap
      self.binding = front
      self.nextRead = .distantPast
      self.state = "Ready"
      app.activate(options: [])
      self.tick()
    }
  }
  func setKey(_ enabled: Bool) {
    if enabled && hotKey == nil {
      let id = EventHotKeyID(signature: 0x414C_6F6B, id: 1)
      RegisterEventHotKey(
        UInt32(kVK_ANSI_T), UInt32(cmdKey), id, GetApplicationEventTarget(), 0, &hotKey)
    } else if !enabled, let key = hotKey {
      UnregisterEventHotKey(key)
      hotKey = nil
    }
  }
  func hide() {
    setKey(false)
    if visible {
      dismiss()
      rail.orderOut(nil)
      visible = false
    }
  }
  func match() -> Plane? {
    guard let bound = binding, let app = browser(), app.processIdentifier == pid,
      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
      let f = plane(pid), f.id == bound.id
    else { return nil }
    return f
  }
  func tick() {
    guard binding != nil else { return }
    guard let b = match() else {
      hide()
      state = "Paused"
      if browser()?.processIdentifier != pid { disconnect() }
      return
    }
    if !visible || binding?.rect != b.rect {
      binding = b
      position()
      if panel.isVisible { positionSearch() }
    }
    if !reading && !acting && (Date() >= nextRead || !visible || fetchAll) {
      let rev = revision
      let wide = fetchAll
      let check = !wide && visible && fullRead > Date() && nextRead != Date.distantPast
      fetchAll = false
      reading = true
      nextRead = Date().addingTimeInterval(check ? 0.85 : 1.1)
      client.request(
        wide ? "search" : check ? "check" : "snapshot", side.snap, side.snap.profile,
        side.snap.activeID, String(side.snap.current.count)
      ) { [weak self] res in
        guard let self, self.revision == rev else { return }
        self.reading = false
        guard self.match() != nil, !self.acting else { return }
        if res.state == "same" { return }
        if res.state == "again" {
          self.nextRead = .distantPast
          return
        }
        guard let s = res.snapshot, s.window == self.side.snap.window, res.state == "ok" else {
          self.disconnect()
          self.state = "Reconnect · " + res.state
          return
        }
        self.fullRead = Date().addingTimeInterval(7)
        if self.side.snap != s { self.side.snap = s }
        if wide && self.panel.isVisible {
          self.bar.snap = s
          self.bar.refresh(true)
        }
        if self.panel.isVisible && self.bar.snap.profile != s.profile { self.dismiss() }
        if !self.visible {
          self.visible = true
          self.state = "Connected"
          self.position()
          self.rail.orderFrontRegardless()
          self.setKey(self.allowHotKey)
        }
      }
    }
  }
  func position() {
    guard let f = binding?.rect else { return }
    rail.setFrame(
      Box(x: f.minX + 1, y: f.minY + 2, width: min(width, f.width * 0.46), height: f.height - 45),
      display: true)
  }
  func positionSearch() {
    guard let r = binding?.rect else { return }
    let w = bar.compact ? max(350, width) : min(766, r.width - 44)
    let h = bar.fullHeight
    let x = bar.compact ? r.minX + 8 : r.midX - w / 2
    let y = bar.compact ? r.maxY - 45 : r.midY + 169
    panel.setFrame(
      Box(x: round(x), y: max(r.minY + 8, round(y - h)), width: w, height: h), display: true)
  }
  @objc func shortcut() { if match() != nil && visible { show(false) } }
  func show(_ compact: Bool) {
    guard visible, match() != nil else { return }
    bar.snap = side.snap
    bar.palette = side.palette
    bar.compact = compact
    bar.field.stringValue =
      compact ? side.snap.current.first { $0.id == side.snap.activeID }?.address ?? "" : ""
    bar.refresh()
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(bar.field)
    bar.field.selectText(nil)
    fetchAll = true
    tick()
  }
  func dismiss() {
    if panel.isVisible {
      panel.leave = nil
      panel.orderOut(nil)
      panel.leave = { [weak self] in self?.dismiss() }
    }
    bar.field.stringValue = ""
    bar.items = []
    bar.snap = Snapshot()
    fetchAll = false
  }
  func action(_ op: String, _ index: Int, _ id: String = "", _ url: String = "") {
    guard !acting, match() != nil else { return }
    let rev = revision
    dismiss()
    acting = true
    client.request(op, side.snap, index, id, url) { [weak self] res in
      guard let self, self.revision == rev else { return }
      self.acting = false
      self.nextRead = .distantPast
      if res.state != "done" {
        NSSound.beep()
        self.state = "Refresh · " + res.state
      }
      self.tick()
    }
  }
  func handle(_ action: Intent) {
    switch action {
    case .focus(let site): self.action("focus", site.profile, site.id)
    case .close(let site): self.action("close", site.profile, site.id)
    case .show(let small): show(small)
    case .choose(let number): self.action("profile", number)
    case .foldFolder(let path):
      if side.folded.contains(path) { side.folded.remove(path) } else { side.folded.insert(path) }
      side.needsDisplay = true
    case .copy:
      if let t = side.snap.current.first(where: { $0.id == side.snap.activeID }), !t.host.isEmpty {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t.address, forType: .string)
      }
    case .menu: status.button?.performClick(nil)
    default: break
    }
  }
}
