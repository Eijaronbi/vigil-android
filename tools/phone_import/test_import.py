import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from openpyxl import load_workbook

from tools.phone_import.phone_import import convert


class ImportTests(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.source = Path(folder.name) / "phone.csv"
        self.target = Path(folder.name) / "report.xlsx"
        self.source.write_text('001,"Lagos, Nigeria",=1+1,₦\n', encoding="utf-8-sig")

    def test_roundtrip(self):
        self.assertTrue(convert(self.source, self.target, lambda _: True))
        book = load_workbook(self.target)
        self.assertEqual(
            list(book.active.values), [("001", "Lagos, Nigeria", "=1+1", "₦")]
        )
        self.assertEqual(book.active["C1"].data_type, "s")
        book.close()

    def test_cancel(self):
        self.assertFalse(convert(self.source, self.target, lambda _: False))
        self.assertFalse(self.target.exists())

    def test_racing_write(self):
        with self.assertRaises(FileExistsError):
            convert(
                self.source,
                self.target,
                lambda _: bool(self.target.write_bytes(b"keep")),
            )
        self.assertEqual(self.target.read_bytes(), b"keep")

    def test_reject_bad_input(self):
        for data in (b"", b"\x00", b"a" * 32768, b"," * 257, b"\xff", b"a" * 2097153):
            self.source.write_bytes(data)
            with self.assertRaises(ValueError):
                convert(self.source, self.target, lambda _: True)
            self.assertFalse(self.target.exists())
