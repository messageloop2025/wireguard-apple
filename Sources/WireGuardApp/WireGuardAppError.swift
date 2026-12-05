// SPDX-License-Identifier: MIT
// Copyright © 2026 messageloop. All Rights Reserved.

protocol WireGuardAppError: Error {
    typealias AlertText = (title: String, message: String)

    var alertText: AlertText { get }
}
