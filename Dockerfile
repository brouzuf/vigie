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
    postgresql-client \
    ca-certificates \
    libpq-dev \
    && rm -rf /var/lib/apt/lists/*

# Create virtual environment for python dependencies
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

# Install Python requirements
COPY requirements.txt .
RUN pip install --no-cache-dir --upgrade pip && \
    pip install --no-cache-dir -r requirements.txt

# Copy source code to compile CSS assets and collect static files
COPY . .

# Download Tailwind CLI and compile CSS
RUN curl -sL https://github.com/tailwindlabs/tailwindcss/releases/latest/download/tailwindcss-linux-x64 -o /usr/local/bin/tailwindcss \
    && chmod +x /usr/local/bin/tailwindcss \
    && /usr/local/bin/tailwindcss -i gov/static/css/input.css -o gov/static/css/tailwind.css --minify \
    && rm -f /usr/local/bin/tailwindcss \
    # cleaning up unused files to reduce the image size \
    && apt-get purge curl -y \
    && apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false \
    && rm -rf /var/lib/apt/lists/*

# Collect static files into /usr/src/app/staticfiles during build
RUN SECRET_KEY="build-time-secret-key-for-static-collection" \
    DEBUG="0" \
    DB_NAME="temp_db" \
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

# Install minimal runtime system dependencies (e.g. netcat for entrypoint db check, libpq for postgres)
RUN apt-get update && apt-get upgrade -yqq && apt-get install -yqq --no-install-recommends \
    netcat-openbsd \
    libpq5 \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Create non-root user and group with explicit UID/GID for Kubernetes SecurityContext compatibility
RUN groupadd -g 1000 django && \
    useradd -u 1000 -g django -d $APP_HOME -s /bin/bash django

# Create required directories and set ownership before copying files
RUN mkdir -p $APP_HOME/staticfiles $APP_HOME/mediafiles/uploads $APP_HOME/logs && \
    chown -R django:django $APP_HOME

# Copy Python virtual environment from builder stage
COPY --from=builder --chown=django:django /opt/venv /opt/venv

# Copy application source code from builder stage (includes compiled tailwind.css and staticfiles)
COPY --from=builder --chown=django:django $APP_HOME $APP_HOME

# Ensure entrypoint is executable
RUN chmod +x $APP_HOME/entrypoint.sh

# Switch to non-root user
USER django

EXPOSE 1337

HEALTHCHECK --interval=10s --timeout=3s --start-period=15s --retries=3 \
    CMD curl -f http://127.0.0.1:1337/healthz || false

ENTRYPOINT ["/usr/src/app/entrypoint.sh"]

# Configurable worker count via HYPERCORN_WORKERS (default: 2)
ENV HYPERCORN_WORKERS=2

# Hypercorn handles both HTTP and WebSockets (ASGI) on port 1337
CMD ["sh", "-c", "hypercorn moa.asgi:application --bind 0.0.0.0:1337 --workers ${HYPERCORN_WORKERS:-2}"]
