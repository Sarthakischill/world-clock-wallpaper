import AppKit

let usage = """
    World Clock Wallpaper

      (no arguments)            run as the wallpaper
      --web <folder>            use this web folder instead of the bundled one
      --register-login          open at login
      --unregister-login        stop opening at login
      --login-status            print the login setting
      --lock-screen on|off|status  show the map on the lock screen, or put the earlier wallpaper back

      --snapshot <png>          render the page to a PNG and exit
        --size WxH              CSS pixels, default 1512x982
        --scale N               device pixel ratio, default 2
        --time ISO              passed to the page as ?t=
        --hover CITY            as if the pointer were on that city
        --insets t,r,b,l        CSS pixels kept clear, default 0,0,0,0
        --cities <file>         inject this cities.js the way the app does
        --settle SECONDS        wait after loading, default 1.5
        --errors                full text of page errors (relaxes file:// origins, unlike the app)

    Environment: WCW_SUPPORT_DIR overrides the settings folder, WCW_DEBUG=1 logs to stderr.
    """

var web = Bundle.main.resourceURL?.appendingPathComponent("web", isDirectory: true)
var wantsSnapshot = false
var options = SnapshotOptions()

var arguments = Array(CommandLine.arguments.dropFirst())
@MainActor func value(for flag: String) -> String {
    guard !arguments.isEmpty else { fail("\(flag) needs a value") }
    return arguments.removeFirst()
}
func numbers(_ text: String, separator: Character, count: Int, flag: String) -> [Double] {
    let parts = text.split(separator: separator, omittingEmptySubsequences: false).compactMap { Double($0) }
    guard parts.count == count, parts.allSatisfy({ $0.isFinite && $0 >= 0 }) else { fail("\(flag): cannot read \"\(text)\"") }
    return parts
}

while !arguments.isEmpty {
    let flag = arguments.removeFirst()
    switch flag {
    case "--web": web = URL(fileURLWithPath: value(for: flag), isDirectory: true)
    case "--snapshot":
        options.output = URL(fileURLWithPath: value(for: flag))
        wantsSnapshot = true
    case "--size":
        let size = numbers(value(for: flag).lowercased(), separator: "x", count: 2, flag: flag)
        guard size.allSatisfy({ (1...10000).contains($0) }) else { fail("--size is out of range") }
        (options.width, options.height) = (size[0], size[1])
    case "--scale":
        options.scale = numbers(value(for: flag), separator: ",", count: 1, flag: flag)[0]
        guard (0.5...4).contains(options.scale) else { fail("--scale must be 0.5 to 4") }
    case "--time": options.time = value(for: flag)
    case "--hover": options.hover = value(for: flag)
    case "--insets":
        let i = numbers(value(for: flag), separator: ",", count: 4, flag: flag)
        options.insets = .init(top: i[0], right: i[1], bottom: i[2], left: i[3])
    case "--cities": options.cities = URL(fileURLWithPath: value(for: flag))
    case "--settle": options.settle = min(numbers(value(for: flag), separator: ",", count: 1, flag: flag)[0], 600)
    case "--errors": options.errors = true
    case "--register-login", "--unregister-login":
        do { try LoginItem.set(flag == "--register-login") } catch { fail("Could not change the login setting: \(error.localizedDescription)") }
        print("Open at login: \(LoginItem.description)")
        exit(0)
    case "--login-status":
        print("Open at login: \(LoginItem.description)")
        exit(0)
    case "--lock-screen":
        do {
            switch value(for: flag) {
            case "on": try LockScreen.turnOn()
            case "off": try LockScreen.turnOff()
            default: break
            }
        } catch { fail("Could not change the lock screen: \(error.localizedDescription)") }
        print("Lock screen: \(LockScreen.isOn ? "on" : "off")")
        exit(0)
    case "--help", "-h":
        print(usage)
        exit(0)
    case _ where flag.hasPrefix("--"): fail("Unknown option \(flag)\n\n\(usage)")
    default: break // Cocoa's own single-dash arguments
    }
}

guard let web, FileManager.default.fileExists(atPath: web.appendingPathComponent("index.html").path) else {
    fail("There is no index.html in \(web?.path ?? "the app")")
}

// AppKit otherwise swallows exceptions and carries on half set up.
UserDefaults.standard.register(defaults: ["NSApplicationCrashOnExceptions": true])
let app = NSApplication.shared
let delegate: any NSApplicationDelegate
if wantsSnapshot {
    app.setActivationPolicy(.prohibited)
    delegate = Snapshot(root: web, options: options)
} else {
    guard SingleInstance.claim() else { exit(0) }
    app.setActivationPolicy(.accessory)
    delegate = AppDelegate(root: web)
}
app.delegate = delegate
app.run()
