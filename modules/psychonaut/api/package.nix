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
  # reqwest's native-tls
  nativeBuildInputs = [pkg-config];
  buildInputs = [openssl];
  meta.mainProgram = "psychonaut-api";
}
