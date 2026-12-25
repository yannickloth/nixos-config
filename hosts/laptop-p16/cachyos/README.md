# CachyOS host tuning for Strata (laptop-p16)

laptop-p16 runs **CachyOS + standalone home-manager** (`users/flake.nix`), so
the NixOS system modules do not apply here. One engine requirement and one
disabled reservation therefore live in `/etc`:

- **No hugetlb pool**: the served model is NemoChonk (`strata-nemochonk`),
  whose host tier pins experts through `cudaHostAlloc`, not `MAP_HUGETLB`.
  `99-strata-hugepages.conf` explicitly sets `vm.nr_hugepages = 0` so the 44 GiB
  (22528 pages) the main engine once reserved for its Swift 1.5 /
  Qwen3.8-Flash-Next expert arena returns to normal RAM.
- **Unlimited `RLIMIT_MEMLOCK`** for nicky's shells and for the systemd user
  manager, for the CUDA host allocations that pin the model's RAM. The strata
  user unit already sets `LimitMEMLOCK=infinity` (`packages/strata/home.nix`),
  but that is capped by the user manager's inherited 8 MiB without the drop-in.

Install (needs root, **once per CachyOS install** — not per boot, not per
`home-manager switch`):

```sh
sudo ./install.sh
```

The script *copies* into `/etc`, and nothing applies these files automatically:
`home-manager switch` never touches `/etc`, which is exactly why the script
exists (on CachyOS no NixOS module declares this state). The copies persist
across reboots and package updates, so re-run it only after you edit one of the
files in this directory. To see whether the host still matches the repo (no root
needed, exits non-zero when stale):

```sh
./install.sh --check
#   ok       /etc/sysctl.d/99-strata-hugepages.conf
#   MISSING  /etc/firefox/policies/policies.json
```

A comment-only edit shows up as `DIFFERS` too; re-running is idempotent. On
CachyOS this whole directory is transitional — after the migration to NixOS
these four files are declarative (`boot.kernel.sysctl`,
`security.pam.loginLimits`, `programs.firefox.policies`, and
`hosts/laptop-p16/data-volume.nix` for `/data`).

Then **reboot** (or re-login). The sysctl file keeps the hugetlb pool at zero
at boot and `install.sh` also sets it to zero live; the memlock limit needs the
next login/reboot. Verify:

```sh
grep HugePages_Total /proc/meminfo          # 0
ulimit -l                                   # unlimited
```

### Swappiness (Strata's cold load)

The engine's cold load faults in model file pages and `mlock`s them while the
desktop shares the 125 GiB. A high `vm.swappiness` (CachyOS's stock value is 100-150) spends
that time compressing anonymous pages into zram instead of dropping file
cache. The live cold load ran ~869 s here versus ~116 s on server-nike
(measured 2026-11-22); part of the gap is that reclaim work, part is the
/data drive's read rate. Keep it low:

```sh
sudo sysctl -w vm.swappiness=10            # persist in /etc/sysctl.d/99-*.conf
```

Note: a value already set in `/etc/sysctl.d/99-performance.conf` can be
overwritten at runtime by a zram/swap setup service, so re-check after a
reboot with `sysctl -n vm.swappiness`.

The NixOS host config in `hosts/laptop-p16/` (`hardware-configuration.nix`,
`laptop-p16.nix`) keeps the equivalent settings for the day this laptop is
reinstalled with NixOS; nothing in the shared home-manager modules depends on
which of the two is in use.

This directory also carries the **Firefox policy** for the pacman browser, for
the same reason (no NixOS module runs here to declare it): see
[Firefox policies](#firefox-policies-policiesjson) below.

### Firefox policies (`policies.json`)

The browser on this host is the **pacman** package (`/usr/lib/firefox/firefox`,
the one the KDE menu entry launches), not the Nix one: `programs.firefox` in
`users/nicky/nicky-hm.nix` is gated on `!commonHm.isCachyOS`. The Nix firefox
tracks the flake's nixpkgs rather than pacman's, so it fell behind (160.0.1
while the profiles were at 162.0) while `~/.nix-profile/bin` comes first in
`PATH` — plain `firefox` then refused to start any profile at all.

A Firefox *policy* is installation-wide and cannot be set per user, so the one
nicky's config used to carry (`StartDownloadsInTempDirectory`) is installed for
the pacman browser instead:

```sh
install -Dm644 policies.json /etc/firefox/policies/policies.json
```

`install.sh` above does this. It applies to every profile of every user on the
machine — `nicky` (1000) and `aeiuno` (1001) are the only accounts here — and
is picked up on the next Firefox start; `about:policies` shows it as active.
The kids have no account on CachyOS (their home-manager configs are NixOS-only),
so `users/kid-firefox-policies.nix` is deliberately *not* merged in: locking DoH
to the family filter and disabling Firefox Home machine-wide would apply to
nicky and aeiuno too.

### Why `fuse3` is not in nicky's `home.packages`

Unmounting a FUSE mount needs `CAP_SYS_ADMIN`, so only a *setuid* helper can do
it, and nothing installed from the Nix store ever is. On CachyOS
`~/.nix-profile/bin` precedes `/usr/bin` in `PATH`, so a Nix `fusermount3`
shadowed the setuid `/usr/bin/fusermount3` and every unmount returned
`EPERM`. On 2026-12-13 that coincided with `profile-sync-daemon` 7.04 → 8.0
(which switched from copying profiles into RAM to `fuse-overlayfs`) and left
the Firefox profiles half-torn-down: psd could not unmount its overlays,
"detached lazily", hit its 90 s stop timeout and was killed mid-restore.

Each OS now provides the privileged helper and the nestor-mount unit names it
directly (`/usr/bin/fusermount3` here, `/run/wrappers/bin/fusermount3` on
NixOS). Verify on this host with:

```sh
which -a fusermount3        # /usr/bin/fusermount3 only
ls -l /usr/bin/fusermount3  # -rwsr-xr-x root root
```

## nix-serve cache (nicky user service)

The peer Nix cache the other laptops substitute from (`roles/nix.nix` lists
`http://laptop-p16:5000/`) is a **nicky user service**
managed by the standalone home-manager deployment (`users/nix-serve.nix`);
the NixOS `services/nix-serve.nix` system unit does not apply on CachyOS. It
starts at login and keeps running after logout because the orca-server
activation (`packages/orca/home.nix`) enables lingering for nicky.

The signing key needs no manual setup: `secrets/nix-cache-laptop-p16.key.age`
is encrypted to the `host-laptop-p16` key (for a future NixOS reinstall)
**and** `user-nicky`, so home-manager's agenix module decrypts it on every
switch with nicky's user identity `~/.ssh/agenix_nicky` (distributed by
`services/ssh-user-keys.nix`; the same mechanism the opencode provider keys
use on this host). Without the key the cache would serve unsigned narinfos
that peers (`require-sigs`, the default) ignore.

Apply and verify:

```sh
home-manager switch --flake ~/code/nixos-config/users#nicky
systemctl --user status nix-serve
curl -s http://127.0.0.1:5000/nix-cache-info
# from a peer laptop (xps/hera):
curl -s http://laptop-p16:5000/nix-cache-info
```

## /data automount (`automount-data.sh`)

`/data` is a second LUKS volume (`nvme0n1p1`, btrfs, fs UUID
`fbaa1e9e-…`). Its `/etc/fstab` line carries `nofail` but nothing opened the
LUKS container at boot, so the mapper never appeared and the volume came back
only after a manual `cryptsetup open` + `mount` with the passphrase.

That is tolerable for a Steam library and fatal for podman: Unsloth Studio's
container keeps its graphroot at `/data/containers/nicky`
(`packages/unsloth-studio/container.nix`, option `podmanStorageRoot`), and
`storage.conf` is user-wide — with `/data` missing, every `podman` command
fails, not just the Studio unit.

`automount-data.sh` fixes it, idempotently and with root:

```sh
sudo ./automount-data.sh
```

It creates `/etc/luks/data.key` (0400, root), enrols it as an additional LUKS
key (the passphrase slot stays as the recovery path), adds an
`/etc/crypttab` line so `systemd-cryptsetup` unlocks at boot, and adds
`x-systemd.automount` to the fstab line so a late unlock still resolves on
first access. It does **not** replace the passphrase: keep it.

Verify after the next boot:

```sh
systemctl status data.automount data.mount
df -h /data
```

### The same volume on NixOS

`/etc/crypttab` and `/etc/fstab` on NixOS are generated, so the script must not
edit them there. `hosts/laptop-p16/data-volume.nix` declares both instead, and
the script drops to `--key-only` by itself when it finds `/etc/NIXOS`: it then
does only the part NixOS cannot do declaratively — generate the keyfile and add
it to a LUKS keyslot:

```sh
sudo ./automount-data.sh --key-only
```

The keyfile path is the same on both installs (`/etc/luks/data.key`), so the
file migrated from the CachyOS install keeps working; a fresh NixOS install
re-enrols the key once with the existing passphrase. The key is deliberately
not a Nix store path: `environment.etc` would copy it into `/nix/store`
world-readable.

