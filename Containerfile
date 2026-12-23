FROM node:lts-bookworm-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
        git \
        ca-certificates \
        curl \
        gnupg \
        ripgrep \
        less \
        procps \
        sudo \
        python3 \
        python3-venv \
        openssh-client \
        vim \
        zsh \
        libglib2.0-0 \
        libpango-1.0-0 \
        libpangoft2-1.0-0 \
    && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        | gpg --dearmor -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update && apt-get install -y --no-install-recommends gh \
    && rm -rf /var/lib/apt/lists/*

COPY --from=ghcr.io/astral-sh/uv:latest /uv /usr/local/bin/uv

RUN curl --proto '=https' --tlsv1.2 -sSf https://just.systems/install.sh \
        | bash -s -- --to /usr/local/bin

RUN curl -fsSL https://antigravity.google/cli/install.sh \
        | bash -s -- --dir /usr/local/bin \
    && rm -rf /root/.cache/antigravity

RUN npm install -g --ignore-scripts npm@latest \
    && npm install -g --allow-scripts=@anthropic-ai/claude-code @anthropic-ai/claude-code \
    && mkdir -p /usr/local/etc \
    && echo 'ignore-scripts=true' > /usr/local/etc/npmrc \
    && npm install -g @openai/codex

COPY zshrc /etc/ccontainer/zshrc
COPY zshenv /tmp/zshenv
RUN cat /tmp/zshenv >> /etc/zsh/zshenv && rm /tmp/zshenv \
    && echo "emulate sh -c 'source /etc/profile'" >> /etc/zsh/zprofile

RUN { \
        echo 'if [ -f "$HOME/.gitconfig.host" ] && ! grep -qF .gitconfig.host "$HOME/.gitconfig" 2>/dev/null; then'; \
        echo '    {'; \
        echo '        echo "[include]"'; \
        echo '        echo "    path = ~/.gitconfig.host"'; \
        echo '        echo "[credential]"'; \
        echo '        echo "    helper ="'; \
        echo '        echo "    helper = !gh auth git-credential"'; \
        echo '        echo "[core]"'; \
        echo '        echo "    autocrlf = false"'; \
        echo '        echo "    eol = lf"'; \
        echo '    } > "$HOME/.gitconfig"'; \
        echo 'fi'; \
    } > /etc/profile.d/gitconfig-init.sh \
    && echo '/usr/lib/wsl/lib' > /etc/ld.so.conf.d/wsl.conf \
    && { \
        echo 'if [ -d /usr/lib/wsl/lib ]; then'; \
        echo '    case ":$PATH:" in'; \
        echo '        *:/usr/lib/wsl/lib:*) ;;'; \
        echo '        *) export PATH="$PATH:/usr/lib/wsl/lib" ;;'; \
        echo '    esac'; \
        echo '    if ! ldconfig -p 2>/dev/null | grep -q "/usr/lib/wsl/lib/"; then'; \
        echo '        sudo ldconfig 2>/dev/null || true'; \
        echo '    fi'; \
        echo 'fi'; \
    } > /etc/profile.d/wsl-gpu.sh

RUN userdel -r node 2>/dev/null || true \
    && useradd -m -u 1000 -s /usr/bin/zsh roby \
    && echo 'roby ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/roby

# The npm prefix is root-owned and the container is --rm, so an in-place update
# could neither write nor persist. run.sh warns; rebuild.sh does the update.
ENV DISABLE_AUTOUPDATER=1

USER roby
WORKDIR /work
ENV SHELL=/usr/bin/zsh
CMD ["zsh", "-l"]
