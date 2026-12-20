# Tests modules/psychonaut/game-logs/log-parser.py, which makes the public round logs.
# Argument: the parser's path.
import gzip
import json
import os
import subprocess
import sys
import tempfile
import unittest
from collections.abc import Mapping, Sequence
from pathlib import Path

PARSER = sys.argv.pop(1)


Entry = str | Mapping[str, object]


def write_log(path: Path, entries: Sequence[Entry]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = [e if isinstance(e, str) else json.dumps(e) for e in entries]
    path.write_text("\n".join(lines) + "\n")


def end_round(round_dir: Path) -> None:
    (round_dir / "round_end_data.json").write_text('{"ended": true}')


def last_wrote(round_dir: Path, minute: int) -> None:
    """Sets when the round last wrote, minutes after a time in the past; files written one after
    another here can get the same mtime."""
    when = 1_700_000_000 + minute * 60
    for path in [*round_dir.iterdir(), round_dir]:
        os.utime(path, (when, when))


class LogParserTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.src = Path(tmp.name) / "logs"
        self.dst = Path(tmp.name) / "public"
        self.src.mkdir()

    def parse(self) -> None:
        result = subprocess.run([sys.executable, "-I", PARSER, self.src, self.dst], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def round(self, day: str, name: int | str) -> Path:
        return self.src / day / f"round-{name}"

    def parsed(self, day: str, name: int | str) -> Path:
        return self.dst / day / f"round-{name}"

    def read(self, path: Path) -> str:
        with gzip.open(path, "rt") as f:
            return f.read()

    def test_filters(self) -> None:
        r = self.round("2026/11/30", 1)
        write_log(r / "game.log.json", [
            {"ts": "t1", "cat": "game-say", "msg": "hello"},
            {"ts": "t2", "cat": "game-access", "msg": "Login: ckey from 10.1.2.3-1234567890 || BYOND v516"},
            {"ts": "t3", "cat": "game-say", "msg": "a secret 10.9.9.9", "secret": True},
            {"ts": "t4", "cat": "game-compat", "msg": "ADMINPRIVATE: a note 10.8.8.8"},
            {"ts": "t5", "cat": "game-compat", "msg": "compat line"},
            {"ts": "t6", "cat": "game-debug", "msg": "debug from 10.7.7.7"},
            {"ts": "t7", "cat": "game-say", "msg": ""},
            {"ts": "t8", "cat": "admin", "msg": "Admin banned ckey (10.6.6.6)"},
            {"ts": 9, "cat": "game-say", "msg": 42},
            "not json",
        ])
        write_log(r / "attack.log.json", [{"ts": "t", "cat": "attack", "msg": "x", "secret": True}])
        write_log(r / "cloning.log.json", [{"ts": "t", "cat": "game", "msg": "cloned"}])
        (r / "world_runtime.log").write_text("runtime")
        (r / "round_end_data.html").write_text("<p>end</p>")
        end_round(r)

        self.parse()
        out = self.parsed("2026/11/30", 1)
        self.assertEqual(self.read(out / "game.log.gz").splitlines(), [
            "[t1] GAME-SAY: hello",
            "[t2] GAME-ACCESS: Login: ckey from <SECRET-IP> || BYOND v516",
            "[t5] GAME-COMPAT: compat line",
            "<FILTERED CATEGORY GAME-DEBUG>",
            "[t8] ADMIN: Admin banned ckey (<SECRET-IP>)",
            "[9] GAME-SAY: 42",
        ])
        self.assertEqual(self.read(out / "round_end_data.html.gz"), "<p>end</p>")
        self.assertEqual(self.read(out / "round_end_data.json.gz"), '{"ended": true}')
        self.assertEqual(sorted(p.name for p in out.iterdir()), ["game.log.gz", "round_end_data.html.gz", "round_end_data.json.gz"])

    def test_newest_round_waits_for_its_end(self) -> None:
        crashed = self.round("2026/11/30", 500)
        ended = self.round("2026/12/01", 99)
        ongoing = self.round("2026/12/01", 100)
        for minute, r in enumerate((crashed, ended, ongoing)):
            write_log(r / "game.log.json", [{"ts": "t", "cat": "game", "msg": r.name}])
            if r == ended:
                end_round(r)
            last_wrote(r, minute)

        self.parse()
        self.assertTrue(self.parsed("2026/11/30", 500).exists(), "a crashed round is parsed once a newer one exists")
        self.assertTrue(self.parsed("2026/12/01", 99).exists())
        self.assertFalse(self.parsed("2026/12/01", 100).exists(), "the ongoing round must wait")

        end_round(ongoing)
        self.parse()
        self.assertTrue(self.parsed("2026/12/01", 100).exists())

    def test_rounds_without_database(self) -> None:
        # Without a database rounds are named by time
        early = self.round("2026/12/01", "08.00.00")
        late = self.round("2026/12/01", "21.30.00")
        for minute, r in enumerate((early, late)):
            write_log(r / "game.log.json", [{"ts": "t", "cat": "game", "msg": r.name}])
            last_wrote(r, minute)

        self.parse()
        self.assertTrue(self.parsed("2026/12/01", "08.00.00").exists())
        self.assertFalse(self.parsed("2026/12/01", "21.30.00").exists())

    def test_rounds_with_and_without_database(self) -> None:
        # A round started without the database, then one with it: by name the first would be the
        # newest, and the ongoing one would be parsed half written
        ended = self.round("2026/12/01", "10.00.00")
        ongoing = self.round("2026/12/01", 500)
        for minute, r in enumerate((ended, ongoing)):
            write_log(r / "game.log.json", [{"ts": "t", "cat": "game", "msg": r.name}])
            if r == ended:
                end_round(r)
            last_wrote(r, minute)

        self.parse()
        self.assertTrue(self.parsed("2026/12/01", "10.00.00").exists())
        self.assertFalse(self.parsed("2026/12/01", 500).exists(), "the ongoing round must wait")

    def test_same_last_write_orders_ids_as_numbers(self) -> None:
        for name in (99, 100):
            r = self.round("2026/12/01", name)
            write_log(r / "game.log.json", [{"ts": "t", "cat": "game", "msg": r.name}])
            last_wrote(r, 0)

        self.parse()
        self.assertTrue(self.parsed("2026/12/01", 99).exists())
        self.assertFalse(self.parsed("2026/12/01", 100).exists())

    def test_parsed_round_is_not_parsed_again(self) -> None:
        r = self.round("2026/12/01", 1)
        write_log(r / "game.log.json", [{"ts": "t", "cat": "game", "msg": "first"}])
        end_round(r)
        self.parse()

        write_log(r / "game.log.json", [{"ts": "t", "cat": "game", "msg": "changed"}])
        self.parse()
        self.assertEqual(self.read(self.parsed("2026/12/01", 1) / "game.log.gz"), "[t] GAME: first")

    def test_no_rounds(self) -> None:
        self.parse()


if __name__ == "__main__":
    unittest.main()
