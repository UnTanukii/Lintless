import SwiftUI

enum Hints {
    static let key = "dismissedHints"

    static var dismissed: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func dismiss(_ id: String) {
        UserDefaults.standard.set(Array(dismissed.union([id])), forKey: key)
    }

    static func resetAll() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

struct HintBanner {
    let id: String
    let title: String
    let message: String
    var symbol = "lightbulb"
}

enum ModuleHint {
    static func view(for item: SidebarItem) -> HintBanner? {
        switch item {
        case .junk:
            HintBanner(id: "junk", title: String(localized: "Safe to clean regularly"),
                       message: String(localized: "Caches and logs grow back as apps run. Cleaning them once a month is plenty. Quit big apps like browsers first, they rebuild their cache faster when closed."))
        case .developer:
            HintBanner(id: "developer", title: String(localized: "Projects you touched recently stay unselected"),
                       message: String(localized: "Only folders of projects idle for the period set in Settings › Cleaning are selected. Each line says which command brings the folder back, like npm install or pnpm install."))
        case .largeFiles:
            HintBanner(id: "large", title: String(localized: "Nothing is selected for you"),
                       message: String(localized: "Big files are often installers, videos or disk images you no longer need. Use Quick Look from the context menu before deciding, or move them to an external drive instead."))
        case .duplicates:
            HintBanner(id: "duplicates", title: String(localized: "Check where each copy lives"),
                       message: String(localized: "Two identical files can both be needed, for example in two projects. Recommended Items selects every copy except the oldest one, but nothing is selected until you choose."))
        case .uninstaller:
            HintBanner(id: "uninstaller", title: String(localized: "Removes the app and what it left behind"),
                       message: String(localized: "Select an app to see its support files, caches and preferences. Items matched only by name stay unselected. Apps installed with Homebrew can also be removed with brew uninstall."))
        case .updates:
            HintBanner(id: "updates", title: String(localized: "Update one thing at a time"),
                       message: String(localized: "Homebrew updates run here. App Store apps open in the App Store, and apps that update themselves open so you can use their own update command."))
        case .loginItems:
            HintBanner(id: "login", title: String(localized: "Fewer items, faster login"),
                       message: String(localized: "Items that run all the time use memory and battery. Turn off the ones you don't recognize, nothing is deleted. Items whose app is gone can be moved to the Trash."))
        case .battery:
            HintBanner(id: "battery", title: String(localized: "Heat and full charge age a battery"),
                       message: String(localized: "Optimized Battery Charging and a charge limit both keep the battery below 100 % while plugged in. The advice below is based on this Mac's own readings."))
        case .energy:
            HintBanner(id: "energy", title: String(localized: "What drains the battery"),
                       message: String(localized: "Now shows the current draw of each app. Today and 7 Days add up what the background agent measured, so an app that stays busy in the background stands out."))
        case .network:
            HintBanner(id: "network", title: String(localized: "Who uses your connection"),
                       message: String(localized: "Useful on a hotspot or a metered plan. Sync and backup apps often top the list. Pause them while you are on mobile data."))
        case .diskMap:
            HintBanner(id: "diskmap", title: String(localized: "Click a block to open it"),
                       message: String(localized: "The bigger the block, the more space it takes. Right-click an item in the list to show it in Finder or move it to the Trash. Lintless refuses to remove system and personal folders."))
        case .security:
            HintBanner(id: "security", title: String(localized: "Warning signs, not a verdict"),
                       message: String(localized: "A fan that spins for no reason or a battery that drains fast can mean something runs in the background. Check each item before acting, and use I Trust It for tools you know."), symbol: "shield.lefthalf.filled")
        case .memory:
            HintBanner(id: "memory", title: String(localized: "Free memory is wasted memory"),
                       message: String(localized: "macOS fills RAM on purpose to keep apps fast. Worry only when the gauge turns orange or swap keeps growing. Then quit the apps at the top of the list or restart."), symbol: "memorychip")
        case .overview:
            HintBanner(id: "overview", title: String(localized: "Start here"),
                       message: String(localized: "Scan My Mac reads your disk, apps and activity, then lists what can be improved. Each section in the sidebar goes deeper. Look for this lightbulb at the top of every section for advice on using it."))
        }
    }
}

struct TipButton: View {
    let item: SidebarItem
    @Bindable var model: AppModel

    var body: some View {
        if let tip = ModuleHint.view(for: item) {
            let isNew = !model.seenTips.contains(tip.id)
            Button {
                model.showingTip.toggle()
            } label: {
                Label("Tip", systemImage: isNew ? "lightbulb.max.fill" : "lightbulb")
            }
            .foregroundStyle(isNew ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .help(tip.title)
            .popover(isPresented: $model.showingTip, arrowEdge: .bottom) {
                TipCard(tip: tip) { model.showingTip = false }
                    .onDisappear {
                        Hints.dismiss(tip.id)
                        model.seenTips = Hints.dismissed
                    }
            }
        }
    }
}

struct TipCard: View {
    let tip: HintBanner
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: tip.symbol)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(tip.title).font(.headline)
            }
            Text(tip.message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Got It", action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}
