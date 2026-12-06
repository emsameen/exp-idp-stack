# idp-stack

A portable, environment-agnostic Keycloak + PostgreSQL Identity Provider stack orchestrated by a single `docker-compose.yml` and configured entirely via `.env`.

## Quick Start

1. Create your local environment file from the template:

   ```bash
   cp .env.example .env
   ```

2. Update credentials in `.env` as needed, then deploy the stack:

   ```bash
   ./deploy.sh
   ```

   *(Or run `docker compose up -d` directly. Use `./deploy.sh --pull` to pull updated images, or `./deploy.sh --reset` to wipe volumes and re-initialize from scratch.)*

3. Open the Keycloak Admin Console at [http://localhost:8080](http://localhost:8080) and sign in with `KEYCLOAK_ADMIN` / `KEYCLOAK_ADMIN_PASSWORD`.

Health readiness is exposed on the management port at `http://localhost:9000/health/ready`.

## First-Login Setup (Quick Guide)

After signing in to the Admin Console for the first time with the bootstrap credentials from `.env`:

1. **Replace the temporary bootstrap admin** (in the `master` realm):
   - Go to **Users** → **Add user**, create a permanent admin account, and set a password under **Credentials** (toggle **Temporary** off).
   - Open **Role mapping** → **Assign role** → assign the `admin` realm role.
   - Sign out, sign back in with your new admin account, and delete the temporary bootstrap user (`KEYCLOAK_ADMIN`).
2. **Create a dedicated realm for your apps** *(keep `master` for Keycloak administration only)*:
   - Click the top-left realm dropdown (`Keycloak` / `master`) → **Create realm** (e.g., `apps` or `homelab`).
3. **Register an application client** (inside your new realm):
   - Go to **Clients** → **Create client** (`OpenID Connect`).
   - Set a **Client ID**, enable **Client authentication** for backend/server apps (leave off for public SPAs/mobile apps), and configure **Valid redirect URIs** and **Web origins**.
   - For confidential clients, copy the secret from the client's **Credentials** tab.
4. **Add users and roles**:
   - Create users under **Users** → **Add user** and set their passwords under **Credentials**.
   - Create roles under **Realm roles** (or client roles) and assign them via **Role mapping** or **Groups**.
5. **Basic hardening (recommended before exposing externally)**:
   - **Realm settings → Login**: Keep **User registration** off unless you want public self-signup.
   - **Realm settings → Security defenses**: Enable **Brute force detection**.
   - **Authentication → Required actions**: Enable **Configure OTP** if you want 2FA on admin/user accounts.

## Switching Environments via `.env`

No changes to `docker-compose.yml` are required when moving from local development to a home server or production host behind a TLS-terminating reverse proxy (e.g., Caddy, Traefik, or Nginx).

| Variable | Local Development | Home Server / Reverse Proxy |
| --- | --- | --- |
| `KC_START_MODE` | `start-dev` | `start` |
| `KC_HOSTNAME` | `localhost` | `https://auth.yourdomain.com` |
| `KC_HOSTNAME_STRICT` | `false` | `true` |
| `KC_HTTP_ENABLED` | `true` | `true` (TLS terminated at proxy) |
| `KC_PROXY_HEADERS` | `xforwarded` | `xforwarded` |

Update `KEYCLOAK_ADMIN_PASSWORD` and `POSTGRES_PASSWORD` to strong secrets before deploying outside localhost.

## Connecting Other Projects

Because `docker-compose.yml` pins `name: idp-stack`, the bridge network is always named `idp-stack_idp-net` regardless of the local clone directory name.

- **Host-run applications**: Connect to `http://localhost:8080` (or the configured `KEYCLOAK_PORT`).
- **Containerized applications (other Docker Compose stacks)**: Attach the app service to the external network `idp-stack_idp-net` and reach Keycloak internally at `http://keycloak:8080`:

```yaml
services:
  app:
    # ...
    networks:
      - default
      - idp-net

networks:
  idp-net:
    external: true
    name: idp-stack_idp-net
```

PostgreSQL is kept internal to `idp-stack_idp-net` with no host ports exposed.

## Realm Export & Auto-Import

Keycloak starts with `--import-realm` and mounts `./imports` to `/opt/keycloak/data/import`. Any realm JSON file placed in `./imports/` is automatically imported on startup if the realm does not already exist.

To export an existing realm into `./imports/`:

```bash
docker compose exec keycloak /opt/keycloak/bin/kc.sh export \
  --dir /opt/keycloak/data/import \
  --realm <realm-name> \
  --users realm_file
```

> Note: Keep sensitive client secrets or user credentials out of Git if you commit exported realm files, or use environment placeholders. Custom login/account themes can be placed in `./themes/`, which is mounted to `/opt/keycloak/themes`.

## Production Deployment (On-Prem & Azure)

Before deploying outside localhost, apply these operational safeguards:

### Shared Requirements
- **TLS / Reverse Proxy**: Terminate HTTPS in front of Keycloak and switch `.env` to `KC_START_MODE=start`, `KC_HOSTNAME=https://auth.yourdomain.com`, and `KC_HOSTNAME_STRICT=true`.
- **Restrict Port Exposure**: Bind host ports to `127.0.0.1` (or remove host port bindings when the reverse proxy shares `idp-stack_idp-net`). **Never expose port `9000`** (`/health`, `/metrics`) publicly.
- **Backups**: Schedule automated off-host `pg_dump` backups for `postgres_data` alongside periodic realm JSON exports.
- **Resource & Log Limits**: Configure Docker log rotation (`max-size`, `max-file`) and container memory limits to prevent disk exhaustion and unbounded JVM growth.
- **Optimized Image *(optional)***: Build a custom image with `/opt/keycloak/bin/kc.sh build --db=postgres` and run with `start --optimized` for faster restarts.

### On-Prem (Home Server / Linux VM)
- Place **Caddy**, **Traefik**, or **Nginx** in front of `http://keycloak:8080` (with automatic Let's Encrypt certs), or expose via **Cloudflare Tunnel** / **Tailscale** to avoid opening router ports.
- Restrict the host firewall to `443` (and `80` if using ACME HTTP-01) and protect `.env` with `chmod 600 .env`.

### Azure
- **Azure VM**: Use the same workflow as on-prem (`./deploy.sh` + reverse proxy) with an NSG allowing only `443` (and SSH from your IP). Optionally point `KC_DB_URL` (with `?sslmode=require`) to **Azure Database for PostgreSQL – Flexible Server**.
- **Azure Container Apps (ACA)**: Pair Keycloak with **Azure Database for PostgreSQL – Flexible Server** (private VNet), inject secrets from **Azure Key Vault** via Managed Identity, use ACA's built-in HTTPS ingress (`KC_HTTP_ENABLED=true`, `KC_PROXY_HEADERS=xforwarded`), and point internal health probes to port `9000/health/ready`.
