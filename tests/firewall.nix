# The firewall: from outside only the public ports answer, over the VPN the rest too. SSH and
# WireGuard only with post-quantum key exchange (a preshared key for WireGuard).
{
  globals,
  wireguard-keys,
  ...
}: let
  inherit (globals) vpn mariadb ssh;
  client = builtins.head vpn.peers;
in {
  name = "firewall";

  nodes = {
    server = {
      imports = [
        ../modules/base.nix # for networking.* rules
        ../modules/openssh.nix
        ../modules/wireguard.nix
        ../modules/mariadb.nix
      ];
      # Like the hosts, WireGuard needs it
      networking.useNetworkd = true;
    };

    # Somewhere on the internet, and a VPN client once the test sets up its interface
    client = {pkgs, ...}: {
      environment.systemPackages = [pkgs.wireguard-tools pkgs.netcat];
    };
  };

  testScript = ''
    start_all()
    server.wait_for_unit("mysql.service")
    server.wait_for_unit("sshd.service")
    server.wait_for_unit("systemd-networkd.service")
    server.succeed("ss -ltn | grep -q '0.0.0.0:${toString mariadb.port}'")

    with subtest("from outside: SSH answers, MariaDB is refused"):
        client.succeed("nc -z -w 5 server ${toString ssh.port}")
        client.fail("nc -z -w 5 server ${toString mariadb.port} 2>&1")

    with subtest("SSH: only the post-quantum host key and key exchange"):
        keys = client.succeed("ssh-keyscan -T 5 server 2>/dev/null | grep -v '^#'")
        assert keys.strip() and all(k.split()[1] == "ssh-mldsa44-ed25519" for k in keys.splitlines()), keys
        status, out = client.execute(
            # -F because the store in the test VM isn't root's and ssh refuses its ssh_config.d
            "ssh -F /dev/null -o BatchMode=yes -o StrictHostKeyChecking=no -o KexAlgorithms=curve25519-sha256 server true 2>&1"
        )
        assert status != 0 and "no matching key exchange method" in out, out

    with subtest("over the VPN: both answer, only with the preshared key"):
        key = server.wait_until_succeeds("wg show ${vpn.interface} public-key").strip()
        psk = server.succeed("cat /var/lib/wireguard/psk-${client.name}.key").strip()
        client.succeed(
            "echo ${wireguard-keys.peer0.privateKey} > /tmp/key",
            "ip link add wg0 type wireguard",
            f"wg set wg0 private-key /tmp/key peer {key} endpoint server:${toString vpn.port} allowed-ips ${vpn.address}/32",
            "ip address add ${client.address}/24 dev wg0",
            "ip link set wg0 up",
        )
        client.fail("ping -c 1 -W 5 ${vpn.address}")
        client.succeed(f"echo {psk} > /tmp/psk", f"wg set wg0 peer {key} preshared-key /tmp/psk")
        client.wait_until_succeeds("ping -c 1 -W 1 ${vpn.address}")
        client.succeed("nc -z -w 5 ${vpn.address} ${toString mariadb.port}")
        client.succeed("nc -z -w 5 ${vpn.address} ${toString ssh.port}")
  '';
}
