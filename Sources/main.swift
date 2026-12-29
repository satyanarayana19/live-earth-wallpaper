import AppKit
import MetalKit
import ServiceManagement

let args = CommandLine.arguments
func arg(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
let resources = arg("--resources").map { URL(fileURLWithPath: $0) } ?? Bundle.main.resourceURL!

// Command line checks: --positions DATE, or --render FILE [--date DATE] [--mouse x,y] [--weather] [--live]
let iso = ISO8601DateFormatter()
if let d = arg("--positions").flatMap(iso.date) {
    let k = Sky(date: d)
    print(String(format: "sunRA %.4f sunDec %.4f moonRA %.4f moonDec %.4f lit %.2f%% | sun over %.2f,%.2f moon over %.2f,%.2f",
                 k.sunRA, k.sunLat, k.moonRA, k.moonLat, k.illuminated*100, k.sunLat, k.sunLon, k.moonLat, k.moonLon))
    exit(0)
}
if let out = arg("--render") {
    if args.contains("--weather") {
        var waiting = true; Weather.shared.refreshIfNeeded { waiting = false }
        while waiting { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    }
    let shared = try Shared(resources: resources)
    if args.contains("--live") {
        shared.live.refresh(aurora: true, clouds: true); shared.live.refreshStation()
        let end = Date().addingTimeInterval(50)
        while Date() < end && !(shared.live.auroraReady && shared.live.station != nil && shared.live.cloudCount > 1) { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    }
    let r = Renderer(shared: shared, width: 3456, height: 2234, scale: 2)
    let m = arg("--mouse")?.split(separator: ",").compactMap { Float($0) }
    r.savePNG(URL(fileURLWithPath: out), date: arg("--date").flatMap(iso.date) ?? Date(), time: Double(arg("--time") ?? "3")!,
              mouse: m.map { SIMD3($0[0], $0[1], 1) } ?? SIMD3(0.5, 0.5, 0), fx: Effects())
    exit(0)
}

/// Smooth enough for the slow movement, and light on the battery.
let framesPerSecond = 12

final class Wallpaper: NSObject, MTKViewDelegate {
    let window: NSWindow, view: MTKView, renderer: Renderer, screenFrame: CGRect
    unowned let app: AppDelegate
    private var timer: Timer?, rate = 0
    private let start = CACurrentMediaTime()

    init(screen: NSScreen, app: AppDelegate) {
        self.app = app; screenFrame = screen.frame
        let k = screen.backingScaleFactor, f = screen.frame
        renderer = Renderer(shared: app.shared, width: Int(f.width*k), height: Int(f.height*k), scale: k)
        window = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
        view = MTKView(frame: CGRect(origin: .zero, size: f.size), device: app.shared.device)
        super.init()
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))  // above the wallpaper, below the icons
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true; window.isReleasedWhenClosed = false; window.hasShadow = false; window.backgroundColor = .black
        view.colorPixelFormat = .bgra8Unorm; view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.autoResizeDrawable = false; view.drawableSize = CGSize(width: renderer.w, height: renderer.h)
        view.delegate = self; view.isPaused = true; view.enableSetNeedsDisplay = false
        window.contentView = view; window.setFrame(f, display: true); window.orderFront(nil)
    }
    /// A plain timer costs less than MTKView's own display-linked loop. A rate of 0 stops drawing.
    func run(_ fps: Int) {
        guard fps != rate else { return }
        rate = fps; timer?.invalidate(); timer = nil
        guard fps > 0 else { return }
        let t = Timer(timeInterval: 1 / Double(fps), repeats: true) { [weak self] _ in self?.view.draw() }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let d = view.currentDrawable, let cmd = app.shared.queue.makeCommandBuffer() else { return }
        renderer.encode(to: d.texture, in: cmd, date: Date(), time: (CACurrentMediaTime() - start).truncatingRemainder(dividingBy: 36000), mouse: SIMD3(0.5, 0.5, 0), fx: app.fx)
        cmd.present(d); cmd.commit()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let shared = try! Shared(resources: resources)
    var fx = Effects(), walls: [Wallpaper] = [], paused = false, asleep = false
    var item: NSStatusItem!
    let store = UserDefaults.standard

    func applicationDidFinishLaunching(_ n: Notification) {
        func saved(_ k: String) -> Bool { store.object(forKey: k) as? Bool ?? true }
        fx = Effects(stars: saved("stars"), glow: saved("glow"), mouse: false, labels: saved("labels"), midnight: saved("midnight"), temps: saved("temps"), comets: saved("comets"),
                     aurora: saved("aurora"), clouds: saved("clouds"), station: saved("station"))
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "globe.asia.australia.fill", accessibilityDescription: "Live Earth")
        item.menu = NSMenu(); item.menu!.delegate = self
        rebuild()
        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(rebuild), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        nc.addObserver(self, selector: #selector(refresh), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        ws.addObserver(self, selector: #selector(sleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(wake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 5; RunLoop.main.add(t, forMode: .common)
    }
    @objc func rebuild() {
        walls.forEach { $0.run(0); $0.window.close() }
        walls = NSScreen.screens.map { Wallpaper(screen: $0, app: self) }
        refresh()
    }
    @objc func sleep() { asleep = true; refresh() }
    @objc func wake() { asleep = false; refresh() }
    @objc func refresh() {
        if fx.temps && fx.labels && !paused && !asleep { Weather.shared.refreshIfNeeded() }
        if !paused && !asleep { shared.live.refresh(aurora: fx.aurora, clouds: fx.clouds); if fx.station { shared.live.refreshStation() } }
        for w in walls {
            w.run(paused || asleep || !w.window.occlusionState.contains(.visible) ? 0 : framesPerSecond)
        }
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: String, _ a: Selector, _ on: Bool = false, _ key: String? = nil) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self; i.state = on ? .on : .off; i.representedObject = key; m.addItem(i)
        }
        add(paused ? "Resume" : "Pause", #selector(togglePause)); m.addItem(.separator())
        add("Twinkling Stars", #selector(toggle(_:)), fx.stars, "stars"); add("Comets", #selector(toggle(_:)), fx.comets, "comets"); add("Glowing Sun", #selector(toggle(_:)), fx.glow, "glow")
        add("Aurora (NOAA)", #selector(toggle(_:)), fx.aurora, "aurora"); add("Moving Clouds (EUMETSAT)", #selector(toggle(_:)), fx.clouds, "clouds")
        add("Space Station (live)", #selector(toggle(_:)), fx.station, "station")
        add("City Times", #selector(toggle(_:)), fx.labels, "labels"); add("Midnight Line", #selector(toggle(_:)), fx.midnight, "midnight"); add("Temperatures (Open-Meteo.com)", #selector(toggle(_:)), fx.temps, "temps")
        m.addItem(.separator()); add("Start at Login", #selector(toggleLogin), SMAppService.mainApp.status == .enabled)
        m.addItem(.separator()); add("Quit Live Earth", #selector(quit))
    }
    @objc func togglePause() { paused.toggle(); refresh() }
    @objc func toggle(_ i: NSMenuItem) {
        guard let k = i.representedObject as? String else { return }
        switch k { case "stars": fx.stars.toggle(); case "glow": fx.glow.toggle(); case "comets": fx.comets.toggle(); case "midnight": fx.midnight.toggle();
        case "station": fx.station.toggle(); refresh()
        case "aurora": fx.aurora.toggle(); refresh(); case "clouds": fx.clouds.toggle(); refresh(); case "temps": fx.temps.toggle(); refresh(); default: fx.labels.toggle() }
        store.set(i.state == .off, forKey: k)
    }
    @objc func toggleLogin() {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { NSAlert(error: error).runModal() }
    }
    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
