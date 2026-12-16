#!/bin/sh
# lib/pool.sh - Proxmox resource pools (the folders of the "Pool View")
# Sourced by commands - never executed directly.
# Depends: lib/output.sh
#
# Pools live in /etc/pve/user.cfg, one line each:
#   pool:<poolid>:<comment>:<vmid,vmid,...>:<storage,...>
# Reading that file is instant; writes go through pvesh.

PVC_USER_CFG="${PVC_USER_CFG:-/etc/pve/user.cfg}"

# _pvesh_run ARGS... - pvesh, or just print it under --dry-run
_pvesh_run() {
    if [ "${PVC_DRY_RUN:-0}" = "1" ]; then
        info "[dry-run] pvesh $*"
        return 0
    fi
    debug "pvesh $*"
    pvesh "$@" >/dev/null
}

# pool_require_id VALUE - valid pool name, or die
# Letters, digits, "-", "_" and "."; "/" separates nested pools (PVE 8.1+).
pool_require_id() {
    printf '%s' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)*$' \
        || die "Invalid value for 'pool': '$1' (letters, digits, - _ . and / for nested pools)"
}

# pool_exists POOL - the pool is defined on the cluster
pool_exists() {
    [ -f "$PVC_USER_CFG" ] || return 1
    _pe_found=$(grep '^pool:' "$PVC_USER_CFG" | while IFS=: read -r _ _pe_id _; do
        [ "$_pe_id" = "$1" ] && { echo 1; break; }
    done)
    [ "$_pe_found" = "1" ]
}

# pool_of VMID - pool the guest belongs to (empty when none)
pool_of() {
    [ -f "$PVC_USER_CFG" ] || return 0
    grep '^pool:' "$PVC_USER_CFG" | while IFS=: read -r _ _po_id _ _po_vms _; do
        case ",$_po_vms," in
            *",$1,"*) printf '%s' "$_po_id"; break ;;
        esac
    done
}

# pool_assign VMID POOL - put the guest in POOL (created when missing),
# moving it out of the pool it is in now. A guest is in one pool at most.
pool_assign() {
    _pa_id="$1" _pa_pool="$2"
    [ -n "$_pa_pool" ] || return 0
    _pa_cur=$(pool_of "$_pa_id")
    [ "$_pa_cur" = "$_pa_pool" ] && return 0

    if ! pool_exists "$_pa_pool"; then
        info "Creating pool $_pa_pool"
        _pvesh_run create /pools --poolid "$_pa_pool" \
            || die "Could not create pool '$_pa_pool'"
    fi

    if [ -z "$_pa_cur" ]; then
        _pvesh_run set "/pools/$_pa_pool" --vms "$_pa_id" \
            || die "Could not add $_pa_id to pool '$_pa_pool'"
        return 0
    fi

    # allow-move does it in one step (PVE 8.1+); older nodes: leave, then join
    _pvesh_run set "/pools/$_pa_pool" --vms "$_pa_id" --allow-move 1 2>/dev/null && return 0
    _pvesh_run set "/pools/$_pa_cur" --vms "$_pa_id" --delete 1 \
        || die "Could not remove $_pa_id from pool '$_pa_cur'"
    _pvesh_run set "/pools/$_pa_pool" --vms "$_pa_id" \
        || die "Could not add $_pa_id to pool '$_pa_pool'"
}
