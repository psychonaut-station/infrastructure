# Tests modules/psychonaut/game-logs/archive.py, which moves the game's old raw logs to B2, against
# rclone's local backend. Argument: the script's path.
import contextlib
import fcntl
import gzip
import importlib.util
import io
import os
import shlex
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

# No __pycache__ next to the script
sys.dont_write_bytecode = True

ARCHIVE = sys.argv.pop(1)
DAY = 86400
OLD = time.time() - 200 * DAY
R = "2026/01/02/round-1"


def write(path: Path, text: str, when: float = OLD) -> Path:
    """A file made at when, so the directories under the logs it is in were last changed then too"""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    os.utime(path, (when, when))
    if "logs" in path.parts:
        for parent in path.parents:
            if parent.name == "logs":
                break
            os.utime(parent, (when, when))
    return path


class ArchiveTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.logs = self.tmp / "data" / "logs"
        self.logs.mkdir(parents=True)
        self.bucket = self.tmp / "bucket"
        self.staging = self.tmp / "staging"
        self.env = {**os.environ, "RCLONE_CONFIG": "", "HOME": str(self.tmp)}

    def run_archive(self, *extra: str, rclone: str = "rclone", logs: Path | None = None) -> subprocess.CompletedProcess[str]:
        args = [
            sys.executable, "-I", ARCHIVE, str(logs or self.logs), str(self.bucket),
            "--staging", str(self.staging), "--keep-days", "183", "--rclone", rclone, *extra,
        ]  # fmt: skip
        return subprocess.run(args, capture_output=True, text=True, env=self.env)

    def archive(self, *extra: str, rclone: str = "rclone") -> str:
        result = self.run_archive(*extra, rclone=rclone)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def archived(self, rel: str) -> str:
        with gzip.open(self.bucket / f"{rel}.gz", "rt") as f:
            return f.read()

    def fake_rclone(self, script: str) -> str:
        """An rclone that runs script first, then the real one unless script exits"""
        path = self.tmp / "fake-rclone"
        path.write_text(f"#!/bin/sh\n{script}\nexec rclone \"$@\"\n")
        path.chmod(0o755)
        return str(path)

    def test_moves_old_keeps_new(self) -> None:
        old = write(self.logs / "2026/01/02/round-1/game.log", "old round\n")
        new = write(self.logs / "2026/12/20/round-9/game.log", "new round\n", time.time() - DAY)
        self.archive()
        self.assertEqual(self.archived("2026/01/02/round-1/game.log"), "old round\n")
        self.assertFalse(old.exists())
        self.assertTrue(new.exists())
        self.assertFalse((self.bucket / "2026/12/20").exists())
        self.assertAlmostEqual((self.bucket / "2026/01/02/round-1/game.log.gz").stat().st_mtime, OLD, delta=1)

    def test_removes_only_emptied_dirs(self) -> None:
        write(self.logs / "2026/01/02/round-1/game.log", "x")
        write(self.logs / "2026/01/03/round-2/game.log", "x")
        write(self.logs / "2026/01/03/round-3/game.log", "new", time.time())
        (self.logs / "2026/01/04/round-4").mkdir(parents=True)
        self.archive()
        self.assertFalse((self.logs / "2026/01/02").exists())
        self.assertFalse((self.logs / "2026/01/03/round-2").exists())
        self.assertTrue((self.logs / "2026/01/03/round-3/game.log").exists())
        self.assertTrue((self.logs / "2026/01/04/round-4").is_dir())
        self.assertTrue(self.logs.is_dir())

    def test_skips_links(self) -> None:
        secret = write(self.tmp / "secret", "secret\n")
        outside = self.tmp / "outside"
        write(outside / "key", "key\n")
        (self.logs / "2026").mkdir()
        (self.logs / "2026/link.log").symlink_to(secret)
        os.utime(self.logs / "2026/link.log", (OLD, OLD), follow_symlinks=False)
        (self.logs / "2026/dir").symlink_to(outside)
        write(self.logs / R / "game.log", "x")
        (self.logs / R / "link.log").symlink_to(secret)
        (self.logs / R / "dir").symlink_to(outside)
        os.utime(self.logs / R, (OLD, OLD))
        (self.logs / "2026/01/03").symlink_to(outside)
        (self.logs / "2026/01/02/round-2").symlink_to(outside)
        out = self.archive()
        self.assertIn("Skipped 2026/link.log, a link", out)
        self.assertEqual([p.relative_to(self.bucket).as_posix() for p in self.bucket.rglob("*") if p.is_file()], [f"{R}/game.log.gz"])
        self.assertTrue(secret.exists())
        self.assertTrue((outside / "key").exists())
        self.assertTrue((self.logs / "2026/link.log").is_symlink())
        self.assertFalse((self.logs / R).exists())
        self.assertTrue((self.logs / "2026/01/02/round-2").is_symlink())

    def test_a_link_swapped_in_meanwhile(self) -> None:
        outside = self.tmp / "outside"
        write(outside / "a.log", "secret\n")
        write(outside / "b.log", "secret\n")
        write(self.logs / R / "a.log", "x")
        write(self.logs / "2026/01/02/round-2/sub/a.log", "x")
        write(self.logs / "2026/01/02/round-2/sub/b.log", "decoy\n")

        def swap(path: Path) -> None:
            path.rename(path.with_name(f"{path.name}-old"))
            path.symlink_to(outside)

        # In this process, so the links come between the scan and the walk, and between a
        # directory's walk and the open of its next file
        spec = importlib.util.spec_from_file_location("archive", ARCHIVE)
        assert spec and spec.loader
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        find, stage = module.find, module.stage

        def find_then_swap(logs: Path, cutoff: float) -> list[str]:
            rounds = find(logs, cutoff)
            swap(self.logs / R)
            return rounds

        def stage_then_swap(dirfd: int, name: str, target: Path) -> tuple[int, int]:
            if target.match("round-2/sub/a.log.gz"):
                swap(self.logs / "2026/01/02/round-2/sub")
            return stage(dirfd, name, target)

        argv = [ARCHIVE, str(self.logs), str(self.bucket), "--staging", str(self.staging), "--keep-days", "183"]
        with (
            mock.patch.object(module, "find", find_then_swap),
            mock.patch.object(module, "stage", stage_then_swap),
            mock.patch.object(sys, "argv", argv),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            self.assertEqual(module.main(), 0)

        archived = list(self.bucket.rglob("*.gz"))
        self.assertTrue(archived)
        for path in archived:
            with gzip.open(path, "rt") as f:
                self.assertNotEqual(f.read(), "secret\n", path)
        self.assertEqual(self.archived("2026/01/02/round-2/sub/b.log"), "decoy\n")
        self.assertTrue((outside / "a.log").exists())
        self.assertTrue((outside / "b.log").exists())

    def test_any_name(self) -> None:
        logs = os.fsencode(self.logs)
        os.symlink(b"/etc/hostname", logs + b"/\xff.log")
        os.symlink(b"/etc/hostname", self.logs / "a.log\nForged line")
        left = write(self.logs / "b.log\nForged line", "x")
        odd = write(Path(os.fsdecode(logs + b"/2026/01/02/round-\xfd/\xfe.log")), "odd\n")
        out = self.archive()
        self.assertIn("Skipped \\udcff.log, a link", out)
        self.assertIn("Skipped a.log\\nForged line, a link", out)
        self.assertIn("Left b.log\\nForged line, not in a round", out)
        self.assertNotIn("\nForged", out)
        self.assertTrue(left.exists())
        self.assertFalse(odd.exists())

    def test_refuses_a_link_in_the_path(self) -> None:
        write(self.logs / "a.log", "x")
        (self.tmp / "other").symlink_to(self.tmp / "data")
        result = self.run_archive(logs=self.tmp / "other" / "logs")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.logs / "a.log").exists())
        self.assertFalse(self.bucket.exists())

    def test_missing_logs(self) -> None:
        result = self.run_archive(logs=self.tmp / "none")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("nothing to archive", result.stdout)

    def test_failed_rclone_keeps_everything(self) -> None:
        log = write(self.logs / "2026/01/02/round-1/game.log", "x")
        result = self.run_archive(rclone=self.fake_rclone("exit 3"))
        self.assertEqual(result.returncode, 1)
        self.assertTrue(log.exists())
        self.archive()
        self.assertFalse(log.exists())
        self.assertEqual(self.archived("2026/01/02/round-1/game.log"), "x")

    def test_partial_upload_keeps_the_rest(self) -> None:
        a = write(self.logs / "2026/01/02/round-1/a.log", "a")
        b = write(self.logs / "2026/01/02/round-2/b.log", "b")
        (self.bucket / "2026/01/02/round-2/b.log.gz").mkdir(parents=True)
        result = self.run_archive()
        self.assertEqual(result.returncode, 1)
        self.assertTrue(a.exists())
        self.assertTrue(b.exists())
        (self.bucket / "2026/01/02/round-2/b.log.gz").rmdir()
        self.archive()
        self.assertFalse(a.exists())
        self.assertFalse(b.exists())

    def test_same_bytes_again(self) -> None:
        write(self.logs / R / "a.log", "a" * 1000)
        self.run_archive(rclone=self.fake_rclone(f"rclone copy {shlex.quote(str(self.staging))} {shlex.quote(str(self.bucket))}; exit 3"))
        first = (self.bucket / R / "a.log.gz").read_bytes()
        out = self.archive("--rclone-arg=-v")
        self.assertEqual((self.bucket / R / "a.log.gz").read_bytes(), first)
        self.assertNotIn("Copied", out)

    def test_keeps_what_rclone_left(self) -> None:
        log = write(self.logs / R / "a.log", "a")
        self.archive(rclone=self.fake_rclone("exit 0"))
        self.assertTrue(log.exists())

    def test_nothing_twice(self) -> None:
        write(self.logs / R / "a.log", "a")
        self.archive()
        self.assertIn("Nothing to archive", self.archive(rclone=self.fake_rclone("exit 3")))

    def test_a_round_not_wholly_staged_is_kept(self) -> None:
        a = write(self.logs / R / "a.log", "a")
        b = write(self.logs / R / "a.log.gz/b.log", "b")
        write(self.logs / "2026/01/02/round-2/c.log", "c")
        out = self.archive()
        self.assertIn(f"Kept {R}", out)
        self.assertTrue(a.exists())
        self.assertTrue(b.exists())
        self.assertEqual(self.archived("2026/01/02/round-2/c.log"), "c")

    def test_a_file_gone_meanwhile(self) -> None:
        a = write(self.logs / "2026/01/02/round-1/a.log", "a")
        b = write(self.logs / "2026/01/02/round-2/b.log", "b")
        out = self.archive(rclone=self.fake_rclone(f"rm {shlex.quote(str(a))}"))
        self.assertFalse(b.exists())
        self.assertIn("Removed 2 of 2", out)

    def test_a_round_goes_whole(self) -> None:
        late = write(self.logs / "2026/01/02/round-1/game.log", "x")
        write(self.logs / "2026/01/02/round-1/attack.log", "new", time.time() - DAY)
        write(self.logs / "2026/01/02/round-2/game.log", "x")
        write(self.logs / "2026/01/02/round-2/profiler/perf.json", "x")
        self.archive()
        self.assertTrue(late.exists())
        self.assertFalse((self.bucket / "2026/01/02/round-1").exists())
        self.assertEqual(self.archived("2026/01/02/round-2/profiler/perf.json"), "x")
        self.assertFalse((self.logs / "2026/01/02/round-2").exists())

    def test_leaves_what_is_not_a_round(self) -> None:
        others = {
            "config_error.log": "config_error.log",
            "2026/01/02/config_error.log": "2026/01/02/config_error.log",
            "2026/01/02/round-1": "2026/01/02/round-1",
            "2026/1/02/round-2/game.log": "2026/1",
            "x/01/02/round-3/game.log": "x",
            "2026/01/02/sub/round-4/game.log": "2026/01/02/sub",
            "old/2026/01/02/round-5/game.log": "old",
            "20260/01/02/round-6/game.log": "20260",
        }
        for rel in others:
            write(self.logs / rel, "x")
        out = self.archive()
        for rel, left in others.items():
            self.assertTrue((self.logs / rel).exists(), rel)
            self.assertIn(f"Left {left}, not in a round", out)
        self.assertIn("Nothing to archive", out)
        self.assertFalse(self.bucket.exists())

    def test_a_round_it_cannot_read_is_kept(self) -> None:
        log = write(self.logs / R / "game.log", "x")
        write(self.logs / R / "secret/a.log", "a")
        os.chmod(self.logs / R / "secret", 0)
        self.addCleanup(os.chmod, self.logs / R / "secret", 0o700)
        out = self.archive()
        self.assertIn(f"Kept {R}", out)
        self.assertTrue(log.exists())
        self.assertFalse(self.bucket.exists())

    def test_one_run_at_a_time(self) -> None:
        log = write(self.logs / R / "a.log", "a")
        with open(self.tmp / "staging.lock", "w") as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            args = [
                sys.executable, "-I", ARCHIVE, str(self.logs), str(self.bucket),
                "--staging", str(self.staging), "--keep-days", "183",
            ]  # fmt: skip
            run = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=self.env)
            time.sleep(1)
            self.assertIsNone(run.poll())
            self.assertTrue(log.exists())
            self.assertFalse(self.staging.exists())
        out, _ = run.communicate(timeout=60)
        self.assertEqual(run.returncode, 0, out)
        self.assertFalse(log.exists())

    def test_dry_run(self) -> None:
        log = write(self.logs / R / "a.log", "a")
        out = self.archive("--dry-run")
        self.assertIn(f"Would archive {R} (1 files)", out)
        self.assertTrue(log.exists())
        self.assertFalse(self.bucket.exists())
        self.assertFalse(self.staging.exists())


if __name__ == "__main__":
    unittest.main()
