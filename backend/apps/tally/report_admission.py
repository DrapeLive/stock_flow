"""Bound concurrent report work before requests open database transactions."""

import asyncio
import re
from collections import deque
from concurrent.futures import Future
from functools import lru_cache
from hashlib import sha256
from threading import Condition, Lock, local
from time import monotonic

from asgiref.sync import iscoroutinefunction, sync_to_async
from django.conf import settings
from django.http import HttpResponse, JsonResponse
from django.utils.decorators import sync_and_async_middleware
from rest_framework.exceptions import AuthenticationFailed
from rest_framework_simplejwt.settings import api_settings as jwt_settings

from apps.accounts.authentication import HTTPJWTAuthentication


_OUTSTANDING = re.compile(r"/api/tally/(?:outstanding/(?:summary|agents?)|customers/[0-9]+/outstanding)/")
_SUPPLIERS = re.compile(r"/api/tally/supplier-payables(?:/[0-9]+)?/")
_SHAREABLE = {"/api/tally/outstanding/summary/", "/api/tally/outstanding/agent/"}


def _bearer_authority(request):
    authentication = HTTPJWTAuthentication()
    header = authentication.get_header(request)
    if header is None:
        return None
    try:
        raw = authentication.get_raw_token(header)
        if raw is None:
            return None
        token = authentication.get_validated_token(raw)
    except AuthenticationFailed:
        return None
    if token.get("browser") is True or token.get(jwt_settings.USER_ID_CLAIM) is None:
        return None
    # Each credential is verified independently, including session revocation.
    # The leader still checks the shared principal and workspace in the view.
    instance_claims = {jwt_settings.JTI_CLAIM, "exp", "iat", "nbf", "session", "session_expires"}
    return tuple(sorted((name, value) for name, value in token.payload.items() if name not in instance_claims))


def _uses_report_sharing(request):
    return (settings.TALLY_REPORT_SHARE_INFLIGHT and request.method == "GET"
            and request.path_info in _SHAREABLE and request.GET.get("report") == "financial"
            and request.headers.get("X-StockFlow-Commercial-Protocol") == "2"
            and bool(request.headers.get("X-StockFlow-Workspace")))


def _report_key(request, bearer_authority):
    authorization = request.headers.get("Authorization", "")
    if not (authorization.startswith("Bearer ") or (
        not authorization and request.is_secure()
        and request.COOKIES.get("__Host-sf-access") and request.headers.get("X-StockFlow-Browser-Session")
    )):
        return None
    # All noncredential request headers, including proxy and renderer headers,
    # still match. Browser requests continue to match their exact cookie envelope.
    headers = sorted((name, value) for name, value in request.headers.items()
                     if bearer_authority is None or name.lower() != "authorization")
    envelope = (request.scheme, request.path, request.META.get("QUERY_STRING"),
                request.META.get("REMOTE_ADDR"), headers, bearer_authority)
    return sha256(repr(envelope).encode()).digest()


class QueuedReports:
    def __init__(self, max_followers):
        self.pending = {}
        self.running = {}
        self.followers = 0
        self.max_followers = max_followers
        self.lock = Lock()

    def join(self, key):
        with self.lock:
            if key not in self.pending:
                future = self.pending[key] = Future()
                return future, True, self.running.get(key)
            if self.followers < self.max_followers:
                self.followers += 1
                return self.pending[key], False, None
        return None, False, None

    def leave(self):
        with self.lock:
            self.followers -= 1

    def seal(self, key, future, *, serialize=False):
        with self.lock:
            if self.pending.get(key) is future:
                self.pending.pop(key)
                if serialize:
                    self.running[key] = future

    def finish(self, key, future, result):
        with self.lock:
            if self.pending.get(key) is future:
                self.pending.pop(key)
            if self.running.get(key) is future:
                self.running.pop(key)
        future.set_result(result)


def _prepare_report_read(request, reports, key, future, authority):
    if authority is None or jwt_settings.CHECK_REVOKE_TOKEN:
        reports.seal(key, future, serialize=authority is not None)
        return

    def scope_ready():
        # A cohort can form while its leader waits for publication, then seals
        # before the view rereads membership or any report data.
        reports.seal(key, future, serialize=True)
        request.financial_report_scope_ready = None

    request.financial_report_scope_ready = scope_ready


def _shareable_result(response, admitted_at):
    if (response.status_code == 200 and not response.streaming and not response.cookies
            and "no-store" in response.get("Cache-Control", "")):
        return admitted_at, response.content, dict(response.items())
    return None


def _shared_response(request, result, started):
    admitted_at, content, headers = result
    request.financial_admission_wait = max(0, admitted_at - started)
    request.financial_report_shared = True
    return HttpResponse(content, headers=headers)


class ReportAdmission:
    def __init__(self, concurrency, *, max_waiters=64, timeout=30):
        self.concurrency = concurrency
        self.max_waiters = max_waiters
        self.timeout = timeout
        self.active = 0
        self.waiters = deque()
        self.condition = Condition()
        self.reports = QueuedReports(min(max_waiters, 32))

    def acquire(self):
        with self.condition:
            if self.active < self.concurrency and not self.waiters:
                self.active += 1
                return True
            if len(self.waiters) >= self.max_waiters:
                return False
            turn = object()
            self.waiters.append(turn)
            try:
                admitted = self.condition.wait_for(
                    lambda: self.waiters[0] is turn and self.active < self.concurrency, timeout=self.timeout,
                )
                if admitted:
                    self.active += 1
                return admitted
            finally:
                self.waiters.remove(turn)
                self.condition.notify_all()

    def release(self):
        with self.condition:
            self.active -= 1
            self.condition.notify_all()


@lru_cache(maxsize=2)
def _gate(concurrency):
    return ReportAdmission(concurrency)


def _report_limit(request):
    limit = settings.TALLY_REPORT_CONCURRENCY
    if not limit or request.method not in ("GET", "HEAD"):
        return 0
    path = request.path_info
    if _SUPPLIERS.fullmatch(path) or (
        _OUTSTANDING.fullmatch(path) and request.GET.get("report") in ("financial", "archive")
    ):
        return limit
    return 0


def _busy():
    return JsonResponse(
        {"code": "financial_report_busy", "detail": "Financial reports are busy. Try again shortly."},
        status=503, headers={"Retry-After": "2", "Cache-Control": "private, no-store"},
    )


class AsyncReportAdmission:
    def __init__(self, concurrency, *, max_waiters=64, timeout=30):
        self.slots = asyncio.Semaphore(concurrency)
        self.max_waiters = max_waiters
        self.timeout = timeout
        self.waiters = 0
        self.reports = QueuedReports(min(max_waiters, 32))

    async def acquire(self):
        if not self.slots.locked():
            return await self.slots.acquire()
        if self.waiters >= self.max_waiters:
            return False
        self.waiters += 1
        try:
            async with asyncio.timeout(self.timeout):
                return await self.slots.acquire()
        except TimeoutError:
            return False
        finally:
            self.waiters -= 1

    def release(self):
        self.slots.release()


@sync_and_async_middleware
def financial_report_admission(get_response):
    if iscoroutinefunction(get_response):
        loop_state = local()
        validate_bearer = sync_to_async(_bearer_authority)

        async def async_middleware(request):
            limit = _report_limit(request)
            if not limit:
                return await get_response(request)
            loop = asyncio.get_running_loop()
            registered = getattr(loop_state, "gate", None)
            if registered is None or registered[:2] != (loop, limit):
                registered = loop, limit, AsyncReportAdmission(limit)
                loop_state.gate = registered
            gate = registered[2]
            request.financial_admission_queue_depth = gate.waiters
            start = monotonic()
            authority, key = None, None
            if _uses_report_sharing(request):
                if request.headers.get("Authorization", "").startswith("Bearer "):
                    authority = await validate_bearer(request)
                key = _report_key(request, authority)
            future, leader, previous = gate.reports.join(key) if key else (None, False, None)
            if future is not None and not leader:
                try:
                    async with asyncio.timeout(gate.timeout):
                        shared = await asyncio.shield(asyncio.wrap_future(future))
                except TimeoutError:
                    request.financial_admission_wait = monotonic() - start
                    return _busy()
                finally:
                    gate.reports.leave()
                if shared is not None and (authority is None or await validate_bearer(request) == authority):
                    return _shared_response(request, shared, start)
            result = None
            admitted = False
            try:
                if previous is not None:
                    try:
                        async with asyncio.timeout(gate.timeout):
                            await asyncio.shield(asyncio.wrap_future(previous))
                    except TimeoutError:
                        request.financial_admission_wait = monotonic() - start
                        return _busy()
                admitted = await gate.acquire()
                admitted_at = monotonic()
                request.financial_admission_wait = admitted_at - start
                if not admitted:
                    return _busy()
                if leader:
                    _prepare_report_read(request, gate.reports, key, future, authority)
                response = await get_response(request)
                if leader and getattr(request, "financial_report_scope_ready", None) is None:
                    result = _shareable_result(response, admitted_at)
                return response
            finally:
                if admitted:
                    gate.release()
                if leader:
                    gate.reports.finish(key, future, result)

        return async_middleware

    def middleware(request):
        limit = _report_limit(request)
        if not limit:
            return get_response(request)
        gate = _gate(limit)
        request.financial_admission_queue_depth = len(gate.waiters)
        start = monotonic()
        authority, key = None, None
        if _uses_report_sharing(request):
            if request.headers.get("Authorization", "").startswith("Bearer "):
                authority = _bearer_authority(request)
            key = _report_key(request, authority)
        future, leader, previous = gate.reports.join(key) if key else (None, False, None)
        if future is not None and not leader:
            try:
                shared = future.result(timeout=gate.timeout)
            except TimeoutError:
                request.financial_admission_wait = monotonic() - start
                return _busy()
            finally:
                gate.reports.leave()
            if shared is not None and (authority is None or _bearer_authority(request) == authority):
                return _shared_response(request, shared, start)
        result = None
        admitted = False
        try:
            if previous is not None:
                try:
                    previous.result(timeout=gate.timeout)
                except TimeoutError:
                    request.financial_admission_wait = monotonic() - start
                    return _busy()
            admitted = gate.acquire()
            admitted_at = monotonic()
            request.financial_admission_wait = admitted_at - start
            if not admitted:
                return _busy()
            if leader:
                _prepare_report_read(request, gate.reports, key, future, authority)
            response = get_response(request)
            if leader and getattr(request, "financial_report_scope_ready", None) is None:
                result = _shareable_result(response, admitted_at)
            return response
        finally:
            if admitted:
                gate.release()
            if leader:
                gate.reports.finish(key, future, result)

    return middleware
