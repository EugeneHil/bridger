# Bridgewright development standards

- Use Russian for conversation and English for repository content. Commit on the owner's behalf as EugeneHil <7253357+EugeneHil@users.noreply.github.com>. Keep existing authorship intact.
- Follow TDD for behavior changes. Observe a failing test, implement the minimum, run the tests and refactor.
- Start topic branches from develop. Use feature/BRW-<number>-<slug>, fix/, chore/ or spike/. Use Conventional Commits. Send PRs to develop. Release through develop to main with a vX.Y.Z tag. Never force push, skip hooks or develop directly on main or develop.
- Record each new dependency or significant architectural decision in docs/adr/. Supersede accepted decisions with new records.
- Swift 6, Swift Concurrency, actors and AsyncStream. Adapt callback APIs at the platform boundary. Do not introduce GCD, OperationQueue, Combine, force unwraps or try!. Treat warnings as errors in every target. Run strict SwiftLint and SwiftFormat, tests, and an 80% line coverage gate on app logic.
- Use the Tuist version in mise.toml. Generate Xcode projects locally. The first native PR must implement the build and coverage scripts called by CI. Verify both Apple platforms and record physical-device evidence separately.
- Use the Guardian design tokens, validate them in CI and adapt platform colors for iOS and macOS. Re-run lint and tests before commits. Keep implementation checkboxes and the resume record current.
- Never access or commit private profiles, private keys, preshared keys, provisioning profiles, certificates, .env files or config.local.json. The .env.example exception permits placeholders. Test imports with ephemeral synthetic data, and redact all diagnostics.
- Install the pre-commit hooks. The Claude guard enforces sensitive-path and branch restrictions on its supported tools. All contributors follow the same rules.
