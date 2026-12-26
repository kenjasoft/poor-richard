import Foundation

/// Sites that the user can block together.
public enum SiteGroup: String, CaseIterable, Sendable, Codable {
    case video, social, news, shopping

    var sites: [String] {
        switch self {
        case .video: [
            "youtube.com", "youtu.be", "youtube-nocookie.com", "youtubei.googleapis.com", "netflix.com", "twitch.tv", "vimeo.com", "dailymotion.com", "tiktok.com",
            "hulu.com", "disneyplus.com", "primevideo.com", "max.com", "hbomax.com", "peacocktv.com", "paramountplus.com", "tv.apple.com", "crunchyroll.com",
            "bilibili.com", "nicovideo.jp", "abema.tv", "tver.jp", "unext.jp",
        ]
        case .social: [
            "facebook.com", "instagram.com", "threads.com", "threads.net", "x.com", "api.x.com", "twitter.com", "api.twitter.com", "mobile.twitter.com",
            "reddit.com", "old.reddit.com", "linkedin.com", "pinterest.com", "tumblr.com", "snapchat.com", "bsky.app", "mastodon.social", "quora.com", "9gag.com",
        ]
        case .news: [
            "cnn.com", "edition.cnn.com", "bbc.com", "bbc.co.uk", "nytimes.com", "theguardian.com", "washingtonpost.com", "wsj.com", "foxnews.com", "nbcnews.com",
            "reuters.com", "apnews.com", "bloomberg.com", "ft.com", "economist.com", "politico.com", "news.google.com", "news.yahoo.com", "news.ycombinator.com",
            "news.yahoo.co.jp", "nhk.or.jp", "www3.nhk.or.jp", "asahi.com", "yomiuri.co.jp", "mainichi.jp", "nikkei.com", "japantimes.co.jp",
        ]
        case .shopping: [
            "amazon.com", "amazon.co.uk", "amazon.co.jp", "amazon.de", "amazon.ca", "amazon.com.au", "ebay.com", "ebay.co.uk", "etsy.com", "aliexpress.com",
            "temu.com", "shein.com", "walmart.com", "target.com", "bestbuy.com", "ikea.com", "rakuten.co.jp", "item.rakuten.co.jp", "search.rakuten.co.jp",
            "shopping.yahoo.co.jp", "auctions.yahoo.co.jp", "zozo.jp", "mercari.com", "jp.mercari.com",
        ]
        }
    }
}

public enum Sites {
    /// The host of an address that the user typed, without "www.". Nil if it is not a site. Example: "https://www.example.com/news" gives "example.com".
    public static func normalized(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // `encodedHost` also changes international names to ASCII.
        guard !text.isEmpty, let host = URLComponents(string: text.contains("://") ? text : "https://" + text)?.encodedHost?.lowercased() else { return nil }
        let short = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let parts = short.split(separator: ".", omittingEmptySubsequences: false)
        let isValid = parts.count >= 2 && short.count <= 200 && parts.allSatisfy { part in
            (1...63).contains(part.count) && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } && part.first != "-" && part.last != "-"
        }
        return isValid && parts.last!.contains(where: \.isLetter) ? short : nil // Without the last check, an IP address is a site.
    }

    /// iCloud Private Relay does not read the hosts file. Apple tells networks to block these two names, and Safari then connects directly.
    static let privateRelay = ["mask.icloud.com", "mask-h2.icloud.com"]

    /// Firefox with secure DNS reads the hosts file only when it starts. Without its DNS servers, it asks the system, which reads the file each time.
    /// These are all servers in the settings of Firefox. Chrome does not use these names, and it reads the hosts file also with secure DNS.
    public static let firefoxDNS = ["mozilla.cloudflare-dns.com", "firefox.dns.nextdns.io", "doh.xfinity.com", "dns.shaw.ca", "private.canadianshield.cira.ca"]

    static func blockedHosts(groups: Set<SiteGroup>, sites: [String]) -> [String] {
        let all = SiteGroup.allCases.filter(groups.contains).flatMap(\.sites) + sites
        return all.isEmpty ? [] : unique(all.flatMap(names) + privateRelay + firefoxDNS)
    }

    static func allowedHosts(_ sites: [String]) -> [String] { unique(sites.flatMap { names($0) + (related[$0] ?? []) }) }

    /// The hosts file has no wildcards.
    private static func names(_ site: String) -> [String] { [site, "www." + site, "m." + site] }

    /// Without these, the pages of some frequent sites have no style or no pictures.
    private static let related = [
        "wikipedia.org": ["en.wikipedia.org", "upload.wikimedia.org", "meta.wikimedia.org", "login.wikimedia.org"],
        "github.com": ["api.github.com", "github.githubassets.com", "avatars.githubusercontent.com", "raw.githubusercontent.com", "objects.githubusercontent.com"],
        "docs.google.com": ["accounts.google.com", "drive.google.com", "ssl.gstatic.com", "www.gstatic.com", "fonts.gstatic.com", "apis.google.com"],
        "mail.google.com": ["accounts.google.com", "ssl.gstatic.com", "www.gstatic.com", "fonts.gstatic.com", "apis.google.com"],
    ]

    private static func unique(_ hosts: [String]) -> [String] {
        var seen: Set<String> = []
        return hosts.filter { seen.insert($0).inserted }
    }
}

/// The network restrictions for one moment.
public struct NetworkPlan: Equatable, Sendable {
    /// Mbps for each direction. Nil is no limit.
    public var speed: Int?
    /// Milliseconds for both directions together.
    public var delay: Int?
    public var blockedHosts: [String] = []
    /// All other hosts are blocked. Nil is no allow list.
    public var allowedHosts: [String]?
    public var isDisconnected = false

    public init() {}
    public var isEmpty: Bool { self == NetworkPlan() }
}
