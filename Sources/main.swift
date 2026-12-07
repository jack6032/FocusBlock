import SwiftUI
import AppKit

// MARK: - Model

struct WorkBlock: Codable, Identifiable, Hashable {
    var id = UUID()
    var days: Set<Int> = [2, 3, 4, 5, 6] // Calendar weekday: 1 = Sun … 7 = Sat
    var start = 9 * 60                   // minutes since midnight
    var end = 17 * 60

    // shortcut: blocks can't cross midnight; split into two blocks if needed.
    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let m = c.hour! * 60 + c.minute!
        return days.contains(c.weekday!) && m >= start && m < end
    }
}

/// Self-contained page shown in place of a blocked site. Percent-encoded with an explicit UTF-8
/// charset; without it Chromium decodes data: URLs as Latin-1 and mangles non-ASCII text.
func blockPageURL(host: String) -> String {
    let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    let html = """
    <!doctype html><html lang="en"><meta charset="utf-8"><title>Blocked</title>
    <style>
    html,body{margin:0;height:100%;background:#0f0f10;color:#ededed;
      font-family:system-ui,-apple-system,"Helvetica Neue",sans-serif;-webkit-font-smoothing:antialiased}
    main{height:100%;display:grid;place-content:center;justify-items:center;gap:14px;text-align:center;padding:24px;box-sizing:border-box}
    .icon{font-size:44px;line-height:1}
    h1{margin:6px 0 0;font-size:28px;font-weight:600;letter-spacing:-.01em}
    .host{font:500 15px ui-monospace,Menlo,monospace;color:#bdbdbd;background:#1c1c1f;
      border:1px solid #2a2a2e;border-radius:999px;padding:6px 14px}
    p{margin:0;font-size:15px;color:#8e8e93;max-width:34ch;line-height:1.5}
    </style>
    <main><div class="icon" aria-hidden="true">🔒</div><h1>Focus time</h1>
    <div class="host">\(h)</div>
    <p>This site is blocked during your work block. Need a breather? Take a 15-minute break from the FocusBlock menu.</p></main></html>
    """
    return "data:text/html;charset=utf-8," + html.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
}

func isBlockedHost(_ host: String, sites: [String]) -> Bool {
    let h = host.lowercased()
    return sites.contains { s in
        let d = s.lowercased()
        return h == d || h.hasSuffix("." + d)
    }
}

/// Normalises user input like "https://www.YouTube.com/feed" to "youtube.com".
func normalizedDomain(_ input: String) -> String? {
    var s = input.trimmingCharacters(in: .whitespaces).lowercased()
    if !s.contains("://") { s = "https://" + s }
    guard var host = URL(string: s)?.host, host.contains(".") else { return nil }
    if host.hasPrefix("www.") { host.removeFirst(4) }
    return host
}

@MainActor
final class Store: ObservableObject {
    static let breakLength: TimeInterval = 15 * 60

    @Published var blocks: [WorkBlock] { didSet { save(blocks, "blocks") } }
    @Published var apps: [String] { didSet { save(apps, "apps") } }      // bundle IDs
    @Published var sites: [String] { didSet { save(sites, "sites") } }  // domains
    @Published var breakUntil: Date? { didSet { defaults.set(breakUntil, forKey: "breakUntil") } }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func load<T: Decodable>(_ key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        blocks = load("blocks") ?? [WorkBlock()]
        apps = load("apps") ?? []
        sites = load("sites") ?? ["youtube.com", "x.com", "reddit.com", "instagram.com"]
        breakUntil = defaults.object(forKey: "breakUntil") as? Date
    }

    var onBreak: Bool { (breakUntil ?? .distantPast) > Date() }
    var inWorkBlock: Bool { blocks.contains { $0.contains(Date()) } }
    var isBlocking: Bool { inWorkBlock && !onBreak }

    func startBreak() { breakUntil = Date().addingTimeInterval(Self.breakLength) }
    func endBreak() { breakUntil = nil }

    private func save<T: Encodable>(_ v: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(v), forKey: key)
    }
}

// MARK: - Enforcement

@MainActor
final class Enforcer {
    let store: Store
    private var chromiumCache: [String: Bool] = [:]
    private var timer: Timer?

    init(store: Store) {
        self.store = store
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func tick() {
        store.objectWillChange.send() // keeps menu-bar status/countdown fresh
        guard store.isBlocking, let app = NSWorkspace.shared.frontmostApplication,
              let id = app.bundleIdentifier else { return }

        if store.apps.contains(id) {
            app.hide() // hide, not terminate, so unsaved work is never lost
            return
        }
        if !store.sites.isEmpty, isChromium(app) { checkBrowser(id) }
    }

    /// Any Chromium browser (Chrome, Helium, Brave, Edge, Arc, Vivaldi…) ships an AppleScript
    /// dictionary plus a "<Name> Framework.framework". Electron apps have the framework but no sdef.
    private func isChromium(_ app: NSRunningApplication) -> Bool {
        let id = app.bundleIdentifier ?? ""
        if let cached = chromiumCache[id] { return cached }
        var result = false
        if let url = app.bundleURL, let bundle = Bundle(url: url),
           bundle.object(forInfoDictionaryKey: "OSAScriptingDefinition") != nil,
           let fws = try? FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent("Contents/Frameworks").path) {
            result = fws.contains { $0.hasSuffix(" Framework.framework") }
        }
        chromiumCache[id] = result
        return result
    }

    private func checkBrowser(_ bundleID: String) {
        let get = "tell application id \"\(bundleID)\" to if (count of windows) > 0 then return URL of active tab of front window"
        guard let urlString = run(get), let host = URL(string: urlString)?.host,
              isBlockedHost(host, sites: store.sites) else { return }
        let page = blockPageURL(host: host)
        _ = run("tell application id \"\(bundleID)\" to set URL of active tab of front window to \"\(page)\"")
    }

    private func run(_ source: String) -> String? {
        var err: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&err).stringValue
    }
}

// MARK: - UI

@MainActor func showSettings(_ openWindow: OpenWindowAction) {
    openWindow(id: "settings")
    NSApp.activate(ignoringOtherApps: true)
}

struct MenuView: View {
    @ObservedObject var store: Store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(status).font(.headline)
            if store.onBreak, let until = store.breakUntil {
                Text("Break ends \(until, style: .relative)").foregroundStyle(.secondary)
                Button("End break now") { store.endBreak() }
            } else if store.inWorkBlock {
                Button("Take a 15-minute break") { store.startBreak() }
            }
            Divider()
            Button("Settings…") { showSettings(openWindow) }
            Button("Quit") { NSApp.terminate(nil) }
        }
        .padding(12)
        .frame(width: 240, alignment: .leading)
    }

    var status: String {
        store.onBreak ? "On break" : store.isBlocking ? "Blocking — focus time" : "Not in a work block"
    }
}

struct SettingsView: View {
    @ObservedObject var store: Store
    @State private var newSite = ""
    private let dayLetters = ["S", "M", "T", "W", "T", "F", "S"]

    var body: some View {
        Form {
            Section("Work blocks") {
                ForEach($store.blocks) { $block in
                    HStack {
                        ForEach(1...7, id: \.self) { d in
                            Toggle(dayLetters[d - 1], isOn: Binding(
                                get: { block.days.contains(d) },
                                set: { if $0 { block.days.insert(d) } else { block.days.remove(d) } }))
                                .toggleStyle(.button)
                                .accessibilityLabel(Calendar.current.weekdaySymbols[d - 1])
                        }
                        DatePicker("From", selection: time($block.start), displayedComponents: .hourAndMinute)
                        DatePicker("to", selection: time($block.end), displayedComponents: .hourAndMinute)
                        Button(role: .destructive) { store.blocks.removeAll { $0.id == block.id } } label: {
                            Image(systemName: "minus.circle")
                        }.buttonStyle(.borderless).accessibilityLabel("Remove block")
                    }
                    .labelsHidden()
                    if block.start >= block.end {
                        Text("End must be after start (split overnight blocks in two).").foregroundStyle(.red).font(.caption)
                    }
                }
                Button("Add block") { store.blocks.append(WorkBlock()) }
            }

            Section("Blocked apps") {
                ForEach(store.apps, id: \.self) { id in
                    HStack {
                        Text(appName(id))
                        Spacer()
                        Button("Remove") { store.apps.removeAll { $0 == id } }.buttonStyle(.borderless)
                    }
                }
                Button("Add app…", action: pickApps)
            }

            Section("Blocked sites (any Chromium browser)") {
                ForEach(store.sites, id: \.self) { site in
                    HStack {
                        Text(site)
                        Spacer()
                        Button("Remove") { store.sites.removeAll { $0 == site } }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("example.com", text: $newSite).onSubmit(addSite)
                    Button("Add", action: addSite).disabled(normalizedDomain(newSite) == nil)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 520)
        .onAppear { NSApp.activate(ignoringOtherApps: true) }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(minutes.wrappedValue) * 60) },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                minutes.wrappedValue = c.hour! * 60 + c.minute!
            })
    }

    private func addSite() {
        guard let d = normalizedDomain(newSite) else { return }
        if !store.sites.contains(d) { store.sites.append(d) }
        newSite = ""
    }

    private func pickApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier, !store.apps.contains(id) {
                store.apps.append(id)
            }
        }
    }

    private func appName(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?
            .deletingPathExtension().lastPathComponent ?? id
    }
}

// MARK: - App

@main
struct FocusBlockApp: App {
    @StateObject private var store: Store
    private let enforcer: Enforcer

    init() {
        if CommandLine.arguments.contains("--selftest") { selfTest(); exit(0) }
        if let i = CommandLine.arguments.firstIndex(of: "--render-screenshots"), i + 1 < CommandLine.arguments.count {
            renderScreenshots(to: CommandLine.arguments[i + 1]); exit(0)
        }
        let s = Store()
        _store = StateObject(wrappedValue: s)
        enforcer = Enforcer(store: s)
    }

    var body: some Scene {
        // First scene + regular window (not Settings) so it shows on launch and when the app is opened again.
        Window("FocusBlock", id: "settings") { SettingsView(store: store) }
            .windowResizability(.contentSize)

        MenuBarExtra {
            MenuView(store: store)
        } label: {
            Image(systemName: store.isBlocking ? "lock.fill" : store.onBreak ? "cup.and.saucer" : "lock.open")
        }
        .menuBarExtraStyle(.window)
    }
}

/// Dev-only: renders the UI with demo data to PNGs for the README (no Screen Recording permission needed).
@MainActor func renderScreenshots(to dir: String) {
    let suite = "local.focusblock.screenshots"
    let demo = Store(defaults: UserDefaults(suiteName: suite)!)
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    demo.blocks = [WorkBlock(start: 9 * 60, end: 12 * 60), WorkBlock(start: 13 * 60, end: 17 * 60 + 30)]
    demo.apps = ["com.apple.Music", "com.apple.TV"]
    demo.sites = ["youtube.com", "reddit.com"]

    func write<V: View>(_ view: V, _ name: String) {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .darkAqua)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3)) // let the grouped Form lay out
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
    write(SettingsView(store: demo), "settings.png")
    write(MenuView(store: demo).background(Color(nsColor: .windowBackgroundColor)), "menu.png")
}

func selfTest() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let block = WorkBlock(days: [2], start: 9 * 60, end: 17 * 60)
    let mon10 = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10))! // Monday
    let mon17 = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 17))!
    let tue10 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 10))!
    precondition(block.contains(mon10, calendar: cal))
    precondition(!block.contains(mon17, calendar: cal))
    precondition(!block.contains(tue10, calendar: cal))
    precondition(isBlockedHost("www.youtube.com", sites: ["youtube.com"]))
    precondition(isBlockedHost("YouTube.com", sites: ["youtube.com"]))
    precondition(!isBlockedHost("notyoutube.com", sites: ["youtube.com"]))
    precondition(normalizedDomain("https://www.YouTube.com/feed") == "youtube.com")
    precondition(normalizedDomain("reddit.com") == "reddit.com")
    precondition(normalizedDomain("nonsense") == nil)
    let page = blockPageURL(host: "www.youtube.com")
    precondition(page.hasPrefix("data:text/html;charset=utf-8,") && !page.contains("\"") && !page.contains(" "))
    precondition(page.removingPercentEncoding!.contains(">youtube.com<"))
    print("selftest ok")
}
