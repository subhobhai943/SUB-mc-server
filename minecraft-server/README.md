# Minecraft Server Stack for Kali/Debian

## Overview

This project provisions a production-ready, headless Minecraft server stack that supports both Java Edition and Bedrock Edition clients from a Kali Linux or Debian-based terminal environment. It uses PaperMC for the core Java server, GeyserMC to bridge Bedrock traffic into the Java server, and Floodgate to allow Bedrock players to join without requiring a Java account.

## Features

- PaperMC-based Java Edition server optimized for low-memory VPS or home-lab hosts.
- GeyserMC bridge for Bedrock player compatibility.
- Floodgate integration for Bedrock authentication and account linking.
- Automated installer for packages, firewall rules, server downloads, and first-run initialization.
- `tmux`-based lifecycle manager for starting, stopping, restarting, and attaching to the server console.
- External configuration mirror in `config/` so plugin settings can be safely edited outside live plugin directories.
- UFW rules for Java (`25565/tcp`) and Bedrock (`19132/udp`) traffic while preserving SSH access.

## Folder Structure

The project uses the following runtime layout:

```text
minecraft-server/
├── install.sh
├── mcserver.sh
├── server/
│   ├── paper.jar
│   ├── plugins/
│   │   ├── Geyser-Spigot.jar
│   │   ├── floodgate.jar
│   ├── server.properties
│   ├── eula.txt
│   ├── logs/
├── config/
│   ├── geyser.yml
│   ├── floodgate/
├── README.md
```

### Directory Responsibilities

- `install.sh`: End-to-end bootstrap script for packages, downloads, firewall, first-run initialization, and config mirroring.
- `mcserver.sh`: Operational command-line manager for day-2 administration.
- `server/`: Live PaperMC runtime directory.
- `server/plugins/`: Plugin JARs and plugin-generated runtime configuration.
- `server/logs/`: PaperMC logs, including `latest.log`.
- `config/geyser.yml`: External editable copy of the generated Geyser configuration.
- `config/floodgate/`: External editable mirror of the generated Floodgate configuration directory.

## Installation

1. Copy the `minecraft-server/` folder to your target host.
2. Change into the project directory:

   ```bash
   cd minecraft-server
   ```

3. Run the installer as root:

   ```bash
   sudo ./install.sh
   ```

The installer performs the following automatically:

- Updates and upgrades the operating system.
- Installs Java 17, `curl`, `wget`, `tmux`, `jq`, and UFW.
- Creates the required `server/`, `plugins/`, `logs/`, and `config/` directories.
- Downloads the latest PaperMC `1.20.x` build and current compatible Geyser/Floodgate Spigot releases.
- Writes `eula.txt` and a secure base `server.properties`.
- Opens the Java and Bedrock ports in UFW while preserving SSH access.
- Starts Paper once to generate plugin configuration.
- Copies generated plugin config into the external `config/` mirror.

## Command Usage

Run all operational commands from inside `minecraft-server/`.

```bash
./mcserver.sh help
./mcserver.sh start
./mcserver.sh stop
./mcserver.sh restart
./mcserver.sh status
./mcserver.sh console
./mcserver.sh logs
./mcserver.sh sync-config
```

### Command Details

- `start`: Launches the server inside a `tmux` session named `mcserver` with a crash-restart loop and Aikar JVM flags.
- `stop`: Sends the `stop` command through `tmux` and waits for a graceful shutdown.
- `restart`: Performs a safe stop followed by a clean start.
- `status`: Reports whether the `mcserver` tmux session is active.
- `console`: Attaches directly to the Minecraft console. Detach with `Ctrl+b`, then `d`.
- `logs`: Follows `server/logs/latest.log` in real time.
- `sync-config`: Pushes the external `config/` mirror back into the live plugin directories before startup or after edits.

## Configuration Workflow

The installer copies generated plugin settings out of the live plugin directories and into the external `config/` directory.

### Recommended Workflow

1. Run `sudo ./install.sh` once.
2. Edit `config/geyser.yml` and files under `config/floodgate/`.
3. Apply those edits back to the live runtime directories:

   ```bash
   ./mcserver.sh sync-config
   ```

4. Restart the server to load the updated configuration:

   ```bash
   ./mcserver.sh restart
   ```

This keeps your editable configuration separate from the plugin runtime tree while still allowing deterministic deployment.

## tmux Guide

The server runs inside a detached `tmux` session named `mcserver`.

### Useful tmux Commands

```bash
tmux ls
tmux attach -t mcserver
tmux kill-session -t mcserver
```

### Detaching Without Stopping the Server

While attached to the console, press:

```text
Ctrl+b, then d
```

That detaches from the session and leaves the Minecraft server running in the background.

## Port Forwarding Guide

To allow remote players to connect from the internet:

1. Forward `25565/TCP` on your router to the host running this server for Java Edition players.
2. Forward `19132/UDP` on your router to the same host for Bedrock players.
3. Ensure your public IP or DNS record points to that host.
4. Confirm the Linux firewall allows those ports.

### Quick Validation

```bash
sudo ufw status
ss -tulpn | grep -E '25565|19132'
```

## Troubleshooting

### Port Issues

- Verify UFW is active and the correct rules are present with `sudo ufw status verbose`.
- Confirm your router forwards both `25565/tcp` and `19132/udp` to the same machine.
- Make sure no other process is binding the same ports.

### Crash Loop

- Inspect current logs:

  ```bash
  ./mcserver.sh logs
  ```

- Check the tmux session directly:

  ```bash
  ./mcserver.sh console
  ```

- If memory pressure is causing restarts, lower world load or adjust `JAVA_MAX_RAM` when launching:

  ```bash
  JAVA_MAX_RAM=3G ./mcserver.sh start
  ```

### Geyser Not Working

- Confirm the Bedrock UDP port `19132` is open on both UFW and your router.
- Re-sync external settings after changing `config/geyser.yml`:

  ```bash
  ./mcserver.sh sync-config
  ./mcserver.sh restart
  ```

- Verify the live Geyser file exists at `server/plugins/Geyser-Spigot/config.yml`.
- Review `server/logs/latest.log` for Geyser or Floodgate startup errors.

## Notes

- Java players connect on the standard Minecraft port `25565`.
- Bedrock players connect on UDP port `19132` through Geyser.
- The project is designed for unattended terminal administration and does not require a graphical desktop.
