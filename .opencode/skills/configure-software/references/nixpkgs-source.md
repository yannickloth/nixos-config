# Pinned sources and versions

Everything here was verified against this repo's flake (nodes-format
`flake.lock`) on laptop-p16. Run from the repo root.

## The two channels
- `nixpkgs` = nixos-26.05 (stable base for everything).
- `nixpkgs-unstable` = the AI-tooling overlay
  (`overlays/ai-unstable.nix`, consumed via `users/ai-pkgs.nix`) plus the
  uv2nix/pyproject toolchain and the hermes-agent build
  (`flake.nix:33-41,61`).
- `home-manager` = release-26.05.

Check which channel a package comes from before quoting its version — the
overlay swaps specific packages to unstable.

## Revs from the lock
The repo's `flake.lock` and standalone `~/.config/home-manager/flake.lock` are
both v7 **nodes** format (the classic `locks` layout appears only in older
locks). Form-agnostic lookup:

```sh
jq -r 'if .nodes then .nodes.nixpkgs.locked else .locks.nixpkgs.locked end' flake.lock
```

## Store path of a pinned flake input (the resolver)
Re-fetch the locked rev; the result dedupes to the same store path the flake
eval already materialized (no download if the input is in the store):

```sh
SRC=$(nix eval --raw --impure --expr 'let
  lock = builtins.fromJSON (builtins.readFile ./flake.lock);
  l = (if lock ? nodes then lock.nodes else lock.locks).<name>.locked;
in builtins.fetchTarball { url = "https://api.github.com/repos/${l.owner}/${l.repo}/tarball/${l.rev}"; }')
```
- `<name>` = `nixpkgs`, `nixpkgs-unstable`, `"home-manager"`, `namaka`, …
- Returns a plain store path (`fetchTarball` returns a string, no `.outPath`).
- Import form: `(import $SRC { config.allowUnfree = true; })` for anything that
  evaluates packages (the repo sets `allowUnfree` at `flake.nix:49,58`);
  `(import $SRC {})` is fine for `lib.*` only. Both trees are bare — plain
  `import` works, no `callPackage` wrapper needed.
- `HM=` is the same resolver for `"home-manager"` — set it explicitly:
  ```sh
  HM=$(nix eval --raw --impure --expr 'let
    lock = builtins.fromJSON (builtins.readFile ./flake.lock);
    l = (if lock ? nodes then lock.nodes else lock.locks)."home-manager".locked;
  in builtins.fetchTarball { url = "https://api.github.com/repos/${l.owner}/${l.repo}/tarball/${l.rev}"; }')
  ```
  Its `modules/` (the home modules) sits at the tree root — verified:
  `$HM/modules/default.nix`; the NixOS-side module is the `home-manager/`
  directory in the same tree.
- If the input is not in the store yet, this downloads from api.github.com —
  some hosts restrict that DNS; materialize via any repo flake eval on a
  machine with connectivity, or run the resolver there.

Verified examples:
```sh
SRC=$(nix eval --raw --impure --expr 'let lock = builtins.fromJSON (builtins.readFile ./flake.lock); l = lock.nodes.nixpkgs.locked; in builtins.fetchTarball { url = "https://api.github.com/repos/${l.owner}/${l.repo}/tarball/${l.rev}"; }')
nix eval --impure --expr "(import $SRC {}).lib.version"
# → "26.05pre-git"
```

**Never pick a nixpkgs store path by eye.** The store holds several
`-source` nixpkgs revisions (every `nix flake update` adds one); the version
string alone does not distinguish them. (Verified: one stale 26.05 revision
carries litellm 1.82.3 while the pinned one carries 1.86.0.)

## Package version (once `$SRC` is the nixpkgs source)
```sh
nix eval --impure --expr "(import $SRC { config.allowUnfree = true; }).<attr>.version"
# e.g. ...).litellm.version  →  "1.86.0" on the pinned 26.05
```

## Resolved value of an option on a specific host
```sh
nix eval .#nixosConfigurations.<host>.config.<option.path>
```

## Grep option definitions in the pinned sources
```sh
# nixpkgs option definition (type, default, docstring sit in the same block)
rg -n -B2 -A20 "^\s*<optionName> = lib\.mkOption" $SRC/nixos/modules
# the module file, if it is named after the module — modules live in category
# subdirs, so eyeballing one directory under-concludes. Scoped + -type f:
find $SRC/nixos/modules/services -type f -iname '<name>.nix'   # → services/misc/litellm.nix, databases/postgresql.nix
# Many modules are a directory with a default.nix (openssh → services/networking/ssh/sshd.nix),
# so a name-based find misses them: the option-name grep above is the primary recipe.
# home-manager (HM) option definitions
rg -n -B2 -A20 "^\s*<optionName> = lib\.mkOption" $HM/modules   # $HM from the resolver above
```

## Pinned binary `--help`
```sh
B=$(nix build --no-link --print-out-paths \
    --expr "(import $SRC { config.allowUnfree = true; }).<pkg>")
"$B/bin/<name>" --help
```
An eval'd `outPath` is only a path string — the store path is **not
realized**; `nix build --no-link --print-out-paths` realizes it. For a big
interpreted package (litellm) that build is expensive, so pull the closure
from a peer that already has it — the fleet serves its store over nix-serve
on :5000 (`roles/nix.nix:66-71`):
`nix copy --from http://<peer>:5000/ --to file:///tmp/<name> /nix/store/<path>`
(a plain `--to /tmp/<name>` is a *chroot* store target; the `file://` prefix is
the binary-cache/file form), and `nix copy --to http://<peer>:5000/
/nix/store/<path>` publishes the other way. `nix store ls` needs a URL store,
so the "is it realized there?" check is `nix store ls --from http://<peer>:5000/
/nix/store/<path>`, not a bare path.

## namaka snapshots (`tests/snapshots`)
Layout (verified):
```
tests/snapshots/<name>/expr.nix      # the expression to test
tests/snapshots/<name>/format.nix    # serialization: "json" (default) | "pretty" | "string"
tests/snapshots/_snapshots/<name>    # stored value; first line "#<format>"
```
The flake's `snapshots` check (namaka.lib.load) throws on any mismatch or
missing snapshot.

Regenerate after an intentional change:
- CLI (binary ships in nixpkgs — pinned, cached; `nix shell` needs the
  experimental-features flags in pure mode):
  ```sh
  nix shell nixpkgs#namaka --extra-experimental-features 'nix-command flakes' \
      -c namaka check    # wraps `nix flake check`; writes pending snapshots for failures
  nix shell nixpkgs#namaka --extra-experimental-features 'nix-command flakes' \
      -c namaka review   # reviews pending snapshots; accept/reject
  ```
  `check` is the wrapper around `nix flake check` that prepares snapshots for
  failed tests; `review` reads the pending ones (`tests/snapshots/*/_snaptmp`)
  and does not run the check.
- Manual, for a failed `<name>` with format `"string"`:
  ```sh
  cd tests/snapshots/<name>
  { echo "#string"; nix eval --raw --impure --expr "$(cat expr.nix)"; } > ../_snapshots/<name>
  ```
  `--raw` matters: plain `nix eval` quotes the string and the snapshot then
  fails the `snapshots` check (verified byte-identical with `--raw`).
  (`"json"`: `#json` + the `builtins.toJSON` rendering, raw; `"pretty"`:
  `lib.generators.toPretty` rendering, raw.) `cmp` against the stored snapshot
  before replacing it; then re-run `nix flake check`.
