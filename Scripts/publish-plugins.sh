#!/bin/bash
# Pushes each folder under plugins/ to the repository it is installed from,
# with its part of the history. The main repository is where changes are made.
#
#   Scripts/publish-plugins.sh [plugin ...]     default: all
set -euo pipefail
OWNER="${SUNMAO_PLUGIN_OWNER:-shinyypig}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ -n "$(git status --porcelain plugins)" ]; then
    echo "error: plugins/ has changes that are not committed" >&2
    exit 1
fi

if [ $# -eq 0 ]; then set -- $(ls plugins); fi
for id in "$@"; do
    echo "== $id"
    commit="$(git subtree split --quiet --prefix="plugins/$id")"
    # Never forced: a repository that has commits of its own is left alone.
    git push "https://github.com/$OWNER/sunmao-plugin-$id.git" "$commit:refs/heads/main"
done
