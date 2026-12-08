from unittest.mock import AsyncMock, patch

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from channels.testing import WebsocketCommunicator
from django.contrib.auth import get_user_model
from django.db import transaction
from django.test import TestCase, override_settings
from rest_framework.test import APIClient

from apps.agents.models import Agent
from apps.business.models import Brand
from apps.customers.models import Customer
from apps.items.models import Item, ItemVariant, ItemVariantSize
from apps.orders.models import Order

from .events import audience_groups, defer_publication_changes, flush_publication_changes, record_change, tail_cursor
from .models import SyncChange, SyncSequence
from .tasks import prune_sync_changes_task
from .tickets import resolve_ticket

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


class ChangeLogTests(SyncTestBase):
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
        ticket = response.data["ticket"]
        user = resolve_ticket(ticket)
        self.assertEqual(user.pk, self.admin.pk)
        self.assertIsNone(resolve_ticket("not-a-ticket"))

    def test_snapshot_customers_is_company_scoped(self):
        Customer.objects.create(
            name="Mine", contact="5", company=self.brand, agent=self.agent
        )
        self.client.force_authenticate(self.admin)
        response = self.client.get("/api/sync/snapshot/?entity=customers")
        self.assertEqual(response.status_code, 200)
        names = {row["name"] for row in response.data["results"]}
        self.assertIn("Mine", names)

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
