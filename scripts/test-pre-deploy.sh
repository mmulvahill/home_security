#!/bin/bash
# Pre-deployment validation. Verifies prerequisites before running the stack.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib.sh"
cd "$PROJECT_DIR"

echo "======================================"
echo "Pre-Deployment Tests"
echo "======================================"
echo ""

# Docker daemon
echo -n "Docker daemon... "
if docker info &>/dev/null; then
    test_pass "Docker is running"
else
    test_fail "Docker is not running"
fi

# Docker Compose
echo -n "Docker Compose v2... "
if docker compose version &>/dev/null; then
    test_pass "available"
else
    test_fail "not available"
fi

# Load .env early (if present) so the checks below know the stack variant
[[ -f .env ]] && load_env

# GPU access
echo -n "GPU access... "
if is_intel; then
    if has_render_node; then
        test_pass "Intel iGPU render node present"
    else
        test_fail "no render node under /dev/dri"
    fi
elif docker run --rm --gpus all nvidia/cuda:12.0.0-base-ubuntu22.04 nvidia-smi &>/dev/null; then
    test_pass "NVIDIA GPU accessible"
else
    test_fail "NVIDIA GPU not accessible"
fi

# Environment
echo -n "Environment... "
if [[ -f .env ]]; then
    load_env
    missing=""
    required="FRIGATE_RTSP_PASSWORD DOORBELL_IP HOST_IP"
    is_intel || required="$required SYNOLOGY_IP SYNOLOGY_NFS_EXPORT"
    for var in $required; do
        val="${!var:-}"
        if [[ -z "$val" || "$val" == *"x.x"* || "$val" == *"password_here"* || "$val" == *"changeme"* ]]; then
            missing="$missing $var"
        fi
    done
    if [[ -z "$missing" ]]; then
        test_pass "All required variables set"
    else
        test_fail "Missing or invalid:$missing"
    fi
else
    test_fail ".env file not found"
fi

# Storage (NFS mount for the NVIDIA stack, a plain directory for Intel)
echo -n "Storage... "
load_env 2>/dev/null || true
mount_path="$(storage_path)"
if is_intel; then
    if [[ -d "$mount_path" ]]; then
        test_pass "storage directory at $mount_path"
    else
        test_warn "$mount_path doesn't exist yet (make setup creates it)"
    fi
elif mountpoint -q "$mount_path" 2>/dev/null; then
    test_pass "NFS mounted at $mount_path"
else
    test_fail "NFS not mounted at $mount_path"
fi

# Storage writable
echo -n "Storage writable... "
if is_intel && [[ ! -d "$mount_path" ]]; then
    test_warn "skipped (directory not created yet)"
elif touch "$mount_path/.test" 2>/dev/null && rm "$mount_path/.test" 2>/dev/null; then
    test_pass "writable (user)"
elif sudo touch "$mount_path/.test" 2>/dev/null && sudo rm "$mount_path/.test" 2>/dev/null; then
    test_warn "writable as root only (OK for Docker)"
else
    test_fail "storage is not writable"
fi

# Frigate config syntax
frigate_config="frigate/config/config.yml"
is_intel && frigate_config="frigate/config/config.intel.yml"
echo -n "Frigate config ($frigate_config)... "
if python3 -c "import yaml; yaml.safe_load(open('$frigate_config'))" 2>/dev/null; then
    test_pass "valid YAML"
else
    test_fail "invalid YAML"
fi

# Docker Compose syntax
echo -n "Docker Compose config... "
if docker compose config &>/dev/null; then
    test_pass "valid"
else
    test_fail "has errors"
fi

# Required tools
echo -n "Required tools... "
if require_commands curl jq nc 2>/dev/null; then
    test_pass "all installed"
else
    test_fail "missing tools (see above)"
fi

test_summary "Results"
