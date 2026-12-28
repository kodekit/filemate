import AppKit
import FileMateCore
import SwiftUI

@main
struct FileMateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.launch()

    var body: some Scene {
        Window("FileMate", id: MainWindow.id) {
            MainWindow()
                .environment(model)
                .frame(minWidth: 980, minHeight: 600)
        }
        .defaultSize(width: 1160, height: 720)
        // MenuBarLabel opens the window, so that a start at login stays in the background.
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands { AppCommands(model: model) }

        MenuBarExtra {
            MenuBarMenu().environment(model)
        } label: {
            MenuBarLabel().environment(model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by the menu bar item, the only view that exists for the whole life of the app.
    static var openWindow: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Self.openWindow?() }
        return true
    }

    /// True when macOS started the app as a login item.
    static var wasLaunchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

private struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var didStart = false

    var body: some View {
        Image(systemName: model.preferences.isPaused ? "pause.circle" : "folder.badge.gearshape")
            .accessibilityLabel(model.preferences.isPaused ? "FileMate, paused" : "FileMate, automation on")
            .onAppear {
                guard !didStart else { return }
                didStart = true
                let isLoginItem = AppDelegate.wasLaunchedAtLogin
                AppDelegate.openWindow = {
                    openWindow(id: MainWindow.id)
                    NSApp.activate()
                }
                model.start()
                if !isLoginItem { AppDelegate.openWindow?() }
            }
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
        Button("Open FileMate") { AppDelegate.openWindow?() }
        Button(model.preferences.isPaused ? "Resume Automation" : "Pause Automation") { model.togglePause() }
        Divider()
        Button("Settings…") {
            model.go(to: .settings)
            AppDelegate.openWindow?()
        }
        Button("Quit FileMate") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

private struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                model.go(to: .settings)
                AppDelegate.openWindow?()
            }
            .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("New Rule") { model.addRule() }
                .keyboardShortcut("n")
            Button("Add Folder…") { model.chooseFolder() }
                .keyboardShortcut("o")
        }
        CommandGroup(replacing: .saveItem) {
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
