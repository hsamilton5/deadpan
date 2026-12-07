import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var game = GameViewModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if !game.isFaceTrackingSupported {
                MessageView(
                    symbol: "faceid",
                    title: "Face Tracking Unavailable",
                    message: "Deadpan needs ARKit face tracking. The Xcode Simulator does not support it. Run the app on a physical iPhone with a TrueDepth camera or an A12 chip or newer."
                )
            } else {
                switch game.cameraAccess {
                case .unknown:
                    ProgressView("Waking up the camera…")
                case .denied:
                    MessageView(
                        symbol: "video.slash.fill",
                        title: "Camera Access Needed",
                        message: "Deadpan reads your expression live on this device. Nothing is recorded or uploaded.",
                        buttonTitle: "Open Settings"
                    ) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                case .granted:
                    gameLayer
                }
            }
        }
        .task { await game.prepare() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                game.refreshDay()
                if game.cameraAccess == .denied {
                    Task { await game.refreshCameraAccess() }
                }
            } else {
                game.abortRound()
            }
        }
        .statusBarHidden()
    }

    private var gameLayer: some View {
        ZStack {
            FaceTrackingView(viewModel: game)
                .ignoresSafeArea()
                .scaleEffect(1.06) // Headroom so the shake does not expose edges.
                .modifier(ShakeEffect(progress: game.shakeCount))

            LinearGradient(
                colors: [.black.opacity(0.75), .clear, .clear, .black.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            Group {
                switch game.state {
                case .idle: IdleView(game: game)
                case .countdown: CountdownView(value: game.countdownValue)
                case .playing: PlayingView(game: game)
                case .lost: LostView(game: game)
                case .won: WonView(game: game)
                }
            }
            .padding(20)
            .modifier(ShakeEffect(progress: game.shakeCount))
        }
    }
}

// MARK: - Screens

private struct IdleView: View {
    @ObservedObject var game: GameViewModel

    var body: some View {
        VStack(spacing: 14) {
            Text("DEADPAN")
                .font(.system(size: 56, weight: .black, design: .rounded))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text("15 seconds. No smiling. No flinching.")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.85))

            Label(statusText, systemImage: game.isFaceVisible ? "checkmark.circle.fill" : "viewfinder")
                .font(.subheadline.bold())
                .foregroundStyle(game.isFaceVisible ? .green : .yellow)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.65), in: Capsule())

            Spacer()

            VStack(spacing: 14) {
                CrackOMeter(level: game.crackLevel)

                HStack {
                    Stat(title: "BEST (\(game.difficulty.title.uppercased()))",
                         value: String(format: "%.2fs", game.personalBest))
                    Stat(title: "ROUNDS", value: "\(game.roundsPlayed)")
                    Stat(title: "WINS", value: "\(game.wins)")
                }

                Picker("Sensitivity", selection: $game.difficulty) {
                    ForEach(Difficulty.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented)

                DailySection(game: game)

                Button("Start 15s Gauntlet") { game.startRound() }
                    .buttonStyle(BigButtonStyle(color: .yellow))
                    .disabled(!game.isFaceVisible)
                    .opacity(game.isFaceVisible ? 1 : 0.45)
            }
            .card()
        }
        .foregroundStyle(.white)
    }

    private var statusText: String {
        if let error = game.sessionError { return error }
        return game.isFaceVisible ? "Face locked" : "Center your face to begin"
    }
}

private struct CountdownView: View {
    let value: Int

    var body: some View {
        VStack(spacing: 8) {
            Text("\(value)")
                .font(.system(size: 180, weight: .black, design: .rounded))
                .id(value)
                .transition(.scale(scale: 1.8).combined(with: .opacity))
            Text("RELAX YOUR FACE")
                .font(.title2.weight(.heavy))
        }
        .foregroundStyle(.yellow)
        .shadow(color: .black, radius: 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: value)
    }
}

private struct PlayingView: View {
    @ObservedObject var game: GameViewModel

    var body: some View {
        VStack(spacing: 14) {
            CrackOMeter(level: game.crackLevel)
                .card()

            if game.isDailyRound {
                Text("DAILY #\(game.today)")
                    .font(.caption.weight(.black))
                    .foregroundStyle(.cyan)
            }

            Text(String(format: "%06.3f", game.timeRemaining))
                .font(.system(size: 60, weight: .black, design: .monospaced))
                .foregroundStyle(game.timeRemaining < 4 ? .red : .white)
                .shadow(color: .black, radius: 8)

            if !game.isFaceVisible {
                Text("GET BACK IN FRAME!")
                    .font(.title3.weight(.black))
                    .foregroundStyle(.red)
            }

            Spacer()

            if let distraction = game.activeDistraction {
                DistractionPopup(distraction: distraction)
                    .id(distraction.id)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            }

            Button("Give Up") { game.returnToMenu() }
                .font(.footnote.bold())
                .foregroundStyle(.white.opacity(0.7))
                .padding(8)
        }
    }
}

private struct LostView: View {
    @ObservedObject var game: GameViewModel

    var body: some View {
        VStack {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 60))
                    .foregroundStyle(.red)
                if game.isDailyRound {
                    Text("DAILY #\(game.today)")
                        .font(.caption.weight(.black))
                        .foregroundStyle(.cyan)
                }
                Text("YOU CRACKED")
                    .font(.system(size: 36, weight: .black, design: .rounded))
                Text(String(format: "Survived %.2fs", game.elapsed))
                    .font(.system(size: 28, weight: .heavy, design: .monospaced))
                VStack(spacing: 4) {
                    Text("CAUSE OF DEATH")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Text(game.causeOfDeath)
                        .font(.title2.weight(.black))
                        .foregroundStyle(.red)
                }
                BestLine(game: game)
                ShareButton(summary: game.shareSummary)
                Button(game.isDailyRound ? "Practice Round" : "Try Again") { game.startRound() }
                    .buttonStyle(BigButtonStyle(color: .red))
                Button("Main Menu") { game.returnToMenu() }
                    .font(.subheadline.bold())
                    .padding(6)
            }
            .card()
        }
        .foregroundStyle(.white)
    }
}

private struct WonView: View {
    @ObservedObject var game: GameViewModel
    @State private var celebrate = false

    var body: some View {
        VStack {
            Spacer()
            VStack(spacing: 16) {
                ZStack {
                    ForEach(0..<12, id: \.self) { index in
                        Image(systemName: "sparkle")
                            .foregroundStyle(index.isMultiple(of: 2) ? .yellow : .cyan)
                            .offset(y: celebrate ? -92 : -40)
                            .rotationEffect(.degrees(Double(index) * 30))
                            .opacity(celebrate ? 0.2 : 1)
                    }
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 100))
                        .foregroundStyle(.yellow)
                        .scaleEffect(celebrate ? 1.08 : 0.92)
                }
                .frame(height: 200)
                .accessibilityHidden(true)

                if game.isDailyRound {
                    Text("DAILY #\(game.today)")
                        .font(.caption.weight(.black))
                        .foregroundStyle(.cyan)
                }
                Text("CERTIFIED DEADPAN")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .multilineTextAlignment(.center)
                Text("You survived all 15.00 seconds on \(game.roundDifficulty.title).")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                BestLine(game: game)
                ShareButton(summary: game.shareSummary)
                Button(game.isDailyRound ? "Practice Round" : "Play Again") { game.startRound() }
                    .buttonStyle(BigButtonStyle(color: .yellow))
                Button("Main Menu") { game.returnToMenu() }
                    .font(.subheadline.bold())
                    .padding(6)
            }
            .card()
        }
        .foregroundStyle(.white)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                celebrate = true
            }
        }
    }
}

// MARK: - Components

private struct CrackOMeter: View {
    let level: Double

    private var color: Color {
        level < 0.5 ? .green : (level < 0.8 ? .yellow : .red)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("CRACK-O-METER")
                Spacer()
                Text("\(Int(level * 100))%")
                    .monospacedDigit()
            }
            .font(.caption.weight(.black))
            .foregroundStyle(.white)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule()
                        .fill(color)
                        .frame(width: proxy.size.width * level)
                }
            }
            .frame(height: 18)
            .animation(.linear(duration: 0.05), value: level)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Crack-O-Meter \(Int(level * 100)) percent")
    }
}

private struct DistractionPopup: View {
    let distraction: Distraction
    @State private var wobble = false

    var body: some View {
        VStack(spacing: 8) {
            Text(distraction.emoji)
                .font(.system(size: 90))
                .rotationEffect(.degrees(wobble ? 22 : -22))
            Text(distraction.headline)
                .font(.system(size: 30, weight: .black, design: .rounded))
                .multilineTextAlignment(.center)
                .foregroundStyle(.black)
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(distraction.tint, in: RoundedRectangle(cornerRadius: 18))
                .rotationEffect(.degrees(wobble ? -3 : 3))
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.18).repeatForever(autoreverses: true)) {
                wobble = true
            }
        }
    }
}

private struct BestLine: View {
    @ObservedObject var game: GameViewModel

    var body: some View {
        Label(
            game.isNewBest ? "NEW PERSONAL BEST!" : String(format: "Personal best: %.2fs", game.personalBest),
            systemImage: game.isNewBest ? "trophy.fill" : "trophy"
        )
        .font(.subheadline.bold())
        .foregroundStyle(game.isNewBest ? .yellow : .white.opacity(0.8))
    }
}

private struct Stat: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.weight(.black))
                .monospacedDigit()
            Text(title)
                .font(.caption2.bold())
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct MessageView: View {
    let symbol: String
    let title: String
    let message: String
    var buttonTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 70))
                .foregroundStyle(.yellow)
            Text(title)
                .font(.title.weight(.black))
                .multilineTextAlignment(.center)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if let buttonTitle {
                Button(buttonTitle, action: action)
                    .buttonStyle(BigButtonStyle(color: .yellow))
            }
        }
        .foregroundStyle(.white)
        .padding(32)
    }
}

// MARK: - Daily challenge and sharing

private struct DailySection: View {
    @ObservedObject var game: GameViewModel

    var body: some View {
        if game.hasPlayedDaily {
            VStack(spacing: 8) {
                Text("DAILY #\(game.today) COMPLETE")
                    .font(.caption.weight(.black))
                    .foregroundStyle(.cyan)
                Text(game.dailySummary.grid)
                    .font(.title2)
                Text(game.dailyWon
                     ? "Certified Deadpan"
                     : "Survived \(String(format: "%.2f", game.dailySurvived))s · \(game.dailyCause)")
                    .font(.footnote.bold())
                    .multilineTextAlignment(.center)
                if game.currentStreak > 1 {
                    Text("🔥 \(game.currentStreak)-day streak")
                        .font(.footnote.bold())
                }
                ShareButton(summary: game.dailySummary)
                Text("New gags tomorrow. Practice rounds below.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
        } else {
            VStack(spacing: 4) {
                Button("Daily Challenge #\(game.today)") { game.startRound(daily: true) }
                    .buttonStyle(BigButtonStyle(color: .cyan))
                    .disabled(!game.isFaceVisible)
                    .opacity(game.isFaceVisible ? 1 : 0.45)
                Text("Same 3 gags for everyone today. Normal sensitivity. One scored try.")
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }
}

private struct ShareContent: Identifiable {
    let id = UUID()
    let items: [Any]
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct ShareButton: View {
    let summary: ShareSummary
    @State private var content: ShareContent?

    var body: some View {
        Button {
            var items: [Any] = [summary.text]
            let image = MainActor.assumeIsolated { ShareCard(summary: summary).rendered() }
            if let image { items.append(image) }
            content = ShareContent(items: items)
        } label: {
            Label("Share Result", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(BigButtonStyle(color: .cyan))
        .sheet(item: $content) { shared in
            ActivityView(items: shared.items)
                .presentationDetents([.medium, .large])
        }
    }
}

/// The picture that gets shared.
private struct ShareCard: View {
    let summary: ShareSummary

    var body: some View {
        VStack(spacing: 14) {
            Text("DEADPAN")
                .font(.system(size: 40, weight: .black, design: .rounded))
                .foregroundStyle(.yellow)
            Text(summary.heading.uppercased())
                .font(.headline.weight(.heavy))
                .foregroundStyle(.cyan)
            Image(systemName: summary.won ? "checkmark.seal.fill" : "xmark.octagon.fill")
                .font(.system(size: 90))
                .foregroundStyle(summary.won ? .yellow : .red)
            Text(summary.won ? "CERTIFIED DEADPAN" : "YOU CRACKED")
                .font(.system(size: 26, weight: .black, design: .rounded))
            Text(summary.won ? "15.00s" : String(format: "%.2fs", summary.survived))
                .font(.system(size: 44, weight: .heavy, design: .monospaced))
            if !summary.won {
                VStack(spacing: 2) {
                    Text("CAUSE OF DEATH")
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.6))
                    Text(summary.cause)
                        .font(.title2.weight(.black))
                        .foregroundStyle(.red)
                }
            }
            Text(summary.grid)
                .font(.system(size: 34))
            if summary.streak > 1 {
                Text("🔥 \(summary.streak)-day streak")
                    .font(.subheadline.bold())
            }
            Spacer(minLength: 0)
            Text("Can you keep a straight face?")
                .font(.footnote.bold())
                .foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(width: 360, height: 500)
        .background(
            LinearGradient(colors: [Color(red: 0.1, green: 0.1, blue: 0.16), .black],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    @MainActor
    func rendered() -> UIImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 3
        return renderer.uiImage
    }
}

// MARK: - Styling

private struct BigButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.black))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(color, in: RoundedRectangle(cornerRadius: 18))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}

private struct ShakeEffect: GeometryEffect {
    /// Each whole-number increase plays one shake burst.
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let x = 9 * sin(progress * .pi * 14)
        let y = 5 * sin(progress * .pi * 10)
        return ProjectionTransform(CGAffineTransform(translationX: x, y: y))
    }
}

private extension View {
    func card() -> some View {
        padding(16)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.15)))
    }
}
