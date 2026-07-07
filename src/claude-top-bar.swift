import Cocoa

struct SessionInfo {
    let pid: Int
    let sessionId: String
    let cwd: String
    let status: String
    let updatedAt: Double
    let startedAt: Double
    var currentTodo: String?
    var lastTool: String?
    var recentTokPerMin: Double = 0   // last 5 completed minutes / 5
}

func sessionBurnColor(_ tokPerMin: Double) -> NSColor {
    if tokPerMin >= 30_000 { return NSColor.systemOrange }
    if tokPerMin >= 5_000  { return NSColor.systemYellow }
    if tokPerMin >= 500    { return NSColor.labelColor }
    if tokPerMin > 0       { return NSColor.systemGreen }
    return NSColor.secondaryLabelColor
}

func pidAlive(_ pid: Int) -> Bool {
    return kill(Int32(pid), 0) == 0 || errno == EPERM
}

func currentTodo(sessionId: String) -> String? {
    let dir = NSHomeDirectory() + "/.claude/tasks/" + sessionId
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(atPath: dir) else { return nil }
    let sorted: [String] = files
        .filter { $0.hasSuffix(".json") }
        .compactMap { name -> (Int, String)? in
            let numStr = name.replacingOccurrences(of: ".json", with: "")
            guard let n = Int(numStr) else { return nil }
            return (n, name)
        }
        .sorted { $0.0 < $1.0 }
        .map { $0.1 }
    var last: String? = nil
    for f in sorted {
        let path = dir + "/" + f
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
        let subject = obj["subject"] as? String ?? ""
        let activeForm = obj["activeForm"] as? String ?? subject
        let status = obj["status"] as? String ?? ""
        if status == "in_progress" { return activeForm }
        last = subject
    }
    return last
}

func lastToolCall(sessionId: String, cwd: String) -> String? {
    let escaped = cwd.replacingOccurrences(of: ".", with: "-").replacingOccurrences(of: "/", with: "-")
    let path = NSHomeDirectory() + "/.claude/projects/" + escaped + "/" + sessionId + ".jsonl"
    guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? handle.close() }
    let size = (try? handle.seekToEnd()) ?? 0
    let chunkSize: UInt64 = 262144
    let offset = size > chunkSize ? size - chunkSize : 0
    do { try handle.seek(toOffset: offset) } catch { return nil }
    guard let data = try? handle.readToEnd(), let str = String(data: data, encoding: .utf8) else { return nil }
    let lines = str.split(separator: "\n", omittingEmptySubsequences: true)
    for line in lines.reversed() {
        if !line.contains("\"tool_use\"") { continue }
        guard let ld = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: ld) as? [String: Any],
              (obj["type"] as? String) == "assistant",
              let msg = obj["message"] as? [String: Any],
              let content = msg["content"] as? [[String: Any]] else { continue }
        for p in content.reversed() {
            if (p["type"] as? String) == "tool_use", let name = p["name"] as? String {
                return name.replacingOccurrences(of: #"^mcp__.*?__"#, with: "mcp:", options: .regularExpression)
            }
        }
    }
    return nil
}

struct UsageView {
    let spark5h: String
    let rate5h: Double         // tokens/hour, 5h avg
    let spark7d: String
    let rate7d: Double         // tokens/day, 7d avg
    let ratio: Double          // current vs baseline (5-min window)
    let spiked: Bool
    let currentPerMin: Double  // tokens/min, last 4 completed minutes
    let todayTotal: Double     // sum of last 24 hour buckets
    let weekTotal: Double      // sum of last 168 hour buckets
    let dayAvg: Double         // weekTotal / 7
    let priorWeekTotal: Double // sum of hour buckets [-335..-168]
    let dayRatio: Double       // today vs dayAvg
    let weekRatio: Double      // weekTotal vs priorWeekTotal
}

enum Trend { case cool, neutral, warm, hot }

func trend(_ ratio: Double, baseline: Double, minBaseline: Double) -> Trend {
    guard baseline >= minBaseline, ratio > 0 else { return .neutral }
    if ratio < 0.7 { return .cool }
    if ratio < 1.3 { return .neutral }
    if ratio < 1.8 { return .warm }
    return .hot
}

func trendColor(_ t: Trend) -> NSColor {
    switch t {
    case .cool: return NSColor.systemGreen
    case .neutral: return NSColor.labelColor
    case .warm: return NSColor.systemYellow
    case .hot: return NSColor.systemOrange
    }
}

func fmtTok(_ n: Double) -> String {
    if n >= 1e9 { return String(format: "%.1fB", n / 1e9) }
    if n >= 1e6 { return String(format: "%.1fM", n / 1e6) }
    if n >= 1e3 { return String(format: "%.1fk", n / 1e3) }
    return String(Int(n.rounded()))
}

func sparkline(_ values: [Double], width: Int) -> String {
    let chars: [Character] = ["▁","▂","▃","▄","▅","▆","▇","█"]
    guard !values.isEmpty else { return "" }
    let step = Double(values.count) / Double(width)
    var samples: [Double] = []
    for i in 0..<width {
        let from = Int(Double(i) * step)
        let to = min(values.count, Int(Double(i+1) * step))
        var s = 0.0
        if to > from {
            for j in from..<to { s += values[j] }
            samples.append(s / Double(to - from))
        } else { samples.append(0) }
    }
    let mx = max(samples.max() ?? 1, 1)
    var out = ""
    for v in samples {
        if v <= 0 { out.append(chars[0]); continue }
        let idx = min(chars.count - 1, max(0, Int((v / mx * Double(chars.count - 1)).rounded())))
        out.append(chars[idx])
    }
    return out
}

func bucketWeight(_ obj: [String: Any]) -> Double {
    let i = obj["input"] as? Double ?? 0
    let o = obj["output"] as? Double ?? 0
    let cc = obj["cache_creation"] as? Double ?? 0
    return i + o + cc
}

func bucketArray(_ map: [String: Any], fromKey: Int, toKey: Int) -> [Double] {
    var out = [Double](repeating: 0, count: toKey - fromKey + 1)
    for k in fromKey...toKey {
        if let b = map[String(k)] as? [String: Any] { out[k - fromKey] = bucketWeight(b) }
    }
    return out
}

// Global usage cache reference so we can reach per-session buckets from loadSessions()
var _usageCache: [String: Any] = [:]

func loadUsage() -> UsageView? {
    let path = NSHomeDirectory() + "/.claude/claude-top-usage.json"
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    _usageCache = obj
    let minute = obj["minute"] as? [String: Any] ?? [:]
    let hour = obj["hour"] as? [String: Any] ?? [:]
    let nowMs = Date().timeIntervalSince1970 * 1000
    let nm = Int(floor(nowMs / 60_000))
    let nh = Int(floor(nowMs / 3_600_000))
    let min5h = bucketArray(minute, fromKey: nm - 299, toKey: nm)
    let hour7d = bucketArray(hour, fromKey: nh - 167, toKey: nh)
    let hour24 = bucketArray(hour, fromKey: nh - 23, toKey: nh)
    let hourPrior7d = bucketArray(hour, fromKey: nh - 335, toKey: nh - 168)
    let t5h = min5h.reduce(0, +)
    let t7d = hour7d.reduce(0, +)
    let t24 = hour24.reduce(0, +)
    let tPrior7d = hourPrior7d.reduce(0, +)
    // current rate = last 4 completed minutes, baseline = 54 minutes preceding
    let n = min5h.count
    let currentPerMin = n >= 6 ? min5h[(n-5)..<(n-1)].reduce(0, +) / 4 : 0
    let baselinePerMin = n >= 61 ? min5h[(n-60)..<(n-6)].reduce(0, +) / 54 : 0
    let ratio = baselinePerMin > 0 ? currentPerMin / baselinePerMin : 0
    let spiked = ratio >= 1.8 && baselinePerMin >= 5000
    let dayAvg = t7d / 7
    let dayRatio = dayAvg > 0 ? t24 / dayAvg : 0
    let weekRatio = tPrior7d > 0 ? t7d / tPrior7d : 0
    return UsageView(
        spark5h: sparkline(min5h, width: 24),
        rate5h: t5h / 5,
        spark7d: sparkline(hour7d, width: 24),
        rate7d: t7d / 7,
        ratio: ratio,
        spiked: spiked,
        currentPerMin: currentPerMin,
        todayTotal: t24,
        weekTotal: t7d,
        dayAvg: dayAvg,
        priorWeekTotal: tPrior7d,
        dayRatio: dayRatio,
        weekRatio: weekRatio
    )
}

func loadSessions() -> [SessionInfo] {
    let sessionsDir = NSHomeDirectory() + "/.claude/sessions"
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(atPath: sessionsDir) else { return [] }
    var out: [SessionInfo] = []
    for f in files where f.hasSuffix(".json") {
        let path = sessionsDir + "/" + f
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
        guard let pid = obj["pid"] as? Int, pidAlive(pid) else { continue }
        let sessionId = obj["sessionId"] as? String ?? ""
        let cwd = obj["cwd"] as? String ?? ""
        var s = SessionInfo(
            pid: pid,
            sessionId: sessionId,
            cwd: cwd,
            status: obj["status"] as? String ?? "",
            updatedAt: obj["updatedAt"] as? Double ?? 0,
            startedAt: obj["startedAt"] as? Double ?? 0,
            currentTodo: nil,
            lastTool: nil
        )
        s.currentTodo = currentTodo(sessionId: sessionId)
        s.lastTool = lastToolCall(sessionId: sessionId, cwd: cwd)

        // Per-session recent burn: mean of last 5 completed minute buckets
        let sessMap = (_usageCache["session"] as? [String: Any])?[sessionId] as? [String: Any] ?? [:]
        let nowMs = Date().timeIntervalSince1970 * 1000
        let nm = Int(floor(nowMs / 60_000))
        var burn = 0.0
        for k in (nm - 5)...(nm - 1) {
            if let b = sessMap[String(k)] as? [String: Any] { burn += bucketWeight(b) }
        }
        s.recentTokPerMin = burn / 5.0

        out.append(s)
    }
    return out.sorted { $0.updatedAt > $1.updatedAt }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var timer: Timer!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        let usage = loadUsage()          // primes _usageCache used by loadSessions()
        let sessions = loadSessions()
        let busyCount = sessions.filter { $0.status == "busy" }.count
        let dot = busyCount > 0 ? "●" : "○"
        var title = "\(dot) \(sessions.count)"
        if let u = usage, u.spiked { title += " ⚠︎" }
        statusItem.button?.title = title

        let menu = NSMenu()
        let header = NSMenuItem(title: "claude · \(sessions.count) active (\(busyCount) busy)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if let u = usage {
            menu.addItem(NSMenuItem.separator())
            let headlineFont = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
            let labelFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            let dimStyle: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor.secondaryLabelColor]

            func headline(_ label: String, _ value: String, color: NSColor, suffix: String?, suffixColor: NSColor) -> NSMenuItem {
                let s = NSMutableAttributedString()
                s.append(NSAttributedString(string: label.padding(toLength: 7, withPad: " ", startingAt: 0), attributes: dimStyle))
                s.append(NSAttributedString(string: value, attributes: [.font: headlineFont, .foregroundColor: color]))
                if let suffix = suffix, !suffix.isEmpty {
                    s.append(NSAttributedString(string: "   " + suffix, attributes: [.font: labelFont, .foregroundColor: suffixColor]))
                }
                let mi = NSMenuItem()
                mi.attributedTitle = s
                mi.isEnabled = false
                return mi
            }

            // Now: trend on 5-min ratio vs baseline (needs baseline ≥ 5k tok/min to matter)
            let nowTrend = trend(u.ratio, baseline: u.currentPerMin, minBaseline: 5000)
            let nowSuffix: String? = {
                if u.spiked { return "⚠︎ \(String(format: "%.1f", u.ratio))× spike" }
                if u.ratio >= 1.3 { return "↑ \(String(format: "%.1f", u.ratio))×" }
                if u.ratio >= 0.1 && u.ratio < 0.7 { return "↓ \(String(format: "%.1f", u.ratio))×" }
                return nil
            }()
            menu.addItem(headline("Now",
                                  "\(fmtTok(u.currentPerMin))/min",
                                  color: trendColor(nowTrend),
                                  suffix: nowSuffix,
                                  suffixColor: trendColor(nowTrend)))

            // Load optional quota config: ~/.claude/claude-top-quota.json
            //   { "fiveHourLimit": <tokens>, "weekLimit": <tokens> }
            var fiveHourLimit: Double = 0
            var weekLimit: Double = 0
            let quotaPath = NSHomeDirectory() + "/.claude/claude-top-quota.json"
            if let qd = try? Data(contentsOf: URL(fileURLWithPath: quotaPath)),
               let qo = try? JSONSerialization.jsonObject(with: qd) as? [String: Any] {
                fiveHourLimit = qo["fiveHourLimit"] as? Double ?? 0
                weekLimit = qo["weekLimit"] as? Double ?? 0
            }

            // 5h: percent of 5-hour quota (when set), otherwise vs 7d-avg-per-day
            let fiveHourPct = fiveHourLimit > 0 ? (u.rate5h * 5.0 / fiveHourLimit) * 100 : 0
            let fiveHourTrend: Trend = fiveHourLimit > 0
                ? (fiveHourPct >= 90 ? .hot : fiveHourPct >= 75 ? .warm : fiveHourPct >= 50 ? .neutral : .cool)
                : trend(u.dayRatio, baseline: u.dayAvg, minBaseline: 100_000)
            let fiveHourValue = fiveHourLimit > 0
                ? "\(Int(fiveHourPct))%"
                : fmtTok(u.rate5h * 5)
            let fiveHourSuffix: String? = fiveHourLimit > 0
                ? "\(fmtTok(u.rate5h * 5)) of \(fmtTok(fiveHourLimit))"
                : "no 5h quota set"
            menu.addItem(headline("5h",
                                  fiveHourValue,
                                  color: trendColor(fiveHourTrend),
                                  suffix: fiveHourSuffix,
                                  suffixColor: NSColor.secondaryLabelColor))

            // Week: percent of weekly quota when set, otherwise vs prior 7 days
            let weekPct = weekLimit > 0 ? (u.weekTotal / weekLimit) * 100 : 0
            let weekTrend: Trend = weekLimit > 0
                ? (weekPct >= 90 ? .hot : weekPct >= 75 ? .warm : weekPct >= 50 ? .neutral : .cool)
                : trend(u.weekRatio, baseline: u.priorWeekTotal, minBaseline: 500_000)
            let weekValue = weekLimit > 0
                ? "\(Int(weekPct))%"
                : fmtTok(u.weekTotal)
            let weekSuffix: String? = weekLimit > 0
                ? "\(fmtTok(u.weekTotal)) of \(fmtTok(weekLimit))"
                : (u.priorWeekTotal > 0 ? "vs prior wk (\(String(format: "%.1f", u.weekRatio))×)" : "no weekly quota set")
            menu.addItem(headline("Week",
                                  weekValue,
                                  color: trendColor(weekTrend),
                                  suffix: weekSuffix,
                                  suffixColor: NSColor.secondaryLabelColor))

            menu.addItem(NSMenuItem.separator())

            // Sparkline rows — tint the sparkline itself with the matching trend color
            func sparkRow(_ label: String, _ spark: String, _ tail: String, color: NSColor) -> NSMenuItem {
                let s = NSMutableAttributedString()
                s.append(NSAttributedString(string: label + "  ", attributes: dimStyle))
                s.append(NSAttributedString(string: spark, attributes: [.font: labelFont, .foregroundColor: color]))
                s.append(NSAttributedString(string: "  " + tail, attributes: dimStyle))
                let mi = NSMenuItem()
                mi.attributedTitle = s
                mi.isEnabled = false
                return mi
            }
            menu.addItem(sparkRow("5h", u.spark5h, "\(fmtTok(u.rate5h))/hr", color: trendColor(nowTrend)))
            menu.addItem(sparkRow("7d", u.spark7d, "\(fmtTok(u.rate7d))/day", color: trendColor(weekTrend)))
        }
        menu.addItem(NSMenuItem.separator())

        if sessions.isEmpty {
            let empty = NSMenuItem(title: "no active sessions", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }

        let rowFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let subFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let subDim: [NSAttributedString.Key: Any] = [.font: subFont, .foregroundColor: NSColor.secondaryLabelColor]

        for s in sessions {
            let sdot = s.status == "busy" ? "●" : "○"
            let cwdBase = (s.cwd as NSString).lastPathComponent
            let burnColor = sessionBurnColor(s.recentTokPerMin)
            let burnStr = s.recentTokPerMin > 0
                ? "   \(fmtTok(s.recentTokPerMin))/min"
                : ""

            let s1 = NSMutableAttributedString()
            s1.append(NSAttributedString(string: "\(sdot) ", attributes: [.font: rowFont, .foregroundColor: burnColor]))
            s1.append(NSAttributedString(string: cwdBase, attributes: [.font: rowFont, .foregroundColor: burnColor]))
            s1.append(NSAttributedString(string: "   pid \(s.pid)", attributes: [.font: subFont, .foregroundColor: NSColor.secondaryLabelColor]))
            if !burnStr.isEmpty {
                s1.append(NSAttributedString(string: burnStr, attributes: [.font: subFont, .foregroundColor: burnColor]))
            }
            let head = NSMenuItem()
            head.attributedTitle = s1
            head.action = #selector(openCwd(_:))
            head.target = self
            head.representedObject = s.cwd
            menu.addItem(head)

            if let tool = s.lastTool, !tool.isEmpty {
                let sub = NSMenuItem()
                sub.attributedTitle = NSAttributedString(string: "    tool: \(tool)", attributes: subDim)
                sub.isEnabled = false
                menu.addItem(sub)
            }
            if let todo = s.currentTodo, !todo.isEmpty {
                let clipped = todo.count > 60 ? String(todo.prefix(60)) + "…" : todo
                let sub = NSMenuItem()
                sub.attributedTitle = NSAttributedString(string: "    now:  \(clipped)", attributes: subDim)
                sub.isEnabled = false
                menu.addItem(sub)
            }
        }

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit claude-top-bar", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc func openCwd(_ sender: NSMenuItem) {
        if let cwd = sender.representedObject as? String {
            NSWorkspace.shared.open(URL(fileURLWithPath: cwd))
        }
    }

    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
