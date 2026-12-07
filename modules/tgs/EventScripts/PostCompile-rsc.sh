#!/usr/bin/env bash
# Zips the deployment's resources, which players download (EXTERNAL_RSC_URLS), into the
# deployment's own directory. DeploymentActivation-rsc.sh puts them on the CDN once the
# game uses this deployment, so players joining the running round still get its own.
# 7z is on TGS's PATH.
set -euo pipefail

cd "$1"

rm -f tgstation.zip
7z a -tzip tgstation.zip tgstation.rsc -mx9 -mmt2 >/dev/null
