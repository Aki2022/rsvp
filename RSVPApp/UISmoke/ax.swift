// Accessibility driver for the UI smoke test. Talks to one process by PID, so a second
// copy of the app can be tested while the owner's copy keeps running.
//
//   ax.swift <pid> dump                     print every window's elements
//   ax.swift <pid> windows                  print window titles
//   ax.swift <pid> press <label>            press the first button/menu item whose title or description is <label>
//   ax.swift <pid> menu <label>             open the menu bar extra and choose <label>
//   ax.swift <pid> text [title]             print all static text of the window titled [title] (default: front)
//   ax.swift <pid> value <label>            print the value of the first element whose title, description or identifier is <label>
//   ax.swift <pid> close [title]            close the window titled [title] (default: front)
//
// Exit codes: 0 ok, 1 not found, 2 usage or no Accessibility access, 3 the screen is locked.
//
// Exit 0 on success, 1 when the element is not found, 2 on usage errors.
import AppKit
import ApplicationServices

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}

func string(_ element: AXUIElement, _ name: String) -> String {
    (attribute(element, name) as? String) ?? ""
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

func walk(_ element: AXUIElement, depth: Int = 0, _ visit: (AXUIElement, Int) -> Bool) -> Bool {
    if visit(element, depth) { return true }
    for child in children(element) where walk(child, depth: depth + 1, visit) { return true }
    return false
}

func label(_ element: AXUIElement) -> String {
    let title = string(element, kAXTitleAttribute)
    if !title.isEmpty { return title }
    let description = string(element, kAXDescriptionAttribute)
    if !description.isEmpty { return description }
    return string(element, kAXIdentifierAttribute)
}

func windows(_ app: AXUIElement) -> [AXUIElement] {
    (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
}

func press(in root: AXUIElement, label wanted: String) -> Bool {
    walk(root) { element, _ in
        let role = string(element, kAXRoleAttribute)
        guard ["AXButton", "AXMenuItem", "AXCheckBox", "AXRadioButton", "AXLink", "AXPopUpButton"].contains(role),
              label(element) == wanted else { return false }
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }
}

let arguments = CommandLine.arguments
guard arguments.count >= 3, let pid = pid_t(arguments[1]) else {
    FileHandle.standardError.write("usage: ax.swift <pid> <command> [label]\n".data(using: .utf8)!)
    exit(2)
}
// A locked screen hides new windows from Accessibility, so every check would fail misleadingly.
if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
   (session["CGSSessionScreenIsLocked"] as? Bool) == true {
    FileHandle.standardError.write("the screen is locked\n".data(using: .utf8)!)
    exit(3)
}
guard AXIsProcessTrusted() else {
    FileHandle.standardError.write("accessibility access is not granted to this terminal\n".data(using: .utf8)!)
    exit(2)
}
let app = AXUIElementCreateApplication(pid)
let command = arguments[2]
let operand = arguments.count > 3 ? arguments[3] : ""

switch command {
case "windows":
    for window in windows(app) { print(string(window, kAXTitleAttribute)) }
case "dump":
    for window in windows(app) {
        print("WINDOW: \(string(window, kAXTitleAttribute))")
        _ = walk(window) { element, depth in
            let role = string(element, kAXRoleAttribute)
            let value = (attribute(element, kAXValueAttribute)).map { "\($0)" } ?? ""
            print(String(repeating: "  ", count: depth) + "\(role) [\(label(element))] \(value)")
            return false
        }
    }
case "text":
    let candidates = windows(app)
    guard let window = operand.isEmpty
        ? candidates.first
        : candidates.first(where: { string($0, kAXTitleAttribute) == operand }) else { exit(1) }
    _ = walk(window) { element, _ in
        if string(element, kAXRoleAttribute) == "AXStaticText", let value = attribute(element, kAXValueAttribute) as? String {
            print(value)
        }
        return false
    }
case "value":
    for window in windows(app) {
        var found: String?
        _ = walk(window) { element, _ in
            guard label(element) == operand, let value = attribute(element, kAXValueAttribute) else { return false }
            found = "\(value)"
            return true
        }
        if let found { print(found); exit(0) }
    }
    exit(1)
case "press":
    for window in windows(app) where press(in: window, label: operand) { exit(0) }
    FileHandle.standardError.write("not found: \(operand)\n".data(using: .utf8)!)
    exit(1)
case "menu":
    guard let extras = attribute(app, "AXExtrasMenuBar") else { exit(1) }
    let bar = extras as! AXUIElement
    guard let item = children(bar).first else { exit(1) }
    AXUIElementPerformAction(item, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.8)
    if press(in: item, label: operand) { exit(0) }
    // Close the menu before reporting failure.
    AXUIElementPerformAction(item, kAXCancelAction as CFString)
    FileHandle.standardError.write("menu item not found: \(operand)\n".data(using: .utf8)!)
    exit(1)
case "close":
    let closable = windows(app)
    guard let window = operand.isEmpty
        ? closable.first
        : closable.first(where: { string($0, kAXTitleAttribute) == operand }),
          let button = attribute(window, kAXCloseButtonAttribute) else { exit(1) }
    exit(AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success ? 0 : 1)
default:
    exit(2)
}
