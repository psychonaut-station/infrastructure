#!/usr/bin/env python3
"""Moves a TGS instance's raw game logs older than --keep-days to an rclone remote, each file
gzipped, and deletes them from the instance. A round (<year>/<month>/<day>/round-<id>) goes whole
once its directory is that old, so it is never half here and half there. That is its mtime, which
a file made in it changes and a write to one doesn't, so its last new file, and a round ends within
hours. Anything else is left where it is, and logged.

The files are gzipped into staging, which is root's, and rclone moves them from there. The
originals are deleted only if rclone succeeded, so a failed run deletes nothing and the next one
starts over, rclone skipping what the bucket already has by size and time.

Runs as root, and the logs are TGS's user's, who could put links there. A link in the logs' path
fails the run. A round is walked and its files opened through descriptors, so no link in it is
followed, also one swapped in meanwhile. Against one swapped in above a round, the unit is the
defence, since its root holds nothing of the host's but TGS's home.
"""

import argparse
import contextlib
import fcntl
import gzip
import os
import re
import shutil
import stat
import subprocess
import sys
import time
from collections.abc import Iterator
from pathlib import Path


def log(message: str) -> None:
    # A file name may hold any byte but / and NUL. Escaped, since a UTF-8 stdout refuses one that
    # isn't UTF-8, and a newline would forge a line.
    print("".join(c if c.isprintable() else repr(c)[1:-1] for c in message), flush=True)


# The game's layout, year, month, day and round. The id is the round's number, or its start time
# without the database.
LAYOUT = [re.compile(r"[0-9]{4}"), re.compile(r"[0-9]{2}"), re.compile(r"[0-9]{2}"), re.compile(r"round-.+")]


def raise_error(e: OSError) -> None:
    raise e


def find(logs: Path, cutoff: float) -> list[str]:
    """Each round whose directory last changed before cutoff, by path under the logs"""
    level = [""]
    for pattern in LAYOUT:
        below: list[str] = []
        for parent in level:
            with os.scandir(logs / parent) as entries:
                for entry in entries:
                    rel = f"{parent}{entry.name}"
                    if entry.is_dir(follow_symlinks=False) and pattern.fullmatch(entry.name):
                        below.append(f"{rel}/")
                    elif entry.is_symlink():
                        log(f"Skipped {rel}, a link")
                    else:
                        log(f"Left {rel}, not in a round")
        level = below

    rounds = [rel.removesuffix("/") for rel in level]
    return sorted(group for group in rounds if (logs / group).lstat().st_mtime < cutoff)


def files(logs: Path, group: str) -> Iterator[tuple[str, int, str]]:
    """A round's regular files, each by its path under the logs, its directory's descriptor and its
    name. fwalk enters no link, also one swapped in meanwhile, and raises on a directory it can't
    read, which rmtree would otherwise delete unread."""
    for dirpath, _, names, dirfd in os.fwalk(logs / group, onerror=raise_error):
        for name in sorted(names):
            rel = Path(dirpath, name).relative_to(logs).as_posix()
            mode = os.stat(name, dir_fd=dirfd, follow_symlinks=False).st_mode
            if stat.S_ISREG(mode):
                yield rel, dirfd, name
            elif stat.S_ISLNK(mode):
                log(f"Skipped {rel}, a link")


def stage(dirfd: int, name: str, target: Path) -> tuple[int, int]:
    """Gzips a file in a directory into target, returns its size and its gzipped size"""
    try:
        # NOFOLLOW, so a link put there since isn't read. NONBLOCK, so a FIFO doesn't hang the open.
        with open(os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=dirfd), "rb") as src:
            st = os.fstat(src.fileno())
            if not stat.S_ISREG(st.st_mode):
                raise OSError("not a file")
            target.parent.mkdir(parents=True, exist_ok=True)
            # No name and the file's own time in the header, so the same file always gives the
            # same bytes, which rclone then doesn't send again
            with open(target, "wb") as raw, gzip.GzipFile(filename="", mode="wb", fileobj=raw, compresslevel=9, mtime=int(st.st_mtime)) as out:
                shutil.copyfileobj(src, out)
        os.utime(target, ns=(st.st_mtime_ns, st.st_mtime_ns))
        return st.st_size, target.stat().st_size
    except OSError:
        # Never upload half a file
        with contextlib.suppress(OSError):
            target.unlink()
        raise


def remove(logs: Path, group: str) -> None:
    """Deletes an archived round, then the day, month and year it left empty"""
    path = logs / group
    # Doesn't follow links, and refuses the round if it became one
    shutil.rmtree(path)
    for parent in path.parents:
        if parent == logs:
            break
        try:
            parent.rmdir()
        except OSError:
            break


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", type=Path, help="the instance's data/logs, an absolute path")
    parser.add_argument("remote", help="where its files go, an rclone remote and path")
    parser.add_argument("--staging", type=Path, required=True, help="a directory of root's for the gzipped files, emptied first")
    parser.add_argument("--keep-days", type=float, required=True)
    parser.add_argument("--rclone", default="rclone")
    parser.add_argument("--rclone-arg", action="append", default=[], help="passed on to rclone move")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    logs: Path = args.logs
    staging: Path = args.staging
    cutoff: float = time.time() - args.keep_days * 86400

    if os.path.realpath(logs) != str(logs):
        log(f"Refused {logs}, a link in its path")
        return 1

    if not logs.is_dir():
        log(f"No {logs}, nothing to archive")
        return 0

    if args.dry_run:
        total = 0
        for group in find(logs, cutoff):
            try:
                count = sum(1 for _ in files(logs, group))
            except OSError as e:
                log(f"Kept {group}, {e}")
                continue
            log(f"Would archive {group} ({count} files)")
            total += count
        log(f"Would archive {total} files")
        return 0

    staging.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock = os.open(staging.with_name(f"{staging.name}.lock"), os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    fcntl.flock(lock, fcntl.LOCK_EX)

    try:
        shutil.rmtree(staging, ignore_errors=True)
        staging.mkdir(mode=0o700)

        staged: dict[str, list[str]] = {}
        size = gzipped = 0

        for group in find(logs, cutoff):
            rels: list[str] = []
            raw = gz = 0
            try:
                for rel, dirfd, name in files(logs, group):
                    file_raw, file_gz = stage(dirfd, name, staging / f"{rel}.gz")
                    raw += file_raw
                    gz += file_gz
                    rels.append(rel)
            except OSError as e:
                # Gone meanwhile, a directory it can't read, or its path taken in staging (a and
                # a.gz/ side by side). None of it goes.
                log(f"Kept {group}, {e}")
                shutil.rmtree(staging / group, ignore_errors=True)
                continue
            staged[group] = rels
            size += raw
            gzipped += gz

        if not staged:
            log("Nothing to archive")
            return 0

        log(f"Uploading {sum(len(rels) for rels in staged.values())} files, {size} bytes, {gzipped} gzipped")

        try:
            subprocess.run(
                [args.rclone, "move", str(staging), args.remote, "--delete-empty-src-dirs", "--stats-one-line", "--stats-log-level", "NOTICE", *args.rclone_arg],
                check=True,
            )
        except subprocess.CalledProcessError as e:
            log(f"rclone failed ({e.returncode}), nothing removed")
            return 1

        removed = 0

        for group, rels in staged.items():
            # Still in staging, rclone didn't move it
            if any((staging / f"{rel}.gz").exists() for rel in rels):
                continue
            try:
                remove(logs, group)
            except OSError as e:
                log(f"Didn't remove {group}, {e.strerror or e}")
                continue
            removed += 1

        log(f"Removed {removed} of {len(staged)} archived rounds from the instance")

        return 0
    finally:
        shutil.rmtree(staging, ignore_errors=True)
        os.close(lock)


if __name__ == "__main__":
    sys.exit(main())
