# Vigie
 
**Know what an upgrade will break before you run it.**
 
Vigie reads the changelogs of the packages waiting to be upgraded on your Linux server, cross-checks them against the services actually running on that machine, and tells you what matters: which services will restart, which ones need your attention, and what to do about it.
 
> *Vigie* (pronounced *vee-zhee*) is French for **lookout**, the sailor posted high on the mast to spot danger before the ship reaches it.
 
> ⚠️ **Status: early MVP.** Debian and Ubuntu only. Expect rough edges and breaking changes.
 
---
 
## Why
 
Nobody reads changelogs before `apt upgrade`. Most of the time nothing happens. Sometimes a service restarts with a deprecated directive in its config, or a default changes silently, and you find out in production.
 
Existing tools cover pieces of the problem:
 
- `apt-listchanges` shows changelogs, but without any context about your machine
- `needrestart` tells you which services need a restart, but not whether the new version will behave differently
Vigie connects the two: **this package update affects this running service, and here is the line in the changelog that explains why.**
 
## What a report looks like
 
```
web-01  ·  23 packages to upgrade  ·  analyzed 2 min ago
 
🔴 ACTION REQUIRED  nginx 1.24 → 1.26
   Service: nginx.service (running, enabled)
   Your config /etc/nginx/nginx.conf uses a directive marked as deprecated.
   Recommendation: replace it before upgrading, then run `nginx -t`.
   Source: "…" (changelog excerpt)
 
🟡 RESTART         openssh-server 9.6 → 9.6p1-3
   Service: ssh.service will restart. Keep an existing session open while upgrading.
 
🟢 NO IMPACT       19 packages not linked to any running service
```
 
Every recommendation cites the changelog excerpt it is based on. If nothing in the changelog justifies a risk, Vigie says so instead of guessing.
 
## How it works
 
```
┌──────────────────┐   JSON over HTTPS    ┌─────────────────────────┐
│  Vigie agent     │ ───────────────────▶ │  Vigie server (Django)  │
│  (on each host,  │   per-machine token  │  API · worker · web UI  │
│   read-only)     │                      └────────────┬────────────┘
└──────────────────┘                                   │
                                                       ▼
                                          ┌─────────────────────────┐
                                          │  LLM: Anthropic API     │
                                          │  or local Ollama model  │
                                          └─────────────────────────┘
```
 
1. The **agent** collects pending upgrades, filtered changelogs, running and enabled services, and locally modified configuration files.
2. The **server** maps each package to the services it affects.
3. Only packages linked to a running or enabled service are sent to the LLM. The rest are listed as "no service impact detected".
4. The **web UI** shows one report per machine, sorted by risk.
## What the agent sends
 
Trust matters when a script reads your server's configuration. The agent is a single, readable Python file using only the standard library. It is **read-only**: it never installs, upgrades, or restarts anything.
 
It sends:
 
| Data | Source |
|---|---|
| Hostname, distribution, kernel version | `/etc/os-release`, `uname` |
| Packages with pending upgrades and their versions | `apt list --upgradable` |
| Changelog entries between installed and candidate version only | `apt-get changelog` |
| Running and enabled services | `systemctl` |
| Service → package mapping | `systemctl show`, `dpkg -S` |
| List of config files modified from package defaults | `dpkg --verify`, `debsums -c` |
| Contents of modified config files linked to a running service, **with lines that look like secrets masked** | the files themselves |
 
Want to see exactly what leaves your machine? Run it with `--dry-run`. Don't want any config content sent? Use `--no-configs`.
 
## Quick start
 
### Requirements
 
- **Server:** Docker and Docker Compose
- **Monitored hosts:** Debian or Ubuntu with systemd, Python 3.9+
- **LLM:** an Anthropic API key, or a local [Ollama](https://ollama.com) instance
### 1. Start the server
 
```bash
git clone https://github.com/<your-org>/vigie.git
cd vigie
cp .env.example .env
# edit .env: set DJANGO_SECRET_KEY and your LLM provider
docker compose up -d
docker compose exec web python manage.py createsuperuser
```
 
The web UI is available at `http://localhost:8000`.
 
### 2. Add a machine
 
In the web UI, click **Add machine**. Vigie generates a token (shown only once) and the install command for the agent.
 
### 3. Run the agent
 
```bash
curl -fsSL https://<your-vigie-server>/agent/upgrade_agent.py -o upgrade_agent.py
 
# Preview what would be sent, without sending anything
sudo python3 upgrade_agent.py --dry-run
 
# Send a snapshot
sudo python3 upgrade_agent.py --server https://<your-vigie-server> --token <machine-token>
```
 
Run it before each upgrade, or on a schedule (cron or systemd timer) to always have a fresh report.
 
### Agent options
 
| Option | Description |
|---|---|
| `--server URL` | Vigie server URL |
| `--token TOKEN` | Machine token from the web UI |
| `--dry-run` | Print the JSON payload instead of sending it |
| `--no-configs` | Never send config file contents |
 
## Configuration
 
All settings come from environment variables (see `.env.example`).
 
| Variable | Description | Default |
|---|---|---|
| `DJANGO_SECRET_KEY` | Django secret key | *required* |
| `DJANGO_ALLOWED_HOSTS` | Comma-separated host names | `localhost` |
| `DATABASE_URL` | Database connection | SQLite |
| `REDIS_URL` | Redis for background jobs | `redis://redis:6379/0` |
| `LLM_PROVIDER` | `anthropic` or `ollama` | `anthropic` |
| `ANTHROPIC_API_KEY` | Anthropic API key | — |
| `ANTHROPIC_MODEL` | Model used for analysis | — |
| `OLLAMA_URL` | Ollama endpoint | `http://localhost:11434` |
| `OLLAMA_MODEL` | Local model used for analysis | — |
| `CHANGELOG_MAX_CHARS` | Max changelog size sent per package | `20000` |
 
**Running fully local:** set `LLM_PROVIDER=ollama` and nothing leaves your network.
 
## Development
 
```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
cp .env.example .env
 
# Redis is needed for background jobs
docker compose up -d redis
 
python manage.py migrate
python manage.py runserver
python manage.py rqworker default   # in another terminal
```
 
Run the tests (jobs run synchronously, no Redis or LLM needed):
 
```bash
pytest
```
 
### Stack
 
- Django 6.1, Django Ninja (API), Django-RQ + Redis (background jobs)
- Django templates + HTMX (no JavaScript framework)
- SQLite by default, PostgreSQL supported
### Repository layout
 
```
vigie/
├── agent/          # standalone agent, standard library only
├── vigie/          # Django project settings
├── machines/       # machines, snapshots, API
├── analysis/       # LLM providers, prompts, background jobs
├── reports/        # web UI
├── tests/
└── docker-compose.yml
```
 
## Roadmap
 
- [x] Debian / Ubuntu support
- [x] Anthropic and Ollama providers
- [ ] RPM-based distributions (RHEL, Fedora, Rocky, Alma)
- [ ] Report history and comparison between snapshots
- [ ] Notifications
- [ ] Single-binary agent
Everything described in this README is, and will remain, open source. Additional features for larger teams may be offered separately in the future.
 
## Contributing
 
Issues and pull requests are welcome. Before your first pull request is merged, you will be asked to sign a Contributor License Agreement (CLA).
 
Real-world outputs of `apt`, `systemctl` and `dpkg` that break the parser are especially valuable: please attach them (with anything sensitive removed) to an issue.
 
## License
 
Vigie is licensed under the [GNU Affero General Public License v3.0](LICENSE) (AGPL-3.0).
 
You are free to use, modify and self-host Vigie. If you modify it and make it available to others over a network, you must publish your changes under the same license.
 
