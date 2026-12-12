#!/usr/bin/env bash
# Cut a release: bump metadata.json, tag, push and publish a GitHub release with an archive.
#
#   scripts/release.sh 1.2.0
#
# The matching section of CHANGELOG.md is used as the release notes.
set -euo pipefail

cd "$(dirname "$0")/.."

version="${1:-}"
if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]]; then
    echo "usage: scripts/release.sh <MAJOR.MINOR.PATCH>" >&2
    exit 2
fi

tag="v$version"
archive="caelestia-polkit-agent-$tag.tar.gz"

if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
    echo "tag $tag already exists" >&2
    exit 1
fi

if [[ -n "$(git status --porcelain)" ]]; then
    echo "working tree is not clean" >&2
    exit 1
fi

if ! grep -q "^## \[$version\]" CHANGELOG.md; then
    echo "CHANGELOG.md has no '## [$version]' section - write it first" >&2
    exit 1
fi

echo "==> metadata.json -> $version"
python3 - "$version" <<'PY'
import json, sys
version = sys.argv[1]
path = "metadata.json"
data = json.load(open(path, encoding="utf-8"))
data["version"] = version
open(path, "w", encoding="utf-8").write(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
PY

git add metadata.json CHANGELOG.md
git commit -qm "chore(release): $tag"

echo "==> tagging $tag"
git tag -a "$tag" -m "$tag"

echo "==> pushing"
git push origin main
git push origin "$tag"

notes="$(mktemp)"
awk -v v="$version" '
    $0 ~ "^## \\[" v "\\]" { inside = 1; next }
    inside && /^## \[/ { exit }
    inside { print }
' CHANGELOG.md > "$notes"

echo "==> GitHub release $tag"
gh release create "$tag" --title "$tag" --notes-file "$notes"

echo "==> archive $archive"
git archive --format=tar.gz --prefix="caelestia-polkit-agent-$tag/" "$tag" -o "$archive"
gh release upload "$tag" "$archive"
rm -f "$archive" "$notes"

echo "done: https://github.com/dev-eber/caelestia-polkit-agent/releases/tag/$tag"
