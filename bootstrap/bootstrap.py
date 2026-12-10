import json
import os
import re
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ElementTree
from pathlib import Path


DOMAIN = os.getenv("DOMAIN", "localhost")
MEDIA_SERVER = os.getenv("MEDIA_SERVER", "jellyfin")
AUTHENTIK_TOKEN = os.getenv("AUTHENTIK_BOOTSTRAP_TOKEN", "")
DISCORD_CLIENT_ID = os.getenv("DISCORD_CLIENT_ID", "")
DISCORD_CLIENT_SECRET = os.getenv("DISCORD_CLIENT_SECRET", "")
QBITTORRENT_USERNAME = os.getenv("QBITTORRENT_USERNAME", "admin")
QBITTORRENT_PASSWORD = os.getenv("QBITTORRENT_PASSWORD", "")
JELLYFIN_ADMIN_USERNAME = os.getenv("JELLYFIN_ADMIN_USERNAME", "")
JELLYFIN_ADMIN_PASSWORD = os.getenv("JELLYFIN_ADMIN_PASSWORD", "")
ABYSS_VERSION = os.getenv("ABYSS_VERSION", "v1.2.3")


def request_json(method, url, payload=None, headers=None, timeout=10):
    body = None
    if payload is not None:
        body = json.dumps(payload).encode()
    req_headers = {"Accept": "application/json"}
    if body is not None:
        req_headers["Content-Type"] = "application/json"
    if headers:
        req_headers.update(headers)
    request = urllib.request.Request(url, data=body, headers=req_headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            raw = response.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode(errors="replace")
        raise RuntimeError(f"{method} {url} -> {exc.code}: {detail}")


def wait_http(url, name, attempts=60):
    for attempt in range(attempts):
        try:
            with urllib.request.urlopen(url, timeout=5) as response:
                if response.status < 500:
                    print(f"{name}: ready")
                    return
        except Exception:
            pass
        if attempt % 10 == 0:
            print(f"{name}: waiting")
        time.sleep(2)
    raise RuntimeError(f"{name} did not become ready")


def read_api_key(config_dir):
    path = Path(config_dir) / "config.xml"
    if not path.exists():
        return None
    root = ElementTree.parse(path).getroot()
    element = root.find("ApiKey")
    return element.text.strip() if element is not None and element.text else None


def get_or_post(base_url, api_prefix, name, list_path, post_path, payload, api_key=None):
    headers = {"X-Api-Key": api_key} if api_key else {}
    try:
        current = request_json("GET", f"{base_url}{list_path}", headers=headers)
    except Exception as exc:
        print(f"{name}: list check skipped: {exc}")
        return
    items = current.get("results", current) if isinstance(current, dict) else current
    if isinstance(items, list) and any(item.get("name") == name for item in items):
        print(f"{name}: already configured")
        return
    try:
        request_json("POST", f"{base_url}{post_path}", payload, headers)
        print(f"{name}: configured")
    except Exception as exc:
        print(f"{name}: configuration skipped: {exc}")


def configure_roots(base_url, api_key):
    headers = {"X-Api-Key": api_key}
    current = request_json("GET", f"{base_url}/api/v3/rootfolder", headers=headers)
    existing = {item["path"] for item in current}
    for path in ("/data/media/tv", "/data/media/movies"):
        if path not in existing:
            try:
                request_json("POST", f"{base_url}/api/v3/rootfolder", {"path": path}, headers)
                print(f"Root folder {path}: configured")
            except Exception as exc:
                print(f"Root folder {path}: skipped: {exc}")


def configure_download_client(base_url, api_key, category):
    headers = {"X-Api-Key": api_key}
    current = request_json("GET", f"{base_url}/api/v3/downloadclient", headers=headers)
    if any(item.get("implementationName") == "qBittorrent" and item.get("name") == "qBittorrent" for item in current):
        print(f"qBittorrent {category}: already configured")
        return
    payload = {
        "enable": True,
        "protocol": "torrent",
        "priority": 1,
        "name": "qBittorrent",
        "implementationName": "qBittorrent",
        "implementation": "QBittorrent",
        "configContract": "QBittorrentSettings",
        "fields": [
            {"name": "host", "value": "gluetun"},
            {"name": "port", "value": 8080},
            {"name": "username", "value": QBITTORRENT_USERNAME},
            {"name": "password", "value": QBITTORRENT_PASSWORD},
            {"name": "category", "value": category},
            {"name": "recentMoviePriority", "value": 0},
            {"name": "olderMoviePriority", "value": 0},
            {"name": "initialState", "value": 0},
            {"name": "sequentialOrder", "value": False},
            {"name": "firstEpisode", "value": False},
        ],
        "tags": [],
    }
    try:
        request_json("POST", f"{base_url}/api/v3/downloadclient", payload, headers)
        print(f"qBittorrent {category}: configured")
    except Exception as exc:
        print(f"qBittorrent {category}: skipped: {exc}")


def authentik_headers():
    return {"Authorization": f"Bearer {AUTHENTIK_TOKEN}"}


def get_uuid(base_url, path, slug):
    data = request_json("GET", f"{base_url}{path}?slug={urllib.parse.quote(slug)}", headers=authentik_headers())
    results = data.get("results", data) if isinstance(data, dict) else data
    if isinstance(results, list) and results:
        return results[0]["pk"]
    raise RuntimeError(f"Authentik flow not found: {slug}")


def wait_for_authentik_flows(base_url, attempts=60):
    flows = {
        "authorization": "default-provider-authorization-implicit-consent",
        "invalidation": "default-invalidation-flow",
        "authentication": "default-authentication-flow",
        "enrollment": "default-source-enrollment",
    }
    for attempt in range(attempts):
        try:
            return {
                name: get_uuid(base_url, "/api/v3/flows/instances/", slug)
                for name, slug in flows.items()
            }
        except RuntimeError as exc:
            if not str(exc).startswith("Authentik flow not found:"):
                raise
            if attempt + 1 == attempts:
                break
            if attempt % 10 == 0:
                print("Authentik: waiting for default flows")
            time.sleep(2)
    raise RuntimeError(f"Authentik default flows did not become available after {attempts * 2} seconds")


def configure_authentik():
    if not AUTHENTIK_TOKEN:
        print("Authentik: bootstrap token not configured; skipping API automation")
        return
    base_url = "http://authentik-server:9000"
    wait_http(f"{base_url}/-/health/live/", "Authentik")
    try:
        flows = wait_for_authentik_flows(base_url)
        authorization_flow = flows["authorization"]
        invalidation_flow = flows["invalidation"]
        authentication_flow = flows["authentication"]
        enrollment_flow = flows["enrollment"]

        providers = request_json("GET", f"{base_url}/api/v3/providers/proxy/", headers=authentik_headers())
        provider_items = providers.get("results", providers)
        provider = next((item for item in provider_items if item.get("name") == "Arr Forward Auth"), None)
        if provider is None:
            provider = request_json(
                "POST",
                f"{base_url}/api/v3/providers/proxy/",
                {
                    "name": "Arr Forward Auth",
                    "authorization_flow": authorization_flow,
                    "invalidation_flow": invalidation_flow,
                    "mode": "forward_domain",
                    "external_host": f"https://auth.{DOMAIN}",
                    "internal_host": "http://authentik-server:9000",
                    "internal_host_ssl_validation": False,
                    "cookie_domain": DOMAIN if DOMAIN != "localhost" else "localhost",
                    "skip_path_regex": "",
                },
                authentik_headers(),
            )
            print("Authentik forward-auth provider: configured")
        else:
            request_json(
                "PATCH",
                f"{base_url}/api/v3/providers/proxy/{provider['pk']}/",
                {
                    "invalidation_flow": invalidation_flow,
                    "external_host": f"https://auth.{DOMAIN}",
                    "internal_host": "http://authentik-server:9000",
                    "internal_host_ssl_validation": False,
                    "cookie_domain": DOMAIN if DOMAIN != "localhost" else "localhost",
                },
                authentik_headers(),
            )
            print("Authentik forward-auth provider: already configured")

        applications = request_json("GET", f"{base_url}/api/v3/core/applications/", headers=authentik_headers())
        application_items = applications.get("results", applications)
        if not any(item.get("slug") == "arr-stack" for item in application_items):
            request_json(
                "POST",
                f"{base_url}/api/v3/core/applications/",
                {
                    "name": "Arr Stack",
                    "slug": "arr-stack",
                    "provider": provider["pk"],
                    "meta_launch_url": "",
                },
                authentik_headers(),
            )
            print("Authentik Arr application: configured")
        else:
            print("Authentik Arr application: already configured")

        per_app_services = (
            ("Prowlarr", "prowlarr", "http://prowlarr:9696"),
            ("Sonarr", "sonarr", "http://sonarr:8989"),
            ("Radarr", "radarr", "http://radarr:7878"),
            ("Bazarr", "bazarr", "http://bazarr:6767"),
            ("qBittorrent", "qbittorrent", "http://gluetun:8080"),
            ("Dispatcharr", "dispatch", "http://dispatcharr-web:9191"),
        )
        providers = request_json("GET", f"{base_url}/api/v3/providers/proxy/", headers=authentik_headers())
        provider_items = providers.get("results", providers)

        for display_name, slug, internal_host in per_app_services:
            provider_name = f"{display_name} Forward Auth"
            provider = next((item for item in provider_items if item.get("name") == provider_name), None)
            if provider is None:
                provider = request_json(
                    "POST",
                    f"{base_url}/api/v3/providers/proxy/",
                    {
                        "name": provider_name,
                        "authorization_flow": authorization_flow,
                        "invalidation_flow": invalidation_flow,
                        "mode": "forward_single",
                        "external_host": f"https://{slug}.{DOMAIN}",
                        "internal_host": internal_host,
                        "internal_host_ssl_validation": False,
                        "cookie_domain": DOMAIN if DOMAIN != "localhost" else "localhost",
                        "skip_path_regex": "",
                    },
                    authentik_headers(),
                )
                provider_items.append(provider)
                print(f"Authentik {display_name} provider: configured")
            else:
                print(f"Authentik {display_name} provider: already configured")

            applications = request_json("GET", f"{base_url}/api/v3/core/applications/", headers=authentik_headers())
            application_items = applications.get("results", applications)
            if not any(item.get("slug") == slug for item in application_items):
                request_json(
                    "POST",
                    f"{base_url}/api/v3/core/applications/",
                    {
                        "name": display_name,
                        "slug": slug,
                        "provider": provider["pk"],
                        "meta_launch_url": f"https://{slug}.{DOMAIN}",
                    },
                    authentik_headers(),
                )
                print(f"Authentik {display_name} application: configured")
            else:
                print(f"Authentik {display_name} application: already configured")

        outposts = request_json("GET", f"{base_url}/api/v3/outposts/instances/", headers=authentik_headers())
        outpost_items = outposts.get("results", outposts)
        embedded = next(
            (
                item
                for item in outpost_items
                if item.get("managed") == "goauthentik.io/outposts/embedded"
                or "Embedded" in item.get("name", "")
            ),
            None,
        )
        if embedded is not None:
            provider_ids = {item["pk"] for item in provider_items if item.get("pk")}
            provider_ids.add(provider["pk"])
            request_json(
                "PATCH",
                f"{base_url}/api/v3/outposts/instances/{embedded['pk']}/",
                {"providers": list(provider_ids)},
                authentik_headers(),
            )
            print("Authentik embedded outpost: per-app providers attached")
        else:
            print("Authentik embedded outpost: not found")

        outposts = request_json("GET", f"{base_url}/api/v3/outposts/instances/", headers=authentik_headers())
        outpost_items = outposts.get("results", outposts)
        embedded = next((item for item in outpost_items if item.get("managed") == "goauthentik.io/outposts/embedded" or "Embedded" in item.get("name", "")), None)
        if embedded is not None:
            providers = set(embedded.get("providers", []))
            if provider["pk"] not in providers:
                providers.add(provider["pk"])
                request_json(
                    "PATCH",
                    f"{base_url}/api/v3/outposts/instances/{embedded['pk']}/",
                    {"providers": list(providers)},
                    authentik_headers(),
                )
                print("Authentik embedded outpost: provider attached")
            else:
                print("Authentik embedded outpost: provider already attached")
        else:
            print("Authentik embedded outpost: not found")

        if DISCORD_CLIENT_ID and DISCORD_CLIENT_SECRET:
            sources = request_json("GET", f"{base_url}/api/v3/sources/all/", headers=authentik_headers())
            source_items = sources.get("results", sources)
            if not any(item.get("slug") == "discord" for item in source_items):
                request_json(
                    "POST",
                    f"{base_url}/api/v3/sources/oauth/",
                    {
                        "name": "Discord",
                        "slug": "discord",
                        "enabled": True,
                        "authentication_flow": authentication_flow,
                        "enrollment_flow": enrollment_flow,
                        "policy_engine_mode": "any",
                        "provider_type": "discord",
                        "consumer_key": DISCORD_CLIENT_ID,
                        "consumer_secret": DISCORD_CLIENT_SECRET,
                        "additional_scopes": "identify email",
                    },
                    authentik_headers(),
                )
                print("Authentik Discord source: configured")
            else:
                print("Authentik Discord source: already configured")
        else:
            print("Authentik Discord source: credentials not configured")
    except Exception as exc:
        print(f"Authentik automation failed: {exc}")
        raise RuntimeError("Authentik automation failed") from exc


def configure_arr():
    wait_http("http://prowlarr:9696/ping", "Prowlarr")
    wait_http("http://sonarr:8989/ping", "Sonarr")
    wait_http("http://radarr:7878/ping", "Radarr")

    sonarr_key = read_api_key("/config/sonarr")
    radarr_key = read_api_key("/config/radarr")
    prowlarr_key = read_api_key("/config/prowlarr")

    if sonarr_key:
        configure_roots("http://sonarr:8989", sonarr_key)
        configure_download_client("http://sonarr:8989", sonarr_key, "tv-sonarr")
    if radarr_key:
        configure_roots("http://radarr:7878", radarr_key)
        configure_download_client("http://radarr:7878", radarr_key, "radarr")

    if prowlarr_key:
        headers = {"X-Api-Key": prowlarr_key}
        try:
            applications = request_json("GET", "http://prowlarr:9696/api/v1/applications", headers=headers)
            for name in ("Sonarr", "Radarr"):
                if not any(item.get("name") == name for item in applications):
                    if not (sonarr_key and radarr_key):
                        continue
                    host = "sonarr" if name == "Sonarr" else "radarr"
                    port = 8989 if name == "Sonarr" else 7878
                    api_key = sonarr_key if name == "Sonarr" else radarr_key
                    payload = {
                        "name": name,
                        "syncLevel": "fullSync",
                        "implementation": name,
                        "implementationName": name,
                        "configContract": f"{name}Settings",
                        "fields": [
                            {"name": "prowlarrUrl", "value": "http://prowlarr:9696"},
                            {"name": "baseUrl", "value": f"http://{host}:{port}"},
                            {"name": "apiKey", "value": api_key},
                        ],
                        "tags": [],
                    }
                    try:
                        request_json("POST", "http://prowlarr:9696/api/v1/applications", payload, headers)
                        print(f"Prowlarr {name} application: configured")
                    except Exception as exc:
                        print(f"Prowlarr {name} application: skipped: {exc}")
                else:
                    print(f"Prowlarr {name} application: already configured")
        except Exception as exc:
            print(f"Prowlarr automation skipped: {exc}")


def configure_dispatcharr():
    wait_http("http://dispatcharr-web:9191/", "Dispatcharr")


def abyss_css(custom_css):
    start = "/* ABYSS THEME START */"
    end = "/* ABYSS THEME END */"
    css = re.sub(re.escape(start) + r".*?" + re.escape(end) + r"(?:\r?\n)?", "", custom_css, flags=re.S)
    legacy_import = (
        rf"^[ \t]*@import\s+url\([\"']?https://cdn\.jsdelivr\.net/gh/"
        rf"AumGupta/abyss-jellyfin@[^/\"')]+/abyss\.css[\"']?\);[ \t]*(?:\r?\n)?"
    )
    css = re.sub(legacy_import, "", css, flags=re.M | re.I)
    css = re.sub(
        r"^[ \t]*/\* Customise Abyss: https://aumgupta\.github\.io/abyss-jellyfin/ \*/[ \t]*(?:\r?\n)?",
        "",
        css,
        flags=re.M,
    )
    block = (
        f"{start}\n"
        f"@import url('https://cdn.jsdelivr.net/gh/AumGupta/abyss-jellyfin@{ABYSS_VERSION}/abyss.css');\n"
        "/* Customise Abyss: https://aumgupta.github.io/abyss-jellyfin/ */\n"
        f"{end}"
    )
    return block + ("\n" + css if css else "")


def abyss_display_preferences(display_preferences):
    updated = dict(display_preferences)
    custom_preferences = dict(updated.get("CustomPrefs") or {})
    custom_preferences["appTheme"] = "dark"
    custom_preferences["dashboardTheme"] = "dark"
    custom_preferences.update(
        {
            "homesection0": "resume",
            "homesection1": "nextup",
            "homesection2": "smalllibrarytiles",
            "homesection3": "latestmedia",
        }
    )
    for index in range(4, 10):
        custom_preferences[f"homesection{index}"] = "none"
    updated["CustomPrefs"] = custom_preferences
    return updated


def jellyfin_headers(token=None):
    auth = 'MediaBrowser Client="Arr Stack Bootstrap", Device="Arr Stack", DeviceId="arr-stack-bootstrap", Version="1.0"'
    if token:
        auth += f', Token="{token}"'
    return {"Authorization": auth}


def configure_jellyfin():
    if MEDIA_SERVER != "jellyfin":
        print("Abyss: Jellyfin is not the selected media server; skipping")
        return
    if not JELLYFIN_ADMIN_USERNAME or not JELLYFIN_ADMIN_PASSWORD:
        print("Abyss: Spotlight runs at Jellyfin startup; CSS and display setup skipped until both JELLYFIN_ADMIN_USERNAME and JELLYFIN_ADMIN_PASSWORD are set. Then run `make bootstrap`.")
        return
    if not re.fullmatch(r"v\d+\.\d+\.\d+", ABYSS_VERSION):
        raise ValueError("ABYSS_VERSION must be a pinned tag in vMAJOR.MINOR.PATCH format")

    base_url = "http://jellyfin:8096"
    wait_http(f"{base_url}/System/Info/Public", "Jellyfin")
    authentication = request_json(
        "POST",
        f"{base_url}/Users/AuthenticateByName",
        {"Username": JELLYFIN_ADMIN_USERNAME, "Pw": JELLYFIN_ADMIN_PASSWORD},
        headers=jellyfin_headers(),
    )
    token = authentication.get("AccessToken")
    user_id = (authentication.get("User") or {}).get("Id")
    if not token or not user_id:
        raise RuntimeError("Jellyfin authentication response did not include an access token and user ID")
    headers = jellyfin_headers(token)

    branding = request_json("GET", f"{base_url}/Branding/Configuration", headers=headers)
    current_css = branding.get("CustomCss") or ""
    updated_css = abyss_css(current_css)
    if updated_css != current_css:
        request_json(
            "POST",
            f"{base_url}/System/Configuration/Branding",
            {**branding, "CustomCss": updated_css},
            headers=headers,
        )
        print(f"Abyss CSS ({ABYSS_VERSION}): configured")
    else:
        print(f"Abyss CSS ({ABYSS_VERSION}): already configured")

    preferences_url = (
        f"{base_url}/DisplayPreferences/usersettings?"
        + urllib.parse.urlencode({"userId": user_id, "client": "emby"})
    )
    display_preferences = request_json("GET", preferences_url, headers=headers)
    updated_preferences = abyss_display_preferences(display_preferences)
    if updated_preferences != display_preferences:
        request_json("POST", preferences_url, updated_preferences, headers=headers)
        print(f"Abyss display preferences for {authentication['User'].get('Name', user_id)}: configured")
    else:
        print(f"Abyss display preferences for {authentication['User'].get('Name', user_id)}: already configured")


def main():
    configure_authentik()
    configure_arr()
    configure_dispatcharr()
    configure_jellyfin()


if __name__ == "__main__":
    main()
