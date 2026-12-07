# AGENTS.md

Repository guidance for agents working on Passo (iOS 17+, SwiftUI + SwiftData).

## Build and verify

- Build in Xcode 16+ (`Passo.xcodeproj`, iOS 17+ simulator/device). There is no CLI build target.
- `project.yml` is the source of truth for targets and file membership. Put source under the globbed roots (`Passo/`, `PassoShareExtension/`, `PassoWatch/`, `PassoWidget/`, `PassoTests/`, `PassoUITests/`) and run `xcodegen generate` after changing targets.
- Before committing, run `python3 scripts/lint_agent_rules.py`. CI runs it, and its check names document the conventions it enforces.
- Commit subjects follow Conventional Commits; CI enforces the format.

## Work

- Do non-trivial feature, review, or refactor work in a project-local worktree under `.worktrees/<task-name>` (gitignored), branched from the intended base.

## Invariants no check captures

- Parsing is local and best-effort: `TicketParser.parse` never throws and the worst case is an editable `.generic` ticket. Keep parsing deterministic and recoverable.
- Pass signing is server-side. The client builds `pass.json` and presents the returned `.pkpass`. Never commit certificates or private keys.

See `Docs/UI-Design-Spec.md` for the visual language.
