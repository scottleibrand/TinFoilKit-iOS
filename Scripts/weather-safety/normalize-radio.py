#!/usr/bin/env python3
"""Extract county radio facts from the data arrays linked by the NWS."""

import argparse
from collections import defaultdict
import csv
import hashlib
from pathlib import Path
import re

FIELDS = (
    "ST", "STATE", "COUNTY", "SITENAME", "SITESTATE", "FREQ", "CALLSIGN", "REMARKS", "SAME",
)
FIELD = re.compile(r'([A-Z]+)\[(\d+)\]\s*=\s*"([^"]*)";')
FREQUENCIES = {"162.400", "162.425", "162.450", "162.475", "162.500", "162.525", "162.550"}


def read_records(source):
    records = defaultdict(dict)
    for line in source.splitlines():
        match = FIELD.fullmatch(line.strip())
        if not match or match[1] not in FIELDS:
            continue
        field, index, value = match.groups()
        record = records[int(index)]
        if field in record or any(character in value for character in "\t\n\r"):
            raise ValueError(f"Invalid or duplicate {field} at row {index}")
        record[field] = value

    if len(records) < 6_000 or set(records) != set(range(len(records))):
        raise ValueError("Incomplete NWS record sequence")
    if len({record.get("ST") for record in records.values()}) < 55:
        raise ValueError("Unexpected NWS state and territory coverage")
    for index, record in records.items():
        if len(record) != len(FIELDS):
            raise ValueError(f"Missing fields at row {index}")
        state, name, county, site, site_state, frequency, call, _, same = (
            record[field] for field in FIELDS
        )
        if (
            not re.fullmatch(r"[A-Z]{2}", state)
            or not name
            or not county
            or not re.fullmatch(r"[0-9]{6}", same)
            or (frequency and frequency not in FREQUENCIES)
            or (call and not re.fullmatch(r"[A-Z0-9]{3,8}", call))
            or bool(frequency) != bool(call)
            or (call and (not site or not re.fullmatch(r"[A-Z]{2}", site_state)))
        ):
            raise ValueError(f"Invalid radio facts at row {index}")
        yield tuple(record[field] for field in FIELDS)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("sha256")
    parser.add_argument("output", type=Path)
    arguments = parser.parse_args()
    raw = arguments.source.read_bytes()
    if hashlib.sha256(raw).hexdigest() != arguments.sha256:
        parser.error("Source does not match the supplied SHA-256")
    # Keep the alert code first within each area so partial-county data stays grouped.
    rows = sorted(set(read_records(raw.decode("utf-8-sig"))), key=lambda row: (row[:3], row[-1], row[3:-1]))
    with arguments.output.open("w", encoding="utf-8", newline="") as output:
        writer = csv.writer(output, delimiter="\t", lineterminator="\n", quoting=csv.QUOTE_NONE)
        writer.writerow(FIELDS)
        writer.writerows(rows)


if __name__ == "__main__":
    main()
