import AppKit

@main
@MainActor
enum MonetMain {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(Preferences.shared.showsInDock && !DeveloperTools.isRequested ? .regular : .accessory)
        application.run()
        withExtendedLifetime(delegate) {}
    }
}
