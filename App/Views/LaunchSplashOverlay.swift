import SwiftUI

/// Pure-SwiftUI modular vector mark matching Option C (Modular Swiss Rig),
/// supporting both static emblem rendering and spring-animated assembly on launch.
struct MCPRigLogoMark: View {
    let size: CGFloat
    var railVisible: Bool = true
    var topBladeLocked: Bool = true
    var coreBladeLocked: Bool = true
    var bottomBladeLocked: Bool = true
    var signalLit: Bool = true
    var pulsePhase: Bool = false

    var body: some View {
        let corner = size * 0.225
        let railWidth = size * 0.14
        let railHeight = size * 0.72
        let bladeWidth = size * 0.66
        let bladeHeight = size * 0.145
        let coreHeight = size * 0.16
        let bladeCorner = size * 0.036

        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.11, green: 0.13, blue: 0.18),
                            Color(red: 0.05, green: 0.06, blue: 0.09),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: max(1, size * 0.01))
                )
                .shadow(color: .black.opacity(0.32), radius: size * 0.08, y: size * 0.04)

            // Central vertical rail
            RoundedRectangle(cornerRadius: size * 0.028, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.27, green: 0.31, blue: 0.38),
                            Color(red: 0.12, green: 0.15, blue: 0.20),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: railWidth, height: railHeight)
                .scaleEffect(y: railVisible ? 1 : 0.15)
                .opacity(railVisible ? 1 : 0)

            // Glowing cyan signal core on rail
            RoundedRectangle(cornerRadius: size * 0.015, style: .continuous)
                .fill(Color(red: 0.13, green: 0.83, blue: 0.93))
                .frame(width: railWidth, height: size * 0.034)
                .offset(y: -size * 0.125)
                .shadow(
                    color: Color(red: 0.13, green: 0.83, blue: 0.93).opacity(pulsePhase ? 0.95 : 0.55),
                    radius: pulsePhase ? size * 0.075 : size * 0.035
                )
                .opacity(signalLit ? 1 : 0)

            // Top titanium blade
            modularBlade(
                width: bladeWidth,
                height: bladeHeight,
                corner: bladeCorner,
                railWidth: railWidth,
                topColor: Color(red: 0.97, green: 0.98, blue: 0.99),
                bottomColor: Color(red: 0.80, green: 0.84, blue: 0.89),
                notchColor: Color(red: 0.13, green: 0.16, blue: 0.22)
            )
            .offset(x: topBladeLocked ? 0 : -size * 0.26, y: -size * 0.225)
            .opacity(topBladeLocked ? 1 : 0)

            // Center electric-orange active core blade
            modularBlade(
                width: bladeWidth,
                height: coreHeight,
                corner: bladeCorner,
                railWidth: railWidth,
                topColor: Color(red: 1.0, green: 0.48, blue: 0.24),
                bottomColor: Color(red: 0.90, green: 0.30, blue: 0.08),
                notchColor: Color(red: 0.20, green: 0.08, blue: 0.04).opacity(0.42)
            )
            .shadow(
                color: Color(red: 1.0, green: 0.42, blue: 0.17).opacity(signalLit ? 0.32 : 0),
                radius: size * 0.06
            )
            .scaleEffect(coreBladeLocked ? 1 : 0.72)
            .opacity(coreBladeLocked ? 1 : 0)

            // Bottom titanium blade
            modularBlade(
                width: bladeWidth,
                height: bladeHeight,
                corner: bladeCorner,
                railWidth: railWidth,
                topColor: Color(red: 0.97, green: 0.98, blue: 0.99),
                bottomColor: Color(red: 0.80, green: 0.84, blue: 0.89),
                notchColor: Color(red: 0.13, green: 0.16, blue: 0.22)
            )
            .offset(x: bottomBladeLocked ? 0 : size * 0.26, y: size * 0.225)
            .opacity(bottomBladeLocked ? 1 : 0)
        }
        .frame(width: size, height: size)
    }

    // swiftlint:disable:next function_parameter_count
    private func modularBlade(
        width: CGFloat,
        height: CGFloat,
        corner: CGFloat,
        railWidth: CGFloat,
        topColor: Color,
        bottomColor: Color,
        notchColor: Color
    ) -> some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [topColor, bottomColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: max(0.5, height * 0.04))
                )
            RoundedRectangle(cornerRadius: corner * 0.4, style: .continuous)
                .fill(notchColor)
                .frame(width: railWidth, height: height * 0.24)
        }
        .frame(width: width, height: height)
    }
}

struct LaunchSplashOverlay: View {
    @Environment(AppState.self) private var appState
    let staticPreview: Bool

    @State private var railVisible = false
    @State private var topBladeLocked = false
    @State private var coreBladeLocked = false
    @State private var bottomBladeLocked = false
    @State private var signalLit = false
    @State private var pulsePhase = false
    @State private var statusText = "Rig Loading MCP Servers…"

    init(staticPreview: Bool = false) {
        self.staticPreview = staticPreview
    }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            // Subtle ambient radial accent glow behind the rig emblem
            RadialGradient(
                colors: [
                    Color(red: 1.0, green: 0.42, blue: 0.17).opacity(0.11),
                    Color(red: 0.13, green: 0.83, blue: 0.93).opacity(0.06),
                    Color.clear,
                ],
                center: .center,
                startRadius: 10,
                endRadius: 280
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                MCPRigLogoMark(
                    size: 108,
                    railVisible: staticPreview || railVisible,
                    topBladeLocked: staticPreview || topBladeLocked,
                    coreBladeLocked: staticPreview || coreBladeLocked,
                    bottomBladeLocked: staticPreview || bottomBladeLocked,
                    signalLit: staticPreview || signalLit,
                    pulsePhase: staticPreview || pulsePhase
                )

                VStack(spacing: 5) {
                    Text("MCP Rig")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                    Text("The native macOS workbench for your MCP servers")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Circle()
                        .fill(Color(red: 0.13, green: 0.83, blue: 0.93))
                        .frame(width: 7, height: 7)
                        .shadow(color: Color(red: 0.13, green: 0.83, blue: 0.93).opacity(0.8), radius: 4)
                        .scaleEffect((staticPreview || pulsePhase) ? 1.15 : 0.82)
                    Text(statusText)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(.quaternary.opacity(0.55), in: Capsule())
                .overlay(Capsule().strokeBorder(.separator.opacity(0.4), lineWidth: 1))
            }
        }
        .task {
            guard !staticPreview else { return }
            await runLaunchSequence()
        }
    }

    private func runLaunchSequence() async {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            railVisible = true
        }
        try? await Task.sleep(for: .milliseconds(90))
        withAnimation(.spring(response: 0.38, dampingFraction: 0.74)) {
            topBladeLocked = true
        }
        try? await Task.sleep(for: .milliseconds(90))
        withAnimation(.spring(response: 0.36, dampingFraction: 0.68)) {
            coreBladeLocked = true
        }
        try? await Task.sleep(for: .milliseconds(90))
        withAnimation(.spring(response: 0.38, dampingFraction: 0.74)) {
            bottomBladeLocked = true
        }
        try? await Task.sleep(for: .milliseconds(110))
        withAnimation(.easeOut(duration: 0.25)) {
            signalLit = true
        }
        withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
            pulsePhase = true
        }

        try? await Task.sleep(for: .milliseconds(420))
        withAnimation(.easeInOut(duration: 0.2)) {
            statusText = "Discovering clients & Keychain vault…"
        }

        // Wait briefly for initial scan to settle (capped so launch never feels slow)
        var waitedMs = 0
        while appState.isLoading && waitedMs < 900 {
            try? await Task.sleep(for: .milliseconds(60))
            waitedMs += 60
        }

        withAnimation(.easeInOut(duration: 0.18)) {
            statusText = "Rig Ready"
        }
        try? await Task.sleep(for: .milliseconds(240))
        withAnimation(.easeOut(duration: 0.28)) {
            appState.showingLaunchSplash = false
        }
    }
}
