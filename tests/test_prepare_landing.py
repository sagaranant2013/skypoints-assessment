from datetime import date
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from openpyxl import Workbook

from prepare_landing import export_file


class PrepareLandingTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.base = Path(directory.name)
        self.output = self.base / "output"
        self.output.mkdir()

    def export(self, file, **options):
        path, count = export_file(file, self.output, **options)
        rows = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(count, len(rows))
        return path, rows

    def test_excel_values_stay_traceable_across_retries(self):
        file = self.base / "AUS.xlsx"
        workbook = Workbook()
        sheet = workbook.active
        sheet.title = "Members"
        sheet.append(["Unique ID", "Date of Birth", "Date of Enrollment"])
        sheet.append([1, "NULL", "2021-13-13"])
        sheet.append([None, None, None])
        sheet.append([2, date(1997, 12, 13), date(2022, 3, 5)])
        workbook.save(file)
        workbook.close()
        path, records = self.export(file)
        retry_path, retry = self.export(file)
        self.assertEqual((path, records), (retry_path, retry))
        self.assertEqual([2, 4], [row["source_position"] for row in retry])
        self.assertEqual(("AUS", "Members"), (retry[0]["source_country"], retry[0]["source_sheet"]))
        self.assertEqual("NULL", retry[0]["payload"]["Date of Birth"])
        self.assertEqual("2021-13-13", retry[0]["payload"]["Date of Enrollment"])
        self.assertEqual("1997-12-13", retry[1]["payload"]["Date of Birth"])
        self.assertNotEqual(retry[0]["record_id"], retry[1]["record_id"])
        self.assertFalse(retry[0]["trusted_profile"])

    def test_csv_preserves_leading_zero_and_requires_explicit_trust(self):
        file = self.base / "profiles.csv"
        file.write_text("member_id,member_name,profile_version\n0001,Demo Member,2\n", encoding="utf-8")
        untrusted_path, untrusted = self.export(file)
        trusted_path, trusted = self.export(file, trusted_profile=True)
        self.assertEqual("0001", trusted[0]["payload"]["member_id"])
        self.assertTrue(trusted[0]["trusted_profile"])
        self.assertFalse(untrusted[0]["trusted_profile"])
        self.assertNotEqual(trusted_path, untrusted_path)

    def test_pipe_records_follow_the_actual_header(self):
        file = self.base / "profiles.psv"
        file.write_text("|H|Member_Id|Name|DOB\n|D|0012|Demo Member|13051985\n", encoding="utf-8")
        _, records = self.export(file)
        self.assertEqual({"Member_Id": "0012", "Name": "Demo Member", "DOB": "13051985"},
                         records[0]["payload"])

    def test_invalid_shape_leaves_no_partial_output(self):
        file = self.base / "profiles.psv"
        file.write_text("|H|Member_Id|Name\n|D|01|Demo Member\n|D|02\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "wrong field count"):
            self.export(file)
        self.assertEqual([], list(self.output.iterdir()))

    def test_json_preserves_its_envelopes_and_arrays(self):
        file = self.base / "partner.json"
        envelopes = [
            {"member_id": "A", "redemptions": [{"miles_redeemed": 600}, {"miles_redeemed": 100}]},
            {"member_id": "B", "redemptions": []},
        ]
        file.write_text(json.dumps(envelopes), encoding="utf-8")
        _, records = self.export(file)
        self.assertEqual(envelopes, [row["payload"] for row in records])
        self.assertEqual([1, 2], [row["source_position"] for row in records])
        self.assertTrue(all(row["record_type"] == "redemption_feed" for row in records))


if __name__ == "__main__":
    unittest.main()
