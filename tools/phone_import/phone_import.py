"""Attended Windows import of a phone CSV already transferred by the owner."""

import csv
import io
from collections.abc import Callable
from pathlib import Path

from openpyxl import Workbook
from openpyxl.cell.cell import ILLEGAL_CHARACTERS_RE


def convert(source: Path, destination: Path, approve: Callable[[str], bool]) -> bool:
    if source.suffix.lower() != ".csv" or destination.suffix.lower() != ".xlsx":
        raise ValueError("Choose a CSV input and a new XLSX output.")
    if destination.exists():
        raise FileExistsError(
            "Choose a new filename. Existing workbooks are never replaced."
        )
    limit = 2 * 1024 * 1024
    with source.open("rb") as stream:
        raw = stream.read(limit + 1)
    if len(raw) > limit:
        raise ValueError("Maximum input size is 2 MiB.")
    sheet = Workbook().active
    count = 0
    rows = csv.reader(io.StringIO(raw.decode("utf-8-sig"), newline=""), strict=True)
    for index, row in enumerate(rows, 1):
        count += len(row)
        if index > 10000 or len(row) > 256 or count > 100000:
            raise ValueError("Maximum 10,000 rows, 256 columns and 100,000 cells.")
        for column, text in enumerate(row, 1):
            if len(text) > 32767 or ILLEGAL_CHARACTERS_RE.search(text):
                raise ValueError(f"Invalid Excel text at row {index}, column {column}.")
            cell = sheet.cell(index, column, text)
            cell.data_type = "s"  # Preserve leading zeros; never execute CSV formulas.
    if not count:
        raise ValueError("No CSV data found.")
    if not approve(
        f"Import {count} cells as text from {source} into a NEW workbook at {destination}?"
    ):
        return False
    output = io.BytesIO()
    sheet.parent.save(output)
    with destination.open("xb") as stream:
        stream.write(output.getbuffer())
    return True


def main() -> None:
    from tkinter import Tk, filedialog, messagebox

    root = Tk()
    root.withdraw()
    try:
        source = filedialog.askopenfilename(
            title="Select transferred phone CSV", filetypes=[("CSV", "*.csv")]
        )
        if not source:
            return
        target = filedialog.asksaveasfilename(
            title="New Excel workbook", defaultextension=".xlsx"
        )
        if target and convert(
            Path(source),
            Path(target),
            lambda msg: messagebox.askyesno("Confirm import", msg),
        ):
            messagebox.showinfo("Import complete", f"Open in Excel: {target}")
    except (OSError, ValueError, csv.Error) as exc:
        messagebox.showerror("Import failed", str(exc))
    finally:
        root.destroy()


if __name__ == "__main__":
    main()
