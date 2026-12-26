import SwiftUI

extension View {
    /// Gives the keyboard to a new text field, so the user can type immediately.
    ///
    /// SwiftUI can ignore a request that comes in the same update as the field. So this repeats the request for up to 2 seconds.
    func takesFocus(_ isFocused: FocusState<Bool>.Binding, if isWanted: Bool = true) -> some View {
        focused(isFocused).task {
            guard isWanted else { return }
            for _ in 0..<20 where !isFocused.wrappedValue {
                isFocused.wrappedValue = true
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}
