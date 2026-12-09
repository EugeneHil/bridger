# Bridgewright

Bridgewright is a native WireGuard client for iPhone and Mac in the Guardian family. Each device imports a single profile for an existing VPN server.

[Implementation handoff](docs/superpowers/plans/2026-12-09-vpn-plan.md) · [Product design](docs/superpowers/specs/2026-12-09-vpn-design.md) · [Interactive preview](docs/design/preview.html)

![Bridgewright dashboard on both platforms](docs/design/comparison.png)

## Start development

1. Read [AGENTS.md](AGENTS.md). Branch from the latest develop for the next unchecked task.
2. Install pre-commit with your package manager and run `pre-commit install` in this checkout. Install the pinned Tuist version with `mise install` on the build Mac.
3. Run the repository checks below. Native schemes, build scripts and device signing are the first implementation milestone.
4. Open a draft PR targeting develop. Release via a develop-to-main PR and a semantic version tag.

    python3 -I -B -m unittest discover -s tooling/claude
    python3 -I -B -m unittest discover -s scripts

## Engineering baseline

The guard and tests, coverage calculator, lint settings, tooling pins, pre-commit checks, secret scanning and PR conventions are derived from [guardian-macos at the reference revision](https://github.com/EugeneHil/guardian-macos/tree/1fcefa127cf63ebe402d767de7613bcbb80f2800). The [palette snapshot](docs/design/tokens.json) comes from the guardian-core revision pinned by that checkout. CI compares the snapshot to upstream. Native CI becomes mandatory when tracked Swift sources appear.

GitHub currently restricts server-enforced branch rulesets on this private account plan. Local hooks and PR conventions apply. When rulesets become available, mirror Guardian's protected-main and protected-develop rules and require the repository, gitleaks, tokens, macos-build and macos-quality checks.
