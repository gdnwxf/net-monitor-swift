import AppKit

let arguments = CommandLine.arguments

if arguments.contains("--check") {
    exit(SelfCheck.run())
}

if arguments.contains("--ui-smoke") {
    exit(UISmoke.run())
}

if arguments.contains("--version") {
    print(AppInfo.version)
    exit(0)
}

if let index = arguments.firstIndex(of: "--make-icns"), index + 1 < arguments.count {
    exit(IconMaker.exportIcns(to: URL(fileURLWithPath: arguments[index + 1])))
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
