#!/usr/bin/env bats
# tests/test_network.bats - net0 helpers and VLAN validation

load test_helper

setup() {
    TEST_TMPDIR="$(mktemp -d)"
    . "$PROJECT_ROOT/lib/config.sh"
    . "$PROJECT_ROOT/lib/lxc.sh"
}

# ── lxc_build_net0 ──

@test "lxc_build_net0: static IP with gateway" {
    [ "$(lxc_build_net0 vmbr0 192.168.1.5/24 192.168.1.1)" = "name=eth0,bridge=vmbr0,ip=192.168.1.5/24,gw=192.168.1.1" ]
}

@test "lxc_build_net0: dhcp ignores the gateway" {
    [ "$(lxc_build_net0 vmbr0 dhcp 192.168.1.1)" = "name=eth0,bridge=vmbr0,ip=dhcp" ]
}

@test "lxc_build_net0: VLAN adds tag" {
    [ "$(lxc_build_net0 vmbr0 dhcp "" 20)" = "name=eth0,bridge=vmbr0,ip=dhcp,tag=20" ]
}

@test "lxc_build_net0: VLAN 0 means untagged" {
    [ "$(lxc_build_net0 vmbr0 dhcp "" 0)" = "name=eth0,bridge=vmbr0,ip=dhcp" ]
}

# ── lxc_merge_net0 ──

CUR="name=eth0,bridge=vmbr0,firewall=1,gw=192.168.1.1,hwaddr=BC:24:11:F1:03:1A,ip=192.168.1.15/24,type=veth"

@test "lxc_merge_net0: IP change keeps hwaddr, firewall and type" {
    run lxc_merge_net0 "$CUR" vmbr0 192.168.1.16/24 192.168.1.1 ""
    [ "$output" = "name=eth0,bridge=vmbr0,ip=192.168.1.16/24,gw=192.168.1.1,firewall=1,hwaddr=BC:24:11:F1:03:1A,type=veth" ]
}

@test "lxc_merge_net0: empty VLAN keeps the current tag" {
    run lxc_merge_net0 "name=eth0,bridge=vmbr0,ip=dhcp,tag=30" vmbr0 dhcp "" ""
    [[ "$output" == *"tag=30"* ]]
}

@test "lxc_merge_net0: VLAN 0 removes the tag" {
    run lxc_merge_net0 "name=eth0,bridge=vmbr0,ip=dhcp,tag=30" vmbr0 dhcp "" 0
    [[ "$output" != *"tag="* ]]
}

@test "lxc_merge_net0: VLAN sets or replaces the tag" {
    run lxc_merge_net0 "name=eth0,bridge=vmbr0,ip=dhcp,tag=30" vmbr1 dhcp "" 40
    [ "$output" = "name=eth0,bridge=vmbr1,ip=dhcp,tag=40" ]
}

# ── config_require_vlan ──

@test "config_require_vlan: accepts 1 and 4094" {
    run config_require_vlan 1
    [ "$status" -eq 0 ]
    run config_require_vlan 4094
    [ "$status" -eq 0 ]
}

@test "config_require_vlan: accepts 0 (untagged)" {
    run config_require_vlan 0
    [ "$status" -eq 0 ]
}

@test "config_require_vlan: rejects 4095 and above" {
    run config_require_vlan 4095
    [ "$status" -ne 0 ]
    [[ "$output" == *"1 to 4094"* ]]
}

@test "config_require_vlan: rejects non numbers" {
    run config_require_vlan "vlan20"
    [ "$status" -ne 0 ]
}

# ── hwaddr ──

@test "lxc_build_net0: hwaddr is appended" {
    [ "$(lxc_build_net0 vmbr0 192.168.1.218/24 192.168.1.1 "" BC:24:11:00:02:18)" = "name=eth0,bridge=vmbr0,ip=192.168.1.218/24,gw=192.168.1.1,hwaddr=BC:24:11:00:02:18" ]
}

@test "lxc_merge_net0: hwaddr replaces the current MAC and keeps the rest" {
    run lxc_merge_net0 "$CUR" vmbr0 192.168.1.15/24 192.168.1.1 "" BC:24:11:00:03:15
    [ "$output" = "name=eth0,bridge=vmbr0,ip=192.168.1.15/24,gw=192.168.1.1,hwaddr=BC:24:11:00:03:15,firewall=1,type=veth" ]
}

@test "config_mac_from_ctid: CTID digits after the Proxmox prefix" {
    [ "$(config_mac_from_ctid 218)" = "BC:24:11:00:02:18" ]
    [ "$(config_mac_from_ctid 9000)" = "BC:24:11:00:90:00" ]
    [ "$(config_mac_from_ctid 999999)" = "BC:24:11:99:99:99" ]
    run config_mac_from_ctid 1000000
    [ "$status" -ne 0 ]
}

@test "config_require_mac: normalizes to upper case" {
    [ "$(config_require_mac bc:24:11:00:02:18)" = "BC:24:11:00:02:18" ]
}

@test "config_require_mac: rejects garbage and multicast" {
    run config_require_mac "BC:24:11:00:02"
    [ "$status" -ne 0 ]
    run config_require_mac "01:00:5E:00:00:01"
    [ "$status" -ne 0 ]
}

@test "config_resolve_hwaddr: ctid by default, literal and random from lxc.json" {
    _lxc_json='{}' _global_json=''
    [ "$(config_resolve_hwaddr 218)" = "BC:24:11:00:02:18" ]
    _lxc_json='{"hwaddr":"02:00:00:00:00:01"}'
    [ "$(config_resolve_hwaddr 218)" = "02:00:00:00:00:01" ]
    _lxc_json='{"hwaddr":"random"}'
    [ -z "$(config_resolve_hwaddr 218)" ]
}

@test "config_hwaddr_owner: finds the CT that has the MAC, skips itself" {
    export PVC_LXC_CONF_DIR="$PROJECT_ROOT/tests/fixtures/lxc"
    export PVC_QEMU_CONF_DIR="$TEST_TMPDIR/none"
    [ "$(config_hwaddr_owner bc:24:11:b8:21:c5)" = "ct 218" ]
    run config_hwaddr_owner BC:24:11:B8:21:C5 218
    [ "$status" -ne 0 ]
    run config_hwaddr_owner BC:24:11:00:00:01
    [ "$status" -ne 0 ]
}

@test "config_set_hwaddr: inserts after bridge and keeps the order" {
    cd "$TEST_TMPDIR"
    printf '{"hostname":"x","bridge":"vmbr0","tags":[]}\n' > lxc.json
    config_set_hwaddr BC:24:11:00:02:18
    [ "$(jq -c 'keys_unsorted' lxc.json)" = '["hostname","bridge","hwaddr","tags"]' ]
    config_set_hwaddr BC:24:11:00:02:19
    [ "$(jq -r .hwaddr lxc.json)" = "BC:24:11:00:02:19" ]
}
