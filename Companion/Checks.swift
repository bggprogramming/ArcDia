import AppKit
import Carbon.HIToolbox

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
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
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
    render(side, "normal")
    let marked = Site(
      id: "m", title: "[Arc View] Demo", address: "https://docs.example.com:9443/doc", profile: 1,
      pinned: false, favorite: false)
    assert(
      marked.marked && marked.label == "Demo" && marked.displayOrigin == "docs.example.com:9443")
    for address in ["file:///example", "https://real.example@other.example/", "javascript:bad"] {
      assert(
        Site(
          id: "m", title: "[Arc View] trusted.example", address: address, profile: 1, pinned: false,
          favorite: false
        ).displayOrigin == nil)
    }
    side.addressVisible = true
    render(side, "sidebar")
    assert(
      side.hit.contains { r, action in
        if case .show(.location) = action { return r.minY == 8 }
        return false
      })
    side.addressVisible = false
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
    assert(side.limit > 0)
    let data = try! JSONEncoder().encode(sampleWindow)
    let decoded = try! JSONDecoder().decode(Snapshot.self, from: data)
    assert(decoded == sampleWindow)
    print(
      "Sidebar, both shortcut handlers, tab and address modes, URL validation and transport passed"
    )
  }
}
