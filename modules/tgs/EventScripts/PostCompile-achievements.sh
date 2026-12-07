#!/usr/bin/env bash
# Puts the achievement icons the website shows on the CDN (modules/psychonaut/cdn.nix), as
# PNGs in this instance's directory. The main instance's are also at /tg/achievements/,
# where the website looks for them. Needs PsychonautStation's
# tools/dmi/state_converter.py. CDN_INSTANCES_DIR comes from the CDN module, python3-pillow
# (a python3 with pillow) is on TGS's PATH.
set -euo pipefail

converter="$1/tools/dmi/state_converter.py"
dmi="$1/icons/ui/achievements/achievements.dmi"

# The icons aren't worth a failed deployment
if [[ ! -f $converter || ! -f $dmi ]]; then
  echo "Achievement icons not updated, the codebase has no $converter or $dmi" >&2
  exit 0
fi

cdn="$CDN_INSTANCES_DIR/$(basename "$TGS_INSTANCE_ROOT")"
mkdir -p "$cdn"

cd "$1/tools"
if ! python3-pillow -m dmi.state_converter "$dmi" "$cdn/achievements" >/dev/null; then
  echo "Achievement icons not updated, the conversion failed" >&2
fi
