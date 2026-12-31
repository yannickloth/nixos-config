# Home-manager side of the SolidCraft package (see ./default.nix).
#
# The released AppImage's AppRun self-integrates on launch: when $APPIMAGE is
# set (a raw AppImage run, outside the Nix wrapper) it writes per-user copies of
# io.tangencylabs.solidcraft.desktop, its hidden workshop-links handler, the
# hicolor icons and a ~/.local/bin/solidcraft-cli shim into $XDG_DATA_HOME.
# Those per-user entries carry Exec=/path/to/the.AppImage and shadow the
# system-wide entries from the Nix package (XDG gives ~/.local/share priority).
# When that AppImage is later removed (e.g. one started from /tmp), the KDE
# menu entry points at a missing file and SolidCraft no longer starts, while
# the system-wide entry is still intact underneath.
#
# The Nix wrapper already sets SOLIDCRAFT_NO_DESKTOP_INTEGRATION=1, but that
# only covers the Nix-installed binary. The AppRun checks one more permanent
# opt-out for every launch mode: an empty file
# $XDG_DATA_HOME/solidcraft/no-desktop-integration (AppRun `integrate()`).
# This module ships that file and removes AppRun-generated leftovers from
# earlier raw AppImage runs.
{ lib, ... }:
{
  xdg.dataFile."solidcraft/no-desktop-integration".text = "";

  # Only entries the AppRun itself wrote are removed (its X-SolidCraft-Generated
  # marker, and its marker comment in the CLI shim). A user-written entry and
  # any other file of that name are left alone.
  home.activation.solidcraftDesktopIntegration = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    apps="''${XDG_DATA_HOME:-$HOME/.local/share}/applications"
    for entry in "$apps/io.tangencylabs.solidcraft.desktop" "$apps/io.tangencylabs.solidcraft.workshop-links.desktop"; do
      if [ -f "$entry" ] && grep -qF 'X-SolidCraft-Generated=true' "$entry" 2>/dev/null; then
        $DRY_RUN_CMD rm -f "$entry"
      fi
    done
    shim="''${XDG_BIN_HOME:-$HOME/.local/bin}/solidcraft-cli"
    if [ -f "$shim" ] && [ ! -L "$shim" ] && grep -qF '# solidcraft-cli wrapper written by the SolidCraft AppImage' "$shim" 2>/dev/null; then
      $DRY_RUN_CMD rm -f "$shim"
    fi
    if command -v update-desktop-database >/dev/null 2>&1; then
      $DRY_RUN_CMD update-desktop-database "$apps" >/dev/null 2>&1 || true
    fi
  '';
}
