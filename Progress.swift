import Foundation

// MARK: - Game modes

enum GameMode: String, CaseIterable, Identifiable {
    case classic, chaos, endurance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Classic"
        case .chaos: return "Chaos"
        case .endurance: return "Endurance"
        }
    }

    var length: TimeInterval { self == .endurance ? 30 : 15 }

    /// When each gag lands, before any surprise-timing jitter.
    var gagTimes: [TimeInterval] {
        switch self {
        case .classic: return [3, 7, 11]
        case .chaos: return [2, 4, 6, 8, 10, 12, 14]
        case .endurance: return [3, 7, 11, 15, 19, 23, 27]
        }
    }

    /// How long a gag stays on screen.
    var gagDuration: TimeInterval { self == .chaos ? 1.7 : 2.4 }

    /// Largest random shift (seconds, either way) applied to a gag when surprise timing is on.
    var jitter: Double {
        switch self {
        case .classic: return 1.2
        case .chaos: return 0.35
        case .endurance: return 1.5
        }
    }

    /// Smallest gap between two gags, so they never pile on top of each other.
    var minGap: TimeInterval { self == .chaos ? 1.8 : 2.6 }

    var blurb: String {
        switch self {
        case .classic: return "15 seconds, 3 gags."
        case .chaos: return "15 seconds, 7 gags, one every 2 seconds."
        case .endurance: return "30 seconds, 7 gags. Stay numb."
        }
    }
}

// MARK: - History

struct RoundRecord: Codable {
    let day: Int
    let survived: Double
    let length: Double
    let won: Bool
    let cause: String
    let daily: Bool
    let mode: String
    let hardcore: Bool
}

struct PeriodStats {
    let rounds: Int
    let wins: Int
    /// Average share of the round survived, from 0 to 1.
    let averageFraction: Double

    init(_ records: [RoundRecord]) {
        rounds = records.count
        wins = records.filter { $0.won }.count
        let fractions = records.map { $0.length > 0 ? min($0.survived / $0.length, 1) : 0 }
        averageFraction = fractions.isEmpty ? 0 : fractions.reduce(0, +) / Double(fractions.count)
    }
}

// MARK: - Achievements

struct Achievement: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String

    static let all: [Achievement] = [
        Achievement(id: "firstWin", title: "Certified", detail: "Survive a full round.", symbol: "checkmark.seal.fill"),
        Achievement(id: "hardWin", title: "Iron Face", detail: "Survive a round on Hardcore.", symbol: "shield.lefthalf.filled"),
        Achievement(id: "chaosWin", title: "Chaos Controller", detail: "Survive a Chaos round.", symbol: "bolt.fill"),
        Achievement(id: "enduranceWin", title: "Marathon Mannequin", detail: "Survive an Endurance round.", symbol: "hourglass"),
        Achievement(id: "dailyWin", title: "Daily Driver", detail: "Survive a Daily Challenge.", symbol: "calendar"),
        Achievement(id: "streak3", title: "On a Roll", detail: "Play the daily 3 days in a row.", symbol: "flame.fill"),
        Achievement(id: "streak7", title: "Week of Nothing", detail: "Play the daily 7 days in a row.", symbol: "flame.circle.fill"),
        Achievement(id: "dead10", title: "Double Digits", detail: "Survive 10 seconds.", symbol: "10.circle.fill"),
        Achievement(id: "deadInside", title: "Dead Inside", detail: "Win without the meter passing 50%.", symbol: "moon.zzz.fill"),
        Achievement(id: "premature", title: "Premature", detail: "Crack before the first gag.", symbol: "exclamationmark.triangle.fill"),
        Achievement(id: "closeCall", title: "So Close", detail: "Crack with under a second to go.", symbol: "flag.checkered"),
        Achievement(id: "rounds25", title: "Regular", detail: "Play 25 rounds.", symbol: "repeat"),
        Achievement(id: "rounds100", title: "Obsessed", detail: "Play 100 rounds.", symbol: "infinity"),
        Achievement(id: "allKillers", title: "Full Collection", detail: "Lose to every kind of expression.", symbol: "trophy.fill")
    ]

    /// Expressions that count towards "Full Collection".
    static let expressionCauses = ["Smirk Detected", "Eyebrow Twitch", "Jaw Drop", "Cheek Puff"]
}

// MARK: - Custom gags

/// A joke the player wrote themselves.
struct CustomGag: Codable, Identifiable {
    let id: UUID
    let emoji: String
    let headline: String
    let line: String
}

// MARK: - Pass the phone

/// A few players taking turns on one phone, all facing the same gags.
struct PartyMatch {
    let players: Int
    let seed: UInt64
    var results: [Double] = []
    var causes: [String] = []

    var isOver: Bool { results.count >= players }
    var nextPlayer: Int { results.count + 1 }

    var winnerIndexes: [Int] {
        let best = results.max() ?? 0
        return results.indices.filter { results[$0] == best }
    }
}
