import SwiftUI
import SwiftData
#if DEBUG
import CoreData
#endif

@main
struct PlannerMacApp: App {

    /// Mirrors the terminal panel visibility used by `MacRootView`, so the View-menu
    /// command below and the toolbar button stay in sync via UserDefaults.
    @AppStorage("hermesPanelVisible") private var hermesVisible = true
    @AppStorage("sidebarVisible") private var showsSidebar = true
    /// Company Setting ▸ General ▸ Run in background: the menu bar item, and staying on with the window closed.
    @AppStorage(MacCommands.keepRunningKey) private var keepsRunning = true

    /// Applies the saved Light/Dark/System default before the first window draws.
    @NSApplicationDelegateAdaptor(PlannerMacAppDelegate.self) private var appDelegate

    init() {
        #if DEBUG
        Self.initializeCloudKitSchemaIfRequested()
        #endif
    }

    /// Same SwiftData schema and iCloud container as the iOS app, so items and lists sync
    /// across the user's devices through their private CloudKit database. The entitlements
    /// pin `icloud-container-environment` to Production so this build talks to the SAME
    /// environment as the App Store iPhone app. If iCloud is unavailable (signed out, or a
    /// build without the entitlement) the app falls back to a purely local store.
    let container: ModelContainer = {
        let schema = Schema([PlannerItem.self, PlannerList.self, AgentReport.self, ReportReply.self])
        #if DEBUG
        // A schema-init run must never open the real store: this build talks to the
        // Development environment, and mirroring the live data there would muddle it.
        if CommandLine.arguments.contains("-initCloudKitSchema") {
            let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true,
                                            cloudKitDatabase: .none)
            // swiftlint:disable:next force_try
            return try! ModelContainer(for: schema, configurations: memory)
        }
        // `-seedSampleData` (UI checks, as on iPhone) never opens the real store or iCloud.
        if CommandLine.arguments.contains("-seedSampleData") {
            let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true,
                                            cloudKitDatabase: .none)
            // swiftlint:disable:next force_try
            let container = try! ModelContainer(for: schema, configurations: memory)
            MainActor.assumeIsolated { seedSampleLists(container.mainContext) }
            return container
        }
        #endif
        do {
            let config = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .automatic
            )
            let container = try ModelContainer(for: schema, configurations: config)
            Task { @MainActor in CloudSyncStatus.shared.containerUsesCloudKit = true }
            return container
        } catch {
            // Fall back to a local-only store so the app never fails to launch.
            let local = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
            do {
                return try ModelContainer(for: schema, configurations: local)
            } catch {
                let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                // swiftlint:disable:next force_try
                return try! ModelContainer(for: schema, configurations: memory)
            }
        }
    }()

    #if DEBUG
    /// Made-up lists, so a sample run shows every kind of sidebar row.
    @MainActor private static func seedSampleLists(_ context: ModelContext) {
        func add(_ name: String, under parent: PlannerList? = nil, items: Int = 0) -> PlannerList {
            let list = PlannerList(name: name, parent: parent)
            context.insert(list)
            for n in 0..<items {
                let item = PlannerItem(title: "\(name) task \(n + 1)")
                // Two sample tasks have fixed ids, so the sample executions (`-workforceStarterTeam`) can belong to them.
                if n == 0, let id = WorkforceMacSupport.sampleTasks[name] { item.id = id }
                context.insert(item)
                item.list = list
            }
            return list
        }
        let staff = add("Human Workforce")
        _ = add("Interns", under: staff, items: 1)
        _ = add("Trainers")
        let agents = add("Digital Workforce")
        _ = add("Atlas", under: agents, items: 2)
        let projects = add("Projects")
        let ato = add("ATO PROJECTS", under: projects)
        _ = add("Sample Client One Pte Ltd", under: ato, items: 3)
        _ = add("Courses", under: projects, items: 1)
        _ = add("Reading", items: 2)
        // A diary for CEO Appointments and CEO Calendar (spec section 72): days and times from today, all made up.
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        func diary(_ title: String, _ kind: PlannerKind, day: Int, hour: Int = 0, who: String = "", done: Bool = false) {
            let start = calendar.date(byAdding: .day, value: day, to: today) ?? today
            let item = PlannerItem(title: title, kind: kind, date: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start))
            item.assignedTo = who
            context.insert(item)
            if done { item.toggleDone() }
        }
        diary("Year-end review", .appointment, day: -1, hour: 15)
        diary("Dentist", .appointment, day: 0, hour: 8, done: true)
        diary("Board call", .appointment, day: 0, hour: 9)
        diary("Lunch with a supplier", .appointment, day: 0, hour: 13)
        diary("Sign the lease", .task, day: 0)
        diary("Send the quote", .task, day: 0, hour: 16)
        diary("Draft the report", .task, day: 0, hour: 9, who: "Mia")
        diary("Class: AI for managers, day 1", .appointment, day: 1, hour: 9, who: "Mia")
        diary("Pay the invoice", .task, day: 1)
        diary("Audit visit", .appointment, day: 3, hour: 14)
        diary("Renew the licence", .task, day: 3, hour: 10)
                // Three goals with fixed ids, so the sample loops (`-workforceStarterTeam`) can belong to them.
        for (title, id) in WorkforceMacSupport.sampleGoals {
            let goal = PlannerItem(title: title, kind: .goal)
            goal.id = id
            context.insert(goal)
        }
    }

    /// DEBUG-only: create/update the CloudKit **development** schema for the SwiftData models
    /// (same helper as the iOS app). Run a Debug build with `-initCloudKitSchema` — the build
    /// must NOT pin `icloud-container-environment` to Production (schema init is a
    /// Development-environment operation), and the Mac must be signed into iCloud. Then deploy
    /// Development → Production in the CloudKit console.
    private static func initializeCloudKitSchemaIfRequested() {
        guard CommandLine.arguments.contains("-initCloudKitSchema") else { return }
        guard let mom = NSManagedObjectModel.makeManagedObjectModel(for: [PlannerItem.self, PlannerList.self, AgentReport.self, ReportReply.self]) else {
            print("CK-SCHEMA: failed to build managed object model")
            return
        }
        let desc = NSPersistentStoreDescription(
            url: URL.temporaryDirectory.appending(path: "ck-schema-init.sqlite"))
        desc.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(
            containerIdentifier: "iCloud.com.tertiaryinfotech.plannerapp")
        let container = NSPersistentCloudKitContainer(name: "PlannerApp", managedObjectModel: mom)
        container.persistentStoreDescriptions = [desc]
        container.loadPersistentStores { _, error in
            if let error { print("CK-SCHEMA: store load error: \(error)") }
        }
        do {
            try container.initializeCloudKitSchema(options: [])
            print("CK-SCHEMA: SUCCESS — development schema initialized")
        } catch {
            print("CK-SCHEMA: FAILED — \(error)")
        }
        // Done: don't go on to launch the app UI for a schema-init run.
        exit(0)
    }
    #endif

    var body: some Scene {
        WindowGroup(id: MacCommands.windowID) {
            MacRootView()
                .environment(\.font, .ll(.body))
                .tint(Theme.accent)
                .modelUndoSupport()
                .frame(minWidth: 860, minHeight: 560)
                .task {
                    // Client overviews and other HTML content filed as tasks become pages.
                    let context = container.mainContext
                    if let items = try? context.fetch(FetchDescriptor<PlannerItem>()),
                       PlannerKind.migrateContentToPages(in: items) > 0 {
                        try? context.save()
                    }
                    UpdatesSync.shared.start(container: container)
                    AppointmentAgent.shared.start(container: container)
                    // Goals and ideas without a page get researched into one.
                    ItemResearcher.shared.start(container: container)
                    // Two-way Calendar (Google) sync; also catches edits made by the agents
                    // through the bridge and changes arriving from the iPhone via iCloud.
                    CalendarAutoSync.shared.start(container: container)
                    // The team of people and AI agents; on the Mac they can run on Claude Code.
                    Workforce.shared.attach(container: container)
                    WorkforceMacSupport.shared.start()
                    MacAppointmentAlerts.start(container: container)
                }
                // Route planner:// URL events (the Hermes bridge) into THIS window.
                // Without this, every external URL spawns a brand-new window.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .modelContainer(container)
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(width: 1080, height: 700)
        .commands {
            CommandGroup(replacing: .sidebar) {
                Button(showsSidebar ? "Hide Sidebar" : "Show Sidebar") { withAnimation(.easeInOut(duration: 0.18)) { showsSidebar.toggle() } }
                    .keyboardShortcut("s", modifiers: [.command, .control])
            }
            CommandGroup(replacing: .newItem) {
                Button("New Entry") { MacCommands.shared.planner = .newEntry }
                    .keyboardShortcut("n")
                NewWindowButton()
            }
            CommandGroup(after: .textEditing) {
                Button("Search Planner") { MacCommands.shared.planner = .search }
                    .keyboardShortcut("f")
                Button("Open CEO Calendar") { MacCommands.shared.page = .calendar }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
            }
            CommandGroup(after: .sidebar) {
                Button(hermesVisible ? "Collapse AI Assistant" : "Open AI Assistant") {
                    hermesVisible.toggle()
                }
                .keyboardShortcut("t", modifiers: [.command, .option])
                Button("Toggle Light / Dark Mode") {
                    AppearanceController.shared.toggle()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        Settings {
            MacSettingsPane()
                .environment(\.font, .ll(.body))
                .frame(minWidth: 760, idealWidth: 940, minHeight: 560, idealHeight: 760)
                .environment(Workforce.shared)
                // The Settings scene is separate from the WindowGroup, so it needs the
                // container too — without it any @Query here silently returns nothing.
                .modelContainer(container)
        }

        MenuBarExtra("LahLah OPC", systemImage: "person.3.sequence.fill", isInserted: $keepsRunning) {
            MacMenuBarItems()
        }
    }
}

private struct NewWindowButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("New Window") { openWindow(id: MacCommands.windowID) }.keyboardShortcut("n", modifiers: [.command, .shift])
    }
}

/// Sets the app-wide appearance from the saved default as early as possible, so the first
/// window opens already in the right mode instead of flashing the system one.
final class PlannerMacAppDelegate: NSObject, NSApplicationDelegate {
    /// Closing the window must not quit Planner — reminders, the agent bridge and the
    /// background jobs keep running; the Dock icon and the menu bar item reopen the window.
    /// Company Setting ▸ General ▸ Run in background can switch that off.
    @objc func quit(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        MainActor.assumeIsolated { Self.leave() }
    }

    /// Quits, also while a sheet is open. "Restart to update" uses it too.
    @MainActor static func leave() {
        for window in NSApp.windows { for sheet in window.sheets { window.endSheet(sheet) } }
        if let modal = NSApp.modalWindow { NSApp.stopModal(); modal.orderOut(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.terminate(nil) }
        // AppKit still says no while a SwiftUI sheet is up. Everything is saved as it changes, so leave anyway.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
            exit(0)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !MacCommands.keepsRunning }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // An open sheet must not stop Quit, a restart or a shutdown: macOS answers "cancelled" for the app then.
        // Set once the app is up, after AppKit has put its own handler in place.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(self.quit(_:reply:)),
                                                         forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication))
        }
        MainActor.assumeIsolated {
            AppearanceController.shared.apply()
            SelfUpdate.shared.start()
        }
        // Before the terminal panel starts Hermes, so its `-s planner-app` skill exists.
        HermesBridge.prepareWorkspace()
    }

    #if DEBUG
    /// `-workforceSelfTest <file>` must not depend on a window opening.
    /// `-debugDrags "x,y,x,y;x,y"` clicks (one point) or drags (two) in the main window from six
    /// seconds after launch, one every two seconds, in points from its top left. The events go to the window itself, so the real pointer stays put. A drag that
    /// ends in `hold` (`x,y,x,y,hold`) is not let go, to see what it looks like.
    private static func debugDrags() -> [[Substring]] {
        (UserDefaults.standard.string(forKey: "debugDrags") ?? "").split(separator: ";").map { $0.split(separator: ",") }
    }

    @MainActor private static var eventNumber = 1

    @MainActor
    private static func drag(_ step: [Substring]) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.height > 300 }) else { return }
        let target = window.attachedSheet ?? window
        let numbers = step.compactMap { Double($0) }
        guard numbers.count >= 2 else { return }
        let from = CGPoint(x: numbers[0], y: numbers[1]), to = numbers.count >= 4 ? CGPoint(x: numbers[2], y: numbers[3]) : from
        func send(_ type: NSEvent.EventType, _ point: CGPoint) {
            Self.eventNumber += type == .leftMouseDown ? 1 : 0
            // A sheet has its own coordinates; the points are always the main window's.
            let screen = window.convertPoint(toScreen: CGPoint(x: point.x, y: window.frame.height - point.y))
            if let event = NSEvent.mouseEvent(with: type, location: target.convertPoint(fromScreen: screen), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: target.windowNumber, context: nil, eventNumber: Self.eventNumber, clickCount: 1, pressure: 1) { target.sendEvent(event) }
        }
        if step.last == "type" {
            // `x,y,words to type,type` types into the field that has the focus; ⌘N first, so there is one.
            MacCommands.shared.planner = .newEntry
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { (target.firstResponder as? NSTextView)?.insertText(String(step[2]), replacementRange: NSRange(location: NSNotFound, length: 0)) }
            return
        }
        if step.last == "scroll" {
            // `x,y,<points down>,scroll` scrolls whatever is under the point.
            let inside = target.convertPoint(fromScreen: window.convertPoint(toScreen: CGPoint(x: from.x, y: window.frame.height - from.y)))
            guard numbers.count >= 3, let clip = target.contentView?.superview?.hitTest(inside)?.enclosingScrollView?.contentView else { return }
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.bounds.minY + numbers[2]))
            return
        }
        // The view under the pointer decides whether a background window's first click counts.
        let inWindow = target.convertPoint(fromScreen: window.convertPoint(toScreen: CGPoint(x: from.x, y: window.frame.height - from.y)))
        var view = target.contentView?.superview?.hitTest(inWindow)
        NSLog("debugDrags %@ on %@", "\(numbers)", view.map { String(describing: type(of: $0)) } ?? "nothing")
        let yes: @convention(block) (AnyObject, AnyObject?) -> Bool = { _, _ in true }
        while let next = view {
            let name = #selector(NSView.acceptsFirstMouse(for:))
            class_replaceMethod(type(of: next), name, imp_implementationWithBlock(yes), "c@:@")
            view = next.superview
        }
        send(.leftMouseDown, from)
        let moves = from == to ? 0 : 20
        for index in 0..<moves {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(index + 1)) {
                let part = CGFloat(index + 1) / CGFloat(moves)
                send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
            }
        }
        guard step.last != "hold" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(moves + 2)) { send(.leftMouseUp, to) }
    }

    /// The app's own window as the window server shows it, sheets included. `cacheDisplay` alone leaves
    /// scrolling content blank on macOS 26. (The call is hidden from newer SDKs but allowed for own windows.)
    @MainActor
    private static func picture(of window: NSWindow) -> NSBitmapImageRep? {
        typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let shown = window.attachedSheet ?? window
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
           let image = unsafeBitCast(symbol, to: Grab.self)(.null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(shown.windowNumber), CGWindowImageOption.boundsIgnoreFraming.rawValue)?.takeRetainedValue() {
            return NSBitmapImageRep(cgImage: image)
        }
        guard let frame = window.contentView?.superview, let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return nil }
        frame.cacheDisplay(in: frame.bounds, to: bitmap)
        return bitmap
    }

    /// `-debugSnapshot <file.png>` saves a picture of the main window after ten seconds and quits,
    /// so a screen can be checked without screen-recording permission.
    func applicationDidFinishLaunching(_ notification: Notification) {
        // `-debugWindowSize 1500,1300`
        let size = (UserDefaults.standard.string(forKey: "debugWindowSize") ?? "").split(separator: ",").compactMap { Double($0) }
        if size.count == 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                NSApp.windows.first { $0.isVisible && $0.frame.height > 300 }?.setContentSize(NSSize(width: size[0], height: size[1]))
            }
        }
        let drags = Self.debugDrags()
        if !drags.isEmpty {
            // A background window drops clicks; let it take them without coming to the front.
            let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
            for (type, name) in [(NSWindow.self as AnyClass, "isKeyWindow"), (NSApplication.self, "isActive")] {
                if let method = class_getInstanceMethod(type, NSSelectorFromString(name)) { method_setImplementation(method, imp_implementationWithBlock(yes)) }
            }
        }
        for (index, points) in drags.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6 + Double(index) * 2) { MainActor.assumeIsolated { Self.drag(points) } }
        }
        if let path = UserDefaults.standard.string(forKey: "debugSnapshot") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 10 + Double(drags.count) * 2) {
                if let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.height > 300 }) {
                    MainActor.assumeIsolated { Self.picture(of: window) }.flatMap { try? $0.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
                }
                NSApp.terminate(nil)
            }
        }
        guard UserDefaults.standard.string(forKey: "workforceSelfTest") != nil else { return }
        MainActor.assumeIsolated { WorkforceMacSupport.shared.start() }
    }
    #endif
}
