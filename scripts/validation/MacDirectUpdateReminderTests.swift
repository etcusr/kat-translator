import Foundation

// Compile only with the isolated reminder test. No production app/preferences.
enum KatMacApp { nonisolated static var isHostingTests: Bool { true } }

@main struct MacDirectUpdateReminderTests {
    @MainActor static func main() {
        let suite = "org.openoffline.translator.mac.updatefixture.policy." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let p = MacUpdateReminderPolicy(defaults: defaults)
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let week: TimeInterval = 7 * 24 * 60 * 60
        precondition(MacUpdateReminderPolicy.interval == week)
        precondition(p.mayOffer(build: "2", background: true, now: now))
        p.deferBuild(build: "2", now: now)
        precondition(!p.mayOffer(build: "2", background: true, now: now.addingTimeInterval(24*60*60)))
        precondition(!p.mayOffer(build: "2", background: true, now: now.addingTimeInterval(week-1)))
        precondition(p.mayOffer(build: "2", background: true, now: now.addingTimeInterval(week)))
        precondition(p.mayOffer(build: "2", background: false, now: now))
        precondition(p.mayOffer(build: "3", background: true, now: now))
        let reread = MacUpdateReminderPolicy(defaults: UserDefaults(suiteName: suite)!)
        precondition(!reread.mayOffer(build: "2", background: true, now: now))
        reread.deferBuild(build: "3", now: now.addingTimeInterval(1))
        precondition(!reread.mayOffer(build: "2", background: true, now: now.addingTimeInterval(2)))
        precondition(!reread.mayOffer(build: "3", background: true, now: now.addingTimeInterval(week)))
        precondition(reread.mayOffer(build: "3", background: true, now: now.addingTimeInterval(week+1)))
        // An actual attention or further dismissal restarts that build's cooldown.
        reread.deferBuild(build: "2", now: now.addingTimeInterval(100))
        precondition(!reread.mayOffer(build: "2", background: true, now: now.addingTimeInterval(week)))
        precondition(reread.mayOffer(build: "2", background: true, now: now.addingTimeInterval(week+100)))
        // Clock moving backward should not trigger another prompt.
        precondition(!reread.mayOffer(build: "2", background: true, now: now.addingTimeInterval(-100)))
        print("Reminder policy PASS: 14 checks (fresh, persisted, exact 7-day boundary, per-build, manual bypass, later, clock rollback)")
    }
}
