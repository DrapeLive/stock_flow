from datetime import date
from types import SimpleNamespace
from unittest import skipUnless
from unittest.mock import patch

from django.db import connection
from django.test import SimpleTestCase
from rest_framework.exceptions import ValidationError

from .sales_rules import RuleInput, overlaps, resolve


DAY = date(2026, 12, 11)


def rule(key, supply, **values):
    return {"id": key, "name": key, "supply": supply, "treatment": "TAXABLE", "rate": "5",
            "sales_ledger_id": 11, "voucher_type_id": 7, "voucher_class": "class", "registration_id": None,
            "enabled": True, "starts_on": None, "ends_on": None, **values}


class SalesRulesTests(SimpleTestCase):
    def setUp(self):
        self.local = rule("local", "INTRASTATE")
        self.interstate = rule("interstate", "INTERSTATE", sales_ledger_id=12)
        self.connection = SimpleNamespace(accounting_config={"gst_registration_id": 3}, sales_rules=[self.local, self.interstate])
        self.customer = SimpleNamespace(pk=1, gst_treatment="")
        self.local_place = ("Local", "32", "DOMESTIC", "TAXABLE", [])
        registration = SimpleNamespace(pk=3, gstin="32JIFPS9697D1ZK")
        registrations = self.enterContext(patch("apps.tally.sales_rules._registrations"))
        self.registrations = registrations.return_value.filter.return_value.in_bulk
        self.registrations.return_value = {3: registration}
        self.gst = self.enterContext(patch("apps.tally.sales_rules.validate_customer_gst", return_value=self.local_place))

    def test_selects_jurisdiction_without_using_an_incompatible_customer_preference(self):
        with patch("apps.tally.dispatch_readiness.remembered_dispatch_masters", return_value=(12, 7)):
            self.assertEqual(resolve(self.connection, self.customer, DAY), self.local)
            self.gst.return_value = ("Another state", "33", "DOMESTIC", "TAXABLE", [])
            self.assertEqual(resolve(self.connection, self.customer, DAY), self.interstate)

    def test_requires_effective_rule_and_rejects_ambiguous_rates(self):
        from decimal import Decimal

        higher_rate = rule("other", "INTRASTATE", rate="18")
        self.connection.sales_rules.append(higher_rate)
        with self.assertRaisesMessage(ValidationError, "More than one Sales rule"):
            resolve(self.connection, self.customer, DAY)
        self.assertEqual(resolve(self.connection, self.customer, DAY, rates={Decimal(18)}), higher_rate)
        self.local["ends_on"] = "2026-12-10"
        with self.assertRaisesMessage(ValidationError, "Add or enable"):
            resolve(self.connection, self.customer, DAY, rates={Decimal(5)})

    def test_rule_uses_its_verified_supplier_registration_to_classify_supply(self):
        self.connection.sales_rules.append(rule("other-branch", "INTERSTATE", registration_id=8, sales_ledger_id=13))
        self.registrations.return_value = {
            **self.registrations.return_value,
            8: SimpleNamespace(pk=8, gstin="27ABCDE1234F1Z0"),
        }
        selected = resolve(self.connection, self.customer, DAY, rule_id="other-branch")
        self.assertEqual((selected["registration_id"], selected["sales_ledger_id"]), (8, 13))
        with self.assertRaisesMessage(ValidationError, "More than one Sales rule"):
            resolve(self.connection, self.customer, DAY)
        self.registrations.return_value.pop(8)
        with self.assertRaisesMessage(ValidationError, "disabled, unavailable or incompatible"):
            resolve(self.connection, self.customer, DAY, rule_id="other-branch")

    def test_no_gstin_customers_use_explicit_taxable_sales_rules_for_each_jurisdiction(self):
        from .gst import validate_customer_gst

        self.gst.side_effect = validate_customer_gst
        self.customer.gst = ""
        self.customer.supply_classification = "DOMESTIC"
        for registration, treatment in (("CONSUMER", "TAXABLE"), ("UNREGISTERED", "UNREGISTERED")):
            self.customer.gst_registration_type = registration
            self.local["treatment"] = self.interstate["treatment"] = treatment
            for state, code, expected in (("Kerala", "32", self.local), ("Tamil Nadu", "33", self.interstate)):
                with self.subTest(registration=registration, state=state):
                    self.customer.state = self.customer.place_of_supply = state
                    self.customer.state_code = self.customer.place_of_supply_code = code
                    selected = resolve(self.connection, self.customer, DAY)
                    self.assertEqual(selected, expected)
                    self.assertEqual(selected["rate"], "5")
        self.local["treatment"] = self.interstate["treatment"] = "TAXABLE"
        self.assertEqual(resolve(self.connection, self.customer, DAY), self.interstate)

    def test_explicit_selection_and_saved_rule_never_override_configured_masters(self):
        self.connection.pk = 5
        other = rule("other", "INTRASTATE", sales_ledger_id=91, voucher_type_id=92)
        self.connection.sales_rules.append(other)
        with patch("apps.tally.sales_rules.preferred_rule_id", return_value="other"):
            self.assertEqual(resolve(self.connection, self.customer, DAY, context=object()), other)
            self.assertEqual(resolve(self.connection, self.customer, DAY, context=object(), rule_id="local"), self.local)
            self.assertEqual(resolve(self.connection, self.customer, DAY, context=object(), rule_id="local")["sales_ledger_id"], 11)
            other["enabled"] = False
            self.assertEqual(resolve(self.connection, self.customer, DAY, context=object()), self.local)
            with self.assertRaisesMessage(ValidationError, "disabled, unavailable or incompatible"):
                resolve(self.connection, self.customer, DAY, context=object(), rule_id="other")
        with self.assertRaisesMessage(ValidationError, "disabled, unavailable or incompatible"):
            resolve(self.connection, self.customer, DAY, rule_id="interstate")

    def test_zero_tax_requires_compatible_verified_rate(self):
        from decimal import Decimal
        zero = rule("zero", "INTRASTATE", treatment="NIL", rate="0", taxes=[])
        self.connection.sales_rules.append(zero)
        self.assertEqual(resolve(self.connection, self.customer, DAY, rule_id="zero", rates={Decimal(0)}), zero)
        with self.assertRaises(ValidationError):
            resolve(self.connection, self.customer, DAY, rule_id="zero", rates={Decimal(5)})
        with self.assertRaises(ValidationError):
            resolve(self.connection, self.customer, DAY, rule_id="zero")

    def test_transaction_treatment_is_selected_for_registered_and_unregistered_buyers(self):
        from decimal import Decimal

        choices = [rule(treatment, "INTRASTATE", treatment=treatment, rate="0", taxes=[])
                   for treatment in ("NIL", "EXEMPT", "NON_GST")]
        self.connection.sales_rules.extend(choices)
        for registration, gstin, treatment in (("REGULAR", "32AAAAA0000A1ZB", "TAXABLE"),
                                                ("CONSUMER", "", "TAXABLE"),
                                                ("UNREGISTERED", "", "UNREGISTERED")):
            self.customer.gst_registration_type = registration
            self.customer.gst = gstin
            self.gst.return_value = ("Kerala", "32", "DOMESTIC", treatment, [])
            for choice in choices:
                with self.subTest(registration=registration, treatment=choice["treatment"]):
                    self.assertEqual(resolve(self.connection, self.customer, DAY, rule_id=choice["id"],
                                             rates={Decimal(0)}), choice)
                    self.assertEqual(resolve(self.connection, self.customer, DAY, rule_id=choice["id"],
                                             pending_item_rates=True), choice)
                    with self.assertRaisesMessage(ValidationError, "incompatible"):
                        resolve(self.connection, self.customer, DAY, rule_id=choice["id"], rates={Decimal(5)})
            self.assertEqual(resolve(self.connection, self.customer, DAY, rule_id="local", rates={Decimal(5)}), self.local)

    def test_non_gst_rule_cannot_carry_gst_ledgers_or_a_positive_rate(self):
        payload = {**self.interstate, "treatment": "NON_GST", "rate": "0", "taxes": []}
        self.assertTrue(RuleInput(data=payload).is_valid())
        payload["taxes"] = [{"ledger_id": 31, "kind": "IGST", "rate": "5"}]
        self.assertFalse(RuleInput(data=payload).is_valid())
        self.assertFalse(RuleInput(data={**payload, "rate": "5"}).is_valid())

    def test_observed_class_can_be_selected_for_live_zero_tax_verification(self):
        from .master_sync import validate_voucher_class_page
        from .sales_rules import scoped_config

        self.connection.company_id = 5
        self.connection.accounting_config = {"invoice_representation": "INVENTORY"}
        choice = rule("zero", "INTRASTATE", treatment="NON_GST", rate="0", taxes=[])
        catalog = {"voucher_types": [{"id": 7, "classes": [
            {"name": "class", "sales_ledger": "", "tax_ledgers": []},
        ]}]}
        with (patch("apps.tally.sales_rules.TallyLedger.objects.filter") as ledgers,
              patch("apps.tally.sales_rules.TallyVoucherType.objects.filter") as vouchers,
              patch("apps.tally.services.sales_ledger_classification", return_value="eligible")):
            ledgers.return_value.select_related.return_value.in_bulk.return_value = {11: SimpleNamespace(pk=11, name="Sales")}
            vouchers.return_value.first.return_value = SimpleNamespace(pk=7, name="Sales Invoice", is_inventory_voucher=True)
            self.assertEqual(scoped_config(self.connection, choice, catalog=catalog)["tax_ledgers"], [])
            catalog["voucher_types"][0]["classes"] = []
            with self.assertRaisesMessage(ValidationError, "imported voucher class"):
                scoped_config(self.connection, choice, catalog=catalog)
        validate_voucher_class_page({"component": "voucher_types", "records": [{"identity": "voucher-guid"}],
            "voucher_classes": {"voucher-guid": {"class": {"sales_ledger": "Sales", "tax_ledgers": []}}}}, allowed=True)

    def test_conflicting_inventory_rates_do_not_hide_the_accounting_rule(self):
        self.connection.accounting_config.update(invoice_representation="INVENTORY", invoice_stock_master_id=25)
        accounting = rule("accounting", "INTRASTATE", invoice_representation="ACCOUNTING", voucher_class="")
        self.connection.sales_rules.append(accounting)
        with (patch("apps.tally.models.TallyStockMaster.objects.filter"),
              patch("apps.tally.services.resolve_gst_rate_for_invoice", return_value=(None, True))):
            self.assertEqual(resolve(self.connection, self.customer, DAY), accounting)
            with self.assertRaisesMessage(ValidationError, "incompatible"):
                resolve(self.connection, self.customer, DAY, rule_id="local")

    def test_taxable_sales_rule_uses_normal_gst_before_company_invoice_setup(self):
        from .sales_rules import scoped_config

        self.connection.pk, self.connection.company_id = 4, 5
        self.connection.accounting_config = {}
        taxes = [{"ledger_id": 21, "kind": "CGST", "rate": "2.50"},
                 {"ledger_id": 22, "kind": "SGST", "rate": "2.50"}]
        choice = {**self.local, "invoice_representation": "INVENTORY", "taxes": taxes}
        with (patch("apps.tally.sales_rules.TallyLedger.objects.filter") as ledgers,
              patch("apps.tally.sales_rules.TallyVoucherType.objects.filter") as vouchers,
              patch("apps.tally.services.sales_ledger_classification", return_value="eligible"),
              patch("apps.tally.services.tax_ledger_classification", return_value=True)):
            ledgers.return_value.select_related.return_value.in_bulk.return_value = {
                key: SimpleNamespace(pk=key, name=name) for key, name in ((11, "Sales"), (21, "CGST"), (22, "SGST"))
            }
            vouchers.return_value.first.return_value = SimpleNamespace(pk=7, name="Sales Invoice", is_inventory_voucher=True)
            config = scoped_config(self.connection, choice)
            self.assertEqual(config["invoice_tax_mode"], "NORMAL_GST")
            self.assertEqual(config["tax_ledgers"], [{**tax, "ledger": tax["kind"]} for tax in taxes])
            self.assertEqual(self.connection.accounting_config, {})
            self.connection.accounting_config["invoice_tax_mode"] = "NO_GST_TEST"
            self.assertEqual(scoped_config(self.connection, choice)["invoice_tax_mode"], "NO_GST_TEST")

    def test_accounting_rule_does_not_inherit_another_voucher_types_verification(self):
        from .sales_rules import scoped_config

        self.connection.pk, self.connection.company_id = 4, 5
        self.connection.accounting_config.update(
            invoice_representation="ACCOUNTING", voucher_type_id=9, accounting_voucher_verified=True, gst_registration_id=None,
        )
        choice = rule("accounting", "INTRASTATE", invoice_representation="ACCOUNTING",
                      voucher_class="", taxes=[])
        with (patch("apps.tally.sales_rules.TallyLedger.objects.filter") as ledger,
              patch("apps.tally.sales_rules.TallyVoucherType.objects.filter") as voucher,
              patch("apps.tally.services.sales_ledger_classification", return_value="eligible")):
            ledger.return_value.select_related.return_value.in_bulk.return_value = {11: SimpleNamespace(pk=11, name="Sales")}
            voucher.return_value.first.return_value = SimpleNamespace(pk=7, name="Accounting Sales", is_inventory_voucher=False)
            for mode in ("ACCOUNTING", None):
                with self.subTest(mode=mode):
                    configured = scoped_config(self.connection, {**choice, "invoice_representation": mode})
                    self.assertEqual(configured["invoice_representation"], "ACCOUNTING")
                    self.assertFalse(configured["accounting_voucher_verified"])
            with self.assertRaisesMessage(ValidationError, "without an Item Invoice class"):
                scoped_config(self.connection, {**choice, "voucher_class": "GST items"})

    def test_rejects_wrong_gst_ledger_kinds_and_overlapping_rules(self):
        payload = {**self.local, "taxes": [{"ledger_id": 31, "kind": "IGST", "rate": "5"}]}
        serializer = RuleInput(data=payload)
        self.assertFalse(serializer.is_valid())
        self.assertTrue(overlaps(self.local, rule("duplicate", "INTRASTATE")))
        self.assertFalse(overlaps(self.local, self.interstate))
        self.assertFalse(overlaps(self.local, rule("future", "INTRASTATE", enabled=False)))
        payload.update(supply="INTERSTATE")
        serializer = RuleInput(data=payload)
        self.assertTrue(serializer.is_valid(), serializer.errors)

    def test_uses_recorded_place_even_when_imported_ledger_has_no_mailing_state_code(self):
        from .gst import validate_customer_gst

        self.gst.side_effect = validate_customer_gst
        self.customer.gst = "33ABCDE1234F1Z5"
        self.customer.gst_registration_type = "Regular"
        self.customer.state = self.customer.state_code = self.customer.place_of_supply_code = ""
        self.customer.supply_classification = "DOMESTIC"
        self.customer.place_of_supply = "Tamil Nadu"
        self.assertEqual(resolve(self.connection, self.customer, DAY), self.interstate)
        self.customer.place_of_supply_code = "32"
        with self.assertRaisesMessage(ValidationError, "verified GST details"):
            resolve(self.connection, self.customer, DAY)
        self.customer.place_of_supply = self.customer.place_of_supply_code = ""
        with self.assertRaisesMessage(ValidationError, "no place of supply"):
            resolve(self.connection, self.customer, DAY)

    def test_verified_buyer_state_and_place_of_supply_can_differ(self):
        from .gst import validate_customer_gst

        self.gst.side_effect = validate_customer_gst
        self.customer.supply_classification = "DOMESTIC"
        self.customer.place_of_supply, self.customer.place_of_supply_code = "Kerala", "32"
        for registration, gstin in (("REGULAR", "33ABCDE1234F1Z5"), ("UNREGISTERED", "")):
            with self.subTest(registration=registration):
                self.customer.gst_registration_type, self.customer.gst = registration, gstin
                self.customer.state, self.customer.state_code = "Tamil Nadu", "33"
                self.assertEqual(resolve(self.connection, self.customer, DAY), self.local)
                self.customer.state = "Kerala"
                with self.assertRaisesMessage(ValidationError, "verified GST details"):
                    resolve(self.connection, self.customer, DAY)


from django.test import TestCase


class CustomerSalesRulePreferenceTests(TestCase):
    def test_setup_offers_classless_dispatch_sales_types_only_in_the_current_company(self):
        from apps.business.models import Brand
        from apps.business.test_commercial_relationships import accounting_fixture
        from .models import TallyVoucherType
        from .sales_rules import _catalog

        brand = Brand.objects.create(name="Rule catalogue")
        _, current, _ = accounting_fixture(brand)
        _, other, _ = accounting_fixture(brand)
        def voucher(connection, name, identity, numbering="Automatic"):
            return TallyVoucherType.objects.create(company=brand, connection=connection, external_id=identity,
                                                    name=name, numbering_method=numbering)

        native = voucher(current, "Sales", "sales")
        approved = voucher(current, "Wholesale", "wholesale")
        manual = voucher(current, "Manual sales", "manual", "Manual")
        voucher(current, "Payment", "payment")
        voucher(other, "Sales", "sales")
        scope = {"dispatch_sales_voucher_types": [approved.external_id, manual.external_id]}
        with (patch("apps.tally.dispatch_readiness._observed_dispatch_vouchers", return_value={}),
              patch("apps.tally.dispatch_readiness._qualification_dispatch_scope", return_value=scope),
              patch("apps.tally.dispatch_readiness.installed_no_gst_accounting_evidence", return_value=None)):
            options = _catalog(current, SimpleNamespace(brand_id=brand.pk))["voucher_types"]
        self.assertEqual([(row["id"], row["classes"]) for row in options],
                         [(native.pk, []), (approved.pk, [])])

    @skipUnless(connection.vendor == "postgresql", "requires PostgreSQL relationship guards")
    def test_preference_is_company_scoped_and_a_selection_does_not_write_it(self):
        from apps.business.models import Brand
        from apps.business.test_commercial_relationships import accounting_fixture, bind
        from apps.customers.models import Customer

        from .sales_rules import preferred_rule_id, remember_rule

        brand = Brand.objects.create(name="Sales rule fixture")
        a, one, observation_a = accounting_fixture(brand)
        b, two, observation_b = accounting_fixture(brand)
        bind(brand, a, one, observation_a)
        bind(brand, b, two, observation_b)
        one.refresh_from_db()
        two.refresh_from_db()
        local, alternate = rule("local", "INTRASTATE"), rule("alternate", "INTRASTATE", sales_ledger_id=22)
        one.sales_rules = two.sales_rules = [local, alternate]
        one.accounting_config = {"gst_registration_id": 3}
        one.save(update_fields=["sales_rules", "accounting_config"])
        two.save(update_fields=["sales_rules"])
        customer = Customer.objects.create(company=brand, dataset=a, name="Customer A")
        other = Customer.objects.create(company=brand, dataset=b, name="Customer B")
        self.assertIsNone(preferred_rule_id(one, customer))
        remember_rule(one, customer, local)
        remember_rule(two, other, alternate)
        self.assertEqual(preferred_rule_id(one, customer), "local")
        self.assertIsNone(preferred_rule_id(two, customer))
        with self.assertRaises(ValidationError):
            remember_rule(two, customer, alternate)
        with patch("apps.tally.sales_rules._registrations") as registrations, patch(
            "apps.tally.sales_rules.validate_customer_gst", return_value=("Kerala", "32", "DOMESTIC", "TAXABLE", [])
        ):
            registrations.return_value.filter.return_value.in_bulk.return_value = {
                3: SimpleNamespace(pk=3, gstin="32JIFPS9697D1ZK"),
            }
            self.assertEqual(resolve(one, customer, DAY, context=object()), local)
            self.assertEqual(resolve(one, customer, DAY, context=object(), rule_id="alternate"), alternate)
            self.assertEqual(preferred_rule_id(one, customer), "local")
            remember_rule(one, customer, alternate)
            self.assertEqual(resolve(one, customer, DAY, context=object()), alternate)
            self.assertEqual(resolve(one, customer, DAY, context=object(), rule_id="local"), local)
        self.assertEqual(preferred_rule_id(two, other), "alternate")
