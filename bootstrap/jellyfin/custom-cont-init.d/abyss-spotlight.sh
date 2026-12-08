#!/usr/bin/env bash
set -uo pipefail

ABYSS_VERSION="${ABYSS_VERSION:-v1.2.3}"
WEB_DIR="${ABYSS_WEB_DIR:-/usr/share/jellyfin/web}"
CACHE_DIR="${ABYSS_CACHE_DIR:-/config/abyss}/${ABYSS_VERSION}"
UI_DIR="${WEB_DIR}/ui"
INDEX_FILE="${WEB_DIR}/index.html"
LOADER_TAG='<script src="ui/spotlight-loader.js" data-abyss-spotlight></script>'
SPOTLIGHT_FILES=(
    "spotlight.html:scripts/spotlight/spotlight.html"
    "spotlight.css:scripts/spotlight/spotlight.css"
    "spotlight-loader.js:scripts/spotlight/spotlight-loader.js"
)

log() {
    echo "**** [abyss] $* ****"
}

if [[ ! "$ABYSS_VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    log "ERROR: ABYSS_VERSION must be a pinned vMAJOR.MINOR.PATCH tag; Spotlight was not installed"
    exit 0
fi

if [[ ! -d "$WEB_DIR" || ! -f "$INDEX_FILE" ]]; then
    log "ERROR: Jellyfin web files were not found at ${WEB_DIR}; Spotlight was not installed"
    exit 0
fi

if ! mkdir -p "$CACHE_DIR" "$UI_DIR"; then
    log "ERROR: Could not create the Abyss asset or web UI directory"
    exit 0
fi

for entry in "${SPOTLIGHT_FILES[@]}"; do
    filename="${entry%%:*}"
    repo_path="${entry#*:}"
    cached_file="${CACHE_DIR}/${filename}"
    if [[ ! -s "$cached_file" ]]; then
        temp_file="${cached_file}.tmp"
        if command -v curl >/dev/null 2>&1 \
            && curl -fsSL --retry 3 --connect-timeout 10 --max-time 60 \
                "https://raw.githubusercontent.com/AumGupta/abyss-jellyfin/${ABYSS_VERSION}/${repo_path}" \
                -o "$temp_file" \
            && [[ -s "$temp_file" ]]; then
            mv -f "$temp_file" "$cached_file"
        else
            rm -f "$temp_file"
            log "ERROR: Could not download ${filename}; cached assets were not available"
            exit 0
        fi
    fi
    if ! cmp -s "$cached_file" "${UI_DIR}/${filename}"; then
        if ! cp -f "$cached_file" "${UI_DIR}/${filename}"; then
            log "ERROR: Could not install ${filename}"
            exit 0
        fi
        log "Installed ${filename}"
    fi
done

html="$(cat "$INDEX_FILE")"
html="${html//"$LOADER_TAG"/}"
if [[ "$html" != *"</body>"* ]]; then
    log "ERROR: Jellyfin index has no closing body tag; Spotlight files are installed but not enabled"
    exit 0
fi

closing_tag="</body>"
replacement="${LOADER_TAG}</body>"
html=${html//"$closing_tag"/$replacement}
temp_index="${INDEX_FILE}.abyss.tmp"
if cp -p "$INDEX_FILE" "$temp_index" && printf '%s\n' "$html" > "$temp_index" && mv -f "$temp_index" "$INDEX_FILE"; then
    log "Spotlight ${ABYSS_VERSION} is installed"
else
    rm -f "$temp_index"
    log "ERROR: Could not enable the Spotlight loader"
fi
