#!/bin/sh
# commands/up.sh - Full orchestration: resolve → create LXC → docker → compose up
# Two paths: fast (CT exists, <0.5s) and create (CT new, ~1-2min)

# up_record_hwaddr CTID - write the container's current MAC to lxc.json
# when lxc.json has none or a different one (e.g. "random" was resolved).
up_record_hwaddr() {
    [ "${PVC_DRY_RUN:-0}" = "1" ] && return 0
    [ -f "$PVC_LXC_JSON" ] || return 0
    _urh_cur=$(sed -n 's/^net0: *//p' "/etc/pve/lxc/${1}.conf" 2>/dev/null \
        | tr ',' '\n' | sed -n 's/^hwaddr=//p' | tr '[:lower:]' '[:upper:]')
    [ -n "$_urh_cur" ] || return 0
    _urh_have=$(jq -r '.hwaddr // ""' "$PVC_LXC_JSON" 2>/dev/null | tr '[:lower:]' '[:upper:]')
    [ "$_urh_have" = "$_urh_cur" ] && return 0
    case "$_urh_have" in
        ''|RANDOM|CTID|AUTO) ;;
        *) return 0 ;;  # a literal MAC that differs is apply's job, not up's
    esac
    config_set_hwaddr "$_urh_cur"
    info "Recorded hwaddr $_urh_cur in $PVC_LXC_JSON"
}

cmd_up() {
    . "$PVC_LIB/lib/config.sh"
    . "$PVC_LIB/lib/lxc.sh"
    . "$PVC_LIB/lib/docker.sh"

    config_require_jq

    # ── Try fast path: lxc.json + CT exists → skip engine_resolve ──
    if config_load_lxc_json 2>/dev/null; then
        # Single-pass jq: extract ctid + mount_target in 1 call (~8ms)
        _fast=$(jq -r '[.ctid // "", .mount.target // "/data", .hwaddr // ""] | @tsv' "$PVC_LXC_JSON" 2>/dev/null) || _fast=""
        _ctid=$(printf '%s' "$_fast" | cut -f1)
        _mount_target=$(printf '%s' "$_fast" | cut -f2)
        _fast_hw=$(printf '%s' "$_fast" | cut -f3)

        if [ -n "$_ctid" ] && lxc_exists "$_ctid"; then
            # ── FAST PATH: CT exists, skip all detection/resolution ──
            # lxc.json from before hwaddr existed: record the MAC the CT has
            # now, so a recreated CT comes back with the same one.
            [ -n "$_fast_hw" ] || up_record_hwaddr "$_ctid"
            _was_running=1
            lxc_is_running "$_ctid" || _was_running=0

            # Ensure running (cgroup check ~0ms, pct start only if stopped)
            lxc_ensure_running "$_ctid"

            # If CT was just started, wait for Docker daemon to be ready
            if [ "$_was_running" = "0" ]; then
                docker_wait_ready "$_ctid"
            fi

            # Validate mount source is accessible
            _mount_source=$(jq -r '.mount.source // ""' "$PVC_LXC_JSON" 2>/dev/null)
            [ -z "$_mount_source" ] && _mount_source="$PWD"
            if [ ! -d "$_mount_source" ]; then
                die "Mount source not accessible: $_mount_source"
            fi

            # Compose up directly via lxc-attach (~18ms + docker compose time)
            docker_compose_exec "$_ctid" --project-directory "$_mount_target" up "$@"

            # UniFi client name/icon (only talks to the controller when it changed)
            . "$PVC_LIB/lib/unifi.sh"
            unifi_sync_here "$_ctid"

            _hostname=$(jq -r '.hostname // "unknown"' "$PVC_LXC_JSON" 2>/dev/null)
            msg "CT $_ctid ($_hostname) running - compose up"
            return 0
        fi
    fi

    # ── CREATE PATH: CT does not exist - full engine_resolve ──
    . "$PVC_LIB/lib/detect.sh"
    . "$PVC_LIB/lib/pool.sh"
    . "$PVC_LIB/lib/engine.sh"
    . "$PVC_LIB/lib/tags.sh"
    . "$PVC_LIB/lib/mount.sh"
    . "$PVC_LIB/lib/permissions.sh"

    # Zero-config: auto-generate lxc.json if missing
    if [ ! -f "$PVC_LXC_JSON" ]; then
        # Require docker-compose.yml to exist
        _compose_found=0
        for _cf in docker-compose.yml docker-compose.yaml compose.yml compose.yaml; do
            [ -f "$_cf" ] && _compose_found=1 && break
        done
        [ "$_compose_found" = "1" ] || die "No lxc.json or docker-compose.yml found in $PWD"
        . "$PVC_LIB/lib/resolve.sh"
        resolve_guard_existing
        info "No lxc.json found, generating from defaults..."
    fi

    step "Resolving configuration..."
    _resolved=$(engine_resolve)

    # Extract fields
    _ctid=$(printf '%s' "$_resolved" | jq -r '.ctid')
    _hostname=$(printf '%s' "$_resolved" | jq -r '.hostname')
    _template=$(printf '%s' "$_resolved" | jq -r '.template')
    _storage=$(printf '%s' "$_resolved" | jq -r '.storage')
    _disk=$(printf '%s' "$_resolved" | jq -r '.disk')
    _cores=$(printf '%s' "$_resolved" | jq -r '.cores')
    _memory=$(printf '%s' "$_resolved" | jq -r '.memory')
    _swap=$(printf '%s' "$_resolved" | jq -r '.swap')
    _bridge=$(printf '%s' "$_resolved" | jq -r '.bridge')
    _ipv4=$(printf '%s' "$_resolved" | jq -r '.ipv4')
    _gateway=$(printf '%s' "$_resolved" | jq -r '.gateway')
    _dns=$(printf '%s' "$_resolved" | jq -r '.dns')
    _privileged=$(printf '%s' "$_resolved" | jq -r '.privileged')
    _mount_source=$(printf '%s' "$_resolved" | jq -r '.mount.source')
    _mount_target=$(printf '%s' "$_resolved" | jq -r '.mount.target')
    _tags=$(printf '%s' "$_resolved" | jq -r '.tags | join(";")')
    _vlan=$(printf '%s' "$_resolved" | jq -r '.vlan // empty')
    _hwaddr=$(printf '%s' "$_resolved" | jq -r '.hwaddr // empty')
    _pool=$(printf '%s' "$_resolved" | jq -r '.pool // empty')

    # Build features string
    # BUGFIX: this used to hardcode "nesting=1" and only look at keyctl, so
    # setting {"nesting": false} in lxc.json had no effect. Now the whole
    # features object is honoured and the result is order-normalized so that
    # `apply` does not report a phantom diff on every run.
    _feat_obj=$(printf '%s' "$_resolved" | jq -c '.features // empty')
    if [ -n "$_feat_obj" ]; then
        _features=$(config_features_to_string "$_feat_obj")
    else
        _features="nesting=1"
    fi
    # Docker needs nesting; warn loudly instead of silently producing a broken CT
    case "$_features" in
        *nesting=1*) ;;
        *) warn "features.nesting is disabled - Docker will not run inside this container" ;;
    esac
    [ -n "$_features" ] || _features="nesting=1"

    # If lxc.json didn't exist, generate a complete one (preserving tag templates)
    if [ ! -f "$PVC_LXC_JSON" ]; then
        config_write_lxc_json "$_resolved"
        msg "Generated $PVC_LXC_JSON"
    fi

    # ── Permission pre-checks ──
    perm_pre_checks

    # ── Check if CT already exists (edge case: lxc.json had no ctid, engine resolved one) ──
    if lxc_exists "$_ctid"; then
        info "Container $_ctid already exists"
    else
        # Two containers with one MAC break both: refuse before creating
        config_require_free_hwaddr "$_hwaddr" "$_ctid"

        # ── Create LXC - clone from template CTID or create from tarball ──
        _is_clone=0
        case "$_template" in
            *[!0-9]*) ;;  # Contains non-digit - it's a tarball path
            *)
                # Pure numeric - it's a template CTID for cloning
                if lxc_exists "$_template"; then
                    _is_clone=1
                fi
                ;;
        esac

        if [ "$_is_clone" = "1" ]; then
            # Clone from cached template (fast ~10s)
            lxc_clone "$_template" "$_ctid" "$_storage"

            # Reconfigure cloned CT with our settings
            _net0=$(lxc_build_net0 "$_bridge" "$_ipv4" "$_gateway" "$_vlan" "$_hwaddr")
            step "Configuring cloned container $_ctid..."
            _pct_run set "$_ctid" \
                --hostname "$_hostname" \
                --cores "$_cores" \
                --memory "$_memory" \
                --swap "$_swap" \
                --net0 "$_net0" \
                --tags "$_tags"
            if [ -n "$_dns" ]; then
                _pct_run set "$_ctid" --nameserver "$_dns"
            fi
            # BUGFIX: clones kept the template's rootfs size, ignoring "disk"
            lxc_grow_rootfs "$_ctid" "$_disk"
        else
            # Create from OS template tarball (slow ~3min)
            lxc_create "$_ctid" "$_template" "$_storage" "$_disk" \
                "$_hostname" "$_cores" "$_memory" "$_swap" "$_bridge" \
                "$_ipv4" "$_gateway" "$_dns" "$_privileged" "$_features" "$_tags" "$_vlan" "$_hwaddr"
        fi

        # ── Configure mount ──
        mount_configure "$_ctid" "$_mount_source" "$_mount_target"

        # ── Pool (folder in the Pool View) ──
        pool_assign "$_ctid" "$_pool"

        msg "Container $_ctid ($_hostname) created"
    fi

    # From here on the MAC is part of lxc.json: recreating the CT keeps it
    up_record_hwaddr "$_ctid"

    # ── Start if not running ──
    lxc_ensure_running "$_ctid"

    # ── Docker check + install ──
    docker_ensure "$_ctid"

    # ── Wait for Docker daemon readiness ──
    docker_wait_ready "$_ctid"

    # ── Permission post-validation ──
    perm_post_validate "$_ctid" || true

    # ── Compose up ──
    step "Running docker compose up..."
    docker_compose_exec "$_ctid" --project-directory "$_mount_target" up "$@"

    # ── UniFi client name/icon (optional) ──
    . "$PVC_LIB/lib/unifi.sh"
    unifi_sync_here "$_ctid"

    msg "CT $_ctid ($_hostname) running - compose up"
}
