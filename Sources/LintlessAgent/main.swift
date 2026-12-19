import Foundation
import LintlessCore

let now = Date()

if SharedSettings.bool(SharedSettings.historyEnabled, default: true) {
    var history = UsageHistory.load()
    let interval = TimeInterval(SharedSettings.int(SharedSettings.sampleMinutes, default: 5) * 60)
    if history.lastSample.map({ now.timeIntervalSince($0) >= interval - 30 }) ?? true {
        history.record(ProcessSampler.sample(), at: now, retentionDays: SharedSettings.int(SharedSettings.retentionDays, default: 7))
        try? history.save()
    }
}

if SharedSettings.bool(SharedSettings.reminderEnabled, default: true) {
    let days = Double(SharedSettings.int(SharedSettings.reminderIntervalDays, default: 7))
    if let last = SharedSettings.date(SharedSettings.lastReminder) {
        if now.timeIntervalSince(last) >= days * 86_400 {
            SharedSettings.set(now, for: SharedSettings.lastReminder)
            let app = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            if app.pathExtension == "app" {
                _ = Shell.runBlocking("/usr/bin/open", ["-g", "-j", "-a", app.path, "--args", "--reminder"])
            }
        }
    } else {
        SharedSettings.set(now, for: SharedSettings.lastReminder)
    }
}
