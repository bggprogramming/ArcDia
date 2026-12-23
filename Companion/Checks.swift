import AppKit
import Carbon.HIToolbox
import SQLite3

@main struct Checks {
  // Route a command only to this test process. There is no system key injection.
  static func send(_ mode: BarMode) -> OSStatus {
    var event: EventRef?
    guard
      CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        == noErr,
      let event
    else { fatalError("Could not create test event") }
    defer { ReleaseEvent(event) }
    var id = EventHotKeyID(signature: Shortcuts.signature, id: mode.rawValue)
    precondition(
      SetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        MemoryLayout<EventHotKeyID>.size, &id) == noErr)
    return SendEventToEventTarget(event, GetApplicationEventTarget())
  }
  // A redirect stored yesterday should not replace the usual site mark.
  // Use only temporary test databases with synthetic image data.
  static func iconChecks() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    func fixture(_ browser: String, _ mappings: String) {
      let profile = root.appendingPathComponent(browser + "/User Data/Default")
      try! FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
      let dbURL = profile.appendingPathComponent("Favicons")
      var db: OpaquePointer?
      precondition(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
      defer { sqlite3_close(db) }
      func run(_ sql: String) { precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK) }
      run("CREATE TABLE icon_mapping(page_url TEXT, icon_id INTEGER)")
      run(
        "CREATE TABLE favicon_bitmaps(icon_id INTEGER, image_data BLOB, width INTEGER, last_updated INTEGER)"
      )
      run("INSERT INTO icon_mapping VALUES " + mappings)
      for size in [12, 16, 20] {
        let rep = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB,
          bytesPerRow: 0, bitsPerPixel: 0)!
        let data = rep.representation(using: .png, properties: [:])!
        let blob = data.map { String(format: "%02x", $0) }.joined()
        run("INSERT INTO favicon_bitmaps VALUES (\(size),x'\(blob)',\(size),\(size))")
      }
    }
    fixture(
      "Dia",
      "('https://demo.invalid/',12),('https://demo.invalid/a',12),('https://demo.invalid/redirect',20)"
    )
    fixture("Arc", "('https://demo.invalid/arc',16)")
    func size(_ address: String) -> Int? {
      let row = Site(
        id: "1", title: "Sample", address: address, profile: 1, pinned: false, favorite: false)
      return SiteArt.read(IconKey(row)!, base: root)?.width
    }
    assert(size("https://demo.invalid/no-match") == 12)
    assert(size("https://demo.invalid/arc#top") == 16)
    assert(size("https://demo.invalid/redirect") == 20)
    assert(size("https://demo.invalid.other/") == nil)
    print("Exact page, Arc fallback, site icon ranking and origin isolation passed")
  }
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    iconChecks()
    var recovery = ReadRecovery()
    recovery.failed("error -1712")
    assert(!recovery.paused)
    recovery.failed("again")
    assert(!recovery.paused)
    recovery.failed("again")
    assert(recovery.paused && recovery.retryAfter > Date())
    recovery = ReadRecovery()
    recovery.failed("other")
    assert(recovery.paused)
    let sample: [(String, String)] = [
      ("Mail", "mail.google.com"), ("Google", "www.google.com"), ("GitHub", "github.com"),
      ("X", "x.com"), ("Project plan", "docs.google.com"),
      ("Astronomy Picture of the Day", "apod.nasa.gov"), ("How fonts work", "fonts.google.com"),
      ("The tiny web", "github.com"), ("A note about Arc", "github.com"), ("Home / X", "x.com"),
      ("Gmail", "mail.google.com"), ("Notifications / X", "x.com"), ("Explore / X", "x.com"),
    ]
    let sites = sample.enumerated().map { i, p in
      Site(
        id: String(i), title: p.0, address: "https://" + p.1 + "/page" + String(i), profile: 1,
        pinned: (4..<8).contains(i), favorite: i < 4)
    }
    let sampleWindow = Snapshot(
      window: "fiction", profile: 1, names: ["Work", "Studio", "Reading", "Home"], activeID: "8",
      tabs: sites)
    let side = Sidebar(frame: Box(x: 0, y: 0, width: 354, height: 790))
    side.snap = sampleWindow
    var style = SpaceStyle()
    for i in 4...7 {
      style.folders[keyForLink(sites[i].address)] = [i == 4 ? "Projects" : "Read later"]
    }
    side.styles.spaces["Work"] = style
    side.folded.insert(["Work", "Projects"])
    let bar = SearchView(frame: Box(x: 0, y: 0, width: 766, height: 329))
    bar.snap = sampleWindow
    bar.field.stringValue = "x"
    bar.refresh()
    assert(!bar.items.isEmpty && bar.items.count <= 4)
    assert(sampleWindow.search("tiny").first?.id == "7")
    assert(sampleWindow.search("Work Gmail").first?.id == "10")
    assert(sampleWindow.search("docs.google.com").first?.id == "4")
    assert(sampleWindow.search("x.com").contains(where: { $0.id == "9" }))
    assert(targetURL("https://a.example/path?q=x")?.1 == true)
    assert(targetURL("https://user:pass@example.test/") == nil)
    assert(targetURL("file:///etc/passwd") == nil)
    assert(targetURL("javascript://alert(1)") == nil)
    assert(targetURL("arbitrary phrase")?.1 == false)
    assert(targetURL("x.com")?.0 == "https://x.com")
    assert(targetURL("") == nil)
    assert(keyForLink("https://EXAMPLE.com") == "https://example.com/")
    var more = sampleWindow
    more.tabs.append(
      Site(
        id: "elsewhere", title: "Notes", address: "https://docs.example.com", profile: 2,
        pinned: false, favorite: false))
    assert(more.current == sampleWindow.current)
    assert(more.search("studio notes").first?.id == "elsewhere")
    assert(more.search("no-match-available").isEmpty)

    let demoSpace: Object = ["title": "Work", "containerIDs": ["pinned": "top"]]
    let sampleArc: Object = [
      "spaces": [demoSpace],
      "items": [
        ["id": "top", "data": Object(), "childrenIds": ["group"]],
        [
          "id": "group", "title": "Projects", "data": ["list": Object()],
          "childrenIds": ["link", "top"],
        ],
        ["id": "link", "data": ["tab": ["savedURL": sites[4].address]]],
      ],
    ]
    let saved = ArcStyles(["sidebar": ["containers": ["global": sampleArc]]])
    assert(saved.spaces["Work"]?.folders[keyForLink(sites[4].address)] == ["Projects"])
    assert(ArcStyles(["sidebar": ["containers": ["incognito": sampleArc]]]).spaces.isEmpty)

    let art = SiteArt()
    if CommandLine.arguments.contains("--icons") {
      art.useSaved = true
      side.art = art
      bar.art = art
      for item in sites { _ = art.image(item) }
      RunLoop.main.run(until: Date().addingTimeInterval(1.2))
    }
    let output = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") }
    func render(_ v: NSView, _ name: String) {
      let image = NSImage(size: v.frame.size, flipped: true) { r in
        v.draw(r)
        if let search = v as? SearchView {
          label(search.field.stringValue, 50, 32, 330, 18, .black, .medium)
        }
        return true
      }
      let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
      assert(rep.pixelsWide == Int(v.frame.width))
      if let output {
        try! rep.representation(using: .png, properties: [:])!.write(
          to: URL(fileURLWithPath: output + "/" + name + ".png"))
      }
    }
    render(side, "sidebar")
    let reference = side.hit.map { $0.0 }
    let address = side.addressFrame
    side.pointer = NSPoint(x: address.midX, y: address.midY)
    let stale = side.hoverID
    assert(side.addressPreview == nil)
    side.pointer = NSPoint(x: -100, y: -100)
    side.pointer = NSPoint(x: address.midX, y: address.midY)
    side.receivedAddress(stale)
    assert(side.addressPreview == nil)
    side.receivedAddress(side.hoverID)
    assert(side.addressPreview == "github.com")
    render(side, "hover")
    assert(side.hit.map { $0.0 } == reference)
    assert(
      side.hit.contains { r, intent in
        if case .show(.location) = intent { return r == address }
        return false
      })
    for (box, action) in side.hit {
      if case .copy = action {
        let center = NSPoint(x: box.midX, y: box.midY)
        guard let selected = side.hit.last(where: { $0.0.contains(center) }) else {
          fatalError("No copy target")
        }
        if case .copy = selected.1 {} else { fatalError("Copy target obscured") }
      }
    }
    side.pendingID = "1"
    assert(side.addressPreview == nil)
    side.pendingID = nil
    side.pointer = NSPoint(x: -100, y: -100)
    assert(side.addressPreview == nil)
    func preview(_ address: String) -> String? {
      Site(
        id: "1", title: "forged.example", address: address, profile: 1, pinned: false,
        favorite: false
      ).sidebarSite
    }
    assert(preview("https://example.org/somewhere?q=private#here") == "example.org")
    assert(preview("http://localhost:7500/page") == "http://localhost:7500")
    assert(preview("https://a.example:443@test.invalid/") == nil)
    assert(preview("file:///path") == nil)
    print("Sidebar header hover, hit targets, navigation and URL display checks passed")
    // Exercise the AppKit handlers in an offscreen test window, without
    // controlling the mouse or generating system input.
    let window = NSWindow(
      contentRect: side.bounds, styleMask: .borderless,
      backing: .buffered, defer: false)
    window.contentView = side
    var edited = false
    var entered = 0
    side.act = { if case .show(.location) = $0 { edited = true } }
    side.enteredAddress = { entered += 1 }
    func event(_ type: NSEvent.EventType, _ local: NSPoint) -> NSEvent {
      NSEvent.mouseEvent(
        with: type, location: side.convert(local, to: nil), modifierFlags: [],
        timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
        clickCount: 1, pressure: 1)!
    }
    let center = NSPoint(x: address.minX + 18, y: address.midY)
    side.mouseMoved(with: event(.mouseMoved, center))
    assert(side.addressHovered && entered == 1)
    side.receivedAddress(side.hoverID)
    side.mouseDown(with: event(.leftMouseDown, center))
    assert(edited && entered == 1 && side.addressPreview == "github.com")
    side.mouseMoved(with: event(.mouseMoved, NSPoint(x: 10, y: 400)))
    assert(!side.addressHovered && side.addressPreview == nil)
    side.mouseExited(with: event(.mouseMoved, NSPoint(x: -2, y: 400)))
    assert(!side.bounds.contains(side.pointer))
    window.contentView = nil
    side.enteredAddress = nil
    side.act = nil
    print("Offscreen AppKit hover, click to edit and pointer exit passed")
    let firstRows = side.rows.map { $0.id }
    let pinnedPaths = side.paths
    assert(pinnedPaths["4"] == ["Projects"] && pinnedPaths["7"] == ["Read later"])
    // A newly selected tab is sometimes reported first. Navigation also
    // changes the URL of a pin. Neither should move any hit target.
    var changed = sampleWindow
    changed.tabs[4] = Site(
      id: "4", title: "Redirected", address: "https://example.org/new",
      profile: 1, pinned: true, favorite: false)
    for i in 0..<60 {
      changed.tabs.insert(changed.tabs.removeLast(), at: 0)
      changed.activeID = String(i % sites.count)
      side.snap = changed
      side.pendingID = String((i + 1) % sites.count)
      assert(side.selection == side.pendingID)
      side.pendingID = nil
      assert(side.selection == changed.activeID)
      let canvas = NSImage(size: side.frame.size)
      canvas.lockFocus()
      side.draw(side.bounds)
      canvas.unlockFocus()
      assert(side.rows.map { $0.id } == firstRows && side.paths == pinnedPaths)
      assert(side.hit.map { $0.0 } == reference)
    }
    side.snap = more
    assert(side.rows == sites)
    side.offset = 35
    var second = more
    second.profile = 2
    second.activeID = "elsewhere"
    side.snap = second
    assert(side.rows.count == 1 && side.paths.isEmpty && side.offset == 0)
    side.snap = sampleWindow
    assert(side.offset == 35 && side.folded.contains(["Work", "Projects"]))
    let memory = side.saveSession()
    var unrelated = sampleWindow
    unrelated.window = "another"
    unrelated.tabs = []
    side.snap = unrelated
    assert(side.folded.isEmpty && side.rows.isEmpty)
    side.restore(memory)
    assert(
      side.rows == sites && side.paths == pinnedPaths && side.offset == 35
        && side.folded.contains(["Work", "Projects"]))
    side.offset = 0
    var replaced = sampleWindow
    replaced.tabs.removeLast()
    replaced.tabs.insert(
      Site(
        id: "insert", title: "New", address: "https://www.example.org", profile: 1, pinned: false,
        favorite: false), at: 8)
    side.snap = replaced
    assert(side.rows[8].id == "insert" && !side.rows.contains { $0.id == "12" })
    side.snap = sampleWindow
    let raw = Site(
      id: "test", title: "example.org/login?test=hidden",
      address: "https://example.org/login?test=hidden#anchor", profile: 1, pinned: false,
      favorite: false)
    assert(
      raw.label == "example.org" && IconKey(raw)?.page == "https://example.org/login?test=hidden")
    for address in ["file:///example", "https://example.com@other.example/", "javascript:bad"] {
      assert(
        IconKey(
          Site(
            id: "t", title: "sample", address: address, profile: 1, pinned: false, favorite: false))
          == nil)
    }
    let clean = Site(
      id: "test", title: "[Arc View] Demo", address: "https://example.org/", profile: 1,
      pinned: false, favorite: false)
    assert(clean.label == clean.title)
    print(
      "60 reordered selections, pinned folders, scroll, profile changes, URL labels and icon keys passed"
    )
    render(bar, "bar")
    assert(side.hit.count > 10)
    var target = ""
    bar.act = { intent in if case .focus(let site) = intent { target = site.id } }
    bar.performSelection()
    assert(target == bar.items[0].id)
    bar.field.stringValue = "another test query"
    bar.refresh()
    bar.go = { target = $0 }
    bar.performSelection()
    assert(target == "another test query")
    assert(targetURL("javascript:alert(0)") == nil)
    assert(targetURL("data:text/plain,test") == nil)
    assert(targetURL("file:/Users/example") == nil)
    assert(targetURL("localhost:8000/test")?.1 == true)
    assert(
      side.hit.contains {
        if case .show(.location) = $0.1 { return true }
        return false
      })
    assert(
      side.hit.contains {
        if case .show(.newTab) = $0.1 { return true }
        return false
      })
    let keys = Shortcuts()
    var calls = [BarMode]()
    keys.invoke = { mode in
      calls.append(mode)
      bar.prepare(mode, snapshot: sampleWindow)
    }
    keys.update([.location, .newTab])
    assert(keys.registered(.newTab) && keys.registered(.location))
    let openTab = send(.newTab)
    let tabValue = bar.query
    let editAddress = send(.location)
    let editValue = bar.query
    keys.update([.newTab])
    assert(!keys.registered(.location) && keys.registered(.newTab))
    _ = send(.location)
    keys.update([])
    _ = send(.newTab)
    assert(!keys.registered(.location) && !keys.registered(.newTab))
    assert(openTab == noErr && editAddress == noErr && calls == [.newTab, .location])
    assert(tabValue.isEmpty && editValue == sites[8].address && bar.editing?.id == "8")
    bar.frame.size.height = bar.fullHeight
    render(bar, "location")
    bar.field.stringValue = "x.com"
    bar.refresh()
    assert(bar.selection == bar.items.count && !bar.items.isEmpty)
    bar.performSelection()
    assert(target == "x.com")
    var cancelled = false
    bar.cancel = { cancelled = true }
    let editor = NSTextView()
    for cmd in [
      #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)),
      #selector(NSResponder.cancelOperation(_:)),
    ] {
      assert(bar.control(bar.field, textView: editor, doCommandBy: cmd))
    }
    assert(target == bar.items[0].id && cancelled)
    bar.clear()
    assert(bar.editing == nil && bar.field.stringValue.isEmpty && bar.snap.tabs.isEmpty)
    side.frame.size = NSSize(width: 185, height: 394)
    side.styles.spaces["Work"]?.palette = Palette(
      stops: [rgb(0x25253a), rgb(0x22302c)], accent: rgb(0x8dbabc), selected: rgb(0x37445a),
      dark: true)
    render(side, "narrow")
    side.pointer = NSPoint(x: side.addressFrame.minX + 10, y: side.addressFrame.midY)
    side.receivedAddress(side.hoverID)
    render(side, "narrow-hover")
    assert(side.limit > 0)
    let data = try! JSONEncoder().encode(sampleWindow)
    let decoded = try! JSONDecoder().decode(Snapshot.self, from: data)
    assert(decoded == sampleWindow)
    print(
      "Sidebar, both shortcut handlers, tab and address modes, URL validation and transport passed"
    )
  }
}
