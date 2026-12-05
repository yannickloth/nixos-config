# Infolead NixOS configuration

## Flake
The config uses the nix flake feature.

### Update

To update packages
1. Inside the root directory of this project, run `nix flake update`. This will update the `flake.lock` file.
2. In the same directory, run `sudo nixos-rebuild switch --flake ./`. This will automatically detect the flake and use the flake feature. (TODO: check whether the --upgrade has any impact when the config is a flake). (TODO adapt the command with the parameters to specify another location of the config files if they are not inside `/etc/nix`).

Et voilà!

## Family shared folders & permissions

- Steam games — each account has its own library: `~/.local/share/Steam` on the
  laptops and server-nike, `/data/steam/<your-name>` on desktop-leto, whose
  second disk is the game volume
  (`games/steam.nix`); Proton needs a per-user Wine prefix, so a library
  cannot be shared between accounts, so duplicate installs are accepted - that
  is how Steam is meant to be used. btrfs deduplication (`roles/bees.nix`)
  collapses the duplicate data to one physical copy: a space saving, not a
  condition of the layout. It runs offline and collapses only byte-identical
  extents, so the volume budget is the accounts’ **unique** bytes (their chosen
  libraries are 130-150 GiB each, before dedup). The legacy `/steamlib`
  subvolume (laptop-xps only — desktop-leto has none) can be deleted once every
  account has reinstalled its games.
- `/sync` — Syncthing data (`services/syncthing/`): parents only; kids
  blocked by default, per-folder `kids`-group ACL whitelist later.
- `/filedrop` — family drop folder (`users/filedrop.nix`): all accounts
  read-write (no sticky bit), `~/filedrop` symlink in every home, plus a
  `filedrop` Samba share (`services/samba.nix`).

## Secrets

Secrets are managed with **agenix** (age-encrypted files committed to git).
Encrypted `.age` files live in `secrets/`; the recipient SSH public keys are
listed in `secrets.nix`. Private keys stay on each machine (backed up in
KeePassXC). See `secrets-structure/README.md` for the full workflow (key
inventory, editing, new-host bring-up, rekey, backup).

### CIFS

CIFS **client** mounts each use their own credentials file under `secrets/cifs/`
(see `secrets-structure/README.md`). For the nestor mount, provision the
credentials as an agenix secret that decrypts to `/etc/nixos/cifs/nestor.secrets`
(read by `services/cifs-nestor.nix`):

```ini
username=xxx
password=xxx
```

> Samba **server** shares (`services/samba.nix`) authenticate each client with
> its own OS account (`"valid users"` per share + `smbpasswd`); the CIFS
> credentials files above are only for mounting remote shares.

### Syncthing

Syncthing runs as a single system service on every host (`services/syncthing/`),
syncing all 37 folders (see `services/syncthing/pool.nix`) to nestor and the
other laptops as replication / closest-to-backup. Each host only sets
`services.syncthing.self` to its device name; folders, devices and per-host
identity are derived automatically.

- **Data**: `/sync` (group `syncthing` = nicky + aeiuno; kids blocked)
- **Web UI**: `http://<host>:8384`, single shared login — username set via the
  `services.syncthing.guiUser` option (default `nicky`), password decrypted from
  `secrets/syncthing-gui-password.age` to `/etc/secrets/syncthing-gui-password`
- **Device identity**: cert/key decrypted from
  `secrets/syncthing/<host>/*.age` to `/etc/nixos/secrets/syncthing/<host>/` by
  agenix. Device **IDs** are committed in `pool.nix`; the private **cert/key**
  are committed only as encrypted `.age` files. Back the host's SSH key up in
  KeePassXC so a fresh host keeps its device ID stable.

### AI chat and LLM provider keys

The local chat UI is Unsloth Studio (`http://localhost:8888`; per-user module
`packages/unsloth-studio/home.nix`, one instance per machine that enables it -
laptop-hera, laptop-p16, laptop-xps and server-nike, run as nicky; desktop-leto
disables it).

opencode talks to OpenAI-compatible providers. Base URLs and models are kept in
git (`users/opencode.nix`); API keys are decrypted by agenix from
`secrets/opencode-keys.env.age` to `/etc/secrets/opencode-keys.env`, and the
home-manager activation materializes them as per-provider key files (see
`secrets-structure/README.md`):

| Provider | Base URL |
| --- | --- |
| DeepSeek | `https://api.deepseek.com` |
| Kimi for Coding | `https://api.kimi.com/coding/v1` |
| Hetzner AI | `https://inference.hetzner.com/api/v1` |
| z.ai / GLM | `https://api.z.ai/api/coding/paas/v4` |
| Unsloth Studio (local) | `http://127.0.0.1:8888/v1` |
| Cheaper Inference | `https://api.cheaperinference.com/v1` |

The z.ai key may be stored in `OPENAI_API_KEYS` under either the coding-plan
URL or the general `https://api.z.ai/api/paas/v4/` URL; both resolve to the
same key file.


## External resources used for this config

### nixos-hardware

The project https://github.com/NixOS/nixos-hardware is used as a channel to provide specific config for hardware devices.

