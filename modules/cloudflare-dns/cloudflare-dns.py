"""Keeps this host's DNS records in Cloudflare as declared (modules/cloudflare-dns).

Usage: cloudflare-dns.py <settings.json> <token file> [--dry-run]

For each declared name, its A, AAAA and CNAME records become the declared one. One of them, of
the same type if there is one, is changed in place (only the fields that differ, so the rest of
it stays), the others are deleted. Records marked with this host's comment
whose name is no longer declared are deleted. Every other record is left alone.
--dry-run prints what would change and changes nothing.
"""

import ipaddress
import json
import sys
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable
from typing import NotRequired, Protocol, TypedDict, cast

API = "https://api.cloudflare.com/client/v4"
ADDRESS_TYPES = ("A", "AAAA", "CNAME")


class Declared(TypedDict):
    """A record as the modules declare it (psychonaut.dns.records)"""

    type: str
    content: str
    proxied: bool


class Body(Declared):
    """A record as it is sent to Cloudflare"""

    name: str
    ttl: int
    comment: str


class Patch(TypedDict, total=False):
    """The fields of a record to change"""

    type: str
    content: str
    proxied: bool
    ttl: int
    comment: str


class Record(TypedDict):
    """A record as Cloudflare returns it, the fields used here"""

    id: str
    name: str
    type: str
    content: str
    proxied: bool
    ttl: int
    comment: NotRequired[str | None]


class Settings(TypedDict):
    """What default.nix writes"""

    zone: str
    comment: str
    records: dict[str, Declared]


class Reply(TypedDict):
    success: bool
    errors: list[object]


class ResultInfo(TypedDict):
    total_pages: int


class ListReply(Reply):
    result: list[Record]
    result_info: ResultInfo


class Api(Protocol):
    def list(self, params: dict[str, str]) -> list[Record]: ...
    def create(self, body: Body) -> None: ...
    def update(self, record_id: str, patch: Patch) -> None: ...
    def delete(self, record_id: str) -> None: ...


class Cloudflare:
    """The zone's DNS records through Cloudflare's API, with a token that has DNS edit on it."""

    def __init__(self, token: str, zone: str) -> None:
        self.token = token
        self.base = f"{API}/zones/{zone}/dns_records"

    def call(
        self,
        method: str,
        path: str = "",
        params: dict[str, str | int] | None = None,
        body: Body | Patch | None = None,
    ) -> Reply:
        url = self.base + path
        if params:
            url += "?" + urllib.parse.urlencode(params)
        request = urllib.request.Request(
            url,
            method=method,
            data=None if body is None else json.dumps(body).encode(),
            headers={
                "Authorization": f"Bearer {self.token}",
                "Content-Type": "application/json",
            },
        )
        # Every reply of Cloudflare's API, an error's too, has success and errors
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                reply: Reply = json.load(response)
        except urllib.error.HTTPError as error:
            try:
                reply = json.load(error)
            except ValueError:
                sys.exit(f"{method} {url}: HTTP {error.code}")
        if not reply["success"]:
            sys.exit(f"{method} {url}: {reply['errors']}")
        return reply

    def list(self, params: dict[str, str]) -> list[Record]:
        records: list[Record] = []
        page = 1
        while True:
            # A list's reply also has the records and the page count
            reply = cast(ListReply, self.call("GET", params={**params, "page": page, "per_page": 100}))
            records += reply["result"]
            if page >= reply["result_info"]["total_pages"]:
                return records
            page += 1

    def create(self, body: Body) -> None:
        self.call("POST", body=body)

    def update(self, record_id: str, patch: Patch) -> None:
        self.call("PATCH", f"/{record_id}", body=patch)

    def delete(self, record_id: str) -> None:
        self.call("DELETE", f"/{record_id}")


def same_content(type: str, a: str, b: str) -> bool:
    """Compares as Cloudflare stores them, so addresses in their canonical form and names without
    a trailing dot, in lower case"""
    if type in ("A", "AAAA"):
        try:
            return ipaddress.ip_address(a) == ipaddress.ip_address(b)
        except ValueError:
            pass
    return a.rstrip(".").lower() == b.rstrip(".").lower()


def differences(record: Record, body: Body) -> Patch:
    """What to change for the record to be `body`"""
    patch: Patch = {}
    if record["type"] != body["type"]:
        patch["type"] = body["type"]
    if "type" in patch or not same_content(body["type"], record["content"], body["content"]):
        patch["content"] = body["content"]
    if record["proxied"] != body["proxied"]:
        patch["proxied"] = body["proxied"]
    if record["ttl"] != body["ttl"]:
        patch["ttl"] = body["ttl"]
    if record.get("comment") != body["comment"]:
        patch["comment"] = body["comment"]
    return patch


def matches(record: Record, body: Body) -> bool:
    return not differences(record, body)


def describe(record: Record | Body) -> str:
    proxied = ", proxied" if record["proxied"] else ""
    return f"{record['name']} {record['type']} {record['content']}{proxied}"


def reconcile(
    api: Api,
    records: dict[str, Declared],
    comment: str,
    dry_run: bool = False,
    log: Callable[[str], None] = print,
) -> int:
    """Makes the zone hold `records` (by name), returns the number of changes."""
    changes = 0

    def change(action: str, record: Record | Body, apply: Callable[[], None]) -> None:
        nonlocal changes
        changes += 1
        log(f"{'would ' if dry_run else ''}{action} {describe(record)}")
        if not dry_run:
            apply()

    desired = {name.lower(): record for name, record in records.items()}
    for name, want in sorted(desired.items()):
        # ttl 1 is automatic, the only one a proxied record takes
        body: Body = {**want, "name": name, "ttl": 1, "comment": comment}
        present = [r for r in api.list({"name.exact": name}) if r["type"] in ADDRESS_TYPES]
        # Changes one that already matches, else one of the same type, else any. Changing one (an
        # A into the CNAME) leaves the name an address if the change fails.
        same_type = [r for r in present if r["type"] == want["type"]]
        keep = next((r for r in same_type if matches(r, body)), None)
        if keep is None:
            keep = next(iter(same_type + present), None)
        # The others first, since a CNAME can't share its name with an A, AAAA or CNAME
        for record in present:
            if record is not keep:
                change("delete", record, lambda r=record: api.delete(r["id"]))
        if keep is None:
            change("create", body, lambda: api.create(body))
        elif patch := differences(keep, body):
            record_id: str = keep["id"]
            action = f"update ({', '.join(patch)}) {describe(keep)} to"
            change(action, body, lambda: api.update(record_id, patch))

    # Ours from an earlier run, whose name is no longer declared
    for record in api.list({"comment.exact": comment}):
        if record.get("comment") == comment and record["name"] not in desired:
            change("delete", record, lambda r=record: api.delete(r["id"]))

    return changes


def main() -> None:
    args = [arg for arg in sys.argv[1:] if arg != "--dry-run"]
    if len(args) != 2:
        sys.exit(__doc__)
    with open(args[0]) as file:
        settings: Settings = json.load(file)
    with open(args[1]) as file:
        token = file.read().strip()
    api = Cloudflare(token, settings["zone"])
    dry_run = "--dry-run" in sys.argv
    changes = reconcile(api, settings["records"], settings["comment"], dry_run)
    if changes == 0:
        print("Nothing to change")


if __name__ == "__main__":
    main()
