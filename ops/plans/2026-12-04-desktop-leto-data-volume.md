# desktop-leto: second disk mounted at /data, game libraries on it

- **Date:** 2026-12-04
- **Status:** **applied on desktop-leto, and the boot path has now run once.**
  Generation 24 (2026-12-05 11:41) is live: `/data` mounted from
  `luks-af4c506e-…` at `subvolid=5`, `/data/steam` and `/data/lutris` are real
  subvolumes (inode 256), `/data/shared` is a plain dir, the per-account dirs
  exist, no `postgresql*` unit, no Studio user unit. Stage 2 was first run as
  a **switch** with `/data` pre-mounted (the plan's no-reboot variant), and
  the machine then REBOOTED into generation 24 on 2026-12-07 08:54:07 (kernel
  `btime`; the symlinks re-pointed at 08:55:55 during stage-2 activation) -
  the organic first run of the documented boot route (preparer, `data.mount`,
  tmpfiles `v` at boot) with generation 24's pre-round-20-shape units. **What
  is NOT yet validated is a boot with the CURRENT units** (the round 20/22
  edges): validate as `sudo nixos-rebuild boot --flake .#desktop-leto` +
  reboot (plan §5 items 5-7), not with another switch.
- **Scope:** `hosts/desktop-leto/` (new `data-volume.nix`), `roles/bees.nix`,
  `services/postgresql.nix` + `services/postgresql-enable.nix`,
  `environments/family-host.nix`, `games/steam.nix`, `users/nicky/nicky-hm.nix`,
  `users/readmes/`, `scripts/data-volume-prepare.sh`, `scripts/data-volume-verify.sh`.
- **Method:** every claim below was measured on desktop-leto or read from the
  pinned nixpkgs of this flake (rev `f68407657ad2`, 26.05,
  `/nix/store/7a1qazqnjxksfsambziwvyjpycngmyw6-source`). Citations use that tree.
  An independent audit (`software-config-auditor`) reviewed the whole change; its
  findings are recorded in §6.

---

## 1. Goal

The spare 465 GiB spindle becomes the family game volume: always mounted, not
unmountable by non-admins, declared in the config (so `nixos-generate-config`
cannot drop it), with per-user Steam libraries exactly as standard Steam does it -
the same game may be installed by two accounts (owner's decision, 2026-12-05: "steam
libs will be per-user, as by standard steam, and if that needs duplicate installs,
then so be it").
Four accounts play on this box: nicky, aeiuno, sven, aaron.

## 2. Reality on the target (measured)

| Item | Value | Source |
|---|---|---|
| Disk | `/dev/sda` 465.8 GiB, 7200 RPM, CMR; `sda1` = `crypto_LUKS`, header UUID `af4c506e-4f7f-411d-a678-6f8097104daf` | `lsblk`, `blkid` |
| Inner filesystem | btrfs, UUID `c93aa488-919b-467c-87eb-582a12abfa17`, label `data` | `blkid` |
| `/data` today | plain directory on the root filesystem (0755 root), **not a mount**, holding live service data | `findmnt /data`, `ls -ld /data/*` |
| `/data/postgres/18` | live PostgreSQL 18 cluster: `postgresql.service` active, listening `0.0.0.0:5432`; databases `postgres` + `nicky` (no tables), templates, **no `litellm` database**; no client connection on port 5432 when measured. The data directory is the configured `/data/postgres/18` itself (pinned `services/databases/postgresql.nix:764` exports `PGDATA = cfg.dataDir`); its size is unreadable without root (0700 `postgres`) | `systemctl`, `ss -ltnp`, `psql` |
| — `/data/unsloth`, `/data/containers` | empty (subvolumes of the *root* filesystem, created by tmpfiles `v`) | `ls -la`, `btrfs` |
| nicky's user cluster | `~/.local/share/postgresql/18` initialized by `initdb --auth=trust`, its units enabled by `default.target`, and its `logfile` ends with "could not bind IPv4 address 127.0.0.1: Address already in use" / "database system is shut down": the system cluster owns 5432 | `~/.local/share/postgresql/18/logfile`, `default.target.wants/` |
| Studio here | enabled and running for nicky (container backend, `:8888`), no models | `systemctl --user`, code |
| Root filesystem | 1.9 TiB, 827 GiB free | `df -h /` |
| RAM / swap | 15 GiB; `free -h` at two points: 1.5 GiB available with 23 GiB of 24 GiB swap in use, 10 GiB available with 4.8 GiB in use | `free -h` |
| Initrd | systemd stage 1 (`boot.initrd.systemd.enable` = true, the default) | pinned `system/boot/systemd/initrd.nix:195-196` |
| `/` mount shape | `subvolid=5,subvol=/` (the btrfs fs-tree root) | `/proc/mounts` |

## 3. Claims that decided the design

| Claim | Verdict | Evidence |
|---|---|---|
| `btrfs.subvolumes."data"` creates subvolumes | **no such option** | eval error; absent from the pinned `nixos/modules` |
| nixpkgs creates a `fileSystems` mount point | **no** | pinned `tasks/filesystems.nix` renders only the fstab text (`:498`) |
| One Steam library shared by several Linux users | **no, Proton breaks** | Wine refuses a prefix not owned by the running user (`steamapps/compatdata/<appid>/pfx`), ValveSoftware/Proton#4820; no supported per-user `compatdata` |
| `subvol=@` is safe on this disk | **no** | it exists only if an installer named a subvolume `@` (btrfs(5)) |
| `subvolid=5` exists on every btrfs and shows all subvolumes | yes | btrfs(5): the fs-tree root, ID 5, "contains everything else"; bees requires it (`bees --help`) |
| tmpfiles `v` creates a subvolume | yes, **with a silent fallback to a plain directory** | tmpfiles.d(5) `v`: "…and the system itself is installed into a subvolume (specifically: the root directory / is itself a subvolume). Otherwise, create a normal directory, in the same way as `d`" |
| tmpfiles runs after local mounts | yes | live `systemd-tmpfiles-setup.service`: `After=local-fs.target` |
| `defaults` ⇒ always mounted, root-only unmount | yes | fstab(5): the kernel defaults are *usually* `rw, suid, dev, exec, **auto**, nouser, async` (fstab(5)'s own sentence: "mount(8) does not have any hardcoded set of default options"); `filesystems.nix:134-135`; generator units are required by `local-fs.target` |
| btrfs needs an fsck pass | no | `fsToSkipCheck` includes btrfs (`filesystems.nix:260-267`, btrfs at :267) → the `0 0` in fstab |
| `allowDiscards = true` is desirable | no | default false (`luksroot.nix:802`); TRIM gains nothing on a spindle |
| `reusePassphrases = true` gives one prompt | **no, inert here** | stage 1 is the default and opens one crypttab entry per device (`luksroot.nix:590-611`); the module's own assertion says it "has no effect with systemd stage 1" (`:1107-1112`). Prompt count: stage 1 opens one crypttab entry per device (root, swap, data), and round 29 settled the count at ONE prompt from crypttab(5)'s password-cache default (§5 step 7, §7) - provided the three containers share a passphrase, which this plan does not record having measured |
| the existing bees instance covers the new disk | **no** | one instance per independent filesystem (`bees.nix:27-30`) |
| bees dedup makes duplication invisible | only after the fact | dedup is offline: the volume must hold N copies before space is reclaimed |
| the config can register a Steam library | **no** | Steam owns `~/.config/Steam/libraryfolders.vdf` and rewrites it; Lutris picks an install folder per game ⇒ one GUI step per account (§5 stage 4) |
| a module-body definition merges with an `attrsOf` default | **no** | measured: plain, `mkDefault`, `mkForce` and `mkOptionDefault` definitions all leave the option default out; the default is used only when nothing is defined |
| disabling a service leaves its data where it was | yes | the cluster directory has to be moved by hand (§5 stage 1) |

## 4. Design as built

1. **Mount point `/data`** — the repo's name for a second disk (laptop-p16,
   laptop-hera, server-nike). Precondition: the root-filesystem `/data` must be
   empty first, because a mount hides what is already in the directory.
2. **`/data` service directories are gated on the services that use them**
   (`environments/family-host.nix`), so switching a service off on one host does
   not leave its data directory on a spindle.
3. **One mount with `subvolid=5`**, not per-subvolume mounts: tmpfiles runs
   `After=local-fs.target`, so a `subvol=steam` mount would be attempted before
   the subvolume exists.
4. **Mount-point preparer** (`data-mountpoint`, the unit `roles/data-volume.nix` generates; a
   host file only enables it, with `roles.data-volume.mountPoints = [ "/data" ]`):
   oneshot, `After=local-fs-pre.target systemd-remount-fs.service` (plus the
   parent's mount unit when the entry is nested under another prepared mount),
    `Before=local-fs.target data.mount
   systemd-tmpfiles-setup.service systemd-tmpfiles-resetup.service` (a
   `data.automount` edge appears only for an entry carrying
   `x-systemd.automount` - laptop-p16 - since round 23),
   `WantedBy=local-fs.target`, `DefaultDependencies=false`, `ExecStart` removes a
   legacy mount-point symlink and then `mkdir -p /data` **and** `chmod 0755 /data`
   - creation-scoped since round 21 (the unit writes only the mode of the
   directory it creates; a mounted volume root or an unmounted placeholder
   belongs to its own writers). The script's citation
   (`roles/data-volume.nix:775-789`, the unit's `script`; the `chmod` is line 786),
   re-measured in round 29. That range moved under every round that touched the module
   (112-115 a comment, 142-145 the script, 147-150 after a comment insertion, 448-456 after
   the round-21 restructure, 624-638 after round 22's assertion rewrite, 703-717 at round
   23, 732-746 at rounds 24-25, 763-777 after round 26's mechanism rewrite, 768-782 after
   round 27, 771-785 after round 29, 775-789 after round 30). **Re-measure
   every citation of a file you insert lines into**: a length check passes a range that
   shifted by five inside a 200-line file.
   That `chmod` is creation-scoped since round 21: the unit owns the mode 0755 of
   the directory it creates, and of nothing else - a mounted volume root (or the
   unmounted placeholder) belongs to its own writers, so an admin who chmods
   `/data` keeps it. The per-directory modes are tmpfiles rules, same story.
   Round 26 corrected the historic rationale: the mount unit self-creates a
   missing mount-point leaf (pinned `systemd.mount(5)` Where=), so the
   preparer is not what saves the first boot from a missing directory; what
   an undeclared mount skips is the residual classes in the module's header
   (the symlink/file states - round 27: mount(5) DirectoryMode= gives the unit
   leaf, parents, and 0755; the earlier parents/mode classes never existed).
   The class that still takes the boot down with no `nofail` is a missing
   DISK - the accepted design (item 5).
5. **Required, not optional:** `defaults`, no `nofail`/`noauto`/`x-systemd.automount`/
   `user`/`users`; `x-systemd.device-timeout=10s` bounds the wait. Accepted
   consequence: a dead disk surfaces as a boot failure.
6. **Layout inside the volume** (tmpfiles, `hosts/desktop-leto/desktop-leto.nix`):
   subvolumes `steam/`, `lutris/` (`v`), root-owned 0755 `shared/`, then
   `steam/<user>` and `lutris/<user>` at 0700 from
   `(import ../../lib).filterExistingUsers`.
7. **Per-user Steam libraries** (Proton prefix ownership) plus **a bees instance
   for this filesystem** (`roles.bees.instances.hdd`, 256 MiB index). Requirement
   as set on 2026-12-05 by the owner: libraries are per-user exactly as standard
   Steam does it, and **duplicate installs are accepted** - dedup is therefore a
   capacity saving and not a requirement that the layout avoid duplication. It buys
   back only the *shared* bytes: 130-150 GiB of library per account is 520-600 GiB
   of installed bytes on a 465.8 GiB spindle, which does not fit, and bees works
   offline on byte-identical extents, so the volume's budget is **unique** bytes
   (§7). `games/steam.nix` and the family readmes say the same.
8. **Postgres off on this host** (`roles.postgres.enable = false`), and nicky's
   user-level cluster is gated to the host that runs the home-manager LiteLLM
   proxy. Both facts are in `hosts/desktop-leto/desktop-leto.nix`.
9. **Unsloth Studio off for nicky on this host** (`home-manager.users.nicky
   .unsloth-studio.enable = mkForce false`); its units are inside `mkIf cfg.enable`
   in `packages/unsloth-studio/`, so nothing is installed.
10. **The Steam/Lutris registration is documented, not faked.** Seeding
    `libraryfolders.vdf` from home-manager would make the activation fight a
    running client, so the click-through is in the per-user readmes and stage 4
    of §5.

## 5. Apply sequence

Stage scripts: `scripts/data-volume-prepare.sh` (stage 1) and
`scripts/data-volume-verify.sh` (stage 3). Both need sudo for the root steps and
are shellchecked by `nix flake check` (`flake.nix`, `checks.scripts-syntax`).
Run the `validate-command` gate before any of the privileged commands.

**Stage 1 — clear the SSD's `/data`** (`sh scripts/data-volume-prepare.sh`)

1. Preflight: disk identity, mapper present, `/data` not already a mount.
2. Postgres: show the `:5432` connections, stop nicky's user cluster if the
   session runs one (`systemctl --user stop 'postgresql*'`),
   `sudo systemctl stop postgresql.service`,
   `sudo rsync -aHAX /data/postgres/ /var/lib/postgres-pre-data/copy/`, verify the
   copy (the script stops if rsync itself fails or reports differences), then
   `sudo mv /data/postgres /var/lib/postgres-pre-data/original-<date>`. **Move,
   never delete, and keep both trees outside the mount point** - the precondition
   of the change is that `/data` is empty when `data.mount` lands on it. Tell
   laptop-p16's user: its own cluster is not affected, this host's stops.
3. `sudo rmdir /data/unsloth /data/containers` (verified empty; the script refuses
   if not).
4. nicky's user cluster needs nothing: its units stop being installed, and
   `~/.local/share/postgresql/18` is outside `/data`. Stop it before the switch
   with `systemctl --user stop 'postgresql*'`.

**Stage 2 — apply as a boot entry, reboot**

5. `sudo nixos-rebuild boot --flake .#desktop-leto`. `boot` builds the generation
   and installs it as the boot-loader default, and the COMMAND does not activate:
   the action set is `Switch | Check | Boot | Test | DryActivate` (pinned
   `switch-to-configuration-ng/src/main.rs:110-116`), `Switch | Boot` install the
   bootloader entry (`:1847-1850`) and `Boot` exits there, before the activation
   step (`:1863-1865`). The BOOT does apply the booted generation - stage 2
   runs its activation script before systemd (pinned
   `nixos/modules/system/boot/stage-2-init.sh:137`, after creating `/etc` at
   `:126-129`, and re-points `/run/booted-system` at `:141`), and that script
   installs the generation's `/etc` bundle (measured on the live generation:
   `/run/current-system/activate:608-609` is the `setting up /etc…`
   setup-etc.pl call, and its tail, `/run/current-system/activate:909`,
   re-points `/run/current-system`). Round 23
   measured this against a report claiming the opposite (that `/etc` units
   never reach the system without a switch) and refuted it: a boot IS the
   activation of the booted generation, so the new units - `/data`'s fstab
   line and the `data-mountpoint` edges - are in effect from the first boot.
   Everything this change needs then runs in the boot order
   it was written for: stage 1 opens the LUKS volume from crypttab,
   `data-mountpoint` creates `/data`, fstab's `data.mount` mounts it at the
   fs-tree root, `systemd-tmpfiles-setup` creates `steam` and `lutris` **on
   btrfs**. No manual mount, no switch-time tmpfiles.
6. **Confirm the boot default before rebooting** — the step a `boot` run leaves
   unproven. `sudo ls -l /boot/loader/entries` shows the entries; the DEFAULT is
   not visible there - systemd-boot stores it in `loader.conf` (round 31 measured
   this). Check both: `sudo cat /boot/loader/loader.conf` must name the entry the
   generation `boot` just built, and `sudo ls -l /boot/loader/entries` must show
   that entry exists.
   Why this is not cosmetic: `/run/current-system` says what is *activated*, never
   what boots. Measured 2026-12-07 morning: they briefly disagreed (current =
   gen 24, booted = gen 23 - a **pre-change** config: no `/data` line in its
   `etc/fstab`, `d /data/postgres 0750` and `d /data/postgres/18 0700` in its
   tmpfiles, `postgresql.service` installed; landing on that entry starts
   PostgreSQL against the empty `/data/postgres/18` and `preStart` runs
   `initdb` into it (pinned `services/databases/postgresql.nix:768-778`) with
   the real cluster parked at `/var/lib/postgres-pre-data` - the rollback
   state, entered by accident). The machine rebooted at 08:54 into gen 24, so
   they now agree - but the hazard is generic: any stale boot default can
   boot a config you have moved past. If the new entry is not the default,
   do not reboot: re-run `boot` and check the bootloader configuration.
7. `sudo reboot`. Expect **one** passphrase prompt (crypttab(5) `password-cache=` defaults to yes: the passphrase is cached and reused for the other containers; §3/§7 record the round-29 settlement - provided root/swap/data share a passphrase, which no measurement in this plan records; a mismatched swap passphrase gives a second prompt). After it,
   `ls -l /run/booted-system /run/current-system` must name the **same** generation.
8. Gate: `sh scripts/data-volume-verify.sh` as nicky, after `sudo -v`. With no cached
   ticket the decisive checks are counted SKIPs and the gate exits 1 by design.
9. **Unit-edges check (round 19, added because no built generation has the
   round-20/22 edges yet).** After the reboot: `systemctl cat data-mountpoint` must show
   `After=local-fs-pre.target systemd-remount-fs.service` and
   `Before=local-fs.target data.mount` - re-measured 2026-12-07: the installed
   unit (`/etc/systemd/system/data-mountpoint.service`, gen 24's bundle) has
   both lines in the pre-round-20 form only, no `systemd-remount-fs.service`,
   no `data.automount`, no tmpfiles edges, and its script is the pre-round-21
   shape (0 matches for `is-active`), while `/run/current-system` (gen 24,
   activated 2026-12-05 11:41) and `/run/booted-system` (gen 23, 2026-12-04
   11:57) were two different generations at that morning's measurement - the
   machine REBOOTED at 2026-12-07 08:54:07 into gen 24 (kernel `btime`, the
   value `uptime -s` prints; the symlinks were re-pointed at 08:55:55 during
   stage-2 activation, which is what their identical mtimes timestamp), which
   is the
   organic run of this step's boot path: the booted generation's own fstab
   `data.mount` mounted `/data` (no out-of-band adoption involved), and the
   old-shape unit ran fine. On laptop-p16 (when it next boots
   this NixOS config) the same command must additionally show
   `Before=… data.automount`. Round 20 widens the evidence, because `systemctl cat`
   shows only the fragment: also record
   `ls -l /etc/systemd/system/local-fs.target.wants/` (the pull-in that puts the
   unit in the boot at all - measured present today, invisible to `cat`),
   `ls /run/systemd/generator/ | grep -E 'data\.(mount|automount)'` (the edge's
   **target** must exist: this host's generator has `data.mount` and no automount,
   because desktop-leto's fstab carries no `x-systemd.automount`), and
   `ls /etc/systemd/system | grep -x 'data\.[a-z]*'` (a shadowing override).
   Record the raw `systemctl show -p After,Before data-mountpoint` output in §6.

   Current state, re-measured 2026-12-07 after the 08:55 reboot: `/data` is
   mounted by the booted generation's own fstab entry (btrfs on the LUKS
   mapper, `subvolid=5` - not out-of-band anymore), and booted == current ==
   gen 24 (`zbzq9i5ysf…`): the reboot organically validated this change's boot
   path with gen 24's units, including the pre-round-20-shape
   `data-mountpoint` measured above - step 7's expected outcome has already
   been observed once. Stage 1 is done, and the mount-first switch variant
   below is what happened on Dec 5. The remaining operator path:
   `sudo nixos-rebuild boot --flake .#desktop-leto` (or `switch` - with
   `/data` mounted, the failure mode of "Why not switch first" below does not
   apply), then step 6's boot-default check, a reboot onto the new
   generation, and the gates below. A reboot WITHOUT a new build boots gen
   24 again, whose installed unit is the pre-round-20 shape measured above.

**Why not `switch` first.** The switch re-runs tmpfiles on the live system
(`systemd-tmpfiles-resetup.service`, `After=local-fs.target`, pinned
`nixos/modules/system/boot/systemd/tmpfiles.nix:253-261`), and a failed job makes
the switch exit 4 (`switch-to-configuration-ng/src/main.rs:2573-2578`). Switching
with `/data` unmounted therefore fails with exit 4 *and* applies the tmpfiles
rules to the SSD directory the mount is about to hide: `v` falls back silently to
plain directories on a non-btrfs path, so `/data/steam`, `/data/lutris` and
`/data/shared` end up on the root filesystem, buried, with the subvolumes never
created. That is the reason for the "mount first" rule; `boot`+reboot simply
removes the situation.

**`nixos-rebuild test` is not a safer variant of this change.** `Test` is a real
action (`main.rs:110-116`, `:125`), and in the pinned `switch-to-configuration-ng`
it has exactly one distinction from `Switch`: it does **not** install the bootloader
(`:1846-1850` installs for `Switch | Boot` only, and `Boot` exits at `:1863-1865`).
Everything else is the same activation, so with `/data` unmounted it hits the same
exit 4 and writes the same `v`-fallback directories onto the SSD; and unlike `Boot`
it leaves the boot entry pointing at the **older** generation while
`/run/current-system` is the new one, so the next reboot boots the pre-change config
and starts PostgreSQL again. There is also no test-mode safety net: `main.rs` has no
restore/rollback path at all (`grep -n "restore\|rollback" src/main.rs` is empty),
so a failed `test` leaves the half-activated config live. Use `boot` + reboot (§5
stage 2), or the mount-first `switch` below.

If you want the config live without rebooting, the mount-first switch is the
supported variant, with one wrinkle to expect: release the desktop's auto-mount
**only if the desktop auto-mounted it** (`findmnt /run/media/<user>/data`; on
2026-12-05 it did not - `/run/media/nicky` is empty, so there is nothing to
release), `udisksctl unmount -b
/dev/mapper/luks-af4c506e-4f7f-411d-a678-6f8097104daf`; open the volume if the
mapper is gone (`sudo cryptsetup open /dev/sda1
luks-af4c506e-4f7f-411d-a678-6f8097104daf`), mount it (`sudo mount -t btrfs -o
subvolid=5,noatime,compress=zstd
/dev/mapper/luks-af4c506e-4f7f-411d-a678-6f8097104daf /data`) and confirm with
`findmnt /data`, then `sudo nixos-rebuild switch --flake .#desktop-leto`. At that
switch `data.mount` is a *new* unit; mount units are started through mount(8),
and mount(8) reports "already mounted" (exit 32) for a mount point already
covered by that device, which is a failed job, which is again exit 4. If
`systemctl status data.mount` shows `failed` afterwards: `sudo umount /data &&
sudo systemctl reset-failed data.mount && sudo systemctl start data.mount`, then
re-run the switch. The benign outcome is systemd adopting the existing mount, in
which case the unit is simply active and nothing is needed.

**Stage 3 — gate checks** (`sh scripts/data-volume-verify.sh`; each line prints
PASS/FAIL. The tmpfiles `v` fallback to plain directories is silent, so these are
gates, not wishes)

8. `findmnt /data` → btrfs, `subvolid=5`, source is the `luks-af4c` mapper.
9. `sudo btrfs subvolume list /data` → lists `steam` **and** `lutris`.
10. `ls -ld /data /data/shared /data/steam /data/steam/*` → 0755 root, 0755 shared,
   0700 per account.
11. `systemctl status data.mount data-mountpoint beesd@hdd beesd@btrfs` → mount
    active, both bees instances running; `postgresql` **absent**; Studio's user
    unit absent (measured 2026-12-07: it was already removed - the parenthetical
    that used to say to delete it now only records that it is gone).
12. `grep '/data ' /etc/fstab`; `findmnt /data/postgres` → nothing.
13. `sudo smartctl -a /dev/sda` → read `Reallocated_Sector_Ct`,
    `Current_Pending_Sector`, `Spin_Retry_Count` before loading anything.
14. `sudo btrfs filesystem usage -T /data`.

**Stage 4 — per account, in the desktop session (this is where games land)**

15. Steam → **Settings → Storage → + Add Drive** → `/data/steam/<user>`, then
    install into that drive.
16. Lutris: choose `/data/lutris/<user>` as the install folder per game; runners
    and Wine prefixes stay in `~/.local/share/lutris`.
17. Native/DRM-free titles share the root-owned `/data/shared` (readable by all,
    writable by none): Quake3e paks into `/data/shared/quake3/baseq3`, then
    `quake3e +set fs_basepath /data/shared/quake3 +set fs_homepath ~/.q3a`.
18. Launch one Proton title from two accounts. A `pfx is not owned by you` error
    means a library is being shared, which the per-account layout exists to prevent.

Rollback. The order is measured, not stylistic. With this config applied, `/data`
**is the spindle**; and the switch of a *reverted* config (a) unmounts `/data`
because the new config has no entry for it (`switch-to-configuration-ng`,
`src/main.rs:1997-2004`) and (b) starts `postgresql.service`, whose `preStart`
runs `initdb` into the empty `/data/postgres/18` that the reverted config's own
tmpfiles rules create (`postgresql.nix:768-778`; the reverted evaluation of this
host has five `/data` rules: `d /data`, `d /data/postgres 0750 postgres`,
`d /data/postgres/18 0700 postgres`, `d /data/unsloth`, `d /data/containers`). So
the cluster has to be back on the SSD *before* the revert is activated, and a
plain `mv original-<date> /data/postgres` after the switch nests it one level too
deep. Order:

```
sudo systemctl stop postgresql.service 2>/dev/null || true
sudo systemctl stop beesd@hdd.service     # active + enabled, it keeps /data busy
# close any Steam/Lutris session whose cwd is under /data/<...>/ first
sudo umount /data
sudo mkdir -p /data/postgres
sudo mv /var/lib/postgres-pre-data/original-<date>/. /data/postgres
sudo chown postgres:postgres /data/postgres && sudo chmod 0750 /data/postgres
sudo nixos-rebuild switch --flake .#desktop-leto   # reverted config: postgres unit back
```

Two preconditions, and they are the part people skip:

1. **Revert the working tree first** (`git checkout` of the pre-change commits), so
   the tree you switch *is* the reverted config. Switching a forward tree that has
   the `/data` entry re-creates the state you are trying to leave.
2. **After the reverted activation, `/data` stays unmounted and no later switch
   remakes it**: activating a config without the entry stops `data.mount`, and
   unchanged units are not restarted (`main.rs:1296-1322`: `compare_units` returns
   `Equal` and the match does nothing). Coming forward again is
   the documented `boot` + reboot path - preparer, then `data.mount`, then
   tmpfiles - not a switch onto an unmounted mount point (§5 "Why not switch
   first", and the same for `test`, below).

`umount /data` needs `beesd@hdd` stopped: it is `ExecStart=… bees-service-wrapper run
/data …` with `workDir=.beeshome` (closure drop-in), active and enabled, so the
mount is permanently busy by design — `umount` answers `target is busy` otherwise.
A later switch that changes the `/data` mount options RELOADS the unit
(`mount -o remount` through systemd's mount_reload), which needs no unbusy mount
and succeeds with bees running (`scripts/data-volume-verify.sh` states this
correctly; round 29 fixed the earlier opposite claim here). The bees stop above
is for the umount path.

Do it **before** activating any older generation — by booting an entry, by
`nixos-rebuild switch --rollback`, or by any other activation — for the same
reason: activation unmounts `/data` first (`main.rs:1997-2004`), the older
config's own tmpfiles rules then create `/data/postgres` and `/data/postgres/18`
on the SSD, and `preStart` runs `initdb` into them.

The order is not cosmetic. An older generation starts `postgresql.service` with
`services.postgresql.dataDir = /data/postgres/18`, and the nixpkgs module's
`preStart` runs `initdb` when the data directory is empty (pinned
`services/databases/postgresql.nix:768-778`): boot it first and it silently
initialises a fresh empty cluster where the old one used to live. Stage 1 writes
only inside `/var/lib/postgres-pre-data`.

## 6. Validation and audit

This table records gates and live-state measurements per fix round, and - since
round 17 - one summary row per convergence round (the detailed narratives are in
`2026-12-04-audit-log.md`; the blind-brief rules withhold this log and these §6
rows from the briefs, which is what actually prevents the concrete-findings leak -
round 31 corrected the "kept out of this file" claim after measuring the rows
themselves).

| Check | Result |
|---|---|
| `nix flake check --keep-going` on `e7d5dee` (the round-16 fixes; GATE-PENDING) | GATE-PENDING |
| Closure-identity proof for the round-16 fixes (`6393c00` vs `e7d5dee`, `/tmp/opencode/closure16.sh` + `closure16b.sh`: `nix eval` of `…config.system.build.toplevel.drvPath` per host in each tree, HEAD in its own worktree) | **SAME on all five hosts** - desktop-leto `p820akvzq55m41f1v55b2knb08v4q003`, laptop-hera `8lxx61zg1mqdzs79gkndspqsf5812m3s`, laptop-p16 `s76ksz5n1q0z5cp0b6k2xa5c0w36kqlc`, laptop-xps `2xwr959pl1k5g1a4qmy55i0rl4hdjicy`, server-nike `lhd4c6i1yycxybyvirq4cgqzs9pa50rx` (prefixes copied from `/tmp/opencode/closure16.log`, re-read after writing the row; the HEAD/WORK pairs match exactly on all five, and naming them is what makes a mismatch visible). The two rows the first attempt never wrote were re-measured by `/tmp/opencode/closure16b.sh` and agree with the log line-for-line. So the round's comments, docs, the new CI check, the `passthru` probe handle and the nixfmt canonicalisation of `flake.nix`/`services/postgresql.nix` change **no host's closure**. Method note from the first attempt: running this proof **next to** `nix flake check` OOM-killed both - `kernel: Out of memory: Killed process 437094 (nix) total-vm:21704756kB` at 05:44, the gate log ends mid-`hosts-eval`, the proof log stopped at 3 hosts. Run the gate alone |
| Per-host eval sweep on `e7d5dee` (the method change round 16 forced: one host per `nix eval`, `/tmp/opencode/eval16.nix`, `/tmp/opencode/eval16-run.sh`) | Five hosts evaluated in ~4 min each, `config.warnings == []` on all five (which proves every assertion in each host's module set passes, `games/steam.nix`'s nftables one included). scrub: `[ "/" "/data" ]` desktop-leto / laptop-hera / server-nike, `[ "/" ]` laptop-p16 / laptop-xps. `data-mountpoint` enabled on desktop-leto, laptop-hera, server-nike; **no unit** on laptop-p16, laptop-xps. `home-readmes`: `unitConfig.RequiresMountsFor = [ "/home" ]`, `serviceConfig` keys only `ExecStart RemainAfterExit Type`, on all five. `networking.nftables.enable` true on all five. `postgresql*` names: 0 desktop-leto, 7 laptop-hera and laptop-xps, 9 laptop-p16 and server-nike (the sets list `systemd.services` and `systemd.units`, so a unit appears under both spellings). bees: `beesd@btrfs` + `beesd@hdd` on desktop-leto, `beesd@btrfs` on the rest. `/data` tmpfiles rules: 12 desktop-leto, 5 laptop-hera, 5 laptop-p16, 5 laptop-xps, 3 server-nike. Studio dir rules on laptop-hera, laptop-p16, laptop-xps; none on desktop-leto, none on server-nike (its two paths are in `roles.family-host.hostManagedDataDirs`). `litellm-db-password` mounts on laptop-p16 and server-nike only |
| Shape-guard probe (`packages/strata/shape_engine.nix`, via `.passthru.shapeChecks`, `nix eval --raw --impure` with `callPackage`): the round-16 blocker's fix | `q4_lite` → `true`, `inkling2` → `true`; `"BAD SHAPE"` → throw, `"Q4_lite"` → throw, `"q4"` → throw. The guards fire now. Measured against the measurement that made them inert before: `builtins.seq [ (throw "x") ] true` is `true`, `builtins.seq (throw "x") true` throws |
| `checks.citations` (new; `scripts/citation-check.sh` + `flake.nix`) | `nix build .#checks.x86_64-linux.citations` **exit 0** (`/nix/store/z5nl5lz465vxfc926p5hjqj8lz3mqwqp-citations`); host-side run at `e7d5dee`: **163 numeric citations, 0 out of range**, exit 0 (the count moves with the repo, that is the point). Its first run found 6 real offenders (a line-160 citation in a 149-line file, three `postgresql.nix:768-778` sites only the pinned nixpkgs file satisfies, lines 228-231 of `roles/data-volume.nix`, which is 134 lines today - a historical number, so it is stated as prose), all repaired |
| Tools on the round-16 tree | `statix` clean on every touched file (the 2 pre-existing warnings stay in `services/litellm-proxy.nix:1336` and `packages/litellm-proxy/home.nix:931`, so repo-wide `statix check .` exits 1); `deadnix` reports only the two pre-existing unused `entrypoint` bindings in the merged `packages/strata/hy4_engine.nix:39` and `packages/strata/inkling_engine.nix:39`; `shellcheck -S error` exit 0 and `bash -n` clean on `scripts/citation-check.sh`; `nixfmt` canonical on all touched files, including the two that this round canonicalised (`flake.nix`, `services/postgresql.nix`) |
| `nix flake check --keep-going` (five host configs, hosts-eval, parse-all, scripts-syntax incl. the two stage scripts, nix-unit, namaka snapshots, age-secrets audit) | **all checks passed**, exit 0, on `b33ef1b` at 18:21 |
| `nix flake check --keep-going` re-run on `d75d21c` (the round-14 fixes; 40 checks: five host configs, hosts-eval, parse-all, scripts-syntax incl. both stage scripts, nix-unit, namaka snapshots, age-secrets audit, package checks) | **all checks passed**, exit 0, 26m50s, `/tmp/opencode/gate15.log`. Two earlier attempts are explained, not hidden: `gate13.log`/`gate13b.log` were killed by the harness timeout while building `checks.hosts-eval` (not failures), and `gate13c.log` exit 1 is a **stale mixed snapshot** - that run's flake copy contained the server-nike definition of `roles.family-host.hostManagedDataDirs` without the `roles/data-dir-ownership.nix` declaration, so it reported "The option `roles.family-host' does not exist"; the same tree evaluated clean by `nix eval` (`/tmp/opencode/eval15.nix`) and this gate passes it |
| `nix build` of desktop-leto's toplevel | **exit 0** on `b33ef1b`: `/nix/store/syszm3krydhgl1d1yxanvfrbjjqv7y0j-nixos-system-desktop-leto-26.05.latest`. In that closure: no `postgresql*` unit; `etc/fstab` has one `/data` line; `data-mountpoint.service`, `beesd@hdd.service.d`, `btrfs-scrub-data.{service,timer}` present; `etc/tmpfiles.d/00-nixos.conf` has the 12 `/data` rules |
| Generated home-manager unit files (evaluated `home.file` keys) | desktop-leto: no `unsloth*`, no `postgresql*` file, no wants symlink. laptop-xps (Studio on, HM proxy off): Studio's four files plus its wants symlinks, no postgres file |
| Evidence for the round-4 blocker | The pre-fix build of this host, `/nix/store/syszm3krydhgl1d1yxanvfrbjjqv7y0j-…`, has `activate:586` = `chown root:postgres "$_truePath"` and `activate:276-303` decrypts `pg-nicky-password.age`. The chown target does not exist on this host: evaluated, `config.users.groups` and `config.users.users` have no `postgres` entry (the postgresql module declares them only while enabled, pinned `services/databases/postgresql.nix:607`, `:717`, `:726`), and this host sets `roles.postgres.enable = false`. `/etc/group` is not a closure file to grep, it is written during activation, which is why the check has to be on the evaluated user/group sets. The activation runs under the ERR trap from `lib.sh`, so the failure is fatal. In the post-fix build, `/nix/store/dmp4ygs64gf2mcyc992hkg5dy9vvqv68-…`, the activation contains no `chown root:postgres` line and no reference to `pg-nicky-password` at all |
| Probe artefacts, accounted (so a "CHANGED" line is never read as a leak) | Two probe paths are not real options and hash only their error text: `systemd.services.agenix.serviceConfig.ExecStart` (agenix decrypts in the activation snippet, there is no `ExecStart`) and any path absent at the baseline (`roles.postgres.enable`, `systemd.services.data-mountpoint.wantedBy`, `beesd@hdd.wantedBy`). `age.secrets` also hashes definition positions, so editing `services/secrets.nix` moves that hash on every host: re-compared as effective settings (`path`, `mode`, `owner`, `group`, `keysUser`, `decryptArgs`, `user`), laptop-hera, laptop-p16, laptop-xps and server-nike are identical, and their secret key lists are identical |
| Five-host eval sweep after round 13 (`/tmp/opencode/eval13.nix`, `nix eval --raw --impure -f …`) | desktop-leto `scrub ["/" "/data"]`, `btrfs-scrub-{-,data}` with `RequiresMountsFor` `/` and `/data`, `data-mountpoint` present, `roles.data-volume.mountPoints = ["/data"]`, bees keys `[btrfs hdd]`, **zero** `postgresql*` units, 12 `/data` tmpfiles rules, `warnings []`. laptop-hera `scrub ["/" "/data"]` + `RequiresMountsFor /data`. server-nike `scrub ["/" "/data"]` + `/data`. laptop-p16 `scrub ["/"]`, no `btrfs-scrub-data` unit (the automount rule, by decision). laptop-xps `scrub ["/"]` (it has no `/data` mount - tmpfiles creates the plain dir). Root scrub units carry `RequiresMountsFor = [ "/" ]` on all five. Studio dirs `d /data/unsloth 0700 nicky` + `d /data/containers/nicky 0755 nicky` on the four Studio hosts, none on desktop-leto. `litellm-db-password` mounts on laptop-p16 and server-nike only (proxy AND cluster), and the stricter gate changed **no** host's secret set - `services.postgresql.enable` is defined on all five, so the old `or true` was inert |
| Merged tree's tooling dependency (found by site closure, fixed on this host) | `opencode.json:12` registers `../llm-harness-plugins/configure-software/opencode` and `AGENTS.md` cites that skill's sections, but the plugin **was not on this machine**: the plugins clone was 32 commits behind `origin/main` and had no `configure-software` at all, so the registration and every citation in `AGENTS.md` pointed at a nonexistent path - and the merge had just deleted the in-repo copies (`.opencode/skills/configure-software/*`, `.opencode/agents/software-config-auditor.md`, `.opencode/skills/validate-command/SKILL.md`) that used to serve them, including the agent this plan's audit rounds run through. Fixed with `git merge --ff-only origin/main` in `~/code/llm-harness-plugins` (0 ahead, clean worktree) to `cce55a4`; `configure-software/{agents,opencode,skills}` present, the plugin's configure-software SKILL.md §3.6 is present. `AGENTS.md` also carried a citation defect of mine: my three convergence rules said "(skill 3.6)", and §3.6 is "Re-verify + audit" - it carried none of them at the time this row was written; round 31 measured that the plugin now carries all three (added in the plugin worktree, uncommitted) They are repo-level rules now. The other four hosts run their own plugins clone: fast-forward there before the next agent session on them. |
| Gates re-run on `3a4d5f1` (the round-5 fixes) | **exit 0**: desktop-leto toplevel `/nix/store/r8yay3k8cym54483bbvrh3k1d32ykjl4-nixos-system-desktop-leto-26.05.latest`; in that closure `chown root:postgres` lines **0**, `pg-nicky-password` references **0**, `postgresql*` units **0**, `data-mountpoint.service` 1, `beesd@hdd.service.d` 1, one `/data` fstab line, 12 `/data` tmpfiles rules. `checks.scripts-syntax`, `age-secrets`, `unit`, `parse-all` exit 0 (`/tmp/opencode/gate9.log`) |
| Gates on `7ca0cb7` (the round-4 fixes) | **exit 0**: toplevel `/nix/store/dmp4ygs64gf2mcyc992hkg5dy9vvqv68-…` plus nine light checks (`scripts-syntax`, `age-secrets`, `unit`, `snapshots`, `apparmor-parse`, `python-compile`, `strata-fail-closed`, `printing-script`, `parse-all`, `/tmp/opencode/gate6.log`), and `checks.hosts-eval` — all five host configs plus home-manager — exit 0 in 35 min (`/tmp/opencode/gate7.log`) |
| `nix flake check --keep-going` on `3a4d5f1` | **all checks passed, exit 0** in 36 min (10:16→10:53, `/tmp/opencode/gate8.log`): every derivation check (namaka snapshots all true, `scripts-syntax` incl. the two stage scripts, `age-secrets`, `unit`, `apparmor-parse`, `printing-script`, `python-compile`, `strata-fail-closed`), all five `nixosConfigurations` (desktop-leto, laptop-hera, laptop-p16, laptop-xps, server-nike), and `checks.hosts-eval`. Every commit after `3a4d5f1` touches only this plan file, so no config input moved after the check |
| Generated fstab | one `/data` line: `defaults,subvolid=5,noatime,compress=zstd,x-systemd.device-timeout=10s 0 0`; no `user`/`users`/`nofail`/`noauto` |
| Generated units | `data-mountpoint` (oneshot, ordered before `data.mount`), `beesd@hdd` (`RequiresMountsFor=/data`, 256M floor), `btrfs-scrub-data.{service,timer}` (the weekly scrub picks up the new mount automatically) |
| Generated tmpfiles | 12 `/data` rules in order, no postgres/unsloth/containers rule on this host |
| Cross-host probe (hashed evals, baseline `46535e5` vs the change, run twice: 18 paths, then 15 paths including nicky's user-postgres units, `home.activation.pgpass`, strata and litellm-proxy) | Round 1: laptop-hera, laptop-p16, laptop-xps, server-nike byte-identical; desktop-leto only. Round 2 (after gating the user cluster): on the four other hosts **only** the three `postgresql*` user units disappear, which is the point of the fix; everything else on those hosts is byte-identical, including `pgpass`, strata, `litellm-proxy.enable`, tmpfiles, fstab, bees, linger |
| statix / deadnix on every touched file | clean (the one statix finding the bees rewrite introduced is fixed with `inherit (i)`) |
| nixfmt | canonical on the new files (`services/postgresql-enable.nix`, `hosts/desktop-leto/data-volume.nix`, `hosts/desktop-leto/desktop-leto.nix`, `environments/family-host.nix`, `roles/bees.nix`); the pre-existing files that were already non-canonical keep their house formatting, so the diffs stay semantic - CI does not enforce formatting (`flake.nix:110`) |
| Gates on `b698caa` + `edb026a` (round 17 and its follow-up) | citation gate: `PIN_NIXPKGS`/`PIN_STC`/`PIN_AGENIX` run → **212 citations, 0 offenders, 3 unguarded** (all three the same upstream strata file, printed by design); `nix build .#checks.x86_64-linux.citations` exit 0 → `/nix/store/s8vhhq1iphld5ym7wcc7bkfqj5y7b1q3-citations`; `shellcheck -s bash -S error` exit 0 and `bash -n` clean on the gate script; `statix` clean on every touched file; formatter canonical on the files this round touches (`flake.nix`, `roles/btrfs.nix`, `roles/data-volume.nix` - `packages/hermes-agent/default.nix` and `packages/strata/default.nix` keep their house formatting, deliberately, see the string-text row); `nix-instantiate --parse flake.nix` clean; per-host eval for desktop-leto re-run at `edb026a`: identical to the `e7d5dee` sweep (`scrub ["/" "/data"]`, `data-mountpoint` on, 12 `/data` tmpfiles rules, 0 postgres units, `warnings []`) - **the postgres counts in these rows are `systemd.services` names ++ `systemd.units` names matching `postgresql`** (re-measured per host at this revision: services-only 0 / 3 / 3 / 4 / 4 for leto / hera / xps / p16 / nike; under the row's definition 0 / 7 / 7 / 9 / 9 - the 9-counts add `postgresql.target`, which lives in `systemd.units` and is named `postgresql` in `systemd.targets`) |
| Closure identity `7c4ae04` → `edb026a` (the round-17 fix set must change no host) | **SAME on all five** (`/tmp/opencode/closure16.log`, `/tmp/opencode/closure17.log`, `/tmp/opencode/closure17b.log`): desktop-leto `p820akvzq55m41f1v55b2knb08v4q003`, laptop-hera `8lxx61zg1mqdzs79gkndspqsf5812m3s`, laptop-p16 `s76ksz5n1q0z5cp0b6k2xa5c0w36kqlc`, laptop-xps `2xwr959pl1k5g1a4qmy55i0rl4hdjicy`, server-nike `lhd4c6i1yycxybyvirq4cgqzs9pa50rx`. The first run came back **DIFF on laptop-p16 and server-nike** - the cause and the rule below |
| Rule from the closure proof: a comment inside a script string is **code** | A wording fix for the upstream strata_cli/launch/runner.py (line 746) citation landed inside `strata-server`'s `text = env + ''…''` shell string in `packages/strata/default.nix`, so the unit script's text changed and the two hosts that install strata (its home-manager module is enabled at `users/nicky/nicky-hm.nix:403`, `strata = lib.mkIf (isP16 || isNike) {`, so `hosts/laptop-p16/laptop-p16.nix` and `hosts/server-nike/server-nike.nix` carry it) changed closure. Text inside `'' … ''`, `writeShellApplication` `text`, a unit `script` or a `runCommand` body is part of the derivation: wording fixes belong in Nix comments. Restored byte-identically; the explanation is now a Nix comment above `strata-server`. Verified on a partial diff (`46535e5..b698caa`, the only window the round touched): no added line places a numeric citation inside a string |
| Citation-gate design (round 17, `scripts/citation-check.sh`) | Repo names resolve from **git's index** (`git ls-files`), never `find` over a working tree - gitignored checkouts (`.opencode/node_modules` carries same-named `.nix`/`.py` files) satisfied citations no repo file backs. An unresolvable name is an **offence when its first path component is a top-level directory of this repo** (the citations naming `roles/modem.nix`, line 75, and `apps/bittorrent.nix`, line 11, are exactly this: those files are not in git); anything else nothing can read is printed and counted as **UNGUARDED** (a bare basename with no match, an upstream project's own source), never silent. Bare `:NNN` ranges bind to the closest preceding filename on the line - coverage 178 → 212. CI passes `PIN_NIXPKGS`, `PIN_STC = "${pkgs.switch-to-configuration-ng.src}"`, `PIN_AGENIX = "${agenix.outPath}"` and declares `pkgs.gawk` (the script runs awk) |
| Gates on `b12e543` (round-18 fixes) | citation gate pinned run: **269 citations, 0 offenders, 13 unguarded** (the declared unjudgeable shapes: 3 upstream `strata_cli` lines, the plugin `SKILL.md` path, live-unit and man-page citations - printed by design, never silent); pins absent -> **exit 2** with the usage line (a run without pins cannot judge pinned citations); `bash -n` exit 0; `shellcheck -s bash -S error` exit 0; `nix-instantiate --parse` exit 0 on all 5 touched `.nix`; `nixfmt -c` exit 1 first on 3 files (my insertions) -> formatted (`hosts/laptop-p16/data-volume.nix` 54->53, `roles/data-volume.nix` 204->202, `secrets.nix` 154->160) -> exit 0 on all touched, and the **citations those reformattings moved were re-measured** (crypttab 22-27 -> 31-36, `secrets.nix:137` -> `:145`); `statix check` exit 0 per touched file (one target per invocation - multi-file calls exit 2 without checking); `deadnix` silent. Per-host evals (one host per invocation): `warnings []` x5; preparer `enable = true` with `before = [local-fs.target data.mount data.automount]` on leto/hera/p16/nike, `no-unit` on laptop-xps (no role import, no `/data` mount); postgres services 0/3/3/4/4 and services++units 0/7/7/9/9 (leto/hera/xps/p16/nike), 0 postgres units on desktop-leto; litellm proxy + `/run/agenix/litellm-db-password` on p16 and nike only; `/data` tmpfiles rules 12/5/5/5/3 |
| Formatter check command, **re-measured in round 18** (`AGENTS.md:11`) | My round-17 row claimed `nix fmt -- --check <files>` **checks nothing and exits 0**. **That was false**, and the measurement behind it was invalid twice: the fixture was canonical, and I read `$?` **after a pipe** (that is `head`'s status). Re-measured with a fixture proven non-canonical (`nixfmt - < in > out; cmp in out`), capturing the command's own exit: `nix fmt -- --check <non-canonical file>` prints `<file>: not formatted` and **exits 1**; on a canonical file it exits 0 silent, file unchanged; `nix fmt --check` (no `--`) is `error: unrecognised flag '--check'`; `nix fmt -- --check` with no file arguments reads stdin with a deprecation warning; passing a directory prints the deprecation line **and then checks the `.nix` files inside it** (exit 1 if any is non-canonical) - so the **never pass `.`** rule stands. `nixfmt -c <files>` measures the same on the repo formatter (`flake.nix:110`). Two method rules recorded from this: capture the exit status of the *command*, never of the pipe displaying it; prove the fixture's non-canonicity before concluding anything about a check. AGENTS.md carries the measured matrix, and the gate rule: `nix flake check` runs **alone** - measured on this box, `kernel: Out of memory: Killed process 437094 (nix) total-vm:21704756kB` with the gate log ending mid-`hosts-eval` when it shared the box with a five-host eval |
| Closure proof `5652d1a` -> `b12e543` (the round-18 fix set), two clean checkouts, one eval per invocation | **DIFF on the four hosts that mount `/data`, SAME on laptop-xps.** leto `p820akv…` -> `rcwah7xx2r276d40z22j1090x3fzg2gg`; hera `8lxx61zg…` -> `dk8z67gvnr12rgrvldf6ry2rkrysfxka`; p16 `s76ksz5n…` -> `a0k1dmgmajlyh01iz2qra27hqfjwmc0h`; nike `lhd4c6i1…` -> `8vh2y7z2czj2z38y0xnjzgj137p016wc`; **xps `2xwr959pl1k5g1a4qmy55i0rl4hdjicy` unchanged**. The DIFFs are the intended changes (unit ordering edges, laptop-p16's new unit, nixfmt'd module sources). xps SAME is the control (**no** role import at that revision - measured against the round-18 tree: laptop-xps does not import `roles/data-volume.nix` there, so the SAME is the module's absence, not its no-op; the parenthetical as written - "role imported, `mountPoints = []`" - was false when written. Round 22 imports the module on laptop-xps: `mountPoints` stays `[]`, no unit is generated, and the always-evaluated assertions now exist on all five hosts) - my stated pre-measurement theory that xps must be DIFF ("the module's source hash is in the derivation") is **refuted by the measurement**. Method rule from this run: **never edit a script while it runs** - I updated the script's expectation header mid-run and the live shell desynchronised its byte offset (`syntax error near unexpected token 'done'` after all five verdicts printed): POSIX shells read scripts from disk sequentially. |
| Gates on the round-19 fixes (persona A's set, applied) | CI-parity measured: store-copy scan = **268 files = host `git ls-files` set**; CI vs host verdict sets diff-clean (274 vs 275 citations, 0 offenders, 13 unguarded each); pins-absent exit 2; attack matrix 13/13 caught (markdown-wrapped, trailing semicolon, `[..](target)`, trailing colon, space-separated ranges, a `data.mount` unit name carrying a number - reported UNGUARDED, never silent, a `foo/` prefix, a reversed range, a `role/` typo, a compact range `9990;9991`, a `src/` prefix, a bare colon-range binding); `bash -n`/`shellcheck` exit 0; `nix-instantiate --parse` exit 0 on touched `.nix`; citation gate pinned 275/0/13; per-host evals `warnings []` x5 with the same values as the pre-fix sweep (preparer before `data.mount` **and** `data.automount` on the four `/data` hosts; postgres 0/3/3/4/4 services, 0/7/7/9/9 services++units, 0 on desktop-leto; litellm proxy + secret on p16/nike only; `/data` tmpfiles rules 12/5/5/5/3) |
| Gates at the round-20 fixes (`7360e63`) | Pinned citation gate: 299 citations, 0 offenders, 13 unguarded, exit 0; pins named in the summary line (round-20 hardening); probes: nonexistent pin -> exit 2, four scanned-extension citations -> four UNGUARDED lines, never silent; empty scan set and zero-candidate sparse-checkout -> exit 2. `nix build .#checks.x86_64-linux.citations` exit 0. nixfmt -c / statix / deadnix / bash -n / shellcheck exit 0 on every touched file. |
| 5-host eval sweep at the round-20 tree | `warnings []` on all five hosts (one host per invocation; the sweep harness takes its log path as its third argument). postgres services 0/3/3/4/4 and services++units 0/7/7/9/9 (leto/hera/xps/p16/nike); litellm proxy + secret on p16/nike only; `/data` tmpfiles rules 12/5/5/5/3; preparer `before` lists carry `systemd-tmpfiles-setup.service` + `systemd-tmpfiles-resetup.service` on all four importing hosts; `/sync` preparer on hera/nike. |
| Closure proof `b12e543` -> round-20 tree | DIFF on desktop-leto, laptop-hera, laptop-p16, server-nike; **laptop-xps SAME**. The writer's stated expectation (DIFF via module source-hash) is REFUTED by measurement: derivations track evaluated values, not module text - comment-only changes do not move a host's closure. |
| Full gate `nix flake check --keep-going` at `26f68a9` | `all checks passed!`, exit 0, about 17 min (run alone, detached; the 3600 s harness-kill class is closed by the detached pattern). Includes the `citations` check now wired into CI. |
| Pull + merge before push (round 20/21 boundary) | `origin/main` had advanced eleven commits (deepseek-harness npm cache and lock fixes, magpie subPackages, rea npmDepsHash) while local was forty-five ahead. Zero file overlap (measured against the merge-base), so the merge touched no file of the `/data` work; incoming `.nix` parse clean; pinned citation gate on the merged tree: same 299 citations, 0 offenders, 13 unguarded, exit 0. Pushed after the merge.
| Round-22 gates, at the fix tree (this commit) | parse + nixfmt canonical on every touched `.nix`; `bash -n` on the generated scripts (both syncthing activation scripts, all five hosts, both guard literals; both preparer scripts); shellcheck: no new findings (the 4-item pre-existing set, measured identical at HEAD); statix clean per touched file; deadnix silent on the touched files; pinned citation gate **312 citations, 0 offenders, 13 unguarded, exit 0** (pins named in the summary line), plus the new nixpkgs-pin version identity check (26.11 pin → exit 2, 26.05 pin → pass, repo-as-pin → exit 2, all three measured) and the F8 candidate-flow fixture (`/tmp/opencode/f8test`: path-shaped exotic → UNGUARDED, bare exotic → dropped, tracked path-shaped → judged). 5-host eval sweep `warnings []` ×5 (one host per invocation; **the sweep does not force `config.assertions` — only a toplevel derivation does** — so this round's per-host assertions were first checked by the closure proof's B-side toplevel evals and the full gate's hosts-eval). Closure proof `d9c7d17` → fix tree: **DIFF on all five** (stated before measuring; `/tmp/opencode/closure22.log`), attribution by unit/activation-script diff (`/tmp/opencode/attr22.log`): laptop-xps = the two syncthing activation scripts alone (unit-name sets and the /etc tree identical — the new role import is eval-time only), desktop-leto/laptop-p16 + the `data-mountpoint` script, laptop-hera/server-nike + the `sync-mountpoint` script, and the four fleet-secrets hosts' /etc deltas (the unit bundle + the repo-source-hash README symlink). **The closure gate itself caught a defect of the fix set** (round-17 precedent): the duplicate-`mountPoint` assertion read `builtins.tryEval`'s result in the pre-2.20 shape (`? expr`); this host's Nix 2.34.9 returns `{ success, value }`, so every unit name collapsed to `null` and the assertion fired on any host with two mounts (measured standalone: five names → one unique). Fixed and re-measured (five distinct names; toplevel eval green); the plan's script range re-cited to 624-638 (chmod 635). Full gate `nix flake check --keep-going`: **all checks passed, exit 0, 992 s** (run alone; the 97-line exit-captured log shows every output checked, 13/13 namaka snapshots true). || Full gate + citations check on the round-19 fixes (HEAD `cc97bdd`, tree clean) | `nix flake check --keep-going` run **alone, detached** (the harness 3600 s SIGTERM killed both earlier attempts): **`all checks passed!`, exit 0, elapsed 860 s** (`/tmp/opencode/gate19.log` + `GATE-EXIT` marker); `nix build .#checks.x86_64-linux.citations` exit 0 -> `/nix/store/6jiykmibwz1lrshxwwdg19zxnwn8j1rk-citations`; citation gate pinned 277 citations / 0 offenders / 13 unguarded. The record rows themselves then needed the prose-numbers rule applied: quoting an attack shape with numbers **is** a citation to the gate, and the rows produced one offence (a name followed by a 9990-number, read through the gate's new bare-range binding rule) - examples of citation shapes are now written without numbers adjacent to names |
| Round-23 fixes, at the fix tree (this commit) | parse + nixfmt canonical on every touched `.nix`; statix rc=0 per touched file (one target per invocation); deadnix silent on the touched files; `bash -n` on `scripts/citation-check.sh` exit 0. Pinned citation gate **335 citations, 0 offenders, 15 unguarded, exit 0** (pins named in the summary line; the +2 unguarded over round 22 are unit-name cites - multi-user.target (lines 742-747) at plan + roles/btrfs.nix - printed by design per the round-19 precedent). Assertion harness (`/tmp/opencode/eval24.nix`, one minimal nixosSystem per synthetic case importing the live module and forcing `toplevel.drvPath` - the gate's hosts-eval forcing): PRE-fix reproduced every finding exactly (bare `x-systemd.automount` passes the exemption at rc 0, passes the `unprepared` admissibility at rc 0, comma-joined `x-initrd.mount` passes the stage-1 assertion at rc 0; both controls - plain-unprepared, separate-element initrd - fire); POST-fix all eight verdicts as pre-stated (rc 1/0/1/1/1/1/0/1), and the H3 case's `data-x-y-mountpoint` unit edge is `data-x.mount` (deepest), with `data.automount` emitted only on entries that carry the option. Generated scripts: `bash -n` + `shellcheck -s bash -S error` rc 0 on both syncthing activation scripts and all preparer units on all five hosts (`/tmp/opencode/scripts24.log`). Fleet facts at HEAD (one host per invocation, `/tmp/opencode/eval25.nix`): `warnings []` x5; `/data` tmpfiles 12/5/5/5/3 identical to round 18; preparer before-lists carry no `.automount` edge except laptop-p16's `data.automount` (A-L1); `roles.data-volume.unprepared = []` on all five (A-L4); p16's `postgresql.service` carries `RequiresMountsFor=/data/postgres/18` with the boot pull on `postgresql.target` (wanted by multi-user.target; pinned services/databases/postgresql.nix:742-747 and :862 - the service's own wantedBy is `[]`, measured) and `litellm-proxy.service` `Requires=postgresql.service` (B-F-5). Closure proof `b517f6a` -> fix tree (`/tmp/opencode/closure23.log`): **DIFF on all five**, stated before measuring, attribution measured by activation-script/unit-text diff (`/tmp/opencode/attr23.log`): laptop-xps and laptop-p16 = the two syncthing activation scripts alone; desktop-leto = syncthing scripts + `data-mountpoint` (+ the `etc` script as the unit bundle's carrier); laptop-hera/server-nike = syncthing scripts + `data-mountpoint` + `sync-mountpoint`; service-name sets identical on all five. Full `nix flake check --keep-going`: **all checks passed, exit 0, 1181 s** (run alone, `/tmp/opencode/gate23.log`: every derivation check incl. the two new hera script checks, `citations`, `hosts-eval`, all five nixosConfigurations). |
| Round-24 fixes, at the fix tree (this commit) | parse + nixfmt canonical + statix rc=0 + deadnix silent on the touched files (`roles/data-volume.nix`, `roles/bees.nix`, `hosts/laptop-p16/data-volume.nix`, `flake.nix`). Pinned citation gate **359 citations, 0 offenders, 22 unguarded, exit 0** (pins named in the summary line; the unguarded set is man-page and unit-name cites, printed by design). Assertion harness re-run against the reverted semantics: all eight verdicts as pre-stated (rc 0/0/0/1/1/1/0/1 - bare automount and unprepared-bare are legal again per the pinned `systemd.automount(5)` DirectoryMode= mechanism; both H2 controls, the plain-unprepared control and both H3 cases unchanged). Fleet eval (one host per invocation): `warnings []` x5, preparer before-lists unchanged (only p16 carries `data.automount`), `/data` tmpfiles 12/5/5/5/3 unchanged. `checks.scripts-syntax` now renders `xps-syncthing-data-dir.sh` (the false-literal gap closed). Closure proof `2a2298c` -> fix tree: **SAME on all five, as stated before measuring** (the round-24 edits are comments, assertion expressions/messages, flake checks and prose; no host derivation changes). Full `nix flake check --keep-going`: **all checks passed, exit 0, 1131 s** (run alone, `/tmp/opencode/gate24.log`). |
| Round-25 fixes, at the fix tree (this commit) | Precision round - four one-line factual corrections, no code changes: `roles/bees.nix` (the daemon ships at `lib/bees/bees` only, bin/ holds `beesd` + the PATH wrapper; the exec'd script is nixpkgs's own findmnt-capable derivative of upstream's, not "the upstream script"), plan §7's p16-preparer bullet (the refuted "automount fails at the missing directory" chain replaced with the round-24 mechanism - the site round 24's closure missed), plan step 9's reboot clause (kernel btime 08:54:07 per `uptime -s`; the 08:55:55 symlink mtimes are the stage-2 re-pointing, not the boot), and the round-24 audit-log row amended for the same two facts (fix-the-fact, not the finding). Gates: parse + nixfmt + statix + deadnix clean on the touched file; pinned citation gate **359 citations, 0 offenders, 22 unguarded, exit 0**; closure `72bcd45` -> fix tree: **SAME on all five, as stated before measuring** (comment/prose-only round); full `nix flake check --keep-going`: **all checks passed, exit 0, 1099 s** (run alone, `/tmp/opencode/gate25.log`). The assertion harness and fleet eval were not re-run: no assertion code, unit text, or activation script changed this round (the round-24 verdicts stand by construction). |
| Round-26 fixes, at the fix tree (this commit) | The round-26 HIGH resolved with the pinned mechanism of record: `systemd.mount(5)` Where= auto-creates a missing mount-point leaf for PLAIN mounts too ("If the mount point does not exist at the time of mounting, it is created as either a directory or a file..." - verbatim; the pinned manager carries "Failed to create mount point '%s', ignoring: %m"; NixOS stage-1's makeMountPoint also mkdirs). The module header, the exemption comment, both assertion messages, the mount-existence comment, the `_netdev` note, and the four host files were rewritten: the module's declared class is now the REAL residual set (round 27 amended: mount(5) has its own DirectoryMode= - parents and 0755 mode included - so the parents and determinism members of this row's original set never existed either; the surviving set is) - a symlink at the path (mount(5) forbids symlink destinations), a file at the path - and the device-absence class is explicitly the fleet's accepted no-`nofail` design (plan §4 item 5), not the preparer's job. Assertion LOGIC unchanged (opt-in declaration discipline; fleet declarations unchanged). Also fixed: plan:98 script cite 703-717 -> 763-777 (chmod 774), the header's host-file cites (hera 139->145, nike 194->195, p16 42->48 - the p16 one stale since round 24, leto 113->115), the plan Status header and step 6's stale pre-reboot state (B's findings), and the round-24 audit row's "the upstream script" clause. Gates: parse + nixfmt + statix + deadnix clean on the five touched files; pinned citation gate **359 citations, 0 offenders, 22 unguarded, exit 0**; assertion harness re-run (logic unchanged - expectations identical to r24: 0/0/0/1/1/1/0/1); fleet eval re-run; closure `48313ab` -> fix tree: **SAME on all five, as stated before measuring** (comments/messages only; note the closure script logged under closure25.log - the sed-generated closure26.sh kept its template's log path, the recorded base=48313ab line identifies the run); full `nix flake check --keep-going`: **all checks passed, exit 0, 1295 s** (run alone, `/tmp/opencode/gate26.log`). |
| Round-27 fixes, at the fix tree (this commit) | B's two highs resolved by reading mount(5) to its end: `systemd.mount(5)` carries its OWN `DirectoryMode=` - "Directories of mount points (and any parent directories) are automatically created if needed. This option specifies the file system access mode used when creating these directories. ... Defaults to 0755." (verified verbatim) - so the round-26 "residual classes" missing-parents and mode-determinism never existed either; the unit owns leaf, parents, and mode for every mount. The surviving residual set: a symlink at the path (mount(5) Where= forbids symlink destinations - round 27 verified the runtime chain ends in unit failure; the preparer removes a legacy one and repairs), a file at the path (creation-as-file is bind-only; the preparer refuses with a named failure), and the declaration discipline. Sites fixed: the module header, the exemption comment, the exemption message, the `_netdev` note, the header's p16 note, four host files, plan §4 item 4, and the §6/§7 restatements (the round-26 §6 row amended in place). B verified the survivors against the pins and the pinned v260.5 runtime source. **A's six lows - all one class**: the round-26 commit's own line insertions drifted six citations it did not re-measure (hera depends 97 to 100, nike 126 to 127, family-host's nike unit span 151-170 to 152-171 with the chmod lines 166/168 to 167/169, plan's nftables 303 to 304, plan's p16 crypttab 57-59 to 63, p16's options 75-81 to 81-87) - the round-18 re-measure rule violated by the fix round itself; A proved causality by `git show`. All re-measured, plus the writer's cascade re-measure (plan:98 script cite 763-777 to 768-782, chmod 779; header hera 145 to 146, leto 115 to 116). Gates: parse + nixfmt + statix + deadnix clean on the seven touched files; pinned citation gate **359 citations, 0 offenders, 22 unguarded, exit 0** (the gate is length-only; the L1-L6 class is semantic and was caught by the auditor's manual sweep - recorded as the gate's known limit); harness re-run (assertion logic unchanged in rounds 26/27 - expectations identical: 0/0/0/1/1/1/0/1); fleet eval re-run; closure `eb15b3e` -> fix tree: **SAME on all five, as stated before measuring** (comments/messages only); full `nix flake check --keep-going`: **all checks passed, exit 0, 1326 s** (run alone, `/tmp/opencode/gate27.log`). |
| Round-28 fixes, at the fix tree (this commit) | The first all-low round - six findings (four shared by both auditors), all fixed: the round-27 commit's own insertion had drifted the very citation it re-measured (hera depends :99 -> :100, the second consecutive fix-round self-drift on the same citation); the plan's litellm bullet and `services/secrets.nix` cited laptop-p16.nix :224/:51 (actual :233/:60, stale since round 23); the "three prompts" count is now hedged in §3 and §5 step 7 (the count is claimed two ways, §7, unverified until a measured boot); plan:66's quote is attributed to fstab(5) (its own sentence about mount(8)). Also deworded the round-27 rows' re-measure narration (bare `:NNN` after arrows bound to `systemd.mount` in the citation gate - cosmetic artifact, back to exactly 359/22). The assertion harness and fleet eval were not re-run: single-character comment edits and prose hedges only, no logic or config. Gates: parse + nixfmt + statix + deadnix clean; pinned citation gate **359 citations, 0 offenders, 22 unguarded, exit 0** (identical counts to the round-27 baseline); closure `956a9e2` -> fix tree: **SAME on all five, as stated before measuring** (comments/prose only); full `nix flake check --keep-going`: **all checks passed, exit 0, 1140 s** (run alone, `/tmp/opencode/gate28.log`). |
| Round-29 fixes, at the fix tree (this commit) | Eleven distinct fixes (the union of both auditors), all text-level, plus the round's real semantic advance: **the boot-prompt question is settled** - pinned `crypttab(5)` `password-cache=` "Defaults to yes" caches an interactively entered passphrase in the kernel keyring (2.5-minute timeout) and reuses it for the other containers, so a host whose LUKS devices share a passphrase (desktop-leto) prompts ONCE; the round-19 "three prompts" reading is refuted (the tree's own server-nike generated comment said one all along). Fixed: `scripts/data-volume-verify.sh`'s rollback precondition (it said "remount /data", contradicting `prepare.sh` and the plan - a round-13 site-closure miss; now "stays unmounted, do NOT remount, boot+reboot path"); the prompt count in `prepare.sh`'s handout, `hosts/desktop-leto/data-volume.nix` (both blocks), and plan §3/§7; the module's **option description** and assertion-list comment (still justifying with the pinned-refuted emergency-boot class and the round-24 automount-only carve-out - the one site a user actually reads); the last "parents" site (`hosts/laptop-p16/data-volume.nix`); plan §7's before-list (`sync.automount` - eval-refuted, conditional since round 23) and §4's `Before=` (`data.automount` only for automount entries); the script-cite history narration (703-717 -> 768-782 was recorded, then the round-29 edit moved it to 771-785/chmod 782 - re-measured); the syncthing STC label ("lines 2516-2540 the unit starts" -> the restart batch, aligning with the three other sites); `services/secrets.nix`'s two stale p16 cites (51 to 60, 224 to 233 - the round-28 "all three sites" claim was actually three of five); the plan's refuted "bees blocks the remount" sentence (systemd's `mount_reload` needs no unbusy mount - the stage-3 script already said so); `zeplan.md`'s systemd version (261.2 -> 260.5). Also the header's leto cite re-measured (:116 -> :119). Gates: parse + nixfmt + statix + deadnix clean; `bash -n` on both stage scripts; pinned citation gate **368 citations, 0 offenders, 22 unguarded, exit 0** (the delta over round 27's 359 is the record rows and new prose ranges committed in the same span; man-page references such as crypttab(5) are not counted by the gate at all - the unguarded count is unchanged); harness re-run; fleet eval re-run; generated-script `bash -n` + shellcheck re-run (the syncthing edit is a shell comment INSIDE the script string - the round-17 rule); closure `dd17f3c` -> fix tree: **SAME on all five** - and the writer's stated expectation (DIFF on all five, "the syncthing edit is a shell comment INSIDE the script string") was **refuted by the measurement**: the edited line is a Nix comment ABOVE the `text =` assignment (`text = ''` is at services/syncthing/default.nix:444, the comment at :435), so no script text changed at all; the round-17 rule cut the other way this time (not all comments near a script are code). Every edit this round is a Nix comment, option doc, message, or plan prose; full `nix flake check --keep-going`: **all checks passed, exit 0, 1225 s** (run alone, `/tmp/opencode/gate29.log`). |
| Round-30 fixes, at the fix tree (this commit) | Twelve distinct fixes (the union of both auditors), all text-level. **The two big mediums, found by both**: (1) plan §3's claims-table cell still carried the pre-settlement hedge ("claimed two ways in this tree and stays unverified until a measured boot") while §5 step 7 cross-referenced "§3/§7" as settled - round 29's fix edited §7 but not §3; now settled there too, **with the settlement's own premise stated**: "provided the three containers share a passphrase, which this plan does not record having measured". (2) The `unprepared` option description - rewritten in round 29 to "any mount ... is admissible because the generator auto-creates a missing directory" - contradicted its own assertion (which admits only nofail/noauto/automount; a plain boot-critical mount is refused by discipline): the qualifier is restored ("the criterion is the OPTION test; the automount arm is grounded in auto-creation; a plain mount is STILL refused"). (3) `scripts/data-volume-verify.sh`'s rollback sentence - a round-11 splice whose first half still said "the same wall hits a later switch" - repaired (the reload needs no unbusy mount; the busy mount does not block it; the bees stop is for the umount path), and the plan's "states this correctly" certification now matches the file. A's additional mediums: the ONE-prompt settlement's physical premise (root/swap/data sharing a passphrase) was **unrecorded** - the swap container's passphrase has never been measured, and a mismatch gives a second prompt per systemd-cryptsetup(8); the leto comment and plan step 7 now say so. And `hosts/server-nike/hardware-configuration.nix:20` attributed one-prompt to `boot.initrd.luks.reusePassphrases` - the option the same file calls inert - now attributed to the password-cache default. Lows fixed: the "/sync is a bind, so no automount edge" causal error (the edge is gated by the missing OPTION, not by bindness - the module's own rule); the script-cite narration (now attributed to round 29 with the measured per-round values 624-638/703-717/732-746/763-777/768-782/771-785); the p16 crypttab history (extended to the current 63); the gate-delta explanation ("+9 man-page references" - man-page references are not counted by the gate; the delta is the record rows and new ranges); the "not a switch" absolute (softened to "not a switch onto an unmounted mount point", matching prepare.sh's documented switch alternative); the round-29 row's self-contradicting "shell text" parenthetical. Cascade re-measures: leto dv :119 -> :121, nike hw-config :111 -> :113. **A's mechanism re-adjudication**: the prompt settlement survives the pins sentence by sentence (crypttab(5) password-cache= "Defaults to yes", systemd-cryptsetup(8) steps 4-5 check-before-query, systemd-ask-password(1) --keyname's cross-object purpose, the initrd wiring at luksroot.nix:1221/:1233, the same systemd package in the initrd as on the host) - with the cache-key composition (zeplan's global `cryptsetup` keyname) resting on systemd source **not in the store**, recorded as the largest residual uncertainty. Gates: parse + nixfmt + statix + deadnix clean; `bash -n` on both stage scripts; pinned citation gate **380 citations at the gate's build (the record rows of this commit add three more - 383; the gate runs before the rows are committed, the acknowledged records-row delta), 0 offenders, 27 unguarded, exit 0**; harness re-run; fleet eval re-run; generated scripts bash -n + shellcheck re-run; closure `87c9ef3` -> fix tree: **SAME on all five, as stated before measuring** (comments, option docs, script echo text and plan prose only); full `nix flake check --keep-going`: **all checks passed, exit 0, 1567 s** (run alone, `/tmp/opencode/gate30.log`). |
| Round-31 fixes, at the fix tree (this commit) | The union of both auditors (~19 findings, all text-level), across the two surfaces neither had been audited whole: the **operational runbook** (plan §5 + the stage scripts) and the **records** (§6/§7 + the audit log as a document). Operational: the plan's script cite re-measured AGAIN (775-789/chmod 786 - the round-30 edit's +4 lines moved it; the third consecutive fix-round self-drift on this citation, caught this time by the post-edit sweep the standards added); `verify.sh`'s unbalanced parenthesis from the round-30 rewrite repaired; **the stage-1 handout now includes plan §5 step 6** (the boot-default check it had silently dropped - the step that prevents booting a stale entry into the accidental-rollback state) with the correct command (`loader.conf`, not `ls` of `entries/` - the default is not a directory property, measured); the one-prompt conditional propagated to the handout, §7 and the leto comment (the leto parenthetical's self-contradiction - "the /data mount records that fact ... the SWAP ... is not recorded anywhere" - rewritten); the handout's gate privilege guidance corrected (a cached ticket is required); the SMART "see step notes" pointer now names the real place; the advisory to delete an already-gone file dropped; `verify.sh`'s splice-duplicated comment removed. Records: §7's "nothing in reverse: a `fileSystems` mount with no preparer entry is silent" is FALSE (the reverse-inclusion assertion exists since round 21 - `services/cifs-nestor.nix`'s mounts would now fail eval unless declared); §7's and AGENTS.md's claim that the plugin SKILL §3.6 "carries none of" the three convergence rules is FALSE (it now carries all three - added in the plugin worktree, still UNCOMMITTED there; the outstanding piece is the plugin's own commit/push); §6's scope statement ("Only gates and live-state measurements are recorded here ... kept out of this file") contradicted its own nine round-narrative rows - rewritten honestly; the tables' blank-line breaks removed (10 in §6, 1 in the log - the round-30 row had extended the class); the log's round-14 row annotated (the round-14 VERDICT row is absent from the log - a gap in the record, not just a numbering quirk) and the round-10 "missing narrative" note corrected (it was never true); the round-30 rows' line 1232 -> line 1233 (the binary vs the generator, measured) and the gate-count claim qualified (380 at the gate's build, 383 with the record rows - the acknowledged records-row delta). Cascade re-measures: leto line 121 -> line 122 (caught by the post-edit sweep). Gates: parse + nixfmt + statix + deadnix clean; `bash -n` + shellcheck on both stage scripts; pinned citation gate **386 citations, 0 offenders, 27 unguarded, exit 0**; harness re-run; fleet eval re-run; closure `880932f` -> fix tree: **SAME on all five, as stated before measuring** (comments, echo text and prose only); full `nix flake check --keep-going`: **all checks passed, exit 0, 1619 s** (run alone, `/tmp/opencode/gate31.log`). |

## 7. Follow-ups

- **Unguardable placeholder writes in the unmounted state (accepted boundary,
  round 22).** The `/sync` tmpfiles rules (`d /sync 2770 syncthing syncthing -`
  plus the lower-case `a /sync` ACL, `services/syncthing/default.nix`) and the
  hera/nike bind-source migration units write to the root-FS placeholder in the
  unmounted switch state: tmpfiles re-runs via `sysinit-reactivation.target`
  before the remount, and the migration units run at activation. That state is
  not declaratively guardable (tmpfiles.d has no conditional; the migration
  units are a one-shot legacy conversion), so it is accepted as a boundary
  rather than fixed: it is a single directory's mode/owner/ACL, not the deep
  2770 + ACL tree rounds 20-21 flagged (round 23: BOTH syncthing activation
  scripts now carry the state guard `hasSyncMount && !mountpoint` around every
  write, creation included, and the mount test is bind-sound - measured on
  util-linux 2.42.4's `mountpoint`, which consults the mount table rather than
  only comparing st_dev, so a same-filesystem bind reports mounted), and on hera/nike the unmounted
  state is reachable only in an entry-change switch window or a failed switch -
  their no-`nofail` `/data` takes a missing disk to emergency mode at boot
  instead of a persistent unmounted state.
  The same class's `/data` writers, for the record (B-F-3): at HEAD the
  per-host `systemd.tmpfiles.rules` `/data` sets are desktop-leto 12 (the
  `d /data 0755 root root -` from environments/family-host.nix's
  allDataDirRules, declared at :42-52 and rendered at :282, plus the
  game-library rules at hosts/desktop-leto/desktop-leto.nix:462-474),
  laptop-hera / laptop-p16 / laptop-xps 5 (family-host's `/data` +
  `/data/postgres` rules, services/postgresql.nix:155's
  `d /data/postgres/18 0700 postgres postgres -`, and the Studio-dir rules
  from family-host.nix:54-70 - on laptop-xps they describe root-FS
  directories, it has no `/data` mount), and server-nike 3 (its two Studio
  paths are skipped via roles.family-host.hostManagedDataDirs,
  roles/data-dir-ownership.nix - nike's own unit at
  hosts/server-nike/server-nike.nix:153-172 owns them). Measured by eval at
  HEAD (one host per invocation): identical sets to the round-18 sweep
  (12/5/5/5/3).

- **`roles/data-volume.nix` on laptop-hera and server-nike** — **applied in
  `d75d21c`, not deferred** (the module header said "recorded follow-up, not
  applied" until the round-15 audit caught that contradiction with the host files).
  Both declare `/data` with no `nofail` - laptop-hera in
  `hosts/laptop-hera/hardware-configuration.nix:80-85` (`compress=zstd`, `noatime`),
  server-nike on device `/dev/mapper/data` (`compress=zstd`, `noatime`; both
  measured by eval) - round 26 corrected the mechanism of record: a missing
  mount-point directory would self-create (pinned `systemd.mount(5)` Where=),
  so the preparer's value is the residual classes in the module header
  (the symlink/file states, round 27's corrected set), and the boot-critical
  class that remains by design is a missing DISK. Each host now
  imports the module with `roles.data-volume.mountPoints = [ "/data" ];`; evaluated:
  `data-mountpoint` exists on all four hosts that mount `/data` (desktop-leto,
  laptop-hera, laptop-p16 and server-nike) and on no host that does not
  (laptop-xps), scrub lists unchanged, `warnings []` on all five. **What is left is the rebuild, not the config**: the two hosts apply this at
  their next `nixos-rebuild`, and a rebuild of a laptop is the operator's call.

- **`users/flake.nix` cannot be evaluated from outside its own root.** It imports
  `../packages/hermes-agent` and `../overlays/ai-unstable.nix` (lines 54-58), i.e.
  above the flake root, so `builtins.getFlake` on it fails with
  `'overlays' is too short to be a valid store path`. Pre-existing, not part of
  this change; it means the CachyOS home configurations cannot be instantiated
  from a source snapshot (the root flake's `home-manager.users.*` path evaluates
  fine). Worth fixing by moving those imports inside `users/`.

- **bees' first pass** over 465 GiB on a spindle takes hours; `--loadavg-target 5.0`
  keeps the box usable. Dedup is offline, so capacity must cover N copies first.
- **Capacity**: the four accounts' chosen libraries are **130-150 GiB each** before
  dedup, i.e. 520-600 GiB of installed bytes against a **465.8 GiB** spindle
  (`lsblk` /dev/sda). That does not fit, and dedup does not make it fit: bees works
  offline and collapses only **byte-identical** extents, only after the copies
  exist. The volume is a budget of *unique* bytes - keep the accounts' combined
  unique library under roughly 430 GiB (shared titles are exactly what bees
  reclaims), and keep the big streaming titles on the SSD. Streaming-heavy
  titles (Destiny 2, Marvel Rivals, Where Winds Meet, SWTOR, R6 Siege, NFS Hot
  Pursuit Remastered, CS2) stay on the SSD: in-game FPS is unaffected by the HDD,
  the risk is load time and streaming stutter.
- **Disk age**: a 17-year-old spindle holds re-downloadable data only. The weekly
  scrub and `smartctl` are the early-warning pair.
- **Linger comments** on laptop-hera and laptop-xps cite the Orca runtime server,
  which is disabled on both (`orca.server.enable = false`); linger is still used
  there by nicky's other user units. Rewrite at the next touch of those files.
- **Codify the three convergence rules in the plugin, not just in this repo.**
  `AGENTS.md` states them as repo-level rules; the plugin's
  `configure-software/skills/configure-software/SKILL.md` §3.6 now carries all three
  (added in the plugin worktree, still UNCOMMITTED there - its own review + push is
  what is outstanding; round 31 measured this): the loop to convergence (two consecutive clean rounds),
  fix-the-fact site closure, and the blind auditor brief. They are what made rounds
  7-13 of this change work, and every other repo in this fleet deserves them -
  that is an edit in `~/code/llm-harness-plugins` (its own review + push), not here.

- **Key file or TPM2 token** (`systemd-cryptenroll` + `boot.initrd.systemd.tpm2.enable`)
  removes the single boot prompt entirely (crypttab password-cache makes the count
  one IF the containers share a passphrase - §3/§5/§7; a keyfile/TPM2 token removes
  the typing itself). laptop-p16 already runs the keyfile
  variant for its `/data` (`hosts/laptop-p16/data-volume.nix:63`, the `environment.etc."crypttab"`
text; 22-27 at round 18, 31-36 after the preparer block, 41-43 after the round-20
scope comment, 56-58 after the round-21 UUID assertion, 57 at round 22, 61 at round 24,
63 since round 26 - each insertion re-measured).

- **`/data` is deliberately unscrubbed on laptop-p16.** The computed scrub rule in
  `roles/btrfs.nix` skips `x-systemd.automount` mounts. There the weekly timer would
  pull the mount through `RequiresMountsFor` (a LUKS unlock and a spin-up on a
  laptop), and nixpkgs cancels a scrub on every suspend
  (pinned `tasks/filesystems/btrfs.nix:183-186`, `:201-203`), so the scrub starts
  over every week and never finishes. (Round 23, B-F-5: on laptop-p16 the volume
  is not idle at boot anyway - its own units pull the mount eagerly:
  `postgresql.service` carries `RequiresMountsFor=/data/postgres/18`
  (services/postgresql.nix:114, :145-153; pinned
  services/databases/postgresql.nix:862) and is required at boot by
  `postgresql.target` (wanted by multi-user.target, pinned lines 742-747), and the
  litellm proxy additionally `Requires=postgresql.service` (both measured on
  the HEAD eval); the automount's remaining value is the late-unlock and
  absent-key cases, and the positive side effect to record: with `nofail`, a
  failed `data.mount` also keeps postgresql from starting against the
  placeholder.) Watch that spindle with `smartctl`;
  `roles.btrfs.autoScrub.extraFileSystems = [ "/data" ];` opts in if you accept the
  spin-ups, and `roles.btrfs.autoScrub.skipFileSystems = [ "/data" ];` drops any
  computed target on any host - the list is `mkForce`d in `roles/btrfs.nix`, so those
  two options are the only hatches, and both are named in
  `hosts/laptop-p16/laptop-p16.nix`, where the decision is recorded. On laptop-hera,
  laptop-xps, server-nike and desktop-leto the same rule gives one scrub target per
  btrfs filesystem (`/`, `/home`, `/nix` are subvolumes of one filesystem on
  desktop-leto and server-nike: scrubbed once, not three times).

- **udisks2 gives a parallel, user-unmountable mount.** The fleet enables udisks2,
  so any local session that knows the passphrase can `udisksctl unlock` and mount the
  same filesystem at `/run/media/<user>/data`. "Not unmountable by non-admins" is
  therefore a property of the **fstab mount** (`data.mount`), not of the volume: a
  user can unmount their own `/run/media` mount and open the volume themselves.
  Mitigation candidates: `services.udisks2.enable = false` on this host, or polkit rules;
  needs its own change with the desktop's expectations checked first.

- **`games/steam.nix:57-62` is an assertion every family host inherits.** Steam's
  scoped port rules need the nftables backend, so the module asserts
  `config.networking.nftables.enable`. `environments/family-host.nix:112` imports the
  module, family-host reaches the laptops through `environments/family-laptop.nix:30`
  (and the backend through `environments/laptop.nix:10` →
  `environments/laptop-firewall.nix:11`), and server-nike imports family-host directly
  at `hosts/server-nike/server-nike.nix:22` and sets
  `networking.nftables.enable = true` at
`hosts/server-nike/server-nike.nix:284` (304 at the round-28 re-measure; the
  2026-12-25 Strata rewrite removed the hugepage sysctl block above it -
  re-measured 2026-12-26). Accepted as-is: the failure is loud
  (evaluation refuses, and the message names `games/steam.nix`), and the fleet uses the
  same pattern in `services/avahi.nix:10-11`, `services/sonos.nix:12-13` and
  `services/tor.nix:27`. What it costs is the pointer: a host that drops the nftables
  backend fails at a *games* file for a *firewall* decision. If a host is ever meant to
  run without nftables, gate the import in `games/steam.nix` on the backend
  (`mkIf config.networking.nftables.enable`) instead of asserting.

- **A dead spindle means emergency mode on a family desktop, and there is no
  family-facing recovery text.** §4 item 5 accepts the consequence (`/data` is
  required, no `nofail`), and an older boot entry boots fine - it just starts the
  PostgreSQL era again with the cluster parked (the restore order is in
  `scripts/data-volume-verify.sh`). What is missing is the page the family would
  act from: which entry to pick, what to expect, when to call nicky. Worth its own
  change, in `users/readmes/`.

- **`litellm-db-password` is decryptable by every host.** `secrets.nix:145` gives the (line 137 at `5652d1a`; the round-18 comment grew the file to 160 lines)
  key to `user-nicky ++ hosts`, while **server-nike and laptop-p16** consume it (measured at
  `hosts/laptop-p16/laptop-p16.nix:220` is `services.litellm-proxy.enable = true;`
  (222 at `5652d1a`; the round-19 and round-21 comment edits shifted it to 233 - round 28
  re-measured; the 2026-12-25 Strata run-config rewrite moved it again, to 220 -
  re-measured 2026-12-26), the module import is `:60`,
  and laptop-p16's eval mounts `/run/agenix/litellm-db-password`);
  the mount gate in
  `services/secrets.nix:113-121` is now strict (`litellm-proxy.enable &&
  services.postgresql.enable`, no `or true` default, which could only fire as a
  silent open-gate against a missing `postgres` group). Narrowing the **recipients**
  is a re-key, not a comment edit: agenix recipients are a build-time set, so it
  needs its own secrets change with `secrets-structure/README.md`'s re-keying model.
- **Dangling unit reference, pre-existing and out of scope here**
  (`services/host-age.nix:256-257` and `services/ssh-user-keys.nix:62`):
  `age-secrets-guard` declares `After`/`Wants = [ "agenix-install-secrets.service" ]`
  and `ssh-user-keys.service` orders `After` the same unit. No evaluated config on
  this fleet has such a unit: agenix 0.15 creates it only under
  `systemd.sysusers.enable` (`age.nix:343`, `:362`, `:389`), false on all five hosts,
  and decrypts through the `agenixInstall` activation snippet in `/activate`
  (`age.nix:397-403`; `age.nix:162-164` is the `chownSecret` helper, not this claim).
  The `Wants` can never resolve. Worth its own change,
  with the ordering rewritten against agenix's real activation point.

- **Older-generation boot resets server-nike's host-managed `/data` dirs (add to the
  operator's rebuild briefing for the two hosts this change asks to rebuild).**
  `roles/data-dir-ownership.nix` exists so the fleet tmpfiles rules are not the last
  writer of `/data/unsloth` and `/data/containers/nicky` (2770 setgid group-writable:
  Studio's group share and its podman storage). It was added in `d75d21c`; at
  `46535e5` `environments/family-host.nix` carried unconditional
  `d /data/unsloth 0700 nicky nicky -` and `d /data/containers 0755 nicky nicky -`
  rules. So booting (or `switch`-ing) an **older** generation on server-nike resets
  those two directories from 2770 to 0700/0755 nicky:nicky at every activation - the
  Studio group share and podman storage break quietly, with no error. Measured in the
  config, not on the host (no sudo). Same shape on laptop-p16 for its Studio dirs.
- **laptop-p16 now runs the mount-point preparer** (round 18): it imports
  `roles/data-volume.nix` and enables `roles.data-volume.mountPoints = [ "/data" ]`, and
  the unit orders before `data.automount` as well as `data.mount`. Rebuilding this host is
  what applies it. Round 24 corrected the rationale from the pinned
  `systemd.automount(5)`: the generator CREATES a missing automount mount
  point itself (DirectoryMode=, default 0755), so the state "automount
  fails at the missing directory, nofail continues, tmpfiles fills the
  SSD" does not exist - the preparer's value is the named-failure states
  (legacy symlink, non-directory path), and the ordering
  edge (round 25 closed this false premise at this site; it had survived
  here while the module comments were fixed). The contamination case below
  is unaffected.

- **Studio-rule gating on the mount (round 19, opened by the preparer-scope audit).**
  The preparer guarantees the **directory** exists before `data.mount`/`data.automount`;
  it cannot prevent the contamination case (no keyfile on a fresh p16 install, absent
  disk, cryptsetup past `device-timeout`): tmpfiles `d` rules create parents as needed,
  so `/data/unsloth` + `/data/containers/nicky` land on the root FS with or without the
  preparer. The declarative close is gating those rules on the volume (e.g. a
  `fileSystems."/data"`-presence + cryptsetup-source condition in
  `environments/family-host.nix`), not a mkdir.
- **Boot-prompt count: settled round 29 (was round 19's two-way claim).**
  `crypttab(5)` `password-cache=` - "Defaults to yes": an interactively entered
  passphrase is cached in the kernel keyring (2.5-minute timeout) and reused for
  the other containers, so a host whose LUKS devices share one passphrase prompts
  ONCE at boot - and whether desktop-leto's three containers do is NOT recorded
  as measured (§3/§5 say so; a mismatched swap passphrase prompts twice). The earlier three-prompt reading in
  `hosts/desktop-leto/data-volume.nix` was refuted from the man page (the comment
  is corrected); server-nike's generated comment already said one. A keyfile or
  TPM2 token removes the prompt entirely. The boot remains the operator's
  confirmation.
- **Fleet-wide preparer coverage (round 19, settled).** The reverse-inclusion
  assertion has existed since round 21 (every non-exempt `fileSystems` mount point
  must be in `mountPoints` or in `unprepared`); `/sync` - the live instance it
  caught on laptop-hera and server-nike - is fixed: both hosts declare it, and the
  measured before-list is `[local-fs.target sync.mount systemd-tmpfiles-setup.service
  systemd-tmpfiles-resetup.service]` (no `.automount` edge - the edge is gated on the
  entry's own `x-systemd.automount` OPTION, not on bindness, and neither record
  carries it). What is NOT covered: `services/cifs-nestor.nix`'s mounts would now
  fail evaluation unless declared - that module is not imported today; if it ever
  is, its mounts must go in `mountPoints` or `unprepared`.
