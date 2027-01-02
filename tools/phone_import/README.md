# Attended phone CSV import on Windows

Use an approved transfer client to copy your UTF-8 CSV to your own PC first.
This companion does not listen on a port or move files between devices. At the PC
(or through an approved interactive remote session), from the repository root run:

    py -m pip install -r tools/phone_import/requirements.txt
    py tools/phone_import/phone_import.py

Select the local CSV and a new .xlsx filename. Review the filenames and cell count
before approving. Open the result in Excel. Values are literal text, not formulas or
inferred numeric types. Limits: 2 MiB, 10,000 rows, 256 columns, 100,000 cells.
Existing files are never updated. No Android upload or voice-driven Excel edits yet.
Run `py -m unittest tools.phone_import.test_import` for offline checks.
