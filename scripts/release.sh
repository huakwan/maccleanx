#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")/.."

bump_arg=""
push_release=0
dry_run=0
allow_non_main=0

usage() {
    cat <<'EOF'
Usage: ./scripts/release.sh [patch|minor|major|X.Y.Z] [--push] [--dry-run] [--allow-non-main]

Options:
  patch | minor | major | X.Y.Z   Version bump or explicit version (default: patch)
  --push                          Push release commit and tag to origin
  --dry-run                       Preview next version, tag, and commits without modifying files or git
  --allow-non-main                Allow creating a release from a branch other than main
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --push)
            push_release=1
            ;;
        --dry-run)
            dry_run=1
            ;;
        --allow-non-main)
            allow_non_main=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
        *)
            if [[ -n "$bump_arg" ]]; then
                echo "Unexpected extra argument: $1" >&2
                usage >&2
                exit 1
            fi
            bump_arg="$1"
            ;;
    esac
    shift
done

bump_arg="${bump_arg:-patch}"

if [[ ! -f VERSION ]]; then
    echo "Missing VERSION file." >&2
    exit 1
fi

current_version="$(tr -d '[:space:]' < VERSION)"
if [[ ! "$current_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Invalid current VERSION '$current_version' (expected X.Y.Z)." >&2
    exit 1
fi

IFS=. read -r major minor patch <<< "$current_version"

case "$bump_arg" in
    patch)
        next_version="${major}.${minor}.$((patch + 1))"
        ;;
    minor)
        next_version="${major}.$((minor + 1)).0"
        ;;
    major)
        next_version="$((major + 1)).0.0"
        ;;
    *)
        if [[ ! "$bump_arg" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            echo "Invalid version or bump '$bump_arg' (expected patch, minor, major, or X.Y.Z)." >&2
            exit 1
        fi
        if [[ "$bump_arg" == "$current_version" ]]; then
            echo "Target version '$bump_arg' matches current VERSION '$current_version'." >&2
            exit 1
        fi
        next_version="$bump_arg"
        ;;
esac

tag="v${next_version}"
if git rev-parse -q --verify "refs/tags/${tag}" >/dev/null 2>&1; then
    echo "Tag '${tag}' already exists." >&2
    exit 1
fi

if (( ! dry_run )); then
    if [[ -n "$(git status --porcelain)" ]]; then
        echo "Working tree is not clean. Commit or stash changes before releasing." >&2
        exit 1
    fi

    current_branch="$(git rev-parse --abbrev-ref HEAD)"
    if (( ! allow_non_main )) && [[ "$current_branch" != "main" ]]; then
        echo "Releases must be created from 'main' (currently on '$current_branch'; pass --allow-non-main to override)." >&2
        exit 1
    fi
fi

echo "Release summary:"
echo "  Version: ${current_version} -> ${next_version}"
echo "  Tag:     ${tag}"

last_tag="$(git describe --tags --abbrev=0 2>/dev/null || true)"
if [[ -n "$last_tag" ]]; then
    echo "  Commits since ${last_tag}:"
    commits="$(git log "${last_tag}..HEAD" --oneline)"
else
    echo "  Recent commits:"
    commits="$(git log -n 10 --oneline)"
fi

if [[ -n "$commits" ]]; then
    print -r -- "$commits" | sed 's/^/    /'
else
    echo "    (none)"
fi

release_date="$(date +%Y-%m-%d)"
remote_url="$(git remote get-url origin 2>/dev/null || true)"
log_range="${last_tag:+${last_tag}..HEAD}"
log_range="${log_range:-HEAD}"

changelog_entry="$(
    RELEASE_NEXT_VERSION="$next_version" \
    RELEASE_TAG="$tag" \
    RELEASE_LAST_TAG="$last_tag" \
    RELEASE_DATE="$release_date" \
    RELEASE_REMOTE_URL="$remote_url" \
    RELEASE_LOG_RANGE="$log_range" \
    python3 - <<'PY'
import os
import re
import subprocess

next_version = os.environ["RELEASE_NEXT_VERSION"]
tag = os.environ["RELEASE_TAG"]
last_tag = os.environ["RELEASE_LAST_TAG"]
release_date = os.environ["RELEASE_DATE"]
remote_url = os.environ["RELEASE_REMOTE_URL"].strip()
log_range = os.environ["RELEASE_LOG_RANGE"]

repo_url = "https://github.com/huakwan/maczestkit"
if remote_url:
    ssh_match = re.match(r"^git@([^:]+):(.+?)(?:\.git)?$", remote_url)
    https_match = re.match(r"^https?://([^/]+)/(.+?)(?:\.git)?$", remote_url)
    if ssh_match:
        repo_url = f"https://{ssh_match.group(1)}/{ssh_match.group(2)}"
    elif https_match:
        repo_url = f"https://{https_match.group(1)}/{https_match.group(2)}"

raw_log = subprocess.check_output(
    ["git", "log", log_range, "--format=%H%x1f%h%x1f%s"],
    text=True,
)

sections = {
    "feat": ("### Features", []),
    "fix": ("### Bug Fixes", []),
    "perf": ("### Performance Improvements", []),
}
commit_re = re.compile(r"^([a-zA-Z]+)(?:\(([^)]+)\))?!?:\s*(.+)$")

for line in raw_log.splitlines():
    if not line.strip():
        continue
    full_hash, short_hash, subject = line.split("\x1f", 2)
    if "[skip ci]" in subject or re.match(r"^chore(?:\([^)]*\))?:\s*release\b", subject):
        continue
    match = commit_re.match(subject)
    if not match:
        continue
    ctype, scope, desc = match.group(1).lower(), match.group(2), match.group(3).strip()
    if ctype not in sections:
        continue
    prefix = f"**{scope}:** " if scope else ""
    entry = f"* {prefix}{desc} ([{short_hash}]({repo_url}/commit/{full_hash}))"
    sections[ctype][1].append(entry)

if last_tag:
    header = f"## [{next_version}]({repo_url}/compare/{last_tag}...{tag}) ({release_date})"
else:
    header = f"## {next_version} ({release_date})"

parts = [header]
for key in ("feat", "fix", "perf"):
    title, items = sections[key]
    if items:
        parts.append("")
        parts.append(title)
        parts.append("")
        parts.extend(sorted(items, key=str.casefold))

print("\n".join(parts))
PY
)"

if (( dry_run )); then
    echo "  Changelog preview:"
    print -r -- "$changelog_entry" | sed 's/^/    /'
    echo "Dry run complete; no files or git refs were modified."
    exit 0
fi

RELEASE_ENTRY="$changelog_entry" python3 - <<'PY'
import os
from pathlib import Path

entry = os.environ["RELEASE_ENTRY"].strip()
changelog_path = Path("CHANGELOG.md")
if changelog_path.exists():
    content = changelog_path.read_text(encoding="utf-8")
else:
    content = "# Changelog\n"

marker = "# Changelog"
if content.startswith(marker):
    rest = content[len(marker):].lstrip("\r\n")
    updated = f"{marker}\n\n{entry}\n\n{rest}" if rest else f"{marker}\n\n{entry}\n"
else:
    rest = content.lstrip("\r\n")
    updated = f"# Changelog\n\n{entry}\n\n{rest}" if rest else f"# Changelog\n\n{entry}\n"

changelog_path.write_text(updated, encoding="utf-8")
PY

printf '%s\n' "$next_version" > VERSION
git add VERSION CHANGELOG.md
git commit -m "chore: release ${tag}"
git tag -a "$tag" -m "Release ${tag}"

echo "Created release commit and tag ${tag}."
if (( push_release )); then
    git push origin HEAD "$tag"
    echo "Pushed commit and tag ${tag} to origin."
else
    echo "Run the following command to push and trigger the release workflow:"
    echo "  git push origin main --follow-tags"
fi
