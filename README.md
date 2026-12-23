# Sophos-XG-API

Tools for managing Sophos Firewalls (v23+ Configuration REST API / OpenAPI 3.0) across multiple locations.

## Scripts

| Script | Description |
|--------|-------------|
| `blackhole.sh` | Add blackhole routes from text files across all firewalls (v23 REST API) |

---

## Prerequisites

- [1Password CLI (`op`)](https://developer.1password.com/docs/cli/get-started/) installed and signed in
- Sophos Firewall v23+ with Configuration REST API access enabled
- `curl` and `jq` available

### Firewall Setup

1. Generate an API key in the Sophos Firewall web admin console under **Administration > API access**
2. Allow API access from your management IP address
   ![api](./assets/images/Enable-API.png)

---

## Configuration

Credentials are stored in 1Password and injected at runtime — nothing sensitive is saved on disk.

### `.env` file

The `.env` file contains 1Password secret references (not actual secrets). Each firewall has its own `HOST` and `API_KEY` variables:

```bash
# Per-firewall credentials (Sophos Firewall v23 REST API)
SOPHOS_FREJA_HOST=op://VaultName/FIREWALL_FREJA/hostname
SOPHOS_FREJA_API_TOKEN=op://VaultName/FIREWALL_FREJA/credential

SOPHOS_ODENSE_HOST=op://VaultName/FIREWALL_ODENSE/hostname
SOPHOS_ODENSE_API_TOKEN=op://VaultName/FIREWALL_ODENSE/credential

# Optional overrides
# SOPHOS_API_PORT=4444
# SOPHOS_FREJA_PORT=4444
# SOPHOS_API_INSECURE=true
```

### 1Password Item Structure

For each firewall, create or update a 1Password item with these fields:

| Field | Example Value |
|-------|---------------|
| `hostname` | `fw.example.com` or `192.168.1.1` |
| `credential` | Bearer API key from **Administration > API access** |

---

## Usage

### Blackhole Routes (`blackhole.sh`)

Adds IPv4 blackhole static unicast routes to all configured firewalls via `POST /api/firewall-config/v1/routing/static-unicast-routes/ipv4` for every IP/network listed in `blackhole.txt` and `blackhole_bruteforce.txt`.

**1. Add addresses to `blackhole.txt` or `blackhole_bruteforce.txt`** (one per line):

```text
10.10.10.0/24  # Suspicious network
192.168.50.5
172.16.0.0/16  # Scanner range
```

- Lines starting with `#` are treated as comments
- Inline comments are appended to the route `description` (truncated to 255 characters)
- Single IPs are automatically treated as `/32`
- Route names are generated deterministically as `b-<ip_with_underscores>-<cidr>` (e.g. `b-10_10_10_0-24`, using only `[A-Za-z0-9_-]` and within the v23 20-character limit)

**2. Run the script with 1Password:**

```bash
op run --env-file=.env -- ./blackhole.sh
```

To preview requests and JSON payloads without modifying any firewalls:

```bash
op run --env-file=.env -- ./blackhole.sh --dry-run
```

To use a different input file (positional argument or `BLACKHOLE_FILE`):

```bash
op run --env-file=.env -- ./blackhole.sh /path/to/routes.txt
# or
BLACKHOLE_FILE=/path/to/routes.txt op run --env-file=.env -- ./blackhole.sh
```

**3. Example output:**

```
=== Adding Blackhole Routes ===

--- Processing blackhole.txt ---

Route: 10.10.10.0/24 (name: b-10_10_10_0-24) [Blackhole Suspicious network 2026-12-23]
  [OK] FREJA - 10.10.10.0/24 (b-10_10_10_0-24)
  [EXISTS] ODENSE - 10.10.10.0/24 (resourceConflict: Conflicts with an existing parameter.)
  [OK] INDIA - 10.10.10.0/24 (b-10_10_10_0-24)
  [OK] THAILAND - 10.10.10.0/24 (b-10_10_10_0-24)
  [OK] ENGLAND - 10.10.10.0/24 (b-10_10_10_0-24)
  [OK] USA - 10.10.10.0/24 (b-10_10_10_0-24)

=== Done ===
```

---

## How 1Password Integration Works

The `op run` command:

1. Reads the `.env` file
2. Resolves all `op://` references by fetching secrets from your 1Password vault
3. Injects them as environment variables into the script process
4. Secrets never touch disk — they exist only in memory for the duration of the script

If you're not signed in, `op run` will prompt for authentication (biometrics/password).

---

## Security Notes

- `.env` is listed in `.gitignore` — it will never be committed
- No secrets are hardcoded in any script
- API keys exist only in memory during script execution
- All API calls use HTTPS (self-signed certs accepted with `-k` by default; set `SOPHOS_API_INSECURE=false` to enforce TLS certificate verification)
