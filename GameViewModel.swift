import ARKit
import AudioToolbox
import AVFoundation
import Combine
import QuartzCore
import SwiftUI
import UIKit

// MARK: - Models

enum GameState: Equatable {
    case idle, calibrating, countdown, playing, lost, won
}

enum Difficulty: String, CaseIterable, Identifiable {
    case normal, hardcore

    var id: String { rawValue }
    var title: String { self == .normal ? "Normal" : "Hardcore" }

    /// A tracked blendshape above this value ends the round. Lower is stricter.
    var threshold: Float { self == .normal ? 0.35 : 0.20 }
}

enum CameraAccess {
    case unknown, granted, denied
}

/// Deterministic random numbers (SplitMix64) so every phone builds the same daily round.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// How much each expression reads on the player's relaxed face. Subtracted from live readings.
struct Baseline: Equatable {
    var smile: Float = 0
    var brow: Float = 0
    var jaw: Float = 0
    var cheek: Float = 0

    static let zero = Baseline()
    /// Calibration can never excuse more than this, so it cannot be abused.
    static let cap: Float = 0.12
}

/// One frame of the five blendshapes the game watches.
struct FaceReading {
    let smileLeft: Float
    let smileRight: Float
    let browInnerUp: Float
    let jawOpen: Float
    let cheekPuff: Float
    let isTracked: Bool

    var smile: Float { max(smileLeft, smileRight) }

    /// The strongest tracked expression and the verdict it would produce.
    var strongest: (value: Float, cause: String) {
        let candidates: [(value: Float, cause: String)] = [
            (smile, "Smirk Detected"),
            (browInnerUp, "Eyebrow Twitch"),
            (jawOpen, "Jaw Drop"),
            (cheekPuff, "Cheek Puff")
        ]
        return candidates.max { $0.value < $1.value } ?? (0, "")
    }

    func adjusted(by baseline: Baseline) -> FaceReading {
        FaceReading(
            smileLeft: max(0, smileLeft - baseline.smile),
            smileRight: max(0, smileRight - baseline.smile),
            browInnerUp: max(0, browInnerUp - baseline.brow),
            jawOpen: max(0, jawOpen - baseline.jaw),
            cheekPuff: max(0, cheekPuff - baseline.cheek),
            isTracked: isTracked
        )
    }
}

/// Everything needed to show or share one finished round.
struct ShareSummary {
    let heading: String
    let won: Bool
    let survived: Double
    let length: Double
    let cause: String
    let streak: Int

    /// Five equal blocks: green survived, red is where you cracked, black never reached.
    var grid: String {
        let block = length / 5
        return (0..<5).map { index -> String in
            let start = Double(index) * block
            if won || survived >= start + block { return "🟩" }
            return survived >= start ? "🟥" : "⬛"
        }.joined()
    }

    var text: String {
        var lines = ["Deadpan \(heading) 🗿"]
        if won {
            lines.append("Certified Deadpan: survived all \(Int(length)) seconds ✅")
        } else {
            lines.append("Survived \(String(format: "%.2f", survived))s of \(Int(length)) 💀")
            lines.append("Cause of death: \(cause)")
        }
        lines.append(grid)
        if streak > 1 { lines.append("🔥 \(streak)-day streak") }
        lines.append("Think you can keep a straight face?")
        return lines.joined(separator: "\n")
    }
}

// MARK: - View Model

@MainActor
final class GameViewModel: ObservableObject {
    private static let faceLostGrace: TimeInterval = 0.75
    private static let calibrationLength: TimeInterval = 3
    private static let historyLimit = 400

    private enum Keys {
        static let difficulty = "deadpan.difficulty"
        static let mode = "deadpan.mode"
        static let bests = "deadpan.bests"
        static let legacyBestNormal = "deadpan.best.normal"
        static let legacyBestHardcore = "deadpan.best.hardcore"
        static let rounds = "deadpan.rounds"
        static let wins = "deadpan.wins"
        static let seenJokes = "deadpan.seenJokes"
        static let dailyDay = "deadpan.daily.day"
        static let dailySurvived = "deadpan.daily.survived"
        static let dailyWon = "deadpan.daily.won"
        static let dailyCause = "deadpan.daily.cause"
        static let dailyStreak = "deadpan.daily.streak"
        static let longestStreak = "deadpan.longestStreak"
        static let history = "deadpan.history"
        static let causes = "deadpan.causes"
        static let unlocked = "deadpan.unlocked"
        static let surprise = "deadpan.surprise"
        static let haptics = "deadpan.haptics"
        static let baseline = "deadpan.baseline"
    }

    // Round state
    @Published private(set) var state: GameState = .idle
    @Published private(set) var countdownValue = 3
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var crackLevel: Double = 0
    @Published private(set) var isFaceVisible = false
    @Published private(set) var activeDistraction: Distraction?
    @Published private(set) var shakeCount: CGFloat = 0
    @Published private(set) var causeOfDeath = ""
    @Published private(set) var isNewBest = false
    @Published private(set) var newlyUnlocked: [Achievement] = []
    @Published private(set) var isDailyRound = false
    @Published private(set) var roundDifficulty: Difficulty = .normal
    @Published private(set) var roundMode: GameMode = .classic

    // Environment
    @Published private(set) var cameraAccess: CameraAccess = .unknown
    @Published private(set) var sessionError: String?
    @Published private(set) var notice: String?
    @Published private(set) var calibrationProgress: Double = 0

    // Progress
    @Published private(set) var bests: [String: Double]
    @Published private(set) var roundsPlayed: Int
    @Published private(set) var wins: Int
    @Published private(set) var history: [RoundRecord]
    @Published private(set) var causeCounts: [String: Int]
    @Published private(set) var unlocked: Set<String>
    @Published private(set) var longestStreak: Int
    @Published private(set) var baseline: Baseline

    // Daily challenge
    @Published private(set) var today = GameViewModel.dayNumber()
    @Published private(set) var dailyDay: Int
    @Published private(set) var dailySurvived: Double
    @Published private(set) var dailyWon: Bool
    @Published private(set) var dailyCause: String
    @Published private(set) var dailyStreak: Int

    // Settings
    @Published var difficulty: Difficulty {
        didSet { defaults.set(difficulty.rawValue, forKey: Keys.difficulty) }
    }
    @Published var mode: GameMode {
        didSet { defaults.set(mode.rawValue, forKey: Keys.mode) }
    }
    @Published var surpriseTiming: Bool {
        didSet { defaults.set(surpriseTiming, forKey: Keys.surprise) }
    }
    @Published var hapticsEnabled: Bool {
        didSet { defaults.set(hapticsEnabled, forKey: Keys.haptics) }
    }

    let isFaceTrackingSupported = ARFaceTrackingConfiguration.isSupported

    private let defaults = UserDefaults.standard
    private let speech = AVSpeechSynthesizer()
    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let notifier = UINotificationFeedbackGenerator()
    private var roundTask: Task<Void, Never>?
    private var roundStart: TimeInterval = 0
    private var lastFaceSeen: TimeInterval = 0
    private var lastBeat: TimeInterval = 0
    private var peakCrack: Double = 0
    private var firedDistractions = 0
    private var distractionExpiry: TimeInterval = 0
    private var queuedDistractions: [Distraction] = []
    private var gagTimes: [TimeInterval] = []
    private var calibrationSamples: [FaceReading] = []

    init() {
        let store = UserDefaults.standard
        difficulty = Difficulty(rawValue: store.string(forKey: Keys.difficulty) ?? "") ?? .normal
        mode = GameMode(rawValue: store.string(forKey: Keys.mode) ?? "") ?? .classic
        surpriseTiming = store.object(forKey: Keys.surprise) as? Bool ?? true
        hapticsEnabled = store.object(forKey: Keys.haptics) as? Bool ?? true

        var savedBests = store.dictionary(forKey: Keys.bests) as? [String: Double] ?? [:]
        // Carry over best times saved by earlier versions.
        if savedBests["classic.normal"] == nil, store.double(forKey: Keys.legacyBestNormal) > 0 {
            savedBests["classic.normal"] = store.double(forKey: Keys.legacyBestNormal)
        }
        if savedBests["classic.hardcore"] == nil, store.double(forKey: Keys.legacyBestHardcore) > 0 {
            savedBests["classic.hardcore"] = store.double(forKey: Keys.legacyBestHardcore)
        }
        bests = savedBests

        roundsPlayed = store.integer(forKey: Keys.rounds)
        wins = store.integer(forKey: Keys.wins)
        if let data = store.data(forKey: Keys.history),
           let decoded = try? JSONDecoder().decode([RoundRecord].self, from: data) {
            history = decoded
        } else {
            history = []
        }
        causeCounts = store.dictionary(forKey: Keys.causes) as? [String: Int] ?? [:]
        unlocked = Set(store.stringArray(forKey: Keys.unlocked) ?? [])
        longestStreak = store.integer(forKey: Keys.longestStreak)

        if let values = store.array(forKey: Keys.baseline) as? [Double], values.count == 4 {
            baseline = Baseline(smile: Float(values[0]), brow: Float(values[1]),
                                jaw: Float(values[2]), cheek: Float(values[3]))
        } else {
            baseline = .zero
        }

        dailyDay = store.integer(forKey: Keys.dailyDay)
        dailySurvived = store.double(forKey: Keys.dailySurvived)
        dailyWon = store.bool(forKey: Keys.dailyWon)
        dailyCause = store.string(forKey: Keys.dailyCause) ?? ""
        dailyStreak = store.integer(forKey: Keys.dailyStreak)
    }

    // MARK: Derived values

    var timeRemaining: TimeInterval { max(0, roundMode.length - elapsed) }

    func best(mode: GameMode, difficulty: Difficulty) -> Double {
        bests["\(mode.rawValue).\(difficulty.rawValue)"] ?? 0
    }

    /// Best time for what is on screen: the menu selection, or the round being shown.
    var personalBest: Double {
        let showingRound = state != .idle && state != .calibrating
        return best(mode: showingRound ? roundMode : mode,
                    difficulty: showingRound ? roundDifficulty : difficulty)
    }

    var rank: String {
        let top = bests.values.max() ?? 0
        switch wins {
        case 25...: return "Living Statue"
        case 10...: return "Stone Cold"
        case 3...: return "Poker Face"
        case 1...: return "Certified"
        default: return top >= 8 ? "Straight Face" : (top >= 4 ? "Rookie" : "Giggler")
        }
    }

    var weekRecords: [RoundRecord] { history.filter { $0.day > today - 7 } }
    var isCalibrated: Bool { baseline != .zero }

    var hasPlayedDaily: Bool { dailyDay == today }
    var currentStreak: Int { dailyDay >= today - 1 ? dailyStreak : 0 }

    var dailySummary: ShareSummary {
        ShareSummary(heading: "Daily #\(dailyDay)", won: dailyWon, survived: dailySurvived,
                     length: GameMode.classic.length, cause: dailyCause, streak: currentStreak)
    }

    /// Summary for the round on the results screen.
    var shareSummary: ShareSummary {
        if isDailyRound { return dailySummary }
        let heading = roundMode == .classic
            ? roundDifficulty.title
            : "\(roundMode.title) \(roundDifficulty.title)"
        return ShareSummary(heading: heading, won: state == .won, survived: elapsed,
                            length: roundMode.length, cause: causeOfDeath, streak: 0)
    }

    private var activeThreshold: Float {
        (state == .countdown || state == .playing) ? roundDifficulty.threshold : difficulty.threshold
    }

    /// Day count shared by every player (day 1 is 1 Dec 2026), used as the daily seed and label.
    nonisolated static func dayNumber(for date: Date = Date()) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)) else { return 1 }
        let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day ?? 0
        return max(days, 0) + 1
    }

    // MARK: Setup

    func refreshDay() {
        let current = Self.dayNumber()
        if current != today { today = current }
    }

    func prepare() async {
        refreshDay()
        guard isFaceTrackingSupported else { return }
        // .playback lets the voice lines play even when the ringer switch is silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        impact.prepare()
        notifier.prepare()
        await refreshCameraAccess()
    }

    func refreshCameraAccess() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAccess = .granted
        case .notDetermined:
            cameraAccess = await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
        default:
            cameraAccess = .denied
        }
    }

    // MARK: Face input

    func receive(_ raw: FaceReading) {
        sessionError = nil
        if isFaceVisible != raw.isTracked { isFaceVisible = raw.isTracked }

        // Results screens keep the meter frozen at the moment the round ended.
        guard state != .lost, state != .won else { return }

        guard raw.isTracked else {
            crackLevel = 0
            return
        }

        let now = CACurrentMediaTime()
        lastFaceSeen = now

        if state == .calibrating {
            calibrationSamples.append(raw)
            return
        }

        let strongest = raw.adjusted(by: baseline).strongest
        let level = Double(min(max(strongest.value / activeThreshold, 0), 1))
        crackLevel = level

        guard state == .playing else { return }
        peakCrack = max(peakCrack, level)
        let time = now - roundStart
        if time >= roundMode.length {
            win()
        } else if strongest.value > activeThreshold {
            crackLevel = 1
            lose(at: time, cause: strongest.cause)
        }
    }

    func sessionFailed(_ message: String) {
        abortRound()
        isFaceVisible = false
        sessionError = message
    }

    // MARK: Calibration

    /// Measures the player's relaxed face for a few seconds so natural quirks do not count against them.
    func startCalibration() {
        guard state == .idle, isFaceVisible else { return }
        roundTask?.cancel()
        notice = nil
        calibrationSamples = []
        calibrationProgress = 0
        state = .calibrating

        roundTask = Task { [weak self] in
            let start = CACurrentMediaTime()
            while !Task.isCancelled {
                guard let self, self.state == .calibrating else { return }
                let fraction = (CACurrentMediaTime() - start) / GameViewModel.calibrationLength
                self.calibrationProgress = min(fraction, 1)
                if fraction >= 1 {
                    self.finishCalibration()
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }

    func resetCalibration() {
        baseline = .zero
        defaults.removeObject(forKey: Keys.baseline)
        notice = "Calibration cleared."
    }

    private func finishCalibration() {
        roundTask?.cancel()
        state = .idle
        guard calibrationSamples.count >= 20 else {
            notice = "Calibration needs your face in view. Try again."
            return
        }
        let count = Float(calibrationSamples.count)
        func average(_ value: (FaceReading) -> Float) -> Float {
            min(calibrationSamples.map(value).reduce(0, +) / count, Baseline.cap)
        }
        let measured = Baseline(
            smile: average { $0.smile },
            brow: average { $0.browInnerUp },
            jaw: average { $0.jawOpen },
            cheek: average { $0.cheekPuff }
        )
        baseline = measured
        defaults.set([Double(measured.smile), Double(measured.brow),
                      Double(measured.jaw), Double(measured.cheek)], forKey: Keys.baseline)
        notice = "Calibrated. Your relaxed face now counts as zero."
        calibrationSamples = []
    }

    // MARK: Round flow

    func startRound(daily: Bool = false) {
        if daily && hasPlayedDaily { return }
        roundTask?.cancel()
        notice = nil
        isDailyRound = daily
        roundDifficulty = daily ? .normal : difficulty
        roundMode = daily ? .classic : mode
        speech.stopSpeaking(at: .immediate)
        elapsed = 0
        crackLevel = 0
        peakCrack = 0
        lastBeat = 0
        causeOfDeath = ""
        isNewBest = false
        newlyUnlocked = []
        activeDistraction = nil
        firedDistractions = 0
        scheduleGags(daily: daily)
        countdownValue = 3
        state = .countdown

        roundTask = Task { [weak self] in
            for value in stride(from: 3, through: 1, by: -1) {
                guard let self, !Task.isCancelled else { return }
                self.countdownValue = value
                AudioServicesPlaySystemSound(1057)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled else { return }
            self?.beginPlaying()

            while !Task.isCancelled {
                guard let self, self.state == .playing else { return }
                self.tick()
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
    }

    func returnToMenu() {
        roundTask?.cancel()
        speech.stopSpeaking(at: .immediate)
        activeDistraction = nil
        elapsed = 0
        crackLevel = 0
        state = .idle
    }

    /// Cancels an unfinished round or calibration (app backgrounded, phone call) without recording it.
    func abortRound() {
        guard state == .countdown || state == .playing || state == .calibrating else { return }
        returnToMenu()
    }

    // MARK: Scheduling

    /// Picks the gags and the moments they land. The daily round is built from the date alone,
    /// so every player gets exactly the same round.
    private func scheduleGags(daily: Bool) {
        let count = roundMode.gagTimes.count
        if daily {
            var generator = SeededGenerator(seed: UInt64(Self.dayNumber()) &* 0x2545_F491_4F6C_DD1D)
            var items = Distraction.pool
            for index in stride(from: items.count - 1, to: 0, by: -1) {
                let other = Int(generator.next() % UInt64(index + 1))
                items.swapAt(index, other)
            }
            queuedDistractions = Array(items.prefix(count))
            gagTimes = Self.schedule(for: roundMode, surprise: true, using: &generator)
        } else {
            queuedDistractions = drawDistractions(count)
            var generator = SystemRandomNumberGenerator()
            gagTimes = Self.schedule(for: roundMode, surprise: surpriseTiming, using: &generator)
        }
    }

    private static func schedule<G: RandomNumberGenerator>(
        for mode: GameMode, surprise: Bool, using generator: inout G
    ) -> [TimeInterval] {
        guard surprise else { return mode.gagTimes }
        var result: [TimeInterval] = []
        for base in mode.gagTimes {
            let unit = Double(generator.next() >> 11) / Double(1 << 53)
            let jitter = (unit * 2 - 1) * mode.jitter
            var time = max(1.5, base + jitter)
            if let last = result.last { time = max(time, last + mode.minGap) }
            result.append(min(time, mode.length - 1))
        }
        return result
    }

    /// Picks jokes the player has not heard yet, starting over once they run out.
    private func drawDistractions(_ needed: Int) -> [Distraction] {
        let seen = Set(defaults.stringArray(forKey: Keys.seenJokes) ?? [])
        var picks = Distraction.pool.filter { !seen.contains($0.headline) }.shuffled()
        if picks.count < needed {
            defaults.removeObject(forKey: Keys.seenJokes)
            let leftover = Set(picks.map { $0.headline })
            picks += Distraction.pool.filter { !leftover.contains($0.headline) }.shuffled()
        }
        return Array(picks.prefix(needed))
    }

    private func beginPlaying() {
        roundStart = CACurrentMediaTime()
        lastFaceSeen = roundStart
        state = .playing
        AudioServicesPlaySystemSound(1113)
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let time = now - roundStart

        // Hiding from the camera is not a strategy.
        let unseenFor = now - max(lastFaceSeen, roundStart)
        if unseenFor > Self.faceLostGrace {
            lose(at: min(time, roundMode.length), cause: "Face Left the Frame")
            return
        }

        if time >= roundMode.length {
            win()
            return
        }

        elapsed = time

        if firedDistractions < gagTimes.count, time >= gagTimes[firedDistractions] {
            fire(queuedDistractions[firedDistractions], at: now)
            firedDistractions += 1
        } else if activeDistraction != nil, now >= distractionExpiry {
            withAnimation(.easeIn(duration: 0.2)) { activeDistraction = nil }
        }

        heartbeat(now: now)
    }

    /// A pulse under the thumb that speeds up as the Crack-O-Meter fills.
    private func heartbeat(now: TimeInterval) {
        guard hapticsEnabled, crackLevel > 0.2 else { return }
        let interval = 0.95 - 0.7 * crackLevel
        guard now - lastBeat >= interval else { return }
        lastBeat = now
        let strength = CGFloat(0.35 + 0.65 * crackLevel)
        impact.impactOccurred(intensity: strength)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 130_000_000)
            self?.impact.impactOccurred(intensity: strength * 0.6)
        }
    }

    private func fire(_ distraction: Distraction, at now: TimeInterval) {
        distractionExpiry = now + roundMode.gagDuration
        withAnimation(.spring(response: 0.25, dampingFraction: 0.45)) {
            activeDistraction = distraction
        }
        if distraction.kind != .notification {
            withAnimation(.linear(duration: 0.7)) { shakeCount += 1 }
        }
        AudioServicesPlaySystemSound(distraction.soundID)
        if !isDailyRound {
            // Only jokes that actually played count as heard.
            let seen = defaults.stringArray(forKey: Keys.seenJokes) ?? []
            defaults.set(seen + [distraction.headline], forKey: Keys.seenJokes)
        }
        speech.stopSpeaking(at: .immediate)
        if !distraction.spokenLine.isEmpty {
            speak(distraction.spokenLine, pitch: distraction.pitch, rate: distraction.rate,
                  language: distraction.voiceLanguage)
        }
    }

    // MARK: Results

    private func lose(at time: TimeInterval, cause: String) {
        causeOfDeath = cause
        finish(survived: time, won: false)
        state = .lost
        AudioServicesPlaySystemSound(1053)
        if hapticsEnabled { notifier.notificationOccurred(.error) }
        speak("You cracked.", pitch: 0.6, rate: 0.42)
    }

    private func win() {
        finish(survived: roundMode.length, won: true)
        state = .won
        AudioServicesPlaySystemSound(1025)
        if hapticsEnabled { notifier.notificationOccurred(.success) }
        speak("Incredible. You are certified deadpan. Nobody is home.", pitch: 0.8, rate: 0.46)
    }

    private func finish(survived: TimeInterval, won: Bool) {
        roundTask?.cancel()
        speech.stopSpeaking(at: .immediate)
        activeDistraction = nil
        // Truncate to hundredths so a loss at 14.999s never reads as 15.00s.
        elapsed = (survived * 100).rounded(.down) / 100

        roundsPlayed += 1
        defaults.set(roundsPlayed, forKey: Keys.rounds)
        if won {
            wins += 1
            defaults.set(wins, forKey: Keys.wins)
        }

        recordBest()
        recordDailyIfNeeded(won: won)
        recordHistory(won: won)
        evaluateAchievements(won: won)
    }

    private func recordBest() {
        let key = "\(roundMode.rawValue).\(roundDifficulty.rawValue)"
        isNewBest = elapsed > (bests[key] ?? 0)
        guard isNewBest else { return }
        bests[key] = elapsed
        defaults.set(bests, forKey: Keys.bests)
    }

    private func recordDailyIfNeeded(won: Bool) {
        guard isDailyRound, !hasPlayedDaily else { return }
        dailyStreak = dailyDay == today - 1 ? dailyStreak + 1 : 1
        dailyDay = today
        dailySurvived = elapsed
        dailyWon = won
        dailyCause = won ? "" : causeOfDeath
        longestStreak = max(longestStreak, dailyStreak)
        defaults.set(dailyDay, forKey: Keys.dailyDay)
        defaults.set(dailySurvived, forKey: Keys.dailySurvived)
        defaults.set(dailyWon, forKey: Keys.dailyWon)
        defaults.set(dailyCause, forKey: Keys.dailyCause)
        defaults.set(dailyStreak, forKey: Keys.dailyStreak)
        defaults.set(longestStreak, forKey: Keys.longestStreak)
    }

    private func recordHistory(won: Bool) {
        history.append(RoundRecord(
            day: Self.dayNumber(), survived: elapsed, length: roundMode.length, won: won,
            cause: won ? "" : causeOfDeath, daily: isDailyRound, mode: roundMode.rawValue,
            hardcore: roundDifficulty == .hardcore
        ))
        if history.count > Self.historyLimit {
            history.removeFirst(history.count - Self.historyLimit)
        }
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: Keys.history)
        }
        if !won {
            causeCounts[causeOfDeath, default: 0] += 1
            defaults.set(causeCounts, forKey: Keys.causes)
        }
    }

    private func evaluateAchievements(won: Bool) {
        var earned: [String] = []
        func check(_ id: String, _ condition: Bool) {
            if condition && !unlocked.contains(id) { earned.append(id) }
        }

        check("firstWin", won)
        check("hardWin", won && roundDifficulty == .hardcore)
        check("chaosWin", won && roundMode == .chaos)
        check("enduranceWin", won && roundMode == .endurance)
        check("dailyWin", won && isDailyRound)
        check("streak3", isDailyRound && dailyStreak >= 3)
        check("streak7", isDailyRound && dailyStreak >= 7)
        check("dead10", elapsed >= 10)
        check("deadInside", won && peakCrack < 0.5)
        check("premature", !won && elapsed < (gagTimes.first ?? 3))
        check("closeCall", !won && roundMode.length - elapsed < 1)
        check("rounds25", roundsPlayed >= 25)
        check("rounds100", roundsPlayed >= 100)
        check("allKillers", Achievement.expressionCauses.allSatisfy { (causeCounts[$0] ?? 0) > 0 })

        newlyUnlocked = Achievement.all.filter { earned.contains($0.id) }
        guard !earned.isEmpty else { return }
        unlocked.formUnion(earned)
        defaults.set(Array(unlocked), forKey: Keys.unlocked)
    }

    private func speak(_ text: String, pitch: Float, rate: Float, language: String = "en-US") {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language) ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.pitchMultiplier = pitch
        utterance.rate = rate
        utterance.volume = 1
        speech.speak(utterance)
    }
}
