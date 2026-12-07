import Foundation
import SwiftData

/// Shared mutations used by the app, the menu bar, and Shortcuts — so every path mutates
/// the same way: stamp `updatedAt` and use tombstones (`isDeleted`) for deletes.
///
/// Marked `@MainActor` because every caller (UI, AppIntents) runs on the main actor and
/// these touch the main `ModelContext`.
@MainActor
public enum HabitActions {

    /// Toggle whether `habit` is completed on `date` (defaults to today). Checking inserts a
    /// completion; un-checking **deletes** it so SwiftData refreshes the views — flipping a
    /// flag left the `completions` relationship unchanged, so the UI never updated.
    /// - Returns: `true` if the habit is now completed, `false` if it was un-completed.
    @discardableResult
    public static func toggleCompletion(
        for habit: Habit,
        on date: Date = AppClock.now,
        in context: ModelContext
    ) -> Bool {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)

        let nowCompleted: Bool
        if let existing = (habit.completions ?? []).first(where: {
            calendar.isDate($0.day, inSameDayAs: day)
        }) {
            if existing.isDeleted {
                // Legacy tombstone → re-complete it.
                existing.isDeleted = false
                existing.updatedAt = Date()
                nowCompleted = true
            } else {
                context.delete(existing)
                nowCompleted = false
            }
        } else {
            context.insert(HabitCompletion(day: day, habit: habit))
            nowCompleted = true
        }

        try? context.save()
        return nowCompleted
    }

    /// Insert a new habit at the end of the current ordering.
    @discardableResult
    public static func addHabit(
        name: String,
        iconName: String,
        colorHex: String = Theme.foregroundHex,
        schedule: Schedule,
        in context: ModelContext
    ) -> Habit {
        let nextOrder = (try? context.fetch(FetchDescriptor<Habit>()))?
            .map(\.sortOrder).max().map { $0 + 1 } ?? 0
        let habit = Habit(
            name: name,
            iconName: iconName,
            colorHex: colorHex,
            schedule: schedule,
            sortOrder: nextOrder
        )
        context.insert(habit)
        // Added mid-vacation: start it paused for the rest of the trip and register it, so
        // "resume all" releases it too instead of leaving it stranded.
        if var vacation = Vacation.activeRecord() {
            habit.pausedFrom = Calendar.current.startOfDay(for: AppClock.now)
            habit.pausedUntil = vacation.endsOn
            vacation.createdForHabitIDs.append(habit.id.uuidString)
            Vacation.record = vacation
        }
        try? context.save()
        return habit
    }

    /// Call after editing a habit's fields to stamp `updatedAt` and persist.
    public static func saveEdits(to habit: Habit, in context: ModelContext) {
        habit.updatedAt = Date()
        try? context.save()
    }

    /// Set/clear the archived flag.
    public static func setArchived(_ habit: Habit, archived: Bool, in context: ModelContext) {
        habit.isArchived = archived
        habit.updatedAt = Date()
        try? context.save()
    }

    /// Tombstone a habit and its completions so it disappears from active lists and graph history.
    public static func softDelete(_ habit: Habit, in context: ModelContext) {
        habit.isDeleted = true
        habit.updatedAt = Date()
        // Mark the relationship rows even when it was just populated in memory.
        for completion in habit.completions ?? [] where !completion.isDeleted {
            completion.isDeleted = true
            completion.updatedAt = Date()
        }
        try? context.save()
    }

    /// Pause (snooze) a habit until `until` (start of that day) — it hides from the Today list and
    /// its paused days don't count as missed. Auto-resumes once the date passes.
    public static func pause(_ habit: Habit, until: Date, in context: ModelContext) {
        let calendar = Calendar.current
        // Archive the window we're about to overwrite, so the days it covered stay neutral on the
        // graph instead of flipping back to misses.
        if let previous = habit.currentPauseSpan {
            habit.pauseHistory = PauseSpan.merged(habit.pauseHistory + [previous])
        }
        habit.pausedFrom = calendar.startOfDay(for: AppClock.now)
        habit.pausedUntil = calendar.startOfDay(for: until)
        habit.updatedAt = Date()
        try? context.save()
    }


    /// End a pause now. Truncates the window to `[pausedFrom, today)`, so the days already spent
    /// paused stay neutral while today counts again — resuming the same day you paused leaves an
    /// empty window, which is intentional: the habit is back on your list for today.
    public static func resume(_ habit: Habit, in context: ModelContext) {
        habit.pausedUntil = Calendar.current.startOfDay(for: AppClock.now)
        habit.updatedAt = Date()
        try? context.save()
    }

    // MARK: Pause all (vacation)

    /// Every habit the "pause all" family operates on: active ones only. Deliberately *not* the
    /// unfiltered fetch `addHabit` uses — pausing tombstones would bump their `updatedAt` and make
    /// them the winning side of a future sync merge.
    private static func activeHabits(in context: ModelContext) -> [Habit] {
        let descriptor = FetchDescriptor<Habit>(
            predicate: #Predicate { !$0.isArchived && !$0.isDeleted }
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Pause **every** active habit until `until` — vacation mode.
    ///
    /// Each habit is handled by how it stands right now, so the vacation never destroys an
    /// individual snooze:
    /// - already paused *past* `until` → left completely alone (no write at all);
    /// - already paused *before* `until` → only `pausedUntil` is extended, nothing is archived,
    ///   and the previous value is remembered so `resumeAll` can put it back;
    /// - otherwise → a normal `[today, until)` window, archiving any stale one exactly as
    ///   `pause(_:until:in:)` does.
    ///
    /// Calling this during a running vacation extends it and merges into the same record.
    /// - Returns: how many habits were paused or extended.
    @discardableResult
    public static func pauseAll(until: Date, in context: ModelContext) -> Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: AppClock.now)
        let end = calendar.startOfDay(for: until)
        // "Pause until today" would cover no days — same floor as PauseSheet's `in: tomorrow...`.
        guard end > today else { return 0 }

        var created: [String] = []
        var priors: [String: Date] = [:]
        var changed = 0

        for habit in activeHabits(in: context) {
            let id = habit.id.uuidString
            if habit.isPaused(asOf: AppClock.now), let existingUntil = habit.pausedUntil {
                let existing = calendar.startOfDay(for: existingUntil)
                // Already snoozed past the trip — leave it entirely alone.
                guard existing < end else { continue }
                // Extend in place: no window is archived, so ending early can't strand a stripe.
                priors[id] = existing
                habit.pausedUntil = end
            } else {
                if let previous = habit.currentPauseSpan {
                    habit.pauseHistory = PauseSpan.merged(habit.pauseHistory + [previous])
                }
                habit.pausedFrom = today
                habit.pausedUntil = end
                created.append(id)
            }
            habit.updatedAt = Date()
            changed += 1
        }

        if var existing = Vacation.activeRecord() {
            existing.endsOn = max(existing.endsOn, end)
            existing.createdForHabitIDs.append(contentsOf: created)
            // Never overwrite a remembered prior — the first one recorded is the true
            // pre-vacation value.
            for (id, prior) in priors where existing.extendedPriorUntil[id] == nil {
                existing.extendedPriorUntil[id] = prior
            }
            Vacation.record = existing
        } else {
            Vacation.record = VacationRecord(
                startedOn: today,
                endsOn: end,
                createdForHabitIDs: created,
                extendedPriorUntil: priors
            )
        }

        try? context.save()
        return changed
    }

    /// End the vacation now, restoring what each habit's pause was *before* it.
    ///
    /// Habits the vacation created a window for are truncated to `[from, today)` — identical to
    /// `resume`. Habits it merely extended get `max(prior, today)`, so a still-live individual
    /// snooze survives intact while one that expired mid-trip doesn't retroactively turn the
    /// vacation days into misses. Habits the vacation never touched aren't touched now either.
    ///
    /// With no record (reinstall, another device) this degrades to resuming every paused habit.
    /// - Returns: how many habits were resumed or restored.
    @discardableResult
    public static func resumeAll(in context: ModelContext) -> Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: AppClock.now)

        // `record`, not `activeRecord` — you must be able to unwind a vacation on its final day.
        guard let vacation = Vacation.record else {
            var count = 0
            for habit in activeHabits(in: context) where habit.isPaused(asOf: AppClock.now) {
                habit.pausedUntil = today
                habit.updatedAt = Date()
                count += 1
            }
            try? context.save()
            return count
        }

        let created = Set(vacation.createdForHabitIDs)
        var count = 0
        for habit in activeHabits(in: context) {
            let id = habit.id.uuidString
            if created.contains(id) {
                habit.pausedUntil = today
            } else if let prior = vacation.extendedPriorUntil[id] {
                habit.pausedUntil = max(calendar.startOfDay(for: prior), today)
            } else {
                continue
            }
            habit.updatedAt = Date()
            count += 1
        }

        Vacation.record = nil
        try? context.save()
        return count
    }

    /// Persist a new ordering: rewrite each habit's `sortOrder` to its index in `ordered`.
    public static func reorder(_ ordered: [Habit], in context: ModelContext) {
        for (index, habit) in ordered.enumerated() where habit.sortOrder != index {
            habit.sortOrder = index
            habit.updatedAt = Date()
        }
        try? context.save()
    }

    // MARK: Tester Mode session

    private static let testerSnapshotKey = "testerCompletionSnapshot"

    /// A stable "habitID|startOfDay" key so completions can be compared across a tester session.
    private static func completionKey(habitID: UUID, day: Date, calendar: Calendar) -> String {
        "\(habitID.uuidString)|\(Int(calendar.startOfDay(for: day).timeIntervalSinceReferenceDate))"
    }

    /// Snapshot the current (real) completion set when Tester Mode is turned on, so any
    /// check-offs made while testing can be fully reverted afterwards.
    public static func beginTesterSession(in context: ModelContext) {
        let calendar = Calendar.current
        let completions = (try? context.fetch(FetchDescriptor<HabitCompletion>())) ?? []
        let keys = completions.compactMap { c -> String? in
            guard !c.isDeleted, let habitID = c.habit?.id else { return nil }
            return completionKey(habitID: habitID, day: c.day, calendar: calendar)
        }
        CommitConstants.sharedDefaults.set(Array(Set(keys)), forKey: testerSnapshotKey)
    }

    /// Revert every completion change made since `beginTesterSession`: delete completions added
    /// while testing and restore ones that were un-checked, returning the store to the snapshot.
    /// No-op if there's no snapshot (Tester Mode was never started).
    public static func endTesterSession(in context: ModelContext) {
        guard let stored = CommitConstants.sharedDefaults.array(forKey: testerSnapshotKey) as? [String] else { return }
        let snapshot = Set(stored)
        let calendar = Calendar.current

        let habits = (try? context.fetch(FetchDescriptor<Habit>())) ?? []
        let habitsByID = Dictionary(habits.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { a, _ in a })

        let completions = (try? context.fetch(FetchDescriptor<HabitCompletion>())) ?? []
        var currentKeys = Set<String>()
        for c in completions where !c.isDeleted {
            guard let habitID = c.habit?.id else { continue }
            let key = completionKey(habitID: habitID, day: c.day, calendar: calendar)
            currentKeys.insert(key)
            if !snapshot.contains(key) {
                context.delete(c)            // added during testing → remove
            }
        }
        for key in snapshot where !currentKeys.contains(key) {
            let parts = key.split(separator: "|")
            guard parts.count == 2,
                  let habit = habitsByID[String(parts[0])],
                  let seconds = Int(parts[1]) else { continue }
            let day = Date(timeIntervalSinceReferenceDate: TimeInterval(seconds))
            context.insert(HabitCompletion(day: day, habit: habit))   // un-checked during testing → restore
        }

        CommitConstants.sharedDefaults.removeObject(forKey: testerSnapshotKey)
        try? context.save()
    }
}
