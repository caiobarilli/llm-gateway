FROM ghcr.io/astral-sh/uv:0.13.13@sha256:b22461f453ec935bce4a4c3f81f6a0b108868936a28d19ba268187a561bb27af AS uv

FROM python:3.13.18-slim@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7 AS base

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never \
    UV_NO_CACHE=1

WORKDIR /app

FROM base AS dependencias

COPY --from=uv /uv /usr/local/bin/uv
COPY pyproject.toml uv.lock ./

RUN uv sync --locked --no-dev --no-install-project

FROM dependencias AS construcao

COPY src ./src

RUN uv sync --locked --no-dev --no-editable

FROM dependencias AS teste

RUN uv sync --locked --no-install-project

COPY src ./src
COPY tests ./tests
COPY tools ./tools
COPY docs/openapi.json ./docs/openapi.json

RUN uv sync --locked

RUN uv run --frozen --no-sync ruff check . \
    && uv run --frozen --no-sync ruff format --check . \
    && uv run --frozen --no-sync python tools/sem_comentario.py \
    && uv run --frozen --no-sync mypy src tests tools \
    && uv run --frozen --no-sync pytest -q -p no:cacheprovider --cov=llm_gateway --cov-report=term-missing

FROM base

LABEL org.opencontainers.image.source=https://github.com/caiobarilli/llm-gateway

RUN apt-get update \
    && apt-get install --yes --no-install-recommends --only-upgrade \
        zlib1g libzstd1 libssl3t64 openssl openssl-provider-legacy \
    && rm -rf /var/lib/apt/lists/* \
    && dpkg-query --show --showformat='zlib1g ${Version}\n' zlib1g \
    && dpkg --compare-versions "$(dpkg-query --show --showformat='${Version}' zlib1g)" ge '1:1.3.dfsg+really1.3.1-1+deb13u1' \
    && dpkg-query --show --showformat='libzstd1 ${Version}\n' libzstd1 \
    && dpkg --compare-versions "$(dpkg-query --show --showformat='${Version}' libzstd1)" ge '1.5.7+dfsg-1+deb13u1' \
    && dpkg-query --show --showformat='libssl3t64 ${Version}\n' libssl3t64 \
    && dpkg --compare-versions "$(dpkg-query --show --showformat='${Version}' libssl3t64)" ge '3.5.10-1~deb13u1' \
    && dpkg-query --show --showformat='openssl ${Version}\n' openssl \
    && dpkg --compare-versions "$(dpkg-query --show --showformat='${Version}' openssl)" ge '3.5.10-1~deb13u1' \
    && dpkg-query --show --showformat='openssl-provider-legacy ${Version}\n' openssl-provider-legacy \
    && dpkg --compare-versions "$(dpkg-query --show --showformat='${Version}' openssl-provider-legacy)" ge '3.5.10-1~deb13u1'

RUN python -m pip uninstall --yes --no-input pip \
    && groupadd --system --gid 10002 gateway \
    && useradd --system --uid 10002 --gid 10002 --no-create-home --shell /usr/sbin/nologin gateway

COPY --from=construcao /app/.venv /app/.venv
COPY docs/openapi.json /app/openapi.json

ENV PATH=/app/.venv/bin:$PATH

USER 10002

EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2)"]

CMD ["uvicorn", "--factory", "llm_gateway.app:criar_app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log", "--no-server-header"]
