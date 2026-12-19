// stockbar: stock prices and charts in the macOS menu bar. One file, no dependency.
// Build, check and release: see the Makefile. Login item: ./stockbar --install | --uninstall. Picture of the panel: ./stockbar --snapshot out.png [range]
// Build to a new file and mv it (the Makefile does): do not write over a binary that runs.
// Configuration: config.yaml next to the binary.
import AppKit
import SwiftUI
import Charts

// MARK: data

// shortcut: unofficial Yahoo endpoint with no key; if it stops, replace fetch() and parse().
struct Point { let t: Date; let p: Double }
struct Quote {
    let name: String
    let price, base: Double   // base = the close before the start of the range
    let day, change: Double   // percent: against the close before / against base
    let points: [Point]
}

let ranges: [(label: String, code: String, interval: String)] = [
    ("1D", "1d", "5m"), ("5D", "5d", "15m"), ("1M", "1mo", "1d"), ("6M", "6mo", "1d"),
    ("YTD", "ytd", "1d"), ("1Y", "1y", "1d"), ("5Y", "5y", "1wk"),
]

func parse(_ data: Data) -> Quote? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let chart = root["chart"] as? [String: Any],
          let r = (chart["result"] as? [[String: Any]])?.first,
          let meta = r["meta"] as? [String: Any],
          let price = meta["regularMarketPrice"] as? Double,
          let base = meta["chartPreviousClose"] as? Double, base > 0,
          let ind = r["indicators"] as? [String: Any],
          let q = (ind["quote"] as? [[String: Any]])?.first,
          let raw = q["close"] as? [Any] else { return nil }
    // Pair each time with its close before the null closes go, or the times shift.
    var pts: [Point] = []
    for (t, c) in zip((r["timestamp"] as? [Any]) ?? [], raw) {
        if let t = t as? Double, let c = c as? Double { pts.append(Point(t: Date(timeIntervalSince1970: t), p: c)) }
    }
    let closes = raw.compactMap { $0 as? Double }
    let prev = closes.count >= 2 ? closes[closes.count - 2] : base
    return Quote(name: (meta["shortName"] as? String) ?? "", price: price, base: base,
                 day: (price / prev - 1) * 100, change: (price / base - 1) * 100, points: pts)
}

func fetch(_ symbol: String, _ range: String, _ interval: String, done: @escaping (Quote?) -> Void) {
    let s = symbol.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? symbol
    let u = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(s)?range=\(range)&interval=\(interval)")!
    var req = URLRequest(url: u, timeoutInterval: 15)
    req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")  // Yahoo refuses the default agent
    URLSession.shared.dataTask(with: req) { data, _, _ in done(data.flatMap(parse)) }.resume()
}

func fetchSync(_ symbol: String, _ range: String, _ interval: String) -> Quote? {
    let sem = DispatchSemaphore(value: 0)
    var out: Quote?
    fetch(symbol, range, interval) { out = $0; sem.signal() }
    sem.wait()
    return out
}

// MARK: configuration

struct Config {
    var tickers: [String] = []
    var refresh = 300.0
    var range = "1mo"
    var error: String?
}

// shortcut: reads only the YAML subset this file uses ("key: value", one "tickers:" list, # comments);
// change to a real YAML library when the file needs nested values.
func parseConfig(_ text: String) -> Config {
    var c = Config()
    var list = ""
    let ok = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-^=")
    for (n, full) in text.components(separatedBy: .newlines).enumerated() {
        let line = (full.components(separatedBy: "#").first ?? "").trimmingCharacters(in: .whitespaces)
        if line.isEmpty { continue }
        func fail(_ why: String) -> Config { c.error = "config.yaml line \(n + 1): \(why)"; return c }
        func clean(_ s: Substring) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'")) }
        if line.hasPrefix("-") {
            let v = clean(line.dropFirst()).uppercased()
            guard list == "tickers" else { return fail("a list item with no \"tickers:\" before it") }
            guard !v.isEmpty, v.count <= 12, v.unicodeScalars.allSatisfy(ok.contains) else { return fail("\"\(v)\" is not a ticker") }
            if !c.tickers.contains(v) { c.tickers.append(v) }
            continue
        }
        guard let colon = line.firstIndex(of: ":") else { return fail("no \"key: value\"") }
        let key = clean(line[..<colon]), value = clean(line[line.index(after: colon)...])
        list = ""
        switch key {
        case "tickers":
            guard value.isEmpty else { return fail("put each ticker on its own \"- \" line") }
            list = key
        case "refresh_seconds":
            guard let v = Double(value), v >= 30 else { return fail("refresh_seconds must be a number, 30 or more") }
            c.refresh = v
        case "default_range":
            guard ranges.contains(where: { $0.code == value }) else { return fail("default_range \"\(value)\" is not known") }
            c.range = value
        default: return fail("the key \"\(key)\" is not known")
        }
    }
    return c
}

let configFile = Bundle.main.executableURL!.resolvingSymlinksInPath()
    .deletingLastPathComponent().appendingPathComponent("config.yaml")

func loadConfig() -> Config {
    guard let text = try? String(contentsOf: configFile, encoding: .utf8) else {
        return Config(error: "config.yaml is not there: \(configFile.path)")
    }
    return parseConfig(text)
}

// MARK: state

final class Store: ObservableObject {
    @Published var config = Config()
    @Published var quotes: [String: Quote] = [:]
    @Published var charts: [String: Quote] = [:]  // key "symbol|range"
    @Published var failed: Set<String> = []       // chart keys with no answer and no older chart
    @Published var expanded: String?
    @Published var range = ""
    @Published var updated: Date?
    var onTitle: (String) -> Void = { _ in }

    func refresh() {
        let c = loadConfig()
        // On a config error, keep the last good list: an edit in progress must not empty the panel.
        config = c.error != nil && !config.tickers.isEmpty ? Config(tickers: config.tickers, refresh: config.refresh, range: config.range, error: c.error) : c
        if range.isEmpty { range = config.range }
        for t in config.tickers {
            fetch(t, "1mo", "1d") { q in
                DispatchQueue.main.async {
                    guard let q else { return }  // keeps the last good numbers
                    self.quotes[t] = q
                    self.updated = Date()
                    if t == self.config.tickers.first { self.onTitle(String(format: "%@ %+.1f%%", t, q.day)) }
                }
            }
        }
        loadChart()
    }

    // Always asks again: a kept chart shows at once, and the new one replaces it.
    func loadChart() {
        guard let t = expanded, let r = ranges.first(where: { $0.code == range }) else { return }
        let key = "\(t)|\(r.code)"
        failed.remove(key)
        fetch(t, r.code, r.interval) { q in
            DispatchQueue.main.async {
                if let q { self.charts[key] = q } else if self.charts[key] == nil { self.failed.insert(key) }
            }
        }
    }
}

// MARK: views

let upColor = Color(red: 0.0, green: 0.80, blue: 0.47), downColor = Color(red: 1.0, green: 0.30, blue: 0.30)
func tone(_ v: Double) -> Color { v >= 0 ? upColor : downColor }
func pct(_ v: Double) -> String { String(format: "%+.2f%%", v) }
func stamp(_ d: Date, _ f: String) -> String { let x = DateFormatter(); x.dateFormat = f; return x.string(from: d) }

struct ChartView: View {
    let q: Quote
    let range: String
    @State private var hover: Int?

    var body: some View {
        let pts = q.points, intraday = range == "1d" || range == "5d", color = tone(q.change)
        let all = pts.map(\.p) + (range == "1d" ? [q.base] : [])
        let pad = max(((all.max() ?? 1) - (all.min() ?? 0)) * 0.08, 0.01)
        let lo = (all.min() ?? 0) - pad, hi = (all.max() ?? 1) + pad
        let axisFormat = range == "1d" ? "HH:mm" : range == "5d" ? "EEE" : range == "5y" ? "yyyy" : "MMM d"
        let shown = hover.flatMap { $0 < pts.count ? pts[$0] : nil }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.2f", shown?.p ?? q.price)).font(.system(size: 22, weight: .semibold)).monospacedDigit()
                if let s = shown {
                    Text(stamp(s.t, intraday ? "EEE d MMM, HH:mm" : "d MMM yyyy")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(String(format: "%+.2f (%@)", q.price - q.base, pct(q.change))).font(.callout.weight(.medium)).foregroundStyle(color).monospacedDigit()
                }
            }
            // x is the point number, not the time: a time axis draws long flat lines over nights and weekends.
            Chart {
                ForEach(pts.indices, id: \.self) { i in
                    AreaMark(x: .value("i", i), yStart: .value("lo", lo), yEnd: .value("p", pts[i].p))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("i", i), y: .value("p", pts[i].p))
                        .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                }
                if range == "1d" {
                    RuleMark(y: .value("prev", q.base)).foregroundStyle(.gray.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                if let h = hover, h < pts.count {
                    RuleMark(x: .value("i", h)).foregroundStyle(.white.opacity(0.35))
                    PointMark(x: .value("i", h), y: .value("p", pts[h].p)).foregroundStyle(color).symbolSize(40)
                }
            }
            .chartYScale(domain: lo...hi)
            .chartXScale(domain: 0...max(pts.count - 1, 1))
            .chartXAxis {
                AxisMarks(values: [1, 3, 5].map { pts.count * $0 / 7 }) { v in
                    AxisGridLine().foregroundStyle(.white.opacity(0.06))
                    AxisValueLabel { if let i = v.as(Int.self), i < pts.count { Text(stamp(pts[i].t, axisFormat)) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(.white.opacity(0.06))
                    AxisValueLabel()
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                        if case .active(let loc) = phase, let f = proxy.plotFrame, !pts.isEmpty,
                           let x: Double = proxy.value(atX: loc.x - geo[f].origin.x) {
                            hover = min(max(Int(x.rounded()), 0), pts.count - 1)
                        } else { hover = nil }
                    }
                }
            }
            .frame(height: 150)
        }
    }
}

struct RowView: View {
    @ObservedObject var store: Store
    let symbol: String

    var body: some View {
        let q = store.quotes[symbol], open = store.expanded == symbol
        VStack(spacing: 10) {
            Button {
                store.expanded = open ? nil : symbol
                store.loadChart()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(symbol).font(.system(size: 14, weight: .bold))
                        Text(q?.name ?? "…").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if let q {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(String(format: "%.2f", q.price)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                            Text("1M " + pct(q.change)).font(.caption2).foregroundStyle(tone(q.change)).monospacedDigit()
                        }
                        Text(pct(q.day)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                            .frame(width: 68).padding(.vertical, 5).background(tone(q.day), in: RoundedRectangle(cornerRadius: 6))
                    } else {
                        Text("no data").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                let key = "\(symbol)|\(store.range)"
                if let c = store.charts[key], c.points.count >= 2 {
                    ChartView(q: c, range: store.range)
                } else {
                    Group {
                        // A mutual fund has one price a day, and a line needs two points.
                        if store.charts[key] != nil { Text("One price a day. Use 5D or longer.") }
                        else if store.failed.contains(key) { Text("No data. Click Refresh.") }
                        else { ProgressView().controlSize(.small) }
                    }
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 186)
                }
                HStack(spacing: 4) {
                    ForEach(ranges, id: \.code) { r in
                        Button {
                            store.range = r.code
                            store.loadChart()
                        } label: {
                            Text(r.label).font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 4)
                                .background(store.range == r.code ? Color.white.opacity(0.16) : .clear, in: Capsule())
                                .foregroundStyle(store.range == r.code ? .primary : .secondary)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(open ? Color.white.opacity(0.05) : .clear)
    }
}

struct PanelView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Stocks").font(.headline)
                Spacer()
                if let u = store.updated { Text("updated " + stamp(u, "HH:mm:ss")).font(.caption2).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            ForEach(store.config.tickers, id: \.self) { t in
                Divider().opacity(0.4)
                RowView(store: store, symbol: t)
            }
            if let e = store.config.error {
                Divider().opacity(0.4)
                Text(e).font(.caption).foregroundStyle(downColor).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 8)
            }
            Divider().opacity(0.4)
            HStack(spacing: 16) {
                Button("Refresh") { store.refresh() }
                Button("Edit config…") {
                    // TextEdit by name: the default program for a .yaml file can be Xcode or nothing.
                    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-e", configFile.path]; try? p.run()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.vertical, 9)
        }
        .frame(width: 380)
        .background(Color(red: 0.07, green: 0.07, blue: 0.09))
        .environment(\.colorScheme, .dark)  // the panel is always dark, also in --snapshot
    }
}

// MARK: app

final class App: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    let store = Store()
    var timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        item.autosaveName = "stockbar"
        item.button?.title = "…"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        let host = NSHostingController(rootView: PanelView(store: store))
        host.sizingOptions = .preferredContentSize  // the popover follows the open and closed chart
        popover.contentViewController = host
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        store.onTitle = { [weak self] in self?.item.button?.title = $0 }
        tick()
    }

    // One-shot timer: a change of refresh_seconds in the file applies at the next refresh.
    func tick() {
        store.refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: max(30, store.config.refresh), repeats: false) { [weak self] _ in self?.tick() }
    }

    @objc func toggle() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        // Quick open and close must not send all the requests again: Yahoo can refuse a busy address.
        if store.updated.map({ Date().timeIntervalSince($0) > 15 }) ?? true { tick() }
        NSApp.activate(ignoringOtherApps: true)  // without this, a click outside does not close the panel
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }
}

// MARK: entry

let args = CommandLine.arguments

// Login item. In the binary, not the Makefile, so a release download with no compiler can use it.
if args.contains("--install") || args.contains("--uninstall") {
    let label = "local.stockbar", domain = "gui/\(getuid())"
    let plist = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    func launchctl(_ a: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = a
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
    _ = launchctl(["bootout", "\(domain)/\(label)"])  // stops a copy that runs; fails with no harm if there is none
    if args.contains("--uninstall") {
        try? FileManager.default.removeItem(at: plist)
        print("stockbar is stopped and does not start at login")
        exit(0)
    }
    let exe = Bundle.main.executableURL!.resolvingSymlinksInPath().path
    let job: [String: Any] = ["Label": label, "ProgramArguments": [exe], "RunAtLoad": true, "LimitLoadToSessionType": "Aqua"]
    do {
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: plist)
    } catch { print("cannot write \(plist.path): \(error.localizedDescription)"); exit(1) }
    sleep(2)  // launchd needs a moment after bootout
    let rc = launchctl(["bootstrap", domain, plist.path])
    print(rc == 0 ? "stockbar runs now and starts at login (from \(exe))" : "launchctl bootstrap failed with code \(rc)")
    exit(rc == 0 ? 0 : 1)
}

if args.contains("--check") {
    // Self-check of the arithmetic and the config reader, then live lines for each ticker and range.
    let sample = #"{"chart":{"result":[{"meta":{"regularMarketPrice":110,"chartPreviousClose":80},"timestamp":[10,20,30,40],"indicators":{"quote":[{"close":[90,null,100,110]}]}}]}}"#
    let q = parse(Data(sample.utf8))!
    precondition(abs(q.day - 10) < 1e-9 && abs(q.change - 37.5) < 1e-9, "parse arithmetic")
    precondition(q.points.count == 3 && q.points[1].t == Date(timeIntervalSince1970: 30) && q.points[1].p == 100, "a null close must not shift the times")
    precondition(parse(Data("{}".utf8)) == nil)
    let c = parseConfig("# c\ntickers:\n  - aapl # first\n  - \"VOO\"\n  - AAPL\nrefresh_seconds: 60\ndefault_range: 5d\n")
    precondition(c.error == nil && c.tickers == ["AAPL", "VOO"] && c.refresh == 60 && c.range == "5d", "config")
    precondition(parseConfig("tickers:\n  - AA PL\n").error?.contains("line 2") == true)
    precondition(parseConfig("refresh_seconds: 5\n").error != nil && parseConfig("colour: red\n").error != nil && parseConfig("- AAPL\n").error != nil)
    print("self-check ok")
    let cfg = loadConfig()
    if let e = cfg.error { print(e); exit(1) }
    var failed = cfg.tickers.isEmpty
    for t in cfg.tickers {
        if let q = fetchSync(t, "1mo", "1d") { print(String(format: "%@ %.2f day %+.2f%% month %+.2f%%  %@", t, q.price, q.day, q.change, q.name)) }
        else { print("\(t) NO DATA"); failed = true }
    }
    if let t = cfg.tickers.first {
        for r in ranges {
            let n = fetchSync(t, r.code, r.interval)?.points.count ?? 0
            print("\(t) \(r.label): \(n) points")
            if n < 2 { failed = true }
        }
    }
    exit(failed ? 1 : 0)
}

if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    // Draws the panel with the first ticker open and writes a PNG; a way to see the look with no screen access.
    let store = Store()
    store.config = loadConfig()
    store.range = args.count > i + 2 ? args[i + 2] : store.config.range
    for t in store.config.tickers { store.quotes[t] = fetchSync(t, "1mo", "1d") }
    store.updated = Date()
    if let t = store.config.tickers.first, let r = ranges.first(where: { $0.code == store.range }) {
        store.expanded = t
        store.charts["\(t)|\(r.code)"] = fetchSync(t, r.code, r.interval)
    }
    let png: Data? = MainActor.assumeIsolated {
        let renderer = ImageRenderer(content: PanelView(store: store))
        renderer.scale = 2
        return renderer.nsImage?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }
    guard let png else { print("render failed"); exit(1) }
    try! png.write(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}

// A new item goes to the far left, and the notch hides it when the menu bar is full.
// Ask for a place near the right side the first time; a Cmd-drag by the user replaces this value.
let posKey = "NSStatusItem Preferred Position stockbar"
if UserDefaults.standard.object(forKey: posKey) == nil { UserDefaults.standard.set(300.0, forKey: posKey) }

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
app.run()
