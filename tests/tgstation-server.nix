# TGS (modules/tgs) in its sandbox. It starts with our appsettings and capabilities, creates
# instances only where it may, the games' MariaDB users log in, and restarts, deploys and stops
# go through the watchdog's signals with a stand-in game left running.
{
  globals,
  pkgs,
  ...
}: let
  inherit (globals.tgs) port prometheus-port root-path instances-path;
  cgroup = "/sys/fs/cgroup/system.slice/tgstation-server.service";
  # Our bootstrap.json (modules/tgs) in a node's config
  bootstrap = config: builtins.fromJSON config.systemd.tmpfiles.settings."10-tgstation-server"."${root-path}/.tgstation-server/bootstrap.json".f.argument;
  instance = {
    name = "main";
    port = 1337;
    database = {
      name = "ss13";
      password = globals.secrets.game-db-password;
    };
  };
in {
  name = "tgstation-server";

  nodes.machine = {
    config,
    lib,
    ...
  }: let
    tgs = config.services.tgstation-server;
    # The watchdog downloads the core named by our bootstrap.json into lib/Default on its first
    # start. The VM has no network, so it is put there first. A new TgsVersion changes the URL,
    # and the hash fails until it is updated.
    core = with bootstrap config;
      pkgs.fetchurl {
        url = builtins.replaceStrings ["\${version}"] [TgsVersion] ServerUpdatePackageUrlFormatter;
        hash = "sha256-UMeWsZFRBo8h1C08yo3yoebe0qGDx81Y1GA4Co+VURo=";
      };
  in {
    imports = [../modules/tgs];

    psychonaut.tgs.instances = [instance];

    systemd.services.tgstation-server-core-seed = {
      wantedBy = ["tgstation-server.service"];
      before = ["tgstation-server.service"];
      after = ["systemd-tmpfiles-setup.service"];
      unitConfig.ConditionPathExists = "!${root-path}/.tgstation-server/lib/Default";
      serviceConfig = {
        Type = "oneshot";
        User = tgs.username;
      };
      script = ''
        mkdir -p ${root-path}/.tgstation-server/lib
        ${lib.getExe pkgs.unzip} -q ${core} -d ${root-path}/.tgstation-server/lib/Default
      '';
    };

    # A deploy that changes TGS's unit, as switch-to-configuration sees it
    specialisation.unit-changed.configuration = {
      systemd.services.tgstation-server.environment.TGS_TEST_UNIT_CHANGED = "1";
    };
    # One that changes MariaDB's too, which is stopped before the switch and started after TGS's restart
    specialisation.mariadb-changed.configuration = {
      systemd.services.tgstation-server.environment.TGS_TEST_UNIT_CHANGED = "2";
      services.mysql.settings.mysqld.max_connections = 123;
    };

    virtualisation.memorySize = 2048;
    virtualisation.cores = 2;
  };

  testScript = {nodes, ...}: ''
    import json
    import shlex

    def api(method, route, body=None, token=None, user=None):
        command = [
            "curl", "-sSf", "-X", method,
            "-H", "Accept: application/json",
            "-H", "User-Agent: psychonaut-infra-test",
            "-H", "Api: Tgstation.Server.Api/10.0.0",
        ]
        if token is not None:
            command += ["-H", f"Authorization: Bearer {token}"]
        if user is not None:
            command += ["-u", user]
        if body is not None:
            command += ["-H", "Content-Type: application/json", "-d", json.dumps(body)]
        command.append(f"http://127.0.0.1:${toString port}/api/{route}")
        return " ".join(shlex.quote(word) for word in command)

    def main_pid():
        return machine.succeed("systemctl show --property MainPID --value tgstation-server.service").strip()

    def restarts():
        return int(machine.succeed("systemctl show --property NRestarts --value tgstation-server.service"))

    def journal_count(text):
        return int(machine.succeed(f"journalctl -u tgstation-server.service --output cat | grep -cF {shlex.quote(text)} || true"))

    def switch(specialisation):
        """The actions switch-to-configuration took on TGS's unit"""
        output = machine.succeed(
            f"${nodes.machine.system.build.toplevel}/specialisation/{specialisation}/bin/switch-to-configuration test 2>&1"
        )
        print(output)
        actions = []
        for line in output.splitlines():
            action, _, units = line.partition(" the following ")
            if "tgstation-server.service" in units.partition(": ")[2].split(", "):
                actions.append(action)
        return actions

    usr1 = "Received SIGUSR1, forwarding to main TGS process!"
    usr2 = "Received SIGUSR2, forwarding to main TGS process!"

    machine.wait_for_unit("tgstation-server.service")
    machine.wait_until_succeeds(api("GET", ""), timeout=300)

    with subtest("TGS starts at once, with the core of bootstrap.json and our appsettings"):
        assert restarts() == 0
        info = json.loads(machine.succeed(api("GET", "")))
        print(info)
        assert info["version"] == "${(bootstrap nodes.machine).TgsVersion}", info
        assert info["validInstancePaths"] == ["${instances-path}"], info
        machine.succeed("curl -sf http://127.0.0.1:${toString prometheus-port}/metrics | grep '^tgs_' >/dev/null")

    with subtest("the GitHub secrets are in TGS's appsettings, not in its processes' environment"):
        settings = "/run/tgstation-server/appsettings.Production.yml"
        machine.succeed(f"test \"$(stat -c '%U %a' {settings})\" = 'tgstation-server 600'")
        machine.succeed(f"grep -q '\"GitHubAccessToken\":\"test-tgs-github-pat\"' {settings}")
        machine.succeed(f"grep -q '\"ClientSecret\":\"test-tgs-oauth-github\"' {settings}")
        machine.fail("for p in $(pgrep -u tgstation-server); do tr '\\0' '\\n' < /proc/$p/environ; done | grep -E 'GitHubAccessToken|ClientSecret|test-tgs-'")
        # The test's secrets have no KEY=, which systemd would skip in an EnvironmentFile
        machine.succeed("test -z \"$(systemctl show -P EnvironmentFiles tgstation-server)\"")

    with subtest("TGS and its children have CAP_SYS_NICE only, and no new privileges"):
        status = machine.succeed(f"cat /proc/{main_pid()}/status")
        caps = {line.split(":")[0]: line.split()[1] for line in status.splitlines() if line.startswith(("Cap", "NoNewPrivs"))}
        print(caps)
        nice = f"{1 << 23:016x}"
        assert caps["CapAmb"] == nice and caps["CapBnd"] == nice, caps
        assert caps["NoNewPrivs"] == "1", caps

    with subtest("the default admin logs in"):
        token = json.loads(machine.succeed(api("POST", "", user="Admin:ISolemlySwearToDeleteTheDataDirectory")))["bearer"]

    with subtest("an instance is created only under the valid instance path"):
        machine.fail(api("PUT", "Instance", {"name": "outside", "path": "/var/lib/outside"}, token))
        instance = json.loads(machine.succeed(
            api("PUT", "Instance", {"name": "${instance.name}", "path": "${instances-path}/${instance.name}"}, token)
        ))
        assert instance["path"] == "${instances-path}/${instance.name}", instance
        machine.succeed("test -d ${instances-path}/${instance.name}")
        machine.succeed("mysql -N -e 'SELECT Name FROM Instances' tgstation_server | grep -x ${instance.name}")

    with subtest("the game's MariaDB user logs in over TCP with its password, only with it"):
        machine.wait_for_unit("tgs-game-database-users.service")
        login = "mysql -h 127.0.0.1 -u game-${instance.name} ${instance.database.name} -e 'SELECT 1'"
        machine.succeed(f"{login} -p\"$(cat /run/agenix/game-database-password-${instance.name})\"")
        machine.fail(f"{login} -pwrong")

    with subtest("from TGS's control group no private range but yt-dlp's and the VPN's peers"):
        # Addresses on lo stand for each, one listener answers on all of them
        peer = "${(builtins.head globals.vpn.peers).address}"
        private = {peer: True, "${globals.ytdlp.container.address}": True, "${globals.vpn.address}": False, "10.1.2.3": False, "10.88.100.4": False}
        for address in private:
            machine.succeed(f"ip address add {address}/32 dev lo")
        machine.succeed("systemd-run --unit listener ${pkgs.python3}/bin/python3 -m http.server --bind 0.0.0.0 8999")
        machine.wait_for_open_port(8999)
        for address, allowed in {"127.0.0.1": True, **private}.items():
            machine.succeed(f"curl -sf --connect-timeout 1 http://{address}:8999/ >/dev/null")
            command = f"sh -c 'echo $$ > ${cgroup}/cgroup.procs; exec curl -sf --connect-timeout 1 http://{address}:8999/ >/dev/null'"
            (machine.succeed if allowed else machine.fail)(command)
        machine.succeed("systemctl stop listener")

    # A stand-in for DreamDaemon, a process in TGS's control group that restarts must leave alone
    machine.succeed(
        "sh -c 'echo $$ > ${cgroup}/cgroup.procs; echo $$ > /run/stand-in.pid; exec sleep infinity'"
        " </dev/null >/dev/null 2>&1 &"
    )
    machine.wait_until_succeeds("test -s /run/stand-in.pid")
    stand_in = machine.succeed("cat /run/stand-in.pid").strip()

    with subtest("a restart detaches with SIGUSR2 and keeps the game"):
        pid, forwards = main_pid(), journal_count(usr2)
        machine.succeed("systemctl restart tgstation-server.service")
        machine.wait_until_succeeds(api("GET", ""), timeout=120)
        assert main_pid() != pid
        assert journal_count(usr2) == forwards + 1
        machine.succeed(f"grep -x {stand_in} ${cgroup}/cgroup.procs")

    with subtest("a deploy that changes the unit restarts TGS onto it, keeping the game"):
        pid, forwards = main_pid(), journal_count(usr2)
        assert switch("unit-changed") == ["restarting"]
        machine.wait_until_succeeds(api("GET", ""), timeout=120)
        new_pid = main_pid()
        assert new_pid != pid
        machine.succeed(f"tr '\\0' '\\n' < /proc/{new_pid}/environ | grep -x TGS_TEST_UNIT_CHANGED=1")
        assert journal_count(usr2) == forwards + 1
        machine.succeed(f"grep -x {stand_in} ${cgroup}/cgroup.procs")

    with subtest("a deploy that changes MariaDB too starts it before TGS"):
        mariadb_pid = machine.succeed("systemctl show --property MainPID --value mysql.service")
        assert switch("mariadb-changed") == ["restarting"]
        assert machine.succeed("systemctl show --property MainPID --value mysql.service") != mariadb_pid
        assert restarts() == 0
        machine.wait_until_succeeds(api("GET", ""), timeout=120)
        machine.succeed(f"grep -x {stand_in} ${cgroup}/cgroup.procs")

    with subtest("a stop is a graceful shutdown (SIGUSR1)"):
        machine.succeed(f"kill {stand_in}")
        forwards = journal_count(usr1)
        machine.succeed("timeout 60 systemctl stop tgstation-server.service")
        assert journal_count(usr1) == forwards + 1

    with subtest("tmpfiles gives TGS its home back on boot"):
        machine.succeed("chown nobody:nogroup ${root-path}")
        machine.succeed("systemd-tmpfiles --create --prefix=${root-path}")
        machine.succeed("test $(stat -c %U:%G ${root-path}) = tgstation-server:tgstation-server")
  '';
}
