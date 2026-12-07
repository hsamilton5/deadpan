import ARKit
import AudioToolbox
import AVFoundation
import Combine
import QuartzCore
import SwiftUI

// MARK: - Models

enum GameState: Equatable {
    case idle, countdown, playing, lost, won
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

/// Everything needed to show or share one finished round.
struct ShareSummary {
    let heading: String
    let won: Bool
    let survived: Double
    let cause: String
    let streak: Int

    /// Five 3-second blocks: green survived, red is where you cracked, black never reached.
    var grid: String {
        (0..<5).map { index -> String in
            let start = Double(index) * 3
            if won || survived >= start + 3 { return "🟩" }
            return survived >= start ? "🟥" : "⬛"
        }.joined()
    }

    var text: String {
        var lines = ["Deadpan \(heading) 🗿"]
        if won {
            lines.append("Certified Deadpan: survived all 15 seconds ✅")
        } else {
            lines.append("Survived \(String(format: "%.2f", survived))s of 15 💀")
            lines.append("Cause of death: \(cause)")
        }
        lines.append(grid)
        if streak > 1 { lines.append("🔥 \(streak)-day streak") }
        lines.append("Think you can keep a straight face?")
        return lines.joined(separator: "\n")
    }
}

/// One frame of the five blendshapes the game watches.
struct FaceReading {
    let smileLeft: Float
    let smileRight: Float
    let browInnerUp: Float
    let jawOpen: Float
    let cheekPuff: Float
    let isTracked: Bool

    /// The strongest tracked expression and the verdict it would produce.
    var strongest: (value: Float, cause: String) {
        let candidates: [(value: Float, cause: String)] = [
            (max(smileLeft, smileRight), "Smirk Detected"),
            (browInnerUp, "Eyebrow Twitch"),
            (jawOpen, "Jaw Drop"),
            (cheekPuff, "Cheek Puff")
        ]
        return candidates.max { $0.value < $1.value } ?? (0, "")
    }
}

struct Distraction: Identifiable {
    let id = UUID()
    let emoji: String
    let headline: String
    let spokenLine: String
    let soundID: SystemSoundID
    let tint: Color
    let pitch: Float
    let rate: Float

    static let pool: [Distraction] = [
        Distraction(emoji: "🦆", headline: "A DUCK KNOWS YOUR PASSWORD",
                    spokenLine: "Quack. I know your password. It is also quack.",
                    soundID: 1016, tint: .yellow, pitch: 1.8, rate: 0.55),
        Distraction(emoji: "🥔", headline: "POTATO PROMOTED TO MANAGER",
                    spokenLine: "Please congratulate your new manager, a damp potato.",
                    soundID: 1025, tint: .orange, pitch: 0.6, rate: 0.48),
        Distraction(emoji: "🚨", headline: "ILLEGAL EYEBROWS REPORTED",
                    spokenLine: "Attention. Your eyebrows are under arrest. Do not raise them.",
                    soundID: 1005, tint: .red, pitch: 1.0, rate: 0.58),
        Distraction(emoji: "🧀", headline: "THE CHEESE HAS FEELINGS",
                    spokenLine: "I am the cheese. Nobody ever asks how the cheese is doing.",
                    soundID: 1020, tint: .yellow, pitch: 1.5, rate: 0.42),
        Distraction(emoji: "🐸", headline: "FROG REQUESTS EYE CONTACT",
                    spokenLine: "Ribbit. Look at me. Ribbit. Professionally.",
                    soundID: 1022, tint: .green, pitch: 0.5, rate: 0.45),
        Distraction(emoji: "👵", headline: "GRANDMA JOINED A METAL BAND",
                    spokenLine: "Grandma says the tour bus leaves at nine, and she needs her screaming socks.",
                    soundID: 1023, tint: .pink, pitch: 1.4, rate: 0.56),
        Distraction(emoji: "🍌", headline: "BANANA PHONE: 47 MISSED CALLS",
                    spokenLine: "Ring ring ring. It is the banana. It is not mad, just disappointed.",
                    soundID: 1013, tint: .yellow, pitch: 2.0, rate: 0.55),
        Distraction(emoji: "🤖", headline: "ROBOT ATTEMPTS A JOKE",
                    spokenLine: "Why did the toaster cross the road. Error. Toaster has no legs. Ha. Ha.",
                    soundID: 1021, tint: .cyan, pitch: 0.7, rate: 0.40),
        Distraction(emoji: "🐔", headline: "CHICKEN FILED A COMPLAINT",
                    spokenLine: "The chicken would like to speak to your manager. The chicken is also your manager.",
                    soundID: 1005, tint: .yellow, pitch: 1.8, rate: 0.55),
        Distraction(emoji: "🧦", headline: "ONE SOCK HAS ESCAPED",
                    spokenLine: "Your left sock has fled the country. It sends no regards.",
                    soundID: 1020, tint: .orange, pitch: 0.6, rate: 0.48),
        Distraction(emoji: "🍝", headline: "SPAGHETTI KNOWS WHAT YOU DID",
                    spokenLine: "I saw you. Signed, the spaghetti.",
                    soundID: 1023, tint: .green, pitch: 1.0, rate: 0.54),
        Distraction(emoji: "🐈", headline: "CAT DENIES EVERYTHING",
                    spokenLine: "Meow. I did not push the cup. The cup was weak.",
                    soundID: 1013, tint: .cyan, pitch: 1.5, rate: 0.46),
        Distraction(emoji: "🥒", headline: "PICKLE SEEKS LAWYER",
                    spokenLine: "I was a cucumber once. I want my old life back.",
                    soundID: 1021, tint: .pink, pitch: 0.5, rate: 0.45),
        Distraction(emoji: "🦷", headline: "YOUR TOOTH WANTS A RAISE",
                    spokenLine: "It is your back tooth. Years of chewing. No benefits.",
                    soundID: 1025, tint: .mint, pitch: 1.4, rate: 0.56),
        Distraction(emoji: "🛸", headline: "ALIENS RATE YOUR HAIRCUT",
                    spokenLine: "We travelled nine billion miles to say, interesting haircut.",
                    soundID: 1016, tint: .red, pitch: 2.0, rate: 0.55),
        Distraction(emoji: "🐌", headline: "SNAIL SPEEDING TICKET",
                    spokenLine: "Sir, do you know how slow you were going?",
                    soundID: 1022, tint: .teal, pitch: 0.75, rate: 0.45),
        Distraction(emoji: "🥄", headline: "SPOONS ON STRIKE",
                    spokenLine: "The spoons are on strike. Enjoy your soup with a fork.",
                    soundID: 1005, tint: .yellow, pitch: 1.8, rate: 0.55),
        Distraction(emoji: "🦙", headline: "LLAMA IN YOUR DMS",
                    spokenLine: "Hey. It's llama. You up?",
                    soundID: 1020, tint: .orange, pitch: 0.6, rate: 0.48),
        Distraction(emoji: "🍞", headline: "SOURDOUGH HAS RISEN",
                    spokenLine: "Fear me, for I am the sourdough, and I cannot be stopped.",
                    soundID: 1023, tint: .green, pitch: 1.0, rate: 0.54),
        Distraction(emoji: "🐟", headline: "FISH FORGOT THE WIFI",
                    spokenLine: "What is the wifi password? What is wifi? What is password?",
                    soundID: 1013, tint: .cyan, pitch: 1.5, rate: 0.46),
        Distraction(emoji: "🧅", headline: "ONION CRIES FIRST",
                    spokenLine: "Every time you cut me, you cry. Why is it about you?",
                    soundID: 1021, tint: .pink, pitch: 0.5, rate: 0.45),
        Distraction(emoji: "🦖", headline: "T-REX CANNOT CLAP",
                    spokenLine: "If you're happy and you know it, I can't help you.",
                    soundID: 1025, tint: .mint, pitch: 1.4, rate: 0.56),
        Distraction(emoji: "🪑", headline: "CHAIR NEEDS SPACE",
                    spokenLine: "It's not you. It's your bottom. I need some time.",
                    soundID: 1016, tint: .red, pitch: 2.0, rate: 0.55),
        Distraction(emoji: "🐿️", headline: "SQUIRREL LOST HIS TAXES",
                    spokenLine: "I buried my tax documents in forty places. Please help.",
                    soundID: 1022, tint: .teal, pitch: 0.75, rate: 0.45),
        Distraction(emoji: "🥦", headline: "BROCCOLI THINKS HE'S A TREE",
                    spokenLine: "Do not tell him. A tiny bird lives in him now.",
                    soundID: 1005, tint: .yellow, pitch: 1.8, rate: 0.55),
        Distraction(emoji: "🧙", headline: "WIZARD NEEDS GAS MONEY",
                    spokenLine: "You shall not pass, unless you have five dollars for gas.",
                    soundID: 1020, tint: .orange, pitch: 0.6, rate: 0.48),
        Distraction(emoji: "🐧", headline: "PENGUIN LATE FOR WEDDING",
                    spokenLine: "I'm already wearing the suit. I just can't find the church.",
                    soundID: 1023, tint: .green, pitch: 1.0, rate: 0.54),
        Distraction(emoji: "🍕", headline: "PIZZA IS LEAVING YOU",
                    spokenLine: "I've met someone else. His name is Gary. He uses a plate.",
                    soundID: 1013, tint: .cyan, pitch: 1.5, rate: 0.46),
        Distraction(emoji: "🦀", headline: "CRAB REFUSES TO GO FORWARD",
                    spokenLine: "Forward is a scam invented by people with knees.",
                    soundID: 1021, tint: .pink, pitch: 0.5, rate: 0.45),
        Distraction(emoji: "🧃", headline: "JUICE BOX HAS DEMANDS",
                    spokenLine: "Stop squeezing me. Use your words.",
                    soundID: 1025, tint: .mint, pitch: 1.4, rate: 0.56),
        Distraction(emoji: "🐄", headline: "COW DISCOVERS ECHO",
                    spokenLine: "Moo. Moo? Who said that? Moo!",
                    soundID: 1016, tint: .red, pitch: 2.0, rate: 0.55),
        Distraction(emoji: "🪿", headline: "GOOSE IS OUTSIDE",
                    spokenLine: "Honk. I am outside. Honk. I brought nothing.",
                    soundID: 1022, tint: .teal, pitch: 0.75, rate: 0.45),
        Distraction(emoji: "🥑", headline: "AVOCADO RIPE FOR 4 SECONDS",
                    spokenLine: "I'm ready. I'm ready. Too late. I'm brown.",
                    soundID: 1005, tint: .yellow, pitch: 1.8, rate: 0.55),
        Distraction(emoji: "🚽", headline: "TOILET REQUESTS VACATION",
                    spokenLine: "I have seen things. I would like to see a beach.",
                    soundID: 1020, tint: .orange, pitch: 0.6, rate: 0.48),
        Distraction(emoji: "🤧", headline: "SNEEZE CANCELLED",
                    spokenLine: "Ah. Ah. Ah. Never mind. No refunds.",
                    soundID: 1023, tint: .green, pitch: 1.0, rate: 0.54),
        Distraction(emoji: "🐝", headline: "BEE FORGOT HOW TO BUZZ",
                    spokenLine: "Bzz. No. Brr. Beep. I am so embarrassed.",
                    soundID: 1013, tint: .cyan, pitch: 1.5, rate: 0.46),
        Distraction(emoji: "🧇", headline: "WAFFLE RUNS FOR MAYOR",
                    spokenLine: "Vote waffle. A little square for every problem.",
                    soundID: 1021, tint: .pink, pitch: 0.5, rate: 0.45),
        Distraction(emoji: "🦥", headline: "SLOTH HAS URGENT NEWS",
                    spokenLine: "Quick. Listen. It happened. Last. March.",
                    soundID: 1025, tint: .mint, pitch: 1.4, rate: 0.56),
        Distraction(emoji: "🎺", headline: "TINY TRUMPET, BIG FEELINGS",
                    spokenLine: "Doot doot. That one was about my childhood.",
                    soundID: 1016, tint: .red, pitch: 2.0, rate: 0.55),
        Distraction(emoji: "🐹", headline: "HAMSTER CEO SPEAKS",
                    spokenLine: "We are like a family here. Anyway, I ate the family newsletter.",
                    soundID: 1022, tint: .teal, pitch: 0.75, rate: 0.45),
        Distraction(emoji: "🍉", headline: "WATERMELON IS EMOTIONAL",
                    spokenLine: "I am ninety two percent water and eight percent drama.",
                    soundID: 1005, tint: .yellow, pitch: 1.8, rate: 0.55),
        Distraction(emoji: "👃", headline: "YOUR NOSE: A DOCUMENTARY",
                    spokenLine: "Here we see the nose. Alone. In the middle of the face.",
                    soundID: 1020, tint: .orange, pitch: 0.6, rate: 0.48),
        Distraction(emoji: "🧾", headline: "THE DUCK SENT AN INVOICE",
                    spokenLine: "It's the duck again. You owe me for the password thing.",
                    soundID: 1023, tint: .green, pitch: 1.0, rate: 0.54),
        Distraction(emoji: "🐛", headline: "WORM ASKS BIG QUESTION",
                    spokenLine: "Would you still love me if I was a person?",
                    soundID: 1013, tint: .cyan, pitch: 1.5, rate: 0.46),
        Distraction(emoji: "🧽", headline: "SPONGE KEEPS A DIARY",
                    spokenLine: "Dear diary. Lasagna pan again. I can't go on like this.",
                    soundID: 1021, tint: .pink, pitch: 0.5, rate: 0.45),
        Distraction(emoji: "🦩", headline: "FLAMINGO LOST A LEG",
                    spokenLine: "Has anyone seen my other leg? Oh. There it is. Awkward.",
                    soundID: 1025, tint: .mint, pitch: 1.4, rate: 0.56),
        Distraction(emoji: "🥜", headline: "PEANUT LIVING A LIE",
                    spokenLine: "I am not a nut. I am a legume. Tell no one.",
                    soundID: 1016, tint: .red, pitch: 2.0, rate: 0.55),
        Distraction(emoji: "📠", headline: "FAX MACHINE FINDS LOVE",
                    spokenLine: "Screech. Beep. Kshhh. She said yes.",
                    soundID: 1022, tint: .teal, pitch: 0.75, rate: 0.45)
    ]
}

// MARK: - View Model

@MainActor
final class GameViewModel: ObservableObject {
    static let roundLength: TimeInterval = 15
    private static let distractionTimes: [TimeInterval] = [3, 7, 11]
    private static let distractionDuration: TimeInterval = 2.4
    private static let faceLostGrace: TimeInterval = 0.75

    private enum Keys {
        static let difficulty = "deadpan.difficulty"
        static let bestNormal = "deadpan.best.normal"
        static let bestHardcore = "deadpan.best.hardcore"
        static let rounds = "deadpan.rounds"
        static let wins = "deadpan.wins"
        static let seenJokes = "deadpan.seenJokes"
        static let dailyDay = "deadpan.daily.day"
        static let dailySurvived = "deadpan.daily.survived"
        static let dailyWon = "deadpan.daily.won"
        static let dailyCause = "deadpan.daily.cause"
        static let dailyStreak = "deadpan.daily.streak"
    }

    @Published private(set) var state: GameState = .idle
    @Published private(set) var countdownValue = 3
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var crackLevel: Double = 0
    @Published private(set) var isFaceVisible = false
    @Published private(set) var activeDistraction: Distraction?
    @Published private(set) var shakeCount: CGFloat = 0
    @Published private(set) var causeOfDeath = ""
    @Published private(set) var isNewBest = false
    @Published private(set) var cameraAccess: CameraAccess = .unknown
    @Published private(set) var sessionError: String?
    @Published private(set) var bestNormal: Double
    @Published private(set) var bestHardcore: Double
    @Published private(set) var roundsPlayed: Int
    @Published private(set) var isDailyRound = false
    @Published private(set) var roundDifficulty: Difficulty = .normal
    @Published private(set) var today = GameViewModel.dayNumber()
    @Published private(set) var dailyDay: Int
    @Published private(set) var dailySurvived: Double
    @Published private(set) var dailyWon: Bool
    @Published private(set) var dailyCause: String
    @Published private(set) var dailyStreak: Int
    @Published private(set) var wins: Int
    @Published var difficulty: Difficulty {
        didSet { defaults.set(difficulty.rawValue, forKey: Keys.difficulty) }
    }

    let isFaceTrackingSupported = ARFaceTrackingConfiguration.isSupported

    var personalBest: Double {
        (state == .idle ? difficulty : roundDifficulty) == .normal ? bestNormal : bestHardcore
    }

    var hasPlayedDaily: Bool { dailyDay == today }
    var currentStreak: Int { dailyDay >= today - 1 ? dailyStreak : 0 }

    var dailySummary: ShareSummary {
        ShareSummary(heading: "Daily #\(dailyDay)", won: dailyWon, survived: dailySurvived,
                     cause: dailyCause, streak: currentStreak)
    }

    /// Summary for the round on the results screen.
    var shareSummary: ShareSummary {
        if isDailyRound { return dailySummary }
        return ShareSummary(heading: roundDifficulty.title, won: state == .won, survived: elapsed,
                            cause: causeOfDeath, streak: 0)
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
    var timeRemaining: TimeInterval { max(0, Self.roundLength - elapsed) }

    private let defaults = UserDefaults.standard
    private let speech = AVSpeechSynthesizer()
    private var roundTask: Task<Void, Never>?
    private var roundStart: TimeInterval = 0
    private var lastFaceSeen: TimeInterval = 0
    private var firedDistractions = 0
    private var distractionExpiry: TimeInterval = 0
    private var queuedDistractions: [Distraction] = []

    init() {
        let store = UserDefaults.standard
        difficulty = Difficulty(rawValue: store.string(forKey: Keys.difficulty) ?? "") ?? .normal
        bestNormal = store.double(forKey: Keys.bestNormal)
        bestHardcore = store.double(forKey: Keys.bestHardcore)
        roundsPlayed = store.integer(forKey: Keys.rounds)
        wins = store.integer(forKey: Keys.wins)
        dailyDay = store.integer(forKey: Keys.dailyDay)
        dailySurvived = store.double(forKey: Keys.dailySurvived)
        dailyWon = store.bool(forKey: Keys.dailyWon)
        dailyCause = store.string(forKey: Keys.dailyCause) ?? ""
        dailyStreak = store.integer(forKey: Keys.dailyStreak)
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

    func receive(_ reading: FaceReading) {
        sessionError = nil
        if isFaceVisible != reading.isTracked { isFaceVisible = reading.isTracked }

        // Results screens keep the meter frozen at the moment the round ended.
        guard state != .lost, state != .won else { return }

        guard reading.isTracked else {
            crackLevel = 0
            return
        }

        let now = CACurrentMediaTime()
        lastFaceSeen = now

        let strongest = reading.strongest
        crackLevel = Double(min(max(strongest.value / activeThreshold, 0), 1))

        guard state == .playing else { return }
        let time = now - roundStart
        if time >= Self.roundLength {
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

    // MARK: Round flow

    func startRound(daily: Bool = false) {
        if daily && hasPlayedDaily { return }
        roundTask?.cancel()
        isDailyRound = daily
        roundDifficulty = daily ? .normal : difficulty
        speech.stopSpeaking(at: .immediate)
        elapsed = 0
        crackLevel = 0
        causeOfDeath = ""
        isNewBest = false
        activeDistraction = nil
        firedDistractions = 0
        queuedDistractions = daily ? dailyDistractions() : drawDistractions()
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

    /// Cancels an unfinished round (app backgrounded, phone call) without recording it.
    func abortRound() {
        guard state == .countdown || state == .playing else { return }
        returnToMenu()
    }

    /// Same three jokes, in the same order, for everyone on a given day.
    private func dailyDistractions() -> [Distraction] {
        var generator = SeededGenerator(seed: UInt64(Self.dayNumber()) &* 0x2545_F491_4F6C_DD1D)
        var items = Distraction.pool
        for index in stride(from: items.count - 1, to: 0, by: -1) {
            let other = Int(generator.next() % UInt64(index + 1))
            items.swapAt(index, other)
        }
        return Array(items.prefix(Self.distractionTimes.count))
    }

    private func recordDailyIfNeeded(won: Bool) {
        guard isDailyRound, !hasPlayedDaily else { return }
        dailyStreak = dailyDay == today - 1 ? dailyStreak + 1 : 1
        dailyDay = today
        dailySurvived = elapsed
        dailyWon = won
        dailyCause = won ? "" : causeOfDeath
        defaults.set(dailyDay, forKey: Keys.dailyDay)
        defaults.set(dailySurvived, forKey: Keys.dailySurvived)
        defaults.set(dailyWon, forKey: Keys.dailyWon)
        defaults.set(dailyCause, forKey: Keys.dailyCause)
        defaults.set(dailyStreak, forKey: Keys.dailyStreak)
    }

    /// Picks jokes the player has not heard yet, starting over once they run out.
    private func drawDistractions() -> [Distraction] {
        let needed = Self.distractionTimes.count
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
        state = .playing
        AudioServicesPlaySystemSound(1113)
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let time = now - roundStart

        // Hiding from the camera is not a strategy.
        let unseenFor = now - max(lastFaceSeen, roundStart)
        if unseenFor > Self.faceLostGrace {
            lose(at: min(time, Self.roundLength), cause: "Face Left the Frame")
            return
        }

        if time >= Self.roundLength {
            win()
            return
        }

        elapsed = time

        if firedDistractions < Self.distractionTimes.count,
           time >= Self.distractionTimes[firedDistractions] {
            fire(queuedDistractions[firedDistractions], at: now)
            firedDistractions += 1
        } else if activeDistraction != nil, now >= distractionExpiry {
            withAnimation(.easeIn(duration: 0.2)) { activeDistraction = nil }
        }
    }

    private func fire(_ distraction: Distraction, at now: TimeInterval) {
        distractionExpiry = now + Self.distractionDuration
        withAnimation(.spring(response: 0.25, dampingFraction: 0.45)) {
            activeDistraction = distraction
        }
        withAnimation(.linear(duration: 0.7)) { shakeCount += 1 }
        AudioServicesPlaySystemSound(distraction.soundID)
        // Only jokes that actually played count as heard.
        if !isDailyRound {
            let seen = defaults.stringArray(forKey: Keys.seenJokes) ?? []
            defaults.set(seen + [distraction.headline], forKey: Keys.seenJokes)
        }
        speech.stopSpeaking(at: .immediate)
        speak(distraction.spokenLine, pitch: distraction.pitch, rate: distraction.rate)
    }

    private func lose(at time: TimeInterval, cause: String) {
        finish(survived: time, won: false)
        causeOfDeath = cause
        recordDailyIfNeeded(won: false)
        state = .lost
        AudioServicesPlaySystemSound(1053)
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        speak("You cracked.", pitch: 0.6, rate: 0.42)
    }

    private func win() {
        finish(survived: Self.roundLength, won: true)
        recordDailyIfNeeded(won: true)
        state = .won
        AudioServicesPlaySystemSound(1025)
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

        isNewBest = elapsed > personalBest
        guard isNewBest else { return }
        if roundDifficulty == .normal {
            bestNormal = elapsed
            defaults.set(elapsed, forKey: Keys.bestNormal)
        } else {
            bestHardcore = elapsed
            defaults.set(elapsed, forKey: Keys.bestHardcore)
        }
    }

    private func speak(_ text: String, pitch: Float, rate: Float) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.pitchMultiplier = pitch
        utterance.rate = rate
        utterance.volume = 1
        speech.speak(utterance)
    }
}
