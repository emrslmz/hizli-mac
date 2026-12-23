import SwiftUI
import AppKit
import Carbon
import Darwin
import IOKit.pwr_mgt
import ServiceManagement

// MARK: - Language (Turkish if the Mac is in Turkish, English otherwise)

let turkish = Locale.preferredLanguages.first?.hasPrefix("tr") ?? false
func L(_ en: String, _ tr: String) -> String { turkish ? tr : en }
func pct(_ n: Int) -> String { turkish ? "%\(n)" : "\(n)%" }

// MARK: - Cleanup targets (only caches that can be recreated)

let home = NSHomeDirectory()
let fm = FileManager.default

/// When is a target selected on its own?
enum Auto { case always, over(Int64), diskLow }

struct Target: Identifiable {
    let id: String
    let title: String
    let detail: String
    let root: String            // everything deleted must be directly inside this folder
    var blockedByApp: String? = nil
    var blockedByProcess: String? = nil
    var auto = Auto.always
    var pick: (URL) -> Bool = { _ in true }

    func items() -> [URL] {
        let r = URL(fileURLWithPath: root)
        guard !isSymlink(r) else { return [] }
        return ((try? fm.contentsOfDirectory(at: r, includingPropertiesForKeys: nil)) ?? []).filter(pick)
    }

    func blockReason() -> String? {
        if let b = blockedByApp, let a = NSRunningApplication.runningApplications(withBundleIdentifier: b).first {
            let n = a.localizedName ?? "App"
            return L("\(n) is open, quit it first", "\(n) açık, önce kapat")
        }
        if let p = blockedByProcess, run("/bin/ps", ["-Axo", "command"]).contains(p) { return L("In use right now", "Şu an kullanılıyor") }
        return nil
    }
}

func isSymlink(_ u: URL) -> Bool {
    (try? fm.attributesOfItem(atPath: u.path)[.type] as? FileAttributeType) == .typeSymbolicLink
}

/// An Xcode build folder is an orphan if its project no longer exists on disk.
func isOrphanBuild(_ u: URL) -> Bool {
    guard let d = NSDictionary(contentsOf: u.appendingPathComponent("info.plist")),
          let w = d["WorkspacePath"] as? String, w.hasPrefix(home + "/") else { return false }
    return !fm.fileExists(atPath: w)
}

let xcodeDD = home + "/Library/Developer/Xcode/DerivedData"
let targets: [Target] = [
    Target(id: "orphan", title: L("Xcode builds of deleted projects", "Projesi silinmiş Xcode derlemeleri"),
           detail: L("Active projects are left alone", "Aktif projelere dokunmaz"),
           root: xcodeDD, blockedByApp: "com.apple.dt.Xcode", blockedByProcess: "/xcodebuild ", pick: isOrphanBuild),
    Target(id: "brew", title: L("Homebrew downloads", "Homebrew indirmeleri"),
           detail: L("Installed packages are left alone", "Kurulu paketlere dokunmaz"),
           root: home + "/Library/Caches/Homebrew/downloads", blockedByProcess: "Homebrew/brew.rb"),
    Target(id: "pip", title: L("pip cache", "pip önbelleği"), detail: L("Python package downloads", "Python paket indirmeleri"),
           root: home + "/Library/Caches/pip"),
    Target(id: "vsix", title: L("VS Code extension installers", "VS Code eklenti kurulum dosyaları"),
           detail: L("Installed extensions stay", "Kurulu eklentiler kalır"),
           root: home + "/Library/Application Support/Code/CachedExtensionVSIXs", blockedByApp: "com.microsoft.VSCode"),
    Target(id: "chrome", title: L("Chrome cache", "Chrome önbelleği"),
           detail: L("Passwords, history and sign-ins stay; sites load a bit slower the first time",
                     "Şifre, geçmiş ve oturumlar kalır; siteler ilk açılışta biraz yavaş gelir"),
           root: home + "/Library/Caches/Google/Chrome", blockedByApp: "com.google.Chrome", auto: .over(1_000_000_000)),
    Target(id: "npm", title: L("npm cache", "npm önbelleği"),
           detail: L("The next npm install downloads packages again", "Sonraki npm install paketleri yeniden indirir"),
           root: home + "/.npm/_cacache", blockedByProcess: "npm install", auto: .diskLow),
    Target(id: "gradle", title: L("Gradle build cache", "Gradle derleme önbelleği"),
           detail: L("The next Android build takes longer", "Sonraki Android derlemesi uzun sürer"),
           root: home + "/.gradle/caches/build-cache-1", blockedByProcess: "GradleDaemon", auto: .diskLow),
    Target(id: "dd", title: L("All Xcode builds", "Tüm Xcode derlemeleri"),
           detail: L("The next iOS builds start from scratch", "Sonraki iOS derlemeleri sıfırdan yapılır"),
           root: xcodeDD, blockedByApp: "com.apple.dt.Xcode", blockedByProcess: "/xcodebuild ", auto: .diskLow),
]

func isSafe(_ u: URL, root: String) -> Bool {
    let parent = u.standardizedFileURL.deletingLastPathComponent()
    return root.hasPrefix(home + "/") && parent.path == root && parent.resolvingSymlinksInPath().path == root
}

/// Returns how many items could not be deleted.
func clean(_ t: Target) -> Int {
    if t.blockReason() != nil { return 0 }
    return t.items().filter { isSafe($0, root: t.root) }.reduce(0) { n, u in
        do { try fm.removeItem(at: u); return n } catch { return n + 1 }
    }
}

// MARK: - Measurements

func run(_ path: String, _ args: [String]) -> String {
    let p = Process(), o = Pipe()
    p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    p.standardOutput = o; p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return String(decoding: d, as: UTF8.self)
}

func size(_ t: Target) -> Int64 {
    let i = t.items(); if i.isEmpty { return 0 }
    let last = run("/usr/bin/du", ["-skc"] + i.map(\.path)).split(separator: "\n").last ?? "0"
    return (Int64(last.split(whereSeparator: \.isWhitespace).first ?? "0") ?? 0) * 1024
}

func gb(_ b: Int64) -> String { b == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

struct Disk { var total: Int64 = 1, free: Int64 = 0 }
func disk() -> Disk {
    let v = try? URL(fileURLWithPath: home).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
    return Disk(total: Int64(v?.volumeTotalCapacity ?? 1), free: v?.volumeAvailableCapacityForImportantUsage ?? 0)
}

struct Mem {
    var total: Int64 = 1, used: Int64 = 0, swap: Int64 = 0
    var percent: Int { Int((Double(used) / Double(total) * 100).rounded()) }
}
func memory() -> Mem {
    var s = vm_statistics64(), c = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &s) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &c) }
    }
    var sw = xsw_usage(), n = MemoryLayout<xsw_usage>.size
    sysctlbyname("vm.swapusage", &sw, &n, nil, 0)
    let app = Int64(s.internal_page_count) - Int64(s.purgeable_count)
    return Mem(total: Int64(ProcessInfo.processInfo.physicalMemory),
               used: (app + Int64(s.wire_count) + Int64(s.compressor_page_count)) * Int64(vm_kernel_page_size),
               swap: Int64(sw.xsu_used))
}

struct AppMem: Identifiable { let id: pid_t; let name: String; let icon: NSImage?; let bytes: Int64 }

func footprint(_ pid: pid_t) -> Int64 {
    var r = rusage_info_v4()
    let ok = withUnsafeMutablePointer(to: &r) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    return ok == 0 ? Int64(r.ri_phys_footprint) : 0
}

/// Memory of each app including its child processes (browser tabs, for example).
func topApps() -> [AppMem] {
    var kids: [pid_t: [pid_t]] = [:]
    for l in run("/bin/ps", ["-Axo", "pid=,ppid="]).split(separator: "\n") {
        let f = l.split(separator: " ").compactMap { pid_t($0) }
        if f.count == 2 { kids[f[1], default: []].append(f[0]) }
    }
    func sum(_ p: pid_t) -> Int64 { footprint(p) + (kids[p] ?? []).reduce(0) { $0 + sum($1) } }
    return NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() && $0.bundleIdentifier != "com.apple.finder" }
        .map { AppMem(id: $0.processIdentifier, name: $0.localizedName ?? "?", icon: $0.icon, bytes: sum($0.processIdentifier)) }
        .sorted { $0.bytes > $1.bytes }.prefix(4).map { $0 }
}

// MARK: - Idle build daemons

/// Gradle and Kotlin keep a process in memory after a build ends. They start again when needed.
struct Daemon { let pid: pid_t; let cpu: Double }

/// "MM:SS.ss", "HH:MM:SS" or "D-HH:MM:SS" to seconds.
func cpuSeconds(_ t: Substring) -> Double {
    let d = t.split(separator: "-"), days = d.count == 2 ? Double(d[0]) ?? 0 : 0
    return days * 86400 + (d.last ?? "").split(separator: ":").reduce(0) { $0 * 60 + (Double($1.replacingOccurrences(of: ",", with: ".")) ?? 0) }
}
func parseDaemons(_ ps: String) -> [Daemon] {
    ps.split(separator: "\n").compactMap { l in
        let f = l.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard f.count == 3, let pid = pid_t(f[0]), f[2].contains("/java ") || f[2].hasPrefix("java "),
              f[2].contains(" org.gradle.launcher.daemon.bootstrap.GradleDaemon") || f[2].contains(" org.jetbrains.kotlin.daemon.KotlinCompileDaemon")
        else { return nil }
        return Daemon(pid: pid, cpu: cpuSeconds(f[1]))
    }
}
func daemons() -> [Daemon] { parseDaemons(run("/bin/ps", ["-xwwo", "pid=,time=,command="])) }   // own processes only

/// Daemons that used almost no processor time while being watched. None if any of them is busy,
/// because a Gradle build can be waiting for its Kotlin daemon.
func idleDaemons(watch: Double = 6) async -> [Daemon] {
    let a = daemons(); if a.isEmpty { return [] }
    try? await Task.sleep(for: .seconds(watch))
    let before = Dictionary(uniqueKeysWithValues: a.map { ($0.pid, $0.cpu) }), b = daemons()
    return b.allSatisfy { d in before[d.pid].map { d.cpu - $0 < 0.1 } ?? false } ? b : []
}

// MARK: - Temperature, fans and graphics

struct Fan: Identifiable { let id: Int; let rpm, max: Double; let forced: Bool }
struct Sensors {
    var cpu = 0.0
    var throttled = false
    var speedLimit: Int? = nil      // Intel only; Apple silicon does not report a number
    var fans: [Fan] = []
    var fanPercent: Int { Int((fans.map { min($0.rpm / $0.max, 1) }.max() ?? 0) * 100) }
}

@MainActor func sensors() -> Sensors {
    func v(_ k: String) -> Double? { var d = 0.0; return smc_read(k, &d) ? d : nil }
    var s = Sensors(cpu: smc_cpu_temp())
    s.fans = (0..<Int(max(0, min(v("FNum") ?? 0, 4)))).compactMap { i in
        guard let r = v("F\(i)Ac"), let hi = v("F\(i)Mx"), hi > 0 else { return nil }
        return Fan(id: i, rpm: r, max: hi, forced: v("F\(i)Md") == 1)
    }
    var d: Unmanaged<CFDictionary>?
    if IOPMCopyCPUPowerStatus(&d) == kIOReturnSuccess, let x = d?.takeRetainedValue() as? [String: Any], let l = x["CPU_Speed_Limit"] as? Int {
        s.speedLimit = l; s.throttled = l < 100
    } else {
        s.throttled = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
    }
    return s
}

/// macOS graphics setting: 0 integrated, 1 discrete, 2 automatic. nil on Macs with a single GPU.
func gpuSwitch() -> Int? {
    run("/usr/bin/pmset", ["-g"]).split(separator: "\n").first { $0.contains("gpuswitch") }
        .flatMap { $0.split(separator: " ").last }.flatMap { Int($0) }
}

enum FanMode: String, CaseIterable, Identifiable {
    case oto, tam               // the words the helper understands
    var id: String { rawValue }
    var title: String { self == .oto ? L("Automatic", "Otomatik") : "Full" }
    var short: String { self == .oto ? L("Auto", "Oto") : "Full" }
    var detail: String {
        self == .oto ? L("Apple controls the fans and speeds them up when the Mac gets hot", "Fanları Apple yönetiyor, ısınınca kendisi hızlandırır")
                     : L("Fans always run at top speed, which is loud", "Fanlar sürekli en yüksek hızda, sesli çalışır")
    }
}

/// The small root helper that sets the fans and graphics. See src/helper.c.
enum Helper {
    static let dir = "/Library/Application Support/HizliMac/"
    static var installed: Bool {
        fm.isExecutableFile(atPath: "/Library/PrivilegedHelperTools/local.hizlimac.fan")
            && fm.fileExists(atPath: "/Library/LaunchDaemons/local.hizlimac.fan.plist")
    }
    /// Set when the user cancels the password prompt, so the app does not ask again by itself.
    static var dontAsk: Bool {
        get { UserDefaults.standard.bool(forKey: "kurulumuSorma") }
        set { UserDefaults.standard.set(newValue, forKey: "kurulumuSorma") }
    }
    static var mode: FanMode {
        let t = (try? String(contentsOfFile: dir + "fan-modu", encoding: .utf8)) ?? ""
        return FanMode(rawValue: t.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .oto
    }
    /// The folder belongs to root, so files are written in place.
    static func write(_ word: String, to file: String) -> Bool {
        (try? Data((word + "\n").utf8).write(to: URL(fileURLWithPath: dir + file), options: [])) != nil
    }

    static let cancelled = L("Cancelled", "Vazgeçildi")
    /// Shows macOS's own password prompt. Returns a message on error or cancel.
    static func install() -> String? {
        guard let s = Bundle.main.path(forResource: "helper", ofType: "sh") else { return L("Setup file not found", "Kurulum dosyası bulunamadı") }
        let src = """
        on run argv
            do shell script "/bin/sh " & quoted form of item 1 of argv & " install " & quoted form of item 2 of argv with prompt (item 3 of argv) with administrator privileges
        end run
        """
        let why = L("HızlıMac needs permission once to control the fans and graphics.", "HızlıMac, fan ve ekran kartı kontrolü için bir kez izin istiyor.")
        let p = Process(), e = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", src, s, String(getuid()), why]
        p.standardError = e; p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { return error.localizedDescription }
        let msg = String(decoding: e.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
        if p.terminationStatus == 0 { return nil }
        return msg.contains("-128") ? cancelled : L("Failed: ", "Olmadı: ") + msg.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One sentence that answers "why is it slow?", worst cause first.
func diagnose(_ m: Mem, _ s: Sensors, _ apps: [AppMem], _ d: Disk) -> (bad: Bool, text: String) {
    if s.throttled {
        let what = s.speedLimit.map { L("The processor is hot and slowed down to \(pct($0)).", "İşlemci ısındığı için \(pct($0)) hıza düştü.") }
            ?? L("The Mac is hot and has slowed down.", "Mac ısındığı için yavaşladı.")
        let tip = s.fans.isEmpty ? L("Run fewer heavy tasks at once.", "Aynı anda daha az ağır iş yap.")
            : s.fanPercent >= 95 ? L("The fans are already at full speed; run one build at a time and give the Mac some air.",
                                     "Fanlar zaten tam hızda; aynı anda tek derleme yap, altını havalandır.")
            : L("Set the fan to Full and run fewer heavy tasks.", "Fanı Full'e al, ağır işleri azalt.")
        return (true, "\(what) \(tip)")
    }
    if m.swap > 1_000_000_000, m.percent > 70 {
        let top = apps.prefix(2).map { "\($0.name) \(gb($0.bytes))" }.joined(separator: ", ")
        return (true, L("Memory is full and the Mac is moving data to disk (\(gb(m.swap))). Biggest users: \(top). Quitting one will help.",
                        "Bellek yetmiyor, Mac diske taşıyor (\(gb(m.swap))). En çok yiyenler: \(top). Birini kapatmak rahatlatır."))
    }
    if d.free < 20_000_000_000 { return (true, L("The disk is nearly full (\(gb(d.free)) free). Free up space below.", "Disk dolmak üzere (\(gb(d.free)) boş). Aşağıdan yer aç.")) }
    if s.cpu >= 90 { return (true, L("The processor is very hot (\(Int(s.cpu))°) but has not slowed down yet.", "İşlemci çok sıcak (\(Int(s.cpu))°) ama henüz yavaşlamadı.")) }
    return (false, L("Heat, memory and disk all look fine.", "Isı, bellek ve disk tarafında sorun görünmüyor."))
}

// MARK: - State

@MainActor final class Model: ObservableObject {
    static let shared = Model()
    @Published var sizes: [String: Int64] = [:]
    @Published var blocked: [String: String] = [:]
    @Published var manual: [String: Bool] = [:]     // choices the user changed by hand
    @Published var d = disk()
    @Published var m = memory()
    @Published var s = Sensors()
    @Published var apps: [AppMem] = []
    @Published var busy = false
    @Published var cleaning = false         // the user pressed Clean up; scans alone only set busy
    @Published var message = ""
    @Published var helperInstalled = Helper.installed
    @Published var fanMode = Helper.mode
    @Published var fanNote = ""
    @Published var gpu: Int? = nil
    @Published var gpuNote = ""
    @Published var idleBytes: Int64 = 0             // memory held by idle build daemons
    @Published var autoClean = UserDefaults.standard.bool(forKey: "autoClean") {
        didSet { if !demo { UserDefaults.standard.set(autoClean, forKey: "autoClean") } }
    }
    private var daemonCPU: [pid_t: Double] = [:]
    var onFanChange: () -> Void = {}                // updates the menu bar right away
    var demo = false
    private var lastScan = Date.distantPast
    private var fanSetAt = Date.distantPast
    private var installing = false

    /// Caches that take time to rebuild are only selected when space is short.
    func isOn(_ t: Target) -> Bool {
        if let m = manual[t.id] { return m }
        switch t.auto {
        case .always: return true
        case .over(let n): return (sizes[t.id] ?? 0) > n
        case .diskLow: return d.free < 30_000_000_000
        }
    }
    var ready: [Target] { targets.filter { isOn($0) && (sizes[$0.id] ?? 0) > 0 } }
    var selected: [Target] { ready.filter { blocked[$0.id] == nil } }
    // "All builds" includes the orphans; do not count them twice
    var selectedBytes: Int64 {
        selected.filter { !($0.id == "orphan" && selected.contains { $0.id == "dd" }) }.reduce(0) { $0 + (sizes[$1.id] ?? 0) }
    }
    /// Caches waiting for their app to quit.
    var waiting: String? {
        let w = ready.filter { blocked[$0.id] != nil && $0.blockedByApp != nil && $0.id != "orphan" }
        let n = w.compactMap { t in NSRunningApplication.runningApplications(withBundleIdentifier: t.blockedByApp!).first?.localizedName }
        if n.isEmpty { return nil }
        let b = gb(w.reduce(0) { $0 + (sizes[$1.id] ?? 0) }), who = n.joined(separator: L(" and ", " ve "))
        return L("Quit \(who) to free \(b) more", "\(who) kapanınca \(b) daha silinebilir")
    }
    /// Ask first if a hand-picked item will slow down the next build.
    var needsConfirm: Bool { selected.contains { if case .diskLow = $0.auto { return true } else { return false } } }

    func live() async {
        if demo { return }
        let (a, g) = await Task.detached { (topApps(), gpuSwitch()) }.value
        gpu = g; apps = a; m = memory(); d = disk(); s = sensors()
        helperInstalled = Helper.installed; fanMode = Helper.mode
        // The helper acts every 3 seconds; if nothing happened by now, say so
        if helperInstalled, Date().timeIntervalSince(fanSetAt) > 8 {
            fanNote = fanMode != .oto && !s.fans.contains(where: \.forced) ? L("This Mac did not accept the fan command", "Fan bu komutu kabul etmedi") : ""
        }
    }
    /// Scanning is heavy on the disk, so it runs at most every 10 minutes, not on every open.
    func scanIfStale() async { if !demo, !busy, Date().timeIntervalSince(lastScan) > 600 { await scan() } }
    func scan() async {
        busy = true; defer { busy = false; lastScan = Date() }
        async let idle = idleDaemons()
        await withTaskGroup(of: (String, Int64, String?).self) { g in
            for t in targets { g.addTask { (t.id, size(t), t.blockReason()) } }
            for await (id, s, b) in g { sizes[id] = s < 1_000_000 ? 0 : s; blocked[id] = b }   // ignore crumbs
        }
        idleBytes = await idle.reduce(0) { $0 + footprint($1.pid) }
    }
    var stopsDaemons: Bool { manual["daemons"] ?? true }
    func cleanSelected() async {
        if busy { return }
        cleaning = true; defer { cleaning = false }
        await scan(); busy = true
        let list = selected, before = disk().free
        let failed = await Task.detached { list.reduce(0) { $0 + clean($1) } }.value
        let ram = stopsDaemons ? await stopIdleDaemons() : 0
        await scan(); await live(); manual = [:]
        let freed = max(0, d.free - before)
        message = list.isEmpty && ram == 0
            ? L("Already clean. To free more memory, quit an app below.", "Zaten temiz. Daha çok bellek için aşağıdan uygulama kapat.")
            : L("Done: \(gb(freed)) of disk, \(gb(ram)) of memory freed", "Temizlendi: diskten \(gb(freed)), bellekten \(gb(ram)) açıldı")
                + (failed > 0 ? L(" (\(failed) items could not be deleted)", " (\(failed) öğe silinemedi)") : "")
    }
    /// Checks again right before stopping, so a build that just started is not interrupted.
    private func stopIdleDaemons() async -> Int64 {
        let idle = await idleDaemons()
        return idle.reduce(0) { n, d in let b = footprint(d.pid); return kill(d.pid, SIGTERM) == 0 ? n + b : n }
    }

    /// Runs every 30 minutes if automatic cleaning is on.
    func autoTick() async {
        let now = Dictionary(uniqueKeysWithValues: daemons().map { ($0.pid, $0.cpu) }), before = daemonCPU
        daemonCPU = now
        guard autoClean, !busy else { return }
        // Memory: only when it is tight, and only daemons that did nothing since the last tick
        m = memory()
        let unused = !now.isEmpty && now.allSatisfy { pid, cpu in before[pid].map { cpu - $0 < 20 } ?? false }
        if unused, m.percent > 80 || m.swap > 1_000_000_000 { _ = await stopIdleDaemons() }
        // Disk: once a day, never the caches that slow down the next build
        let last = UserDefaults.standard.object(forKey: "lastAutoClean") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 86_400 else { return }
        await scan()
        let list = selected.filter { if case .diskLow = $0.auto { return false } else { return manual[$0.id] == nil } }
        await Task.detached { list.forEach { _ = clean($0) } }.value
        UserDefaults.standard.set(Date(), forKey: "lastAutoClean")
        await scan(); d = disk()
    }

    func setFan(_ f: FanMode) {
        fanSetAt = Date()
        fanNote = Helper.write(f.rawValue, to: "fan-modu") ? "" : L("Could not save the setting", "Ayar kaydedilemedi")
        fanMode = Helper.mode; onFanChange()
    }
    func setGPU(integrated: Bool) async {
        gpu = integrated ? 0 : 2
        guard Helper.write(integrated ? "entegre" : "oto", to: "ekran-modu") else { gpuNote = L("Could not save the setting", "Ayar kaydedilemedi"); return }
        try? await Task.sleep(for: .seconds(5))
        gpu = await Task.detached { gpuSwitch() }.value
        gpuNote = gpu == (integrated ? 0 : 2) ? "" : L("This Mac did not accept the setting", "Mac bu ayarı kabul etmedi")
    }
    func installHelper() async {
        if installing { return }
        installing = true; defer { installing = false }
        fanNote = await Task.detached { Helper.install() }.value ?? ""
        fanSetAt = Date(); helperInstalled = Helper.installed; fanMode = Helper.mode
        Helper.dontAsk = fanNote == Helper.cancelled
    }
    /// Setup starts by itself on first open; macOS asks for the password once. Fanless Macs need no helper.
    func installIfNeeded() async {
        if !Helper.installed, !Helper.dontAsk, !sensors().fans.isEmpty { await installHelper() }
    }

    /// Made-up values for the README screenshot.
    func loadDemo() {
        demo = true
        let g: Int64 = 1_000_000_000
        s = Sensors(cpu: 71, speedLimit: 100, fans: [Fan(id: 0, rpm: 3420, max: 5297, forced: false), Fan(id: 1, rpm: 3170, max: 4905, forced: false)])
        m = Mem(total: 16 * g, used: 13 * g, swap: 2 * g); d = Disk(total: 500 * g, free: 148 * g)
        apps = [("Safari", "/Applications/Safari.app", 4.1), ("Photos", "/System/Applications/Photos.app", 2.3), ("Music", "/System/Applications/Music.app", 0.9), ("Notes", "/System/Applications/Notes.app", 0.4)]
            .enumerated().map { AppMem(id: pid_t($0), name: $1.0, icon: NSWorkspace.shared.icon(forFile: $1.1), bytes: Int64($1.2 * Double(g))) }
        sizes = ["orphan": 2 * g, "brew": 14 * g / 10, "pip": g / 5, "vsix": g / 2, "chrome": 31 * g / 10, "npm": 34 * g / 10, "gradle": g, "dd": 15 * g]
        idleBytes = 21 * g / 10; autoClean = true
        helperInstalled = true; fanMode = .oto; gpu = 0
    }
}

// MARK: - Interface

struct Gauge: View {
    let title: String, value: Double, text: String, detail: String
    var neutral = false     // a high value is not bad (fans)
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.8); Spacer(); Text(text).monospacedDigit() }
            ProgressView(value: min(max(value, 0), 1)).tint(neutral ? .accentColor : value > 0.9 ? .red : value > 0.75 ? .orange : .accentColor)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// The running laptop: bounces while cleaning, stands still next to the result.
struct Runner: View {
    let moving: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let image = Bundle.main.image(forResource: "runner")
    var body: some View {
        if let i = Self.image {
            let picture = Image(nsImage: i).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
            if moving && !reduceMotion {
                picture.phaseAnimator([false, true]) { v, up in v.rotationEffect(.degrees(up ? 4 : -4)).offset(y: up ? -3 : 1) }
                    animation: { _ in .easeInOut(duration: 0.2) }
            } else { picture }
        }
    }
}

struct ContentView: View {
    var pinned = false
    var onPin: () -> Void = {}
    @ObservedObject var model = Model.shared
    @State var details = false
    @State private var confirm = false
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            gauges
            let why = diagnose(model.m, model.s, model.apps, model.d)
            Label { (Text(L("Why is it slow? ", "Neden kasıyor? ")).bold() + Text(why.text)).fixedSize(horizontal: false, vertical: true) }
                icon: { Image(systemName: why.bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(why.bad ? .orange : .green) }
            fanSection
            cleanSection
            Divider()
            Text(L("Quit apps", "Uygulama kapat")).font(.title3.bold())
            if model.apps.isEmpty { Text(L("Loading…", "Yükleniyor…")).foregroundStyle(.secondary) }
            VStack(spacing: 6) {
                ForEach(model.apps) { a in
                    HStack {
                        if let i = a.icon { Image(nsImage: i).resizable().frame(width: 20, height: 20) }
                        Text(a.name); Spacer()
                        Text(gb(a.bytes)).monospacedDigit().foregroundStyle(.secondary)
                        Button(L("Quit", "Kapat")) { NSRunningApplication(processIdentifier: a.id)?.terminate() }.controlSize(.small)
                    }
                }
            }
            Divider()
            HStack {
                Toggle(L("Open at login", "Mac açılınca başlat"),
                       isOn: Binding(get: { atLogin }, set: { _ = setLogin($0); atLogin = SMAppService.mainApp.status == .enabled }))
                Spacer()
                Button(pinned ? L("Stop keeping on top", "Üstte tutmayı bırak") : L("Keep on top", "Hep üstte tut"),
                       systemImage: pinned ? "pin.slash" : "pin") { onPin() }
                Button(L("Quit HızlıMac", "Çık")) { NSApp.terminate(nil) }
            }
        }
        .padding(18).frame(width: 600)
        .animation(.snappy(duration: 0.25), value: model.sizes)
        .task { await model.live(); await model.scanIfStale() }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); await model.live() } }
    }

    var gauges: some View {
        HStack(spacing: 10) {
            Gauge(title: L("CPU", "İşlemci"), value: model.s.cpu / 100, text: model.s.cpu > 0 ? "\(Int(model.s.cpu))°" : "–",
                  detail: !model.s.throttled ? L("Not slowed down", "Yavaşlama yok")
                    : model.s.speedLimit.map { L("Slowed to \(pct($0))", "Isıdan \(pct($0)) hızda") } ?? L("Slowed by heat", "Isıdan yavaşladı"))
            if !model.s.fans.isEmpty {
                Gauge(title: "Fan", value: Double(model.s.fanPercent) / 100, text: model.fanMode.short,
                      detail: model.s.fans.map { "\(Int($0.rpm))" }.joined(separator: " / ") + L(" rpm", " dev/dk"), neutral: true)
            }
            Gauge(title: L("Memory", "Bellek"), value: Double(model.m.percent) / 100, text: pct(model.m.percent),
                  detail: model.m.swap > 50_000_000 ? L("Swap ", "Takas ") + gb(model.m.swap) : gb(model.m.used) + L(" used", " dolu"))
            Gauge(title: "Disk", value: 1 - Double(model.d.free) / Double(model.d.total), text: pct(Int(100 - Double(model.d.free) / Double(model.d.total) * 100)),
                  detail: gb(model.d.free) + L(" free", " boş"))
        }
    }

    @ViewBuilder var fanSection: some View {
        if !model.s.fans.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Fan").font(.title3.bold())
                    if model.helperInstalled {
                        Picker("Fan", selection: Binding(get: { model.fanMode }, set: { model.setFan($0) })) {
                            ForEach(FanMode.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
                    } else {
                        Button(L("Set up control…", "Kontrolü kur…")) { Task { await model.installHelper() } }
                    }
                }
                note(!model.fanNote.isEmpty ? model.fanNote : model.helperInstalled ? model.fanMode.detail
                     : L("Asks for your Mac password once", "Bir kez Mac şifreni ister"), warn: !model.fanNote.isEmpty)
                if model.fanMode != .oto, isRunning("com.crystalidea.macsfancontrol") {
                    note(L("Macs Fan Control is also open. Quit it so the two don't conflict.", "Macs Fan Control da açık. İkisi çakışmasın diye onu kapat."), warn: true)
                }
                if model.helperInstalled, model.gpu != nil { gpuSection }
            }
        }
    }

    @ViewBuilder var gpuSection: some View {
        HStack {
            Text(L("Graphics", "Ekran kartı")).font(.title3.bold())
            Picker(L("Graphics", "Ekran kartı"), selection: Binding(get: { model.gpu == 0 }, set: { v in Task { await model.setGPU(integrated: v) } })) {
                Text(L("Automatic", "Otomatik")).tag(false); Text(L("Integrated (cool)", "Entegre (serin)")).tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 260)
        }.padding(.top, 4)
        note(!model.gpuNote.isEmpty ? model.gpuNote
             : model.gpu == 0 ? L("Less heat. Switch to Automatic for external displays or GPU rendering", "Daha az ısınır. Harici ekran ya da GPU ile render için Otomatik'e al")
             : L("The discrete GPU turns on when apps ask for it, which adds heat", "Uygulamalar isteyince harici kart açılır ve Mac ısınır"), warn: !model.gpuNote.isEmpty)
        if model.gpu == 0, isRunning("com.codykrieger.gfxCardStatus") {
            note(L("gfxCardStatus is also open and may undo this setting. You can quit it.", "gfxCardStatus da açık, ayarı geri alabilir. Kapatabilirsin."), warn: true)
        }
    }

    func note(_ t: String, warn: Bool) -> some View { Text(t).font(.caption).foregroundStyle(warn ? Color.orange : .secondary) }
    func isRunning(_ id: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }

    var cleanSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if confirm {
                HStack {
                    Text(L("The next builds will take longer once. Delete anyway?", "Sonraki derlemeler ilk seferde uzun sürecek. Yine de silinsin mi?"))
                    Spacer()
                    Button(L("Cancel", "Vazgeç")) { confirm = false }
                    Button(L("Delete", "Sil")) { confirm = false; Task { await model.cleanSelected() } }.buttonStyle(.borderedProminent).tint(.red)
                }
            } else {
                Button { if model.needsConfirm { confirm = true } else { Task { await model.cleanSelected() } } } label: {
                    HStack {
                        if model.busy { ProgressView().controlSize(.small) }
                        Text(model.busy ? L("Working…", "Çalışıyor…") : L("Clean up", "Temizle") + amount).bold()
                    }.frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy)
            }
            if model.cleaning || !model.message.isEmpty {
                HStack(spacing: 8) {
                    Runner(moving: model.cleaning)
                    Text(model.cleaning ? L("Cleaning up…", "Temizleniyor…") : model.message).font(.callout)
                }
            }
            if let w = model.waiting { note(w, warn: false) }
            Toggle(L("Clean automatically once a day", "Günde bir kendiliğinden temizle"), isOn: $model.autoClean)
                .help(L("Also stops unused build processes when memory is tight", "Bellek dolunca kullanılmayan derleme süreçlerini de kapatır"))
            DisclosureGroup(L("Details", "Detaylar"), isExpanded: $details) {
                VStack(spacing: 6) {
                    if model.idleBytes > 0 {
                        HStack {
                            Toggle(isOn: Binding(get: { model.stopsDaemons }, set: { model.manual["daemons"] = $0 })) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(L("Idle Gradle and Kotlin processes", "Boşta bekleyen Gradle ve Kotlin süreçleri"))
                                    note(L("Frees memory; they start again with the next build", "Bellek açar; sonraki derlemede kendiliğinden başlarlar"), warn: false)
                                }
                            }
                            Spacer()
                            Text(gb(model.idleBytes)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    ForEach(targets.filter { model.sizes[$0.id] != 0 }) { row($0) }
                    HStack { Button(L("Scan again", "Yeniden tara")) { Task { await model.scan() } }.controlSize(.small).disabled(model.busy); Spacer() }
                }.padding(.top, 6)
            }
        }
    }

    /// " (1.2 GB disk, 2.1 GB memory)"
    var amount: String {
        let ram = model.stopsDaemons ? model.idleBytes : 0
        let parts = [model.selectedBytes > 0 ? gb(model.selectedBytes) + " disk" : nil, ram > 0 ? gb(ram) + L(" memory", " bellek") : nil].compactMap { $0 }
        return parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
    }

    func row(_ t: Target) -> some View {
        let s = model.sizes[t.id], b = model.blocked[t.id]
        return HStack {
            Toggle(isOn: Binding(get: { model.isOn(t) && b == nil }, set: { model.manual[t.id] = $0 })) {
                VStack(alignment: .leading, spacing: 1) { Text(t.title); note(b ?? t.detail, warn: b != nil) }
            }.disabled(b != nil || s == 0)
            Spacer()
            Text(s.map(gb) ?? "…").monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

// MARK: - Menu bar

/// Returns a message on error.
func setLogin(_ on: Bool) -> String? {
    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; return nil }
    catch { return error.localizedDescription }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var panel: NSPanel?
    private var timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        let e = NSAppleEventManager.shared().currentAppleEvent
        let byLogin = e?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        popover.behavior = .transient; popover.delegate = self
        if let b = item.button {
            b.image = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: "HızlıMac")
            b.imagePosition = .imageLeading
            b.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            b.target = self; b.action = #selector(toggle)
        }
        refresh()
        Model.shared.onFanChange = { [weak self] in self?.refresh() }
        Task { await Model.shared.live() }          // have the app list ready before the panel opens
        let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        t.tolerance = 3; RunLoop.main.add(t, forMode: .common); timer = t
        let c = Timer(timeInterval: 1800, repeats: true) { _ in Task { @MainActor in await Model.shared.autoTick() } }
        c.tolerance = 120; RunLoop.main.add(c, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { Task { await Model.shared.autoTick() } }   // after login settles
        // Opened by hand: show the panel. Opened at login: stay quietly in the menu bar
        if !byLogin && !CommandLine.arguments.contains("--quiet") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.show(); self.install() }
        }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { show(); install(); return false }
    private func install() { Task { await Model.shared.installIfNeeded() } }

    private func refresh() {
        let m = memory(), s = sensors()
        var parts = ["RAM \(pct(m.percent))"]
        if !s.fans.isEmpty { parts.insert("Fan \(Helper.mode.short)", at: 0) }
        if s.cpu > 0 { parts.insert("\(Int(s.cpu))°", at: 0) }
        item.button?.title = " " + parts.joined(separator: "  ")
        item.button?.toolTip = (s.fans.isEmpty ? "" : s.fans.map { "\(Int($0.rpm))" }.joined(separator: " / ") + L(" rpm, ", " dev/dk, ")) + "RAM \(gb(m.used)) / \(gb(m.total))"
    }
    @objc private func toggle() { popover.isShown ? popover.performClose(nil) : show() }
    private func show() {
        if let p = panel { p.orderFrontRegardless(); return }
        guard let b = item.button, !popover.isShown else { return }
        popover.contentViewController = NSHostingController(rootView: ContentView(onPin: { [weak self] in self?.pin() }))
        NSApp.activate()
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }
    // Drop the content when closed so its 5 second updates stop
    func popoverDidClose(_ n: Notification) { popover.contentViewController = nil }

    private func pin() {
        popover.performClose(nil)
        let p = NSPanel(contentViewController: NSHostingController(rootView: ContentView(pinned: true, onPin: { [weak self] in self?.panel?.close() })))
        p.styleMask = [.titled, .closable, .nonactivatingPanel, .utilityWindow]
        p.title = "HızlıMac"; p.level = .floating; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.delegate = self; panel = p
        p.center(); p.orderFrontRegardless()
    }
    func windowWillClose(_ n: Notification) { panel?.contentViewController = nil; panel = nil }
}

// MARK: - Entry point

@main struct Main {
    @MainActor static func main() {
        let a = CommandLine.arguments
        if a.contains("--scan") {                   // report only, deletes nothing
            for t in targets { print("\(gb(size(t)))\t\(t.title)\t\(t.blockReason() ?? "")") }
            let m = memory(), d = disk(), s = sensors(), top = topApps()
            print("RAM \(gb(m.used)) / \(gb(m.total)), swap \(gb(m.swap)), disk \(gb(d.free))")
            top.forEach { print("  \($0.name): \(gb($0.bytes))") }
            print("CPU \(Int(s.cpu))°, limit \(s.speedLimit.map(String.init) ?? "n/a"), fans", s.fans.map { "\(Int($0.rpm))/\(Int($0.max))" })
            let b = daemons(); print("build daemons: \(b.count), \(gb(b.reduce(0) { $0 + footprint($1.pid) }))")
            print(diagnose(m, s, top, d).text)
        } else if a.contains("--test") { exit(selfTest() ? 0 : 1)
        } else if let i = a.firstIndex(of: "--snapshot"), a.count > i + 1 { snapshot(a[i + 1])
        } else {
            let app = NSApplication.shared, d = Delegate()
            app.delegate = d; app.setActivationPolicy(.accessory)
            withExtendedLifetime(d) { app.run() }
        }
    }

    /// Checks the deletion rules in a temporary folder, without touching real caches.
    static func selfTest() -> Bool {
        let base = home + "/Library/Caches/hizlimac-test-\(getpid())"
        let root = base + "/root", outside = base + "/outside"
        defer { try? fm.removeItem(atPath: base) }
        for p in [root + "/a/b", outside] { try! fm.createDirectory(atPath: p, withIntermediateDirectories: true) }
        fm.createFile(atPath: root + "/a/b/f", contents: Data(count: 5000))
        fm.createFile(atPath: outside + "/keep", contents: Data(count: 10))
        try! fm.createSymbolicLink(atPath: root + "/link", withDestinationPath: outside)
        try! fm.createSymbolicLink(atPath: base + "/rootlink", withDestinationPath: outside)
        for (n, w) in [("orphan", base + "/gone.xcodeproj"), ("active", outside)] {
            try! fm.createDirectory(atPath: base + "/dd/" + n, withIntermediateDirectories: true)
            (["WorkspacePath": w] as NSDictionary).write(toFile: base + "/dd/\(n)/info.plist", atomically: true)
        }
        var ok = true
        func check(_ n: String, _ c: Bool) { print(c ? "OK  " : "FAIL", n); ok = ok && c }
        let t = Target(id: "t", title: "", detail: "", root: root)
        check("size is measured", size(t) >= 5000)
        check("no errors", clean(t) == 0)
        check("contents deleted, folder kept", (try? fm.contentsOfDirectory(atPath: root)) == [])
        check("symlink target survives", fm.fileExists(atPath: outside + "/keep"))
        check("symlinked root is skipped", Target(id: "l", title: "", detail: "", root: base + "/rootlink").items().isEmpty)
        check("paths outside the root are refused", !isSafe(URL(fileURLWithPath: outside + "/keep"), root: root) && !isSafe(URL(fileURLWithPath: root + "/../outside"), root: root))
        _ = clean(Target(id: "d", title: "", detail: "", root: base + "/dd", pick: isOrphanBuild))
        check("orphan build deleted, active one kept", !fm.fileExists(atPath: base + "/dd/orphan") && fm.fileExists(atPath: base + "/dd/active"))
        check("running app blocks deletion", Target(id: "b", title: "", detail: "", root: root, blockedByApp: "com.apple.finder").blockReason() != nil)
        let hot = Sensors(cpu: 95, throttled: true, speedLimit: 60)
        check("heat is the first diagnosis", diagnose(Mem(total: 100, used: 90, swap: 5_000_000_000), hot, [], Disk(total: 1, free: 0)).text.contains("60"))
        let ps = """
          501  1:02.50 /usr/bin/java -Xmx3g -cp x org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.14.3
          502 01:00:01 /jdk/bin/java org.jetbrains.kotlin.daemon.KotlinCompileDaemon --daemon
          503  0:01.00 grep org.gradle.launcher.daemon.bootstrap.GradleDaemon
          504  0:09.00 /jdk/bin/java -jar server.jar
        """
        let found = parseDaemons(ps)
        check("only Gradle and Kotlin daemons match", found.map(\.pid) == [501, 502])
        check("processor time is parsed", found.map(\.cpu) == [62.5, 3601] && cpuSeconds("2-00:00:01") == 172801)
        let m = memory()
        check("memory reading is plausible", m.used > 0 && m.used < m.total)
        return ok
    }

    /// Renders the panel to a PNG. Options: --details, --demo.
    @MainActor static func snapshot(_ out: String) {
        let a = CommandLine.arguments, demo = a.contains("--demo")
        if demo { Model.shared.loadDemo() }
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let v = NSHostingView(rootView: ContentView(details: a.contains("--details"))
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.controlActiveState, .key))
        let w = NSWindow(contentRect: NSRect(origin: .init(x: -5000, y: 0), size: v.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = v; w.orderBack(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + (demo ? 2 : 12)) {
            w.setContentSize(v.fittingSize); v.layoutSubtreeIfNeeded()
            let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out)); exit(0)
        }
        app.run()
    }
}
