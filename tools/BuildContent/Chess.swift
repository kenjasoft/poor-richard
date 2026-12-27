import Foundation
import PoorRichardContent

struct ToolError: Error, CustomStringConvertible { var description: String; init(_ text: String) { description = text } }

/// Makes each position from the moves of its game, so no position is written by hand.
func buildChess(puzzles path: String?) throws {
    struct Source: Decodable {
        var id: String, title: String, subtitle: String, story: String, article: String?, pgn: String
        /// The move that the user finds. Example: "17b" is move 17 of Black.
        var find: String
        /// The number of moves in the solution, for both sides.
        var plies: Int
    }
    let sources = try JSONDecoder().decode([Source].self, from: Data(contentsOf: URL(filePath: "tools/chess/games.json")))
    let games = try sources.map { source in
        let moves = source.pgn.replacing(/\d+\./, with: " ").split(separator: " ").map(String.init)
        let first = (Int(source.find.dropLast())! - 1) * 2 + (source.find.hasSuffix("b") ? 1 : 0)
        var position = ChessPosition.start, fen = "", solution: [String] = []
        for (i, text) in moves.enumerated() {
            guard let move = position.move(notation: text) else { throw ToolError("\(source.id): the move \(i / 2 + 1) \(text) is not possible") }
            // The PGN shows check and mate. A different result means a wrong move in the text.
            let notation = position.notation(move)
            for sign in ["+", "#", "x"] where notation.contains(sign) != text.contains(sign) { throw ToolError("\(source.id): \(text) is \(notation)") }
            if i == first { fen = position.fen }
            if i >= first, solution.count < source.plies { solution.append(move.description) }
            position.move(move)
        }
        let puzzle = ChessPuzzle(fen: fen, solution: solution)
        guard puzzle.isValid, solution.count == source.plies else { throw ToolError("\(source.id): the solution is not valid") }
        return ContentIndex.Chess.Game(id: source.id, title: source.title, subtitle: source.subtitle, story: source.story, article: source.article, fen: fen, solution: solution)
    }

    let themes = try JSONDecoder().decode([String: ContentIndex.Chess.Theme].self, from: Data(contentsOf: URL(filePath: "tools/chess/themes.json")))
    var puzzles: [ContentIndex.Chess.Puzzle] = []
    if let path {
        var count: [String: Int] = [:]
        // The text of a card explains one theme, so the puzzle must have only one of our themes.
        for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").dropFirst() {
            let row = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard row.count >= 8, let rating = Int(row[3]), let popularity = Int(row[5]), let plays = Int(row[6]) else { continue }
            let own = row[7].split(separator: " ").map(String.init).filter { themes[$0] != nil }
            guard own.count == 1, count[own[0], default: 0] < 22, (800...1500).contains(rating), popularity >= 90, plays >= 1_000 else { continue }
            // The first move belongs to the opponent. The position of the puzzle comes after it.
            let moves = row[2].split(separator: " ").compactMap { ChessMove(String($0)) }
            guard (2...6).contains(moves.count), var position = ChessPosition(fen: row[1]), position.legalMoves.contains(moves[0]) else { continue }
            position.move(moves[0])
            let puzzle = ChessPuzzle(fen: position.fen, solution: moves.dropFirst().map(\.description))
            guard puzzle.isValid else { throw ToolError("puzzle \(row[0]) is not valid") }
            count[own[0], default: 0] += 1
            puzzles.append(.init(id: row[0], theme: own[0], rating: rating, fen: puzzle.fen, solution: puzzle.solution))
        }
        print(count.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    }
    print("\(games.count) games, \(puzzles.count) puzzles")
    try write(ContentIndex.Chess(games: games, puzzles: puzzles, themes: themes), "chess")
}
