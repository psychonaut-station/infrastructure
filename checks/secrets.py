# Every .age file under the current directory (secrets/) has a rule in agenix-rules.nix, every rule
# has its file, every recipient is post-quantum (age1pq1, keys.nix) and each file is encrypted to as
# many post-quantum recipients as its rule lists, so a key added or removed without `agenix -r` is
# caught. The recipients are read from the plaintext header, where a post-quantum stanza
# (mlkem768x25519) doesn't name its key, so a key replaced by another keeps the count and passes.
# Argument: a JSON file of {"<host>/<name>.age": [public keys]}.
import json
import os
import sys

STANZA = "mlkem768x25519"


def stanzas(path: str) -> list[str]:
    with open(path, "rb") as f:
        lines = f.read(1 << 16).split(b"\n")
    if lines[0] != b"age-encryption.org/v1":
        raise ValueError("not a binary age file")
    found: list[str] = []
    for line in lines[1:]:
        if line.startswith(b"---"):
            return found
        if line.startswith(b"-> "):
            kind = line[3:].decode("ascii", "replace").split(" ")[0]
            if not kind.endswith("-grease"):
                found.append(kind)
    raise ValueError("header has no end")


def label(key: str) -> str:
    parts = key.split()
    return parts[2] if len(parts) > 2 else f"{parts[0][:12]}...{parts[-1][-8:]}"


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
        classic = [label(k) for k in keys if not k.startswith("age1pq1")]
        if classic:
            print(f"secrets/{path}: not post-quantum recipients: {', '.join(classic)}")
            status = 1
        if path not in files:
            continue
        try:
            have = stanzas(path)
        except ValueError as e:
            print(f"secrets/{path}: {e}")
            status = 1
            continue
        other = sorted({kind for kind in have if kind != STANZA})
        if other:
            print(f"secrets/{path} is readable by classic keys ({', '.join(other)}), needs `agenix -r`")
            status = 1
        elif len(have) != len(keys):
            print(f"secrets/{path} needs `agenix -r`: encrypted to {len(have)} keys, its rule lists {len(keys)}")
            status = 1

    sys.exit(status)


if __name__ == "__main__":
    main()
