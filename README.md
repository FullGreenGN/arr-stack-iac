# Arr stack with OpenTofu and Ansible

A local-first media automation stack. OpenTofu creates local Docker resources
or provisions a Proxmox cloud-init VM; Ansible deploys the applications with
Docker Compose. The default target is a Mac running Docker Desktop.

## Included services

- Prowlarr, Sonarr, Radarr, Bazarr, Jellyseerr, and qBittorrent
- Gluetun as qBittorrent's network gateway; qBittorrent shares its network
  namespace and has no direct-network fallback
- Traefik as the reverse proxy, with ACME DNS-01 certificate support
- Authentik for single sign-on in front of the administration dashboards
- Jellyfin by default, with Plex as an alternative
- Dispatcharr for IPTV and DVR workflows
- An optional Tailscale node to make the proxy reachable only over your tailnet

The Arr administration apps and qBittorrent are protected by Authentik.
Jellyfin/Plex and Jellyseerr retain their own authentication because media
clients and request-app integrations can break behind a second login layer.
Traefik's Docker API access is mediated by a read-only socket proxy. Services
are not published directly to the host; only Traefik binds to localhost.

## Requirements

- Docker Desktop for Mac, with its Docker engine running
- OpenTofu
- Ansible and the `community.docker` collection
- A WireGuard configuration from a VPN provider supported by Gluetun's custom
  WireGuard mode
- For tailnet access: a Tailscale account and an auth key tagged
  `tag:arr-stack`
- For trusted HTTPS on a real domain: DNS hosted by Cloudflare (or adapt the
  Traefik DNS-provider environment for your provider)

Install the Ansible collection:

```sh
ansible-galaxy collection install -r ansible/requirements.yml
```

Run `make env` to copy `.env.example` to `.env` and generate the Authentik and
PostgreSQL secrets. Fill in the VPN settings and keep `.env` private (it is
git-ignored). For the local lab, leave `DOMAIN=localhost`. Set `DATA_ROOT` and
`MEDIA_ROOT` to paths Docker Desktop can access. The defaults put data under
`./data` in this repository.

## Local lab

```sh
make init
make up
```

This starts the stack without a Tailscale node. Use the local URLs:

| App | URL |
|---|---|
| Authentik | https://auth.localhost |
| Prowlarr | http://prowlarr.localhost:8080 |
| Sonarr | http://sonarr.localhost:8080 |
| Radarr | http://radarr.localhost:8080 |
| Bazarr | http://bazarr.localhost:8080 |
| qBittorrent | http://qbittorrent.localhost:8080 |
| Requests (Jellyseerr) | http://requests.localhost:8080 |
| Media server | https://media.localhost |
| Dispatcharr | https://dispatch.localhost |

Traefik uses a self-signed default certificate for `.localhost`; accept the
browser warning for the local lab. The Arr apps redirect unauthenticated users
to Authentik. Complete its first-run setup at
`https://auth.localhost/if/flow/initial-setup/`, then configure an Authentik
**Forward auth (domain level)** provider with authentication URL
`https://auth.<DOMAIN>` and cookie domain `<DOMAIN>`. Create an application for
the provider, assign it to the embedded outpost, and protect the `*.<DOMAIN>`
domain. Use the bootstrap credentials set in `.env`.

Use `/data` paths consistently: qBittorrent downloads to `/data/torrents`,
Sonarr's library is `/data/media/tv`, and Radarr's is `/data/media/movies`.
Configure qBittorrent in Sonarr/Radarr with host `gluetun` and port `8080`.
Keeping downloads and media on the same filesystem enables hardlinks.

## Preconfigured integrations

`make up` starts an idempotent `stack-bootstrap` job after the core containers
become available. It:

- creates an Authentik forward-auth provider/application when a bootstrap
  token is generated
- creates separate Authentik forward-auth providers and applications for
  Prowlarr, Sonarr, Radarr, Bazarr, qBittorrent, and Dispatcharr
- attaches the per-app providers to the embedded Authentik outpost
- optionally creates a Discord OAuth source from `DISCORD_CLIENT_ID` and
  `DISCORD_CLIENT_SECRET`
- creates Sonarr/Radarr `/data/media` root folders
- adds one qBittorrent download client in Sonarr and Radarr pointing to
  `gluetun:8080`
- waits for Prowlarr and attempts to register Sonarr/Radarr applications
- waits for Dispatcharr and leaves it ready behind the Authentik middleware

Set `QBITTORRENT_USERNAME` and `QBITTORRENT_PASSWORD` after configuring
qBittorrent's WebUI, then run `make bootstrap` to retry the Sonarr/Radarr
download-client connection.

The Discord OAuth redirect URL is
`https://auth.<DOMAIN>/source/oauth/callback/discord/`. With `DOMAIN=localhost`,
use `https://auth.localhost/source/oauth/callback/discord/`.

## Abyss theme for Jellyfin

This uses the third-party [MIT-licensed Abyss theme](https://github.com/AumGupta/abyss-jellyfin).
When Jellyfin is selected, the container startup script installs the Spotlight
files from the pinned Abyss release (`ABYSS_VERSION`, currently `v1.2.3`) and
reapplies its loader after Jellyfin image updates. Downloaded files are cached
in the persistent Jellyfin config volume; if a download fails, the container
can still start and the startup log reports the issue. The CSS itself is
loaded in the browser from the pinned release via jsDelivr.

The CSS and display preferences require an existing Jellyfin administrator.
After completing Jellyfin's first-run setup, set
`JELLYFIN_ADMIN_USERNAME` and `JELLYFIN_ADMIN_PASSWORD` in the git-ignored
`.env`, then run:

```sh
make bootstrap
```

Bootstrap adds a marked Abyss CSS import while preserving other custom CSS, and
sets Dark mode and the recommended home-section order for that configured
account only. If either credential is blank, these API changes are skipped;
configure both values and rerun `make bootstrap`. The admin password is passed
to the temporary bootstrap container, so keep `.env` private and restrict
access to the Docker host. Updating `ABYSS_VERSION` lets you pin a later
upstream release.

## Tailscale and your domain

The Tailscale service shares Traefik's network namespace and is enabled only
with the `tailnet` Compose profile. This avoids publishing app ports to your
LAN or the public internet. The DNS record for each app should point to the
Tailscale node's address, not your router's public address.

1. In your Tailscale policy, allow the `tag:arr-stack` tag and create a
   pre-authorized auth key with that tag. Put the key in `.env` as `TS_AUTHKEY`.
2. Set `DOMAIN` to a domain you control, `ACME_EMAIL` to your email, and
   `CF_DNS_API_TOKEN` to a Cloudflare token restricted to DNS edits for that
   domain. The Traefik DNS-01 challenge obtains certificates without opening
   inbound internet ports.
3. Configure DNS-only records (not proxied) for `auth`, `prowlarr`, `sonarr`,
   `radarr`, `bazarr`,
   `qbittorrent`, `requests`, and `media` (or a wildcard) to the Tailscale node
   IP. Create them after the node starts; find its address with
   `docker compose exec tailscale tailscale ip -4`. The Tailscale state volume
   keeps the node identity/address across restarts.
4. Start the tailnet-enabled stack:

   ```sh
   make tailnet-up
   ```

Use `https://auth.<your-domain>`, `https://sonarr.<your-domain>`, and the other
matching app subdomains from devices on your tailnet. Do not configure public
port forwarding. Off-tailnet clients cannot route to the Tailscale IP. Docker
Desktop must provide `/dev/net/tun` to the Tailscale container; if it does not,
use the Mac's Tailscale client and configure the stack on a Linux host for
container-based access.

## Media server choice

**Jellyfin is the recommended starting point**: free, open source, and no
vendor account required. **Plex** offers a polished client ecosystem and
convenient remote-access experience, but depends more on Plex's account and
some features require Plex Pass. Only one media server is started:

```sh
make down
make up MEDIA_SERVER=plex
```

Jellyfin is the default selection for `make down`; pass
`MEDIA_SERVER=plex` when stopping a Plex deployment.

## Commands

| Command | Purpose |
|---|---|
| `make env` | Create `.env` and generate random Authentik/PostgreSQL secrets |
| `make doctor` | Check local deployment prerequisites and Docker daemon availability |
| `make init` | Initialize the local OpenTofu working directory |
| `make apply` | Create the Docker network and persistent volumes |
| `make up` | Apply infrastructure and deploy the local stack |
| `make tailnet-up` | Deploy with the Tailscale profile enabled |
| `make proxmox-init` | Initialize the separate Proxmox OpenTofu root |
| `make proxmox-plan` | Review the Proxmox VM/template changes |
| `make proxmox-up` | Provision the VM, install Docker, and deploy remotely |
| `make proxmox-destroy` | Remove the Proxmox VM and cloud-init template |
| `make test` | Validate OpenTofu, Ansible syntax, and Compose configuration |
| `make backup` | Archive each existing persistent Docker volume to `arr-backups/` |
| `make bootstrap` | Rerun the idempotent cross-service and Authentik bootstrap |
| `make down` | Stop and remove stack containers, preserving volumes |
| `make destroy` | Remove the stack, then destroy its OpenTofu-managed resources |

OpenTofu state is local and git-ignored. `make destroy` removes the persistent
volumes, including app configuration and Authentik's database; back them up
first if needed.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for pull request guidance and validation
steps. Please report security issues privately as described in
[SECURITY.md](SECURITY.md).

## Proxmox deployment

The Proxmox target uses a separate OpenTofu root and state from the local Docker
deployment. It downloads the official Debian 13 cloud image, creates a reusable
cloud-init template, clones a statically addressed VM, installs Docker over
SSH, and deploys the same Compose stack. The Debian image checksum is verified
by OpenTofu.

1. Copy `tofu/proxmox/terraform.tfvars.example` to
   `tofu/proxmox/terraform.tfvars` and set your Proxmox API endpoint and node,
   available image/VM datastores, bridge, unused static IPv4 address/prefix,
   gateway, and SSH public/private key paths. This file is git-ignored.
2. Set `PROXMOX_API_TOKEN` in `.env` to a least-privilege Proxmox API token.
   The token is passed to OpenTofu through the environment and should not be
   written into the tfvars file. The provider also needs SSH-agent access to
   the Proxmox node for image import operations; load the appropriate key with
   `ssh-add`.
3. If media lives on NAS or another attached storage, mount it on the VM host
   path first and set `PROXMOX_MEDIA_ROOT` in `.env` to that mount. By default,
   downloads and media share `/srv/arr-stack/data` on the VM's system disk;
   keeping them on the same filesystem enables hardlinks.
4. Before deployment, set `DOMAIN` in `.env` to a domain that your clients can
   resolve to the VM's static address. Proxmox deployment binds Traefik's HTTP
   and HTTPS ports to that VM address, making them reachable from the LAN; use
   appropriate network/firewall controls. For trusted HTTPS on a real domain,
   configure the DNS provider and API token described above.
5. Run:

   ```sh
   make env
   make proxmox-init
   make proxmox-plan
   make proxmox-up
   ```

`make proxmox-up` prompts before applying infrastructure, then uses Ansible to
install Docker Engine and deploy the stack. Adjust `vm_cpu_cores`,
`vm_memory_mb`, `vm_disk_gb`, VM IDs, cloud-init network values, and storage
IDs in `terraform.tfvars` for your host. Ensure the static address is unused or
reserved outside the DHCP pool. `make proxmox-destroy` also prompts before
removing the VM and template; back up application data first.

The Proxmox VM is an independent deployment target: its Docker volumes and
OpenTofu state are not shared with the local Docker deployment.
