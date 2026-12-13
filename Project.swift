import ProjectDescription

let bundleID = "com.eugenehil.bridger"
let macOSDeployment = DeploymentTargets.macOS("12.0")
let iOSHost = "Bridger-iOS"
let macOSHost = "Bridger-macOS"
let tests = "BridgerTests"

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
            sources: ["Apps/iOS/**", "Shared/**"]
        ),
        .target(
            name: macOSHost,
            destinations: .macOS,
            product: .app,
            productName: "Bridger",
            bundleId: "\(bundleID).mac",
            deploymentTargets: macOSDeployment,
            infoPlist: .extendingDefault(with: ["CFBundleDisplayName": "Bridger"]),
            sources: ["Apps/macOS/**", "Shared/**"]
        ),
        .target(
            name: tests,
            destinations: .macOS,
            product: .unitTests,
            bundleId: "\(bundleID).mac.tests",
            deploymentTargets: macOSDeployment,
            sources: [
                .glob("Shared/**", excluding: ["Shared/Views/**"]),
                "Tests/**",
            ],
            scripts: wireGuardBridgeScript,
            dependencies: [.package(product: "WireGuardKit")],
            settings: wireGuardLinkSettings
        ),
    ],
    schemes: [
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
