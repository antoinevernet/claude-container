# claude-container

Isolated Docker containers for running [Claude Code](https://docs.anthropic.com/en/docs/claude-code) and [Pi](https://github.com/badlogic/pi-mono) in fully autonomous mode without affecting your host machine.

Project files are bind-mounted so they persist on the host. Containers are long-lived (stop/start). Everything is managed through a Justfile.

## Prerequisites

- macOS (Apple Silicon or Intel)
- [Homebrew](https://brew.sh)
- [just](https://github.com/casey/just) — `brew install just`
- A [Claude Pro or Max subscription](https://claude.ai), **or** an [Anthropic API key](https://console.anthropic.com/)

## Quick Start

```bash
# 1. Install Colima + Docker
just setup

# 2. Build the base image
just build

# 3. Create a project (defaults to the base flavor)
just create my-project

# 4. Log in (subscription users)
just login my-project

# Or for API key users: cp .env.example .env, set your key, recreate container

# 5a. Start Claude
just claude my-project

# 5b. Or start Pi
just pi my-project
```

## Tools Inside the Container

Base image: git, python3, uv, Node.js 22, R, DuckDB, just, build-essential, Claude Code CLI, Pi Coding Agent.

## Flavors

`docker/base/Dockerfile` has the common toolset above. Project-type flavors `FROM` the base image and layer on extra tools, so they don't duplicate the common install steps and stay cheap to add:

| Flavor | Adds | Dockerfile |
|--------|------|------------|
| `base` (default) | nothing extra | `docker/base/Dockerfile` |
| `research` | OpenAI Codex CLI, corpex (private) | `docker/research/Dockerfile` |
| `gamedev` | Godot 4.8, Blender 4.3.x (CLI/scripting) | `docker/gamedev/Dockerfile` |
| `video` | Blender, ffmpeg | `docker/video/Dockerfile` |

```bash
# Build base + every flavor
just build-all

# Or build one flavor at a time (builds base first if needed)
just build-flavor research

# Create a container using a flavor
just create my-paper research
just create my-game gamedev
just create my-edit video
```

`just create <name>` with no flavor still creates a `base` container, so existing workflows keep working.

**research** needs SSH agent forwarding at build time, since corpex is cloned from a private repo (`antoinevernet/explorer`) — `build-flavor`/`build-all` already pass `--ssh default`, so just make sure your key is loaded (`ssh-add -l`) before building.

**gamedev** uses the shared base Dockerfile with Debian 13 (Trixie), Node.js 26
and DuckDB 1.4.5. Its intermediate tag is `claude-container-gamedev-base`; the
ordinary base, research and video keep their existing version defaults. Both
ARM64 and amd64 use Debian Blender (4.3.x) and standard Godot 4.8 (not .NET).
Use the same editor version on the Mac. Only gamedev includes Godot; video
adds ffmpeg. These are headless tools, not a desktop.

```bash
just build-flavor gamedev
just create my-game gamedev
just login my-game          # subscription only
just claude-safe my-game
```

For exports, use `GODOT_TEMPLATES=yes just build-flavor gamedev` instead
before creating a container. This includes the large matching standard export
templates. Project presets, platform SDKs and signing are separate. Use
`GODOT_TEMPLATES=yes` on subsequent builds too if you want to keep them.
For headless version checks without mounting project files:

```bash
docker run --rm claude-container-gamedev godot --headless --version
docker run --rm claude-container-gamedev blender --version
```

Game images use normal Claude prompts with `claude-safe`, not the shared
permission bypass. The `claude` recipe explicitly skips prompts. Check .env:
create forwards configured API keys and mounts projects/<name> read-write.
Each project gets its own container and workspace; projects reuse the same image.
Rebuilds affect future containers. Agent state survives destroy/create if the
container was created with agent volumes (see How It Works). Back up anything
else outside /workspace first.

**DaVinci Resolve is intentionally not included anywhere.** It's a GUI-only, GPU-accelerated app distributed from a login-gated download with no scriptable or headless installer — it can't be meaningfully containerized this way. Keep Resolve on the host; use the `video` flavor for ffmpeg/Blender scripting and hand finished renders to Resolve on the host.

## Keeping Images Up to Date

- build-base / build-flavor: normal Docker cache. Network changes alone do not refresh RUN.
- rebuild-base: pull Debian and change CACHEBUST before just, Pi, uv and Claude.
  Earlier apt and Node layers can still be reused if the parent is unchanged.
- rebuild-flavor / rebuild-all: refresh the relevant parent(s) and rebuild the selected flavors;
  only research needs SSH. build-all and rebuild-all still require the private repo.
- rebuild: pull and skip cache for the ordinary base only. Pinned versions stay pinned.
- For new DuckDB and Godot pins, update the checksum files too. Debian Blender
  follows the suite: Bookworm ARM64 has 3.4.x, Trixie has 4.3.x. The video
  amd64 upstream Blender archive remains 4.2.3. Check file compatibility.
- Rebuilding a tag does not upgrade existing containers. Neither does restarting.

## Claude Code vs Pi

Both are available in every container. Use whichever fits your workflow:

| | Claude Code | Pi |
|---|---|---|
| Provider | Anthropic only | Anthropic (supports others via shell) |
| Auth | Subscription or API key | Subscription or API key |
| Autonomous mode | `--dangerously-skip-permissions` | Default (all tools enabled) |
| Extensibility | Hooks, commands, agents | Skills, extensions, themes, prompts |
| Best for | Deep Anthropic integration | Multi-provider, customizable workflows |

## Recipes

| Recipe | Purpose |
|--------|---------|
| `just setup` | Install Colima + Docker CLI, start VM |
| `just build` / `just build-base` | Build the base image |
| `just build-flavor <flavor>` | Build one flavor image (builds base first) |
| `just build-all` | Build base + every flavor |
| `just rebuild` | Build the base image without cache (nuclear option) |
| `just rebuild-base` | Refresh the base image's floating tools (just, uv, Pi, Claude Code CLI) |
| `just rebuild-flavor <flavor>` | Refresh a flavor's floating tools too (rebuilds base first) |
| `just rebuild-flavor-full <flavor>` | Rebuild a flavor and its parent without cache (also updates apt, R, Python) |
| `just rebuild-all` | Refresh base + every flavor |
| `just create <name> [flavor] [DOCKER_ARGS]` | Create container with bind-mounted project dir (flavor defaults to `base`) |
| `just start/stop/restart <name>` | Container lifecycle |
| `just login <name>` | Log in with Claude subscription (once per project) |
| `just shell <name>` | Open a bash shell (auto-starts) |
| `just claude <name> [prompt]` | Run Claude in YOLO mode (auto-starts) |
| `just claude-safe <name> [prompt]` | Run Claude with permission prompts |
| `just pi <name> [prompt]` | Run Pi coding agent (auto-starts) |
| `just pi-safe <name> [prompt]` | Run Pi with restricted tools |
| `just cp-to <name> <src> <dest>` | Copy files from host to container |
| `just cp-from <name> <src> <dest>` | Copy files from container to host |
| `just destroy <name>` | Remove container (project files and agent volumes kept) |
| `just purge <name>` | Delete a destroyed project's agent logins, settings and history |
| `just list` | Show all claude containers |
| `just logs <name>` | Show container logs |
| `just stats` | Resource usage for all containers |
| `just colima-start/stop/status` | Manage the Colima VM |

## Per-Project Agent Config (Optional)

> **Note:** The `sync` recipes require [`agent-sync`](https://github.com/kljensen/agent-sync), a separate tool for managing per-project AI skills, extensions, and hooks. `agent-sync` is not included in this repo — I've made it for myself. The recipes are included here as an example of how to integrate such a tool; feel free to remove them from the Justfile if you don't need them.

If you have `agent-sync` set up, you can provision each project with specific skills and extensions on the **host**. Since the project directory is bind-mounted, the files appear inside the container automatically.

| Recipe | Purpose |
|--------|--------|
| `just sync <name> <items>` | Install agent config (skills, extensions) into project |
| `just sync-restore <name>` | Restore agent config from `state.json` |
| `just sync-status <name>` | Show agent-sync status |
| `just sync-remove <name> <items>` | Remove agent-sync items |

```bash
# Install a bundle (group of related skills)
just sync my-project bundle/research

# See what's installed
just sync-status my-project

# Collaborators restore the same setup from state.json
just sync-restore my-project
```

## Extra Docker Options

Pass additional mounts, ports, or env vars when creating a container. Name the flavor explicitly (`base` if you have no other) and put the options straight after it, with no `--` separator:

```bash
just create my-project base -p 8080:8080 -e SECRET=val --mount type=bind,src=/data,dst=/data
```

## Using `ccr` From Anywhere

The `ccr` (Claude Container Runner) script lets you run any recipe from any directory without `cd`-ing into this repo. To set it up:

```bash
# Copy the script to somewhere on your PATH
cp ccr ~/bin/ccr    # or /usr/local/bin/ccr
chmod +x ~/bin/ccr
```

If you cloned this repo somewhere other than `~/repos/claude-container`, set the path:

```bash
# In your ~/.zshrc
export CLAUDE_CONTAINER_DIR="$HOME/path/to/claude-container"
```

Then use `ccr` instead of `just` from anywhere:

```bash
ccr build
ccr create my-project
ccr claude my-project
ccr pi my-project
ccr list
ccr --recipes          # show all available recipes
```

## How It Works

- **Colima** provides the Docker runtime (free, uses Apple Virtualization.framework)
- Containers run `sleep infinity` and you `exec` into them
- `/workspace` inside the container is bind-mounted to `projects/<name>/` on the host
- **Subscription auth:** `just login <name>` runs `claude login` inside the container (once per project)
- **Agent state** (logins, settings, history) lives in the named volumes `claude-<name>-claude`, `-pi` and, for research, `-codex`. They survive `just destroy`; `just purge` deletes them, as does `colima delete`
- Containers created before agent volumes were added keep that state inside the container: copy it out before destroying them (check with `docker inspect`)
- **API key auth** (optional): set keys in `.env`; they're forwarded to containers only when present
- **agent-sync** (optional): runs on the host, writes skills/extensions into the project dir; the container sees them via bind mount
- `just destroy` removes the container but project files stay in `projects/`
