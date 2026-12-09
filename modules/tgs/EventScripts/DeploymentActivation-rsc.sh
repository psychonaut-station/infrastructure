#!/usr/bin/env bash
# Puts the resources PostCompile-rsc.sh zipped into the deployment the game is about to use
# on the CDN (modules/psychonaut/cdn.nix), in this instance's directory. CDN_INSTANCES_DIR
# comes from the CDN module.
set -euo pipefail

zip="$1/tgstation.zip"
cdn="$CDN_INSTANCES_DIR/$(basename "$TGS_INSTANCE_ROOT")"
mkdir -p "$cdn"

# TGS fires this again for a deployment it no longer remembers as active (after a TGS restart),
# so the same zip is skipped and keeps its ETag.
if [[ -f $cdn/tgstation.zip && $(stat -c '%s %Y' "$zip") == $(stat -c '%s %Y' "$cdn/tgstation.zip") ]]; then
  exit 0
fi

# Copied next to it and moved over it, so players never download half an archive. 0640 for Caddy's
# group, since the copy keeps 7z's 0600, which the directory's default ACL can't widen.
cp --preserve=timestamps "$zip" "$cdn/tgstation.zip.new"
chmod 0640 "$cdn/tgstation.zip.new"
mv -f "$cdn/tgstation.zip.new" "$cdn/tgstation.zip"
