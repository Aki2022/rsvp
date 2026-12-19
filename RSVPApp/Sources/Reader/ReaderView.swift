import AppKit
import SwiftUI

/// Semantic colors of the Reader surface for the resolved color scheme.
struct ReaderPalette {
    let background: Color
    let primaryText: Color
    let secondaryText: Color
    let focus: Color

    static func resolve(_ scheme: ColorScheme) -> ReaderPalette {
        switch scheme {
        case .light:
            return ReaderPalette(
                background: Color(white: 0.98, opacity: 0.98),
                primaryText: Color(white: 0.06),
                secondaryText: Color(white: 0.06, opacity: 0.62),
                focus: .orange
            )
        default:
            return ReaderPalette(
                background: Color(white: 0.02, opacity: 0.94),
                primaryText: .white,
                secondaryText: Color.white.opacity(0.68),
                focus: .orange
            )
        }
    }
}

extension ReaderTheme {
    /// `nil` follows the system appearance.
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

struct ReaderView: View {
    let viewModel: ReaderViewModel

    var body: some View {
        ReaderSurface(viewModel: viewModel)
            .environment(\.locale, viewModel.locale)
            .preferredColorScheme(viewModel.appearance.theme.preferredColorScheme)
            .background(KeyEventCaptureView { keyCode, isARepeat in
                viewModel.handleKeyCode(keyCode, isARepeat: isARepeat)
            })
    }
}

private struct ReaderSurface: View {
    let viewModel: ReaderViewModel
    @Environment(\.colorScheme) private var colorScheme

    private var palette: ReaderPalette { .resolve(colorScheme) }

    var body: some View {
        ZStack {
            palette.background.ignoresSafeArea()

            if let content = viewModel.quizContent {
                QuizView(content: content, palette: palette)
                    .padding(.top, 56)
                    .padding(.bottom, 72)
                    .padding(.horizontal, 48)
            } else {
                TokenView(
                    token: viewModel.displayText,
                    highlight: viewModel.focusHighlightEnabled,
                    maximumFontSize: viewModel.appearance.maximumFontSize,
                    palette: palette
                )
            }

            VStack(spacing: 0) {
                Spacer()
                ZStack(alignment: .bottom) {
                    HStack {
                        Text(viewModel.speedText)
                            .frame(width: 100, alignment: .leading)
                            .accessibilityLabel(Text("reader.a11y.speed"))
                            .accessibilityValue(Text(verbatim: viewModel.speedAccessibilityValue))
                        Spacer()
                        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                            Text(viewModel.progressText)
                                .monospacedDigit()
                                .frame(width: 140, alignment: .trailing)
                                .accessibilityLabel(Text("reader.a11y.progress"))
                                .accessibilityValue(Text(verbatim: viewModel.progressAccessibilityValue))
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)

                    VStack(spacing: 6) {
                        if !viewModel.statusText.isEmpty {
                            Text(viewModel.statusText)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        if viewModel.showsPausedIndicator {
                            Text("reader.pause.indicator")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(palette.secondaryText)
                        }
                    }
                    .padding(.horizontal, 120)
                    .padding(.bottom, 14)
                }
            }
        }
        .frame(minWidth: 320, minHeight: 200)
    }
}

/// The centered chunk, scaled to fit, with an orange focal character.
private struct TokenView: View {
    let token: String
    let highlight: Bool
    let maximumFontSize: CGFloat
    let palette: ReaderPalette

    var body: some View {
        GeometryReader { proxy in
            let available = CGSize(width: proxy.size.width * 0.88, height: proxy.size.height * 0.76)
            let fontSize = ReaderLayout.fittingFontSize(
                for: token,
                available: available,
                maximum: maximumFontSize
            )
            Text(attributedToken)
                .font(.system(size: fontSize, weight: .bold))
                .multilineTextAlignment(.center)
                .frame(width: available.width, height: available.height)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                .accessibilityLabel(Text(token))
        }
    }

    private var attributedToken: AttributedString {
        var value = AttributedString(token)
        value.foregroundColor = palette.primaryText
        guard highlight,
              let index = ReaderLayout.focusIndex(forCount: token.count)
        else { return value }

        let characters = value.characters
        let start = characters.index(characters.startIndex, offsetBy: index)
        let end = characters.index(after: start)
        value[start..<end].foregroundColor = palette.focus
        return value
    }
}
