import PoorRichardContent
import SwiftUI

/// A chess board where the user finds the moves of the solution. The board plays the answers.
struct ChessBoardView: View {
    private static let side: CGFloat = 42
    let puzzle: ChessPuzzle
    @Binding var isSolved: Bool
    @State private var game: ChessGame
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(puzzle: ChessPuzzle, isSolved: Binding<Bool>) {
        self.puzzle = puzzle
        _isSolved = isSolved
        _game = State(initialValue: ChessGame(puzzle))
    }

    var body: some View {
        VStack(spacing: 10) {
            Text(game.message).font(.headline).accessibilityAddTraits(.updatesFrequently)
            board
            HStack {
                if game.isSolved {
                    Text(game.notation).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    Button("Show the solution") { game.showSolution() }.buttonStyle(.link)
                }
            }
            .frame(height: 22)
        }
        .onChange(of: game.isSolved) { isSolved = game.isSolved }
        .onChange(of: game.message) { AccessibilityNotification.Announcement(game.message).post() }
        .onChange(of: game.cursor) { if isFocused { AccessibilityNotification.Announcement(name(game.cursor)).post() } }
    }

    private var board: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<8, id: \.self) { row in
                GridRow { ForEach(0..<8, id: \.self) { column in square(game.square(row: row, column: column)) } }
            }
        }
        .frame(width: 8 * Self.side, height: 8 * Self.side)
        .clipShape(.rect(cornerRadius: 6))
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: game.position)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onMoveCommand { game.moveCursor($0) }
        .onKeyPress(.space) { // Return belongs to the button of the panel.
            game.click(game.cursor)
            return .handled
        }
        .task { // The answer of the opponent comes after a moment.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(600))
                game.playAnswer()
            }
        }
    }

    private func name(_ square: ChessSquare) -> String {
        square.description + (game.position[square].map { ", \($0.color == .white ? "white" : "black") \($0.kind.name)" } ?? "")
    }

    private func square(_ square: ChessSquare) -> some View {
        let isDark = (square.file + square.rank) % 2 == 0, piece = game.position[square]
        return ZStack {
            Rectangle().fill(isDark ? Color(red: 0.48, green: 0.58, blue: 0.68) : Color(red: 0.90, green: 0.92, blue: 0.94))
            if game.lastMove.contains(square) { Color.yellow.opacity(0.35) }
            if game.selected == square { Color.accentColor.opacity(0.5) }
            if game.targets.contains(square) { Circle().fill(.black.opacity(0.22)).frame(width: 14, height: 14) }
            if let piece { Image(nsImage: ChessPieceArt.image(piece, side: Self.side)) }
            if isFocused, game.cursor == square, !game.isSolved { Rectangle().strokeBorder(Color.accentColor, lineWidth: 3) }
        }
        .frame(width: Self.side, height: Self.side)
        .contentShape(.rect)
        .onTapGesture { isFocused = true; game.click(square) }
        .accessibilityElement()
        .accessibilityLabel(name(square))
        .accessibilityAddTraits(game.selected == square ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { game.click(square) }
    }
}

private extension ChessPiece.Kind {
    var name: String {
        switch self {
        case .king: "king"
        case .queen: "queen"
        case .rook: "rook"
        case .bishop: "bishop"
        case .knight: "knight"
        case .pawn: "pawn"
        }
    }
}

/// The state of the board while the user solves the puzzle.
struct ChessGame {
    private let solution: [ChessMove]
    private let color: ChessColor
    private(set) var position: ChessPosition
    /// The number of moves of the solution that are on the board.
    private(set) var count = 0
    private(set) var selected: ChessSquare?
    private(set) var lastMove: [ChessSquare] = []
    private(set) var message: String
    private(set) var notation = ""
    var cursor: ChessSquare

    init(_ puzzle: ChessPuzzle) {
        position = puzzle.position ?? .start
        solution = puzzle.isValid ? puzzle.solution.compactMap(ChessMove.init) : []
        color = position.turn
        cursor = ChessSquare(color == .white ? "e4" : "d5")!
        message = "\(position.turn == .white ? "White" : "Black") to move. Find the best move."
    }

    var isSolved: Bool { count >= solution.count }
    private var isUserTurn: Bool { !isSolved && count % 2 == 0 }

    /// The side of the user is at the bottom.
    func square(row: Int, column: Int) -> ChessSquare {
        color == .white ? ChessSquare(file: column, rank: 7 - row)! : ChessSquare(file: 7 - column, rank: row)!
    }

    var targets: Set<ChessSquare> {
        guard let selected else { return [] }
        return Set(position.legalMoves.filter { $0.from == selected }.map(\.to))
    }

    mutating func click(_ square: ChessSquare) {
        cursor = square
        guard isUserTurn else { return }
        guard let from = selected, targets.contains(square) else {
            selected = selected == square || position[square]?.color != color ? nil : square
            return
        }
        selected = nil
        let wanted = solution[count], move = ChessMove(from, square, promotion: wanted.promotion)
        guard let legal = position.legalMoves.first(where: { $0 == move }) ?? position.legalMoves.first(where: { $0.from == from && $0.to == square }) else { return }
        var next = position
        next.move(legal)
        if legal == wanted {
            play(legal)
        } else if next.isCheckmate { // Another mate is also correct.
            play(legal)
            finish()
        } else {
            message = "\(position.notation(legal)) is not the best move. Try again."
        }
    }

    mutating func moveCursor(_ direction: MoveCommandDirection) {
        let side = color == .white ? 1 : -1
        let (files, ranks) = switch direction {
        case .left: (-side, 0)
        case .right: (side, 0)
        case .up: (0, side)
        case .down: (0, -side)
        @unknown default: (0, 0)
        }
        cursor = ChessSquare(file: cursor.file + files, rank: cursor.rank + ranks) ?? cursor
    }

    /// Plays the move of the opponent, if it is due.
    mutating func playAnswer() {
        guard !isSolved, !isUserTurn else { return }
        play(solution[count])
    }

    mutating func showSolution() {
        while !isSolved { play(solution[count]) }
        message = "This is the solution."
    }

    private mutating func play(_ move: ChessMove) {
        let number = position.turn == .white ? "\(position.moveNumber). " : notation.isEmpty ? "\(position.moveNumber)… " : ""
        notation += (notation.isEmpty ? "" : " ") + number + position.notation(move)
        position.move(move)
        lastMove = [move.from, move.to]
        count += 1
        if isSolved { finish() } else { message = isUserTurn ? "Correct. Find the next move." : "Correct." }
    }

    private mutating func finish() {
        count = solution.count
        message = "Correct."
    }
}
