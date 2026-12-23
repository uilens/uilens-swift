// What scripts/e2e-desktop.sh cannot ask from the shell: how many windows a process shows, and a
// normal quit, which unlike a signal lets the application clean up. Needs no privacy permission.
// Usage: swift scripts/app-control.swift windows|quit <pid>
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3, let pid = Int32(arguments[2]) else { exit(64) }
switch arguments[1] {
case "windows":
    let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    print(windows.filter { window in
        let height = (window[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0
        // Layer 0 and a real height leave out the menu bar and helper surfaces.
        return window[kCGWindowOwnerPID as String] as? Int32 == pid && window[kCGWindowLayer as String] as? Int == 0 && height > 100
    }.count)
case "quit":
    guard let app = NSRunningApplication(processIdentifier: pid) else { exit(1) }
    exit(app.terminate() ? 0 : 1)
default: exit(64)
}
