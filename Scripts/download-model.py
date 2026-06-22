#!/usr/bin/env python3
"""
Robust HuggingFace model downloader for NemotronDictate.

Shows per-file and total progress with percentages, speed and ETA.
Supports HTTP Range resume, retries with backoff, and writes a persistent log.
Uses only the Python stdlib by default so it works without pip packages.
"""

import argparse
import json
import os
import shutil
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Optional

DEFAULT_REPO = "aufklarer/Nemotron-3.5-ASR-Streaming-0.6B-CoreML-INT8"
DEFAULT_CACHE_DIR = Path.home() / "Library/Caches/qwen3-speech/models"
DEFAULT_CHUNK_SIZE = 256 * 1024
DEFAULT_READ_TIMEOUT = 300
DEFAULT_RETRIES = 4
DEFAULT_LOG = Path(__file__).with_suffix(".log")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Download a HuggingFace model with verbose progress, resume and retries."
    )
    parser.add_argument(
        "--repo", "--model-id", default=DEFAULT_REPO,
        help=f"HuggingFace repo id (default: {DEFAULT_REPO})"
    )
    parser.add_argument(
        "--cache-dir", type=Path, default=DEFAULT_CACHE_DIR,
        help=f"Base cache directory (default: {DEFAULT_CACHE_DIR})"
    )
    parser.add_argument(
        "--workers", type=int, default=1,
        help="Number of parallel downloads (default: 1). Most useful for many small files."
    )
    parser.add_argument(
        "--chunk-size", type=int, default=DEFAULT_CHUNK_SIZE,
        help=f"Download chunk size in bytes (default: {DEFAULT_CHUNK_SIZE})"
    )
    parser.add_argument(
        "--read-timeout", type=int, default=DEFAULT_READ_TIMEOUT,
        help=f"Seconds to wait for the next chunk before aborting (default: {DEFAULT_READ_TIMEOUT})"
    )
    parser.add_argument(
        "--retries", type=int, default=DEFAULT_RETRIES,
        help=f"Number of retries per file (default: {DEFAULT_RETRIES})"
    )
    parser.add_argument(
        "--log", type=Path, default=DEFAULT_LOG,
        help=f"Log file path (default: {DEFAULT_LOG})"
    )
    parser.add_argument(
        "--dry-run", action="store_true",
        help="List files and sizes without downloading"
    )
    parser.add_argument(
        "--offline", action="store_true",
        help="Skip network calls and only verify existing cache"
    )
    return parser.parse_args()


class Logger:
    def __init__(self, log_path: Path):
        self.log_path = log_path
        log_path.parent.mkdir(parents=True, exist_ok=True)
        self._fh = open(log_path, "a", encoding="utf-8")
        self._tty = sys.stdout.isatty()
        self._last_line_len = 0

    def log(self, message: str) -> None:
        ts = time.strftime("%Y-%m-%d %H:%M:%S")
        line = f"[{ts}] {message}"
        self._fh.write(line + "\n")
        self._fh.flush()
        print(line)

    def progress(self, line: str) -> None:
        """Overwrite current terminal line if TTY, else throttle line prints."""
        if self._tty:
            padded = line.ljust(self._last_line_len)
            sys.stdout.write(f"\r{padded}")
            sys.stdout.flush()
            self._last_line_len = len(line)
        else:
            print(line)

    def end_progress(self, message: str = "") -> None:
        if self._tty:
            padded = message.ljust(self._last_line_len)
            sys.stdout.write(f"\r{padded}\n")
            sys.stdout.flush()
            self._last_line_len = 0
        else:
            print(message)

    def close(self) -> None:
        self._fh.close()


def format_size(nbytes: int) -> str:
    if nbytes >= 1024 ** 3:
        return f"{nbytes / 1024 ** 3:.2f} GB"
    if nbytes >= 1024 ** 2:
        return f"{nbytes / 1024 ** 2:.1f} MB"
    if nbytes >= 1024:
        return f"{nbytes / 1024:.1f} KB"
    return f"{nbytes} B"


def format_time(seconds: float) -> str:
    if seconds < 0 or not seconds or seconds == float("inf"):
        return "--:--"
    seconds = int(seconds)
    hours, rem = divmod(seconds, 3600)
    minutes, secs = divmod(rem, 60)
    if hours:
        return f"{hours}:{minutes:02d}:{secs:02d}"
    return f"{minutes:02d}:{secs:02d}"


def fetch_file_list(repo: str) -> list[dict]:
    url = f"https://huggingface.co/api/models/{repo}/tree/main?recursive=true"
    req = urllib.request.Request(url, headers={
        "User-Agent": "NemotronDictate-downloader/2.0",
        "Accept": "application/json",
    })
    with urllib.request.urlopen(req, timeout=60) as resp:
        tree = json.load(resp)
    files = [x for x in tree if x.get("type") == "file"]
    return files


def verify_existing(dest: Path, expected_size: int) -> bool:
    return dest.exists() and dest.stat().st_size == expected_size


def make_bar(fraction: float, width: int = 20) -> str:
    filled = int(round(width * fraction))
    filled = max(0, min(width, filled))
    return "█" * filled + "░" * (width - filled)


def download_file(
    repo: str,
    item: dict,
    dest: Path,
    logger: Logger,
    chunk_size: int,
    read_timeout: int,
) -> None:
    path = item["path"]
    remote_size = int(item.get("size", 0))
    url = f"https://huggingface.co/{repo}/resolve/main/{path}"

    if verify_existing(dest, remote_size):
        logger.log(f"SKIP  {path} ({format_size(remote_size)})")
        return

    dest.parent.mkdir(parents=True, exist_ok=True)
    temp = dest.with_suffix(dest.suffix + ".tmp")

    start_byte = 0
    mode = "wb"
    headers = {
        "User-Agent": "NemotronDictate-downloader/2.0",
        "Accept": "*/*",
    }

    if temp.exists() and temp.stat().st_size > 0:
        start_byte = temp.stat().st_size
        # If remote size is known and temp is already complete, just rename.
        if start_byte == remote_size:
            temp.rename(dest)
            logger.log(f"COMPLETE (renamed temp) {path}")
            return
        headers["Range"] = f"bytes={start_byte}-"
        logger.log(f"RESUME {path} from {format_size(start_byte)}")
        mode = "ab"
    else:
        logger.log(f"START  {path} ({format_size(remote_size)})")

    req = urllib.request.Request(url, headers=headers)

    with urllib.request.urlopen(req, timeout=read_timeout) as resp:
        status = resp.status
        content_length = resp.headers.get("Content-Length")

        if status == 206 and content_length:
            total = start_byte + int(content_length)
        elif content_length:
            total = int(content_length)
        else:
            total = remote_size if remote_size else None

        if mode == "ab" and status != 206:
            # Server didn't honor Range; restart from scratch.
            logger.log(f"WARN  {path}: Range unsupported (status {status}), restarting from 0")
            mode = "wb"
            start_byte = 0

        downloaded = start_byte
        start_time = time.monotonic()
        last_progress_time = start_time
        last_progress_bytes = downloaded
        speed = 0.0
        last_log_percent = -1

        with open(temp, mode) as f:
            while True:
                chunk = resp.read(chunk_size)
                if not chunk:
                    break
                f.write(chunk)
                downloaded += len(chunk)

                now = time.monotonic()
                elapsed = now - last_progress_time
                if elapsed >= 0.2:
                    delta = downloaded - last_progress_bytes
                    speed = delta / elapsed if elapsed > 0 else speed
                    last_progress_time = now
                    last_progress_bytes = downloaded

                    frac = downloaded / total if total else 0
                    eta = (total - downloaded) / speed if speed and total else 0
                    bar = make_bar(frac)
                    line = (
                        f"[{bar}] {frac * 100:5.1f}%  "
                        f"{format_size(downloaded):>9} / {format_size(total) if total else '?':<9}  "
                        f"{speed / 1024 / 1024:5.2f} MB/s  eta {format_time(eta)}  {path}"
                    )
                    logger.progress(line)

                    # Persistent log every 5% and on completion.
                    pct = int(frac * 100)
                    if pct >= last_log_percent + 5:
                        logger.log(
                            f"PROGRESS {path}: {pct}% ({format_size(downloaded)}/{format_size(total)}) "
                            f"{speed / 1024 / 1024:.2f} MB/s"
                        )
                        last_log_percent = pct

        # Final newline.
        final_frac = downloaded / total if total else 1.0
        logger.end_progress(
            f"[{make_bar(final_frac)}] {final_frac * 100:5.1f}%  "
            f"{format_size(downloaded)} / {format_size(total) if total else '?'}  {path}"
        )

    # Validate and commit.
    if total and temp.stat().st_size != total:
        raise RuntimeError(
            f"Size mismatch for {path}: expected {total}, got {temp.stat().st_size}"
        )
    temp.rename(dest)
    logger.log(f"DONE   {path} ({format_size(dest.stat().st_size)})")


def download_with_retries(
    repo: str,
    item: dict,
    dest: Path,
    logger: Logger,
    chunk_size: int,
    read_timeout: int,
    retries: int,
) -> None:
    delays = [5, 15, 30, 60][:retries]
    last_error: Optional[Exception] = None
    for attempt, delay in enumerate([0] + delays, start=1):
        if delay:
            logger.log(f"RETRY  {item['path']} in {delay}s (attempt {attempt}/{len(delays) + 1})")
            time.sleep(delay)
        try:
            download_file(repo, item, dest, logger, chunk_size, read_timeout)
            return
        except urllib.error.HTTPError as e:
            last_error = e
            logger.log(f"ERROR  {item['path']} HTTP {e.code}: {e.reason} (attempt {attempt})")
            if e.code in (404, 401, 403):
                raise
        except Exception as e:
            last_error = e
            logger.log(f"ERROR  {item['path']}: {e} (attempt {attempt})")
    raise last_error or RuntimeError(f"Failed to download {item['path']}")


def main() -> None:
    args = parse_args()
    logger = Logger(args.log)
    repo = args.repo
    cache_dir = args.cache_dir / repo

    logger.log("=" * 60)
    logger.log(f"Model:    {repo}")
    logger.log(f"Cache:    {cache_dir}")
    logger.log(f"Retries:  {args.retries}")
    logger.log(f"Timeout:  {args.read_timeout}s")
    logger.log("=" * 60)

    try:
        if args.offline:
            logger.log("Offline mode: only verifying existing cache")
            files = []
        else:
            logger.log("Fetching file list from HuggingFace...")
            files = fetch_file_list(repo)
    except Exception as e:
        logger.log(f"FATAL  Could not fetch file list: {e}")
        logger.close()
        sys.exit(1)

    if not files:
        if args.offline:
            logger.log("No file list available in offline mode")
        else:
            logger.log("No files found in repository")
        logger.close()
        return

    total_size = sum(int(f.get("size", 0)) for f in files)
    logger.log(f"Files:   {len(files)}")
    logger.log(f"Total:   {format_size(total_size)}")
    logger.log("")

    if args.dry_run:
        for item in files:
            logger.log(f"{item['path']:<50} {format_size(int(item.get('size', 0))):>10}")
        logger.close()
        return

    downloaded_before = 0
    skipped = 0
    for item in files:
        dest = cache_dir / item["path"]
        if verify_existing(dest, int(item.get("size", 0))):
            downloaded_before += int(item.get("size", 0))
            skipped += 1

    logger.log(f"Already complete: {skipped}/{len(files)} files ({format_size(downloaded_before)})")
    logger.log("")

    overall_downloaded = downloaded_before
    try:
        for idx, item in enumerate(files, start=1):
            dest = cache_dir / item["path"]
            file_size = int(item.get("size", 0))

            if verify_existing(dest, file_size):
                logger.log(f"SKIP {idx}/{len(files)} {item['path']}")
                continue

            logger.log(f"FILE {idx}/{len(files)} — overall {format_size(overall_downloaded)}/{format_size(total_size)} ({overall_downloaded / total_size * 100:.1f}%)")
            download_with_retries(
                repo, item, dest, logger,
                args.chunk_size, args.read_timeout, args.retries,
            )
            overall_downloaded += file_size
    except KeyboardInterrupt:
        logger.log("INTERRUPTED by user — partial .tmp files are kept, rerun to resume")
        logger.close()
        sys.exit(130)
    except Exception as e:
        logger.log(f"FATAL  Download failed: {e}")
        logger.close()
        sys.exit(1)

    logger.log("")
    logger.log(f"All files downloaded to {cache_dir}")
    logger.log("=" * 60)
    logger.close()


if __name__ == "__main__":
    main()
