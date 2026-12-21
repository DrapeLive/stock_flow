from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from queue import Queue
from time import monotonic, sleep
from unittest import skipUnless
from uuid import uuid4

from django.contrib.auth import get_user_model
from django.db import IntegrityError, connection, connections, transaction
from django.test import TransactionTestCase
from django.utils import timezone
from rest_framework.test import APIClient

from apps.agents.models import Agent
from apps.business.datasets import commercial_operation
from apps.business.models import Brand
from apps.customers.models import Customer
from apps.items.models import Item, ItemVariant, ItemVariantSize
from apps.orders.models import Order, OrderItem, OrderLog
from apps.orders.views import _maintain_order_list


@skipUnless(connection.vendor == "postgresql", "requires PostgreSQL row locking")
class DraftCleanupConcurrencyTests(TransactionTestCase):
    def setUp(self):
        brand = Brand.objects.create(name="Draft cleanup", email="draft-cleanup@example.com")
        self.user = get_user_model().objects.create_user(
            username="draft-cleanup", email="agent-cleanup@example.com", role="AGENT", brand=brand,
        )
        agent = Agent.objects.create(user=self.user)
        customer = Customer.objects.create(name="Draft customer", company=brand, agent=agent)
        self.order = Order.objects.create(customer=customer, agent=agent, created_by=self.user)
        Order.objects.filter(pk=self.order.pk).update(created_at=timezone.now() - timedelta(minutes=31))
        item = Item.objects.create(name="Draft shirt", price="125", type="gents", brand=brand)
        variant = ItemVariant.objects.create(item=item, qr_code=uuid4())
        self.stock = ItemVariantSize.objects.create(item_variant=variant, size="M,L,XL", stock=7)
        self.line = OrderItem.objects.create(
            order=self.order, item=item, variant=variant, size_group=self.stock.size,
            item_type=item.type, item_name=item.name, item_price=item.price,
            quantity=3, stock_reserved=True,
        )
        self.api = APIClient()
        self.api.force_authenticate(self.user)
        self.workspace = {"HTTP_X_STOCKFLOW_WORKSPACE": f"{brand.pk}:legacy", "secure": True}

    def while_cleanup_waits(self, commit, *, shared_lane=True):
        waiting_session = Queue()

        def sweep():
            try:
                waiting_session.put(self.database_pid())
                if shared_lane:
                    # Exercise the row-level defence with concurrent admission.
                    with commercial_operation(self.user.brand_id, lane="orders", shared_lane=True):
                        _maintain_order_list(self.user)
                else:
                    _maintain_order_list(self.user)
            finally:
                connections.close_all()

        with ThreadPoolExecutor(max_workers=1) as workers:
            with commercial_operation(self.user.brand_id, lane="orders", shared_lane=shared_lane):
                Order.objects.select_for_update().get(pk=self.order.pk)
                blocker = self.database_pid()
                sweep_result = workers.submit(sweep)
                waiter = waiting_session.get(timeout=10)
                cutoff = monotonic() + 10
                with connection.cursor() as cursor:
                    while monotonic() < cutoff:
                        cursor.execute("SELECT %s = ANY(pg_blocking_pids(%s))", [blocker, waiter])
                        if cursor.fetchone()[0]:
                            break
                        if sweep_result.done():
                            sweep_result.result()
                            self.fail("Cleanup completed without waiting for the order row.")
                        sleep(0.02)
                    else:
                        self.fail("Cleanup did not wait on the submission transaction.")
                commit()
            sweep_result.result(timeout=10)

    @staticmethod
    def database_pid():
        with connection.cursor() as cursor:
            cursor.execute("SELECT pg_backend_pid()")
            return cursor.fetchone()[0]

    def test_reopening_an_expired_draft_releases_stock_once_without_listing(self):
        path = f"/api/orders/{self.order.pk}/"
        for _ in range(2):
            response = self.api.get(path, **self.workspace)
            self.assertEqual(response.status_code, 404, response.data)
            self.stock.refresh_from_db()
            self.assertEqual(self.stock.stock, 10)
        self.assertFalse(Order.objects.filter(pk=self.order.pk).exists())

    def test_cleanup_preserves_an_order_submitted_after_selection(self):
        def submit():
            response = self.api.post(f"/api/orders/{self.order.pk}/place-order/", {}, format="json", **self.workspace)
            self.assertEqual(response.status_code, 200, response.data)

        self.while_cleanup_waits(submit)
        self.order.refresh_from_db()
        self.line.refresh_from_db()
        self.stock.refresh_from_db()
        self.assertEqual(self.order.status, "PENDING")
        self.assertIsNotNone(self.order.submitted_at)
        self.assertTrue(self.line.stock_reserved)
        self.assertEqual(self.stock.stock, 7)

    def test_production_cleanup_waits_behind_submission_in_the_orders_lane(self):
        def submit():
            response = self.api.post(f"/api/orders/{self.order.pk}/place-order/", {}, format="json", **self.workspace)
            self.assertEqual(response.status_code, 200, response.data)

        self.while_cleanup_waits(submit, shared_lane=False)
        self.order.refresh_from_db()
        self.assertEqual(self.order.status, "PENDING")

    def test_cleanup_releases_the_committed_adjusted_quantity_once(self):
        def adjust():
            response = self.api.patch(
                f"/api/orders/order-items/{self.line.pk}/", {"quantity": 5}, format="json", **self.workspace,
            )
            self.assertEqual(response.status_code, 200, response.data)
            self.stock.refresh_from_db()
            self.assertEqual(self.stock.stock, 5)

        with self.assertLogs("apps.orders.views", level="INFO") as trace:
            self.while_cleanup_waits(adjust)
        self.assertEqual(len(trace.records), 1)
        self.assertEqual(trace.records[0].order_id, self.order.pk)
        self.assertEqual(trace.records[0].reserved_lines, 1)
        self.assertEqual(trace.records[0].reason, "server_draft_expiry")
        self.assertFalse(Order.objects.filter(pk=self.order.pk).exists())
        self.assertFalse(OrderItem.objects.filter(pk=self.line.pk).exists())
        _maintain_order_list(self.user)
        self.stock.refresh_from_db()
        self.assertEqual(self.stock.stock, 10)

    def test_database_rejects_draft_with_submission_marker(self):
        with self.assertRaises(IntegrityError), transaction.atomic():
            Order.objects.filter(pk=self.order.pk).update(submitted_at=timezone.now())

    def test_cleanup_preserves_draft_if_submission_audit_commits_while_it_waits(self):
        def recover_audit():
            OrderLog.objects.create(order=self.order, action="ORDER_SUBMITTED", performed_by=self.user)

        self.while_cleanup_waits(recover_audit)
        self.order.refresh_from_db()
        self.stock.refresh_from_db()
        self.assertEqual(self.order.status, "DRAFT")
        self.assertEqual(self.stock.stock, 7)
        self.assertTrue(self.order.logs.filter(action="ORDER_SUBMITTED").exists())

    def test_expired_edit_sweep_does_not_restore_a_snapshot_after_another_writer_finishes(self):
        Order.objects.filter(pk=self.order.pk).update(
            status="EDITING", editing_started_at=timezone.now() - timedelta(minutes=16),
        )

        def finish_edit():
            Order.objects.filter(pk=self.order.pk).update(
                status="PENDING", editing_started_at=None, notes="Committed edit",
            )

        self.while_cleanup_waits(finish_edit)
        self.order.refresh_from_db()
        self.line.refresh_from_db()
        self.assertEqual(self.order.status, "PENDING")
        self.assertEqual(self.order.notes, "Committed edit")
        self.assertEqual(self.line.quantity, 3)
