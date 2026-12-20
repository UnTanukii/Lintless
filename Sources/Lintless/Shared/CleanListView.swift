import AppKit
import LintlessCore
import SwiftUI
import UniformTypeIdentifiers

struct CleanModuleView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: CleanModel
    let title: String
    let prompt: String
    var expandedByDefault = false
    var showsGroupDetail = true
    var accessNote: String? = String(localized: "macOS may ask you to let Lintless read some folders. Lintless only reads them to measure what they hold.")
    var selectMenu = true
    var content: ((CleanModel) -> AnyView)?

    var body: some View {
        Group {
            switch model.phase {
            case .idle:
                ScanPrompt(symbol: model.symbol, title: title, message: prompt, accessNote: accessNote) { model.scan() }
            case .scanning:
                ScanningView { model.cancel() }
            case .ready, .removing:
                if model.groups.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing to Clean", systemImage: "checkmark.circle")
                    } description: {
                        Text(model.report == nil ? String(localized: "Lintless found nothing here.") : removalSummary)
                    } actions: {
                        Button("Scan Again") { model.scan() }
                    }
                } else {
                    VStack(spacing: 0) {
                        SelectionHeader(model: model, selectMenu: selectMenu)
                        Divider()
                        if let content {
                            content(model)
                        } else {
                            CleanList(model: model, expandedByDefault: expandedByDefault, showsGroupDetail: showsGroupDetail)
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .toolbar { RescanButton(isBusy: model.phase == .scanning || model.phase == .removing) { model.scan() } }
        .confirmationDialog(confirmationTitle, isPresented: $model.confirmingRemoval) {
            Button(model.selectionHasPermanentRemoval ? String(localized: "Remove") : String(localized: "Move to Trash"), role: .destructive) {
                model.removeSelection()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.selectionHasPermanentRemoval
                 ? String(localized: "Files go to the Trash. Old package versions and simulators are removed by their own tools and can't be restored from the Trash.")
                 : String(localized: "You can put them back from the Trash until you empty it."))
        }
    }

    private var confirmationTitle: String {
        String(localized: "Remove \(model.selection.count) items (\(Format.bytes(model.selectedSize)))?")
    }

    private var removalSummary: String {
        String(localized: "\(Format.bytes(model.report?.freed ?? 0)) freed.")
    }
}

struct SelectionHeader: View {
    @Bindable var model: CleanModel
    var selectMenu = true

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Format.bytes(model.selectedSize))
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.2), value: model.selectedSize)
                Text("Selected out of \(Format.bytes(model.totalSize)) found in \(model.itemCount) items")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let date = model.scannedAt {
                    Text("Scanned \(Format.relative(date))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                if let report = model.report {
                    ReportLine(report: report)
                }
            }
            Spacer()
            if selectMenu {
                Menu("Select") {
                    Button("Recommended Items") { model.selectRecommended() }
                    Button("None") { model.selectNone() }
                }
                .fixedSize()
            } else if !model.selection.isEmpty {
                Button("Deselect All") { model.selectNone() }
            }
            Button {
                model.confirmingRemoval = true
            } label: {
                if model.phase == .removing {
                    ProgressView().controlSize(.small).padding(.horizontal, 24)
                } else {
                    Text("Move to Trash…")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.selection.isEmpty || model.phase == .removing)
            .keyboardShortcut(.delete, modifiers: .command)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }
}

struct ReportLine: View {
    let report: RemovalReport
    @State private var showingFailures = false

    var body: some View {
        HStack(spacing: 8) {
            Label("\(Format.bytes(report.freed)) freed", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            if !report.failures.isEmpty {
                Button("\(report.failures.count) items could not be removed") { showingFailures = true }
                    .buttonStyle(.link)
                    .popover(isPresented: $showingFailures) {
                        List(report.failures, id: \.path) { failure in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Format.path(failure.path)).font(.callout)
                                Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 420, height: 240)
                    }
            }
        }
        .font(.callout)
    }
}

struct CleanList: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: CleanModel
    let expandedByDefault: Bool
    let showsGroupDetail: Bool
    @State private var collapsed: Set<String> = []
    @State private var expanded: Set<String> = []

    var body: some View {
        List {
            ForEach(model.groups) { group in
                Section(isExpanded: binding(for: group.id)) {
                    ForEach(group.items) { item in
                        CleanRow(item: item, isOn: Binding(
                            get: { model.isSelected(item) },
                            set: { model.setSelected($0, item) }
                        ))
                        .contextMenu { ItemMenu(path: item.path, canExclude: item.isReversible) }
                    }
                } header: {
                    GroupHeader(group: group, model: model, showsDetail: showsGroupDetail)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { expandedByDefault ? !collapsed.contains(id) : expanded.contains(id) },
            set: { open in
                if expandedByDefault {
                    if open { collapsed.remove(id) } else { collapsed.insert(id) }
                } else {
                    if open { expanded.insert(id) } else { expanded.remove(id) }
                }
            }
        )
    }
}

struct GroupHeader: View {
    let group: CleanGroup
    @Bindable var model: CleanModel
    let showsDetail: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Toggle(sources: group.items.map { item in
                Binding(get: { model.isSelected(item) }, set: { model.setSelected($0, item) })
            }, isOn: \.self) { EmptyView() }
            .toggleStyle(.checkbox)
            .labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title ?? group.kind.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                if showsDetail {
                    Text(group.kind.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.bytes(group.size))
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text("\(group.items.count) items")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .textCase(nil)
    }
}

struct CleanRow: View {
    let item: CleanItem
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: $isOn) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel(item.name)
            FileIcon(path: item.path)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let note = item.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            Text(Format.bytes(item.size))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { isOn.toggle() }
        .help(item.path.hasPrefix("brew://") ? item.name : item.path)
    }

    private var title: String {
        guard let app = AppNames.name(forBundleID: item.name) else { return item.name }
        return "\(app) (\(item.name))"
    }

    private var subtitle: String {
        let location = item.path.hasPrefix("brew://") ? "Homebrew" : Format.path((item.path as NSString).deletingLastPathComponent)
        let date = Format.relative(item.modified)
        return date.isEmpty ? location : String(localized: "\(location), modified \(date)")
    }
}

struct ItemMenu: View {
    @Environment(AppModel.self) private var app
    let path: String
    var canExclude = true

    var body: some View {
        if !path.hasPrefix("brew://") {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            Button("Quick Look") { QuickLook.show(URL(fileURLWithPath: path)) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(path, forType: .string)
            }
            if canExclude {
                Divider()
                Button("Never Scan This Item") { app.excludeFromScans(path) }
            }
        }
    }
}

struct FileIcon: View {
    let path: String
    var size: CGFloat = 20

    var body: some View {
        Group {
            if path.hasPrefix("brew://") {
                Image(systemName: "shippingbox").foregroundStyle(.secondary)
            } else {
                Image(nsImage: IconCache.icon(for: path))
                    .resizable()
                    .interpolation(.high)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

enum IconCache {
    private static var icons: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage {
        let name = (path as NSString).lastPathComponent
        if let bundleID = AppNames.bundleID(in: name), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return cached("app:\(bundleID)") { NSWorkspace.shared.icon(forFile: url.path) }
        }
        let ext = (name as NSString).pathExtension.lowercased()
        if ext == "app" || FileScanner.isPackage(name) {
            return cached(path) { NSWorkspace.shared.icon(forFile: path) }
        }
        if ext.isEmpty || !name.contains(".") {
            return cached("folder") { NSWorkspace.shared.icon(for: .folder) }
        }
        return cached("ext:\(ext)") { NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data) }
    }

    private static func cached(_ key: String, _ make: () -> NSImage) -> NSImage {
        if let icon = icons[key] { return icon }
        let icon = make()
        icons[key] = icon
        return icon
    }
}

enum AppNames {
    private static var names: [String: String?] = [:]

    static func bundleID(in name: String) -> String? {
        AppInventory.bundleIdentifier(fromFileName: name)
    }

    static func name(forBundleID text: String) -> String? {
        guard let id = bundleID(in: text) else { return nil }
        if let cached = names[id] { return cached }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { $0.deletingPathExtension().lastPathComponent }
        names[id] = name
        return name
    }
}

struct ScanPrompt: View {
    let symbol: String
    let title: String
    let message: String
    var buttonTitle = String(localized: "Scan")
    var accessNote: String?
    let action: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            VStack(spacing: 10) {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                if let accessNote {
                    Label(accessNote, systemImage: "lock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420)
                }
            }
        }
    }
}

struct ScanningView: View {
    var message = String(localized: "Scanning…")
    var cancel: (() -> Void)?
    @State private var started = Date()

    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text(message).foregroundStyle(.secondary)
            TimelineView(.periodic(from: started, by: 1)) { context in
                Text(Duration.seconds(context.date.timeIntervalSince(started)).formatted(.time(pattern: .minuteSecond)))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            if let cancel {
                Button("Stop", action: cancel)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SectionHeader<Trailing: View>: View {
    let value: String
    let caption: String
    var detail: String?
    var padded = true
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(value)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(caption).font(.callout).foregroundStyle(.secondary)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, padded ? 20 : 0)
        .padding(.vertical, padded ? 16 : 4)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(value: String, caption: String, detail: String? = nil, padded: Bool = true) {
        self.init(value: value, caption: caption, detail: detail, padded: padded) { EmptyView() }
    }
}

struct RescanButton: ToolbarContent {
    let isBusy: Bool
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem {
            Button("Scan Again", systemImage: "arrow.clockwise", action: action)
                .disabled(isBusy)
                .help("Scan Again")
        }
    }
}
