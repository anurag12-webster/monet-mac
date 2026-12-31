import AppKit
import AVFoundation
import Observation
import ServiceManagement

@MainActor enum AVPermissions {
    static var microphoneGranted: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    static func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Adds Monet to the Accessibility list and shows the system prompt.
    static func promptForAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

/// Live permission state for onboarding and Settings. Accessibility has no
/// change notification, so it's polled while someone is watching.
@MainActor @Observable
final class PermissionMonitor {
    private(set) var microphone = AVPermissions.microphoneGranted
    private(set) var accessibility = AXIsProcessTrusted()

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watchers = Set<ObjectIdentifier>()
    @ObservationIgnored var onAccessibilityGranted: (() -> Void)?

    func refresh() {
        // Written only on change: every write redraws whatever reads it.
        let allowed = AVPermissions.microphoneGranted
        if allowed != microphone { microphone = allowed }
        let trusted = AXIsProcessTrusted()
        guard trusted != accessibility else { return }
        accessibility = trusted
        if trusted { onAccessibilityGranted?() }
    }

    func beginWatching(_ watcher: AnyObject) {
        watchers.insert(ObjectIdentifier(watcher))
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func endWatching(_ watcher: AnyObject) {
        watchers.remove(ObjectIdentifier(watcher))
        guard watchers.isEmpty else { return }
        timer?.invalidate()
        timer = nil
    }

    func requestMicrophone() async {
        _ = await AVPermissions.requestMicrophone()
        refresh()
        if !microphone { AVPermissions.openMicrophoneSettings() }
    }
}

@MainActor enum LoginItem {
    nonisolated static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func set(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Monet: could not update login item: \(error.localizedDescription)")
        }
    }
}

