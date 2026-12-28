// Uses FileMate's window through the accessibility interface, the way VoiceOver does. For the acceptance test.
//   ui click "Save"                  presses the first control with this name or value
//   ui choose "Extension" "Name"     opens a pop-up by name or value and picks an item
//   ui text                          prints every text and control in the window
import AppKit
import ApplicationServices

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, "AXChildren") as? [AXUIElement] ?? [] }
func role(_ element: AXUIElement) -> String { attribute(element, "AXRole") as? String ?? "" }
func words(_ element: AXUIElement) -> [String] {
    ["AXTitle", "AXDescription", "AXAttributedDescription", "AXValue"].compactMap {
        let value = attribute(element, $0)
        return value as? String ?? (value as? NSAttributedString)?.string
    }.filter { !$0.isEmpty }
}
func everything(in element: AXUIElement) -> [AXUIElement] { [element] + children(element).flatMap(everything) }
func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard AXIsProcessTrusted() else { fail("No permission to control the Mac.") }
guard let app = NSWorkspace.shared.runningApplications.last(where: { $0.bundleIdentifier == "com.kodekit.FileMate" }) else { fail("FileMate is not running.") }
let root = AXUIElementCreateApplication(app.processIdentifier)
AXUIElementSetMessagingTimeout(root, 5)

/// Sheets come first, because they cover the window.
func controls() -> [AXUIElement] {
    let all = (attribute(root, "AXWindows") as? [AXUIElement] ?? []).flatMap(everything)
    return all.filter { role($0) == "AXSheet" }.flatMap(everything) + all
}

switch arguments.first {
case "text":
    for element in controls() { print(role(element), words(element).joined(separator: " | ")) }
case "click", "choose":
    let pressable: Set = ["AXButton", "AXCheckBox", "AXMenuButton", "AXPopUpButton"]
    for _ in 0..<5 {
        if let element = controls().first(where: { pressable.contains(role($0)) && words($0).contains(arguments[1]) }) {
            AXUIElementPerformAction(element, "AXPress" as CFString)
            guard arguments[0] == "choose" else { exit(0) }
            for _ in 0..<5 {
                Thread.sleep(forTimeInterval: 1)
                if let item = everything(in: element).first(where: { role($0) == "AXMenuItem" && words($0).contains(arguments[2]) }) {
                    AXUIElementPerformAction(item, "AXPress" as CFString)
                    exit(0)
                }
            }
            fail("“\(arguments[1])” has no item “\(arguments[2])”.")
        }
        Thread.sleep(forTimeInterval: 1)
    }
    fail("There is no control “\(arguments[1])”.")
default: fail("Unknown command.")
}
