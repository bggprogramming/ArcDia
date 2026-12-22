import AppKit

if CommandLine.arguments.contains("--bridge") {
  workLoop()
  exit(0)
}
let app = NSApplication.shared
let controller = Controller()
app.delegate = controller
app.run()
