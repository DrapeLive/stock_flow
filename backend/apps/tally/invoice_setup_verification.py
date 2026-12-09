"""Read-only verification of a selected Optional GST Item Invoice setup."""

from datetime import datetime, timedelta
from decimal import Decimal, InvalidOperation
from hashlib import sha256
from json import dumps
from xml.etree import ElementTree

from django.utils import timezone
from rest_framework.exceptions import NotFound, PermissionDenied, ValidationError

from . import fleet
from .invoicing import group_invoice_items, money
from .master_sync import require_actual, require_actual_database
from .models import TallyCompanyConnection, TallyFleetState, TallyLedger, TallyManagementAudit, TallyVoucherType
from .operating_scope import operational_connections
from .scheduling import WorkBlocked, active_provider_work, active_request_administrator, claimed_work
from .services import installed_gst_item_pilot, installed_optional_runtime, tax_ledger_classification
from .stock_mapping import master_record_id, piece_unit, valid_hsn


REQUEST = "INVOICE_SETUP_CHECK_REQUESTED"
RESULT = "INVOICE_SETUP_CHECK_RESULT"
SLOT = "invoice_setup_check"
ACTIONS = {"claim_invoice_setup_check", "report_invoice_setup_check"}
MAX_AGE = timedelta(minutes=5)


def available(context):
    connection = operational_connections(context.brand_id, context=context).first()
    return bool(connection and installed_optional_runtime(connection))


def _config_digest(connection):
    return sha256(dumps(connection.accounting_config or {}, sort_keys=True).encode()).hexdigest()


def _entry(connection):
    runtime = installed_optional_runtime(connection)
    state = fleet.state_for(connection) if runtime else None
    if not state or not fleet.current_credential(state):
        raise WorkBlocked("Pair the Windows connector before verifying the invoice setup.")
    owner = runtime["installation"]
    entry = state.installations.get(owner, {})
    if not entry.get("paired") or entry.get("revoked"):
        raise WorkBlocked("The approved Windows connector is unavailable.")
    return state, owner, entry, runtime


def _expectations(order, connection, context, sales_id, voucher_id, class_name):
    from .dispatch_readiness import _approved_voucher_classes, _partial_dispatch_checkpoints
    from .gst import validate_customer_gst
    from .services import resolve_supplier_registration, sales_ledger_classification

    baseline = require_actual_database()
    config = connection.accounting_config or {}
    checkpoints = _partial_dispatch_checkpoints(connection, context)
    stock = master_record_id(config.get("invoice_stock_catalog_id"), connection.dataset_observed_guid)
    checkpoint = checkpoints.get("stock_masters")
    record = checkpoint.evidence["records"].get(stock) if checkpoint and stock else None
    if ((config.get("invoice_representation"), config.get("invoice_tax_mode")) != ("INVENTORY", "NORMAL_GST")
            or not record or stock.replace("-", "") not in checkpoint.evidence["usable"]):
        raise ValidationError("Select an imported Tally stock item and Item Invoice in Invoice Setup.")
    voucher = TallyVoucherType.objects.filter(connection=connection, pk=voucher_id).first()
    sales = TallyLedger.objects.filter(connection=connection, pk=sales_id).select_related("parent_group").first()
    if not voucher or not sales or not sales.parent_group_id or sales_ledger_classification(sales) != "eligible":
        raise ValidationError("Select an imported Sales voucher type and Sales ledger.")
    classes = [row for row in _approved_voucher_classes(context, voucher)
               if (row["name"], row["sales_ledger"]) == (class_name, sales.name)]
    if len(classes) != 1:
        raise ValidationError("Select a GST class with an approved Sales ledger for this voucher type.")
    approved = baseline.get("invoice_setup_reference") or {}
    references = [row for row in approved.get("vouchers", [])
                  if (row["voucher"], row["sales_ledger"], row["voucher_class"])
                  == (voucher.external_id, sales.external_id, class_name)]
    if (len(references) != 1 or approved.get("epoch") != baseline["epoch"]
            or approved.get("company_guid") != baseline["company_guid"]):
        raise ValidationError("This voucher class has no qualified GST ledger allocation for this company.")
    taxes = []
    for row in references[0]["taxes"]:
        candidates = list(TallyLedger.objects.filter(
            connection=connection, external_id=row["ledger"],
        ).select_related("parent_group")[:2])
        if len(candidates) != 1 or not candidates[0].parent_group_id or not tax_ledger_classification(candidates[0]):
            raise ValidationError("A GST ledger required by this voucher class is unavailable.")
        ledger = candidates[0]
        taxes.append({**row, "name": ledger.name, "parent": ledger.parent_group.name})
    if sorted(row["name"] for row in taxes) != classes[0]["tax_ledgers"]:
        raise ValidationError("The verified class and imported GST ledgers differ.")
    _, place, supply, treatment, errors = validate_customer_gst(order.customer)
    supplier = resolve_supplier_registration(connection, config)["state_code"]
    if (errors or not place or not supplier or supply != "DOMESTIC" or treatment != "TAXABLE"
            or {row["kind"] for row in taxes} != ({"CGST", "SGST"} if place == supplier else {"IGST"})):
        raise ValidationError("Select the GST class that matches this customer's place of supply and GST registration.")
    return {
        "order": order.pk, "epoch": baseline["epoch"], "revision": context.provenance,
        "date": timezone.localdate().isoformat(), "stock": {"id": stock, "name": record["name"], "unit": record["unit"]},
        "voucher": {"id": voucher.external_id, "name": voucher.name, "class": class_name},
        "sales": {"id": sales.external_id, "name": sales.name, "parent": sales.parent_group.name},
        "taxes": taxes, "config": _config_digest(connection),
    }


def queue(order, context, actor, sales_id, voucher_id, class_name):
    if order.status not in ("PACKED", "PENDING", "DISPATCHED") or context.mode != "TALLY":
        raise ValidationError("This order cannot be verified in Tally.")
    connection = operational_connections(context.brand_id, context=context).select_for_update(of=("self",)).first()
    if connection is None or not active_request_administrator(actor.pk, context.brand_id):
        raise PermissionDenied("An active Tally workspace administrator is required.")
    expected = _expectations(order, connection, context, sales_id, voucher_id, class_name)
    state, owner, _, _ = _entry(connection)
    state = TallyFleetState.objects.select_for_update().get(pk=state.pk)
    entry = state.installations[owner]
    fleet.prevent_new(connection)
    if pending := entry.get(SLOT):
        original = _request(state, pending)
        if original.created_at >= timezone.now() - MAX_AGE:
            if original.details["expected"] != expected:
                raise WorkBlocked("Finish the pending Tally verification before checking another selection.")
            return read(order, context, original.pk)
    if any(item.get("window", {}).get(SLOT) for item in state.installations.values()):
        raise WorkBlocked("The original verification window requires provider recovery.")
    work = fleet.audit(state, REQUEST, actor, expected=expected, installation=owner)
    entry[SLOT] = work.pk
    state.save(update_fields=["installations"])
    return {"request": work.pk, "status": "QUEUED"}


def _request(state, pk):
    return TallyManagementAudit.objects.get(pk=pk, connection_id=state.connection_id,
                                           company_id=state.scope["brand"], action=REQUEST)


def read(order, context, pk):
    work = TallyManagementAudit.objects.filter(
        pk=pk, company_id=context.brand_id, action=REQUEST, connection__dataset_id=context.dataset_id,
        details__expected__order=order.pk, details__expected__revision=context.provenance,
    ).select_related("connection").first()
    if work is None:
        raise NotFound("This verification belongs to a different order or workspace.")
    result = TallyManagementAudit.objects.filter(
        connection=work.connection, company_id=context.brand_id, action=RESULT, details__request=work.pk,
    ).order_by("-pk").first()
    if result:
        if result.details["result"]["status"] == "VERIFIED" and (
                work.details["expected"]["date"] != timezone.localdate().isoformat()
                or work.details["expected"]["config"] != _config_digest(work.connection)):
            return {"request": work.pk, "status": "FAILED", "message": "The invoice date or setup changed. Verify again."}
        return {"request": work.pk, **result.details["result"]}
    state, owner, entry, _ = _entry(work.connection)
    if entry.get(SLOT) != work.pk or work.details.get("installation") != owner:
        return {"request": work.pk, "status": "FAILED", "message": "The connector enrollment changed. Verify again."}
    return {"request": work.pk, "status": "READING" if entry.get("window", {}).get(SLOT) == work.pk else "QUEUED"}


def shipment_invoice_preview(order, context, readiness, shipment, subtotal, sales_id, voucher_id, class_name):
    """Project the recorded shipment using the exact completed provider check."""
    from .dispatch_readiness import customer_association_ready, dispatch_freshness_policy

    if not class_name or not readiness.get("connection_id"):
        return None
    connection = operational_connections(context.brand_id, context=context).filter(pk=readiness["connection_id"]).first()
    if not connection or not installed_optional_runtime(connection) or not customer_association_ready(order.customer, connection):
        return None
    config = connection.accounting_config or {}
    if config.get("sync_intent") != "OPTIONAL" or config.get("optional_voucher_enabled") is not True:
        return None
    try:
        state, owner, _, _ = _entry(connection)
        expected = _expectations(order, connection, context, sales_id, voucher_id, class_name)
    except (PermissionDenied, ValidationError, WorkBlocked):
        return None
    work = TallyManagementAudit.objects.filter(
        company_id=context.brand_id, connection=connection, action=REQUEST,
        details__scope=fleet.public_scope(state), details__expected=expected, details__installation=owner,
    ).order_by("-pk").first()
    if not work:
        return None
    result = TallyManagementAudit.objects.filter(
        company_id=context.brand_id, connection=connection, action=RESULT,
        details__scope=fleet.public_scope(state), details__request=work.pk, details__installation=owner,
    ).order_by("-pk").values_list("details__result", flat=True).first()
    if not result or result["status"] != "VERIFIED":
        return None

    selected = {**config, "sales_ledger_id": sales_id, "voucher_type_id": voucher_id, "voucher_class": class_name}
    execution = installed_gst_item_pilot(connection, selected, party_ledger=order.customer.tally_ledger)
    requirements = _sending_requirements(readiness["blocking"], execution, dispatch_freshness_policy(context))
    taxes = [
        {"ledger": row["name"], "rate": row["rate"], "amount": str(money(subtotal * Decimal(row["rate"]) / 100))}
        for row in expected["taxes"]
    ]
    total_tax = sum((Decimal(row["amount"]) for row in taxes), Decimal("0.00"))
    return {
        **{key: result[key] for key in ("date", "checked_at", "item", "hsn", "unit", "gst_rate")},
        "voucher_type": expected["voucher"]["name"], "voucher_class": class_name,
        "sales_ledger": expected["sales"]["name"], "taxes": taxes, "tax": str(total_tax),
        "total": str(money(subtotal + total_tax)),
        "lines": [
            {key: line[key] for key in ("rate", "quantity_pieces", "amount")}
            for line in group_invoice_items(shipment)
        ],
        "sending_requirements": requirements,
    }


def _sending_requirements(blocking, execution, policy):
    # The live check supplies preview facts only. Execution still requires all of its own evidence.
    requirements = []
    if not execution:
        requirements.append("The selected item and GST class need an approved Optional Item Invoice sending profile.")
    if not policy:
        requirements.append("The test workspace needs an evidence age policy for invoice sending.")
    execution_codes = {
        "accounting_config_unverified", "tax_ledger_unverified", "voucher_class_allocations_mismatch",
        "category_mapping_missing", "stock_mapping_incomplete", "stock_master_missing_from_current_sync",
        "gst_rate_not_extracted", "voucher_inventory_capability_unverified", "optional_capability_unverified",
    }
    for issue in blocking:
        code = issue["code"]
        if not policy and code == "verification_policy_unavailable":
            continue
        if not execution and code in execution_codes:
            continue
        if not execution and code == "verification_missing" and issue.get("evidence") in {"master_sync", "stock_master"}:
            continue
        if code == "tally_stock_deduction_not_allowed":
            requirements.append("An administrator must approve the effect on Tally stock before sending.")
        else:
            requirements.append(issue["message"])
    return list(dict.fromkeys(requirements))


def pending(state, owner):
    return bool(not state.pause and state.installations[owner].get(SLOT)
                and not any(item.get("window") for item in state.installations.values()))


def _finish(state, owner, pk, outcome):
    fleet.audit(state, RESULT, request=pk, installation=owner, result=outcome)
    entry = state.installations[owner]
    if entry.get(SLOT) == pk:
        entry.pop(SLOT)
    state.save(update_fields=["installations"])


def close_interrupted(state, owner, window):
    pk = window.get(SLOT)
    if pk and state.installations[owner].get(SLOT) == pk:
        _finish(state, owner, pk, {"status": "FAILED", "message": "The read was interrupted. Verify again."})


def connector_action(state, owner, request):
    connection = state.connection
    approved = require_actual(connection, request.auth)
    runtime = installed_optional_runtime(connection)
    if not runtime or runtime["installation"] != owner:
        raise PermissionDenied("Only the paired verification connector may perform this read.")
    action = request.data["action"]
    fleet.require_window(state, owner, request, admitted=action == "report_invoice_setup_check")
    entry = state.installations[owner]
    window = entry["window"]
    pk = entry.get(SLOT)
    if action == "claim_invoice_setup_check":
        if not pk:
            return {"check": None}
        if (any(key in window for key in (SLOT, "master_request", "optional_invoice"))
                or any(value.get("window") for key, value in state.installations.items() if key != owner)
                or active_provider_work(connection) or claimed_work(connection)):
            raise WorkBlocked("Wait for the current Tally operation to finish.")
        work = _request(state, pk)
        expected = work.details["expected"]
        if (work.details.get("installation") != owner or expected["epoch"] != approved["epoch"]
                or work.created_at < timezone.now() - MAX_AGE or expected["config"] != _config_digest(connection)
                or expected["date"] != timezone.localdate().isoformat()
                or not active_request_administrator(work.actor_id, connection.company_id)):
            _finish(state, owner, pk, {"status": "FAILED", "message": "The verification request expired. Verify again."})
            return {"check": None}
        window[SLOT] = pk
        state.save(update_fields=["installations"])
        return {"check": {"request": pk, **expected, **{key: approved[key] for key in ("company", "company_guid", "endpoint")},
                          "data_directory": runtime["data_directory"], "provider_version": runtime["provider_version"]}}
    if not pk or type(request.data.get("request")) is not int or pk != request.data["request"] or window.get(SLOT) != pk:
        raise PermissionDenied("The original verification request and provider window are required.")
    work = _request(state, pk)
    evidence = request.data.get("evidence")
    if evidence is None:
        busy = request.data.get("provider_busy") is True
        outcome = {"status": "PROVIDER_BUSY" if busy else "FAILED", "message": (
            "Tally may still be processing. Use Test Connection in the Windows connector after Tally responds."
            if busy else "Tally could not return the exact selected masters. Check the connected company and retry.")}
    else:
        try:
            expected = work.details["expected"]
            if (expected["date"] != timezone.localdate().isoformat() or expected["epoch"] != approved["epoch"]
                    or expected["config"] != _config_digest(connection)
                    or not active_request_administrator(work.actor_id, connection.company_id)):
                raise ValueError("The invoice date, setup or authorization changed. Verify again.")
            observed = verify_evidence(expected, evidence)
            outcome = {"status": "VERIFIED", **observed}
        except ValueError as error:
            outcome = {"status": "FAILED", "message": str(error)}
        except (InvalidOperation, ElementTree.ParseError):
            outcome = {"status": "FAILED", "message": "Tally returned incomplete numeric or XML evidence."}
    _finish(state, owner, pk, outcome)
    return {"status": outcome["status"]}


def _value(row, tag):
    fields = row.findall(tag)
    if len(fields) > 1:
        raise ValueError("Tally returned ambiguous accounting fields.")
    return (fields[0].text or "").strip() if fields else ""


def _active(item, tag, until):
    try:
        dated = [(datetime.strptime(_value(row, "APPLICABLEFROM"), "%Y%m%d").date(), row)
                 for row in item.findall(tag) if len(row)]
    except ValueError:
        raise ValueError("Tally returned an invalid effective date.") from None
    dates = [date for date, _ in dated if date <= until]
    rows = [row for date, row in dated if dates and date == max(dates)]
    if len(rows) != 1:
        raise ValueError("Tally did not provide a unique effective HSN or GST entry for this invoice date.")
    return rows[0]


def _xml(evidence, key, tag):
    raw = evidence.get(key)
    if not isinstance(raw, str) or not 1 <= len(raw) <= 262144 or "<!" in raw:
        raise ValueError("Tally returned missing or oversized invoice setup evidence.")
    root = ElementTree.fromstring(raw)
    if root.tag != tag:
        raise ValueError("Tally returned a different invoice setup record.")
    return root


def _identity(row, expected):
    if (_value(row, "GUID").casefold(), (row.get("NAME") or _value(row, "NAME")).strip()) != (
        expected["id"], expected["name"],
    ):
        raise ValueError("A Tally master’s identity or name changed. Refresh the imported masters.")


def verify_evidence(expected, evidence):
    if not isinstance(evidence, dict) or evidence.keys() != {"stock", "voucher", "ledgers"}:
        raise ValueError("The connector returned incomplete invoice setup evidence.")
    stock = _xml(evidence, "stock", "STOCKITEM")
    _identity(stock, expected["stock"])
    unit = _value(stock, "BASEUNITS")
    if unit != expected["stock"]["unit"] or not piece_unit(unit):
        raise ValueError("The imported item and Tally do not have the same piece-compatible unit.")
    until = datetime.strptime(expected["date"], "%Y-%m-%d").date()
    active_hsn = _active(stock, "HSNDETAILS.LIST", until)
    hsn = _value(active_hsn, "HSNCODE")
    if not valid_hsn(hsn) or _value(active_hsn, "SRCOFHSNDETAILS") != "Specify Details Here":
        raise ValueError("Tally did not provide an explicit item HSN/SAC for the invoice date.")
    gst = _active(stock, "GSTDETAILS.LIST", until)
    states = [row for row in gst.findall("STATEWISEDETAILS.LIST") if len(row)]
    if (_value(gst, "SRCOFGSTDETAILS"), _value(gst, "TAXABILITY"), _value(gst, "CALCULATIONTYPE")) != (
        "Specify Details Here", "Taxable", "On Value",
    ) or len(states) != 1 or _value(states[0], "STATENAME") != "Any":
        raise ValueError("Tally returned an inherited or state-specific GST rule that needs accounting review.")
    heads = {"CGST": "CGST", "SGST/UTGST": "SGST", "IGST": "IGST", "Cess": "cess", "State Cess": "state_cess"}
    rates = {}
    for row in states[0].findall("RATEDETAILS.LIST"):
        if not len(row):
            continue
        head = _value(row, "GSTRATEDUTYHEAD")
        key = heads.get(head)
        rate = Decimal(_value(row, "GSTRATE"))
        if (not key or key in rates or not rate.is_finite() or not 0 <= rate <= 100
                or Decimal(_value(row, "GSTRATEPERUNIT")) != 0
                or _value(row, "GSTRATEVALUATIONTYPE").lstrip("\x04") != ("Not Applicable" if head == "Cess" else "Based on Value")):
            raise ValueError("Tally returned ambiguous or unsupported GST and cess rules.")
        rates[key] = rate
    if rates.keys() != set(heads.values()) or rates["cess"] or rates["state_cess"] or rates["CGST"] + rates["SGST"] != rates["IGST"]:
        raise ValueError("Tally did not confirm the complete GST split and zero cess for this item.")
    if any(rates[row["kind"]] != Decimal(row["rate"]) for row in expected["taxes"]):
        raise ValueError("The GST rate effective on the invoice date differs from the selected voucher class.")

    voucher = _xml(evidence, "voucher", "VOUCHERTYPE")
    _identity(voucher, expected["voucher"])
    classes = [row for row in voucher.findall("VOUCHERCLASSLIST.LIST")
               if _value(row, "CLASSNAME") == expected["voucher"]["class"]]
    if len(classes) != 1 or _value(voucher, "PARENT") != "Sales" or _value(voucher, "NUMBERINGMETHOD") != "Automatic":
        raise ValueError("The selected Sales type or GST class changed in Tally.")
    sales = [row for row in classes[0].findall("LEDGERFORINVENTORYLIST.LIST") if len(row)]
    taxes = sorted(_value(row, "NAME") for row in classes[0].findall("LEDGERENTRIESLIST.LIST")
                   if _value(row, "METHODTYPE") == "GST")
    if (len(sales) != 1 or _value(sales[0], "NAME") != expected["sales"]["name"]
            or Decimal(_value(sales[0], "CLASSRATE")) != 100 or taxes != sorted(row["name"] for row in expected["taxes"])):
        raise ValueError("The Sales or GST ledger allocation changed in the selected Tally class.")
    ledger_xml = _xml(evidence, "ledgers", "LEDGERS")
    required = [expected["sales"], *({"id": row["ledger"], **row} for row in expected["taxes"])]
    ledger_rows = ledger_xml.findall("LEDGER")
    if len(ledger_rows) != len(required):
        raise ValueError("Tally did not return exactly the selected Sales and GST ledgers.")
    for ledger in required:
        rows = [row for row in ledger_rows if _value(row, "GUID").casefold() == ledger["id"]]
        if len(rows) != 1 or _value(rows[0], "PARENT") != ledger["parent"]:
            raise ValueError("A selected Sales or GST ledger changed its Tally group.")
        _identity(rows[0], ledger)
    return {"date": expected["date"], "item": expected["stock"]["name"], "unit": unit, "hsn": hsn,
            "voucher_class": expected["voucher"]["class"], "gst_rate": str(rates["IGST"]),
            "tax_ledgers": taxes, "checked_at": timezone.now().isoformat(),
            "sha256": {key: sha256(value.encode()).hexdigest() for key, value in evidence.items()}}
