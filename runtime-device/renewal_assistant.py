#!/usr/bin/env python3
"""Local Windows renewal readiness / reminder helper for Android Runtime.

Read-only process detection; local manual observation only. Never signs,
installs, refreshes, pairs or requests Apple credentials. No network access.
"""
from __future__ import annotations

import argparse
import csv
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

TOOL_VERSION = "0.0.52"
UTC = timezone.utc
MAX_STATE = 4096
SCHEMA = 1
ALTSERVER = "AltServer.exe"
FIELDS = {"schema", "observed_at_utc", "days_displayed", "source"}
SOURCE = "user-confirmed-altstore-display"


def utc_now():
    return datetime.now(UTC)


def utc_text(value):
    if value.tzinfo is None or value.utcoffset() is None:
        raise ValueError("timezone-aware timestamp required")
    return value.astimezone(UTC).isoformat(timespec="seconds")


def parse_utc(value):
    if not isinstance(value, str):
        raise ValueError("invalid observation timestamp")
    try:
        out = datetime.fromisoformat(value)
    except ValueError as e:
        raise ValueError("invalid observation timestamp") from e
    if out.tzinfo is None or out.utcoffset() is None:
        raise ValueError("missing time zone")
    return out.astimezone(UTC)


def validate_record(data):
    if not isinstance(data, dict) or set(data) != FIELDS:
        raise ValueError("invalid local observation record")
    if type(data["schema"]) is not int or data["schema"] != SCHEMA or data["source"] != SOURCE:
        raise ValueError("unsupported observation record")
    days = data["days_displayed"]
    if type(days) is not int or not 0 <= days <= 7:
        raise ValueError("enter the observed remaining days (0 to 7)")
    parse_utc(data["observed_at_utc"])
    return data


def default_state():
    if os.name == "nt":
        root = os.environ.get("LOCALAPPDATA")
        if not root or not Path(root).is_absolute():
            raise ValueError("LOCALAPPDATA unavailable; specify --state")
        return Path(root) / "AndroidRuntime" / "renewal-v52.json"
    return Path.home() / ".local" / "state" / "AndroidRuntime" / "renewal-v52.json"


def read_record(path):
    path = Path(path)
    if path.is_symlink():
        raise ValueError("refusing a symbolic-link state file")
    if not path.exists():
        return None
    if not path.is_file():
        raise ValueError("state path is not a regular file")
    with path.open("rb") as f:
        raw = f.read(MAX_STATE + 1)
    if len(raw) > MAX_STATE:
        raise ValueError("observation record too large")
    return validate_record(json.loads(raw))


def record_days(path, days, confirmed=False, now=None):
    if confirmed is not True:
        raise ValueError("record only after manually checking Android Runtime in AltStore")
    now = now if now is not None else utc_now()
    data = validate_record({"schema": SCHEMA, "observed_at_utc": utc_text(now),
                            "days_displayed": days, "source": SOURCE})
    path = Path(path)
    # Validate existing contents before replacement. Never silently erase a
    # corrupt or unfamiliar state file, or modify a selected symlink.
    old = read_record(path)
    if old is not None and parse_utc(old["observed_at_utc"]) > parse_utc(data["observed_at_utc"]):
        raise ValueError("system clock may have changed; preserve the existing observation")
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(prefix=".renewal-", suffix=".tmp", dir=path.parent)
    temp = Path(name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
            f.write("\n")
            f.flush()
            os.fsync(f.fileno())
        if path.is_symlink():
            raise ValueError("refusing a symbolic-link state file")
        # Avoid overwriting another observation written between read and save.
        if read_record(path) != old:
            raise ValueError("observation changed during save; retry after checking current status")
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)
    return data


def parse_tasklist(stdout):
    """Process name only; never retain PIDs, paths, environment or raw output."""
    try:
        rows = list(csv.reader(stdout.splitlines()))
    except (csv.Error, TypeError, AttributeError):
        return "unknown"
    if any(row and row[0].strip().casefold() == ALTSERVER.casefold() for row in rows):
        return "process-name-detected"
    # /NH usually prints a localized informational line if the filter
    # has no matches. Treat even a no-match as not detected, not proof
    # that AltServer is not installed or working.
    return "process-name-not-detected"


def altserver_status():
    if os.name != "nt":
        return "not-checked-non-windows"
    system_root = os.environ.get("SystemRoot", "")
    path = Path(system_root) / "System32" / "tasklist.exe"
    if not Path(system_root).is_absolute() or not path.is_file():
        return "unknown"
    try:
        result = subprocess.run(
            [str(path), "/FI", "IMAGENAME eq " + ALTSERVER, "/FO", "CSV", "/NH"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
            errors="replace", timeout=5, check=False, shell=False,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        return parse_tasklist(result.stdout) if result.returncode == 0 else "unknown"
    except (OSError, subprocess.SubprocessError):
        return "unknown"


def status(record, now=None, process="unknown"):
    now = parse_utc(utc_text(now if now is not None else utc_now()))
    result = {
        "tool_version": TOOL_VERSION, "altserver_process": process,
        "observation_status": "not-recorded",
        "observed_at_utc": None, "days_displayed": None, "check_by_utc": None,
        "approximate_hours_until_check": None,
        "install_verified": False, "signature_verified": False,
        "actual_expiry_verified": False, "wifi_verified": False,
        "refresh_performed": False, "automatic_refresh_verified": False,
    }
    if record is None:
        return result
    record = validate_record(record)
    observed = parse_utc(record["observed_at_utc"])
    days = record["days_displayed"]
    # AltStore's day display is not a verified exact expiration timestamp.
    # Check at least one day earlier than the displayed value, and begin
    # warning a further 48 hours before that estimate.
    check_by = observed + timedelta(days=max(0, days - 1))
    remaining = int((check_by - now).total_seconds() // 3600)
    if now < observed:
        state = "clock-changed-check-device"
        remaining = None
    elif now >= check_by:
        state = "check-now-on-device"
    elif check_by - now <= timedelta(hours=48):
        state = "check-soon"
    else:
        state = "observed-check-later"
    result.update(observation_status=state, observed_at_utc=utc_text(observed),
                  days_displayed=days, check_by_utc=utc_text(check_by),
                  approximate_hours_until_check=remaining)
    return result


def calendar_reminder(record, output, now=None):
    """Make a local ICS; never open, import or transmit calendar data."""
    now = now if now is not None else utc_now()
    s = status(record, now)
    if record is None or s["observation_status"] == "clock-changed-check-device":
        raise ValueError("check the actual device first")
    # If already urgent, do not create a misleading future reminder.
    check_by = parse_utc(s["check_by_utc"])
    if check_by <= now:
        raise ValueError("check Android Runtime on the device now")
    # Set the calendar event at the start of the 48-hour warning window,
    # or five minutes from now if already inside that window.
    when = max(now + timedelta(minutes=5), check_by - timedelta(hours=48))
    if when >= check_by:
        raise ValueError("check Android Runtime now instead of creating a reminder")
    stamp = lambda v: v.astimezone(UTC).strftime("%Y%m%dT%H%M%SZ")
    uid = hashlib.sha256((s["observed_at_utc"] + str(s["days_displayed"])).encode()).hexdigest()[:24]
    lines = [
        "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Android Runtime//Renewal v52//EN",
        "CALSCALE:GREGORIAN", "BEGIN:VEVENT", "UID:" + uid + "@androidruntime.local",
        "DTSTAMP:" + stamp(now), "DTSTART:" + stamp(when),
        "DURATION:PT10M", "SUMMARY:Check Android Runtime renewal",
        "DESCRIPTION:Open AltStore and verify the app status. This is a reminder",
        "  only. It does not refresh the app or verify its expiration.",
        "BEGIN:VALARM", "ACTION:DISPLAY", "TRIGGER:PT0M",
        "DESCRIPTION:Check Android Runtime renewal", "END:VALARM", "END:VEVENT", "END:VCALENDAR",
    ]
    output = Path(output)
    if output.suffix.lower() != ".ics":
        raise ValueError("choose a new .ics file")
    with output.open("xb") as f:
        f.write(("\r\n".join(lines) + "\r\n").encode("ascii"))
    return output


def show(s):
    print("Android Runtime | renewal readiness " + TOOL_VERSION)
    print("AltServer:", s["altserver_process"])
    print("Observation:", s["observation_status"])
    if s["observed_at_utc"]:
        print("Last user observation (UTC):", s["observed_at_utc"])
        print("Days displayed then:", s["days_displayed"])
        print("Conservative check-by (UTC; NOT verified expiry):", s["check_by_utc"])
    print("The actual iPad status, Apple signing, Wi-Fi and refresh success are NOT verified.")
    print("Use the device's permitted signing/refresh tool to confirm the real status.")
    if s["altserver_process"] != "process-name-detected":
        print("AltServer is not confirmed running; this tool does not launch or install it.")


def interactive(path):
    while True:
        print("\n1. Read status\n2. Record days seen in AltStore\n3. Exit")
        try:
            action = input("Choose: ").strip()
            if action == "1":
                show(status(read_record(path), process=altserver_status()))
            elif action == "2":
                if input("Did you personally check that Android Runtime is listed in authorized AltStore? [y/N] ").strip().lower() != "y":
                    print("No observation saved.")
                    continue
                days = int(input("Remaining days shown (0-7): ").strip())
                record_days(path, days, confirmed=True)
                show(status(read_record(path), process=altserver_status()))
            elif action == "3":
                return 0
            else:
                print("Invalid choice.")
        except (EOFError, KeyboardInterrupt):
            print()
            return 0
        except (OSError, ValueError) as e:
            print("FAIL:", e)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state", type=Path, help="local observation file")
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("status")
    p.add_argument("--json", action="store_true")
    p = sub.add_parser("record")
    p.add_argument("--days", type=int, required=True)
    p.add_argument("--confirmed", action="store_true", help="you personally verified the device display")
    p = sub.add_parser("calendar")
    p.add_argument("output", type=Path)
    sub.add_parser("menu")
    args = parser.parse_args(argv)
    try:
        path = args.state if args.state is not None else default_state()
        if args.command == "menu":
            return interactive(path)
        if args.command == "record":
            record_days(path, args.days, confirmed=args.confirmed)
            print("Saved local user observation. No signing or refresh performed.")
        elif args.command == "calendar":
            print("Created:", calendar_reminder(read_record(path), args.output))
        else:
            result = status(read_record(path), process=altserver_status())
            if args.json:
                print(json.dumps(result, indent=2))
            else:
                show(result)
        return 0
    except (OSError, ValueError, TypeError) as e:
        print("FAIL:", e, file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
