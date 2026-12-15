#!/bin/bash
# kernel-dev-import.sh - import OpenEmbedded changes into kernel-dev.yaml
#
# Generate a patch for muen kernel-dev.yaml based on openembedded-core's
# kernel-devsrc.bb.
#
# == Usage, dry-run ==
#
#   $ ./kernel-dev-import.sh kernel-dev.yaml <openembedded-core-repo> | colordiff
#
# Upstream changes are identified based on our last import commit in the
# "last import" line. The raw kernel-devsrc.bb diff is translated into our
# kernel-dev.yaml shape and filtered so that Muen-specific lines are
# preserved.
#
# Script output is the final ready-to-review patch, but note that applying
# it using git will not work in most cases, GNU patch using high fuzz
# factor has proved to be more reliable at doing the right thing for this
# non-standard use-case. See usage below.
#
# == Usage, apply patch (idempotent) ==
#
#   $ DRY_RUN=0 kernel-dev-import.sh kernel-dev.yaml <openembedded-core-repo>
#
set -euo pipefail

DRY_RUN=${DRY_RUN:-1} #< Dry-Run by default. Set to "patch" to actually apply.

usage() { echo "usage: $0 <kernel-dev.yaml> <path/to/openembedded-core.git>" >&2; }

if [ "$#" -lt 2 ]; then
    usage
    exit 1
fi

YAML=$1
OE=$2
BB=meta/recipes-kernel/linux/kernel-devsrc.bb

[ -f "$YAML" ]    || { echo "error: yaml not found: $YAML" >&2; exit 1; }
[ -d "$OE/.git" ] || { echo "error: not a git repo: $OE" >&2; exit 1; }

# Find the o-e base commit our yaml was last imported from.
LAST=$(grep -m1 -E 'Last import from commit [0-9a-f]+' "$YAML" \
        | sed -E 's/.*commit ([0-9a-f]+).*/\1/')

if [ -z "$LAST" ]; then
    echo "error: no 'Last import from commit <sha>' line found in $YAML" >&2
    exit 1
fi

git -C "$OE" cat-file -e "$LAST^{commit}" 2>/dev/null \
    || { echo "error: pin commit '$LAST' not in $OE" >&2; exit 1; }

CUR=$(git -C "$OE" rev-parse --short HEAD)

# Identify and print changes in kernel-devsrc,
#   between last import and current o-e HEAD.
set -- "$LAST..$CUR" -- "$BB"

[ "$(git -C "$OE" rev-list --count "$@")" -ne 0 ] || { echo>&2 "Already up-to-date"; exit 1; }

echo "=== Upstream commits since last import: ===" >&2
echo>&2

git -C "$OE" log --oneline "$@" | sed 's/^/    /' >&2

if [ "$DRY_RUN" = 1 ] ; then
	echo>&2
	echo "=== Massaged diff ===" >&2
fi

# Patch-translation & filtering.
#
# Reads kernel-devsrc.bb diff on stdin, emits kernel-dev.yaml shaped
# packageScript body.
filter_muen_patch() {
    sed -E \
        -e 's|\$kerneldir/build|\$kerneldir|g' \
        -e 's|\$\{B\}|\$\{__BUILD_DIR\}|g' \
        -e 's|\$\{S\}|\$\{__BUILD_DIR\}/source|g' \
        -e 's|\$\{USRBINPATH\}|/usr/bin|g' \
        -e '/^[ +-]*chown/d' \
	\
	-e 's|^diff .*$|diff a/'"$YAML b/$YAML|" \
        -e 's|(^--- a/).*$|\1classes/kernel-dev.yaml|' \
        -e 's|(^\+\+\+ b/).*$|\1classes/kernel-dev.yaml|' \
	\
	-e '/-.*# MUEN SPECIFIC - KEEP THIS/d'
}
check_is_yaml_dirty () {
	git diff-files --quiet -- "$YAML" || { echo>&2 "$YAML is dirty!"; exit 1; }
}

# Generate the translated, filtered incremental patch or apply
git -C "$OE" diff -U0 \
    --ignore-matching-lines='^[^[:space:]]' \
    $LAST..$CUR \
    -- "$BB" \
    | filter_muen_patch \
    | { [ "$DRY_RUN" != 1 ] && { check_is_yaml_dirty && patch -p1 -F3 --merge; } || cat; }

# Bump last import hash
if [ "$DRY_RUN" != 1 ] ; then
	sed -i -E "s/Last import from commit [0-9a-f]+/Last import from commit $CUR/" "$YAML"
fi

exit 0
