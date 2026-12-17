import SwiftUI
import MemodicsCore

// Small, self-contained pieces of the review window. They draw their own colours:
// on macOS the system `.bordered` button style ignores `.tint`, so a tinted bordered
// button never showed the green/red answer feedback.

/// How one multiple-choice option looks.
enum ChoiceTileState: Equatable {
    case idle
    case correct
    case wrong
    /// Another option, after the answer was revealed.
    case dimmed
}

/// A tall, clickable answer tile with its keyboard number, used in the 2×2 choice grid.
struct ChoiceTileStyle: ButtonStyle {
    let number: Int
    let state: ChoiceTileState

    func makeBody(configuration: Configuration) -> some View {
        ChoiceTileBody(label: configuration.label, isPressed: configuration.isPressed,
                       number: number, state: state)
    }
}

private struct ChoiceTileBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    let number: Int
    let state: ChoiceTileState
    @State private var hovering = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10) }

    var body: some View {
        HStack(spacing: 10) {
            Text("\(number)")
                .font(.callout.monospacedDigit().bold())
                .foregroundStyle(badgeForeground)
                .frame(width: 24, height: 24)
                .background(badgeBackground, in: RoundedRectangle(cornerRadius: 6))
            label
                .font(.title3)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let icon {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(icon == "checkmark.circle.fill" ? Color.green : Color.red)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity)
        .background(fill, in: shape)
        .overlay(shape.strokeBorder(border, lineWidth: borderWidth))
        .opacity(state == .dimmed ? 0.45 : 1)
        .contentShape(shape)
        .onHover { hovering = $0 }
    }

    private var isActive: Bool { state == .idle }

    private var fill: Color {
        switch state {
        case .correct: return Color.green.opacity(0.22)
        case .wrong: return Color.red.opacity(0.22)
        case .idle, .dimmed:
            if isActive && isPressed { return Color.primary.opacity(0.16) }
            if isActive && hovering { return Color.primary.opacity(0.11) }
            return Color.primary.opacity(0.06)
        }
    }

    private var border: Color {
        switch state {
        case .correct: return .green
        case .wrong: return .red
        case .idle, .dimmed:
            return isActive && hovering ? Color.accentColor.opacity(0.8) : Color.primary.opacity(0.12)
        }
    }

    private var borderWidth: CGFloat {
        switch state {
        case .correct, .wrong: return 2
        case .idle, .dimmed: return isActive && hovering ? 1.5 : 1
        }
    }

    private var badgeBackground: Color {
        switch state {
        case .correct: return .green
        case .wrong: return .red
        case .idle, .dimmed: return Color.primary.opacity(0.08)
        }
    }

    private var badgeForeground: Color {
        switch state {
        case .correct, .wrong: return .white
        case .idle, .dimmed: return .secondary
        }
    }

    private var icon: String? {
        switch state {
        case .correct: return "checkmark.circle.fill"
        case .wrong: return "xmark.circle.fill"
        case .idle, .dimmed: return nil
        }
    }
}

/// "3 / 12 · Relearn ……… ✓ 2  ✗ 1" plus a thin bar, above the current card.
struct ReviewProgressHeader: View {
    /// 1-based position of the card on screen; fixed while it is shown.
    let position: Int
    let isRelearn: Bool
    let progress: ReviewProgress

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text("\(position) / \(progress.total)")
                    .foregroundStyle(.secondary)
                if isRelearn {
                    Text("Relearn")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                }
                Spacer()
                ReviewScore(progress: progress)
            }
            .font(.callout.monospacedDigit())
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(Color.accentColor)
                        .frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 4)
        }
    }

    private var fraction: CGFloat {
        guard progress.total > 0 else { return 0 }
        return CGFloat(min(progress.completed, progress.total)) / CGFloat(progress.total)
    }
}

/// "✓ 2  ✗ 1": first answers this session (relearn repeats are not scored).
struct ReviewScore: View {
    let progress: ReviewProgress

    var body: some View {
        HStack(spacing: 10) {
            Label("\(progress.remembered)", systemImage: "checkmark")
                .foregroundStyle(.green)
                .help("Remembered")
            Label("\(progress.forgot)", systemImage: "xmark")
                .foregroundStyle(.red)
                .help("Forgot")
        }
        .labelStyle(.titleAndIcon)
    }
}

enum ReviewSentenceText {
    /// The sentence with the reviewed term in the accent colour, bold and underlined on a
    /// light accent background, so it stands out from the rest of the sentence.
    static func attributed(_ sentence: ReviewSentence) -> AttributedString {
        var text = AttributedString(sentence.before)
        var focus = AttributedString(sentence.focus)
        focus.font = .title3.bold()
        focus.foregroundColor = .accentColor
        if sentence.focus != ReviewCardBuilder.blank {
            focus.underlineStyle = Text.LineStyle(pattern: .solid, color: .accentColor)
            focus.backgroundColor = Color.accentColor.opacity(0.15)
        }
        text += focus
        text += AttributedString(sentence.after)
        return text
    }
}
