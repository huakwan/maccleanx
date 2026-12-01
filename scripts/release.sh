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

if (( dry_run )); then
    echo "Dry run complete; no files or git refs were modified."
    exit 0
fi

printf '%s\n' "$next_version" > VERSION
git add VERSION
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
