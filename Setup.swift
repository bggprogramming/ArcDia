import AppKit
import SwiftUI

private let files = Bundle.main.resourceURL!
private let guide = URL(string: "https://github.com/JaceThings/DiaTweaks#faq")!
private let migration = URL(string: "https://resources.arc.net/hc/en-us/articles/44413129117591-Move-from-Arc-to-Dia")!
private let download = URL(string: "https://www.diabrowser.com/download")!
private let security = "DiaTweaks re-signs Dia, removes the macOS hardened runtime and may add a signing identity to your login Keychain. Other software running as you could change Dia or read browsing data. DiaTweaks replaces Dia’s updater, so security fixes may arrive late."

enum Page { case home, prepare, review, success, restore, standard }
enum Undo: String, Identifiable {
    case preset, browser
    var id: String { rawValue }
}

struct Report: Decodable {
    var dia: String?
    var version: String?
    var patched: Bool?
    var tool: Bool?
    var sidebar: Bool?
    var archive: Bool?
    var installed: Bool?
    var activation: String?
    var points: [String]?
    var folder: String?
    var links: Int?
    var skipped: Int?
    var point: String?
    var mode: String { patched == true ? "patched" : tool == true ? "staged" : "fresh" }
    var hasDia: Bool { !(dia ?? "").isEmpty }
}
struct Event: Decodable { var progress: String?; var result: Report?; var error: String? }

final class WindowPolicy: NSObject, NSApplicationDelegate {
    static var working = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Self.working ? .terminateCancel : .terminateNow
    }
}

final class Setup: ObservableObject {
    @Published var page: Page = .home
    @Published var report = Report()
    @Published var task = ""
    @Published var error = ""
    @Published var message = ""
    @Published var selected = ""
    @Published var reveal: URL?
    @Published var colors = false
    @Published var consent = false
    @Published var ready = false
    @Published var hasTools = false
    @Published var checked = false
    @Published var undo: Undo?
    var busy: Bool { !task.isEmpty }
    var running: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "company.thebrowser.dia").isEmpty
    }
    var open: Bool { report.hasDia && running }
    func show(_ url: URL) {
        if !NSWorkspace.shared.open(url) { error = "macOS could not open this item. Please try again." }
    }
    func dia() {
        if let path = report.dia, !path.isEmpty { show(URL(fileURLWithPath: path)) }
        else { show(download) }
    }
    func switchPage(_ to: Page) {
        error = ""; message = ""; reveal = nil; consent = false; page = to
    }
    func check() {
        guard !busy else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["-p"]; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); hasTools = p.terminationStatus == 0 }
        catch { hasTools = false }
        if hasTools { perform(["status"], "Checking your Mac…") }
        else {
            checked = true
            let bundle = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"company.thebrowser.dia")
            report.dia = bundle?.path
            report.patched = bundle.flatMap { Bundle(url:$0)?.object(forInfoDictionaryKey:"DiaPatches") as? Bool }
        }
    }
    func requestTools() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["--install"]
        do { try p.run(); message = "Finish Apple’s installation, then choose Check again." }
        catch { self.error = "Open Software Update to install Apple’s Command Line Tools." }
    }
    func finish(_ action: String, _ result: Report?, _ issue: String?) {
        WindowPolicy.working = false
        for window in NSApp.windows where window.title == "ArcLook Setup" {
            window.standardWindowButton(.closeButton)?.isEnabled = true
        }
        task = ""
        guard let value = result, issue == nil else {
            error = issue ?? "This step didn’t finish. Check the setup guide and try again."
            return
        }
        switch action {
        case "status":
            report = value; checked = true
            if !(value.points ?? []).contains(selected) { selected = value.points?.first ?? "" }
        case "sidebar", "archive":
            if let folder = value.folder {
                reveal = URL(fileURLWithPath: folder)
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:folder)])
            }
            message = "Saved \(value.links ?? 0) links · \(value.skipped ?? 0) skipped"
        case "install":
            switchPage(.success); selected = value.point ?? ""
            report.patched = true; report.installed = true; report.activation = "ready"
            if let id = value.point { report.points = [id] + (report.points ?? []) }
        default:
            switchPage(.home); ready = false
            message = action == "official" ? "Official Dia restored. The local signing certificate may remain." : "Previous ArcLook settings restored."
            check()
        }
    }
    func perform(_ arguments: [String], _ title: String) {
        guard !busy, let action = arguments.first else { return }
        error = ""; task = title
        if action != "status" { message = ""; reveal = nil }
        WindowPolicy.working = true
        for window in NSApp.windows where window.title == "ArcLook Setup" {
            window.standardWindowButton(.closeButton)?.isEnabled = false
        }
        let helper = files.appendingPathComponent("assistant.py")
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-I", "-B", helper.path] + arguments
            process.currentDirectoryURL = files
            process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                                   "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8"]
            process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
                var partial = Data(), last: Event?
                while true {
                    let chunk = pipe.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    partial.append(chunk)
                    while let end = partial.firstIndex(of: 10) {
                        let data = partial[..<end]
                        if let event = try? JSONDecoder().decode(Event.self, from: data) {
                            if let progress = event.progress {
                                DispatchQueue.main.async { self.task = progress }
                            } else { last = event }
                        }
                        partial.removeSubrange(...end)
                    }
                }
                process.waitUntilExit()
                let result = process.terminationStatus == 0 ? last?.result : nil, issue = last?.error
                DispatchQueue.main.async { self.finish(action, result, issue) }
            } catch {
                DispatchQueue.main.async { self.finish(action, nil, "Install Apple’s Command Line Tools and reopen Setup.") }
            }
        }
    }
}

private let palettes: [[Color]] = [
    [Color(red:0.69,green:0.65,blue:1),Color(red:0.99,green:0.78,blue:0.83)],
    [Color(red:0.47,green:0.82,blue:0.84),Color(red:0.74,green:0.91,blue:0.75)],
    [Color(red:1,green:0.65,blue:0.52),Color(red:1,green:0.88,blue:0.61)]
]

struct Illustration: View {
    @State private var choice = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        VStack(spacing: 27) {
            HStack {
                Image(systemName:"rectangle.split.2x1.fill").font(.system(size: 17))
                Text("ArcLook").font(.system(size:19, weight:.semibold)).tracking(-0.6)
                Spacer()
            }.padding(.leading, 24)
            Spacer()
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 4) { ForEach([Color.red,Color.orange,Color.green],id:\.self) { Circle().fill($0).frame(width:7,height:7) } }.padding(.bottom,3)
                    HStack(spacing: 9) { ForEach(["calendar","envelope.fill","music.note"],id:\.self) { Image(systemName:$0).frame(width:28,height:28).background(.white.opacity(0.42),in:RoundedRectangle(cornerRadius:7)) } }
                    Label(["Studio","Garden","Travel"][choice],systemImage:["sparkles","leaf.fill","sun.max.fill"][choice]).fontWeight(.semibold)
                    Label("Favorites",systemImage:"star")
                    Label("Research",systemImage:"folder")
                    Divider()
                    Label("New Tab",systemImage:"plus")
                    Label("Field notes",systemImage:"doc.text").padding(7).frame(maxWidth:.infinity, alignment:.leading).background(.white.opacity(0.58),in:RoundedRectangle(cornerRadius:6))
                    Spacer()
                    HStack { Image(systemName:"square.stack"); Spacer(); ForEach(0..<3) { i in Circle().fill(.black.opacity(i==choice ? 0.7:0.15)).frame(width:5,height:5) }; Spacer(); Image(systemName:"plus") }
                }.frame(width:108).font(.system(size:11)).padding(.vertical,10).padding(.leading,8)
                VStack(alignment:.leading,spacing:10){
                    RoundedRectangle(cornerRadius:9).fill(LinearGradient(colors:palettes[choice].reversed(),startPoint:.topLeading,endPoint:.bottomTrailing)).frame(height:85)
                    Text("Field notes").font(.system(size:16, weight:.semibold,design:.serif))
                    ForEach(0..<5) { i in Capsule().fill(.black.opacity(0.09)).frame(width:i == 4 ? 54:85,height:4) }
                    Spacer()
                }.padding(13).frame(width:132).background(.white,in:RoundedRectangle(cornerRadius:11))
            }
            .padding(7).frame(width:272,height:293)
            .background(LinearGradient(colors:palettes[choice],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:18))
            .shadow(color:Color.black.opacity(0.14),radius:16,y:9)
            .accessibilityElement(children:.ignore).accessibilityLabel("Illustration of a themed sidebar and a page")
            HStack(spacing:12) {
                ForEach(0..<3) { i in
                    Button {
                        withAnimation(reduce ? nil : .easeInOut(duration:0.22)) { choice=i }
                    } label: {
                        Circle().fill(LinearGradient(colors:palettes[i],startPoint:.topLeading,endPoint:.bottomTrailing))
                            .frame(width:21,height:21).padding(3)
                            .overlay(Circle().stroke(.black.opacity(choice==i ? 0.65:0),lineWidth:1.4))
                    }.buttonStyle(.plain).accessibilityLabel(["Studio preview","Garden preview","Travel preview"][i])
                }
            }
            Spacer()
            Text("PREVIEW  /  TRY A COLOR").font(.system(size:10,weight:.medium)).tracking(1.2).foregroundStyle(.black.opacity(0.61))
        }.foregroundStyle(.black.opacity(0.8)).padding(.vertical,32).frame(width:328)
        .background(LinearGradient(colors:palettes[choice].map{$0.opacity(0.38)},startPoint:.topLeading,endPoint:.bottomTrailing).background(Color.white))
    }
}

struct ActionButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:14,weight:.medium))
            .padding(.horizontal,9).frame(height:44)
            .foregroundStyle(.white)
            .background(Color(red:0.33,green:0.25,blue:0.81),in:RoundedRectangle(cornerRadius:11))
            .opacity(enabled ? (configuration.isPressed ? 0.78:1) : 0.5)
            .contentShape(Rectangle())
    }
}

struct SetupView: View {
    @Environment(\.colorScheme) var scheme
    @StateObject var model = Setup()
    var detail: Color { scheme == .dark ? Color(white:0.76) : Color(white:0.36) }
    var body: some View {
        HStack(spacing:0) {
            Illustration()
            ScrollView {
                VStack(alignment: .leading,spacing:19) {
                    if model.page != .home && model.page != .success {
                        Button("Back",systemImage:"chevron.left") {
                            model.switchPage(model.page == .review ? .prepare : .home)
                        }.buttonStyle(.plain).foregroundStyle(detail)
                    }
                    switch model.page {
                    case .home: home
                    case .prepare: prepare
                    case .standard: standard
                    case .review: review
                    case .success: success
                    case .restore: restore
                    }
                    if !model.message.isEmpty {
                        Label(model.message,systemImage:"checkmark.circle.fill").foregroundStyle(detail)
                        if let folder=model.reveal { Button("Show saved files in Finder") { model.show(folder) } }
                    }
                    if !model.error.isEmpty {
                        Label(model.error,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.primary)
                            .padding(12).background(.orange.opacity(0.15),in:RoundedRectangle(cornerRadius:10))
                        Button("Check again") { model.switchPage(.home);model.check() }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(36)
                .disabled(model.busy)
            }.scrollBounceBehavior(.basedOnSize).id(model.page)
            .overlay { if model.busy {
                VStack(spacing:20) { ProgressView();Text(model.task).multilineTextAlignment(.center).font(.headline)
                    Text("Keep this window open.").foregroundStyle(detail)
                }.padding(30).frame(maxWidth:.infinity,maxHeight:.infinity).background(.regularMaterial)
            } }
        }.frame(width:802,height:592)
        .background(scheme == .dark ? Color(white:0.13) : Color.white)
        .onAppear { model.check() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            if !model.busy && (model.page == .prepare || model.page == .home || model.page == .standard) { model.check() }
        }
        .alert(item:$model.undo) { kind in
            let text = kind == .preset ? "Restore the selected source and settings? We’ll save the current ones first. DiaTweaks stays installed." : "Replace modified Dia with the saved official app? This disables all DiaTweaks features. The local certificate, sources and settings can remain."
            return Alert(title:Text(kind == .preset ? "Undo ArcLook?" : "Restore official Dia?"),message:Text(text),primaryButton:.default(Text("Restore")) {
                if kind == .preset { model.perform(["undo","--confirmed","--point",model.selected],"Restoring your settings…") }
                else { model.perform(["official","--confirmed"],"Verifying and restoring official Dia…") }
            },secondaryButton:.cancel())
        }
    }

    func heading(_ title:String, _ subtitle:String) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Text(title).font(.system(size:31,weight:.semibold)).tracking(-1.1).accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.system(size:14)).lineSpacing(3).foregroundStyle(detail).fixedSize(horizontal:false,vertical:true)
        }
    }

    func primary(_ text:String, action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack { Text(text).fontWeight(.semibold); Spacer(); Image(systemName:"arrow.right") }.padding(.horizontal,7).padding(.vertical,4)
        }.buttonStyle(ActionButton())
    }

    @ViewBuilder var home: some View {
        if model.report.installed == true {
            if model.open && model.report.activation == "ready" {
                heading("Restart Dia to finish.","Save your work, quit Dia with ⌘Q and reopen it. The new sidebar and search icons load when Dia starts.")
            } else {
                heading("ArcLook is installed.", model.open ? "Press ⌘T in Dia to search tabs. Type @ to see all the filters." : "Open Dia to use the sidebar. Press ⌘T to search tabs.")
            }
        } else if model.report.patched == true {
            heading("Add the sidebar.","DiaTweaks is already installed. Review how ArcLook will use it before making changes.")
        } else {
            heading("Choose your setup.","Opening Setup leaves Dia unchanged. Import your tabs with Dia’s built-in tools or review the optional ArcLook sidebar.")
        }
        if !model.checked && model.error.isEmpty {
            Text("Looking for Dia and Arc…").foregroundStyle(detail)
        } else if model.hasTools && model.checked {
            VStack(alignment:.leading,spacing:12) {
                Label(model.report.hasDia ? "Dia \(model.report.version ?? "")" : "Dia is needed for the sidebar",systemImage:model.report.hasDia ? "checkmark.circle.fill" : "arrow.down.circle")
                if model.report.patched == true {
                    Label("DiaTweaks detected",systemImage:"wrench.and.screwdriver")
                } else {
                    Label("The sidebar requires DiaTweaks. It removes a macOS security protection and replaces Dia’s updater.",systemImage:"exclamationmark.shield")
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            if model.report.patched != true {
                primary("Review sidebar setup") {
                    model.switchPage(.prepare); model.check()
                }
            } else if model.report.installed == true {
                if !model.open { primary("Open Dia") { model.dia() } }
                Button("Review or reapply ArcLook") { model.switchPage(.prepare); model.check() }
            } else {
                primary("Set up the sidebar") {
                    model.switchPage(.prepare); model.check()
                }
            }
        } else if !model.hasTools {
            Text("The sidebar needs Apple’s free Command Line Tools. You can still open the offline recovery page below.")
            primary("Get Apple’s tools") { model.requestTools() }
            Button("Check again") { model.check() }
        }
        if model.checked && model.report.patched != true {
            Button("Import tabs without modifying Dia",systemImage:"checkmark.shield") {
                model.switchPage(.standard)
            }.buttonStyle(.link)
        }
        Divider()
        VStack(alignment:.leading,spacing:9) {
            Label("Save my Arc tabs",systemImage:"square.and.arrow.down").font(.system(size:16,weight:.semibold))
            Text("Export bookmarks without changing Dia. Links and titles stay on this Mac. Keep the files private.").lineSpacing(2).foregroundStyle(detail).fixedSize(horizontal:false,vertical:true)
            HStack {
                if model.report.sidebar == true { Button("Save sidebar") { model.perform(["sidebar"],"Saving sidebar links…") } }
                if model.report.archive == true { Button("Save archive") { model.perform(["archive"],"Saving archived links…") } }
            }
            Button("Pick individual links or try a sample") { model.show(files.appendingPathComponent("Arc-Recovery.html")) }.buttonStyle(.link)
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
         .background(Color.indigo.opacity(scheme == .dark ? 0.14:0.055),in:RoundedRectangle(cornerRadius:13))
        if model.report.patched == true && model.hasTools {
            Button("Restore a previous setup",systemImage:"arrow.uturn.backward") { model.switchPage(.restore);model.check() }.buttonStyle(.plain)
        }
    }

    @ViewBuilder var standard: some View {
        heading("Just move my tabs.","Dia can import your Arc spaces and keep its official updater and macOS protections. You can stop here and skip ArcLook entirely.")
        VStack(alignment:.leading,spacing:13) {
            Label("Check your profiles in Dia first. If your spaces are already there, skip the import to avoid duplicates.",systemImage:"1.circle")
            Label("For a first import, choose Dia → Import from Another Browser… → Arc.",systemImage:"2.circle")
            Label("Choose Import as new profile to keep your current Dia data. Check your spaces and favorite tabs before removing anything.",systemImage:"3.circle")
        }.lineSpacing(2).fixedSize(horizontal:false,vertical:true)
        Text("Spaces become profiles. Folders become pinned tab groups. Save your sidebar separately to keep a copy of nested folders.").foregroundStyle(detail)
        primary(model.report.hasDia ? "Open Dia" : "Download official Dia") { model.dia() }
        Link("Read the official import guide",destination:migration)
    }

    @ViewBuilder var prepare: some View {
        heading("Start with Dia.","Check your profiles in Dia. If your Arc spaces are already there, skip the import. Quit Dia with ⌘Q only when ready to change the browser.")
        HStack {
            Button(model.report.hasDia ? "Open Dia" : "Download Dia") { model.dia() }
            Button("Check again") { model.check() }
            Link("Import guide",destination:migration)
        }
        if !model.report.hasDia {
            Text("Move Dia into Applications, open it once, then come back here.").foregroundStyle(detail)
        } else if model.open {
            Label("Dia is still running. Quit it to continue.",systemImage:"clock")
        } else {
            Label("Dia \(model.report.version ?? "") is closed",systemImage:"checkmark.circle.fill")
        }
        Divider()
        Toggle("I’ve finished importing or I’m starting fresh.",isOn:$model.ready)
        if model.report.sidebar == true {
            Toggle("Match my Arc space colors and icons",isOn:$model.colors)
            Text("Uses space names from this Mac. Match the names in Dia. Your previous theme will be backed up.").foregroundStyle(detail)
        }
        primary("Review changes") { model.switchPage(.review) }
            .disabled(!model.report.hasDia || model.open || !model.ready)
        Text("Setup leaves the Arc app and your default browser choice alone. Back up your Dia profile before installing.").foregroundStyle(detail)
    }

    @ViewBuilder var review: some View {
        heading("Before you install",model.report.mode == "fresh" ? "Setup will download and verify DiaTweaks 1.2.5 from GitHub, patch Dia and build ArcLook." : model.report.mode == "staged" ? "Setup will use your local DiaTweaks tool to patch Dia and build ArcLook. Only continue if you trust that installation." : "Setup will use your existing DiaTweaks installation, save the current settings and build ArcLook.")
        VStack(alignment:.leading,spacing:9) {
            Label(model.report.patched == true ? "Existing DiaTweaks security changes" : "How the sidebar changes Dia",systemImage:"exclamationmark.shield").font(.headline)
            Text(security).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
            Link("Read the DiaTweaks security notes",destination:guide)
        }.padding(15).background(Color.orange.opacity(0.10),in:RoundedRectangle(cornerRadius:13))
        Text("Setup saves your settings and enables local tweaks. The patcher can clear quarantine flags and reset Dia’s screen recording permission. macOS may ask for Keychain access.").foregroundStyle(detail)
        Toggle("I understand and accept these changes.",isOn:$model.consent)
        primary("Install ArcLook") {
            model.perform(["install","--confirmed","--mode",model.report.mode] + (model.colors && model.report.sidebar == true ? ["--colors"]:[]),"Checking the installation…")
        }.disabled(!model.consent || !model.ready)
        if model.report.patched != true {
            Button("Keep official Dia and import tabs instead") { model.switchPage(.standard) }
                .buttonStyle(.link)
        }
    }

    @ViewBuilder var success: some View {
        Image(systemName:"checkmark.circle.fill").font(.system(size:40)).foregroundStyle(.green)
        heading("Ready to open Dia.","All six ArcLook features built successfully. Open Dia and check that your spaces and pins are where you expect them.")
        VStack(alignment:.leading,spacing:12) {
            Label("Press ⌘T and type @ to find an open tab.",systemImage:"magnifyingglass")
            Label("Use = to calculate. Press Return to copy.",systemImage:"equal.circle")
            Label("In Settings → Tabs, enable Add new tabs to the top.",systemImage:"arrow.up.to.line")
        }
        Text("Check Settings → Home → Software Update regularly. Quit and reopen Dia to finish installing updates.").foregroundStyle(detail)
        primary("Open Dia") { model.dia() }
        Button("Back to setup and restore") { model.switchPage(.home);model.check() }.buttonStyle(.link)
    }

    @ViewBuilder var restore: some View {
        heading("Put things back.","Quit Dia before restoring. Your Arc data and Dia profile remain in place.")
        if let points=model.report.points,!points.isEmpty, model.report.patched == true {
            Picker("Saved setup",selection:$model.selected) {
                ForEach(Array(points.enumerated()),id:\.element) { i,p in
                    Text((i==0 ? "Latest · " : "")+readableDate(p)+" · "+p.suffix(4)).tag(p)
                }
            }
            Button("Restore ArcLook settings") { model.undo = .preset }.disabled(model.selected.isEmpty)
            Divider()
        }
        if model.report.patched == true {
            Text("Return to the official app and its original updater. Other DiaTweaks customizations will also stop working.").foregroundStyle(detail)
            Button("Restore official Dia") { model.undo = .browser }
        } else { Text("This copy of Dia has no active patch.") }
        Link("Keychain and restore help",destination:guide)
    }
    func readableDate(_ id:String)->String {
        let parser=DateFormatter();parser.locale=Locale(identifier:"en_US_POSIX");parser.dateFormat="yyyyMMdd-HHmmss"
        guard let date=parser.date(from:String(id.prefix(15))) else { return id }
        return date.formatted(date:.abbreviated,time:.standard)
    }
}

@main struct ArcLookSetup: App {
    @NSApplicationDelegateAdaptor(WindowPolicy.self) var delegate
    var body: some Scene {
        Window("ArcLook Setup",id:"setup") { SetupView() }
            .windowResizability(.contentSize)
            .commands { CommandGroup(replacing:.newItem) {} }
    }
}
