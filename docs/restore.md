# Restoring a host from its backup

How to bring a host's data back from its B2 backup: the databases, the game server (TGS), the wiki, the round logs and the CDN. The steps are the same on a freshly installed host (see [install-vm.md](install-vm.md)) and on a running one that should go back to an earlier state.

> [!WARNING]
> A restore replaces the services' data with the snapshot's. Whatever they wrote after the snapshot is lost.

## Contents

1. [Overview](#1-overview)
2. [Requirements](#2-requirements)
3. [Pick a snapshot](#3-pick-a-snapshot)
4. [Stop the services](#4-stop-the-services)
5. [Databases](#5-databases)
6. [Files](#6-files)
7. [Owners](#7-owners)
8. [Start the services](#8-start-the-services)
9. [Set up the game again](#9-set-up-the-game-again)
10. [The host's identity](#10-the-hosts-identity)
11. [Troubleshooting](#11-troubleshooting)
12. [Checklist](#12-checklist)

---

## 1. Overview

```mermaid
flowchart LR
    A["Pick a snapshot"] --> B["Stop the services"]
    B --> C["Databases"]
    C --> D["Files"]
    D --> E["Owners"]
    E --> F["Start the services"]
```

Every night the host dumps its databases and backs up the dumps together with the paths its modules declare (`psychonaut.backup.include`), so a snapshot's databases and files are from the same moment.

| In a snapshot | What it is | Restored in |
| --- | --- | --- |
| `/backup/mysql/<database>.zst` | A dump of each database the modules declare (`services.mysql.ensureDatabases`) | [5](#5-databases) |
| `/persist/system/var/lib/tgstation-server` | TGS's home: each instance's configuration, its BYOND versions and the game's `data/` | [6](#6-files) |
| `/persist/system/var/lib/mediawiki` | The wiki's uploads and `secret.key` | [6](#6-files) |
| `/persist/system/var/lib/game-logs` | The public round logs | [6](#6-files) |
| `/persist/system/var/lib/cdn` | The CDN's static files | [6](#6-files) |
| `/persist/ssh`, `/persist/age`, `/persist/system/etc/machine-id`, `/persist/system/var/lib/wireguard`, `/persist/system/var/lib/nixos` | The host's identity (SSH host key, the age identity, WireGuard's private and preshared keys), and the numbers its users and groups had | [10](#10-the-hosts-identity) and [7](#7-owners) |
| `/persist/system/var/log` | Logs | Only if you need them |

What is downloaded or built again is left out on purpose: each instance's cloned repository, its deployments and build caches, TGS's own downloaded core, the wiki's thumbnails, the game's files on the CDN. MariaDB's data directory is left out too, the dumps replace it. The full lists, from the repository's root:

```sh
just option psychonaut.backup.exclude $HOST
just option psychonaut.backup.skip $HOST
```

---

## 2. Requirements

- The host is installed and its services run. On a fresh install, follow [install-vm.md](install-vm.md) up to its first boot and VPN, and **don't create a TGS instance in the panel**: the restored database brings the instances back.
- `just ssh $HOST` works over the VPN.
- The host reads its own repository with `restic-b2`, which takes the B2 key and the restic password from its decrypted secrets. To read a repository without its host, see [10](#10-the-hosts-identity).
- No backup runs meanwhile. The B2 job starts daily at 06:30 UTC with a fresh dump, which would catch the databases half imported. Restore at another time, or stop its timer for the duration:

  ```sh
  sudo systemctl stop restic-backups-b2.timer     # start it again at the end
  ```

---

## 3. Pick a snapshot

From the repository's root:

```sh
HOST=vm
just snapshots $HOST
```

A freshly installed host makes its first snapshot the next morning, of its empty state, and keeps it among the others. Pick one from before the install.

Everything from here on runs on the host (`just ssh $HOST`). Set the snapshot there and look into it:

```sh
SNAP=<id>
sudo restic-b2 ls --long $SNAP /backup/mysql
sudo restic-b2 ls $SNAP /persist/system/var/lib/tgstation-server/instances
```

---

## 4. Stop the services

Stop the services whose data is restored:

```sh
sudo systemctl stop tgstation-server phpfpm-mediawiki psychonaut-api
```

| Unit | Uses |
| --- | --- |
| `tgstation-server` | `tgstation_server`, TGS's home. Stopping it stops the game at once. |
| `phpfpm-mediawiki` | `mediawiki`, `/var/lib/mediawiki` |
| `psychonaut-api` | `api`, and reads the game's database (`ss13`) |

MariaDB keeps running, the imports need it. The website and the bot call the API and fail until it is back.

---

## 5. Databases

Take the dumps out of the snapshot into a staging directory on `/persist`, which a reboot keeps and no backup includes:

```sh
sudo restic-b2 restore $SNAP --target /persist/restore --include /backup/mysql
sudo ls -l /persist/restore/backup/mysql
```

Import each one into a new, empty database:

```sh
for d in api ss13 tgstation_server mediawiki; do
  sudo mariadb -e "DROP DATABASE \`$d\`; CREATE DATABASE \`$d\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
  sudo zstd -dc /persist/restore/backup/mysql/$d.zst | sudo mariadb $d
done
```

A dump holds tables, not the database, so recreating it drops the tables the dump doesn't have. The accounts and their grants are kept: they are granted on the database's name, and the repository declares them. To restore only some databases, list only those.

Then remove TGS's record of the game that ran when the snapshot was taken:

```sh
sudo mariadb tgstation_server -e "DELETE FROM ReattachInformations"
```

On start TGS reattaches to the process ID saved there without checking what runs under it. On this host that ID is another process, or none.

---

## 6. Files

```sh
sudo restic-b2 restore $SNAP --target / \
  --include /persist/system/var/lib/tgstation-server \
  --include /persist/system/var/lib/mediawiki \
  --include /persist/system/var/lib/game-logs \
  --include /persist/system/var/lib/cdn
```

restic writes into `/persist/system`, the source of the bind mounts, so the services find the files at their usual paths. It replaces the files the snapshot has and leaves the others: what the backup leaves out (TGS's downloaded core, for one) stays, and on a running host so do files made after the snapshot. Leave out the `--include` of anything you don't want back.

---

## 7. Owners

restic restores owners and groups by number. The users and groups that own these files have fixed numbers (`globals.ids`), so a snapshot from a host that already had them needs nothing here. A snapshot from a host with other numbers comes back owned by whatever accounts have those numbers on this host. Look:

```sh
sudo find /persist/system/var/lib/{tgstation-server,mediawiki,game-logs,cdn} -xdev -printf '%u:%g\n' | sort | uniq -c
```

Only these may show up:

| Directory | Owners |
| --- | --- |
| `tgstation-server` | `tgstation-server:tgstation-server` |
| `mediawiki` | `mediawiki:mediawiki` |
| `game-logs` | `tgstation-server:game-logs` |
| `cdn` | `root:root`, and `tgstation-server:cdn` under `instances` |

Bare numbers or other accounts mean the numbers differ. The snapshot holds its host's numbers too (`/var/lib/nixos/uid-map` and `gid-map`), so they can be changed by name:

```sh
OLD_UIDS=$(sudo restic-b2 dump $SNAP /persist/system/var/lib/nixos/uid-map)
OLD_GIDS=$(sudo restic-b2 dump $SNAP /persist/system/var/lib/nixos/gid-map)

# remap <directory> <user> <group>: the snapshot's numbers for them become this host's
remap() {
  local dir=/persist/system/var/lib/$1 uid gid
  uid=$(jq -r --arg n "$2" '.[$n] // empty' <<<"$OLD_UIDS")
  gid=$(jq -r --arg n "$3" '.[$n] // empty' <<<"$OLD_GIDS")
  if [ -n "$uid" ]; then sudo chown -hR --from="$uid" "$(id -u "$2")" "$dir"; fi
  if [ -n "$gid" ]; then sudo chown -hR --from=":$gid" ":$(getent group "$3" | cut -d: -f3)" "$dir"; fi
}

remap tgstation-server tgstation-server tgstation-server
remap mediawiki mediawiki mediawiki
remap game-logs tgstation-server game-logs
remap cdn tgstation-server cdn
```

`chown --from` changes only what the old number owns, so root's files stay root's, and with equal numbers it changes nothing. It keeps the ACLs and the directories' setgid bit. Run the `find` again until only the owners above are left.

Then let the host's own rules set what they manage (owners, modes, the ACLs Caddy reads through):

```sh
sudo systemd-tmpfiles --create
```

---

## 8. Start the services

```sh
sudo systemctl start psychonaut-api phpfpm-mediawiki tgstation-server
sudo systemctl start mediawiki-init
sudo systemctl restart caddy
sudo rm -rf /persist/restore
```

| Step | Why |
| --- | --- |
| `mediawiki-init` | Runs MediaWiki's `update.php`, which brings a database from an older MediaWiki up to the installed one. It installs nothing into a database that has tables. |
| `caddy` | Caddy mounts the game's `data/` when it starts, and skips it while it is missing. It serves the CDN's game routes from it. |

If you stopped the backup timer, start it again:

```sh
sudo systemctl start restic-backups-b2.timer
```

Nothing more is needed for the wiki (pages, accounts and uploads are back, thumbnails are made again when asked for), the round logs and the API. The CDN's static files are back, the game's files under `instances/` come with the next deploy.

---

## 9. Set up the game again

TGS starts with the snapshot's database: its accounts (log in with the ones you had), its instances and their settings. Each instance's directory is back with its configuration, its event scripts, its BYOND versions and the game's `data/`. What it lacks is the cloned codebase and a deployment. In the panel, for each instance:

1. **Repository**: clone the codebase again, with the same origin and branch. The origin is kept in the clone, not in TGS's database, so the panel doesn't know it anymore.
2. **Engine**: check that the BYOND version the codebase needs is installed and active. Without one a deploy fails with `EngineNoVersionsInstalled`.
3. **Deploy**, and follow it with `just tgs-log $HOST`. The first deployment builds the game's Rust libraries from scratch, which takes the longest.
4. **Launch** the game, unless `AutoStart` already did after the deploy.

The server config (`Configuration/GameStaticFiles/config`) comes back without its `.git` and its generated secrets file. The host fetches it again before every launch and writes the secrets, nothing to do there.

---

## 10. The host's identity

The steps above restore the services' data, not the host's identity: a fresh install makes a new host key, age identity, machine-id and WireGuard keys. To install a host with its old identity instead (no rekey, the VPN peers keep the host's key and their preshared keys), take them out of the snapshot on your machine before the install, then follow [install-vm.md](install-vm.md) with these files in place of new ones (its tip in step 4).

From the repository's root, inside the dev shell (`restic` comes with it). Your own key decrypts the host's B2 key and restic password:

```sh
FILES=$(mktemp -d)
cd secrets
set -a; source <(agenix -d $HOST/b2-env.age); set +a
export RESTIC_PASSWORD_COMMAND="agenix -d $HOST/restic-password.age"

restic snapshots
restic restore $SNAP --target $FILES \
  --include /persist/ssh \
  --include /persist/age \
  --include /persist/system/etc/machine-id \
  --include /persist/system/var/lib/wireguard
cd ..
```

The same works for any other path, for when the host itself is gone. `$FILES` holds the host's private keys in plain text, so delete it after the install.

---

## 11. Troubleshooting

<details>
<summary><b>restic says the repository is locked</b></summary>

A backup or check that was killed left its lock. Make sure no backup runs (`systemctl status restic-backups-b2`), then:

```sh
sudo restic-b2 unlock
```

It removes stale locks only.
</details>

<details>
<summary><b>TGS was started before <code>ReattachInformations</code> was emptied</b></summary>

Stop it, empty the table ([5](#5-databases)) and start it again. Check that nothing else on the host was stopped by it, the saved process ID may have belonged to any process.
</details>

<details>
<summary><b>TGS doesn't start, "Read-only file system" or "unsafe path transition"</b></summary>

Its home has the wrong owner, see [7](#7-owners). Then `sudo systemctl restart tgstation-server`.
</details>

<details>
<summary><b>The wiki's images, the CDN's game routes or the round logs answer 403</b></summary>

Owners or ACLs, see [7](#7-owners). After fixing them, `sudo systemd-tmpfiles --create` and `sudo systemctl restart caddy`.
</details>

<details>
<summary><b>A deploy fails with <code>EngineNoVersionsInstalled</code></b></summary>

The instance has no active BYOND version. Install the one the codebase's `dependencies.sh` names from the panel.
</details>

---

## 12. Checklist

- [ ] Snapshot picked, from before any install of an empty host
- [ ] No backup running, or its timer stopped
- [ ] TGS, the wiki's PHP and the API stopped
- [ ] Dumps imported, `ReattachInformations` emptied
- [ ] Files restored
- [ ] Owners checked (remapped if needed), `systemd-tmpfiles --create`
- [ ] Services started, `mediawiki-init` ran, Caddy restarted, `/persist/restore` removed, backup timer running
- [ ] TGS: logged in with the old account, repository cloned, BYOND active, deployed, game running
- [ ] Wiki, round logs, CDN and API answer
- [ ] `just failed $HOST` empty, `just backup $HOST` succeeded
