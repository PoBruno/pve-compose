#!/bin/sh
# commands/unifi.sh - Name containers as clients in a UniFi controller
# Needs the "unifi" block in the global config (see lib/unifi.sh).

# unifi_ping_all - one ping from every running container to its gateway
# A container whose traffic stays inside the host (reverse proxy, tunnel on
# the same bridge) never shows up on the switch, so the controller drops it
# from the client list. Runs from the host in the container's network
# namespace: no lxc-attach, nothing installed in the container.
unifi_ping_all() {
    command -v nsenter >/dev/null 2>&1 || die "nsenter not found (util-linux)"
    _p_ok=0
    for _conf in /etc/pve/lxc/*.conf; do
        [ -f "$_conf" ] || continue
        _ctid=$(basename "$_conf" .conf)
        _pid=$(lxc-info -n "$_ctid" -p -H 2>/dev/null) || continue
        [ -n "$_pid" ] || continue
        _gw=$(sed '/^\[/,$d' "$_conf" | sed -n 's/^net0: *//p' | tr ',' '\n' | sed -n 's/^gw=//p')
        [ -n "$_gw" ] || _gw=$(nsenter -t "$_pid" -n ip route show default 2>/dev/null | sed -n 's/^default via \([^ ]*\).*/\1/p' | head -1)
        [ -n "$_gw" ] || continue
        if nsenter -t "$_pid" -n ping -c1 -W1 -q "$_gw" >/dev/null 2>&1; then
            _p_ok=$((_p_ok + 1))
        else
            debug "CT $_ctid: no answer from $_gw"
        fi
    done
    debug "unifi ping: $_p_ok containers"
}

cmd_unifi() {
    . "$PVC_LIB/lib/config.sh"
    . "$PVC_LIB/lib/unifi.sh"

    config_require_jq

    _all=0
    for _arg in "$@"; do
        case "$_arg" in
            --all|-a) _all=1 ;;
            sync) ;;
            ping) unifi_ping_all; return $? ;;
            *) die "Unknown option for unifi: $_arg" ;;
        esac
    done

    config_load_global || true
    unifi_enabled || die "No \"unifi\" block in $PVC_GLOBAL_CONFIG (see 'pve-compose help unifi')"

    if [ "$_all" = "0" ]; then
        config_load_lxc_json || die "No lxc.json here. Use 'pve-compose unifi --all' for every container."
        _ctid=$(config_get_ctid)
        [ -n "$_ctid" ] || die "No CTID in lxc.json"
        [ -f "/etc/pve/lxc/${_ctid}.conf" ] || die "Container $_ctid does not exist"
        # explicit run: always talk to the controller
        rm -f "$PVC_STATE_DIR/unifi"
        unifi_sync_here "$_ctid"
        return 0
    fi

    # Every container on this node, pve-compose or not. Templates are skipped.
    _ok=0 _fail=0
    for _conf in /etc/pve/lxc/*.conf; do
        [ -f "$_conf" ] || continue
        _main=$(sed '/^\[/,$d' "$_conf")
        printf '%s\n' "$_main" | grep -q '^template: *1' && continue
        _ctid=$(basename "$_conf" .conf)
        _host=$(printf '%s\n' "$_main" | sed -n 's/^hostname: *//p' | head -1)
        _net=$(printf '%s\n' "$_main" | sed -n 's/^net0: *//p' | head -1)
        _mac=$(printf '%s' "$_net" | tr ',' '\n' | sed -n 's/^hwaddr=//p')
        _ip=$(printf '%s' "$_net" | tr ',' '\n' | sed -n 's/^ip=//p')
        _src=$(printf '%s\n' "$_main" | sed -n 's/^mp[0-9]*: *\([^,]*\),.*/\1/p' | head -1)
        if [ -z "$_mac" ]; then
            info "CT $_ctid ($_host): no MAC on net0, skipped"
            continue
        fi
        if unifi_sync_ct "$_ctid" "${_host:-ct$_ctid}" "$_mac" "$_ip" "$_src"; then
            _ok=$((_ok + 1))
        else
            _fail=$((_fail + 1))
        fi
    done
    unifi_logout
    if [ "$_fail" -gt 0 ]; then
        warn "UniFi: $_ok named, $_fail failed"
        return 1
    fi
    msg "UniFi: $_ok containers named"
}
