import SwiftUI

// MARK: - PINKeypadView (#126)
//
// On-screen buttons, not a TextField: tvOS's keyboard is slow for a numeric PIN.

struct PINKeypadView: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    var errorMessage: String?
    /// Fired once exactly `pinLength` digits have been entered; the dots are cleared for the next attempt.
    let onSubmit: (String) -> Void

    private let pinLength = 4

    @State private var digits: [Int] = []

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Text(title)
                    .font(.title2.bold())
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("pinKeypad.errorMessage")
                }
            }
            .multilineTextAlignment(.center)

            HStack(spacing: 16) {
                ForEach(0..<pinLength, id: \.self) { index in
                    Circle()
                        .strokeBorder(.secondary, lineWidth: 1.5)
                        .background(Circle().fill(index < digits.count ? Color.primary : .clear))
                        .frame(width: 16, height: 16)
                }
            }
            .accessibilityIdentifier("pinKeypad.dots")

            keypad
        }
        .padding()
    }

    private static let deleteKey = -1
    /// A key's width and height, glass included.
    fileprivate static let keySize: CGFloat = 96

    private var keypad: some View {
        let rows: [[Int?]] = [
            [1, 2, 3],
            [4, 5, 6],
            [7, 8, 9],
            [nil, 0, Self.deleteKey],
        ]
        return VStack(spacing: 16) {
            ForEach(rows.indices, id: \.self) { rowIndex in
                HStack(spacing: 16) {
                    ForEach(rows[rowIndex].indices, id: \.self) { colIndex in
                        keyButton(for: rows[rowIndex][colIndex])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func keyButton(for value: Int?) -> some View {
        switch value {
        case nil:
            Color.clear.frame(width: Self.keySize, height: Self.keySize)
        case Self.deleteKey:
            Button {
                guard !digits.isEmpty else { return }
                digits.removeLast()
            } label: {
                Image(systemName: AppSymbol.deleteBackward).modifier(PINKeyLabel())
            }
            .modifier(PINKeyStyle())
            .accessibilityIdentifier("pinKeypad.delete")
        case .some(let digit):
            Button {
                appendDigit(digit)
            } label: {
                Text("\(digit)").modifier(PINKeyLabel())
            }
            .modifier(PINKeyStyle())
            .accessibilityIdentifier("pinKeypad.digit\(digit)")
        }
    }

    private func appendDigit(_ digit: Int) {
        guard digits.count < pinLength else { return }
        digits.append(digit)
        if digits.count == pinLength {
            let pin = digits.map(String.init).joined()
            digits.removeAll()
            onSubmit(pin)
        }
    }
}

/// A key's digit or symbol, centred in the key.
private struct PINKeyLabel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.title2)
            .frame(width: 48, height: 48)
    }
}

/// A key: a round glass button, like the system's number pads.
private struct PINKeyStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .frame(width: PINKeypadView.keySize, height: PINKeypadView.keySize)
    }
}
