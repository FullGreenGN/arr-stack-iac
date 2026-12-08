MEDIA_SERVER ?= jellyfin
TOFU_DIR := tofu/local-docker
PYTHON ?= python3

.PHONY: env doctor prepare-data bootstrap init apply deploy up tailnet-up test backup down destroy

env:
	@test -f .env || cp .env.example .env
	@grep '^[A-Z][A-Z0-9_]*=' .env.example | cut -d= -f1 | while IFS= read -r key; do grep -q "^$$key=" .env || echo "$$(grep "^$$key=" .env.example)" >> .env; done
	@grep -q '^AUTHENTIK_SECRET_KEY=replace-with-a-random-50-character-secret-before-deploy$$' .env && { key=$$(openssl rand -base64 48 | tr -d '=+/\n'); sed -i.bak "s|^AUTHENTIK_SECRET_KEY=.*|AUTHENTIK_SECRET_KEY=$$key|" .env; rm -f .env.bak; } || true
	@grep -q '^AUTHENTIK_POSTGRES_PASSWORD=replace-me$$' .env && { key=$$(openssl rand -base64 32 | tr -d '=+/\n'); sed -i.bak "s|^AUTHENTIK_POSTGRES_PASSWORD=.*|AUTHENTIK_POSTGRES_PASSWORD=$$key|" .env; rm -f .env.bak; } || true
	@grep -q '^AUTHENTIK_BOOTSTRAP_PASSWORD=replace-me$$' .env && { key=$$(openssl rand -base64 32 | tr -d '=+/\n'); sed -i.bak "s|^AUTHENTIK_BOOTSTRAP_PASSWORD=.*|AUTHENTIK_BOOTSTRAP_PASSWORD=$$key|" .env; rm -f .env.bak; } || true
	@grep -q '^AUTHENTIK_BOOTSTRAP_TOKEN=$$' .env && { key=$$(openssl rand -base64 48 | tr -d '=+/\n'); sed -i.bak "s|^AUTHENTIK_BOOTSTRAP_TOKEN=.*|AUTHENTIK_BOOTSTRAP_TOKEN=$$key|" .env; rm -f .env.bak; } || true
	@grep -q '^DISPATCHARR_POSTGRES_PASSWORD=replace-me$$' .env && { key=$$(openssl rand -base64 32 | tr -d '=+/\n'); sed -i.bak "s|^DISPATCHARR_POSTGRES_PASSWORD=.*|DISPATCHARR_POSTGRES_PASSWORD=$$key|" .env; rm -f .env.bak; } || true

doctor:
	@command -v docker >/dev/null || { echo "docker: missing"; exit 1; }
	@docker info >/dev/null 2>&1 || { echo "docker: daemon unavailable"; exit 1; }
	@command -v tofu >/dev/null || { echo "tofu: missing"; exit 1; }
	@command -v ansible-playbook >/dev/null || { echo "ansible: missing"; exit 1; }
	@test -f .env || { echo ".env: missing (run 'make env')"; exit 1; }
	@grep -q '^WIREGUARD_ENDPOINT_IP=replace-me$$' .env && { echo ".env: WireGuard endpoint is not configured"; exit 1; } || true
	@grep -q '^WIREGUARD_PRIVATE_KEY=replace-me$$' .env && { echo ".env: WireGuard private key is not configured"; exit 1; } || true
	@grep -q '^WIREGUARD_PUBLIC_KEY=replace-me$$' .env && { echo ".env: WireGuard public key is not configured"; exit 1; } || true
	@grep -q '^DISPATCHARR_POSTGRES_PASSWORD=replace-me$$' .env && { echo ".env: Dispatcharr PostgreSQL password is not configured"; exit 1; } || true
	@echo "Local deployment prerequisites are available."

prepare-data:
	@set -a; . ./.env; set +a; mkdir -p "$$DATA_ROOT/torrents" "$$MEDIA_ROOT/tv" "$$MEDIA_ROOT/movies"

bootstrap:
	MEDIA_SERVER=$(MEDIA_SERVER) docker compose --env-file .env --profile $(MEDIA_SERVER) run --rm stack-bootstrap

init:
	tofu -chdir=$(TOFU_DIR) init

apply:
	tofu -chdir=$(TOFU_DIR) apply -auto-approve

deploy:
	MEDIA_SERVER=$(MEDIA_SERVER) ansible-playbook ansible/site.yml -e media_server=$(MEDIA_SERVER)

up: prepare-data apply deploy

tailnet-up: apply
	MEDIA_SERVER=$(MEDIA_SERVER) ansible-playbook ansible/site.yml -e '{"media_server":"$(MEDIA_SERVER)","tailscale_enabled":true}'

test:
	tofu -chdir=$(TOFU_DIR) fmt -check
	tofu -chdir=$(TOFU_DIR) validate
	ansible-playbook --syntax-check ansible/site.yml
	docker compose --env-file .env.example --profile jellyfin --profile plex --profile tailnet config --quiet
	$(PYTHON) -m py_compile bootstrap/bootstrap.py
	$(PYTHON) -m unittest discover -s tests
	bash -n bootstrap/jellyfin/custom-cont-init.d/abyss-spotlight.sh

backup:
	@mkdir -p arr-backups
	@stamp=$$(date +%Y%m%d-%H%M%S); \
	for volume in traefik-acme tailscale authentik-postgres authentik-redis authentik-media authentik-templates gluetun qbittorrent prowlarr sonarr radarr bazarr jellyseerr jellyfin plex dispatcharr-data dispatcharr-postgres dispatcharr-redis; do \
		docker volume inspect "arr-config-$$volume" >/dev/null 2>&1 || continue; \
		docker run --rm \
			-v "arr-config-$$volume:/volume:ro" \
			-v "$$(pwd)/arr-backups:/backup" \
			busybox:latest \
			tar -czf "/backup/arr-config-$$volume-$$stamp.tar.gz" -C /volume . || exit 1; \
	done
	@echo "Backup files written to arr-backups/"

down:
	ansible-playbook ansible/site.yml -e media_server=$(MEDIA_SERVER) -e stack_state=absent

destroy: down
	tofu -chdir=$(TOFU_DIR) destroy -auto-approve
