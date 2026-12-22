FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

COPY requirements.txt .
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r requirements.txt

COPY apps/ ./apps/
COPY config/ ./config/
COPY scripts/ ./scripts/
COPY seed_data/ ./seed_data/
COPY transports/ ./transports/
COPY manage.py .

RUN python scripts/check_release_artifacts.py /app

RUN SECRET_KEY=build DEBUG=False ALLOWED_HOSTS=build \
    DB_NAME=x DB_USER=x DB_PASSWORD=x DB_HOST=x DB_PORT=5432 \
    python manage.py collectstatic --noinput

EXPOSE 8000

ENTRYPOINT ["/bin/sh", "/app/scripts/runtime-entrypoint.sh"]
CMD ["daphne", "-b", "0.0.0.0", "-p", "8000", "config.asgi:application"]
