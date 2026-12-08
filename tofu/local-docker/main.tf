terraform {
  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
  }
}

provider "docker" {
  host = "unix:///var/run/docker.sock"
}

resource "docker_network" "arr_stack" {
  name   = "arr-stack"
  driver = "bridge"
}

resource "docker_volume" "config" {
  for_each = toset([
    "traefik-acme",
    "tailscale",
    "authentik-postgres",
    "authentik-redis",
    "authentik-media",
    "authentik-templates",
    "gluetun",
    "qbittorrent",
    "prowlarr",
    "sonarr",
    "radarr",
    "bazarr",
    "jellyseerr",
    "jellyfin",
    "plex",
    "dispatcharr-data",
    "dispatcharr-postgres",
    "dispatcharr-redis",
  ])

  name = "arr-config-${each.key}"
}

output "network_name" {
  value = docker_network.arr_stack.name
}

output "config_volumes" {
  value = { for app, volume in docker_volume.config : app => volume.name }
}
