"""Portable tests, no device, no signing, no Windows process actually run."""
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from renewal_assistant import (calendar_reminder, parse_tasklist, record_days, read_record,
                               status, validate_record, utc_text)

NOW = datetime(2026, 12, 17, 13, 0, tzinfo=timezone.utc)


class RenewalTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="renewal fixture ")
        self.root = Path(self.tmp.name)
        self.state = self.root / "state.json"

    def tearDown(self):
        self.tmp.cleanup()

    def record(self, days=7):
        return record_days(self.state, days, confirmed=True, now=NOW)

    def test_missing_record_is_unknown_not_signed(self):
        self.assertIsNone(read_record(self.state))
        s = status(None, NOW, "process-name-detected")
        self.assertEqual(s["observation_status"], "not-recorded")
        for k in ("install_verified", "signature_verified", "wifi_verified", "refresh_performed",
                  "actual_expiry_verified", "automatic_refresh_verified"):
            self.assertFalse(s[k])
        self.assertFalse(self.state.exists())

    def test_confirmation_required_no_write(self):
        with self.assertRaises(ValueError):
            record_days(self.state, 7, now=NOW)
        self.assertFalse(self.state.exists())

    def test_record_minimum_data_and_conservative_date(self):
        data = self.record(7)
        self.assertEqual(set(data), {"schema", "observed_at_utc", "days_displayed", "source"})
        self.assertEqual(read_record(self.state), data)
        s = status(data, NOW, "process-name-detected")
        self.assertEqual(s["check_by_utc"], utc_text(NOW + timedelta(days=6)))
        self.assertEqual(s["observation_status"], "observed-check-later")
        self.assertEqual(s["approximate_hours_until_check"], 144)
        self.assertFalse(s["actual_expiry_verified"])

    def test_transition_early_warning_and_past_due(self):
        data = self.record(7)
        self.assertEqual(status(data, NOW+timedelta(days=4))["observation_status"], "check-soon")
        self.assertEqual(status(data, NOW+timedelta(days=6))["observation_status"], "check-now-on-device")
        self.assertEqual(status(data, NOW+timedelta(days=8))["observation_status"], "check-now-on-device")

    def test_zero_or_one_displayed_day_immediate(self):
        for days in (0, 1):
            with self.subTest(days=days):
                data = self.record(days)
                self.assertEqual(status(data, NOW)["observation_status"], "check-now-on-device")

    def test_future_record_clock_guard(self):
        data = self.record()
        s = status(data, NOW-timedelta(minutes=1))
        self.assertEqual(s["observation_status"], "clock-changed-check-device")
        self.assertIsNone(s["approximate_hours_until_check"])
        with self.assertRaises(ValueError):
            record_days(self.state, 5, True, NOW-timedelta(days=1))
        self.assertEqual(read_record(self.state), data)

    def test_invalid_days_and_timezone(self):
        for n in (-1, 8, 2.5, True, "7"):
            with self.subTest(n=n), self.assertRaises(ValueError):
                record_days(self.state,n,True,NOW)
        with self.assertRaises(ValueError):
            record_days(self.state,7,True,NOW.replace(tzinfo=None))
        self.assertFalse(self.state.exists())

    def test_invalid_existing_file_not_overwritten(self):
        for raw in (b'not JSON', b'{"schema":2}', b'x'*4097):
            with self.subTest(raw=raw[:20]):
                self.state.write_bytes(raw)
                with self.assertRaises(ValueError):
                    self.record()
                self.assertEqual(self.state.read_bytes(), raw)

    def test_unknown_keys_and_account_data_rejected(self):
        data = self.record()
        with self.assertRaises(ValueError):
            validate_record({**data, "apple_id": "not stored"})
        with self.assertRaises(ValueError):
            validate_record({**data, "schema":True})

    def test_tasklist_only_exact_case_insensitive_name(self):
        self.assertEqual(parse_tasklist('"altserver.exe","1234","Console","1","100 K"'),"process-name-detected")
        for s in ('"OtherAltServer.exe","1234"','"AltServer.exe.backup","3"','INFO: No tasks are running', ''):
            self.assertEqual(parse_tasklist(s),"process-name-not-detected")
        self.assertFalse(status(None,NOW,"process-name-detected")["wifi_verified"])

    def test_reminder_export_local_only_no_overwrite(self):
        out = self.root/"renewal.ics"
        calendar_reminder(self.record(7),out,NOW)
        data = out.read_bytes()
        self.assertIn(b"DTSTART:20261221T130000Z",data)
        self.assertIn(b"BEGIN:VALARM",data)
        self.assertIn(b"TRIGGER:PT0M",data)
        self.assertIn(b"  only. It does not refresh",data)
        self.assertTrue(data.endswith(b"END:VCALENDAR\r\n"))
        with self.assertRaises(FileExistsError):
            calendar_reminder(self.record(7),out,NOW)
        self.assertEqual(out.read_bytes(),data)

    def test_urgent_reminder_refused_no_false_future(self):
        for days in (0,1):
            out = self.root/f"{days}.ics"
            with self.assertRaises(ValueError):
                calendar_reminder(self.record(days),out,NOW)
            self.assertFalse(out.exists())

    def test_cli_json_and_no_unconfirmed_record(self):
        cmd = [sys.executable,str(ROOT/"renewal_assistant.py"),"--state",str(self.state)]
        r = subprocess.run(cmd+["status","--json"],capture_output=True,text=True)
        self.assertEqual(r.returncode,0,r.stderr)
        self.assertEqual(json.loads(r.stdout)["observation_status"],"not-recorded")
        r = subprocess.run(cmd+["record","--days","7"],capture_output=True,text=True)
        self.assertEqual(r.returncode,2)
        self.assertFalse(self.state.exists())
        r = subprocess.run(cmd+["record","--days","7","--confirmed"],capture_output=True,text=True)
        self.assertEqual(r.returncode,0,r.stderr)
        self.assertEqual(read_record(self.state)["days_displayed"],7)


if __name__ == "__main__":
    unittest.main(verbosity=2)
