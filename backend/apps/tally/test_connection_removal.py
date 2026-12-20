from uuid import uuid4

from django.conf import settings
from django.core.cache import caches
from django.test import override_settings
from django.utils import timezone

from apps.business.datasets import advance_workspace_revision, operating_context
from apps.business.models import Brand, CommercialDataset
from apps.business.test_commercial_relationships import accounting_fixture, bind
from apps.business.test_dataset_operating_context import user
from apps.business.test_phase_one_cutover import headers

from . import fleet
from .models import TallyFleetState, TallyLedger, TallyManagementAudit, TallySyncRequest
from .operating_scope import operational_connections
from .prepared_sync import KIND
from .test_activation import ActivationFixture


@override_settings(
    CACHES={**settings.CACHES, "realtime": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}},
    CHANNEL_LAYERS={"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}},
)
class CompanyRemovalTests(ActivationFixture):
    pin = "123456"

    def setUp(self):
        super().setUp()
        caches["realtime"].clear()
        self.admin.set_pin(self.pin)
        self.admin.save(update_fields=["pin"])

    def company(self, *, archived=False):
        dataset, technical, observation = accounting_fixture(self.brand)
        bind(self.brand, dataset, technical, observation)
        if archived:
            CommercialDataset.objects.filter(pk=dataset.pk).update(
                status="ARCHIVED", activated_at=timezone.now(), archived_at=timezone.now(),
            )
        technical.refresh_from_db()
        agent = technical.agent
        agent.is_preparation_only = not archived
        token = agent.issue_token()
        agent.save()
        return technical, token

    def remove(self, technical, payload=None, *, actor=None, **scope):
        return self.admin_api(actor).delete(f"/api/tally/connections/{technical.pk}/", payload or {}, format="json",
                                            **{**headers(self.brand), **scope})

    def sync_request(self, technical, state):
        return TallySyncRequest.objects.create(company=self.brand, connection=technical, status=state,
            workspace_revision=operating_context(self.brand.pk).provenance, scheduling={"kind": KIND})

    def test_prepared_company_removal_requires_pin_and_preserves_records(self):
        technical, token = self.company()
        ledger = TallyLedger.objects.create(company=self.brand, connection=technical, external_id=str(uuid4()), name="Buyer")
        stale_request = self.sync_request(technical, "QUEUED")
        advance_workspace_revision(tenant=self.brand, expected_revision=operating_context(self.brand.pk).revision)
        request = self.sync_request(technical, "QUEUED")
        current = operating_context(self.brand.pk)
        self.assertEqual(self.remove(technical).status_code, 403)
        self.assertEqual(self.remove(technical, {"pin": "111111"}).status_code, 403)
        response = self.remove(technical, {"pin": self.pin})
        self.assertEqual(response.status_code, 204, getattr(response, "data", None))
        technical.refresh_from_db()
        self.assertIsNotNone(technical.retired_at)
        self.assertFalse(technical.is_enabled)
        self.assertFalse(technical.agent.check_token(token))
        self.assertTrue(TallyLedger.objects.filter(pk=ledger.pk).exists())
        request.refresh_from_db()
        self.assertEqual(request.status, "FAILED")
        stale_request.refresh_from_db()
        self.assertEqual(stale_request.status, "QUEUED")
        response = self.admin_api().get("/api/tally/workspaces/", **headers(self.brand))
        self.assertNotIn(technical.dataset_id, {row["id"] for row in response.data["datasets"]})
        self.assertEqual(self.remove(technical, {"pin": self.pin}).status_code, 204)
        self.assertEqual(TallyManagementAudit.objects.filter(connection=technical, action="CONNECTION_REMOVED").count(), 1)
        self.assertEqual(operating_context(self.brand.pk), current)
        self.assertTrue(operational_connections(self.brand.pk).filter(pk=self.first.pk).exists())

    def test_refuses_active_company_foreign_admin_agent_stale_workspace_and_live_claim(self):
        technical, token = self.company()
        body = {"pin": self.pin}
        self.assertEqual(self.remove(self.first, body).status_code, 409)
        self.assertEqual(self.remove(technical, body, actor=self.agent.user).status_code, 403)
        foreign = user(Brand.objects.create(name="Another tenant"), "foreign-admin")
        self.assertEqual(self.remove(technical, body, actor=foreign, **headers(foreign.brand)).status_code, 404)
        self.assertEqual(self.remove(technical, body, HTTP_X_STOCKFLOW_WORKSPACE=f"{self.brand.pk}:dataset:999@1").status_code, 409)
        self.sync_request(technical, "CLAIMED")
        self.assertEqual(self.remove(technical, body).status_code, 409)
        self.assertTrue(technical.agent.check_token(token))
        self.assertFalse(TallyManagementAudit.objects.filter(connection=technical, action="CONNECTION_REMOVED").exists())

    def test_lockout_rejects_correct_pin_after_five_incorrect_attempts(self):
        technical, _ = self.company()
        for _ in range(5):
            self.assertEqual(self.remove(technical, {"pin": "111111"}).status_code, 403)
        self.assertEqual(self.remove(technical, {"pin": self.pin}).status_code, 429)
        technical.refresh_from_db()
        self.assertIsNone(technical.retired_at)

    def test_archived_company_requires_positive_drain_and_stays_in_history(self):
        technical, _ = self.company(archived=True)
        revision = operating_context(self.brand.pk).provenance
        state = TallyFleetState.objects.create(connection=technical, workspace_revision=revision,
            scope=fleet.scope_for(technical, technical.agent, revision=revision),
            installations={"fixture": {"installation": str(uuid4())}},
        )
        fleet.open_pause(state, self.admin, "RETIREMENT")
        self.assertEqual(self.remove(technical, {"pin": self.pin}).status_code, 409)
        state.pause["acks"] = {"fixture": {"completion": {"provider_idle": True, "ledger": "CLEAR", "invoice": "CLEAR"}}}
        state.save(update_fields=["pause"])
        response = self.remove(technical, {"pin": self.pin})
        self.assertEqual(response.status_code, 204, getattr(response, "data", None))
        response = self.admin_api().get("/api/tally/workspaces/", **headers(self.brand))
        archive = next(row for row in response.data["datasets"] if row["id"] == technical.dataset_id)
        self.assertEqual(archive["status"], "ARCHIVED")
        self.assertIs(archive["connection_removed"], True)
        self.assertNotIn("removable_connection_id", archive)
