MEDIA_SERVER ?= jellyfin
TOFU_DIR := tofu/local-docker
PROXMOX_TOFU_DIR := tofu/proxmox
PYTHON ?= python3

.PHONY: env doctor prepare-data bootstrap init apply deploy up tailnet-up proxmox-init proxmox-plan proxmox-apply proxmox-deploy proxmox-up proxmox-destroy test backup down destroy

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

proxmox-init:
	tofu -chdir=$(PROXMOX_TOFU_DIR) init

proxmox-plan: proxmox-init
	@test -f .env || { echo ".env: missing (run 'make env')"; exit 1; }
	@test -f $(PROXMOX_TOFU_DIR)/terraform.tfvars || { echo "Proxmox settings missing; copy tofu/proxmox/terraform.tfvars.example to tofu/proxmox/terraform.tfvars and edit it"; exit 1; }
	@set -a; . ./.env; set +a; \
	test -n "$$PROXMOX_API_TOKEN" || { echo "PROXMOX_API_TOKEN is required in .env"; exit 1; }; \
	TF_VAR_proxmox_api_token="$$PROXMOX_API_TOKEN" tofu -chdir=$(PROXMOX_TOFU_DIR) plan -var-file=terraform.tfvars

proxmox-apply: proxmox-init
	@test -f .env || { echo ".env: missing (run 'make env')"; exit 1; }
	@test -f $(PROXMOX_TOFU_DIR)/terraform.tfvars || { echo "Proxmox settings missing; copy tofu/proxmox/terraform.tfvars.example to tofu/proxmox/terraform.tfvars and edit it"; exit 1; }
	@set -a; . ./.env; set +a; \
	test -n "$$PROXMOX_API_TOKEN" || { echo "PROXMOX_API_TOKEN is required in .env"; exit 1; }; \
	TF_VAR_proxmox_api_token="$$PROXMOX_API_TOKEN" tofu -chdir=$(PROXMOX_TOFU_DIR) apply -var-file=terraform.tfvars

proxmox-deploy:
	@test -f .env || { echo ".env: missing (run 'make env')"; exit 1; }
	@set -a; . ./.env; set +a; \
	test -n "$$PROXMOX_DATA_ROOT" || { echo "PROXMOX_DATA_ROOT is required in .env"; exit 1; }; \
	test -n "$$PROXMOX_MEDIA_ROOT" || { echo "PROXMOX_MEDIA_ROOT is required in .env"; exit 1; }; \
	vm_ip=$$(tofu -chdir=$(PROXMOX_TOFU_DIR) output -raw vm_ipv4) || exit 1; \
	vm_user=$$(tofu -chdir=$(PROXMOX_TOFU_DIR) output -raw ssh_username) || exit 1; \
	ssh_key=$$(tofu -chdir=$(PROXMOX_TOFU_DIR) output -raw ssh_private_key_path) || exit 1; \
	test -r "$$ssh_key" || { echo "SSH private key is not readable: $$ssh_key"; exit 1; }; \
	MEDIA_SERVER=$(MEDIA_SERVER) ansible-playbook -i "arr_stack," ansible/proxmox.yml \
		-e "ansible_host=$$vm_ip media_server=$(MEDIA_SERVER) ansible_user=$$vm_user ansible_ssh_private_key_file=$$ssh_key arr_stack_data_root=$$PROXMOX_DATA_ROOT arr_stack_media_root=$$PROXMOX_MEDIA_ROOT"

proxmox-up: proxmox-apply
	$(MAKE) proxmox-deploy

proxmox-destroy: proxmox-init
	@test -f .env || { echo ".env: missing (run 'make env')"; exit 1; }
	@test -f $(PROXMOX_TOFU_DIR)/terraform.tfvars || { echo "Proxmox settings missing; copy tofu/proxmox/terraform.tfvars.example to tofu/proxmox/terraform.tfvars and edit it"; exit 1; }
	@set -a; . ./.env; set +a; \
	test -n "$$PROXMOX_API_TOKEN" || { echo "PROXMOX_API_TOKEN is required in .env"; exit 1; }; \
	TF_VAR_proxmox_api_token="$$PROXMOX_API_TOKEN" tofu -chdir=$(PROXMOX_TOFU_DIR) destroy -var-file=terraform.tfvars

test:
	tofu -chdir=$(TOFU_DIR) fmt -check
	tofu -chdir=$(TOFU_DIR) validate
	tofu -chdir=$(PROXMOX_TOFU_DIR) fmt -check
	tofu -chdir=$(PROXMOX_TOFU_DIR) init -backend=false -input=false
	tofu -chdir=$(PROXMOX_TOFU_DIR) validate
	ansible-playbook --syntax-check ansible/site.yml
	ansible-playbook --syntax-check ansible/proxmox.yml -i arr_stack,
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
