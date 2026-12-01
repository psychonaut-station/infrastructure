#!/usr/bin/env bash
# Every action a workflow uses is pinned by its full commit SHA.
set -euo pipefail

status=0
while IFS= read -r -d "" file; do
  while IFS= read -r hit; do
    line=${hit%%:*}
    ref=${hit#*:}
    ref=${ref%%#*}
    ref=${ref#*uses:}
    ref=$(tr -d "\"' " <<<"$ref")
    case "$ref" in
    ./* | docker://*@sha256:*) continue ;;
    esac
    if ! [[ $ref =~ ^[^@]+@[0-9a-f]{40}$ ]]; then
      echo "$file:$line: $ref is not pinned by commit SHA"
      status=1
    fi
  done < <(grep -nE '^[[:space:]]*(-[[:space:]]*)?uses:' "$file" || true)
done < <(find .github -type f \( -name '*.yml' -o -name '*.yaml' \) -print0)
exit "$status"
