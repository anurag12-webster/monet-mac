import AppKit

/// Where the camera housing sits, so the HUD can wrap around it.
struct NotchGeometry {
    let screen: NSScreen
    /// Notch rect in screen coordinates (bottom-left origin), nil on displays without one.
    let notch: CGRect?

    static func current(for screen: NSScreen? = NSScreen.main) -> NotchGeometry? {
        guard let screen else { return nil }
        return NotchGeometry(screen: screen, notch: notchRect(for: screen))
    }

    private static func notchRect(for screen: NSScreen) -> CGRect? {
        let inset = screen.safeAreaInsets.top
        guard inset > 0 else { return nil }

        // The two auxiliary areas are the menu-bar strips either side of the
        // housing; whatever is left between them is the notch itself.
        guard let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else {
            // Fall back to Apple's typical notch width when the areas are absent.
            let width: CGFloat = 200
            return CGRect(
                x: screen.frame.midX - width / 2,
                y: screen.frame.maxY - inset,
                width: width,
                height: inset
            )
        }

        let width = screen.frame.width - left.width - right.width
        guard width > 40 else { return nil }
        return CGRect(
            x: screen.frame.minX + left.width,
            y: screen.frame.maxY - inset,
            width: width,
            height: inset
        )
    }
}
