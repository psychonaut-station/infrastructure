# attic, public. Its push site's proxy gets a certificate over ACME (pebble here, Let's Encrypt on
# the hosts) by TLS-ALPN on the port systemd holds, atticd itself isn't reachable, the host makes
# the cache and keeps it public, a client pushes with a token, the read site (Caddy, behind the
# tunnel on the hosts) serves Nix's paths and nothing else, with no token and the Cache-Control
# Cloudflare keeps them by, and the daily ANALYZE makes chunk lookups use their index.
{
  globals,
  hostPkgs,
  ...
}: let
  inherit (globals) attic;
  push = "https://${attic.push-domain}";
  read = "http://${attic.domain}:${toString globals.caddy.port}";
  # The push name resolves to the server on every node, as the A record does
  hosts = {nodes, ...}: {
    networking.hosts.${nodes.server.networking.primaryIPAddress} = [attic.push-domain];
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
      # As cloudflared reaches Caddy
      networking.hosts."127.0.0.1" = [attic.domain];
      # The tests' secrets hold placeholders, attic needs a real key. In the store, a test value.
      services.atticd.environmentFile = lib.mkForce (pkgs.runCommand "attic-env" {} ''
        echo "ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=$(${lib.getExe pkgs.openssl} genrsa -traditional 4096 | base64 -w0)" > $out
      '');
      psychonaut.https.acme-ca = "https://${nodes.acme.test-support.acme.caDomain}/dir";
      # pebble's API certificate
      security.pki.certificateFiles = [nodes.acme.test-support.acme.caCert];
      # The test's network is a private range, which the proxy is denied on the hosts
      systemd.services.https-proxy.serviceConfig.IPAddressAllow = "192.168.1.0/24";
      environment.systemPackages = [pkgs.sqlite pkgs.curl];
      nix.settings.experimental-features = ["nix-command"];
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
    server.wait_for_unit("attic-cache.service")
    server.wait_for_unit("caddy.service")
    # Its first try may have come before pebble was up
    server.systemctl("restart https-proxy.service")

    with subtest("only the push site's proxy is reachable"):
        client.fail("nc -z -w 5 server ${toString attic.port}")
        client.fail("nc -z -w 5 server ${toString globals.caddy.port}")

    with subtest("the push site's certificate comes over ACME"):
        # pebble makes a new root on every start, nothing else trusts it
        client.succeed("curl -sf https://acme.test:15000/roots/0 > /tmp/root.pem")
        client.wait_until_succeeds("curl -s -o /dev/null --cacert /tmp/root.pem ${push}/", timeout=120)

    env = "SSL_CERT_FILE=/tmp/root.pem"
    token = server.succeed(
        "atticd-atticadm make-token --sub client --validity '1 hour'"
        " --pull ${attic.cache} --push ${attic.cache} --configure-cache ${attic.cache}"
        " --configure-cache-retention ${attic.cache}"
    ).strip()

    with subtest("the cache comes with the host, public, and a client pushes with a token"):
        client.succeed(f"{env} attic login server ${push}/ {token}")
        client.succeed(f"{env} attic cache info server:${attic.cache} 2>&1 | grep -x ' *Public: true'")
        path = client.succeed("echo pushed > /tmp/file && nix-store --add /tmp/file").strip()
        client.succeed(f"{env} attic push server:${attic.cache} {path}")

    hash = path.removeprefix("/nix/store/").split("-")[0]
    narinfo = f"${read}/${attic.cache}/{hash}.narinfo"

    import re

    def headers(url, *args):
        return server.succeed(f"curl -s -o /dev/null -D - {' '.join(args)} {url}").lower()

    with subtest("the read site serves Nix's paths with no token, for Cloudflare to keep"):
        h = headers(narinfo)
        assert h.startswith("http/1.1 200"), h
        assert "cache-control: public, max-age=3600" in h, h
        nar = server.succeed(f"curl -sf {narinfo} | sed -n 's/^URL: //p'").strip()
        h = headers(f"${read}/${attic.cache}/{nar}")
        # Under the retention period, so fetches keep reaching attic
        m = re.search(r"cache-control: public, max-age=(\d+)", h)
        assert m and 0 < int(m.group(1)) < ${toString attic.retention-days} * 86400, h
        h = headers("${read}/${attic.cache}/nix-cache-info")
        assert "cache-control: public, max-age=3600" in h, h
        # A path pushed later must be found, so a miss isn't kept
        h = headers(f"${read}/${attic.cache}/{'0' * 32}.narinfo")
        assert h.startswith("http/1.1 404") and "cache-control: no-store" in h, h

    with subtest("the push site serves only the API, no paths"):
        for url in [f"${push}/${attic.cache}/{hash}.narinfo", "${push}/${attic.cache}/nix-cache-info"]:
            client.succeed(f"curl -s -o /dev/null -w '%{{http_code}}' --cacert /tmp/root.pem {url} | grep -x 404")

    with subtest("the read site serves nothing else"):
        for url, args in [
            ("${read}/_api/v1/cache-config/${attic.cache}", ""),
            ("${read}/", ""),
            (narinfo, "-X DELETE"),
            (f"{narinfo}?x=1", ""),
            ("${read}/_api/v1/upload-path", "-X PUT"),
        ]:
            h = headers(url, args)
            assert h.startswith("http/1.1 404"), (url, args, h)

    with subtest("Nix substitutes from the read site with no token"):
        server.succeed(f"nix copy --from '${read}/${attic.cache}' --no-check-sigs {path}", f"test -e {path}")

    with subtest("attic use with no token points Nix at the read site, and no netrc"):
        client.succeed(
            f"{env} attic login read ${push}/",
            f"{env} attic use read:${attic.cache}",
            "grep -x 'substituters = .*${attic.domain}/${attic.cache}.*' ~/.config/nix/nix.conf",
            "! grep netrc ~/.config/nix/nix.conf",
        )

    with subtest("the read site drops a token, and the host makes the cache public again"):
        client.succeed(f"{env} attic cache configure server:${attic.cache} --private")
        auth = f"-H 'Authorization: Bearer {token}'"
        assert headers(narinfo, auth).startswith("http/1.1 401")
        server.succeed(f"curl -sf {auth} http://127.0.0.1:${toString attic.port}/${attic.cache}/{hash}.narinfo")
        server.systemctl("restart attic-cache.service")
        assert headers(narinfo).startswith("http/1.1 200")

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
