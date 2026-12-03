import Foundation

struct Engagement: Codable {
    var total = 0
    var seen: [UUID: Set<UUID>] = [:]
    var milestones: Set<Int> = []
    var dismissed: Set<Int> = []
    var conversionBatches: Set<UUID> = []
    var conversionDays: Set<Date> = []
    var ratingVersions: Set<String> = []
    var lastRating: Date?
    var ratingPending: Bool?

    mutating func converted(_ batch: UUID, date: Date, calendar: Calendar = .current) {
        guard conversionBatches.insert(batch).inserted else { return }
        conversionDays.insert(calendar.startOfDay(for: date))
    }

    mutating func exported(batch: UUID, items: [UUID]) {
        var ids = seen[batch, default: []]
        let added = Set(items).subtracting(ids)
        guard !added.isEmpty else { return }
        ids.formUnion(added)
        seen[batch] = ids
        total += added.count
        for threshold in [100, 1000] where total >= threshold {
            milestones.insert(threshold)
        }
        ratingPending = true
    }

    mutating func takeRating(version: String, now: Date, calendar: Calendar = .current) -> Bool {
        guard ratingPending == true, conversionBatches.count >= 1,
              !ratingVersions.contains(version) else { return false }
        ratingPending = false
        ratingVersions.insert(version)
        lastRating = now
        return true
    }

    var visibleMilestones: [Int] { milestones.subtracting(dismissed).sorted(by: >) }
}
