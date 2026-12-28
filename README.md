# ccontainer

A container to run Claude Code, Google Antigravity CLI (`agy`) and OpenAI Codex CLI with permission prompts off while keeping the host protected. Targets Windows + WSL2 + podman.

Bundles Claude Code, Antigravity CLI, Codex CLI, plus the usual dev utilities (see `Containerfile`). The container launches zsh with these aliases (defined in `zshrc`), safe-ish because the container is the sandbox. Don't run them on your host.

| Tool | Continue last session | New session |
|---|---|---|
| Claude Code | `ccc` | `ccn` |
| Antigravity | `aaa` | `aan` |
| Codex | `ddd` | `ddn` |

For a first Codex login inside the container, use `codex login --device-auth`.

## Prereqs (on the WSL host)

- `gh auth login`
- `systemctl --user start podman.socket`
- A working tree at `/mnt/c/work` (or edit `run.sh`)

## Use

```sh
./run.sh
```

Auto-builds `ccontainer:latest` on first run. Then `ccc` inside.

## What persists

- `/work` ← host `/mnt/c/work` (your code)
- `~/.claude`, `~/.gemini`, `~/.config/gh`, `~/.config/bluesky`, `~/.config/deviantart`, `~/.config/google` (read-only) ← bind-mounted from host (plus `~/.ssh/known_hosts` and `~/.ssh/config` read-only — see Git over SSH)
- `/dev/dxg` and `/usr/lib/wsl` (read-only) ← WSL2 GPU / CUDA passthrough (when present)
- everything else in `/home/roby` ← podman volume `ccontainer-home`

Container itself is `--rm`.

## Git over SSH

Only Bitbucket and tangled.org use SSH. GitHub goes over HTTPS with a PAT supplied by the `gh` credential helper, riding in on the read-only `~/.config/gh` mount — no key involved.

**The private key is never mounted.** `run.sh` starts (or reuses) an `ssh-agent` on the host at `~/.ssh/agent.sock`, loads the key once — prompting for the passphrase on that terminal — and bind-mounts only the *socket* into the container. The agent signs authentication challenges on request but has no protocol message for exporting a key, so code running in the container can push as you while the container lives, yet cannot steal the credential. Compromise recovery is "stop the container", not "rotate the key everywhere".

`known_hosts` and `config` are mounted read-only as individual files. `config` matters: it carries the tangled.org `Host` block whose `User` is the account DID, without which those remotes cannot resolve a username.

Notes:

- The agent runs in **WSL**, not Windows. The Windows OpenSSH agent is a named pipe, which podman cannot bind-mount; bridging it would need `npiperelay.exe` + `socat`. Windows Git and VS Code can keep using the Windows agent independently.
- One agent is shared by every container run and terminal window, because the socket path is fixed. It dies on `wsl --shutdown`, after which the next `./run.sh` prompts once more.
- `known_hosts` being read-only means ssh cannot record an unseen host. Connect once from the WSL host first and it propagates through the mount.
- Harden further with `ssh-add -t 3600` (keys expire) or `ssh-add -c` (confirm every signature; needs an askpass helper, awkward on headless WSL).

## Windows Terminal profile

To add the container to the Windows Terminal dropdown, open **Settings → JSON** (`Ctrl+Shift+,`) and add this to the `profiles.list` array:

```json
{
    "name": "ccontainer",
    "commandline": "wsl.exe -d Ubuntu -- /mnt/c/work/ccontainer/run.sh",
    "icon": "🐳",
    "startingDirectory": "C:\\work"
}
```

Change the `-d Ubuntu` distro name if yours differs (`wsl -l` to check).
