import Foundation
import PoorRichardCore
import Synchronization

/// Applies the network restrictions. A protocol, so tests of the daemon do not change the network.
@MainActor protocol NetworkLimiting {
    /// Call this each second. It returns immediately, and the work happens in the background.
    func update(_ plan: NetworkPlan)
    /// Removes everything. It returns after the end of the work.
    func revert()
}

/// The commands and files that the limiter needs. A protocol, so tests do not need root.
protocol NetworkTools: Sendable {
    @discardableResult func run(_ tool: String, _ arguments: [String], input: String?) -> (status: Int32, output: String)
    /// All addresses of a host. Empty if there is no answer.
    func addresses(of host: String) -> [String]
    var hosts: String? { get }
    func write(hosts: String) throws
    /// The token of `pfctl -E`. It must survive a crash, because only its owner can release `pf`.
    var token: String? { get }
    func write(token: String?)
}

/// Uses the packet filter of macOS (`pf`) with its own anchor, two dummynet pipes, and the hosts file.
///
/// - The speed and the delay are properties of the pipes.
/// - The block list uses the hosts file, because one address can belong to many sites. YouTube and Google share addresses, for example.
/// - The allow list uses the addresses of the allowed hosts. The system resolver gives the same addresses to the browser and to this process.
/// - Each list also cuts connections that are older than the list. Without this, an open page continues to work.
/// - The block list cuts the connections again later, because an open Firefox still knows the old addresses and connects with them again.
nonisolated final class NetworkLimiter: NetworkLimiting, Sendable {
    static let anchor = "com.apple/250.PoorRichard"
    static let pipes = (in: "4201", out: "4202")
    /// Another program can remove the rules, and the addresses of the allowed hosts change.
    private static let checkInterval = 15.0
    /// Seconds after a new block list. Firefox keeps an address for 1 minute, or for up to 5 minutes with secure DNS.
    /// After that time, it uses the old address one more time and asks for the new one. So each time needs two cuts.
    /// The last cut is for a site that nobody opened in these minutes: Firefox forgets an old address completely after 15 minutes.
    static let laterCuts = [75.0, 90, 315, 330, 915]

    private struct Work {
        var applied: NetworkPlan?
        var rules = ""
        /// The addresses for the current allow list. Old ones stay, because a browser can keep them for some time.
        var addresses: Set<String> = []
        /// The addresses of the DNS servers of Firefox, from before the change of the hosts file.
        var resolvers: Set<String> = []
        /// The times of the next cuts.
        var cuts: [Double] = []
    }

    private let tools: any NetworkTools
    private let uptime: @Sendable () -> Double
    private let queue = DispatchQueue(label: "com.kenjasoft.poorrichard.network", qos: .userInitiated)
    private let work = Mutex(Work())
    /// The newest plan of the daemon. Work for an older plan stops early.
    private let wanted = Mutex<NetworkPlan?>(nil)
    /// The last request, its time, and if it is finished.
    @MainActor private var last: (plan: NetworkPlan, time: Double)?
    @MainActor private var isBusy = false

    init(tools: any NetworkTools, uptime: @escaping @Sendable () -> Double) {
        self.tools = tools
        self.uptime = uptime
    }

    @MainActor func update(_ plan: NetworkPlan) {
        wanted.withLock { $0 = plan }
        guard !isBusy else { return } // The next second tries again.
        if let last, last.plan == plan, plan.isEmpty || uptime() - last.time < Self.checkInterval { return }
        last = (plan, uptime())
        isBusy = true
        queue.async { [self] in
            apply(plan)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.isBusy = false } }
        }
    }

    @MainActor func revert() {
        wanted.withLock { $0 = NetworkPlan() }
        queue.sync { apply(NetworkPlan()) }
        last = nil
    }

    /// Runs on the queue. The first call always does the full work, because a crash can leave old rules.
    func apply(_ plan: NetworkPlan) {
        work.withLock { work in
            let isNew = work.applied != plan
            if plan.isEmpty {
                if isNew { removeAll() }
                work = Work(applied: plan)
                return
            }
            if work.applied?.allowedHosts != plan.allowedHosts { work.addresses = [] }
            if !plan.isDisconnected { // Without a network, there are no answers, and each name would need a long time.
                let needsResolvers = !plan.blockedHosts.isEmpty && work.resolvers.isEmpty && isNew
                guard let allowed = addresses(of: plan.allowedHosts ?? [], for: plan), let resolvers = addresses(of: needsResolvers ? Sites.firefoxDNS : [], for: plan) else { return }
                work.addresses.formUnion(allowed)
                work.resolvers.formUnion(resolvers)
            }
            let rules = Self.rules(plan, addresses: work.addresses.sorted(), resolvers: work.resolvers.sorted())
            let wasRemoved = !isNew && !isActive(plan)
            if wasRemoved { daemonLog.notice("the network rules were not there anymore") }
            if isNew || wasRemoved {
                enable()
                configurePipes(plan)
            }
            if isNew || wasRemoved || rules != work.rules { load(rules) }
            let old = work.applied ?? NetworkPlan()
            if old.blockedHosts != plan.blockedHosts || old.allowedHosts != plan.allowedHosts || old.isDisconnected != plan.isDisconnected {
                cutConnections()
            }
            updateHosts(plan.blockedHosts)
            if old.blockedHosts != plan.blockedHosts { work.cuts = plan.blockedHosts.isEmpty ? [] : Self.laterCuts.map { uptime() + $0 } }
            if let next = work.cuts.first, uptime() >= next {
                work.cuts.removeFirst()
                cutConnections()
            }
            if isNew {
                daemonLog.notice("network: speed \(plan.speed ?? 0) Mbps, delay \(plan.delay ?? 0) ms, blocked \(plan.blockedHosts.count), allowed \(plan.allowedHosts?.count ?? -1), disconnected \(plan.isDisconnected)")
            }
            work.applied = plan
            work.rules = rules
        }
    }

    /// Asks for all names at the same time. Nil if the daemon wants another plan before the last answer.
    private func addresses(of hosts: [String], for plan: NetworkPlan) -> Set<String>? {
        guard !hosts.isEmpty else { return [] }
        let isOld: @Sendable () -> Bool = { [self] in wanted.withLock { $0 != nil && $0 != plan } }
        let found = FoundAddresses(), end = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { [tools] in
            DispatchQueue.concurrentPerform(iterations: hosts.count) { i in
                if !isOld() { found.add(tools.addresses(of: hosts[i])) }
            }
            end.signal()
        }
        while end.wait(timeout: .now() + 0.1) == .timedOut { if isOld() { return nil } } // The last answers then come later, and nobody needs them.
        return isOld() ? nil : found.all
    }

    // MARK: Rules

    static func rules(_ plan: NetworkPlan, addresses: [String], resolvers: [String] = []) -> String {
        var lines: [String] = []
        if plan.allowedHosts != nil { lines.append("table <allowed> persist" + (addresses.isEmpty ? "" : " { \(addresses.joined(separator: " ")) }")) }
        let hasBlockList = !plan.isDisconnected && plan.allowedHosts == nil && !plan.blockedHosts.isEmpty
        if hasBlockList, !resolvers.isEmpty { lines.append("table <resolvers> persist { \(resolvers.joined(separator: " ")) }") }
        if plan.speed != nil || plan.delay != nil {
            lines += ["no dummynet quick on lo0 all", "dummynet in quick all pipe \(pipes.in)", "dummynet out quick all pipe \(pipes.out)"]
        }
        if plan.isDisconnected || plan.allowedHosts != nil {
            // The Mac must keep its address in the local network, so the connection works immediately after wake time.
            lines += ["pass quick on lo0 all", "pass quick proto udp from any to any port { 67 68 546 547 }", "pass quick inet6 proto icmp6 all"]
            if !plan.isDisconnected {
                lines += [
                    "pass out quick proto { tcp udp } from any to any port 53", "pass out quick proto udp from any to any port 123", // Names and the clock.
                    "pass out quick proto tcp from any to <allowed> flags S/SA keep state", "pass out quick proto udp from any to <allowed> keep state",
                ]
            }
            lines.append("block return quick all")
        } else if hasBlockList {
            lines.append("pass quick on lo0 all")
            if !resolvers.isEmpty { lines.append("block return out quick proto tcp from any to <resolvers> port 443") }
            lines += [
                // A QUIC connection survives a change of the hosts file. Without QUIC, a browser makes a new TCP connection.
                "block return out quick proto udp from any to any port 443",
                // Only the first packet of a new connection makes a state. A connection that is older than these rules has no state, so it ends.
                "pass out quick proto tcp from any to any port { 80 443 } flags S/SA keep state",
                "block return out quick proto tcp from any to any port { 80 443 }",
            ]
        }
        return lines.map { $0 + "\n" }.joined()
    }

    private func isActive(_ plan: NetworkPlan) -> Bool {
        guard run("pfctl", "-s", "info").contains("Status: Enabled") else { return false }
        let hasPipes = plan.speed == nil && plan.delay == nil || run("pfctl", "-a", Self.anchor, "-s", "dummynet").contains("pipe \(Self.pipes.out)")
        let hasFilter = !plan.isDisconnected && plan.allowedHosts == nil && plan.blockedHosts.isEmpty || run("pfctl", "-a", Self.anchor, "-s", "rules").contains("block return")
        return hasPipes && hasFilter
    }

    /// Each `pfctl -E` adds one user of `pf`. The last one that releases its token switches `pf` off.
    private func enable() {
        if tools.token == nil || !run("pfctl", "-s", "info").contains("Status: Enabled") {
            let output = run("pfctl", "-E")
            let token = output.split(separator: "\n").first { $0.hasPrefix("Token") }?.split(separator: ":").last?.trimmingCharacters(in: .whitespaces)
            if token == nil { daemonLog.error("pf did not start: \(output, privacy: .public)") }
            tools.write(token: token)
        }
        // macOS normally loads its main rules at the start of the Mac. Without them, the anchor has no effect.
        if !run("pfctl", "-s", "dummynet").contains("com.apple/*") || !run("pfctl", "-s", "rules").contains("com.apple/*") {
            daemonLog.notice("the main rules of pf are loaded again")
            run("pfctl", "-q", "-f", "/etc/pf.conf")
        }
    }

    private func configurePipes(_ plan: NetworkPlan) {
        guard plan.speed != nil || plan.delay != nil else { return removePipes() }
        for pipe in [Self.pipes.in, Self.pipes.out] {
            // Bandwidth 0 is no limit.
            run("dnctl", "-q", "pipe", pipe, "config", "bw", "\(plan.speed ?? 0)Mbit/s", "delay", "\((plan.delay ?? 0) / 2)ms")
        }
    }

    private func removePipes() { for pipe in [Self.pipes.in, Self.pipes.out] { run("dnctl", "-q", "pipe", "delete", pipe) } }

    private func load(_ rules: String) {
        let result = tools.run("/sbin/pfctl", ["-q", "-a", Self.anchor, "-f", "-"], input: rules)
        if result.status != 0 { daemonLog.error("the network rules did not load: \(result.output, privacy: .public)") }
    }

    private func cutConnections() {
        run("pfctl", "-q", "-k", "0.0.0.0/0", "-k", "0.0.0.0/0")
        run("pfctl", "-q", "-k", "::/0", "-k", "::/0")
    }

    private func removeAll() {
        for part in ["rules", "dummynet", "Tables"] { run("pfctl", "-q", "-a", Self.anchor, "-F", part) }
        removePipes()
        if let token = tools.token {
            run("pfctl", "-q", "-X", token)
            tools.write(token: nil)
        }
        updateHosts([])
        daemonLog.notice("network: no restrictions")
    }

    @discardableResult private func run(_ tool: String, _ arguments: String...) -> String {
        tools.run(tool == "dnctl" ? "/usr/sbin/dnctl" : "/sbin/pfctl", arguments, input: nil).output
    }

    // MARK: Hosts file

    private static let mark = " # Poor Richard"

    /// Each line has the mark, so the removal never touches a line of the user.
    static func hosts(_ text: String, blocked: [String]) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasSuffix(mark) }
        guard !blocked.isEmpty else { return lines.joined(separator: "\n") }
        if lines.last?.isEmpty == true { lines.removeLast() }
        let new = blocked.flatMap { ["0.0.0.0 \($0)\(mark)", ":: \($0)\(mark)"] }
        return (lines.map(String.init) + new).joined(separator: "\n") + "\n"
    }

    private func updateHosts(_ blocked: [String]) {
        guard let old = tools.hosts else { return daemonLog.error("the hosts file cannot be read") }
        let new = Self.hosts(old, blocked: blocked)
        guard new != old else { return }
        do { try tools.write(hosts: new) } catch { return daemonLog.error("the hosts file did not change: \(error)") }
        tools.run("/usr/bin/dscacheutil", ["-flushcache"], input: nil)
        tools.run("/usr/bin/killall", ["-HUP", "mDNSResponder"], input: nil)
    }
}

/// The addresses that some threads find together.
private final class FoundAddresses: Sendable {
    private let addresses = Mutex<Set<String>>([])
    var all: Set<String> { addresses.withLock { $0 } }
    func add(_ new: [String]) { addresses.withLock { $0.formUnion(new) } }
}

/// The real tools. They need root.
struct RootNetworkTools: NetworkTools {
    private static let hostsFile = URL(filePath: "/private/etc/hosts")
    /// The folder of the state.
    let folder: URL
    private var tokenFile: URL { folder.appending(path: "pf-token") }

    func run(_ tool: String, _ arguments: [String], input: String?) -> (status: Int32, output: String) {
        let process = Process(), output = Pipe(), source = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output // `pfctl` writes the token there.
        process.standardInput = input == nil ? FileHandle.nullDevice : source
        do { try process.run() } catch { return (-1, "\(error)") }
        if let input {
            try? source.fileHandleForWriting.write(contentsOf: Data(input.utf8)) // The rules are small, so the pipe has space for them.
            try? source.fileHandleForWriting.close()
        }
        let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func addresses(of host: String) -> [String] {
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(host, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        return sequence(first: list, next: { $0?.pointee.ai_next }).compactMap { entry in
            guard let entry else { return nil }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            let address = String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return ["0.0.0.0", "::"].contains(address) ? nil : address // The host is also in the block list.
        }
    }

    var hosts: String? { try? String(contentsOf: Self.hostsFile, encoding: .utf8) }

    func write(hosts: String) throws {
        try Data(hosts.utf8).write(to: Self.hostsFile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o644, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: Self.hostsFile.path)
    }

    var token: String? { try? String(contentsOf: tokenFile, encoding: .utf8) }

    func write(token: String?) {
        if let token { try? Data(token.utf8).write(to: tokenFile, options: .atomic) } else { try? FileManager.default.removeItem(at: tokenFile) }
    }
}
