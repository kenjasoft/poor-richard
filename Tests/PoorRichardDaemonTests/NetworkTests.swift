import Foundation
import Synchronization
import Testing
@testable import PoorRichardCore
@testable import PoorRichardDaemon

/// A Mac whose packet filter is only a list of commands.
private final class FakeTools: NetworkTools, @unchecked Sendable {
    var log: [String] = []
    var rules = ""
    var isEnabled = false
    var hasMainRules = true
    var hosts: String? = "127.0.0.1\tlocalhost\n# my line\n"
    var token: String?
    var answers = ["example.com": ["1.2.3.4"], "www.example.com": ["1.2.3.4", "2606::1"]]

    func run(_ tool: String, _ arguments: [String], input: String?) -> (status: Int32, output: String) {
        let command = arguments.joined(separator: " ")
        switch command {
        case "-s info": return (0, "Status: \(isEnabled ? "Enabled" : "Disabled") for 0 days")
        case "-s rules", "-s dummynet": return (0, hasMainRules ? "anchor \"com.apple/*\" all" : "")
        case "-a \(NetworkLimiter.anchor) -s rules", "-a \(NetworkLimiter.anchor) -s dummynet": return (0, rules)
        case "-E":
            isEnabled = true
            log.append(command)
            return (0, "pf enabled\nToken : 4711\n")
        default: break
        }
        if let input { rules = input }
        if command.contains("-F") { rules = "" }
        if command == "-q -X 4711" { isEnabled = false }
        if command == "-q -f /etc/pf.conf" { hasMainRules = true }
        log.append(URL(filePath: tool).lastPathComponent + " " + command)
        return (0, "")
    }

    /// The names that the limiter looked up.
    let lookups = Mutex<[String]>([])
    /// Seconds for each answer.
    var answerTime = 0.0

    func addresses(of host: String) -> [String] {
        lookups.withLock { $0.append(host) }
        Thread.sleep(forTimeInterval: answerTime)
        return answers[host] ?? []
    }
    func write(hosts: String) throws { self.hosts = hosts }
    func write(token: String?) { self.token = token }
    func count(_ text: String) -> Int { log.filter { $0.contains(text) }.count }
}

private func plan(_ change: (inout NetworkPlan) -> Void) -> NetworkPlan {
    var plan = NetworkPlan()
    change(&plan)
    return plan
}

@Suite struct NetworkLimiterTests {
    private let tools = FakeTools()
    private var limiter: NetworkLimiter { NetworkLimiter(tools: tools, uptime: { 0 }) }

    @Test func theSpeedAndTheDelay() {
        let limiter = limiter
        limiter.apply(plan { $0.speed = 2; $0.delay = 300 })
        #expect(tools.count("pipe 4201 config bw 2Mbit/s delay 150ms") == 1)
        #expect(tools.count("pipe 4202 config bw 2Mbit/s delay 150ms") == 1)
        #expect(tools.rules.contains("dummynet out quick all pipe 4202"))
        #expect(!tools.rules.contains("block"))
        #expect(tools.token == "4711")
        #expect(tools.count("-k") == 0) // Open connections continue.
        limiter.apply(plan { $0.speed = 1; $0.delay = 300 })
        #expect(tools.count("bw 1Mbit/s") == 2)
        #expect(tools.count("-E") == 1)
        limiter.apply(NetworkPlan())
        #expect(tools.rules == "")
        #expect(!tools.isEnabled)
        #expect(tools.token == nil)
        #expect(tools.count("dnctl -q pipe delete") == 2)
    }

    @Test func nothingHappensWithoutAChange() {
        let limiter = limiter, plan = plan { $0.speed = 2; $0.blockedHosts = ["example.com"] }
        limiter.apply(plan)
        let count = tools.log.count
        limiter.apply(plan)
        #expect(tools.log.count == count)
    }

    @Test func theBlockListUsesTheHostsFile() {
        let limiter = limiter, old = tools.hosts
        limiter.apply(plan { $0.blockedHosts = ["example.com"] })
        #expect(tools.hosts == old! + "0.0.0.0 example.com # Poor Richard\n:: example.com # Poor Richard\n")
        #expect(tools.count("mDNSResponder") == 1)
        #expect(tools.count("-k") == 2)
        limiter.apply(plan { $0.blockedHosts = ["other.com"] })
        #expect(tools.hosts == old! + "0.0.0.0 other.com # Poor Richard\n:: other.com # Poor Richard\n")
        limiter.apply(NetworkPlan())
        #expect(tools.hosts == old)
    }

    /// An open Firefox connects again with an old address, so one cut is not sufficient.
    @Test func theBlockListCutsConnectionsAgain() {
        let clock = Mutex(100.0), tools = tools
        let limiter = NetworkLimiter(tools: tools, uptime: { clock.withLock { $0 } })
        func cuts(at time: Double, _ plan: NetworkPlan) -> Int { // Two commands for each cut: IPv4 and IPv6.
            clock.withLock { $0 = time }
            limiter.apply(plan)
            return tools.count("-k") / 2
        }
        let list = plan { $0.blockedHosts = ["example.com"] }, slowList = plan { $0.blockedHosts = ["example.com"]; $0.speed = 1 }
        #expect([100, 160, 175, 190, 205, 400, 415, 430, 445, 1000, 1015, 2000].map { cuts(at: $0, list) } == [1, 1, 2, 3, 3, 3, 4, 5, 5, 5, 6, 6])
        #expect(cuts(at: 2015, slowList) == 6) // Another restriction does not cut anything.
        #expect(cuts(at: 2100, slowList) == 6)
        #expect(cuts(at: 2115, plan { $0.blockedHosts = ["other.com"] }) == 7)
        #expect(cuts(at: 2130, NetworkPlan()) == 7)
        #expect(cuts(at: 2190, plan { $0.speed = 1 }) == 7) // The end of the list also ends the later cuts.
    }

    @Test func theBlockListStopsTheDNSServersOfFirefox() {
        tools.answers["mozilla.cloudflare-dns.com"] = ["162.159.61.4"]
        let limiter = limiter
        limiter.apply(plan { $0.blockedHosts = ["example.com"] })
        #expect(tools.rules.contains("table <resolvers> persist { 162.159.61.4 }"))
        tools.answers["mozilla.cloudflare-dns.com"] = [] // The hosts file has effect now.
        limiter.apply(plan { $0.blockedHosts = ["example.com"]; $0.speed = 2 })
        #expect(tools.rules.contains("to <resolvers> port 443"))
        limiter.apply(plan { $0.speed = 2 })
        #expect(!tools.rules.contains("resolvers"))
    }

    @Test func theLinesOfTheUserStay() {
        for text in ["", "a\n", "a", "a\n\n", "a\n\nb", "# Poor Richard is an app\n"] {
            let blocked = NetworkLimiter.hosts(text, blocked: ["x.com"])
            #expect(blocked.hasSuffix(":: x.com # Poor Richard\n"))
            #expect(NetworkLimiter.hosts(blocked, blocked: ["x.com"]) == blocked)
            let back = NetworkLimiter.hosts(blocked, blocked: [])
            #expect(back == text || back == text + "\n") // The last line gets an end if it had none.
        }
    }

    @Test func theAllowListFollowsTheAddresses() {
        let limiter = limiter, plan = plan { $0.allowedHosts = ["example.com", "www.example.com", "unknown.com"] }
        limiter.apply(plan)
        #expect(tools.rules.contains("table <allowed> persist { 1.2.3.4 2606::1 }"))
        let cuts = tools.count("-k")
        tools.answers["example.com"] = ["5.6.7.8"]
        limiter.apply(plan)
        #expect(tools.rules.contains("{ 1.2.3.4 2606::1 5.6.7.8 }")) // A browser can still have the old address.
        #expect(tools.count("-k") == cuts) // A new address does not end open connections.
        limiter.apply(PoorRichardDaemonTests.plan { $0.allowedHosts = [] })
        #expect(tools.rules.contains("table <allowed> persist\n"))
    }

    /// Without a network, each name would wait for an answer that never comes.
    @Test func aDisconnectedMacLooksUpNoNames() {
        limiter.apply(plan { $0.isDisconnected = true; $0.allowedHosts = ["example.com"]; $0.blockedHosts = ["other.com"] })
        #expect(tools.rules.contains("block return quick all"))
        #expect(tools.lookups.withLock { $0 } == [])
    }

    /// Slow DNS servers must not delay the end of the limits.
    @MainActor @Test func slowAnswersDoNotDelayTheEnd() async throws {
        let limiter = limiter, hosts = (1...100).map { "\($0).com" }
        tools.answerTime = 1
        limiter.update(plan { $0.allowedHosts = hosts })
        try await Task.sleep(for: .milliseconds(100))
        #expect(ContinuousClock().measure { limiter.revert() } < .milliseconds(900))
        #expect(tools.rules == "" && !tools.isEnabled)

        limiter.update(plan { $0.allowedHosts = hosts })
        try await Task.sleep(for: .milliseconds(100))
        for _ in 0..<8 { // The daemon calls this each second.
            limiter.update(NetworkPlan())
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(tools.rules == "" && !tools.isEnabled)
        #expect(tools.lookups.withLock { $0.count } < 100)
    }

    @Test func rulesThatAnotherProgramRemovedComeBack() {
        let limiter = limiter, plan = plan { $0.speed = 2; $0.blockedHosts = ["example.com"] }
        limiter.apply(plan)
        let rules = tools.rules
        tools.rules = ""
        tools.hosts = ""
        limiter.apply(plan)
        #expect(tools.rules == rules)
        #expect(tools.hosts!.contains("example.com"))
        tools.isEnabled = false
        tools.hasMainRules = false
        limiter.apply(plan)
        #expect(tools.isEnabled && tools.hasMainRules)
    }

    @Test func aStartAfterACrashRemovesOldRules() {
        limiter.apply(plan { $0.isDisconnected = true; $0.blockedHosts = ["example.com"] })
        #expect(tools.isEnabled)
        limiter.apply(NetworkPlan()) // A new limiter, as after a crash.
        #expect(tools.rules == "" && !tools.isEnabled && !tools.hosts!.contains("example.com"))
        // In the wind-down, the new daemon keeps the old token.
        limiter.apply(plan { $0.isDisconnected = true })
        let starts = tools.count("-E")
        limiter.apply(plan { $0.isDisconnected = true })
        #expect(tools.count("-E") == starts)
    }

    @MainActor @Test func theLimiterChecksTheRulesRegularly() async throws {
        let clock = Mutex(0.0)
        let limiter = NetworkLimiter(tools: tools, uptime: { clock.withLock { $0 } })
        func update(_ plan: NetworkPlan) async throws {
            limiter.update(plan)
            try await Task.sleep(for: .milliseconds(50))
        }
        let active = plan { $0.speed = 2 }
        try await update(active)
        tools.rules = ""
        clock.withLock { $0 = 14 }
        try await update(active)
        #expect(tools.rules == "")
        clock.withLock { $0 = 15 }
        try await update(active)
        #expect(tools.rules != "")
        limiter.revert()
        #expect(tools.rules == "" && !tools.isEnabled)
    }

    /// `pfctl -n` reads the rules but does not load them, so it needs no root.
    @Test func macOSAcceptsAllRules() throws {
        let plans = [
            plan { $0.speed = 2 }, plan { $0.blockedHosts = ["a"] }, plan { $0.allowedHosts = ["a"]; $0.delay = 100 }, plan { $0.isDisconnected = true; $0.speed = 1 },
            plan { $0.allowedHosts = ["a"]; $0.blockedHosts = ["b"] },
        ]
        for plan in plans {
            for addresses in [[], ["1.2.3.4", "2606:4700::1"]] {
                let result = RootNetworkTools(folder: URL(filePath: "/tmp")).run("/sbin/pfctl", ["-n", "-a", NetworkLimiter.anchor, "-f", "-"], input: NetworkLimiter.rules(plan, addresses: addresses, resolvers: addresses))
                #expect(result.status == 0, "\(result.output)")
                #expect(!result.output.contains("syntax error"))
            }
        }
    }
}

@MainActor @Suite struct DaemonNetworkTests {
    @Test func theDaemonLimitsTheNetworkInTheEvening() {
        let bench = Bench()
        #expect(bench.network.plan?.isEmpty == true) // The first update also removes rules from before a crash.
        bench.run(until: nov(1, 20, 45))
        #expect(bench.network.plan?.speed == 2)
        #expect(bench.network.plan?.blockedHosts.contains("www.youtube.com") == true)
        bench.supervisor.isUserAtScreen = false // Another user is at the Mac.
        bench.run(1)
        #expect(bench.network.plan?.isEmpty == true)
        bench.supervisor.isUserAtScreen = true
        bench.run(1)
        #expect(bench.network.plan?.speed == 2)
        bench.core.stop()
        #expect(bench.network.reverts == 1)
        bench.run(until: nov(2, 6, 30))
        #expect(bench.network.plan?.isEmpty == true)
    }

    @Test func anUninstallRemovesTheNetworkRules() {
        let bench = Bench()
        bench.run(until: nov(1, 20, 50)) // Before the first lock time, no request is necessary.
        #expect(bench.network.plan?.isEmpty == false)
        #expect(bench.send(.uninstall).error == nil)
        #expect(bench.network.reverts == 1)
        bench.core.tick()
        #expect(bench.network.plan == nil)
        bench.failUninstall?()
        bench.core.tick()
        #expect(bench.network.plan?.isEmpty == false)
    }
}
