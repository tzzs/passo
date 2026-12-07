#!/usr/bin/env python3
"""Self-test for scripts/lint_agent_rules.py.

A lint rule that cannot fail is worse than no rule: it looks like safety while
checking nothing. This script copies the repository, injects one violation per
check, and asserts that the corresponding check reports it.

Usage:
    python3 scripts/test_lint_agent_rules.py
"""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LINTER = ROOT / "scripts" / "lint_agent_rules.py"

IGNORED = shutil.ignore_patterns(
    ".git", ".worktrees", "build", "DerivedData", ".claude", ".reasonix", "__pycache__"
)


def edit(path: Path, old: str, new: str) -> None:
    text = path.read_text(encoding="utf-8")
    if old not in text:
        raise AssertionError(f"anchor not found in {path}: {old!r}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")


# Each case: (check name, mutation). The mutation runs inside the temp copy.
def mut_ticket_type(root: Path) -> None:
    edit(
        root / "Passo/Theme/AppTheme.swift",
        '    case generic = "generic"',
        '    case generic = "generic"\n    case coupon  = "coupon"',
    )


def mut_design_tokens(root: Path) -> None:
    edit(
        root / "Passo/Views/Wallet/WalletView.swift",
        "import SwiftUI",
        "import SwiftUI\n\nlet _offPalette = Color(red: 1, green: 0, blue: 0)",
    )


def mut_components_purity(root: Path) -> None:
    edit(root / "Passo/Components/RenewalSheet.swift", "import SwiftUI", "import SwiftUI\nimport StoreKit")


def mut_appstorage(root: Path) -> None:
    edit(
        root / "Passo/Views/Settings/SettingsView.swift",
        '@AppStorage("isPro")',
        '@AppStorage("isProV2")',
    )


def mut_fatal_error(root: Path) -> None:
    edit(
        root / "Passo/Views/Wallet/ArchiveView.swift",
        "import SwiftUI",
        "import SwiftUI\n\nfunc boom() { fatalError(\"nope\") }",
    )


def mut_secrets(root: Path) -> None:
    edit(
        root / "Passo/Services/SigningService.swift",
        "import Foundation",
        'import Foundation\n\nlet key = "-----BEGIN PRIVATE KEY-----"',
    )


def mut_actor_boundary(root: Path) -> None:
    edit(
        root / "Passo/Services/SigningService.swift",
        "    static func sign(snapshot:",
        "    func badBoundary(ticket: Ticket) {}\n\n    static func sign(snapshot:",
    )


def mut_main_actor(root: Path) -> None:
    edit(root / "Passo/Services/StoreService.swift", "@MainActor\nfinal class StoreService", "final class StoreService")


def mut_destructive(root: Path) -> None:
    edit(
        root / "Passo/Views/Wallet/ArchiveView.swift",
        'Button(role: .destructive) { delete(ticket) }',
        'Button { delete(ticket) }',
    )


def mut_hit_target(root: Path) -> None:
    edit(root / "Passo/Components/GlassCardView.swift", ".frame(width: 44, height: 44)", ".frame(width: 30, height: 30)")


def mut_project_membership(root: Path) -> None:
    (root / "Passo/Views/Wallet/OrphanView.swift").write_text("import SwiftUI\n", encoding="utf-8")


def mut_doc_symbols(root: Path) -> None:
    edit(root / "AGENTS.md", "# AGENTS.md", "# AGENTS.md\n\nSee `TotallyMadeUpService` for details.\n")


CASES = [
    ("ticket-type", mut_ticket_type),
    ("design-tokens", mut_design_tokens),
    ("components-purity", mut_components_purity),
    ("appstorage", mut_appstorage),
    ("fatal-error", mut_fatal_error),
    ("secrets", mut_secrets),
    ("actor-boundary", mut_actor_boundary),
    ("main-actor", mut_main_actor),
    ("destructive", mut_destructive),
    ("hit-target", mut_hit_target),
    ("project-membership", mut_project_membership),
    ("doc-symbols", mut_doc_symbols),
]


def make_copy(dest: Path) -> Path:
    shutil.copytree(ROOT, dest, ignore=IGNORED)
    subprocess.run(["git", "init", "-q"], cwd=dest, check=True)
    subprocess.run(["git", "add", "-A"], cwd=dest, check=True)
    return dest


def run_linter(repo: Path, commits: str | None = None) -> str:
    cmd = [sys.executable, str(LINTER), "--repo", str(repo)]
    if commits:
        cmd += ["--commits", commits]
    res = subprocess.run(cmd, capture_output=True, text=True)
    return res.stdout + res.stderr


def git(repo: Path, *args: str) -> None:
    subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True)


def test_commit_range(repo: Path) -> list[str]:
    """Merge commits are skipped; bad ordinary commits still fail."""
    failures: list[str] = []

    git(repo, "config", "user.email", "test@example.invalid")
    git(repo, "config", "user.name", "Commit Check Test")
    git(repo, "commit", "-q", "-m", "chore: baseline")

    base = subprocess.run(
        ["git", "rev-parse", "HEAD"], cwd=repo, check=True, capture_output=True, text=True
    ).stdout.strip()

    good = run_linter(repo, f"{base}..HEAD")
    if "checks passed" not in good:
        failures.append("commit check: a Conventional Commit should pass\n" + good)

    # A merge commit with GitHub's synthesized subject must be ignored.
    git(repo, "checkout", "-q", "-b", "side")
    (repo / "side.txt").write_text("side\n", encoding="utf-8")
    git(repo, "add", "side.txt")
    git(repo, "commit", "-q", "-m", "feat: side change")
    git(repo, "checkout", "-q", "-")
    git(repo, "merge", "-q", "--no-ff", "-m", f"Merge side into test", "side")

    merged = run_linter(repo, f"{base}..HEAD")
    if "checks passed" not in merged:
        failures.append("commit check: a merge commit must be skipped\n" + merged)

    # An ordinary non-Conventional commit must still be rejected.
    (repo / "bad.txt").write_text("bad\n", encoding="utf-8")
    git(repo, "add", "bad.txt")
    git(repo, "commit", "-q", "-m", "this is not conventional")
    bad = run_linter(repo, f"{base}..HEAD")
    if "[commits]" not in bad:
        failures.append("commit check: a non-Conventional commit must fail\n" + bad)

    return failures


def main() -> int:
    failures: list[str] = []

    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        clean = make_copy(base / "clean")
        out = run_linter(clean)
        if "checks passed" not in out:
            failures.append("baseline: the clean tree must pass every check\n" + out)

        for name, mutate in CASES:
            work = make_copy(base / f"case-{name}")
            mutate(work)
            out = run_linter(work)
            if f"[{name}]" not in out:
                failures.append(
                    f"{name}: injecting a violation did not trip the '{name}' check\n{out}"
                )

        commit_work = make_copy(base / "commit-check")
        failures.extend(test_commit_range(commit_work))

    if failures:
        print("lint-agent-rules self-test FAILED\n")
        for failure in failures:
            print(failure + "\n")
        return 1

    print(
        f"lint-agent-rules self-test: {len(CASES)} checks proved to fail on injected violations; "
        "commit range skips merges and rejects bad commits"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
