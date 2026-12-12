{
  pkgs,
  lib,
  nixpkgs,
  globals,
  ...
}: let
  pkgs-i686 = nixpkgs.legacyPackages.i686-linux;
  stdenv32 = pkgs-i686.stdenv_32bit;
  patchelf = lib.getExe pkgs.patchelf;

  # The same packages and paths as upstream's EngineInstallComplete-050-TgsPatchELFByond.sh
  # (build/package/nix/tgstation-server.nix at the pinned rev)
  exes-rpath = lib.makeLibraryPath [stdenv32.cc.cc.lib];
  libbyond-rpath = lib.makeLibraryPath [pkgs-i686.curl];

  byond-repatch = pkgs.writeShellScript "tgs-byond-repatch" ''
    set -u
    shopt -s nullglob
    interpreter=$(cat ${stdenv32.cc}/nix-support/dynamic-linker)

    # Patches a copy and moves it over, since DreamDaemon outlives TGS's restarts and patchelf
    # can't write a running executable. The running game keeps the old file.
    repatch() {
      local file=$1 tmp=$1.repatch
      shift
      if cp -p "$file" "$tmp" && ${patchelf} "$@" "$tmp" && mv -f "$tmp" "$file"; then
        echo "Patched $file"
      else
        echo "Failed to patch $file" >&2
        rm -f "$tmp"
      fi
    }

    for bin in ${globals.tgs.instances-path}/*/Byond/*/byond/bin; do
      # OpenDream has no DreamDaemon
      [[ -f $bin/DreamDaemon ]] || continue
      bin=$(realpath "$bin")
      for exe in DreamDaemon DreamDownload DreamMaker; do
        file=$bin/$exe
        [[ -f $file ]] || continue
        if [[ $(${patchelf} --print-interpreter "$file") != "$interpreter" ||
              $(${patchelf} --print-rpath "$file") != "$bin:${exes-rpath}" ]]; then
          repatch "$file" --set-interpreter "$interpreter" --set-rpath "$bin:${exes-rpath}"
        fi
      done
      file=$bin/libbyond.so
      if [[ -f $file && $(${patchelf} --print-rpath "$file") != "${libbyond-rpath}" ]]; then
        repatch "$file" --set-rpath "${libbyond-rpath}"
      fi
    done

    exit 0
  '';
in {
  # Upstream patches BYOND's binaries only when TGS installs a version, with that day's store
  # paths, which nothing keeps alive, so once a nixpkgs update moves glibc and the GC removes the old
  # one, DreamMaker and DreamDaemon fail with "required file not found". Patched again on every
  # start (a deploy that moves them restarts TGS), only what points elsewhere. Never fails the start.
  systemd.services.tgstation-server.serviceConfig.ExecStartPre = ["-${byond-repatch}"];
}
