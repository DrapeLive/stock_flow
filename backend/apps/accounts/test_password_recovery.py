from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from hashlib import sha256
from secrets import token_hex
from threading import Barrier
from time import perf_counter
from unittest import skipUnless

from asgiref.sync import async_to_sync
from channels.db import database_sync_to_async
from channels.testing import WebsocketCommunicator
from django.db import close_old_connections, connection
from django.test import TestCase, TransactionTestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient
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
