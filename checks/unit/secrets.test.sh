#!/usr/bin/env bash
# Tests checks/integrity/secrets.py on age files made here, encrypted to throwaway keys.
# Arguments: secrets.py's path. Needs python3, age and ssh-keygen.
set -euo pipefail

check=$(realpath "$1")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

age-keygen -pq -o key-one 2>/dev/null
age-keygen -pq -o key-two 2>/dev/null
one=$(age-keygen -y key-one)
two=$(age-keygen -y key-two)
ssh-keygen -q -t ed25519 -N "" -C "ssh" -f key-ssh
ssh=$(cat key-ssh.pub)

mkdir -p secrets/host
# secret <file> <keys...>: a file encrypted to these public keys
secret() {
  local file=$1 args=()
  shift
  for key in "$@"; do args+=(-r "$key"); done
  echo value | age "${args[@]}" -o "secrets/$file"
}

# expect <status> <text> <rules as JSON>: secrets.py exits with status and prints text
# ("": anything)
expect() {
  local status=0
  printf '%s' "$3" > rules.json
  (cd secrets && python3 -I "$check" ../rules.json) > out 2>&1 || status=$?
  if [[ $status != "$1" ]] || { [[ -n $2 ]] && ! grep -qF -- "$2" out; }; then
    echo "Expected status $1 and '$2' for rules $3, got status $status:"
    cat out
    exit 1
  fi
}

secret host/a.age "$one"
expect 0 "" "{\"host/a.age\": [\"$one\"]}"
# A key added without agenix -r
expect 1 "encrypted to 1 keys, its rule lists 2" "{\"host/a.age\": [\"$one\", \"$two\"]}"
# A key removed without agenix -r
secret host/a.age "$one" "$two"
expect 1 "encrypted to 2 keys, its rule lists 1" "{\"host/a.age\": [\"$one\"]}"
expect 0 "" "{\"host/a.age\": [\"$one\", \"$two\"]}"
# Classic recipients in a rule, which age wouldn't mix with post-quantum ones anyway
expect 1 "not post-quantum recipients: ssh" "{\"host/a.age\": [\"$one\", \"$ssh\"]}"
expect 1 "not post-quantum recipients: age1qqqq" "{\"host/a.age\": [\"$one\", \"age1qqqqqqqq\"]}"
# A file still encrypted to a classic key
secret host/a.age "$ssh" 2>/dev/null # age warns about it
expect 1 "readable by classic keys (ssh-ed25519)" "{\"host/a.age\": [\"$one\"]}"
secret host/a.age "$one" "$two"
expect 1 "agenix-rules.nix lists secrets/host/b.age, which does not exist" "{\"host/a.age\": [\"$one\", \"$two\"], \"host/b.age\": [\"$one\"]}"
secret host/b.age "$one"
expect 1 "secrets/host/b.age has no rule" "{\"host/a.age\": [\"$one\", \"$two\"]}"
# Armored files have no binary header to read
echo value | age -a -r "$one" -o secrets/host/b.age
expect 1 "not a binary age file" "{\"host/a.age\": [\"$one\", \"$two\"], \"host/b.age\": [\"$one\"]}"
