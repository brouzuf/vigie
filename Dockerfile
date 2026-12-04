# Syntax=docker/dockerfile:1

# ------------------------------------------------------------------------------
# Stage 1: Builder
# ------------------------------------------------------------------------------
FROM python:3.14-slim AS builder

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

WORKDIR /usr/src/app

# Install build tools and C dependencies
RUN apt-get update && apt-get upgrade -yqq && apt-get install -yqq --no-install-recommends \
    curl \
    python3-dev \
    ca-certificates \
    libpq-dev \
    gettext \
    && rm -rf /var/lib/apt/lists/*

# Create virtual environment for python dependencies
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

# Install Python requirements
COPY requirements.txt .
RUN pip install --no-cache-dir --upgrade pip && \
    pip install --no-cache-dir -r requirements.txt

# Copy source code to compile CSS assets, translations, and collect static files
COPY . .

# Download Tailwind CLI and compile CSS
RUN curl -sL https://github.com/tailwindlabs/tailwindcss/releases/latest/download/tailwindcss-linux-x64 -o /usr/local/bin/tailwindcss \
    && chmod +x /usr/local/bin/tailwindcss \
    && /usr/local/bin/tailwindcss -i vigie/static/css/input.css -o vigie/static/css/tailwind.css --minify \
    && rm -f /usr/local/bin/tailwindcss \
    && apt-get purge curl -y \
    && apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false \
    && rm -rf /var/lib/apt/lists/*

# Compile i18n messages and collect static files
RUN SECRET_KEY="build-time-secret-key-for-static-collection" \
    DEBUG="0" \
    ALLOWED_HOSTS="*" \
    python manage.py compilemessages -l fr && \
    SECRET_KEY="build-time-secret-key-for-static-collection" \
    DEBUG="0" \
    ALLOWED_HOSTS="*" \
    python manage.py collectstatic --noinput

# ------------------------------------------------------------------------------
# Stage 2: Production / Runtime
# ------------------------------------------------------------------------------
FROM python:3.14-slim AS production

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    PATH="/opt/venv/bin:$PATH" \
    APP_HOME=/usr/src/app

WORKDIR $APP_HOME

# Install minimal runtime dependencies
RUN apt-get update && apt-get upgrade -yqq && apt-get install -yqq --no-install-recommends \
    libpq5 \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Create non-root user and group
RUN groupadd -g 1000 django && \
    useradd -u 1000 -g django -d $APP_HOME -s /bin/bash django

# Create required directories
RUN mkdir -p $APP_HOME/staticfiles $APP_HOME/data && \
    chown -R django:django $APP_HOME

# Copy Python virtual environment and source from builder
COPY --from=builder --chown=django:django /opt/venv /opt/venv
COPY --from=builder --chown=django:django $APP_HOME $APP_HOME

USER django

EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=5s --start-period=15s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/accounts/login/', timeout=3)" || exit 1

ENV GUNICORN_WORKERS=2

CMD ["sh", "-c", "gunicorn app.wsgi:application --bind 0.0.0.0:8000 --workers ${GUNICORN_WORKERS:-2}"]
