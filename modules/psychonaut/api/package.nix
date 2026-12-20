{
  rustPlatform,
  pkg-config,
  openssl,
  src,
}:
rustPlatform.buildRustPackage {
  pname = "psychonaut-api";
  version = src.shortRev or "dirty";
  inherit src;
  cargoLock.lockFile = "${src}/Cargo.lock";
  # No tests, the check phase would only compile it again
  doCheck = false;
  # reqwest's native-tls
  nativeBuildInputs = [pkg-config];
  buildInputs = [openssl];
  meta.mainProgram = "psychonaut-api";
  # The game tables it writes to, it only reads (SELECT) the others.
  passthru.gameTableGrants = {
    discord_links = "INSERT, UPDATE";
  };
}
