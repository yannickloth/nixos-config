# SolidCraft: open-source parametric 3D CAD (packages/solidcraft, packaged
# from the released AppImage). System-wide so every user on the host gets it;
# this module is imported by environments/family-host.nix.
{ lib, pkgs, ... }:

with lib;
{
  environment.systemPackages = [
    (pkgs.callPackage ../packages/solidcraft { })
  ];
}
