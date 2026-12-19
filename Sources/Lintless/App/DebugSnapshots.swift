#if DEBUG
import AppKit
import SwiftUI

enum DebugSnapshots {
    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        if let look = env["LINTLESS_APPEARANCE"] { NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua) }
        if let section = env["LINTLESS_SECTION"].flatMap(SidebarItem.init(rawValue:)) {
            AppModel.shared.section = section
            if env["LINTLESS_SCAN"] != nil { AppModel.shared.rescanCurrent() }
        }
    }
}
#endif
