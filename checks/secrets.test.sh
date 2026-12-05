#!/usr/bin/env bash
# Tests checks/secrets.py on age files made here, encrypted to throwaway ssh keys.
# Arguments: secrets.py's path. Needs python3, age and ssh-keygen.
set -euo pipefail

check=$(realpath "$1")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

for name in one two; do
  ssh-keygen -q -t ed25519 -N "" -C "$name" -f "key-$name"
done
one=$(cat key-one.pub)
two=$(cat key-two.pub)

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
expect 1 "not readable by: two" "{\"host/a.age\": [\"$one\", \"$two\"]}"
# A key removed without agenix -r
secret host/a.age "$one" "$two"
expect 1 "still readable by 1 unlisted keys" "{\"host/a.age\": [\"$one\"]}"
expect 0 "" "{\"host/a.age\": [\"$one\", \"$two\"]}"
expect 1 "only ssh keys are checked" "{\"host/a.age\": [\"$one\", \"age1qqqq\"]}"
expect 1 "agenix-rules.nix lists secrets/host/b.age, which does not exist" "{\"host/a.age\": [\"$one\", \"$two\"], \"host/b.age\": [\"$one\"]}"
secret host/b.age "$one"
expect 1 "secrets/host/b.age has no rule" "{\"host/a.age\": [\"$one\", \"$two\"]}"
# Armored files have no binary header to read
echo value | age -a -r "$one" -o secrets/host/b.age
expect 1 "not a binary age file" "{\"host/a.age\": [\"$one\", \"$two\"], \"host/b.age\": [\"$one\"]}"
