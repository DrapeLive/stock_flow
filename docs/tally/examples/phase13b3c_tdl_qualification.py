"""Prepare or compare the Phase 13B.3C Tally requests using local files only."""

import argparse
import hashlib
import json
from datetime import date, datetime
from pathlib import Path
import re
from uuid import UUID
from xml.etree import ElementTree as ET


COMPANY = "StockFlow Native Incremental 13B2"
CASES = {
    "day-book-april": (date(2026, 4, 1), date(2026, 4, 1)),
    "day-book-empty": (date(2026, 4, 2), date(2026, 4, 30)),
    "day-book-may": (date(2026, 5, 1), date(2026, 5, 31)),
}
FIELDS = ("GUID", "MASTERID", "ALTERID", "DATE", "VOUCHERTYPENAME", "ISOPTIONAL", "ISCANCELLED")
MAX_RESPONSE_BYTES = 8 * 1024 * 1024


def read_xml(path):
    raw = path.read_bytes()
    xml = raw.decode("utf-16" if raw.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig")
    if re.search(r"<!\s*(DOCTYPE|ENTITY)\b", xml, flags=re.IGNORECASE):
        raise ValueError("DTD and entity declarations are outside the fixture contract")
    # Saved Tally archives can contain the same XML-invalid control characters as the connector's input.
    return ET.fromstring(re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f]|&#(?:[0-8]|11|12|1[4-9]|2[0-9]|3[01]);", "", xml))


def voucher_rows(path, *, archived=False):
    doc = read_xml(path)
    export = doc.tag == "ENVELOPE" and (doc.find("BODY/DATA") is not None or doc.find("TALLYMESSAGE") is not None)
    archive = archived and (doc.tag == "VOUCHERS" or doc.find("BODY/IMPORTDATA/REQUESTDATA") is not None)
    if (not (export or archive) or doc.findtext("HEADER/STATUS") == "0" or doc.find(".//LINEERROR") is not None):
        raise ValueError(f"{path.name} returned no usable report")
    rows = {}
    for row in doc.iter("VOUCHER"):
        values = tuple((row.findtext(field) or "").strip().casefold() for field in FIELDS)
        guid, master, marker, booked, kind, optional, cancelled = values
        if (not re.fullmatch(r"[0-9a-f-]{36}-[0-9a-f]{8}", guid) or guid in rows
                or int(master) <= 0 or int(marker) <= 0 or not kind
                or optional not in {"yes", "no"} or cancelled not in {"yes", "no"}):
            raise ValueError(f"{path.name} has an incomplete or duplicate voucher header")
        datetime.strptime(booked, "%Y%m%d")
        rows[guid] = values
    if len(rows) != len({row[1] for row in rows.values()}):
        raise ValueError(f"{path.name} reuses a voucher MasterID")
    return rows


def synthetic_reference(base):
    prior = base / "restore-rehearsal" / "comparison-evidence"
    april = voucher_rows(prior / "day-book-april-control-response.xml")
    may = voucher_rows(prior / "day-book-may-control-response.xml")
    root_guid = UUID(json.loads((base / "restore-rehearsal" / "verified-rewind-private.json").read_text())["guid"])
    rows = april | may
    if (len(april) != 3 or len(may) != 1 or len(rows) != 4
            or any(not guid.startswith(f"{root_guid}-") for guid in rows)
            or sorted(int(row[2]) for row in rows.values()) != [10, 12, 15, 17]):
        raise ValueError("The saved synthetic Day Books differ from the approved rewind baseline")
    return rows


def envelope(kind, name, lower, upper):
    doc = ET.Element("ENVELOPE")
    header = ET.SubElement(doc, "HEADER")
    for key, value in (("VERSION", "1"), ("TALLYREQUEST", "Export"), ("TYPE", kind), ("ID", name)):
        ET.SubElement(header, key).text = value
    desc = ET.SubElement(ET.SubElement(doc, "BODY"), "DESC")
    variables = ET.SubElement(desc, "STATICVARIABLES")
    ET.SubElement(variables, "SVCURRENTCOMPANY").text = COMPANY
    ET.SubElement(variables, "SVEXPORTFORMAT").text = "$$SysName:XML"
    ET.SubElement(variables, "SVFROMDATE", TYPE="Date").text = lower.strftime("%d-%b-%Y")
    ET.SubElement(variables, "SVTODATE", TYPE="Date").text = upper.strftime("%d-%b-%Y")
    message = ET.SubElement(ET.SubElement(desc, "TDL"), "TDLMESSAGE")
    return doc, message


def day_book(lower, upper):
    doc, message = envelope("Data", "DayBook", lower, upper)
    report = ET.SubElement(message, "REPORT", NAME="Day Book", ISMODIFY="Yes",
                           ISFIXED="No", ISINITIALIZE="No", ISOPTION="No", ISINTERNAL="No")
    start = f'$$Date:"{lower:%d-%b-%Y}"'
    end = f'$$Date:"{upper:%d-%b-%Y}"'
    ET.SubElement(report, "SET").text = f"SVFromDate : {start}"
    ET.SubElement(report, "SET").text = f"SVToDate : {end}"
    ET.SubElement(report, "LOCAL").text = "Collection : Default : Add : Filter : StockFlow13CRequestedDates"
    ET.SubElement(report, "LOCAL").text = (
        "Collection : Default : Add : Fetch : GUID, MasterID, AlterID, Date, VoucherTypeName, IsOptional, IsCancelled"
    )
    ET.SubElement(message, "SYSTEM", TYPE="Formulae", NAME="StockFlow13CRequestedDates").text = (
        f"$Date >= {start} AND $Date <= {end}"
    )
    return doc


def deletion_identities(base, reference):
    evidence = json.loads((base / "delete-d01-evidence-private.json").read_text())
    cancelled, = [values for values in reference.values() if values[-1] == "yes"]
    company = cancelled[0][:36]
    deleted = evidence["guid"].casefold()
    master, marker, label, booked, *_ = evidence["previous"]
    if (deleted in reference or not re.fullmatch(rf"{company}-[0-9a-f]{{8}}", deleted)
            or (int(master), int(marker), label, str(booked)) != (4, 4, "SF13B2-D01", "20260401")
            or evidence["provider_delete_receipt"] != 1):
        raise ValueError("D01 does not match the archived distinct deleted identity")
    return (deleted, int(master)), (cancelled[0], int(cancelled[1]))


def deleted_voucher_control(base, reference):
    (deleted, _), (cancelled, _) = deletion_identities(base, reference)
    name = "StockFlow13CDeletedControl"
    doc, message = envelope("Collection", name, date(2026, 4, 1), date(2026, 4, 30))
    collection = ET.SubElement(message, "COLLECTION", NAME=name, ISMODIFY="No")
    ET.SubElement(collection, "TYPE").text = "Voucher"
    ET.SubElement(collection, "INCLUDEDELETED").text = "Yes"
    for field in ("GUID", "MasterID", "AlterID", "IsDeleted", "IsCancelled"):
        ET.SubElement(collection, "NATIVEMETHOD").text = field
    ET.SubElement(collection, "FILTER").text = name
    ET.SubElement(collection, "MAX").text = "2"
    ET.SubElement(message, "SYSTEM", TYPE="Formulae", NAME=name).text = (
        f'$GUID = "{deleted}" OR $GUID = "{cancelled}"'
    )
    return doc


def prepare(base, folder):
    reference = synthetic_reference(base)
    definitions = {label: day_book(*dates) for label, dates in CASES.items()}
    definitions["deletion-control"] = deleted_voucher_control(base, reference)
    folder.mkdir(parents=True)
    for name, doc in definitions.items():
        ET.indent(doc)
        path = folder / f"{name}-request.xml"
        with path.open("xb") as output:
            ET.ElementTree(doc).write(output, encoding="utf-8", xml_declaration=True)
        print(name, hashlib.sha256(path.read_bytes()).hexdigest())


def compare(base, folder):
    reference = synthetic_reference(base)
    seen = {}
    for name, (start, end) in CASES.items():
        path = folder / f"{name}-response.xml"
        if path.stat().st_size > MAX_RESPONSE_BYTES:
            raise ValueError("Report exceeds the qualification response ceiling")
        expected = {key: row for key, row in reference.items()
                    if start.strftime("%Y%m%d") <= row[3] <= end.strftime("%Y%m%d")}
        rows = voucher_rows(path)
        if rows != expected or seen.keys() & rows.keys():
            raise ValueError(f"{name} differs from the independently verified voucher identities, revisions or scope")
        seen.update(rows)
    if seen != reference:
        raise ValueError("Adjacent report partitions do not cover the saved baseline")
    print("Exact 3 / 0 / 1 synthetic partitions match the saved reference")
    path = folder / "deletion-control-response.xml"
    if path.stat().st_size > MAX_RESPONSE_BYTES:
        raise ValueError("Deletion control exceeds the qualification response ceiling")
    doc = read_xml(path)
    collection = doc.find("BODY/DATA/COLLECTION")
    if doc.findtext("HEADER/STATUS") != "1" or collection is None or doc.find(".//LINEERROR") is not None:
        raise ValueError("Deletion control returned no acknowledged collection")
    expected_deleted, expected_cancelled = deletion_identities(base, reference)
    expected_flags = {expected_deleted: ("yes", None), expected_cancelled: ("no", "yes")}
    observed = set()
    deletion_marker = ""
    for row in collection.findall(".//VOUCHER"):
        guid = (row.findtext("GUID") or "").strip().casefold()
        master = (row.findtext("MASTERID") or "").strip()
        key = (guid, int(master)) if master.isdigit() else (guid, None)
        if key not in expected_flags:
            raise ValueError("Unexpected identity or MasterID in the exact deletion control")
        deleted, cancelled = expected_flags[key]
        if (key in observed or (row.findtext("ISDELETED") or "").strip().casefold() != deleted
                or (cancelled and (row.findtext("ISCANCELLED") or "").strip().casefold() != cancelled)):
            raise ValueError("Deletion and cancellation lack distinct, exact positive provider evidence")
        marker = (row.findtext("ALTERID") or "").strip()
        if key == expected_cancelled and marker != reference[guid][2]:
            raise ValueError("The cancelled voucher revision differs from the saved reference")
        if key == expected_deleted:
            deletion_marker = marker
        observed.add(key)
    if expected_cancelled not in observed:
        raise ValueError("Deletion control omitted the known cancelled voucher")
    if expected_deleted in observed:
        marker = deletion_marker if deletion_marker.isdigit() and int(deletion_marker) > 0 else "unavailable"
        print(f"The saved D01 identity was reported deleted. Reported AlterID {marker}")
    else:
        print("D01 is absent from this response and its retirement remains unqualified")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("prepare", "compare"))
    parser.add_argument("synthetic_root", type=Path)
    parser.add_argument("folder", type=Path)
    args = parser.parse_args()
    (prepare if args.mode == "prepare" else compare)(args.synthetic_root, args.folder)
