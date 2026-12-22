import base64
import json
from datetime import timedelta
from importlib import import_module
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch
from uuid import uuid4

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from channels.testing import WebsocketCommunicator
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from django.apps import apps
from django.contrib.auth import get_user_model
from django.db import DatabaseError, connection, transaction
from django.db.models import F
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import AccessToken

from apps.agents.models import Agent, AgentItem
from apps.business.models import Brand, CommercialDataset
from apps.business.test_commercial_relationships import accounting_fixture, bind
from apps.customers.models import Customer
from apps.items.models import Item, ItemVariant, ItemVariantSize
from apps.orders.models import Order
from apps.tally.models import TallyLedger, TallyLedgerGroup, TallyMasterCheckpoint, TallySyncRun

from .events import (
    audience_groups, batch_customer_publication_changes, cursor_bounds, defer_publication_changes,
    flush_publication_changes, record_change, tail_cursor,
)
from .models import PendingPublicationChanges, SyncChange, SyncSequence
from .offline_entitlement import native_entitlement
from .tasks import prune_sync_changes_task
from .tickets import redeem_ticket, resolve_ticket

User = get_user_model()


class SyncTestBase(TestCase):
    def setUp(self):
        self.brand = Brand.objects.create(name="Sync Co", email="sync@example.com")
        self.admin = User.objects.create_user(
            username="sync-admin",
            email="sync-admin@example.com",
            password="x",
            role="ADMIN",
            brand=self.brand,
        )
        self.agent_user = User.objects.create_user(
            username="sync-agent",
            email="sync-agent@example.com",
            password="x",
            role="AGENT",
            brand=self.brand,
        )
        self.agent = Agent.objects.create(user=self.agent_user, contact="1")
        self.client = APIClient()
        SyncChange.objects.all().delete()
        SyncSequence.objects.all().delete()

    def clear_sync(self):
        SyncChange.objects.all().delete()
        SyncSequence.objects.all().delete()


class LegacyRestoreTests(SyncTestBase):
    def test_shared_catalogue_bootstraps_at_zero_and_catches_up(self):
        other = Brand.objects.create(name="Other", email="other-restore@example.com")
        items = Item.objects.bulk_create([
            Item(name="Visible one", price="100", type="kids", brand=self.brand),
            Item(name="Visible two", price="100", type="kids", brand=self.brand),
            Item(name="Foreign", price="100", type="kids", brand=other),
            Item(name="Archived deletion", price="100", type="kids", brand=self.brand, is_deleted=True),
        ])
        self.admin.business = "kids"
        self.clear_sync()
        self.client.force_authenticate(self.admin)
        path = "/api/items/sync/"
        first = self.client.get(path, {"protocol": 2, "page_size": 1}).data
        self.assertEqual((first["mode"], first["cursor"]), ("snapshot", "0"))
        second = self.client.get(path, {
            "protocol": 2, "snapshot": first["next_snapshot"], "page_size": 1,
        }).data
        self.assertIsNone(second["next_snapshot"])
        self.assertEqual({row["id"] for row in first["items"] + second["items"]},
                         {items[0].pk, items[1].pk})
        stock = self.client.get("/api/items/stock-list/")
        self.assertEqual(stock.status_code, 200, stock.data)
        self.assertEqual({row["id"] for row in stock.data}, {items[0].pk, items[1].pk})
        previous = first["scope"].removesuffix(":bootstrap-v1")
        self.assertEqual(self.client.get(path, {
            "protocol": 2, "scope": previous, "since": 0,
        }).data["mode"], "reset")
        self.assertEqual(self.client.get(path, {"since": 17}).data["mode"], "full")
        record_change(self.brand.pk, "item", items[0].pk, "updated")
        delta = self.client.get(path, {"protocol": 2, "scope": first["scope"], "since": 0}).data
        self.assertEqual([row["id"] for row in delta["items"]], [items[0].pk])

    def test_ownership_requires_unambiguous_evidence_and_agents_are_shared(self):
        other = Brand.objects.create(name="Other", email="other-agents@example.com")

        def legacy(name):
            return Agent.objects.create(user=User.objects.create_user(
                username=name, email=f"{name}@example.com", role="AGENT"), contact="1")

        proven, conflict, unknown = (legacy(name) for name in ("proven", "conflict", "unknown"))
        Customer.objects.create(company=self.brand, name="Known", agent=proven)
        Customer.objects.create(company=self.brand, name="Mixed one", agent=conflict)
        Customer.objects.create(company=other, name="Mixed two", agent=conflict)
        recover = import_module("apps.agents.migrations.0005_recover_legacy_agent_brands")
        editor = SimpleNamespace(connection=connection)
        recover.recover_legacy_agent_brands(apps, editor)
        recover.recover_legacy_agent_brands(apps, editor)
        self.assertEqual(User.objects.get(pk=proven.user_id).brand_id, self.brand.pk)
        self.assertFalse(User.objects.filter(pk__in=[conflict.user_id, unknown.user_id],
                                              brand__isnull=False).exists())
        self.clear_sync()
        self.client.force_authenticate(self.admin)
        page = self.client.get("/api/sync/snapshot/", {
            "protocol": 2, "entity": "agents", "reference_scope": "shared",
        }).data
        self.assertEqual(page["cursor"], "0")
        self.assertEqual({row["id"] for row in page["rows"]}, {proven.pk, self.agent.pk})


class CustomerDirectoryTests(SyncTestBase):
    def directory(self, secure=False, **params):
        response = self.client.get("/api/sync/snapshot/", {"protocol": 2, "entity": "customers", **params}, secure=secure)
        self.assertEqual(response.status_code, 200, response.data)
        return response.data

    def test_expired_native_entitlement_renews_at_the_saved_cursor(self):
        from rest_framework_simplejwt.settings import api_settings

        token = AccessToken.for_user(self.agent_user)
        token.set_exp(lifetime=timedelta(hours=24))
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {token}",
                                HTTP_X_STOCKFLOW_OFFLINE_DEVICE="a" * 64)
        first = Customer.objects.create(company=self.brand, agent=self.agent, name="First")
        unchanged = Customer.objects.create(company=self.brand, agent=self.agent, name="Unchanged")
        new = Customer.objects.create(company=self.brand, name="New assignment")
        start = timezone.now()
        with patch("apps.sync.projection.timezone.now", return_value=start):
            snapshot = self.directory(secure=True, profile="native-v1")
            self.assertNotIn("offline_entitlement", snapshot)
            saved = self.directory(secure=True, profile="native-v1", scope=snapshot["scope"], since=snapshot["cursor"])
        receipt = saved["offline_entitlement"]
        public_key = serialization.load_der_public_key(base64.b64decode(receipt["key"]))
        payload = base64.b64decode(receipt["payload"])
        signature = base64.b64decode(receipt["signature"])
        public_key.verify(signature, payload, ec.ECDSA(hashes.SHA256()))
        claims = json.loads(payload)
        self.assertEqual(claims["session"], token[api_settings.JTI_CLAIM])
        self.assertEqual(claims["origin"], "https://testserver")
        self.assertEqual(claims["expires_at"] - claims["issued_at"], 8 * 3600 * 1000)
        with self.assertRaises(InvalidSignature):
            public_key.verify(signature, payload + b"x", ec.ECDSA(hashes.SHA256()))

        with patch("apps.sync.projection.timezone.now", return_value=start + timedelta(hours=8)):
            quiet = self.directory(secure=True, profile="native-v1", scope=saved["scope"], since=saved["cursor"])
            self.assertEqual((quiet["mode"], quiet["cursor"], quiet["rows"], quiet["removed_ids"]),
                             ("delta", saved["cursor"], [], []))
            renewed = json.loads(base64.b64decode(quiet["offline_entitlement"]["payload"]))
            self.assertEqual(renewed["issued_at"], claims["expires_at"])
            first.agent = None
            first.save(update_fields=["agent"])
            new.agent = self.agent
            new.save(update_fields=["agent"])
            changed = self.directory(secure=True, profile="native-v1", scope=quiet["scope"], since=quiet["cursor"])
        self.assertEqual([row["id"] for row in changed["rows"]], [new.pk])
        self.assertEqual(changed["removed_ids"], [first.pk])
        self.assertNotIn(unchanged.pk, [row["id"] for row in changed["rows"]])

    def test_native_entitlement_respects_earlier_session_and_permission_deadlines(self):
        from types import SimpleNamespace

        now = timezone.now()
        expires = int((now + timedelta(hours=1)).timestamp())
        request = SimpleNamespace(
            auth={"session": "session", "exp": expires},
            headers={"Authorization": "Bearer fixture", "X-StockFlow-Offline-Device": "a" * 64},
            scheme="https", get_host=lambda: "fixture.invalid",
        )
        args = dict(scope="1:2:ADMIN::0:dataset:3@4", workspace="dataset:3@4", projection="orders", now=now)
        grant = json.loads(base64.b64decode(native_entitlement(request, **args)["payload"]))
        self.assertEqual(grant["expires_at"], expires * 1000)
        earlier = now + timedelta(minutes=20)
        grant = json.loads(base64.b64decode(native_entitlement(request, permission_until=earlier, **args)["payload"]))
        self.assertEqual(grant["expires_at"], int(earlier.timestamp() * 1000))
        self.assertIsNone(native_entitlement(request, permission_until=now, **args))
        request.auth["browser"] = True
        self.assertIsNone(native_entitlement(request, **args))

    def test_rotating_native_entitlement_outlives_access_and_renews_from_cursor(self):
        from apps.accounts.authentication import rotate_refresh, rotating_session

        pair = rotating_session(self.agent_user)
        access = AccessToken(pair["access"])
        nonce = "b" * 64
        headers = {"HTTP_X_STOCKFLOW_OFFLINE_DEVICE": "a" * 64,
                   "HTTP_X_STOCKFLOW_OFFLINE_NONCE": nonce}
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {access}", **headers)
        first = Customer.objects.create(company=self.brand, agent=self.agent, name="Retained")
        unchanged = Customer.objects.create(company=self.brand, agent=self.agent, name="Unchanged")
        snapshot = self.directory(secure=True, profile="native-v1")
        query = dict(profile="native-v1", scope=snapshot["scope"], since=snapshot["cursor"])
        saved = self.directory(secure=True, **query)
        grant = json.loads(base64.b64decode(saved["offline_entitlement"]["payload"]))
        self.assertEqual({key: grant[key] for key in (
            "schema", "projection_schema", "session", "nonce", "cursor", "scope", "projection", "tenant",
            "user", "role", "credential_generation", "device", "origin", "workspace",
        )}, {
            "schema": 2, "projection_schema": 2, "session": access["session"], "nonce": nonce,
            "cursor": saved["cursor"], "scope": saved["scope"], "projection": "customers", "tenant": self.brand.pk,
            "user": self.agent_user.pk, "role": "AGENT", "credential_generation": self.agent_user.credential_generation,
            "device": "a" * 64, "origin": "https://testserver", "workspace": saved["workspace"],
        })
        self.assertGreater(grant["expires_at"], access["exp"] * 1000)
        self.assertEqual(grant["expires_at"], min(grant["issued_at"] + 8 * 3600 * 1000,
                                                 access["session_expires"] * 1000))

        access.set_exp(lifetime=timedelta(seconds=-1))
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {access}", **headers)
        denied = self.client.get("/api/sync/snapshot/", {"entity": "customers", "protocol": 2, **query}, secure=True)
        self.assertEqual(denied.status_code, 401)
        self.assertNotIn("offline_entitlement", denied.data)
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {saved['offline_entitlement']['payload']}", **headers)
        self.assertEqual(self.client.get("/api/sync/snapshot/", secure=True).status_code, 401)

        renewed = rotate_refresh(pair["refresh"])["access"]
        headers["HTTP_X_STOCKFLOW_OFFLINE_NONCE"] = "c" * 64
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {renewed}", **headers)
        quiet = self.directory(secure=True, **query)
        next_grant = json.loads(base64.b64decode(quiet["offline_entitlement"]["payload"]))
        self.assertEqual(next_grant["nonce"], "c" * 64)
        self.assertEqual(next_grant["session"], grant["session"])
        self.assertEqual((quiet["cursor"], quiet["rows"], quiet["removed_ids"]), (saved["cursor"], [], []))
        first.agent = None
        first.save(update_fields=["agent"])
        changed = self.directory(secure=True, **query)
        self.assertEqual((changed["rows"], changed["removed_ids"]), ([], [first.pk]))
        self.assertNotIn(unchanged.pk, changed["removed_ids"])

    def test_native_v2_never_extends_legacy_or_catalogue_deadlines(self):
        from types import SimpleNamespace

        now = timezone.now()
        expires = int((now + timedelta(minutes=10)).timestamp())
        headers = {"Authorization": "Bearer fixture", "X-StockFlow-Offline-Device": "a" * 64,
                   "X-StockFlow-Offline-Nonce": "b" * 64}
        request = SimpleNamespace(
            user=self.admin, auth={"session": "db:fixture", "exp": expires},
            headers=headers, scheme="https", get_host=lambda: "fixture.invalid",
        )
        args = dict(scope=f"{self.brand.pk}:{self.admin.pk}:ADMIN::0", workspace=f"catalogue:{self.brand.pk}",
                    projection="catalogue", cursor="9", source="generation-2", now=now)
        decode = lambda **limits: json.loads(base64.b64decode(native_entitlement(request, **args, **limits)["payload"]))
        self.assertEqual(decode()["expires_at"], expires * 1000)
        request.auth.update(session_expires=expires + 86400,
                            session_authority=[self.brand.pk, self.admin.role, self.admin.business])
        catalogue_until = now + timedelta(minutes=30)
        permission_until = now + timedelta(minutes=20)
        self.assertEqual(decode(catalogue_until=catalogue_until)["expires_at"], int(catalogue_until.timestamp() * 1000))
        self.assertEqual(decode(catalogue_until=catalogue_until, permission_until=permission_until)["expires_at"],
                         int(permission_until.timestamp() * 1000))
        self.assertEqual(decode()["source"], "generation-2")
        headers["X-StockFlow-Offline-Nonce"] = "invalid"
        self.assertIsNone(native_entitlement(request, **args))

    def test_native_entitlement_denied_after_session_revocation(self):
        from apps.accounts.authentication import revoke_access

        token = AccessToken.for_user(self.admin)
        token["session"] = f"db:offline-{uuid4()}"
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {token}",
                                HTTP_X_STOCKFLOW_OFFLINE_DEVICE="a" * 64)
        path = "/api/sync/snapshot/"
        query = {"entity": "customers", "profile": "native-v1", "protocol": 2}
        snapshot = self.client.get(path, query, secure=True)
        self.assertEqual(snapshot.status_code, 200)
        query.update(scope=snapshot.data["scope"], since=snapshot.data["cursor"])
        self.assertIn("offline_entitlement", self.client.get(path, query, secure=True).data)
        revoke_access(token)
        denied = self.client.get(path, query, secure=True)
        self.assertEqual(denied.status_code, 401)
        self.assertNotIn("offline_entitlement", denied.data)

    def test_initial_pages_catch_up_changes_and_minimize_personal_fields(self):
        self.client.force_authenticate(self.admin)
        first = Customer.objects.create(company=self.brand, name="First", contact="9876", address="Private address")
        second = Customer.objects.create(company=self.brand, name="Second")
        Customer.objects.create(company=Brand.objects.create(name="Other"), name="Private tenant")
        page = self.directory(limit=1)
        self.assertEqual([row["id"] for row in page["rows"]], [first.id])
        self.assertNotIn("contact", page["rows"][0])
        self.assertNotIn("address", page["rows"][0])
        first.name = "Updated"
        first.save(update_fields=["name"])
        third = Customer.objects.create(company=self.brand, name="Third")
        final = self.directory(limit=1, snapshot=page["next_snapshot"])
        self.assertEqual([row["id"] for row in final["rows"]], [second.id])
        self.assertIsNone(final["next_snapshot"])
        delta = self.directory(scope=page["scope"], since=page["cursor"])
        self.assertEqual([(row["id"], row["name"]) for row in delta["rows"]], [(first.id, "Updated"), (third.id, "Third")])
        self.assertEqual(self.directory(scope=page["scope"], since=delta["cursor"])["rows"], [])

    def test_native_profiles_page_and_update_only_authorized_records(self):
        from datetime import datetime, timedelta

        customer = Customer.objects.create(company=self.brand, agent=self.agent, name="Assigned",
            contact="123456", address="Originally retained", gst_registration_type="CONSUMER",
            email="private@example.invalid", pan="PRIVATE")
        Customer.objects.create(company=self.brand, name="Unassigned", address="Outside agent scope")
        Customer.objects.create(company=Brand.objects.create(name="Other"), name="Other",
                                address="Outside business scope")
        self.client.force_authenticate(self.agent_user)
        default = self.directory()
        profile = self.directory(profile="native-v1", limit=1)
        self.assertNotEqual(profile["scope"], default["scope"])
        self.assertNotIn("profile", default["rows"][0])
        self.assertEqual(profile["profile"], "native-v1")
        self.assertIsNone(profile["next_snapshot"])
        self.assertEqual(datetime.fromisoformat(profile["authorized_until"]) -
                         datetime.fromisoformat(profile["server_time"]), timedelta(minutes=15))
        row, = profile["rows"]
        self.assertEqual(row["id"], customer.pk)
        self.assertEqual(row["profile"]["address"], "Originally retained")
        self.assertEqual(row["profile"]["contact"], "123456")
        self.assertEqual(row["profile"]["gst_registration_type"], "CONSUMER")
        self.assertNotIn("pan", row["profile"])
        self.assertNotIn("email", row["profile"])
        self.assertEqual(self.directory(scope=profile["scope"], since=profile["cursor"])["mode"], "reset")

        customer.address = "Updated profile"
        customer.save(update_fields=["address"])
        delta = self.directory(profile="native-v1", scope=profile["scope"], since=profile["cursor"])
        self.assertEqual(delta["rows"][0]["profile"]["address"], "Updated profile")
        customer.agent = None
        customer.save(update_fields=["agent"])
        revoked = self.directory(profile="native-v1", scope=profile["scope"], since=delta["cursor"])
        self.assertEqual(revoked["rows"], [])
        self.assertEqual(revoked["removed_ids"], [customer.pk])

    def test_reassigned_customer_is_revoked_and_cursors_are_personal(self):
        second_user = User.objects.create_user(username="second", email="second@example.com", role="AGENT", brand=self.brand)
        second_agent = Agent.objects.create(user=second_user, contact="2")
        customer = Customer.objects.create(company=self.brand, agent=self.agent, name="Assigned")
        self.client.force_authenticate(self.agent_user)
        original = self.directory()
        self.assertEqual([row["id"] for row in original["rows"]], [customer.id])
        self.client.force_authenticate(second_user)
        new_owner = self.directory()
        self.assertEqual(new_owner["rows"], [])
        self.assertEqual(self.directory(scope=original["scope"], since=original["cursor"])["mode"], "reset")
        customer.agent = second_agent
        customer.save(update_fields=["agent"])
        new_rows = self.directory(scope=new_owner["scope"], since=new_owner["cursor"])["rows"]
        self.assertEqual([row["id"] for row in new_rows], [customer.id])
        self.client.force_authenticate(self.agent_user)
        revoked = self.directory(scope=original["scope"], since=original["cursor"])
        self.assertEqual(revoked["rows"], [])
        self.assertEqual(revoked["removed_ids"], [customer.id])

    def test_deactivated_customer_is_removed_and_reactivation_restores_access(self):
        customer = Customer.objects.create(company=self.brand, agent=self.agent, name="Assigned")
        self.client.force_authenticate(self.agent_user)
        original = self.directory()
        self.assertEqual([row["id"] for row in original["rows"]], [customer.id])

        customer.is_active = False
        customer.save(update_fields=["is_active"])
        removed = self.directory(scope=original["scope"], since=original["cursor"])
        self.assertEqual(removed["rows"], [])
        self.assertEqual(removed["removed_ids"], [customer.id])
        events = self.client.get("/api/sync/changes/", {"cursor": original["cursor"]}).data["changes"]
        self.assertEqual([(event["entity_id"], event["action"], event["scope"]) for event in events],
                         [(str(customer.id), "invalidated", f"agent:{self.agent.id}")])

        customer.is_active = True
        customer.save(update_fields=["is_active"])
        restored = self.directory(scope=removed["scope"], since=removed["cursor"])
        self.assertEqual([row["id"] for row in restored["rows"]], [customer.id])
        self.assertEqual(restored["removed_ids"], [])

    def test_imported_customer_review_revokes_agent_row_without_hiding_admin_row(self):
        from apps.tally.models import TallyAgentGroupAssignment, TallyCompanyConnection

        connection = TallyCompanyConnection.objects.create(company=self.brand)
        group = TallyLedgerGroup.objects.create(company=self.brand, connection=connection,
                                               external_id="assigned", name="Assigned")
        ledger = TallyLedger.objects.create(company=self.brand, connection=connection,
                                           external_id="imported", name="Imported", parent_group=group)
        TallyAgentGroupAssignment.objects.create(company=self.brand, group=group, agent=self.agent)
        customer = Customer.objects.create(company=self.brand, agent=self.agent, name="Imported",
                                           source="TALLY", tally_ledger=ledger, tally_ancestry=[group.pk],
                                           import_status="ACTIVE")
        outsider = User.objects.create_user(username="unassigned", email="unassigned@example.com",
                                            role="AGENT", brand=self.brand)
        Agent.objects.create(user=outsider)
        self.client.force_authenticate(self.admin)
        admin_checkpoint = self.directory()
        self.client.force_authenticate(self.agent_user)
        original = self.directory()
        self.assertEqual([row["id"] for row in original["rows"]], [customer.id])

        customer.import_status = "REVIEW"
        customer.save(update_fields=["import_status"])
        removed = self.directory(scope=original["scope"], since=original["cursor"])
        self.assertEqual(removed["rows"], [])
        self.assertEqual(removed["removed_ids"], [customer.id])
        events = self.client.get("/api/sync/changes/", {"cursor": original["cursor"]}).data["changes"]
        self.assertEqual([(event["entity_id"], event["action"], event["scope"]) for event in events],
                         [(str(customer.id), "invalidated", f"agent:{self.agent.id}")])
        self.client.force_authenticate(outsider)
        self.assertEqual(self.client.get("/api/sync/changes/", {"cursor": original["cursor"]}).data["changes"], [])
        self.assertEqual(self.directory()["rows"], [])
        self.client.force_authenticate(self.admin)
        visible = self.directory(scope=admin_checkpoint["scope"], since=admin_checkpoint["cursor"])
        self.assertEqual([row["id"] for row in visible["rows"]], [customer.id])
        self.assertEqual(visible["removed_ids"], [])

        self.client.force_authenticate(self.agent_user)
        for import_status in ("MISSING", "ACTIVE"):
            customer.import_status = import_status
            customer.save(update_fields=["import_status"])
            removed = self.directory(scope=removed["scope"], since=removed["cursor"])
            self.assertEqual([row["id"] for row in removed["rows"]], [customer.id])
            self.assertEqual(removed["removed_ids"], [])

    def test_workspace_switch_rejects_previous_projection_even_on_return(self):
        self.client.force_authenticate(self.admin)
        brand = self.brand
        year_a = CommercialDataset.objects.create(brand=brand, name="Year A", mode="STANDALONE", status="ACTIVE")
        year_b = CommercialDataset.objects.create(brand=brand, name="Year B", mode="STANDALONE", status="ARCHIVED")
        Brand.objects.filter(pk=brand.pk).update(first_managed_at=timezone.now(), workspace_revision=1)
        a = Customer.objects.create(company=brand, dataset=year_a, name="Year A customer")
        b = Customer.objects.create(company=brand, dataset=year_b, name="Year B customer")
        original = self.directory()
        self.assertEqual([row["id"] for row in original["rows"]], [a.id])

        def activate(outgoing, incoming):
            CommercialDataset.objects.filter(pk=outgoing.pk).update(status="ARCHIVED")
            CommercialDataset.objects.filter(pk=incoming.pk).update(status="ACTIVE")
            Brand.objects.filter(pk=brand.pk).update(workspace_revision=F("workspace_revision") + 1)

        activate(year_a, year_b)
        self.assertEqual(self.directory(scope=original["scope"], since=original["cursor"])["mode"], "reset")
        self.assertEqual([row["id"] for row in self.directory()["rows"]], [b.id])
        activate(year_b, year_a)
        self.assertEqual(self.directory(scope=original["scope"], since=original["cursor"])["mode"], "reset")
        self.assertEqual([row["id"] for row in self.directory()["rows"]], [a.id])

    def test_bulk_import_is_available_from_the_existing_agent_cursor(self):
        self.client.force_authenticate(self.agent_user)
        checkpoint = self.directory()
        self.client.force_authenticate(self.admin)
        response = self.client.post("/api/customers/bulk-import/", {
            "customers": [{"name": "Imported directory customer", "agent": self.agent_user.username}],
        }, format="json")
        self.assertEqual(response.status_code, 201, response.data)
        self.client.force_authenticate(self.agent_user)
        delta = self.directory(scope=checkpoint["scope"], since=checkpoint["cursor"])
        self.assertEqual([row["name"] for row in delta["rows"]], ["Imported directory customer"])


class DirectoryLabelTests(SyncTestBase):
    def page(self, entity, **params):
        response = self.client.get("/api/sync/snapshot/", {"entity": entity, "protocol": 2, **params})
        self.assertEqual(response.status_code, 200, response.data)
        return response.data

    def delta(self, entity, checkpoint):
        return self.page(entity, scope=checkpoint["scope"], since=checkpoint["cursor"])

    def rebuilt_rows(self, entity, snapshot):
        rows = list(snapshot["rows"])
        while continuation := snapshot["next_snapshot"]:
            snapshot = self.page(entity, snapshot=continuation)
            rows.extend(snapshot["rows"])
        return rows

    def test_customer_rename_refreshes_only_authorized_orders_even_after_reassignment(self):
        owner = User.objects.create_user(username="new-owner", role="AGENT", brand=self.brand)
        other_agent = Agent.objects.create(user=owner)
        customer = Customer.objects.create(company=self.brand, name="Before", agent=other_agent)
        first = Order.objects.create(customer=customer, agent=self.agent, status="PENDING")
        second = Order.objects.create(customer=customer, agent=other_agent, status="PENDING")
        self.client.force_authenticate(self.agent_user)
        checkpoint = self.page("orders")
        self.assertEqual([row["id"] for row in checkpoint["rows"]], [first.pk])

        customer.name = "After"
        customer.save(update_fields=["name"])
        delta = self.delta("orders", checkpoint)
        self.assertEqual([(row["id"], row["name"]) for row in delta["rows"]], [(first.pk, "After")])
        self.assertEqual(delta["removed_ids"], [])
        changes = self.client.get("/api/sync/changes/", {"cursor": checkpoint["cursor"]}).data["changes"]
        self.assertEqual([(event["entity"], event["entity_id"]) for event in changes],
                         [("order_customer_label", str(customer.pk))])

        self.client.force_authenticate(owner)
        other = self.page("orders")
        self.assertEqual([row["id"] for row in other["rows"]], [second.pk])

    def test_renames_over_the_delta_window_rebuild_complete_authorized_projections(self):
        count = 105
        customers = Customer.objects.bulk_create([
            Customer(company=self.brand, name=f"Buyer {index}", agent=self.agent) for index in range(count)
        ])
        source = customers[0]
        orders = Order.objects.bulk_create([
            Order(customer=source, agent=self.agent, status="PENDING") for _ in range(count)
        ])
        other_brand = Brand.objects.create(name="Isolated outsider")
        outsider = Customer.objects.create(name="Private", company=other_brand)
        Order.objects.create(customer=outsider, status="PENDING")
        self.client.force_authenticate(self.admin)
        checkpoints = {entity: self.page(entity) for entity in ("customers", "orders")}

        source.name = "Renamed customer"
        source.save()
        self.assertEqual(self.delta("orders", checkpoints["orders"])["mode"], "reset")
        self.agent_user.username = "renamed-agent"
        self.agent_user.save()
        for entity, expected in (("customers", customers), ("orders", orders)):
            with self.subTest(entity=entity):
                reset = self.delta(entity, checkpoints[entity])
                self.assertEqual(reset["mode"], "reset")
                self.assertNotIn("removed_ids", reset)
                self.assertNotIn("cursor", reset)
                first = self.page(entity)
                self.assertEqual(len(first["rows"]), 100)
                rows = self.rebuilt_rows(entity, first)
                self.assertEqual([row["id"] for row in rows], [record.pk for record in expected])
                self.assertEqual({row["agent_name"] for row in rows}, {"renamed-agent"})
                if entity == "orders":
                    self.assertEqual({row["name"] for row in rows}, {"Renamed customer"})
                self.assertEqual(self.delta(entity, first)["rows"], [])


class NamedDirectoryTests(SyncTestBase):
    def test_shared_transport_pages_and_deltas_do_not_depend_on_workspace(self):
        from transports.models import Transport

        first = Transport.objects.create(name="First transport")
        second = Transport.objects.create(name="Second transport")
        Transport.objects.create(name="Inactive", is_active=False)
        self.client.force_authenticate(self.agent_user)
        path = "/api/sync/snapshot/"
        params = {"protocol": 2, "entity": "transports", "limit": 1}
        initial = self.client.get(path, params)
        self.assertEqual(initial.status_code, 200, initial.data)
        self.assertEqual(initial.data["workspace"], f"references:{self.brand.pk}")
        self.assertEqual([row["id"] for row in initial.data["rows"]], [first.pk])
        continuation = self.client.get(path, {**params, "snapshot": initial.data["next_snapshot"]})
        self.assertEqual([row["id"] for row in continuation.data["rows"]], [second.pk])
        first.name = "Renamed transport"
        first.save(update_fields=["name"])
        second.is_active = False
        second.save(update_fields=["is_active"])
        third = Transport.objects.create(name="New transport")
        delta = self.client.get(path, {**params, "limit": 100, "scope": initial.data["scope"],
                                       "since": continuation.data["cursor"]})
        self.assertEqual([(row["id"], row["name"]) for row in delta.data["rows"]],
                         [(first.pk, first.name), (third.pk, third.name)])
        self.assertEqual(delta.data["removed_ids"], [second.pk])
        self.assertEqual(self.client.get(path, {**params, "entity": "agents", "reference_scope": "shared"}).status_code, 403)
        self.assertEqual(self.client.get(path, {**params, "entity": "tally-units"}).status_code, 403)

    def test_agents_are_admin_only_and_deactivation_removes_the_retained_row(self):
        path = "/api/sync/snapshot/"
        params = {"protocol": 2, "entity": "agents"}
        self.client.force_authenticate(self.agent_user)
        self.assertEqual(self.client.get(path, params).status_code, 403)
        self.client.force_authenticate(self.admin)
        initial = self.client.get(path, params)
        self.assertEqual(initial.status_code, 200, initial.data)
        self.assertEqual(initial.data["rows"], [{
            "id": self.agent.id, "user_id": self.agent_user.id, "username": "sync-agent", "name": "sync-agent",
        }])
        self.agent_user.display_name = "Renamed agent"
        self.agent_user.save(update_fields=["display_name"])
        params.update(scope=initial.data["scope"], since=initial.data["cursor"])
        updated = self.client.get(path, params)
        self.assertEqual([row["name"] for row in updated.data["rows"]], ["Renamed agent"])
        self.agent_user.is_active = False
        self.agent_user.save(update_fields=["is_active"])
        removed = self.client.get(path, {**params, "since": updated.data["cursor"]})
        self.assertEqual(removed.data["rows"], [])
        self.assertEqual(removed.data["removed_ids"], [self.agent.id])

    def test_master_reference_uses_verified_coverage_and_workspace_revision(self):
        from apps.tally.models import TallyUnitOfMeasure

        dataset, connection, observation = accounting_fixture(self.brand)
        bind(self.brand, dataset, connection, observation)
        CommercialDataset.objects.filter(pk=dataset.pk).update(status="ACTIVE")
        Brand.objects.filter(pk=self.brand.pk).update(first_managed_at=timezone.now(), workspace_revision=1)
        unit = TallyUnitOfMeasure.objects.create(company=self.brand, connection=connection,
                                                name="Verified unit", external_id=str(uuid4()))
        TallyUnitOfMeasure.objects.create(company=self.brand, connection=connection,
                                         name="Unpublished unit", external_id=str(uuid4()))
        run = TallySyncRun.objects.create(company=self.brand, connection=connection, workspace_revision=1,
                                        status="COMPLETED", source_snapshot_at=timezone.now())
        verified = unit.external_id.replace("-", "")
        checkpoint = TallyMasterCheckpoint.objects.create(connection=connection, workspace_revision=1,
            component="units", baseline=run, publication=run, source={}, cursor=1, evidence={"usable": {verified: True}})
        self.client.force_authenticate(self.admin)
        path = "/api/sync/snapshot/"
        params = {"protocol": 2, "entity": "tally-units"}
        headers = {"HTTP_X_STOCKFLOW_COMMERCIAL_PROTOCOL": "2",
                   "HTTP_X_STOCKFLOW_WORKSPACE": f"{self.brand.pk}:dataset:{dataset.pk}@1"}
        initial = self.client.get(path, params, **headers)
        self.assertEqual(initial.status_code, 200, initial.data)
        self.assertEqual([row["id"] for row in initial.data["rows"]], [unit.pk])
        checkpoint.evidence = {"usable": {}}
        checkpoint.save(update_fields=["evidence"])
        record_change(self.brand.pk, "tally_unit", unit.pk, "invalidated", "administrators", dataset_id=dataset.pk)
        delta = self.client.get(path, {**params, "scope": initial.data["scope"], "since": initial.data["cursor"]}, **headers)
        self.assertEqual(delta.status_code, 200, delta.data)
        self.assertEqual(delta.data["rows"], [])
        self.assertEqual(delta.data["removed_ids"], [unit.pk])
        Brand.objects.filter(pk=self.brand.pk).update(workspace_revision=2)
        self.assertEqual(self.client.get(path, params, **headers).status_code, 409)
        self.assertEqual(self.client.get(path, {**params, "entity": "transports"}, **headers).status_code, 200)

    def test_read_only_catalog_reference_is_bounded_and_keeps_source_identity(self):
        from apps.tally.master_sync import ACTUAL_CATALOG, catalog_reference_id

        dataset, connection, observation = accounting_fixture(self.brand)
        bind(self.brand, dataset, connection, observation)
        CommercialDataset.objects.filter(pk=dataset.pk).update(status="ACTIVE")
        Brand.objects.filter(pk=self.brand.pk).update(first_managed_at=timezone.now(), workspace_revision=1)
        identities = sorted((str(uuid4()), str(uuid4())), key=catalog_reference_id)
        run = TallySyncRun.objects.create(company=self.brand, connection=connection, workspace_revision=1,
                                        status="COMPLETED", source_snapshot_at=timezone.now())
        checkpoint = TallyMasterCheckpoint.objects.create(connection=connection, workspace_revision=1,
            component="units", baseline=run, publication=run, source={"version": ACTUAL_CATALOG}, cursor=1,
            evidence={"usable": {identity.replace("-", ""): True for identity in identities},
                      "records": {identity: {"name": f"Unit {i}", "formal_name": f"Unit {i}", "decimal_places": 0}
                                  for i, identity in enumerate(identities)}})
        self.client.force_authenticate(self.admin)
        args = {"protocol": 2, "entity": "tally-units", "limit": 1}
        headers = {"HTTP_X_STOCKFLOW_COMMERCIAL_PROTOCOL": "2",
                   "HTTP_X_STOCKFLOW_WORKSPACE": f"{self.brand.pk}:dataset:{dataset.pk}@1"}
        path = "/api/sync/snapshot/"
        self.assertEqual(self.client.get(path, args, **headers).status_code, 403)
        with patch("apps.tally.views._catalog_checkpoint", return_value=checkpoint):
            first = self.client.get(path, args, **headers)
            self.assertEqual(first.status_code, 200, first.data)
            self.assertTrue(first.data["reference_options"]["catalog_only"])
            row = first.data["rows"][0]
            self.assertEqual(row["id"], catalog_reference_id(identities[0]))
            self.assertEqual(row["external_id"], identities[0])
            self.assertTrue(row["catalog_only"])
            last = self.client.get(path, {**args, "snapshot": first.data["next_snapshot"]}, **headers)
            self.assertEqual(last.data["rows"][0]["external_id"], identities[1])

    def test_unbound_supplier_workspace_returns_no_directory_rows(self):
        params = {"protocol": 2, "entity": "suppliers"}
        self.client.force_authenticate(self.agent_user)
        self.assertEqual(self.client.get("/api/sync/snapshot/", params).status_code, 403)
        self.client.force_authenticate(self.admin)
        response = self.client.get("/api/sync/snapshot/", params)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["rows"], [])

    def test_supplier_directory_uses_current_published_master_coverage(self):
        dataset, connection, observation = accounting_fixture(self.brand)
        bind(self.brand, dataset, connection, observation)
        CommercialDataset.objects.filter(pk=dataset.pk).update(status="ACTIVE")
        Brand.objects.filter(pk=self.brand.pk).update(first_managed_at=timezone.now(), workspace_revision=1)
        group = TallyLedgerGroup.objects.create(
            company=self.brand, connection=connection, external_id="creditors", name="Creditors", path="Creditors",
        )
        usable = uuid4()
        supplier = TallyLedger.objects.create(company=self.brand, connection=connection, external_id=str(usable),
            name="Published supplier", parent_group=group, party_type="SUPPLIER", address="Private address")
        TallyLedger.objects.create(company=self.brand, connection=connection, external_id=str(uuid4()),
            name="Outside publication", parent_group=group, party_type="SUPPLIER")
        run = TallySyncRun.objects.create(company=self.brand, connection=connection, workspace_revision=1,
                                        status="COMPLETED", source_snapshot_at=timezone.now())
        checkpoint = TallyMasterCheckpoint.objects.create(connection=connection, workspace_revision=1, component="ledgers",
            baseline=run, publication=run, source={}, cursor=1, evidence={"usable": {usable.hex: True}})
        self.client.force_authenticate(self.admin)
        path = "/api/sync/snapshot/"
        params = {"protocol": 2, "entity": "suppliers"}
        original = self.client.get(path, params)
        self.assertEqual(original.status_code, 200, original.data)
        self.assertEqual(original.data["rows"], [{
            "id": supplier.id, "name": supplier.name, "parent_group_id": group.id, "parent_group_path": "Creditors",
        }])
        checkpoint.evidence = {"usable": {}}
        checkpoint.save(update_fields=["evidence"])
        record_change(self.brand.id, "supplier", supplier.pk, "updated", "administrators", dataset_id=dataset.pk)
        delta = self.client.get(path, {**params, "scope": original.data["scope"], "since": original.data["cursor"]})
        self.assertEqual(delta.data["rows"], [])
        self.assertEqual(delta.data["removed_ids"], [supplier.id])


class ChangeLogTests(SyncTestBase):
    def test_order_read_status_is_private_to_the_viewing_user(self):
        customer = Customer.objects.create(company=self.brand, name="Read fixture", agent=self.agent)
        order = Order.objects.create(customer=customer, agent=self.agent, status="PENDING")
        marker = tail_cursor(self.brand.pk)
        self.client.force_authenticate(self.agent_user)
        for _ in range(2):
            response = self.client.post(f"/api/orders/{order.pk}/mark-viewed/")
            self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(self.client.get("/api/orders/my-viewed-ids/").data, [order.pk])
        changes = self.client.get("/api/sync/changes/", {"cursor": marker}).data["changes"]
        self.assertEqual([(event["entity"], event["entity_id"], event["scope"]) for event in changes],
                         [("order_read", "0", f"user:{self.agent_user.pk}")])
        self.client.force_authenticate(self.admin)
        self.assertEqual(self.client.get("/api/orders/my-viewed-ids/").data, [])
        self.assertEqual(self.client.get("/api/sync/changes/", {"cursor": marker}).data["changes"], [])

    def test_shared_reference_mutations_publish_exact_durable_changes(self):
        from apps.items.models import ItemCategory
        from transports.models import Transport

        other = Brand.objects.create(name="Other reference reader")
        with transaction.atomic():
            category = ItemCategory.objects.create(name="Reference test category")
            transport = Transport.objects.create(name="Reference test transport")
            transport.is_active = False
            transport.save(update_fields=["is_active"])
            category_id = category.pk
            category.delete()
        with transaction.atomic():
            Transport.objects.create(name="Rolled back reference")
            transaction.set_rollback(True)

        for company in (self.brand, other):
            changes = SyncChange.objects.filter(company_id=company.pk).order_by("seq")
            self.assertEqual(list(changes.values_list("entity", "scope", "entity_id", "action")), [
                ("item_category", "company", str(category_id), "updated"),
                ("transport", "company", str(transport.pk), "updated"),
                ("transport", "company", str(transport.pk), "updated"),
                ("item_category", "company", str(category_id), "deleted"),
            ])

    def test_tally_configuration_and_fleet_pause_events_are_administrator_only(self):
        from apps.tally.models import TallyCompanyConnection, TallyFleetState

        connection = TallyCompanyConnection.objects.create(company=self.brand)
        fleet = TallyFleetState.objects.create(connection=connection, workspace_revision=0, scope={})
        fleet.installations = {"test": {}}
        fleet.save(update_fields=["installations"])
        fleet.pause = {"id": "test"}
        fleet.save(update_fields=["pause"])
        connection.sales_rules = []
        connection.save(update_fields=["sales_rules"])

        self.client.force_authenticate(self.admin)
        admin = self.client.get("/api/sync/changes/").data["changes"]
        self.assertEqual([event["entity"] for event in admin],
                         ["tally_status", "tally_status", "tally_configuration"])
        self.client.force_authenticate(self.agent_user)
        self.assertEqual(self.client.get("/api/sync/changes/").data["changes"], [])

    def test_stock_edit_appends_one_batch_after_commit(self):
        item = Item.objects.create(name="Stock edit", price="100", type="gents", brand=self.brand)
        variant = ItemVariant.objects.create(item=item)
        size = ItemVariantSize.objects.create(item_variant=variant, size="M,L,XL", stock=5)
        before = tail_cursor(self.brand.id)
        self.client.force_authenticate(self.admin)

        with self.captureOnCommitCallbacks(execute=False) as callbacks:
            result = self.client.patch(f"/api/items/{item.pk}/", {
                "variants": [{"id": variant.pk, "sizes": [{"size": size.size, "stock": 8}]}],
            }, format="json")
        self.assertEqual(result.status_code, 200, result.data)
        self.assertEqual(tail_cursor(self.brand.id), before)
        pending = PendingPublicationChanges.objects.get(company_id=self.brand.pk)
        self.assertIn("inventory", {entry["entity"] for entry in pending.entries})
        self.assertEqual(len(callbacks), 1)

        with patch("apps.sync.events.publish_changes") as publish:
            with self.captureOnCommitCallbacks(execute=True):
                callbacks[0]()
            publish.assert_called_once()
            self.assertEqual(len(publish.call_args.args[0]), len(pending.entries))
        self.assertFalse(PendingPublicationChanges.objects.filter(pk=pending.pk).exists())
        self.assertEqual(tail_cursor(self.brand.id), before + len(pending.entries))
        size.refresh_from_db()
        self.assertEqual(size.stock, 8)

    def test_retained_order_details_follow_the_authorized_workspace_and_minimize_fields(self):
        customer = Customer.objects.create(company=self.brand, name="Buyer", contact="1234",
                                           address="Private address", agent=self.agent)
        order = Order.objects.create(customer=customer, agent=self.agent, status="PENDING", notes="Private note")
        path = f"/api/orders/{order.pk}/"
        self.client.force_authenticate(self.admin)
        self.assertNotIn("retained_detail", self.client.get(path).data)
        response = self.client.get(path, {"retain": 1}, HTTP_X_STOCKFLOW_WORKSPACE=f"{self.brand.pk}:legacy")
        self.assertEqual(response.status_code, 200, response.data)
        retained = response.data["retained_detail"]
        self.assertEqual(retained["workspace"], f"{self.brand.pk}:legacy")
        self.assertEqual(retained["order"]["customer_details"], {"id": customer.pk, "name": "Buyer"})
        self.assertNotIn("notes", retained["order"])
        self.assertNotIn("reservation_snapshot", retained["order"])
        self.assertEqual(self.client.get(path, {"retain": 1}, HTTP_X_STOCKFLOW_WORKSPACE=f"{self.brand.pk}:old").status_code, 409)
        other = User.objects.create_user(username="other-agent", email="other-agent@example.com",
                                         role="AGENT", brand=self.brand)
        Agent.objects.create(user=other)
        self.client.force_authenticate(other)
        self.assertEqual(self.client.get(path, {"retain": 1}).status_code, 404)
        order.status = "DISPATCHED"
        order.dispatched_at = timezone.now() - timedelta(days=31)
        order.save(update_fields=["status", "dispatched_at"])
        self.client.force_authenticate(self.admin)
        historical = self.client.get(path, {"retain": 1})
        self.assertEqual(historical.status_code, 200, historical.data)
        self.assertNotIn("retained_detail", historical.data)

    def test_native_order_history_retains_old_prices_and_removes_only_changed_orders(self):
        from apps.orders.models import DispatchInvoice, OrderItem, OrderLog

        buyer = Customer.objects.create(company=self.brand, agent=self.agent, name="Buyer", address="Private")
        item = Item.objects.create(name="Current shirt", price="999.00", brand=self.brand)
        old = Order.objects.create(customer=buyer, agent=self.agent, status="DISPATCHED", notes="Historical delivery",
                                   dispatched_at=timezone.now() - timedelta(days=120))
        OrderItem.objects.create(order=old, item=item, item_name="Former shirt", item_price="17.25",
                                 quantity=2, packed_quantity=6, size_group="M,L,XL")
        OrderLog.objects.create(order=old, action="DISPATCHED")
        proof = DispatchInvoice.objects.create(original_order=old, dispatch_order=old, customer=buyer,
            invoice_number="Offline order document", sequence=1, total="103.50", dispatched_at=old.dispatched_at)
        pending = Order.objects.create(customer=buyer, agent=self.agent, status="PENDING")
        pending_id = pending.pk
        Order.objects.create(customer=buyer, agent=self.agent, created_by=self.agent_user, status="DRAFT")
        params = {"entity": "orders", "protocol": 2, "profile": "native-history-v1", "limit": 1}
        headers = {"HTTP_X_STOCKFLOW_WORKSPACE": f"{self.brand.pk}:legacy"}
        path = "/api/sync/snapshot/"
        self.client.force_authenticate(self.agent_user)
        first = self.client.get(path, params, **headers)
        self.assertEqual(first.status_code, 200, first.data)
        row = first.data["rows"][0]
        self.assertEqual((row["id"], row["notes"], row["line_value"]), (old.pk, old.notes, "103.50"))
        self.assertEqual(row["customer_details"], {"id": buyer.pk, "name": buyer.name})
        self.assertEqual(row["history"][0]["action"], "DISPATCHED")
        self.assertEqual(row["items"][0]["item_name"], "Former shirt")
        self.assertEqual(row["dispatch_invoices"], [{"id": proof.pk, "invoice_number": proof.invoice_number}])
        self.assertNotIn("reservation_snapshot", row)
        last = self.client.get(path, {**params, "snapshot": first.data["next_snapshot"]}, **headers)
        self.assertEqual([order["id"] for order in last.data["rows"]], [pending.pk])
        self.assertIsNone(last.data["next_snapshot"])
        other = User.objects.create_user(username="next-agent", email="next@fixture.invalid", role="AGENT", brand=self.brand)
        new_agent = Agent.objects.create(user=other)
        buyer.agent = new_agent
        buyer.save(update_fields=["agent"])
        pending.delete()
        changed = self.client.get(path, {**params, "scope": last.data["scope"], "since": last.data["cursor"]}, **headers)
        self.assertEqual(changed.data["removed_ids"], [pending_id])
        current = self.client.get(path, params, **headers)
        self.assertEqual([order["id"] for order in current.data["rows"]], [old.pk])
        self.client.force_authenticate(other)
        self.assertEqual(self.client.get(path, params, **headers).data["rows"], [])
        self.assertEqual(self.client.get(path, {**params, "entity": "order-archives"}, **headers).status_code, 403)

    def test_native_order_history_revokes_removed_business_ownership_without_exposing_other_orders(self):
        from apps.orders.models import OrderItem

        self.admin.business = "gents"
        self.admin.save(update_fields=["business"])
        buyer = Customer.objects.create(company=self.brand, agent=self.agent, name="Buyer")
        order = Order.objects.create(customer=buyer, agent=self.agent, status="PACKED")
        gents = OrderItem.objects.create(order=order, item_type="gents", quantity=1)
        OrderItem.objects.create(order=order, item_type="kids", quantity=1)
        other = Order.objects.create(customer=buyer, agent=self.agent, status="PACKED")
        OrderItem.objects.create(order=other, item_type="kids", quantity=1)
        self.client.force_authenticate(self.admin)
        path = "/api/sync/snapshot/"
        params = {"entity": "orders", "protocol": 2, "profile": "native-history-v1"}
        initial = self.client.get(path, params)
        self.assertEqual([row["id"] for row in initial.data["rows"]], [order.pk])
        gents.delete()
        result = self.client.get(path, {**params, "scope": initial.data["scope"], "since": initial.data["cursor"]})
        self.assertEqual(result.data["rows"], [])
        self.assertEqual(result.data["removed_ids"], [order.pk])

    def test_retained_orders_are_recent_minimized_and_delta_scoped(self):
        customer = Customer.objects.create(company=self.brand, name="Buyer", address="private", agent=self.agent)
        pending = Order.objects.create(customer=customer, agent=self.agent, status="PENDING", notes="private")
        Order.objects.create(customer=customer, agent=self.agent, status="DISPATCHED",
                             dispatched_at=timezone.now() - timedelta(days=31))
        Order.objects.create(customer=customer, agent=self.agent, created_by=self.agent_user, status="DRAFT")
        foreign = Brand.objects.create(name="Other")
        Order.objects.create(customer=Customer.objects.create(company=foreign, name="Other"), status="PENDING")
        self.client.force_authenticate(self.admin)
        initial = self.client.get("/api/sync/snapshot/", {"entity": "orders", "protocol": 2})
        self.assertEqual(initial.status_code, 200, initial.data)
        self.assertEqual([row["id"] for row in initial.data["rows"]], [pending.pk])
        self.assertEqual(initial.data["rows"][0]["name"], "Buyer")
        self.assertNotIn("notes", initial.data["rows"][0])
        self.assertNotIn("address", initial.data["rows"][0])
        pending.status = "PACKED"
        pending.save(update_fields=["status"])
        delta = self.client.get("/api/sync/snapshot/", {
            "entity": "orders", "protocol": 2, "scope": initial.data["scope"], "since": initial.data["cursor"],
        })
        self.assertEqual([(row["id"], row["status"]) for row in delta.data["rows"]], [(pending.pk, "PACKED")])
        self.client.force_authenticate(self.agent_user)
        response = self.client.get("/api/sync/snapshot/", {
            "entity": "orders", "protocol": 2, "scope": initial.data["scope"], "since": initial.data["cursor"],
        })
        self.assertEqual(response.data["mode"], "reset")

    def test_order_reservation_and_release_reach_assigned_catalogues(self):
        item = Item.objects.create(name="Reserved shirt", price="100", type="gents", brand=self.brand)
        variant = ItemVariant.objects.create(item=item)
        ItemVariantSize.objects.create(item_variant=variant, size="M,L,XL", stock=5)
        AgentItem.objects.create(agent=self.agent, variant=variant)
        customer = Customer.objects.create(company=self.brand, name="Buyer", agent=self.agent)
        order = Order.objects.create(customer=customer, agent=self.agent, created_by=self.agent_user, status="DRAFT")
        self.client.force_authenticate(self.agent_user)
        initial = self.client.get("/api/items/sync/", {"protocol": 2}).data
        added = self.client.post(f"/api/orders/{order.id}/add-item/", {
            "qr_code": str(variant.qr_code), "quantity": 5, "size_group": "M,L,XL",
        }, format="json")
        self.assertEqual(added.status_code, 201, added.data)
        after = self.client.get("/api/items/sync/", {
            "protocol": 2, "scope": initial["scope"], "since": initial["cursor"],
        }).data
        self.assertEqual([row["id"] for row in after["items"]], [item.pk])
        self.assertEqual(after["items"][0]["variants"][0]["sizes"][0]["stock"], 0)
        self.assertIsNotNone(after["items"][0]["out_of_stock_since"])
        line = order.items.get()
        deleted = self.client.delete(f"/api/orders/{order.id}/delete-item/{line.id}/")
        self.assertEqual(deleted.status_code, 200, deleted.data)
        restored = self.client.get("/api/items/sync/", {
            "protocol": 2, "scope": after["scope"], "since": after["cursor"],
        }).data
        self.assertEqual(restored["items"][0]["variants"][0]["sizes"][0]["stock"], 5)
        self.assertIsNone(restored["items"][0]["out_of_stock_since"])
        self.assertFalse(order.items.exists())

    def test_assigned_qr_reports_available_stock_once_and_denies_removed_variant(self):
        item = Item.objects.create(name="Assigned shirt", price="100", type="gents", brand=self.brand)
        variant = ItemVariant.objects.create(item=item)
        ItemVariantSize.objects.create(item_variant=variant, size="S", stock=4)
        ItemVariantSize.objects.create(item_variant=variant, size="M,L,XL", stock=4)
        ItemVariantSize.objects.create(item_variant=variant, size="XXL", stock=4)
        assignment = AgentItem.objects.create(agent=self.agent, variant=variant)
        customer = Customer.objects.create(company=self.brand, name="Buyer", agent=self.agent)
        order = Order.objects.create(customer=customer, agent=self.agent, created_by=self.agent_user, status="DRAFT")
        order.items.create(item=item, variant=variant, item_type="gents", item_name=item.name, item_price=item.price,
                           quantity=2, size_group="S,M,L,XL,XXL", stock_reserved=True)
        self.client.force_authenticate(self.agent_user)
        params = {"qr_code": str(variant.qr_code), "order_id": order.pk}
        availability = self.client.get("/api/items/by-qr/out-of-stock/", params)
        self.assertEqual(availability.status_code, 200, availability.data)
        self.assertEqual(availability.data["group_stock"]["S,M,L,XL,XXL"], 4)
        assignment.delete()
        self.assertEqual(self.client.get("/api/items/by-qr/", params).status_code, 400)
        self.assertEqual(self.client.get("/api/items/by-qr/out-of-stock/", params).status_code, 403)
        self.assertEqual(self.client.get("/api/items/stock-list/", {"item": item.pk}).data, [])

    def test_publication_events_recover_once_before_a_later_change(self):
        with transaction.atomic(), defer_publication_changes(self.brand.id):
            record_change(self.brand.id, "customer", 11, "updated")
            record_change(self.brand.id, "customer", 11, "invalidated", "agent:3")
            self.assertEqual(tail_cursor(self.brand.id), 0)
        later = record_change(self.brand.id, "order", 20, "created")
        flush_publication_changes(self.brand.id)
        self.assertEqual(later.seq, 3)
        self.assertEqual(list(SyncChange.objects.values_list("seq", "entity_id", "action")), [
            (1, "11", "updated"), (2, "11", "invalidated"), (3, "20", "created"),
        ])

    def test_rolled_back_publication_events_are_unrecoverable(self):
        with self.assertRaisesMessage(RuntimeError, "publication rolled back"):
            with transaction.atomic():
                with defer_publication_changes(self.brand.id):
                    record_change(self.brand.id, "financial", 0, "invalidated")
                raise RuntimeError("publication rolled back")
        flush_publication_changes(self.brand.id)
        self.assertEqual(tail_cursor(self.brand.id), 0)

    def test_sequence_is_monotonic(self):
        first = record_change(self.brand.id, "customer", 1, "created")
        second = record_change(self.brand.id, "customer", 2, "created")
        self.assertEqual((first.seq, second.seq), (1, 2))
        self.assertEqual(tail_cursor(self.brand.id), 2)

    def test_rollback_discards_change_and_sequence(self):
        try:
            with transaction.atomic():
                record_change(self.brand.id, "customer", 1, "created")
                raise RuntimeError("boom")
        except RuntimeError:
            pass
        self.assertFalse(SyncChange.objects.exists())
        self.assertFalse(SyncSequence.objects.exists())

    def test_business_write_is_not_rolled_back_by_sync_bookkeeping(self):
        customer = Customer.objects.create(
            name="Write Stays", contact="2", company=self.brand, agent=self.agent
        )
        self.assertTrue(Customer.objects.filter(pk=customer.pk).exists())
        self.assertTrue(
            SyncChange.objects.filter(entity="customer", entity_id=str(customer.pk)).exists()
        )

    def test_transactional_customer_write_rolls_back_when_change_append_fails(self):
        with patch("apps.sync.events._record_changes", side_effect=DatabaseError("append failed")):
            with self.assertRaisesMessage(DatabaseError, "append failed"), transaction.atomic():
                Customer.objects.create(name="Unpublished", contact="3", company=self.brand, agent=self.agent)

        self.assertFalse(Customer.objects.filter(name="Unpublished").exists())
        self.assertEqual(tail_cursor(self.brand.id), 0)

    def test_batched_customer_write_rolls_back_when_change_append_fails(self):
        with patch("apps.sync.events._record_changes", side_effect=DatabaseError("append failed")):
            with self.assertRaisesMessage(DatabaseError, "append failed"), transaction.atomic():
                with batch_customer_publication_changes(self.brand.id, None):
                    Customer.objects.create(name="Unpublished batch", company=self.brand, agent=self.agent)

        self.assertFalse(Customer.objects.filter(name="Unpublished batch").exists())
        self.assertEqual(tail_cursor(self.brand.id), 0)
        self.assertFalse(SyncChange.objects.exists())

        with transaction.atomic(), batch_customer_publication_changes(self.brand.id, None):
            first = Customer.objects.create(name="Published first", company=self.brand, agent=self.agent)
            second = Customer.objects.create(name="Published second", company=self.brand, agent=self.agent)

        self.assertEqual(Customer.objects.filter(pk__in=[first.pk, second.pk]).count(), 2)
        self.assertEqual(list(SyncChange.objects.values_list("seq", "entity", "entity_id", "scope")), [
            (1, "customer", str(first.pk), f"agent:{self.agent.pk}"),
            (2, "customer", str(second.pk), f"agent:{self.agent.pk}"),
        ])

    def test_item_and_inventory_changes_use_item_brand(self):
        item = Item.objects.create(
            name="Sync Shirt", price="100.00", type="gents", brand=self.brand
        )
        variant = ItemVariant.objects.create(item=item)
        size = ItemVariantSize.objects.create(
            item_variant=variant, size="S", stock=5
        )
        item_changes = SyncChange.objects.filter(entity="item", entity_id=str(item.pk))
        inv_changes = SyncChange.objects.filter(
            entity="inventory", entity_id=str(size.pk)
        )
        self.assertTrue(item_changes.exists())
        self.assertTrue(inv_changes.exists())
        self.assertTrue(all(c.company_id == self.brand.id for c in item_changes))
        self.assertTrue(all(c.scope == "company" for c in inv_changes))

    def test_company_scope_fans_out_to_exactly_one_group(self):
        # Members join only the company group; a second group would duplicate
        # every event for every client.
        self.assertEqual(audience_groups(7, "company"), ["sync.company.7"])
        self.assertEqual(
            audience_groups(7, "agent:3"), ["sync.company.7", "sync.agent.3"]
        )

    @override_settings(SYNC_RETENTION_EVENTS=3)
    def test_retention_prunes_and_forces_resync(self):
        for i in range(10):
            record_change(self.brand.id, "customer", i, "created")
        deleted = prune_sync_changes_task()
        self.assertGreaterEqual(deleted, 7)
        self.assertEqual(SyncChange.objects.count(), 3)
        seq = SyncSequence.objects.get(company_id=self.brand.id)
        self.assertEqual(seq.pruned_through_seq, 7)
        self.assertEqual(tail_cursor(self.brand.id), 10)


class SyncApiTests(SyncTestBase):
    def test_agent_only_sees_shared_and_own_events(self):
        other_user = User.objects.create_user(
            username="other-agent",
            email="other-agent@example.com",
            password="x",
            role="AGENT",
            brand=self.brand,
        )
        other_agent = Agent.objects.create(user=other_user, contact="2")
        mine = Customer.objects.create(
            name="Mine", contact="3", company=self.brand, agent=self.agent
        )
        theirs = Customer.objects.create(
            name="Theirs", contact="4", company=self.brand, agent=other_agent
        )

        self.client.force_authenticate(self.agent_user)
        response = self.client.get("/api/sync/changes/?cursor=0")
        self.assertEqual(response.status_code, 200)
        ids = {
            c["entity_id"]
            for c in response.data["changes"]
            if c["entity"] == "customer"
        }
        self.assertIn(str(mine.pk), ids)
        self.assertNotIn(str(theirs.pk), ids)

        self.client.force_authenticate(self.admin)
        response = self.client.get("/api/sync/changes/?cursor=0")
        ids = {
            c["entity_id"]
            for c in response.data["changes"]
            if c["entity"] == "customer"
        }
        self.assertIn(str(mine.pk), ids)
        self.assertIn(str(theirs.pk), ids)

    def test_pruned_cursor_requests_resync(self):
        for i in range(5):
            record_change(self.brand.id, "customer", i, "created")
        SyncSequence.objects.filter(company_id=self.brand.id).update(
            pruned_through_seq=3
        )
        self.client.force_authenticate(self.admin)
        response = self.client.get("/api/sync/changes/?cursor=1")
        self.assertTrue(response.data["resync_required"])
        self.assertEqual(response.data["changes"], [])

    @override_settings(SYNC_RETENTION_EVENTS=2)
    def test_pruning_between_cursor_check_and_read_requires_resync(self):
        for i in range(5):
            record_change(self.brand.id, "customer", i, "created")
        self.client.force_authenticate(self.admin)

        def prune_after_bounds(company_id):
            bounds = cursor_bounds(company_id)
            prune_sync_changes_task()
            return bounds

        with patch("apps.sync.views.cursor_bounds", side_effect=prune_after_bounds):
            response = self.client.get("/api/sync/changes/?cursor=0&limit=2")

        self.assertEqual(response.status_code, 200, response.data)
        self.assertTrue(response.data["resync_required"])
        self.assertEqual(response.data["changes"], [])
        self.assertFalse(response.data["has_more"])
        self.assertEqual(response.data["next_cursor"], 5)

    @override_settings(SYNC_RETENTION_EVENTS=2)
    def test_pruning_through_requested_cursor_keeps_complete_delta(self):
        for i in range(5):
            record_change(self.brand.id, "customer", i, "created")
        self.client.force_authenticate(self.admin)

        def prune_after_bounds(company_id):
            bounds = cursor_bounds(company_id)
            prune_sync_changes_task()
            return bounds

        with patch("apps.sync.views.cursor_bounds", side_effect=prune_after_bounds):
            response = self.client.get("/api/sync/changes/?cursor=3&limit=2")

        self.assertEqual(response.status_code, 200, response.data)
        self.assertFalse(response.data["resync_required"])
        self.assertEqual([change["sequence"] for change in response.data["changes"]], [4, 5])
        self.assertFalse(response.data["has_more"])
        self.assertEqual(response.data["next_cursor"], 5)

    def test_cursor_pagination(self):
        for i in range(5):
            record_change(self.brand.id, "customer", i, "created")
        self.client.force_authenticate(self.admin)
        first = self.client.get("/api/sync/changes/?cursor=0&limit=2")
        self.assertEqual(len(first.data["changes"]), 2)
        self.assertTrue(first.data["has_more"])
        second = self.client.get(
            f"/api/sync/changes/?cursor={first.data['next_cursor']}&limit=10"
        )
        self.assertFalse(second.data["has_more"])
        self.assertEqual(len(second.data["changes"]), 3)

    def test_ticket_is_ws_scoped_and_resolves(self):
        self.client.force_authenticate(self.admin)
        response = self.client.post("/api/sync/ws-ticket/")
        self.assertEqual(response.status_code, 200)
        self.assertIn("no-store", response["Cache-Control"])
        ticket = response.data["ticket"]
        user = resolve_ticket(ticket)
        self.assertEqual(user.pk, self.admin.pk)
        self.assertIsNone(resolve_ticket("not-a-ticket"))
        self.assertEqual(redeem_ticket(ticket)[0].pk, self.admin.pk)
        self.assertIsNone(redeem_ticket(ticket))

    def test_snapshot_customers_is_company_scoped(self):
        mine = Customer.objects.create(
            name="Mine", contact="5", company=self.brand, agent=self.agent
        )
        other_brand = Brand.objects.create(name="Other Co", email="other@example.com")
        Customer.objects.create(name="Other customer", contact="8", company=other_brand)
        Order.objects.create(customer=mine, agent=self.agent, status="PENDING")
        Order.objects.create(customer=mine, agent=self.agent, status="DRAFT")
        self.client.force_authenticate(self.admin)
        response = self.client.get("/api/sync/snapshot/?entity=customers")
        self.assertEqual(response.status_code, 200)
        rows = response.data["results"]
        self.assertEqual([(row["name"], row["total_orders"]) for row in rows], [("Mine", 1)])

    def test_state_reports_cursor_and_retention(self):
        record_change(self.brand.id, "customer", 1, "created")
        self.client.force_authenticate(self.admin)
        response = self.client.get("/api/sync/state/")
        self.assertEqual(response.data["cursor"], 1)
        self.assertEqual(response.data["company_id"], self.brand.id)


class SyncConsumerTests(TestCase):
    def _communicator(self):
        from config.asgi import application

        return WebsocketCommunicator(application, "/ws/v1/sync/?ticket=test")

    @override_settings(
        CHANNEL_LAYERS={"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}}
    )
    def test_valid_ticket_connects_receives_ready_and_event(self):
        async def run():
            identity = {
                "user_id": 1,
                "role": "ADMIN",
                "company_id": 1,
                "is_superuser": False,
                "agent_id": None,
                "is_active": True,
            }
            communicator = self._communicator()
            with patch(
                "apps.sync.consumers._identity", new=AsyncMock(return_value=identity)
            ), patch("apps.sync.consumers._cursor", new=AsyncMock(return_value=0)), patch(
                "apps.sync.consumers._live_identity", new=AsyncMock(return_value=True),
            ):
                connected, _ = await communicator.connect()
                self.assertTrue(connected)
                ready = await communicator.receive_json_from()
                self.assertEqual(ready["type"], "sync.ready")
                await get_channel_layer().group_send(
                    "sync.company.1",
                    {
                        "type": "sync.event",
                        "payload": {
                            "schema": 1,
                            "event_id": "e",
                            "company_id": 1,
                            "sequence": 1,
                            "cursor": 1,
                            "entity": "item",
                            "entity_id": "1",
                            "action": "updated",
                            "version": 1,
                            "scope": "company",
                            "occurred_at": "2026-01-01T00:00:00+00:00",
                        },
                    },
                )
                event = await communicator.receive_json_from()
                self.assertEqual(event["type"], "sync.event")
                self.assertEqual(event["entity"], "item")
                await communicator.disconnect()

        async_to_sync(run)()

    @override_settings(
        CHANNEL_LAYERS={"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}}
    )
    def test_bad_ticket_is_rejected(self):
        async def run():
            communicator = self._communicator()
            with patch("apps.sync.consumers._identity", new=AsyncMock(return_value=None)):
                connected, code = await communicator.connect()
                self.assertFalse(connected)
                self.assertEqual(code, 4401)

        async_to_sync(run)()

    @override_settings(
        SYNC_REALTIME_ENABLED=False,
        CHANNEL_LAYERS={"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}},
    )
    def test_disabled_realtime_rejects(self):
        async def run():
            communicator = self._communicator()
            connected, code = await communicator.connect()
            self.assertFalse(connected)
            self.assertEqual(code, 4403)

        async_to_sync(run)()

    @override_settings(
        CHANNEL_LAYERS={"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}},
        SYNC_HEARTBEAT_SECONDS=0.05,
        SYNC_HEARTBEAT_TIMEOUT_SECONDS=2,
    )
    def test_hint_batch_and_heartbeat_recovery(self):
        from config.asgi import application

        async def run():
            socket = WebsocketCommunicator(application, "/ws/v1/sync/?ticket=test&mode=hint")
            identity = {"company_id": 1, "role": "AGENT", "user_id": 1}
            with patch("apps.sync.consumers._identity", new=AsyncMock(return_value=identity)), patch(
                "apps.sync.consumers._cursor", new=AsyncMock(side_effect=[10, 14]),
            ), patch("apps.sync.consumers._live_identity", new=AsyncMock(return_value=True)):
                self.assertTrue((await socket.connect())[0])
                self.assertEqual((await socket.receive_json_from())["cursor"], 10)
                await get_channel_layer().group_send("sync.company.1", {
                    "type": "sync.batch", "events": [
                        {"payload": {"company_id": 1, "entity": "order", "entity_id": "private", "sequence": number}}
                        for number in (11, 12)
                    ],
                })
                self.assertEqual(await socket.receive_json_from(), {"type": "sync.hint", "cursor": 12})
                heartbeat = await socket.receive_json_from()
                self.assertEqual((heartbeat["type"], heartbeat["cursor"]), ("ping", 14))
                await socket.disconnect()

        async_to_sync(run)()
