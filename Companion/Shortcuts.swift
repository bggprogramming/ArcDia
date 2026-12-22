import AppKit
import Carbon.HIToolbox

// Register only the two named shortcuts while the connected window is active.
// No event tap, input monitoring, or edits to Dia's own keyboard settings.
enum BarMode: UInt32, CaseIterable {
  case newTab = 1
  case location = 2
  var key: UInt32 { UInt32(self == .newTab ? kVK_ANSI_T : kVK_ANSI_L) }
  var label: String { self == .newTab ? "⌘T" : "⌘L" }
  var preference: String { self == .newTab ? "useNativeNewTab" : "useNativeLocation" }
  var enabled: Bool { !UserDefaults.standard.bool(forKey: preference) }
  func toggle() { UserDefaults.standard.set(enabled, forKey: preference) }
}

final class Shortcuts {
  static let signature: OSType = 0x414C_6F6B
  private var handler: EventHandlerRef?
  private var keys: [BarMode: EventHotKeyRef] = [:]
  var invoke: ((BarMode) -> Void)?
  func registered(_ mode: BarMode) -> Bool { keys[mode] != nil }

  init() {
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
          id.signature == Shortcuts.signature, let mode = BarMode(rawValue: id.id)
        else { return OSStatus(eventNotHandledErr) }
        let owner = Unmanaged<Shortcuts>.fromOpaque(context).takeUnretainedValue()
        guard owner.registered(mode) else { return OSStatus(eventNotHandledErr) }
        owner.invoke?(mode)
        return noErr
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
  }

  func update(_ enabled: Set<BarMode>) {
    for mode in BarMode.allCases {
      if !enabled.contains(mode) {
        if let key = keys.removeValue(forKey: mode) { UnregisterEventHotKey(key) }
      } else if handler != nil && !registered(mode) {
        var key: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: mode.rawValue)
        if RegisterEventHotKey(mode.key, UInt32(cmdKey), id, GetApplicationEventTarget(), 0, &key)
          == noErr
        {
          keys[mode] = key
        }
      }
    }
  }

  deinit {
    update([])
    if let handler { RemoveEventHandler(handler) }
  }
}
