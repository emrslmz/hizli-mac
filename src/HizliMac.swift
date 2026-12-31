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

struct Disk: Sendable { var total: Int64 = 1, free: Int64 = 0 }
/// Can take a while, so never call it on the main thread while the panel is open.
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

// MARK: - Network speed

/// Bytes received and sent so far on each Ethernet or Wi-Fi interface.
func netCounters() -> [String: (down: UInt32, up: UInt32)] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [:] }
    defer { freeifaddrs(list) }
    var out: [String: (down: UInt32, up: UInt32)] = [:]
    var p = list
    while let i = p {
        let name = String(cString: i.pointee.ifa_name)
        if name.hasPrefix("en"), i.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let d = i.pointee.ifa_data {
            let x = d.assumingMemoryBound(to: if_data.self).pointee
            out[name] = (x.ifi_ibytes, x.ifi_obytes)
        }
        p = i.pointee.ifa_next
    }
    return out
}

func speed(_ b: Double) -> String { gb(Int64(b)) + L("/s", "/sn") }

// MARK: - Local servers and emulators

struct Server: Identifiable, Sendable {
    let id: pid_t
    var pids: [pid_t]
    var ports: [Int]
    var name: String
    var idle: Bool          // nothing is connected to it from outside its own processes
}

/// Programs that usually are development servers. System services and editors are never listed.
func isServerProgram(_ c: String) -> Bool {
    let c = c.lowercased()
    return ["node", "bun", "deno", "workerd", "ruby", "php", "java", "nginx", "httpd"].contains(c) || c.hasPrefix("python")
}

/// Reads `lsof -F pcnT` output. Child processes are merged into their parent server.
func parseServers(_ lsof: String, parents: [pid_t: pid_t]) -> [Server] {
    var cmd: [pid_t: String] = [:], listen: [pid_t: Set<Int>] = [:], links: [(pid_t, Int, Int)] = []
    var pid: pid_t = 0, name = ""
    func port(_ s: Substring) -> Int? { s.split(separator: ":").last.flatMap { Int($0) } }
    for l in lsof.split(separator: "\n") {
        let v = l.dropFirst()
        switch l.first {
        case "p": pid = pid_t(v) ?? 0
        case "c": cmd[pid] = String(v)
        case "n": name = String(v)
        case "T" where v == "ST=LISTEN": if let p = port(name[...]) { listen[pid, default: []].insert(p) }
        case "T" where v == "ST=ESTABLISHED":
            let e = name.components(separatedBy: "->")
            if e.count == 2, let a = port(e[0][...]), let b = port(e[1][...]) { links.append((pid, a, b)) }
        default: break
        }
    }
    let mine = Set(listen.keys.filter { isServerProgram(cmd[$0] ?? "") })
    func root(_ p: pid_t) -> pid_t { if let q = parents[p], mine.contains(q) { return root(q) } else { return p } }
    return Dictionary(grouping: mine, by: root).map { r, pids in
        let ports = Set(pids.flatMap { listen[$0] ?? [] })
        // A connection counts when it reaches one of these ports and the other end is someone else
        let ownEnds = Set(links.filter { pids.contains($0.0) }.map { $0.1 })
        let busy = links.contains { pids.contains($0.0) && ports.contains($0.1) && !ownEnds.contains($0.2) }
        return Server(id: r, pids: pids, ports: ports.sorted(), name: cmd[r] ?? "?", idle: !busy)
    }.sorted { $0.ports[0] < $1.ports[0] }
}

func processParents() -> [pid_t: pid_t] {
    var out: [pid_t: pid_t] = [:]
    for l in run("/bin/ps", ["-Axo", "pid=,ppid="]).split(separator: "\n") {
        let f = l.split(separator: " ").compactMap { pid_t($0) }
        if f.count == 2 { out[f[0]] = f[1] }
    }
    return out
}

func findServers() -> [Server] {
    var list = parseServers(run("/usr/sbin/lsof", ["-nP", "-a", "-u", String(getuid()), "-iTCP", "-F", "pcnT"]), parents: processParents())
    if list.isEmpty { return [] }
    // Name each server after the folder it was started in
    var pid: pid_t = 0, folder: [pid_t: String] = [:]
    for l in run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-Fn", "-p", list.map { String($0.id) }.joined(separator: ",")]).split(separator: "\n") {
        if l.first == "p" { pid = pid_t(l.dropFirst()) ?? 0 }
        if l.first == "n", l.count > 2 { folder[pid] = URL(fileURLWithPath: String(l.dropFirst())).lastPathComponent }
    }
    for i in list.indices { if let f = folder[list[i].id] { list[i].name = f } }
    return list
}

struct Emulator: Identifiable, Sendable { let id: String; let name: String; let pid: pid_t? }

/// Booted iOS simulators and running Android emulators.
func findEmulators() -> [Emulator] {
    let ps = run("/bin/ps", ["-xwwo", "pid=,command="]).split(separator: "\n")
    var out: [Emulator] = ps.compactMap { l in
        let f = l.split(separator: " ")
        guard f.count > 1, let pid = pid_t(f[0]), f[1].contains("qemu-system") else { return nil }
        let avd = f.firstIndex(of: "-avd").flatMap { $0 + 1 < f.count ? String(f[$0 + 1]) : nil }
        return Emulator(id: "android-\(pid)", name: "Android · " + (avd ?? "emulator"), pid: pid)
    }
    // Only ask simctl when a simulator is really running: asking starts Apple's simulator service
    if ps.contains(where: { $0.contains("launchd_sim") }) {
        let json = run("/usr/bin/xcrun", ["simctl", "list", "devices", "booted", "-j"])
        let all = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        for d in (all?["devices"] as? [String: [[String: Any]]] ?? [:]).values.joined() {
            if let id = d["udid"] as? String, let n = d["name"] as? String { out.append(Emulator(id: id, name: "iOS · " + n, pid: nil)) }
        }
    }
    return out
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
func idleDaemons(watch: Double = 3) async -> [Daemon] {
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

// MARK: - State

struct Reading { let disk: Int64, ram: Int64 }

@MainActor final class Model: ObservableObject {
    static let shared = Model()
    @Published var d = Disk()
    @Published var m = memory()
    @Published var s = Sensors()
    @Published var down = 0.0
    @Published var up = 0.0
    @Published var servers: [Server] = []
    @Published var emulators: [Emulator] = []
    @Published var apps: [AppMem] = []
    @Published var showApps = false
    @Published var progress: Double? = nil      // nil when not cleaning
    @Published var step = ""
    @Published var before: Reading? = nil
    @Published var after: Reading? = nil
    @Published var waiting: String? = nil       // caches that can go once their app is closed
    @Published var slowTargets: [Target] = []   // only offered when the disk is nearly full
    @Published var helperInstalled = Helper.installed
    @Published var fanMode = Helper.mode
    @Published var note = ""
    @Published var gpu: Int? = nil
    @Published var autoClean = UserDefaults.standard.bool(forKey: "autoClean") {
        didSet { if !demo { UserDefaults.standard.set(autoClean, forKey: "autoClean") } }
    }
    private var daemonCPU: [pid_t: Double] = [:]
    var onFanChange: () -> Void = {}            // updates the menu bar right away
    var demo = false
    private var installing = false
    private var net = netCounters()
    private var netAt = Date()

    /// Network speed, once a second while the panel is open.
    func netTick() {
        if demo { return }
        let now = netCounters(), t = Date(), dt = max(t.timeIntervalSince(netAt), 0.1)
        var a = 0.0, b = 0.0
        for (k, v) in now { if let o = net[k] { a += Double(v.down &- o.down); b += Double(v.up &- o.up) } }
        net = now; netAt = t; down = a / dt; up = b / dt
    }
    /// Everything else, every few seconds. Slow calls stay off the main thread.
    func live() async {
        if demo { return }
        m = memory(); s = sensors(); helperInstalled = Helper.installed; fanMode = Helper.mode
        async let sv = Task.detached { findServers() }.value
        async let em = Task.detached { findEmulators() }.value
        async let dk = Task.detached { disk() }.value
        async let g = Task.detached { gpuSwitch() }.value
        (servers, emulators, d, gpu) = await (sv, em, dk, g)
        if showApps { apps = await Task.detached { topApps() }.value }
    }

    func stop(_ x: Server) { x.pids.forEach { _ = kill($0, SIGTERM) }; servers.removeAll { $0.id == x.id } }
    func stop(_ x: Emulator) {
        emulators.removeAll { $0.id == x.id }
        if let p = x.pid { _ = kill(p, SIGTERM) }
        else { Task.detached { _ = run("/usr/bin/xcrun", ["simctl", "shutdown", x.id]) } }
    }

    private func measure(_ list: [Target], done: @escaping (Int) -> Void) async -> [String: (Int64, String?)] {
        var out: [String: (Int64, String?)] = [:]
        await withTaskGroup(of: (String, Int64, String?).self) { g in
            for t in list { g.addTask { (t.id, size(t), t.blockReason()) } }
            for await (id, s, b) in g { out[id] = (s, b); done(out.count) }
        }
        return out
    }

    /// Cleans what is safe. `slow` also deletes caches that make the next build slower, after the user agreed.
    func cleanUp(slow: Bool = false) async {
        if progress != nil { return }
        progress = 0.02; step = L("Measuring…", "Ölçülüyor…"); after = nil; waiting = nil
        let d0 = await Task.detached { disk() }.value
        before = Reading(disk: d0.free, ram: memory().used)
        let low = d0.free < 30_000_000_000
        let found = await measure(targets) { n in self.progress = 0.6 * Double(n) / Double(targets.count) }
        let present = targets.filter { (found[$0.id]?.0 ?? 0) >= 1_000_000 }
        let list = present.filter { t in
            if found[t.id]?.1 != nil { return false }
            switch t.auto {
            case .always: return true
            case .over(let n): return found[t.id]!.0 > n
            case .diskLow: return slow
            }
        }
        slowTargets = low && !slow ? present.filter { if case .diskLow = $0.auto { return found[$0.id]?.1 == nil } else { return false } } : []
        var failed = 0
        for (i, t) in list.enumerated() {
            step = t.title; progress = 0.6 + 0.25 * Double(i) / Double(list.count)
            failed += await Task.detached { clean(t) }.value
        }
        step = L("Stopping idle build processes…", "Boştaki derleme süreçleri kapatılıyor…"); progress = 0.88
        _ = await stopIdleDaemons()
        progress = 0.97
        let d1 = await Task.detached { disk() }.value
        d = d1; m = memory()
        after = Reading(disk: d1.free, ram: m.used)
        let blocked = present.filter { found[$0.id]?.1 != nil && $0.blockedByApp != nil && $0.id != "orphan" }
        let who = blocked.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0.blockedByApp!).first?.localizedName }
        if !who.isEmpty {
            let b = gb(blocked.reduce(0) { $0 + found[$1.id]!.0 }), names = who.joined(separator: L(" and ", " ve "))
            waiting = L("Quit \(names) to free \(b) more", "\(names) kapanınca \(b) daha silinebilir")
        }
        note = failed > 0 ? L("\(failed) items could not be deleted", "\(failed) öğe silinemedi") : ""
        progress = nil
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
        guard autoClean, progress == nil else { return }
        // Memory: only when it is tight, and only daemons that did nothing since the last tick
        let mem = memory()
        let unused = !now.isEmpty && now.allSatisfy { pid, cpu in before[pid].map { cpu - $0 < 20 } ?? false }
        if unused, mem.percent > 80 || mem.swap > 1_000_000_000 { _ = await stopIdleDaemons() }
        // Disk: once a day, never the caches that slow down the next build
        let last = UserDefaults.standard.object(forKey: "lastAutoClean") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 86_400 else { return }
        let quick = targets.filter { if case .diskLow = $0.auto { return false } else { return true } }
        let found = await measure(quick) { _ in }
        let list = quick.filter { t in if case .over(let n) = t.auto { return found[t.id]!.0 > n } else { return true } }
        await Task.detached { list.forEach { _ = clean($0) } }.value
        UserDefaults.standard.set(Date(), forKey: "lastAutoClean")
    }

    func setFan(_ f: FanMode) {
        note = Helper.write(f.rawValue, to: "fan-modu") ? "" : L("Could not save the setting", "Ayar kaydedilemedi")
        fanMode = Helper.mode; onFanChange()
    }
    /// Full fans make no sense while nobody is using the Mac. The fans stay automatic after waking.
    func goingToSleep(wait: Bool) {
        guard helperInstalled, Helper.mode == .tam else { return }
        setFan(.oto)
        if wait { Thread.sleep(forTimeInterval: 3.5) }  // the helper looks every 3 seconds
    }
    func setGPU(integrated: Bool) async {
        gpu = integrated ? 0 : 2
        guard Helper.write(integrated ? "entegre" : "oto", to: "ekran-modu") else { note = L("Could not save the setting", "Ayar kaydedilemedi"); return }
        try? await Task.sleep(for: .seconds(5))
        gpu = await Task.detached { gpuSwitch() }.value
        note = gpu == (integrated ? 0 : 2) ? "" : L("This Mac did not accept the setting", "Mac bu ayarı kabul etmedi")
    }
    func installHelper() async {
        if installing { return }
        installing = true; defer { installing = false }
        note = await Task.detached { Helper.install() }.value ?? ""
        helperInstalled = Helper.installed; fanMode = Helper.mode
        Helper.dontAsk = note == Helper.cancelled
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
        m = Mem(total: 16 * g, used: 11 * g, swap: 2 * g); d = Disk(total: 500 * g, free: 148 * g)
        down = 4_200_000; up = 310_000
        servers = [Server(id: 1, pids: [1], ports: [5173], name: "my-website", idle: false), Server(id: 2, pids: [2], ports: [8787], name: "api", idle: true)]
        emulators = [Emulator(id: "a", name: "iOS · iPhone 16", pid: nil), Emulator(id: "b", name: "Android · Pixel_8", pid: 1)]
        before = Reading(disk: 139 * g, ram: 13 * g); after = Reading(disk: 148 * g, ram: 11 * g)
        helperInstalled = true; fanMode = .oto; gpu = 0
    }
}

// MARK: - Interface

struct Gauge: View {
    let title: String, value: Double, text: String
    var neutral = false     // a high value is not bad (fans)
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            ProgressView(value: min(max(value, 0), 1)).tint(neutral ? .accentColor : value > 0.9 ? .red : value > 0.75 ? .orange : .accentColor)
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ContentView: View {
    var pinned = false
    var onPin: () -> Void = {}
    @ObservedObject var model = Model.shared
    @State private var confirm = false
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            gauges
            HStack {
                Label(speed(model.down), systemImage: "arrow.down").help(L("Download", "İndirme"))
                Spacer()
                Label(speed(model.up), systemImage: "arrow.up").help(L("Upload", "Yükleme"))
            }.monospacedDigit().padding(.horizontal, 8)
            fanRow
            cleanSection
            openSection
            footer
        }
        .padding(14).frame(width: 360)
        .task { await model.live() }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); model.netTick() } }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); await model.live() } }
    }

    var gauges: some View {
        let s = model.s, disk = model.d
        let used = disk.total > 1 ? 1 - Double(disk.free) / Double(disk.total) : 0
        return HStack(spacing: 6) {
            Gauge(title: s.throttled ? L("Slowed", "Yavaşladı") : L("Heat", "Isı"), value: s.cpu / 100,
                  text: s.cpu > 0 ? "\(Int(s.cpu))°" : "–")
            if !s.fans.isEmpty {
                Gauge(title: "Fan", value: Double(s.fanPercent) / 100, text: pct(s.fanPercent), neutral: true)
            }
            Gauge(title: "RAM", value: Double(model.m.percent) / 100, text: pct(model.m.percent))
            Gauge(title: L("Free disk", "Boş disk"), value: used, text: disk.total > 1 ? gb(disk.free) : "–")
        }
    }

    @ViewBuilder var fanRow: some View {
        if !model.s.fans.isEmpty {
            if model.helperInstalled {
                Picker("Fan", selection: Binding(get: { model.fanMode }, set: { model.setFan($0) })) {
                    ForEach(FanMode.allCases) { Text("Fan: " + $0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
            } else {
                Button(L("Set up fan control…", "Fan kontrolünü kur…")) { Task { await model.installHelper() } }
            }
        }
        if !model.note.isEmpty { caption(model.note, .orange) }
    }

    @ViewBuilder var cleanSection: some View {
        if let p = model.progress {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: p)
                caption(model.step, .secondary)
            }.frame(minHeight: 32)
        } else {
            Button { Task { await model.cleanUp() } } label: {
                Text(L("Clean up", "Temizle")).bold().frame(maxWidth: .infinity).padding(.vertical, 3)
            }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        if let a = model.before, let b = model.after {
            Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 3) {
                GridRow { Text(""); Text(L("Before", "Önce")); Text(L("After", "Sonra")) }.foregroundStyle(.secondary)
                GridRow { Text(L("Free disk", "Boş disk")).gridColumnAlignment(.leading); Text(gb(a.disk)); Text(gb(b.disk)).bold() }
                GridRow { Text(L("Used RAM", "Dolu RAM")); Text(gb(a.ram)); Text(gb(b.ram)).bold() }
            }.monospacedDigit().font(.callout).frame(maxWidth: .infinity)
        }
        if let w = model.waiting { caption(w, .secondary) }
        if !model.slowTargets.isEmpty {
            if confirm {
                HStack {
                    caption(L("The next builds will be slower once.", "Sonraki derlemeler bir kez yavaş olur."), .orange)
                    Spacer()
                    Button(L("Cancel", "Vazgeç")) { confirm = false }
                    Button(L("Delete", "Sil")) { confirm = false; Task { await model.cleanUp(slow: true) } }.tint(.red)
                }.controlSize(.small)
            } else {
                Button(L("Disk is low: delete build caches too…", "Disk az: derleme önbelleklerini de sil…")) { confirm = true }.controlSize(.small)
            }
        }
    }

    @ViewBuilder var openSection: some View {
        if !model.servers.isEmpty {
            Divider()
            Text(L("Local servers", "Açık localhost'lar")).font(.headline)
            // A long list scrolls so the panel stays on screen
            if model.servers.count > 8 { ScrollView { serverRows }.defaultScrollAnchor(.top).frame(height: 8 * 26) } else { serverRows }
        }
        if !model.emulators.isEmpty {
            Divider()
            Text(L("Emulators", "Emülatörler")).font(.headline)
            ForEach(model.emulators) { e in
                row(e.name, "", action: { model.stop(e) })
            }
        }
        Divider()
        DisclosureGroup(L("Apps using the most memory", "En çok bellek yiyenler"), isExpanded: $model.showApps) {
            VStack(spacing: 4) {
                ForEach(model.apps) { a in
                    row(a.name, gb(a.bytes), action: { NSRunningApplication(processIdentifier: a.id)?.terminate() })
                }
            }.padding(.top, 4)
        }
        .onChange(of: model.showApps) { Task { await model.live() } }
    }

    var serverRows: some View {
        VStack(spacing: 4) {
            ForEach(model.servers) { s in
                row(":\(s.ports[0])  \(s.name)", s.idle ? L("idle", "boşta") : L("in use", "kullanımda"), action: { model.stop(s) })
            }
        }
    }

    func row(_ name: String, _ detail: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            Button(L("Close", "Kapat"), action: action).controlSize(.small)
        }.frame(height: 22)
    }

    var footer: some View {
        HStack {
            Menu {
                Toggle(L("Clean automatically once a day", "Günde bir kendiliğinden temizle"), isOn: $model.autoClean)
                Toggle(L("Open at login", "Mac açılınca başlat"),
                       isOn: Binding(get: { atLogin }, set: { _ = setLogin($0); atLogin = SMAppService.mainApp.status == .enabled }))
                if model.helperInstalled, let g = model.gpu {
                    Toggle(L("Integrated graphics only (cooler)", "Sadece entegre ekran kartı (serin)"),
                           isOn: Binding(get: { g == 0 }, set: { v in Task { await model.setGPU(integrated: v) } }))
                }
                Button(pinned ? L("Stop keeping on top", "Üstte tutmayı bırak") : L("Keep on top", "Hep üstte tut")) { onPin() }
            } label: { Image(systemName: "gearshape") }.menuStyle(.borderlessButton).fixedSize()
            Spacer()
            Button(L("Quit HızlıMac", "Çık")) { NSApp.terminate(nil) }.controlSize(.small)
        }
    }

    func caption(_ t: String, _ c: Color) -> some View { Text(t).font(.caption).foregroundStyle(c).fixedSize(horizontal: false, vertical: true) }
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
        // Fans go back to automatic when the Mac or its screen goes to sleep
        let center = NSWorkspace.shared.notificationCenter
        for (name, wait) in [(NSWorkspace.willSleepNotification, true), (NSWorkspace.screensDidSleepNotification, false)] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Model.shared.goingToSleep(wait: wait) } }
        }
        Model.shared.onFanChange = { [weak self] in self?.refresh() }
        Task { await Model.shared.live() }          // have the values ready before the panel opens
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
            let m = memory(), d = disk(), s = sensors()
            print("RAM \(gb(m.used)) / \(gb(m.total)), swap \(gb(m.swap)), disk \(gb(d.free))")
            topApps().forEach { print("  \($0.name): \(gb($0.bytes))") }
            print("CPU \(Int(s.cpu))°, limit \(s.speedLimit.map(String.init) ?? "n/a"), fans", s.fans.map { "\(Int($0.rpm))/\(Int($0.max))" })
            let b = daemons(); print("build daemons: \(b.count), \(gb(b.reduce(0) { $0 + footprint($1.pid) }))")
            findServers().forEach { print("server :\($0.ports[0]) \($0.name) \($0.idle ? "idle" : "in use")") }
            findEmulators().forEach { print("emulator \($0.name)") }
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
        let ps = """
          501  1:02.50 /usr/bin/java -Xmx3g -cp x org.gradle.launcher.daemon.bootstrap.GradleDaemon 8.14.3
          502 01:00:01 /jdk/bin/java org.jetbrains.kotlin.daemon.KotlinCompileDaemon --daemon
          503  0:01.00 grep org.gradle.launcher.daemon.bootstrap.GradleDaemon
          504  0:09.00 /jdk/bin/java -jar server.jar
        """
        let found = parseDaemons(ps)
        check("only Gradle and Kotlin daemons match", found.map(\.pid) == [501, 502])
        check("processor time is parsed", found.map(\.cpu) == [62.5, 3601] && cpuSeconds("2-00:00:01") == 172801)
        let lsof = """
        p10
        cnode
        n*:5173
        TST=LISTEN
        n127.0.0.1:5173->127.0.0.1:60000
        TST=ESTABLISHED
        p20
        cnode
        n127.0.0.1:8787
        TST=LISTEN
        p21
        cworkerd
        n127.0.0.1:9000
        TST=LISTEN
        n127.0.0.1:9000->127.0.0.1:61000
        TST=ESTABLISHED
        p20
        n127.0.0.1:61000->127.0.0.1:9000
        TST=ESTABLISHED
        p30
        cControlCe
        n*:7000
        TST=LISTEN
        """
        let sv = parseServers(lsof, parents: [21: 20])
        check("only development servers are listed, children merged", sv.map(\.id) == [10, 20] && sv.last?.ports == [8787, 9000])
        check("a server talking only to itself is idle", sv.map(\.idle) == [false, true])
        let m = memory()
        check("memory reading is plausible", m.used > 0 && m.used < m.total)
        return ok
    }

    /// Renders the panel to a PNG. Option: --demo.
    @MainActor static func snapshot(_ out: String) {
        let a = CommandLine.arguments, demo = a.contains("--demo")
        if demo { Model.shared.loadDemo() }
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let v = NSHostingView(rootView: ContentView()
            .background(Color(nsColor: .windowBackgroundColor)).environment(\.controlActiveState, .key))
        let w = NSWindow(contentRect: NSRect(origin: .init(x: -5000, y: 0), size: v.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = v; w.orderBack(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + (demo ? 2 : 8)) {
            w.setContentSize(v.fittingSize); v.layoutSubtreeIfNeeded()
            let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out)); exit(0)
        }
        app.run()
    }
}
