# Every .age file under the current directory (secrets/) has a rule in agenix-rules.nix, every rule
# has its file, and each file is encrypted to exactly the keys its rule lists, so a key added
# without `agenix -r` can't decrypt it, but a key removed without one still can. The recipients are
# read from the plaintext header, where an ssh stanza names its key by the first four bytes of the
# key's SHA-256.
# Argument: a JSON file of {"<host>/<name>.age": [public keys]}.
import base64
import hashlib
import json
import os
import sys

# A header stanza: its kind (ssh-ed25519, X25519, ...) and, for an ssh key, the key's tag
Recipient = tuple[str, str | None]


def tag(key: str) -> str:
    blob = base64.b64decode(key.split()[1])
    return base64.b64encode(hashlib.sha256(blob).digest()[:4]).decode().rstrip("=")


def label(key: str) -> str:
    parts = key.split()
    if len(parts) > 2:
        return parts[2]
    # An age key (age1...) is one word
    return f"{parts[0]} ...{parts[1][-8:]}" if len(parts) == 2 else f"...{key[-8:]}"


def recipients(path: str) -> list[Recipient]:
    with open(path, "rb") as f:
        lines = f.read(1 << 16).split(b"\n")
    if lines[0] != b"age-encryption.org/v1":
        raise ValueError("not a binary age file")
    found: list[Recipient] = []
    for line in lines[1:]:
        if line.startswith(b"---"):
            return found
        if line.startswith(b"-> "):
            kind, *args = line[3:].decode("ascii", "replace").split(" ")
            if not kind.endswith("-grease"):
                found.append((kind, args[0] if kind.startswith("ssh-") else None))
    raise ValueError("header has no end")


def main() -> None:
    with open(sys.argv[1]) as f:
        rules: dict[str, list[str]] = json.load(f)

    files: set[str] = set()
    for root, _, names in os.walk("."):
        for name in names:
            if name.endswith(".age"):
                files.add(os.path.relpath(os.path.join(root, name)))

    status = 0
    for path in sorted(files - rules.keys()):
        print(f"secrets/{path} has no rule in agenix-rules.nix")
        status = 1
    for path in sorted(rules.keys() - files):
        print(f"agenix-rules.nix lists secrets/{path}, which does not exist")
        status = 1

    for path, keys in sorted(rules.items()):
        if path not in files:
            continue
        unsupported = [label(k) for k in keys if not k.startswith("ssh-")]
        if unsupported:
            print(f"secrets/{path}: only ssh keys are checked: {', '.join(unsupported)}")
            status = 1
            continue
        try:
            have = set(recipients(path))
        except ValueError as e:
            print(f"secrets/{path}: {e}")
            status = 1
            continue
        want: dict[Recipient, str] = {(k.split()[0], tag(k)): k for k in keys}
        missing = sorted(label(want[k]) for k in want.keys() - have)
        extra = sorted(f"{kind}:{t}" if t else kind for kind, t in have - want.keys())
        if missing or extra:
            status = 1
            print(f"secrets/{path} needs `agenix -r`")
            if missing:
                print(f"  not readable by: {', '.join(missing)}")
            if extra:
                print(f"  still readable by {len(extra)} unlisted keys: {', '.join(extra)}")

    sys.exit(status)


if __name__ == "__main__":
    main()
