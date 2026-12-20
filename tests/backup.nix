# The local backup (modules/backup): what it saves and leaves out, the dump before it, a
# failed dump failing it, a stale lock not blocking it.
{globals, ...}: let
  inherit (globals.persist) system;
in {
  name = "backup";

  nodes.machine = {
    imports = [../modules/mariadb.nix ../modules/backup/local.nix];
    # The test starts every backup itself, one at 06:00 would add a snapshot or hold the lock
    systemd.timers.restic-backups-local.enable = false;

    services.mysql.ensureDatabases = ["test"];
    # A service's state, declared as a module would
    environment.persistence.${system}.directories = ["/var/lib/state" "/var/lib/skipped"];
    psychonaut.backup = {
      include = ["${system}/var/lib/state"];
      exclude = ["${system}/var/lib/state/cache"];
      skip = ["${system}/var/lib/skipped"];
    };
  };

  testScript = {nodes, ...}: let
    inherit (nodes.machine.services) mysql mysqlBackup;
  in ''
    import json

    def snapshots():
        return len(json.loads(machine.succeed("restic-local snapshots --json")))

    machine.wait_for_unit("mysql.service")
    # mysql_install_db's anonymous users and the grants on test% are gone (initialScript)
    machine.fail("mysql -u nobody-in-particular -e 'SELECT 1'")
    machine.succeed("test -z \"$(mysql -N -e \"SELECT 1 FROM mysql.db WHERE User = 'PUBLIC'\")\"")
    machine.succeed(
        "mysql test -e \"CREATE TABLE t (v TEXT); INSERT INTO t VALUES ('in-the-dump')\"",
        "echo kept > /var/lib/state/file",
        "mkdir /var/lib/state/cache && echo excluded > /var/lib/state/cache/file",
        "echo skipped > /var/lib/skipped/file",
    )

    with subtest("the backup saves the included paths and a fresh dump"):
        machine.succeed("systemctl start restic-backups-local.service")
        machine.succeed("restic-local restore latest --target /restore")
        machine.succeed("grep -qx kept /restore${system}/var/lib/state/file")
        machine.succeed("zstdcat /restore${mysqlBackup.location}/test.zst | grep in-the-dump >/dev/null")

    with subtest("it leaves out what is excluded, skipped or not declared"):
        machine.fail("test -e /restore${system}/var/lib/state/cache")
        machine.fail("test -e /restore${system}/var/lib/skipped")
        # MariaDB's files are in no include, the dump covers them
        machine.fail("test -e /restore${system}${mysql.dataDir}")
        machine.succeed("rm -r /restore")

    with subtest("a stale lock doesn't block the next backup"):
        # A restic killed while it holds the repository's lock (a check stopped by the
        # timeout) leaves the lock behind. `key passwd` locks, then waits for a password.
        machine.succeed("systemd-run --unit=locker -E PATH=$PATH sh -c 'sleep infinity | restic-local key passwd'")
        machine.wait_until_succeeds("test -n \"$(ls ${globals.backup.repo}/locks)\"")
        machine.succeed("systemctl kill --signal=KILL locker")
        machine.fail("restic-local cat config")
        machine.succeed("systemctl start restic-backups-local.service")
        assert snapshots() == 2

    with subtest("a failed dump fails the backup"):
        machine.succeed("systemctl stop mysql.service")
        machine.fail("systemctl start restic-backups-local.service")
        machine.succeed("systemctl is-failed mysql-backup.service")
        assert snapshots() == 2
  '';
}
