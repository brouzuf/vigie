# Vigie

**Vigie** is an open-core Linux upgrade impact analyzer for **Debian and Ubuntu** servers.

Before you run `apt upgrade`, Vigie's read-only agent inspects pending package upgrades, filters their changelogs between the installed and candidate versions, maps them to active/enabled `systemd` services and modified configuration files, and sends a snapshot to a self-hosted Django backend. A configurable LLM (Ollama by default, or Anthropic) evaluates service impact and produces a grounded report with exact changelog citations.

---

## Features

- **Single-file read-only agent** (`agent/upgrade_agent.py`): Python 3.9+, standard library only, safe on command failures.
- **Grounded LLM analysis**: Only packages linked to active or enabled `systemd` services are sent to the LLM. Every non-`none` finding must quote an exact excerpt from the changelog.
- **Configurable LLM providers**: Local/self-hosted **Ollama** by default, or **Anthropic**. System prompt lives in `vigie/llm/prompts/system_prompt.txt`.
- **Clean HTMX + Tailwind CSS UI**: English & French (`EN`/`FR`) interface with machine list, one-time API token generation, risk-sorted expandable findings, and automatic polling while analysis runs.
- **Self-hostable**: Docker Compose (`web`, `worker`, `redis`) with SQLite by default or PostgreSQL via environment variables.

---

## Quick Start (Docker Compose)

1. Copy `.env.example` to `.env` and set a strong `SECRET_KEY`:

   ```bash
   cp .env.example .env
   ```

2. Start the stack (`web`, `worker`, `redis`):

   ```bash
   docker compose up -d --build
   ```

3. Create an admin user for the web UI:

   ```bash
   docker compose exec web python manage.py createsuperuser
   ```

4. Open `http://localhost:8000`, sign in, and click **Add Machine** to generate a machine API token.

---

## Local Development Setup

```bash
# Create virtual environment and install dependencies
python3.14 -m venv .venv
.venv/bin/pip install -e ".[dev]"

# Apply migrations & create a superuser
.venv/bin/python manage.py migrate
.venv/bin/python manage.py createsuperuser

# Run the web server and RQ worker (requires Redis)
.venv/bin/python manage.py runserver
.venv/bin/python manage.py rqworker default
```

Run tests (runs RQ tasks synchronously without Redis and uses a fake `LLMProvider`):

```bash
.venv/bin/pytest -v
```

---

## Agent Installation & Usage

Copy [`agent/upgrade_agent.py`](agent/upgrade_agent.py) to any Debian or Ubuntu server (Python 3.9+, no `pip` dependencies required).

### Test locally with `--dry-run`

```bash
python3 upgrade_agent.py --dry-run
```

### Send a snapshot to Vigie

```bash
sudo python3 upgrade_agent.py \
  --server https://vigie.example.com \
  --token vg_your_machine_token
```

### CLI Options

| Flag | Description |
| :--- | :--- |
| `--server URL` | Base URL of the Vigie backend |
| `--token TOKEN` | Machine API Bearer token |
| `--dry-run` | Print collected JSON to stdout without sending |
| `--no-configs` | Do not read or transmit any configuration file contents |
| `--max-changelog-bytes N` | Max changelog size per package (default: `16384`) |
| `--timeout N` | Command / HTTP timeout in seconds (default: `30`) |

---

## LLM Configuration

Configure the LLM backend via environment variables in `.env`:

### Ollama (Default)

```env
VIGIE_LLM_PROVIDER=ollama
VIGIE_LLM_MODEL=llama3.1:8b
VIGIE_OLLAMA_BASE_URL=http://host.docker.internal:11434
```

### Anthropic

```env
VIGIE_LLM_PROVIDER=anthropic
VIGIE_LLM_MODEL=claude-sonnet-4-20250514
VIGIE_ANTHROPIC_API_KEY=sk-ant-...
```

You can customize the analysis prompt by editing [`vigie/llm/prompts/system_prompt.txt`](vigie/llm/prompts/system_prompt.txt).

---

## Transparency: What the Agent Sends

`agent/upgrade_agent.py` is **strictly read-only** and transmits a single JSON payload containing:

1. **System metadata**: `hostname`, `distribution`, `version`, `kernel` (`/etc/os-release`, `uname`).
2. **Pending upgrades**: `apt list --upgradable` (package name, installed version, candidate version) and `apt-get changelog <pkg>` filtered strictly between installed and candidate versions.
3. **Services**: Running and enabled `systemd` units (`systemctl list-units`, `systemctl list-unit-files`), their `ExecStart` binary path, and owning Debian package (`dpkg -S`).
4. **Modified conffiles**: Paths reported by `dpkg --verify` (and `debsums -c` if installed). For modified conffiles linked to an active/enabled service (unless `--no-configs` is passed), file contents are read with lines matching `password`, `passwd`, `secret`, `token`, or `key` replaced by `[REDACTED]`.
5. **Warnings**: Non-fatal command errors encountered during collection.

---

## Open-Core Structure

- `agent/` & `vigie/`: Open-source core (GPLv3, see `LICENSE`).
- `ee/`: Reserved for future Enterprise Edition features. Core code never imports from `ee/`.
