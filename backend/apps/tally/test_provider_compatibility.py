from copy import deepcopy
from datetime import timedelta
from types import SimpleNamespace
from unittest.mock import Mock, patch

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from django.test import SimpleTestCase
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied, ValidationError

from . import provider_compatibility as compatibility
from .automatic_onboarding import INSTALLED, STATISTICS
from .master_sync import COMPONENTS
from .services import canonical_hash


class ProviderCompatibilityTests(SimpleTestCase):
    def setUp(self):
        self.owner = "enrolled-installation"
        self.entry = {"secret": "existing-secret", "protocol": 1}
        self.state = SimpleNamespace(connection=Mock(), connection_id=8, workspace_revision=15, pause={},
                                     installations={self.owner: self.entry}, save=Mock())
        self.scope = {"brand": 11, "dataset": 15, "connection": 8, "company": "Isolated Test",
                      "company_guid": "0cb08f8c-463a-4ebd-9672-1cec700ff63c", "data_directory": r"D:\isolated\100005",
                      "endpoint": "http://127.0.0.1:9000/", "provider_version": "1.1.7.1",
                      "provider_edition": "TallyPrime", "profile": "TALLY_XML_INVOICE_SETUP_V1", "credential": "identity",
                      "workspace_revision": 15, "epoch": "financial-genealogy", "onboarding_decision": 17,
                      "automatic_contract": INSTALLED, "manual_customer_refresh": {
                          "installation": self.owner, "provider_version": "1.1.7.1", "data_directory": r"D:\isolated\100005"}}
        self.signer = Ed25519PrivateKey.generate()
        self.key = self.signer.public_key().public_bytes_raw().hex()
        self.auth = self.start_patch("routine_authority", return_value=SimpleNamespace(pk=24, details={
            "verifier_public_key": self.key}))
        self.start_patch("registered_key", return_value=self.key)
        self.audit = self.start_patch("fleet.audit")
        self.retained = {component: {"count": 1, "digest": "0" * 64} for component in COMPONENTS}
        self.start_patch("_catalogue", return_value=self.retained)
        finance = self.start_patch("TallyFinancialCheckpoint")
        finance.objects.filter().values().first.return_value = {"source": {"movement_currency": "INR"},
            "baseline__snapshot__reconciliation": {"financial_capture": {"initial": True, "period_start": "2026-04-01"}}}
        self.runtime = {"provider_version": "future-compatible-build", "executable_sha256": "a" * 64}

    def start_patch(self, name, **options):
        module = "apps.tally" if name.startswith("fleet.") else "apps.tally.provider_compatibility"
        source = patch(f"{module}.{name}", **options)
        self.addCleanup(source.stop)
        return source.start()

    def action(self, action, **body):
        return compatibility.connector_action(self.state, self.owner, SimpleNamespace(data={"action": action, **body}), self.scope)

    def payload(self):
        statement = self.entry.get(compatibility.CHALLENGE) or self.action(compatibility.PREPARE, runtime=self.runtime)["statement"]
        proof = {"statistics": {name: 1 for name in STATISTICS.values()}, "tax_units": 1,
                 "components": {component: {"count": 1, "digest": "b" * 64, "census_sha256": "c" * 64}
                                for component in COMPONENTS}}
        return {"statement": deepcopy(statement), "identity": {"number": "100005", "books_from": "2026-04-01",
                "starting_from": "2026-04-01", "currency": "INR"}, "catalog": proof,
                "fingerprints": deepcopy(self.retained)}

    def submit(self, payload, *, key=None):
        message = f"stockflow:{compatibility.CONTRACT}:{canonical_hash(payload)}".encode("ascii")
        return self.action(compatibility.SUBMIT, envelope={"payload": payload, "signature": (key or self.signer).sign(message).hex()})

    def test_accepts_only_reviewed_proof_and_reuses_unchanged_runtime(self):
        proof = self.payload()
        self.assertTrue(self.submit(proof)["ready"])
        self.assertTrue(self.action(compatibility.PREPARE, runtime=self.runtime)["ready"])
        self.assertEqual(compatibility.read_runtime(self.state, self.owner, self.scope)["executable_sha256"], "a" * 64)
        self.assertEqual(self.scope["provider_version"], "1.1.7.1")
        self.audit.assert_called_once()
        with self.assertRaises(PermissionDenied):
            self.submit(proof)

    def test_rejects_arbitrary_signature_and_no_review(self):
        with self.assertRaises(PermissionDenied):
            self.submit(self.payload(), key=Ed25519PrivateKey.generate())
        self.auth.return_value = None
        with self.assertRaises(PermissionDenied):
            self.action(compatibility.PREPARE, runtime=self.runtime)

    def test_changed_runtime_fences_old_statement(self):
        old = self.payload()
        fresh = self.action(compatibility.PREPARE, runtime={**self.runtime, "executable_sha256": "d" * 64})
        self.assertNotEqual(fresh["statement"]["nonce"], old["statement"]["nonce"])
        with self.assertRaises(PermissionDenied):
            self.submit(old)

    def test_pending_identical_challenge_does_not_schedule_another_export(self):
        first = self.payload()
        again = self.action(compatibility.PREPARE, runtime=self.runtime)
        self.assertEqual(again, {"pending": True, "expires_at": first["statement"]["expires_at"]})
        self.assertEqual(self.state.save.call_count, 1)

    def test_no_grant_for_statistics_only_or_divergent_master_content(self):
        proof = self.payload()
        proof["catalog"]["components"].pop("stock_masters")
        with self.assertRaises(ValidationError):
            self.submit(proof)
        proof = self.payload()
        proof["fingerprints"]["ledgers"]["digest"] = "b" * 64
        with self.assertRaises(ValidationError):
            self.submit(proof)
        self.assertNotIn(compatibility.SLOT, self.entry)

    def test_rejects_wrong_number_currency_and_reviewed_dates(self):
        for key, value in [("number", "100004"), ("starting_from", "2025-04-01"), ("currency", "USD")]:
            with self.subTest(key=key):
                proof = self.payload()
                proof["identity"][key] = value
                with self.assertRaises(ValidationError):
                    self.submit(proof)

    def test_expiry_and_scope_changes_restore_original_provider_fence(self):
        self.submit(self.payload())
        new_scope = {**self.scope, "workspace_revision": 16}
        self.assertNotIn("executable_sha256", compatibility.read_runtime(self.state, self.owner, new_scope))
        self.entry[compatibility.SLOT]["expires_at"] = (timezone.now() - timedelta(seconds=1)).isoformat()
        self.assertNotIn("executable_sha256", compatibility.read_runtime(self.state, self.owner, self.scope))

    def test_open_provider_window_and_pause_preserve_processing_state(self):
        proof = self.payload()
        self.entry["window"] = {"optional_invoice": 5}
        with self.assertRaises(PermissionDenied):
            self.submit(proof)
        self.assertNotIn(compatibility.SLOT, self.entry)
        self.assertEqual(self.entry.pop("window"), {"optional_invoice": 5})
        self.state.pause = {"purpose": "MAINTENANCE"}
        with self.assertRaises(PermissionDenied):
            self.submit(proof)

    def test_expired_challenge_cannot_authorize_publication(self):
        proof = self.payload()
        self.entry[compatibility.CHALLENGE]["expires_at"] = (timezone.now() - timedelta(seconds=1)).isoformat()
        with self.assertRaises(PermissionDenied):
            self.submit(proof)

    def test_publication_admitted_under_retired_verifier_cannot_finalize(self):
        self.submit(self.payload())
        request = self.start_patch("TallySyncRequest")
        request.objects.filter().values_list().first.return_value = {
            compatibility.SLOT: self.entry[compatibility.SLOT]["evidence_sha256"], "fleet_owner": self.owner,
        }
        self.start_patch("fleet.state_for", return_value=self.state)
        compatibility.require_current_publication(self.state.connection, self.scope, 42)
        self.auth.return_value = None
        with self.assertRaises(PermissionDenied):
            compatibility.require_current_publication(self.state.connection, self.scope, 42)

    def test_replacement_challenge_fences_previous_publication_evidence(self):
        self.submit(self.payload())
        request = self.start_patch("TallySyncRequest")
        request.objects.filter().values_list().first.return_value = {
            compatibility.SLOT: self.entry[compatibility.SLOT]["evidence_sha256"], "fleet_owner": self.owner,
        }
        self.start_patch("fleet.state_for", return_value=self.state)
        self.action(compatibility.PREPARE, runtime={**self.runtime, "executable_sha256": "d" * 64})
        with self.assertRaises(PermissionDenied):
            compatibility.require_current_publication(self.state.connection, self.scope, 42)

    def test_removed_request_cannot_finalize_staged_compatibility_publication(self):
        request = self.start_patch("TallySyncRequest")
        request.objects.filter().values_list().first.return_value = None
        with self.assertRaises(PermissionDenied):
            compatibility.require_current_publication(self.state.connection, self.scope, 42, expected="e" * 64)
