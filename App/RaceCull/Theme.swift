import SwiftUI

enum Theme {
    static let background = Color.black
    static let card = Color(white: 0.12)
    static let text = Color.white
    static let secondary = Color(white: 0.78)
    static let t1 = Color(red: 0.55, green: 1.0, blue: 0.72)
    static let t1Rescue = Color(red: 0.45, green: 0.92, blue: 0.95)
    static let t2 = Color(red: 1.0, green: 0.88, blue: 0.35)
    static let t3 = Color(red: 0.55, green: 0.82, blue: 1.0)
    static let bad = Color(red: 1.0, green: 0.55, blue: 0.48)
    static let destructive = Color(red: 0.78, green: 0.11, blue: 0.14)
}

struct BigButton: View {
    var title: String
    var filled: Bool = true
    var tint: Color? = nil
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: filled ? 34 : 22, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: filled ? 88 : 64)
                .background(filled ? Color.white : Theme.card)
                .foregroundStyle(tint ?? (filled ? Color.black : Color.white))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct CountTile: View {
    var title: String
    var value: Int
    var color: Color
    var detail: String = ""
    var action: (() -> Void)? = nil

    var body: some View {
        let tile = ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(color)
                Text("\(value)")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if action != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

        if let action {
            Button(action: action) { tile }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityText)
                .accessibilityHint("Shows the copied photos")
        } else {
            tile.accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityText)
        }
    }

    private var accessibilityText: String {
        if detail.isEmpty { return "\(title), \(value)" }
        return "\(title), \(value). \(detail)"
    }
}
