"""Shared price-wise invoice projection used by review and outbound sync."""
from copy import deepcopy
from decimal import Decimal, ROUND_HALF_UP
import json

CENT = Decimal("0.01")


def money(value):
    return Decimal(str(value or 0)).quantize(CENT, rounding=ROUND_HALF_UP)


def group_invoice_items(items):
    grouped = {}
    for source in items or []:
        item = deepcopy(source)
        rate = Decimal(str(item.get("item_price") or 0))
        pieces = int(item.get("quantity") or 0) * int(item.get("piece_count") or 1)
        gst_rate = item.get("gst_rate")
        cess_rate = item.get("cess_rate")
        gst_rate = Decimal(str(gst_rate)) if gst_rate not in (None, "") else None
        cess_rate = Decimal(str(cess_rate)) if cess_rate not in (None, "") else None
        mapping = (
            str(item.get("verified_tally_stock_identity") or ""),
            str(item.get("hsn") or ""), str(item.get("unit") or ""),
        )
        sales_ledger = str(item.get("sales_ledger") or "")
        discount = Decimal(str(item.get("discount") or 0))
        key = (
            rate,
            "" if gst_rate is None else str(gst_rate),
            "" if cess_rate is None else str(cess_rate),
            mapping,
            sales_ledger,
            tuple(str(item.get(k) or "") for k in ("cgst_rate", "sgst_rate", "igst_rate")),
            tuple(str(item.get(k) or "") for k in (
                "gst_treatment", "supply_classification", "discount_treatment",
                "tally_stock_item_name", "sales_ledger_id", "inventory_group_id", "inventory_group_name",
            )),
            discount != 0,
            json.dumps([item.get("accounting_allocations"), item.get("tax_allocations")],
                       sort_keys=True, default=str),
        )
        line = grouped.setdefault(key, {
            "rate": rate, "quantity_pieces": 0, "amount": Decimal(0),
            "tax": Decimal(0), "discount": Decimal(0), "original_items": [],
            "stock_item_description": item.get("stock_item_description", ""),
            "verified_tally_stock_identity": mapping[0],
            "tally_stock_item_name": item.get("tally_stock_item_name") or mapping[0],
            "hsn": mapping[1], "unit": mapping[2],
            "stock_mapping_status": item.get("stock_mapping_status", "MAPPING_REQUIRED"),
            "stock_master_id": item.get("stock_master_id"),
            "stock_master_configuration_id": item.get("stock_master_configuration_id"),

            "gst_rate": None if gst_rate is None else str(gst_rate),
            "cgst_rate": item.get("cgst_rate"),
            "sgst_rate": item.get("sgst_rate"),
            "igst_rate": item.get("igst_rate"),
            "cess_rate": None if cess_rate is None else str(cess_rate),
            "sales_ledger": sales_ledger,
            "mapping_conflict": False,
        })
        if mapping != (line["verified_tally_stock_identity"], line["hsn"], line["unit"]):
            line["mapping_conflict"] = True
        if item.get("stock_mapping_status") != "VERIFIED":
            line["stock_mapping_status"] = "MAPPING_REQUIRED"
        if "state_cess_rate" in item:
            line["state_cess_rate"] = item["state_cess_rate"]
        line["quantity_pieces"] += pieces
        line["amount"] += money(rate * pieces)
        line["tax"] += Decimal(str(item.get("tax") or 0))
        line["discount"] += Decimal(str(item.get("discount") or 0))
        item.update(quantity_pieces=pieces, line_total=str(money(rate * pieces)))
        line["original_items"].append(item)
    result = []
    for key in sorted(grouped):
        line = grouped[key]
        for field in ("rate", "amount", "tax", "discount"):
            line[field] = str(line[field])
        result.append(line)
    return result


def applicable_tax_ledgers(config, supplier_code, customer_code, treatment):
    """Select the configured local or interstate ledgers; never invent a rate."""
    if str(treatment).upper() in {"EXEMPT", "NIL"}:
        return []
    intra = str(supplier_code).zfill(2) == str(customer_code).zfill(2)
    selected = []
    for entry in config.get("tax_ledgers") or []:
        kind = str(entry.get("kind") or "").upper()
        if (intra and kind in {"CGST", "SGST", "UTGST"}) or (not intra and kind == "IGST"):
            selected.append(deepcopy(entry))
    return selected
