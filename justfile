#!/usr/bin/env just --justfile

# Common commands for this repo. `just` lists them. Most take a host, `mina` when left out.
# Commands that reach a host connect over the VPN as deploy.

set shell := ["bash", "-euo", "pipefail", "-c"]

export NIX_CONFIG := "experimental-features = nix-command flakes"

# List the recipes
default:
    @{{ just_executable() }} --list --unsorted

# --- Check ---

# Evaluate a host's whole system (the quickest check)
[group('check')]
eval host="mina":
    nix eval --raw .#nixosConfigurations.{{ host }}.config.system.build.toplevel.drvPath; echo

# Evaluate every host
[group('check')]
eval-all:
    #!/usr/bin/env bash
    set -euo pipefail
    hosts=$({{ just_executable() }} _hosts)
    for h in $hosts; do
      drv=$(nix eval --raw .#nixosConfigurations.$h.config.system.build.toplevel.drvPath)
      echo "$h: $drv"
    done

# One option's value as JSON, e.g. `just option networking.firewall.allowedTCPPorts celeste`
[group('check')]
option path host="mina":
    nix eval --json .#nixosConfigurations.{{ host }}.config.{{ path }}; echo

# Format with alejandra
[group('check')]
fmt:
    nix fmt -- .

# Lint with statix (statix.toml) and deadnix
[group('check')]
lint:
    statix check .
    deadnix --fail .
    actionlint
    zizmor --offline --persona pedantic .github

# The flake's checks (checks/: lint, integrity and unit) and every host's eval
[group('check')]
check:
    nix flake check

# VM tests (tests/), all when none is given (e.g. `just test web`). Minutes each, need KVM. Those that pass go to a host's attic (--cache) unless --no-push, so CI doesn't run them again
[group('check')]
[arg("push", long="no-push", value="false")]
[arg("cache", long="cache")]
test push="true" cache="mina" *names:
    #!/usr/bin/env bash
    set -euo pipefail
    read -ra names <<< {{ quote(names) }}
    if (( ${#names[@]} == 0 )); then
      read -ra names <<< "$(nix eval --raw .#tests --apply 'tests: toString (builtins.attrNames tests)')"
    fi
    status=0
    nix build -L --no-link --keep-going "${names[@]/#/.#tests.}" || status=$?
    if [[ {{ push }} == true ]]; then
      # A failed test has no output
      read -ra outs <<< "$(nix eval --raw .#tests --apply "tests: toString (map (name: (builtins.getAttr name tests).outPath) [$(printf '"%s" ' "${names[@]}")])")"
      passed=()
      for out in "${outs[@]}"; do
        [[ ! -e $out ]] || passed+=("$out")
      done
      if (( ${#passed[@]} > 0 )); then
        {{ just_executable() }} attic-push {{ cache }} "${passed[@]}" || echo "Pushing to {{ cache }}'s attic failed" >&2
      fi
    fi
    exit "$status"

# A VM test's Python shell, to start its machines and run commands by hand
[group('check')]
test-interactive name:
    nix run .#tests.{{ name }}.driverInteractive

# --- Deploy ---

# Build here and activate. goal: switch, boot, test, build, dry-activate; flags go to colmena (e.g. --reboot)
[group('deploy')]
deploy host="mina" goal="switch" *flags:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ "{{ host }}" == celeste && "{{ goal }}" != dry-activate && "{{ goal }}" != build ]]; then
      read -rp "{{ goal }} on celeste? [y/N] " answer
      [[ "$answer" == y ]] || exit 1
    fi
    colmena apply --on {{ host }} {{ goal }} {{ flags }}

# Show which units a deploy would restart or reload, change nothing
[group('deploy')]
dry host="mina":
    colmena apply --on {{ host }} dry-activate

# Build a host's system without deploying
[group('deploy')]
build host="mina":
    colmena apply --on {{ host }} build

# Is the working tree deployed? Compares the built path with the host's current system
[group('deploy')]
deployed host="mina":
    #!/usr/bin/env bash
    set -euo pipefail
    local=$(nix eval --raw .#nixosConfigurations.{{ host }}.config.system.build.toplevel.outPath)
    remote=$(ssh deploy@$({{ just_executable() }} _vpn {{ host }}) readlink -f /run/current-system)
    if [[ "$local" == "$remote" ]]; then
      echo "deployed: $local"
    else
      echo "not deployed"
      echo "  tree: $local"
      echo "  host: $remote"
      exit 1
    fi

# Update flake inputs, all when none is given (e.g. `just update <input>`)
[group('deploy')]
update *inputs:
    nix flake update {{ inputs }}

# Packages whose version changed between a ref's flake.lock and the working tree's, e.g. after `just update nixpkgs`. Builds both systems from the working tree, so only the lock differs
[group('deploy')]
lock-diff host="mina" ref="HEAD":
    #!/usr/bin/env bash
    set -euo pipefail
    old_lock=$(mktemp --suffix=.lock)
    trap 'rm -f "$old_lock"' EXIT
    git show "{{ ref }}:flake.lock" > "$old_lock"
    attr=.#nixosConfigurations.{{ host }}.config.system.build.toplevel
    old=$(nix build --no-link --print-out-paths --no-write-lock-file --reference-lock-file "$old_lock" "$attr")
    new=$(nix build --no-link --print-out-paths "$attr")
    nix store diff-closures "$old" "$new"

# Fresh install with nixos-anywhere: WIPES THE DISK. dir mirrors / with persist/; user is the target's current login (root on a rescue system); build: local (here, uploads what the cache lacks) or remote (on the target)
[confirm("This wipes the target's disk. Continue? [y/N]")]
[group('deploy')]
[arg("user", short, long)]
[arg("build", short, long="build-on")]
[arg("key", short, long)]
install host ip dir user="root" build="local" key="":
    #!/usr/bin/env bash
    set -euo pipefail
    # chown fails on a missing path, which would stop the install after the disk is wiped
    wg=persist/system/var/lib/wireguard
    chown=()
    [[ -d "{{ dir }}/$wg" ]] && chown=(--chown "$wg" 0:152)
    # Without a key nixos-anywhere makes a temporary ed25519 one, which our hosts refuse
    # (ssh-mldsa44-ed25519 only), so a reinstall over NixOS needs -k ~/.ssh/id_mldsa44_ed25519.
    # The provider's Ubuntu knows no ML-DSA and takes the temporary one.
    identity=()
    [[ -n "{{ key }}" ]] && identity=(-i "{{ key }}")
    nix run github:nix-community/nixos-anywhere -- --flake .#{{ host }} --build-on {{ build }} \
      --target-host {{ user }}@{{ ip }} --extra-files "{{ dir }}" "${chown[@]}" "${identity[@]}"

# --- Secrets ---

# Edit (or create) a secret: `just secret-edit mina api-key`
[group('secrets')]
[working-directory('secrets')]
secret-edit host name:
    agenix -e {{ host }}/{{ name }}.age

# Print a secret
[group('secrets')]
[working-directory('secrets')]
secret-show host name:
    agenix -d {{ host }}/{{ name }}.age

# Write a new random value into a secret
[group('secrets')]
[working-directory('secrets')]
secret-random host name:
    openssl rand -base64 32 | tr -d '\n' | agenix -e {{ host }}/{{ name }}.age

# Ask for a password and store its yescrypt hash (e.g. monitor-password)
[group('secrets')]
[working-directory('secrets')]
secret-hash host name:
    mkpasswd -m yescrypt | tr -d '\n' | agenix -e {{ host }}/{{ name }}.age

# Re-encrypt every secret after changing recipients or a host's age identity
[group('secrets')]
[working-directory('secrets')]
rekey:
    agenix -r

# New random values for a host's secrets, all rotatable ones when no name is given
[group('secrets')]
rotate host *names:
    scripts/rotate-secrets.sh {{ host }} {{ names }}

# --- Cache ---

# An attic token signed here with the host's key, flags as atticadm make-token's, pull and push on the host's cache when none, no expiry unless --validity: `just attic-token mina github-actions | gh secret set ATTIC_TOKEN --env attic-push`
[group('cache')]
[positional-arguments]
attic-token host sub *flags:
    #!/usr/bin/env bash
    set -euo pipefail
    shift 2
    if (( $# == 0 )); then
      read -r cache _ <<< "$({{ just_executable() }} _attic {{ host }})"
      set -- --pull "$cache" --push "$cache"
    fi
    validity=()
    [[ " $* " == *" --validity "* ]] || validity=(--validity 100y)
    # The host's atticadm and server config, as its atticd runs them
    read -r atticd _ config _ <<< "$(nix eval --raw .#nixosConfigurations.{{ host }}.config.systemd.services.atticd.serviceConfig.ExecStart)"
    nix build --no-link '.#nixosConfigurations.{{ host }}.config.systemd.units."atticd.service".unit'
    key=$(cd secrets && agenix -d {{ host }}/attic-env.age | sed -n 's/^ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=//p')
    [[ -n $key ]]
    ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64=$key "$(dirname "$atticd")/atticadm" -f "$config" make-token --sub {{ quote(sub) }} "${validity[@]}" "$@"

# Log in to a host's attic as server <host> for pushes, with the token given, asked for, or made here with -g (pull and push, as you); then `attic use` for Nix unless --no-use, through server <host>-read with no token
[group('cache')]
[arg("generate", short="g", long="generate", value="true")]
[arg("use", long="no-use", value="false")]
attic-login host="mina" token="" generate="false" use="true":
    #!/usr/bin/env bash
    set -euo pipefail
    read -r cache endpoint <<< "$({{ just_executable() }} _attic {{ host }})"
    token={{ quote(token) }}
    if [[ {{ generate }} == true ]]; then
      [[ -z $token ]] || { echo "a token or -g, not both" >&2; exit 1; }
      token=$({{ just_executable() }} attic-token {{ host }} "$(whoami)")
    elif [[ -z $token ]]; then
      read -rsp "Token: " token; echo
    fi
    attic login {{ host }} "$endpoint" "$token"
    if [[ {{ use }} == true ]]; then
      attic login {{ host }}-read "$endpoint"
      attic use "{{ host }}-read:$cache"
    fi

# Push paths to a host's attic (after attic-login), the host's system when none is given
[group('cache')]
attic-push host="mina" *paths:
    #!/usr/bin/env bash
    set -euo pipefail
    read -r cache _ <<< "$({{ just_executable() }} _attic {{ host }})"
    paths=({{ paths }})
    if (( ${#paths[@]} == 0 )); then
      paths=("$(nix build --no-link --print-out-paths .#nixosConfigurations.{{ host }}.config.system.build.toplevel)")
    fi
    attic push "{{ host }}:$cache" "${paths[@]}"

# --- Host ---

# SSH into a host over the VPN, or run a command there
[group('host')]
ssh host="mina" user="deploy" *cmd:
    ssh -t {{ user }}@$({{ just_executable() }} _vpn {{ host }}) {{ cmd }}

# Failed units on a host
[group('host')]
failed host="mina":
    ssh deploy@$({{ just_executable() }} _vpn {{ host }}) systemctl --failed

# Follow a unit's journal: `just logs mina caddy`
[group('host')]
logs host unit:
    ssh -t deploy@$({{ just_executable() }} _vpn {{ host }}) journalctl -f -u {{ unit }}

# Follow today's TGS job log in less: Ctrl+C stops following to scroll and search, F follows again, q quits
[group('host')]
tgs-log host="mina":
    ssh -t deploy@$({{ just_executable() }} _vpn {{ host }}) 'sudo less -R +F /var/log/tgstation-server/tgs-$(date +%Y%m%d).log'

# --- Backup ---

# Run the B2 backup now (dump first), waits until it ends
[group('backup')]
backup host="mina":
    ssh deploy@$({{ just_executable() }} _vpn {{ host }}) sudo systemctl start restic-backups-b2

# List the host's snapshots in B2
[group('backup')]
snapshots host="mina":
    ssh deploy@$({{ just_executable() }} _vpn {{ host }}) sudo restic-b2 snapshots

# Every host, from systems/default.nix
_hosts:
    @nix eval --raw --file systems --apply 'toString'

# A host's VPN address, from globals.nix
_vpn host:
    @nix eval --raw --file globals.nix --apply 'g: (g "{{ host }}").vpn.address'

# A host's attic cache and API endpoint (the push site), from globals.nix
_attic host:
    @nix eval --raw --file globals.nix --apply 'g: let a = (g "{{ host }}").attic; in "${a.cache} https://${a.push-domain}/"'
