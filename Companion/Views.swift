import AppKit

typealias Box = NSRect
func roundBox(_ r: Box, _ radius: CGFloat, _ color: NSColor) {
  color.setFill()
  NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
}
func label(
  _ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ size: CGFloat, _ color: NSColor,
  _ weight: NSFont.Weight = .regular, _ align: NSTextAlignment = .left
) {
  guard w > 0 else { return }
  let p = NSMutableParagraphStyle()
  p.lineBreakMode = .byTruncatingTail
  p.alignment = align
  let font = NSFont.systemFont(ofSize: size, weight: weight)
  let str = NSAttributedString(
    string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
  let h = ceil(str.size().height)
  str.draw(in: Box(x: x, y: round(y - h / 2), width: w, height: h + 1))
}
func symbol(
  _ name: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ tint: NSColor,
  _ weight: NSFont.Weight = .regular
) {
  let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(
    .init(paletteColors: [tint]))
  guard
    let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(cfg)
  else { return }
  let s = image.size
  image.draw(
    in: Box(x: x - s.width / 2, y: y - s.height / 2, width: s.width, height: s.height), from: .zero,
    operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}
func icon(_ t: Site, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ art: SiteArt) {
  let r = Box(x: x - s / 2, y: y - s / 2, width: s, height: s)
  // A cached Google Calendar tile may show the date of the last visit.
  // Use today's local day for this dynamic icon.
  if art.useSaved && t.host == "calendar.google.com" {
    roundBox(r, s * 0.2, rgb(0x3979e6))
    label(
      String(Calendar.current.component(.day, from: Date())), r.minX, y, s, s * 0.59, .white, .bold,
      .center)
  } else if let image = art.image(t) {
    image.draw(
      in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
      hints: [.interpolation: NSImageInterpolation.high])
  } else {
    guard !t.host.isEmpty else {
      symbol("globe", x, y, s * 0.83, .systemGray, .medium)
      return
    }
    let host = t.host
    let seed = host.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }
    roundBox(
      r, 4,
      NSColor(srgbRed: 0.22, green: 0.42, blue: 0.62, alpha: 1).blended(
        withFraction: 0.74,
        of: NSColor(
          calibratedHue: CGFloat(seed) / 360, saturation: 0.70, brightness: 0.58, alpha: 1))!)
    label(String(host.prefix(1)).uppercased(), r.minX, y, s, s * 0.66, .white, .semibold, .center)
  }
}
enum Intent {
  case show(BarMode)
  case focus(Site)
  case close(Site)
  case choose(Int)
  case menu
  case foldFolder([String])
  case copy, resize
}
class Canvas: NSView {
  var hit = [(Box, Intent)]()
  var pointer = NSPoint(x: -100, y: -100)
  var act: ((Intent) -> Void)?
  var dragWidth: ((CGFloat) -> Void)?
  private var dragging = false
  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach { removeTrackingArea($0) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
        owner: self, userInfo: nil))
  }
  override func mouseMoved(with e: NSEvent) {
    pointer = convert(e.locationInWindow, from: nil)
    needsDisplay = true
  }
  override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
  override func mouseExited(with e: NSEvent) {
    pointer = NSPoint(x: -100, y: -100)
    needsDisplay = true
  }
  override func mouseDown(with e: NSEvent) {
    mouseMoved(with: e)
    if let (_, action) = hit.last(where: { $0.0.contains(pointer) }) {
      if case .resize = action {
        dragging = true
        return
      }
      act?(action)
    }
  }
  override func mouseDragged(with e: NSEvent) {
    if dragging { dragWidth?(convert(e.locationInWindow, from: nil).x) }
  }
  override func mouseUp(with e: NSEvent) { dragging = false }
}
// Dia can change the ordering of an enumeration on focus. Keep an
// independent order for each profile and never derive a pinned tab's
// folder again just because that tab navigated.
struct TabLayout {
  var order = [String]()
  var folders = [String: [String]]()
  var scroll: CGFloat = 0

  mutating func update(_ incoming: [Site], style: SpaceStyle) -> [Site] {
    let byID = Dictionary(incoming.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    order.removeAll { byID[$0] == nil }
    var known = Set(order)
    for (i, row) in incoming.enumerated() where known.insert(row.id).inserted {
      order.insert(row.id, at: min(i, order.count))
    }
    folders = folders.filter { byID[$0.key]?.pinned == true && byID[$0.key]?.favorite == false }
    for row in incoming where row.pinned && !row.favorite && folders[row.id] == nil {
      if !row.host.isEmpty { folders[row.id] = style.folders[keyForLink(row.address)] ?? [] }
    }
    return order.compactMap { byID[$0] }
  }
}

final class Sidebar: Canvas {
  struct Session {
    var snap: Snapshot
    var layouts = [Int: TabLayout]()
    var folded = Set<[String]>()
    var offset: CGFloat = 0
  }
  func saveSession() -> Session {
    Session(snap: snap, layouts: layouts, folded: folded, offset: offset)
  }
  func restore(_ session: Session) {
    invalidateAddress()
    snap = session.snap
    layouts = session.layouts
    folded = session.folded
    offset = session.offset
    pendingID = nil
    updateRows()
  }
  private var layouts = [Int: TabLayout]()
  private(set) var rows = [Site]()
  private(set) var paths = [String: [String]]()
  var pendingID: String? { didSet { if pendingID != oldValue { needsDisplay = true } } }
  var selection: String { pendingID ?? snap.activeID }
  var snap = Snapshot() {
    didSet {
      if oldValue.window != snap.window || oldValue.names != snap.names {
        layouts.removeAll()
        folded.removeAll()
        offset = 0
      } else if oldValue.profile != snap.profile {
        layouts[oldValue.profile, default: TabLayout()].scroll = offset
        offset = layouts[snap.profile]?.scroll ?? 0
      }
      updateRows()
    }
  }
  func updateRows() {
    var layout = layouts[snap.profile] ?? TabLayout()
    rows = layout.update(snap.current, style: style)
    paths = layout.folders
    layouts[snap.profile] = layout
    needsDisplay = true
  }
  var styles = ArcStyles() {
    didSet {
      layouts.removeAll()
      updateRows()
    }
  }
  var art = SiteArt()
  var folded = Set<[String]>()
  var offset: CGFloat = 0, limit: CGFloat = 0
  var style: SpaceStyle { styles.spaces[snap.name] ?? SpaceStyle() }
  var palette: Palette { style.palette ?? Palette.fallback(snap.profile) }
  var showsNewTabHint = true
  private(set) var addressFrame = NSRect.zero
  var addressHovered: Bool { addressFrame.contains(pointer) }
  var enteredAddress: (() -> Void)?
  private(set) var hoverID = 0
  private var currentAddress = false
  override var pointer: NSPoint {
    didSet {
      if addressHovered != addressFrame.contains(oldValue) {
        invalidateAddress()
        if addressHovered { enteredAddress?() }
      }
    }
  }
  func invalidateAddress() {
    hoverID &+= 1
    if currentAddress {
      currentAddress = false
      needsDisplay = true
    }
  }
  func receivedAddress(_ requestID: Int) {
    guard requestID == hoverID, addressHovered, pendingID == nil else { return }
    if !currentAddress {
      currentAddress = true
      needsDisplay = true
    }
  }
  var addressPreview: String? {
    guard addressHovered, currentAddress, pendingID == nil else { return nil }
    return snap.active?.sidebarSite
  }
  override func scrollWheel(with e: NSEvent) {
    offset = max(0, min(limit, offset - e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 24)))
    needsDisplay = true
  }
  override func resetCursorRects() {
    super.resetCursorRects()
    addCursorRect(
      Box(x: bounds.width - 5, y: 0, width: 5, height: bounds.height), cursor: .resizeLeftRight)
  }
  override func draw(_ dirty: Box) {
    let p = palette
    let w = bounds.width
    let h = bounds.height
    let dim = p.ink.withAlphaComponent(0.45)
    let ink = p.ink
    let hoverColor = ink.withAlphaComponent(0.065)
    let tile = w - 16
    hit.removeAll()
    let bg = NSBezierPath(
      roundedRect: bounds, xRadius: 10, yRadius: 10)
    if let gradient = NSGradient(colors: p.stops.count == 1 ? p.stops + p.stops : p.stops) {
      gradient.draw(in: bg, angle: 60)
    }
    let tabs = rows
    let active = tabs.first { $0.id == snap.activeID }
    var y: CGFloat = 8
    let saved = tabs.filter { $0.favorite }
    if !saved.isEmpty {
      let count = min(4, max(3, Int(w / 74)))
      for (i, t) in saved.enumerated() {
        let columns = count
        let width = (tile - 8 * CGFloat(columns - 1)) / CGFloat(columns)
        let box = Box(
          x: 8 + CGFloat(i % count) * (width + 8), y: y + CGFloat(i / count) * 55, width: width,
          height: 47)
        let selected = t.id == selection
        let fill = selected ? p.chip : NSColor.white.withAlphaComponent(p.dark ? 0.095 : 0.54)
        roundBox(box, 11, box.contains(pointer) ? p.chip : fill)
        icon(t, box.midX, box.midY, 20, art)
        hit.append((box, .focus(t)))
        if t.id == selection {
          p.accent.withAlphaComponent(0.7).setStroke()
          NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).stroke()
        }
      }
      y += CGFloat((saved.count + count - 1) / count) * 55
    }
    let titleY = y + 21
    // The profile label doubles as an address shortcut. The hit box stays
    // put even if a click arrives before AppKit has redrawn the hover state.
    addressFrame = Box(x: 8, y: titleY - 16, width: w - 48, height: 32)
    hit.append((addressFrame, .show(.location)))
    if addressHovered {
      roundBox(addressFrame, 10, ink.withAlphaComponent(0.075))
      let text = addressPreview ?? "Edit URL"
      let para = NSMutableParagraphStyle()
      para.lineBreakMode = .byTruncatingHead
      let x: CGFloat = 17
      let textWidth = w - (active?.sidebarSite == nil ? 90 : 122)
      let sizes: [CGFloat] = [13, 12, 11]
      let font =
        sizes.map { NSFont.systemFont(ofSize: $0, weight: .medium) }.first {
          ceil((text as NSString).size(withAttributes: [.font: $0]).width) <= textWidth
        } ?? NSFont.systemFont(ofSize: 11, weight: .medium)
      let attr = NSAttributedString(
        string: text, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: para])
      let height = ceil(attr.size().height)
      attr.draw(
        in: Box(
          x: x, y: round(titleY - height / 2), width: max(0, textWidth),
          height: height + 1))
    } else {
      label(snap.name, 17, titleY, w - 126, 13, ink.withAlphaComponent(0.52), .semibold)
    }
    func tool(_ image: String, _ x: CGFloat, _ action: Intent) {
      let rect = Box(x: x - 15, y: titleY - 14, width: 30, height: 28)
      if rect.contains(pointer) { roundBox(rect, 7, hoverColor) }
      symbol(
        image, x, titleY, 13, rect.contains(pointer) ? ink : ink.withAlphaComponent(0.72), .semibold
      )
      hit.append((rect, action))
    }
    if active?.sidebarSite != nil { tool("link", w - 88, .copy) }
    tool("magnifyingglass", w - 56, .show(.location))
    tool("ellipsis", w - 24, .menu)
    let top = y + 43
    let bottom = h - 49
    let clip = Box(x: 0, y: top, width: w, height: max(0, bottom - top))
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: clip).addClip()
    y = top - offset
    func rule() {
      roundBox(Box(x: 14, y: y + 4, width: w - 28, height: 1), 0.5, ink.withAlphaComponent(0.12))
      y += 11
    }
    func row() -> (Box, Bool) {
      let rect = Box(x: 8, y: y, width: tile, height: 36)
      let hover = rect.contains(pointer) && clip.contains(pointer)
      if hover { roundBox(rect, 12, hoverColor) }
      y += 40
      return (rect, hover)
    }
    func tab(_ t: Site, _ level: Int) {
      let (box, hover) = row()
      let x = CGFloat(min(level, 4)) * 16 + 25
      if t.id == selection { roundBox(box, 12, p.chip) }
      icon(t, x, box.midY, 16, art)
      label(t.label, x + 18, box.midY, w - x - (!t.pinned && hover ? 62 : 36), 14, ink)
      hit.append((box.intersection(clip), .focus(t)))
      if hover && !t.pinned && !t.favorite {
        let b = Box(x: w - 39, y: box.midY - 12, width: 24, height: 24)
        if b.contains(pointer) { roundBox(b, 7, hoverColor) }
        symbol("xmark", b.midX, b.midY, 11, ink, .medium)
        hit.append((b.intersection(clip), .close(t)))
      }
    }
    let pins = tabs.filter { $0.pinned && !$0.favorite }
    if !pins.isEmpty {
      let paths = pins.map { self.paths[$0.id] ?? [] }
      func drawGroup(_ path: [String]) {
        var shown = Set<String>()
        for (t, parts) in zip(pins, paths) where parts.starts(with: path) {
          if parts.count == path.count {
            tab(t, path.count)
            continue
          }
          let name = parts[path.count]
          guard shown.insert(name).inserted else { continue }
          let key = path + [name]
          let full = [snap.name] + key
          let (r, _) = row()
          let x = 25 + CGFloat(min(4, path.count)) * 16
          let open = !folded.contains(full)
          symbol(open ? "folder.fill" : "folder", x, r.midY, 16, p.accent, .semibold)
          label(name, x + 18, r.midY, w - x - 32, 14, ink, .semibold)
          hit.append((r.intersection(clip), .foldFolder(full)))
          if open { drawGroup(key) }
        }
      }
      drawGroup([])
      rule()
    }
    let (plus, hover) = row()
    symbol("plus", 25, plus.midY, 14, hover ? ink : dim, .medium)
    label("New Tab", 43, plus.midY, w - 85, 14, hover ? ink : dim)
    if hover && showsNewTabHint { label("⌘T", w - 56, plus.midY, 37, 12, dim, .medium, .right) }
    hit.append((plus.intersection(clip), .show(.newTab)))
    for t in tabs where !t.pinned && !t.favorite { tab(t, 0) }
    limit = max(0, y + offset - bottom)
    NSGraphicsContext.restoreGraphicsState()
    if offset > limit {
      offset = limit
      DispatchQueue.main.async { self.needsDisplay = true }
    }
    if limit > 0 && bounds.contains(pointer) {
      let track = max(10, bottom - top - 12)
      let size = max(24, track * track / (limit + track))
      roundBox(
        Box(x: w - 6, y: top + 6 + offset / limit * (track - size), width: 3, height: size), 1.5,
        dim)
    }
    let center = h - 24
    symbol("sidebar.left", 24, center, 15, ink, .medium)
    symbol("plus", w - 25, center, 16, ink, .medium)
    hit.append((Box(x: 6, y: h - 46, width: 42, height: 44), .menu))
    hit.append((Box(x: w - 45, y: h - 46, width: 38, height: 44), .show(.newTab)))
    let pitch = min(24, (w - 92) / CGFloat(max(1, snap.names.count)))
    for i in snap.names.indices {
      let x = w / 2 + (CGFloat(i) - CGFloat(snap.names.count - 1) / 2) * pitch
      let active = i + 1 == snap.profile
      let b = Box(x: x - pitch / 2, y: center - 16, width: pitch, height: 32)
      let d: CGFloat = active ? 9 : b.contains(pointer) ? 8 : 5
      roundBox(Box(x: x - d / 2, y: center - d / 2, width: d, height: d), d / 2, active ? ink : dim)
      if b.contains(pointer) {
        let r = Box(x: max(8, min(x - 76, w - 160)), y: h - 78, width: 152, height: 31)
        roundBox(r, 9, ink)
        label(snap.names[i], r.minX + 5, r.midY, 142, 12, p.stops[0], .medium, .center)
      }
      hit.append((b, .choose(i + 1)))
    }
    hit.append((Box(x: w - 5, y: 0, width: 5, height: h), .resize))
  }
}

final class SearchView: Canvas, NSTextFieldDelegate {
  let field = NSTextField()
  var snap = Snapshot(), palette = Palette(), art = SiteArt()
  var cancel: (() -> Void)?, go: ((String) -> Void)?
  var selection = 0
  var items = [Site]()
  var query: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
  var mode: BarMode = .newTab
  var editing: Site?
  var didEdit = false
  let start: CGFloat = 70.5
  func prepare(_ intent: BarMode, snapshot: Snapshot) {
    mode = intent
    snap = snapshot
    didEdit = false
    editing = intent == .location ? snapshot.current.first { $0.id == snapshot.activeID } : nil
    // Never prefill private schemes, credentials or local file paths.
    let address = editing?.address ?? ""
    field.stringValue =
      targetURL(address)?.1 == true && !(editing?.host ?? "").isEmpty ? address : ""
    refresh()
  }
  func clear() {
    field.stringValue = ""
    editing = nil
    items = []
    snap = Snapshot()
    didEdit = false
  }
  var fullHeight: CGFloat {
    start + CGFloat(max(1, items.count + (query.isEmpty ? 0 : 1))) * 50 + 8
  }
  var layoutPanel: (() -> Void)?
  override init(frame: NSRect) {
    super.init(frame: frame)
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 18, weight: .medium)
    field.cell?.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.delegate = self
    field.setAccessibilityLabel("Search tabs or enter an address")
    addSubview(field)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func layout() {
    super.layout()
    field.frame = Box(x: 50, y: 21, width: bounds.width - 70, height: 25)
  }
  func refresh(_ keep: Bool = false) {
    let selected = keep && items.indices.contains(selection) ? items[selection] : nil
    items = Array(snap.search(query).prefix(query.isEmpty ? 5 : 4))
    selection =
      selected.flatMap { prev in items.firstIndex { $0.id == prev.id && $0.profile == prev.profile }
      } ?? (mode == .location && !query.isEmpty ? items.count : 0)
    field.font = .systemFont(ofSize: 18, weight: .medium)
    field.textColor = palette.dark ? .white : .black
    field.placeholderAttributedString = NSAttributedString(
      string: "Search or Enter URL",
      attributes: [.foregroundColor: palette.ink.withAlphaComponent(0.4)])
    layoutPanel?()
    needsLayout = true
    needsDisplay = true
  }
  func controlTextDidChange(_ notification: Notification) {
    didEdit = true
    refresh()
  }
  func performSelection() {
    if items.indices.contains(selection) {
      act?(.focus(items[selection]))
    } else if !query.isEmpty {
      go?(query)
    }
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy cmd: Selector) -> Bool {
    switch cmd {
    case #selector(NSResponder.cancelOperation(_:)): cancel?()
    case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
      let count = items.count + (query.isEmpty ? 0 : 1)
      if count > 0 {
        selection =
          (selection + (cmd == #selector(NSResponder.moveDown(_:)) ? 1 : count - 1)) % count
        needsDisplay = true
      }
    case #selector(NSResponder.insertNewline(_:)):
      if NSApp.currentEvent?.modifierFlags.contains(.command) == true && !query.isEmpty {
        go?(query)
      } else {
        performSelection()
      }
    default: return false
    }
    return true
  }
  override func mouseUp(with event: NSEvent) {}
  override func mouseDown(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    if pt.y < start {
      window?.makeFirstResponder(field)
      return
    }
    for i in 0..<(items.count + (query.isEmpty ? 0 : 1)) where row(i).contains(pt) {
      selection = i
      performSelection()
      break
    }
  }
  func row(_ i: Int) -> Box {
    Box(x: 10, y: start + CGFloat(i) * 50, width: bounds.width - 20, height: 46)
  }
  override func draw(_ dirty: Box) {
    let w = bounds.width
    let fg = palette.dark ? NSColor.white : NSColor.black
    let base = palette.dark ? rgb(0x202023) : rgb(0xf8f8fa)
    roundBox(bounds, 13, base)
    let line = fg.withAlphaComponent(0.11)
    line.setStroke()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 13, yRadius: 13).stroke()
    if !query.isEmpty && items.indices.contains(selection) {
      icon(items[selection], 32, 32, 18, art)
    } else {
      symbol("magnifyingglass", 32, 32, 13, fg, .semibold)
    }
    roundBox(Box(x: 12, y: 64, width: w - 24, height: 0.5), 0.1, line)
    let highlight = palette.selected.usingColorSpace(.sRGB) ?? rgb(0xbcb9ac)
    let bright =
      highlight.redComponent * 0.213 + highlight.greenComponent * 0.715 + highlight.blueComponent
      * 0.072 > 0.52
    let count = items.count + (query.isEmpty ? 0 : 1)
    for i in 0..<count {
      let r = row(i)
      let y = r.midY
      let active = i == selection
      let tab = items.indices.contains(i) ? items[i] : nil
      let text = active ? (bright ? NSColor.black : NSColor.white) : fg.withAlphaComponent(0.82)
      let detail = active ? text.withAlphaComponent(0.86) : fg.withAlphaComponent(0.58)
      if active {
        roundBox(r, 6, highlight.withAlphaComponent(0.9))
      } else if r.contains(pointer) {
        roundBox(r, 6, fg.withAlphaComponent(0.05))
      }
      let tile = Box(x: 20, y: y - 12, width: 24, height: 24)
      if active { roundBox(tile, 4, .white) }
      if let t = tab {
        icon(t, 32, y, 16, art)
        let arrow = Box(x: w - 47, y: y - 12, width: 24, height: 24)
        roundBox(
          arrow, 4, active ? (bright ? rgb(0x343434) : .white) : fg.withAlphaComponent(0.055))
        symbol("arrow.right", arrow.midX, y, 14, active ? highlight : detail, .medium)
        let showAction = w >= 540
        if showAction { label("Switch to Tab", w - 167, y, 112, 13, text, .medium, .right) }
        let available = w - (showAction ? 220 : 117)
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let width = min(
          ceil((t.label as NSString).size(withAttributes: [.font: font]).width) + 2,
          available * 0.74)
        label(t.label, 52, y, width, 13, text, .medium)
        if snap.names.indices.contains(t.profile - 1) {
          label(
            "— " + snap.names[t.profile - 1], 56 + width, y, available - width - 4, 13, detail,
            .medium)
        }
      } else {
        let web = targetURL(query)?.1 ?? false
        symbol(
          web ? "arrow.up.right" : "magnifyingglass", 32, y, 13, active ? .black : text, .medium)
        label(query, 52, y, w - 203, 13, text, .medium)
        label(
          web ? (editing == nil ? "Open in Dia" : "Open in This Tab") : "Search Google", w - 148, y,
          124, 13, detail, .medium, .right)
      }
    }
    if count == 0 {
      label(
        "Type to search tabs or open a website", 22, start + 24, w - 44, 13,
        fg.withAlphaComponent(0.6))
    }
  }
}
// No keystroke leaves the Mac. Submitting the search action opens a web search in Dia.
func targetURL(_ raw: String) -> (String, Bool)? {
  let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !q.isEmpty, q.utf8.count < 4096, q.rangeOfCharacter(from: .controlCharacters) == nil else {
    return nil
  }
  let scheme = q.contains("://")
  if !q.contains(" "), let u = URLComponents(string: scheme ? q : "https://" + q), let h = u.host,
    (h.contains(".") || h == "localhost" || scheme) && !h.isEmpty, u.user == nil, u.password == nil,
    ["http", "https"].contains(u.scheme?.lowercased() ?? ""), let dest = u.url?.absoluteString
  {
    return (dest, true)
  }
  // A malformed pasted URL or a local scheme should never become a Google query.
  if scheme || q.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*:"#, options: .regularExpression) != nil {
    return nil
  }
  var g = URLComponents(string: "https://www.google.com/search")!
  g.queryItems = [URLQueryItem(name: "q", value: q)]
  return g.url.map { ($0.absoluteString, false) }
}
