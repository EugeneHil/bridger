# Bridger for iPhone and Mac

## Product and flow

Bridger is the private connectivity app in the Guardian family. Its status describes the WireGuard tunnel. Endpoint DLP remains the responsibility of the Guardian endpoint agent. The two apps can operate independently.

Each device imports its own WireGuard peer configuration from Files or Finder. The existing VPS must have a matching peer entry for each device, with its own public key and distinct tunnel address. One local profile per installation keeps the first release small. No account or management service is involved.

1. Empty window: "Add a tunnel" opens a file picker for a .conf file.
2. Before saving, show the proposed name, endpoint, DNS and allowed routes. Cancel discards the import. Invalid or unsupported fields get an actionable message without quoting secret values. Accept exactly one [Peer] section. Explain the single-server limit if additional peers are present. Reject executable wg-quick hooks.
3. Save the private configuration to a device-only Keychain item accessible to the tunnel extension. Store only its reference and public display metadata in system preferences. Ask for the system VPN permission when installing the configuration. If denied, allow retry and remove any orphaned secret.
4. The dashboard shows profile name, endpoint, routes, DNS, a connection state and one primary action. Device VPN status describes the local tunnel. Show the timestamp of the last peer handshake separately when available. An active interface alone does not establish that the VPS is reachable.
5. Connect and Disconnect observe system state. While starting or stopping, label the pending action and suppress duplicate requests. A failed operation restores a usable action. On relaunch, reload the system profile and actual state.
6. Profile details allow replacement or confirmed removal while disconnected. Stage a replacement before switching the saved reference. A failed save keeps the previous profile usable.

## Presentation

The [interactive mockup](../../design/preview.html) shows Bridger on iPhone and Mac. Connect and Disconnect simulate states using sample data.

- Identity: Bridger is a bridge builder in the same visual family as the Guardian knight. Use the approved [Bridger icon](../../design/bridger-icon.png): a white bridge builder with a hammer and shield, backed by a silver-gray keystone arch with stone supports on black. Use Bridger as the app and window display name on both platforms.
- Components: reuse the Guardian status header, green ON or neutral OFF badge, bright blue primary action and monospaced endpoint. Put peer handshake, routes and DNS in a separate details card. Use text labels for every state.
- Tokens: system title/body/caption at 15/13/11 pt reference sizes, 12 pt mono, 12 pt card padding, 10 pt card radius, 6 pt button radius. Light background/surface are white/#F5F5F7, dark #1C1C1E/#2C2C2E. Accent is #0A84FF in both appearances.
- iPhone: scrolling single column, Dynamic Type and minimum 44 pt hit areas. Mac: keyboard-accessible utility window with adjacent cards when space allows and one column at narrow widths.
- Use the 1024 × 1024 PNG as the source for native icon assets. Verify the packaged icon on the iPhone Home Screen and in the Mac Dock.

[Guardian icon source](https://github.com/EugeneHil/guardian-macos/tree/main/GuardianApp/Resources/AppIcon.icon) · [Guardian components](https://github.com/EugeneHil/guardian-macos/tree/main/GuardianApp/Sources/DesignSystem)

## Implementation boundary

Create two native SwiftUI host targets and matching Network Extension packet tunnel targets in the repository root. Share profile parsing, state, presentation and provider logic. The host manages NETunnelProviderManager and the provider runs WireGuardAdapter. Pin the WireGuardKit revision and build the required Go bridge for each platform. Share only the required Keychain access group between each host and its extension. Build/sign both pairs on a Mac with appropriate provisioning. Validate the tunnel on physical hardware.

Use the imported AllowedIPs, address families, endpoint and DNS settings as configured. Describe split or default routes accurately and show absent DNS as unspecified. The MVP has manual connection and file import. QR provisioning, server changes and multi-profile management fall outside the estimate.

[WireGuard embedding guide](https://www.wireguard.com/embedding/) · [Apple packet tunnel provider](https://developer.apple.com/documentation/networkextension/packet-tunnel-provider)
