// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import AppKit
import LocalAuthentication
import AnchorCore

@MainActor
enum OwnerVerification {
    static func verify(_ reason: String, language: AppLanguage, completion: @escaping @MainActor (Bool) -> Void) {
        let context = LAContext()
        context.localizedCancelTitle = language("取消", "Cancel")
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            completion(false)
            return
        }
        NSApp.activate()
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
            Task { @MainActor in completion(success) }
        }
    }

    static var endingSession: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let reason = event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
        else { return false }
        return [kAELogOut, kAEReallyLogOut, kAERestart, kAEShutDown].contains(reason)
    }
}
