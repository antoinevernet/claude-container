set dotenv-load

image := "claude-container"
prefix := "claude-"

# ── Colima / Docker setup ────────────────────────────────────────

# Install Colima + Docker CLI and start the VM
setup:
    brew install colima docker docker-buildx
    colima start --cpu 4 --memory 8 --disk 60 --vm-type vz --vz-rosetta

# Start Colima VM
colima-start:
    colima start

# Stop Colima VM
colima-stop:
    colima stop

# Show Colima status
colima-status:
    colima status

# ── Image ─────────────────────────────────────────────────────────
# "base" has git/python/node/R/duckdb/claude/pi — the common toolset.
# Flavors (research, gamedev, video) FROM base and layer on project-type
# specific tools. See docker/<flavor>/Dockerfile.


# Read-only deploy key for the private explorer repo (corpex), cloned over
# SSH during the research build. Its passphrase lives in the macOS Keychain.
deploy_key := env_var('HOME') + "/.ssh/explorer_deploy"

# Load the deploy key into ssh-agent for 15 minutes if the flavor needs it
[private]
_ssh-for flavor:
    #!/usr/bin/env bash
    set -euo pipefail
    [ "{{flavor}}" = "research" ] || exit 0
    if [ ! -f "{{deploy_key}}" ]; then
        echo "Missing {{deploy_key}} — the research build needs it to clone explorer. Create it with:" >&2
        echo "  ssh-keygen -t ed25519 -f {{deploy_key}}" >&2
        echo "  gh repo deploy-key add {{deploy_key}}.pub -R antoinevernet/explorer --title claude-container-build" >&2
        exit 1
    fi
    ssh-add -t 15m --apple-use-keychain "{{deploy_key}}"

# Build the same Dockerfile with a separate parent tag for game tooling.
# Do not retag the ordinary base when building a game.
game_parent := "--build-arg DEBIAN_IMAGE=debian:trixie-slim --build-arg NODE_MAJOR=26 --build-arg DUCKDB_VERSION=1.4.5 -t " + image + "-gamedev-base"
regular_parent := "-t " + image + "-base"

# Build the ordinary base unless a flavor requires a different parent
build-base flavor="base":
    docker build {{if flavor == "gamedev" { game_parent } else { regular_parent }}} -f docker/base/Dockerfile .

# Build one flavor using its local parent. Only research needs SSH.
build-flavor flavor: (build-base flavor) (_ssh-for flavor) (_build-child flavor)

[private]
_build-child flavor *BUILD_ARGS:
    docker build {{BUILD_ARGS}} {{if flavor == "research" { "--ssh default" } else if flavor == "gamedev" { "--build-arg GODOT_TEMPLATES" } else { "" }}} -t {{image}}-{{flavor}} -f docker/{{flavor}}/Dockerfile .

# Build both parent variants, then all three ordinary flavors.
build-all: (_ssh-for "research") build-base (build-base "gamedev") _all-flavors

[private]
_all-flavors: (_build-child "research") (_build-child "gamedev") (_build-child "video")

# Alias kept for backward compatibility — just builds the base image
build: build-base

# Rebuild the ordinary base image from scratch.
rebuild:
    docker build --pull --no-cache -t {{image}}-base -f docker/base/Dockerfile .

# Pull the Debian parent and refresh just, uv, Pi and Claude Code.
rebuild-base flavor="base":
    docker build --pull --build-arg CACHEBUST=$(date +%s) {{if flavor == "gamedev" { game_parent } else { regular_parent }}} -f docker/base/Dockerfile .

# Refresh the selected parent first. Do not --pull a local parent tag.
rebuild-flavor flavor: (rebuild-base flavor) (_ssh-for flavor) (_build-child flavor)

# Rebuild one flavor and its parent from scratch, including apt, R and Python.
rebuild-flavor-full flavor: (_rebuild-parent-full flavor) (_ssh-for flavor) (_build-child flavor "--no-cache")

[private]
_rebuild-parent-full flavor:
    docker build --pull --no-cache {{if flavor == "gamedev" { game_parent } else { regular_parent }}} -f docker/base/Dockerfile .

# Refresh both parent variants and all flavors.
rebuild-all: (_ssh-for "research") rebuild-base (rebuild-base "gamedev") _all-flavors

# ── Container lifecycle ───────────────────────────────────────────

# Agent logins, settings and history live in per-project named volumes, so they
# survive destroy/create. CLAUDE_CONFIG_DIR keeps .claude.json in the volume too.
# Create a new container with bind-mounted project dir.
# flavor selects the image: base (default), research, gamedev, video.
create name flavor="base" *DOCKER_ARGS:
    #!/usr/bin/env bash
    set -euo pipefail
    if docker inspect {{prefix}}{{name}} &>/dev/null; then
        echo "Container {{prefix}}{{name}} already exists. Choose a different name or inspect it first."
        exit 1
    fi
    if ! docker image inspect {{image}}-{{flavor}} &>/dev/null; then
        echo "Image {{image}}-{{flavor}} not found. Run 'just build-flavor {{flavor}}' (or 'just build-base' for the base flavor) first."
        exit 1
    fi
    mkdir -p "$(pwd)/projects/{{name}}"
    if docker volume inspect {{prefix}}{{name}}-claude &>/dev/null; then
        echo "Reusing saved agent state for {{name}} (to start fresh: just destroy {{name}}, then just purge {{name}})."
    fi
    codex_args=()
    if [ "{{flavor}}" = "research" ]; then
        codex_args=(-v "{{prefix}}{{name}}-codex:/home/coder/.codex")
        # The image has no ~/.codex, so a new volume would be owned by root.
        docker run --rm --user root "${codex_args[@]}" {{image}}-{{flavor}} chown coder:coder /home/coder/.codex
    fi
    docker create \
        --name {{prefix}}{{name}} \
        --hostname {{name}} \
        ${ANTHROPIC_API_KEY:+-e ANTHROPIC_API_KEY} \
        ${GOOGLE_API_KEY:+-e GOOGLE_API_KEY} \
        ${OPENAI_API_KEY:+-e OPENAI_API_KEY} \
        -e CLAUDE_CONFIG_DIR=/home/coder/.claude \
        -v "$(pwd)/projects/{{name}}:/workspace" \
        -v "{{prefix}}{{name}}-claude:/home/coder/.claude" \
        -v "{{prefix}}{{name}}-pi:/home/coder/.pi" \
        ${codex_args[@]+"${codex_args[@]}"} \
        {{DOCKER_ARGS}} \
        {{image}}-{{flavor}} \
        sleep infinity
    echo "Container {{prefix}}{{name}} created (flavor: {{flavor}}). Project dir: projects/{{name}}/"

# Start a stopped container
start name:
    docker start {{prefix}}{{name}}

# Stop a running container
stop name:
    docker stop {{prefix}}{{name}}

# Restart a container
restart name:
    docker restart {{prefix}}{{name}}

# Open a shell (auto-starts if stopped)
shell name:
    #!/usr/bin/env bash
    set -euo pipefail
    state=$(docker inspect -f '{{{{.State.Status}}}}' {{prefix}}{{name}} 2>/dev/null || true)
    if [ "$state" != "running" ]; then
        docker start {{prefix}}{{name}} > /dev/null
    fi
    docker exec -it {{prefix}}{{name}} bash

# Log in to Claude with your subscription (opens a URL to authenticate)
login name:
    #!/usr/bin/env bash
    set -euo pipefail
    state=$(docker inspect -f '{{{{.State.Status}}}}' {{prefix}}{{name}} 2>/dev/null || true)
    if [ "$state" != "running" ]; then
        docker start {{prefix}}{{name}} > /dev/null
    fi
    docker exec -it {{prefix}}{{name}} claude auth login

# Run Claude in YOLO mode (auto-starts, optional prompt)
claude name *PROMPT:
    #!/usr/bin/env bash
    set -euo pipefail
    state=$(docker inspect -f '{{{{.State.Status}}}}' {{prefix}}{{name}} 2>/dev/null || true)
    if [ "$state" != "running" ]; then
        docker start {{prefix}}{{name}} > /dev/null
    fi
    if [ -n "{{PROMPT}}" ]; then
        docker exec -it {{prefix}}{{name}} claude --dangerously-skip-permissions -p "{{PROMPT}}"
    else
        docker exec -it {{prefix}}{{name}} claude --dangerously-skip-permissions
    fi

# Run Claude in normal (permission-prompting) mode
claude-safe name *PROMPT:
    #!/usr/bin/env bash
    set -euo pipefail
    state=$(docker inspect -f '{{{{.State.Status}}}}' {{prefix}}{{name}} 2>/dev/null || true)
    if [ "$state" != "running" ]; then
        docker start {{prefix}}{{name}} > /dev/null
    fi
    if [ -n "{{PROMPT}}" ]; then
        docker exec -it {{prefix}}{{name}} claude -p "{{PROMPT}}"
    else
        docker exec -it {{prefix}}{{name}} claude
    fi

# Run Pi coding agent (auto-starts, optional prompt)
pi name *PROMPT:
    #!/usr/bin/env bash
    set -euo pipefail
    state=$(docker inspect -f '{{{{.State.Status}}}}' {{prefix}}{{name}} 2>/dev/null || true)
    if [ "$state" != "running" ]; then
        docker start {{prefix}}{{name}} > /dev/null
    fi
    if [ -n "{{PROMPT}}" ]; then
        docker exec -it {{prefix}}{{name}} pi -p "{{PROMPT}}"
    else
        docker exec -it {{prefix}}{{name}} pi
    fi

# Run Pi with restricted tools (read-only, no bash/write)
pi-safe name *PROMPT:
    #!/usr/bin/env bash
    set -euo pipefail
    state=$(docker inspect -f '{{{{.State.Status}}}}' {{prefix}}{{name}} 2>/dev/null || true)
    if [ "$state" != "running" ]; then
        docker start {{prefix}}{{name}} > /dev/null
    fi
    if [ -n "{{PROMPT}}" ]; then
        docker exec -it {{prefix}}{{name}} pi --tools read -p "{{PROMPT}}"
    else
        docker exec -it {{prefix}}{{name}} pi --tools read
    fi

# Log in to Codex with your ChatGPT account (device code — research flavor)
codex-login name:
    #!/usr/bin/env bash
    set -euo pipefail
    state=$(docker inspect -f '{{{{.State.Status}}}}' {{prefix}}{{name}} 2>/dev/null || true)
    if [ "$state" != "running" ]; then
        docker start {{prefix}}{{name}} > /dev/null
    fi
    docker exec -it {{prefix}}{{name}} codex login --device-auth

# Run Codex in YOLO mode (auto-starts, optional prompt — research flavor)
codex name *PROMPT:
    #!/usr/bin/env bash
    set -euo pipefail
    state=$(docker inspect -f '{{{{.State.Status}}}}' {{prefix}}{{name}} 2>/dev/null || true)
    if [ "$state" != "running" ]; then
        docker start {{prefix}}{{name}} > /dev/null
    fi
    if [ -n "{{PROMPT}}" ]; then
        docker exec -it {{prefix}}{{name}} codex exec --dangerously-bypass-approvals-and-sandbox "{{PROMPT}}"
    else
        docker exec -it {{prefix}}{{name}} codex --dangerously-bypass-approvals-and-sandbox
    fi

# Run Codex in normal (approval-prompting) mode
codex-safe name *PROMPT:
    #!/usr/bin/env bash
    set -euo pipefail
    state=$(docker inspect -f '{{{{.State.Status}}}}' {{prefix}}{{name}} 2>/dev/null || true)
    if [ "$state" != "running" ]; then
        docker start {{prefix}}{{name}} > /dev/null
    fi
    if [ -n "{{PROMPT}}" ]; then
        docker exec -it {{prefix}}{{name}} codex exec "{{PROMPT}}"
    else
        docker exec -it {{prefix}}{{name}} codex
    fi

# Copy files from host to container
cp-to name src dest:
    docker cp {{src}} {{prefix}}{{name}}:{{dest}}

# Copy files from container to host
cp-from name src dest:
    docker cp {{prefix}}{{name}}:{{src}} {{dest}}

# Stop and remove a container (project files and agent volumes preserved)
destroy name:
    -docker stop {{prefix}}{{name}} 2>/dev/null
    docker rm {{prefix}}{{name}}
    @echo "Container removed. Project files preserved in projects/{{name}}/"
    @echo "Any agent volumes were kept; 'just purge {{name}}' deletes them."

# Delete a destroyed project's agent logins, settings and history (not its files)
[confirm("Permanently delete this project's agent logins, settings and history? [y/N]")]
purge name:
    #!/usr/bin/env bash
    set -euo pipefail
    if docker container inspect {{prefix}}{{name}} &>/dev/null; then
        echo "Container {{prefix}}{{name}} still exists. Run 'just destroy {{name}}' first." >&2
        exit 1
    fi
    for agent in claude pi codex; do
        volume="{{prefix}}{{name}}-$agent"
        if docker volume inspect "$volume" &>/dev/null; then
            docker volume rm "$volume"
        fi
    done
    echo "Agent state removed. Project files preserved in projects/{{name}}/"

# ── Info / diagnostics ────────────────────────────────────────────

# List all claude containers
list:
    #!/usr/bin/env bash
    docker ps -a --filter "name=^{{prefix}}" --format "table {{'{{'}}.Names{{'}}'}}\t{{'{{'}}.Status{{'}}'}}\t{{'{{'}}.Image{{'}}'}}"

# Show container logs
logs name:
    docker logs {{prefix}}{{name}}

# Show resource usage for all claude containers
stats:
    docker stats --no-stream --filter "name=^{{prefix}}"

# ── agent-sync (host-side, optional) ──────────────────────────────
# Requires agent-sync (https://github.com/kljensen/agent-sync).
# These recipes are optional — remove them if you don't use agent-sync.

# Install agent config (skills, extensions, hooks) into a project dir
sync name +ITEMS:
    #!/usr/bin/env bash
    set -euo pipefail
    command -v agent-sync >/dev/null 2>&1 || { echo "Error: agent-sync not found. Install it first."; exit 1; }
    [ -d "$(pwd)/projects/{{name}}" ] || { echo "Error: projects/{{name}}/ does not exist. Run 'just create {{name}}' first."; exit 1; }
    cd "$(pwd)/projects/{{name}}"
    agent-sync add {{ITEMS}}

# Restore agent config from .agent-sync/state.json
sync-restore name:
    #!/usr/bin/env bash
    set -euo pipefail
    command -v agent-sync >/dev/null 2>&1 || { echo "Error: agent-sync not found. Install it first."; exit 1; }
    [ -d "$(pwd)/projects/{{name}}" ] || { echo "Error: projects/{{name}}/ does not exist. Run 'just create {{name}}' first."; exit 1; }
    cd "$(pwd)/projects/{{name}}"
    if [ ! -f .agent-sync/state.json ]; then
        echo "No .agent-sync/state.json in projects/{{name}}/."
        echo "Run 'just sync {{name}} <bundle/item>' first."
        exit 1
    fi
    agent-sync restore

# Show agent-sync status for a project
sync-status name:
    #!/usr/bin/env bash
    set -euo pipefail
    command -v agent-sync >/dev/null 2>&1 || { echo "Error: agent-sync not found. Install it first."; exit 1; }
    [ -d "$(pwd)/projects/{{name}}" ] || { echo "Error: projects/{{name}}/ does not exist. Run 'just create {{name}}' first."; exit 1; }
    cd "$(pwd)/projects/{{name}}"
    agent-sync status

# Remove agent-sync items from a project
sync-remove name +ITEMS:
    #!/usr/bin/env bash
    set -euo pipefail
    command -v agent-sync >/dev/null 2>&1 || { echo "Error: agent-sync not found. Install it first."; exit 1; }
    [ -d "$(pwd)/projects/{{name}}" ] || { echo "Error: projects/{{name}}/ does not exist. Run 'just create {{name}}' first."; exit 1; }
    cd "$(pwd)/projects/{{name}}"
    agent-sync remove {{ITEMS}}
