# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A small sandboxed dev container for running Claude Code, Google Antigravity CLI (`agy`) and OpenAI Codex CLI on Windows/WSL2 via podman. The image bundles `claude-code`, `agy`, `codex`, `zsh`, `gh`, `git`, `uv`, `just`, `ripgrep`, and Node.js (current LTS, via the `node:lts-bookworm-slim` base). The container launches zsh. `ccc`/`ccn` run Claude Code, `aaa`/`aan` run `agy` and `ddd`/`ddn` run Codex, all with permission prompts off (first of each pair continues the last session). The aliases live in the repo's `zshrc`.

There is no application code here, no test suite, and no language toolchain to set up. Edits land in `Containerfile`, `zshrc`, `zshenv`, `run.sh`, or `rebuild.sh`.

## Common commands

- Build + run: `./run.sh` — runs a plain `podman build` (cache-heavy, near-instant once warm) and then `podman run` with all bind mounts. Before building it does four soft version checks and prints a warning if newer versions exist: installed `claude-code` vs the npm registry, installed `agy` vs the Antigravity release manifest, installed `codex` vs the npm registry, and the local `node:lts-bookworm-slim` digest vs Docker Hub. The checks never mutate anything — `./rebuild.sh` is what acts on them.
- Force a fresh image: `./rebuild.sh` — does an explicit `podman pull docker.io/library/node:lts-bookworm-slim` and then `podman build --no-cache`. The separate pull replaces the build's old `--pull=newer`, which in podman 4.9.x could silently no-op on a re-pushed tag and leave the build on a stale cached base; the explicit fully-qualified pull always queries the registry and fails loudly if it can't reach docker.io. Use this when a check warns about a stale claude-code or node base, or after non-trivial `Containerfile` edits.
- Build image manually: `podman build -t ccontainer:latest .`
- Reset persistent home: `podman volume rm ccontainer-home`

## Architecture notes that are not obvious from one file

Ten host paths are shared into the container (plus a forwarded ssh-agent socket, which is not a file you edit), and changes to anything under the writable ones are real edits to host state:

- `/mnt/c/work` → `/work` (the WSL view of the Windows `C:\work` directory; this is the working tree)
- `$HOME/.claude` → `/home/roby/.claude` (Claude Code config + memory; shared with the host's Claude Code)
- `$HOME/.gemini` → `/home/roby/.gemini` (Antigravity CLI config, skills, auth; shared with the host's `agy`, mounted when present)
- `$HOME/.config/gh` → `/home/roby/.config/gh` read-only (gh auth; do `gh auth login` on the host first — re-auth must happen on the host)
- `$HOME/.config/bluesky` → `/home/roby/.config/bluesky` read-only (Bluesky config; mounted when present)
- `$HOME/.config/deviantart` → `/home/roby/.config/deviantart` read-only (DeviantArt config; mounted when present)
- `$HOME/.config/google` → `/home/roby/.config/google` read-only (Google config; mounted when present)
- `$HOME/.gitconfig` → `/home/roby/.gitconfig.host` read-only (host git identity)
- `$HOME/.ssh/known_hosts` → `/home/roby/.ssh/known_hosts` read-only (host key trust; read-only means ssh cannot record a new host from inside)
- `$HOME/.ssh/config` → `/home/roby/.ssh/config` read-only (needed for the tangled.org `Host` block, whose `User` is the account DID)
- `/usr/lib/wsl` → `/usr/lib/wsl` read-only + `--device /dev/dxg` (WSL2 GPU / CUDA passthrough, mounted when present; `/etc/profile.d/wsl-gpu.sh` adds `/usr/lib/wsl/lib` to `PATH` and refreshes `ldconfig` so `nvidia-smi` and `libcuda.so.1` work without needing `nvidia-ctk`/CDI)

The rest of `/home/roby` lives in a named podman volume `ccontainer-home`, so shell history, npm caches, and similar persist across `--rm` runs without leaking into the host home.

`~/.zshrc` is in the volume, which keeps its own copy of the home directory across rebuilds, so the image does not ship one. Instead `zshenv` (appended to `/etc/zsh/zshenv`) adds `source /etc/ccontainer/zshrc` to `~/.zshrc` if it is missing. zsh does not read `~/.bashrc`; per-user environment belongs in `~/.zprofile` (not `~/.zshenv`, because `/etc/profile` resets `PATH` afterwards).

Codex config and login (`~/.codex`) stay in the volume; they are not shared with the host.

Git identity + auth wiring spans the Containerfile and `run.sh`. On login, `/etc/profile.d/gitconfig-init.sh` (written during the image build) generates `~/.gitconfig` if one doesn't already exist in the volume: it `[include]`s the read-only host `.gitconfig.host` , overrides the credential helper to `!gh auth git-credential`, and forces LF line endings (`core.autocrlf = false`, `core.eol = lf`) regardless of the host setting. The effect is that `git push` inside the container reuses the host `gh` token (via the read-only `~/.config/gh` mount) without needing a separate credential setup. If the wiring looks wrong, deleting `~/.gitconfig` from the `ccontainer-home` volume will cause it to be regenerated on next login.

UID alignment uses `--userns=keep-id` plus a `roby` user created at uid 1000 in the image. The Containerfile deletes the default `node` user before creating `roby` to free uid 1000. If the host user is not uid 1000, file ownership on the bind mounts will look wrong. `roby` has passwordless `sudo` inside the container — fine because the container is `--rm` and unprivileged on the host, but it means anything inside can install packages or write to `/etc`.

## Supply-chain hardening (npm)

`/usr/local/etc/npmrc` is baked into the image with `ignore-scripts=true` after the bootstrap installs (npm reads its global config from `${prefix}/etc/npmrc`, and the prefix here is `/usr/local`, so `/etc/npmrc` would be silently ignored; check with `npm config get ignore-scripts`), so every subsequent `npm install` and `npx` inside the container skips `pre/post install` lifecycle hooks by default. This is the standard defense against the Shai-Hulud-class self-propagating npm worms (first observed Sep 2025; Mini Shai-Hulud hit `@tanstack/*`, Mistral AI, UiPath, etc. in May 2026), which detonate their payload from a poisoned package's `postinstall` (v1) or `preinstall` (v2) hook the moment `npm install` or `npx <pkg>` touches the package. The two bootstrap installs run *before* the npmrc is written: the npm self-upgrade adds `--ignore-scripts` for belt-and-braces, and the `@anthropic-ai/claude-code` install passes `--allow-scripts=@anthropic-ai/claude-code` so its legitimate postinstall (which swaps the placeholder stub for the platform-native binary) can run. The explicit allowlist flag is required since npm 12, which blocks install-time lifecycle scripts by default (warning only, no error) unless the package is named in `allow-scripts` — the old install-before-npmrc ordering alone no longer suffices. The host mirrors this protection with `ignore-scripts=true` in `~/.npmrc`. If a package genuinely needs its install hook (rare — usually a native-module dep), pass `--ignore-scripts=false` per command after auditing the source.

Git over SSH deliberately does **not** mount the private key, because `:ro` blocks writes but not reads — a mounted key could be read and exfiltrated by anything running in the container, which is precisely the Shai-Hulud payload. Instead `setup_ssh_agent` in `run.sh` starts an agent on the host at `~/.ssh/agent.sock` and bind-mounts only that socket. The agent signs on request and cannot export a key, so a compromised container can push as the user while it runs but cannot keep the credential. The agent must run in WSL, not Windows: the Windows OpenSSH agent is a named pipe and podman can only bind-mount a Unix socket. GitHub is outside this entirely — its remotes are all HTTPS with a PAT through the `gh` credential helper, so no GitHub SSH key exists to steal.

`run.sh` and `rebuild.sh` inherit this protection structurally — both rebuild from `Containerfile`, so the `/usr/local/etc/npmrc` is recreated on every image build. `rebuild.sh --no-cache` is the way to confirm the layer rebuilds cleanly after editing the hardening.

## Things to keep in mind when editing

- `Containerfile` runs as root until the final `USER roby`. Anything that needs to land in `roby`'s home must either run after that line or be placed in `/etc/skel` / a shared location.
- Claude Code's auto-updater is off (`ENV DISABLE_AUTOUPDATER=1`) because `/usr/local` is root-owned and the container is `--rm`. Updates come from `./rebuild.sh`, prompted by the `run.sh` version check.
- `run.sh` uses `set -euo pipefail` and `exec podman run --rm -it ...`; the container is ephemeral by design — only `ccontainer-home` and the bind mounts survive.
- The `ccontainer-home` volume has its own `/home/roby/.ssh`, which can hold files that compete with the mounts — a leftover keypair was found there in Oct 2026, generated inside an earlier container session. Mounting individual files into that directory also makes podman create empty placeholder files in the volume for any mount target that does not exist. When reasoning about what SSH sees inside the container, check the volume as well as the mounts: `podman run --rm -v ccontainer-home:/h ccontainer:latest ls -la /h/.ssh`.
- `.claude/settings.local.json` is a permission allowlist for Claude Code running on the host against this directory; it is not consumed by the container build.
