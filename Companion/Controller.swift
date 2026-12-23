import AppKit
import Security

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
  var fillsDisplay: Bool {
    NSScreen.screens.contains { screen in
      let frame = screen.frame
      return abs(rect.minX - frame.minX) < 1 && abs(rect.minY - frame.minY) < 1
        && abs(rect.width - frame.width) < 1
        && (abs(rect.height - frame.height) < 1
          || abs(rect.height - frame.height + screen.safeAreaInsets.top) <= 1.5)
    }
  }
}
// Only offer a pair when exactly two window-sized Dia surfaces are visible.
// Bind both the macOS window numbers and Dia's independent window IDs.
func regularPair(_ pid: pid_t) -> [Int] {
  guard
    let windows = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements],
      kCGNullWindowID) as? [Object]
  else { return [] }
  let ids = windows.compactMap { row -> Int? in
    guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
      row[kCGWindowLayer as String] as? Int == 0,
      let r = row[kCGWindowBounds as String] as? [String: CGFloat],
      (r["Width"] ?? 0) > 650, (r["Height"] ?? 0) > 380
    else { return nil }
    return row[kCGWindowNumber as String] as? Int
  }
  return ids.count == 2 ? ids : []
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
    let frame = Box(x: x, y: screen.frame.maxY - y - h, width: w, height: h)
    // Dia adds two short title and traffic-light strips at layer 0 in a
    // fullscreen Space. Skip only those strips. Keep pausing for real dialogs.
    if h <= 36
      && NSScreen.screens.contains(where: { display in
        let d = display.frame
        let top = d.maxY - frame.maxY
        return top >= 0 && top <= max(34, display.safeAreaInsets.top + 2)
          && abs(frame.minX - d.minX) <= 10 && (w < 95 || abs(w - d.width) < 2)
      })
    {
      continue
    }
    guard w > 650, h > 380 else { return nil }
    return Plane(id: id, rect: frame)
  }
  return nil
}

final class Popup: NSPanel {
  var isSearch = false
  var leave: (() -> Void)?
  override var canBecomeKey: Bool { isSearch }
  override var canBecomeMain: Bool { false }
  // A menu-bar app has no standard Edit menu to forward these keys.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard isSearch, let editor = firstResponder as? NSTextView,
      event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
    else { return super.performKeyEquivalent(with: event) }
    switch event.charactersIgnoringModifiers {
    case "c": editor.copy(nil)
    case "a": editor.selectAll(nil)
    case "x": editor.cut(nil)
    case "v": editor.pasteAsPlainText(nil)
    case "z": editor.undoManager?.undo()
    default: return super.performKeyEquivalent(with: event)
    }
    return true
  }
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
    collectionBehavior = [
      .transient, .ignoresCycle, .fullScreenNone, .moveToActiveSpace,
    ]
    contentView = view
    acceptsMouseMovedEvents = true
    title = search ? "ArcLook Search" : "ArcLook Sidebar"
  }
}
// Keep the last frame during a brief failure in the same window. A wrong
// target must hide immediately and cannot resume from a cached snapshot.
struct ReadRecovery {
  var misses = 0
  var paused = false
  var retryAfter = Date.distantPast
  mutating func failed(_ reason: String, now: Date = Date()) {
    misses = min(misses + 1, 5)
    paused = paused || ["layout", "other", "empty"].contains(reason) || misses >= 3
    retryAfter = now.addingTimeInterval(paused ? 1.5 : 0.18)
  }
}

final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let side = Sidebar(), bar = SearchView(), art = SiteArt(), client = Client()
  // An all-profile search can take hundreds of milliseconds. Keep tab
  // actions independent so a click never waits behind the search read.
  let commands = Client()
  var queuedFocus: Site?
  var alternate = [Int: Sidebar.Session]()
  var operation = 0
  var recovery = ReadRecovery()
  var nativeSidebar = UserDefaults.standard.bool(forKey: "useDiaSidebar")
  lazy var rail = Popup(side, false)
  lazy var panel = Popup(bar, true)
  var status: NSStatusItem!
  let shortcuts = Shortcuts()
  var waitingForKeys = false
  var pendingMode: BarMode?
  var monitor: Timer?
  var binding: Plane?, pid: pid_t = 0, revision = 0
  var visible = false, reading = false, acting = false, fetchAll = false
  var nextRead = Date.distantPast, fullRead = Date.distantPast
  var width: CGFloat = UserDefaults.standard.double(forKey: "railWidth")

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
    shortcuts.invoke = { [weak self] mode in self?.shortcut(mode) }
    side.art = art
    bar.art = art
    art.refresh = { [weak self] in
      self?.side.needsDisplay = true
      self?.bar.needsDisplay = true
    }
    side.act = { [weak self] action in self?.handle(action) }
    side.enteredAddress = { [weak self] in
      guard let self, self.visible, !self.nativeSidebar else { return }
      self.nextRead = .distantPast
      self.tick()
    }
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
      if let tab = self.bar.editing {
        self.action("navigate", tab.profile, tab.id, u)
      } else {
        self.action("new", self.bar.snap.profile, "", u)
      }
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
      "Connect the front regular Dia window. ArcLook uses macOS Automation to read tab titles and URLs, switch tabs and profiles, and open or close tabs. It can match folders from your Arc sidebar and use saved site icons locally. Dia keeps its toolbar and updater. ⌘T starts a new tab and ⌘L edits the current address.\n\nKeep the native sidebar visible. Drag the right edge of ArcLook to fit. Switch to Dia’s native sidebar or quit from the menu bar."
    a.addButton(withTitle: "Connect to Dia")
    a.addButton(withTitle: "Quit")
    let options = NSButton(
      checkboxWithTitle: "Use local Arc themes, folders and cached Dia and Arc icons", target: nil,
      action: nil)
    options.sizeToFit()
    options.state = .on
    let both = NSButton(
      checkboxWithTitle: "Connect both visible windows (regular windows only)", target: nil,
      action: nil)
    both.state = .off
    both.sizeToFit()
    if let app = browser(), regularPair(app.processIdentifier).count == 2 {
      let group = NSStackView(views: [options, both])
      group.orientation = .vertical
      group.alignment = .leading
      group.spacing = 6
      group.frame.size = NSSize(
        width: max(options.frame.width, both.frame.width),
        height: options.frame.height + both.frame.height + 6)
      a.accessoryView = group
    } else {
      a.accessoryView = options
    }
    NSApp.activate(ignoringOtherApps: true)
    if a.runModal() == .alertFirstButtonReturn {
      art.useSaved = options.state == .on
      connect(pair: both.state == .on)
    } else {
      NSApp.terminate(nil)
    }
  }
  func applicationWillTerminate(_ notification: Notification) { shortcuts.update([]) }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func entry(_ title: String, _ action: Selector? = nil) {
      let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
      it.target = self
      menu.addItem(it)
    }
    entry("ArcLook  ·  " + state)
    menu.addItem(.separator())
    if visible {
      entry("Search tabs", #selector(newTab))
      entry("Edit current address", #selector(location))
    }
    entry("Connect front Dia window", #selector(attach))
    if let app = browser(), regularPair(app.processIdentifier).count == 2 {
      entry("Connect both regular Dia windows", #selector(pairWindows))
    }
    if binding != nil { entry("Disconnect from Dia", #selector(disconnect)) }
    for mode in BarMode.allCases {
      let option =
        mode.enabled ? "Give " + mode.label + " back to Dia" : "Use " + mode.label + " for ArcLook"
      entry(option, mode == .newTab ? #selector(toggleNewTab) : #selector(toggleLocation))
      if visible && mode.enabled && !shortcuts.registered(mode) {
        entry(mode.label + " unavailable")
      }
    }
    entry(
      art.useSaved ? "Turn off local artwork and folders" : "Use Arc folders and local site icons",
      #selector(toggleArt))
    entry(
      nativeSidebar ? "Use ArcLook sidebar" : "Use Dia’s native sidebar", #selector(toggleSidebar))
    if !nativeSidebar { entry("Reset sidebar width", #selector(resetWidth)) }
    menu.addItem(.separator())
    entry("Quit ArcLook", #selector(quit))
  }
  @objc func toggleSidebar() {
    side.pointer = NSPoint(x: -100, y: -100)
    nativeSidebar.toggle()
    UserDefaults.standard.set(nativeSidebar, forKey: "useDiaSidebar")
    position()
  }
  @objc func resetWidth() {
    width = 254
    UserDefaults.standard.removeObject(forKey: "railWidth")
    position()
  }
  @objc func quit() { NSApp.terminate(nil) }
  @objc func toggleNewTab() {
    BarMode.newTab.toggle()
    syncKeys()
  }
  @objc func toggleLocation() {
    BarMode.location.toggle()
    syncKeys()
  }
  func syncKeys() {
    let enabled = (visible || waitingForKeys) && match() != nil
    shortcuts.update(enabled ? Set(BarMode.allCases.filter { $0.enabled }) : [])
    side.showsNewTabHint = shortcuts.registered(.newTab)
    side.needsDisplay = true
  }
  @objc func toggleArt() {
    art.useSaved.toggle()
    art.clear()
    for id in Array(alternate.keys) {
      alternate[id]?.layouts.removeAll()
      alternate[id]?.folded.removeAll()
    }
    side.styles = art.useSaved ? .fromDisk() : ArcStyles()
    side.needsDisplay = true
  }
  @objc func disconnect() {
    revision += 1
    binding = nil
    alternate.removeAll()
    recovery = ReadRecovery()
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
  @objc func attach() { connect(pair: false) }
  @objc func pairWindows() { connect(pair: true) }
  func connect(pair: Bool) {
    disconnect()
    guard let app = browser(), verified(app), let front = plane(app.processIdentifier) else {
      problem(
        "Open the official Dia in Applications and show a regular browser window with the sidebar visible."
      )
      return
    }
    pid = app.processIdentifier
    let rev = revision
    let windows = pair ? regularPair(pid) : []
    if pair && (windows.count != 2 || windows.first != front.id) {
      problem("Show both regular Dia windows or connect one window.")
      return
    }
    state = "Connecting…"
    app.activate(options: [])
    if art.useSaved { side.styles = ArcStyles.fromDisk() }
    client.request(pair ? "pair" : "attach", Snapshot()) { [weak self] res in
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
      if pair {
        guard let other = res.pairedWindow, regularPair(self.pid) == windows else {
          self.problem(
            "Both regular windows must stay visible and share profiles. Try connecting one window.")
          return
        }
        self.alternate[windows[1]] = Sidebar.Session(snap: Snapshot(window: other))
      }
      self.side.snap = snap
      self.binding = front
      self.nextRead = .distantPast
      self.state = "Ready"
      app.activate(options: [])
      self.tick()
    }
  }
  func hide() {
    pendingMode = nil
    queuedFocus = nil
    side.pointer = NSPoint(x: -100, y: -100)
    side.pendingID = nil
    waitingForKeys = false
    shortcuts.update([])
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
    guard let bound = binding else { return }
    if !alternate.isEmpty, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
      let front = plane(pid), front.id != bound.id,
      let session = alternate.removeValue(forKey: front.id)
    {
      // Keep the two lists separate. Ignore any late replies for the previous window.
      revision += 1
      alternate[bound.id] = side.saveSession()
      recovery = ReadRecovery()
      if session.snap.tabs.isEmpty || !visible || front.fillsDisplay {
        hide()
      } else {
        dismiss()
        pendingMode = nil
        queuedFocus = nil
      }
      reading = false
      acting = false
      binding = front
      side.restore(session)
      position()
      nextRead = .distantPast
    }
    guard let b = match() else {
      hide()
      state = "Paused"
      if browser()?.processIdentifier != pid { disconnect() }
      return
    }
    if Date() < recovery.retryAfter { return }
    if visible && !nativeSidebar && !b.fillsDisplay && !rail.isVisible { position() }
    // A user can hit ⌘T immediately after returning to the browser. Capture the
    // intent now and show it only after we have a fresh snapshot of this window.
    if !visible && !waitingForKeys && !recovery.paused {
      // Reuse the last frame for this exact window when focus returns.
      // No waiting on Apple Events before reattaching the same sidebar.
      if !side.snap.tabs.isEmpty && !b.fillsDisplay {
        binding = b
        visible = true
        nextRead = .distantPast
        state = "Connected"
        position()
        syncKeys()
      }
    }
    if !visible && !waitingForKeys && !recovery.paused {
      waitingForKeys = true
      syncKeys()
    }
    if !visible || binding?.rect != b.rect {
      nextRead = .distantPast
      binding = b
      position()
      if panel.isVisible { positionSearch() }
    }
    if !reading && !acting && (Date() >= nextRead || !visible || fetchAll) {
      let rev = revision
      let issue = operation
      let hoverID = side.hoverID
      let wide = fetchAll
      let check =
        !wide && visible && !side.addressHovered && fullRead > Date()
        && nextRead != Date.distantPast
      fetchAll = false
      reading = true
      nextRead = Date().addingTimeInterval(0.55)
      client.request(
        wide ? "search" : check ? "check" : "snapshot", side.snap, side.snap.profile,
        side.snap.activeID, String(side.snap.current.count)
      ) { [weak self] res in
        guard let self, self.revision == rev else { return }
        self.reading = false
        guard self.match() != nil, !self.acting, self.operation == issue else { return }
        if res.state == "same" && self.visible {
          self.recovery = ReadRecovery()
          return
        }
        guard let s = res.snapshot, s.window == self.side.snap.window, res.state == "ok" else {
          if res.state == "private" || res.state == "error -1743" {
            self.disconnect()
            self.state = "Reconnect · " + res.state
            return
          }
          self.side.invalidateAddress()
          self.recovery.failed(res.state == "ok" ? "other" : res.state)
          if self.recovery.paused {
            self.hide()
            self.state = "Waiting for Dia"
          }
          self.nextRead = .distantPast
          return
        }
        self.recovery = ReadRecovery()
        self.fullRead = Date().addingTimeInterval(4)
        // An all-profile result belongs only to the search panel. Toggling
        // search must never rebuild the sidebar or reorder its rows.
        var local = s
        local.tabs = s.current
        if self.side.snap != local {
          self.side.snap = local
          for site in local.tabs { _ = self.art.image(site) }
        }
        // An old request cannot populate a later hover, even in the same tab.
        self.side.receivedAddress(hoverID)
        if self.panel.isVisible {
          if self.bar.snap.profile != s.profile
            || (self.bar.mode == .location && self.bar.snap.activeID != s.activeID)
          {
            self.dismiss()
          } else if wide {
            if self.bar.mode == .location && !self.bar.didEdit
              && self.bar.editing?.address
                != s.current.first(where: { $0.id == s.activeID })?.address
            {
              self.bar.prepare(.location, snapshot: s)
              self.bar.field.selectText(nil)
            } else {
              self.bar.snap = s
              self.bar.refresh(true)
            }
          }
        }
        if !self.visible {
          self.visible = true
          self.waitingForKeys = false
          self.state = "Connected"
          self.position()
          self.syncKeys()
          if let mode = self.pendingMode {
            self.pendingMode = nil
            self.shortcut(mode)
          }
        }
      }
    }
  }
  func position() {
    guard let window = binding else { return }
    guard visible, !nativeSidebar, !window.fillsDisplay else {
      if rail.isVisible { rail.orderOut(nil) }
      return
    }
    let f = window.rect
    let frame = Box(
      x: f.minX + 1, y: f.minY + 2, width: min(width, f.width * 0.46),
      height: f.height - 45)
    if rail.frame != frame { rail.setFrame(frame, display: true) }
    if !rail.isVisible && match() != nil {
      rail.orderFrontRegardless()
    }
  }
  func positionSearch() {
    guard let r = binding?.rect else { return }
    let w = min(766, r.width - 44)
    let h = bar.fullHeight
    let x = r.midX - w / 2
    let y = min(r.maxY - 48, r.midY + 169)
    panel.setFrame(
      Box(x: round(x), y: max(r.minY + 8, round(y - h)), width: w, height: h), display: true)
  }
  @objc func newTab() { show(.newTab) }
  @objc func location() { show(.location) }
  func shortcut(_ mode: BarMode) {
    guard match() != nil, mode.enabled else { return }
    guard visible else {
      if waitingForKeys { pendingMode = pendingMode == mode ? nil : mode }
      return
    }
    if panel.isVisible && bar.mode == mode { dismiss() } else { show(mode) }
  }
  func show(_ mode: BarMode) {
    guard visible, match() != nil, !acting else { return }
    bar.palette = side.palette
    bar.prepare(mode, snapshot: side.snap)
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
    bar.clear()
    fetchAll = false
  }
  func action(_ op: String, _ index: Int, _ id: String = "", _ url: String = "") {
    guard !acting, match() != nil else { return }
    let rev = revision
    operation += 1
    side.invalidateAddress()
    dismiss()
    acting = true
    commands.request(op, side.snap, index, id, url) { [weak self] res in
      guard let self, self.revision == rev else { return }
      self.acting = false
      self.nextRead = .distantPast
      if res.state == "done", op == "focus", index == self.side.snap.profile {
        self.side.snap.activeID = id
      }
      if let target = self.queuedFocus, self.match() != nil {
        self.queuedFocus = nil
        self.action("focus", target.profile, target.id)
        return
      }
      self.queuedFocus = nil
      self.side.pendingID = nil
      if res.state != "done" {
        NSSound.beep()
        self.state = "Refresh · " + res.state
      }
      self.tick()
    }
  }
  func handle(_ action: Intent) {
    switch action {
    case .focus(let site):
      guard match() != nil else { return }
      if site.profile == side.snap.profile { side.pendingID = site.id }
      if acting {
        // Never drop the last click of a rapid sequence.
        queuedFocus = site
      } else {
        self.action("focus", site.profile, site.id)
      }
    case .close(let site): self.action("close", site.profile, site.id)
    case .show(let mode): show(mode)
    case .choose(let number): self.action("profile", number)
    case .foldFolder(let path):
      if side.folded.contains(path) { side.folded.remove(path) } else { side.folded.insert(path) }
      side.needsDisplay = true
    case .copy:
      guard !acting else { return }
      if let t = side.snap.current.first(where: { $0.id == side.snap.activeID }), !t.host.isEmpty {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t.address, forType: .string)
      }
    case .menu: status.button?.performClick(nil)
    default: break
    }
  }
}
