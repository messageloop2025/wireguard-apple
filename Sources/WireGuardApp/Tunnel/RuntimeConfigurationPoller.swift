// SPDX-License-Identifier: MIT
// Copyright © 2026 messageloop. All Rights Reserved.

import Foundation

/// Main-thread, single-flight provider queries. Contains no configuration logging.
/// Injectable clock/scheduler/transport allow tests without a live VPN or Keychain.
final class RuntimeConfigurationPoller<Value> {
    enum Failure: Error {
        case transport(domain: String, code: Int)
        case timeout
        case invalidResponse
        case providerMismatch

        var diagnostic: String {
            switch self {
            case .transport(let domain, let code): return "domain=\(domain) code=\(code)"
            case .timeout: return "response-timeout"
            case .invalidResponse: return "invalid-response"
            case .providerMismatch: return "provider-bundle-mismatch"
            }
        }

        var requiresIntervention: Bool {
            switch self {
            case .providerMismatch: return true
            case .transport(let domain, let code):
                // Configuration invalid/disabled/read-write failure, or missing entitlement.
                return (domain == "NEVPNErrorDomain" && [1, 2, 5].contains(code)) ||
                    (domain == NSOSStatusErrorDomain && code == -34018)
            default: return false
            }
        }
    }

    private let clock: () -> TimeInterval
    private let schedule: (TimeInterval, @escaping () -> Void) -> (() -> Void)
    private let deliver: (@escaping () -> Void) -> Void
    var onFailure: ((Failure) -> Void)?
    private var requestID: UUID?
    private var cancelTimeout: (() -> Void)?
    private var completion: ((Value?) -> Void)?
    private var nextAttempt: TimeInterval = 0
    private(set) var failures = 0
    private(set) var isPaused = false
    private(set) var isUnavailable = false
    var isInFlight: Bool { requestID != nil }

    init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> (() -> Void) = { delay, action in
             let task = DispatchWorkItem(block: action)
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
             return { task.cancel() }
         },
         deliver: @escaping (@escaping () -> Void) -> Void = { action in DispatchQueue.main.async(execute: action) }) {
        self.clock = clock
        self.schedule = schedule
        self.deliver = deliver
    }

    deinit { cancelTimeout?() }

    func reset() {
        requestID = nil // A late callback from the old session is now ignored.
        cancelTimeout?()
        cancelTimeout = nil
        let previousCompletion = completion
        completion = nil
        nextAttempt = 0
        failures = 0
        isPaused = false
        isUnavailable = false
        previousCompletion?(nil)
    }

    func request(send: (@escaping (Result<Value, Failure>) -> Void) throws -> Void,
                 completion: @escaping (Value?) -> Void) {
        precondition(Thread.isMainThread)
        guard !isInFlight, !isPaused, clock() >= nextAttempt else {
            completion(nil)
            return
        }
        let id = UUID()
        requestID = id
        self.completion = completion
        cancelTimeout = schedule(5) { [weak self] in self?.finish(id: id, result: .failure(.timeout)) }
        do {
            try send { [weak self] result in
                self?.deliver { [weak self] in self?.finish(id: id, result: result) }
            }
        } catch {
            let error = error as NSError
            finish(id: id, result: .failure(.transport(domain: error.domain, code: error.code)))
        }
    }

    private func finish(id: UUID, result: Result<Value, Failure>) {
        precondition(Thread.isMainThread)
        guard requestID == id else { return }
        requestID = nil
        cancelTimeout?()
        cancelTimeout = nil
        let callback = completion
        completion = nil
        switch result {
        case .success(let value):
            failures = 0
            nextAttempt = 0
            isPaused = false
            isUnavailable = false
            callback?(value)
        case .failure(let failure):
            failures += 1
            isUnavailable = true
            nextAttempt = clock() + min(60, pow(2, Double(failures)))
            // A refusal may produce only a nil/timeout response, not a thrown error.
            // Bound those retries too. Reconnect or explicit user retry reopens the circuit.
            isPaused = failure.requiresIntervention || failures >= 3
            onFailure?(failure)
            callback?(nil)
        }
    }
}
