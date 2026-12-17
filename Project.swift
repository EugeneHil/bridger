import ProjectDescription

let bundleID = "com.eugenehil.bridger"
let macOSDeployment = DeploymentTargets.macOS("12.0")
let iOSHost = "Bridger-iOS"
let macOSHost = "Bridger-macOS"
let iOSExtension = "\(iOSHost)-Tunnel"
let macOSExtension = "\(macOSHost)-Tunnel"
let tests = "BridgerTests"
let uiTests = "BridgerUITests"
let uiTestsMac = "BridgerUITestsMac"

/// The approved B3 icon master is packaged as a single-size 1024 pt AppIcon.
let iconSettings: Settings = .settings(base: ["ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon"])

/// The packet tunnel extension plist: the system launches the provider class
/// declared here instead of a user interface.
let extensionInfoPlist: [String: Plist.Value] = [
    "CFBundleDisplayName": "Bridger",
    "NSExtension": [
        "NSExtensionPointIdentifier": "com.apple.networkextension.packet-tunnel",
        "NSExtensionPrincipalClass": "$(PRODUCT_MODULE_NAME).PacketTunnelProvider",
    ],
]

/// Tunnel extensions share the app logic but never the views or the
/// platform UI glue.
let extensionSources: SourceFilesList = [
    .glob("Tunnel/**"),
    .glob("Shared/**", excluding: ["Shared/Views/**", "Shared/UI/**"]),
]

/// Runs the vendored WireGuardKit Go bridge Makefile (ADR-0002) before any
/// target that links WireGuardKit compiles or links.
let wireGuardBridgeScript: [TargetScript] = [
    .pre(
        path: "scripts/build-wireguard-go-bridge.sh",
        arguments: [],
        name: "BuildWireGuardGoBridge",
        outputPaths: ["$(CONFIGURATION_BUILD_DIR)/libwg-go.a"],
        basedOnDependencyAnalysis: false
    ),
]

let wireGuardLinkSettings: Settings = .settings(base: [
    // libwg-go.a is produced into the shared products directory by the
    // BuildWireGuardGoBridge phase; the module's `link "wg-go"` needs the path.
    "LIBRARY_SEARCH_PATHS": ["$(CONFIGURATION_BUILD_DIR)"],
])

let project = Project(
    name: "Bridger",
    options: .options(automaticSchemesOptions: .disabled),
    packages: [
        .package(path: "external/wireguard-apple"),
    ],
    settings: .settings(base: [
        "GCC_TREAT_WARNINGS_AS_ERRORS": "YES",
        "SWIFT_TREAT_WARNINGS_AS_ERRORS": "YES",
        "SWIFT_VERSION": "6.0",
    ]),
    targets: [
        .target(
            name: iOSHost,
            destinations: [.iPhone],
            product: .app,
            productName: "Bridger",
            bundleId: bundleID,
            deploymentTargets: .iOS("15.0"),
            infoPlist: .extendingDefault(with: [
                "CFBundleDisplayName": "Bridger",
                "UILaunchScreen": [:],
            ]),
            sources: ["Apps/iOS/**", "Apps/Fixtures/**", "Shared/**", "System/**"],
            resources: ["Resources/iOS/**", "Resources/PrivacyInfo.xcprivacy"],
            dependencies: [.target(name: iOSExtension)],
            settings: iconSettings
        ),
        .target(
            name: macOSHost,
            destinations: .macOS,
            product: .app,
            productName: "Bridger",
            bundleId: "\(bundleID).mac",
            deploymentTargets: macOSDeployment,
            infoPlist: .extendingDefault(with: ["CFBundleDisplayName": "Bridger"]),
            sources: ["Apps/macOS/**", "Apps/Fixtures/**", "Shared/**", "System/**"],
            resources: ["Resources/macOS/**", "Resources/PrivacyInfo.xcprivacy"],
            dependencies: [.target(name: macOSExtension)],
            settings: iconSettings
        ),
        .target(
            name: iOSExtension,
            destinations: [.iPhone],
            product: .appExtension,
            productName: "BridgerTunnel",
            bundleId: "\(bundleID).tunnel",
            deploymentTargets: .iOS("15.0"),
            infoPlist: .extendingDefault(with: extensionInfoPlist),
            sources: extensionSources,
            resources: ["Resources/PrivacyInfo.xcprivacy"],
            scripts: wireGuardBridgeScript,
            dependencies: [.package(product: "WireGuardKit")],
            settings: wireGuardLinkSettings
        ),
        .target(
            name: macOSExtension,
            destinations: .macOS,
            product: .appExtension,
            productName: "BridgerTunnel",
            bundleId: "\(bundleID).mac.tunnel",
            deploymentTargets: macOSDeployment,
            infoPlist: .extendingDefault(with: extensionInfoPlist),
            sources: extensionSources,
            resources: ["Resources/PrivacyInfo.xcprivacy"],
            scripts: wireGuardBridgeScript,
            dependencies: [.package(product: "WireGuardKit")],
            settings: wireGuardLinkSettings
        ),
        .target(
            name: uiTests,
            destinations: [.iPhone],
            product: .uiTests,
            productName: "BridgerUITests",
            bundleId: "\(bundleID).uitests",
            deploymentTargets: .iOS("15.0"),
            sources: ["UITests/**"],
            dependencies: [.target(name: iOSHost)]
        ),
        .target(
            name: uiTestsMac,
            destinations: .macOS,
            product: .uiTests,
            productName: "BridgerUITestsMac",
            bundleId: "\(bundleID).mac.uitests",
            deploymentTargets: macOSDeployment,
            sources: ["UITests/**"],
            dependencies: [.target(name: macOSHost)]
        ),
        .target(
            name: tests,
            destinations: .macOS,
            product: .unitTests,
            bundleId: "\(bundleID).mac.tests",
            deploymentTargets: macOSDeployment,
            sources: [
                .glob("Shared/**", excluding: ["Shared/Views/**"]),
                // The provider subclass needs a running Network Extension.
                .glob("Tunnel/**", excluding: ["Tunnel/PacketTunnelProvider.swift"]),
                // The composition root needs a running app bundle.
                .glob("System/**", excluding: ["System/AppGraph.swift"]),
                "Tests/**",
            ],
            scripts: wireGuardBridgeScript,
            dependencies: [.package(product: "WireGuardKit")],
            settings: wireGuardLinkSettings
        ),
    ],
    schemes: [
        .scheme(
            name: uiTests,
            buildAction: .buildAction(targets: [.target(uiTests)]),
            testAction: .targets([.testableTarget(target: .target(uiTests))])
        ),
        .scheme(
            name: uiTestsMac,
            buildAction: .buildAction(targets: [.target(uiTestsMac)]),
            testAction: .targets([.testableTarget(target: .target(uiTestsMac))])
        ),
        .scheme(
            name: iOSHost,
            buildAction: .buildAction(targets: [.target(iOSHost)]),
            runAction: .runAction(executable: .executable(.target(iOSHost)))
        ),
        .scheme(
            name: macOSHost,
            buildAction: .buildAction(targets: [.target(macOSHost)]),
            runAction: .runAction(executable: .executable(.target(macOSHost)))
        ),
        .scheme(
            name: tests,
            buildAction: .buildAction(targets: [.target(tests)]),
            testAction: .targets(
                [.testableTarget(target: .target(tests))],
                options: .options(coverage: true, codeCoverageTargets: [.target(tests)])
            )
        ),
    ]
)
