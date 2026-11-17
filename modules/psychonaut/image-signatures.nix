# Podman pulls our images (ghcr.io/psychonaut-station/*) only if they are signed with the
# org's cosign key. Its private half is a GitHub org secret, each repo's CI signs with it
# using --recursive, since podman checks the platform's manifest, not the index. A pull of
# an unsigned image fails, so podman-auto-update keeps the old one. Keyless signatures
# can't be used because their identity from GitHub Actions is a URI, podman matches only emails.
# Other images stay unchecked.
_: {
  virtualisation.containers.policy = {
    default = [{type = "insecureAcceptAnything";}];
    transports = {
      docker."ghcr.io/psychonaut-station" = [
        {
          type = "sigstoreSigned";
          keyPath = "${./cosign.pub}";
          # cosign signs the digest, recording only the repository, while we pull a tag
          signedIdentity.type = "matchRepository";
        }
      ];
    };
  };

  # cosign stores signatures in the registry as sha256-<digest>.sig tags
  environment.etc."containers/registries.d/psychonaut-station.yaml".text = ''
    docker:
      ghcr.io/psychonaut-station:
        use-sigstore-attachments: true
  '';
}
