#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER_DIR="$SCRIPT_DIR/server"
PLUGINS_DIR="$SERVER_DIR/plugins"
LOGS_DIR="$SERVER_DIR/logs"
CONFIG_DIR="$SCRIPT_DIR/config"
FLOODGATE_CONFIG_DIR="$CONFIG_DIR/floodgate"
TMUX_SESSION="mcserver"
PAPER_MAJOR_VERSION="1.20"
PAPER_VERSION_FALLBACK="1.20.6"
GEYSER_PROJECT="geyser"
GEYSER_VERSION_GROUP="2.4.2"
GEYSER_ARTIFACT="spigot"
FLOODGATE_PROJECT="floodgate"
FLOODGATE_VERSION_GROUP="2.2.4"
FLOODGATE_ARTIFACT="spigot"

COLOR_BLUE='\033[1;34m'
COLOR_RED='\033[1;31m'
COLOR_GREEN='\033[1;32m'
COLOR_YELLOW='\033[1;33m'
COLOR_RESET='\033[0m'

info() { echo -e "${COLOR_BLUE}[INFO]${COLOR_RESET} $*"; }
success() { echo -e "${COLOR_GREEN}[SUCCESS]${COLOR_RESET} $*"; }
warn() { echo -e "${COLOR_YELLOW}[WARN]${COLOR_RESET} $*"; }
error() { echo -e "${COLOR_RED}[ERROR]${COLOR_RESET} $*" >&2; }

cleanup_tmux() {
    if tmux has-session -t "$TMUX_SESSION" 2>/dev/null; then
        warn "Cleaning up temporary tmux session: $TMUX_SESSION"
        tmux kill-session -t "$TMUX_SESSION" || true
    fi
}

trap 'error "Installation failed on line $LINENO."; cleanup_tmux' ERR

require_root() {
    if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
        error "install.sh must be run as root. Try: sudo ./install.sh"
        exit 1
    fi
}

install_packages() {
    info "Updating operating system packages"
    export DEBIAN_FRONTEND=noninteractive
    apt update
    apt upgrade -y

    info "Installing required packages"
    apt install -y openjdk-17-jre-headless wget curl tmux jq ufw
}

create_directories() {
    info "Creating project directories"
    mkdir -p "$PLUGINS_DIR" "$LOGS_DIR" "$FLOODGATE_CONFIG_DIR"
}

download_paper() {
    info "Discovering latest PaperMC ${PAPER_MAJOR_VERSION}.x build"

    local versions_json latest_version builds_json latest_build download_url
    versions_json="$(curl -fsSL https://api.papermc.io/v2/projects/paper)"
    latest_version="$(jq -r --arg prefix "${PAPER_MAJOR_VERSION}." '.versions | map(select(startswith($prefix))) | sort_by(split(".") | map(tonumber)) | last // empty' <<<"$versions_json")"

    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        warn "Could not discover latest ${PAPER_MAJOR_VERSION}.x version automatically; using fallback ${PAPER_VERSION_FALLBACK}"
        latest_version="$PAPER_VERSION_FALLBACK"
    fi

    builds_json="$(curl -fsSL "https://api.papermc.io/v2/projects/paper/versions/${latest_version}")"
    latest_build="$(jq -r '.builds[-1] // empty' <<<"$builds_json")"

    if [[ -z "$latest_build" || "$latest_build" == "null" ]]; then
        error "Unable to determine latest Paper build for version ${latest_version}."
        exit 1
    fi

    download_url="https://api.papermc.io/v2/projects/paper/versions/${latest_version}/builds/${latest_build}/downloads/paper-${latest_version}-${latest_build}.jar"
    info "Downloading PaperMC ${latest_version} build ${latest_build}"
    curl -fL "$download_url" -o "$SERVER_DIR/paper.jar"
    success "PaperMC saved to $SERVER_DIR/paper.jar"
}

download_hangardoor_release() {
    local project="$1"
    local version_group="$2"
    local artifact="$3"
    local destination="$4"

    info "Resolving latest ${project} ${artifact} release from Hangar"

    local versions_json latest_release download_url
    versions_json="$(curl -fsSL "https://hangar.papermc.io/api/v1/projects/${project}/versions")"
    latest_release="$(jq -r --arg group "$version_group" '.result | map(select(.name | startswith($group))) | sort_by(.createdAt) | last | .name // empty' <<<"$versions_json")"

    if [[ -z "$latest_release" || "$latest_release" == "null" ]]; then
        error "Unable to determine a compatible ${project} release for version group ${version_group}."
        exit 1
    fi

    download_url="https://hangar.papermc.io/api/v1/projects/${project}/versions/${latest_release}/PAPER/download?channel=${artifact}"
    info "Downloading ${project} release ${latest_release}"
    curl -fL "$download_url" -o "$destination"
    success "Saved $(basename "$destination")"
}

write_server_files() {
    info "Writing EULA and base server.properties"
    printf 'eula=true\n' > "$SERVER_DIR/eula.txt"
    cat > "$SERVER_DIR/server.properties" <<'PROPS'
enforce-secure-profile=false
online-mode=true
server-port=25565
motd=PaperMC + Geyser + Floodgate Server
PROPS
}

configure_firewall() {
    info "Configuring UFW"
    ufw allow OpenSSH >/dev/null 2>&1 || true
    ufw allow 22/tcp >/dev/null 2>&1 || true
    ufw allow 25565/tcp
    ufw allow 19132/udp
    ufw --force enable
    success "Firewall rules applied for SSH, Java, and Bedrock ports"
}

initialize_server() {
    info "Performing first-run initialization inside tmux"
    tmux new-session -d -s "$TMUX_SESSION" "cd '$SERVER_DIR' && $SHELL -lc 'java -Xms1G -Xmx2G -jar paper.jar --nogui'"

    local started=0
    for _ in $(seq 1 120); do
        if [[ -f "$LOGS_DIR/latest.log" ]] && grep -qE 'Done \([0-9.]+s\)!|Timings Reset' "$LOGS_DIR/latest.log"; then
            started=1
            break
        fi
        sleep 2
    done

    if (( started == 0 )); then
        error "Initial PaperMC run timed out before startup completed. Review $LOGS_DIR/latest.log"
        return 1
    fi

    tmux send-keys -t "$TMUX_SESSION" 'stop' C-m

    local stopped=0
    for _ in $(seq 1 90); do
        if ! tmux has-session -t "$TMUX_SESSION" 2>/dev/null; then
            stopped=1
            break
        fi
        sleep 2
    done

    if (( stopped == 0 )); then
        error "PaperMC did not stop cleanly after first-run initialization."
        return 1
    fi

    success "First-run initialization finished"
}

sync_configs() {
    info "Synchronizing generated plugin configuration into config/"

    local geyser_source="$PLUGINS_DIR/Geyser-Spigot/config.yml"
    local floodgate_source="$PLUGINS_DIR/floodgate"

    if [[ ! -f "$geyser_source" ]]; then
        error "Expected Geyser config was not generated at $geyser_source"
        exit 1
    fi

    if [[ ! -d "$floodgate_source" ]]; then
        error "Expected Floodgate config directory was not generated at $floodgate_source"
        exit 1
    fi

    cp "$geyser_source" "$CONFIG_DIR/geyser.yml"
    rm -rf "$FLOODGATE_CONFIG_DIR"
    mkdir -p "$FLOODGATE_CONFIG_DIR"
    cp -a "$floodgate_source"/. "$FLOODGATE_CONFIG_DIR/"
    success "External configuration mirror updated in $CONFIG_DIR"
}

finalize_permissions() {
    chmod +x "$SCRIPT_DIR/mcserver.sh"
}

main() {
    require_root
    install_packages
    create_directories
    download_paper
    download_hangardoor_release "$GEYSER_PROJECT" "$GEYSER_VERSION_GROUP" "$GEYSER_ARTIFACT" "$PLUGINS_DIR/Geyser-Spigot.jar"
    download_hangardoor_release "$FLOODGATE_PROJECT" "$FLOODGATE_VERSION_GROUP" "$FLOODGATE_ARTIFACT" "$PLUGINS_DIR/floodgate.jar"
    write_server_files
    configure_firewall
    finalize_permissions
    initialize_server
    sync_configs
    cleanup_tmux
    success "Minecraft server installation completed successfully"
    info "Use ./mcserver.sh start to launch the production server"
}

main "$@"
