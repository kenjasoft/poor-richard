import Foundation
import PoorRichardContent
import PoorRichardCore

/// Public domain objects of the Met that have a Wikipedia article. The article gives the text of the card.
func buildArtworks() async throws {
    struct Answer: Decodable {
        struct Value: Decodable { var value: String }
        struct Row: Decodable { var met: Value, title: Value }
        struct Results: Decodable { var bindings: [Row] }
        var results: Results
    }
    let query = """
        SELECT ?met ?title WHERE { ?item wdt:P3634 ?met . ?article schema:about ?item ; schema:isPartOf <https://en.wikipedia.org/> ; schema:name ?title . }
        """
    let rows = try await loader.json(Answer.self, from: URL("https://query.wikidata.org/sparql", ["query": query, "format": "json"])).results.bindings
    let articles = Dictionary(rows.compactMap { row in Int(row.met.value).map { ($0, row.title.value) } }) { a, _ in a }.sorted { $0.key < $1.key }
    let museum = Museum(loader: loader), wikimedia = Wikimedia(loader: loader)
    // First Wikipedia, because the museum permits few requests. An article without enough text is not good.
    let usable = Set(try await parallel(articles.map(\.value).groups(of: Wikimedia.batch), limit: 2) { titles in
        try await wikimedia.articles(titles).filter { Wikimedia.excerpt($0) != nil }.map(\.title)
    }.flatMap(\.self))
    var seen = Set<String>() // Two objects can have the same article.
    let candidates = articles.filter { usable.contains($0.value) && seen.insert($0.value).inserted }
    print("\(articles.count) objects with an article, \(candidates.count) with enough text")
    let result = try await parallel(candidates, limit: 3) { id, title -> ContentIndex.Artwork? in
        do {
            guard try await museum.object(id).pictureURL != nil else { return nil } // Also nil without the public domain.
            return ContentIndex.Artwork(id: id, article: title)
        } catch ContentError.status(404) { return nil }
    }
    print("\(result.count) in the public domain with a picture")
    try write(result, "artworks")
}

/// Articles from the science lists of Wikipedia's vital articles, level 4.
func buildScience() async throws {
    struct Answer: Decodable {
        struct Slot: Decodable { var content: String }
        struct Revision: Decodable { var slots: [String: Slot] }
        struct Page: Decodable { var revisions: [Revision] }
        struct Query: Decodable { var pages: [Page] }
        var query: Query
    }
    func list(_ page: String) async throws -> String {
        let answer = try await loader.json(Answer.self, from: URL("https://en.wikipedia.org/w/api.php", [
            "action": "query", "format": "json", "formatversion": "2", "prop": "revisions", "rvprop": "content", "rvslots": "main",
            "titles": "Wikipedia:Vital articles/Level 4/\(page)",
        ]))
        return answer.query.pages[0].revisions[0].slots["main"]!.content
    }
    /// The articles in the sections that `isWanted` accepts. A section name is the path of its headings.
    func titles(_ text: String, _ isWanted: (String) -> Bool) -> [String] {
        var path: [String] = [], result: [String] = []
        for line in text.split(separator: "\n") {
            if let heading = line.wholeMatch(of: /(=+)\s*(.+?)\s*=+\s*/) {
                path = Array(path.prefix(heading.1.count - 1))
                while path.count < heading.1.count - 1 { path.append("") }
                path.append(String(heading.2))
            } else if line.hasPrefix("#") || line.hasPrefix("*"), isWanted(path.joined(separator: " > ")) {
                if let link = line.firstMatch(of: /\[\[([^\]\|#:]+)/) { result.append(String(link.1)) }
            }
        }
        return result
    }
    let physical = titles(try await list("Physical sciences")) { !$0.contains(/(?i)measure|unit|astronom|celestial|element|compound|people/) }
    let life = titles(try await list("Biology and health sciences")) { !$0.split(separator: " > ").dropFirst().joined().contains(/(?i)general$|animal|plant|organism|fung|drug|disease|health|medic|taxonom|species|mammal|bird/) }
    print("\(physical.count) physical sciences, \(life.count) life sciences")
    let wikimedia = Wikimedia(loader: loader)
    var seen = Set<String>()
    let unfit: Set = ["Defecation", "Urination", "Excretion", "Cocaine", "Morphine", "Male", "Female"]
    let all = (physical + life).filter { !unfit.contains($0) && seen.insert($0).inserted }
    let good = try await parallel(all.groups(of: Wikimedia.batch), limit: 2) { group -> [String]? in
        let articles = try await wikimedia.articles(group).filter { Wikimedia.excerpt($0) != nil }
        let pictures = try await wikimedia.pictures(articles.compactMap(\.picture))
        return articles.filter { pictures[$0.picture ?? ""] != nil }.map(\.title)
    }.flatMap(\.self)
    print("\(good.count) of \(all.count) with enough text and an allowed picture")
    try write(good, "science")
}

func buildSpace() async throws {
    let subjects = [
        "Mercury planet MESSENGER", "Venus Magellan", "Earth from space", "Earthrise", "Moon crater", "Lunar Reconnaissance Orbiter", "Mars Curiosity", "Mars Perseverance", "Mars Viking",
        "Mars Reconnaissance Orbiter dunes", "Phobos", "Asteroid Vesta Dawn", "Ceres Dawn", "Asteroid Bennu", "Jupiter Juno", "Jupiter Great Red Spot", "Io volcano", "Europa Galileo",
        "Ganymede", "Callisto", "Saturn rings Cassini", "Saturn hexagon", "Titan Cassini", "Enceladus", "Mimas", "Iapetus", "Uranus Voyager", "Neptune Voyager", "Triton", "Pluto New Horizons",
        "Comet", "Sun solar flare", "Solar Dynamics Observatory", "Sunspot", "solar eclipse", "aurora space station", "Spitzer nebula", "Spitzer galaxy", "WISE nebula", "WISE galaxy", "GALEX galaxy",
        "NuSTAR", "Orion nebula", "Andromeda galaxy", "supernova remnant", "star cluster", "black hole artist", "exoplanet artist concept", "TRAPPIST-1", "Kepler planet", "Voyager spacecraft",
        "Pioneer spacecraft", "Apollo 8", "Apollo 11 lunar", "Apollo 12", "Apollo 15 rover", "Apollo 17", "Gemini spacewalk", "Mercury capsule", "Skylab", "Space Shuttle launch", "Hubble servicing",
        "International Space Station", "spacewalk astronaut", "Opportunity rover", "Spirit rover", "Pathfinder Sojourner", "Phoenix lander", "Saturn V", "Artemis", "Hubble telescope deploy", "Buzz Aldrin", "Neil Armstrong", "John Glenn", "Moon footprint", "lunar module", "crescent Earth", "hurricane from space", "city lights at night", "Himalayas astronaut photograph", "glacier", "Saturn", "Jupiter Voyager", "Cassini Saturn moon", "Hyperion", "Dione", "Rhea", "Tethys", "Pandora", "impact crater Mars", "Olympus Mons", "Valles Marineris", "Mars polar cap", "dust devil", "Tycho crater", "Galileo spacecraft", "Milky Way center", "spiral galaxy infrared", "Pluto", "noctilucent clouds", "volcano from space station",
    ]
    let library = SpaceLibrary(loader: loader)
    let groups = try await parallel(subjects, limit: 4) { subject -> [(id: String, title: String, text: String)]? in
        (try? await library.search(subject))?.compactMap { item in SpaceLibrary.text(of: item).map { (item.data[0].nasa_id, item.data[0].title, $0) } }
    }
    var ids = Set<String>(), titles = Set<String>(), starts = Set<String>(), result: [(id: String, title: String, text: String)] = []
    for group in groups { // Not more than 8 for each subject, so the cards are different.
        var count = 0
        for item in group where count < 8 {
            let start = item.text.split(separator: " ").prefix(9).joined(separator: " ")
            guard !item.title.contains(/(?i)animation|processing|install|stereo|schematic|graph|data|spectral|testing|selfie|first stage|instrument|^\S+$|trappist/) || item.id == "PIA21751" else { continue }
            guard ids.insert(item.id).inserted, titles.insert(item.title.lowercased()).inserted, starts.insert(start).inserted else { continue }
            result.append(item)
            count += 1
        }
    }
    // A person reads this list and puts the identifiers of bad cards in `tools/space-rejected.txt`.
    try result.map { "\($0.id)\t\($0.title)\t\($0.text)" }.joined(separator: "\n").write(toFile: ".build/space-review.tsv", atomically: true, encoding: .utf8)
    let rejected = Set(((try? String(contentsOfFile: "tools/space-rejected.txt", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
    let good = result.map(\.id).filter { !rejected.contains($0) }
    print("\(good.count) of \(result.count) items; read .build/space-review.tsv")
    try write(good.sorted(), "space")
}
