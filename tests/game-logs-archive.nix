# The raw game logs' archive (modules/psychonaut/game-logs/archive.nix). Old logs move gzipped into
# the bucket (a local directory here, B2 on the hosts) and leave the instance, new ones stay. Caddy
# serves the archive only with a valid Cloudflare Access token, checked with the keys the host
# copies from a stand-in for Cloudflare, and answers everything else 401.
{
  globals,
  lib,
  hostPkgs,
  ...
}: let
  inherit (globals.caddy) port access-certs-port;
  domain = globals.logs-archive.domain;

  access-host = "access.test";
  bucket = "/srv/bucket";
  instance = "${globals.tgs.instances-path}/main";
  logs = "${instance}/Configuration/GameStaticFiles/data/logs";
  socket = "/run/game-logs-archive.sock";

  # The stand-in's certificate, which the host trusts
  tls = hostPkgs.runCommand "access-test-tls" {nativeBuildInputs = [hostPkgs.openssl];} ''
    mkdir $out
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 3650 -subj /CN=${access-host} \
      -addext subjectAltName=DNS:${access-host} -keyout $out/key.pem -out $out/cert.pem 2>/dev/null
  '';

  # The bucket, which the hosts have in the key files
  bucket-env = hostPkgs.writeText "bucket-env" "RCLONE_CONFIG_ARCHIVE_REMOTE=${bucket}\n";

  probe = node: let
    # A store path outside the unit's closure. Only its name, or it would be in the probe's.
    caddy = builtins.unsafeDiscardStringContext "${node.services.caddy.package}";
  in
    hostPkgs.writeShellScript "archive-probe" ''
      set -eu
      for path in /run/tgstation-server/appsettings.Production.yml /etc/shadow /var/backup/mysql/dump.sql \
        /run/agenix /nix/var/nix/daemon-socket/socket /persist /var/lib/nixos /etc/ssh ${caddy}; do
        if [[ -e $path || -L $path ]]; then
          echo "The unit sees $path"
          exit 1
        fi
      done
      [[ -d ${logs} ]]
      RCLONE_CONFIG= ${lib.getExe node.nixpkgs.pkgs.rclone} cat --http-url https://${access-host}/ --http-no-head \
        :http:cdn-cgi/access/certs > /dev/null
    '';
in {
  name = "game-logs-archive";

  extraPythonPackages = p: [p.jwcrypto];

  nodes.machine = {
    config,
    pkgs,
    ...
  }: {
    imports = [../modules/psychonaut/game-logs/archive.nix];

    psychonaut.tgs.instances = [
      {
        name = "main";
        port = 1337;
        logs-archive.enable = true;
      }
      {
        name = "other";
        port = 1338;
      }
    ];

    # The bucket, readable by the server's dynamic user
    systemd.tmpfiles.rules = ["d ${bucket} 0755 root root -"];
    systemd.services.game-logs-archive.confinement.packages = [(probe config)];
    systemd.services.game-logs-archive.serviceConfig = {
      BindPaths = [bucket];
      UMask = lib.mkForce "0022";
      EnvironmentFile = lib.mkForce ["${bucket-env}"];
    };
    systemd.services.game-logs-archive-http.serviceConfig.EnvironmentFile = lib.mkForce ["${bucket-env}"];

    # resolv.conf a link into /run, as on the hosts
    services.resolved.enable = true;

    # Cloudflare's keys, from a stand-in over HTTPS
    psychonaut.cloudflare-access.certs-url = "https://${access-host}/cdn-cgi/access/certs";
    networking.hosts."127.0.0.1" = [access-host];
    security.pki.certificateFiles = ["${tls}/cert.pem"];

    systemd.services.access-stand-in = {
      wantedBy = ["multi-user.target"];
      before = ["cloudflare-access-certs.service"];
      serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${pkgs.writeText "stand-in.py" ''
        import http.server, ssl

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                try:
                    body = open("/srv/access/certs", "rb").read()
                except FileNotFoundError:
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        server = http.server.HTTPServer(("127.0.0.1", 443), Handler)
        context = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
        context.load_cert_chain("${tls}/cert.pem", "${tls}/key.pem")
        server.socket = context.wrap_socket(server.socket, server_side=True)
        server.serve_forever()
      ''}";
    };

    # The logs are another user's, 0600 in 0700 directories, like TGS's
    users.users.game = {
      isSystemUser = true;
      group = "game";
    };
    users.groups.game = {};
  };

  testScript = {nodes, ...}: let
    nobody = "setpriv --reuid nobody --regid nogroup --clear-groups";
    python = "${nodes.machine.nixpkgs.pkgs.python3}/bin/python3";
  in ''
    import base64
    import json
    import re
    import shlex
    import time
    from jwcrypto import jwk, jwt

    team = "https://${globals.cloudflare.access.team}.cloudflareaccess.com"
    audience = "${globals.logs-archive.access-audience}"

    def key(kid):
        k = jwk.JWK.generate(kty="RSA", size=2048, kid=kid, alg="RS256", use="sig")
        return k

    def publish(*keys):
        machine.succeed("mkdir -p /srv/access")
        jwks = {"keys": [json.loads(k.export_public()) for k in keys]}
        machine.succeed(f"echo {shlex.quote(json.dumps(jwks))} > /srv/access/certs")
        # It may have given up while there were none
        machine.succeed("systemctl reset-failed cloudflare-access-certs.service; systemctl restart cloudflare-access-certs.service")

    def token(signer, kid=None, **claims):
        now = int(time.time())
        payload = {"iss": team, "aud": [audience], "email": "admin@example.com", "sub": "admin", "iat": now, "nbf": now, "exp": now + 3600, "type": "app"}
        payload.update(claims)
        t = jwt.JWT(header={"alg": "RS256", "kid": kid or signer.kid}, claims=payload)
        t.make_signed_token(signer)
        return t.serialize()

    def unsigned():
        part = lambda value: base64.urlsafe_b64encode(json.dumps(value).encode()).rstrip(b"=").decode()
        claims = {"iss": team, "aud": [audience], "email": "admin@example.com", "exp": int(time.time()) + 3600}
        return f"{part({'alg': 'none', 'typ': 'JWT'})}.{part(claims)}."

    def curl(path, *options):
        return machine.succeed(f"curl -s -D - -H 'Host: ${domain}' {' '.join(options)} 'http://127.0.0.1:${toString port}{path}'")

    def status(path, *options):
        return int(curl(path, *options).split()[1])

    def access(t):
        return f"-H 'Cf-Access-Jwt-Assertion: {t}'"

    def header(response, name):
        match = re.search(rf"^{name}: (.*?)\r$", response, re.MULTILINE | re.IGNORECASE)
        return match and match.group(1)

    old_round = "${logs}/2026/01/02/round-1"
    new_round = "${logs}/2026/12/20/round-9"
    # An instance that doesn't enable the archive
    other_round = "${globals.tgs.instances-path}/other/Configuration/GameStaticFiles/data/logs/2026/01/02/round-1"

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("caddy.service")
    current = key("current")
    valid = token(current)

    with subtest("without keys nothing gets in"):
        assert status("/", access(valid)) == 401

    with subtest("old logs move gzipped, new ones and another instance's stay"):
        machine.succeed(f"""
            # A bind mount from /persist like on the hosts, where the unit hides /persist
            mkdir -p /persist/system${globals.tgs.root-path} ${globals.tgs.root-path}
            mount --bind /persist/system${globals.tgs.root-path} ${globals.tgs.root-path}
            install -d -m 0700 -o game -g game ${globals.tgs.root-path} ${instance} {old_round} {new_round} {other_round}
            chown -R game:game ${globals.tgs.root-path}
            chmod -R go-rwx ${globals.tgs.root-path}
            printf 'old 1.2.3.4 secret\\n%.0s' $(seq 1000) > {old_round}/game.log
            echo '{{"msg": "old"}}' > {old_round}/attack.log.json
            echo 'a,b' > {old_round}/perf.csv
            echo new > {new_round}/game.log
            echo other > {other_round}/game.log
            chown game:game {old_round}/* {new_round}/* {other_round}/*
            chmod 0600 {old_round}/* {new_round}/* {other_round}/*
            # The round's own time decides
            touch -d '200 days ago' {old_round}/* {old_round} {other_round}/* {other_round}
        """)
        machine.succeed("systemctl start game-logs-archive.service")
        machine.fail(f"test -e {old_round}")
        machine.fail("test -e ${logs}/2026/01")
        machine.succeed(f"test -e {new_round}/game.log")
        machine.succeed(f"test -e {other_round}/game.log")
        machine.fail("test -e ${bucket}/other")
        # Under the instance's name, gzipped with the source's time
        archived = "${bucket}/main/2026/01/02/round-1/game.log.gz"
        machine.succeed(f"zcat {archived} | grep -q 'old 1.2.3.4 secret'")
        machine.succeed(f"test $(stat -c %Y {archived}) -lt $(date -d '199 days ago' +%s)")
        # Nothing left to do
        output = machine.succeed("journalctl -u game-logs-archive.service -o cat")
        assert "Removed 1 of 1 archived rounds" in output, output

    with subtest("Caddy copies the keys, never goes out itself"):
        publish(current)
        # The fetcher isn't Caddy's user, the copy is readable
        machine.succeed("stat -c '%U %a' /var/cache/cloudflare-access-certs/certs.json | grep -qx 'cloudflare-access-certs 644'")
        allow = machine.succeed("systemctl show -P IPAddressAllow caddy.service").split()
        deny = machine.succeed("systemctl show -P IPAddressDeny caddy.service").split()
        assert sorted(allow) == ["127.0.0.0/8", "::1/128"], allow
        assert sorted(deny) == ["0.0.0.0/0", "::/0"], deny

    with subtest("the archive's unit sees only its own"):
        # On the host, so what the unit doesn't see is there to see
        machine.succeed("test -S /nix/var/nix/daemon-socket/socket")
        machine.succeed("""
            mkdir -p /run/tgstation-server /run/systemd/system/game-logs-archive.service.d /var/backup/mysql
            echo secret > /run/tgstation-server/appsettings.Production.yml
            install -m 0600 /dev/null /var/backup/mysql/dump.sql
            echo secret > /var/backup/mysql/dump.sql
            printf '[Service]\\nExecStart=\\nExecStart=${probe nodes.machine}\\n' \\
              > /run/systemd/system/game-logs-archive.service.d/probe.conf
            systemctl daemon-reload
            systemctl start game-logs-archive.service
            rm -r /run/systemd/system/game-logs-archive.service.d
            systemctl daemon-reload
        """)

    with subtest("a valid token reads the archive"):
        machine.wait_until_succeeds(f"curl -sf -H 'Host: ${domain}' {access(valid)} http://127.0.0.1:${toString port}/main/", timeout=60)
        listing = curl("/main/2026/01/02/round-1/", access(valid))
        assert "game.log.gz" in listing, listing
        response = curl("/main/2026/01/02/round-1/game.log.gz", access(valid), "--compressed")
        assert response.split()[1] == "200", response
        assert header(response, "Content-Encoding") == "gzip", response
        # Replaced, not added next to rclone's
        for name in ["Content-Type", "Content-Encoding"]:
            assert len(re.findall(rf"^{name}:", response, re.MULTILINE | re.IGNORECASE)) == 1, response
        assert header(response, "Content-Type") == "text/plain; charset=utf-8", response
        assert header(response, "Content-Security-Policy") == "sandbox", response
        assert header(response, "Cache-Control") == "private, no-store", response
        assert response.endswith("old 1.2.3.4 secret\n"), response[-200:]
        response = curl("/main/2026/01/02/round-1/attack.log.json.gz", access(valid), "--compressed")
        assert header(response, "Content-Type") == "application/json; charset=utf-8", response
        response = curl("/main/2026/01/02/round-1/perf.csv.gz", access(valid), "--compressed")
        assert header(response, "Content-Type") == "text/plain; charset=utf-8", response
        assert response.endswith("a,b\n"), response
        # Read-only
        assert status("/main/new.txt", access(valid), "-X PUT --data x") == 405

    with subtest("everything else is 401"):
        other = key("current")
        for name, options in [
            ("no token", ""),
            ("over http, before the redirect", "-H 'X-Forwarded-Proto: http'"),
            ("the token in Authorization", f"-H 'Authorization: Bearer {valid}'"),
            ("in a cookie", f"-H 'Cookie: CF_Authorization={valid}'"),
            ("another application's", access(token(current, aud=["another"]))),
            ("another team's", access(token(current, iss="https://other.cloudflareaccess.com"))),
            ("expired", access(token(current, iat=int(time.time()) - 7200, nbf=int(time.time()) - 7200, exp=int(time.time()) - 3600))),
            ("not yet valid", access(token(current, nbf=int(time.time()) + 3600))),
            ("signed by another key", access(token(other))),
            ("a broken token", access(valid[:-4] + "AAAA")),
            ("unsigned", access(unsigned())),
        ]:
            for path in ["/", "/main/2026/01/02/round-1/game.log.gz"]:
                response = curl(path, options)
                assert response.split()[1] == "401", f"{name}, {path}: {response}"
                assert "secret" not in response, name
        # With a token the redirect comes after the check
        assert status("/", access(valid), "-H 'X-Forwarded-Proto: http'") == 308

    with subtest("a key Cloudflare adds later is fetched"):
        new = key("new")
        publish(current, new)
        machine.wait_until_succeeds(f"curl -sf -H 'Host: ${domain}' {access(token(new))} http://127.0.0.1:${toString port}/main/", timeout=60)

    with subtest("the token isn't logged"):
        caddy_log = machine.succeed("cat /var/log/caddy/access-${domain}.log")
        assert "Cf-Access-Jwt-Assertion" not in caddy_log and valid not in caddy_log, caddy_log

    with subtest("only Caddy reaches the archive's server"):
        machine.succeed("stat -c '%U %a' ${socket} | grep -qx 'caddy 600'")
        machine.fail("${nobody} curl -s --unix-socket ${socket} http://x/main/")

    with subtest("the keys' port stays systemd's while Caddy is down"):
        machine.succeed("systemctl stop caddy.service")
        bind = "import socket; socket.socket().bind(('127.0.0.1', ${toString access-certs-port}))"
        output = machine.fail(f"${nobody} ${python} -c {shlex.quote(bind)} 2>&1")
        assert "Address already in use" in output, output
        assert status("/main/", access(valid)) == 200
  '';
}
