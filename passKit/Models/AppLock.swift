//
//  AppLock.swift
//  passKit
//

import LocalAuthentication
import os

/// Locks the app and its extensions behind Face ID or Touch ID, falling back to the device passcode.
public enum AppLock {
    private static let logger = Logger(subsystem: Globals.bundleIdentifier, category: "AppLock")

    private static let legacyPasscodeKey = Globals.bundleIdentifier + "passcode"

    public static var isEnabled: Bool {
        get {
            // The app used to have a passcode of its own, which this lock replaces.
            if AppKeychain.shared.contains(key: legacyPasscodeKey) {
                AppKeychain.shared.removeContent(for: legacyPasscodeKey)
                Defaults.isAppLockOn = true
            }
            return Defaults.isAppLockOn
        }
        set {
            Defaults.isAppLockOn = newValue
        }
    }

    private static var biometryType: LABiometryType {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType
    }

    /// Face ID, Touch ID or Passcode, whichever the device unlocks with.
    public static var methodName: String {
        switch biometryType {
        case .faceID:
            return "Face ID"
        case .touchID:
            return "Touch ID"
        case .opticID:
            return "Optic ID"
        default:
            return "Passcode".localize()
        }
    }

    public static var symbolName: String {
        switch biometryType {
        case .faceID:
            return "faceid"
        case .touchID:
            return "touchid"
        case .opticID:
            return "opticid"
        default:
            return "lock"
        }
    }

    public static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    public static func authenticate(reason: String, completion: @escaping (Bool) -> Void) {
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, error in
            if let error {
                logger.error("Authentication failed: \(error.localizedDescription, privacy: .public) (\((error as NSError).code, privacy: .public))")
            }
            DispatchQueue.main.async {
                completion(success)
            }
        }
    }
}
