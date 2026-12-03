// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Foundation
import SystemExtensions
import os.log

/// Installs and activates the packet-tunnel system extension for Developer ID builds.
///
/// App Store builds embed the network extension as an app extension inside
/// `Contents/PlugIns`. Developer ID builds must ship the same code as a
/// system extension inside `Contents/Library/SystemExtensions`, and the host app
/// has to ask the system to install/activate it once per version.
final class SystemExtensionManager: NSObject {

    static let shared = SystemExtensionManager()

    enum ExtensionError: LocalizedError {
        case missingBundleIdentifier
        case activationFailed(String)

        var errorDescription: String? {
            switch self {
            case .missingBundleIdentifier:
                return "The app bundle identifier is missing."
            case .activationFailed(let reason):
                return "The WireGuard system extension could not be activated: \(reason)"
            }
        }
    }

    /// The system extension uses the same bundle identifier suffix that
    /// `NETunnelProviderProtocol.providerBundleIdentifier` points at.
    var extensionBundleIdentifier: String? {
        guard let appId = Bundle.main.bundleIdentifier else { return nil }
        return "\(appId).network-extension"
    }

    private var pendingCompletions: [(Result<Void, Error>) -> Void] = []
    private var isRequesting = false
    private var activeRequest: OSSystemExtensionRequest?
    private var timeoutTimer: Timer?

    /// How long to wait for the system to answer an activation request.
    /// The first install waits for the user to approve the extension in System Settings.
    private let activationTimeout: TimeInterval = 300

    private override init() {
        super.init()
    }

    /// Submits an activation request. Safe to call repeatedly: concurrent callers
    /// are queued and answered by the same in-flight request.
    func ensureActivated(completion: @escaping (Result<Void, Error>) -> Void) {
        guard let bundleIdentifier = extensionBundleIdentifier else {
            completion(.failure(ExtensionError.missingBundleIdentifier))
            return
        }

        pendingCompletions.append(completion)
        guard !isRequesting else { return }
        isRequesting = true

        wg_log(.info, message: "Requesting activation of system extension \(bundleIdentifier)")
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: bundleIdentifier,
            queue: .main
        )
        request.delegate = self
        activeRequest = request
        OSSystemExtensionManager.shared.submitRequest(request)

        timeoutTimer?.invalidate()
        timeoutTimer = Timer.scheduledTimer(withTimeInterval: activationTimeout, repeats: false) { [weak self] _ in
            guard let self = self, self.isRequesting else { return }
            wg_log(.error, message: "Timed out waiting for system extension activation")
            self.finish(.failure(ExtensionError.activationFailed("timed out waiting for user approval")))
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        let completions = pendingCompletions
        pendingCompletions.removeAll()
        isRequesting = false
        activeRequest = nil
        completions.forEach { $0(result) }
    }
}

extension SystemExtensionManager: OSSystemExtensionRequestDelegate {

    func request(_ request: OSSystemExtensionRequest,
                 actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        // Replace so that installing a newer app version also updates the extension.
        return .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        wg_log(.info, message: "System extension requires approval in System Settings → General → Login Items & Extensions")
    }

    func request(_ request: OSSystemExtensionRequest,
                 didFinishWithResult result: OSSystemExtensionRequest.Result) {
        switch result {
        case .completed:
            wg_log(.info, message: "System extension activation completed")
            finish(.success(()))
        case .willCompleteAfterReboot:
            wg_log(.info, message: "System extension activation will complete after reboot")
            finish(.success(()))
        @unknown default:
            finish(.failure(ExtensionError.activationFailed("Unknown result \(result.rawValue)")))
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let nsError = error as NSError
        // A superseded request means a newer activation request won the race.
        if nsError.domain == OSSystemExtensionErrorDomain,
           nsError.code == OSSystemExtensionError.Code.requestSuperseded.rawValue {
            finish(.success(()))
            return
        }
        wg_log(.error, message: "System extension activation failed: \(error)")
        finish(.failure(error))
    }
}
