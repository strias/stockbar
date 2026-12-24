// VeoStocks (stockbar before 1.6.0): stock prices and charts in the macOS menu bar. One file, no dependency.
// Build, check, install and release: see the Makefile (it builds VeoStocks.app around this file).
// Configuration: ~/Library/Application Support/veostocks/config.yaml (VEOSTOCKS_CONFIG=<path> overrides it).
// Picture of the panel with no screen access: VeoStocks --snapshot out.png [range]
import AppKit
import SwiftUI
import Charts
import UserNotifications
import ServiceManagement

// MARK: data

// shortcut: unofficial Yahoo endpoint with no key; if it stops, replace fetch() and parse().
struct Point { let t: Date; let p: Double }

struct Marker {
    enum Kind { case event, dividend, split }
    var t: Date
    var label: String
    let kind: Kind
    var color = "orange"  // your events only; dividends and splits keep the color of their kind
}

struct Quote {
    let name: String
    let price, base: Double   // base = the close before the start of the range
    let day, change: Double   // percent: against the close before / against base
    let points: [Point]
    let markers: [Marker]     // dividends and splits in the range
    var zone = TimeZone.current  // the time zone of the exchange
    var currency = ""            // USD, JPY ...; a row shows it when the list has more than one
    var pre: Date? = nil                   // the start of pre-market trading of the session
    var session: Range<Date>? = nil        // the regular hours of the last trading day

    // 0 = pre-market, 1 = regular hours, 2 = after hours. Only 5-minute quotes hold the other hours.
    func part(_ t: Date) -> Int { guard let s = session else { return 1 }; return t < s.lowerBound ? 0 : t >= s.upperBound ? 2 : 1 }

    // The last price outside the regular hours, against the regular price. nil during regular hours.
    var ext: (label: String, price: Double, change: Double)? {
        guard let last = points.last, let pre, last.t >= pre, price > 0 else { return nil }
        switch part(last.t) {
        case 0: return ("Pre-market", last.p, (last.p / price - 1) * 100)
        case 2: return ("After hours", last.p, (last.p / price - 1) * 100)
        default: return nil
        }
    }
}

// Day and month limits are those of the exchange, not of the Mac: a Sydney clock is a day ahead of New York.
func cal(_ z: TimeZone) -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = z; return c }
// Your event is a date with no time: the same date at the exchange.
func eventDay(_ t: Date, _ zone: TimeZone) -> Date { cal(zone).date(from: cal(.current).dateComponents([.year, .month, .day], from: t))! }

let ranges: [(label: String, code: String, interval: String, words: String)] = [
    ("1D", "1d", "5m", "today"), ("5D", "5d", "15m", "past 5 days"), ("1M", "1mo", "1d", "past month"),
    ("6M", "6mo", "1d", "past 6 months"), ("YTD", "ytd", "1d", "year to date"), ("1Y", "1y", "1d", "past year"),
    ("5Y", "5y", "1wk", "past 5 years"),
]
// The change against the last close before `cut` (the start of a range), from daily points.
func change(_ q: Quote, since cut: Date) -> Double? {
    guard let ref = q.points.last(where: { $0.t < cut })?.p, ref > 0 else { return nil }
    return (q.price / ref - 1) * 100
}
func monthStart(_ now: Date = Date(), months: Int = 1, zone: TimeZone = .current) -> Date {
    let c = cal(zone)
    return c.startOfDay(for: c.date(byAdding: .month, value: -months, to: now)!)
}

// The columns a row can show (config key "columns"), shortest first.
let columnLabels = ["1D", "5D", "1M", "3M", "6M", "YTD", "1Y"]

func columnChange(_ label: String, _ q: Quote, now: Date = Date()) -> Double? {
    switch label {
    case "1D": return q.day
    case "5D":  // the close before the last 5 trading days
        let c = q.points.map(\.p)
        guard c.count >= 6, c[c.count - 6] > 0 else { return nil }
        return (q.price / c[c.count - 6] - 1) * 100
    case "YTD": return change(q, since: cal(q.zone).date(from: cal(q.zone).dateComponents([.year], from: now))!)
    default:
        // Yahoo counts back from the last trading day, not from today: on Sunday 20 Dec 2026 its 1M base was
        // the close of 18 Nov (Friday 18 Dec minus a month), and 3M, 6M and 1Y agreed (2026-12-20).
        // So the base is the close of that date, or of the last trading day before it.
        guard let last = q.points.last?.t else { return nil }
        let day = monthStart(last, months: ["1M": 1, "3M": 3, "6M": 6, "1Y": 12][label] ?? 1, zone: q.zone)
        return change(q, since: cal(q.zone).date(byAdding: .day, value: 1, to: day)!)
    }
}

// The Yahoo range to ask for: it must hold a close from before the start of the longest column.
func quoteRange(_ cols: [String]) -> String {
    ["1mo", "1mo", "3mo", "6mo", "1y", "1y", "2y"][cols.compactMap { columnLabels.firstIndex(of: $0) }.max() ?? 0]
}

// `today` = the 5-minute quote of the same ticker. Its base is the official close before, and it fills a hole in the daily closes.
func parse(_ data: Data, today: Quote? = nil) -> Quote? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let chart = root["chart"] as? [String: Any],
          let r = (chart["result"] as? [[String: Any]])?.first,
          let meta = r["meta"] as? [String: Any],
          let price = meta["regularMarketPrice"] as? Double,
          let base = meta["chartPreviousClose"] as? Double, base > 0,
          let ind = r["indicators"] as? [String: Any],
          let q = (ind["quote"] as? [[String: Any]])?.first,
          let raw = q["close"] as? [Any] else { return nil }
    let zone = TimeZone(identifier: meta["exchangeTimezoneName"] as? String ?? "") ?? .current
    // Pair each time with its close before the null closes go, or the times shift.
    var pts: [Point] = []
    var hole: Date?  // the bar just before the last point, when it has no close
    for (t, c) in zip((r["timestamp"] as? [Any]) ?? [], raw) {
        guard let t = (t as? Double).map({ Date(timeIntervalSince1970: $0) }) else { continue }
        if let c = c as? Double {
            // On 2026-12-23 Yahoo had no close of the day before, for all US stocks: "today" was then a change of two days.
            if let h = hole, let today, let s = today.session, cal(zone).isDate(s.lowerBound, inSameDayAs: t) { pts.append(Point(t: h, p: today.base)) }
            pts.append(Point(t: t, p: c)); hole = nil
        } else { hole = t }
    }
    var marks: [Marker] = []
    let ev = r["events"] as? [String: Any]
    for v in ((ev?["dividends"] as? [String: [String: Any]]) ?? [:]).values {
        if let d = v["date"] as? Double, let a = v["amount"] as? Double {
            marks.append(Marker(t: Date(timeIntervalSince1970: d), label: String(format: "Dividend %.2f", a), kind: .dividend))
        }
    }
    for v in ((ev?["splits"] as? [String: [String: Any]]) ?? [:]).values {
        if let d = v["date"] as? Double, let s = v["splitRatio"] as? String {
            marks.append(Marker(t: Date(timeIntervalSince1970: d), label: "Split \(s)", kind: .split))
        }
    }
    let tp = meta["currentTradingPeriod"] as? [String: [String: Any]]
    let at = { (k: String, e: String) in (tp?[k]?[e] as? Double).map { Date(timeIntervalSince1970: $0) } }
    // The last close is the current price, or it is the close before when the bar of today is empty (Tokyo, funds).
    let traded = (meta["regularMarketTime"] as? Double).map { Date(timeIntervalSince1970: $0) }
    let current = pts.last.map { l in abs(l.p / price - 1) < 1e-4 || traded.map { cal(zone).isDate(l.t, inSameDayAs: $0) } ?? true } ?? true
    let prev = current ? (pts.count >= 2 ? pts[pts.count - 2].p : base) : pts.last!.p
    return Quote(name: (meta["shortName"] as? String) ?? "", price: price, base: base,
                 day: (price / prev - 1) * 100, change: (price / base - 1) * 100, points: pts, markers: marks,
                 zone: zone,
                 currency: meta["currency"] as? String ?? "", pre: at("pre", "start"),
                 session: at("regular", "start").flatMap { a in at("regular", "end").flatMap { a < $0 ? a..<$0 : nil } })
}

// Yahoo answers 429 when it gets too many calls. The app then stops its own refreshes: 1 minute, 2, 4 ... to 1 hour.
struct Backoff {
    var until = Date.distantPast, wait = 0.0
    mutating func answer(_ status: Int, _ now: Date = Date()) {
        guard now >= until else { return }  // the other answers of the same burst count once
        if status == 429 { wait = min(max(60, wait * 2), 3600); until = now.addingTimeInterval(wait) } else if status == 200 { wait = 0 }
    }
}
var yahoo = Backoff()  // main thread only

func get(_ url: URL, done: @escaping (Data?) -> Void) {
    var req = URLRequest(url: url, timeoutInterval: 15)
    req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")  // Yahoo refuses the default agent
    URLSession.shared.dataTask(with: req) { data, resp, _ in
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if url.host == "query1.finance.yahoo.com" { DispatchQueue.main.async { yahoo.answer(status) } }
        done(status == 200 ? data : nil)
    }.resume()
}

func fetch(_ symbol: String, _ range: String, _ interval: String, today: Quote? = nil, done: @escaping (Quote?) -> Void) {
    let s = symbol.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? symbol
    // 5-minute bars (the 1D chart and the mini chart) include pre-market and after-hours trading.
    let pp = interval == "5m" ? "&includePrePost=true" : ""
    let u = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(s)?range=\(range)&interval=\(interval)&events=div,split\(pp)")!
    get(u) { done($0.flatMap { parse($0, today: interval == "1d" ? today : nil) }) }
}

// Ticker search for the Settings window: the Yahoo search endpoint, no key needed (2026-12-19).
struct Found { let symbol, name, kind, exchange: String }

func searchURL(_ q: String) -> URL {
    let e = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    return URL(string: "https://query1.finance.yahoo.com/v1/finance/search?q=\(e)&quotesCount=8&newsCount=0")!
}

func parseSearch(_ data: Data) -> [Found] {
    let quotes = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["quotes"] as? [[String: Any]] ?? []
    return quotes.compactMap { q in
        guard let s = q["symbol"] as? String, isTicker(s) else { return nil }  // only what the config can hold
        return Found(symbol: s, name: (q["shortname"] ?? q["longname"]) as? String ?? "",
                     kind: q["quoteType"] as? String ?? "", exchange: q["exchDisp"] as? String ?? "")
    }
}

func search(_ q: String, done: @escaping ([Found]) -> Void) {
    get(searchURL(q)) { done($0.map(parseSearch) ?? []) }
}

// The latest headlines about a ticker, from the same search endpoint.
struct News { let title, publisher: String; let link: URL; let t: Date; var picture: URL?; var id = ""; var summary = "" }

func parseNews(_ data: Data) -> [News] {
    let news = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["news"] as? [[String: Any]] ?? []
    return news.compactMap { n in
        guard let title = n["title"] as? String, let t = n["providerPublishTime"] as? Double,
              let link = (n["link"] as? String).flatMap(URL.init), link.scheme == "https" else { return nil }  // the app opens it: web pages only
        // The smallest picture that is wide enough for the card. Yahoo has none for some articles.
        let sizes = (n["thumbnail"] as? [String: Any])?["resolutions"] as? [[String: Any]] ?? []
        let picture = sizes.filter { ($0["width"] as? Int ?? 0) >= 320 }.min { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) }
            .flatMap { $0["url"] as? String }.flatMap(URL.init).flatMap { $0.scheme == "https" ? $0 : nil }
        return News(title: title, publisher: n["publisher"] as? String ?? "", link: link, t: Date(timeIntervalSince1970: t), picture: picture, id: n["uuid"] as? String ?? "")
    }
}

func fetchNews(_ symbol: String, done: @escaping ([News]?) -> Void) {
    let s = symbol.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? symbol
    get(URL(string: "https://query1.finance.yahoo.com/v1/finance/search?q=\(s)&quotesCount=0&newsCount=3")!) { data in
        guard let news = data.map(parseNews) else { return done(nil) }
        get(URL(string: "https://feeds.finance.yahoo.com/rss/2.0/headline?s=\(s)&region=US&lang=en-US")!) { done(withFeed(news, $0.map(parseFeed) ?? [])) }
    }
}

// The RSS feed of a ticker: it has a short summary of each article, but no picture and no name of the publisher.
func parseFeed(_ data: Data) -> [News] {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
    let items = (try? XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever).nodes(forXPath: "//item")) ?? []
    return items.compactMap { i in
        let text = { (k: String) in ((try? i.nodes(forXPath: k))?.first?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let link = URL(string: text("link")), link.scheme == "https", let t = f.date(from: text("pubDate")), !text("title").isEmpty else { return nil }
        var summary = text("description").replacingOccurrences(of: "</?[A-Za-z][^>]*>", with: "", options: .regularExpression)  // some have <p>
        if let end = summary.last, end.isLetter || end.isNumber || end == "," { summary += "…" }  // Yahoo cuts some at 100 characters, in a word
        return News(title: text("title"), publisher: (link.host ?? "").replacingOccurrences(of: "www.", with: ""), link: link, t: t, id: text("guid"), summary: summary)
    }
}

// The headlines with their summaries. The search has no news for crypto, funds and some exchanges: there the feed gives the
// headlines too, but not old ones (the newest for FXAIX was six months old).
func withFeed(_ news: [News], _ feed: [News], _ now: Date = Date()) -> [News] {
    if news.isEmpty { return Array(feed.filter { now.timeIntervalSince($0.t) < 30 * 86400 }.prefix(3)) }
    return news.map { n in
        var n = n
        n.summary = feed.first { !n.id.isEmpty && $0.id == n.id }?.summary ?? ""
        return n
    }
}

func ago(_ t: Date, _ now: Date = Date()) -> String {
    let m = max(0, Int(now.timeIntervalSince(t) / 60))
    return m < 60 ? "\(m)m" : m < 1440 ? "\(m / 60)h" : "\(m / 1440)d"
}

func wait<T>(_ start: (@escaping (T?) -> Void) -> Void) -> T? {
    let sem = DispatchSemaphore(value: 0)
    var out: T?
    start { out = $0; sem.signal() }
    sem.wait()
    return out
}

let dayFormat: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    f.isLenient = false
    return f
}()

// MARK: configuration

// alert = notify when the price crosses the line, up or down. In the file: "- 150 sell above (red) (alert)".
struct Line { var price: Double; var label: String; var color = "yellow"; var alert = false }

// The colors a price line can have. In the file the color ends the label: "- 150 sell above (red)".
let lineColorNames = ["yellow", "red", "green", "blue", "purple"]
// Your events: no blue or yellow, the colors of the dividends and splits from Yahoo. The first is the default.
let eventColorNames = ["orange", "red", "green", "purple", "pink"]

// A color word in parentheses at the end of a label: its range and the color.
func endColor(_ s: String, _ names: [String] = lineColorNames) -> (Range<String.Index>, String)? {
    guard let r = s.range(of: #"(^|\s)\(([A-Za-z]+)\)$"#, options: .regularExpression) else { return nil }
    let w = s[r].trimmingCharacters(in: CharacterSet(charactersIn: " ()")).lowercased()
    return names.contains(w) ? (r, w) : nil
}

// The shortest exact text of a number: 150, 863237.5, 0.25 (%g writes 863238).
func num(_ x: Double) -> String { x == x.rounded() && abs(x) < 1e15 ? String(Int(x)) : "\(x)" }

enum Rule {
    case above(Double), below(Double), move(Double)
    case cross(Double)  // from a line with "(alert)", not from the "alerts:" list
    var text: String {
        switch self {
        case .above(let x): return "above \(num(x))"
        case .below(let x): return "below \(num(x))"
        case .move(let x): return "move \(num(x))%"
        case .cross(let x): return "cross \(num(x))"
        }
    }
}

extension Rule {
    var kind: String { switch self { case .above: "above"; case .below: "below"; case .move: "move"; case .cross: "cross" } }
    var value: Double { switch self { case .above(let x), .below(let x), .move(let x), .cross(let x): x } }
    init(_ kind: String, _ x: Double) { self = kind == "below" ? .below(x) : kind == "move" ? .move(x) : .above(x) }
}

struct Lot { var shares: Double; var cost: Double }  // one purchase: shares, and the cost of one share

struct Ticker {
    let symbol: String
    var holdings: [Lot] = []
    var lines: [Line] = []
    var events: [Marker] = []
    var alerts: [Rule] = []
    var rules: [Rule] { alerts + lines.filter(\.alert).map { .cross($0.price) } }  // all that can notify
}

struct Config {
    var tickers: [Ticker] = []
    var refresh = 300.0
    var range = "1mo"
    var columns = ["1D", "1M", "6M"]
    var menuBar = "ticker"  // the first ticker; or "holdings", the gain today of your holdings; or a symbol of the list
    var news = true         // headlines under an open chart
    var error: String?
}

// Your holdings of one ticker, or their sum for one currency. today = the gain since the close before.
struct Position {
    var shares = 0.0, cost = 0.0, value = 0.0, today = 0.0
    var gain: Double { value - cost }
}

func holding(_ lots: [Lot], _ q: Quote) -> Position? {
    let n = lots.reduce(0) { $0 + $1.shares }
    guard n > 0 else { return nil }
    let v = n * q.price
    return Position(shares: n, cost: lots.reduce(0) { $0 + $1.shares * $1.cost }, value: v, today: v - v / (1 + q.day / 100))
}

// One sum for each currency, in the order of the list: the app has no exchange rates.
func holdingTotals(_ tickers: [Ticker], _ quotes: [String: Quote]) -> [(currency: String, sum: Position)] {
    var out: [(currency: String, sum: Position)] = []
    for t in tickers {
        guard let q = quotes[t.symbol], let p = holding(t.holdings, q) else { continue }
        var k = out.firstIndex { $0.currency == q.currency } ?? -1
        if k < 0 { out.append((q.currency, Position())); k = out.count - 1 }
        out[k].sum.cost += p.cost; out[k].sum.value += p.value; out[k].sum.today += p.today
    }
    return out
}

func isTicker(_ v: String) -> Bool {
    let ok = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-^=")
    return !v.isEmpty && v.count <= 12 && v.unicodeScalars.allSatisfy(ok.contains)
}

// shortcut: reads only the YAML this file uses (top-level "key: value", the "tickers:" list, and
// lines/events/alerts lists under a ticker); change to a real YAML library when it needs more.
func parseConfig(_ text: String) -> Config {
    var c = Config()
    var pinLine = 0  // where "menu_bar: NVDA" is: the list can come after it
    var inTickers = false, itemIndent = -1, sub = "", cur = -1  // cur = the ticker that gets the sub-items
    for (n, full) in text.components(separatedBy: .newlines).enumerated() {
        let raw = full.components(separatedBy: "#").first ?? ""
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty { continue }
        let indent = raw.prefix { $0 == " " || $0 == "\t" }.count
        func fail(_ why: String) -> Config { c.error = "config.yaml line \(n + 1): \(why)"; return c }
        func clean(_ s: Substring) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'")) }

        if line.hasPrefix("-") {
            guard inTickers else { return fail("a list item with no \"tickers:\" before it") }
            if itemIndent < 0 { itemIndent = indent }
            var v = clean(line.dropFirst())
            if indent <= itemIndent {  // a ticker: "- NVDA", or "- NVDA:" with a block under it
                if v.hasSuffix(":") { v = clean(v.dropLast()) }
                v = v.uppercased()
                guard isTicker(v) else { return fail("\"\(v)\" is not a ticker") }
                if let k = c.tickers.firstIndex(where: { $0.symbol == v }) { cur = k } else { c.tickers.append(Ticker(symbol: v)); cur = c.tickers.count - 1 }
                sub = ""
                continue
            }
            let i = cur
            guard i >= 0, !sub.isEmpty else { return fail("an item with no \"holdings:\", \"lines:\", \"events:\" or \"alerts:\" before it") }
            guard !v.isEmpty else { return fail("an item with no text") }  // parts[0] below needs one word
            let parts = v.split(separator: " ", maxSplits: 1).map(String.init)
            let rest = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
            switch sub {
            case "lines":
                guard let p = Double(parts[0].replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")), p > 0
                else { return fail("a line needs a price first, like \"- 150 cost basis\"") }
                var label = rest, color = "yellow", alert = false
                if let (r, _) = endColor(label, ["alert"]) { alert = true; label = label[..<r.lowerBound].trimmingCharacters(in: .whitespaces) }
                if let (r, w) = endColor(label) { color = w; label = label[..<r.lowerBound].trimmingCharacters(in: .whitespaces) }
                c.tickers[i].lines.append(Line(price: p, label: label, color: color, alert: alert))
            case "events":
                guard let d = dayFormat.date(from: parts[0]) else { return fail("an event needs a date first, like \"- 2025-09-15 RSU vest\"") }
                var label = rest, color = eventColorNames[0]
                if let (r, w) = endColor(rest, eventColorNames) { color = w; label = rest[..<r.lowerBound].trimmingCharacters(in: .whitespaces) }
                c.tickers[i].events.append(Marker(t: d, label: label.isEmpty ? "Event" : label, kind: .event, color: color))
            case "holdings":
                let w = v.lowercased().replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "").split(separator: " ")
                guard w.count == 3, w[1] == "at", let n = Double(w[0]), n > 0, let cost = Double(w[2]), cost >= 0
                else { return fail("a holding is shares and the cost of one share, like \"- 40 at 210\"") }
                c.tickers[i].holdings.append(Lot(shares: n, cost: cost))
            default:
                let w = v.lowercased().split(separator: " ")
                guard w.count == 2, let x = Double(w[1].replacingOccurrences(of: "%", with: "")), x > 0
                else { return fail("an alert is \"above 150\", \"below 100\" or \"move 5%\"") }
                switch w[0] {
                case "above": c.tickers[i].alerts.append(.above(x))
                case "below": c.tickers[i].alerts.append(.below(x))
                case "move": c.tickers[i].alerts.append(.move(x))
                default: return fail("an alert is \"above 150\", \"below 100\" or \"move 5%\"")
                }
            }
            continue
        }

        guard let colon = line.firstIndex(of: ":") else { return fail("no \"key: value\"") }
        let key = clean(line[..<colon]), value = clean(line[line.index(after: colon)...])
        if indent > 0 {  // "lines:", "events:" or "alerts:" under a ticker
            guard inTickers, itemIndent >= 0, indent > itemIndent, !c.tickers.isEmpty else { return fail("\"\(key)\" is indented, but is not under a ticker") }
            guard ["holdings", "lines", "events", "alerts"].contains(key), value.isEmpty else { return fail("under a ticker, use \"holdings:\", \"lines:\", \"events:\" or \"alerts:\" with a list") }
            sub = key
            continue
        }
        inTickers = false; itemIndent = -1; sub = ""
        switch key {
        case "tickers":
            guard value.isEmpty else { return fail("put each ticker on its own \"- \" line") }
            inTickers = true
        case "refresh_seconds":
            guard let v = Double(value), v >= 30 else { return fail("refresh_seconds must be a number, 30 or more") }
            c.refresh = v
        case "columns":
            let cols = value.split(separator: ",").map { clean($0).uppercased() }
            guard (1...3).contains(cols.count), cols.allSatisfy(columnLabels.contains), Set(cols).count == cols.count
            else { return fail("columns is 1 to 3 of \(columnLabels.joined(separator: ", ")), like \"columns: 1D, 1M, 6M\"") }
            c.columns = cols
        case "menu_bar":
            c.menuBar = ["ticker", "holdings"].contains(value) ? value : value.uppercased()
            pinLine = n + 1
        case "news":
            guard ["on", "off"].contains(value.lowercased()) else { return fail("news is \"on\" or \"off\"") }
            c.news = value.lowercased() == "on"
        case "default_range":
            guard ranges.contains(where: { $0.code == value }) else { return fail("default_range \"\(value)\" is not known") }
            c.range = value
        default: return fail("the key \"\(key)\" is not known")
        }
    }
    if !["ticker", "holdings"].contains(c.menuBar), !c.tickers.contains(where: { $0.symbol == c.menuBar }) {
        c.error = "config.yaml line \(pinLine): menu_bar is \"ticker\", \"holdings\" or a ticker of your list"
    }
    return c
}

// The color at the end of a line in the file. Yellow is the default, so it is written only when the
// label itself ends like a color, "sell (red)", or "(alert)": else the reader takes that word as the color.
func colorTail(_ label: String, _ color: String, _ names: [String]) -> String {
    color != names[0] || endColor(label, names + ["alert"]) != nil ? " (\(color))" : ""
}

// The inverse of parseConfig: the Settings window writes the whole file with it.
func configText(_ c: Config) -> String {
    // The reader cuts a line at "#" and strips quotes at the ends, so a label must not hold them.
    func item(_ head: String, _ label: String) -> String {
        let l = label.replacingOccurrences(of: "#", with: "no.").replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
        return "        - " + head + (l.isEmpty ? "" : " " + l) + "\n"
    }
    var o = """
    # VeoStocks configuration. Change it in Settings (the gear menu) or here by hand.
    # Settings writes the whole file again, so comments you add here go.
    # Use Yahoo Finance symbols: AAPL, VOO, BTC-USD, ^GSPC, EURUSD=X ...
    tickers:

    """
    for t in c.tickers {
        if t.holdings.isEmpty && t.lines.isEmpty && t.events.isEmpty && t.alerts.isEmpty { o += "  - \(t.symbol)\n"; continue }
        o += "  - \(t.symbol):\n"
        if !t.holdings.isEmpty { o += "      holdings:\n" + t.holdings.map { item("\(num($0.shares)) at \(num($0.cost))", "") }.joined() }
        if !t.lines.isEmpty { o += "      lines:\n" + t.lines.map { item(num($0.price), String($0.label.prefix(200)) + colorTail($0.label, $0.color, lineColorNames) + ($0.alert ? " (alert)" : "")) }.joined() }
        if !t.events.isEmpty { o += "      events:\n" + t.events.map { item(dayFormat.string(from: $0.t), String($0.label.prefix(200)) + colorTail($0.label, $0.color, eventColorNames)) }.joined() }
        if !t.alerts.isEmpty { o += "      alerts:\n" + t.alerts.map { item($0.text, "") }.joined() }
    }
    return o + """

    # Seconds between two refreshes (30 minimum).
    refresh_seconds: \(num(c.refresh))

    # The change columns of each row, 1 to 3, in this order. Any of \(columnLabels.joined(separator: ", ")).
    columns: \(c.columns.joined(separator: ", "))

    # Range of the chart when you open a ticker: 1d, 5d, 1mo, 6mo, ytd, 1y or 5y.
    default_range: \(c.range)

    # The menu bar shows: ticker (the first ticker and its change today), a ticker of your list like NVDA, or holdings (the gain today of your holdings).
    menu_bar: \(c.menuBar)

    # Three headlines under an open chart: on or off.
    news: \(c.news ? "on" : "off")

    """
}

let exampleConfig = """
# VeoStocks configuration. The app reads this file again when you save it.
# Use Yahoo Finance symbols: AAPL, VOO, BTC-USD, ^GSPC, EURUSD=X ...
# The first ticker shows in the menu bar.
tickers:
  - AAPL
  - MSFT
  - NVDA:
      lines:            # a dashed line on the chart: price, a label, then a color if you want one
        - 120 buy below (green)   # yellow, red, green, blue or purple; none is yellow
      events:           # a marker on the chart: date, a label, then a color if you want one
        - 2025-06-10 bought (green)   # orange, red, green, purple or pink; none is orange
      alerts:           # a macOS notification
        - above 200     # the price crosses 200 upward
        - below 100
        - move 5%       # the change today is 5% or more, up or down
  - VOO                 # for the value and the gain of what you own, add under a ticker:  holdings:  then  - 40 at 210
  - QQQ

# Seconds between two refreshes (30 minimum).
refresh_seconds: 300

# The change columns of each row, 1 to 3, in this order. Any of 1D, 5D, 1M, 3M, 6M, YTD, 1Y.
columns: 1D, 1M, 6M

# Range of the chart when you open a ticker: 1d, 5d, 1mo, 6mo, ytd, 1y or 5y.
default_range: 1mo

# The menu bar shows: ticker (the first ticker and its change today), a ticker of your list like NVDA, or holdings (the gain today of your holdings).
menu_bar: ticker

# Three headlines under an open chart: on or off.
news: on

"""

let configFile: URL = {
    let env = ProcessInfo.processInfo.environment
    // The old variable still counts: without it, an old test command would read the real config.
    if let p = env["VEOSTOCKS_CONFIG"] ?? env["STOCKBAR_CONFIG"] { return URL(fileURLWithPath: p) }
    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("veostocks/config.yaml")
}()

// The app was named stockbar before 1.6.0. Version 1.0.0 kept the file next to the program, in ~/Applications/stockbar.
let oldConfigs = [FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("stockbar/config.yaml"),
                  FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/stockbar/config.yaml")]

// A copy, not a move: the old app still works. Never writes over a file.
func copyFirst(_ from: [URL], to: URL) -> Bool {
    from.contains { (try? FileManager.default.copyItem(at: $0, to: to)) != nil }
}

func loadConfig() -> Config {
    if !FileManager.default.fileExists(atPath: configFile.path) {
        try? FileManager.default.createDirectory(at: configFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !copyFirst(oldConfigs, to: configFile) { try? exampleConfig.write(to: configFile, atomically: true, encoding: .utf8) }
    }
    return readConfig(configFile)
}

// Of the file itself, also when config.yaml is a link into a dotfiles folder.
func configDate() -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: configFile.resolvingSymlinksInPath().path))?[.modificationDate] as? Date
}

func readConfig(_ file: URL) -> Config {
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { return Config(error: "cannot read \(file.path)") }
    return parseConfig(text)
}

// MARK: alerts

// A price rule notifies when it becomes true, and again only after it was false (state "1" or "0").
// A move rule notifies once a day (state = the date of its last notice). No state yet = notify if true.
func alertCheck(_ r: Rule, price: Double, day: Double, today: String, state: String?) -> (fire: Bool, state: String?) {
    switch r {
    case .above(let x), .below(let x):
        let now: Bool
        if case .above = r { now = price >= x } else { now = price <= x }
        return (now && state == "0", now ? "1" : "0")  // a cross only: a new rule that is already true does not notify
    case .cross(let x):
        let now = price >= x ? "1" : "0"
        return (state != nil && state != now, now)
    case .move(let x):
        return abs(day) >= x && state != today ? (true, today) : (false, state)
    }
}

// The day of the last trading bar: on a weekend it is still Friday, so a move alert does not repeat.
func tradingDay(_ q: Quote) -> String { stamp(q.points.last?.t ?? Date(), "yyyy-MM-dd") }

// Only the states of the rules in the config: a rule removed and added again starts with no state.
func keptStates(_ states: [String: String], _ tickers: [Ticker]) -> [String: String] {
    let keep = Set(tickers.flatMap { t in t.rules.map { "\(t.symbol) \($0.text)" } })
    return states.filter { keep.contains($0.key) }
}

func alertTitle(_ symbol: String, _ r: Rule, _ q: Quote) -> String {
    switch r {
    case .above(let x): return "\(symbol) is above \(num(x))"  // not %g: it writes 1e+06
    case .below(let x): return "\(symbol) is below \(num(x))"
    case .cross(let x): return "\(symbol) crossed \(q.price >= x ? "above" : "below") \(num(x))"
    case .move: return String(format: "%@ moved %+.1f%% today", symbol, q.day)
    }
}

// MARK: state

let releasesPage = URL(string: "https://github.com/strias/veostocks/releases/latest")!
let sponsorPage = URL(string: "https://ko-fi.com/santiagotrias")!  // no account needed to tip, unlike GitHub Sponsors
func newer(_ tag: String, than v: String) -> Bool { String(tag.drop { $0 == "v" }).compare(v, options: .numeric) == .orderedDescending }

// A failed request keeps the last good numbers. After two missed refreshes the row and the menu bar title go dim.
func isStale(_ last: Date?, _ now: Date, _ refresh: Double) -> Bool { last.map { now.timeIntervalSince($0) > 2 * refresh + 30 } ?? false }

final class Store: ObservableObject {
    @Published var config = Config()
    @Published var quotes: [String: Quote] = [:]  // daily closes, long enough for every column
    @Published var charts: [String: Quote] = [:]  // key "symbol|range"
    @Published var sparks: [String: Quote] = [:]  // the 1D chart of each row (5-minute points)
    @Published var news: [String: (t: Date, items: [News])] = [:]
    @Published var failed: Set<String> = []       // chart keys with no answer and no older chart
    @Published var expanded: String?
    @Published var range = ""
    @Published var hidden = Set(UserDefaults.standard.stringArray(forKey: "hidden") ?? [])
    @Published var updated: Date?
    @Published var times: [String: Date] = [:]    // the last good answer of each ticker
    @Published var update: String?                // a newer version on GitHub, "1.4.0"
    // The eye button: no money amounts on the screen, percentages only.
    @Published var hideAmounts = UserDefaults.standard.bool(forKey: "hideAmounts") {
        didSet { UserDefaults.standard.set(hideAmounts, forKey: "hideAmounts"); if let t = title { onTitle(t) } }
    }
    var onTitle: (String) -> Void = { _ in }
    var onAlert: (String, String) -> Void = { _, _ in }

    var symbols: [String] { config.tickers.map(\.symbol) }
    func ticker(_ s: String) -> Ticker? { config.tickers.first { $0.symbol == s } }
    func stale(_ s: String) -> Bool { isStale(times[s], Date(), config.refresh) }
    var totals: [(currency: String, sum: Position)] { holdingTotals(config.tickers, quotes) }
    var barSymbol: String? { symbols.contains(config.menuBar) ? config.menuBar : symbols.first }
    // The menu bar title: the first ticker, the ticker you picked, or the gain today of your holdings (of the first currency).
    var title: String? {
        if config.menuBar == "holdings", let t = totals.first?.sum {
            return hideAmounts ? pct(t.today / max(t.value - t.today, 0.01) * 100) : signed(t.today, cents: false)
        }
        guard let s = barSymbol, let q = quotes[s] else { return nil }
        return String(format: "%@ %+.1f%%", s, q.day)
    }
    var mixed: Bool { Set(symbols.compactMap { quotes[$0]?.currency }).count > 1 }  // prices in more than one currency

    // One request a day to the GitHub releases of this project: the only way a copy learns that a newer version exists.
    func checkUpdate() {
        guard let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else { return }  // a bare binary has no version
        let d = UserDefaults.standard
        if let t = d.string(forKey: "updateTag"), newer(t, than: v) { update = String(t.drop { $0 == "v" }) } else { update = nil }
        guard Date().timeIntervalSince1970 - d.double(forKey: "updateCheck") > 86_400 else { return }
        d.set(Date().timeIntervalSince1970, forKey: "updateCheck")
        get(URL(string: "https://api.github.com/repos/strias/veostocks/releases/latest")!) { data in
            guard let tag = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["tag_name"] as? String else { return }
            DispatchQueue.main.async { d.set(tag, forKey: "updateTag"); if newer(tag, than: v) { self.update = String(tag.drop { $0 == "v" }) } }
        }
    }

    var seen: Date?  // the date of the config file that the app has read

    func refresh() {
        seen = configDate()  // before the read: a save in between then counts as a change
        apply(loadConfig())
        if range.isEmpty { range = config.range }
        checkUpdate()
        loadQuotes(symbols)
        if Date() >= yahoo.until { loadChart() }
    }

    // After a save by hand or in Settings: the marks, alerts and columns change at once. It asks Yahoo only for what is new.
    func configChanged() -> Bool {
        // No file: an editor can remove it for a moment while it saves. loadConfig would put the example there.
        guard let d = configDate(), d != seen else { return false }
        seen = d
        let old = (quotes: quoteRange(config.columns), chart: config.range, news: config.news)
        apply(readConfig(configFile))
        loadQuotes(quoteRange(config.columns) == old.quotes ? symbols.filter { quotes[$0] == nil } : symbols)
        if config.range != old.chart { range = config.range }
        if config.range != old.chart || config.news != old.news { loadChart() }
        for t in symbols { if let q = quotes[t] { checkAlerts(t, q) } }  // a new alert learns now on which side the price is
        if let s = title { onTitle(s) }
        return true
    }

    func apply(_ c: Config) {
        // On a config error, keep the last good list: an edit in progress must not empty the panel.
        if c.error != nil && !config.tickers.isEmpty { config.error = c.error } else { config = c }
        if c.error == nil {
            let states = UserDefaults.standard.dictionary(forKey: "alerts") as? [String: String] ?? [:]
            UserDefaults.standard.set(keptStates(states, config.tickers), forKey: "alerts")
        }
    }

    // Two calls for each ticker, one after the other, and 0.2 s between tickers (less when the list is long): not one burst.
    func loadQuotes(_ list: [String]) {
        let r = quoteRange(config.columns), step = min(0.2, 10 / Double(max(1, list.count)))
        for (i, t) in list.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + step * Double(i)) {
                guard Date() >= yahoo.until else { return }
                fetch(t, "1d", "5m") { spark in
                    fetch(t, r, "1d", today: spark) { q in
                        DispatchQueue.main.async {
                            if let spark { self.sparks[t] = spark }
                            guard let q else { return }  // keeps the last good numbers
                            self.quotes[t] = q
                            self.updated = Date()
                            self.times[t] = Date()
                            if let s = self.title { self.onTitle(s) }
                            self.checkAlerts(t, q)
                        }
                    }
                }
            }
        }
    }

    func toggle(_ layer: String) {
        if hidden.contains(layer) { hidden.remove(layer) } else { hidden.insert(layer) }
        UserDefaults.standard.set(Array(hidden), forKey: "hidden")
    }

    // Always asks again: a kept chart shows at once, and the new one replaces it. The news stay for 10 minutes.
    func loadChart() {
        guard let t = expanded, let r = ranges.first(where: { $0.code == range }) else { return }
        if config.news, news[t].map({ Date().timeIntervalSince($0.t) > 600 }) ?? true {
            fetchNews(t) { n in
                DispatchQueue.main.async {
                    guard let n else { return }
                    self.news[t] = (Date(), n)
                    n.compactMap(\.picture).forEach(NewsCard.shared.load)  // ready before the pointer gets there
                }
            }
        }
        let key = "\(t)|\(r.code)"
        failed.remove(key)
        fetch(t, r.code, r.interval, today: sparks[t]) { q in
            DispatchQueue.main.async {
                if let q { self.charts[key] = q } else if self.charts[key] == nil { self.failed.insert(key) }
            }
        }
    }

    func checkAlerts(_ t: String, _ q: Quote) {
        guard let rules = ticker(t)?.rules, !rules.isEmpty else { return }
        var states = UserDefaults.standard.dictionary(forKey: "alerts") as? [String: String] ?? [:]
        let today = tradingDay(q)
        for r in rules {
            let key = "\(t) \(r.text)"
            let (fire, s) = alertCheck(r, price: q.price, day: q.day, today: today, state: states[key])
            states[key] = s
            if fire { onAlert(alertTitle(t, r, q), String(format: "Now %.2f, %+.2f%% today", q.price, q.day)) }
        }
        UserDefaults.standard.set(states, forKey: "alerts")
    }
}

// The data of the Settings window. Each change of `config` writes the file 0.6 s after the last
// change, so typing a label does not write the file and call Yahoo on each key.
final class SettingsModel: ObservableObject {
    let file: URL
    @Published var config = Config() { didSet { if !loading { changed() } } }
    @Published var error: String?  // the file cannot be read: nothing is written until it is correct
    @Published var problem: String?  // a value the reader refuses: not written, the window shows it
    var onSaved: () -> Void = {}
    private var timer: Timer?
    private var loading = false

    init(file: URL = configFile) { self.file = file; reload() }

    func reload() {
        if timer != nil { saveNow() }  // a change that waits goes to the file first
        let c = file == configFile ? loadConfig() : readConfig(file)
        loading = true; config = c; loading = false
        error = c.error
    }

    func changed() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.saveNow() }
    }

    func saveNow() {
        timer?.invalidate(); timer = nil
        guard error == nil else { return }
        let text = configText(config)
        // Never write a file that the reader refuses: the next reload would lock the window.
        if let e = parseConfig(text).error { problem = e.replacingOccurrences(of: #"config.yaml line \d+: "#, with: "", options: .regularExpression); return }
        problem = nil
        do { try text.write(to: file, atomically: true, encoding: .utf8) }
        catch { self.error = "cannot write \(file.path): \(error.localizedDescription)"; return }
        onSaved()
    }

    func add(_ symbol: String) {
        let v = symbol.uppercased().trimmingCharacters(in: .whitespaces)
        guard isTicker(v), !config.tickers.contains(where: { $0.symbol == v }) else { return }
        config.tickers.append(Ticker(symbol: v))
    }
}

func openConfigFile() {
    _ = loadConfig()  // writes the example file if there is none
    // TextEdit by name: the default program for a .yaml file can be Xcode or nothing.
    let c = NSWorkspace.OpenConfiguration(); c.activates = true
    NSWorkspace.shared.open([configFile], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: c)
}

// MARK: views

let panelColor = Color(red: 0.07, green: 0.07, blue: 0.09)
let upColor = Color(red: 0.0, green: 0.80, blue: 0.47), downColor = Color(red: 1.0, green: 0.30, blue: 0.30)
// The colors of your lines and events.
func colorOf(_ name: String) -> Color {
    switch name {
    case "orange": Color(red: 1.0, green: 0.55, blue: 0.25)
    case "pink": Color(red: 1.0, green: 0.50, blue: 0.80)
    case "red": Color(red: 1.0, green: 0.42, blue: 0.42)
    case "green": Color(red: 0.30, green: 0.85, blue: 0.55)
    case "blue": Color(red: 0.40, green: 0.65, blue: 1.0)
    case "purple": Color(red: 0.75, green: 0.55, blue: 1.0)
    default: Color(red: 1.0, green: 0.80, blue: 0.35)
    }
}
func tone(_ v: Double) -> Color { v >= 0 ? upColor : downColor }
func pct(_ v: Double) -> String { String(format: "%+.2f%%", v) }
func stamp(_ d: Date, _ f: String) -> String { let x = DateFormatter(); x.dateFormat = f; return x.string(from: d) }
// A price with the thousands separator of your region: 3,314.00. No cents from 1,000 up, unless asked.
func signed(_ v: Double, cents: Bool = true) -> String { v.formatted(.number.precision(.fractionLength(cents ? 2 : 0)).sign(strategy: .always())) }
// "today +361.59 (+2.75%)". With the amounts hidden, the percentage only.
func gainText(_ label: String, _ v: Double, of base: Double, hide: Bool) -> Text {
    let p = base > 0 ? pct(v / base * 100) : ""
    let t = hide ? p : signed(v) + (p.isEmpty ? "" : " (\(p))")
    return Text("\(Text(label + " ").foregroundColor(.secondary))\(Text(t).foregroundColor(tone(v)))")
}

// One line for a position or a total: what it is, then the gain today and the total gain.
struct HoldingLine: View {
    let title: Text
    let p: Position
    let hide: Bool

    var body: some View {
        HStack(spacing: 10) {
            title
            Spacer(minLength: 4)
            gainText("today", p.today, of: p.value - p.today, hide: hide)
            gainText("total", p.gain, of: p.cost, hide: hide)
        }
        .font(.system(size: 11, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }
}

func money(_ v: Double, cents: Bool? = nil) -> String { v.formatted(.number.precision(.fractionLength(cents ?? (v < 1000) ? 2 : 0))) }

extension Marker.Kind {
    var color: Color {
        switch self {
        case .event: return colorOf("orange")
        case .dividend: return Color(red: 0.35, green: 0.65, blue: 1.0)
        case .split: return Color(red: 0.95, green: 0.85, blue: 0.3)
        }
    }
    var letter: String {
        switch self { case .event: return "◆"; case .dividend: return "D"; case .split: return "S" }
    }
}

extension Marker {
    var shade: Color { kind == .event ? colorOf(color) : kind.color }
}

// The point a day marker goes on: the first point of that day or after it. nil = outside the chart.
func markerIndex(_ t: Date, _ pts: [Point], _ zone: TimeZone = .current) -> Int? {
    guard let first = pts.first, let last = pts.last else { return nil }
    let day = cal(zone).startOfDay(for: t)
    guard day >= cal(zone).startOfDay(for: first.t), day <= last.t else { return nil }
    return pts.firstIndex { $0.t >= day }
}

// Your events after the last price, nearest first, at most 2: the chart has no place for them yet.
func upcoming(_ marks: [Marker], after pts: [Point], _ zone: TimeZone = .current) -> [Marker] {
    guard let last = pts.last else { return [] }
    let end = cal(zone).startOfDay(for: last.t)
    return Array(marks.filter { $0.kind == .event && eventDay($0.t, zone) > end }.sorted { $0.t < $1.t }.prefix(2))
}

struct ChartView: View {
    let q: Quote
    let range: String
    let lines: [Line]
    let marks: [Marker]
    var change: Double? = nil  // the number of the column of this range, so the header and the column agree
    var position: HoldingLine? = nil
    @State private var hover: Int?

    var body: some View {
        let ch = change ?? q.change
        let pts = q.points, intraday = range == "1d" || range == "5d", color = tone(ch)
        let all = pts.map(\.p) + (range == "1d" ? [q.base] : [])
        let pad = max(((all.max() ?? 1) - (all.min() ?? 0)) * 0.08, 0.01)
        let lo = (all.min() ?? 0) - pad, hi = (all.max() ?? 1) + pad
        // A line far from the prices would flatten the chart: show it as text above the chart.
        let inside = lines.filter { $0.price >= lo && $0.price <= hi }, outside = lines.filter { $0.price < lo || $0.price > hi }
        let placed = marks.compactMap { m in markerIndex(m.kind == .event ? eventDay(m.t, q.zone) : m.t, pts, q.zone).map { (i: $0, m: m) } }
        let soon = upcoming(marks, after: pts, q.zone)
        let axisFormat = range == "1d" ? "HH:mm" : range == "5d" ? "EEE" : range == "5y" ? "yyyy" : "MMM d"
        let shown = hover.flatMap { $0 < pts.count ? pts[$0] : nil }
        let near = hover.flatMap { h in
            placed.filter { abs($0.i - h) <= max(1, pts.count / 60) }.min { abs($0.i - h) < abs($1.i - h) }
        }
        let words = ranges.first { $0.code == range }?.words ?? ""
        // 1D: pre-market and after hours are gray on a shaded band; the regular hours keep the color.
        let parts = pts.map { range == "1d" ? q.part($0.t) : 1 }
        let reg = parts.indices.filter { parts[$0] == 1 }
        // Each part is its own line; the first point of a part also ends the part before, so the line has no gap.
        let segs = pts.indices.flatMap { i in [(i, parts[i])] + (i > 0 && parts[i] != parts[i - 1] ? [(i, parts[i - 1])] : []) }
        let bands = (reg.isEmpty ? [(0, pts.count - 1)] : [(0, reg[0]), (reg[reg.count - 1], pts.count - 1)]).filter { $0.0 < $0.1 }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(money(shown?.p ?? q.price, cents: true)).font(.system(size: 22, weight: .semibold)).monospacedDigit()
                if let s = shown {
                    Text(stamp(s.t, intraday ? "EEE d MMM, HH:mm" : "d MMM yyyy")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(String(format: "%+.2f (%@)", q.price - q.price / (1 + ch / 100), pct(ch))).font(.callout.weight(.medium)).foregroundStyle(color).monospacedDigit()
                    Text(words).font(.caption).foregroundStyle(.secondary)
                    if range == "1d", let e = q.ext {
                        Spacer()
                        Text("\(e.label) \(money(e.price, cents: true))  \(Text(String(format: "%+.2f (%@)", e.price - q.price, pct(e.change))).foregroundColor(tone(e.change)))")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            if let position {
                position.padding(.horizontal, 8).padding(.vertical, 4).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.18)))
            }
            Group {
                if let n = near {
                    Text("\(n.m.kind.letter)  \(stamp(n.m.t, "d MMM yyyy")) · \(n.m.label)").foregroundStyle(n.m.shade)
                } else if !outside.isEmpty || !soon.isEmpty {
                    // Your events after the last price first, then lines far from the prices: the row is one line, and its end is cut.
                    let parts = soon.map { ("→ \(stamp($0.t, "MMM d")) · \($0.label)", $0.shade) }
                        + outside.map { ("\($0.price > hi ? "↑" : "↓") \(money($0.price)) \($0.label)", colorOf($0.color)) }
                    parts.enumerated().reduce(Text("")) { t, e in Text("\(t)\(Text((e.offset > 0 ? "   " : "") + e.element.0).foregroundColor(e.element.1))") }
                } else {
                    Text(" ")
                }
            }
            .font(.caption2.weight(.medium)).lineLimit(1)
            // x is the point number, not the time: a time axis draws long flat lines over nights and weekends.
            Chart {
                ForEach(bands.indices, id: \.self) { k in
                    RectangleMark(xStart: .value("i", bands[k].0), xEnd: .value("i", bands[k].1), yStart: .value("lo", lo), yEnd: .value("hi", hi))
                        .foregroundStyle(.white.opacity(0.05))
                }
                ForEach(reg, id: \.self) { i in
                    AreaMark(x: .value("i", i), yStart: .value("lo", lo), yEnd: .value("p", pts[i].p))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                }
                ForEach(segs.indices, id: \.self) { k in
                    LineMark(x: .value("i", segs[k].0), y: .value("p", pts[segs[k].0].p), series: .value("part", segs[k].1))
                        .foregroundStyle(segs[k].1 == 1 ? color : .gray).lineStyle(StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                }
                if range == "1d" {
                    RuleMark(y: .value("prev", q.base)).foregroundStyle(.gray.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                ForEach(inside.indices, id: \.self) { k in
                    RuleMark(y: .value("line", inside[k].price))
                        .foregroundStyle(colorOf(inside[k].color).opacity(0.85)).lineStyle(StrokeStyle(lineWidth: 1, dash: [6, 3]))
                        .annotation(position: .top, alignment: .leading, spacing: 1) {
                            Text("\(money(inside[k].price)) \(inside[k].label)").font(.system(size: 9, weight: .semibold)).foregroundStyle(colorOf(inside[k].color))
                                .padding(.horizontal, 2).background(panelColor.opacity(0.8), in: RoundedRectangle(cornerRadius: 3))  // the price line can go through the label
                        }
                }
                ForEach(placed.indices, id: \.self) { k in
                    RuleMark(x: .value("i", placed[k].i))
                        .foregroundStyle(placed[k].m.shade.opacity(near?.i == placed[k].i ? 0.95 : 0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .annotation(position: .overlay, alignment: .bottom, spacing: 1) {  // in the chart: under it, the letter touches the dates
                            Text(placed[k].m.kind.letter).font(.system(size: 8, weight: .heavy)).foregroundStyle(placed[k].m.shade)
                        }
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
            .frame(height: 160)
        }
    }
}

// The mini 1D chart of a row: the day's line and a dashed line at the close before.
// A fund has one price a day, so it gets an empty space of the same size.
let sparkWidth: CGFloat = 64

struct Sparkline: View {
    let q: Quote?

    var body: some View {
        if let q, q.points.count >= 2 {
            let ps = q.points.map(\.p), lo = min(ps.min()!, q.base), hi = max(ps.max()!, q.base)
            let c = tone(q.price - q.base)
            // A plain path, not Swift Charts: at this size Charts drew the line outside its box.
            GeometryReader { g in
                let x = { (i: Int) in g.size.width * CGFloat(i) / CGFloat(ps.count - 1) }
                let y = { (v: Double) in g.size.height * CGFloat(hi > lo ? (hi - v) / (hi - lo) : 0.5) }
                let line = Path { p in for (i, v) in ps.enumerated() { i == 0 ? p.move(to: CGPoint(x: x(i), y: y(v))) : p.addLine(to: CGPoint(x: x(i), y: y(v))) } }
                var area = line
                let _ = { area.addLine(to: CGPoint(x: g.size.width, y: g.size.height)); area.addLine(to: CGPoint(x: 0, y: g.size.height)); area.closeSubpath() }()
                area.fill(.linearGradient(colors: [c.opacity(0.3), c.opacity(0)], startPoint: .top, endPoint: .bottom))
                Path { p in p.move(to: CGPoint(x: 0, y: y(q.base))); p.addLine(to: CGPoint(x: g.size.width, y: y(q.base))) }
                    .stroke(.secondary, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                line.stroke(c, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            .frame(width: sparkWidth, height: 26)
        } else {
            Color.clear.frame(width: sparkWidth, height: 26)
        }
    }
}

// The daily prices of the last month, with the close before them as the base.
func lastMonth(_ q: Quote) -> Quote {
    let cut = monthStart(zone: q.zone)
    let pts = q.points.filter { $0.t >= cut }
    let base = q.points.last(where: { $0.t < cut })?.p ?? pts.first?.p ?? q.price
    return Quote(name: q.name, price: q.price, base: base, day: q.day, change: q.change, points: pts, markers: [], zone: q.zone)
}

// The widths of the columns, shared by the header and the rows so they line up.
let priceWidth: CGFloat = 76, pctWidth: CGFloat = 66, columnGap: CGFloat = 6

func pctCell(_ v: Double?) -> some View {
    let c = v.map(tone)
    return Text(v.map(pct) ?? "–").font(.system(size: 12, weight: .semibold)).monospacedDigit()
        .foregroundStyle(c ?? .secondary)
        .frame(width: pctWidth).padding(.vertical, 4)
        .background((c ?? .clear).opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
}

// The card next to the panel while the pointer is on a headline: its picture and the full title. It is a window
// of its own that ignores the mouse, so it takes no click and the panel does not cut it off.
final class NewsCard {
    static let shared = NewsCard()
    private let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let pictures = NSCache<NSURL, NSImage>()
    private var loading: Set<URL> = []
    private var current: URL?  // the article under the pointer
    private var redraw: () -> Void = {}
    private var watch: Timer?

    private init() {
        pictures.countLimit = 30  // about 1 MB each
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.level = .popUpMenu
        window.appearance = NSAppearance(named: .darkAqua)
        NotificationCenter.default.addObserver(forName: NSPopover.willCloseNotification, object: nil, queue: .main) { [weak self] _ in self?.hide() }
    }

    // `row` is the place of the headline in the panel.
    func show(_ n: News, _ row: CGRect) {
        current = n.link
        // A short wait: a pointer that only passes over the list shows and loads nothing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard self.current == n.link, let panel = (NSApp.delegate as? App)?.popover.contentViewController?.view.window, panel.isVisible else { return }
            // macOS can lose the event that the pointer left: without this check the card would stay.
            self.watch?.invalidate()
            self.watch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
                let m = panel.mouseLocationOutsideOfEventStream  // from the bottom of the window; `row` is from its top
                if !row.insetBy(dx: -3, dy: -3).contains(CGPoint(x: m.x, y: panel.frame.height - m.y)) { self.hide() }
            }
            let y = NSEvent.mouseLocation.y
            self.redraw = { self.draw(n, panel, y) }
            if let u = n.picture { self.load(u) }  // again, if the first try failed
            self.redraw()
        }
    }

    // One time for each picture; it stays in memory until the app quits or 30 newer ones replace it.
    func load(_ u: URL) {
        guard pictures.object(forKey: u as NSURL) == nil, loading.insert(u).inserted else { return }
        get(u) { data in
            let image = data.flatMap(smallPicture)
            DispatchQueue.main.async {
                self.loading.remove(u)
                if let image { self.pictures.setObject(image, forKey: u as NSURL) }
                if self.current != nil { self.redraw() }
            }
        }
    }

    // Only for the article that showed it: the pointer can enter the next headline before it leaves this one.
    func hide(_ n: News? = nil) {
        guard n == nil || n?.link == current else { return }
        current = nil
        redraw = {}
        watch?.invalidate()
        window.orderOut(nil)
    }

    private func draw(_ n: News, _ panel: NSWindow, _ y: CGFloat) {
        let host = NSHostingView(rootView: NewsCardView(news: n, image: n.picture.flatMap { pictures.object(forKey: $0 as NSURL) }, loading: n.picture.map(loading.contains) ?? false))
        window.contentView = host
        let size = host.fittingSize, screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        window.setFrame(cardFrame(size, panel.frame, screen, y), display: true)
        window.orderFrontRegardless()
        window.invalidateShadow()
    }
}

// Left of the panel, or right of it when the left side has less room; never off the screen.
func cardFrame(_ size: CGSize, _ panel: CGRect, _ screen: CGRect, _ y: CGFloat) -> CGRect {
    let left = panel.minX - screen.minX >= screen.maxX - panel.maxX
    let x = left ? panel.minX - size.width - 6 : panel.maxX + 6
    return CGRect(x: max(screen.minX, min(x, screen.maxX - size.width)), y: max(screen.minY, min(y - size.height / 2, screen.maxY - size.height)),
                  width: size.width, height: size.height)
}

// News pictures can be 5000 pixels wide: this decodes a small copy, not the full picture.
func smallPicture(_ data: Data) -> NSImage? {
    let o = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary
    return CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, o) }.map { NSImage(cgImage: $0, size: .zero) }
}

struct NewsRow: View {
    let news: News
    @State private var frame = CGRect.zero
    var body: some View {
        Button { NSWorkspace.shared.open(news.link) } label: {
            HStack(spacing: 8) {
                Text(news.title).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(news.publisher) · \(ago(news.t))").foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            .font(.system(size: 11)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .onHover { $0 ? NewsCard.shared.show(news, frame) : NewsCard.shared.hide(news) }
    }
}

struct NewsCardView: View {
    let news: News, image: NSImage?, loading: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if image != nil || loading {
                Color.white.opacity(0.06).frame(height: 190)
                    .overlay { if let image { Image(nsImage: image).resizable().scaledToFill() } }
                    .clipped()
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(news.publisher).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text(news.title).font(.system(size: 17, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                if !news.summary.isEmpty { Text(news.summary).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.8)).lineLimit(5).fixedSize(horizontal: false, vertical: true) }
                Text(ago(news.t) + " ago").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(14)
        }
        .frame(width: 320, alignment: .leading)
        .background(Color(red: 0.13, green: 0.13, blue: 0.15))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.15)))
    }
}

struct RowView: View {
    @ObservedObject var store: Store
    let symbol: String

    var body: some View {
        let q = store.quotes[symbol], open = store.expanded == symbol, tk = store.ticker(symbol)
        let pos = q.flatMap { holding(tk?.holdings ?? [], $0) }, hide = store.hideAmounts
        VStack(spacing: 10) {
            Button {
                store.expanded = open ? nil : symbol
                store.loadChart()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(symbol).font(.system(size: 14, weight: .bold))
                            if store.mixed, let c = q?.currency { Text(c).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary) }
                            if let pos, !hide { Text("\(num(pos.shares)) shares").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1) }  // not after the name: a long name cuts it
                            if !(tk?.rules.isEmpty ?? true) { Image(systemName: "bell.fill").font(.system(size: 8)).foregroundStyle(.secondary) }
                        }
                        Text(q?.name ?? "…").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    // A fund has one price a day: its mini chart is the last month of daily prices.
                    Sparkline(q: (store.sparks[symbol]?.points.count ?? 0) >= 2 ? store.sparks[symbol] : q.map(lastMonth))
                    HStack(spacing: columnGap) {
                        if let q {
                            // No cents from 10,000 up (BTC-USD, BRK-A), so the price fits its column; a shrink setting also shrank 120.46.
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(money(q.price, cents: q.price < 10_000)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                                    .lineLimit(1)
                                // Outside the regular hours: the last trade, from the 5-minute bars. Wider than the column, so it grows to the left.
                                if let e = store.sparks[symbol]?.ext {
                                    Text("\(Image(systemName: e.label == "Pre-market" ? "sunrise.fill" : "moon.fill")) \(money(e.price, cents: e.price < 10_000)) \(Text(pct(e.change)).foregroundColor(tone(e.change)))")
                                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
                                        .fixedSize().help("\(e.label) price")
                                }
                            }
                            .frame(width: priceWidth, alignment: .trailing)
                            ForEach(store.config.columns, id: \.self) { pctCell(columnChange($0, q)) }
                        } else {
                            Text("no data").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
                .opacity(store.stale(symbol) ? 0.45 : 1)
            }
            .buttonStyle(.plain)
            if open {
                let key = "\(symbol)|\(store.range)"
                if let c = store.charts[key], c.points.count >= 2 {
                    let marks = (store.hidden.contains("dividends") ? [] : c.markers)
                        + (store.hidden.contains("mine") ? [] : tk?.events ?? [])
                    // Yahoo's own base is the first bar of the range for some exchanges (Tokyo). 1D keeps it: the dashed line is that base.
                    let label = ranges.first { $0.code == store.range }?.label ?? ""
                    // Your average cost is a line on the chart. It is an amount, so the eye button hides it.
                    let cost = pos.flatMap { $0.cost > 0 && !hide ? [Line(price: $0.cost / $0.shares, label: "your cost")] : nil } ?? []
                    ChartView(q: c, range: store.range, lines: store.hidden.contains("mine") ? [] : (tk?.lines ?? []) + cost, marks: marks,
                              change: label != "1D" && columnLabels.contains(label) ? q.flatMap { columnChange(label, $0) } : nil,
                              position: pos.map { HoldingLine(title: Text(hide ? "Your position" : "\(num($0.shares)) shares · value \(money($0.value, cents: true))").foregroundColor(.secondary), p: $0, hide: hide) })
                } else {
                    Group {
                        // A mutual fund has one price a day, and a line needs two points.
                        if store.charts[key] != nil { Text("One price a day. Use 5D or longer.") }
                        else if store.failed.contains(key) { Text("No data. Click Refresh.") }
                        else { ProgressView().controlSize(.small) }
                    }
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 206)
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
                let c = store.charts["\(symbol)|\(store.range)"]
                let dividends = c.map { c in c.markers.contains { markerIndex($0.t, c.points, c.zone) != nil } } ?? false
                let mine = !(tk?.lines.isEmpty ?? true) || !(tk?.events.isEmpty ?? true) || pos != nil
                if dividends || mine { LayerChips(store: store, dividends: dividends, mine: mine) }
                if store.config.news, let news = store.news[symbol]?.items, !news.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(news.indices, id: \.self) { k in
                            NewsRow(news: news[k])
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(open ? Color.white.opacity(0.05) : .clear)
    }
}

// The switches for what the chart shows on top of the price.
struct LayerChips: View {
    @ObservedObject var store: Store
    let dividends: Bool
    let mine: Bool

    var body: some View {
        let layers: [(key: String, title: String, kind: Marker.Kind)] =
            (dividends ? [("dividends", "Dividends", .dividend)] : []) + (mine ? [("mine", "My marks", .event)] : [])
        HStack(spacing: 6) {
            ForEach(layers, id: \.key) { l in
                Button { store.toggle(l.key) } label: {
                    HStack(spacing: 4) {
                        Circle().fill(l.kind.color).frame(width: 6, height: 6)
                        Text(l.title)
                    }
                    .font(.system(size: 10, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 3)
                    .overlay(Capsule().stroke(Color.white.opacity(0.18)))
                    .opacity(store.hidden.contains(l.key) ? 0.38 : 1)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }
}

struct PanelView: View {
    @ObservedObject var store: Store
    @State private var rowsHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Veo\(Text("Stocks").foregroundColor(upColor))").font(.headline)  // as on the web page
                if let v = store.update {
                    Button("Get version \(v)") { NSWorkspace.shared.open(releasesPage) }.buttonStyle(.plain)
                        .font(.caption2.weight(.semibold)).foregroundStyle(upColor).padding(.leading, 6)
                }
                Spacer()
                if let u = store.updated { Text("updated " + stamp(u, "HH:mm")).font(.caption2).foregroundStyle(.secondary) }
                SettingsMenu(store: store)
            }
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)
            HStack(spacing: columnGap) {
                Spacer()
                Text("Price").frame(width: priceWidth, alignment: .trailing)
                ForEach(store.config.columns, id: \.self) { Text($0).frame(width: pctWidth) }
            }
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.bottom, 6)
            let rows = VStack(spacing: 0) {
                ForEach(store.symbols, id: \.self) { t in
                    Divider().opacity(0.4)
                    RowView(store: store, symbol: t)
                }
            }
            // Many tickers are higher than the screen: the rows scroll and the header stays.
            // --snapshot draws one pass with no measured height, so its picture has all the rows.
            if drawingSnapshot { rows } else {
                ScrollView { rows.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsHeight = $0 } }
                    .frame(height: min(rowsHeight, (NSScreen.main?.visibleFrame.height ?? 800) - 110 - CGFloat(store.totals.count) * 26))
            }
            // The value and the gain of your holdings, one line for each currency. It stays under the rows when they scroll.
            let totals = store.totals, hide = store.hideAmounts
            if !totals.isEmpty {
                Divider().opacity(0.6)
                VStack(spacing: 6) {
                    ForEach(totals.indices, id: \.self) { k in
                        HStack(spacing: 8) {
                            HoldingLine(title: Text("\(Text("Your holdings ").foregroundColor(.secondary))\(Text(hide ? "" : money(totals[k].sum.value, cents: true) + " ").font(.system(size: 13, weight: .semibold)))\(Text(totals[k].currency).foregroundColor(.secondary))"),
                                        p: totals[k].sum, hide: hide)
                            Button { store.hideAmounts.toggle() } label: { Image(systemName: hide ? "eye.slash" : "eye").foregroundStyle(.secondary) }
                                .buttonStyle(.plain).help(hide ? "Show the amounts" : "Hide the amounts").opacity(k == 0 ? 1 : 0).disabled(k > 0)
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 9).background(Color.white.opacity(0.03))
            }
            if let e = store.config.error {
                Divider().opacity(0.4)
                Text(e).font(.caption).foregroundStyle(downColor).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 8)
            }
        }
        .frame(width: 290 + sparkWidth + 10 + CGFloat(store.config.columns.count) * (pctWidth + columnGap))  // wider for each column
        .background(panelColor)
        .environment(\.colorScheme, .dark)  // the panel is always dark, also in --snapshot
    }
}

// The standard macOS About window: name, version and icon come from Info.plist.
func showAbout() {
    let credits = NSMutableAttributedString()
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
    credits.append(NSAttributedString(string: "Stock prices and charts in the menu bar.\nMade by Santiago Trias.\n\n", attributes: base))
    for (text, url) in [("santiagotrias.com/veostocks", "https://santiagotrias.com/veostocks/"),
                        ("github.com/strias/veostocks", "https://github.com/strias/veostocks"),
                        ("☕ Buy me a coffee", sponsorPage.absoluteString),
                        ("veostocks@santiagotrias.com", "mailto:veostocks@santiagotrias.com")] {
        var a = base
        a[.link] = URL(string: url)!
        credits.append(NSAttributedString(string: text, attributes: a))
        credits.append(NSAttributedString(string: "\n", attributes: base))
    }
    credits.append(NSAttributedString(string: "\nPrices from Yahoo Finance. Not affiliated with Yahoo.\nMIT License.", attributes: base))
    inFront { NSApp.orderFrontStandardAboutPanel(options: [.credits: credits]) }
}

// Shows a window from the gear menu in front of other apps. It closes the panel and waits until the
// menu is gone; macOS 14 can refuse or delay the activation of a menu bar app, so orderFrontRegardless
// puts the new window (normal level, not the status item or the panel) in front anyway.
func inFront(_ show: @escaping () -> Void) {
    (NSApp.delegate as? App)?.popover.performClose(nil)
    DispatchQueue.main.async {
        NSApp.activate()
        show()
        (NSApp.keyWindow ?? NSApp.windows.last { $0.isVisible && $0.level == .normal })?.orderFrontRegardless()
    }
}

// The picture renderer of --snapshot cannot draw an AppKit menu button: it draws the icon only.
var drawingSnapshot = false

// The gear menu at the top right of the panel.
struct SettingsMenu: View {
    @ObservedObject var store: Store

    var body: some View {
        if drawingSnapshot { Image(systemName: "gearshape.fill").foregroundStyle(.secondary) } else { menu }
    }

    var menu: some View {
        Menu {
            if let v = store.update { Button("Get version \(v)…") { NSWorkspace.shared.open(releasesPage) }; Divider() }
            Button("Refresh") { store.refresh() }
            Button("Settings…") { showSettings(store) }.keyboardShortcut(",")
            Button("Edit config file…") { openConfigFile() }
            Divider()
            Toggle("Open at login", isOn: Binding(get: { SMAppService.mainApp.status == .enabled }, set: { on in
                try? setLogin(on)
                if on && SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }))
                .disabled(!inBundle)
            Button("About VeoStocks") { showAbout() }
            Button("Buy me a coffee…") { NSWorkspace.shared.open(sponsorPage) }
            Divider()
            Button("Quit VeoStocks") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "gearshape.fill").foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Settings")
    }
}

// MARK: app

// Notifications need a bundle: a bare binary (a build with no .app around it) only colors the menu bar.
let inBundle = Bundle.main.bundleIdentifier != nil

final class App: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    let store = Store()
    var timer: Timer?
    var title = "…"
    var alerting = false { didSet { showTitle() } }

    func applicationDidFinishLaunching(_ n: Notification) {
        replaceOldCopy()
        item.autosaveName = "stockbar"  // the name before 1.6.0: a new one loses the place that the user picked
        NSApp.mainMenu = editMenu()
        if args.contains("--settings") { DispatchQueue.main.async { showSettings(self.store) } }  // for a visual check
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.imagePosition = .imageLeading
        showTitle()
        let host = NSHostingController(rootView: PanelView(store: store))
        host.sizingOptions = .preferredContentSize  // the popover follows the open and closed chart
        popover.contentViewController = host
        popover.behavior = .transient
        // .transient misses a click on another app's menu bar item (Wi-Fi, Control Center).
        // A global monitor sees clicks in other apps only, so a click in the panel does not close it.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if let p = self?.popover, p.isShown { p.performClose(nil) }
        }
        popover.appearance = NSAppearance(named: .darkAqua)
        store.onTitle = { [weak self] in self?.title = $0; self?.showTitle() }
        store.onAlert = { [weak self] in self?.notify($0, $1) }
        if inBundle {
            UNUserNotificationCenter.current().delegate = self
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        tick()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkConfig() }.tolerance = 1
        // For a visual check: "--panel" opens the panel, "--panel AAPL" also opens the chart of a ticker.
        if let i = args.firstIndex(of: "--panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if i + 1 < args.count { self.store.expanded = args[i + 1]; self.store.loadChart() }
                self.toggle()
            }
        }
    }

    // An alert shows a bell in the menu bar until the panel opens.
    func showTitle() {
        item.button?.title = title
        item.button?.appearsDisabled = store.barSymbol.map(store.stale) ?? false
        item.button?.image = alerting ? NSImage(systemSymbolName: "bell.fill", accessibilityDescription: "Alert") : nil
        item.button?.contentTintColor = alerting ? .systemOrange : nil
    }

    func notify(_ title: String, _ body: String) {
        alerting = true
        guard inBundle else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])  // show it also when the panel is open
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        DispatchQueue.main.async { if !self.popover.isShown { self.toggle() } }
        done()
    }

    func tick() {
        store.refresh()
        showTitle()
        schedule()
    }

    // shortcut: looks at the date of the file every 2 s, which sees each way an editor saves; a file system event source if it ever costs energy.
    func checkConfig() {
        if store.configChanged() { showTitle(); schedule() }
    }

    func schedule() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: max(30, store.config.refresh), repeats: false) { [weak self] _ in self?.tick() }
    }

    @objc func toggle() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        alerting = false
        // Quick open and close must not send all the requests again: Yahoo can refuse a busy address.
        if store.updated.map({ Date().timeIntervalSince($0) > 15 }) ?? true { tick() }
        NSApp.activate(ignoringOtherApps: true)  // without this, a click outside does not close the panel
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        // macOS 14 can activate the app late; a panel that is not the key window uses the first click only to become key.
        popover.contentViewController?.view.window?.makeKey()
    }
}

// MARK: settings window

// For a visual check: "--settings ORCL" selects a ticker, "--settings general" opens the General tab.
let settingsArgs = Array(CommandLine.arguments.drop { $0 != "--settings" }.dropFirst())

struct SettingsView: View {
    @ObservedObject var m: SettingsModel
    @ObservedObject var store: Store
    @State private var tab = settingsArgs.contains("general") ? 1 : 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) { Text("Tickers").tag(0); Text("General").tag(1) }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    Link(destination: sponsorPage) { Text("☕ Buy me a coffee").font(.callout.weight(.medium)) }
                        .padding(.trailing, 16)  // the system link color: red, green and amber mean prices or warnings in this app
                        .onHover { $0 ? NSCursor.pointingHand.push() : NSCursor.pop() }
                }
            if let e = m.error {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("\(e). Correct the file, then come back to this window.").font(.callout).textSelection(.enabled)
                    Spacer()
                    Button("Open file") { openConfigFile() }
                }
                .padding(10).background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8)).padding(.horizontal, 16).padding(.bottom, 10)
            }
            Divider()
            Group {
                if tab == 0 { TickersTab(m: m, store: store) } else { GeneralTab(m: m) }
            }
            .disabled(m.error != nil)
            if let p = m.problem {
                Divider()
                Label("Not saved: \(p)", systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange).padding(8)
            }
        }
        .frame(width: 720, height: 520)
    }
}

// Labels show on the chart, so they stay short.
let labelLimit = 30
func limited(_ b: Binding<String>) -> Binding<String> {
    Binding(get: { b.wrappedValue }, set: { b.wrappedValue = String($0.prefix(labelLimit)) })
}

// A colored dot for a menu label: a menu draws a symbol in one plain color, so this one is a fixed image.
func dot(_ color: String) -> NSImage {
    let i = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: color)!
        .withSymbolConfiguration(.init(pointSize: 14, weight: .regular).applying(.init(paletteColors: [NSColor(colorOf(color))])))!
    i.isTemplate = false
    return i
}

// A section title with one line of explanation under it.
func sectionTitle(_ title: String, _ why: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(title)
        Text(why).font(.caption).fontWeight(.regular).foregroundStyle(.secondary)
    }
}

// A count with an icon, for the ticker list: how many lines, events or alerts a ticker has.
func countBadge(_ icon: String, _ n: Int) -> some View {
    Label("\(n)", systemImage: icon).labelStyle(.titleAndIcon).font(.caption2).foregroundStyle(.secondary).opacity(n > 0 ? 1 : 0)
}

struct TickersTab: View {
    @ObservedObject var m: SettingsModel
    @ObservedObject var store: Store
    @State private var selected: String? = settingsArgs.first { $0 != "general" }
    @State private var query = ""
    @State private var found: [Found] = []
    @State private var foundFor = ""  // the query that `found` answers
    @State private var pending: DispatchWorkItem?

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Add a ticker: name or symbol", text: $query)
                        .textFieldStyle(.plain)
                        // Return adds the first result of this query; with no answer yet it waits (no "ORACLE" ticker).
                        .onSubmit { if foundFor == query, let f = found.first { add(f.symbol) } }
                        .onChange(of: query) { _, q in find(q) }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
                .padding([.horizontal, .top], 10)
                Text("Drag \(Image(systemName: "line.3.horizontal")) to reorder.\(m.config.menuBar == "ticker" ? " The first is in the menu bar." : "")")
                    .font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                if !found.isEmpty {
                    List(found, id: \.symbol) { f in
                        Button { add(f.symbol) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(f.symbol).font(.system(size: 13, weight: .semibold))
                                    Text(f.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text("\(f.kind.capitalized) · \(f.exchange)").font(.caption2).foregroundStyle(.secondary)
                                Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden)
                } else {
                    List(selection: $selected) {
                        ForEach(m.config.tickers, id: \.symbol) { t in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(t.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                                    Text(store.quotes[t.symbol]?.name ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                countBadge("ruler", t.lines.count)
                                countBadge("calendar", t.events.count)
                                countBadge("bell", t.rules.count)
                                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).help("Drag to reorder")
                            }
                            .padding(.vertical, 3)
                            .tag(t.symbol)
                            .contextMenu { Button("Remove \(t.symbol)", role: .destructive) { remove(t.symbol) } }
                        }
                        .onMove { m.config.tickers.move(fromOffsets: $0, toOffset: $1) }
                    }
                    .listStyle(.sidebar).scrollContentBackground(.hidden)
                    .onDeleteCommand { remove() }
                    Divider()
                    HStack {
                        Button(role: .destructive) { remove() } label: {
                            Label(selected.map { "Remove \($0)" } ?? "Remove", systemImage: "trash")
                        }
                        .controlSize(.regular).disabled(selected == nil)
                        .help("Remove the selected ticker. The Delete key and a right-click do the same.")
                        Spacer()
                    }
                    .padding(12)
                }
            }
            .frame(width: 270)
            .background(.black.opacity(0.12))
            Divider()
            if let sym = selected, m.config.tickers.contains(where: { $0.symbol == sym }) {
                TickerDetail(t: Binding(get: { m.config.tickers.first { $0.symbol == sym } ?? Ticker(symbol: sym) },
                                        set: { v in if let k = m.config.tickers.firstIndex(where: { $0.symbol == sym }) { m.config.tickers[k] = v } }),
                             name: store.quotes[sym]?.name ?? "", price: store.quotes[sym]?.price)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "chart.xyaxis.line").font(.system(size: 30)).foregroundStyle(.tertiary)
                    Text("Select a ticker to add price lines, events and alerts.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    func find(_ q: String) {
        pending?.cancel()
        guard !q.trimmingCharacters(in: .whitespaces).isEmpty else { found = []; return }
        let w = DispatchWorkItem { search(q) { r in DispatchQueue.main.async { if q == query { found = r; foundFor = q } } } }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)  // after the last key, not on each key
    }

    func add(_ s: String) {
        m.add(s)
        let v = s.uppercased().trimmingCharacters(in: .whitespaces)
        if m.config.tickers.contains(where: { $0.symbol == v }) { selected = v; query = ""; found = [] }
    }

    func remove(_ sym: String? = nil) {
        guard let v = sym ?? selected else { return }
        if selected == v { selected = nil }
        DispatchQueue.main.async {  // after the detail of it is gone
            if m.config.menuBar == v { m.config.menuBar = "ticker" }
            m.config.tickers.removeAll { $0.symbol == v }
        }
    }
}

// Before 1.7.0 the bell of a price line was an "above" or "below" rule at the same price: it still counts as the bell.
func lineAlert(_ alerts: [Rule], _ price: Double) -> Int? { alerts.firstIndex { $0.kind != "move" && $0.value == price } }

struct TickerDetail: View {
    @Binding var t: Ticker
    let name: String
    let price: Double?  // the last price: a new alert of a line is "above" when the line is over it

    // Bindings that check the index: a row removed while SwiftUI still draws it must not crash.
    func at<T>(_ list: WritableKeyPath<Ticker, [T]>, _ i: Int, _ empty: T) -> Binding<T> {
        Binding(get: { i < t[keyPath: list].count ? t[keyPath: list][i] : empty },
                set: { if i < t[keyPath: list].count { t[keyPath: list][i] = $0 } })
    }

    // A colored dot that opens a menu of the colors; a check on the one in use.
    func colorMenu(_ color: Binding<String>, _ names: [String]) -> some View {
        Menu {
            ForEach(names, id: \.self) { c in
                Toggle(isOn: Binding(get: { color.wrappedValue == c }, set: { if $0 { color.wrappedValue = c } })) {
                    Label { Text(c.capitalized) } icon: { Image(nsImage: dot(c)) }
                }
            }
        } label: { Image(nsImage: dot(color.wrappedValue)) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Color")
    }

    func minus(_ remove: @escaping () -> Void) -> some View {
        Button(action: remove) { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.borderless).help("Remove")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.symbol).font(.title2.bold())
                if !name.isEmpty { Text(name).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 20).padding(.top, 16)
            Form {
                Section {
                    ForEach(Array(t.holdings.indices), id: \.self) { i in
                        let h = at(\.holdings, i, Lot(shares: 1, cost: 1))
                        HStack {
                            TextField("Shares", value: h.shares, format: .number).frame(width: 90)
                            Text("shares at").foregroundStyle(.secondary)
                            TextField("Cost", value: h.cost, format: .number).frame(width: 90)
                            Text("each").foregroundStyle(.secondary)
                            Spacer()
                            minus { t.holdings.remove(at: i) }
                        }
                        .labelsHidden()
                    }
                    Button { t.holdings.append(Lot(shares: 1, cost: price ?? 100)) } label: { Label("Add a purchase", systemImage: "plus") }.buttonStyle(.borderless)
                } header: { sectionTitle("Your holdings", "The shares you own and the cost of one share. The panel shows their value and your gain. They stay in your config file.") }
                Section {
                    ForEach(Array(t.lines.indices), id: \.self) { i in
                        HStack {
                            let ln = at(\.lines, i, Line(price: 1, label: ""))
                            colorMenu(ln.color, lineColorNames)
                            let v = ln.wrappedValue.price, bell = lineAlert(t.alerts, v), on = ln.wrappedValue.alert || bell != nil
                            // A new price moves the alert of the line with it.
                            TextField("Price", value: Binding(get: { ln.wrappedValue.price }, set: { new in
                                if let k = lineAlert(t.alerts, ln.wrappedValue.price) { t.alerts[k] = Rule(t.alerts[k].kind, new) }
                                ln.wrappedValue.price = new
                            }), format: .number).frame(width: 90)
                            TextField("Label", text: limited(at(\.lines, i, Line(price: 1, label: "")).label), prompt: Text("Label, like buy below (30 characters)"))
                            Button {
                                if let k = bell { t.alerts.remove(at: k) }
                                ln.wrappedValue.alert = !on
                            } label: { Image(systemName: on ? "bell.fill" : "bell").foregroundStyle(on ? .orange : .secondary) }
                                .buttonStyle(.borderless).help(on ? "Remove the alert at this price" : "Notify when the price crosses this line")
                            minus { t.lines.remove(at: i) }
                        }
                        .labelsHidden()
                    }
                    Button { t.lines.append(Line(price: 100, label: "")) } label: { Label("Add a price line", systemImage: "plus") }.buttonStyle(.borderless)
                } header: { sectionTitle("Price lines", "A dashed line on the chart at this price. The bell notifies you when the price crosses the line, up or down.") }
                Section {
                    ForEach(Array(t.events.indices), id: \.self) { i in
                        let e = at(\.events, i, Marker(t: Date(), label: "", kind: .event))
                        HStack {
                            colorMenu(e.color, eventColorNames)
                            DatePicker("Date", selection: e.t, displayedComponents: .date).frame(width: 120)
                            TextField("Label", text: limited(e.label), prompt: Text("Label, like earnings (30 characters)"))
                            minus { t.events.remove(at: i) }
                        }
                        .labelsHidden()
                    }
                    Button { t.events.append(Marker(t: Calendar.current.startOfDay(for: Date()), label: "Event", kind: .event)) } label: { Label("Add an event", systemImage: "plus") }.buttonStyle(.borderless)
                } header: { sectionTitle("Events", "A marker on the chart at this date.") }
                Section {
                    ForEach(Array(t.alerts.indices), id: \.self) { i in
                        let r = at(\.alerts, i, Rule.above(1))
                        HStack {
                            Picker("When", selection: Binding(get: { r.wrappedValue.kind }, set: { r.wrappedValue = Rule($0, r.wrappedValue.value) })) {
                                Text("Price above").tag("above"); Text("Price below").tag("below"); Text("Day move of").tag("move")
                            }
                            .frame(width: 150)
                            TextField("Value", value: Binding(get: { r.wrappedValue.value }, set: { r.wrappedValue = Rule(r.wrappedValue.kind, $0) }), format: .number).frame(width: 90)
                            Text(r.wrappedValue.kind == "move" ? "% up or down" : "").font(.callout).foregroundStyle(.secondary).fixedSize()
                            Spacer()
                            minus { t.alerts.remove(at: i) }
                        }
                        .labelsHidden()
                    }
                    Button { t.alerts.append(.move(5)) } label: { Label("Add an alert", systemImage: "plus") }.buttonStyle(.borderless)
                } header: { sectionTitle("Alerts", "A macOS notification. Above and below notify when the price crosses the value; a day move notifies once a day. VeoStocks checks at each refresh, while the Mac is awake.") }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }
}

struct GeneralTab: View {
    @ObservedObject var m: SettingsModel

    // Column i of 3; "" is None. A change keeps the order and drops repeats.
    func column(_ i: Int) -> Binding<String> {
        Binding(get: { i < m.config.columns.count ? m.config.columns[i] : "" }, set: { v in
            let cols = m.config.columns
            var c = Array(cols.prefix(i))
            if !v.isEmpty { c.append(v); c += cols.dropFirst(i + 1) }
            var seen = Set<String>()
            m.config.columns = c.filter { seen.insert($0).inserted }
        })
    }

    var body: some View {
        Form {
            Section {
                ForEach(0..<3, id: \.self) { i in
                    Picker(["First column", "Second column", "Third column"][i], selection: column(i)) {
                        if i > 0 { Text("None").tag("") }
                        ForEach(columnLabels, id: \.self) { Text($0).tag($0) }
                    }
                    .disabled(i > m.config.columns.count)
                }
            } header: { Text("Panel columns") } footer: { Text("The change of each ticker over these periods, in each row of the panel.").font(.caption).foregroundStyle(.secondary) }
            Section {
                Picker("Menu bar shows", selection: $m.config.menuBar) {
                    Text("The first ticker").tag("ticker"); Text("The gain today of your holdings").tag("holdings")
                    Divider()
                    ForEach(m.config.tickers, id: \.symbol) { Text($0.symbol).tag($0.symbol) }
                }
            } header: { Text("Menu bar") }
            Section {
                Picker("Default chart range", selection: $m.config.range) {
                    ForEach(ranges, id: \.code) { Text($0.label).tag($0.code) }
                }
                Toggle("Show news under an open chart", isOn: $m.config.news)
            } header: { Text("Chart") } footer: { Text("A chart opens with this range. In the panel you can change the range of an open chart.").font(.caption).foregroundStyle(.secondary) }
            Section {
                Stepper(value: $m.config.refresh, in: 30...3600, step: 30) {
                    Text("Every \(Int(m.config.refresh) / 60 > 0 && Int(m.config.refresh) % 60 == 0 ? "\(Int(m.config.refresh) / 60) min" : "\(Int(m.config.refresh)) s")")
                }
            } header: { Text("Refresh") } footer: { Text("How often VeoStocks gets new prices. A panel open also gets them.").font(.caption).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

var settingsWindow: NSWindow?

func showSettings(_ store: Store) {
    if settingsWindow == nil {
        let m = SettingsModel()
        m.onSaved = { (NSApp.delegate as? App)?.checkConfig() }
        let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(m: m, store: store)))
        w.title = "VeoStocks Settings"
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.isReleasedWhenClosed = false
        w.center()
        // A hand edit in the file shows when the window comes back; a change that waits is written on close.
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: w, queue: .main) { _ in m.reload() }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in m.saveNow() }
        settingsWindow = w
    }
    inFront { settingsWindow?.makeKeyAndOrderFront(nil); settingsWindow?.orderFrontRegardless() }
}

// A menu bar app has no menu bar of its own, so text fields get no ⌘C, ⌘V, ⌘A or ⌘W without this menu.
func editMenu() -> NSMenu {
    let main = NSMenu(), app = NSMenuItem(), edit = NSMenuItem()
    main.addItem(app); main.addItem(edit)
    app.submenu = NSMenu()
    app.submenu?.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let e = NSMenu(title: "Edit")
    e.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    e.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    e.addItem(.separator())
    e.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    e.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    e.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    e.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    edit.submenu = e
    return main
}

// MARK: entry

let args = CommandLine.arguments

// Login item through the macOS login items service (System Settings > General > Login Items).
// It also removes the LaunchAgent that version 1.0.0 used, so the app does not start twice.
func setLogin(_ on: Bool) throws {
    let old = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/local.stockbar.plist")
    if FileManager.default.fileExists(atPath: old.path) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["bootout", "gui/\(getuid())/local.stockbar"]
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        try? FileManager.default.removeItem(at: old)
    }
    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
}

// An update from stockbar (before 1.6.0) leaves two apps with the same bundle id: stop the old one and offer to remove it.
func replaceOldCopy() {
    guard inBundle, let id = Bundle.main.bundleIdentifier else { return }
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.bundleURL?.lastPathComponent == "stockbar.app" }
    running.forEach { $0.terminate() }
    let folders = [Bundle.main.bundleURL.deletingLastPathComponent(), URL(fileURLWithPath: "/Applications"),
                   FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    let found = Set((running.compactMap(\.bundleURL) + folders.map { $0.appendingPathComponent("stockbar.app") }).map(\.standardizedFileURL.path))
        .filter { Bundle(path: $0)?.bundleIdentifier == id }
    guard !found.isEmpty, !UserDefaults.standard.bool(forKey: "keepOldCopy") else { return }
    let a = NSAlert()
    a.messageText = "stockbar is now VeoStocks"
    a.informativeText = "It is the same app with a new name. Your tickers, holdings, lines and alerts are here.\n\nMove the old stockbar app to the Trash?"
    a.addButton(withTitle: "Move to Trash")
    a.addButton(withTitle: "Keep It")
    NSApp.activate()
    guard a.runModal() == .alertFirstButtonReturn else { UserDefaults.standard.set(true, forKey: "keepOldCopy"); return }
    let login = SMAppService.mainApp.status == .enabled
    do { for p in found { try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil) } } catch { NSAlert(error: error).runModal(); return }
    if login { try? SMAppService.mainApp.unregister(); try? setLogin(true) }  // the login item opened the old app
}

if args.contains("--install") || args.contains("--uninstall") {
    guard inBundle else { print("run this from VeoStocks.app/Contents/MacOS/VeoStocks"); exit(1) }
    do { try setLogin(args.contains("--install")) } catch { print("login item: \(error.localizedDescription)"); exit(1) }
    let st = SMAppService.mainApp.status
    print("open at login: \(st == .enabled ? "on" : st == .requiresApproval ? "needs your approval in System Settings > General > Login Items" : "off")")
    exit(0)
}

if args.contains("--check") {
    // Self-checks of the arithmetic, the config reader, the alerts and the markers; then live data.
    let sample = #"{"chart":{"result":[{"meta":{"regularMarketPrice":110,"chartPreviousClose":80},"timestamp":[10,20,30,40],"indicators":{"quote":[{"close":[90,null,100,110]}]},"events":{"dividends":{"20":{"date":20,"amount":0.5}}}}]}}"#
    let q = parse(Data(sample.utf8))!
    precondition(abs(q.day - 10) < 1e-9 && abs(q.change - 37.5) < 1e-9, "parse arithmetic")
    precondition(q.points.count == 3 && q.points[1].t == Date(timeIntervalSince1970: 30) && q.points[1].p == 100, "a null close must not shift the times")
    precondition(q.markers.count == 1 && q.markers[0].label == "Dividend 0.50", "dividends")
    precondition(parse(Data("{}".utf8)) == nil)
    // Pre-market and after hours: the trading period of the meta splits the 5-minute bars.
    let pp = #"{"chart":{"result":[{"meta":{"regularMarketPrice":100,"chartPreviousClose":90,"currentTradingPeriod":{"pre":{"start":10,"end":20},"regular":{"start":20,"end":40},"post":{"start":40,"end":60}}},"timestamp":[10,20,30,40,50],"indicators":{"quote":[{"close":[95,98,100,100,102]}]}}]}}"#
    let e = parse(Data(pp.utf8))!
    precondition(e.points.map { e.part($0.t) } == [0, 1, 1, 2, 2], "session parts")
    precondition(e.ext?.label == "After hours" && e.ext?.price == 102 && abs(e.ext!.change - 2) < 1e-9, "after hours")
    precondition(Quote(name: "", price: 100, base: 90, day: 0, change: 0, points: Array(e.points.prefix(1)), markers: [], pre: e.pre, session: e.session).ext?.label == "Pre-market", "pre-market")
    precondition(Quote(name: "", price: 100, base: 90, day: 0, change: 0, points: Array(e.points.prefix(3)), markers: [], pre: e.pre, session: e.session).ext == nil, "regular hours")
    precondition(q.ext == nil && q.part(Date()) == 1, "no trading period: no extended hours")

    // The flat file of v1.0.0 reads as before.
    let flat = parseConfig("# c\ntickers:\n  - aapl # first\n  - \"VOO\"\n  - AAPL\nrefresh_seconds: 60\ndefault_range: 5d\n")
    precondition(flat.error == nil && flat.tickers.map(\.symbol) == ["AAPL", "VOO"] && flat.refresh == 60 && flat.range == "5d", "flat config")
    precondition(parseConfig("tickers:\n  - AA PL\n").error?.contains("line 2") == true)
    precondition(parseConfig("refresh_seconds: 5\n").error != nil && parseConfig("colour: red\n").error != nil && parseConfig("- AAPL\n").error != nil)
    // Mixed plain and block tickers, with lines, events and alerts.
    let mixed = parseConfig("tickers:\n- NVDA\n- ORCL:\n    lines:\n      - $1,150.5 cost basis\n      - 90\n    events:\n      - 2025-09-15 RSU vest\n    alerts:\n      - above 150\n      - Move 5%\n- VOO\n")
    precondition(mixed.error == nil, mixed.error ?? "")
    precondition(mixed.tickers.map(\.symbol) == ["NVDA", "ORCL", "VOO"], "mixed tickers")
    let orcl = mixed.tickers[1]
    precondition(orcl.lines.map(\.price) == [1150.5, 90] && orcl.lines[0].label == "cost basis" && orcl.lines[1].label.isEmpty, "lines")
    precondition(orcl.events.count == 1 && orcl.events[0].label == "RSU vest" && stamp(orcl.events[0].t, "yyyy-MM-dd") == "2025-09-15", "events")
    precondition(orcl.alerts.map(\.text) == ["above 150", "move 5%"], "alerts")
    precondition(mixed.tickers[0].alerts.isEmpty && mixed.tickers[2].lines.isEmpty, "a block belongs to its own ticker")
    precondition(parseConfig("tickers:\n  - ORCL:\n      lines:\n        - cost 150\n").error?.contains("line 4") == true, "bad line")
    precondition(parseConfig("tickers:\n  - ORCL:\n      events:\n        - 15/09/2025 vest\n").error?.contains("line 4") == true, "bad date")
    precondition(parseConfig("tickers:\n  - ORCL:\n      alerts:\n        - near 150\n").error?.contains("line 4") == true, "bad alert")
    precondition(parseConfig("tickers:\n  - ORCL:\n      colour: red\n").error?.contains("line 3") == true, "bad sub key")
    precondition(parseConfig(exampleConfig).error == nil, "the example config must read")
    // The writer is the inverse of the reader.
    precondition(num(150) == "150" && num(863237.5) == "863237.5" && num(0.25) == "0.25", "num")
    let full = parseConfig("tickers:\n- AAPL:\n    lines:\n      - 863237.5 a b\n    events:\n      - 2026-01-02 x\n    alerts:\n      - above 863237.5\n      - move 5%\n- VOO\nrefresh_seconds: 60\ncolumns: YTD, 1D\ndefault_range: 1y\n")
    let again = parseConfig(configText(full))
    precondition(full.error == nil && again.error == nil && configText(again) == configText(full), "round trip")
    precondition(again.tickers.map(\.symbol) == ["AAPL", "VOO"] && again.tickers[0].lines[0].price == 863237.5 && again.tickers[0].lines[0].label == "a b"
        && again.tickers[0].events[0].label == "x" && again.tickers[0].alerts.map(\.text) == ["above 863237.5", "move 5%"]
        && again.refresh == 60 && again.columns == ["YTD", "1D"] && again.range == "1y", "round trip values")
    // Line colors: "(red)" at the end of the label; none is yellow; an unknown word stays in the label.
    let col = parseConfig("tickers:\n- A:\n    lines:\n      - 150 sell above (Red)\n      - 120 buy\n      - 100 (blue)\n      - 90 tip (pink)\n")
    precondition(col.error == nil && col.tickers[0].lines.map(\.color) == ["red", "yellow", "blue", "yellow"]
        && col.tickers[0].lines.map(\.label) == ["sell above", "buy", "", "tip (pink)"], "line colors read")
    precondition(configText(parseConfig(configText(col))) == configText(col) && configText(col).contains("- 150 sell above (red)\n") && configText(col).contains("- 100 (blue)\n"), "line colors written")
    // Event colors: orange is the default; blue and yellow belong to dividends and splits, so they stay in the label.
    let ec = parseConfig("tickers:\n- A:\n    events:\n      - 2026-12-23 Vest (Green)\n      - 2026-12-24 bought\n      - 2026-12-25 note (blue)\n      - 2026-12-26 (pink)\n")
    precondition(ec.error == nil && ec.tickers[0].events.map(\.color) == ["green", "orange", "orange", "pink"]
        && ec.tickers[0].events.map(\.label) == ["Vest", "bought", "note (blue)", "Event"], "event colors read")
    precondition(configText(parseConfig(configText(ec))) == configText(ec) && configText(ec).contains("- 2026-12-23 Vest (green)\n"), "event colors written")
    var lit2 = Config(); lit2.tickers = [Ticker(symbol: "A", events: [Marker(t: Date(), label: "bonus (red)", kind: .event)])]
    precondition(parseConfig(configText(lit2)).tickers[0].events[0].label == "bonus (red)", "an event label that ends like a color")
    // An event after the last price cannot sit on the chart: it shows as text, nearest first.
    let evDay = dayFormat.date(from: "2026-12-19")!, ev = { (n: Int) in Calendar.current.date(byAdding: .day, value: n, to: evDay)! }
    let soon = upcoming([Marker(t: ev(10), label: "late", kind: .event), Marker(t: ev(-3), label: "past", kind: .event),
                         Marker(t: ev(4), label: "Vest", kind: .event), Marker(t: ev(5), label: "div", kind: .dividend),
                         Marker(t: ev(20), label: "third", kind: .event)], after: [Point(t: ev(-1), p: 1), Point(t: evDay.addingTimeInterval(36000), p: 2)])
    precondition(soon.map(\.label) == ["Vest", "late"], "upcoming events")
    // A yellow label that ends like a color stays a label.
    var lit = Config(); lit.tickers = [Ticker(symbol: "A", lines: [Line(price: 1, label: "sell (red)")])]
    let back = parseConfig(configText(lit)).tickers[0].lines[0]
    precondition(back.label == "sell (red)" && back.color == "yellow", "a label that ends like a color")
    var hash = Config(); hash.tickers = [Ticker(symbol: "A", lines: [Line(price: 1, label: "lot #2\nnext")])]
    precondition(parseConfig(configText(hash)).tickers[0].lines[0].label == "lot no.2 next", "a # or a new line in a label")
    let ex = configText(parseConfig(exampleConfig))
    precondition(configText(parseConfig(ex)) == ex && parseConfig(ex).tickers.count == 5, "example round trip")

    // The settings model: many quick changes give one write; a file with an error is not written.
    // The move from the old name: only the old file, both files (the new one stays), no file.
    let mv = FileManager.default.temporaryDirectory.appendingPathComponent("veostocks-move-\(getpid())")
    try! FileManager.default.createDirectory(at: mv, withIntermediateDirectories: true)
    let (o1, o2, dst) = (mv.appendingPathComponent("a"), mv.appendingPathComponent("b"), mv.appendingPathComponent("new"))
    precondition(!copyFirst([o1, o2], to: dst) && !FileManager.default.fileExists(atPath: dst.path), "no old config")
    try! "old".write(to: o2, atomically: true, encoding: .utf8)
    precondition(copyFirst([o1, o2], to: dst) && (try! String(contentsOf: dst, encoding: .utf8)) == "old", "the old config moves")
    precondition(FileManager.default.fileExists(atPath: o2.path), "the old config stays")
    try! "mine".write(to: dst, atomically: true, encoding: .utf8)
    precondition(!copyFirst([o1, o2], to: dst) && (try! String(contentsOf: dst, encoding: .utf8)) == "mine", "a new config is never replaced")
    try? FileManager.default.removeItem(at: mv)

    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("veostocks-test-\(getpid()).yaml")
    try! "tickers:\n  - VOO\n".write(to: tmp, atomically: true, encoding: .utf8)
    let m = SettingsModel(file: tmp)
    var saves = 0
    m.onSaved = { saves += 1 }
    m.add("orcl"); m.add("ORCL"); m.add("no good!"); m.config.refresh = 60
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    let saved = parseConfig(try! String(contentsOf: tmp, encoding: .utf8))
    precondition(saves == 1 && saved.tickers.map(\.symbol) == ["VOO", "ORCL"] && saved.refresh == 60, "the model saves once")
    try! "tickers:\n  - VOO\nbad\n".write(to: tmp, atomically: true, encoding: .utf8)
    m.reload()
    let before = try! Data(contentsOf: tmp)
    m.config.refresh = 90
    m.saveNow()
    precondition(m.error != nil && (try! Data(contentsOf: tmp)) == before, "a file with an error is not written")
    try! "tickers:\n  - VOO\n".write(to: tmp, atomically: true, encoding: .utf8)
    m.reload()
    m.config.tickers[0].lines = [Line(price: 0, label: "zero")]
    m.saveNow()
    precondition(m.problem != nil && parseConfig(try! String(contentsOf: tmp, encoding: .utf8)).tickers[0].lines.isEmpty, "a value the reader refuses is not written")
    m.config.tickers[0].lines = [Line(price: 5, label: "five")]
    m.saveNow()
    precondition(m.problem == nil && parseConfig(try! String(contentsOf: tmp, encoding: .utf8)).tickers[0].lines.count == 1, "a correct value is written")
    try? FileManager.default.removeItem(at: tmp)
    precondition(searchURL("s&p 500").absoluteString.contains("q=s%26p%20500"), "search query encoding")
    precondition(parseConfig("columns: ytd, 1D\n").columns == ["YTD", "1D"] && parseConfig("").columns == ["1D", "1M", "6M"], "columns")
    precondition(parseConfig("columns: 1D, 1M, 6M, 1Y\n").error != nil && parseConfig("columns: 2W\n").error != nil && parseConfig("columns: 1D, 1D\n").error != nil, "bad columns")
    precondition(quoteRange(["1D"]) == "1mo" && quoteRange(["6M", "1D"]) == "1y" && quoteRange(["1Y"]) == "2y", "quote range")
    let dup = parseConfig("tickers:\n- ORCL\n- NVDA\n- ORCL:\n    lines:\n      - 150\n")
    precondition(dup.tickers.map(\.symbol) == ["ORCL", "NVDA"] && dup.tickers[0].lines.count == 1 && dup.tickers[1].lines.isEmpty, "a repeated ticker keeps its own block")
    let kept = keptStates(["ORCL above 150": "1", "ORCL below 90": "0", "NVDA above 1": "1"], dup.tickers + [Ticker(symbol: "AAPL", alerts: [.below(90)])])
    precondition(kept.isEmpty, "states of rules not in the config go")
    precondition(keptStates(["ORCL above 150": "1"], [Ticker(symbol: "ORCL", alerts: [.above(150)])]).count == 1, "states of rules in the config stay")

    // Alerts: crossing, re-arm, and once a day for a move.
    var s: String? = nil, f = false
    (f, s) = alertCheck(.above(150), price: 140, day: 0, today: "d1", state: s); precondition(!f && s == "0")
    (f, s) = alertCheck(.above(150), price: 151, day: 0, today: "d1", state: s); precondition(f && s == "1", "fires on the crossing")
    (f, s) = alertCheck(.above(150), price: 155, day: 0, today: "d1", state: s); precondition(!f, "not again while above")
    (f, s) = alertCheck(.above(150), price: 149, day: 0, today: "d1", state: s); precondition(!f && s == "0", "re-arms below")
    (f, s) = alertCheck(.above(150), price: 150, day: 0, today: "d1", state: s); precondition(f, "fires again after a re-arm")
    // A new rule that is already true (an alert "above 5" made from "move 5") only saves its state: it notifies on a cross.
    (f, s) = alertCheck(.below(100), price: 90, day: 0, today: "d1", state: nil); precondition(!f && s == "1", "no state yet: no notification")
    (f, s) = alertCheck(.below(100), price: 101, day: 0, today: "d1", state: s); precondition(!f && s == "0")
    (f, s) = alertCheck(.below(100), price: 99, day: 0, today: "d1", state: s); precondition(f, "then it notifies on the cross")
    (f, s) = alertCheck(.move(5), price: 1, day: -5.2, today: "d1", state: nil); precondition(f && s == "d1")
    (f, s) = alertCheck(.move(5), price: 1, day: 6, today: "d1", state: s); precondition(!f, "once a day")
    (f, s) = alertCheck(.move(5), price: 1, day: 1, today: "d2", state: s); precondition(!f && s == "d1")
    (f, s) = alertCheck(.move(5), price: 1, day: 5.5, today: "d2", state: s); precondition(f && s == "d2", "again the next day")

    // The trading day of a quote is its last bar, not the day of the Mac.
    let friday = dayFormat.date(from: "2026-12-18")!.addingTimeInterval(34_200)
    let fq = Quote(name: "", price: 1, base: 1, day: 6, change: 0, points: [Point(t: friday, p: 1)], markers: [])
    precondition(tradingDay(fq) == "2026-12-18", "trading day")
    // The 1M column: the close of the same date a month before the last trading day, on any day of the week.
    let bar = { (d: String, p: Double) in Point(t: dayFormat.date(from: d)!.addingTimeInterval(34_200), p: p) }
    let mq = Quote(name: "", price: 132, base: 1, day: 0, change: 0, points: [bar("2026-11-17", 100), bar("2026-11-18", 110), bar("2026-11-20", 120), bar("2026-12-18", 132)], markers: [])
    precondition(abs(columnChange("1M", mq, now: dayFormat.date(from: "2026-12-20")!)! - 20) < 1e-9, "1M base on a Sunday: 18 Nov")
    precondition(abs(columnChange("1M", mq, now: dayFormat.date(from: "2026-12-18")!.addingTimeInterval(50_000))! - 20) < 1e-9, "1M base on the Friday: 18 Nov")
    // A month before Monday 21 Dec is Saturday 21 Nov: the base is the Friday close.
    let mq2 = Quote(name: "", price: 132, base: 1, day: 0, change: 0, points: mq.points + [bar("2026-12-21", 132)], markers: [])
    precondition(abs(columnChange("1M", mq2)! - 10) < 1e-9, "1M base on a weekend date: the trading day before")

    // Markers go on the first point of their day, and not outside the chart.
    let day0 = dayFormat.date(from: "2026-03-02")!  // a Monday
    let pts = (0..<5).map { Point(t: day0.addingTimeInterval(Double($0) * 86_400 + 34_200), p: 1) }  // 09:30 each day
    precondition(markerIndex(dayFormat.date(from: "2026-03-04")!, pts) == 2, "same day")
    precondition(markerIndex(dayFormat.date(from: "2026-03-01")!, pts) == nil && markerIndex(dayFormat.date(from: "2026-03-07")!, pts) == nil, "outside")
    precondition(parseConfig("tickers:\n  - A:\n      lines:\n        -\n").error?.contains("line 4") == true
        && parseConfig("tickers:\n  - A:\n      events:\n        - \n").error != nil, "an item with no text is an error, not a crash")
    let bq = Quote(name: "", price: 1, base: 1, day: 0, change: 0, points: [], markers: [])
    precondition(alertTitle("BRK-A", .above(1_000_000), bq) == "BRK-A is above 1000000" && alertTitle("X", .below(863237.5), bq) == "X is below 863237.5", "alert titles keep the exact level")
    // The limits of a day and a year are those of the exchange: the close of 31 Dec in New York is before the year, on any Mac clock.
    let ny = TimeZone(identifier: "America/New_York")!, utc = { (s: String) in ISO8601DateFormatter().date(from: s)! }
    let yq = Quote(name: "", price: 120, base: 1, day: 0, change: 0, points: [Point(t: utc("2025-12-30T14:30:00Z"), p: 50), Point(t: utc("2025-12-31T14:30:00Z"), p: 100), Point(t: utc("2026-01-02T14:30:00Z"), p: 110)], markers: [], zone: ny)
    precondition(abs(columnChange("YTD", yq, now: utc("2026-12-19T23:00:00Z"))! - 20) < 1e-9, "YTD base is the last close of the year at the exchange")
    precondition(monthStart(utc("2026-12-19T23:00:00Z"), zone: ny) == utc("2026-11-19T05:00:00Z"), "month start at the exchange")
    // An event of 2 Jan goes on the bar of 2 Jan in New York, also when that bar is 3 Jan on the Mac clock.
    precondition(markerIndex(eventDay(dayFormat.date(from: "2026-01-02")!, ny), yq.points, ny) == 2 && eventDay(dayFormat.date(from: "2026-01-02")!, ny) == utc("2026-01-02T05:00:00Z"), "an event on the day of the exchange")
    let t0 = Date(timeIntervalSince1970: 0)
    precondition(!isStale(nil, t0, 300) && !isStale(t0, t0.addingTimeInterval(600), 300) && isStale(t0, t0.addingTimeInterval(631), 300), "stale after two missed refreshes")
    precondition(newer("v1.10.0", than: "1.9.2") && newer("1.3.3", than: "1.3.2") && !newer("v1.3.2", than: "1.3.2") && !newer("v1.2.9", than: "1.3.0"), "a newer version")
    precondition(lineAlert([.move(350), .below(350), .above(120)], 350) == 1 && lineAlert([.move(5)], 5) == nil, "the alert of a price line")
    let cq = parse(Data(sample.replacingOccurrences(of: #""meta":{"#, with: #""meta":{"currency":"JPY","exchangeTimezoneName":"Asia/Tokyo","#).utf8))!
    precondition(cq.currency == "JPY" && cq.zone.identifier == "Asia/Tokyo" && q.currency.isEmpty, "currency and time zone of the exchange")
    // Holdings: "shares at cost"; the value, the gain today and the total gain; one sum for each currency.
    let hc = parseConfig("tickers:\n- A:\n    holdings:\n      - 40 at $210\n      - 10 At 1,295.5\n- B:\n    holdings:\n      - 2 at 0\n- C\nmenu_bar: holdings\n")
    precondition(hc.error == nil && hc.tickers[0].holdings.map(\.shares) == [40, 10] && hc.tickers[0].holdings.map(\.cost) == [210, 1295.5] && hc.tickers[2].holdings.isEmpty && hc.menuBar == "holdings", hc.error ?? "holdings read")
    precondition(configText(parseConfig(configText(hc))) == configText(hc) && configText(hc).contains("        - 10 at 1295.5\n") && configText(hc).contains("menu_bar: holdings\n"), "holdings written")
    precondition(parseConfig("tickers:\n- A:\n    holdings:\n      - 40 210\n").error?.contains("line 4") == true && parseConfig("tickers:\n- A:\n    holdings:\n      - 0 at 5\n").error != nil
        && parseConfig("menu_bar: total\n").error != nil && parseConfig("").menuBar == "ticker", "bad holdings")
    let hq = { (price: Double, day: Double, cur: String) in Quote(name: "", price: price, base: 1, day: day, change: 0, points: [], markers: [], currency: cur) }
    let hp = holding([Lot(shares: 40, cost: 210), Lot(shares: 10, cost: 300)], hq(330, 10, "USD"))!
    precondition(hp.shares == 50 && hp.cost == 11_400 && hp.value == 16_500 && abs(hp.today - 1_500) < 1e-9 && hp.gain == 5_100 && holding([], hq(1, 0, "")) == nil, "position")
    let ht = holdingTotals(hc.tickers, ["A": hq(330, 10, "USD"), "B": hq(100, 0, "JPY"), "C": hq(5, 0, "USD")])
    precondition(ht.map(\.currency) == ["USD", "JPY"] && ht[0].sum.value == 16_500 && ht[0].sum.cost == 40 * 210 + 10 * 1295.5 && ht[1].sum.value == 200 && ht[1].sum.gain == 200, "totals for each currency")
    precondition(holdingTotals(hc.tickers, [:]).isEmpty, "no quote yet: no total")
    // A price line with its own alert: up or down, and a label that ends with "(alert)" stays a label.
    let la = parseConfig("tickers:\n- A:\n    lines:\n      - 350 sell above (red) (alert)\n      - 90 (alert)\n      - 5 my alert\n    alerts:\n      - move 5%\n")
    precondition(la.error == nil && la.tickers[0].lines.map(\.alert) == [true, true, false] && la.tickers[0].lines.map(\.label) == ["sell above", "", "my alert"] && la.tickers[0].lines[0].color == "red", "line alerts read")
    precondition(la.tickers[0].rules.map(\.text) == ["move 5%", "cross 350", "cross 90"] && configText(la).contains("- 350 sell above (red) (alert)\n") && configText(parseConfig(configText(la))) == configText(la), "line alerts written")
    var odd = Config(); odd.tickers = [Ticker(symbol: "A", lines: [Line(price: 1, label: "x (alert)"), Line(price: 2, label: "y (red)", alert: true)])]
    let odd2 = parseConfig(configText(odd)).tickers[0].lines
    precondition(odd2.map(\.label) == ["x (alert)", "y (red)"] && odd2.map(\.alert) == [false, true] && odd2.map(\.color) == ["yellow", "yellow"], "a label that ends with (alert)")
    precondition(keptStates(["A cross 350": "1", "A cross 5": "1"], la.tickers) == ["A cross 350": "1"], "states of line alerts")
    let cross = { (price: Double, state: String?) in alertCheck(.cross(100), price: price, day: 0, today: "d", state: state) }
    precondition(!cross(120, nil).fire && cross(120, nil).state == "1" && !cross(110, "1").fire && cross(99, "1").fire && cross(99, "1").state == "0" && cross(100, "0").fire, "a line notifies on both ways")
    precondition(alertTitle("A", .cross(100), hq(99, 0, "")) == "A crossed below 100" && alertTitle("A", .cross(100), hq(100, 0, "")) == "A crossed above 100", "title of a line alert")
    // A ticker in the menu bar without the first place in the list.
    let pin = parseConfig("menu_bar: nvda\ntickers:\n- AAPL\n- NVDA\n")
    let ps = Store(); ps.config = pin; ps.quotes = ["AAPL": hq(1, 1, "USD"), "NVDA": hq(1, 2.5, "USD")]
    precondition(pin.error == nil && ps.title == "NVDA +2.5%" && parseConfig(configText(pin)).menuBar == "NVDA", "menu bar ticker")
    precondition(parseConfig("tickers:\n- AAPL\nmenu_bar: NVDA\n").error?.contains("line 3") == true, "menu bar ticker not in the list")
    precondition(parseConfig("news: off\n").news == false && parseConfig("").news && parseConfig("news: maybe\n").error != nil && parseConfig(configText(parseConfig("news: off\n"))).news == false, "news option")
    // The change today is against the close before, also when Yahoo leaves a daily close empty (2026-12-23, real NVDA numbers).
    let daily = { (times: String, closes: String, price: Double, at: Int, today: Quote?) in
        parse(Data(#"{"chart":{"result":[{"meta":{"regularMarketPrice":\#(price),"chartPreviousClose":1,"regularMarketTime":\#(at),"exchangeTimezoneName":"America/New_York"},"timestamp":[\#(times)],"indicators":{"quote":[{"close":[\#(closes)]}]}}]}}"#.utf8), today: today)!
    }
    let (mon, tue, wed) = (1_797_863_400, 1_797_949_800, 1_798_036_200)  // 09:30 in New York, 21 to 23 Dec 2026
    let five = Quote(name: "", price: 138.82, base: 134.93, day: 0, change: 0, points: [], markers: [], session: Date(timeIntervalSince1970: Double(wed))..<Date(timeIntervalSince1970: Double(wed + 23_400)))
    let dq = daily("\(mon),\(tue),\(wed)", "141.44,null,138.82", 138.82, wed + 9_000, five)
    precondition(abs(dq.day - 2.883) < 0.001 && dq.points.map(\.p) == [141.44, 134.93, 138.82], "an empty close of the day before")
    precondition(abs(daily("\(mon),\(tue),\(wed)", "100,110,121", 121, wed + 9_000, five).day - 10) < 1e-9, "all closes there: the 5-minute base is not used")
    precondition(abs(daily("\(mon),\(tue),\(wed)", "100,110,null", 121, wed + 9_000, nil).day - 10) < 1e-9, "an empty bar of today (Tokyo)")
    precondition(abs(daily("\(mon),\(tue)", "100,110", 110, wed + 1_000, nil).day - 10) < 1e-9, "a fund: its price is the last close, published a day later")
    // News: web links only.
    let nw = parseNews(Data(#"{"news":[{"title":"T","publisher":"P","link":"https://a.b/c","providerPublishTime":10},{"title":"X","link":"file:///etc/hosts","providerPublishTime":10}]}"#.utf8))
    precondition(nw.map(\.title) == ["T"] && parseNews(Data("{}".utf8)).isEmpty, "news")
    // The feed: summaries go to the article with the same id; without news from the search, its own headlines show.
    let feed = parseFeed(Data("""
    <rss><channel><title>Yahoo</title>
    <item><title>T &amp; U</title><guid>1</guid><link>https://www.a.b/c</link><pubDate>Thu, 24 Dec 2026 15:07:21 +0000</pubDate><description>&lt;p&gt;S&amp;P up, P/E &lt; 20.&lt;/p&gt;</description></item>
    <item><title>Old</title><guid>2</guid><link>https://a.b/d</link><pubDate>Thu, 07 May 2026 21:01:00 +0000</pubDate><description>the State Stre</description></item>
    <item><title>Bad link</title><guid>3</guid><link>file:///etc/hosts</link><pubDate>Thu, 24 Dec 2026 15:07:21 +0000</pubDate><description>x</description></item>
    </channel></rss>
    """.utf8))
    let feedNow = Date(timeIntervalSince1970: 1_798_131_600)  // 24 Dec 2026, 17:00 UTC
    precondition(feed.map(\.title) == ["T & U", "Old"] && feed[0].summary == "S&P up, P/E < 20." && feed[1].summary == "the State Stre…" && feed[0].publisher == "a.b" && ago(feed[0].t, feedNow) == "1h" && parseFeed(Data("no xml".utf8)).isEmpty, "feed")
    let two = [News(title: "A", publisher: "P", link: feed[0].link, t: feed[0].t, id: "1"), News(title: "B", publisher: "P", link: feed[0].link, t: feed[0].t)]
    precondition(withFeed(two, feed, feedNow).map(\.summary) == ["S&P up, P/E < 20.", ""] && withFeed(two, [], feedNow).count == 2 && withFeed([], feed, feedNow).map(\.title) == ["T & U"], "summaries")
    // The picture of the card: the smallest one that is wide enough, https only.
    let pic = { (sizes: String) in parseNews(Data(#"{"news":[{"title":"T","link":"https://a.b/c","providerPublishTime":10,"thumbnail":{"resolutions":[\#(sizes)]}}]}"#.utf8))[0].picture?.absoluteString }
    precondition(pic(#"{"url":"https://p/big","width":5119},{"url":"https://p/ok","width":640},{"url":"https://p/tiny","width":140}"#) == "https://p/ok" && pic(#"{"url":"https://p/tiny","width":140}"#) == nil && pic(#"{"url":"file:///p","width":640}"#) == nil, "news picture")
    let scr = CGRect(x: 0, y: 0, width: 1500, height: 900), card = CGSize(width: 320, height: 300)
    precondition(cardFrame(card, CGRect(x: 800, y: 100, width: 600, height: 700), scr, 400).origin == CGPoint(x: 474, y: 250)
        && cardFrame(card, CGRect(x: 100, y: 100, width: 600, height: 700), scr, 20).origin == CGPoint(x: 706, y: 0)
        && cardFrame(card, CGRect(x: 100, y: 100, width: 1300, height: 700), scr, 890).origin == CGPoint(x: 0, y: 600), "the card stays on the screen")
    precondition(ago(t0, t0.addingTimeInterval(3540)) == "59m" && ago(t0, t0.addingTimeInterval(7300)) == "2h" && ago(t0, t0.addingTimeInterval(200_000)) == "2d", "age of a headline")
    // Backoff: one burst counts once, the pause doubles, a good answer after the pause clears it.
    var b = Backoff()
    b.answer(429, t0); b.answer(429, t0); b.answer(200, t0); precondition(b.wait == 60 && b.until == t0.addingTimeInterval(60), "one burst")
    b.answer(429, t0.addingTimeInterval(61)); precondition(b.wait == 120, "the pause doubles")
    b.answer(200, t0.addingTimeInterval(200)); b.answer(429, t0.addingTimeInterval(201)); precondition(b.wait == 60, "a good answer clears it")
    // The same through the real calls: a fake Yahoo refuses, and the next refresh sends nothing.
    final class Refuse: URLProtocol {
        static var times: [Date] = []
        override class func canInit(with r: URLRequest) -> Bool { r.url?.host == "query1.finance.yahoo.com" }
        override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
        override func startLoading() {
            DispatchQueue.main.async { Refuse.times.append(Date()) }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }
    URLProtocol.registerClass(Refuse.self)
    ps.loadQuotes(["A", "B", "C"])
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    let sent = Refuse.times.count
    precondition((1...3).contains(sent) && yahoo.until > Date(), "a refused call stops the rest of the refresh")
    ps.loadQuotes(["A", "B", "C"])
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    precondition(Refuse.times.count == sent, "no calls in the pause")
    URLProtocol.unregisterClass(Refuse.self)
    yahoo = Backoff()
    print("self-check ok")
    if !args.contains("live") { exit(0) }  // "--check live" also asks Yahoo: it needs the network and reads your config

    let cfg = loadConfig()
    if let e = cfg.error { print(e); exit(1) }
    var failed = cfg.tickers.isEmpty
    for t in cfg.tickers {
        let day = wait({ fetch(t.symbol, "1d", "5m", done: $0) })
        if let q = wait({ fetch(t.symbol, quoteRange(cfg.columns), "1d", today: day, done: $0) }) {
            let cells = cfg.columns.map { String(format: "%@ %+.2f%%", $0, columnChange($0, q) ?? .nan) }.joined(separator: "  ")
            print(String(format: "%@ %.2f  %@  %@", t.symbol, q.price, cells, q.name))
            // Against the official close before. 0.15: the price moves between the two calls.
            if let day, abs(q.day - (q.price / day.base - 1) * 100) > 0.15 { print(String(format: "  differs: Yahoo's close before gives %+.2f%%", (q.price / day.base - 1) * 100)); failed = true }
        } else { print("\(t.symbol) NO DATA"); failed = true }
    }
    do {
        // Every column, calculated from the longest request, must match Yahoo's own number for that range.
        // A fixed US stock: for some exchanges (Tokyo) the base of Yahoo is the first bar of the range, and a fund has one price a day.
        let t = "AAPL"
        let codes = ["1D": "1d", "5D": "5d", "1M": "1mo", "3M": "3mo", "6M": "6mo", "YTD": "ytd", "1Y": "1y"]
        let day = wait({ fetch(t, "1d", "5m", done: $0) })
        if let day, let all = wait({ fetch(t, quoteRange(["1Y"]), "1d", today: day, done: $0) }) {
            for col in columnLabels {
                let y = wait({ fetch(t, codes[col]!, "1d", done: $0) })
                let ours = columnChange(col, all) ?? .nan, theirs = (col == "1D" ? day : y)?.change ?? .nan
                print(String(format: "%@ column %@: %+.2f%%, Yahoo %+.2f%%", t, col, ours, theirs))
                if !(abs(ours - theirs) <= 0.15) { print("  differs"); failed = true }
            }
        }
        let found = wait({ done in search("oracle") { done($0) } }) ?? []
        print("search oracle: " + found.prefix(3).map { "\($0.symbol) (\($0.name), \($0.kind), \($0.exchange))" }.joined(separator: ", "))
        if !found.contains(where: { $0.symbol == "ORCL" }) { print("  ORCL not found"); failed = true }
        for r in ranges {
            let n = wait({ fetch(t, r.code, r.interval, done: $0) })?.points.count ?? 0
            print("\(t) \(r.label): \(n) points")
            if n < 2 { failed = true }
        }
    }
    exit(failed ? 1 : 0)
}

if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    // Draws the panel with the first ticker open and writes a PNG; a way to see the look with no screen access.
    drawingSnapshot = true
    let store = Store()
    store.config = loadConfig()
    store.range = args.count > i + 2 ? args[i + 2] : store.config.range
    for t in store.symbols {
        store.sparks[t] = wait({ fetch(t, "1d", "5m", done: $0) })
        store.quotes[t] = wait({ fetch(t, quoteRange(store.config.columns), "1d", today: store.sparks[t], done: $0) })
    }
    store.updated = Date()
    if let t = store.symbols.first, let r = ranges.first(where: { $0.code == store.range }) {
        store.expanded = t
        if store.config.news { store.news[t] = wait({ fetchNews(t, done: $0) }).map { (Date(), $0) } }
        store.charts["\(t)|\(r.code)"] = wait({ fetch(t, r.code, r.interval, today: store.sparks[t], done: $0) })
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
let posKey = "NSStatusItem Preferred Position stockbar"  // follows autosaveName
if UserDefaults.standard.object(forKey: posKey) == nil { UserDefaults.standard.set(300.0, forKey: posKey) }

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
app.run()
