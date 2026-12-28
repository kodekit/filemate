import AppKit
import FileMateCore
import SwiftUI

@main
struct FileMateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("FileMate", id: MainWindow.id) {
            MainWindow()
                .environment(model)
                .frame(minWidth: 980, minHeight: 600)
        }
        .defaultSize(width: 1160, height: 720)
        // The app delegate opens the window, so that a start at login stays in the background.
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands { AppCommands(model: model) }

        MenuBarExtra {
            MenuBarMenu().environment(model)
        } label: {
            Image(systemName: model.preferences.isPaused ? "pause.circle" : "folder.badge.gearshape")
                .accessibilityLabel(model.preferences.isPaused ? "FileMate, paused" : "FileMate, automation on")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// SwiftUI only hands out this action inside views and menus. `AppCommands` stores it here.
    static var openWindowAction: OpenWindowAction?

    static func openWindow() {
        // Without a window, FileMate has no Dock icon. It has to be back before the window opens.
        NSApp.setActivationPolicy(.regular)
        openWindowAction?(id: MainWindow.id)
        NSApp.activate()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
        if Self.wasLaunchedAtLogin {
            NSApp.setActivationPolicy(.accessory)
        } else {
            // The menus, and with them the action, are ready one turn later.
            DispatchQueue.main.async { Self.openWindow() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Self.openWindow() }
        return false
    }

    /// True when macOS started the app as a login item.
    private static var wasLaunchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

private struct MenuBarMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Text(model.statusLine)
        if let entry = model.activity.first {
            Text("Last: \(entry.action.title), \(entry.fileName)")
        }
        Divider()
        Button("Open FileMate") { AppDelegate.openWindow() }
        Button(model.preferences.isPaused ? "Resume Automation" : "Pause Automation") { model.togglePause() }
        Divider()
        Button("Settings…") {
            model.go(to: .settings)
            AppDelegate.openWindow()
        }
        Button("Quit FileMate") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

private struct AppCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = AppDelegate.openWindowAction = openWindow
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                model.go(to: .settings)
                AppDelegate.openWindow()
            }
            .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Rule") { model.addRule() }
                .keyboardShortcut("n")
            Button("Add Folder…") { model.chooseFolder() }
                .keyboardShortcut("o")
        }
        // "before", because the group itself holds the system's Close command.
        CommandGroup(before: .saveItem) {
            Button("Save Rule") { model.requestSave() }
                .keyboardShortcut("s")
                .disabled(!model.isDirty)
        }
        CommandMenu("Rule") {
            Button("Dry Run…") { model.preview(isRun: false) }
                .keyboardShortcut("d")
                .disabled(model.draft == nil)
            Button("Run Now…") { model.preview(isRun: true) }
                .keyboardShortcut("r")
                .disabled(model.draft == nil)
            Divider()
            Button(model.preferences.isPaused ? "Resume Automation" : "Pause Automation") { model.togglePause() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
        }
    }
}
