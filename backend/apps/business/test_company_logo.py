from io import BytesIO
from tempfile import TemporaryDirectory

from django.contrib.auth import get_user_model
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from PIL import Image
from rest_framework.test import APIClient

from .models import Brand


class CompanyLogoTests(TestCase):
    def test_admin_can_upload_only_their_company_logo(self):
        brand = Brand.objects.create(name="Own company", workspace_revision=7)
        other = Brand.objects.create(name="Other company")
        admin = get_user_model().objects.create_user(
            username="logo-admin", email="logo-admin@example.invalid", role="ADMIN", brand=brand
        )
        agent = get_user_model().objects.create_user(
            username="logo-agent", email="logo-agent@example.invalid", role="AGENT", brand=brand
        )
        client = APIClient()
        profile = "/api/business/profile/"
        client.force_authenticate(agent)
        self.assertEqual(client.get(profile).status_code, 403)
        self.assertEqual(client.patch(profile, {"logo": "invalid"}).status_code, 403)
        client.force_authenticate(admin)
        self.assertEqual(client.get(profile).data["id"], brand.pk)
        self.assertEqual(client.patch(f"/api/business/{other.pk}/", {}).status_code, 403)
        self.assertEqual(client.patch(profile, {
            "logo": SimpleUploadedFile("invalid.png", b"not an image"),
        }, format="multipart").status_code, 400)

        data = BytesIO()
        Image.new("RGB", (20, 20), "orange").save(data, "PNG")
        with TemporaryDirectory() as media, self.settings(MEDIA_ROOT=media):
            response = client.patch(profile, {
                "id": other.pk,
                "name": "Ignored",
                "logo": SimpleUploadedFile("company.png", data.getvalue(), "image/png"),
            }, format="multipart")
            self.assertEqual(response.status_code, 200, response.data)
            brand.refresh_from_db()
            other.refresh_from_db()
            self.assertEqual(brand.name, "Own company")
            self.assertEqual(brand.workspace_revision, 7)
            self.assertFalse(other.logo)
            self.assertTrue(brand.logo.storage.exists(brand.logo.name))
            self.assertTrue(response.data["logo_url"].endswith(brand.logo.url))
