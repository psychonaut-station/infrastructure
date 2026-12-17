# attic over HTTPS. Its proxy gets a certificate over ACME (pebble here, Let's Encrypt on the hosts)
# by TLS-ALPN on the port systemd holds, atticd itself isn't reachable, the host makes the cache,
# private, a path pushed from a client is served with a token, and Nix fetches it with the token
# in netrc, and the daily ANALYZE makes chunk lookups use their index.
{
  globals,
  hostPkgs,
  ...
}: let
  inherit (globals) attic;
  inherit (attic) domain;
  url = "https://${domain}";
  # The name resolves to the server on every node, as the A record does
  hosts = {nodes, ...}: {
    networking.hosts.${nodes.server.networking.primaryIPAddress} = [domain];
  };
in {
  name = "attic";

  nodes = {
    acme = {
      imports = ["${hostPkgs.path}/nixos/tests/common/acme/server" hosts];
    };

    server = {
      lib,
      pkgs,
      nodes,
      ...
    }: {
      imports = [
        ../modules/base.nix # for networking.* rules
        ../modules/attic.nix
        hosts
      ];
      # The tests' secrets hold placeholders, attic needs a real key. In the store, a test value.
      services.atticd.environmentFile = lib.mkForce (pkgs.runCommand "attic-env" {} ''
        echo "ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=$(${lib.getExe pkgs.openssl} genrsa -traditional 4096 | base64 -w0)" > $out
      '');
      psychonaut.https.acme-ca = "https://${nodes.acme.test-support.acme.caDomain}/dir";
      # pebble's API certificate
      security.pki.certificateFiles = [nodes.acme.test-support.acme.caCert];
      # The test's network is a private range, which the proxy is denied on the hosts
      systemd.services.https-proxy.serviceConfig.IPAddressAllow = "192.168.1.0/24";
      environment.systemPackages = [pkgs.sqlite];
    };

    client = {
      pkgs,
      nodes,
      ...
    }: {
      imports = [hosts];
      security.pki.certificateFiles = [nodes.acme.test-support.acme.caCert];
      environment.systemPackages = [pkgs.netcat pkgs.curl pkgs.attic-client];
      nix.settings.experimental-features = ["nix-command"];
    };
  };

  testScript = ''
    start_all()
    acme.wait_for_unit("pebble.service")
    server.wait_for_unit("atticd.service")
    # The cache comes with the host, private
    server.wait_for_unit("attic-cache.service")
    # Its first try may have come before pebble was up
    server.systemctl("restart https-proxy.service")

    with subtest("only the proxy is reachable"):
        client.fail("nc -z -w 5 server ${toString attic.port}")

    with subtest("the proxy's certificate comes over ACME"):
        # pebble makes a new root on every start, nothing else trusts it
        client.succeed("curl -sf https://acme.test:15000/roots/0 > /tmp/root.pem")
        client.wait_until_succeeds("curl -s -o /dev/null --cacert /tmp/root.pem ${url}/", timeout=120)

    with subtest("a pushed path is served with a token"):
        token = server.succeed(
            "atticd-atticadm make-token --sub client --validity '1 hour'"
            " --pull ${attic.cache} --push ${attic.cache}"
        ).strip()
        env = "SSL_CERT_FILE=/tmp/root.pem"
        client.succeed(f"{env} attic login server ${url}/ {token}")
        client.succeed(f"{env} attic cache info server:${attic.cache} 2>&1 | grep -x ' *Public: false'")
        path = client.succeed("echo pushed > /tmp/file && nix-store --add /tmp/file").strip()
        client.succeed(f"{env} attic push server:${attic.cache} {path}")
        hash = path.removeprefix("/nix/store/").split("-")[0]
        narinfo = f"${url}/${attic.cache}/{hash}.narinfo"
        # Private, nothing without the token
        client.succeed(f"curl -s -o /dev/null -w '%{{http_code}}' --cacert /tmp/root.pem {narinfo} | grep -x 401")
        client.succeed(f"curl -sf --cacert /tmp/root.pem -H 'Authorization: Bearer {token}' {narinfo} | grep 'StorePath: {path}'")

    with subtest("Nix substitutes from it with the token in netrc"):
        client.succeed(
            f"echo 'machine ${domain} password {token}' > /tmp/netrc",
            f"nix-store --delete {path}",
            f"NIX_SSL_CERT_FILE=/tmp/root.pem nix copy --from '${url}/${attic.cache}' --option netrc-file /tmp/netrc --no-check-sigs {path}",
            f"test -e {path}",
        )

    with subtest("ANALYZE makes a chunk lookup use the chunk's hash"):
        lookup = (
            "sqlite3 -readonly /var/lib/atticd/server.db \"EXPLAIN QUERY PLAN SELECT id FROM chunk"
            " WHERE chunk_hash = 'x' AND state = 'V' AND compression = 'zstd' LIMIT 1\""
        )
        # A chunk each, all valid, so only the hash tells them apart
        paths = client.succeed("for i in $(seq 10); do echo $i > /tmp/f$i && nix-store --add /tmp/f$i; done")
        client.succeed(f"{env} attic push server:${attic.cache} {' '.join(paths.split())}")
        server.succeed(f"{lookup} | grep idx-chunk-state-holders")
        server.succeed("systemctl start attic-analyze.service")
        server.succeed(f"{lookup} | grep idx-chunk-chunk-hash")
  '';
}
