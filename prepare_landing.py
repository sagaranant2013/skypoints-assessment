"""Convert source records to newline-delimited JSON for the Snowflake stage."""

from __future__ import annotations

import argparse
import csv
from datetime import date, datetime, time
from hashlib import sha256
import json
from pathlib import Path
import re
from tempfile import NamedTemporaryFile

from openpyxl import load_workbook


COUNTRY_BY_STEM = {"AUS": "AUS", "IND": "IND", "USA": "USA"}
MEMBER_FORMATS = {".xlsx", ".csv", ".psv"}
REDEMPTION_FORMATS = {".json", ".ndjson", ".jsonl"}


def workbook_rows(path):
    workbook = load_workbook(path, read_only=True, data_only=False)
    try:
        for sheet in workbook:
            rows = sheet.iter_rows(values_only=True)
            header = next(rows, ())
            if not any(value is not None for value in header):
                if any(any(value is not None for value in row) for row in rows):
                    raise ValueError(f"{path.name}/{sheet.title} has data but no first-row headers")
                continue
            columns = [index for index, value in enumerate(header) if value is not None]
            names = checked_headers([header[index] for index in columns])
            for position, row in enumerate(rows, start=2):
                if not any(value is not None for value in row):
                    continue
                if any(value is not None for index, value in enumerate(row) if index not in columns):
                    raise ValueError(f"{path.name}/{sheet.title} row {position} has data outside its headers")
                yield sheet.title, position, dict(zip(names, (row[index] for index in columns)))
    finally:
        workbook.close()


def checked_headers(values):
    if not values or any(not isinstance(value, str) or not value.strip() for value in values):
        raise ValueError("Expected nonblank text column headers")
    if len(set(values)) != len(values):
        raise ValueError("Duplicate column headers")
    return values


def delimited_rows(path):
    is_pipe = path.suffix.lower() == ".psv"
    with path.open(encoding="utf-8-sig", newline="") as source:
        reader = csv.reader(source, delimiter="|" if is_pipe else ",", strict=True)
        header = next(reader, [])
        if is_pipe:
            header = remove_pipe_marker(header, "H")
        names = checked_headers(header)
        for row in reader:
            if not row:
                continue
            if is_pipe:
                row = remove_pipe_marker(row, "D")
            if len(names) != len(row):
                raise ValueError(f"{path.name} record ending at line {reader.line_num} has the wrong field count")
            yield None, reader.line_num, dict(zip(names, row))


def remove_pipe_marker(row, expected):
    if row and row[0] == "":
        row = row[1:]
    if not row or row[0] != expected:
        raise ValueError(f"Expected pipe record marker {expected}")
    return row[1:]


def redemption_rows(path):
    if path.suffix.lower() == ".json":
        source = json.loads(path.read_text(encoding="utf-8-sig"))
        envelopes = source if isinstance(source, list) else [source]
        for position, payload in enumerate(envelopes, start=1):
            yield None, position, payload
        return

    with path.open(encoding="utf-8-sig") as source:
        for position, line in enumerate(source, start=1):
            if line.strip():
                yield None, position, json.loads(line)


def serialize_value(value):
    if isinstance(value, datetime) and value.time() == time.min:
        return value.date().isoformat()
    if isinstance(value, (date, datetime, time)):
        return value.isoformat()
    raise TypeError(f"Unsupported source value type {type(value).__name__}")


def file_digest(path):
    with path.open("rb") as source:
        digest = sha256()
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def source_rows(path):
    file_format = path.suffix.lower()
    if file_format == ".xlsx":
        return workbook_rows(path)
    if file_format in MEMBER_FORMATS:
        return delimited_rows(path)
    return redemption_rows(path)


def export_file(path, output_dir, *, trusted_profile=False):
    file_format = path.suffix.lower()
    record_type = "member_profile" if file_format in MEMBER_FORMATS else "redemption_feed"
    source_hash = file_digest(path)
    source_identity = json.dumps([record_type, path.name, source_hash, trusted_profile])
    output_key = sha256(source_identity.encode()).hexdigest()[:24]
    safe_name = re.sub(r"[^a-zA-Z0-9_-]", "_", path.stem)
    destination = output_dir / f"{record_type}_{safe_name}_{output_key}.json"
    count = 0
    temporary = None
    try:
        with NamedTemporaryFile("w", encoding="utf-8", dir=output_dir, delete=False) as target:
            temporary = Path(target.name)
            for sheet, position, payload in source_rows(path):
                record_identity = json.dumps([source_identity, sheet, position])
                raw_record = {
                    "record_id": sha256(record_identity.encode()).hexdigest(),
                    "record_type": record_type,
                    "contract_version": 1,
                    "source_file": path.name,
                    "source_sha256": source_hash,
                    "source_format": file_format[1:],
                    "source_sheet": sheet,
                    "source_position": position,
                    "source_country": COUNTRY_BY_STEM.get(path.stem.upper()),
                    "trusted_profile": trusted_profile,
                    "payload": payload,
                }
                target.write(json.dumps(raw_record, ensure_ascii=False, default=serialize_value, allow_nan=False))
                target.write("\n")
                count += 1
        if file_digest(path) != source_hash:
            raise ValueError(f"{path.name} changed during export")
        temporary.replace(destination)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)
    return destination, count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input-dir", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument(
        "--trusted-profile-file",
        action="append",
        default=[],
        help="CSV file name whose global IDs and profile versions are verified by its producer",
    )
    args = parser.parse_args()
    if not args.input_dir.is_dir():
        parser.error("The input directory does not exist")
    if args.input_dir.resolve() == args.output_dir.resolve():
        parser.error("Use separate input and output directories")

    inputs = [
        path for path in sorted(args.input_dir.iterdir())
        if path.is_file() and path.suffix.lower() in MEMBER_FORMATS | REDEMPTION_FORMATS
    ]
    if not inputs:
        parser.error("No supported input files were found")
    csv_names = {path.name for path in inputs if path.suffix.lower() == ".csv"}
    trusted_names = set(args.trusted_profile_file)
    if not trusted_names.issubset(csv_names):
        parser.error("Every trusted profile file must be a CSV in the input directory")

    args.output_dir.mkdir(parents=True, exist_ok=True)
    for path in inputs:
        try:
            destination, count = export_file(path, args.output_dir, trusted_profile=path.name in trusted_names)
        except (OSError, ValueError, csv.Error, TypeError) as error:
            parser.exit(1, f"{path.name}: {error}\n")
        print(f"{path.name} -> {destination.name} ({count} records)")


if __name__ == "__main__":
    main()
