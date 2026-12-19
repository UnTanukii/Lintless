import AppKit
import LintlessCore
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum FileKind: String, CaseIterable, Identifiable, Sendable {
    case all, videos, archives, pictures, audio, documents, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .videos: String(localized: "Videos")
        case .archives: String(localized: "Archives & Disk Images")
        case .pictures: String(localized: "Pictures")
        case .audio: String(localized: "Audio")
        case .documents: String(localized: "Documents")
        case .other: String(localized: "Other")
        }
    }

    static func of(_ path: String) -> FileKind {
        let ext = (path as NSString).pathExtension.lowercased()
        guard let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .videos }
        if type.conforms(to: .archive) || type.conforms(to: .diskImage) || ["dmg", "iso", "pkg", "xip", "ipsw"].contains(ext) { return .archives }
        if type.conforms(to: .image) { return .pictures }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .pdf) || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet) || type.conforms(to: .text) { return .documents }
        return .other
    }
}

nonisolated enum FileAge: String, CaseIterable, Identifiable, Sendable {
    case any, sixMonths, year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: String(localized: "Any Date")
        case .sixMonths: String(localized: "Not Changed in 6 Months")
        case .year: String(localized: "Not Changed in a Year")
        }
    }

    func matches(_ date: Date?) -> Bool {
        switch self {
        case .any: true
        case .sixMonths: (date ?? .distantPast) < Date().addingTimeInterval(-182 * 86_400)
        case .year: (date ?? .distantPast) < Date().addingTimeInterval(-365 * 86_400)
        }
    }
}

extension CleanItem {
    var modifiedSort: Date { modified ?? .distantPast }
    var folder: String { Format.path((path as NSString).deletingLastPathComponent) }
}

struct LargeFilesList: View {
    @Bindable var model: CleanModel
    @State private var kind: FileKind = .all
    @State private var age: FileAge = .any
    @State private var sortOrder = [KeyPathComparator(\CleanItem.size, order: .reverse)]
    @State private var highlighted: Set<String> = []

    private var items: [CleanItem] { model.groups.flatMap(\.items) }

    private var kinds: [FileKind] {
        let present = Set(items.map { FileKind.of($0.path) })
        return FileKind.allCases.filter { $0 == .all || present.contains($0) }
    }

    private var visible: [CleanItem] {
        items.filter { (kind == .all || FileKind.of($0.path) == kind) && age.matches($0.modified) }
            .sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Kind", selection: $kind) {
                    ForEach(kinds) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Picker("Date", selection: $age) {
                    ForEach(FileAge.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            let rows = visible
            Table(rows, selection: $highlighted, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { item in
                    HStack(spacing: 8) {
                        Toggle("Select \(item.name)", isOn: Binding(get: { model.isSelected(item) }, set: { model.setSelected($0, item) }))
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                        FileIcon(path: item.path, size: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Text(item.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .help(item.path)
                }
                .width(min: 240, ideal: 380)
                TableColumn("Kind") { item in
                    Text(FileKind.of(item.path).title).foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 130)
                TableColumn("Modified", value: \.modifiedSort) { item in
                    Text(item.modified.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "").foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 110)
                TableColumn("Size", value: \.size) { item in
                    Text(Format.bytes(item.size)).monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 70, ideal: 90)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if ids.count == 1, let item = items.first(where: { $0.id == ids.first }) {
                    ItemMenu(path: item.path)
                }
            } primaryAction: { ids in
                if let id = ids.first { QuickLook.show(URL(fileURLWithPath: id)) }
            }
            .overlay {
                if rows.isEmpty {
                    ContentUnavailableView("No Files Match", systemImage: "line.3.horizontal.decrease.circle",
                                           description: Text("Try another kind or date."))
                }
            }

            Divider()
            HStack {
                Text("\(rows.count) files, \(Format.bytes(rows.reduce(0) { $0 + $1.size }))")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Select Shown Files") { rows.forEach { model.setSelected(true, $0) } }
                    .disabled(rows.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
    }
}

struct DuplicatesBrowser: View {
    @Bindable var model: CleanModel
    @State private var selectedSet: String?
    @State private var kept: [String: String] = [:]

    private func keptPath(_ group: CleanGroup) -> String? { kept[group.id] ?? group.items.first?.id }

    private var current: CleanGroup? {
        model.groups.first { $0.id == selectedSet } ?? model.groups.first
    }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { current?.id }, set: { selectedSet = $0 })) {
                ForEach(model.groups) { group in
                    DuplicateSetRow(group: group, removing: group.items.filter { model.isSelected($0) }.count)
                        .tag(group.id)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 340)

            Divider()

            if let group = current {
                DuplicateDetail(group: group, keptPath: keptPath(group), model: model) { path in
                    kept[group.id] = path
                    if let item = group.items.first(where: { $0.id == path }) { model.setSelected(false, item) }
                }
                .id(group.id)
            }
        }
        .onChange(of: model.selection) { _, selection in
            for group in model.groups {
                if let keep = keptPath(group), selection.contains(keep),
                   let item = group.items.first(where: { $0.id == keep }) {
                    model.setSelected(false, item)
                }
            }
        }
    }
}

struct DuplicateSetRow: View {
    let group: CleanGroup
    let removing: Int

    var body: some View {
        HStack(spacing: 10) {
            FileIcon(path: group.items.first?.path ?? "", size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(group.title ?? "").lineLimit(1).truncationMode(.middle)
                Text(removing > 0 ? String(localized: "\(group.items.count) copies, \(removing) to remove") : String(localized: "\(group.items.count) copies"))
                    .font(.caption)
                    .foregroundStyle(removing > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 8)
            Text(Format.bytes(group.items.dropFirst().reduce(0) { $0 + $1.size }))
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

struct DuplicateDetail: View {
    let group: CleanGroup
    let keptPath: String?
    @Bindable var model: CleanModel
    let keep: (String) -> Void

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Thumbnail(path: keptPath ?? group.items.first?.path ?? "", size: 88)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.title ?? "").font(.title3.weight(.semibold)).lineLimit(2)
                        Text("\(group.items.count) identical copies of \(Format.bytes(group.items.first?.size ?? 0))")
                            .foregroundStyle(.secondary)
                        Text("Lintless compared their content, not just their names.")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                ForEach(group.items) { item in
                    let isKept = item.id == keptPath
                    HStack(spacing: 10) {
                        if isKept {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).frame(width: 16)
                        } else {
                            Toggle("Remove \(item.name)", isOn: Binding(get: { model.isSelected(item) }, set: { model.setSelected($0, item) }))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                .frame(width: 16)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Text(item.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Text(isKept ? String(localized: "Kept, modified \(Format.relative(item.modified))") : String(localized: "Modified \(Format.relative(item.modified))"))
                                .font(.caption).foregroundStyle(isKept ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                        }
                        Spacer()
                        if !isKept {
                            Button("Keep This One") { keep(item.id) }
                                .controlSize(.small)
                        }
                    }
                    .help(item.path)
                    .contextMenu { ItemMenu(path: item.path) }
                }
            } header: {
                Text("Copies")
            } footer: {
                Text("One copy is always kept. Lintless keeps the oldest unless you pick another. Checked copies go to the Trash.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct Thumbnail: View {
    let path: String
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                FileIcon(path: path, size: size * 0.8)
            }
        }
        .frame(width: size, height: size)
        .task(id: path) {
            let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: size, height: size),
                                                       scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}
