from hashlib import sha256

from django.contrib.auth import get_user_model
from django.contrib.auth.password_validation import validate_password
from django.core.exceptions import ValidationError
from django.core.validators import validate_email
from django.db import transaction
from django.middleware.csrf import get_token, rotate_token
from django.utils import timezone
from django.utils.cache import add_never_cache_headers
from drf_spectacular.utils import extend_schema
from kombu.exceptions import OperationalError
from redis.exceptions import RedisError
from rest_framework import status
from rest_framework.authentication import SessionAuthentication
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import PasswordResetToken
from .authentication import (
    BROWSER_REFRESH_COOKIE, clear_browser_session, login_refresh, require_browser_session,
    revoke_access, revoke_browser_cookie, rotate_refresh, rotating_session, set_browser_session,
)
from .permissions import check_admin_pin
from .recovery_limits import admit_recovery, recovery_origin
from .tasks import send_password_recovery
from .serializers import (
    LoginRequestSerializer,
    LoginResponseSerializer,
    UserSerializer,
    VerifyPinRequestSerializer,
)

User = get_user_model()


class LoginView(APIView):
    authentication_classes = []
    permission_classes = []

    @extend_schema(
        request=LoginRequestSerializer,
        responses={200: LoginResponseSerializer},
        tags=["Authentication"],
    )
    def post(self, request):
        browser = request.data.get("session_mode") == "browser"
        if browser:
            require_browser_session(request)
            SessionAuthentication().enforce_csrf(request)
        test_brand = getattr(request, "tally_commercial_testing_brand", None)
        serializer = LoginRequestSerializer(data=request.data)

        if not serializer.is_valid():
            if test_brand is not None:
                return Response({"error": "Invalid email or password"}, status=status.HTTP_401_UNAUTHORIZED)
            # Return a flat { "error": "..." } so the frontend can read it
            first_error = next(iter(serializer.errors.values()))
            message = (
                first_error[0] if isinstance(first_error, list) else str(first_error)
            )
            return Response(
                {"error": message},
                status=status.HTTP_400_BAD_REQUEST,
            )

        user = serializer.validated_data["user"]

        if user is None or (test_brand is not None and (
            user.is_superuser or user.brand_id != test_brand or user.role not in {"ADMIN", "AGENT"}
        )):
            return Response(
                {"error": "Invalid email or password"},
                status=status.HTTP_401_UNAUTHORIZED,
            )

        if browser:
            revoke_browser_cookie(request)
            credentials = rotating_session(user, browser=True)
        elif request.data.get("session_mode") == "rotating":
            credentials = rotating_session(user)
        else:
            refresh = login_refresh(user)
            credentials = {"access": str(refresh.access_token), "refresh": str(refresh)}
        response = Response(
            {
                **({} if browser else credentials),
                "role": user.role,
                "user_id": user.id,
                "username": user.username,
                "email": user.email,
                "business": user.business or None,
                "brand_id": user.brand_id,
                "is_superuser": user.is_superuser,
            },
            status=status.HTTP_200_OK,
        )
        if browser:
            rotate_token(request._request)
            set_browser_session(response, credentials)
        add_never_cache_headers(response)
        return response


class RefreshSessionView(APIView):
    authentication_classes = []
    permission_classes = []

    def post(self, request):
        browser = request.data.get("session_mode") == "browser"
        if browser:
            require_browser_session(request)
            SessionAuthentication().enforce_csrf(request)
        raw_token = request.COOKIES.get(BROWSER_REFRESH_COOKIE) if browser else request.data.get("refresh")
        pair = rotate_refresh(raw_token, browser=browser,
                              testing_brand=getattr(request, "tally_commercial_testing_brand", None))
        response = (Response({} if browser else pair) if pair else Response(
            {"error": "This session has ended."}, status=status.HTTP_401_UNAUTHORIZED,
        ))
        if browser:
            if pair:
                set_browser_session(response, pair)
            else:
                clear_browser_session(response)
        add_never_cache_headers(response)
        return response


class LogoutView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        revoke_access(request.auth)
        return Response(status=status.HTTP_204_NO_CONTENT)


class BrowserCsrfView(APIView):
    authentication_classes = []
    permission_classes = []

    def get(self, request):
        require_browser_session(request)
        response = Response({"csrf": get_token(request._request)})
        add_never_cache_headers(response)
        return response


class BrowserLogoutView(APIView):
    authentication_classes = []
    permission_classes = []

    def post(self, request):
        require_browser_session(request)
        SessionAuthentication().enforce_csrf(request)
        revoke_browser_cookie(request)
        response = Response(status=status.HTTP_204_NO_CONTENT)
        clear_browser_session(response)
        add_never_cache_headers(response)
        return response


class ProfileView(APIView):
    permission_classes = [IsAuthenticated]

    @extend_schema(
        responses={200: UserSerializer},
        tags=["Authentication"],
    )
    def get(self, request):
        serializer = UserSerializer(request.user)
        return Response(serializer.data)


class ForgotPasswordView(APIView):
    authentication_classes = []
    permission_classes = []

    def post(self, request):
        email = request.data.get("email")
        if not isinstance(email, str) or len(email) > 254:
            return Response({"error": "Enter a valid email address."}, status=status.HTTP_400_BAD_REQUEST)
        email = email.strip().casefold()
        try:
            validate_email(email)
        except ValidationError:
            return Response({"error": "Enter a valid email address."}, status=status.HTTP_400_BAD_REQUEST)

        try:
            if (admit_recovery("request-origin", recovery_origin(request), limit=60)
                    and admit_recovery("request-address", email, limit=3)):
                send_password_recovery.apply_async(
                    args=(email, getattr(request, "tally_commercial_testing_brand", None)),
                    argsrepr="(<recovery address>, <workspace scope>)", expires=300, retry=False,
                )
        except (RedisError, OperationalError):
            response = Response({"error": "Password recovery is temporarily unavailable."},
                                status=status.HTTP_503_SERVICE_UNAVAILABLE)
        else:
            response = Response({"message": "If an active account matches this email, a reset link will be sent."})
        add_never_cache_headers(response)
        return response


class ResetPasswordView(APIView):
    authentication_classes = []
    permission_classes = []

    def post(self, request):
        try:
            allowed = admit_recovery("reset-origin", recovery_origin(request), limit=30)
        except RedisError:
            return Response({"error": "Password recovery is temporarily unavailable."},
                            status=status.HTTP_503_SERVICE_UNAVAILABLE)
        if not allowed:
            return Response({"error": "Please try password recovery again later."},
                            status=status.HTTP_429_TOO_MANY_REQUESTS)

        raw_token = request.data.get("token")
        new_password = request.data.get("password")
        if not isinstance(raw_token, str) or not isinstance(new_password, str) or not raw_token or not new_password:
            return Response({"error": "Token and new password are required."}, status=status.HTTP_400_BAD_REQUEST)
        if len(raw_token) > 64 or len(new_password) > 4096:
            return Response({"error": "Invalid password reset request."}, status=status.HTTP_400_BAD_REQUEST)

        from apps.sync.tickets import notify_credentials_reset

        invalid = {"error": "Invalid or expired reset link."}
        tokens = PasswordResetToken.objects.filter(
            token_digest=sha256(raw_token.encode("utf-8")).hexdigest(), used=False,
        )
        with transaction.atomic():
            owner_id = tokens.values_list("user_id", flat=True).first()
            # Lock the account first so different valid links cannot reset it concurrently.
            eligible = User.objects.select_for_update().filter(pk=owner_id, is_active=True)
            testing_brand = getattr(request, "tally_commercial_testing_brand", None)
            if testing_brand is not None:
                eligible = eligible.filter(brand_id=testing_brand, is_superuser=False, role__in=("ADMIN", "AGENT"))
            user = eligible.first()
            if user is None or not tokens.filter(user=user, expires_at__gt=timezone.now()).exists():
                return Response(invalid, status=status.HTTP_400_BAD_REQUEST)
            try:
                validate_password(new_password, user=user)
            except ValidationError as exc:
                return Response({"error": " ".join(exc.messages)}, status=status.HTTP_400_BAD_REQUEST)
            user.set_password(new_password)
            user.credential_generation += 1
            user.save(update_fields=["password", "credential_generation"])
            PasswordResetToken.objects.filter(user=user, used=False).update(used=True)
            transaction.on_commit(lambda: notify_credentials_reset(user.pk, user.credential_generation))

        response = Response({"message": "Password updated successfully. You can now sign in."})
        add_never_cache_headers(response)
        return response


class VerifyPinView(APIView):
    permission_classes = [IsAuthenticated]

    @extend_schema(
        request=VerifyPinRequestSerializer,
        responses={200: None},
        tags=["Authentication"],
    )
    def post(self, request):
        pin_error = check_admin_pin(request)
        if pin_error:
            return pin_error
        return Response({"ok": True})
