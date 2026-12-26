# Repository guidance

- Keep changes focused, make small logical commits and push incrementally. Preserve commits with normal merge commits, not squash or rebase merges.
- Use synthetic temporary files and mock inference transports in tests. Never index a real user's folders or erase their data during verification. Do not run opt-in live Ollama or snapshot tests without explicit approval.
- Keep inference local-only; verify URL/redirect boundaries, avoid logging document text or credentials, preserve cancellation and conversation ownership, and test failure paths as well as success.
- Follow the Swift 6 strict concurrency conventions. Maintain both SwiftPM and the XcodeGen project. If target membership/settings change, update `project.yml` and regenerate the checked-in Xcode project.
- Run `swift build`, `./scripts/test.sh`, and the Xcode test command in `.github/workflows/ci.yml` when available. CI's stable check is **Build and test**; the macOS runner also exercises generated Xcode builds.
- Update README and relevant docs for changed behavior. If native verification is unavailable, report that clearly and wait for CI.
- Before merging, verify green CI for the exact head and request GitHub Codex review. Wait for completed review on that same head, address actionable findings, resolve threads and repeat checks/review after changes. Do not bypass protections or self-approve. This is a contributor workflow, not a claim that GitHub enforces branch protections.
- Do not tag, dispatch the Release workflow, sign/notarize, publish artifacts, inspect signing secrets, or use a paid service without explicit approval.
