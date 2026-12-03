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
                    soundID: 1021, tint: .cyan, pitch: 0.7, rate: 0.40)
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
    @Published private(set) var wins: Int
    @Published var difficulty: Difficulty {
        didSet { defaults.set(difficulty.rawValue, forKey: Keys.difficulty) }
    }

    let isFaceTrackingSupported = ARFaceTrackingConfiguration.isSupported

    var personalBest: Double { difficulty == .normal ? bestNormal : bestHardcore }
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
    }

    // MARK: Setup

    func prepare() async {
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
        crackLevel = Double(min(max(strongest.value / difficulty.threshold, 0), 1))

        guard state == .playing else { return }
        let time = now - roundStart
        if time >= Self.roundLength {
            win()
        } else if strongest.value > difficulty.threshold {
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

    func startRound() {
        roundTask?.cancel()
        speech.stopSpeaking(at: .immediate)
        elapsed = 0
        crackLevel = 0
        causeOfDeath = ""
        isNewBest = false
        activeDistraction = nil
        firedDistractions = 0
        queuedDistractions = Array(Distraction.pool.shuffled().prefix(Self.distractionTimes.count))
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
        speak(distraction.spokenLine, pitch: distraction.pitch, rate: distraction.rate)
    }

    private func lose(at time: TimeInterval, cause: String) {
        finish(survived: time, won: false)
        causeOfDeath = cause
        state = .lost
        AudioServicesPlaySystemSound(1053)
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        speak("You cracked.", pitch: 0.6, rate: 0.42)
    }

    private func win() {
        finish(survived: Self.roundLength, won: true)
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
        if difficulty == .normal {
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
