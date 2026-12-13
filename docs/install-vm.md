# Installing `vm` from scratch

How to install the `vm` host on a VPS that runs the provider's Ubuntu. nixos-anywhere replaces Ubuntu with the NixOS system in `systems/vm`, and the services then start empty and are set up by hand where they need it.

> [!WARNING]
> The install **wipes the target's disk**. Check that the address you give it is the right VPS.

## Contents

1. [Overview](#1-overview)
2. [Requirements](#2-requirements)
3. [Prepare the Ubuntu VPS](#3-prepare-the-ubuntu-vps)
4. [Prepare the host's identity](#4-prepare-the-hosts-identity)
5. [Install](#5-install)
6. [First boot](#6-first-boot)
7. [Set up the services](#7-set-up-the-services)
8. [Final checks](#8-final-checks)
9. [Troubleshooting](#9-troubleshooting)
10. [Checklist](#10-checklist)

---

## 1. Overview

```mermaid
flowchart LR
    A["Ubuntu VPS"] --> B["Local: host keys,<br/>machine-id, rekey"]
    B --> C["nixos-anywhere<br/>(wipes the disk)"]
    C --> D["First boot,<br/>VPN"]
    D --> E["Service setup"]
    E --> F["Final checks"]
```

nixos-anywhere connects to Ubuntu over SSH and does the rest from your machine.

| Phase | What happens |
|---|---|
| kexec | Ubuntu switches to a NixOS installer running in RAM, without a reboot through the firmware. The disk is not touched yet. |
| disko | The disk is wiped and partitioned as `systems/vm/disko.nix` says (BIOS boot partition, ext4 `/boot`, swap, the ZFS pool `zroot` with its datasets). |
| install | The system is built on your machine and copied onto the VPS's disk (the VPS fetches what cache.nixos.org has by itself), then installed. The files given with `--extra-files` are copied onto the new root. |
| reboot | The pool is exported and the VPS boots the new system. |

The host's SSH key is made on your machine before the install, so its public half can go into `keys.nix` and the host's secrets can be encrypted to it. The host then decrypts them on its first boot.

---

## 2. Requirements

**The VPS**

| Requirement | Why |
|---|---|
| KVM virtualization (`systemd-detect-virt` says `kvm` or `qemu`) | kexec boots its own kernel, which OpenVZ and LXC don't allow. |
| x86_64 | The installer image is built for it. |
| BIOS boot, one virtio disk `/dev/vda` | What `systems/vm/disko.nix` describes. A UEFI machine needs another layout. |
| 4 GB RAM or more | The installer lives in RAM. |
| Static IPv4 | `systems/vm/hardware.nix` sets the address, there is no DHCP. |
| Root SSH access on Ubuntu | nixos-anywhere logs in as root (or a user with passwordless sudo). |

> [!TIP]
> Find the provider's VNC console and rescue system before the install. Without them, an install that fails after the disk is wiped, or a system that boots without network, can only be fixed by reinstalling the VPS from the panel. The console shows the boot but can't log in, since the installed system has no passwords.

**Your machine**

Any Linux machine with Nix (on Windows, WSL). Everything below runs from the repository's root, inside the dev shell. It brings the tools the steps need and enables flakes.

```sh
nix develop    # needs flakes: --extra-experimental-features 'nix-command flakes' if nix.conf doesn't enable them
```

You also need:

- your SSH key `~/.ssh/id_mldsa44_ed25519` (`ssh-keygen -t mldsa44-ed25519`, OpenSSH 10.6 or later), which logs in as `deploy`. The hosts accept nothing else; its public half is your `ssh` in `keys.nix`.
- your age identity `~/.config/age/psychonaut.txt` (`age-keygen -pq`, age 1.3 or later), which decrypts the secrets. The dev shell's `agenix` passes it. Its recipient is your `age` in `keys.nix`.
- a classic key, `~/.ssh/id_ed25519`, only for the provider's systems, since Ubuntu's OpenSSH and the rescue systems don't know ML-DSA. It isn't in `keys.nix`, the installed host refuses it.
- the desktop's WireGuard key, whose public half is in `globals.vpn.peers`.

---

## 3. Prepare the Ubuntu VPS

Put the VPS's public IPv4 into `globals.nix`, as `vm`'s value of `public-address`:

```nix
public-address = per-host {
  vm = "<the VPS's IPv4>";
  ...
};
```

The deploys connect to this address, and the game announces it to players. Then read it back from the repository and give Ubuntu your key:

```sh
IP=$(nix eval --raw --file globals.nix --apply 'g: (g "vm").public-address')
echo $IP

ssh-keygen -R $IP                                  # drop any older entry for this address
ssh-copy-id -i ~/.ssh/id_ed25519.pub root@$IP      # with the provider's root password, once; Ubuntu knows no ML-DSA
ssh root@$IP true                                  # must not ask for a password
```

Then compare the machine with `systems/vm`:

```sh
ssh root@$IP '
  systemd-detect-virt
  uname -m
  [ -d /sys/firmware/efi ] && echo UEFI || echo BIOS
  lsblk -d -o NAME,SIZE
  free -h | head -2
  ip -br link
  ip -4 addr show scope global
  ip -4 route
'
```

| Value | Must match | In |
| --- | --- | --- |
| Firmware | `BIOS` | `systems/vm/disko.nix` |
| Disk | `vda` | `systems/vm/disko.nix`, `device` |
| RAM | the ARC cap (1 GiB) and swap (4G) are sized for 4 GB | `systems/vm/hardware.nix`, `systems/vm/disko.nix` |
| MAC of the network card | `mac` | `systems/vm/hardware.nix` |
| Address and prefix | `address` | `systems/vm/hardware.nix` |
| Gateway | `routes` | `systems/vm/hardware.nix` |

The network settings are matched by MAC, not by the card's name (Ubuntu and NixOS name it differently). If any of these differ, fix the repository first. A wrong MAC, address or gateway brings the new system up without network.

If the gateway is outside the address's subnet (some providers give a `/32`), the route needs `GatewayOnLink = true;`.

Install nothing on Ubuntu, the disk is wiped next.

---

## 4. Prepare the host's identity

nixos-anywhere copies a local directory onto the new root (`--extra-files`). It mirrors `/`, and everything in it must be under `persist/`. Anything else lands on the root dataset, which every boot rolls back to empty.

```text
$FILES/                                       0700, outside the repository
└─ persist/
   ├─ ssh/
   │  ├─ ssh_host_mldsa44_ed25519_key         0600
   │  └─ ssh_host_mldsa44_ed25519_key.pub
   ├─ age/                                    0700
   │  └─ host-identity                        0400
   └─ system/
      └─ etc/
         └─ machine-id                0444
```

```sh
FILES=$(mktemp -d)     # 0700, outside the repository; any such directory will do
echo $FILES
mkdir -p $FILES/persist/ssh $FILES/persist/system/etc
mkdir -m 0700 $FILES/persist/age

ssh-keygen -t mldsa44-ed25519 -N "" -C "" -f $FILES/persist/ssh/ssh_host_mldsa44_ed25519_key
(umask 077; age-keygen -pq -o $FILES/persist/age/host-identity) && chmod 400 $FILES/persist/age/host-identity
tr -d '-' < /proc/sys/kernel/random/uuid > $FILES/persist/system/etc/machine-id
chmod 444 $FILES/persist/system/etc/machine-id

cut -d' ' -f1-2 $FILES/persist/ssh/ssh_host_mldsa44_ed25519_key.pub    # systems.vm.ssh in keys.nix
age-keygen -y $FILES/persist/age/host-identity                         # systems.vm.age in keys.nix
```

| File | Why |
| --- | --- |
| SSH host key | ML-DSA-44 + Ed25519, the only host key type sshd offers. Read straight from `/persist/ssh`. |
| age identity | Post-quantum (ML-KEM-768 + X25519). agenix decrypts the host's secrets with it during activation, before impermanence's bind mounts, so it is read straight from `/persist/age`. Never generated on the host, since the secrets must be encrypted to it before the first boot. |
| machine-id | The journal and some services key their state on it. Made here, it is the same from the first boot on. |

The WireGuard keys are not made here. `wireguard-keygen.service` generates the private key and a preshared key per client on the first boot, and they never leave the host but to the clients.

Now put the new public keys into `keys.nix` (`systems.vm`) and re-encrypt the secrets, so `secrets/vm/*.age` are readable by the new identity:

```sh
$EDITOR keys.nix          # systems.vm = { ssh = "ssh-mldsa44-ed25519 AAAA..."; age = "age1pq1..."; };
just rekey
just eval vm
nix flake check           # the secrets check fails if a file has more or fewer recipients than its rule

# The check can't tell which key a post-quantum recipient is, so it misses a key replaced by
# another without the rekey. The host's identity must open every one of its secrets:
for f in secrets/vm/*.age; do age -d -i $FILES/persist/age/host-identity "$f" > /dev/null || echo "can't decrypt $f"; done
```

Nothing printed means the host will decrypt everything on its first boot.

Check `git status` before the install, since nixos-anywhere installs the working tree as it is, uncommitted edits included.

> [!TIP]
> To keep an existing identity instead (same host key and age identity, so `keys.nix` and the secrets stay as they are), put the existing files at the same paths instead of making new ones, and skip the rekey. The same goes for an existing WireGuard directory at `persist/system/var/lib/wireguard` (private key and preshared keys), which `just install` gives to `systemd-network`.

---

## 5. Install

```sh
just install vm $IP $FILES
```

It asks for confirmation, then runs nixos-anywhere. The system is built on your machine (`--build-on local`); with a slow upload, building on the VPS can be quicker, add `-b remote` (`--build-on remote`). It logs in as `root`, the login on Ubuntu; `-u <user>` (`--user`) picks another. nixos-anywhere logs in with a temporary ed25519 key it makes and installs, which Ubuntu takes. On the installed system root has no SSH key, you log in as `deploy`, and the host accepts only ML-DSA keys, so to reinstall a host already on NixOS give `-u deploy -k ~/.ssh/id_mldsa44_ed25519`. If the installer then never comes back on the network, have the provider reinstall Ubuntu and install from there.

| Phase | Duration | If it fails |
| --- | --- | --- |
| kexec | the connection drops for a few seconds | The disk is untouched. Restarting the VPS from the panel boots Ubuntu again. |
| disko | seconds | No way back from here, Ubuntu is gone. |
| install | the longest. Your machine builds what cache.nixos.org doesn't have (the repository's own packages and what they need), then uploads it, a gigabyte or two on a first install | Rerun only the remaining phases, see [9](#9-troubleshooting). |
| reboot | about a minute | VNC console, rescue system. |

---

## 6. First boot

### 6.1 Log in

The host's key is the one made in [4](#4-prepare-the-hosts-identity), not Ubuntu's:

```sh
ssh-keygen -R $IP
echo "$IP $(nix eval --raw --file keys.nix systems.vm.ssh)" >> ~/.ssh/known_hosts
ssh deploy@$IP
```

### 6.2 Check the system

```sh
zpool status zroot                               # ONLINE, no errors
zfs list -o name,used,avail,mountpoint           # root, nix, persist, backup, reserved
findmnt / /nix /persist /backup /boot            # all mounted
systemctl --failed                               # empty
sudo ls /run/agenix                              # every secret decrypted
cat /etc/machine-id                              # the one from step 4
sudo find /persist -xdev -maxdepth 4 -printf '%u:%g %p\n'
```

| Looked at | Expected | If not |
| --- | --- | --- |
| `/run/agenix` | full | The age identity isn't the one in `keys.nix`, or the rekey wasn't done before the install. |
| Owners in `/persist` | each service's directory owned by its own user | The users and groups that own persisted files have fixed IDs (`globals.ids`), so this shouldn't happen. A new service that owns persisted files without an entry there can get another user's ID; give it one, and `chown` its directory. |

### 6.3 VPN

The host made its WireGuard key on boot, and a preshared key for each client in `globals.vpn.peers`. Read its public half and your preshared key:

```sh
sudo wg show wg0 public-key
sudo cat /var/lib/wireguard/psk-<your name in globals.vpn.peers>.key
```

On the desktop, the tunnel for `vm` (one interface per host):

```ini
[Interface]
PrivateKey = <the desktop's key>
Address = <the desktop's address for vm in globals.vpn.peers>/32
DNS = 1.1.1.1, 8.8.8.8

[Peer]
PublicKey = <the host's public key>
PresharedKey = <your preshared key>
AllowedIPs = <vm's VPN subnet, globals.vpn.address with .0/24>
Endpoint = <IP>:51820
PersistentKeepalive = 25
```

The host key is the same over the VPN, add its VPN address to `known_hosts` too:

```sh
VPN=$(nix eval --raw --file globals.nix --apply 'g: (g "vm").vpn.address')
ssh-keygen -R $VPN
echo "$VPN $(nix eval --raw --file keys.nix systems.vm.ssh)" >> ~/.ssh/known_hosts
```

Then `just ssh` (it connects over the VPN) must work. Services meant only for the admins are reachable only over the VPN, and so are deploys (`globals.deploy-address`).

### 6.4 Reboot test

To see the rollback and the persisted paths work:

```sh
sudo touch /root/should-vanish /persist/should-stay
sudo reboot
# log in again
ls /root/should-vanish /persist/should-stay    # only the second one exists
sudo rm /persist/should-stay
```

From here on, changes go out with `just deploy`, over the VPN.

---

## 7. Set up the services

Every service starts on its own after the first boot. Some start empty and need a step by hand. To bring a host's data back from its backup instead, follow [restore.md](restore.md) before setting up the game here.

| Service | State after the install | To do |
| --- | --- | --- |
| Game (TGS) | Running with an empty database and no instance. | Set it up in its panel, see below. |
| Website, API, bot | Running. The API loads its own schema into its empty database. | Nothing. The API reports the game as `Rebooting` until the game runs. |
| Wiki | Installed into an empty database, with an English `Main_Page`. `/` redirects to `Anasayfa`, which doesn't exist yet. | Log in as `admin` with the password in `secrets/vm/mediawiki-admin-password.age` (`just secret-show vm mediawiki-admin-password`) and create the pages. |
| CDN | Serves `/var/lib/cdn`, which is empty apart from the game's `instances/`. | Copy any static files in by hand (owned by root). |
| Round logs | Filled by the game at each round's end. | Nothing. |
| Grafana | Dashboards, data source and alerts are provisioned. | Nothing. The UI needs no login over the VPN. |
| Cockpit | Logs in as `monitor`. | The password is the one hashed into `monitor-password.age`. |
| Backups | The B2 job runs daily at 06:30 UTC and makes the repository if the bucket has none. | Run one now and check it, see [8](#8-final-checks). If the bucket already holds a repository, it must use the same password as `restic-password.age`. |

<details>
<summary><b>Setting up the game</b></summary>

TGS runs with an empty database and no instance. The instance is made in its panel and must match what `systems/vm/default.nix` declares in `psychonaut.tgs.instances` (today one, named `tgstation`, on port 1337).

#### Panel login

Open `https://<tgs domain>/app/` (`globals.tgs.domain`), or `http://<vm's VPN address>:5000` over the VPN. A new TGS has one account, `Admin` with the password `ISolemlySwearToDeleteTheDataDirectory`. The panel is on the internet from the first boot, so do this first: log in, make your own user with full rights, and change or disable `Admin`. To log in with GitHub, link your GitHub account to your user in the panel (its OAuth connections).

#### Instance

1. **Create** an instance named `tgstation` at `/var/lib/tgstation-server/instances/tgstation` (TGS accepts only paths under `/var/lib/tgstation-server/instances`), and bring it online.
2. **Repository**: clone the codebase (`vm` runs `https://github.com/tgstation/tgstation`, branch `master`). A large repository takes a while on a small VPS.
3. **Event scripts**: the codebase's `.tgs.yml` may make the panel upload its own scripts into the instance's `Configuration/EventScripts`. Those are written for Debian. Remove them, the host installs its own (`event-scripts` in `psychonaut.tgs.instances`).
4. **Engine**: install the BYOND version the codebase's `dependencies.sh` names. Without one a deploy fails with `EngineNoVersionsInstalled`.
5. **DreamDaemon**: set the port to the instance's `port` (1337), and turn `AutoStart` on, if you want the game to start again after a reboot.

#### On the host, before the first deploy

The game's database (`ss13`) and its user exist, but it has no tables. Load the schema from the cloned repository once:

```sh
I=/var/lib/tgstation-server/instances/tgstation
sudo mariadb ss13 < $I/Repository/SQL/tgstation_schema.sql
```

The server config (`Configuration/GameStaticFiles/config`) is fetched before every launch, but TGS links `GameStaticFiles` into a deployment when it compiles. If that directory doesn't exist yet, the first deployment keeps the codebase's own config. Fetch it once by hand:

```sh
P=$(systemctl show tgstation-server -p Environment --value | tr ' ' '\n' | sed -n 's/^PATH=//p')
sudo -H -u tgstation-server env PATH="$P" TGS_INSTANCE_ROOT=$I update-server-config
sudo ls -l $I/Configuration/GameStaticFiles/config | grep -- '->'   # links to the secrets and dev_overrides.txt
```

#### Deploy and launch

Deploy from the panel. The first deployment builds the game's Rust libraries from scratch in PreCompile, which takes the longest (20 min or more on 2 vCPU); later ones only rebuild what changed. Follow it with:

```sh
just tgs-log
```

Then launch the game from the panel.

#### After the game's first run

The game makes its `data/` directories (pictures, character logs, saves) on its first run. The CDN serves some of them, and the permissions and Caddy's mount of `data/` apply only once they exist:

```sh
sudo systemd-tmpfiles --create
sudo systemctl restart caddy
```

Until then the CDN's game routes (`/pictures`, `/character-logs`, `/characters`) answer 403 or 404.

</details>

---

## 8. Final checks

From the desktop (domains from `globals.nix`):

| What | How |
| --- | --- |
| Website | `https://<website.domain>` |
| API | `https://<api.domain>/v2/server` |
| Wiki | `https://<wiki.domain>` |
| CDN | `https://<cdn.domain>`, and `http://<cdn.domain>/instances/tgstation/tgstation.zip` after the first deploy |
| Round logs | `https://<website.domain>/logs/` |
| Game | connect to `<IP>:1337` |
| Grafana | `http://<VPN address>:3000` |
| Cockpit | `https://<VPN address>:9090` |

On the host, and the first backup:

```sh
just failed
just backup
just snapshots
```

Last, delete `$FILES`. It holds the host's private key in plain text, and the host and its backups have it.

```sh
rm -rf $FILES
```

---

## 9. Troubleshooting

<details>
<summary><b>kexec doesn't start, or the connection never returns after it</b></summary>

- kexec can't work where `systemd-detect-virt` says `openvz` or `lxc`.
- Too little RAM for the installer.
- The installer couldn't bring up the network it copied from Ubuntu. The disk is untouched, so restarting the VPS from the panel boots Ubuntu again. If the installer is up in the VNC console, look at `ip a` and `ip r` there.
- The log on Ubuntu's side is `~/kexec/nixos-anywhere.log` in the login's home.
</details>

<details>
<summary><b>The install phase stopped halfway (build error, lost connection)</b></summary>

While the installer is still running and the pool mounted, rerun only what is left. What was copied stays in `/mnt/nix`:

```sh
nix run github:nix-community/nixos-anywhere -- --flake .#vm --build-on local \
  --target-host root@$IP --extra-files $FILES \
  --phases install,reboot
```

If the installer was restarted, boot the provider's rescue system and start over with `--disko-mode mount`, which mounts the existing pool instead of wiping it.
</details>

<details>
<summary><b>disko can't find the disk</b></summary>

`device` in `systems/vm/disko.nix` doesn't match. Fix it, `just eval vm`, and rerun with `--phases disko,install,reboot` while the installer is up.
</details>

<details>
<summary><b>The VPS doesn't answer after the reboot</b></summary>

Most likely the MAC, address or gateway in `systems/vm/hardware.nix` doesn't match ([3](#3-prepare-the-ubuntu-vps)). The console can't log in, so the rescue system is the way in. To be able to use the console on the first boot, set a temporary root password before the install and remove it once everything works:

```nix
# TEMPORARY, for the VNC console on the first boot. Remove and deploy afterwards.
users.users.root.hashedPassword = "<mkpasswd -m yescrypt output>";
```

The hash ends up in the store, readable by anyone on the host.
</details>

<details>
<summary><b>"cannot import 'zroot': pool was previously in use from another system"</b></summary>

The pool wasn't exported or `networking.hostId` changed. From the rescue system, once: `zpool import -f zroot && zpool export zroot`. Never change `hostId`.
</details>

<details>
<summary><b>agenix can't decrypt the secrets</b></summary>

`journalctl -b | grep -i agenix`. The identity in `/persist/age` isn't the one the secrets are encrypted to, or it is missing. Compare `sudo age-keygen -y /persist/age/host-identity` (`nix shell nixpkgs#age` if `age` isn't there) with `systems.vm.age` in `keys.nix`, fix `keys.nix`, `just rekey`, `just deploy vm`.
</details>

<details>
<summary><b>TGS doesn't start, "Read-only file system" or "unsafe path transition"</b></summary>

`/var/lib/tgstation-server` has the wrong owner (see [6.2](#62-check-the-system)). `sudo systemd-tmpfiles --create` resets it, then `sudo systemctl restart tgstation-server`.
</details>

<details>
<summary><b>TGS tries to download version 1.6.0 and gets a 404</b></summary>

`bootstrap.json` is missing from TGS's home. `sudo systemd-tmpfiles --create`, then restart TGS.
</details>

---

## 10. Checklist

**Before**

- [ ] VPS is KVM, x86_64, BIOS, `/dev/vda`, 4 GB
- [ ] VNC console and rescue system found (recommended)
- [ ] `ssh root@$IP true` works without a password
- [ ] MAC, address and gateway match `systems/vm/hardware.nix`, address matches `globals.nix`
- [ ] Host key, age identity and machine-id in `$FILES`, `keys.nix` updated, `just rekey`, `nix flake check` passes, the identity decrypts every `secrets/vm/*.age`
- [ ] `git status` reviewed

**Install and system**

- [ ] `just install vm $IP $FILES` finished
- [ ] `known_hosts` updated, `ssh deploy@$IP` works
- [ ] `zpool status`, `findmnt`, `systemctl --failed`, `/run/agenix`, owners in `/persist` look right
- [ ] Desktop's WireGuard tunnel set up, `just ssh` works
- [ ] Reboot test passed

**Services**

- [ ] TGS: own user, `Admin` changed, instance `tgstation` created, repository cloned, Debian event scripts removed, BYOND installed, port set
- [ ] Game config loaded, `update-server-config` ran
- [ ] Deployed, game running, `systemd-tmpfiles --create` and Caddy restarted after its first run
- [ ] Sites, game, Grafana and Cockpit answer
- [ ] `just backup` succeeded, the snapshot is in `just snapshots`
