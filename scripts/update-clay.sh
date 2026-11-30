#!/usr/bin/env bash
# Vendor the clay Odin bindings into vendor/odin/clay.
# Usage: scripts/update-clay.sh [tag]   (defaults to the most recent clay tag)

set -euo pipefail

CLAY_URL="https://github.com/nicbarker/clay"
DEST="vendor/odin/clay"
BINDINGS_DIR="bindings/odin/clay-odin"
EXTRA_FILES=(LICENSE.md README.md clay.h)

cd "$(git rev-parse --show-toplevel)"

tag="${1:-}"
if [[ -z "$tag" ]]; then
    tag="$(git ls-remote --tags --refs --sort=-v:refname "$CLAY_URL" | head -n1 | sed 's|.*refs/tags/||')"
    [[ -n "$tag" ]] || { echo "error: no tag found on $CLAY_URL" >&2; exit 1; }
    echo "No tag given, using latest: $tag"
fi

echo "Fetching clay $tag..."
git fetch --quiet --no-tags "$CLAY_URL" "refs/tags/$tag" \
    || { echo "error: tag '$tag' not found on $CLAY_URL" >&2; exit 1; }
commit="$(git rev-parse "FETCH_HEAD^{commit}")"

git rm -r -q -f --cached --ignore-unmatch -- "$DEST"
rm -rf -- "$DEST"

git read-tree --prefix="$DEST/" -u "$commit:$BINDINGS_DIR"
for file in "${EXTRA_FILES[@]}"; do
    git show "$commit:$file" > "$DEST/$file"
done
git add -- "$DEST"

if git diff --cached --quiet -- "$DEST"; then
    echo "$DEST is already up to date with clay $tag"
    exit 0
fi

git commit --quiet -m "Update clay Odin bindings to $tag" -m "From $CLAY_URL at $commit" -- "$DEST"
echo "Committed clay $tag ($commit) into $DEST"
git show --stat HEAD
