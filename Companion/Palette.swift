import AppKit
import ImageIO
import SQLite3

typealias Object = [String: Any]
func rgb(_ n: UInt32, _ a: CGFloat = 1) -> NSColor {
  NSColor(
    srgbRed: CGFloat(n >> 16 & 255) / 255, green: CGFloat(n >> 8 & 255) / 255,
    blue: CGFloat(n & 255) / 255, alpha: a)
}
func color(_ v: Any?) -> NSColor? {
  guard let x = v as? Object, let r = x["red"] as? Double, let g = x["green"] as? Double,
    let b = x["blue"] as? Double,
    [r, g, b].allSatisfy({ (0...1).contains($0) })
  else { return nil }
  return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
}
struct Palette {
  var stops = [rgb(0xefeede), rgb(0xe5efdf)]
  var accent = rgb(0x5e5a2c), selected = rgb(0xaeac95)
  var dark = false
  var ink: NSColor { dark ? rgb(0xfbfafa) : rgb(0x221f19) }
  var chip: NSColor { dark ? rgb(0xffffff, 0.15) : rgb(0xffffff, 0.88) }
  static func fallback(_ number: Int) -> Palette {
    let palettes: [(UInt32, UInt32, UInt32, UInt32)] = [
      (0xefeede, 0xe5efdf, 0x5e5a2c, 0xaeac95), (0xe7e2fb, 0xf7e4ef, 0x675788, 0x9f96c9),
      (0xffebdf, 0xf1e2d3, 0x764334, 0xcda487), (0xe3eefc, 0xebe7fb, 0x345476, 0x96b7d4),
      (0xdceee6, 0xe4f0f2, 0x356354, 0x9dbcb1), (0xf5dfdf, 0xf5e7d5, 0x774e50, 0xd3a9a0),
    ]
    let v = palettes[max(0, number - 1) % palettes.count]
    return Palette(stops: [rgb(v.0), rgb(v.1)], accent: rgb(v.2), selected: rgb(v.3))
  }
}
struct SpaceStyle {
  var palette: Palette?
  var folders = [String: [String]]()
}
func keyForLink(_ raw: String) -> String {
  guard var c = URLComponents(string: raw), let host = c.host,
    ["https", "http"].contains(c.scheme?.lowercased() ?? "")
  else { return "" }
  c.host = host.lowercased()
  if c.path.isEmpty { c.path = "/" }
  return c.string ?? ""
}
struct ArcStyles {
  var spaces = [String: SpaceStyle]()
  static func fromDisk() -> ArcStyles {
    let f = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Application Support/Arc/StorableSidebar.json")
    guard let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]),
      v.isSymbolicLink != true, (v.fileSize ?? 0) <= 64 * 1024 * 1024,
      let data = try? Data(contentsOf: f),
      let root = try? JSONSerialization.jsonObject(with: data) as? Object
    else { return ArcStyles() }
    return ArcStyles(root)
  }
  init(_ root: Object = [:]) {
    guard let container = (root["sidebar"] as? Object)?["containers"] else { return }
    var groups = [Object]()
    if let c = container as? [Any] {
      for i in c.indices where i > 0 && (c[i - 1] as? Object)?["global"] != nil {
        if let g = c[i] as? Object { groups.append(g) }
      }
    } else if let g = (container as? Object)?["global"] as? Object {
      groups = [g]
    }
    func entries(_ value: Any?) -> [Object] {
      let a = (value as? [Any]) ?? Array((value as? Object ?? [:]).values)
      return a.compactMap { $0 as? Object }
    }
    for g in groups {
      var items = [String: Object]()
      for i in entries(g["items"]) { if let k = i["id"] as? String { items[k] = i } }
      for space in entries(g["spaces"]) {
        guard let title = space["title"] as? String else { continue }
        var style = SpaceStyle()
        if let window = (space["customInfo"] as? Object)?["windowTheme"] as? Object {
          func path(_ source: Object, _ text: String) -> Object {
            text.split(separator: ".").reduce(source) { $0[String($1)] as? Object ?? [:] }
          }
          let bg = path(window, "background.single._0")
          let mode = bg["contentOverBackgroundAppearance"] as? String ?? "light"
          let gradient = path(bg, "style.color._0.blendedGradient._0")
          let semantic = path(window, "semanticColorPalette.appearanceBased." + mode)
          let stops = (gradient["baseColors"] as? [Any] ?? []).compactMap { color($0) }
          if (1...3).contains(stops.count) {
            style.palette = Palette(
              stops: stops, accent: color(semantic["maxContrastColor"]) ?? rgb(0x65579a),
              selected: color(semantic["focus"]) ?? rgb(0xbdb2d9), dark: mode == "dark")
          }
        }
        var seen = Set<String>()
        func walk(_ id: String, _ path: [String]) {
          guard path.count < 9, seen.insert(id).inserted, let row = items[id],
            let data = row["data"] as? Object
          else { return }
          var next = path
          if data["list"] != nil {
            next.append(row["title"] as? String ?? "Folder")
          }
          if let raw = (data["tab"] as? Object)?["savedURL"] as? String, !next.isEmpty {
            let key = keyForLink(raw)
            if !key.isEmpty { style.folders[key] = next }
          }
          for k in row["childrenIds"] as? [String] ?? [] { walk(k, next) }
        }
        let ids = space["newContainerIDs"] ?? space["containerIDs"]
        if let pairs = ids as? [Any] {
          for i in pairs.indices where i > 0 && (pairs[i - 1] as? Object)?["pinned"] != nil {
            if let key = pairs[i] as? String { walk(key, []) }
          }
        } else if let key = (ids as? Object)?["pinned"] as? String {
          walk(key, [])
        }
        spaces[title] = style
      }
    }
  }
}

struct IconKey: Hashable {
  let page: String
  let origin: String

  init?(_ site: Site) {
    guard var url = URLComponents(string: site.address), let host = url.host, !host.isEmpty,
      let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
      url.user == nil, url.password == nil
    else { return nil }
    url.scheme = scheme
    url.host = host.lowercased()
    url.fragment = nil
    if url.path.isEmpty { url.path = "/" }
    guard let page = url.string else { return nil }
    self.page = page
    url.path = "/"
    url.query = nil
    guard let origin = url.string else { return nil }
    self.origin = origin
  }
}

final class SiteArt {
  private let images = NSCache<NSString, NSImage>()
  private var pending = Set<IconKey>(), checked = [IconKey: Date]()
  private var generation = 0
  private let queue = DispatchQueue(label: "arc.look.icons", qos: .utility)
  var refresh: (() -> Void)?
  var useSaved = false
  init() { images.countLimit = 400 }
  func clear() {
    generation += 1
    pending.removeAll()
    images.removeAllObjects()
    checked.removeAll()
  }
  func image(_ site: Site) -> NSImage? {
    guard useSaved, let key = IconKey(site) else { return nil }
    let name = ("page:" + key.page) as NSString
    if let hit = images.object(forKey: name) { return hit }
    // Keep the previous image for this origin while looking up a more
    // specific page icon. Never reuse a tab's image across origins.
    let origin = ("site:" + key.origin) as NSString
    let previous = images.object(forKey: origin)
    if pending.contains(key) || (checked[key]?.timeIntervalSinceNow ?? -120) > -60 {
      return previous
    }
    let revision = generation
    pending.insert(key)
    queue.async { [weak self] in
      let mark = Self.read(key)
      DispatchQueue.main.async {
        guard let self, self.generation == revision else { return }
        self.pending.remove(key)
        guard self.useSaved else { return }
        if let mark {
          let image = Self.badge(mark)
          self.images.setObject(image, forKey: ("page:" + key.page) as NSString)
          self.images.setObject(image, forKey: ("site:" + key.origin) as NSString)
          self.refresh?()
        } else {
          if self.checked.count >= 400 { self.checked.removeAll() }
          self.checked[key] = Date()
        }
      }
    }
    return previous
  }
  // White marks on transparent backgrounds need their own dark plate.
  static func badge(_ image: CGImage) -> NSImage {
    var pixels = [UInt8](repeating: 0, count: 16 * 16 * 4)
    pixels.withUnsafeMutableBytes { raw in
      let bitmap = CGContext(
        data: raw.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          | CGBitmapInfo.byteOrder32Big.rawValue)
      bitmap?.draw(image, in: Box(x: 0, y: 0, width: 16, height: 16))
    }
    var solid = 0
    var white = 0
    for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 64 {
      solid += 1
      if Int(min(pixels[i], pixels[i + 1], pixels[i + 2])) * 5 > Int(pixels[i + 3]) * 4 {
        white += 1
      }
    }
    let dark = solid > 0 && white * 10 > solid * 9
    let mark = NSImage(cgImage: image, size: NSSize(width: 20, height: 20))
    return NSImage(size: mark.size, flipped: false) { rect in
      let pad: CGFloat = dark ? 1.75 : 0
      if dark { roundBox(rect, 4, rgb(0x262629)) }
      mark.draw(
        in: rect.insetBy(dx: pad, dy: pad), from: .zero, operation: .sourceOver, fraction: 1)
      return true
    }
  }
  // The same host can serve multiple apps. Use its exact page in Dia
  // first, then an exact Arc match, then the most common icon on this site.
  // A recent redirect can leave another site’s artwork in the same cache.
  static func read(
    _ key: IconKey,
    base: URL = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support")
  ) -> CGImage? {
    let fm = FileManager.default
    var files = [URL]()
    for browser in ["Dia", "Arc"] {
      let root = base.appendingPathComponent(browser + "/User Data")
      for dir in ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
      where dir == "Default" || dir.hasPrefix("Profile ") {
        let profile = root.appendingPathComponent(dir)
        let url = profile.appendingPathComponent("Favicons")
        guard (try? profile.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false,
          let attrs = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
          attrs.isSymbolicLink == false, attrs.isRegularFile == true
        else { continue }
        files.append(url)
      }
    }
    for exact in [true, false] {
      let condition = exact ? "page_url=?1" : "page_url>=?1 AND page_url<?2"
      let sql = """
        SELECT b.image_data FROM (
          SELECT icon_id, count(*) AS uses FROM icon_mapping WHERE \(condition)
          GROUP BY icon_id ORDER BY uses DESC LIMIT 6
        ) AS ranked JOIN favicon_bitmaps b ON b.icon_id=ranked.icon_id
        WHERE length(b.image_data) BETWEEN 1 AND 1048576
        ORDER BY ranked.uses DESC,b.width DESC,b.last_updated DESC LIMIT 6
        """
      for url in files {
        var db: OpaquePointer?
        var st: OpaquePointer?
        defer {
          sqlite3_finalize(st)
          sqlite3_close(db)
        }
        guard
          sqlite3_open_v2(
            url.absoluteString + "?immutable=1", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
            == SQLITE_OK, sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK
        else { continue }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(st, 1, exact ? key.page : key.origin, -1, transient)
        if !exact { sqlite3_bind_text(st, 2, String(key.origin.dropLast()) + "0", -1, transient) }
        while sqlite3_step(st) == SQLITE_ROW {
          guard let bytes = sqlite3_column_blob(st, 0) else { continue }
          let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(st, 0)))
          let opts =
            [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceThumbnailMaxPixelSize: 48,
            ] as CFDictionary
          if let src = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts)
          {
            return image
          }
        }
      }
    }
    return nil
  }
}
