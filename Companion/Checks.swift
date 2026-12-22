import AppKit

@main struct Checks {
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
    render(side, "sidebar")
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
      "Sidebar, compact layout, keyboard query, host matching, profiles, URL validation and transport passed"
    )
  }
}
