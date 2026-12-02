# The web services behind Caddy, as cloudflared reaches them (127.0.0.1, Host header):
# the CDN with the game's data, the wiki, the public round logs. What is served, what is
# not, and the permissions that decide it.
{globals, ...}: let
  inherit (globals.caddy) port;
  game-logs-script = ../modules/psychonaut/game-logs/WorldReboot-game-logs.sh;
  instance = "/var/lib/tgstation-server/instances/main";
  game-data = "${instance}/Configuration/GameStaticFiles/data";
in {
  name = "web";

  nodes.machine = {lib, ...}: {
    imports = [
      ../modules/psychonaut/cdn.nix
      ../modules/psychonaut/wiki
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

    virtualisation.memorySize = 2048;
    virtualisation.cores = 2;
  };

  testScript = {nodes, ...}: let
    # TGS's PATH: its unit's, then extra-path (its wrapper), then what the package's own
    # wrapper adds, bash-interactive among them (event scripts run `/usr/bin/env bash`)
    tgs-path = with nodes.machine; "${systemd.services.tgstation-server.environment.PATH}:${services.tgstation-server.extra-path}:${nixpkgs.pkgs.bashInteractive}/bin";
    # Caddy's user and the groups its unit gives it
    caddy = with nodes.machine.systemd.services.caddy.serviceConfig; "setpriv --reuid ${User} --regid ${Group} --groups ${builtins.concatStringsSep "," ([Group] ++ SupplementaryGroups)}";
  in ''
    import re
    import shlex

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

    with subtest("CDN: static files"):
        machine.succeed("echo hello > /var/lib/cdn/hello.txt")
        response = curl(cdn, "/hello.txt")
        assert response.endswith("hello\n"), response
        assert header(response, "Access-Control-Allow-Origin") == "*"
        assert header(response, "X-Content-Type-Options") == "nosniff"
        response = curl(cdn, "/favicon.ico")
        assert header(response, "Location") == f"https://{website}/favicon.ico", response

    with subtest("CDN: what the game writes under umask 0077 is served"):
        as_tgs("mkdir -p /var/lib/cdn/instances/main/sub && echo game > /var/lib/cdn/instances/main/sub/file")
        machine.succeed("stat -c '%U:%G %a' /var/lib/cdn/instances/main/sub/file | grep -qx 'tgstation-server:cdn 640'")
        assert curl(cdn, "/instances/main/sub/file").endswith("game\n")

    with subtest("CDN: the game's data, character images but not the saves"):
        # The game's first run makes its directories, under TGS's umask 0077
        as_tgs(
            "mkdir -p ${game-data}/picture_logs ${game-data}/character_logs ${game-data}/player_saves/f/foo/character_images"
            " && echo picture > ${game-data}/picture_logs/p.png"
            " && echo log > ${game-data}/character_logs/c.txt"
            " && echo image > ${game-data}/player_saves/f/foo/character_images/bar.png"
            " && echo private > ${game-data}/player_saves/f/foo/preferences.json"
        )
        # The next deploy or boot adds the ACL, and the bind mount needs data/ to exist
        machine.succeed("systemd-tmpfiles --create --prefix=${game-data}")
        machine.succeed("systemctl restart caddy.service")
        machine.wait_for_unit("caddy.service")
        # Written after, in later rounds
        as_tgs("mkdir -p ${game-data}/picture_logs/2026/12/02/round-1 && echo later > ${game-data}/picture_logs/2026/12/02/round-1/1.png")
        machine.succeed("stat -c %a ${game-data}/picture_logs/2026/12/02/round-1/1.png | grep -qx 640")
        assert curl(cdn, "/pictures/p.png").endswith("picture\n")
        assert curl(cdn, "/pictures/2026/12/02/round-1/1.png").endswith("later\n")
        assert curl(cdn, "/character-logs/c.txt").endswith("log\n")
        assert curl(cdn, "/characters/foo/bar.png").endswith("image\n")
        assert status(cdn, "/characters/foo/preferences.json") == 400
        assert status(cdn, "/characters/../f/foo/preferences.json") != 200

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

    with subtest("Caddy's user and groups read what it serves, not TGS's home or secret.key"):
        for path in [
            "/var/lib/cdn/instances/main/sub/file",
            "/var/lib/game-logs/2026/12/01/round-1/game.log.gz",
            "/var/lib/mediawiki/uploads/a.txt",
        ]:
            machine.succeed(f"${caddy} cat {path}")
        # The game's data reaches Caddy only through the read-only bind mount, in its own
        # mount namespace, and not the raw logs there
        machine.fail("${caddy} ls ${instance}")
        in_caddy = "nsenter --target $(systemctl show -P MainPID caddy.service) --mount ${caddy}"
        machine.succeed(f"{in_caddy} cat /run/caddy/game-data/picture_logs/p.png")
        machine.fail(f"{in_caddy} cat /run/caddy/game-data/logs/2026/12/01/round-1/game.log.json")
        machine.fail(f"{in_caddy} ls /run/caddy/game-data/logs")
        machine.succeed("stat -c %a /var/lib/mediawiki/secret.key | grep -qx 600")
        machine.fail("${caddy} cat /var/lib/mediawiki/secret.key")

    with subtest("wiki: only Caddy talks to PHP"):
        machine.succeed("stat -c '%U %a' /run/phpfpm/mediawiki.sock | grep -qx 'caddy 600'")
  '';
}
