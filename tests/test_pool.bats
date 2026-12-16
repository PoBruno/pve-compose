#!/usr/bin/env bats
# tests/test_pool.bats - Unit tests for lib/pool.sh

load test_helper

setup() {
    TEST_TMPDIR="$(mktemp -d)"
    . "$PROJECT_ROOT/lib/output.sh"
    . "$PROJECT_ROOT/lib/pool.sh"
    PVC_USER_CFG="$TEST_TMPDIR/user.cfg"
    cat > "$PVC_USER_CFG" <<'CFG'
user:root@pam:1:0:::root@localhost:::

pool:apps:Apps (2xx):153,200,212::
pool:infra::305,400,9000::
pool:games:Jogos:147,1470::
pool:empty::::
CFG
}

teardown() {
    rm -rf "$TEST_TMPDIR"
}

@test "pool_of: finds the pool of a guest" {
    [ "$(pool_of 212)" = "apps" ]
    [ "$(pool_of 400)" = "infra" ]
    [ "$(pool_of 9000)" = "infra" ]
}

@test "pool_of: matches whole IDs only" {
    [ "$(pool_of 20)" = "" ]
    [ "$(pool_of 147)" = "games" ]
    [ "$(pool_of 1470)" = "games" ]
    [ "$(pool_of 14)" = "" ]
}

@test "pool_of: empty when the guest is in no pool" {
    [ "$(pool_of 999)" = "" ]
}

@test "pool_of: empty when user.cfg is missing" {
    PVC_USER_CFG="$TEST_TMPDIR/nope.cfg"
    [ "$(pool_of 212)" = "" ]
}

@test "pool_exists: true for defined pools, including empty ones" {
    pool_exists apps
    pool_exists empty
}

@test "pool_exists: no partial or regex matches" {
    run pool_exists app
    [ "$status" -ne 0 ]
    run pool_exists 'a.ps'
    [ "$status" -ne 0 ]
}

@test "pool_require_id: accepts plain and nested names" {
    pool_require_id apps
    pool_require_id game-servers
    pool_require_id prod_1.x
    pool_require_id apps/media
}

@test "pool_require_id: rejects invalid names" {
    run pool_require_id "my pool"
    [ "$status" -ne 0 ]
    run pool_require_id "-apps"
    [ "$status" -ne 0 ]
    run pool_require_id "apps/"
    [ "$status" -ne 0 ]
    run pool_require_id "a:b"
    [ "$status" -ne 0 ]
}

@test "pool_assign: no-op when already in the pool" {
    PVC_DRY_RUN=1
    run pool_assign 212 apps
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "pool_assign: joins an existing pool" {
    PVC_DRY_RUN=1
    run pool_assign 999 apps
    [ "$status" -eq 0 ]
    [[ "$output" == *"pvesh set /pools/apps --vms 999"* ]]
    [[ "$output" != *"allow-move"* ]]
    [[ "$output" != *"create"* ]]
}

@test "pool_assign: moves between pools" {
    PVC_DRY_RUN=1
    run pool_assign 212 infra
    [ "$status" -eq 0 ]
    [[ "$output" == *"pvesh set /pools/infra --vms 212 --allow-move 1"* ]]
}

@test "pool_assign: creates a missing pool first" {
    PVC_DRY_RUN=1
    run pool_assign 999 lab
    [ "$status" -eq 0 ]
    [[ "$output" == *"pvesh create /pools --poolid lab"* ]]
    [[ "$output" == *"pvesh set /pools/lab --vms 999"* ]]
}

@test "pool_assign: nothing to do without a pool" {
    run pool_assign 212 ""
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}
