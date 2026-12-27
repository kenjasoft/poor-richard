import Foundation

public enum ChessColor: Sendable { case white, black
    public var other: ChessColor { self == .white ? .black : .white }
}

public struct ChessPiece: Hashable, Sendable {
    public enum Kind: Character, CaseIterable, Sendable { case king = "K", queen = "Q", rook = "R", bishop = "B", knight = "N", pawn = "P" }
    public var kind: Kind
    public var color: ChessColor
}

/// One of the 64 squares. File 0 is "a", and rank 0 is "1".
public struct ChessSquare: Hashable, Sendable, CustomStringConvertible {
    public let file: Int, rank: Int

    public init?(file: Int, rank: Int) {
        guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
        self.file = file
        self.rank = rank
    }

    /// Example: "e4".
    public init?(_ name: some StringProtocol) {
        let bytes = Array(name.utf8)
        guard bytes.count == 2 else { return nil }
        self.init(file: Int(bytes[0]) - 97, rank: Int(bytes[1]) - 49)
    }

    var index: Int { rank * 8 + file }
    func moved(_ files: Int, _ ranks: Int) -> ChessSquare? { ChessSquare(file: file + files, rank: rank + ranks) }
    public var description: String { "\(Character(UnicodeScalar(UInt8(97 + file))))\(rank + 1)" }
}

public struct ChessMove: Hashable, Sendable, CustomStringConvertible {
    public var from: ChessSquare, to: ChessSquare
    public var promotion: ChessPiece.Kind?

    public init(_ from: ChessSquare, _ to: ChessSquare, promotion: ChessPiece.Kind? = nil) {
        self.from = from
        self.to = to
        self.promotion = promotion
    }

    /// Computer notation. Examples: "e2e4", "e7e8q".
    public init?(_ text: String) {
        guard text.count == 4 || text.count == 5, let from = ChessSquare(text.prefix(2)), let to = ChessSquare(text.dropFirst(2).prefix(2)) else { return nil }
        self.init(from, to)
        if text.count == 5 {
            guard let kind = ChessPiece.Kind(rawValue: Character(text.suffix(1).uppercased())) else { return nil }
            promotion = kind
        }
    }

    public var description: String { "\(from)\(to)" + (promotion.map { $0.rawValue.lowercased() } ?? "") }
}

/// A chess position with all rules for legal moves.
public struct ChessPosition: Equatable, Sendable {
    public private(set) var board: [ChessPiece?]
    public private(set) var turn = ChessColor.white
    /// The castling rights in FEN letters.
    private var castling: Set<Character> = ["K", "Q", "k", "q"]
    private var enPassant: ChessSquare?
    private var halfMoves = 0
    public private(set) var moveNumber = 1

    public static let start = ChessPosition(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")!

    public init?(fen: String) {
        let parts = fen.split(separator: " ")
        guard parts.count >= 4 else { return nil }
        board = Array(repeating: nil, count: 64)
        let rows = parts[0].split(separator: "/")
        guard rows.count == 8 else { return nil }
        for (i, row) in rows.enumerated() {
            var file = 0
            for letter in row {
                if let gap = letter.wholeNumberValue { file += gap; continue }
                guard let kind = ChessPiece.Kind(rawValue: Character(letter.uppercased())), let square = ChessSquare(file: file, rank: 7 - i) else { return nil }
                board[square.index] = ChessPiece(kind: kind, color: letter.isUppercase ? .white : .black)
                file += 1
            }
            guard file == 8 else { return nil }
        }
        turn = parts[1] == "w" ? .white : .black
        castling = Set(parts[2].filter { "KQkq".contains($0) })
        enPassant = ChessSquare(parts[3])
        if parts.count >= 6 {
            halfMoves = Int(parts[4]) ?? 0
            moveNumber = Int(parts[5]) ?? 1
        }
        guard king(.white) != nil, king(.black) != nil else { return nil }
    }

    public var fen: String {
        let rows = (0..<8).reversed().map { rank in
            var text = "", gap = 0
            for file in 0..<8 {
                guard let piece = board[rank * 8 + file] else { gap += 1; continue }
                if gap > 0 { text += "\(gap)"; gap = 0 }
                text += piece.color == .white ? String(piece.kind.rawValue) : piece.kind.rawValue.lowercased()
            }
            return text + (gap > 0 ? "\(gap)" : "")
        }
        let rights = "KQkq".filter(castling.contains)
        return "\(rows.joined(separator: "/")) \(turn == .white ? "w" : "b") \(rights.isEmpty ? "-" : rights) \(enPassant?.description ?? "-") \(halfMoves) \(moveNumber)"
    }

    public subscript(square: ChessSquare) -> ChessPiece? { board[square.index] }

    // MARK: Moves

    private static let straight = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    private static let diagonal = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
    private static let jumps = [(1, 2), (2, 1), (-1, 2), (-2, 1), (1, -2), (2, -1), (-1, -2), (-2, -1)]

    private static func square(_ index: Int) -> ChessSquare { ChessSquare(file: index % 8, rank: index / 8)! }

    private func king(_ color: ChessColor) -> ChessSquare? {
        board.firstIndex(of: ChessPiece(kind: .king, color: color)).map(Self.square)
    }

    private func isAttacked(_ square: ChessSquare, by color: ChessColor) -> Bool {
        func has(_ target: ChessSquare?, _ kinds: ChessPiece.Kind...) -> Bool {
            guard let target, let piece = self[target] else { return false }
            return piece.color == color && kinds.contains(piece.kind)
        }
        func ray(_ step: (Int, Int), _ kind: ChessPiece.Kind) -> Bool {
            var next = square.moved(step.0, step.1)
            while let target = next, self[target] == nil { next = target.moved(step.0, step.1) }
            return has(next, kind, .queen)
        }
        let back = color == .white ? -1 : 1
        return has(square.moved(1, back), .pawn) || has(square.moved(-1, back), .pawn)
            || Self.jumps.contains { has(square.moved($0.0, $0.1), .knight) }
            || (Self.straight + Self.diagonal).contains { has(square.moved($0.0, $0.1), .king) }
            || Self.straight.contains { ray($0, .rook) } || Self.diagonal.contains { ray($0, .bishop) }
    }

    public var isCheck: Bool { isInCheck(turn) }
    public var isCheckmate: Bool { isCheck && legalMoves.isEmpty }
    private func isInCheck(_ color: ChessColor) -> Bool { king(color).map { isAttacked($0, by: color.other) } ?? false }

    public var legalMoves: [ChessMove] {
        candidates.filter { move in
            var next = self
            next.move(move)
            return !next.isInCheck(turn)
        }
    }

    /// All moves of the pieces. A move can still leave the king in check.
    private var candidates: [ChessMove] {
        var moves: [ChessMove] = []
        for (index, piece) in board.enumerated() {
            guard let piece, piece.color == turn else { continue }
            let from = Self.square(index)
            func step(_ offsets: [(Int, Int)], repeats: Bool) {
                for offset in offsets {
                    var next = from.moved(offset.0, offset.1)
                    while let to = next {
                        if let other = self[to] {
                            if other.color != turn { moves.append(ChessMove(from, to)) }
                            break
                        }
                        moves.append(ChessMove(from, to))
                        next = repeats ? to.moved(offset.0, offset.1) : nil
                    }
                }
            }
            switch piece.kind {
            case .king:
                step(Self.straight + Self.diagonal, repeats: false)
                moves += castles(from)
            case .queen: step(Self.straight + Self.diagonal, repeats: true)
            case .rook: step(Self.straight, repeats: true)
            case .bishop: step(Self.diagonal, repeats: true)
            case .knight: step(Self.jumps, repeats: false)
            case .pawn:
                let up = turn == .white ? 1 : -1
                var targets: [ChessSquare] = []
                if let one = from.moved(0, up), self[one] == nil {
                    targets.append(one)
                    if from.rank == (turn == .white ? 1 : 6), let two = one.moved(0, up), self[two] == nil { targets.append(two) }
                }
                for side in [-1, 1] {
                    guard let to = from.moved(side, up) else { continue }
                    if self[to]?.color == turn.other || to == enPassant { targets.append(to) }
                }
                for to in targets {
                    let isLast = to.rank == 0 || to.rank == 7
                    moves += isLast ? [.queen, .rook, .bishop, .knight].map { ChessMove(from, to, promotion: $0) } : [ChessMove(from, to)]
                }
            }
        }
        return moves
    }

    private func castles(_ king: ChessSquare) -> [ChessMove] {
        guard king.file == 4, !isInCheck(turn) else { return [] }
        func isFree(_ files: ClosedRange<Int>) -> Bool { files.allSatisfy { board[king.rank * 8 + $0] == nil } }
        func isSafe(_ file: Int) -> Bool { !isAttacked(ChessSquare(file: file, rank: king.rank)!, by: turn.other) }
        var moves: [ChessMove] = []
        if castling.contains(turn == .white ? "K" : "k"), isFree(5...6), isSafe(5) { moves.append(ChessMove(king, king.moved(2, 0)!)) }
        if castling.contains(turn == .white ? "Q" : "q"), isFree(1...3), isSafe(3) { moves.append(ChessMove(king, king.moved(-2, 0)!)) }
        return moves
    }

    /// Performs a move. The caller checks that it is legal.
    public mutating func move(_ move: ChessMove) {
        guard var piece = self[move.from] else { return }
        let isCapture = self[move.to] != nil
        if piece.kind == .pawn, move.to == enPassant { board[ChessSquare(file: move.to.file, rank: move.from.rank)!.index] = nil }
        if piece.kind == .king, abs(move.to.file - move.from.file) == 2 {
            let isShort = move.to.file == 6, row = move.from.rank * 8
            board[row + (isShort ? 5 : 3)] = board[row + (isShort ? 7 : 0)]
            board[row + (isShort ? 7 : 0)] = nil
        }
        let isDouble = piece.kind == .pawn && abs(move.to.rank - move.from.rank) == 2
        enPassant = isDouble ? ChessSquare(file: move.from.file, rank: (move.from.rank + move.to.rank) / 2) : nil
        halfMoves = isCapture || piece.kind == .pawn ? 0 : halfMoves + 1
        if let kind = move.promotion { piece.kind = kind }
        board[move.from.index] = nil
        board[move.to.index] = piece
        for square in [move.from, move.to] {
            switch square.description {
            case "e1": castling.subtract(["K", "Q"])
            case "e8": castling.subtract(["k", "q"])
            case "h1": castling.remove("K")
            case "a1": castling.remove("Q")
            case "h8": castling.remove("k")
            case "a8": castling.remove("q")
            default: break
            }
        }
        if turn == .black { moveNumber += 1 }
        turn = turn.other
    }

    // MARK: Notation

    /// The move in the notation of chess books. Example: "Nxf3+".
    public func notation(_ move: ChessMove) -> String {
        guard let piece = self[move.from] else { return "" }
        var text: String
        let isCapture = self[move.to] != nil || (piece.kind == .pawn && move.from.file != move.to.file)
        if piece.kind == .king, abs(move.to.file - move.from.file) == 2 {
            text = move.to.file == 6 ? "O-O" : "O-O-O"
        } else if piece.kind == .pawn {
            text = (isCapture ? "\(move.from.description.prefix(1))x" : "") + move.to.description + (move.promotion.map { "=\($0.rawValue)" } ?? "")
        } else {
            let rivals = legalMoves.filter { $0.to == move.to && $0.from != move.from && self[$0.from] == piece }
            var origin = ""
            if !rivals.isEmpty {
                let name = move.from.description
                if !rivals.contains(where: { $0.from.file == move.from.file }) { origin = String(name.prefix(1)) }
                else if !rivals.contains(where: { $0.from.rank == move.from.rank }) { origin = String(name.suffix(1)) }
                else { origin = name }
            }
            text = "\(piece.kind.rawValue)\(origin)\(isCapture ? "x" : "")\(move.to)"
        }
        var next = self
        next.move(move)
        return text + (next.isCheckmate ? "#" : next.isCheck ? "+" : "")
    }

    /// Finds the legal move for a text such as "Nbd7" or "O-O". Nil if there is not exactly one.
    public func move(notation: String) -> ChessMove? {
        func plain(_ text: String) -> String { text.filter { !"+#!?x=".contains($0) }.replacingOccurrences(of: "0", with: "O") }
        let wanted = plain(notation)
        let matches = legalMoves.filter { move in
            if plain(self.notation(move)) == wanted { return true }
            // Some books give a file or a rank that is not necessary.
            guard let kind = self[move.from]?.kind, kind != .pawn, wanted.first == kind.rawValue, wanted.hasSuffix(move.to.description) else { return false }
            let origin = wanted.dropFirst().dropLast(2)
            return !origin.isEmpty && origin.allSatisfy(move.from.description.contains)
        }
        return matches.count == 1 ? matches[0] : nil
    }
}
