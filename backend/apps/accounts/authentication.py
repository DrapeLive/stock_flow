from rest_framework.exceptions import AuthenticationFailed
from rest_framework_simplejwt.authentication import JWTAuthentication


class HTTPJWTAuthentication(JWTAuthentication):
    def get_validated_token(self, raw_token):
        token = super().get_validated_token(raw_token)
        if token.get("scope") == "ws":
            raise AuthenticationFailed("A realtime ticket is only valid for a WebSocket.")
        return token
