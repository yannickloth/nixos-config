# desktop-leto: second disk mounted at /data, game libraries on it

- **Date:** 2026-12-04
- **Status:** **applied on desktop-leto.** Generation 24 (2026-12-05 11:41) is live:
  `/data` mounted from `luks-af4c506e-…` at `subvolid=5`, `/data/steam` and
  `/data/lutris` are real subvolumes (inode 256), `/data/shared` is a plain dir,
  the per-account dirs exist, no `postgresql*` unit, no Studio user unit. Stage 2
  was run as a **switch** with `/data` pre-mounted (the plan's no-reboot variant):
  `data.mount` adopted the existing mount, the switch did not exit 4, and
  `data-mountpoint` finished with status 0.
  **The boot path is NOT validated:** no boot into generation 24 has happened
  (`/run/booted-system` is system-23, `journalctl --list-boots` starts 2026-12-04
  11:57). The documented boot route - preparer unit before `data.mount`, the three
  passphrase prompts, tmpfiles `v` at boot - has therefore never executed on this
  machine. Validate it as `sudo nixos-rebuild boot --flake .#desktop-leto` +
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
| `/data/postgres/18` | live PostgreSQL 18 cluster: `postgresql.service` active, listening `0.0.0.0:5432`; databases `postgres` + `nicky` (no tables), templates, **no `litellm` database**; no client connection on `:5432` when measured. The data directory is the configured `/data/postgres/18` itself (pinned `services/databases/postgresql.nix:764` exports `PGDATA = cfg.dataDir`); its size is unreadable without root (0700 `postgres`) | `systemctl`, `ss -ltnp`, `psql` |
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
| `defaults` ⇒ always mounted, root-only unmount | yes | fstab(5): the kernel defaults are *usually* `rw, suid, dev, exec, **auto**, nouser, async` (mount(8) "does not have any hardcoded set of default options"); `filesystems.nix:134-135`; generator units are required by `local-fs.target` |
| btrfs needs an fsck pass | no | `fsToSkipCheck` includes btrfs (`filesystems.nix:260-267`, btrfs at :267) → the `0 0` in fstab |
| `allowDiscards = true` is desirable | no | default false (`luksroot.nix:802`); TRIM gains nothing on a spindle |
| `reusePassphrases = true` gives one prompt | **no, inert here** | stage 1 is the default and opens one crypttab entry per device (`luksroot.nix:590-611`); the module's own assertion says it "has no effect with systemd stage 1" (`:1107-1112`). Expect **three** prompts: root, swap, data |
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
4. **Mount-point preparer** (`data-mountpoint`, `hosts/desktop-leto/data-volume.nix`):
   oneshot, `After=local-fs-pre.target`, `Before=local-fs.target data.mount`,
   `WantedBy=local-fs.target`, `DefaultDependencies=false`, `ExecStart = mkdir -p /data`
   **and** `chmod 0755 /data` (`roles/data-volume.nix:112-115`, the unit's `script`).
   Without it the first boot fails the mount and, with no `nofail`, lands in
   emergency mode.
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
   and installs it as the boot-loader default, and **does not activate**: the
   action set is `Switch | Check | Boot | Test | DryActivate` (pinned
   `switch-to-configuration-ng/src/main.rs:110-116`), `Switch | Boot` install the
   bootloader entry (`:1847-1850`) and `Boot` exits there, before the activation
   step (`:1863-1865`). Everything this change needs then runs in the boot order
   it was written for: stage 1 opens the LUKS volume from crypttab,
   `data-mountpoint` creates `/data`, fstab's `data.mount` mounts it at the
   fs-tree root, `systemd-tmpfiles-setup` creates `steam` and `lutris` **on
   btrfs**. No manual mount, no switch-time tmpfiles.
6. `sudo reboot`. Expect **three** passphrase prompts (root, swap, data).
7. Gate: `sh scripts/data-volume-verify.sh` (as nicky, without sudo).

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
(`:1846-1850` installs for `Switch | Boot` only, and `Boot` exits at `:1862-1864`).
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
    unit absent (remove the file the previous generation left in
    `~/.config/systemd/user`).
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
   unchanged units are not restarted (`main.rs:1985-1996`). Coming forward again is
   the documented `boot` + reboot path - preparer, then `data.mount`, then
   tmpfiles - not a switch onto an unmounted mount point (§5 "Why not switch
   first", and the same for `test`, below).

`umount /data` needs `beesd@hdd` stopped: it is `ExecStart=… bees-service-wrapper run
/data …` with `workDir=.beeshome` (closure drop-in), active and enabled, so the
mount is permanently busy by design — `umount` answers `target is busy` otherwise.
The same wall appears on any later switch that changes the `/data` mount options:
the mount unit is reloaded (remount), and an active `beesd@hdd` blocks it.

Do it **before** activating any older generation — by booting an entry, by
`nixos-rebuild switch --rollback`, or by any other activation — for the same
reason: activation unmounts `/data` first (`main.rs:1997-2004`), the older
config's own tmpfiles rules then create `/data/postgres` and `/data/postgres/18`
on the SSD, and `preStart` runs `initdb` into them.

The order is not cosmetic. An older generation starts `postgresql.service` with
`services.postgresql.dataDir = /data/postgres/18`, and the nixpkgs module's
`preStart` runs `initdb` when the data directory is empty (pinned
`services/databases/postgresql.nix:769-777`): boot it first and it silently
initialises a fresh empty cluster where the old one used to live. Stage 1 writes
only inside `/var/lib/postgres-pre-data`.

## 6. Validation and audit

| Check | Result |
|---|---|
| `nix flake check --keep-going` (five host configs, hosts-eval, parse-all, scripts-syntax incl. the two stage scripts, nix-unit, namaka snapshots, age-secrets audit) | **all checks passed**, exit 0, on `b33ef1b` at 18:21 |
| `nix build` of desktop-leto's toplevel | **exit 0** on `b33ef1b`: `/nix/store/syszm3krydhgl1d1yxanvfrbjjqv7y0j-nixos-system-desktop-leto-26.05.latest`. In that closure: no `postgresql*` unit; `etc/fstab` has one `/data` line; `data-mountpoint.service`, `beesd@hdd.service.d`, `btrfs-scrub-data.{service,timer}` present; `etc/tmpfiles.d/00-nixos.conf` has the 12 `/data` rules |
| Generated home-manager unit files (evaluated `home.file` keys) | desktop-leto: no `unsloth*`, no `postgresql*` file, no wants symlink. laptop-xps (Studio on, HM proxy off): Studio's four files plus its wants symlinks, no postgres file |
| Evidence for the round-4 blocker | The pre-fix build of this host, `/nix/store/syszm3krydhgl1d1yxanvfrbjjqv7y0j-…`, has `activate:586` = `chown root:postgres "$_truePath"` and `activate:276-303` decrypts `pg-nicky-password.age`. The chown target does not exist on this host: evaluated, `config.users.groups` and `config.users.users` have no `postgres` entry (the postgresql module declares them only while enabled, pinned `services/databases/postgresql.nix:607`, `:717`, `:726`), and this host sets `roles.postgres.enable = false`. `/etc/group` is not a closure file to grep, it is written during activation, which is why the check has to be on the evaluated user/group sets. The activation runs under the ERR trap from `lib.sh`, so the failure is fatal. In the post-fix build, `/nix/store/dmp4ygs64gf2mcyc992hkg5dy9vvqv68-…`, the activation contains no `chown root:postgres` line and no reference to `pg-nicky-password` at all |
| Probe artefacts, accounted (so a "CHANGED" line is never read as a leak) | Two probe paths are not real options and hash only their error text: `systemd.services.agenix.serviceConfig.ExecStart` (agenix decrypts in the activation snippet, there is no `ExecStart`) and any path absent at the baseline (`roles.postgres.enable`, `systemd.services.data-mountpoint.wantedBy`, `beesd@hdd.wantedBy`). `age.secrets` also hashes definition positions, so editing `services/secrets.nix` moves that hash on every host: re-compared as effective settings (`path`, `mode`, `owner`, `group`, `keysUser`, `decryptArgs`, `user`), laptop-hera, laptop-p16, laptop-xps and server-nike are identical, and their secret key lists are identical |
| Five-host eval sweep after round 13 (`/tmp/opencode/eval13.nix`, `nix eval --raw --impure -f …`) | desktop-leto `scrub ["/" "/data"]`, `btrfs-scrub-{-,data}` with `RequiresMountsFor` `/` and `/data`, `data-mountpoint` present, `roles.data-volume.mountPoints = ["/data"]`, bees keys `[btrfs hdd]`, **zero** `postgresql*` units, 12 `/data` tmpfiles rules, `warnings []`. laptop-hera `scrub ["/" "/data"]` + `RequiresMountsFor /data`. server-nike `scrub ["/" "/data"]` + `/data`. laptop-p16 `scrub ["/"]`, no `btrfs-scrub-data` unit (the automount rule, by decision). laptop-xps `scrub ["/"]` (it has no `/data` mount - tmpfiles creates the plain dir). Root scrub units carry `RequiresMountsFor = [ "/" ]` on all five. Studio dirs `d /data/unsloth 0700 nicky` + `d /data/containers/nicky 0755 nicky` on the four Studio hosts, none on desktop-leto. `litellm-db-password` mounts on laptop-p16 and server-nike only (proxy AND cluster), and the stricter gate changed **no** host's secret set - `services.postgresql.enable` is defined on all five, so the old `or true` was inert |
| Merged tree's tooling dependency (found by site closure, fixed on this host) | `opencode.json:12` registers `../llm-harness-plugins/configure-software/opencode` and `AGENTS.md` cites that skill's sections, but the plugin **was not on this machine**: the plugins clone was 32 commits behind `origin/main` and had no `configure-software` at all, so the registration and every citation in `AGENTS.md` pointed at a nonexistent path - and the merge had just deleted the in-repo copies (`.opencode/skills/configure-software/*`, `.opencode/agents/software-config-auditor.md`, `.opencode/skills/validate-command/SKILL.md`) that used to serve them, including the agent this plan's audit rounds run through. Fixed with `git merge --ff-only origin/main` in `~/code/llm-harness-plugins` (0 ahead, clean worktree) to `cce55a4`; `configure-software/{agents,opencode,skills}` present, `skills/configure-software/SKILL.md:237` is §3.6. `AGENTS.md` also carried a citation defect of mine: my three convergence rules said "(skill 3.6)", and §3.6 is "Re-verify + audit" - it contains none of them. They are repo-level rules now. The other four hosts run their own plugins clone: fast-forward there before the next agent session on them. |
| Gates re-run on `3a4d5f1` (the round-5 fixes) | **exit 0**: desktop-leto toplevel `/nix/store/r8yay3k8cym54483bbvrh3k1d32ykjl4-nixos-system-desktop-leto-26.05.latest`; in that closure `chown root:postgres` lines **0**, `pg-nicky-password` references **0**, `postgresql*` units **0**, `data-mountpoint.service` 1, `beesd@hdd.service.d` 1, one `/data` fstab line, 12 `/data` tmpfiles rules. `checks.scripts-syntax`, `age-secrets`, `unit`, `parse-all` exit 0 (`/tmp/opencode/gate9.log`) |
| Gates on `7ca0cb7` (the round-4 fixes) | **exit 0**: toplevel `/nix/store/dmp4ygs64gf2mcyc992hkg5dy9vvqv68-…` plus nine light checks (`scripts-syntax`, `age-secrets`, `unit`, `snapshots`, `apparmor-parse`, `python-compile`, `strata-fail-closed`, `printing-script`, `parse-all`, `/tmp/opencode/gate6.log`), and `checks.hosts-eval` — all five host configs plus home-manager — exit 0 in 35 min (`/tmp/opencode/gate7.log`) |
| `nix flake check --keep-going` on `3a4d5f1` | **all checks passed, exit 0** in 36 min (10:16→10:53, `/tmp/opencode/gate8.log`): every derivation check (namaka snapshots all true, `scripts-syntax` incl. the two stage scripts, `age-secrets`, `unit`, `apparmor-parse`, `printing-script`, `python-compile`, `strata-fail-closed`), all five `nixosConfigurations` (desktop-leto, laptop-hera, laptop-p16, laptop-xps, server-nike), and `checks.hosts-eval`. Every commit after `3a4d5f1` touches only this plan file, so no config input moved after the check |
| Generated fstab | one `/data` line: `defaults,subvolid=5,noatime,compress=zstd,x-systemd.device-timeout=10s 0 0`; no `user`/`users`/`nofail`/`noauto` |
| Generated units | `data-mountpoint` (oneshot, ordered before `data.mount`), `beesd@hdd` (`RequiresMountsFor=/data`, 256M floor), `btrfs-scrub-data.{service,timer}` (the weekly scrub picks up the new mount automatically) |
| Generated tmpfiles | 12 `/data` rules in order, no postgres/unsloth/containers rule on this host |
| Cross-host probe (hashed evals, baseline `46535e5` vs the change, run twice: 18 paths, then 15 paths including nicky's user-postgres units, `home.activation.pgpass`, strata and litellm-proxy) | Round 1: laptop-hera, laptop-p16, laptop-xps, server-nike byte-identical; desktop-leto only. Round 2 (after gating the user cluster): on the four other hosts **only** the three `postgresql*` user units disappear, which is the point of the fix; everything else on those hosts is byte-identical, including `pgpass`, strata, `litellm-proxy.enable`, tmpfiles, fstab, bees, linger |
| statix / deadnix on every touched file | clean (the one statix finding the bees rewrite introduced is fixed with `inherit (i)`) |
| nixfmt | canonical on the new files (`services/postgresql-enable.nix`, `hosts/desktop-leto/data-volume.nix`, `hosts/desktop-leto/desktop-leto.nix`, `environments/family-host.nix`, `roles/bees.nix`); the pre-existing files that were already non-canonical keep their house formatting, so the diffs stay semantic - CI does not enforce formatting (`flake.nix:95-97`) |
| Audit round 1 | FAIL → findings applied (passphrase count, `subvol=@`, bees sizing, citations, commit split) |
| Audit round 2 | PASS with 13 findings → applied in `7e9454c` |
| Audit round 3 (convergence, `46535e5..HEAD`) | **FAIL**, 2 blockers + 7 non-blocking → all applied in `b33ef1b`: (1) the change would have unblocked a trust-auth user-level PostgreSQL on this host, gated now; (2) the apply sequence was referenced by two config comments and absent from the repo, committed now. Non-blocking: the home-manager unit stub, the `enableTCPIP` claim, the bees tier wording, linger's role on this host, the swap figure, the Studio/secret claims in `README.md`/`secrets.nix`/`nicky-hm.nix`, the steam.nix anchors, the two kid readmes |
| Audit round 4 (convergence, full range) | **FAIL**, 1 blocker + 6 non-blocking → all applied: (1) `services/secrets.nix` mounted `pg-nicky-password` with `group = "postgres"` on a host where the postgresql module creates no `postgres` group (pinned `services/databases/postgresql.nix:607/:717/:726`), so agenix's `chown root:postgres` in the activation fails and the switch aborts with exit 1, half-applied. The secret is now gated on `services.postgresql.enable` (eval: absent on desktop-leto, present on the four cluster hosts; `litellm-db-password` additionally requires the cluster, which is how it already behaves). Non-blocking: stage 1 parked the cluster *inside* `/data` (moved outside, matching this plan's own precondition); the verification pipeline had no `pipefail`; rollback needed an explicit restore-before-boot ordering (the initdb trap above); `users/opencode.nix:90` and `parents.md:45` still said Studio runs on every host. Verified independently: `statix` clean per touched file, `deadnix` clean, shellcheck exit 0 on both scripts, the four other hosts instantiate, `nix build` of desktop-leto reproduces `/nix/store/syszm3krydhgl1d1yxanvfrbjjqv7y0j-…` |
| Audit round 5 (convergence, full range, **local-only** — the earlier attempt died trying to resolve `server-nike`, so every fact about the other hosts is flake evaluation, never a network call) | **PASS**, 1 medium + 4 low, all applied in `3a4d5f1`: (1) the apply sequence put the switch before the mount, which fails the switch (tmpfiles re-runs on the live system, `After=local-fs.target`, pinned `system/boot/systemd/tmpfiles.nix:253-261`; a failed job is exit 4) and creates the `/data` layout as plain directories on the SSD that the mount hides — stage 2 now mounts first; (2) `postgresql-set-litellm-password` was gated on the proxy alone while its secret is gated on the cluster, now `cfg.enable && litellmEnabled`; (3) the Studio/container-backend/`/data`-volume/linger host lists were stale, now the evaluated sets (Studio 4 of 5, linger 5 of 5, `/data` a LUKS volume on 4); (4) `postgresql_18` was in nicky's `home.packages` on every host, now installed by `packages/litellm-proxy/home.nix` under its own gate (eval: nicky on CachyOS `postgresql-18.7`, every other account and every NixOS host none); (5) the `defaults` citation pointed at the option default instead of fstab(5)/mount(8). Independently verified by the auditor: secret settings identical on the four cluster hosts, no secret chowning a missing group on any host, shellcheck exit 0 on both scripts, fstab/units/tmpfiles/bees facts read out of the built closure |
| Audit round 6 (convergence, full range) | **PASS**, no blocker, no high: all five round-5 fixes confirmed against the pinned sources and the evaluated configs (incl. the exit-4 anchor `switch-to-configuration-ng/src/main.rs:2573-2578`, the tmpfiles anchor `tmpfiles.nix:253-261`, `fstab(5)`'s `defaults` list, the `postgresql.nix`/`luksroot.nix`/`bees.nix`/`filesystems.nix` anchors, all five toplevels + four subflake activations instantiate, `config.warnings == []` on all five hosts). 2 medium + 3 low, applied: (1) `users/aeiuno/aeiuno-hm.nix:178` still said Studio "runs on every host"; (2) `scripts/data-volume-prepare.sh` printed a handout that skipped the mount-before-switch step the plan gained in round 5 — the handout now prints the unmount/open/mount commands with the reason; (3) `parents.md` said Steam lives in the home folder "on the hosts with one disk" (server-nike has a second disk and keeps Steam in the home folder too); (4) `services/secrets-README.md` described `litellm-db-password` as server-nike-only (laptop-p16's NixOS config mounts and consumes it as well); (5) the plan quoted fstab(5)'s `defaults` list as a definition where the manpage says "usually". Verified: shellcheck exit 0 on both scripts, `checks.scripts-syntax` exit 0, statix and deadnix clean |
| Audit round 7 (convergence, full range, live host) | **FAIL**, 1 high + 3 medium + 5 low → all applied: (1) **high** - `data-volume-verify.sh` grepped `PATH.*steam`, and btrfs-progs 6.19 prints lowercase `path steam` with no header, so the stage-3 gate could never pass on a correct volume; (2) `data-mountpoint ran` used `systemctl is-active` (a `Type=oneshot` unit is inactive after running) plus `systemctl show -q`, which does not quiet a printed result (systemctl(1)), so it was a false FAIL - now `systemctl show -p ExecMainStatus --value … \| grep -qx 0`; (3) the mount-first switch left an exit-4 hole: `data.mount` is a new unit at switch time, mount units start through mount(8), and mount(8) reports "already mounted" (exit 32) for a covered mount point - stage 2 is now `nixos-rebuild boot` + reboot (`boot` installs the boot-loader entry and exits before activation, pinned `main.rs:110-116`, `:1847-1850`, `:1863-1865`), so the LUKS open, `data-mountpoint`, `data.mount` and the tmpfiles subvolumes all run in the boot order they were written for; the mount-first switch stays documented with its `reset-failed` recovery; (4) the rollback ordered `mv … /data/postgres` with no precondition that `/data` must be the SSD directory - it would have put the cluster on the spindle; (5) `README.md:16` still said every library is `~/.local/share/Steam`; (6) a duplicated mount line in stage 2; (7) `verify.sh` reads `$HOME` and the invoker's user manager, so its header now says run it as nicky without sudo; (8) `fsToSkipCheck` citation was `filesystems.nix:260-266`, btrfs is :267 - fixed in the plan and in `data-volume.nix`. The round-7 claim that `postgresql.nix:717` should be :716 is **refuted**: `users.users.postgres = {` is line 717 in the pinned source. (9) the users subflake cannot be instantiated offline here (`users/flake.nix:50-57` imports above the flake root, `builtins.getFlake` fails with `'overlays' is too short…`) - pre-existing, out of this range, recorded as a follow-up |
| Audit round 8 (convergence, full range; found the change **already applied** — generation 24, live 11:41) | **FAIL**, 1 high + 1 medium + 5 low, all applied: (1) **high** - the rollback paragraph was unsafe: the reverted config *does* carry five `/data` tmpfiles rules (measured on `46535e5`), and switching it unmounts `/data` (`main.rs:1997-2004`) *and* starts `postgresql.service`, whose `preStart` runs `initdb` into the empty tmpfiles-created `/data/postgres/18`; the order is now stop → `umount /data` → `mkdir -p /data/postgres` → `mv original-<date>/.` → chown/chmod → switch, and a bare `mv original /data/postgres` is called out as nesting one level too deep. (2) `data-mountpoint ran` PASSed on a **missing** unit: systemd materialises not-found units on D-Bus with `ExecMainStatus=0`, so the check now requires `ExecMainPID != 0` as well. (3) the fstab check was vacuous (no `/data` line ⇒ PASS), it now requires the line to exist. (4) the `preLVM` follow-up was false (`grep -rn preLVM --include=*.nix .` → no hits) - bullet removed. (5) the plan's Status was stale - it records generation 24, the real mount/subvolume state, and that stage 2 ran as a *switch* with `/data` pre-mounted (`data.mount` adopted the existing mount, no exit 4, `data-mountpoint` finished 0). (6) the dangling `agenix-install-secrets.service` reference is in `services/ssh-user-keys.nix:62` too. (7) `users/flake.nix` above-root imports are lines 54-58, not 50-57. Verified by the auditor: `services.py:229-243` (`set_profile` for `SWITCH \| BOOT`, `nix.py:668-672` `nix-env --set`) ⇒ `boot` does create a generation; `main.rs:1847-1850` + `:1863-1865` (Boot exits before the `activate` call at `:2235`); `systemd-boot-builder.py:206/:231-245/:291-298/:380/:388` (entries from `system-<gen>-link`, `configurationLimit=5` from `desktop-leto.nix:272`); boot activates via `initrd-nixos-activation.service` (`initrd.nix:765-790`) → `prepare-root:137` `$systemConfig/activate`; btrfs format string `ID %lu gen %lu top level %lu path %s`; all the postgres/luks/tmpfiles/bees/agenix anchors line-accurate |
| Audit round 9 (convergence, full range; live host verified item for item) | **FAIL**, 1 high + 1 medium + 4 low, all applied. The high one is the honest datapoint: `scripts/data-volume-prepare.sh:93-97` still printed the **pre-round-8** rollback order (`mv original-<date> /data/postgres && systemctl start postgresql.service`), because round 8 fixed the two sites it was looking at (plan, verify.sh) and not the third that encodes the same procedure — the fix was per-finding, not per-fact. All three sites now print the same six-step order. Applied together with round 9's medium: `umount /data` is not executable while `beesd@hdd` is active (its `ExecStart` works on `/data`, unit active and enabled — by design the mount is busy), so every rollback text stops `beesd@hdd` first and says to close Steam/Lutris sessions; the same wall hits a later switch that changes the `/data` mount options (mount unit reload). Non-blocking: the Steam loop reported "has not started Steam yet" for accounts whose 0700 home it cannot read (now SKIP + run-it-as-that-user); `parents.md`/`README.md`/`games/steam.nix` stated `/steamlib` fleet-wide, it exists on **laptop-xps only** (desktop-leto has none, measured); plan §4 item 4 omitted the preparer's `chmod 0755` (`data-volume.nix:120-121`); the older-generation warning now covers `nixos-rebuild --rollback` too (activation unmounts `/data` first, `main.rs:1997-2004`). Method change recorded: a fix is now closed by grepping **every** site that encodes the fact (`grep -rn "original-<date>\|steamlib" --include=*.sh --include=*.md .` is what found the two misses) |
| Audit round 10 (convergence, **blind brief**: goal + constraints + diff range + pins + limits + my claims as claims to refute; design attack, state enumeration, site closure, execute-the-gate mandated) | **FAIL**, 4 medium + 5 low, no high; the design survived it. Applied in `52b9b1d` + `f22c783`: preparer moved out of the host file into `roles/data-volume.nix` (option-driven, unit name derived with `utils.escapeSystemdPath`, so the unit stays `data-mountpoint`); `postgresql_18` ungated in nicky's `home.packages` (sole supplier, the litellm-proxy copy dropped); `roles.bees.enable` added (default true, all five hosts unchanged); the LUKS UUID derived from one `luksUuid`. **Its scrub BLOCKER is REFUTED, and recording that matters:** it claimed `roles/btrfs.nix:53-56` fails the eval when a scrub target is not a mount point, and that `fileSystems."/data".btrfs.scrub.enable` had to be set. Pinned `nixos/modules/tasks/filesystems/btrfs.nix`: :119-123 asserts only "autoScrub needs at least one btrfs filesystem"; :131-143 is the `autoScrub.fileSystems` **default**, derived from btrfs mount points and deduplicated per device; :154-170 generates one timer per scrubbed fs; :197-199 `ExecStart=… scrub start -B <fs>`; no `fileSystems.<m>.btrfs.scrub` option exists, so its prescription was an undefined-option eval error. Measured here: closure has `btrfs-scrub-data.{service,timer}` and `btrfs-scrub--.{service,timer}`, timer enabled, `ExecStart=… scrub start -B /data`. Lesson: an auditor's high-severity finding is a claim to verify, not a fix to apply. |
| Audit round 12 (convergence, blind brief, rotated persona: design attacker + operator + lazy implementer) | **FAIL**, 2 high + 4 medium + 8 low. **Fix round queued (the auditing session ran out of context; this row is the work order).** (1) **high** `/data` btrfs on **laptop-hera and laptop-p16 is never scrubbed**: their generated files pin `services.btrfs.autoScrub.fileSystems = [ "/" ]` at top level (`hosts/laptop-hera/hardware-configuration.nix:111-117`, value at :116; `hosts/laptop-p16/hardware-configuration.nix:96-102`, value at :101), so `autoScrub.fileSystems = [ "/" ]` **[the mechanism as written in this row was wrong: a per-mount `fileSystems."<mp>".btrfs.autoScrub` option does not exist in the pinned 26.05 tree and `nixos-generate-config` emits no autoScrub block - the blocks are hand edits. Refuted and re-measured in round 13, see its row; the fix this row prescribed (mkForce in two host modules) was superseded by a computed rule in `roles/btrfs.nix`.** and the closure has `btrfs-scrub--` only. Fix: `services.btrfs.autoScrub.fileSystems = lib.mkForce [ "/" "/data" ];` in `hosts/laptop-hera/laptop-hera.nix` and `hosts/laptop-p16/laptop-p16.nix`, cite the pins, and correct the `roles/btrfs.nix:15-20` claim ("covers every btrfs mount point" is true of the nixpkgs default, false against these pins). (2) **high** `verify.sh` prints `GATE: all checks passed` while its two decisive subvolume gates SKIP, and the `show` sections (`smartctl` disk health, `btrfs filesystem usage`, bees sizing, cluster trees) never touch `res`. Fix: count SKIPs, fail the gate when a gate did not execute, make disk health and volume space `chk`. (3) medium `roles/data-volume.nix` guard bypass: `escapeSystemdPath` maps `/..`, `/./`, `//` to `-` — the `/` spelling its own comment forbids (unit `-mountpoint` chmods 0755 `/`); normalization also makes `/data/` ≡ `/data` and `/data-x` ≡ `/data/x` collide in `listToAttrs`, silently dropping a preparer. Fix: assert the escaped name is canonical and unique. (4) medium `prepare.sh:63` `run sudo rsync -aHAX /data/postgres/` unguarded (aborts under `set -e` post-change) while its header claims those steps are guarded. (5) medium plan §7 lacks the `roles/data-volume.nix` import follow-up for laptop-hera/server-nike that the module cites at :10-12. (6) low batch: `packages/unsloth-studio/home.nix:8` "every host" stale; nicky-hm "single site" vs `packages/litellm-proxy/home.nix:969` also installing `postgresql_18`; `parents.md:240-241` "three places only" vs the kids' readmes; plan §4 item 4 cites `data-volume.nix:120-121` (commands are `roles/data-volume.nix:86-87`); bees/steam "keeps the volume feasible" vs plan §7 "does not fit"; rollback preconditions only in verify.sh; `chk "weekly scrub"` tests the timer only; `nixos-rebuild test` not covered; a host key named `btrfs` in `roles.bees.instances` collides with the pool key; `defaultText = literalExpression "1024"` duplicates `tuning`; `/data/unsloth` + `/data/containers` gate on nicky's Studio flag while `aeiuno-hm.nix:178-180` invites her to enable it (parent dir is nicky's 0755). |
| Audit round 11 (convergence, blind brief, rotated persona: design attacker + operator + sysadmin-from-six-months) | **FAIL**, 3 high + 6 medium + 7 low, all applied: (1) the gate's subvolume checks FAILed on a *healthy* volume in their documented invocation - `sudo btrfs subvolume list` as nicky is EPERM and the header said "WITHOUT sudo" - now `sudo -v`-based SKIPs; (2) the capacity claim was arithmetically incoherent (4 x 130-150 GiB on a 465.8 GiB disk, "made to work" by offline dedup) - restated as a unique-byte budget; (3) Status now records that the **boot path is unvalidated** (`/run/booted-system` = system-23), so stage 2 is validated by `boot` + reboot. Medium: the bees off switch is `roles.bees.enable = false` (instances are additive, "declare none" is not an off switch); plan §1 still carried the superseded "no game installed twice"; the mount-option "wall" is a **reload/remount** (main.rs:1993-1995), which bees and Steam do not block - the bees stop is for the umount path; `prepare.sh` aborted in the post-change state under `set -e` (stopping an absent unit, rsyncing a missing source) - guarded now; verify.sh's Steam SKIP branch was unreachable for 0700 homes (test `/home/<u>` first); `/data/unsloth` and `/data/containers` gate on **nicky's** Studio flag only. Low: escapeSystemdPath normalizes trailing/duplicate slashes, so the guard is this module's own assertion (absolute, never `/`); preparer ordered after `systemd-remount-fs.service`; three negated checks anchored against absent state (mount unit `What=`, `test -f` on 00-nixos.conf, `/run/systemd/system`, user-manager `is-system-running`); rollback texts add "revert the working tree first" and "remount /data after" (activation stops `data.mount` and unchanged mounts are never remade, main.rs:1985-1996); the udisks step is conditional; the scrub services get `unitConfig.RequiresMountsFor` for their own target (nixpkgs generates none); this row records round 10, whose narrative was missing. |
| Audit round 12 applied (`8c2b0ec`) | The queued work order, applied in full: scrub `mkForce` on laptop-hera/laptop-p16 (superseded below), the verify.sh SKIP/gate rework, the canonical-path assertion, the `prepare.sh:63` rsync guard, plan §7's follow-up, and the low batch. Two defects of my own were caught by the eval gate rather than by a reviewer, and both are recorded because they are the class the next round must expect: `assertions = ...` written at the **top level** of `roles/bees.nix` (a module that has a top-level `config` attribute - the whole module set then fails to evaluate, every host), and an assertion message that had become a Nix **path** instead of a string. The cause is mine, not the formatter's: to put a literal `/` in the text I joined string literals with `/` (`"…never " / "/" / " - this unit…"`), and `string / string` is Nix *path* concatenation - the assertion accepted the path and nothing complained. My round-12 commit message blamed `nixfmt`, and that is **refuted**: the pinned nixfmt 1.5.0 formats both spellings byte-identically and `builtins.typeOf message` is `"string"` for each (measured on `/tmp/opencode/fmt-test.nix` and `fmt-test2.nix`). Messages are single-quoted Nix strings now, which needs no escaping trick at all. |
| Audit round 13 (convergence, blind brief, rotated persona: operator-tonight + sysadmin-in-six-months + auditor-of-the-previous-auditor) | **FAIL**, 1 blocker + 4 high + 6 medium + 4 low; all applied in the round-13 commit. (1) **blocker** - my round-12 gate was inverted: `if ! need_sudo` runs the `then` branch when `need_sudo` exits **non-zero**, i.e. the checks executed exactly in the state where sudo needs a password (real FAILs reported as SKIP-labelled failures) and the counted-SKIP branch ran when the checks *could* run, so **no invocation could print a passing gate**. Rebuilt as `has_sudo` / `root_chk` / `root_show` with a comment naming the shell rule, and executed in three states: no ticket -> `GATE: INCOMPLETE - 5 check(s) skipped`, exit 1; cached ticket -> the one real failure of tonight (`RequiresMountsFor` is in HEAD, not in the live generation), exit 1; ticket + live fix -> `GATE: all checks passed - 5 manual TODO(s)`, exit 0. (2) **high** the verdict was not the exit status (`echo` was the last command, so `sh verify.sh && next` proceeded through a red gate); now `exit "$res"`. A shimmed `sudo` (no passwordless sudo here) is what proved both branches, and it also exposed a quoting bug of mine: `$( … )` inside a double-quoted argument restarts the quoting rules, so an awk program written as `'{ print \$NF }'` reaches awk with a literal backslash ("backslash not last character on line") and a healthy disk failed the gate. (3) **high** the round-12 path guard accepted `"//"` - escapes to `-`, rebuilds to `//` - i.e. it allowed the `-mountpoint` unit that chmods 0755 `/`, while rejecting legal mount points (`/data-x`, `/.hidden`, `/mnt/my-disk`). Replaced with a component test (`lib.tail (splitString "/")`, no empty/"."/".." component) plus a unit-name uniqueness assertion; measured with `lib.evalModules` over 19 spellings: accepted `/data`, `/data/steam`, `/data-x`, `/.hidden`, `/mnt/my-disk`, `/a/b-c/d`, `[ /data /data-x ]`; rejected `/`, `//`, `///`, `/data/`, `//data`, `/data/./x`, `/data//x`, `data`, `""`, `[ /data /data ]`, `[ /data /data/ ]`. (4) **high** the scrub-pin mechanism was false in four sites (see the note added to round 12's row) and one line range was off. (5) **medium** per-host `mkForce` is a hand-maintained list - it scrubs the *mount points* it names, so `/home` and `/nix` (subvolumes of the root filesystem on desktop-leto and server-nike) came out as extra scrub targets, and the day a host gains a volume the list is stale again. Now computed in `roles/btrfs.nix` with `mkForce` from `config.fileSystems`, with nixpkgs' **per-device** dedup (`uniqueDeviceList`, pinned `tasks/filesystems/btrfs.nix:128-146`) and `x-systemd.automount` mounts skipped; `roles.btrfs.autoScrub.extraFileSystems` is the escape hatch. Evaluated: desktop-leto `[ "/" "/data" ]`, laptop-hera `[ "/" "/data" ]`, server-nike `[ "/" "/data" ]`, laptop-p16 `[ "/" ]`, laptop-xps `[ "/" ]`, warnings `[]` on all five. laptop-p16's `/data` stays unscrubbed **by decision** (automount + `Conflicts=sleep.target` + `ExecStop` cancel, pinned `:184-187`, `:201-203`: a weekly scrub there forces a LUKS unlock and a disk spin-up and never finishes) - stated in `hosts/laptop-p16/laptop-p16.nix` and §7. (6) **medium** `/data/unsloth` and `/data/containers` were gated on **nicky's** Studio flag while `users/aeiuno/aeiuno-hm.nix:177-186` invites her to enable it; `environments/family-host.nix` now builds the rules from every user's own `unsloth-studio.{enable,dataDir,podmanStorageRoot}`, /data paths only, owned by that user (evaluated: the four Studio hosts create `/data/unsloth` 0700 nicky and `/data/containers/nicky` 0755 nicky; desktop-leto creates neither). (7) The rest: gate `btrfs scrub status`, derive the health-check disk from the volume's mapper (`lsblk -no PKNAME` is **empty** unprivileged, measured, so it runs as root), SMART verdict by exit status plus `Current_Pending_Sector == 0` (reallocated/spin-retry printed, not gated), Steam TODOs counted and named in the verdict, user-manager checks anchored on `$XDG_RUNTIME_DIR/bus` instead of `is-system-running`, Studio host counts stated as measured (four of five enabled, linger true on all five), `games/steam.nix` dedup claim aligned with §7, the `roles.bees.instances` "btrfs" key collision, the §4 item 4 citation, §5's `nixos-rebuild test` paragraph, the `tmpfiles.nix` citation corrected to the upstream unit's own `After=local-fs.target` (measured from `/etc/systemd/system/systemd-tmpfiles-setup.service`; nixpkgs only lists the unit, `:230-236`, and the `:252-261` block is the switch-time resetup), and "laptop-nike" -> server-nike. Disclosure: the auditor read plan L215-262 through grep previews before finishing its tasks and says it disclosed that itself. |


## 7. Follow-ups

- **`roles/data-volume.nix` on laptop-hera and server-nike** (the fleet half of
  this change, cited by `roles/data-volume.nix:10-12`): both declare `/data` in
  their **generated** files (`hosts/laptop-hera/hardware-configuration.nix:80-85`,
  `hosts/server-nike/hardware-configuration.nix:111`) with no `nofail`, so a fresh
  install where `/data` does not exist yet fails the mount and takes the boot to
  emergency mode. Their `/data` directories exist today, so this is latent. One
  import plus `roles.data-volume.mountPoints = [ "/data" ];` per host; not applied
  here, because it means rebuilding two hosts unasked.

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
  `AGENTS.md` states them as repo-level rules because the plugin's
  `configure-software/skills/configure-software/SKILL.md` §3.6 ("Re-verify + audit")
  carries none of them: the loop to convergence (two consecutive clean rounds),
  fix-the-fact site closure, and the blind auditor brief. They are what made rounds
  7-13 of this change work, and every other repo in this fleet deserves them -
  that is an edit in `~/code/llm-harness-plugins` (its own review + push), not here.

- **Key file or TPM2 token** (`systemd-cryptenroll` + `boot.initrd.systemd.tpm2.enable`)
  would collapse the three boot prompts to one. laptop-p16 already runs the keyfile
  variant for its `/data` (`hosts/laptop-p16/data-volume.nix:22-27`).

- **`/data` is deliberately unscrubbed on laptop-p16.** The computed scrub rule in
  `roles/btrfs.nix` skips `x-systemd.automount` mounts. There the weekly timer would
  pull the mount through `RequiresMountsFor` (a LUKS unlock and a spin-up on a
  laptop), and nixpkgs cancels a scrub on every suspend
  (pinned `tasks/filesystems/btrfs.nix:184-187`, `:201-203`), so the scrub starts
  over every week and never finishes. Watch that spindle with `smartctl`;
  `roles.btrfs.autoScrub.extraFileSystems = [ "/data" ];` opts in if you accept the
  spin-ups. On laptop-hera, laptop-xps, server-nike and desktop-leto the same rule
  gives one scrub target per btrfs filesystem (`/`, `/home`, `/nix` are subvolumes
  of one filesystem on desktop-leto and server-nike: scrubbed once, not three times).

- **udisks2 gives a parallel, user-unmountable mount.** The fleet enables udisks2,
  so any local session that knows the passphrase can `udisksctl unlock` and mount the
  same filesystem at `/run/media/<user>/data`. "Not unmountable by non-admins" is
  therefore a property of the **fstab mount** (`data.mount`), not of the volume: a
  user can unmount their own `/run/media` mount and open the volume themselves.
  Mitigation candidates: `udisks.enable = false` on this host, or polkit rules;
  needs its own change with the desktop's expectations checked first.

- **A dead spindle means emergency mode on a family desktop, and there is no
  family-facing recovery text.** §4 item 5 accepts the consequence (`/data` is
  required, no `nofail`), and an older boot entry boots fine - it just starts the
  PostgreSQL era again with the cluster parked (the restore order is in
  `scripts/data-volume-verify.sh`). What is missing is the page the family would
  act from: which entry to pick, what to expect, when to call nicky. Worth its own
  change, in `users/readmes/`.

- **`litellm-db-password` is decryptable by every host.** `secrets.nix:137` gives the
  key to `user-nicky ++ hosts`, while only server-nike consumes it; the mount gate in
  `services/secrets.nix:100-108` is now strict (`litellm-proxy.enable &&
  services.postgresql.enable`, no `or true` default, which could only fire as a
  silent open-gate against a missing `postgres` group). Narrowing the **recipients**
  is a re-key, not a comment edit: agenix recipients are a build-time set, so it
  needs its own secrets change with `secrets-structure/README.md`'s re-keying model.
- **Dangling unit reference, pre-existing and out of scope here**
  (`services/host-age.nix:256-257` and `services/ssh-user-keys.nix:62`):
  `age-secrets-guard` declares `After`/`Wants = [ "agenix-install-secrets.service" ]`
  and `ssh-user-keys.service` orders `After` the same unit. No evaluated config on
  this fleet has such a unit: agenix 0.15 creates it only under
  `systemd.sysusers.enable` (`age.nix:343`, `:362`, `:389`), false on all five
  hosts, and decrypts through the `agenixInstall` activation snippet in `/activate`
  (`age.nix:162-164`) instead. The `Wants` can never resolve. Worth its own change,
  with the ordering rewritten against agenix's real activation point.
