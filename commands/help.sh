#!/bin/sh
# commands/help.sh - Help system with per-command details

# ── Command descriptions ──
_help_description() {
    case "$1" in
        # pve-compose specific
        init)      printf "Create global config with auto-detected defaults" ;;
        plan)      printf "Resolve config and generate lxc.json (dry-run)" ;;
        up)        printf "Create LXC, install Docker, run compose up" ;;
        destroy)   printf "Compose down + stop and destroy LXC container" ;;
        shell)     printf "Open interactive shell in the LXC container" ;;
        status)    printf "Show LXC container and compose status" ;;
        version)   printf "Show pve-compose version" ;;
        help)      printf "Show help for a command" ;;
        template)  printf "Manage LXC templates (create/list/remove)" ;;
        setup)     printf "Configure global pve-compose defaults" ;;
        doctor)    printf "Diagnose project health (10 checks)" ;;
        apply)     printf "Apply lxc.json changes to existing container" ;;
        adopt)     printf "Generate lxc.json from an existing LXC container" ;;
        down)      printf "Compose down, then shut the LXC container down" ;;
        overview)  printf "List Docker containers across all LXCs" ;;
        unifi)     printf "Name containers as clients in a UniFi controller" ;;
        # compose pass-through
        attach)    printf "Attach to a service's running container (compose)" ;;
        build)     printf "Build or rebuild services (compose)" ;;
        commit)    printf "Create a new image from a container's changes (compose)" ;;
        config)    printf "Validate and view the Compose file (compose)" ;;
        cp)        printf "Copy files between service containers and host (compose)" ;;
        create)    printf "Create containers for a service (compose)" ;;
        events)    printf "Receive real-time events from containers (compose)" ;;
        exec)      printf "Execute a command in a running service container (compose)" ;;
        export)    printf "Export a service container's filesystem as tar (compose)" ;;
        images)    printf "List images used by created containers (compose)" ;;
        kill)      printf "Force stop service containers (compose)" ;;
        logs)      printf "View output from containers (compose)" ;;
        ls)        printf "List running compose projects (compose)" ;;
        pause)     printf "Pause services (compose)" ;;
        port)      printf "Print public port for a port binding (compose)" ;;
        ps)        printf "List containers (compose)" ;;
        pull)      printf "Pull service images (compose)" ;;
        push)      printf "Push service images (compose)" ;;
        restart)   printf "Restart service containers (compose)" ;;
        rm)        printf "Remove stopped service containers (compose)" ;;
        run)       printf "Run a one-off command on a service (compose)" ;;
        scale)     printf "Scale services (compose)" ;;
        start)     printf "Start services (compose)" ;;
        stats)     printf "Display live resource usage statistics (compose)" ;;
        stop)      printf "Stop services (compose)" ;;
        top)       printf "Display running processes (compose)" ;;
        unpause)   printf "Unpause services (compose)" ;;
        wait)      printf "Block until containers stop (compose)" ;;
        watch)     printf "Watch build context and rebuild on changes (compose)" ;;
        *)         printf "No description available" ;;
    esac
}

cmd_help() {
    if [ $# -eq 0 ]; then
        # No argument: show main usage (same as --help)
        cat <<'EOF'
Usage: pve-compose [OPTIONS] COMMAND [ARGS...]

Docker Compose orchestration for Proxmox LXC

Options:
  --debug       Enable debug output
  --dry-run     Show what would be done without executing
  --version     Show version
  --help        Show this help

pve-compose Commands:
EOF
        for _c in init setup plan up down destroy adopt shell status doctor apply overview unifi version template help; do
            printf "  %-14s%s\n" "$_c" "$(_help_description "$_c")"
        done

        printf "\nCompose Commands (pass-through to docker compose):\n"
        for _c in attach build commit config cp create events exec export \
                  images kill logs ls pause port ps pull push restart rm run \
                  scale start stats stop top unpause wait watch; do
            printf "  %-14s%s\n" "$_c" "$(_help_description "$_c")"
        done

        printf "\nRun 'pve-compose help COMMAND' for more information on a command.\n"
        return 0
    fi

    # With argument: show per-command help
    _target="$1"

    # Validate command name
    case "$_target" in
        *[!a-z0-9-]*) die "Invalid command: $_target" ;;
    esac

    _cmd_file="$PVC_LIB/commands/${_target}.sh"
    if [ ! -f "$_cmd_file" ]; then
        die "Unknown command: $_target"
    fi

    _desc=$(_help_description "$_target")
    # shellcheck disable=SC2059
    printf "${_C_BOLD}pve-compose %s${_C_RESET} - %s\n\n" "$_target" "$_desc"
    printf "Usage: pve-compose [OPTIONS] %s [ARGS...]\n\n" "$_target"

    # Show category-specific tips
    case "$_target" in
        up)
            cat <<'EOF'
Create an LXC container, install Docker, and run compose up.
If the container already exists, just runs compose up.

Flags are passed directly to docker compose up (e.g., -d for detached).

Example:
  pve-compose up -d
EOF
            ;;
        destroy)
            cat <<'EOF'
Stop compose services, stop the LXC container, and destroy it.
Asks for confirmation unless --force is specified.

Does NOT remove lxc.json or docker-compose.yml.

Options:
  --force, -f   Skip confirmation prompt

Example:
  pve-compose destroy
  pve-compose destroy --force
EOF
            ;;
        plan)
            cat <<'EOF'
Resolve configuration and generate lxc.json.
Shows a summary of the resolved configuration without creating anything.

Example:
  pve-compose plan
EOF
            ;;
        init)
            cat <<'EOF'
Create global config at /etc/pve-compose/pve-compose.json with
auto-detected defaults. Requires root. Idempotent.

Example:
  pve-compose init
EOF
            ;;
        shell)
            cat <<'EOF'
Open an interactive shell inside the LXC container via pct enter.
The container must exist and will be started if stopped.

Example:
  pve-compose shell
EOF
            ;;
        status)
            cat <<'EOF'
Show combined LXC container info and docker compose service status.

Example:
  pve-compose status
EOF
            ;;
        template)
            cat <<'EOF'
Manage pre-built LXC templates with Docker installed.

Sub-commands:
  create    Create a new template
  list      List existing pve-compose templates
  remove    Remove a template

Example:
  pve-compose template create
  pve-compose template list
  pve-compose template remove docker-base
EOF
            ;;
        doctor)
            cat <<'EOF'
Run 10 diagnostic checks on the current project:
lxc.json, container existence, running state, Docker, Compose,
mount accessibility, compose config, nesting, disk space.

Exit 0 if all pass, exit 1 if any fail.

Example:
  pve-compose doctor
EOF
            ;;
        apply)
            cat <<'EOF'
Compare lxc.json with the actual container config and apply changes.

Hot-apply fields (no restart): memory, swap, cores, tags, dns, disk (grow only), mount
Restart-required fields: hostname, features, network (IP/bridge/gateway/vlan)

The network update keeps the MAC address, firewall flag and any other
net0 option. "vlan": 0 removes the tag, no vlan field leaves it alone.
A stopped container stays stopped; a running one is restarted.

Options:
  --yes, -y     Restart without asking (needed when there is no terminal)

Example:
  pve-compose apply
  pve-compose apply --yes
EOF
            ;;
        adopt)
            cat <<'EOF'
Bring an existing LXC container under pve-compose management.
Reads /etc/pve/lxc/<ctid>.conf and writes a matching lxc.json.

Without a CTID, finds the container whose bind mount source is the
current directory, falling back to a container named like the directory.
The real hostname is kept even if it differs from the directory name.

Options:
  CTID          Adopt this container instead of auto-detecting
  --force, -f   Overwrite an existing lxc.json

Example:
  cd /data/app/immich && pve-compose adopt
  cd /data/app/nextcloud && pve-compose adopt 201
  pve-compose --dry-run adopt        # print the lxc.json, write nothing
EOF
            ;;
        unifi)
            cat <<'EOF'
Name containers as clients in a UniFi Network controller: a fixed name
from a template, a note with the CTID and folder, and a device icon.
Needs a "unifi" block in /etc/pve-compose/pve-compose.json. Once it is
there, up and apply keep the client in sync by themselves.

  "unifi": {
    "url": "https://192.168.1.5:8443",
    "username": "pve-compose",
    "password_file": "/etc/pve-compose/unifi.secret",
    "name": "pve.{hostname}-{ctid}",
    "icon": 5144
  }

Containers that only talk to the host (reverse proxy or tunnel on the
same bridge) never reach the switch and drop out of the client list.
'unifi ping' sends one ping from each running container to its gateway;
run it from a timer every couple of minutes.

Options:
  --all, -a     Every container on this node, pve-compose or not
  ping          Ping the gateway from every running container

Example:
  cd /data/app/vikunja && pve-compose unifi
  pve-compose unifi --all
  pve-compose unifi ping
EOF
            ;;
        down)
            cat <<'EOF'
Run docker compose down inside the LXC, then shut the container down.
Flags like -v or --rmi are passed to docker compose. The next
'pve-compose up' starts the container again through the fast path.

Options:
  --keep-running   Only compose down, leave the LXC running

Example:
  pve-compose down
  pve-compose down -v
  pve-compose down --keep-running
EOF
            ;;
        setup)
            cat <<'EOF'
Configure global defaults at /etc/pve-compose/pve-compose.json.
Auto-detects Proxmox environment. Interactive wizard by default.

Options:
  --non-interactive   Use auto-detected defaults
  --force             Overwrite existing config

Example:
  pve-compose setup
  pve-compose setup --non-interactive
EOF
            ;;
        overview)
            cat <<'EOF'
List Docker containers across all running LXCs.
Arguments are passed to docker ps (e.g., -a, --format).

Example:
  pve-compose overview
  pve-compose overview -a
  pve-compose overview --format "table {{.Names}}\t{{.Status}}"
EOF
            ;;
        *)
            # Pass-through commands: suggest forwarding to docker compose help
            printf "This command is forwarded to docker compose inside the LXC container.\n"
            printf "All arguments are passed through to 'docker compose %s'.\n\n" "$_target"
            printf "For docker compose help, run:\n"
            printf "  pve-compose %s --help\n" "$_target"
            ;;
    esac
}
