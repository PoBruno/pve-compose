# Commands Reference

Complete reference for every pve-compose command.

## Global Options

```
--debug       Enable debug output (shows internal commands)
--dry-run     Show what would be done without executing
--version     Show version and exit
--help        Show help and exit
```

## Setup Commands

### `pve-compose setup`

Configure global defaults at `/etc/pve-compose/pve-compose.json`. Auto-detects storage, network, DNS, and bridge from your Proxmox host.

```bash
pve-compose setup                     # interactive wizard (whiptail TUI)
pve-compose setup --non-interactive   # auto-detect everything
pve-compose setup --force             # overwrite existing config
```

### `pve-compose init`

Create global config with auto-detected defaults. Alias for initial setup.

```bash
pve-compose init
```

### `pve-compose template create`

Create an LXC template with Docker pre-installed. Subsequent `up` commands clone from this template (~10s) instead of installing Docker from scratch (~2-3 min).

```bash
pve-compose template create                                          # interactive wizard
pve-compose template create --from debian-12-standard_12.0-1_amd64.tar.zst   # specific OS
pve-compose template create --ctid 9001 --name my-docker-base        # custom CTID and name
pve-compose template create --non-interactive                        # auto defaults
```

### `pve-compose template list`

List available pve-compose templates.

```bash
pve-compose template list
```

### `pve-compose template remove`

Remove an existing template.

```bash
pve-compose template remove
```

## Lifecycle Commands

### `pve-compose plan`

Resolve configuration and generate `lxc.json`. Dry-run - shows what `up` would use without creating anything.

```bash
cd /data/app/myservice
pve-compose plan
# -> generates lxc.json with all fields resolved
```

### `pve-compose up`

Create LXC container, install Docker, configure mounts, and run `docker compose up`. If the container already exists, goes through the fast path (< 0.5s).

```bash
pve-compose up -d          # detached (recommended)
pve-compose up             # foreground (shows compose output)
pve-compose up --build     # rebuild images before starting
```

All flags after `up` are forwarded to `docker compose up`.

**Fast path**: When the container already exists and is running, `up` skips all resolution and just runs `docker compose up` directly via `lxc-attach`. Budget: ~230ms.

**Zero-config**: If no `lxc.json` exists, `up` auto-generates one from detected defaults and saves it.

### `pve-compose down`

Run `docker compose down` inside the LXC, then shut the container down. One LXC is one stack, so with the stack down the container would only hold RAM. The next `up` starts it again through the fast path.

```bash
pve-compose down                  # compose down + graceful shutdown (pct shutdown, forced after 60s)
pve-compose down -v               # flags go to docker compose first
pve-compose down --keep-running   # only compose down, leave the LXC on (debugging)
```

If the container is already stopped, `down` does nothing.

### `pve-compose adopt`

Bring an existing LXC container under pve-compose management. Reads `/etc/pve/lxc/<ctid>.conf` and writes a matching `lxc.json`, after which every command works on it.

```bash
cd /data/app/immich
pve-compose adopt                  # detect the container by its bind mount
pve-compose adopt 201              # or name it
pve-compose adopt 201 --force      # overwrite an existing lxc.json
pve-compose --dry-run adopt        # print the lxc.json, write nothing
```

Detection:

1. The container whose `mpN` source is the current directory (trailing slashes ignored, any mount slot).
2. Otherwise a container whose hostname equals the directory name.
3. Several matches: stops and asks for the CTID.

What gets written:

- The real `hostname`, even when it differs from the directory name. `lxc.json` wins over `basename $PWD` from now on.
- `storage`/`disk` from `rootfs`, `ipv4`/`gateway`/`bridge`/`vlan` from `net0`, `dns` from `nameserver`, `features`, and `privileged` (inverted from `unprivileged`).
- `mount` is the mount that points at the directory, kept exactly as written in the conf, so `apply` sees no change.
- Tags are kept; the container IP becomes the `{ipv4}` template again.
- `template` comes from the global config: the original one is not recorded by Proxmox.

Extra mounts (`mp1`, `mp2`, ...) and raw `lxc.*` lines are left untouched. Right after adopting, `pve-compose apply` reports no changes.

`plan` and `up` refuse to generate a new `lxc.json` in a directory that an existing container already mounts, and point to `adopt` instead. That avoids creating a second container on top of the same data.

### `pve-compose destroy`

Stop compose services, stop the LXC container, and destroy it. Asks for confirmation.

```bash
pve-compose destroy
pve-compose destroy --force   # skip confirmation
```

Does **not** remove `lxc.json` or `docker-compose.yml`.

## Operations Commands

### `pve-compose status`

Show combined LXC container info and Docker Compose service status.

```bash
pve-compose status
```

Output:

```
Container
  CTID:      100
  Hostname:  speedtest
  Status:    running
  IP:        192.168.1.54

Compose
NAME        IMAGE                         STATUS         PORTS
speedtest   linuxserver/speedtest-tracker  Up 2 hours     8080->80/tcp
```

### `pve-compose doctor`

Run 10 diagnostic checks on the current project:

```bash
pve-compose doctor
```

Checks:

1. `lxc.json` exists and is valid JSON
2. CTID defined and container exists
3. Container is running
4. Docker installed (shows version)
5. Docker Compose available (V1 or V2)
6. Bind mount accessible (read/write test)
7. `docker-compose.yml` found in mount point
8. Compose config valid (`docker compose config --quiet`)
9. Nesting enabled
10. Disk usage (green < 90%, yellow 90-95%, red > 95%)

Exit code 0 if all pass, 1 if any fail.

### `pve-compose apply`

Compare `lxc.json` with the actual container config and apply differences.

```bash
# Edit lxc.json first
nano lxc.json

# Apply changes
pve-compose apply
```

**Hot-apply** (no restart needed): `memory`, `swap`, `cores`, `tags`, `dns`, `disk` (grow only), `mount`

**Restart required**: `hostname`, `features`, `net0` (IP, bridge, gateway, VLAN)

Network changes update `net0` in place: the MAC address, `firewall=1` and any other option are kept. A missing `vlan` field leaves the current tag alone, `"vlan": 0` removes it.

If restart-required changes are detected on a running container, `apply` asks before restarting. Use `--yes` when there is no terminal. A stopped container is updated and stays stopped.

```bash
pve-compose apply --yes
```

### `pve-compose shell`

Open an interactive shell inside the LXC container.

```bash
pve-compose shell
```

### `pve-compose overview`

List Docker containers across all running LXCs on the host.

```bash
pve-compose overview         # default: running containers only
pve-compose overview -a      # include stopped containers
```

### `pve-compose unifi`

Names containers as clients in a UniFi Network controller (name, note with CTID and folder,
device icon). Needs the `unifi` block in the global config, see
[configuration](configuration.md#pve-composejson---global-config).

```bash
pve-compose unifi            # the container of this directory
pve-compose unifi --all      # every container on the node
pve-compose unifi ping       # one ping to the gateway from every running container
```

A container whose traffic stays inside the host (reverse proxy or tunnel on the same bridge)
never reaches the switch, so the controller drops it from the client list after a while.
`unifi ping` runs in each container's network namespace from the host, no `lxc-attach`. The
package ships a timer for it, off by default:

```bash
systemctl enable --now pve-compose-unifi-ping.timer   # every 2 minutes
```

### `pve-compose version`

```bash
pve-compose version
pve-compose --version
```

## Docker Compose Pass-through Commands

These commands are forwarded directly to `docker compose` inside the LXC container. All flags and arguments are passed through as-is.

| Command | Description |
|---|---|
| `attach` | Attach to a running service container |
| `build` | Build or rebuild services |
| `commit` | Create image from container changes |
| `config` | Validate and view the compose file |
| `cp` | Copy files between container and host |
| `create` | Create containers without starting |
| `events` | Receive real-time container events |
| `exec` | Execute a command in a running container |
| `export` | Export container filesystem as tar |
| `images` | List images used by services |
| `kill` | Force stop service containers |
| `logs` | View output from containers |
| `ls` | List running compose projects |
| `pause` | Pause services |
| `port` | Print public port for a port binding |
| `ps` | List containers |
| `pull` | Pull service images |
| `push` | Push service images |
| `restart` | Restart service containers |
| `rm` | Remove stopped service containers |
| `run` | Run a one-off command on a service |
| `scale` | Scale services |
| `start` | Start services |
| `stats` | Display live resource usage |
| `stop` | Stop services |
| `top` | Display running processes |
| `unpause` | Unpause services |
| `wait` | Block until containers stop |
| `watch` | Watch build context for changes |

### Examples

```bash
pve-compose logs -f                    # follow all logs
pve-compose logs -f --tail 100 app     # follow app service, last 100 lines
pve-compose exec -it app bash          # shell into app service
pve-compose ps -a                      # list all containers (including stopped)
pve-compose pull                       # pull latest images
pve-compose restart                    # restart all services
pve-compose images                     # list images
pve-compose top                        # show processes
pve-compose stats                      # live CPU/memory usage
```
