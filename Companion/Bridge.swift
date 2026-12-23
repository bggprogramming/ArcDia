import AppKit

struct Site: Equatable, Codable {
  let id: String, title: String, address: String
  let profile: Int, pinned: Bool, favorite: Bool
  var host: String {
    guard let url = URL(string: address),
      ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let h = url.host?.lowercased()
    else { return "" }
    return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
  }
  // Only the current web host belongs in the sidebar. Never construct an
  // address from tab text, or expose a URL's query, path or credentials.
  var sidebarSite: String? {
    guard let u = URL(string: address), let scheme = u.scheme?.lowercased(),
      scheme == "https" || scheme == "http", u.user == nil, u.password == nil,
      let name = u.host?.lowercased(), !name.isEmpty,
      name.utf8.allSatisfy({ (33...126).contains($0) })
    else { return nil }
    return (scheme == "http" ? "http://" : "") + name + (u.port.map { ":" + String($0) } ?? "")
  }
  var label: String {
    let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return host.isEmpty ? "New Tab" : host }
    // Unloaded tabs can send a raw URL as the title. Keep query parameters
    // and fragments out of the sidebar and search rows.
    if !host.isEmpty
      && (text == address || text.hasPrefix(host + "/")
        || text.hasPrefix("www." + host + "/"))
    {
      return host
    }
    return text
  }
}
struct Snapshot: Equatable, Codable {
  var window = ""
  var profile = 1
  var names = [String]()
  var activeID = ""
  var tabs = [Site]()
  var active: Site? { tabs.first { $0.profile == profile && $0.id == activeID } }
  var current: [Site] { tabs.filter { $0.profile == profile } }
  var name: String { names.indices.contains(profile - 1) ? names[profile - 1] : "" }
  func search(_ raw: String) -> [Site] {
    let q = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let words = q.split(separator: " ").map(String.init)
    return tabs.enumerated().compactMap { i, t -> (Int, Int, Site)? in
      let name = t.label.lowercased()
      let h = t.host
      let profile = names.indices.contains(t.profile - 1) ? names[t.profile - 1].lowercased() : ""
      let fields = [name, h, profile]
      guard words.allSatisfy({ word in fields.contains { $0.contains(word) } }) else { return nil }
      let score =
        (h == q || name == q ? 120 : h.hasPrefix(q) || name.hasPrefix(q) ? 70 : 0)
        + (t.profile == self.profile ? 10 : 0) + (t.pinned || t.favorite ? 2 : 0)
        - (activeID == t.id ? 4 : 0)
      return (score, i, t)
    }.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }.prefix(5).map { $0.2 }
  }
}
extension NSAppleEventDescriptor {
  var array: [NSAppleEventDescriptor] {
    guard numberOfItems > 0 else { return [] }
    return (1...numberOfItems).compactMap { atIndex($0) }
  }
  var text: String { stringValue ?? "" }
}
struct ResultMessage: Codable {
  var state: String
  var snapshot: Snapshot?
  var pairedWindow: String?
  init(_ value: String) { state = value }
  init(descriptor: NSAppleEventDescriptor) {
    let v = descriptor.array
    state = v.first?.text ?? "failed"
    guard ["attached", "ok"].contains(state), v.count >= 4 else { return }
    var s = Snapshot(
      window: v[1].text, profile: Int(v[2].int32Value), names: v[3].array.map { $0.text })
    guard !s.window.isEmpty, s.names.indices.contains(s.profile - 1) else {
      state = "private"
      return
    }
    if state == "attached", v.count == 5, !v[4].text.isEmpty, v[4].text != s.window {
      pairedWindow = v[4].text
    }
    if state == "ok" {
      guard v.count == 6 else {
        state = "failed"
        return
      }
      s.activeID = v[4].text
      for batch in v[5].array {
        let row = batch.array
        guard row.count == 6 else {
          state = "again"
          return
        }
        let index = Int(row[0].int32Value)
        let lists = row.dropFirst().map { $0.array }
        guard s.names.indices.contains(index - 1), lists.allSatisfy({ $0.count == lists[0].count })
        else {
          state = "again"
          return
        }
        for i in lists[0].indices {
          let id = lists[0][i].text
          guard !id.isEmpty else { continue }
          s.tabs.append(
            Site(
              id: id, title: lists[1][i].text, address: lists[2][i].text, profile: index,
              pinned: lists[3][i].booleanValue, favorite: lists[4][i].booleanValue))
        }
      }
    }
    if state == "ok" {
      // A transition may produce an empty selection or duplicated rows.
      // Keep the previous frame until the active tab belongs to this profile.
      let rows = s.current
      guard s.activeID.isEmpty || s.active != nil,
        Set(rows.map { $0.id }).count == rows.count
      else {
        state = "again"
        return
      }
    }
    snapshot = s
  }
}
final class Bridge {
  private let script: NSAppleScript?
  init(_ file: URL) { script = NSAppleScript(contentsOf: file, error: nil) }
  func call(
    _ op: String, _ window: String = "", _ index: Int = 0, _ profile: String = "",
    _ id: String = "", _ url: String = ""
  ) -> ResultMessage {
    let args = NSAppleEventDescriptor.list()
    for (i, str) in [op, window, String(index), profile, id, url].enumerated() {
      args.insert(NSAppleEventDescriptor(string: str), at: i + 1)
    }
    let event = NSAppleEventDescriptor(
      eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
      targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(args, forKeyword: AEKeyword(keyDirectObject))
    var error: NSDictionary?
    guard let reply = script?.executeAppleEvent(event, error: &error), error == nil else {
      let code = error?[NSAppleScript.errorNumber] as? Int ?? -1
      return ResultMessage("error \(code)")
    }
    return ResultMessage(descriptor: reply)
  }
}

// Run the scripting component on its own main thread. A slow browser or a
// consent dialog must never stall the menu, typing, Escape, or window tracker.
func workLoop() {
  guard let file = Bundle.main.url(forResource: "Dia", withExtension: "scpt") else { return }
  let b = Bridge(file)
  while let line = readLine() {
    autoreleasepool {
      var answer = ResultMessage("invalid")
      if let a = try? JSONDecoder().decode([String].self, from: Data(line.utf8)), a.count == 6 {
        answer = b.call(a[0], a[1], Int(a[2]) ?? 0, a[3], a[4], a[5])
      }
      guard var data = try? JSONEncoder().encode(answer) else { return }
      data.append(10)
      FileHandle.standardOutput.write(data)
    }
  }
}
final class Client {
  private let queue = DispatchQueue(label: "arc.look.events", qos: .userInitiated)
  private var process: Process?, input: FileHandle?, output: FileHandle?
  private func run(_ a: [String]) -> ResultMessage {
    if process?.isRunning != true {
      let p = Process()
      let to = Pipe()
      let from = Pipe()
      p.executableURL = Bundle.main.executableURL
      p.arguments = ["--bridge"]
      p.standardInput = to
      p.standardOutput = from
      p.standardError = FileHandle.nullDevice
      do { try p.run() } catch { return ResultMessage("worker") }
      input = to.fileHandleForWriting
      output = from.fileHandleForReading
      process = p
    }
    do {
      var data = try JSONEncoder().encode(a)
      data.append(10)
      try input?.write(contentsOf: data)
      var reply = Data()
      while reply.last != 10 {
        guard let more = output?.availableData, !more.isEmpty, reply.count < 32 * 1024 * 1024 else {
          throw CocoaError(.fileReadUnknown)
        }
        reply.append(more)
      }
      return try JSONDecoder().decode(ResultMessage.self, from: reply)
    } catch {
      process?.terminate()
      process = nil
      return ResultMessage("worker")
    }
  }
  func request(
    _ command: String, _ snapshot: Snapshot, _ index: Int = 0, _ token: String = "",
    _ url: String = "", then: @escaping (ResultMessage) -> Void
  ) {
    let name = snapshot.names.indices.contains(index - 1) ? snapshot.names[index - 1] : ""
    let args = [command, snapshot.window, String(index), name, token, url]
    queue.async {
      let reply = self.run(args)
      DispatchQueue.main.async { then(reply) }
    }
  }
}
