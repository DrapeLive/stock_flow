from ipaddress import ip_address
from time import time

from django.conf import settings
from django.core.cache import caches
from django.utils.crypto import salted_hmac


WINDOW_SECONDS = 15 * 60


def recovery_origin(request):
    peer = request.META.get("REMOTE_ADDR", "")
    trusted_hops = settings.PASSWORD_RECOVERY_PROXY_COUNT
    if trusted_hops > 0:
        forwarded = request.META.get("HTTP_X_FORWARDED_FOR", "").split(",")
        if len(forwarded) >= trusted_hops:
            try:
                return str(ip_address(forwarded[-trusted_hops].strip()))
            except ValueError:
                pass
    try:
        return str(ip_address(peer))
    except ValueError:
        return "unknown"


def admit_recovery(kind, identity, *, limit):
    window = int(time()) // WINDOW_SECONDS
    digest = salted_hmac("password-recovery", identity, algorithm="sha256").hexdigest()
    key = f"password-recovery:{kind}:{window}:{digest}"
    cache = caches["realtime"]
    # Retain the bucket through the next window so add and increment cannot race expiry.
    if cache.add(key, 1, timeout=2 * WINDOW_SECONDS):
        return True
    return cache.incr(key) <= limit
