import SwiftUI

/// Commit’s interface palette and contribution graph colors.
public enum Theme {
    public static let background = Color(hex: "#1E1E1E")!
    public static let defaultHabitColorHex = "#FFFFFF"
    public static let foreground = Color(hex: defaultHabitColorHex)!
    public static let accentHex = "#305CDE"
    public static let accent = Color(hex: accentHex)!

    // The original default is present in saved habits from earlier releases.
    static let legacyHabitColorHex = "#39D353"

    public static func habitColorSelection(for hex: String) -> String {
        hex == legacyHabitColorHex ? defaultHabitColorHex : hex
    }

    public static func habitColor(for hex: String) -> Color {
        Color(hex: habitColorSelection(for: hex)) ?? foreground
    }

    public static let habitColorPresets: [String] = [
        defaultHabitColorHex,
        "#2F81F7", // blue
        "#A371F7", // purple
        "#F778BA", // pink
        "#FB8500", // orange
        "#E5534B", // red
        "#3FB950", // emerald
        "#8B949E", // graphite
    ]

    /// Empty cells use a faint layer of white over the charcoal canvas.
    private static let emptyCell = foreground.opacity(0.16)

    public static let lowMissColor = foreground.opacity(0.75)
    public static let mediumMissColor = foreground.opacity(0.52)
    public static let highMissColor = foreground.opacity(0.29)

    /// Colour for a contribution cell at `level` (0…4) given the chosen `accent`.
    public static func cellColor(level: Int, accent: Color) -> Color {
        switch level {
        case 0: return emptyCell.opacity(0.5)
        case 1: return accent.opacity(0.30)
        case 2: return accent.opacity(0.50)
        case 3: return accent.opacity(0.75)
        default: return accent
        }
    }

    // MARK: Graph colour scheme

    /// Colour for a day's cell under the chosen scheme.
    ///
    /// - `.githubGreen`: brighter cells indicate more habits completed.
    /// - `.informative`: cells get darker as a day crosses the configured missed-habit cutoffs.
    ///   A single habit uses the two endpoints. Future days, days with nothing scheduled, and
    ///   a single habit still due today use the neutral empty color.
    public static func cellColor(
        day: DayContribution,
        scheme: GraphColorScheme,
        accent: Color,
        singleHabit: Bool = false
    ) -> Color {
        guard day.isInRange else { return emptyCell.opacity(0.25) }

        switch scheme {
        case .githubGreen:
            return cellColor(level: day.level, accent: accent)

        case .informative:
            // Days with no assessed habits stay neutral.
            guard day.scheduled > 0 else { return emptyCell.opacity(0.5) }

            if singleHabit {
                // A habit still due today has time to be completed.
                if day.missed > 0 && Calendar.current.isDate(day.date, inSameDayAs: AppClock.now) {
                    return emptyCell.opacity(0.5)
                }
                return day.missed == 0 ? foreground : highMissColor
            }

            switch InformativeThresholds.current.category(forMissed: day.missed) {
            case .green:
                return day.missed == 0 ? foreground : lowMissColor
            case .yellow: return mediumMissColor
            case .red: return highMissColor
            }
        }
    }
}

/// How the contribution graph colours its cells. User-selectable in Settings.
public enum GraphColorScheme: String, CaseIterable, Identifiable, Sendable {
    /// Monochrome intensity by how much of the day was completed. Keep the original stored value.
    case githubGreen
    /// Shades by how many scheduled habits were missed that day.
    case informative

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .githubGreen: return "GitHub style"
        case .informative: return "Missed habits"
        }
    }

    public static let storageKey = "graphColorScheme"
}

/// Miss-count cutoffs for the aggregate graph. The names and keys come from the
/// original green, yellow, and red scale, so saved thresholds retain their meaning.
public struct InformativeThresholds: Sendable {
    public enum Category: Equatable, Sendable { case green, yellow, red }

    public static let yellowKey = "informativeYellowStartsAt"
    public static let redKey = "informativeRedStartsAt"
    public static let defaultYellow = 2
    public static let defaultRed = 4

    public let yellowStartsAt: Int
    public let redStartsAt: Int

    public init(yellowStartsAt: Int = defaultYellow, redStartsAt: Int = defaultRed) {
        self.yellowStartsAt = min(99, max(1, yellowStartsAt))
        self.redStartsAt = min(100, max(self.yellowStartsAt + 1, redStartsAt))
    }

    public static var current: Self {
        let defaults = CommitConstants.sharedDefaults
        return Self(
            yellowStartsAt: defaults.object(forKey: yellowKey) as? Int ?? defaultYellow,
            redStartsAt: defaults.object(forKey: redKey) as? Int ?? defaultRed
        )
    }

    public func category(forMissed missed: Int) -> Category {
        if missed >= redStartsAt { return .red }
        if missed >= yellowStartsAt { return .yellow }
        return .green
    }
}

public extension Color {
    /// Create a colour from a `#RRGGBB` or `#RRGGBBAA` hex string.
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard let value = UInt64(s, radix: 16) else { return nil }

        let r, g, b, a: Double
        switch s.count {
        case 6:
            r = Double((value & 0xFF0000) >> 16) / 255
            g = Double((value & 0x00FF00) >> 8) / 255
            b = Double(value & 0x0000FF) / 255
            a = 1
        case 8:
            r = Double((value & 0xFF000000) >> 24) / 255
            g = Double((value & 0x00FF0000) >> 16) / 255
            b = Double((value & 0x0000FF00) >> 8) / 255
            a = Double(value & 0x000000FF) / 255
        default:
            return nil
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}
