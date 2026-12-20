import AppKit
import LintlessCore
import Observation
import SwiftUI

@Observable
final class SecurityModel {
    private(set) var findings: [Finding] = []
    private(set) var isScanning = false
    private(set) var scannedAt: Date?
    var message: String?
    private var ignored: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "ignoredFindings") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "ignoredFindings") }
    }

    var visible: [Finding] {
        findings.filter { !ignored.contains($0.executable.isEmpty ? $0.name : $0.executable) }
            .sorted { $0.severity > $1.severity }
    }

    var highCount: Int { visible.filter { $0.severity == .high }.count }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        message = nil
        Task {
            async let processes = SecurityScanner.scanProcesses()
            let items = await LaunchItems.list()
            let launch = await SecurityScanner.scanLaunchItems(items)
            findings = await processes + launch
            scannedAt = Date()
            isScanning = false
        }
    }

    func ignore(_ finding: Finding) {
        ignored.insert(finding.executable.isEmpty ? finding.name : finding.executable)
        findings = findings.map { $0 }
    }

    func quit(_ finding: Finding, force: Bool) {
        guard case .process(let pid) = finding.kind else { return }
        if SecurityScanner.terminate(pid: pid, force: force) {
            findings.removeAll { $0.id == finding.id }
        } else {
            message = String(localized: "macOS refused to stop this process. It may belong to another user or to the system.")
        }
    }

    func trash(_ finding: Finding) {
        Task {
            var paths: [String] = []
            switch finding.kind {
            case .process(let pid):
                _ = SecurityScanner.terminate(pid: pid, force: false)
                if let range = finding.executable.range(of: ".app/") {
                    paths = [String(finding.executable[..<range.lowerBound]) + ".app"]
                } else {
                    paths = [finding.executable]
                }
            case .launchItem(let plist):
                if let item = await LaunchItems.list().first(where: { $0.path == plist }) {
                    _ = await LaunchItems.setEnabled(false, item: item)
                }
                paths = [plist] + (finding.executable.hasPrefix(FileScanner.home) ? [finding.executable] : [])
            }
            let items = paths.filter { !$0.isEmpty && FileScanner.exists($0) }.map { CleanItem(path: $0, size: 0) }
            let report = await Remover.remove(items)
            CleanHistory.record(report, source: "security")
            if let failure = report.failures.first {
                message = String(localized: "Could not move \(Format.path(failure.path)) to the Trash: \(failure.reason)")
            } else {
                findings.removeAll { $0.id == finding.id }
            }
        }
    }
}

struct SecurityView: View {
    @Bindable var model: SecurityModel
    @State private var pendingTrash: Finding?

    var body: some View {
        Group {
            if model.isScanning {
                ScanningView(message: String(localized: "Watching running processes and login items…"))
            } else if model.scannedAt == nil {
                ScanPrompt(symbol: SidebarItem.security.symbol, title: SidebarItem.security.title,
                           message: String(localized: "Looks for signs that something runs behind your back: crypto miners, programs pretending to be part of macOS, unsigned programs that keep the processor busy and login items that run scripts."),
                           accessNote: String(localized: "Reads the list of running processes and login items. Nothing leaves your Mac.")) { model.scan() }
            } else if model.visible.isEmpty {
                ContentUnavailableView {
                    Label("Nothing Unusual", systemImage: "checkmark.shield")
                } description: {
                    Text("No running process or login item matched a warning sign. macOS also checks apps itself with XProtect.")
                } actions: {
                    Button("Scan Again") { model.scan() }
                }
            } else {
                VStack(spacing: 0) {
                SectionHeader(value: "\(model.visible.count)", caption: String(localized: "items worth a look"),
                              detail: model.scannedAt.map { String(localized: "Scanned \(Format.relative($0))") })
                Divider()
                List {
                    if let message = model.message {
                        Text(message).foregroundStyle(.red).font(.callout)
                    }
                    ForEach(model.visible) { finding in
                        FindingRow(finding: finding, model: model) { pendingTrash = finding }
                    }
                    Section {
                        Text("These are warning signs, not proof. Lintless is not an antivirus. If you don't recognize a program, look up its name and folder before removing it.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
                }
            }
        }
        .navigationTitle(SidebarItem.security.title)
        .toolbar {
            RescanButton(isBusy: model.isScanning) { model.scan() }
        }
        .confirmationDialog("Move this item to the Trash?", isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Move to Trash", role: .destructive) { if let finding = pendingTrash { model.trash(finding) } }
        } message: {
            Text("Lintless stops it first, then moves its file to the Trash. System folders stay protected.")
        }
    }
}

struct FindingRow: View {
    @State private var pendingQuit: Bool?
    let finding: Finding
    let model: SecurityModel
    let trash: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: finding.severity == .high ? "exclamationmark.octagon.fill" : finding.severity == .medium ? "exclamationmark.triangle.fill" : "info.circle")
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 28)
                .accessibilityLabel(Text(severityText))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(ProcessNames.display(finding.name)).font(.headline)
                    Text(severityText).font(.caption.weight(.medium)).foregroundStyle(color)
                }
                Text(Format.path(finding.executable.isEmpty ? String(localized: "Unknown location") : finding.executable))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                ForEach(finding.reasons, id: \.self) { reason in
                    Label(text(for: reason), systemImage: "smallcircle.filled.circle")
                        .labelStyle(BulletLabelStyle())
                        .font(.callout)
                }
                Text(signingText).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if case .process = finding.kind {
                        Button("Quit…") { pendingQuit = false }
                        Button("Force Quit…") { pendingQuit = true }
                    }
                    if !finding.executable.isEmpty, FileScanner.exists(finding.executable) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: finding.executable)]) }
                    }
                    Button("Move to Trash…", role: .destructive, action: trash)
                    Spacer()
                    Button("I Trust It") { model.ignore(finding) }.buttonStyle(.link)
                }
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
        .confirmationDialog(pendingQuit == true ? String(localized: "Force quit \(finding.name)?") : String(localized: "Quit \(finding.name)?"),
                            isPresented: Binding(get: { pendingQuit != nil }, set: { if !$0 { pendingQuit = nil } })) {
            Button(pendingQuit == true ? String(localized: "Force Quit") : String(localized: "Quit"), role: pendingQuit == true ? .destructive : nil) {
                model.quit(finding, force: pendingQuit == true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pendingQuit == true ? "Force quitting stops it right away. Anything it hasn't saved is lost." : "It is asked to stop normally. It may start again if macOS or its app relaunches it.")
        }
        .padding(.vertical, 6)
    }

    private var color: Color {
        switch finding.severity {
        case .high: .red
        case .medium: .orange
        case .low: .secondary
        }
    }

    private var severityText: String {
        switch finding.severity {
        case .high: String(localized: "Likely a problem")
        case .medium: String(localized: "Worth a look")
        case .low: String(localized: "Probably fine")
        }
    }

    private var signingText: String {
        switch finding.signing?.kind {
        case .apple: String(localized: "Signed by Apple")
        case .developer(let team): team.isEmpty ? String(localized: "Signed by an identified developer") : String(localized: "Signed by an identified developer (\(team))")
        case .adHoc: String(localized: "Signed locally, no identified developer")
        case .unsigned: String(localized: "Not signed")
        case .invalid: String(localized: "Signature broken, the file was changed after signing")
        case nil: String(localized: "Signature unknown")
        }
    }

    private func text(for reason: Finding.Reason) -> String {
        switch reason {
        case .minerName(let name): String(localized: "Its name matches a known crypto miner (\(name)).")
        case .impersonatesSystem(let name): String(localized: "It is named like the macOS process \(name) but runs from somewhere else.")
        case .runsFromTemporaryFolder: String(localized: "It runs from a temporary or shared folder, where regular apps don't live.")
        case .runsFromHiddenFolder: String(localized: "It runs from a hidden folder in your home.")
        case .deletedWhileRunning: String(localized: "Its file was deleted while it keeps running.")
        case .unsignedHeavyCPU(let cpu): String(localized: "It is not signed and uses \(cpu) % of a processor core.")
        case .unsigned: String(localized: "It is not signed by an identified developer.")
        case .heavyBackgroundCPU(let cpu): String(localized: "It works in the background at \(cpu) % of a processor core.")
        case .launchesScript: String(localized: "It starts a script that downloads or decodes something at login.")
        case .fakeAppleLabel: String(localized: "Its name starts with com.apple but it does not come from Apple.")
        case .keepsRestarting: String(localized: "macOS restarts it every time it stops.")
        }
    }
}

struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").foregroundStyle(.secondary)
            configuration.title
        }
    }
}
