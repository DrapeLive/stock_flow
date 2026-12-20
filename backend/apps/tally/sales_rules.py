"""Company Sales configuration. Imported identities and live checks govern its use."""

from datetime import date
from decimal import Decimal
from uuid import uuid4

from django.db.models import Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import serializers
from rest_framework.exceptions import ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.business.commercial_views import check_workspace
from apps.business.datasets import operating_context

from .gst import ZERO_TAX_TREATMENTS, validate_customer_gst
from .models import TallyCustomerSalesRule, TallyGstRegistration, TallyLedger, TallyManagementAudit, TallyVoucherType
from .operating_scope import AccountingAdminWriteMixin, operational_connections
from .permissions import IsTallyAdmin, admin_company


TAX_KINDS = {"INTRASTATE": {"CGST", "SGST"}, "INTERSTATE": {"IGST"}}
TREATMENTS = ("TAXABLE", "UNREGISTERED", "COMPOSITION", "EXEMPT", "NIL", "NON_GST")


class TaxInput(serializers.Serializer):
    ledger_id = serializers.IntegerField(min_value=1)
    kind = serializers.ChoiceField(choices=("CGST", "SGST", "IGST"))
    rate = serializers.DecimalField(max_digits=5, decimal_places=2, min_value=Decimal("0.01"), max_value=Decimal(100))


class RuleInput(serializers.Serializer):
    name = serializers.CharField(max_length=100)
    supply = serializers.ChoiceField(choices=tuple(TAX_KINDS))
    treatment = serializers.ChoiceField(choices=TREATMENTS)
    rate = serializers.DecimalField(max_digits=5, decimal_places=2, min_value=Decimal(0), max_value=Decimal(100))
    sales_ledger_id = serializers.IntegerField(min_value=1)
    voucher_type_id = serializers.IntegerField(min_value=1)
    voucher_class = serializers.CharField(max_length=100, allow_blank=True)
    invoice_representation = serializers.ChoiceField(choices=("ACCOUNTING", "INVENTORY"),
                                                     allow_null=True, required=False)
    taxes = TaxInput(many=True, max_length=2)
    registration_id = serializers.IntegerField(min_value=1, allow_null=True)
    starts_on = serializers.DateField(allow_null=True)
    ends_on = serializers.DateField(allow_null=True)
    enabled = serializers.BooleanField()

    def validate(self, values):
        if values["starts_on"] and values["ends_on"] and values["starts_on"] > values["ends_on"]:
            raise ValidationError("The end date must be on or after the start date.")
        taxes = values["taxes"]
        kinds = {tax["kind"] for tax in taxes}
        if (len(kinds) != len(taxes) or len({row["ledger_id"] for row in taxes}) != len(taxes)
                or kinds != (TAX_KINDS[values["supply"]] if values["rate"] else set())
                or sum(row["rate"] for row in taxes) != values["rate"]
                or (len(taxes) == 2 and taxes[0]["rate"] != taxes[1]["rate"])
                or bool(values["rate"]) == (values["treatment"] in ZERO_TAX_TREATMENTS)):
            raise ValidationError("The GST ledgers and rates must match the supply type, treatment and total GST rate.")
        return values


def _registrations(connection):
    return TallyGstRegistration.objects.filter(connection=connection, company_id=connection.company_id,
        is_active=True, verified_at__isnull=False).exclude(gstin="")


def _catalog(connection, context):
    from .dispatch_readiness import _dispatch_voucher_types, _observed_dispatch_vouchers
    from .services import sales_ledger_classification, tax_ledger_classification

    allocations = _observed_dispatch_vouchers(connection, context)
    # Include dispatch-eligible classless types alongside the observed class catalogue.
    approved_types = _dispatch_voucher_types(connection, context, catalog={})
    vouchers = TallyVoucherType.objects.filter(
        Q(pk__in=approved_types.values("pk")) | Q(external_id__in=allocations),
        connection=connection, company_id=context.brand_id, numbering_method__iexact="Automatic").order_by("name")
    ledgers = TallyLedger.objects.filter(connection=connection, company_id=context.brand_id).filter(
        Q(group_path__icontains="sales") | Q(group_path__icontains="income") |
        Q(parent_group__name__icontains="sales") | Q(parent_group__name__icontains="income") |
        Q(parent_group__name__icontains="duties") | Q(group_path__icontains="duties")
    ).select_related("parent_group").order_by("name", "pk")
    return {
        "sales_ledgers": [{"id": row.pk, "name": row.name} for row in ledgers if sales_ledger_classification(row) == "eligible"],
        "tax_ledgers": [{"id": row.pk, "name": row.name} for row in ledgers if tax_ledger_classification(row)],
        "voucher_types": [{"id": row.pk, "name": row.name, "item_invoice": row.is_inventory_voucher,
            "classes": [{"name": name, **(allocation or {"sales_ledger": "", "tax_ledgers": []})}
                        for name, allocation in allocations.get(row.external_id, {}).get("allocations", {}).items()]}
            for row in vouchers],
        "registrations": list(_registrations(connection).values("id", "name", "gstin", "state")),
    }


def scoped_config(connection, rule, *, catalog=None):
    """Project only the selected rule onto the existing invoice serializer's accounting format."""
    from .services import is_valid_gstin, sales_ledger_classification, tax_ledger_classification

    keys = [rule["sales_ledger_id"], *(tax["ledger_id"] for tax in rule["taxes"])]
    ledgers = TallyLedger.objects.filter(connection=connection, company_id=connection.company_id, pk__in=keys
                                        ).select_related("parent_group").in_bulk()
    sales = ledgers.get(rule["sales_ledger_id"])
    voucher = TallyVoucherType.objects.filter(connection=connection, company_id=connection.company_id,
        pk=rule["voucher_type_id"], numbering_method__iexact="Automatic").first()
    if (not sales or sales_ledger_classification(sales) != "eligible" or not voucher
            or any(not (ledger := ledgers.get(tax["ledger_id"])) or not tax_ledger_classification(ledger)
                   for tax in rule["taxes"])):
        raise ValidationError("Select the active company’s imported Sales voucher type, Sales ledger and GST ledgers.")
    taxes = [{**tax, "ledger": ledgers[tax["ledger_id"]].name} for tax in rule["taxes"]]
    mode = rule.get("invoice_representation") or connection.accounting_config.get("invoice_representation")
    if mode == "ACCOUNTING" and rule["voucher_class"]:
        raise ValidationError("Choose a voucher type without an Item Invoice class for Accounting Invoice mode.")
    if mode == "INVENTORY" and voucher.is_inventory_voucher is False:
        raise ValidationError("Choose a Sales voucher type that supports Item Invoices.")
    if catalog is not None:
        voucher_option = next((row for row in catalog["voucher_types"] if row["id"] == voucher.pk), {})
        cls = next((row for row in voucher_option.get("classes", []) if row["name"] == rule["voucher_class"]), None)
        # A known class may predate capture of zero-tax allocations. Preparation reads its exact allocation again.
        awaiting_zero_tax_evidence = cls and not cls["sales_ledger"] and rule["treatment"] in ZERO_TAX_TREATMENTS
        if not voucher_option or (rule["voucher_class"] and not awaiting_zero_tax_evidence and
                (not cls or cls["sales_ledger"] != sales.name or sorted(cls["tax_ledgers"]) != sorted(t["ledger"] for t in taxes))):
            raise ValidationError("The imported voucher class must allocate to the selected Sales and GST ledgers.")
        if mode == "INVENTORY" and Decimal(rule["rate"]) and not rule["voucher_class"]:
            raise ValidationError("Choose an imported GST voucher class for an Item Invoice.")
    config = {**connection.accounting_config, "sales_ledger_id": sales.pk, "sales_ledger": sales.name,
              "voucher_type_id": voucher.pk, "voucher_type": voucher.name, "voucher_class": rule["voucher_class"],
              "optional_voucher_type_id": voucher.pk, "optional_voucher_name": voucher.name, "tax_ledgers": taxes}
    config.setdefault("invoice_tax_mode", "NORMAL_GST")
    if mode:
        config["invoice_representation"] = mode
    if mode == "ACCOUNTING":
        # The verified layout applies to its original voucher type and representation.
        config["accounting_voucher_verified"] = bool(
            connection.accounting_config.get("invoice_representation") == "ACCOUNTING"
            and connection.accounting_config.get("voucher_type_id") == voucher.pk
            and connection.accounting_config.get("accounting_voucher_verified"))
    reg_id = rule["registration_id"] or config.get("gst_registration_id")
    if reg_id:
        registration = _registrations(connection).filter(pk=reg_id).first()
        if not registration or not is_valid_gstin(registration.gstin):
            raise ValidationError("Select a verified GST registration from this Tally company.")
        config.update(gst_registration_id=reg_id, supplier_gstin=registration.gstin,
                      supplier_state=registration.state, supplier_state_code=registration.gstin[:2])
    return config


def selection(rule):
    return (rule["sales_ledger_id"], rule["voucher_type_id"], rule["voucher_class"] or None)


def preferred_rule_id(connection, customer):
    if getattr(customer, "dataset_id", None) != getattr(connection, "dataset_id", None):
        return None
    if getattr(customer, "company_id", None) != getattr(connection, "company_id", None):
        return None
    return TallyCustomerSalesRule.objects.filter(connection=connection, customer=customer).values_list("rule_id", flat=True).first()


def remember_rule(connection, customer, rule):
    if (customer.dataset_id != connection.dataset_id or customer.company_id != connection.company_id
            or not any(row["id"] == rule["id"] for row in connection.sales_rules or [])):
        raise ValidationError("The customer's Sales rule belongs to another company or workspace.")
    preference, created = TallyCustomerSalesRule.objects.get_or_create(
        connection=connection, customer=customer, defaults={"rule_id": rule["id"]})
    if not created and preference.rule_id != rule["id"]:
        preference.rule_id = rule["id"]
        preference.save(update_fields=["rule_id", "updated_at"])


def requested_rule_id(data):
    value = data.get("sales_rule_id")
    if value is not None and (not isinstance(value, str) or not value or len(value) > 64):
        raise ValidationError({"sales_rule_id": "Select a saved Sales rule."})
    return value


def eligible_rules(connection, customer, day, *, rates=None, pending_item_rates=False):
    """Return compatible rules, keeping the supply and effective item-rate checks."""
    from .services import is_valid_gstin

    if connection.sales_rules is None:
        return []
    _, place, supply, treatment, errors = validate_customer_gst(customer)
    treatment = customer.gst_treatment or treatment
    if errors or supply != "DOMESTIC" or not place:
        if "regular_customer_requires_gstin" in errors:
            raise ValidationError("This customer is marked Regular in Tally and has no GSTIN. Correct the customer’s GST registration in Tally and sync the ledger.")
        if not errors and supply == "DOMESTIC":
            raise ValidationError("The imported customer has no place of supply. Set its GST place of supply in Tally and sync the ledger.")
        raise ValidationError("Set the customer’s verified GST details and place of supply before preparing the invoice.")
    # Registration and taxability are separate: a normal taxable rule also serves an unregistered buyer.
    # A zero-tax rule still needs verified item taxability at preparation; never derive it from blank GSTIN.
    treatments = {treatment, "TAXABLE"}
    treatments.update(ZERO_TAX_TREATMENTS)
    effective = [rule for rule in connection.sales_rules if rule["enabled"] and rule["treatment"] in treatments
        and (not rule["starts_on"] or date.fromisoformat(rule["starts_on"]) <= day)
        and (not rule["ends_on"] or day <= date.fromisoformat(rule["ends_on"]))]
    default_registration = connection.accounting_config.get("gst_registration_id")
    registration_ids = {rule["registration_id"] or default_registration for rule in effective}
    registrations = _registrations(connection).filter(effective_from__lte=day).in_bulk(
        registration_ids - {None})
    jurisdictions = {
        pk: "INTRASTATE" if place == registration.gstin[:2] else "INTERSTATE"
        for pk, registration in registrations.items() if is_valid_gstin(registration.gstin)
    }
    if effective and not jurisdictions:
        raise ValidationError("Select a verified supplier GST registration in Invoice Setup.")
    candidates = [rule for rule in effective
                  if rule["supply"] == jurisdictions.get(rule["registration_id"] or default_registration)]
    rates_by_supply = dict.fromkeys(TAX_KINDS, rates)
    rate_conflict = False
    if rates is None and candidates and (stock_id := connection.accounting_config.get("invoice_stock_master_id")):
        from .models import TallyStockMaster
        from .services import resolve_gst_rate_for_invoice

        item = TallyStockMaster.objects.filter(pk=stock_id, connection=connection, verified_at__isnull=False).first()
        if item:
            for jurisdiction in {rule["supply"] for rule in candidates if (rule.get("invoice_representation")
                    or connection.accounting_config.get("invoice_representation")) != "ACCOUNTING"}:
                evidence = [resolve_gst_rate_for_invoice(connection, item, day, component, supply, place)
                            for component in sorted(TAX_KINDS[jurisdiction])]
                if any(conflict for _, conflict in evidence):
                    rates_by_supply[jurisdiction] = set()
                    rate_conflict = True
                elif all(rate is not None for rate, _ in evidence):
                    rates_by_supply[jurisdiction] = {sum(rate for rate, _ in evidence)}
    def rate_matches(rule):
        mode = rule.get("invoice_representation") or connection.accounting_config.get("invoice_representation")
        # A Nil Rated Item Invoice can source GST from its Sales ledger.
        # Keep it in the preparation list so Tally can prove the effective source.
        if (pending_item_rates and rates is None and mode == "INVENTORY"
                and rule["treatment"] == "NIL" and not rule["voucher_class"]):
            return True
        # Accounting Invoices get their tax treatment from the Sales ledger rather than the default stock item.
        verified_rates = rates if mode == "ACCOUNTING" else rates_by_supply[rule["supply"]]
        return (verified_rates == {Decimal(rule["rate"])} or verified_rates is None
                and (pending_item_rates or rule["treatment"] not in ZERO_TAX_TREATMENTS))

    candidates = [rule for rule in candidates if rate_matches(rule)]
    if not candidates:
        if rate_conflict:
            raise ValidationError("Verify the conflicting effective GST rates for the mapped Tally item.")
        raise ValidationError("Add or enable a Sales rule that matches the supplier registration, place of supply and item GST rate.")
    return candidates


def resolve(connection, customer, day, *, rates=None, context=None, rule_id=None, eligible=None, pending_item_rates=False):
    if connection.sales_rules is None:
        if rule_id is not None:
            raise ValidationError("This company has no saved Sales rules.")
        return None
    candidates = eligible if eligible is not None else eligible_rules(
        connection, customer, day, rates=rates, pending_item_rates=pending_item_rates,
    )
    # Explicit selections and persisted preferences always use the saved rule as configured,
    # without the older independent customer ledger/voucher override.
    if rule_id is not None:
        selected = next((rule for rule in candidates if rule["id"] == rule_id), None)
        if not selected:
            raise ValidationError("The selected or saved Sales rule is disabled, unavailable or incompatible. Select another Sales rule.")
        return selected
    if context is not None and getattr(connection, "pk", None):
        preferred = preferred_rule_id(connection, customer)
        if saved := next((rule for rule in candidates if rule["id"] == preferred), None):
            return saved
    if len(candidates) == 1:
        return candidates[0]
    raise ValidationError("More than one Sales rule matches. Select the Sales rule for this invoice.")


def order_selection(context, order, supplied, *, connection=None, rule_id=None):
    if connection is None and context.mode == "TALLY":
        connection = operational_connections(context.brand_id, context=context).first()
    if not connection or connection.sales_rules is None:
        if rule_id is not None:
            raise ValidationError("The chosen Sales rule is outside this workspace.")
        return supplied
    # Selection is provisional. Dispatch readiness verifies the chosen shipment lines.
    rule = resolve(connection, order.customer, timezone.localdate(), context=context, rule_id=rule_id,
                   pending_item_rates=True)
    selected = selection(rule)
    if any(value is not None and value != expected for value, expected in zip(supplied, selected)):
        raise ValidationError("The selection conflicts with the Sales rule for this shipment. Use its saved Sales settings.")
    return selected


def overlaps(rule, other):
    return (rule["id"] != other["id"] and rule["enabled"] and other["enabled"]
            and (rule["supply"], rule["treatment"], Decimal(rule["rate"])) ==
                (other["supply"], other["treatment"], Decimal(other["rate"]))
            and (rule["registration_id"] == other["registration_id"] or None in (rule["registration_id"], other["registration_id"]))
            and (not rule["starts_on"] or not other["ends_on"] or rule["starts_on"] <= other["ends_on"])
            and (not other["starts_on"] or not rule["ends_on"] or other["starts_on"] <= rule["ends_on"]))


class SalesRulesView(AccountingAdminWriteMixin, APIView):
    permission_classes = [IsTallyAdmin]

    def _connection(self, request, pk, *, write=False):
        company = admin_company(request)
        context = self._commercial_locked if write else operating_context(company.pk)
        check_workspace(request, context)
        records = operational_connections(company.pk, context=context)
        return context, get_object_or_404(records.select_for_update(of=("self",)) if write else records, pk=pk)

    def get(self, request, pk):
        context, connection = self._connection(request, pk)
        catalog = _catalog(connection, context)
        from .invoice_class_qualification import current
        from .company_onboarding import active_scope, enabled

        scope = active_scope(connection) if enabled() else None
        rules = []
        for rule in connection.sales_rules or []:
            status = "DISABLED" if not rule["enabled"] else "CHECK_ON_INVOICE"
            if rule["enabled"] and scope and rule["voucher_class"]:
                try:
                    config = scoped_config(connection, rule)
                    review = (current(connection, context, scope, selection(rule), config_override=config)
                              or current(connection, context, scope, selection(rule)))
                    if review and {(tax["name"], tax["kind"], Decimal(tax["rate"])) for tax in review["taxes"]} == {
                        (tax["ledger"], tax["kind"], Decimal(tax["rate"])) for tax in config["tax_ledgers"]
                    }:
                        status = "VERIFIED"
                except ValidationError:
                    pass
            rules.append({**rule, "verification": status})
        return Response({"rules": rules, "catalog": catalog, "default_registration_id": connection.accounting_config.get("gst_registration_id"),
                         "automatic": connection.auto_invoice_sync_enabled})

    def post(self, request, pk):
        return self._save(request, pk)

    def patch(self, request, pk, rule_id=None):
        if rule_id is None:
            return self._preferences(request, pk)
        return self._save(request, pk, rule_id)

    def _save(self, request, pk, rule_id=None):
        context, connection = self._connection(request, pk, write=True)
        rules = connection.sales_rules or []
        previous = next((rule for rule in rules if rule["id"] == rule_id), None)
        if rule_id and previous is None:
            raise ValidationError("Refresh Invoice Setup. This Sales rule no longer exists.")
        if previous and request.data == {"enabled": False}:
            rule = {**previous, "enabled": False}
        else:
            serializer = RuleInput(data=request.data)
            serializer.is_valid(raise_exception=True)
            rule = {**serializer.data, "id": rule_id or uuid4().hex}
            scoped_config(connection, rule, catalog=_catalog(connection, context))
            if any(row["id"] != rule["id"] and row["name"].casefold() == rule["name"].casefold() for row in rules):
                raise ValidationError("Use a unique Sales rule name.")
        connection.sales_rules = [row for row in rules if row["id"] != rule["id"]] + [rule]
        connection.save(update_fields=["sales_rules", "updated_at"])
        TallyManagementAudit.objects.create(company_id=context.brand_id, connection=connection, actor=request.user,
            action="SALES_RULE_CHANGED", details={"rule": rule, "previous": previous})
        return Response(rule, status=200 if rule_id else 201)

    def _preferences(self, request, pk):
        context, connection = self._connection(request, pk, write=True)
        if not isinstance(request.data, dict) or not request.data.keys() <= {"registration_id", "automatic"}:
            raise ValidationError("Select the supplier GST registration and Optional import preference.")
        config = {**connection.accounting_config}
        if "registration_id" in request.data:
            from .services import is_valid_gstin

            registration = get_object_or_404(_registrations(connection), pk=request.data["registration_id"],
                                             effective_from__lte=timezone.localdate())
            if not is_valid_gstin(registration.gstin):
                raise ValidationError("Select a verified GST registration with a valid GSTIN.")
            config.update(gst_registration_id=registration.pk, supplier_gstin=registration.gstin,
                          supplier_state=registration.state, supplier_state_code=registration.gstin[:2])
        automatic = request.data.get("automatic", connection.auto_invoice_sync_enabled)
        if type(automatic) is not bool:
            raise ValidationError("Choose Manual or Automatic Optional import.")
        if automatic and not connection.auto_invoice_sync_enabled:
            from .company_onboarding import active_scope
            from .optional_execution_authority import PROFILE

            scope = active_scope(connection)
            if not scope or not TallyManagementAudit.objects.filter(connection=connection, action=PROFILE,
                    details__scope=scope["onboarding_decision"], details__routine=True, details__automatic=True).exists():
                raise ValidationError("Automatic Optional import is awaiting verification for this Tally company.")
        connection.accounting_config, connection.auto_invoice_sync_enabled = config, automatic
        connection.save(update_fields=["accounting_config", "auto_invoice_sync_enabled", "updated_at"])
        TallyManagementAudit.objects.create(company_id=context.brand_id, connection=connection, actor=request.user,
            action="ACCOUNTING_CONFIG_UPDATED", details=config)
        return Response({"default_registration_id": config.get("gst_registration_id"), "automatic": automatic})
