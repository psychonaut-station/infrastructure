# agenix uses a post-quantum age identity, since age can't encrypt to an ML-DSA SSH key and won't
# mix post-quantum and classic recipients. Read from /persist before the bind mounts. Not generated
# here, since the secrets must be encrypted to it before first boot (--extra-files or a restore).
{globals, ...}: let
  dir = "${globals.persist.root}/age";
in {
  imports = [./backup/options.nix];

  age.identityPaths = ["${dir}/host-identity"];

  # agenix doesn't check its mode, and it comes from outside (--extra-files, a restore)
  systemd.tmpfiles.rules = [
    "d ${dir} 0700 root root -"
    "z ${dir}/host-identity 0400 root root -"
  ];

  # A restored host can decrypt its secrets again
  psychonaut.backup.include = [dir];
}
