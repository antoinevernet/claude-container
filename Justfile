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

flavors := "research gamedev video"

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

# Build the base image
build-base:
    docker build -t {{image}}-base -f docker/base/Dockerfile .

# Build one flavor image (research, gamedev, video) — builds base first
build-flavor flavor: build-base (_ssh-for flavor)
    docker build --ssh default -t {{image}}-{{flavor}} -f docker/{{flavor}}/Dockerfile .

# Build base + every flavor
build-all: build-base (_ssh-for "research")
    #!/usr/bin/env bash
    set -euo pipefail
    for f in {{flavors}}; do
        docker build --ssh default -t {{image}}-$f -f docker/$f/Dockerfile .
    done

# Alias kept for backward compatibility — just builds the base image
build: build-base

# Rebuild the base image without cache (nuclear option — also redoes
# apt/Node/DuckDB). For routine updates, prefer `rebuild-base`.
rebuild:
    docker build --no-cache -t {{image}}-base -f docker/base/Dockerfile .

# Refresh the base image's floating tools (just, uv, Pi, Claude Code CLI)
# and re-pull the upstream debian:bookworm-slim image, without redoing
# the slower apt/Node/DuckDB layers.
rebuild-base:
    docker build --pull --build-arg CACHEBUST=$(date +%s) -t {{image}}-base -f docker/base/Dockerfile .

# Refresh a flavor image (e.g. research's Codex CLI + corpex) by rebuilding
# base first. No extra args needed here: the refreshed base image gets a
# new digest, which invalidates Docker's cache for every layer in the
# flavor build that comes after FROM, so its own floating installs
# (and any pinned ones, harmlessly) re-run too.
rebuild-flavor flavor: rebuild-base (_ssh-for flavor)
    docker build --ssh default -t {{image}}-{{flavor}} -f docker/{{flavor}}/Dockerfile .

# Refresh base + every flavor
rebuild-all: rebuild-base (_ssh-for "research")
    #!/usr/bin/env bash
    set -euo pipefail
    for f in {{flavors}}; do
        docker build --ssh default -t {{image}}-$f -f docker/$f/Dockerfile .
    done

# ── Container lifecycle ───────────────────────────────────────────

# Create a new container with bind-mounted project dir.
# flavor selects the image: base (default), research, gamedev, video.
create name flavor="base" *DOCKER_ARGS:
    #!/usr/bin/env bash
    set -euo pipefail
    if docker inspect {{prefix}}{{name}} &>/dev/null; then
        echo "Container {{prefix}}{{name}} already exists. Use 'just destroy {{name}}' first."
        exit 1
    fi
    if ! docker image inspect {{image}}-{{flavor}} &>/dev/null; then
        echo "Image {{image}}-{{flavor}} not found. Run 'just build-flavor {{flavor}}' (or 'just build-base' for the base flavor) first."
        exit 1
    fi
    mkdir -p "$(pwd)/projects/{{name}}"
    docker create \
        --name {{prefix}}{{name}} \
        --hostname {{name}} \
        ${ANTHROPIC_API_KEY:+-e ANTHROPIC_API_KEY} \
        ${GOOGLE_API_KEY:+-e GOOGLE_API_KEY} \
        ${OPENAI_API_KEY:+-e OPENAI_API_KEY} \
        -v "$(pwd)/projects/{{name}}:/workspace" \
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
    docker exec -it {{prefix}}{{name}} claude login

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

# Stop and remove a container (project files preserved on host)
destroy name:
    -docker stop {{prefix}}{{name}} 2>/dev/null
    docker rm {{prefix}}{{name}}
    @echo "Container removed. Project files preserved in projects/{{name}}/"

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
