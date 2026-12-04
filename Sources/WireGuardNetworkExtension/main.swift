// SPDX-License-Identifier: MIT
// Copyright © 2026 WireGuard LLC. All Rights Reserved.

import Foundation
import NetworkExtension

// A macOS Network Extension packaged as a System Extension must enter
// system-extension mode before it can be hosted by NetworkExtension.
autoreleasepool {
    NEProvider.startSystemExtensionMode()
}
dispatchMain()
