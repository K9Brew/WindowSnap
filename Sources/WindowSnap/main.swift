import AppKit

// Menu-bar app: no Dock icon (also set via LSUIElement in the bundle's Info.plist).
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()
