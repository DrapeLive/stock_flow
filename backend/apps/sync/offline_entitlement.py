import base64
import json
import re
from datetime import timedelta
from functools import lru_cache

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from django.conf import settings
from django.utils.crypto import salted_hmac


MAX_OFFLINE_HOURS = 8
DEVICE_ID = re.compile(r"[0-9a-f]{64}")
_KEY_CONTEXT = "stockflow.native-projection.entitlement.v1"
_P256_ORDER = 0xFFFFFFFF00000000FFFFFFFFFFFFFFFFBCE6FAADA7179E84F3B9CAC2FC632551


@lru_cache(maxsize=2)
def _signing_key(secret):
    seed = salted_hmac(_KEY_CONTEXT, "signing-key", secret, algorithm="sha256").digest()
    scalar = int.from_bytes(seed, "big") % (_P256_ORDER - 1) + 1
    return ec.derive_private_key(scalar, ec.SECP256R1())


def _encode(data):
    return base64.b64encode(data).decode("ascii")


def native_entitlement(request, *, scope, workspace, projection, now, permission_until=None,
                       cursor=None, source=None, catalogue_until=None):
    device = request.headers.get("X-StockFlow-Offline-Device", "")
    nonce = request.headers.get("X-StockFlow-Offline-Nonce")
    token = request.auth
    if (not workspace or not projection or not DEVICE_ID.fullmatch(device) or token is None
            or not request.headers.get("Authorization", "").startswith("Bearer ")
            or token.get("browser") is True):
        return None
    host = request.get_host()
    if request.scheme != "https" and host.split(":")[0] not in ("127.0.0.1", "localhost"):
        return None
    session = token.get("session") or token.get("jti")
    deadline = token.get("exp")
    session_deadline = token.get("session_expires", deadline)
    if not isinstance(session, str) or not isinstance(deadline, int) or not isinstance(session_deadline, int):
        return None
    issued = int(now.timestamp() * 1000)
    authority = None
    if nonce is not None:
        if not DEVICE_ID.fullmatch(nonce) or not isinstance(cursor, str) or deadline * 1000 <= issued:
            return None
        user = request.user
        family = token.get("session_expires")
        if (not user.is_active or not user.brand_id or user.role not in ("ADMIN", "AGENT")
                or token.get("credential_generation", 0) != user.credential_generation):
            return None
        if family is not None:
            if (not session.startswith("db:") or family < deadline
                    or token.get("session_authority") != [user.brand_id, user.role, user.business]):
                return None
            deadline = family
        authority = {
            "nonce": nonce, "cursor": cursor, "source": source,
            "user": user.pk, "tenant": user.brand_id, "role": user.role,
            "credential_generation": user.credential_generation,
            # The authorized scope and applied cursor jointly identify the
            # permission/assignment state reconciled by this projection.
            "projection_schema": 2,
        }
    elif catalogue_until is not None:
        # Older clients do not understand the native catalogue authority.
        return None
    expires = min(int((now + timedelta(hours=MAX_OFFLINE_HOURS)).timestamp() * 1000),
                  deadline * 1000, session_deadline * 1000)
    for restriction in (permission_until, catalogue_until):
        if restriction is not None:
            expires = min(expires, int(restriction.timestamp() * 1000))
    if expires <= issued:
        return None
    claims = {
        "schema": 2 if authority is not None else 1, "origin": f"{request.scheme}://{host}",
        "scope": scope, "workspace": workspace, "projection": projection,
        "device": device, "session": session, "issued_at": issued, "expires_at": expires,
    }
    if authority is not None:
        claims.update(authority)
    key = _signing_key(getattr(settings, "OFFLINE_SIGNING_SECRET", "") or settings.SECRET_KEY)
    payload = json.dumps(claims, separators=(",", ":")).encode()
    signature = key.sign(payload, ec.ECDSA(hashes.SHA256()))
    public_key = key.public_key().public_bytes(serialization.Encoding.DER,
                                               serialization.PublicFormat.SubjectPublicKeyInfo)
    return {"payload": _encode(payload), "signature": _encode(signature), "key": _encode(public_key)}
