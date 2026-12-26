ARG BASE_IMAGE=claude-container-gamedev-base
FROM ${BASE_IMAGE}

USER root

# Standard Godot, not .NET. Export templates are optional and version-specific.
ARG GODOT_VERSION=4.8
ARG GODOT_TEMPLATES=no
COPY docker/gamedev/godot.sha512 docker/gamedev/install-godot.sh /tmp/
RUN bash /tmp/install-godot.sh && rm /tmp/install-godot.sh /tmp/godot.sha512

# ── Blender (CLI/scripting, see docker/common/install-blender.sh) ─
ARG BLENDER_SOURCE=debian
COPY docker/common/install-blender.sh /tmp/install-blender.sh
RUN bash /tmp/install-blender.sh && rm /tmp/install-blender.sh

USER coder

# The shared base bypasses permission checks. Use normal prompts in game
# containers unless the user explicitly selects the autonomous recipe.
RUN echo '{}' > /home/coder/.claude/settings.json && \
    echo '{"defaultProvider":"anthropic"}' > /home/coder/.pi/agent/settings.json && \
    sed -i 's/Debian bookworm/Debian trixie/;s/v22 LTS/v26 LTS/;s/claude login/claude auth login/' /home/coder/.claude/CLAUDE.md

# Fail the image build if the native tools cannot run as the regular user.
RUN godot --headless --version && \
    blender --background --factory-startup --python-exit-code 1 \
        --python-expr "import bpy; print(bpy.app.version_string); assert bpy.app.version >= (4, 3, 0)"
