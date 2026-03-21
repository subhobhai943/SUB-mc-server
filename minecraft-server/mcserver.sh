#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER_DIR="$SCRIPT_DIR/server"
PLUGINS_DIR="$SERVER_DIR/plugins"
CONFIG_DIR="$SCRIPT_DIR/config"
TMUX_SESSION="mcserver"
JAVA_BIN="${JAVA_BIN:-java}"
JAVA_MIN_RAM="${JAVA_MIN_RAM:-2G}"
JAVA_MAX_RAM="${JAVA_MAX_RAM:-4G}"
LOG_FILE="$SERVER_DIR/logs/latest.log"
GEYSER_CONFIG_SOURCE="$CONFIG_DIR/geyser.yml"
GEYSER_CONFIG_TARGET="$PLUGINS_DIR/Geyser-Spigot/config.yml"
FLOODGATE_CONFIG_SOURCE="$CONFIG_DIR/floodgate"
FLOODGATE_CONFIG_TARGET="$PLUGINS_DIR/floodgate"

COLOR_BLUE='\033[1;34m'
COLOR_RED='\033[1;31m'
COLOR_GREEN='\033[1;32m'
COLOR_YELLOW='\033[1;33m'
COLOR_RESET='\033[0m'

info() { echo -e "${COLOR_BLUE}[INFO]${COLOR_RESET} $*"; }
success() { echo -e "${COLOR_GREEN}[SUCCESS]${COLOR_RESET} $*"; }
warn() { echo -e "${COLOR_YELLOW}[WARN]${COLOR_RESET} $*"; }
error() { echo -e "${COLOR_RED}[ERROR]${COLOR_RESET} $*" >&2; }

usage() {
    cat <<'HELP'
Usage: ./mcserver.sh <command>

Commands:
  start         Start the Minecraft server in tmux.
  stop          Gracefully stop the Minecraft server.
  restart       Restart the Minecraft server safely.
  status        Show whether the server tmux session is running.
  console       Attach to the server tmux console.
  logs          Follow the latest PaperMC log output.
  sync-config   Copy external config/ files into the live plugin directories.
  help          Show this help menu.
HELP
}

ensure_layout() {
    mkdir -p "$SERVER_DIR/logs" "$PLUGINS_DIR" "$CONFIG_DIR/floodgate"
}

require_server_binary() {
    if [[ ! -f "$SERVER_DIR/paper.jar" ]]; then
        error "Missing $SERVER_DIR/paper.jar. Run ./install.sh first."
        exit 1
    fi
}

server_running() {
    tmux has-session -t "$TMUX_SESSION" 2>/dev/null
}

sync_config() {
    ensure_layout

    if [[ ! -f "$GEYSER_CONFIG_SOURCE" ]]; then
        error "Missing external Geyser config: $GEYSER_CONFIG_SOURCE"
        exit 1
    fi

    if [[ ! -d "$FLOODGATE_CONFIG_SOURCE" ]]; then
        error "Missing external Floodgate config directory: $FLOODGATE_CONFIG_SOURCE"
        exit 1
    fi

    mkdir -p "$(dirname "$GEYSER_CONFIG_TARGET")"
    rm -rf "$FLOODGATE_CONFIG_TARGET"
    mkdir -p "$FLOODGATE_CONFIG_TARGET"
    cp "$GEYSER_CONFIG_SOURCE" "$GEYSER_CONFIG_TARGET"
    cp -a "$FLOODGATE_CONFIG_SOURCE/." "$FLOODGATE_CONFIG_TARGET/"
    success "Synchronized config/ into live plugin directories"
}

start_server() {
    ensure_layout
    require_server_binary

    if server_running; then
        warn "Server is already running in tmux session '$TMUX_SESSION'."
        exit 0
    fi

    if [[ -f "$GEYSER_CONFIG_SOURCE" && -d "$FLOODGATE_CONFIG_SOURCE" ]]; then
        sync_config
    else
        warn "External config mirror is incomplete; starting with live plugin configs."
    fi

    local java_flags
    java_flags="-Xms${JAVA_MIN_RAM} -Xmx${JAVA_MAX_RAM} \
-XX:+UseG1GC -XX:+ParallelRefProcEnabled -XX:MaxGCPauseMillis=200 \
-XX:+UnlockExperimentalVMOptions -XX:+DisableExplicitGC -XX:+AlwaysPreTouch \
-XX:G1NewSizePercent=30 -XX:G1MaxNewSizePercent=40 -XX:G1HeapRegionSize=8M \
-XX:G1ReservePercent=20 -XX:G1HeapWastePercent=5 -XX:G1MixedGCCountTarget=4 \
-XX:InitiatingHeapOccupancyPercent=15 -XX:G1MixedGCLiveThresholdPercent=90 \
-XX:G1RSetUpdatingPauseTimePercent=5 -XX:SurvivorRatio=32 \
-XX:+PerfDisableSharedMem -XX:MaxTenuringThreshold=1 \
-Dusing.aikars.flags=https://mcflags.emc.gs -Daikars.new.flags=true"

    local launch_cmd
    launch_cmd="cd '$SERVER_DIR' && while true; do $JAVA_BIN $java_flags -jar paper.jar --nogui; exit_code=\$?; if [ \$exit_code -eq 0 ]; then break; fi; echo '[WARN] Server exited with code '\$exit_code'. Restarting in 10 seconds...'; sleep 10; done"

    tmux new-session -d -s "$TMUX_SESSION" "$launch_cmd"
    success "Server started in tmux session '$TMUX_SESSION'"
}

stop_server() {
    if ! server_running; then
        warn "Server is not running."
        exit 0
    fi

    info "Sending stop command to tmux session '$TMUX_SESSION'"
    tmux send-keys -t "$TMUX_SESSION" 'stop' C-m

    local waited=0
    while server_running; do
        sleep 2
        waited=$((waited + 2))
        if (( waited >= 120 )); then
            warn "Server is taking longer than expected to stop; forcing tmux session termination."
            tmux kill-session -t "$TMUX_SESSION"
            break
        fi
    done

    success "Server stopped"
}

restart_server() {
    if server_running; then
        stop_server
    fi
    start_server
}

status_server() {
    if server_running; then
        success "Running"
    else
        warn "Stopped"
    fi
}

console_server() {
    if ! server_running; then
        error "Server is not running."
        exit 1
    fi

    info "Attaching to tmux session '$TMUX_SESSION'. Detach with Ctrl+b then d."
    exec tmux attach-session -t "$TMUX_SESSION"
}

logs_server() {
    if [[ ! -f "$LOG_FILE" ]]; then
        error "Log file not found: $LOG_FILE"
        exit 1
    fi

    info "Following $LOG_FILE"
    exec tail -f "$LOG_FILE"
}

if [[ $# -lt 1 ]]; then
    usage
    exit 1
fi

case "$1" in
    start)
        start_server
        ;;
    stop)
        stop_server
        ;;
    restart)
        restart_server
        ;;
    status)
        status_server
        ;;
    console)
        console_server
        ;;
    logs)
        logs_server
        ;;
    sync-config)
        sync_config
        ;;
    help|-h|--help)
        usage
        ;;
    *)
        error "Unknown command: $1"
        usage
        exit 1
        ;;
esac
