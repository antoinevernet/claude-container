ARG DEBIAN_IMAGE=debian:bookworm-slim
FROM ${DEBIAN_IMAGE}

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ENV DEBIAN_FRONTEND=noninteractive

# ── System packages ──────────────────────────────────────────────
RUN apt-get update && apt-get install -y --no-install-recommends \
        apt-utils git curl ca-certificates sudo procps xz-utils \
        build-essential \
        python3 python3-dev python3-venv \
        r-base \
        locales \
    && sed -i 's/^# *\(en_US.UTF-8\)/\1/' /etc/locale.gen \
    && locale-gen \
    && rm -rf /var/lib/apt/lists/*

ENV LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

# ── Node.js via NodeSource ────────────────────────────────────
ARG NODE_MAJOR=22
RUN curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" -o /tmp/node-setup.sh \
    && bash /tmp/node-setup.sh && rm /tmp/node-setup.sh \
    && apt-get update \
    && apt-get install -y --no-install-recommends nodejs \
    && test "$(node -p 'process.versions.node.split(".")[0]')" = "$NODE_MAJOR" \
    && rm -rf /var/lib/apt/lists/*

# ── DuckDB CLI (architecture-aware) ─────────────────────────────
ARG DUCKDB_VERSION=1.4.3
COPY docker/common/duckdb.sha256 /tmp/duckdb.sha256
RUN ARCH=$(dpkg --print-architecture) \
    && curl -fsSL "https://github.com/duckdb/duckdb/releases/download/v${DUCKDB_VERSION}/duckdb_cli-linux-${ARCH}.zip" -o /tmp/duckdb.zip \
    && hash=$(awk -v key="$DUCKDB_VERSION/$ARCH" '$2 == key {print $1}' /tmp/duckdb.sha256) \
    && echo "$hash  /tmp/duckdb.zip" | sha256sum -c - \
    && rm /tmp/duckdb.sha256 \
    && apt-get update && apt-get install -y --no-install-recommends unzip \
    && unzip /tmp/duckdb.zip -d /usr/local/bin \
    && chmod +x /usr/local/bin/duckdb \
    && duckdb --version && rm /tmp/duckdb.zip \
    && apt-get purge -y unzip && apt-get autoremove -y \
    && rm -rf /var/lib/apt/lists/*

# ── Cache-bust point ───────────────────────────────────────────────
# Installers below have no explicit version pin (just, Pi, uv,
# Claude Code CLI). A plain rebuild reuses Docker's cached layers and
# keeps whatever was fetched the first time, so a changing CACHEBUST
# value (passed via `just rebuild-base` / `rebuild-flavor`) is what
# actually forces these to re-fetch, without re-running the slower
# apt/Node/DuckDB layers above.
ARG CACHEBUST=1
RUN echo "cachebust=${CACHEBUST}" > /dev/null

# ── just ─────────────────────────────────────────────────────────
RUN curl --proto '=https' --tlsv1.2 -sSf https://just.systems/install.sh | bash -s -- --to /usr/local/bin

# ── Pi Coding Agent ─────────────────────────────────────────────
RUN npm install -g --ignore-scripts @earendil-works/pi-coding-agent@latest

# ── Non-root user with passwordless sudo ─────────────────────────
RUN useradd -m -s /bin/bash -u 1000 coder \
    && echo "coder ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/coder

USER coder
WORKDIR /home/coder

# ── uv (Python package manager) ─────────────────────────────────
RUN curl -LsSf https://astral.sh/uv/install.sh | sh
ENV PATH="/home/coder/.local/bin:${PATH}"

# ── Claude Code CLI ──────────────────────────────────────────────
RUN curl -fsSL https://claude.ai/install.sh | bash

# ── Config files ─────────────────────────────────────────────────
RUN mkdir -p /home/coder/.claude
COPY --chown=coder:coder config/claude-settings.json /home/coder/.claude/settings.json
COPY --chown=coder:coder config/CLAUDE.md /home/coder/.claude/CLAUDE.md

# ── Pi Config ────────────────────────────────────────────────────
RUN mkdir -p /home/coder/.pi/agent
COPY --chown=coder:coder config/pi-settings.json /home/coder/.pi/agent/settings.json

RUN just --version && uv --version && claude --version && pi --version
WORKDIR /workspace
