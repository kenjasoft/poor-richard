import Foundation
import Testing
@testable import PoorRichardContent

@Suite struct ChessTests {
    func count(_ position: ChessPosition, _ depth: Int) -> Int {
        let moves = position.legalMoves
        guard depth > 1 else { return moves.count }
        return moves.reduce(0) { sum, move in
            var next = position
            next.move(move)
            return sum + count(next, depth - 1)
        }
    }

    // Known numbers of the chess programming community. They cover castling, en passant, promotion, and pins.
    @Test(arguments: [
        ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", 3, 8_902),
        ("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", 2, 2_039),
        ("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 3, 2_812),
        ("r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", 3, 9_467),
        ("rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", 2, 1_486),
    ])
    func theNumberOfPositionsIsCorrect(fen: String, depth: Int, expected: Int) throws {
        let position = try #require(ChessPosition(fen: fen))
        #expect(position.fen == fen)
        #expect(count(position, depth) == expected)
    }

    @Test func notation() throws {
        var position = ChessPosition.start
        for text in ["e4", "e5", "Bc4", "Nc6", "Qh5", "Nf6"] { position.move(try #require(position.move(notation: text))) }
        #expect(position.notation(ChessMove("h5f7")!) == "Qxf7#")
        #expect(position.move(notation: "Ke3") == nil)
        position.move(ChessMove("h5f7")!)
        #expect(position.isCheckmate)
        let twins = try #require(ChessPosition(fen: "4k3/8/8/8/8/8/4K3/R6R w - - 0 1"))
        #expect(twins.notation(ChessMove("a1d1")!) == "Rad1")
        #expect(twins.move(notation: "Rhd1") == ChessMove("h1d1"))
    }

    @Test func aDamagedPositionIsNotAccepted() {
        for fen in ["", "8/8/8/8/8/8/8/8 w - - 0 1", "rnbqkbnr/ppppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "x7/8/8/8/8/8/8/K6k w - - 0 1"] { #expect(ChessPosition(fen: fen) == nil) }
        #expect(!ChessPuzzle(fen: ChessPosition.start.fen, solution: ["e2e5"]).isValid)
        #expect(!ChessPuzzle(fen: ChessPosition.start.fen, solution: ["e2e4", "e7e5"]).isValid) // The last move must belong to the user.
    }
}
