#!/bin/sh
set -eu

case "${1:-}" in
  daphne|celery)
    if [ -n "${DEPLOYMENT_PROFILE:-}" ]; then
      python manage.py validate_deployment
    fi
    ;;
esac

exec "$@"
