#!/usr/bin/env bash
set -euo pipefail

IMAGE="ccontainer:latest"
VOLUME="ccontainer-home"

cd "$(dirname "$0")"

check_claude_code() {
    local installed latest
    installed=$(podman run --rm "$IMAGE" claude --version 2>/dev/null | awk '{print $1}') || return 0
    latest=$(curl -fsSL --max-time 3 https://registry.npmjs.org/@anthropic-ai/claude-code/latest 2>/dev/null \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])' 2>/dev/null) || return 0
    [[ -n "$installed" && -n "$latest" && "$installed" != "$latest" ]] || return 0
    echo "claude-code: $installed installed, $latest available — run ./rebuild.sh to update" >&2
}

check_agy() {
    local installed latest arch
    case "$(uname -m)" in
        x86_64)  arch=amd64 ;;
        aarch64) arch=arm64 ;;
        *)       return 0 ;;
    esac
    installed=$(podman run --rm "$IMAGE" agy --version 2>/dev/null | awk '{print $1}') || return 0
    latest=$(curl -fsSL --max-time 3 "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_${arch}.json" 2>/dev/null \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])' 2>/dev/null) || return 0
    [[ -n "$installed" && -n "$latest" && "$installed" != "$latest" ]] || return 0
    echo "agy: $installed installed, $latest available — run ./rebuild.sh to update" >&2
}

check_codex() {
    local installed latest
    installed=$(podman run --rm "$IMAGE" codex --version 2>/dev/null | awk '{print $2}') || return 0
    latest=$(curl -fsSL --max-time 3 https://registry.npmjs.org/@openai/codex/latest 2>/dev/null \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])' 2>/dev/null) || return 0
    [[ -n "$installed" && -n "$latest" && "$installed" != "$latest" ]] || return 0
    echo "codex: $installed installed, $latest available — run ./rebuild.sh to update" >&2
}

check_node_base() {
    local local_digests remote_digests arch d
    # podman records both the multi-arch index digest and the per-arch manifest digest
    # in RepoDigests when an image is pulled via tag. The index gets re-pushed whenever
    # any architecture (or attestation manifest) changes, so matching the index digest
    # alone warns even when the host-arch image is unchanged. Compare the host-arch
    # manifest digest — the only bytes a rebuild here would pull — and also accept an
    # index-digest match in case RepoDigests lacks the per-arch entry.
    case "$(uname -m)" in
        x86_64)  arch=amd64 ;;
        aarch64) arch=arm64 ;;
        *)       arch=$(uname -m) ;;
    esac
    local_digests=$(podman image inspect node:lts-bookworm-slim --format '{{range .RepoDigests}}{{.}} {{end}}' 2>/dev/null) || return 0
    remote_digests=$(curl -fsSL --max-time 3 https://hub.docker.com/v2/repositories/library/node/tags/lts-bookworm-slim 2>/dev/null \
        | python3 -c "
import json, sys
d = json.load(sys.stdin)
print(next((i['digest'] for i in d['images'] if i['architecture'] == '$arch'), ''), d['digest'])
" 2>/dev/null) || return 0
    [[ -n "$local_digests" && -n "$remote_digests" ]] || return 0
    for d in $remote_digests; do
        [[ "$local_digests" == *"@$d"* ]] && return 0
    done
    echo "node base: newer image available on registry — run ./rebuild.sh to update" >&2
}

check_host_paths() {
    [[ -d "$HOME/.gemini" ]] \
        || echo "warning: $HOME/.gemini not found — run 'agy login' on the host first" >&2
    [[ -d "$HOME/.config/gh" ]] \
        || echo "warning: $HOME/.config/gh not found — run 'gh auth login' on the host first" >&2
    [[ -d "$HOME/.config/bluesky" ]] \
        || echo "warning: $HOME/.config/bluesky not found — bluesky config will not be mounted in the container" >&2
    [[ -d "$HOME/.config/deviantart" ]] \
        || echo "warning: $HOME/.config/deviantart not found — deviantart config will not be mounted in the container" >&2
    [[ -d "$HOME/.config/google" ]] \
        || echo "warning: $HOME/.config/google not found — google config will not be mounted in the container" >&2
    [[ -f "$HOME/.gitconfig" ]] \
        || echo "warning: $HOME/.gitconfig not found — set user.name/user.email on the host first" >&2
    [[ -d "$HOME/.ssh" ]] \
        || echo "warning: $HOME/.ssh not found — git over SSH will not work in the container" >&2
    [[ -d /data/littlebrain ]] \
        || echo "warning: /data/littlebrain not found on host — littlebrain DBs will not be mounted in the container" >&2
}

# Start (or reuse) an ssh-agent on a fixed socket path and load the key, so the
# container can be given the agent SOCKET instead of the private key itself.
# The agent signs challenges on request but has no protocol message for
# exporting a key, so code running in the container can authenticate as us
# while the container lives, but cannot steal the credential. A fixed path
# (rather than ssh-agent's random /tmp/ssh-XXXX/agent.NNN) means one agent is
# shared by every container run and every terminal window.
#
# This runs on the host, not in the container: the Windows OpenSSH agent is a
# named pipe, which cannot be bind-mounted into podman, so WSL needs its own.
# Soft-fail throughout — GitHub is HTTPS/PAT and does not need SSH at all, so a
# missing agent must not stop the container from starting.
setup_ssh_agent() {
    local rc=0
    [[ -f "$HOME/.ssh/id_ed25519" ]] || return 0
    export SSH_AUTH_SOCK="$HOME/.ssh/agent.sock"
    # ssh-add -l: 0 = agent has keys, 1 = agent up but empty, 2 = no agent reachable
    ssh-add -l >/dev/null 2>&1 || rc=$?
    if [[ $rc -eq 2 ]]; then
        rm -f "$SSH_AUTH_SOCK"   # clear a stale socket left by a dead agent
        ssh-agent -a "$SSH_AUTH_SOCK" >/dev/null 2>&1 || {
            echo "warning: could not start ssh-agent — git over SSH will not work" >&2
            unset SSH_AUTH_SOCK; return 0
        }
        rc=1
    fi
    if [[ $rc -eq 1 ]]; then
        # Prompts for the key passphrase on this terminal, once per agent
        # lifetime. Needs a tty: run non-interactively (cron, a wrapper script)
        # ssh-add falls back to SSH_ASKPASS and fails with
        # "ssh_askpass: exec(/usr/bin/ssh-askpass): No such file or directory".
        ssh-add "$HOME/.ssh/id_ed25519" || \
            echo "warning: key not loaded — git over SSH will not work this run" >&2
    fi
}

check_claude_code
check_agy
check_codex
check_node_base
check_host_paths
setup_ssh_agent

podman build -q -t "$IMAGE" .

# Optional mounts: only bind host paths that exist, so the container still
# starts on hosts without them (rootless podman cannot create missing
# host-side mount sources).
extra_mounts=()
[[ -d "$HOME/.gemini" ]] && extra_mounts+=(-v "$HOME/.gemini:/home/roby/.gemini")
[[ -d "$HOME/.config/bluesky" ]] && extra_mounts+=(-v "$HOME/.config/bluesky:/home/roby/.config/bluesky:ro")
[[ -d "$HOME/.config/deviantart" ]] && extra_mounts+=(-v "$HOME/.config/deviantart:/home/roby/.config/deviantart:ro")
[[ -d "$HOME/.config/google" ]] && extra_mounts+=(-v "$HOME/.config/google:/home/roby/.config/google:ro")
[[ -d /data/littlebrain ]] && extra_mounts+=(-v /data/littlebrain:/data/littlebrain)
# WSL2 GPU / CUDA passthrough: exposes the host Windows NVIDIA driver via
# /dev/dxg and /usr/lib/wsl (lib + drivers) without needing nvidia-ctk/CDI.
if [[ -c /dev/dxg && -d /usr/lib/wsl ]]; then
    extra_mounts+=(
        --device /dev/dxg
        -v /usr/lib/wsl:/usr/lib/wsl:ro
        -e LD_LIBRARY_PATH=/usr/lib/wsl/lib
    )
fi
# Git over SSH, for Bitbucket and tangled.org (GitHub is HTTPS/PAT via the gh
# credential helper and needs no key). The private key is deliberately NOT
# mounted: only the agent socket goes in, so nothing in the container can read
# the key. known_hosts and config are needed as files — config carries the
# tangled.org Host block whose User is our DID, without which those remotes
# cannot resolve a username.
[[ -S "${SSH_AUTH_SOCK:-}" ]] && extra_mounts+=(
    -v "$SSH_AUTH_SOCK:/ssh-agent" -e SSH_AUTH_SOCK=/ssh-agent)
[[ -f "$HOME/.ssh/known_hosts" ]] && extra_mounts+=(
    -v "$HOME/.ssh/known_hosts:/home/roby/.ssh/known_hosts:ro")
[[ -f "$HOME/.ssh/config" ]] && extra_mounts+=(
    -v "$HOME/.ssh/config:/home/roby/.ssh/config:ro")

exec podman run --rm -it \
    --userns=keep-id \
    -v /mnt/c/work:/work \
    -v "$VOLUME":/home/roby \
    -v "$HOME/.claude":/home/roby/.claude \
    -v "$HOME/.config/gh":/home/roby/.config/gh:ro \
    -v "$HOME/.gitconfig":/home/roby/.gitconfig.host:ro \
    "${extra_mounts[@]}" \
    -w /work \
    "$IMAGE"
