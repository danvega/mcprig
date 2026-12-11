import SwiftUI

extension AppState {
    public static let defaultCodeFontSize: Double = 12
    public static let minCodeFontSize: Double = 10
    public static let maxCodeFontSize: Double = 24

    public var codeFont: Font {
        .system(size: codeFontSize, design: .monospaced)
    }

    public var codeFontMedium: Font {
        .system(size: codeFontSize, weight: .medium, design: .monospaced)
    }

    public var codeFontSmall: Font {
        .system(size: max(9, codeFontSize - 1), design: .monospaced)
    }

    public var canIncreaseCodeFontSize: Bool {
        codeFontSize < Self.maxCodeFontSize
    }

    public var canDecreaseCodeFontSize: Bool {
        codeFontSize > Self.minCodeFontSize
    }

    public func increaseCodeFontSize() {
        codeFontSize = min(Self.maxCodeFontSize, codeFontSize + 1)
    }

    public func decreaseCodeFontSize() {
        codeFontSize = max(Self.minCodeFontSize, codeFontSize - 1)
    }

    public func resetCodeFontSize() {
        codeFontSize = Self.defaultCodeFontSize
    }
}

/// Compact `− 12pt +` toolbar control for zooming console logs, JSON payloads, and unified diffs.
struct CodeFontZoomControl: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: 2) {
            Button {
                appState.decreaseCodeFontSize()
            } label: {
                Image(systemName: "minus")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .disabled(!appState.canDecreaseCodeFontSize)
            .help("Decrease text size (⌘-)")
            .accessibilityLabel("Decrease text size")

            Button {
                appState.resetCodeFontSize()
            } label: {
                Text("\(Int(appState.codeFontSize.rounded()))pt")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 30)
            }
            .buttonStyle(.plain)
            .help("Reset text size to default (⌘0)")
            .accessibilityLabel("Reset text size")

            Button {
                appState.increaseCodeFontSize()
            } label: {
                Image(systemName: "plus")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .disabled(!appState.canIncreaseCodeFontSize)
            .help("Increase text size (⌘+)")
            .accessibilityLabel("Increase text size")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 5))
    }
}
