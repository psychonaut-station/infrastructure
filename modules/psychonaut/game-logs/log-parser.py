#!/usr/bin/env python3

import argparse
import gzip
import json
import re
import time
from pathlib import Path
from typing import Any, Dict, Optional


# Pre-compile regex patterns for better performance
IP_PATTERN: re.Pattern[str] = re.compile(r'(\d+\s+)?(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})(\s*-\s*\d+)?')
LOG_FILE_PATTERN: re.Pattern[str] = re.compile(r'^(admin|attack|game|shuttle)\.log\.json$')
PLAIN_FILE_PATTERN: re.Pattern[str] = re.compile(r'^round_end_data\.(html|json)$')

# Use set for O(1) lookup instead of list
ALLOWED_CATEGORIES: frozenset[str] = frozenset([
    'ADMIN', 'ADMIN-DSAY', 'ATTACK', 'GAME', 'GAME-VOTE', 'GAME-EMOTE',
    'GAME-RADIO-EMOTE', 'GAME-TRAITOR', 'GAME-SAY', 'GAME-WHISPER',
    'GAME-OOC', 'GAME-LOOC', 'GAME-PRAYER', 'SHUTTLE'
])


def process_log_file(input_path: Path, output_path: Path) -> None:
    """Process a JSON log file and write compressed output."""
    # Stream directly to gzip for better memory efficiency
    with gzip.open(output_path, 'wt', encoding='utf-8', errors='replace') as gz_out:
        has_content: bool = False

        with open(input_path, 'r', encoding='utf-8', errors='replace') as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue

                try:
                    log: Dict[str, Any] = json.loads(line)
                except json.JSONDecodeError:
                    continue

                # Early exit conditions
                if log.get('secret') or not log.get('msg'):
                    continue

                ts: str = str(log.get('ts', ''))
                cat: str = str(log.get('cat', 'unknown')).upper()
                msg: str = str(log.get('msg', ''))

                # just in case
                msg = IP_PATTERN.sub('<SECRET-IP>', msg)

                output_line: Optional[str] = None

                if cat == 'GAME-ACCESS':
                    output_line = f'[{ts}] {cat}: {msg}'
                elif cat == 'GAME-COMPAT':
                    if not msg.startswith('ADMINPRIVATE'):
                        output_line = f'[{ts}] {cat}: {msg}'
                elif cat in ALLOWED_CATEGORIES:
                    output_line = f'[{ts}] {cat}: {msg}'
                else:
                    output_line = f'<FILTERED CATEGORY {cat}>'

                if output_line:
                    if has_content:
                        gz_out.write('\n')
                    gz_out.write(output_line)
                    has_content = True

        # Remove the file if it's empty
        if not has_content:
            output_path.unlink(missing_ok=True)

def compress_content(content: str | bytes, output_path: Path) -> None:
    """Compress content to GZip file. Accepts both text and binary data."""
    if isinstance(content, str):
        content = content.encode('utf-8')
    with gzip.open(output_path, 'wb') as f:
        f.write(content)


def day_key(day_dir: Path) -> tuple[str, str, str]:
    """Orders days as <year>/<month>/<day>."""
    return (day_dir.parent.parent.name, day_dir.parent.name, day_dir.name)


def round_key(round_dir: Path) -> tuple[float, tuple[int, int, str]]:
    """Orders one day's rounds by their last write, the ongoing round's is the latest. Not
    by name: round-<id> and round-<HH.MM.SS> (started without a database) can share a day.
    On a tie by name, IDs as numbers."""
    last_write: float = max(path.stat().st_mtime for path in [round_dir, *round_dir.iterdir()])
    name: str = round_dir.name.removeprefix('round-')
    order: tuple[int, int, str] = (0, int(name), '') if name.isdigit() else (1, 0, name)
    return (last_write, order)


def main() -> None:
    parser = argparse.ArgumentParser(description='Parse and compress log files')
    parser.add_argument('src', help='Source directory')
    parser.add_argument('dst', help='Destination directory')

    args: argparse.Namespace = parser.parse_args()

    src: Path = Path(args.src)
    dst: Path = Path(args.dst)

    rounds: int = 0
    log_files: list[Path] = []
    start_time: float = time.time()

    # Walk through year/month/day/round directory structure
    round_dirs: list[Path] = [
        round_dir
        for year_dir in src.iterdir() if year_dir.is_dir()
        for month_dir in year_dir.iterdir() if month_dir.is_dir()
        for day_dir in month_dir.iterdir() if day_dir.is_dir()
        for round_dir in day_dir.iterdir() if round_dir.is_dir()
    ]
    # The next round may already have started (WorldReboot doesn't wait for it), and a
    # parsed round is never parsed again. So the newest round only once it has ended;
    # one that never ended (a crash) once a newer one exists.
    latest_day: Optional[Path] = max((round_dir.parent for round_dir in round_dirs), key=day_key, default=None)
    newest: Optional[Path] = max((round_dir for round_dir in round_dirs if round_dir.parent == latest_day), key=round_key, default=None)

    for round_dir in round_dirs:
        if round_dir == newest and not (round_dir / 'round_end_data.json').exists():
            continue

        relative_round_path: Path = round_dir.relative_to(src)
        dst_round_path: Path = dst / relative_round_path

        if dst_round_path.exists():
            # Skip existing rounds
            continue

        for file_path in round_dir.iterdir():
            if not file_path.is_file():
                continue

            # Use pre-compiled patterns
            is_log: Optional[re.Match[str]] = LOG_FILE_PATTERN.match(file_path.name)
            is_plain: Optional[re.Match[str]] = PLAIN_FILE_PATTERN.match(file_path.name)

            if is_log or is_plain:
                relative_file_path: Path = file_path.relative_to(round_dir)
                dst_path: Path = dst_round_path / relative_file_path

                if is_plain:
                    dst_path = dst_path.with_name(dst_path.name + '.gz')
                else:
                    dst_path = dst_path.with_suffix('.gz')

                if not dst_path.exists():
                    log_files.append(file_path)
                    print(dst_path)

        rounds += 1

    if not log_files:
        print("No log files to be parsed.\n")
        return

    print(f"{rounds} rounds, {len(log_files)} log files to be parsed.")

    for file_path in log_files:
        relative_path: Path = file_path.relative_to(src)
        target_path: Path = dst / relative_path

        # Create target directory if it doesn't exist
        target_path.parent.mkdir(parents=True, exist_ok=True)

        if PLAIN_FILE_PATTERN.match(file_path.name):
            # Compress the file as-is
            with open(file_path, 'rb') as f:
                content: bytes = f.read()
            compress_content(content, target_path.with_name(target_path.name + '.gz'))
        else:
            # Process log file
            process_log_file(file_path, target_path.with_suffix('.gz'))

    end_time: float = time.time()
    duration: float = end_time - start_time

    print(f"Completed in {duration:.2f} seconds.\n")


if __name__ == '__main__':
    main()
