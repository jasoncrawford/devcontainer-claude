#!/bin/bash
# Static analysis tests — safe to run in CI (no Docker required).
# Checks: shellcheck, hadolint, JSON validation.
set -euo pipefail

PASS=0
FAIL=0

pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

run() {
    local label="$1"; shift
    if "$@" 2>&1; then
        pass "$label"
    else
        fail "$label"
    fi
}

# ── Tool checks ──────────────────────────────────────────────────────────────

require() {
    if ! command -v "$1" &>/dev/null; then
        echo "ERROR: '$1' not found. Install it and re-run."
        exit 1
    fi
}

require shellcheck
require hadolint
require jq

# ── Tests ────────────────────────────────────────────────────────────────────

echo ""
echo "=== JSON validation ==="
run "template/devcontainer.json is valid JSON" \
    jq empty template/.devcontainer/devcontainer.json

echo ""
echo "=== Script consistency ==="
# Verify scripts referenced by devcontainer.json exist in the template.
for script in post-create.sh post-start.sh claude-sdk-fix-libc.sh; do
    run "$script exists in template" \
        test -f "template/.devcontainer/$script"
done

echo ""
echo "=== Dockerfile linting (hadolint) ==="
run "template/Dockerfile" \
    hadolint template/.devcontainer/Dockerfile

echo ""
echo "=== Feature validation ==="
run "src/setup/devcontainer-feature.json is valid JSON" \
    jq empty src/setup/devcontainer-feature.json
run "src/setup/install.sh passes shellcheck" \
    shellcheck src/setup/install.sh

# Feature containerEnv values are injected as ENV instructions in Dockerfile.extended
# at Docker build time. ${localEnv:...} substitutions are NOT resolved at that phase —
# they're only resolved for devcontainer.json-level containerEnv at container creation.
# Using ${localEnv:...} in a feature's containerEnv causes a Docker BuildKit error.
localenv_hits=$(jq -r '.containerEnv | to_entries[].value' src/setup/devcontainer-feature.json \
    | grep -c "\${localEnv:" || true)
if [[ "$localenv_hits" -gt 0 ]]; then
    fail "feature containerEnv has ${localenv_hits} \${localEnv:...} value(s) — not resolved at Docker build time"
else
    pass "feature containerEnv has no \${localEnv:...} values"
fi

# node_modules volume mount shadows the host's node_modules (darwin binaries) with a
# linux-native volume, preventing platform mismatch errors inside the container.
if jq -e '.mounts[] | select(.target == "/workspace/node_modules" and .type == "volume")' \
    src/setup/devcontainer-feature.json &>/dev/null; then
    pass "feature has node_modules volume mount"
else
    fail "feature is missing node_modules volume mount at /workspace/node_modules"
fi

# Must use ${localWorkspaceFolderBasename} (resolves to project dir name, e.g. "brunel"),
# NOT ${containerWorkspaceFolderBasename} (resolves to "workspace" for all projects,
# causing every project to share one volume).
nm_source=$(jq -r '.mounts[] | select(.target == "/workspace/node_modules") | .source' \
    src/setup/devcontainer-feature.json)
# shellcheck disable=SC2016
# Single quotes intentional: checking for the literal string ${localWorkspaceFolderBasename}.
if [[ "$nm_source" == *'${localWorkspaceFolderBasename}'* ]]; then
    pass "node_modules mount uses \${localWorkspaceFolderBasename} (project-specific)"
else
    fail "node_modules mount source '$nm_source' should use \${localWorkspaceFolderBasename}, not \${containerWorkspaceFolderBasename}"
fi

echo ""
echo "=== Brunel installation ==="
# post-create.sh installs the latest published brunel-agent on every new container, so
# containers don't run whatever brunel was current when the image was last published.
if grep -qE '^[^#]*npm install -g brunel-agent@latest' template/.devcontainer/post-create.sh; then
    pass "post-create.sh installs brunel-agent@latest from npm"
else
    fail "post-create.sh does not install brunel-agent@latest"
fi
# A failed install must not abort post-create: the image's fallback copy is still usable.
if grep -qE '^[^#]*npm install -g brunel-agent@latest.*\|\|' template/.devcontainer/post-create.sh; then
    pass "post-create.sh continues if the brunel install fails"
else
    fail "post-create.sh brunel install should warn and continue on failure (use ||)"
fi
# The image keeps a fallback copy, installed from the npm registry (a published release),
# not from an unreleased snapshot of brunel's main branch.
if grep -qE '^RUN npm install -g brunel-agent' template/.devcontainer/Dockerfile; then
    pass "Dockerfile installs fallback brunel-agent from npm"
else
    fail "Dockerfile should install fallback brunel-agent from npm"
fi
if grep -q "brunel/archive/refs/heads/main" template/.devcontainer/Dockerfile; then
    fail "Dockerfile still installs brunel from the main-branch tarball"
else
    pass "Dockerfile does not install brunel from the main-branch tarball"
fi

echo ""
echo "=== Secrets stay out of containerEnv ==="
# containerEnv values become part of the container's configuration: the devcontainer
# CLI prints them in the `docker run -e ...` command it logs on every `devcontainer up`,
# and `docker inspect` exposes them. Secrets must go in remoteEnv, which is injected
# only into processes the CLI starts and never appears in logs or container metadata.
# Flag secret-looking names and any ${localEnv:...} pass-through (host values).
SECRET_NAME_RE='TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|API_?KEY|PRIVATE_?KEY|ACCESS_?KEY'
check_container_env() {
    local label="$1" json="$2" bad
    bad=$(jq -r --arg re "$SECRET_NAME_RE" '
        (.containerEnv // {}) | to_entries[]
        | select((.key | test($re; "i")) or (.value | tostring | contains("${localEnv:")))
        | .key' <<<"$json" | paste -sd, -)
    if [[ -n "$bad" ]]; then
        fail "$label: containerEnv has secret-like or \${localEnv:...} entries ($bad) — use remoteEnv"
    else
        pass "$label: no secrets in containerEnv"
    fi
}
for f in template/.devcontainer/devcontainer.json .devcontainer/devcontainer.json \
         src/setup/devcontainer-feature.json; do
    check_container_env "$f" "$(cat "$f")"
done
# The example in SETUP.md is what new consumer projects copy, so check it too.
setup_json=$(awk '/^```json$/ { if (!seen++) { inblock = 1; next } }
                  inblock && /^```$/ { exit }
                  inblock' SETUP.md)
if jq empty <<<"$setup_json" 2>/dev/null; then
    check_container_env "SETUP.md example" "$setup_json"
    if jq -e '[.remoteEnv // {} | has("GH_TOKEN", "VERCEL_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN")] | all' \
        <<<"$setup_json" >/dev/null; then
        pass "SETUP.md example passes the auth tokens via remoteEnv"
    else
        fail "SETUP.md example should pass GH_TOKEN, VERCEL_TOKEN, CLAUDE_CODE_OAUTH_TOKEN via remoteEnv"
    fi
else
    fail "SETUP.md: first \`\`\`json block is not valid JSON"
fi

echo ""
echo "=== Shell script linting (shellcheck) ==="
run "template/init-firewall.sh" \
    shellcheck template/.devcontainer/init-firewall.sh
run "template/post-create.sh" \
    shellcheck template/.devcontainer/post-create.sh
run "template/post-start.sh" \
    shellcheck template/.devcontainer/post-start.sh
run "template/claude-sdk-fix-libc.sh" \
    shellcheck template/.devcontainer/claude-sdk-fix-libc.sh
run "host-setup.sh" \
    shellcheck host-setup.sh
run "test-static.sh" \
    shellcheck test-static.sh

# ── Summary ──────────────────────────────────────────────────────────────────

echo ""
echo "Results: $PASS passed, $FAIL failed"
if [[ $FAIL -gt 0 ]]; then
    exit 1
fi
