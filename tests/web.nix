# The web services behind Caddy, as cloudflared reaches them (127.0.0.1, Host header):
# the CDN with the game's data, the wiki, the public round logs, TGS's panel. What is served,
# what is not, and the permissions that decide it.
{globals, ...}: let
  inherit (globals.caddy) port;
  game-logs-script = ../modules/psychonaut/game-logs/WorldReboot-game-logs.sh;
  instance = "/var/lib/tgstation-server/instances/main";
  game-data = "${instance}/Configuration/GameStaticFiles/data";
  mounted = "/run/cdn-game-data";
in {
  name = "web";

  nodes.machine = {lib, ...}: {
    imports = [
      ../modules/wiki
      ../modules/psychonaut/cdn
      ../modules/psychonaut/game-logs
    ];
    psychonaut.tgs.instances = [
      {
        name = "main";
        port = 1337;
        event-scripts = [game-logs-script];
      }
    ];
    # It would download itself from GitHub. Its user, directories and event scripts are enough.
    systemd.services.tgstation-server.wantedBy = lib.mkForce [];
    # A 502 soon once its stand-in is gone
    psychonaut.http.sites.${globals.tgs.domain}.try-duration = "1s";

    virtualisation.memorySize = 2048;
    virtualisation.cores = 2;
  };

  testScript = {nodes, ...}: let
    # TGS's PATH: its unit's, then extra-path (its wrapper), then what the package's own
    # wrapper adds, bash-interactive among them (event scripts run `/usr/bin/env bash`)
    tgs-path = with nodes.machine; "${systemd.services.tgstation-server.environment.PATH}:${services.tgstation-server.extra-path}:${nixpkgs.pkgs.bashInteractive}/bin";
    # Caddy's user and the groups its unit gives it
    caddy = with nodes.machine.systemd.services.caddy.serviceConfig; "setpriv --reuid ${User} --regid ${Group} --groups ${builtins.concatStringsSep "," ([Group] ++ SupplementaryGroups)}";
    # The game data's mount unit, which the CDN's oneshot pulls in
    mount-unit = builtins.head nodes.machine.systemd.services.cdn-game-data.wants;
    nobody = "setpriv --reuid nobody --regid nogroup --clear-groups";
    # Stands in for TGS on its port, answers with the X-Forwarded-For it got
    tgs-stand-in = nodes.machine.nixpkgs.pkgs.writeText "tgs-stand-in.py" ''
      from http.server import BaseHTTPRequestHandler, HTTPServer

      class Handler(BaseHTTPRequestHandler):
          def do_GET(self):
              self.send_response(200)
              self.end_headers()
              self.wfile.write(self.headers.get("X-Forwarded-For", "").encode())

          do_POST = do_GET

      HTTPServer(("127.0.0.1", ${toString globals.tgs.port}), Handler).serve_forever()
    '';
  in ''
    import json
    import re
    import shlex
    import urllib.parse

    def curl(host, path, *options):
        """Headers and body"""
        return machine.succeed(f"curl -s -D - --path-as-is -H 'Host: {host}' {' '.join(options)} 'http://127.0.0.1:${toString port}{path}'")

    def status(host, path, *options):
        return int(curl(host, path, *options).split()[1])

    def header(response, name):
        match = re.search(rf"^{name}: (.*?)\r$", response, re.MULTILINE | re.IGNORECASE)
        return match and match.group(1)

    def as_user(user, command, umask="077"):
        machine.succeed(f"setpriv --reuid {user} --regid {user} --init-groups sh -c {shlex.quote(f'umask {umask}; {command}')}")

    def as_tgs(command):
        # TGS's user, umask and groups
        as_user("tgstation-server", command)

    cdn = "${globals.cdn.domain}"
    wiki = "${globals.wiki.domain}"
    website = "${globals.website.domain}"

    machine.wait_for_unit("caddy.service")
    machine.wait_for_unit("phpfpm-mediawiki.service")

    with subtest("hosts no site claims answer 404"):
        assert status("unknown.example", "/") == 404

    with subtest("what Cloudflare got over http goes to https, but on the CDN"):
        http = "-H 'X-Forwarded-Proto: http'"
        response = curl(website, "/logs?x=1", http)
        assert response.split()[1] == "308", response
        assert header(response, "Location") == f"https://{website}/logs?x=1", response
        assert header(response, "Strict-Transport-Security") == "max-age=31536000"
        response = curl(website, "/logs", "-H 'X-Forwarded-Proto: https'")
        assert header(response, "Location") == "/logs/", response
        machine.succeed("echo plain > /var/lib/cdn/plain.txt")
        response = curl(cdn, "/plain.txt", http)
        assert response.endswith("plain\n"), response
        assert "strict-transport-security" not in response.lower(), response

    with subtest("CDN: static files"):
        machine.succeed("echo hello > /var/lib/cdn/hello.txt")
        response = curl(cdn, "/hello.txt")
        assert response.endswith("hello\n"), response
        assert header(response, "Access-Control-Allow-Origin") == "*"
        # Every site compresses text, but not a zip
        machine.succeed("seq 1000 > /var/lib/cdn/long.txt && cp /var/lib/cdn/long.txt /var/lib/cdn/long.zip")
        assert header(curl(cdn, "/long.txt", "-H 'Accept-Encoding: zstd'"), "Content-Encoding") == "zstd"
        assert header(curl(cdn, "/long.zip", "-H 'Accept-Encoding: zstd'"), "Content-Encoding") is None
        assert header(response, "X-Content-Type-Options") == "nosniff"
        # What the game writes runs no script on the CDN's host
        assert header(response, "Content-Security-Policy") == "sandbox"
        response = curl(cdn, "/favicon.ico")
        assert header(response, "Location") == f"https://{website}/favicon.ico", response

    with subtest("CDN: what the game writes under umask 0077 is served"):
        as_tgs("mkdir -p /var/lib/cdn/instances/main/sub && echo game > /var/lib/cdn/instances/main/sub/file")
        machine.succeed("stat -c '%U:%G %a' /var/lib/cdn/instances/main/sub/file | grep -qx 'tgstation-server:cdn 640'")
        assert curl(cdn, "/instances/main/sub/file").endswith("game\n")

    with subtest("CDN: the game's data, character images but not the saves"):
        caddy_pid = machine.succeed("systemctl show -P MainPID caddy.service")
        # TGS makes data/ when it sets the instance up, the game's first run fills it
        as_tgs("mkdir -p ${game-data}")
        machine.wait_for_unit("cdn-game-data.service")
        machine.wait_for_unit(r"${mount-unit}")  # raw, since the name holds \x2d
        as_tgs(
            "mkdir -p ${game-data}/picture_logs ${game-data}/character_logs ${game-data}/player_saves/f/foo/character_images"
            " && echo picture > ${game-data}/picture_logs/p.png"
            " && echo log > ${game-data}/character_logs/c.txt"
            " && echo image > ${game-data}/player_saves/f/foo/character_images/bar.png"
            " && echo private > ${game-data}/player_saves/f/foo/preferences.json"
        )
        # Written after, in later rounds
        as_tgs("mkdir -p ${game-data}/picture_logs/2026/12/02/round-1 && echo later > ${game-data}/picture_logs/2026/12/02/round-1/1.png")
        machine.succeed("stat -c %a ${game-data}/picture_logs/2026/12/02/round-1/1.png | grep -qx 640")
        assert curl(cdn, "/pictures/p.png").endswith("picture\n")
        assert curl(cdn, "/pictures/2026/12/02/round-1/1.png").endswith("later\n")
        assert curl(cdn, "/character-logs/c.txt").endswith("log\n")
        assert curl(cdn, "/characters/foo/bar.png").endswith("image\n")
        assert status(cdn, "/characters/foo/preferences.json") == 400
        assert status(cdn, "/characters/../f/foo/preferences.json") != 200
        # Double-encoded slash, with ? or # cutting off the .png
        assert status(cdn, "/characters/foo/..%252Fpreferences.json%3F.png") == 400
        assert status(cdn, "/characters/foo/..%252Fpreferences.json%23.png") == 400
        # Every character a name can hold, and nothing else
        name = "O'Neil-Smith Jr. 2+2 ~@$&"
        as_tgs(f"echo valid > {shlex.quote(f'${game-data}/player_saves/f/foo/character_images/{name}.png')}")
        encoded = urllib.parse.quote(name, safe="")
        assert curl(cdn, f"/characters/foo/{encoded}.png").endswith("valid\n")
        as_tgs("echo invalid > '${game-data}/player_saves/f/foo/character_images/Hüsnü.png'")
        assert status(cdn, "/characters/foo/H%C3%BCsn%C3%BC.png") == 400
        # The same Caddy, the mount reached it without a restart
        assert machine.succeed("systemctl show -P MainPID caddy.service") == caddy_pid

    with subtest("round logs: parsed by the event script, served gzipped and sandboxed"):
        round = "${game-data}/logs/2026/12/01/round-1"
        as_tgs(
            f"mkdir -p {round}"
            f" && echo '{{\"ts\": \"t\", \"cat\": \"game-access\", \"msg\": \"Login: ckey from 10.1.2.3-1234\"}}' > {round}/game.log.json"
            f" && echo '{{}}' > {round}/round_end_data.json"
        )
        # As TGS runs it: its user, umask and PATH
        machine.succeed(
            "systemd-run --wait --pipe -p User=tgstation-server -p UMask=0077"
            " -E TGS_INSTANCE_ROOT=${instance}"
            " -E PATH=${tgs-path}"
            " /etc/tgstation-server.d/EventScripts/${baseNameOf game-logs-script}"
        )
        machine.succeed("stat -c '%U:%G %a' /var/lib/game-logs/2026/12/01/round-1/game.log.gz | grep -qx 'tgstation-server:game-logs 640'")
        assert status(website, "/logs") == 308
        response = curl(website, "/logs/2026/12/01/round-1/game.log.gz", "--compressed")
        assert header(response, "Content-Encoding") == "gzip", response
        assert header(response, "Content-Security-Policy") == "sandbox"
        assert header(response, "Content-Type").startswith("text/plain")
        assert "<SECRET-IP>" in response and "10.1.2.3" not in response, response
        # The listing's template sets its own CSP after ours, which allows its nonce'd script
        response = curl(website, "/logs/2026/12/01/round-1/")
        assert "script-src 'nonce-" in header(response, "Content-Security-Policy"), response
        assert "game.log.gz" in response, response

    with subtest("TGS: the visitor's address, not Caddy's, no Bridge or password login from outside"):
        tgs = "${globals.tgs.domain}"
        machine.succeed("systemd-run --unit tgs-stand-in ${nodes.machine.nixpkgs.pkgs.python3}/bin/python3 ${tgs-stand-in}")
        machine.wait_for_open_port(${toString globals.tgs.port})
        # TGS takes the last entry, and its Bridge lets a loopback address in
        response = curl(tgs, "/api/", "-H 'Cf-Connecting-IP: 203.0.113.7'", "-H 'X-Forwarded-For: 127.0.0.1'")
        assert response.endswith("\r\n\r\n203.0.113.7"), response
        for path in ["/Bridge", "/api/Bridge?data=x", "/api/bridge/", "/BRIDGE"]:
            assert status(tgs, path) == 404, path
        # A login with a password (Admin:x) only over the VPN, GitHub's and a token's pass
        for scheme in ["Basic", "basic"]:
            assert status(tgs, "/api", "-X POST", f"-H 'Authorization: {scheme} QWRtaW46eA=='") == 403, scheme
        assert status(tgs, "/api", "-X POST", "-H 'Authorization: OAuth code'", "-H 'OAuthProvider: GitHub'") == 200
        assert status(tgs, "/api/Instance", "-H 'Authorization: Bearer token'") == 200
        machine.succeed("systemctl stop tgs-stand-in")
        # Caddy's own log holds a request it fails whole, filtered as the sites' logs are
        # Cloudflare Access's token too, which it adds on every host it guards
        response = curl(tgs, "/app/?code=secret-code&state=failed-request", "-H 'Cf-Access-Jwt-Assertion: secret-token'")
        assert response.split()[1] == "502", response
        for command in ["journalctl -u caddy.service -o cat", f"cat /var/log/caddy/access-{tgs}.log"]:
            output = machine.succeed(command)
            assert "failed-request" in output, output[-3000:]
            assert "secret-code" not in output and "secret-token" not in output, output[-3000:]

    with subtest("wiki: PHP answers, with the visitor's address from cloudflared"):
        machine.wait_until_succeeds(f"curl -sf -H 'Host: {wiki}' 'http://127.0.0.1:${toString port}/api.php?action=query&meta=siteinfo&format=json'")
        # Both, as cloudflared sends them: Caddy logs the first, MediaWiki reads the second
        visitor = "-H 'Cf-Connecting-IP: 203.0.113.7' -H 'X-Forwarded-For: 203.0.113.7'"
        response = curl(wiki, "/api.php?action=query&meta=userinfo&format=json", visitor)
        assert '"name":"203.0.113.7"' in response, response
        machine.succeed(f"grep -q 203.0.113.7 /var/log/caddy/access-{wiki}.log")

    with subtest("wiki: the source and the installer are pages, not files"):
        # MediaWiki's answers for a title: a redirect to its normal form, or a missing page.
        # Run or sent as files, they would answer 200.
        for path in ["/composer.json", "/mw-config/index.php", "/LocalSettings.php", "/includes/WebStart.php"]:
            response = curl(wiki, path)
            assert int(response.split()[1]) in (301, 404), response
        assert "mediawiki/core" not in curl(wiki, "/composer.json")

    with subtest("wiki: uploads are served, MediaWiki's private ones are not"):
        as_user(
            "mediawiki",
            "mkdir -p /var/lib/mediawiki/uploads/deleted /var/lib/mediawiki/uploads/temp"
            " && for d in . deleted temp; do echo upload > /var/lib/mediawiki/uploads/$d/a.txt; done",
            umask="027",
        )
        response = curl(wiki, "/images/a.txt")
        assert response.endswith("upload\n"), response
        assert header(response, "X-Content-Type-Options") == "nosniff"
        assert status(wiki, "/images/deleted/a.txt") == 404
        assert status(wiki, "/images/temp/a.txt") == 404

    with subtest("wiki: what PHP runs works in its sandbox, what it writes is served"):
        # The image and the Lua module by maintenance scripts, outside the pool
        machine.succeed(
            "mkdir /tmp/wiki-import && ${nodes.machine.nixpkgs.pkgs.imagemagick}/bin/magick -size 200x100 xc:red /tmp/wiki-import/Red.png"
            " && chmod -R a+rX /tmp/wiki-import"
            " && mediawiki-run importImages --extensions=png /tmp/wiki-import"
            " && echo 'local p = {} function p.hello() return \"lua-\" .. \"works\" end return p' | mediawiki-edit Module:Sandbox"
        )
        # Parsed by the API and not saved, so nothing is cached and PHP-FPM runs pygmentize,
        # Lua and ImageMagick (a thumbnail of a new size) itself
        text = '<syntaxhighlight lang="python">print(1)</syntaxhighlight>\n{{#invoke:Sandbox|hello}}\n[[File:Red.png|60px]]'
        html = json.loads(machine.succeed(
            f"curl -sf -G -H 'Host: {wiki}' --data-urlencode {shlex.quote('text=' + text)}"
            " 'http://127.0.0.1:${toString port}/api.php?action=parse&format=json&formatversion=2&contentmodel=wikitext&prop=text'"
        ))["parse"]["text"]
        assert '<span class="nb">print</span>' in html, html
        assert "lua-works" in html, html
        thumb = re.search(r'src="/images/(thumb/[^"]*/60px-Red\.png)"', html)
        assert thumb, html
        # MediaWiki chmods its files 0644, so the umask decides only the directories it
        # makes. Caddy enters them through the group, no one else can.
        machine.succeed(f"stat -c '%U:%G %a' $(dirname /var/lib/mediawiki/uploads/{thumb.group(1)}) | grep -qx 'mediawiki:mediawiki 750'")
        response = curl(wiki, f"/images/{thumb.group(1)}")
        assert header(response, "Content-Type") == "image/png", response

    with subtest("Caddy follows no link TGS's user makes in what it serves"):
        # Caddy's own log, which its user reads and nothing may serve
        target = f"/var/log/caddy/access-{cdn}.log"
        links = {
            "/var/lib/cdn/instances/main/link": (cdn, "/tg/link"),
            "${game-data}/picture_logs/link": (cdn, "/pictures/link"),
            "/var/lib/game-logs/link": (website, "/logs/link"),
        }
        for link, (host, path) in links.items():
            as_tgs(f"ln -s {target} {link}")
            assert status(host, path) != 200, path
        machine.succeed(f"${caddy} cat {target} >/dev/null")
        # A listing with a link in it still works
        assert status(cdn, "/pictures/") == 200
        machine.succeed(f"rm {' '.join(links)}")

    with subtest("Caddy's user and groups read what it serves, not TGS's home or secret.key"):
        for path in [
            "/var/lib/cdn/instances/main/sub/file",
            "/var/lib/game-logs/2026/12/01/round-1/game.log.gz",
            "/var/lib/mediawiki/uploads/a.txt",
        ]:
            machine.succeed(f"${caddy} cat {path}")
        # The game's data reaches Caddy only through the read-only bind mount, as Caddy sees
        # it in its own mount namespace, and not the raw logs there
        machine.fail("${caddy} ls ${instance}")
        in_caddy = "nsenter --target $(systemctl show -P MainPID caddy.service) --mount ${caddy}"
        machine.succeed(f"{in_caddy} cat ${mounted}/picture_logs/p.png")
        machine.fail(f"{in_caddy} cat ${mounted}/logs/2026/12/01/round-1/game.log.json")
        machine.fail(f"{in_caddy} ls ${mounted}/logs")
        machine.fail(f"{in_caddy} touch ${mounted}/picture_logs/new")
        # Only Caddy's group passes the mount
        machine.fail("${nobody} ls ${mounted}")
        machine.succeed("stat -c %a /var/lib/mediawiki/secret.key | grep -qx 600")
        machine.fail("${caddy} cat /var/lib/mediawiki/secret.key")

    with subtest("Caddy's port stays systemd's while Caddy is down, a reload keeps it"):
        machine.succeed("systemctl reload caddy.service")
        assert status(cdn, "/hello.txt") == 200
        machine.succeed("systemctl stop caddy.service")
        bind = "import socket; socket.socket().bind(('127.0.0.1', ${toString port}))"
        output = machine.fail(f"${nobody} ${nodes.machine.nixpkgs.pkgs.python3}/bin/python3 -c {shlex.quote(bind)} 2>&1")
        assert "Address already in use" in output, output
        # A request made meanwhile starts Caddy again and is answered
        assert status(cdn, "/hello.txt") == 200
        machine.succeed("systemctl is-active caddy.service")

    with subtest("wiki: only Caddy talks to PHP"):
        machine.succeed("stat -c '%U %a' /run/phpfpm/mediawiki.sock | grep -qx 'caddy 600'")

    with subtest("wiki: sandboxed, the installer ran and a reload replaces the workers"):
        machine.succeed("systemctl show -P Result mediawiki-init.service | grep -qx success")
        machine.succeed("grep -qx 'NoNewPrivs:.*1' /proc/$(systemctl show -P MainPID phpfpm-mediawiki.service)/status")
        workers = machine.succeed("pgrep -u mediawiki -f 'php-fpm: pool mediawiki'").split()
        assert workers
        # The master signals the workers, another user's processes
        machine.succeed("systemctl reload phpfpm-mediawiki.service")
        machine.wait_until_succeeds(f"! ps -p {','.join(workers)}", timeout=60)
        machine.wait_until_succeeds(f"curl -sf -H 'Host: {wiki}' 'http://127.0.0.1:${toString port}/api.php?action=query&meta=siteinfo&format=json'")
  '';
}
