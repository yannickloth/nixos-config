# desktop-leto: backup host — third disk at /backup, restic fed from the local /sync and the nestor shares

- **Date:** 2026-12-14 (revised same day, three times: first the operator
  confirmed that data on nestor **outside** the Syncthing pool is required
  backup scope, not optional — set C was added and the old "phase 2"
  demoted to deferred decisions; then set C was scoped to **photos and
  music**, the video library staying out — re-rippable via the planned
  digitization station; finally the whole nestor tree was mapped and
  measured over the live rclone mount (§2.1), closing stage 1's
  measurement gate — the disk call is 4 TB).
- **Status:** **designed; awaiting hardware.** The backup HDD is not procured
  yet (operator, 2026-12-14). Nothing below is implemented. The only change
  that ships with this plan is the pointer comment in
  `hosts/desktop-leto/desktop-leto.nix` ("Backup host (planned)").
- **Scope (when applied):** `hosts/desktop-leto/backup-volume.nix` (new),
  `hosts/desktop-leto/desktop-leto.nix` (restic sets + unit overrides), the
  nestor source mounts (reactivate `services/cifs-nestor.nix` or a
  backup-scoped sibling in the host), `secrets/` (LUKS keyfile, restic repo
  password, CIFS credentials — the CIFS agenix mapping slots already exist,
  commented out, at `services/secrets.nix:123-131` and `secrets.nix:157-159`),
  re-keying per `secrets-structure/README.md`.
- **Method:** repo evidence read 2026-12-14 from this working tree. Pinned
  nixpkgs is the flake.lock `nixpkgs` rev `f5c082a40f7571c266e74e80ae2e68aadd8a9fc7`
  (nixos-26.05); citations to `nixos/modules/...` were read from that exact rev.
  Operator statements are marked "operator" with their date. Arithmetic marked
  `qalc` can be reproduced with the given expression.

## 1. Goal

desktop-leto becomes the fleet's backup host: a third SATA disk holds restic
repositories with point-in-time history for three sets — (A) the Syncthing
pool, ~1.2 TiB of family data (operator, 2026-12-14), read from this host's
full local `/sync` replica; (B) this host's own homes and configuration, which
today have no backup at all; (C) the photos and music that live on nestor
outside the pool (operator, 2026-12-14: "we'll need some data that is not in
syncthing but on nestor … most of it is in /sync", scoped same day: "I won't
back up most videos, but well photos and music"), pulled over SMB from the
LAN. The video library deliberately stays out: it is re-rippable via the
planned digitization station, and its size would dominate the disk. The design
must survive the host's duty cycle: the machine is shut down when the family
is not using it (operator, 2026-12-14), so nothing here may assume the box is
reachable at a given hour. And it must never seriously impede the desktop's
primary job — when the kids play, the games must remain playable (operator,
2026-12-14): §4.3 makes that a set of cgroup bounds, not a best effort.

## 2. Reality on the target (as known today)

| Item | Value | Source |
|---|---|---|
| `/sync` on desktop-leto | plain directory on the root filesystem, **not a mount** | `hosts/desktop-leto/hardware-configuration.nix:18-44` (fileSystems are only `/`, `/home`, `/nix`, `/boot`); no `fileSystems."/sync"` anywhere in `hosts/desktop-leto/` (grep, 2026-12-14) |
| Contents of `/sync` | the full Syncthing pool replica — "desktop-leto (2 TB disk) syncs all folders in the pool — exact same access config as the laptops"; ~1.2 TiB | `hosts/desktop-leto/desktop-leto.nix:652-656`; size operator, 2026-12-14 |
| `/sync` permissions | system user `syncthing`, group read on the root, named ACLs per kid folder — root reads all of it without friction | `services/syncthing/default.nix:3-8`; restic `user` default is `root` (pinned `nixos/modules/services/backup/restic.nix:198`) |
| Root filesystem | 1.9 TiB btrfs, 827 GiB free — measured 2026-12-04, before any games landed since; re-measure at install time | `ops/plans/2026-12-04-desktop-leto-data-volume.md:50`; `hosts/desktop-leto/desktop-leto.nix:773` |
| nestor (DS718+) | Syncthing node in the pool with file versioning enabled; holds the family's canonical data; the required non-pool data lives in its SMB shares | pool device at `services/syncthing/pool.nix:70`; versioning + DS718+ operator, 2026-12-14 |
| nestor shares | `multimedia`, `data`, `usbshare1`, `usbshare3`, `usbshare4` carry the content (plus near-empty `music`/`photo`/`video` and system `home`/`docker`/`web`/`downloads`) — mapped and measured 2026-12-14, see §2.1 | §2.1 (measured over the live `nestor:` rclone mount from laptop-p16, `du -sh`); the two mounts the (inactive) cifs-nestor module defines: `services/cifs-nestor.nix:4-23` |
| cifs-nestor wiring today | **inactive**: no host imports `services/cifs-nestor.nix` (grep, 2026-12-14), and its agenix mapping exists only as comments that say "enable this once the mount is wired up" | grep 2026-12-14; `services/secrets.nix:123-131`; `secrets.nix:157-159`; the pattern doc `AGENTS.md:94-96` |
| nestor from leto (rclone) | nicky's rclone mount unit exists but the `nestor` remote is **not deployed** to this host (no `rclone.conf`, no agenix secret; the unit skips via `ConditionPathExists`) — irrelevant to this design since set C uses SMB | `users/nicky/nicky-hm.nix:1093-1128` (the `nestor-mount` unit; `ConditionPathExists` at :1113). The range written on 2026-12-14, 1120-1155 with a "gap at 1133-1140", named the postgresql units at every committed tree — a mis-cite the length-only gate passed until the 2026-12-25 Strata rewrite shortened the file below the range; re-measured 2026-12-26 |
| Free disk slots | 4 of 6 SATA III ports free (boot SSD + the `sda` data HDD use two); no M.2 on this board | `hosts/desktop-leto/desktop-leto.nix:152` |
| PSU headroom | 460 W peak / 400 W continuous, peak draw ≈ 204 W — a ~8 W spindle is noise | `hosts/desktop-leto/desktop-leto.nix:505-509` |
| Backups today | none for this host; the pool has replication (Syncthing) and versioning on nestor only | operator, 2026-12-14 |

### 2.1 nestor tree map — what corresponds to what (measured 2026-12-14)

Measured from laptop-p16 over the live `nestor:` rclone mount (`du -sh`,
FUSE; sizes rounded). This answers the operator's question directly: nestor
has **no single `/sync`-equivalent** — its pool replica is scattered, and
several trees hold data no pool folder covers.

| nestor tree | what it is | size | covered by set A (leto `/sync`)? |
|---|---|---|---|
| `data/sync/<36 pool folders>` | nestor's pool replica under OLD directory names (categories keep their `[FAMILY USE]`/`[STRICTLY CONFIDENTIAL]` prefixes from folder-add time; `Camera Pixel3a` also exists as raw-ID dir `apn3p-rscuc`) | walk pending | **yes** — `data/sync/Photos` and the `10-19` category are content-identical to `~/sync/...` (comm, 2026-12-14) |
| `multimedia/audio/music` | the pool `music` folder — nestor's path for it lives OUTSIDE `data/sync` | ≈358 G | **yes** — content-identical to `~/sync/music` (comm: only `@eaDir` differs) |
| `multimedia/audio/<rest>` | audiobooks 12 G, Halloween sounds 3.0 G, Harraps 2.4 G, Brain.fm 530 M, Histoires_FR 224 M, playlists | ≈18 G | **no** — set C |
| `multimedia/photo` | **stale legacy photo library** — the pre-pool organization (numbered categories, Google Photos, PhoneUploads, "Photo backup Christine/Yannick"), frozen around 2022-07; content does NOT match `~/sync/Photos` | 189 G | **no** — set C (photos) |
| `data/sync/music_ripped` | orphaned music rips — no pool folder covers it | 100 G | **no** — set C (music) |
| `usbshare3/<root files>` | raw camera dumps — `PXL_*.jpg` + `PXL_*.TS.mp4` mixed (the motion-photo case, §4.5), incl. the 2025-05-04 "Agression Izabel" batch | walk pending | **no** — set C |
| `usbshare3/Backup 2023-02` | a frozen 2023-02 set of **Hyper Backup vaults** (photos.hbk, sync.hbk, drive.hbk, …) — Synology-format archives | 648 G | **no** — decision item, §6 |
| `usbshare1/Backup` | `photos.hbk` — a live Hyper Backup vault | 207 G | **no** — decision item, §6 |
| `usbshare1/DA` | kids video library (Disney/Dreamworks/Fox/Series) | 1.1 T | out of scope (videos) |
| `usbshare1/{Movies,Series,Series_FR,Documentaries,Video,Downloads}`, `usbshare4/Movies` | video library | unmeasured (out of scope) | out of scope (videos) |
| `usbshare1/synoreport` | Synology reports | 2.6 G | small — operator call |
| `data/BackupDataToBeRestored` | old Hyper Backup vaults + `data_volume` + `from_500GB_harddisk` | 95 G | **no** — decision item, §6 |
| `data/sync/awzdm-uqeiv` | orphaned pre-split per-person tree (`christine/`, `yannick/`) | 14 G | **no** — decision item, §6 |
| `data/sync/apn3p-rscuc` | **exact duplicate** of the `Camera Pixel3a` pool folder (raw-ID dir left behind) | 1.9 G | yes (duplicate — skip; deletable on nestor) |
| `data/sync/Joplin` | orphaned Joplin notes | 13 M | **no** — set C (tiny) |
| `data/yannick`, `data/christine` | legacy pre-pool per-person trees | walk pending | **no** — set C candidates |
| `data/sync/protonmail_backup`, `data/site`, `home`, `web`, `photo`, `video`, `music` shares | empty or near-empty | ~0 | — |
| `docker` (pihole, duperemove), `downloads` | service configs and misc | 1.6 G / 65 M | small — operator call |

Pending walks at doc time: `usbshare3` total, `data/sync` total,
`data/yannick`, `data/christine`. They refine rows, but cannot change the
disk call (§4.1).

## 3. Claims that decided the design

| Claim | Verdict | Evidence |
|---|---|---|
| Backing up the local `/sync` equals backing up nestor's pool data | **yes, for the live state** — leto holds a full pool replica, so the backup source is a local directory | `hosts/desktop-leto/desktop-leto.nix:652-656` |
| …so the backup also captures nestor's Syncthing versioning (`.stversions`) | **no** — version dirs exist only on the node running versioning (nestor). restic's own snapshot history replaces that protection here; see the retention policy §4.3 and the risk table §4.6 | operator (versioning on nestor), 2026-12-14 |
| A nightly backup can catch up after the box was off | **yes** — the restic module's timer defaults to `{ OnCalendar = "daily"; Persistent = true; }` | pinned `nixos/modules/services/backup/restic.nix:180-184`; `Persistent=` in `systemd.timer(5)` |
| The backup can run while a game runs | **yes, by containment, not timing** — `Nice=19` and (where the I/O scheduler honors it) `IOSchedulingClass=idle` yield CPU and I/O to the game; `CPUQuota` caps compute; `MemoryHigh`/`MemoryMax` bound RAM, this box's documented pressure point, so an ill-timed run dies before the box swaps under the game. Games load from `/data`; the backup reads `/sync` (root disk) and writes `/backup` — separate devices, the backup's I/O never touches the game volume | `systemd.resource-control(5)` (the options §4.3 uses); game libraries on `/data`: `hosts/desktop-leto/desktop-leto.nix:658-659`, `:706-707`; this box's measured swap storms: `hosts/desktop-leto/desktop-leto.nix:730-733` |
| nestor's pool replica lives in one folder | **no — scattered**: `data/sync` holds 36 of the 37 pool folders (under old directory names), and the `music` folder's nestor path is `multimedia/audio/music`. Set A does not care — leto's `/sync` is the full replica — but the mapping matters for what is genuinely nestor-unique | §2.1: `data/sync/Photos` and the `10-19` category content-identical to `~/sync/...` (comm, 2026-12-14); `~/sync/music` ≡ `multimedia/audio/music` (comm: only `@eaDir`); the pool folder list `services/syncthing/pool.nix:100-259` |
| `multimedia/photo` is the pool's photo library | **no — a stale legacy library**: its content does not overlap `~/sync/Photos`'s event-dated tree, and its directories are frozen around 2022-07 (the pre-pool organization) | §2.1; comm 2026-12-14 (zero overlap of event folders); dir mtime 2022-07-12 vs 2025-10-05 local (stat) |
| `data/sync/apn3p-rscuc` needs set C | **no** — an exact duplicate of the `Camera Pixel3a` pool folder (the raw-ID directory it was first added under) | comm 2026-12-14: zero difference vs `data/sync/Camera Pixel3a` |
| Sets A and B need the rclone/nestor path | **no** — their source is a local directory; no user unit, no network, no Tailscale dependency | §2 rows 1-2; the nestor rclone gap (`users/nicky/nicky-hm.nix:1106-1113`, the not-deployed note and `ConditionPathExists`; re-measured 2026-12-26 — the 1133-1140 written earlier named unrelated tail lines, never the unit) |
| A one-time seed over the network would be competitive | **no** — 1.2 TiB at ~150 MB/s (disk-to-disk) ≈ 2 h 27 min (qalc `1.2 TiB / 150 MB/s to hours`); at ~40 MB/s (real-world Wi-Fi) ≈ 9 h 10 min (qalc `1.2 TiB / 40 MB/s to hours`). Set C is the minority of the data (operator, 2026-12-14), so its network cost is bounded | computed 2026-12-14 |
| bees on the backup volume would dedup the restic repo | **no** — restic pack files are encrypted, compressed chunks; bees matches plaintext extents. No bees instance | restic repository format; bees mechanism as used on `/data`, `hosts/desktop-leto/desktop-leto.nix:720-740` |
| A missing backup disk must abort boot (like `/data`) | **no — deliberately different.** `/data` missing is a hardware fault this box must surface; `/backup` missing means *backups* are down, and a family gaming box must still boot for its primary job. `nofail` + `x-systemd.automount` | the `/data` stance: `hosts/desktop-leto/data-volume.nix:91-96`; automount entries supported by `roles/data-volume.nix` (laptop-p16 precedent, `ops/plans/2026-12-04-desktop-leto-data-volume.md:87-99`) |
| A third boot passphrase is needed for the new LUKS volume | **no** — keyfile unlock via agenix, the exact mechanism `data-volume.nix` names | `hosts/desktop-leto/data-volume.nix:64-67` |
| The module can also run the integrity check | **yes** — a non-empty `checkOpts` flips `runCheck` on automatically | pinned `nixos/modules/services/backup/restic.nix:255-272` |
| Set C can ride the same system-level restic shape | **yes, if the source is a system-level mount**: SMB mounts per the existing `services/cifs-nestor.nix` pattern (automount, timeouts, credentials file), ordered via `RequiresMountsFor=` — the mechanism beesd already uses for `/data`. The alternative — nicky's user-level rclone mount — cannot be ordered from a system unit: user units live in the user's systemd manager, a different manager from the system one | `services/cifs-nestor.nix:4-23`; `hosts/desktop-leto/desktop-leto.nix:723-724` (beesd `RequiresMountsFor` precedent); `users/nicky/nicky-hm.nix:1093-1128` (the `nestor-mount` unit, re-measured 2026-12-26) |
| The CIFS credentials secret is new work | **mostly no** — the mapping slots exist, commented out with "enable this once the mount is wired up"; the work is creating the `.age` file and uncommenting | `services/secrets.nix:123-131`; `secrets.nix:157-159`; `AGENTS.md:94-96` |
| A NAS-side push (Hyper Backup → rsyncd on leto) fits this host | **no** — the box is off when unused; pushes fail while the target is down. Pull + `Persistent` matches the duty cycle | operator, 2026-12-14; §3 row 3 |

## 4. Design as it will be built

### 4.1 Disk (procurement spec)

- 3.5" SATA HDD, **CMR, not SMR**: restic writes are random-IO; an SMR drive
  would crawl. The fleet's own precedent is the data HDD, chosen CMR for
  exactly this reason (`hosts/desktop-leto/data-volume.nix:1-2`). NAS-class
  lines are CMR; several desktop lines are SMR — verify the specific model.
- Size: **4 TB — decided on the §2.1 measurements** (stage 1 closed). The
  initial load: set A ≈ 1.2 TiB (`/sync`, which already contains the ≈358 G
  music library via the pool `music` folder), set C in the recommended scope
  ≈ 307 G plus the pending walks (`multimedia/photo` 189 G,
  `multimedia/audio`-unique ≈18 G, `music_ripped` 100 G, camera dumps,
  `data/yannick`/`data/christine`), set B small. That is ≈ 1.5-1.6 TiB before
  any history or growth — a 2 TB disk would start nearly full with no
  retention headroom. If the §6 archive decision adds the Hyper Backup
  vaults (648 G + 207 G + 95 G), the initial load approaches 2.5 TiB and 4 TB
  becomes tight-but-workable; go larger only if those archives are kept AND
  the video library ever joins. The video library (1.1 T in `usbshare1/DA`
  alone, `services/cifs-nestor.nix:4-13` is where it was once mounted) does
  not count toward the sizing at all (§1, §4.5).
- Check at install: a free 3.5" bay and a SATA power connector from the
  RS460-PSAP-I3.

### 4.2 Volume and mount — `hosts/desktop-leto/backup-volume.nix`

- LUKS2, addressed by header UUID (filled in at install), unlocked with an
  agenix-decrypted **keyfile** — no third boot prompt
  (`hosts/desktop-leto/data-volume.nix:64-67`).
- btrfs, `subvolid=5`, `noatime compress=zstd`, mounted at **`/backup`**, with
  `nofail x-systemd.automount x-systemd.device-timeout=10s` — the family box
  must boot without this disk (§3 row 8). Mount-point preparer: reuse
  `roles/data-volume.nix` (`roles.data-volume.mountPoints` gains `/backup`),
  which supports automount entries (round 23, laptop-p16 precedent).
- No bees instance (§3 row 6). No TRIM/discard — spindle, and the LUKS default
  is already false (`hosts/desktop-leto/data-volume.nix:69-71`).

### 4.3 Backup set A — the pool: `services.restic.backups.sync`

```nix
services.restic.backups.sync = {
  paths = [ "/sync" ];
  repository = "/backup/restic/sync";
  passwordFile = <agenix: restic repo password>;
  exclude = [ "*.syncthing.*" ".stfolder" ]; # in-flight transfers + markers
  initialize = true;                          # default (restic.nix:230); stated
  pruneOpts = [ "--keep-daily 14" "--keep-weekly 8" "--keep-monthly 12" "--keep-yearly 3" ];
  checkOpts = [ "--with-cache" ];             # runCheck flips on (restic.nix:255-262)
  timerConfig = { OnCalendar = "daily"; Persistent = true; RandomizedDelaySec = "30m"; };
};
```

- Module-generated unit names: `restic-backups-<name>.service` / `.timer`
  (pinned `restic.nix:422`, `:505`). `paths`, `exclude`, `pruneOpts`,
  `passwordFile`, `repository` are the pinned module's own options
  (`restic.nix:133`, `:165`, `:238`, `:22`, `:116`).
- `Persistent = true` is the property this whole design leans on: a missed
  nightly runs at the next power-on. Keep the explicit block even though it
  matches the module default (`restic.nix:180-184`), so a future default change
  cannot silently drop the catch-up behavior.
- **Containment — the game always wins** (operator requirement, 2026-12-14:
  "when kids play games, the games must remain playable"). Host-level
  override, applied identically to every generated backup service
  (`…-sync`, `…-leto-local`, `…-nestor-shares`):

  ```nix
  systemd.services."restic-backups-sync".serviceConfig = {
    Nice = 19;                  # the kernel hands CPU to the game first
    IOSchedulingClass = "idle"; # honored by BFQ; the device-separation point
                                # below is the real guard, this is belt to it
    CPUQuota = "100%";          # at most one of 4C/8T
    MemoryHigh = "1G";          # throttle before the box starts swapping
    MemoryMax = "2G";           # hard bound: kill the backup, never the game
  };
  ```

- Why containment and not a schedule: the box is only on while someone is
  using it, so there is no idle window to wait for — a boot delay would move
  the collision *into* the gaming session, not avoid it. Containment makes
  the catch-up-at-power-on safe by construction (§3 row 4).
- Device separation does most of the disk work: games load from `/data`
  (`hosts/desktop-leto/desktop-leto.nix:658-659`, `:706-707`); the backup
  reads `/sync` on the root disk and writes `/backup` on its own disk — its
  I/O never touches the game volume. At install, check
  `lsblk -d -o NAME,ROTA,SIZE` for the root disk: if it is a spindle, run
  the initial seed deliberately while the box is otherwise free.
- If `MemoryMax` ever kills a run: the failure is loud in the journal, and
  the next elapse resumes as an incremental — uploaded chunks persist in the
  repo, so a killed run wastes time, never data.
- The bounds are a starting policy, not a measurement: restic keeps its
  index in the on-disk cache (`RESTIC_CACHE_DIR`, the cache bullet below), so
  a few hundred MB is the expected run footprint; after the first week read
  the peak in `systemctl status restic-backups-sync` (Memory:) and adjust.
- Cache: `RESTIC_CACHE_DIR=/var/cache/restic-backups-sync` on the SSD
  (pinned `restic.nix:426`, `:466-467`), not on the backup disk.
- Retention is also the ransomware story: deletions propagate through
  Syncthing into this replica, but snapshots taken before the damage survive
  per policy. That is the honest cost of backing up the replica instead of
  the NAS — see §4.6 and the offsite phase in §7.

### 4.4 Backup set B — the host itself: `services.restic.backups.leto-local`

- `paths`: `/home` (minus caches and the game trees, which are
  re-downloadable), the NixOS config repo at its real path (verify at
  implementation that the path is not a symlink — restic does not follow a
  symlinked backup root), and `/data/shared`
  (`hosts/desktop-leto/desktop-leto.nix:707-711` — small, root-owned shared
  game data such as the quake3 paks).
- Own repo at `/backup/restic/leto` (one repo per source set: a corrupted
  repo cannot take the other sets down with it), same cadence shape as set A.
- This closes "no proper backups on this host" for everything except the
  games themselves.

### 4.5 Backup set C — the nestor shares outside the pool

- **Source mounts**: the `services/cifs-nestor.nix` shape — automount,
  `noauto`, `idle-timeout=60`, `device-timeout=5s`, `mount-timeout=5s`,
  `credentials=/etc/nixos/cifs/nestor.secrets`
  (`services/cifs-nestor.nix:4-23`), one mount per share from the operator's
  enumerated list. Two variants, decided at implementation: reactivate the
  existing module as-is (rw, `uid=1000`) if leto should also consume the
  shares interactively, or a backup-scoped sibling with `ro` and no `uid` if
  the mounts exist only for the backup. The `ro` variant makes the source
  read-only by construction — a guard against anything the backup host does
  by accident.
- **Secret**: create `secrets/cifs/nestor.secrets.age`, uncomment the mapping
  at `services/secrets.nix:123-131` and the recipients line at
  `secrets.nix:157-159` — both comments already say "enable this once the
  mount is wired up", which is exactly this stage.
- **restic set** (`services.restic.backups.nestor-shares`): `paths` = the
  SMB mount points, own repo `/backup/restic/nestor`, same cadence and
  retention shape as set A.
- **Scope: photos and music, not the video library** (operator, 2026-12-14:
  "I won't back up most videos, but well photos and music"). Scope by
  share/directory, never by file extension: camera folders mix `.mp4` home
  videos with `.jpg` photos, and an extension-based exclude would silently
  drop home videos — the one video class that is not re-rippable — along
  with the movie library it was meant to skip. A mixed camera folder is
  included whole; the movie/series tree is simply absent from `paths`.
  Concrete `paths` from the §2.1 map (over per-share SMB mounts at
  `/nestor/…`): `multimedia/photo` (189 G); `multimedia/audio` **with the
  pool-covered `music/` subdir excluded** via a restic exclude pattern (it is
  set A's content — double-backing it would waste ≈358 G of repo); the
  `usbshare3` root camera dumps (the `Backup 2023-02` vaults are a §6
  decision); `data/sync/music_ripped` (100 G); `data/sync/Joplin`;
  `data/yannick` and `data/christine` (pending walks). Deliberately absent:
  `usbshare1/DA` and every Movies/Series tree, and `data/sync/apn3p-rscuc`
  (duplicate, §3).
- **Ordering**: host-level override on the generated service,
  `systemd.services."restic-backups-nestor-shares".unitConfig.RequiresMountsFor =
  [ "/nestor/multimedia" … ]` — the same mechanism beesd uses for `/data`
  (`hosts/desktop-leto/desktop-leto.nix:723-724`); it resolves the mount
  (automount included) covering each path and orders the service after it.
- **Containment**: the §4.3 override shape applies to
  `restic-backups-nestor-shares` identically — the local footprint is the
  same restic process shape; the reads are network I/O.
- **Failure behavior**: nestor unreachable at run time → the automount
  request fails → the run fails → visible in `journalctl -u
  restic-backups-nestor-shares`. Deliberately loud, not silent: a silently
  skipped backup set hides missing data. In practice both boxes sit on the
  same LAN, so an on leto implies a reachable nestor.

### 4.6 What this design does and does not protect

| Risk | Covered |
|---|---|
| nestor disk loss | yes — leto's pool replica plus restic history (set A); the non-pool shares via set C |
| leto root-disk loss | yes — nestor still holds the live pool; set B restores this host |
| leto loses both disks | pool data survives on nestor; sets A/B/C died with the machine — accepted |
| slow-rolling damage propagating through Syncthing into every pool copy | snapshots pre-dating the damage (retention §4.3); an **offsite copy is phase 3** (§7) — today both live copies and the backup share the house |
| damage confined to nestor-only data | yes — set C, once the share list is enumerated (§5 stage 1) |

## 5. Staged application and gates

1. **Enumerate and measure — DONE 2026-12-14** (measured over the live
   `nestor:` rclone mount from laptop-p16; the map and sizes are §2.1).
   Results: the pool replica is scattered (`data/sync` +
   `multimedia/audio/music`), the nestor-unique photos+music subtotal is
   ≈307 G plus the pending walks (`usbshare3` total, `data/yannick`,
   `data/christine`), and the video library is 1.1 T+ in `usbshare1/DA`
   alone (out of scope). **Gate closed: 4 TB** (§4.1). Still open from this
   stage: the §6 archive decisions, the home-video check inside the camera
   dumps (they are included whole per §4.5), and re-measuring desktop-leto's
   root free space at install time.
2. **Procure** (§4.1, now sized on real numbers). Gate: `lsblk` shows the
   disk; `smartctl -a` clean; a free bay and SATA power confirmed.
3. **Secrets**: three agenix secrets — LUKS keyfile, restic repo password
   (one shared by the three repos or one each, implementation choice), CIFS
   credentials (uncomment `services/secrets.nix:123-131`, `secrets.nix:157-159`),
   re-key per `secrets-structure/README.md`. Gate: the build succeeds with the
   new recipients (the host-age audit in `services/host-age.nix` fails the
   build on a stale recipient set).
4. **Config**: write `backup-volume.nix`, the three restic sets, the unit
   overrides, the SMB mounts; run the repo's checks: `nix fmt -- --check
   <files>`, `statix check <files>`, `deadnix .`, `nix flake check --no-build`,
   and the citation pins for this doc: `PIN_NIXPKGS=<nixpkgs source>
   PIN_STC=<switch-to-configuration-ng source> PIN_AGENIX=<agenix source>
   sh scripts/citation-check.sh`.
5. **Apply sets A and B**: install the disk, fill in the LUKS UUID,
   `sudo nixos-rebuild test --flake ./`. Gates: `cryptsetup status`,
   `findmnt /backup`; `ls /backup/restic` triggers the automount;
   `systemctl start restic-backups-sync` → clean `journalctl -u
   restic-backups-sync`, then `restic snapshots` (with the repo password
   file) lists the first snapshot; `du -sh /backup/restic`.
6. **Apply set C**: enable the SMB mounts and the set; gates: `ls
   /nestor/multimedia` triggers the automount and lists share content;
   `systemctl start restic-backups-nestor-shares` → clean journal, snapshot
   listed; unplug-or-block nestor once (Tailscale off / firewall) → the run
   fails loudly in the journal, not silently.
7. **Boot path, disk present**: leave the box off past the timer's next
   elapse, power on. Gates: the timers fired the catch-up runs
   (`journalctl -u 'restic-backups-*'`); and with a game running during the
   catch-up, the game stays playable — the measured form: MangoHud (opt-in
   per game with the `mangohud %command%` launch option,
   `hosts/desktop-leto/desktop-leto.nix:387-388`) shows no frame-time
   collapse while `systemd-cgtop` pins the restic cgroup within its
   `CPUQuota` and memory bounds (§4.3).
8. **Boot path, disk absent**: power off, unplug the disk's SATA power, boot.
   Gate: the machine reaches SDDM with no failed mount; then restore the disk.
   This is the one deliberate divergence from the `/data` philosophy
   (`hosts/desktop-leto/data-volume.nix:91-96`): backup is the volume class
   where available-but-not-boot-critical is the right stance (§3 row 8).
9. **Restore test** (the validate-before-done gate): `restic -r
   <each repo> --password-file … restore latest --target /tmp/restore-test`;
   compare `sha256sum` of a few files against the live tree — one file from
   `/sync`, one from the host set, one NAS-only file from set C; also restore
   one *older* snapshot, not just `latest`.
10. **After a month**: look at repo growth (`restic stats --mode raw-data`,
    `du -sh /backup`); revisit the retention list and the §4.3 containment
    bounds (against the service's measured Memory: peak) — both are
    starting policies, not measurements.

## 6. Decisions recorded and choices left open

- **The set C share list: settled by the §2.1 map** — the concrete paths are
  in §4.5. Only the pending size walks remain (`usbshare3` root dumps,
  `data/yannick`, `data/christine`), and they cannot change the 4 TB call.
- **The Hyper Backup vaults (≈950 G total)**: `usbshare3/Backup 2023-02`
  (648 G, frozen 2023-02), `usbshare1/Backup` (207 G, live `photos.hbk`),
  `data/BackupDataToBeRestored` (95 G). They are the NAS's own backup tier
  in Synology's proprietary format, holding historical versions nothing
  else has — and they are the swing factor in §4.1's sizing. Recommendation:
  leave them out of set C initially (they are already second copies; restic's
  retention supersedes them going forward) and revisit when the NAS or its
  USB disks are ever replaced — `usbshare1`/`usbshare3`/`usbshare4` are USB
  disks, single points of failure for whatever lives only on them.
- **`data/sync/awzdm-uqeiv` (14 G)**: an orphaned pre-split per-person tree
  (`christine/`, `yannick/`) — keep it in set C (it is family data, small)
  or fold it into the archive decision; operator call.
- **`.stversions` on nestor**: Syncthing's own version dirs — only on the NAS.
  restic's snapshot history already provides point-in-time recovery (§3 row 2);
  adding them to set C would double-cover the same protection at repo cost.
- **Videos: decided 2026-12-14** — the video library stays out of set C
  (operator: "I won't back up most videos, but well photos and music"); the
  plan treats it as re-rippable via the planned digitization station. The
  residual question stage 1 answers: whether any video outside that library
  is not re-rippable (home videos, discs gone) and therefore joins set C
  (§4.5 — include such folders whole, never by extension).

## 7. Out of scope / future phases

- **Phase 3 — offsite**: restic to a cloud bucket via rclone, or a rotated
  second disk kept elsewhere; completes 3-2-1 and covers the
  correlated-damage row of §4.6.
- **Whisper duty cycle**: a transcription service on this host (separate
  effort) may keep the box on most of the time; that improves backup cadence
  (fewer catch-up runs) and costs power: 30-50 W continuous is
  262.8-438 kWh/yr (qalc `0.03 kW × 8760 h to kWh`, `0.05 kW × 8760 h to kWh`).
- **Digitization station** (separate effort) makes the nestor Jellyfin library
  re-rippable from the physical discs — the input to the §6 library decision.
