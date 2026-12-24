#!/usr/bin/env bash
set -euo pipefail
umask 077

[[ $# -eq 1 && -f $1 ]] || { echo "Usage: sudo bash $0 /path/to/backend.patch" >&2; exit 2; }
[[ $EUID -eq 0 ]] || { echo "Run as root on the production VPS." >&2; exit 2; }
patch=$(realpath -- "$1")
cd /home/ubuntu/stock_flow/backend
[[ -f .env && ! -L .env ]] || { echo "Expected a regular production .env." >&2; exit 2; }
unset TALLY_SIMPLIFIED_INVOICE_FLOW_ENABLED

services=(web celery celery-beat)
image=stock-flow-backend:latest
stamp=$(date -u +%Y%m%d%H%M%S)
rollback_image="stock-flow-backend:before-managed-verification-$stamp"
candidate_image="stock-flow-backend:managed-verification-$stamp"

dc() {
    docker compose --project-name backend --env-file .env \
        -f docker-compose.yml -f docker-compose.secrets.yml "$@"
}
health() {
    curl --fail --silent --show-error --max-time 5 \
        -H 'Host: backend.xlapparals.in' -H 'X-Forwarded-Proto: https' \
        http://127.0.0.1:8000/health/ >/dev/null
}
idle() {
    dc exec -T web python manage.py shell -c '
from django.conf import settings
from django.core.management.base import CommandError
from apps.tally.models import (
    TallyCompanyConnection, TallyFleetState, TallyInvoiceSyncJob,
    TallyLedgerSyncJob, TallySyncRequest, TallySyncRun,
)

if settings.DEPLOYMENT_PROFILE != "production" or "backend.xlapparals.in" not in settings.ALLOWED_HOSTS:
    raise CommandError("Expected the XL Apparals production backend.")
if not settings.TALLY_DURABLE_ONBOARDING_ENABLED or not settings.TALLY_RULE_ENGINE_ENABLED:
    raise CommandError("Production needs durable onboarding and Sales Rules before this deployment.")
if settings.TALLY_TEST_IMPORT_ENABLED:
    raise CommandError("Production test import must remain off.")
if TallyCompanyConnection.objects.filter(is_enabled=True, auto_invoice_sync_enabled=True).exists():
    raise CommandError("Automatic invoice sending is already on. Review the existing production configuration.")
active = ("QUEUED", "CLAIMED", "PROCESSING")
if any(model.objects.filter(status__in=active).exists() for model in (TallyInvoiceSyncJob, TallyLedgerSyncJob)):
    raise CommandError("Wait for outbound accounting jobs to clear.")
if (TallySyncRequest.objects.filter(status="CLAIMED").exists()
        or TallySyncRun.objects.filter(status="RUNNING").exists()
        or any(entry.get("window") for rows in TallyFleetState.objects.values_list("installations", flat=True)
               for entry in rows.values())):
    raise CommandError("Wait for the connector to finish its active provider work.")
' </dev/null
}

exec 9>/run/lock/stockflow-tally-flags.lock
flock -n 9 || { echo "Another Tally settings update is running." >&2; exit 1; }
dc config --quiet
health
idle

old_image=$(docker image inspect "$image" --format '{{.Id}}')
for service in "${services[@]}"; do
    container=$(dc ps -q "$service")
    [[ -n $container && $(docker inspect --format '{{.Image}}' "$container") == "$old_image" ]] ||
        { echo "Unexpected image or unavailable service: $service" >&2; exit 1; }
done

backup=$(mktemp -d /root/stockflow-managed-verification.XXXXXX)
cp -p -- .env "$backup/.env"
echo "Rollback backup: $backup"
docker image tag "$old_image" "$rollback_image"
printf '%s\n' "$rollback_image" > "$backup/image"
work=$(mktemp -d)
pending_env=$(mktemp .env.managed-verification.XXXXXX)
scratch_container=
switched=false
cleanup() {
    local rc=$?
    trap - EXIT
    if [[ $rc -ne 0 && $switched == true ]]; then
        echo "Deployment failed. Restoring the previous image and environment." >&2
        if cp -p -- "$backup/.env" "$pending_env" \
            && mv -f -- "$pending_env" .env \
            && docker image tag "$rollback_image" "$image"; then
            dc up -d --no-build --no-deps --pull never --wait --wait-timeout 90 "${services[@]}" && health ||
                echo "Verify service health manually after rollback." >&2
        else
            echo "Manual rollback required using $backup." >&2
        fi
    fi
    if [[ -n $scratch_container ]]; then docker rm "$scratch_container" >/dev/null || true; fi
    rm -rf -- "$work"
    rm -f -- "$pending_env"
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$work/backend/apps/tally" "$work/backend/config"
scratch_container=$(docker create "$old_image")
docker cp "$scratch_container:/app/apps/tally/invoice_setup_verification.py" "$work/backend/apps/tally/"
docker cp "$scratch_container:/app/config/settings.py" "$work/backend/config/"
(
    cd "$work"
    [[ $(git apply --numstat "$patch" | cut -f3 | sort) == $'backend/apps/tally/invoice_setup_verification.py\nbackend/config/settings.py' ]]
    git apply --check "$patch"
    git apply "$patch"
)
cat > "$work/Dockerfile" <<EOF
FROM $rollback_image
COPY backend/apps/tally/invoice_setup_verification.py /app/apps/tally/invoice_setup_verification.py
COPY backend/config/settings.py /app/config/settings.py
EOF
docker build --network none --pull=false -t "$candidate_image" "$work"

idle
cp -p -- .env "$pending_env"
awk '
    !/^[[:space:]]*(export[[:space:]]+)?TALLY_SIMPLIFIED_INVOICE_FLOW_ENABLED[[:space:]]*=/ { print }
    END { print "TALLY_SIMPLIFIED_INVOICE_FLOW_ENABLED=True" }
' .env > "$pending_env"
switched=true
mv -f -- "$pending_env" .env
docker image tag "$candidate_image" "$image"
dc config --quiet
dc run --rm --no-deps --pull never -T web python manage.py validate_deployment </dev/null
dc run --rm --no-deps --pull never -T web python manage.py shell -c '
from django.conf import settings
from django.core.management.base import CommandError
from apps.tally.invoice_setup_verification import verification_runtime
from apps.tally.models import TallyCompanyConnection

assert settings.TALLY_SIMPLIFIED_INVOICE_FLOW_ENABLED is True
connections = TallyCompanyConnection.objects.filter(
    is_enabled=True, retired_at__isnull=True, dataset__status="ACTIVE",
    dataset__mode="TALLY", sales_rules__isnull=False,
)
if not any(verification_runtime(connection) for connection in connections):
    raise CommandError("No active production company has qualified managed Sales Rule verification.")
' </dev/null
dc up -d --no-build --no-deps --pull never --wait --wait-timeout 90 "${services[@]}"
for attempt in {1..20}; do
    if health; then break; fi
    sleep 2
done
health
for service in "${services[@]}"; do
    dc exec -T "$service" python manage.py shell -c '
from django.conf import settings
assert settings.TALLY_SIMPLIFIED_INVOICE_FLOW_ENABLED is True
assert settings.TALLY_TEST_IMPORT_ENABLED is False
' </dev/null
done
switched=false
echo "Managed invoice verification is enabled. Rollback backup: $backup"
