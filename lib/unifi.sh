#!/bin/sh
# lib/unifi.sh - Name containers in a UniFi Network controller
# Sourced by commands - never executed directly.
# Depends: lib/output.sh, lib/config.sh (config_load_global, _global_json)
#
# Optional. Enabled by a "unifi" block in the global config:
#
#   "unifi": {
#     "url": "https://192.168.1.5:8443",
#     "site": "default",
#     "username": "pve-compose",
#     "password_file": "/etc/pve-compose/unifi.secret",
#     "name": "pve.{hostname}-{ctid}",
#     "icon": 5144,
#     "verify_ssl": false
#   }
#
# Each container becomes a known client (by MAC) with that name, a note and
# a device icon (5144 = Docker). Works for clients the controller has not
# seen yet. Talks to the classic controller API (self-hosted Network app);
# on a UniFi OS console set url to https://<console>/proxy/network.
# A failure here never fails the calling command: it only warns.

_unifi_jar=""
_unifi_url=""
_unifi_site=""
_unifi_curl_k=""

# unifi_enabled - true when the global config has a unifi block with a url
unifi_enabled() {
    [ -n "$_global_json" ] || config_load_global >/dev/null 2>&1 || return 1
    _ue_url=$(printf '%s' "$_global_json" | jq -r '.unifi.url // empty' 2>/dev/null)
    [ -n "$_ue_url" ]
}

# _unifi_cfg KEY DEFAULT - value from the unifi block
_unifi_cfg() {
    _uc_v=$(printf '%s' "$_global_json" | jq -r --arg k "$1" '.unifi[$k] // empty | tostring' 2>/dev/null)
    if [ -n "$_uc_v" ]; then printf '%s' "$_uc_v"; else printf '%s' "${2:-}"; fi
}

# unifi_name HOSTNAME CTID IPV4 - client name from the "name" template
unifi_name() {
    _un_tpl=$(_unifi_cfg name "pve.{hostname}-{ctid}")
    _un_ip="${3%%/*}"
    printf '%s' "$_un_tpl" | sed -e "s|{hostname}|$1|g" -e "s|{ctid}|$2|g" -e "s|{ipv4}|$_un_ip|g"
}

# _unifi_req METHOD PATH [JSON] - authenticated request, prints the body
_unifi_req() {
    if [ -n "${3:-}" ]; then
        printf '%s' "$3" | curl -s $_unifi_curl_k --max-time 10 -b "$_unifi_jar" -X "$1" \
            -H 'Content-Type: application/json' --data-binary @- "$_unifi_url$2"
    else
        curl -s $_unifi_curl_k --max-time 10 -b "$_unifi_jar" -X "$1" "$_unifi_url$2"
    fi
}

# unifi_login - open a session. Returns 1 (with a warning) when it cannot.
unifi_login() {
    [ -n "$_unifi_jar" ] && return 0
    command -v curl >/dev/null 2>&1 || { warn "unifi: curl not found"; return 1; }
    _unifi_url=$(_unifi_cfg url "")
    _unifi_url="${_unifi_url%/}"
    _unifi_site=$(_unifi_cfg site default)
    _ul_user=$(_unifi_cfg username "")
    _ul_pwfile=$(_unifi_cfg password_file "")
    _ul_pass=$(_unifi_cfg password "")
    if [ -n "$_ul_pwfile" ]; then
        [ -r "$_ul_pwfile" ] || { warn "unifi: cannot read $_ul_pwfile"; return 1; }
        _ul_pass=$(head -n1 "$_ul_pwfile")
    fi
    if [ -z "$_ul_user" ] || [ -z "$_ul_pass" ]; then
        warn "unifi: username/password missing in the global config"
        return 1
    fi
    _unifi_curl_k=""
    [ "$(_unifi_cfg verify_ssl false)" = "true" ] || _unifi_curl_k="-k"

    _unifi_jar=$(mktemp) || return 1
    _ul_body=$(jq -n --arg u "$_ul_user" --arg p "$_ul_pass" '{username: $u, password: $p}')
    _ul_rc=$(printf '%s' "$_ul_body" | curl -s $_unifi_curl_k --max-time 10 -c "$_unifi_jar" \
        -H 'Content-Type: application/json' --data-binary @- "$_unifi_url/api/login" \
        | jq -r '.meta.rc // empty' 2>/dev/null)
    if [ "$_ul_rc" != "ok" ]; then
        warn "unifi: login failed at $_unifi_url"
        unifi_logout
        return 1
    fi
    debug "unifi: logged in at $_unifi_url (site $_unifi_site)"
}

# unifi_logout - drop the session
unifi_logout() {
    if [ -n "$_unifi_jar" ]; then
        curl -s $_unifi_curl_k --max-time 5 -b "$_unifi_jar" -X POST "$_unifi_url/api/logout" >/dev/null 2>&1 || true
        rm -f "$_unifi_jar"
    fi
    _unifi_jar=""
}

# unifi_set_client MAC NAME NOTE - create or update the client, set the icon
unifi_set_client() {
    _us_mac=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
    _us_name="$2" _us_note="$3"
    unifi_login || return 1

    _us_id=$(_unifi_req GET "/api/s/$_unifi_site/stat/user/$_us_mac" \
        | jq -r '.data[0]._id // empty' 2>/dev/null)
    if [ -z "$_us_id" ]; then
        _us_body=$(jq -n --arg m "$_us_mac" --arg n "$_us_name" --arg t "$_us_note" \
            '{objects: [{data: {mac: $m, name: $n, note: $t, noted: true}}]}')
        _us_rc=$(_unifi_req POST "/api/s/$_unifi_site/group/user" "$_us_body" | jq -r '.meta.rc // empty' 2>/dev/null)
    else
        _us_body=$(jq -n --arg n "$_us_name" --arg t "$_us_note" '{name: $n, note: $t, noted: true}')
        _us_rc=$(_unifi_req PUT "/api/s/$_unifi_site/rest/user/$_us_id" "$_us_body" | jq -r '.meta.rc // empty' 2>/dev/null)
    fi
    [ "$_us_rc" = "ok" ] || { warn "unifi: could not name $_us_mac"; return 1; }

    _us_icon=$(_unifi_cfg icon "")
    if [ -n "$_us_icon" ] && config_is_uint "$_us_icon"; then
        _us_body=$(jq -n --argjson i "$_us_icon" '{dev_id_override: $i}')
        _unifi_req PUT "/v2/api/site/$_unifi_site/station/$_us_mac/fingerprint_override" "$_us_body" \
            | jq -e '.dev_id_override' >/dev/null 2>&1 \
            || warn "unifi: could not set the icon of $_us_mac"
    fi
    debug "unifi: $_us_mac -> $_us_name"
}

# unifi_forget MAC - remove a client the controller knows (old MAC of a CT)
unifi_forget() {
    _uf_mac=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
    unifi_login || return 1
    _uf_body=$(jq -n --arg m "$_uf_mac" '{cmd: "forget-sta", macs: [$m]}')
    _unifi_req POST "/api/s/$_unifi_site/cmd/stamgr" "$_uf_body" >/dev/null
}

# unifi_sync_ct CTID HOSTNAME MAC IPV4 [DIR] [STATEFILE]
# Names one container. With STATEFILE, skips the controller when the last
# sync wrote the same thing (keeps `up` fast) and records it on success.
unifi_sync_ct() {
    [ -n "$3" ] || return 0
    _usc_name=$(unifi_name "$2" "$1" "$4")
    _usc_note="CT $1${5:+ $5} (pve-compose)"
    _usc_icon=$(_unifi_cfg icon "")
    _usc_state="$3 $_usc_name $_usc_icon"
    if [ -n "${6:-}" ] && [ -f "$6" ] && [ "$(cat "$6" 2>/dev/null)" = "$_usc_state" ]; then
        return 0
    fi
    if [ "${PVC_DRY_RUN:-0}" = "1" ]; then
        info "[dry-run] unifi: $3 -> $_usc_name"
        return 0
    fi
    unifi_set_client "$3" "$_usc_name" "$_usc_note" || return 1
    if [ -n "${6:-}" ]; then
        mkdir -p "$(dirname "$6")" 2>/dev/null && printf '%s\n' "$_usc_state" > "$6"
    fi
    info "UniFi: $3 → $_usc_name"
}

# unifi_sync_here CTID - name the container of this directory (up/apply)
unifi_sync_here() {
    unifi_enabled || return 0
    _ush_conf="/etc/pve/lxc/${1}.conf"
    [ -f "$_ush_conf" ] || return 0
    _ush_net=$(sed -n 's/^net0: *//p' "$_ush_conf" | head -1)
    _ush_mac=$(printf '%s' "$_ush_net" | tr ',' '\n' | sed -n 's/^hwaddr=//p')
    _ush_ip=$(printf '%s' "$_ush_net" | tr ',' '\n' | sed -n 's/^ip=//p')
    _ush_host=$(sed -n 's/^hostname: *//p' "$_ush_conf" | head -1)
    unifi_sync_ct "$1" "$_ush_host" "$_ush_mac" "$_ush_ip" "$(pwd)" "$PVC_STATE_DIR/unifi" || true
    unifi_logout
}
