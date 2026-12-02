# Pinned sources and versions

Everything here was verified against this repo's flake (nodes-format
`flake.lock`) on laptop-p16. Run from the repo root.

## The two channels
- `nixpkgs` = nixos-26.05 (stable base for everything).
- `nixpkgs-unstable` = only for the AI-tooling overlay
  (`overlays/ai-unstable.nix`, consumed via `users/ai-pkgs.nix`).
- `home-manager` = release-26.05.

Check which channel a package comes from before quoting its version — the
overlay swaps specific packages to unstable.

## Revs from the lock
This repo's `flake.lock` is in the **nodes** format; standalone
`~/.config/home-manager/flake.lock` is classic (`locks`). Generic form:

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
- nixpkgs tree is bare (`import $SRC` works directly); home-manager's is too
  (its `modules/` is at the root).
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
# the module file itself, if it exists
ls $SRC/nixos/modules/services/<name>.nix        # absence = no module (litellm: none)
# home-manager (HM) option definitions
rg -n -B2 -A20 "^\s*<optionName> = lib\.mkOption" $HM/modules
```

## Pinned binary `--help`
```sh
B=$(nix eval --raw --impure --expr "(import $SRC { config.allowUnfree = true; }).<pkg>.outPath")
"$B/bin/<name>" --help
```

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
- CLI (builds the Rust binary on first use — slow once, then cached):
  ```sh
  nix shell github:nix-community/namaka/v0.2.1 -c namaka check    # write pending snapshots
  nix shell github:nix-community/namaka/v0.2.1 -c namaka review   # accept/reject
  ```
  (The nixpkgs `namaka` package is library-only — no binary.)
- Manual, for a failed `<name>` with format `"string"`:
  ```sh
  cd tests/snapshots/<name>
  { echo "#string"; nix eval --impure --expr "$(cat expr.nix)"; } > ../_snapshots/<name>
  ```
  (`"json"`: file content is `#json` + `builtins.toJSON` of the value;
  `"pretty"`: `lib.generators.toPretty`.) Then re-run `nix flake check`.
