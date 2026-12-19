"""Tests modules/cloudflare-dns/cloudflare-dns.py against a fake zone.

Usage: python3 -I cloudflare-dns.test.py <path to cloudflare-dns.py>
"""

# FakeZone's annotations name the builtin list after its own list method
from __future__ import annotations

import copy
import importlib.util
import sys
from typing import TypedDict

# No __pycache__ next to the script
sys.dont_write_bytecode = True

spec = importlib.util.spec_from_file_location("cloudflare_dns", sys.argv[1])
assert spec is not None and spec.loader is not None, f"can't load {sys.argv[1]}"
dns = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dns)


# The shapes of Cloudflare's API as the fake zone sees them. The script's own types can't be
# imported for the type checker, its file name isn't a module name.
class Declared(TypedDict):
    type: str
    content: str
    proxied: bool


class Body(Declared):
    name: str
    ttl: int
    comment: str


class Patch(TypedDict, total=False):
    type: str
    content: str
    proxied: bool
    ttl: int
    comment: str


class Record(TypedDict):
    id: str
    name: str
    type: str
    content: str
    proxied: bool
    ttl: int
    comment: str | None
    # Cloudflare's, never sent by the script; a PATCH keeps them
    tags: list[str]


OURS = "[psychonaut-infra-auto](psychonaut-mina)"
TUNNEL = "e031924e.cfargotunnel.com"


def record(
    id: str,
    name: str,
    type: str,
    content: str,
    proxied: bool = False,
    comment: str | None = None,
    tags: list[str] | None = None,
) -> Record:
    return {
        "id": id,
        "name": name,
        "type": type,
        "content": content,
        "proxied": proxied,
        "ttl": 1,
        "comment": comment,
        "tags": tags or [],
    }


class FakeZone:
    """Cloudflare's records API over a list, its filters case-insensitive like the real one's."""

    def __init__(self, records: list[Record]) -> None:
        self.records = records
        self.next_id = 100
        self.patches: list[Patch] = []

    def list(self, params: dict[str, str]) -> list[Record]:
        def keep(record: Record) -> bool:
            name = params.get("name.exact")
            comment = params.get("comment.exact")
            return (name is None or record["name"] == name.lower()) and (
                comment is None or (record["comment"] or "").lower() == comment.lower()
            )

        return [copy.deepcopy(r) for r in self.records if keep(r)]

    def refuse_cname_conflict(self, name: str, type: str, record_id: str | None = None) -> None:
        """Cloudflare refuses a CNAME next to an A, AAAA or CNAME (MX and TXT may stay at the
        apex, which it flattens)"""
        same = [
            r
            for r in self.records
            if r["name"] == name and r["type"] in ("A", "AAAA", "CNAME") and r["id"] != record_id
        ]
        assert not (same and "CNAME" in [type] + [r["type"] for r in same]), f"{name} {type} next to {same}"

    def create(self, body: Body) -> None:
        self.refuse_cname_conflict(body["name"], body["type"])
        self.records.append({**body, "id": str(self.next_id), "tags": []})
        self.next_id += 1

    def update(self, record_id: str, patch: Patch) -> None:
        (record,) = [r for r in self.records if r["id"] == record_id]
        self.refuse_cname_conflict(record["name"], patch.get("type", record["type"]), record_id)
        self.patches.append(patch)
        if "type" in patch:
            record["type"] = patch["type"]
        if "content" in patch:
            record["content"] = patch["content"]
        if "proxied" in patch:
            record["proxied"] = patch["proxied"]
        if "ttl" in patch:
            record["ttl"] = patch["ttl"]
        if "comment" in patch:
            record["comment"] = patch["comment"]

    def delete(self, record_id: str) -> None:
        self.records = [r for r in self.records if r["id"] != record_id]

    def get(self, name: str) -> list[Record]:
        return sorted((r for r in self.records if r["name"] == name), key=lambda r: r["type"])


TUNNELED: Declared = {"type": "CNAME", "content": TUNNEL, "proxied": True}

declared: dict[str, Declared] = {
    "testing.ss13.tr": TUNNELED,
    "api-testing.ss13.tr": TUNNELED,
    "play.testing.ss13.tr": {"type": "A", "content": "5.10.223.246", "proxied": False},
}

failures: list[str] = []


def check(what: str, got: object, want: object) -> None:
    if got != want:
        failures.append(f"{what}: got {got!r}, want {want!r}")


def run(zone: FakeZone, records: dict[str, Declared] = declared, dry_run: bool = False) -> tuple[int, list[str]]:
    logged: list[str] = []
    changes: int = dns.reconcile(zone, records, OURS, dry_run=dry_run, log=logged.append)
    return changes, logged


# An empty zone gets every record, marked; a second run changes nothing
zone = FakeZone([])
check("empty: changes", run(zone)[0], 3)
check(
    "empty: play",
    [(r["type"], r["content"], r["proxied"], r["comment"]) for r in zone.get("play.testing.ss13.tr")],
    [("A", "5.10.223.246", False, OURS)],
)
check("empty: second run", run(zone), (0, list[str]()))

# What `cloudflared tunnel route dns` made (no comment) is marked, another tunnel's updated, in place
zone = FakeZone(
    [
        record("1", "testing.ss13.tr", "CNAME", "old.cfargotunnel.com", proxied=True),
        record("2", "api-testing.ss13.tr", "CNAME", TUNNEL, proxied=True),
    ]
)
run(zone)
check(
    "adopted",
    [(r["id"], r["content"], r["comment"]) for r in zone.get("testing.ss13.tr") + zone.get("api-testing.ss13.tr")],
    [("1", TUNNEL, OURS), ("2", TUNNEL, OURS)],
)

# The old server's A becomes the CNAME in place, its AAAA goes first; MX and TXT at the name stay
zone = FakeZone(
    [
        record("1", "testing.ss13.tr", "A", "1.2.3.4", proxied=True),
        record("2", "testing.ss13.tr", "AAAA", "::1", proxied=True),
        record("3", "testing.ss13.tr", "MX", "mail.example.com"),
        record("4", "testing.ss13.tr", "TXT", '"v=spf1 -all"'),
    ]
)
run(zone)
check(
    "replaced",
    [(r["id"], r["type"], r["content"]) for r in zone.get("testing.ss13.tr")],
    [("1", "CNAME", TUNNEL), ("3", "MX", "mail.example.com"), ("4", "TXT", '"v=spf1 -all"')],
)

# Only what differs is sent, the rest of the record (its tags) stays
zone = FakeZone([record("1", "testing.ss13.tr", "CNAME", TUNNEL, proxied=True, tags=["web"])])
run(zone, {"testing.ss13.tr": TUNNELED})
check("patch: sent", zone.patches, [{"comment": OURS}])
check("patch: tags", zone.get("testing.ss13.tr")[0]["tags"], ["web"])

# An address in another form and a name with a trailing dot count as equal, Cloudflare stores both normalized
zone = FakeZone(
    [
        record("1", "v6.ss13.tr", "AAAA", "2a01:4f8::1", comment=OURS),
        record("2", "testing.ss13.tr", "CNAME", TUNNEL, proxied=True, comment=OURS),
    ]
)
check(
    "canonical",
    run(
        zone,
        {
            "v6.ss13.tr": {"type": "AAAA", "content": "2a01:04f8:0::1", "proxied": False},
            "testing.ss13.tr": {"type": "CNAME", "content": TUNNEL.upper() + ".", "proxied": True},
        },
    ),
    (0, list[str]()),
)

# A second A at a declared name goes, the matching one stays
zone = FakeZone(
    [
        record("1", "play.testing.ss13.tr", "A", "9.9.9.9", comment=OURS),
        record("2", "play.testing.ss13.tr", "A", "5.10.223.246", comment=OURS),
    ]
)
run(zone)
check("duplicate", [r["id"] for r in zone.get("play.testing.ss13.tr")], ["2"])

# Ours, no longer declared, is deleted; another host's and unmarked ones stay
zone = FakeZone(
    [
        record("1", "old-testing.ss13.tr", "CNAME", TUNNEL, comment=OURS),
        record("2", "ss13.tr", "CNAME", "celeste.cfargotunnel.com", comment="[psychonaut-infra-auto](psychonaut-celeste)"),
        record("3", "status.ss13.tr", "CNAME", "status.example.com"),
    ]
)
run(zone)
check("removed", sorted(r["id"] for r in zone.records if int(r["id"]) < 100), ["2", "3"])

# Names are compared in lower case, as Cloudflare returns them
zone = FakeZone([])
run(zone, {"Testing.SS13.tr": TUNNELED})
check("case", run(zone, {"Testing.SS13.tr": TUNNELED})[0], 0)

# --dry-run reads, says what it would do and changes nothing
zone = FakeZone(
    [
        record("1", "testing.ss13.tr", "A", "1.2.3.4"),
        record("2", "old-testing.ss13.tr", "CNAME", TUNNEL, comment=OURS),
    ]
)
before = copy.deepcopy(zone.records)
changes, logged = run(zone, dry_run=True)
check("dry run: zone", zone.records, before)
check("dry run: changes", changes, 4)
check("dry run: log", all(line.startswith("would ") for line in logged), True)

if failures:
    sys.exit("\n".join(failures))

print("cloudflare-dns: all passed")
