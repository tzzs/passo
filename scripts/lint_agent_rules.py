#!/usr/bin/env python3
"""Enforce the Passo conventions that used to live in AGENTS.md / Docs/*.md.

Every rule here has a 1:1 counterpart in the prose it replaces. The prose was
removed from the agent instructions because a script can enforce it and stay
correct when the code changes; a paragraph cannot.

Usage:
    python3 scripts/lint_agent_rules.py [--repo ROOT] [--commits RANGE]

Exit code is 0 when every check passes, 1 otherwise.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

# --------------------------------------------------------------------------
# Infrastructure
# --------------------------------------------------------------------------

SOURCE_ROOTS = [
    "Passo",
    "PassoShareExtension",
    "PassoWatch",
    "PassoWidget",
    "PassoTests",
    "PassoUITests",
]

# Keys that may be persisted through @AppStorage. A new key must be added
# here deliberately, so preference keys cannot silently fork.
APPSTORAGE_KEYS = {
    "isPro",
    "signingNodePreference",
    "iCloudSyncEnabled",
    "hasSeenOnboarding",
}

# Design tokens that exist in Passo/Theme/AppTheme.swift. A literal that
# duplicates one of these values must use the token instead.
TOKEN_RADII = {"8": "AppSpacing.radiusTag", "12": "AppSpacing.radiusButton", "16": "AppSpacing.radiusCard"}

FORBIDDEN_COMPONENT_IMPORTS = {
    "StoreKit",
    "SwiftData",
    "AVFoundation",
    "Photos",
    "UserNotifications",
    "Network",
    "PassKit",
}

FORBIDDEN_COMPONENT_SYMBOLS = [
    "URLSession",
    "ModelContext",
    "UserDefaults",
    "SKProduct",
    "AVCaptureSession",
]


@dataclass
class Finding:
    check: str
    location: str
    message: str


@dataclass
class Report:
    findings: list[Finding] = field(default_factory=list)

    def fail(self, check: str, location: str, message: str) -> None:
        self.findings.append(Finding(check, location, message))

    @property
    def ok(self) -> bool:
        return not self.findings


class Repo:
    def __init__(self, root: Path):
        self.root = root
        self._swift_cache: dict[str, str] | None = None

    def path(self, rel: str) -> Path:
        return self.root / rel

    def read(self, rel: str) -> str:
        return self.path(rel).read_text(encoding="utf-8", errors="replace")

    def swift_files(self) -> list[Path]:
        out: list[Path] = []
        for root in SOURCE_ROOTS:
            base = self.path(root)
            if base.is_dir():
                out.extend(sorted(base.rglob("*.swift")))
        return out

    def swift_text(self) -> str:
        if self._swift_cache is None:
            chunks = []
            for f in self.swift_files():
                chunks.append(f.read_text(encoding="utf-8", errors="replace"))
            self._swift_cache = "\n".join(chunks)
        return self._swift_cache

    def git_ls_files(self) -> list[str]:
        res = subprocess.run(
            ["git", "ls-files"], cwd=self.root, capture_output=True, text=True, check=True
        )
        return [line for line in res.stdout.splitlines() if line]


# --------------------------------------------------------------------------
# Swift source helpers
# --------------------------------------------------------------------------


def brace_block(text: str, anchor: str) -> str | None:
    """Return the body of the brace-delimited block that starts at `anchor`."""
    idx = text.find(anchor)
    if idx < 0:
        return None
    start = text.find("{", idx)
    if start < 0:
        return None
    depth = 0
    for i in range(start, len(text)):
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                return text[start : i + 1]
    return None


def switch_cases(block: str) -> set[str]:
    """Collect the enum cases covered by the `case` labels inside a switch block."""
    covered: set[str] = set()
    for line in block.splitlines():
        m = re.match(r"\s*case\s+([^\s:]+(?:\s*,\s*[^\s:]+)*)\s*:", line)
        if not m:
            continue
        for part in m.group(1).split(","):
            part = part.strip()
            if part.startswith("."):
                covered.add(part[1:])
            elif part.startswith("self"):
                continue
            else:
                covered.add(part)
    return covered


def ticket_type_cases(text: str) -> list[str]:
    block = brace_block(text, "enum TicketType")
    if block is None:
        return []
    return re.findall(r"case\s+([A-Za-z_][A-Za-z0-9_]*)\s*=", block)


# --------------------------------------------------------------------------
# Checks
# --------------------------------------------------------------------------


def check_ticket_type_touchpoints(repo: Repo, report: Report) -> None:
    """Every TicketType case must be wired through the whole type pipeline.

    Replaces the prose checklist "when adding a ticket type, update TicketType,
    theme, preview fixture, parser classification/extraction, TicketCardView
    and PassBuilder together".
    """
    theme_text = repo.read("Passo/Theme/AppTheme.swift")
    cases = ticket_type_cases(theme_text)
    if not cases:
        report.fail("ticket-type", "Passo/Theme/AppTheme.swift", "could not parse enum TicketType")
        return

    exhaustive_switches = [
        ("var displayName", "displayName"),
        ("var emoji", "emoji"),
        ("init(type:", "TicketTheme.init"),
    ]
    for anchor, label in exhaustive_switches:
        block = brace_block(theme_text, anchor)
        if block is None:
            report.fail("ticket-type", "Passo/Theme/AppTheme.swift", f"missing {label}")
            continue
        covered = switch_cases(block)
        missing = [c for c in cases if c not in covered]
        if missing:
            report.fail(
                "ticket-type",
                "Passo/Theme/AppTheme.swift",
                f"{label} does not handle new case(s): {', '.join(missing)}",
            )

    # Each type must reach the parser, the card and the pass builder.
    for rel, label in [
        ("Passo/Services/TicketParser.swift", "parser"),
        ("Passo/Services/PassBuilder.swift", "pass builder"),
    ]:
        text = repo.read(rel)
        for case in cases:
            if f".{case}" not in text:
                report.fail(
                    "ticket-type", rel, f"new ticket type '{case}' is not handled by the {label}"
                )

    card = repo.read("Passo/Components/TicketCardView.swift")
    if not re.search(r"switch\s+[A-Za-z0-9_.]*ticketType", card):
        report.fail(
            "ticket-type",
            "Passo/Components/TicketCardView.swift",
            "card layout no longer switches on ticket type; new types would be unstyled",
        )

    # Distinct palette per type.
    init_block = brace_block(theme_text, "init(type:")
    if init_block is None:
        return
    palettes: dict[str, tuple[str, ...]] = {}
    current: str | None = None
    for line in init_block.splitlines():
        m = re.match(r"\s*case\s+([A-Za-z_][A-Za-z0-9_]*)\s*:", line)
        if m:
            current = m.group(1)
            palettes.setdefault(current, tuple())
            continue
        hexes = re.findall(r'Color\(hex:\s*"#([0-9A-Fa-f]{6})"\)', line)
        if current and hexes:
            palettes[current] = palettes[current] + tuple(hexes)
    seen: dict[tuple[str, ...], str] = {}
    for case, palette in palettes.items():
        if len(palette) != 4:
            report.fail(
                "ticket-type",
                "Passo/Theme/AppTheme.swift",
                f"theme for '{case}' defines {len(palette)} colors, expected 4 "
                "(backgroundStart, backgroundEnd, accent, accentSecondary)",
            )
            continue
        if palette in seen:
            report.fail(
                "ticket-type",
                "Passo/Theme/AppTheme.swift",
                f"theme for '{case}' is identical to '{seen[palette]}'; each type needs a distinct palette",
            )
        else:
            seen[palette] = case


def check_design_tokens(repo: Repo, report: Report) -> None:
    """Colors come from Theme/; radius literals duplicate a token must use the token."""
    for f in repo.swift_files():
        rel = str(f.relative_to(repo.root))
        if rel.startswith("Passo/Theme/"):
            continue
        text = f.read_text(encoding="utf-8", errors="replace")
        for i, line in enumerate(text.splitlines(), start=1):
            if re.search(r"Color\s*\(\s*(red|green|blue|white)\s*:", line) or "Color(.sRGB" in line:
                report.fail(
                    "design-tokens",
                    f"{rel}:{i}",
                    "raw Color component literal; use Color(hex:) from Passo/Theme/AppTheme.swift",
                )
            m = re.search(r"\.cornerRadius\(\s*([0-9.]+)\s*\)", line)
            if m and m.group(1) in TOKEN_RADII:
                report.fail(
                    "design-tokens",
                    f"{rel}:{i}",
                    f".cornerRadius({m.group(1)}) duplicates {TOKEN_RADII[m.group(1)]}; use the token",
                )


def check_components_purity(repo: Repo, report: Report) -> None:
    """Passo/Components/ holds reusable SwiftUI only: no persistence, network or StoreKit."""
    base = repo.path("Passo/Components")
    if not base.is_dir():
        return
    for f in sorted(base.rglob("*.swift")):
        rel = str(f.relative_to(repo.root))
        text = f.read_text(encoding="utf-8", errors="replace")
        for i, line in enumerate(text.splitlines(), start=1):
            m = re.match(r"\s*import\s+([A-Za-z_]+)", line)
            if m and m.group(1) in FORBIDDEN_COMPONENT_IMPORTS:
                report.fail(
                    "components-purity",
                    f"{rel}:{i}",
                    f"Components/ must not import {m.group(1)}; move the logic to Passo/Services/",
                )
            for sym in FORBIDDEN_COMPONENT_SYMBOLS:
                if re.search(rf"\b{sym}\b", line):
                    report.fail(
                        "components-purity",
                        f"{rel}:{i}",
                        f"Components/ must not reference {sym}; move the logic to Passo/Services/",
                    )


def check_appstorage_keys(repo: Repo, report: Report) -> None:
    """@AppStorage keys come from one allowlist so preference state cannot fork."""
    pattern = re.compile(r'@AppStorage\(\s*"([^"]+)"')
    for f in repo.swift_files():
        rel = str(f.relative_to(repo.root))
        text = f.read_text(encoding="utf-8", errors="replace")
        for i, line in enumerate(text.splitlines(), start=1):
            for key in pattern.findall(line):
                if key not in APPSTORAGE_KEYS:
                    report.fail(
                        "appstorage",
                        f"{rel}:{i}",
                        f'@AppStorage("{key}") is not a known preference key; '
                        f"add it to scripts/lint_agent_rules.py deliberately",
                    )


def check_fatalerror_confinement(repo: Repo, report: Report) -> None:
    """fatalError is reserved for the unrecoverable startup case."""
    for f in repo.swift_files():
        rel = str(f.relative_to(repo.root))
        if rel == "Passo/PassoApp.swift":
            continue
        text = f.read_text(encoding="utf-8", errors="replace")
        for i, line in enumerate(text.splitlines(), start=1):
            if "fatalError(" in line and not line.lstrip().startswith("//"):
                report.fail(
                    "fatal-error",
                    f"{rel}:{i}",
                    "fatalError outside PassoApp.swift; user-recoverable failures must not crash",
                )


def check_no_pass_secrets(repo: Repo, report: Report) -> None:
    """No PassKit signing material in the repository."""
    secret_ext = re.compile(r"\.(p12|p8|pem|key|cer|cert|der|mobileprovision|pkpass)$", re.I)
    for rel in repo.git_ls_files():
        if secret_ext.search(rel):
            report.fail("secrets", rel, "PassKit signing material must never be committed")
    for f in repo.swift_files():
        rel = str(f.relative_to(repo.root))
        text = f.read_text(encoding="utf-8", errors="replace")
        for i, line in enumerate(text.splitlines(), start=1):
            if "-----BEGIN" in line:
                report.fail("secrets", f"{rel}:{i}", "inline key material must never be committed")
            if re.search(r"(signingPassword|passphrase|p12Password)\s*[:=]", line, re.I):
                report.fail("secrets", f"{rel}:{i}", "signing credential must never be in the client")


def check_actor_boundary(repo: Repo, report: Report) -> None:
    """SwiftData models do not cross actor boundaries; TicketSnapshot does."""
    allowed = re.compile(r"\b(TicketSnapshot|TicketType|TicketParser|TicketDTO|TicketActivityAttributes)\b")
    for f in repo.swift_files():
        rel = str(f.relative_to(repo.root))
        text = f.read_text(encoding="utf-8", errors="replace")
        for m in re.finditer(r"^(?:@\w+\s+)*actor\s+([A-Za-z_][A-Za-z0-9_]*)", text, re.M):
            body = brace_block(text, f"actor {m.group(1)}")
            if body is None:
                continue
            for line in body.splitlines():
                stripped = line.strip()
                if not re.match(r"(?:public\s+|private\s+|static\s+|nonisolated\s+)*func\b", stripped):
                    continue
                signature = stripped.split("{")[0]
                scrubbed = allowed.sub("X", signature)
                if re.search(r"\bTicket\b", scrubbed):
                    report.fail(
                        "actor-boundary",
                        f"{rel}",
                        f"actor {m.group(1)} takes the SwiftData model Ticket; pass a TicketSnapshot instead",
                    )


def check_mainactor_services(repo: Repo, report: Report) -> None:
    """Observable services that feed SwiftUI are MainActor-isolated."""
    for f in repo.swift_files():
        rel = str(f.relative_to(repo.root))
        lines = f.read_text(encoding="utf-8", errors="replace").splitlines()
        for i, line in enumerate(lines):
            m = re.match(r"\s*(?:public\s+|final\s+)*class\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*ObservableObject", line)
            if not m:
                continue
            window = "\n".join(lines[max(0, i - 3) : i])
            if "@MainActor" not in window:
                report.fail(
                    "main-actor",
                    f"{rel}:{i + 1}",
                    f"{m.group(1)} is an ObservableObject but is not @MainActor",
                )


def check_destructive_buttons(repo: Repo, report: Report) -> None:
    """Destructive buttons are marked with role: .destructive."""
    destructive = re.compile(r"\b(delete|removeAll|clearAll)\s*\(")
    for f in repo.swift_files():
        rel = str(f.relative_to(repo.root))
        text = f.read_text(encoding="utf-8", errors="replace")
        for m in re.finditer(r"\bButton\b", text):
            action = brace_block(text[m.end() :], "{")
            if action is None or not destructive.search(action):
                continue
            if "role: .destructive" in text[m.start() : m.start() + 160]:
                continue
            line_no = text[: m.start()].count("\n") + 1
            report.fail(
                "destructive",
                f"{rel}:{line_no}",
                "a button performs a destructive action without role: .destructive",
            )


def check_icon_hit_target(repo: Repo, report: Report) -> None:
    """The shared icon button keeps a 44pt hit target.

    GlassPillButton is the single icon-button component; every screen-local
    icon button is expected to use it. Enforcing the component's own frame is
    the checkable form of "icon-only buttons need a 44pt hit target".
    """
    rel = "Passo/Components/GlassCardView.swift"
    text = repo.read(rel)
    block = brace_block(text, "struct GlassPillButton")
    if block is None:
        return  # the component was removed or renamed; not this check's call
    frames = re.findall(r"\.frame\(\s*width:\s*([0-9]+)\s*,\s*height:\s*([0-9]+)", block)
    if not any(int(w) >= 44 and int(h) >= 44 for w, h in frames):
        report.fail(
            "hit-target",
            rel,
            "GlassPillButton must frame its icon at >=44pt; HIG requires a 44pt hit target",
        )


def check_project_membership(repo: Repo, report: Report) -> None:
    """project.yml is the source of truth: every source file is a project member."""
    pbx = repo.read("Passo.xcodeproj/project.pbxproj")
    listed = set(re.findall(r"path = ([A-Za-z0-9_]+\.swift)\b", pbx))
    on_disk = {f.name for f in repo.swift_files()}

    for name in sorted(on_disk - listed):
        report.fail(
            "project-membership",
            f"Passo.xcodeproj/project.pbxproj",
            f"{name} exists on disk but is not a member of any target; add it to project.yml",
        )
    for name in sorted(listed - on_disk):
        report.fail(
            "project-membership",
            "Passo.xcodeproj/project.pbxproj",
            f"{name} is referenced by the project but does not exist on disk",
        )

    if re.search(r"XCRemoteSwiftPackageReference|XCLocalSwiftPackageReference", pbx):
        report.fail(
            "project-membership",
            "Passo.xcodeproj/project.pbxproj",
            "the project has no package dependencies",
        )
    for rel in repo.git_ls_files():
        if os.path.basename(rel) == "Package.swift":
            report.fail("project-membership", rel, "the project has no package dependencies")

    # Every target declared in project.yml exists in the generated project.
    yml = repo.read("project.yml")
    targets_block = brace_block(yml, "targets:")
    declared: set[str] = set()
    if targets_block:
        declared = set(
            re.findall(r"^  ([A-Za-z_][A-Za-z0-9_]*):\s*$", targets_block, re.M)
        )
    built = set(re.findall(r"/\* (\w+) \*/ = \{\s*isa = PBXNativeTarget", pbx))
    for name in sorted(declared - built):
        report.fail(
            "project-membership",
            "project.yml",
            f"target '{name}' is declared but missing from Passo.xcodeproj",
        )


def check_doc_symbols_exist(repo: Repo, report: Report) -> None:
    """Every symbol or path named in AGENTS.md must exist in the source.

    This is the check that would have caught the stale `AppTab` / ModelContainer
    descriptions the prose used to carry.
    """
    agents = repo.path("AGENTS.md")
    if not agents.is_file():
        return
    text = agents.read_text(encoding="utf-8", errors="replace")
    source = repo.swift_text() + "\n" + repo.read("project.yml")

    spans = re.findall(r"`([^`\n]+)`", text)
    for span in spans:
        span = span.strip()
        if not span or any(ch in span for ch in " ()@/\\:\"'=<>+*"):
            continue
        if span.startswith(".") or span.startswith("-"):
            continue
        parts = span.split(".")
        base = parts[0]
        # Only type-shaped names are checked; lowercase words in the prose
        # (commit types, scopes, English terms) are not symbols.
        if not re.match(r"^[A-Z][A-Za-z0-9_]*$", base):
            continue
        if not re.search(rf"\b{re.escape(base)}\b", source):
            report.fail(
                "doc-symbols",
                "AGENTS.md",
                f"`{span}` names '{base}', which does not exist in the source",
            )
            continue
        if len(parts) > 1 and not re.search(rf"\b{re.escape(parts[1])}\b", source):
            report.fail(
                "doc-symbols", "AGENTS.md", f"`{span}` names '{parts[1]}', which does not exist"
            )


def check_doc_paths_exist(repo: Repo, report: Report) -> None:
    """Paths referenced in AGENTS.md must resolve."""
    agents = repo.path("AGENTS.md")
    if not agents.is_file():
        return
    text = agents.read_text(encoding="utf-8", errors="replace")
    names = {f.name for f in repo.swift_files()}
    all_paths = [str(f.relative_to(repo.root)) for f in repo.swift_files()]
    for path in re.findall(r"`([A-Za-z0-9_./-]+\.(?:swift|yml|plist|entitlements|xcstrings))`", text):
        if repo.path(path).exists():
            continue
        if "/" not in path and path in names:
            continue  # a bare file name, referenced from its own directory
        if any(p.endswith("/" + path) for p in all_paths):
            continue  # a path relative to a source root, e.g. `Models/Ticket.swift`
        report.fail("doc-symbols", "AGENTS.md", f"`{path}` does not exist in the repository")


CONVENTIONAL = re.compile(
    r"^(feat|fix|refactor|style|perf|docs|test|chore|build|ci)(\([a-z0-9/-]+\))?!?:\s+\S"
)


def check_doc_case_normalization(repo: Repo, report: Report) -> None:
    """Two tracked paths must not differ only by case.

    `Docs/` and `docs/` collapse on macOS but are distinct on Linux CI, which
    breaks relative links and makes edits appear to vanish.
    """
    seen: dict[str, str] = {}
    for rel in repo.git_ls_files():
        lower = rel.lower()
        if lower in seen and seen[lower] != rel:
            report.fail(
                "doc-symbols",
                rel,
                f"tracked path differs from '{seen[lower]}' only by case; normalize the directory",
            )
        seen[lower] = rel


def check_readme_convention_sync(repo: Repo, report: Report) -> None:
    """README must not repeat enforceable conventions from AGENTS.md.

    A duplicated rule drifts. The README is user-facing; conventions belong to
    the linter and to AGENTS.md, which points at the linter.
    """
    markers = ("## Design And Code Conventions", "## Pull Request Checklist")
    for name in ("README.md", "README_CN.md"):
        path = repo.path(name)
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        for marker in markers:
            if marker in text:
                report.fail(
                    "doc-symbols",
                    name,
                    f"'{marker}' duplicates agent conventions; remove it and link to AGENTS.md",
                )


def check_conventional_commits(repo: Repo, report: Report, commit_range: str | None) -> None:
    """Non-merge commit subjects follow Conventional Commits.

    GitHub's pull-request ref synthesizes a merge commit whose subject is
    `Merge <sha> into <sha>`; it is not authored by the contributor and must
    not be linted. Ordinary commits are still checked strictly.
    """
    if not commit_range:
        return
    res = subprocess.run(
        ["git", "log", "--format=%H%x1f%P%x1f%s", commit_range],
        cwd=repo.root,
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        report.fail("commits", commit_range, f"git log failed: {res.stderr.strip()}")
        return
    for row in res.stdout.splitlines():
        if "\x1f" not in row:
            continue
        oid, parents, subject = row.split("\x1f", 2)
        if len(parents.split()) > 1:
            continue  # merge commit, e.g. GitHub's refs/pull/<n>/merge
        subject = subject.strip()
        if not subject or oid.startswith("0" * 12):
            continue
        if not CONVENTIONAL.match(subject):
            report.fail(
                "commits",
                f"{commit_range}:{oid[:8]}",
                f'"{subject}" is not a Conventional Commit (<type>[scope]: <description>)',
            )


CHECKS = [
    check_ticket_type_touchpoints,
    check_design_tokens,
    check_components_purity,
    check_appstorage_keys,
    check_fatalerror_confinement,
    check_no_pass_secrets,
    check_actor_boundary,
    check_mainactor_services,
    check_destructive_buttons,
    check_icon_hit_target,
    check_project_membership,
    check_doc_symbols_exist,
    check_doc_paths_exist,
    check_doc_case_normalization,
    check_readme_convention_sync,
]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default=str(Path(__file__).resolve().parent.parent))
    ap.add_argument("--commits", default=None, help="git revision range, e.g. main..HEAD")
    args = ap.parse_args()

    repo = Repo(Path(args.repo).resolve())
    report = Report()
    for check in CHECKS:
        try:
            check(repo, report)
        except Exception as exc:  # a broken check must not be silently green
            report.fail(check.__name__, "-", f"check crashed: {exc!r}")
    check_conventional_commits(repo, report, args.commits)

    if report.ok:
        print(f"agent-rules: {len(CHECKS) + 1} checks passed")
        return 0

    by_check: dict[str, list[Finding]] = {}
    for finding in report.findings:
        by_check.setdefault(finding.check, []).append(finding)
    for name, items in sorted(by_check.items()):
        print(f"\n[{name}] {len(items)} violation(s)")
        for item in items[:40]:
            print(f"  {item.location}: {item.message}")
        if len(items) > 40:
            print(f"  ... and {len(items) - 40} more")
    print(f"\nagent-rules: FAILED with {len(report.findings)} violation(s)")
    return 1


if __name__ == "__main__":
    sys.exit(main())
