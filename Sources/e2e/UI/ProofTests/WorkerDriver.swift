import AppKit
import XCTest

/// An element or a point that takes pointer input.
@MainActor private protocol PointerTarget {
    func click()
    func rightClick()
    func hover()
    func scroll(byDeltaX deltaX: CGFloat, deltaY: CGFloat)
}

extension XCUIElement: PointerTarget {}
extension XCUICoordinate: PointerTarget {}

final class WorkerDriver: XCTestCase {
    private struct Config: Decodable {
        let appPath: String?
        let bundle: String?
        let args: [String]
        let idle: Int
    }

    @MainActor func testDriveWorkerDesktop() throws {
        let fm = FileManager.default
        let active = URL(fileURLWithPath: "/tmp/e2e-ui-\(getuid())/active")
        let directory = active.resolvingSymlinksInPath().standardizedFileURL
        let data = try Data(contentsOf: directory.appendingPathComponent("config"))
        let config = try JSONDecoder().decode(Config.self, from: data)
        let abort = directory.appendingPathComponent("abort")
        if fm.fileExists(atPath: abort.path) { return }
        let app: XCUIApplication
        if let path = config.appPath {
            app = XCUIApplication(url: URL(fileURLWithPath: path, isDirectory: true))
        } else {
            app = XCUIApplication(bundleIdentifier: try XCTUnwrap(config.bundle))
        }
        app.launchArguments = config.args
        let output = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        try Self.launch(app, config: config, output: output)
        print("E2E_TEST_OUTPUT " + output.path)
        var request = 1
        while true {
            let requestFile = directory.appendingPathComponent("request-\(request)")
            let deadline = Date().addingTimeInterval(Double(config.idle))
            while !fm.fileExists(atPath: requestFile.path) {
                if fm.fileExists(atPath: abort.path) || Date() >= deadline { return }
                Thread.sleep(forTimeInterval: 0.15)
            }
            if fm.fileExists(atPath: abort.path) { return }
            let command = try JSONDecoder().decode([String].self, from: Data(contentsOf: requestFile))
            let captureScreenshot = command.first == "--screenshot"
            let args = captureScreenshot ? Array(command.dropFirst()) : command
            var reply = ["ok": "ok"]
            switch args[0] {
            case "stop":
                // A failed termination interrupts the test, so the receipt confirms that the app quit.
                if args.contains("--quit") { app.terminate() }
            case "relaunch": try Self.launch(app, config: config, output: output)
            case "observe":
                reply["ok"] = app.debugDescription
                if !args.contains("--tree-only"), let png = Self.windowScreenshot(app: app) {
                    try png.write(to: output.appendingPathComponent("window-\(request).png"))
                }
            case "hover" where args[1] == "--from":
                let window = app.windows.firstMatch
                if window.exists {
                    let origin = window.coordinate(withNormalizedOffset: .zero)
                    let (startX, startY, endX, endY) = (Double(args[2])!, Double(args[3])!, Double(args[5])!, Double(args[6])!)
                    let steps = Int(args[8])!
                    for step in 0...steps {
                        let part = Double(step) / Double(steps)
                        origin.withOffset(CGVector(dx: startX + (endX - startX) * part, dy: startY + (endY - startY) * part)).hover()
                    }
                } else {
                    reply = ["error": "No window to hover in"]
                }
            case "drag":
                let window = app.windows.firstMatch
                if window.exists {
                    let origin = window.coordinate(withNormalizedOffset: .zero)
                    let start = origin.withOffset(CGVector(dx: Double(args[2])!, dy: Double(args[3])!))
                    let end = origin.withOffset(CGVector(dx: Double(args[5])!, dy: Double(args[6])!))
                    start.click(forDuration: 0.05, thenDragTo: end)
                } else {
                    reply = ["error": "No window to drag in"]
                }
            case "type": app.typeText(args[1])
            case "key":
                let keys = args[1].components(separatedBy: "+")
                var flags: XCUIElement.KeyModifierFlags = []
                let modifiers: [String: XCUIElement.KeyModifierFlags] = ["cmd": .command, "shift": .shift, "opt": .option, "ctrl": .control]
                for key in keys.dropLast() { flags.formUnion(modifiers[key]!) }
                let named: [String: XCUIKeyboardKey] = [
                    "return": .return, "escape": .escape, "tab": .tab, "delete": .delete,
                    "up": .upArrow, "down": .downArrow, "left": .leftArrow, "right": .rightArrow,
                    "home": .home, "end": .end, "pageup": .pageUp, "pagedown": .pageDown,
                ]
                let key = keys.last!
                app.typeKey(named[key]?.rawValue ?? key, modifierFlags: flags)
            default:
                let secondary = args[1] == "--secondary"
                func point(at target: any PointerTarget) {
                    switch args[0] {
                    case "hover": target.hover()
                    case "scroll": target.scroll(byDeltaX: Double(args[args.count - 2])!, deltaY: Double(args[args.count - 1])!)
                    case _ where secondary: target.rightClick()
                    default: target.click()
                    }
                }
                let operands = args[0] == "scroll" ? args.dropLast(3) : args[...]
                switch Target(Array(operands.dropFirst(secondary ? 2 : 1))) {
                case nil:
                    reply = ["error": "Point coordinates must be finite numbers"]
                case .point(let offset)?:
                    let window = app.windows.firstMatch
                    if window.exists {
                        point(at: window.coordinate(withNormalizedOffset: .zero).withOffset(offset))
                    } else {
                        reply = ["error": "No window to \(args[0]) in, and no input was sent. --point counts from the app's first window; select a menu bar item with --id or --text."]
                    }
                case .element(let flag, let value)?:
                    let predicate = Self.selectorPredicate(flag: flag, value: value)
                    let matches = app.descendants(matching: .any).matching(predicate).allElementsBoundByIndex
                    if matches.count != 1 {
                        let selector = "\(flag) \(String(reflecting: value))"
                        var hint = "Run observe --tree-only to find a unique identifier, title or label."
                        if matches.isEmpty && flag == "--text" {
                            hint += " --text matches an element whose title: or label: in the tree equals the text, ignoring surrounding whitespace; value and placeholder are not compared."
                        } else if !matches.isEmpty {
                            hint = "No input was sent. Select one by its identifier with --id\(args[0] == "read" ? "" : ", or give --point X Y from the window's top-left corner"); observe --tree-only shows identifiers."
                        }
                        let samples = Self.matchSummaries(app: app, predicate: predicate, total: matches.count)
                        reply = ["error": (["Found \(matches.count) matches for \(selector). \(hint)"] + samples).joined(separator: "\n")]
                    } else if args[0] == "read" {
                        reply["ok"] = Self.readableText(matches[0])
                    } else { point(at: matches[0]) }
                }
            }
            try JSONEncoder().encode(reply).write(to: output.appendingPathComponent("receipt-\(request)"), options: .atomic)
            if captureScreenshot, reply["ok"] != nil {
                try Self.publishScreenshot(app: app, output: output, request: request)
            }
            if args[0] == "stop" { return }
            request += 1
        }
    }

    /// Launches the app anew and records its process in `output/app`, where the worker finds it once the test runner is gone.
    /// Without a record, the process is unknown.
    @MainActor private static func launch(_ app: XCUIApplication, config: Config, output: URL) throws {
        struct AppProcess: Encodable {
            let pid: Int32
            let executable: String
        }
        let record = output.appendingPathComponent("app")
        try? FileManager.default.removeItem(at: record)
        app.launch()
        let path = config.appPath.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        let launched = NSWorkspace.shared.runningApplications
            .filter { path == nil ? $0.bundleIdentifier == config.bundle : $0.bundleURL?.resolvingSymlinksInPath().path == path }
            .max { ($0.launchDate ?? .distantPast) < ($1.launchDate ?? .distantPast) }
        guard let launched, let executable = launched.executableURL else { return }
        try JSONEncoder().encode(AppProcess(pid: launched.processIdentifier, executable: executable.path))
            .write(to: record, options: .atomic)
    }

    private static func windowScreenshot(app: XCUIApplication) -> Data? {
        let window = app.windows.firstMatch
        return window.exists ? window.screenshot().pngRepresentation : nil
    }

    private static func publishScreenshot(app: XCUIApplication, output: URL, request: Int) throws {
        // XCUI reports capture failures as test issues. Only capture runs inside this scope.
        var captureIssue: String?
        let png = XCTExpectFailure("Post-input screenshot capture", strict: false, failingBlock: {
            Self.windowScreenshot(app: app)
        }, issueMatcher: { issue in
            captureIssue = issue.compactDescription
            return true
        })
        let failure: String
        if let captureIssue {
            failure = "Could not capture screenshot: \(captureIssue)"
        } else if let png, !png.isEmpty {
            do {
                try png.write(to: output.appendingPathComponent("window-\(request).png"), options: .atomic)
                return
            } catch {
                failure = "Could not write screenshot: \(error.localizedDescription)"
            }
        } else {
            failure = png == nil ? "No window to capture" : "Screenshot capture returned no image"
        }
        // If publication fails here too, let the test runner end with its delivery receipt intact.
        try Data(failure.utf8).write(to: output.appendingPathComponent("screenshot-error-\(request)"), options: .atomic)
    }

    /// What a click, hover, scroll or read request selects.
    enum Target {
        /// Points from the top-left corner of the app's first window.
        case point(CGVector)
        case element(flag: String, value: String)

        /// Nil for a point whose coordinates are not two finite numbers.
        init?(_ operands: [String]) {
            guard operands.first == "--point" else {
                self = .element(flag: operands[0], value: operands[1])
                return
            }
            guard operands.count == 3, let x = Double(operands[1]), let y = Double(operands[2]),
                  x.isFinite, y.isFinite else { return nil }
            self = .point(CGVector(dx: x, dy: y))
        }
    }

    /// `--id` matches the identifier exactly; `--text` matches the title or the label, ignoring whitespace around it.
    static func selectorPredicate(flag: String, value: String) -> NSPredicate {
        guard flag == "--text" else {
            return NSPredicate(format: "identifier == %@", value)
        }
        let pattern = "\\s*" + NSRegularExpression.escapedPattern(for: value.trimmingCharacters(in: .whitespacesAndNewlines)) + "\\s*"
        return NSPredicate(format: "label MATCHES %@ OR title MATCHES %@", pattern, pattern)
    }

    /// The first non-empty of the element's value, title and label.
    @MainActor private static func readableText(_ element: XCUIElement) -> String {
        let value = element.value.map { String(describing: $0) } ?? ""
        return [value, element.title, element.label].first { !$0.isEmpty } ?? ""
    }

    /// One line per match, at most five, each with its window title when the match lies in a window.
    @MainActor private static func matchSummaries(app: XCUIApplication, predicate: NSPredicate, total: Int) -> [String] {
        let limit = 5
        var lines: [String] = []
        for window in app.windows.allElementsBoundByIndex where lines.count < limit {
            let title = window.title
            for element in window.descendants(matching: .any).matching(predicate).allElementsBoundByIndex.prefix(limit - lines.count) {
                lines.append("  \(elementLine(element)) (in window \(String(reflecting: title)))")
            }
        }
        if lines.isEmpty {
            lines = app.descendants(matching: .any).matching(predicate).allElementsBoundByIndex.prefix(limit).map { "  " + elementLine($0) }
        }
        if total > lines.count {
            lines.append("  (\(total - lines.count) more not shown)")
        }
        return lines
    }

    @MainActor private static func elementLine(_ element: XCUIElement) -> String {
        "identifier: \(String(reflecting: element.identifier)), title: \(String(reflecting: element.title)), label: \(String(reflecting: element.label))"
    }
}
