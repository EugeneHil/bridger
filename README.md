# Bridger

Bridger is a native WireGuard client for iPhone and Mac in the Guardian family. Each device imports a single profile for an existing VPN server.

[Implementation handoff](docs/superpowers/plans/2026-12-09-vpn-plan.md) · [Product design](docs/superpowers/specs/2026-12-09-vpn-design.md) · [Interactive preview](docs/design/preview.html)

![Bridger dashboard on both platforms](docs/design/comparison.png)

## Start development

1. Read [AGENTS.md](AGENTS.md). Branch from the latest develop for the next unchecked task.
2. Install pre-commit with your package manager and run `pre-commit install` in this checkout. Install the pinned Tuist version with `mise install` on the build Mac.
3. Run the repository checks below. On a Mac, also run the native build and quality checks.
4. Open a draft PR targeting develop. Release via a develop-to-main PR and a semantic version tag.

    python3 -I -B -m unittest discover -s tooling/claude
    python3 -I -B -m unittest discover -s scripts

## Native checks on a Mac

Install Xcode, mise, SwiftLint and SwiftFormat. Run these commands from the repository root:

```sh
mise install
bash scripts/build.sh
bash scripts/lint.sh
bash scripts/coverage.sh
bash scripts/ui_tests.sh
bash scripts/ui_tests.sh --macos
```

The build script generates the project with the pinned Tuist version and builds the `Bridger-iOS` and `Bridger-macOS` schemes with signing disabled. Coverage runs the hostless `BridgerTests` scheme on macOS, retains the result bundle and JSON report under `build/`, and enforces 80% line coverage for application logic. CI also runs both UI suites on `macos-latest`: the iPhone simulator suite (`scripts/ui_tests.sh`) in a `macos-ui-tests` job and the macOS host suite (`scripts/ui_tests.sh --macos`) in a `macos-ui-tests-host` job, and each keeps its result bundle as an artifact when its job fails. Interaction tests require Accessibility permission for the runner. WireGuard integration and signed-device validation are tracked in the implementation plan.

Pull requests and pushes to `develop` and `main` that change only Markdown files or files under `docs/` (except the design token snapshot) skip the `ci` workflow, because macOS runners are the bulk of the Actions budget. To run these unsigned checks manually regardless of the changed files, use **Actions → ci → Run workflow** and select a branch that contains the dispatch trigger.Pull requests and pushes to `develop` and `main` that change only Markdown files or files under `docs/` (except the design token snapshot) skip the `ci` workflow, because macOS runners are the bulk of the Actions budget. To run these unsigned checks manually regardless of the changed files, use **Actions → ci → Run workflow** and select a branch that contains the dispatch trigger.

For unattended and delegated work, keep these in mind:

- macOS runners bill at ten times the rate of Linux runners against a monthly budget, so an unattended run ends at a pushed branch and leaves the pull request to the owner.
- New files under `Tests/` need a fresh Tuist project before Xcode sees them; `scripts/build.sh` regenerates it.
- Run `scripts/lint.sh` right before every commit: the linters are stricter than some older commits.
- When the macOS host suite fails with "Timed out while enabling automation mode" before any test runs, the cause is the machine's trust state, not the code: run `tccutil reset Accessibility com.eugenehil.bridger.mac.uitests.xctrunner` and re-run while attending the machine. The same suite is verified on a fresh runner by the `macos-ui-tests-host` CI job.

## Engineering baseline

The guard and tests, coverage calculator, lint settings, tooling pins, pre-commit checks, secret scanning and PR conventions are derived from [guardian-macos at the reference revision](https://github.com/EugeneHil/guardian-macos/tree/1fcefa127cf63ebe402d767de7613bcbb80f2800). The [palette snapshot](docs/design/tokens.json) comes from the guardian-core revision pinned by that checkout. CI compares the snapshot to upstream. Native CI becomes mandatory when tracked Swift sources appear.

GitHub currently restricts server-enforced branch rulesets on this private account plan. Local hooks and PR conventions apply. When rulesets become available, mirror Guardian's protected-main and protected-develop rules and require the repository, gitleaks, tokens, macos-build and macos-quality checks.
