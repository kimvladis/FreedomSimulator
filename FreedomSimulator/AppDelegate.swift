import Cocoa

@main
class AppDelegate: NSObject, NSApplicationDelegate {

    @IBOutlet var window: NSWindow!

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        // Respect system appearance (do not force .aqua)
        // Ensure Web Inspector is enabled before any WKWebView is created
        UserDefaults.standard.register(defaults: ["WebKitDeveloperExtras": true])
        
        // Set up window properties
        if let mainWindow = NSApplication.shared.windows.first {
            mainWindow.title = "Freedom WebView Simulator"
            mainWindow.setContentSize(NSSize(width: 1200, height: 800))
            mainWindow.minSize = NSSize(width: 900, height: 600)
            mainWindow.backgroundColor = .windowBackgroundColor
            mainWindow.center()
            mainWindow.makeKeyAndOrderFront(nil)
            
            // Ensure standard window controls: close, minimize, zoom
            mainWindow.styleMask.formUnion([.titled, .closable, .miniaturizable, .resizable])
            
            // Prefer modern unified titlebar when available
            if #available(macOS 11.0, *) {
                mainWindow.titleVisibility = .visible
                mainWindow.toolbarStyle = .unifiedCompact
                mainWindow.titlebarAppearsTransparent = true
            }
        }
        
        print("🚀 Freedom Simulator started")
    }

    func applicationWillTerminate(_ aNotification: Notification) {
        print("👋 Freedom Simulator terminating")
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }
    
    // Quit app when the last window is closed (red close button)
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}