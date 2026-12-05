#!/bin/bash
# macOS standalone regression test. Does not read/write real Keychain or VPN settings.
set -euo pipefail
cd "$(dirname "$0")/.."
TMP=$(mktemp -d /tmp/wg-start-options-tests.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
xcrun clang -c Sources/WireGuardKitC/key.c -o "$TMP/key.o"
xcrun clang -c Sources/WireGuardKitC/x25519.c -o "$TMP/x25519.o"
xcrun swiftc -swift-version 5 -D SWIFT_PACKAGE -I Sources/WireGuardKitC \
  Sources/WireGuardKit/PrivateKey.swift \
  Sources/WireGuardKit/InterfaceConfiguration.swift \
  Sources/WireGuardKit/PeerConfiguration.swift \
  Sources/WireGuardKit/DNSServer.swift \
  Sources/WireGuardKit/TunnelConfiguration.swift \
  Sources/WireGuardKit/IPAddressRange.swift \
  Sources/WireGuardKit/IPAddress+AddrInfo.swift \
  Sources/WireGuardKit/Endpoint.swift \
  Sources/Shared/Model/String+ArrayConversion.swift \
  Sources/Shared/Model/TunnelConfiguration+WgQuickConfig.swift \
  Sources/Shared/Model/NETunnelProviderProtocol+Extension.swift \
  Tests/StartOptions/main.swift "$TMP/key.o" "$TMP/x25519.o" -o "$TMP/start-options-tests"
"$TMP/start-options-tests"
