import logging
from datetime import timedelta
from hashlib import sha256
from secrets import token_hex
from smtplib import SMTPException

from celery import shared_task
from django.contrib.auth import get_user_model
from django.core.mail import send_mail
from django.db import transaction
from django.utils import timezone
from django.utils.html import escape

from .models import PasswordResetToken


logger = logging.getLogger(__name__)


@shared_task(ignore_result=True)
def send_password_recovery(email, testing_brand=None):
    users = get_user_model().objects.filter(email__iexact=email, is_active=True)
    if testing_brand is not None:
        users = users.filter(brand_id=testing_brand, is_superuser=False, role__in=("ADMIN", "AGENT"))

    with transaction.atomic():
        # Lock the account for issuance, using the same row as password reset.
        matches = list(users.select_for_update().order_by("pk")[:2])
        if len(matches) != 1:
            return
        user = matches[0]
        raw = token_hex(32)
        PasswordResetToken.objects.create(
            user=user, token_digest=sha256(raw.encode()).hexdigest(),
            expires_at=timezone.now() + timedelta(minutes=30),
        )

    link = f"https://xlapparals.in/reset-password?token={raw}"
    try:
        send_mail(
            subject="XL Apparals - Reset your password",
            message=(
                "Hello,\n\n"
                "Click the link below to reset your password. This link expires in 30 minutes.\n\n"
                f"{link}\n\n"
                "If you didn't request this, you can safely ignore this email.\n\n"
                "— The XL Apparals Team"
            ),
            html_message=(
                "<div style='font-family:sans-serif;max-width:480px;margin:auto;padding:32px;background:#fff;border-radius:12px;'>"
                "<h2 style='color:#111;margin-bottom:8px;'>Reset your password</h2>"
                f"<p style='color:#555;'>Hi {escape(user.first_name or user.email)},</p>"
                "<p style='color:#555;'>Click the button below to reset your XL Apparals password. "
                "This link expires in <strong>30 minutes</strong>.</p>"
                f"<a href='{link}' style='display:inline-block;margin:24px 0;padding:14px 28px;background:#111;color:#fff;"
                "border-radius:8px;text-decoration:none;font-weight:600;'>Reset Password</a>"
                "<p style='color:#999;font-size:13px;'>If you didn't request this, you can safely ignore this email.</p></div>"
            ),
            from_email=None,
            recipient_list=[user.email],
            fail_silently=False,
        )
    except (OSError, SMTPException):
        logger.warning("Password recovery email delivery unavailable.")
