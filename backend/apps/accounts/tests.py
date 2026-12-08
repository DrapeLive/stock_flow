from django.contrib.auth import get_user_model
from django.test import TestCase
from rest_framework import status
from rest_framework.test import APIClient, APIRequestFactory
from rest_framework_simplejwt.tokens import RefreshToken

from apps.accounts.permissions import admin_business
from apps.business.models import Brand

User = get_user_model()

URL = "/api/auth/verify-pin/"


def get_auth_header(user):
    refresh = RefreshToken.for_user(user)
    return {"HTTP_AUTHORIZATION": f"Bearer {refresh.access_token}"}


def make_admin(username, business="gents", pin=None):
    admin = User.objects.create_user(
        username=username,
        email=f"{username}@test.com",
        password="pass1234",
        role="ADMIN",
        business=business,
    )
    if pin is not None:
        admin.set_pin(pin)
        admin.save()
    return admin


class AdminBusinessTests(TestCase):
    def test_known_business_is_returned(self):
        self.assertEqual(admin_business(make_admin("gadmin", business="gents")), "gents")
        self.assertEqual(admin_business(make_admin("kadmin", business="kids")), "kids")

    def test_legacy_or_blank_business_is_unscoped(self):
        legacy = make_admin("ladmin", business="gents")
        User.objects.filter(pk=legacy.pk).update(business="xlapparals")
        legacy.refresh_from_db()
        self.assertIsNone(admin_business(legacy))
        self.assertIsNone(admin_business(make_admin("badmin", business="")))

    def test_agent_is_unscoped(self):
        agent = User.objects.create_user(
            username="agent", email="agent@test.com", role="AGENT", business="gents"
        )
        self.assertIsNone(admin_business(agent))


class HostedCommercialLoginTests(TestCase):
    def test_isolated_login_accepts_its_agent_and_denies_other_companies(self):
        from .views import LoginView

        approved = Brand.objects.create(name="Approved test company")
        other = Brand.objects.create(name="Other company")
        agent = User.objects.create_user(username="host-agent", email="host-agent@example.test",
                                         password="local-test-password", role="AGENT", brand=approved)
        foreign = User.objects.create_user(username="foreign-agent", email="foreign-agent@example.test",
                                           password="local-test-password", role="AGENT", brand=other)
        factory = APIRequestFactory()
        for user, expected in ((agent, 200), (foreign, 401)):
            request = factory.post("/api/auth/login/", {"email": user.email, "password": "local-test-password"}, format="json")
            request.tally_commercial_testing_brand = approved.pk
            response = LoginView.as_view()(request)
            self.assertEqual(response.status_code, expected)
            self.assertEqual("access" in response.data, expected == 200)


class VerifyPinTests(TestCase):
    def setUp(self):
        self.client = APIClient()

    def test_correct_pin_returns_ok(self):
        admin = make_admin("vadmin", pin="1234")
        self.client.credentials(**get_auth_header(admin))
        resp = self.client.post(URL, {"pin": "1234"}, format="json")
        self.assertEqual(resp.status_code, status.HTTP_200_OK)
        self.assertTrue(resp.data.get("ok"))

    def test_wrong_pin_rejected(self):
        admin = make_admin("vadmin2", pin="1234")
        self.client.credentials(**get_auth_header(admin))
        resp = self.client.post(URL, {"pin": "9999"}, format="json")
        self.assertEqual(resp.status_code, status.HTTP_403_FORBIDDEN)

    def test_missing_pin_rejected(self):
        admin = make_admin("vadmin3")
        self.client.credentials(**get_auth_header(admin))
        resp = self.client.post(URL, {}, format="json")
        self.assertEqual(resp.status_code, status.HTTP_403_FORBIDDEN)

    def test_superuser_skips_pin(self):
        admin = User.objects.create_superuser(
            username="vsuper", email="vsuper@test.com", password="pass1234"
        )
        self.client.credentials(**get_auth_header(admin))
        resp = self.client.post(URL, {}, format="json")
        self.assertEqual(resp.status_code, status.HTTP_200_OK)
        self.assertTrue(resp.data.get("ok"))
