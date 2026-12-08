import SwiftUI
import UIKit

// MARK: - Small shared pieces

struct StatTile: View {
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

// MARK: - Gags

/// Draws a gag in the style its kind calls for: pop-up, fake notification, fake call and so on.
struct DistractionView: View {
    let distraction: Distraction

    var body: some View {
        switch distraction.kind {
        case .popup: PopupGag(distraction: distraction)
        case .notification: NotificationGag(distraction: distraction)
        case .call: CallGag(distraction: distraction)
        case .battery: BatteryGag(distraction: distraction)
        case .trick: TrickGag(distraction: distraction)
        }
    }
}

private struct PopupGag: View {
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

private struct NotificationGag: View {
    let distraction: Distraction

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(distraction.emoji)
                .font(.system(size: 30))
                .frame(width: 50, height: 50)
                .background(distraction.tint.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(distraction.headline)
                        .font(.subheadline.weight(.heavy))
                    Spacer()
                    Text("now")
                        .font(.caption)
                        .foregroundStyle(.gray)
                }
                Text(distraction.subtitle)
                    .font(.subheadline)
                    .lineLimit(3)
            }
        }
        .foregroundStyle(.black)
        .padding(14)
        .background(Color.white.opacity(0.96), in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
    }
}

private struct CallGag: View {
    let distraction: Distraction
    @State private var wobble = false

    var body: some View {
        VStack(spacing: 10) {
            Text("incoming call")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
            Text(distraction.emoji)
                .font(.system(size: 54))
            Text(distraction.headline)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            Text(distraction.subtitle)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 60) {
                Image(systemName: "phone.down.fill")
                    .font(.title2)
                    .frame(width: 60, height: 60)
                    .background(.red, in: Circle())
                Image(systemName: "phone.fill")
                    .font(.title2)
                    .frame(width: 60, height: 60)
                    .background(.green, in: Circle())
                    .rotationEffect(.degrees(wobble ? 14 : -14))
            }
            .padding(.top, 6)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.12).opacity(0.96), in: RoundedRectangle(cornerRadius: 28))
        .onAppear {
            withAnimation(.easeInOut(duration: 0.12).repeatForever(autoreverses: true)) {
                wobble = true
            }
        }
    }
}

private struct BatteryGag: View {
    let distraction: Distraction

    var body: some View {
        VStack(spacing: 10) {
            Text(distraction.emoji)
                .font(.system(size: 44))
            Text(distraction.headline)
                .font(.headline.weight(.bold))
                .multilineTextAlignment(.center)
            Text(distraction.subtitle)
                .font(.subheadline)
                .multilineTextAlignment(.center)
            Divider()
            Text("OK")
                .font(.headline)
                .foregroundStyle(.blue)
        }
        .foregroundStyle(.black)
        .padding(18)
        .frame(width: 290)
        .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
    }
}

private struct TrickGag: View {
    let distraction: Distraction
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 10) {
            Text(distraction.emoji)
                .font(.system(size: 60))
            Text(distraction.headline)
                .font(.system(size: 28, weight: .black, design: .rounded))
                .foregroundStyle(.yellow)
            Text(distraction.subtitle)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
        }
        .multilineTextAlignment(.center)
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 22))
        .scaleEffect(pulse ? 1.04 : 0.97)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.3).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

// MARK: - Sharing

struct ShareContent: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ShareButton: View {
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
struct ShareCard: View {
    let summary: ShareSummary

    var body: some View {
        VStack(spacing: 10) {
            Text("DEADPAN")
                .font(.system(size: 40, weight: .black, design: .rounded))
                .foregroundStyle(.yellow)
            Text(summary.heading.uppercased())
                .font(.headline.weight(.heavy))
                .foregroundStyle(.cyan)
            if let photo = summary.photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 150, height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22)
                        .stroke(summary.won ? Color.yellow : Color.red, lineWidth: 4))
            } else {
                Image(systemName: summary.won ? "checkmark.seal.fill" : "xmark.octagon.fill")
                    .font(.system(size: 90))
                    .foregroundStyle(summary.won ? .yellow : .red)
            }
            Text(summary.won ? "CERTIFIED DEADPAN" : "YOU CRACKED")
                .font(.system(size: 26, weight: .black, design: .rounded))
            Text(String(format: "%.2fs", summary.won ? summary.length : summary.survived))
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
        .frame(width: 360, height: 600)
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

// MARK: - Stats and badges

struct StatsView: View {
    @ObservedObject var game: GameViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    rankCard
                    weekCard
                    allTimeCard
                    bestsCard
                    killersCard
                    badgesCard
                    settingsCard
                }
                .padding(20)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Stats & Badges")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    // MARK: Sections

    private var rankCard: some View {
        section("Rank") {
            HStack(spacing: 14) {
                Image(systemName: "rosette")
                    .font(.system(size: 40))
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text(game.rank)
                        .font(.title.weight(.black))
                    Text("\(game.wins) wins · \(game.unlocked.count) of \(Achievement.all.count) badges")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var weekCard: some View {
        let week = PeriodStats(game.weekRecords)
        section("Last 7 days") {
            HStack {
                StatTile(title: "ROUNDS", value: "\(week.rounds)")
                StatTile(title: "WINS", value: "\(week.wins)")
                StatTile(title: "AVG SURVIVED", value: "\(Int(week.averageFraction * 100))%")
            }
        }
    }

    @ViewBuilder
    private var allTimeCard: some View {
        let recent = PeriodStats(game.history)
        let winRate = game.roundsPlayed > 0 ? Int(Double(game.wins) / Double(game.roundsPlayed) * 100) : 0
        section("All time") {
            HStack {
                StatTile(title: "ROUNDS", value: "\(game.roundsPlayed)")
                StatTile(title: "WINS", value: "\(game.wins)")
                StatTile(title: "WIN RATE", value: "\(winRate)%")
            }
            HStack {
                StatTile(title: "RECENT AVG", value: "\(Int(recent.averageFraction * 100))%")
                StatTile(title: "BEST DAILY STREAK", value: "\(game.longestStreak)")
            }
        }
    }

    private var bestsCard: some View {
        section("Best times") {
            ForEach(GameMode.allCases) { mode in
                HStack {
                    Text(mode.title)
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Text("Normal \(time(game.best(mode: mode, difficulty: .normal)))   Hardcore \(time(game.best(mode: mode, difficulty: .hardcore)))")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
    }

    @ViewBuilder
    private var killersCard: some View {
        let rows = game.causeCounts.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
        let top = max(rows.first?.1 ?? 1, 1)
        section("What kills you") {
            if rows.isEmpty {
                Text("No deaths yet. Suspicious.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                ForEach(0..<rows.count, id: \.self) { index in
                    HStack(spacing: 10) {
                        Text(rows[index].0)
                            .font(.footnote.bold())
                            .frame(width: 125, alignment: .leading)
                        GeometryReader { proxy in
                            Capsule()
                                .fill(.red)
                                .frame(width: proxy.size.width * CGFloat(rows[index].1) / CGFloat(top))
                        }
                        .frame(height: 10)
                        Text("\(rows[index].1)")
                            .font(.footnote.monospacedDigit())
                    }
                }
            }
        }
    }

    private var badgesCard: some View {
        section("Badges") {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(Achievement.all) { achievement in
                    BadgeCell(achievement: achievement, isUnlocked: game.unlocked.contains(achievement.id))
                }
            }
        }
    }

    private var strictnessLabel: String {
        if game.strictness == 0 { return "Fine-tune: default" }
        return game.strictness > 0
            ? "Fine-tune: stricter by \(game.strictness)"
            : "Fine-tune: easier by \(-game.strictness)"
    }

    private var settingsCard: some View {
        section("Settings") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Sounds and voices", isOn: $game.soundEnabled)
                Toggle("Haptic heartbeat", isOn: $game.hapticsEnabled)
                Toggle("Reduce screen shake", isOn: $game.reduceShake)
                Toggle("Surprise gag timing", isOn: $game.surpriseTiming)
                Text("Surprise timing nudges each gag a little earlier or later so you cannot brace for it. The daily challenge always uses it, the same for everyone.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
            VStack(alignment: .leading, spacing: 10) {
                Divider()
                Toggle("Crack Cam photo", isOn: $game.crackCamEnabled)
                Text("Takes a still of your face the moment you crack and puts it on the result card. It stays on this phone unless you share it.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
            VStack(alignment: .leading, spacing: 10) {
                Divider()
                Toggle("Daily reminder", isOn: $game.reminderEnabled)
                if game.reminderEnabled {
                    DatePicker(
                        "Remind me at",
                        selection: Binding(get: { game.reminderDate }, set: { game.setReminderTime($0) }),
                        displayedComponents: .hourAndMinute
                    )
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Divider()
                Stepper(value: $game.strictness, in: -10...10) {
                    Text(strictnessLabel)
                        .font(.subheadline.weight(.semibold))
                }
                Text("Fine-tunes Normal and Hardcore for practice rounds. The daily challenge is never changed.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
            VStack(alignment: .leading, spacing: 10) {
                Divider()
                NavigationLink {
                    CustomGagsView(game: game)
                } label: {
                    Label("Your own gags (\(game.customGags.count))", systemImage: "text.bubble.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Divider()
                Text(game.isCalibrated ? "Calibrated to your relaxed face." : "Not calibrated yet.")
                    .font(.footnote.bold())
                Text("If a naturally raised eyebrow or slight smile keeps costing you rounds, calibrate. It measures your relaxed face for 3 seconds and counts it as zero.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
                Button {
                    dismiss()
                    game.startCalibration()
                } label: {
                    Label("Calibrate resting face", systemImage: "face.dashed")
                }
                .buttonStyle(BigButtonStyle(color: .cyan))
                .disabled(!game.isFaceVisible)
                .opacity(game.isFaceVisible ? 1 : 0.45)
                if game.isCalibrated {
                    Button("Reset calibration") { game.resetCalibration() }
                        .font(.footnote.bold())
                }
            }
        }
        .tint(.cyan)
    }

    // MARK: Helpers

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.caption.weight(.black))
                .foregroundStyle(.white.opacity(0.6))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func time(_ value: Double) -> String {
        value > 0 ? String(format: "%.2fs", value) : "--"
    }
}

private struct BadgeCell: View {
    let achievement: Achievement
    let isUnlocked: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: isUnlocked ? achievement.symbol : "lock.fill")
                .font(.title2)
                .foregroundStyle(isUnlocked ? .yellow : .white.opacity(0.35))
            Text(achievement.title)
                .font(.footnote.weight(.black))
                .multilineTextAlignment(.center)
            Text(achievement.detail)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 110)
        .padding(10)
        .background(.white.opacity(isUnlocked ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Your own gags

struct CustomGagsView: View {
    @ObservedObject var game: GameViewModel
    @State private var emoji = ""
    @State private var headline = ""
    @State private var line = ""
    @State private var message: String?

    var body: some View {
        List {
            Section("Add a gag") {
                TextField("Emoji (optional)", text: $emoji)
                TextField("Headline, like GOOSE IS OUTSIDE", text: $headline)
                TextField("What the voice says", text: $line, axis: .vertical)
                Button("Add gag") {
                    if game.addCustomGag(emoji: emoji, headline: headline, line: line) {
                        emoji = ""
                        headline = ""
                        line = ""
                        message = "Added. It will show up in practice rounds."
                    } else {
                        message = "Add a headline and a spoken line. The limit is 30 gags."
                    }
                }
                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Your gags") {
                if game.customGags.isEmpty {
                    Text("None yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(game.customGags) { gag in
                    HStack(spacing: 12) {
                        Text(gag.emoji)
                            .font(.title2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(gag.headline)
                                .font(.subheadline.bold())
                            Text(gag.line)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in game.removeCustomGags(at: offsets) }
            }
            Section {
                Text("Every practice round includes at least one of your gags. The daily challenge never does, so it stays identical for everyone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Your gags")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Pass the phone

struct PartyView: View {
    @ObservedObject var game: GameViewModel

    var body: some View {
        VStack {
            Spacer()
            if let match = game.party {
                VStack(spacing: 12) {
                    if match.isOver {
                        scoreboard(match)
                    } else {
                        handoff(match)
                    }
                }
                .card()
            }
        }
        .foregroundStyle(.white)
    }

    private func handoff(_ match: PartyMatch) -> some View {
        VStack(spacing: 12) {
            Text("PLAYER \(match.results.count)")
                .font(.caption.weight(.black))
                .foregroundStyle(.cyan)
            Text(String(format: "%.2fs", match.results.last ?? 0))
                .font(.system(size: 44, weight: .heavy, design: .monospaced))
            Text(match.causes.last ?? "")
                .font(.title3.weight(.black))
                .foregroundStyle(game.state == .won ? .yellow : .red)
            Text("Pass the phone to Player \(match.nextPlayer).")
                .font(.headline)
                .multilineTextAlignment(.center)
            Button("Player \(match.nextPlayer) is ready") { game.partyNext() }
                .buttonStyle(BigButtonStyle(color: .yellow))
            Button("End match") { game.returnToMenu() }
                .font(.subheadline.bold())
                .padding(6)
        }
    }

    private func scoreboard(_ match: PartyMatch) -> some View {
        let winners = match.winnerIndexes
        let title = winners.count == 1 ? "PLAYER \(winners[0] + 1) WINS" : "IT'S A TIE"
        let order = match.results.indices.sorted { match.results[$0] > match.results[$1] }
        return VStack(spacing: 12) {
            Image(systemName: "trophy.fill")
                .font(.system(size: 50))
                .foregroundStyle(.yellow)
            Text(title)
                .font(.system(size: 30, weight: .black, design: .rounded))
                .multilineTextAlignment(.center)
            ForEach(order, id: \.self) { index in
                HStack {
                    Text("Player \(index + 1)")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Text(String(format: "%.2fs", match.results[index]))
                        .font(.subheadline.weight(.heavy))
                        .monospacedDigit()
                    Text(match.causes[index])
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            Button("Rematch with new gags") { game.partyRematch() }
                .buttonStyle(BigButtonStyle(color: .yellow))
            Button("Main Menu") { game.returnToMenu() }
                .font(.subheadline.bold())
                .padding(6)
        }
    }
}
