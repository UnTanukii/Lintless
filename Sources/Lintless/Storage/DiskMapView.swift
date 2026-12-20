import AppKit
import LintlessCore
import Observation
import SwiftUI

@Observable
final class DiskMapModel {
    private(set) var root: DiskNode?
    var current: DiskNode?
    private(set) var isScanning = false
    private(set) var scannedBytes: Int64 = 0
    var rootPath = FileScanner.home
    var pendingRemoval: DiskNode?
    private(set) var removalError: String?
    private var task: Task<Void, Never>?

    func scanIfNeeded() { if root == nil && !isScanning { scan() } }

    func scan() {
        task?.cancel()
        isScanning = true
        scannedBytes = 0
        let path = rootPath
        task = Task {
            let tree = await DiskTree.build(root: path, options: AppSettings.scanOptions) { bytes in
                Task { @MainActor in AppModel.shared.diskMap.scannedBytes = bytes }
            }
            guard !Task.isCancelled else { return }
            root = tree
            current = tree
            isScanning = false
        }
    }

    func cancel() {
        task?.cancel()
        isScanning = false
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: rootPath)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rootPath = url.path
        scan()
    }

    func open(_ node: DiskNode) {
        if node.isDirectory, !node.children.isEmpty { current = node }
    }

    var breadcrumb: [DiskNode] {
        var nodes: [DiskNode] = []
        var node = current
        while let value = node { nodes.insert(value, at: 0); node = value.parent }
        return nodes
    }

    func trash(_ node: DiskNode) {
        if case .refused(let reason) = SafetyGuard.check(node.path) {
            removalError = String(localized: "Lintless won't move this item: \(reason).")
            return
        }
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: node.path), resultingItemURL: nil)
            var report = RemovalReport()
            report.freed = node.size
            report.removed = [node.path]
            CleanHistory.record(report, source: "diskMap")
            DiskTree.remove(node)
            removalError = nil
            current = current.map { $0 }
        } catch {
            removalError = error.localizedDescription
        }
    }
}

struct DiskMapView: View {
    @Bindable var model: DiskMapModel
    @State private var hovered: UUID?
    @State private var revision = 0

    var body: some View {
        Group {
            if model.isScanning {
                ScanningView(message: String(localized: "Measuring \(Format.path(model.rootPath))… \(Format.bytes(model.scannedBytes))")) { model.cancel() }
            } else if let current = model.current {
                VStack(spacing: 0) {
                    breadcrumb
                    Divider()
                    HSplitView {
                        TreemapView(node: current, hovered: $hovered) { model.open($0) }
                            .id(revision)
                            .padding(12)
                            .frame(minWidth: 360)
                        childList(current)
                            .frame(minWidth: 260, idealWidth: 300, maxWidth: 420)
                    }
                }
            } else {
                ScanPrompt(symbol: SidebarItem.diskMap.symbol, title: SidebarItem.diskMap.title,
                           message: String(localized: "Measures every folder in your home folder and draws them by size, so the biggest ones stand out."),
                           accessNote: String(localized: "macOS may ask you to let Lintless read Desktop, Documents and Downloads. Lintless only reads them to measure what they hold.")) { model.scan() }
            }
        }
        .navigationTitle(SidebarItem.diskMap.title)
        .toolbar {
            ToolbarItem {
                Button("Choose Folder…", systemImage: "folder") { model.choose() }.help("Choose Folder")
            }
            ToolbarItem {
                Button("Scan Again", systemImage: "arrow.clockwise") { model.scan() }
                    .disabled(model.isScanning).help("Scan Again")
            }
        }
        .confirmationDialog("Move \(model.pendingRemoval?.name ?? "") to the Trash?", isPresented: Binding(
            get: { model.pendingRemoval != nil }, set: { if !$0 { model.pendingRemoval = nil } }
        )) {
            Button("Move to Trash", role: .destructive) {
                if let node = model.pendingRemoval { model.trash(node); revision += 1 }
            }
        } message: {
            Text("\(Format.bytes(model.pendingRemoval?.size ?? 0)). You can put it back from the Trash.")
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            ForEach(Array(model.breadcrumb.enumerated()), id: \.element.id) { index, node in
                if index > 0 { Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary) }
                Button(index == 0 ? Format.path(node.path) : node.name) { model.current = node }
                    .buttonStyle(.plain)
                    .foregroundStyle(node === model.current ? .primary : .secondary)
            }
            Spacer()
            if let current = model.current {
                Text(Format.bytes(current.size)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func childList(_ node: DiskNode) -> some View {
        List(node.children) { child in
            HStack(spacing: 8) {
                if child.isOther {
                    Image(systemName: "ellipsis.circle").frame(width: 20, height: 20).foregroundStyle(.secondary)
                } else {
                    FileIcon(path: child.path)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(child.isOther ? String(localized: "Smaller items") : child.name).lineLimit(1).truncationMode(.middle)
                    UsageBar(fraction: node.size > 0 ? Double(child.size) / Double(node.size) : 0)
                }
                Text(Format.bytes(child.size)).monospacedDigit().foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
            }
            .padding(.vertical, 2)
            .background(hovered == child.id ? Color.accentColor.opacity(0.08) : .clear)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.open(child) }
            .onHover { hovered = $0 ? child.id : nil }
            .contextMenu {
                if !child.isOther {
                    if child.isDirectory && !child.children.isEmpty { Button("Open") { model.open(child) } }
                    ItemMenu(path: child.path)
                    Divider()
                    Button("Move to Trash…", role: .destructive) { model.pendingRemoval = child }
                }
            }
        }
        .listStyle(.inset)
    }
}

struct TreemapView: View {
    let node: DiskNode
    @Binding var hovered: UUID?
    let open: (DiskNode) -> Void

    private static let palette: [Color] = [.blue, .teal, .green, .orange, .pink, .indigo, .mint, .brown]

    var body: some View {
        GeometryReader { proxy in
            let rects = Treemap.layout(sizes: node.children.map { Double($0.size) }, in: CGRect(origin: .zero, size: proxy.size))
            ZStack(alignment: .topLeading) {
                ForEach(rects, id: \.index) { placed in
                    let child = node.children[placed.index]
                    let rect = placed.rect.insetBy(dx: 1.5, dy: 1.5)
                    tile(child, index: placed.index, rect: rect)
                        .frame(width: max(0, rect.width), height: max(0, rect.height))
                        .offset(x: rect.minX, y: rect.minY)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Map of \(node.name) by size"))
    }

    private func tile(_ child: DiskNode, index: Int, rect: CGRect) -> some View {
        let color = child.isOther ? Color.gray : Self.palette[index % Self.palette.count]
        return RoundedRectangle(cornerRadius: min(8, min(rect.width, rect.height) / 4), style: .continuous)
            .fill(color.opacity(hovered == child.id ? 0.75 : 0.5))
            .overlay(alignment: .topLeading) {
                if rect.width > 70, rect.height > 34 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(child.isOther ? String(localized: "Smaller items") : child.name).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(Format.bytes(child.size)).font(.caption2).monospacedDigit()
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
                    .padding(6)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 ? child.id : nil }
            .onTapGesture { open(child) }
            .help("\(child.isOther ? String(localized: "Smaller items") : child.name), \(Format.bytes(child.size))")
            .accessibilityElement()
            .accessibilityLabel(Text("\(child.isOther ? String(localized: "Smaller items") : child.name), \(Format.bytes(child.size))"))
            .accessibilityAddTraits(child.isDirectory ? .isButton : [])
    }
}
