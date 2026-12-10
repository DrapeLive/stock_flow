from datetime import timedelta
import os
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock, skipUnless
from uuid import uuid4

from django.conf import settings
from django.core.cache import cache
from django.core import signing
from django.db import IntegrityError, connection, transaction
from django.test import TransactionTestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from apps.agents.models import Agent, AgentItem
from apps.business.datasets import advance_workspace_revision, operating_context
from apps.business.models import Brand, CommercialDataset
from apps.business.test_historical_ownership import user
from apps.business.test_phase_one_cutover import headers
from apps.customers.models import Customer
from apps.items.models import Item, ItemVariant, ItemVariantSize
from apps.orders.models import Order

from .company_onboarding import ACTIVATE, PREPARE, active_scope
from .automatic_onboarding import CONTRACT
from .master_sync import ACTUAL_CUSTOMERS, _hash
from .models import TallyCompanyConnection, TallyInvoiceSyncJob, TallyLedgerGroup, TallyManagementAudit, TallySyncRequest
from .source_reviews import REVIEW


@skipUnless("tally_authority" in settings.DATABASES, "requires a separate PostgreSQL review login")
@override_settings(TALLY_DISCOVERY_PAIRING_ENABLED=True, TALLY_ACTUAL_MASTER_BASELINE=None,
                   TALLY_PREPARED_LEDGER_BASELINE=None, TALLY_FINANCIAL_YEAR_MASTER_BASELINES=[],
                   TALLY_DURABLE_ONBOARDING_ENABLED=True, SECURE_SSL_REDIRECT=False)
class DurableOnboardingTests(TransactionTestCase):
    databases = {"default", "tally_authority"}
    prepared_url = "/api/tally/connector/prepared-masters/"
    fleet_url = "/api/tally/connector/fleet/"
    idle = {"provider_idle": True, "ledger": "CLEAR", "invoice": "CLEAR"}

    def setUp(self):
        cache.clear()
        reviewer_login = connection.ops.quote_name(settings.DATABASES["tally_authority"]["USER"])
        with connection.cursor() as cursor:
            cursor.execute("GRANT EXECUTE ON FUNCTION public.sf_tally_record_year_decision(bigint,bigint,bigint,text,jsonb)"
                           f" TO {reviewer_login}")
            cursor.execute("GRANT EXECUTE ON FUNCTION public.sf_tally_record_source_review(bigint,bigint,bigint,jsonb)"
                           f" TO {reviewer_login}")
        self.brand = Brand.objects.create(name="Onboarding test tenant")
        standalone = CommercialDataset.objects.create(brand=self.brand, name="Standalone", mode="STANDALONE")
        CommercialDataset.objects.filter(pk=standalone.pk).update(status="ACTIVE")
        advance_workspace_revision(tenant=self.brand, expected_revision=0)
        self.admin_user = user(self.brand, "onboarding-admin", "ADMIN")
        self.reviewer_user = user(self.brand, "onboarding-reviewer", "ADMIN")
        self.reviewer_user.is_staff = self.reviewer_user.is_superuser = True
        self.reviewer_user.save(update_fields=["is_staff", "is_superuser"])
        self.admin = self.client_for(self.admin_user)
        self.reviewer = self.client_for(self.reviewer_user)
        self.device = str(uuid4())

    @staticmethod
    def client_for(actor):
        client = APIClient()
        client.force_authenticate(actor)
        return client

    def post(self, client, url, **data):
        return client.post(url, data, format="json", **headers(self.brand))

    def enroll(self, name):
        identity = str(uuid4())
        issued = self.post(self.admin, "/api/tally/device-pairing/", action="prepare_company",
                           company_guid=identity, device=self.device)
        self.assertEqual(issued.status_code, 201, issued.data)
        connector = APIClient()
        enrolled = connector.post("/api/tally/connector/device-pairing/", {
            "code": issued.data["code"], "device": self.device, "observed_guid": identity,
            "observed_company": name, "payload_sha256": "a" * 64,
        }, format="json")
        self.assertEqual(enrolled.status_code, 201, enrolled.data)
        connector.credentials(HTTP_AUTHORIZATION=f"Bearer {enrolled.data['token']}",
            HTTP_X_TALLY_INSTALLATION=enrolled.data["installation"], HTTP_X_TALLY_INSTALLATION_KEY=enrolled.data["secret"])
        company = TallyCompanyConnection.objects.get(company=self.brand, external_id=identity)
        group, ledger = str(uuid4()), str(uuid4())
        rows = {
            "ledger_groups": [{"identity": group, "marker": 0, "operation": "UPSERT",
                               "data": {"external_id": group, "name": "Sundry Debtors"}}],
            "ledgers": [{"identity": ledger, "marker": 0, "operation": "UPSERT",
                         "data": {"external_id": ledger, "name": f"{name} Buyer", "group_external_id": group}}],
        }
        manifest = {
            "company_guid": identity, "epoch": str(uuid4()), "profile": ACTUAL_CUSTOMERS,
            "endpoint": "http://127.0.0.1:9000", "data_directory": f"C:\\Isolated\\{name}",
            "provider_version": "7.1.0.29327", "provider_edition": "Fixture",
            "evidence_digest": "b" * 64,
            "components": {k: {"count": len(v), "digest": _hash(v)} for k, v in rows.items()},
        }
        return company, connector, manifest, rows

    @staticmethod
    def url(company, ending=""):
        return f"/api/tally/workspaces/{company.dataset_id}/{ending}"

    def approve(self, company, manifest, rows, connector):
        review = self.url(company, "onboarding/")
        self.assertEqual(self.post(self.admin, review, action="request").status_code, 204)
        self.assertEqual(self.post(self.admin, review, action="prepare", **manifest).status_code, 403)
        self.assertEqual(self.post(self.reviewer, review, action="prepare",
                                  **{**manifest, "company_guid": str(uuid4())}).status_code, 400)
        result = self.post(self.reviewer, review, action="prepare", **manifest)
        self.assertEqual(result.status_code, 204, result.data)
        claim = self.post(connector, self.prepared_url, action="claim", manual=True)
        self.assertEqual(claim.status_code, 200, claim.data)
        proof = {key: claim.data[key] for key in ("request", "claim")}
        window = str(uuid4())
        for component, records in rows.items():
            result = self.post(connector, self.prepared_url, action="page", **proof, page={
                "window": window, "component": component, "page": 0, "lower": 0, "upper": 0,
                "terminal": True, "records": records,
            })
            self.assertEqual(result.status_code, 200, result.data)
        result = self.post(connector, self.prepared_url, action="finish", **proof)
        self.assertEqual(result.status_code, 200, result.data)
        self.assertFalse(Customer.objects.filter(dataset_id=company.dataset_id).exists())
        approval = self.post(self.reviewer, review, action="activate")
        self.assertEqual(approval.status_code, 204, approval.data)

    @override_settings(TALLY_SYNTHETIC_LIFECYCLE_ENABLED=True)
    def test_signed_synthetic_onboarding_approves_and_synchronizes_without_manual_review(self):
        technical, connector, manifest, rows = self.enroll("Synthetic books")
        from .company_onboarding import installation

        state, owner = installation(technical)
        secret = "independent-synthetic-reference-fixture-key"
        scope = {**manifest, "contract": CONTRACT, "brand": self.brand.pk, "company": technical.name,
                 "installation": owner, "credential": state.scope["credential"], "provider_edition": "Synthetic",
                 "revision": state.workspace_revision}
        with TemporaryDirectory() as directory, override_settings(TALLY_SYNTHETIC_ONBOARDING={
            "contract": CONTRACT, "provider_version": manifest["provider_version"], "reviewer": self.reviewer_user.pk,
            "reference_directory": directory, "reference_key": secret,
        }):
            status_url = self.url(technical, "onboarding/")
            self.assertTrue(self.admin.get(status_url).data["automatic_pending"])
            path = Path(directory) / f"{technical.dataset_observed_guid}.signed"
            path.write_text(signing.dumps(scope, key="invalid-signature", salt=CONTRACT), encoding="ascii")
            self.assertEqual(self.post(connector, self.prepared_url, action="claim").status_code, 403)
            path.write_text(signing.dumps({**scope, "revision": scope["revision"] + 1}, key=secret, salt=CONTRACT),
                            encoding="ascii")
            self.assertEqual(self.post(connector, self.prepared_url, action="claim").status_code, 403)
            self.assertFalse(TallyManagementAudit.objects.filter(connection=technical, action=PREPARE).exists())
            path.write_text(signing.dumps(scope, key=secret, salt=CONTRACT), encoding="ascii")
            with mock.patch.dict(os.environ, {"STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY": ""}):
                self.assertFalse(self.admin.get(status_url).data["automatic_pending"])
                self.assertEqual(self.post(connector, self.prepared_url, action="claim").status_code, 403)
            claim = self.post(connector, self.prepared_url, action="claim")
            self.assertEqual(claim.status_code, 200, claim.data)
            status = self.admin.get(status_url).data
            self.assertFalse(status["automatic_pending"])
            self.assertEqual(status["initial_sync"]["status"], "CLAIMED")
            self.assertEqual(self.post(connector, self.prepared_url, action="claim").data["request"], None)
            self.assertFalse(TallyManagementAudit.objects.filter(connection=technical, action=ACTIVATE).exists())
            first_request = claim.data["request"]
            TallySyncRequest.objects.filter(pk=first_request).update(claim_expires_at=timezone.now() - timedelta(seconds=1))
            self.assertIsNone(self.post(connector, self.prepared_url, action="claim").data["request"])
            claim = self.post(connector, self.prepared_url, action="claim")
            self.assertEqual(claim.status_code, 200, claim.data)
            self.assertNotEqual(first_request, claim.data["request"])
            self.assertEqual(TallySyncRequest.objects.get(pk=first_request).status, "FAILED")
            proof = {key: claim.data[key] for key in ("request", "claim")}
            window = str(uuid4())
            for component, records in rows.items():
                page = {"window": window, "component": component, "page": 0, "lower": 0, "upper": 0,
                        "terminal": True, "records": records}
                self.assertEqual(self.post(connector, self.prepared_url, action="page", **proof, page=page).status_code, 200)
                self.assertEqual(self.post(connector, self.prepared_url, action="page", **proof, page=page).status_code, 200)
            self.assertEqual(self.post(connector, self.prepared_url, action="finish", **proof).status_code, 200)
            self.assertTrue(self.post(connector, self.prepared_url, action="status").data["automatic"])
            self.assertIsNone(self.post(connector, self.prepared_url, action="claim").data["request"])
            self.assertEqual(TallySyncRequest.objects.filter(connection=technical).count(), 2)
            self.assertTrue(self.admin.get(self.url(technical, "onboarding/")).data["activation_approved"])
            self.assertFalse(Customer.objects.filter(dataset_id=technical.dataset_id).exists())
            before_switch = headers(self.brand)
            self.switch(technical)
            self.assertEqual(Customer.objects.filter(dataset_id=technical.dataset_id).count(), 1)
            for path in ("/api/tally/connections/", "/api/tally/stock-masters/", "/api/tally/stock-masters/?catalog=true"):
                self.assertEqual(self.admin.get(path, **before_switch).status_code, 409)
                self.assertEqual(self.admin.get(path, **headers(self.brand)).status_code, 200)
            self.assertEqual(self.post(connector, self.fleet_url, action="claim_optional_invoice").status_code, 403)

    def switch(self, company, outgoing=None):
        path = self.url(company)
        if outgoing:
            opened = self.post(outgoing, self.fleet_url, action="open")
            self.assertEqual(opened.status_code, 200, opened.data)
            pause = self.post(self.admin, path, action="pause_for_switch")
            self.assertEqual(pause.status_code, 200, pause.data)
            self.assertEqual(self.post(outgoing, self.fleet_url, action="ack", pause=pause.data["pause"],
                                       completion=self.idle).status_code, 409)
            self.assertNotIn("confirmation", self.admin.get(path).data)
            self.assertEqual(self.post(outgoing, self.fleet_url, action="close", window=opened.data["window"],
                                       completion=self.idle).status_code, 200)
            ack = self.post(outgoing, self.fleet_url, action="ack", pause=pause.data["pause"], completion=self.idle)
            self.assertEqual(ack.data["state"], "DRAINED", ack.data)
        preview = self.admin.get(path)
        self.assertEqual(preview.data["blockers"], [], preview.data)
        result = self.post(self.admin, path, archive_current=True, confirmation=preview.data["confirmation"])
        self.assertEqual(result.status_code, 200, result.data)

    def test_first_company_handoff_return_and_revocation_use_durable_decisions(self):
        item = Item.objects.create(brand=self.brand, name="Shared item", price="25.00", type="gents")
        variant = ItemVariant.objects.create(item=item, image="fixture/image.jpg")
        stock = ItemVariantSize.objects.create(item_variant=variant, size="M,L,XL", stock=37)
        agent = Agent.objects.create(user=user(self.brand, "onboarding-agent", "AGENT"))
        AgentItem.objects.create(agent=agent, variant=variant)
        first, first_connector, manifest, rows = self.enroll("Company A")
        first_manifest = manifest
        self.approve(first, manifest, rows, first_connector)
        with self.assertRaises(IntegrityError), transaction.atomic():
            record = TallyManagementAudit.objects.get(connection=first, action=ACTIVATE)
            TallyManagementAudit.objects.create(company=self.brand, connection=first, action=ACTIVATE,
                                               actor_id=record.actor_id, details=record.details)
        with self.assertRaises(IntegrityError), transaction.atomic():
            TallyManagementAudit.objects.filter(connection=first, action=PREPARE).update(details={})
        self.switch(first)
        self.assertEqual(active_scope(first)["workspace_revision"], operating_context(self.brand.pk).revision)
        self.assertEqual(self.post(first_connector, self.fleet_url, action="claim_optional_invoice").status_code, 403)
        second, second_connector, manifest, rows = self.enroll("Company B")
        self.approve(second, manifest, rows, second_connector)
        self.assertIsNone(active_scope(second))
        self.switch(second, first_connector)
        customer = Customer.objects.get(dataset_id=second.dataset_id)
        group = TallyLedgerGroup.objects.get(connection=second)
        result = self.post(self.admin, "/api/tally/assignments/", group=group.pk, agent=agent.pk)
        self.assertEqual(result.status_code, 201, result.data)
        agent_api = self.client_for(agent.user)
        self.assertEqual([row["id"] for row in agent_api.get("/api/customers/").data["results"]], [customer.pk])
        order = self.post(agent_api, "/api/orders/", customer=customer.pk)
        self.assertEqual(order.status_code, 201, order.data)
        order_id = order.data["id"]
        order_url = f"/api/orders/{order_id}/"
        reserved = self.post(agent_api, order_url + "add-item/", qr_code=str(variant.qr_code),
                             size_group="M,L,XL", quantity=1)
        self.assertEqual(reserved.status_code, 201, reserved.data)
        placed = self.post(agent_api, order_url + "place-order/")
        self.assertEqual(placed.status_code, 200, placed.data)
        self.assertEqual(self.admin.get(order_url).status_code, 200)
        line = Order.objects.get(pk=order_id).items.get()
        packed = self.admin.patch(f"/api/orders/order-items/{line.pk}/", {"packed_quantity": 3},
                                  format="json", **headers(self.brand))
        self.assertEqual(packed.status_code, 200, packed.data)
        dispatched = self.post(self.admin, order_url + "dispatch/", stockflow_only=True)
        self.assertEqual(dispatched.status_code, 200, dispatched.data)
        self.assertFalse(TallyInvoiceSyncJob.objects.filter(connection=second).exists())
        review = self.url(first, "onboarding/")
        self.assertEqual(self.post(self.admin, review, action="request").status_code, 204)
        self.assertEqual(self.post(self.reviewer, review, action="activate").status_code, 204)
        self.switch(first, second_connector)
        self.assertEqual(self.admin.get(order_url).status_code, 404)
        self.assertEqual(Order.objects.get(pk=order_id).dataset_id, second.dataset_id)
        stock.refresh_from_db()
        self.assertEqual(stock.stock, 36)
        window = self.post(first_connector, self.fleet_url, action="open")
        self.assertEqual(window.status_code, 200, window.data)
        provider = first_connector.post(self.fleet_url, {"action": "actual_master_scope"}, format="json",
            HTTP_X_TALLY_PROVIDER_WINDOW=window.data["window"], **headers(self.brand))
        self.assertEqual(provider.status_code, 200, provider.data)
        self.assertEqual(provider.data["company_guid"], first.external_id)
        queued = self.post(self.admin, "/api/tally/sync-requests/", connection=first.pk)
        self.assertEqual(queued.status_code, 201, queued.data)
        self.assertEqual(self.post(self.reviewer, review, action="revoke").status_code, 204)
        self.assertIsNone(active_scope(first))
        self.assertEqual(self.post(self.admin, "/api/tally/sync-requests/", connection=first.pk).status_code, 403)
        self.assertEqual(self.post(first_connector, self.fleet_url, action="open").status_code, 403)
        closed = self.post(first_connector, self.fleet_url, action="close", window=window.data["window"],
                           completion=self.idle)
        self.assertEqual(closed.status_code, 200, closed.data)
        self.assertEqual(self.post(first_connector, self.fleet_url, action="status").status_code, 200)
        revision = operating_context(self.brand.pk).revision
        self.assertEqual(self.post(self.admin, review, action="request").status_code, 204)
        self.assertEqual(self.post(self.reviewer, review, action="prepare", **first_manifest).status_code, 204)
        self.assertEqual(self.post(self.reviewer, review, action="activate").status_code, 204)
        self.assertTrue(active_scope(first)["onboarding_adopted"])
        self.assertEqual(operating_context(self.brand.pk).revision, revision)

    def test_shared_guid_source_review_preserves_enrollment_and_authority(self):
        first, _, manifest, _ = self.enroll("Company A")
        url = self.url(first, "onboarding/")
        nomination = {"action": "request_source_review", "company_guid": manifest["company_guid"],
                      "name": "Company B", "data_directory": r"C:\Isolated\100001",
                      "books_from": "2026-09-01", "purpose": "successor"}
        self.assertEqual(self.post(self.admin, url, **{**nomination, "company_guid": str(uuid4())}).status_code, 400)
        request = self.post(self.admin, url, **nomination)
        self.assertEqual(request.status_code, 201, request.data)
        self.assertEqual(self.post(self.admin, url, **nomination).data, request.data)
        review = {"action": "record_source_review", "request": request.data["request"],
                  "finding": "split_verified", "evidence_digest": "a" * 64,
                  "note": "Independent split evidence for the fixture."}
        self.assertEqual(self.post(self.admin, url, **review).status_code, 403)
        pending = self.reviewer.get(url).data
        self.assertFalse(pending["requested"])
        self.assertTrue(pending["source_reviews"][0]["can_review"])
        result = self.post(self.reviewer, url, **review)
        self.assertEqual(result.status_code, 204, result.data)
        decision = TallyManagementAudit.objects.get(action=REVIEW, connection=first)
        self.assertEqual(decision.details["finding"], "split_verified")
        with self.assertRaises(IntegrityError), transaction.atomic():
            TallyManagementAudit.objects.create(company=self.brand, connection=first, actor=self.reviewer_user,
                                               action=REVIEW, details=decision.details)
        with self.assertRaises(IntegrityError), transaction.atomic():
            TallyManagementAudit.objects.filter(pk=decision.pk).update(details={})
        with self.assertRaises(IntegrityError), transaction.atomic():
            TallyManagementAudit.objects.filter(pk=request.data["request"]).update(details={})
        self.assertEqual(self.post(self.reviewer, url, **review).status_code, 400)
        self.assertIsNone(active_scope(first))
        self.assertFalse(self.reviewer.get(url).data["activation_approved"])

        other_tenant = Brand.objects.create(name="Another tenant")
        foreign = self.client_for(user(other_tenant, "other-onboarding-admin", "ADMIN"))
        self.assertEqual(foreign.get(url).status_code, 404)
        invitation = self.post(self.admin, "/api/tally/device-pairing/", action="prepare_company",
                               company_guid=manifest["company_guid"], device=self.device)
        self.assertEqual(invitation.status_code, 201, invitation.data)
        rejected = APIClient().post("/api/tally/connector/device-pairing/", {
            "code": invitation.data["code"], "device": self.device, "observed_guid": manifest["company_guid"],
            "observed_company": "Company B", "payload_sha256": "a" * 64,
        }, format="json")
        self.assertEqual(rejected.status_code, 403, rejected.data)
        self.assertEqual(TallyCompanyConnection.objects.filter(company=self.brand).count(), 1)

    @override_settings(TALLY_SPLIT_SUCCESSOR_QUALIFICATIONS={
        "7.1.0.29327": {"edition": "Fixture", "evidence_digest": "c" * 64},
    })
    def test_qualified_same_guid_successor_enrolls_switches_and_keeps_its_scope(self):
        from .switching_readiness import _resolve_destination_in_snapshot

        first, first_connector, manifest, rows = self.enroll("April books")
        self.approve(first, manifest, rows, first_connector)
        self.switch(first)
        guid = manifest["company_guid"]
        name, folder = "Next April books", r"C:\Isolated\Next April books"
        url = self.url(first, "onboarding/")
        nomination = self.post(self.admin, url, action="request_source_review", company_guid=guid,
            name=name, data_directory=folder, books_from="2027-04-01", purpose="successor")
        self.assertEqual(nomination.status_code, 201, nomination.data)
        review = {"action": "record_source_review", "request": nomination.data["request"],
            "finding": "split_verified", "evidence_digest": "d" * 64, "note": "Independently verified fixture split.",
            "successor": {"starting_from": "2027-04-01", "predecessor_books_from": "2026-04-01"}}
        with override_settings(TALLY_SPLIT_SUCCESSOR_QUALIFICATIONS={}):
            self.assertEqual(self.post(self.reviewer, url, **review).status_code, 400)
        self.assertEqual(self.post(self.reviewer, url, **review).status_code, 204)
        issued = self.post(self.admin, "/api/tally/device-pairing/", action="prepare_company",
                           company_guid=guid, company_name=name, device=self.device)
        self.assertEqual(issued.status_code, 201, issued.data)
        redeem_url = "/api/tally/connector/device-pairing/"
        connector = APIClient()
        base = {"code": issued.data["code"], "device": self.device}
        inspected = connector.post(redeem_url, {**base, "inspect_successor": True}, format="json")
        self.assertEqual(inspected.status_code, 200, inspected.data)
        successor = inspected.data["successor"]
        observation = {field: successor[field] for field in ("epoch", "endpoint", "data_directory",
            "provider_version", "books_from", "starting_from")}
        proof = {**base, "observed_guid": guid, "observed_company": name, "payload_sha256": "e" * 64}
        wrong_runtime = connector.post(redeem_url, {**proof, "successor_observation": {
            **observation, "data_directory": manifest["data_directory"],
        }}, format="json")
        self.assertEqual(wrong_runtime.status_code, 403)
        enrolled = connector.post(redeem_url, {**proof, "successor_observation": observation}, format="json")
        self.assertEqual(enrolled.status_code, 201, enrolled.data)
        self.assertEqual(connector.post(redeem_url, {**proof, "successor_observation": observation},
                                        format="json").status_code, 403)
        connector.credentials(HTTP_AUTHORIZATION=f"Bearer {enrolled.data['token']}",
            HTTP_X_TALLY_INSTALLATION=enrolled.data["installation"], HTTP_X_TALLY_INSTALLATION_KEY=enrolled.data["secret"])
        second = TallyCompanyConnection.objects.get(company=self.brand, successor_review__isnull=False)
        self.assertNotEqual(first.dataset_id, second.dataset_id)
        self.assertEqual(first.external_id, second.external_id)
        self.assertEqual(second.successor_review_id, second.dataset.tally_successor_review_id)
        self.assertNotEqual(successor["epoch"], manifest["epoch"])
        for technical in (first, second):
            audit = TallyManagementAudit.objects.get(action="SETUP_PAIRING_REDEEMED", connection=technical)
            destination, _ = _resolve_destination_in_snapshot(self.brand, audit.details["challenge"])
            self.assertEqual(destination["dataset_id"], technical.dataset_id)
        self.assertEqual(connector.get("/api/tally/connector/workspace/").data["successor"], successor)
        with self.assertRaises(IntegrityError), transaction.atomic():
            TallyCompanyConnection.objects.filter(pk=second.pk).update(successor_review=None)
        with self.assertRaises(IntegrityError), transaction.atomic():
            CommercialDataset.objects.filter(pk=second.dataset_id).update(tally_successor_review=None)
        self.approve(second, {**manifest, "epoch": successor["epoch"], "data_directory": folder}, rows, connector)
        self.switch(second, first_connector)
        self.assertEqual(active_scope(second)["epoch"], successor["epoch"])
        self.assertEqual(CommercialDataset.objects.filter(brand=self.brand, status="ACTIVE").count(), 1)
        self.assertEqual(self.post(first_connector, self.fleet_url, action="open").status_code, 403)
        self.assertEqual(self.post(connector, self.fleet_url, action="claim_optional_invoice").status_code, 403)
        request = self.url(first, "onboarding/")
        self.assertEqual(self.post(self.admin, request, action="request").status_code, 204)
        self.assertEqual(self.post(self.reviewer, request, action="activate").status_code, 204)
        self.switch(first, connector)
        self.assertEqual(active_scope(first)["epoch"], manifest["epoch"])
