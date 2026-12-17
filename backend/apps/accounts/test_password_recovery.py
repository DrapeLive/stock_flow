from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from hashlib import sha256
from re import search
from secrets import token_hex
from threading import Barrier
from time import perf_counter
from unittest import skipUnless
from unittest.mock import patch

from asgiref.sync import async_to_sync
from channels.db import database_sync_to_async
from channels.testing import WebsocketCommunicator
from django.core import mail
from django.db import close_old_connections, connection
from django.test import RequestFactory, TestCase, TransactionTestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient, APIRequestFactory
from rest_framework_simplejwt.tokens import RefreshToken

from apps.business.models import Brand
from apps.sync.tickets import redeem_ticket

from .models import PasswordResetToken
from .tests import make_admin


RESET = "/api/auth/reset-password/"
PROFILE = "/api/auth/profile/"
REFRESH = "/api/auth/refresh/"
PASSWORD = "Fresh-Passphrase9-For-The-Fixture"
CHANNELS = {"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}}


def link(user, *, expires=None):
    raw = token_hex(32)
    PasswordResetToken.objects.create(
        user=user, token_digest=sha256(raw.encode()).hexdigest(),
        expires_at=expires or timezone.now() + timedelta(minutes=30),
    )
    return raw


def reset(raw, password=PASSWORD):
    return APIClient().post(RESET, {"token": raw, "password": password}, format="json")


def login(user, *, password="pass1234", mode=None):
    return APIClient().post(
        "/api/auth/login/", {"email": user.email, "password": password, "session_mode": mode}, format="json",
    )


def bearer(access):
    return {"HTTP_AUTHORIZATION": f"Bearer {access}"}


@override_settings(CHANNEL_LAYERS=CHANNELS)
class PasswordRecoveryCredentialTests(TestCase):
    def setUp(self):
        self.user = make_admin("password-recovery-admin")
        self.user.brand = Brand.objects.create(name="Password recovery fixture")
        self.user.save(update_fields=["brand"])

    def test_reset_consumes_links_and_validates_password_without_revoking_unused_grant(self):
        raw = link(self.user)
        other = link(self.user)
        self.assertEqual(reset(raw, "password").status_code, 400)
        self.assertEqual(PasswordResetToken.objects.filter(user=self.user, used=False).count(), 2)
        self.assertEqual(reset(raw).status_code, 200)
        self.assertEqual(reset(raw).status_code, 400)
        self.assertEqual(reset(other).status_code, 400)
        self.user.refresh_from_db()
        self.assertTrue(self.user.check_password(PASSWORD))
        self.assertEqual(self.user.credential_generation, 1)
        self.assertFalse(PasswordResetToken.objects.filter(user=self.user, used=False).exists())

    def test_expired_link_does_not_change_password(self):
        response = reset(link(self.user, expires=timezone.now() - timedelta(seconds=1)))
        self.assertEqual(response.status_code, 400)
        self.user.refresh_from_db()
        self.assertEqual(self.user.credential_generation, 0)

    def test_reset_retires_legacy_rotating_and_pending_socket_credentials_only_for_owner(self):
        prior_untracked = RefreshToken.for_user(self.user)
        unaffected = make_admin("password-recovery-unaffected")
        unaffected_token = str(RefreshToken.for_user(unaffected).access_token)
        legacy = login(self.user).data
        rotating = login(self.user, mode="rotating").data
        ticket = APIClient().post("/api/sync/ws-ticket/", **bearer(rotating["access"])).data["ticket"]

        self.assertEqual(reset(link(self.user)).status_code, 200)

        for access in (str(prior_untracked.access_token), legacy["access"], rotating["access"]):
            self.assertEqual(APIClient().get(PROFILE, **bearer(access)).status_code, 401)
        for refresh in (str(prior_untracked), legacy["refresh"], rotating["refresh"]):
            self.assertEqual(APIClient().post(REFRESH, {"refresh": refresh}, format="json").status_code, 401)
        self.assertIsNone(redeem_ticket(ticket))
        self.assertEqual(APIClient().get(PROFILE, **bearer(unaffected_token)).status_code, 200)
        self.assertNotEqual(login(self.user).status_code, 200)
        current = login(self.user, password=PASSWORD, mode="rotating")
        self.assertEqual(current.status_code, 200)
        self.assertEqual(APIClient().get(PROFILE, **bearer(current.data["access"])).status_code, 200)
        self.assertEqual(APIClient().post(REFRESH, {"refresh": current.data["refresh"]}, format="json").status_code, 200)


@override_settings(BROWSER_SESSION_ENABLED=True, CSRF_COOKIE_SECURE=True, CSRF_COOKIE_HTTPONLY=True)
class PasswordRecoveryBrowserTests(TestCase):
    def test_reset_retires_browser_session_and_cookie_refresh(self):
        from .authentication import BROWSER_SESSION_COOKIE

        user = make_admin("password-recovery-browser")
        client = APIClient(enforce_csrf_checks=True)

        def post(path, data):
            csrf = client.get("/api/auth/browser-csrf/", secure=True).data["csrf"]
            return client.post(
                path, data, format="json", secure=True,
                HTTP_ORIGIN="https://testserver", HTTP_X_CSRFTOKEN=csrf,
            )

        credentials = {"email": user.email, "password": "pass1234", "session_mode": "browser"}
        self.assertEqual(post("/api/auth/login/", credentials).status_code, 200)
        self.assertEqual(reset(link(user)).status_code, 200)
        session = client.cookies[BROWSER_SESSION_COOKIE].value.split(".")[0]
        profile = client.get(PROFILE, secure=True, HTTP_X_STOCKFLOW_BROWSER_SESSION=session)
        self.assertEqual(profile.status_code, 401)
        self.assertEqual(post(REFRESH, {"session_mode": "browser"}).status_code, 401)
        self.assertEqual(post("/api/auth/login/", {**credentials, "password": PASSWORD}).status_code, 200)


@skipUnless(connection.vendor == "postgresql", "requires independent PostgreSQL transactions")
@override_settings(CHANNEL_LAYERS=CHANNELS)
class ConcurrentPasswordResetTests(TransactionTestCase):
    def test_two_transactional_resets_allow_only_one_password_change(self):
        for same_link in (True, False):
            with self.subTest(same_link=same_link):
                user = make_admin(f"password-recovery-race-{same_link}")
                first = link(user)
                second = first if same_link else link(user)
                barrier = Barrier(2, timeout=5)

                def attempt(raw, password):
                    close_old_connections()
                    try:
                        barrier.wait()
                        return reset(raw, password).status_code
                    finally:
                        connection.close()

                passwords = [PASSWORD + "-alpha", PASSWORD + "-bravo"]
                with ThreadPoolExecutor(max_workers=2) as workers:
                    attempts = [workers.submit(attempt, raw, pwd) for raw, pwd in zip((first, second), passwords)]
                    results = [attempt.result(timeout=15) for attempt in attempts]
                self.assertCountEqual(results, [200, 400])
                user.refresh_from_db()
                self.assertEqual(user.credential_generation, 1)
                self.assertTrue(user.check_password(passwords[results.index(200)]))

    @override_settings(SYNC_HEARTBEAT_SECONDS=60)
    def test_active_socket_is_closed_after_reset_commit(self):
        from config.asgi import application

        user = make_admin("password-recovery-socket")
        user.brand = Brand.objects.create(name="Reset socket fixture")
        user.save(update_fields=["brand"])
        old_access = login(user, mode="rotating").data["access"]
        token = link(user)
        headers = bearer(old_access)
        ticket = APIClient().post("/api/sync/ws-ticket/", **headers).data["ticket"]

        async def check():
            socket = WebsocketCommunicator(application, f"/ws/v1/sync/?ticket={ticket}&mode=hint")
            self.assertTrue((await socket.connect())[0])
            self.assertEqual((await socket.receive_json_from())["type"], "sync.ready")
            started = perf_counter()
            self.assertEqual((await database_sync_to_async(reset)(token)).status_code, 200)
            closed = await socket.receive_output(timeout=2)
            self.assertEqual(closed, {"type": "websocket.close", "code": 4401})
            print(f"RESET_SOCKET_CONTROL close_ms={(perf_counter() - started)*1000:.1f}")
            await socket.disconnect()

        async_to_sync(check)()



@override_settings(EMAIL_BACKEND="django.core.mail.backends.locmem.EmailBackend", PASSWORD_RECOVERY_PROXY_COUNT=0)
class PasswordRecoveryRequestTests(TestCase):
    def setUp(self):
        self.user = make_admin("recovery-delivery-fixture")
        self.path = "/api/auth/forgot-password/"

    def request(self, email, *, addr="192.0.2.10", **headers):
        return APIClient().post(self.path, {"email": email}, format="json", REMOTE_ADDR=addr, **headers)

    @patch("apps.accounts.views.send_password_recovery.apply_async")
    def test_request_equivalence_and_async_delivery_of_digest(self, enqueue):
        from .tasks import send_password_recovery

        with self.assertNumQueries(0):
            known = self.request(self.user.email.upper())
            unknown = self.request("missing@fixture.invalid")
        self.assertEqual((known.status_code, known.data), (unknown.status_code, unknown.data))
        self.assertEqual(known.status_code, 200)
        self.assertIn("no-store", known["Cache-Control"])
        self.assertEqual(enqueue.call_count, 2)
        self.assertEqual(mail.outbox, [])
        self.assertFalse(PasswordResetToken.objects.filter(user=self.user).exists())
        known_task, unknown_task = [call.kwargs["args"] for call in enqueue.call_args_list]
        self.assertEqual(known_task, (self.user.email, None))
        self.assertEqual(unknown_task, ("missing@fixture.invalid", None))

        send_password_recovery.run(*unknown_task)
        self.assertEqual(mail.outbox, [])
        send_password_recovery.run(*known_task)
        self.assertEqual(len(mail.outbox), 1)
        self.assertEqual(mail.outbox[0].to, [self.user.email])
        raw = search(r"token=([0-9a-f]{64})", mail.outbox[0].body).group(1)
        self.assertEqual(PasswordResetToken.objects.get(user=self.user).token_digest, sha256(raw.encode()).hexdigest())
        self.assertEqual(reset(raw).status_code, 200)

    @patch("apps.accounts.views.send_password_recovery.apply_async")
    def test_throttled_requests_leave_prior_links_and_authenticated_sessions_usable(self, enqueue):
        from .tasks import send_password_recovery

        self.user = make_admin("recovery-throttle-fixture")
        session = login(self.user, mode="rotating").data
        raw = link(self.user)
        for peer in ("192.0.2.31", "192.0.2.32", "192.0.2.33", "192.0.2.34"):
            response = self.request(self.user.email, addr=peer)
            self.assertEqual(response.status_code, 200)
        self.assertEqual(enqueue.call_count, 3)
        send_password_recovery.run(self.user.email)
        self.assertEqual(PasswordResetToken.objects.filter(user=self.user, used=False).count(), 2)
        self.assertEqual(APIClient().get(PROFILE, **bearer(session["access"])).status_code, 200)
        self.assertEqual(reset(raw).status_code, 200)

    @patch("apps.accounts.views.send_password_recovery.apply_async")
    def test_origin_limits_requests_with_changing_addresses_and_reset_attempts(self, enqueue):
        for index in range(61):
            response = self.request(f"other-{index}@fixture.invalid", addr="192.0.2.60",
                                    HTTP_X_FORWARDED_FOR=f"198.51.100.{index + 1}")
            self.assertEqual(response.status_code, 200)
        self.assertEqual(enqueue.call_count, 60)
        for index in range(30):
            self.assertEqual(APIClient().post(RESET, {}, format="json", REMOTE_ADDR="192.0.2.61").status_code, 400)
        self.assertEqual(APIClient().post(RESET, {}, format="json", REMOTE_ADDR="192.0.2.61").status_code, 429)
        self.assertEqual(APIClient().post(RESET, {}, format="json", REMOTE_ADDR="192.0.2.62").status_code, 400)

    def test_worker_restricts_test_scope_and_inactive_or_ambiguous_accounts(self):
        from .tasks import send_password_recovery

        scoped = Brand.objects.create(name="Recovery worker fixture scope")
        send_password_recovery.run(self.user.email, scoped.pk)
        self.assertEqual(mail.outbox, [])

        self.user.is_active = False
        self.user.save(update_fields=["is_active"])
        send_password_recovery.run(self.user.email)
        self.assertEqual(mail.outbox, [])
        self.user.is_active = True
        self.user.save(update_fields=["is_active"])
        type(self.user).objects.create_user(username="alternate-case-fixture", email=self.user.email.upper())
        send_password_recovery.run(self.user.email)
        self.assertEqual(mail.outbox, [])
        self.assertFalse(PasswordResetToken.objects.filter(user=self.user).exists())

    def test_reset_token_cannot_cross_the_hosted_fixture_scope(self):
        from .views import ResetPasswordView

        raw = link(self.user)
        brand = Brand.objects.create(name="Unrelated recovery workspace fixture")
        request = APIRequestFactory().post(RESET, {"token": raw, "password": PASSWORD}, format="json")
        request.tally_commercial_testing_brand = brand.pk
        self.assertEqual(ResetPasswordView.as_view()(request).status_code, 400)
        self.assertTrue(PasswordResetToken.objects.filter(user=self.user, used=False).exists())

    @override_settings(PASSWORD_RECOVERY_PROXY_COUNT=2)
    def test_only_configured_proxy_hops_contribute_to_origin_limit(self):
        from .recovery_limits import recovery_origin

        request = RequestFactory().get(
            "/", REMOTE_ADDR="192.0.2.80", HTTP_X_FORWARDED_FOR="198.51.100.23, 198.51.100.42, 192.0.2.81",
        )
        self.assertEqual(recovery_origin(request), "198.51.100.42")
