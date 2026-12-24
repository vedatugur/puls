#!/bin/bash
# Writes the text of a release: how to open the app, and what changed since the release before.
#   scripts/release-notes.sh v1.2.3
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="${1:?a tag, e.g. scripts/release-notes.sh v1.2.3}"
VERSION="${TAG#v}"
HEAD=$(git rev-parse -q --verify "$TAG^{commit}" || git rev-parse HEAD)
BEFORE=$(git describe --tags --abbrev=0 --match 'v[0-9]*' "$HEAD^" 2>/dev/null || true)
cat <<TEXT
**[Puls-$VERSION.zip](https://github.com/vedatugur/puls/releases/download/$TAG/Puls-$VERSION.zip)** runs on Macs with Apple Silicon or Intel, with macOS 15 or later.

1. Unzip it and drag **Puls** to Applications.
2. Open it. macOS says it cannot check the app, because Puls is not signed with a paid Apple developer account.
3. Go to **System Settings → Privacy & Security**, scroll down and press **Open Anyway**. This is asked once.
TEXT
if [ -n "$BEFORE" ]; then
    printf '\n## Since %s\n\n' "$BEFORE"
    changes=$(git log --no-merges --reverse --format='%s' "$BEFORE..$HEAD" | grep -E '^(feat|fix|perf)(\(|:|!)' | sed -E 's/^[a-z]+(\([^)]*\))?!?: */- /' || true)
    echo "${changes:-- Small changes inside the app.}"
else
    printf '\nThe first release. What is in it: https://github.com/vedatugur/puls#what-is-in-it\n'
fi
