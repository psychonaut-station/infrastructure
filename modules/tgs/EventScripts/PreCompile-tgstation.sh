#!/usr/bin/env bash

# NixOS port of the codebase's tools/tgs_scripts/PreCompile.sh. Keep the two in sync. The upstream
# script installs its tools with apt, rustup and `curl | bash`. Here they come from the service's
# extra-path (cargo with the i686 target, bun, git, clang) and the cross-compile variables set on
# the service in default.nix. TGS passes the deployment directory as $1 and sets TGS_INSTANCE_ROOT.
set -euxo pipefail

deploy_dir="$1"

# Library checkouts and build caches. They persist between deployments, so later builds only fetch
# and rebuild what changed. This script lives in read-only /etc, hence a separate directory.
work_dir="${TGS_INSTANCE_ROOT}/Configuration/EventScriptsScratch"
mkdir -p "$work_dir"

# Library versions: RUST_G_VERSION, DREAMLUAU_VERSION, ...
cd "$deploy_dir"
. ./dependencies.sh

# Clones or updates a Rust library, builds it for i686 and copies it into the deployment.
build_rust_lib() {
  local name="$1" url="$2" version="$3" lib="$4"

  cd "$work_dir"
  if [ ! -d "$name" ]; then
    git clone "$url" "$name"
  else
    git -C "$name" fetch --tags
  fi
  cd "$name"
  git checkout --force "$version"
  PKG_CONFIG_ALLOW_CROSS=1 cargo build --ignore-rust-version --release --target=i686-unknown-linux-gnu
  cp -f "target/i686-unknown-linux-gnu/release/$lib" "$deploy_dir/$lib"
}

build_rust_lib rust-g https://github.com/tgstation/rust-g "$RUST_G_VERSION" librust_g.so
build_rust_lib dreamluau "https://github.com/${DREAMLUAU_REPO:-tgstation/dreamluau}" "$DREAMLUAU_VERSION" libdreamluau.so
# tg haven't updated dependencies.sh or PreCompile.sh to include navmap_pathfinder yet
build_rust_lib navmap_pathfinder "https://github.com/CabinetOnFire/navmap-pathfinder" "v1.0.14" libnavmap_pathfinder.so

# tgui. javascript.sh uses the bun on PATH and only downloads one when none is found.
cd "$deploy_dir"
TG_BOOTSTRAP_CACHE="$work_dir" CBT_BUILD_MODE="TGS" tools/bootstrap/javascript.sh tools/build/build.ts
