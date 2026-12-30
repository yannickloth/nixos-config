# VM hardware profile for the nestor guest (Synology VMM, virtio).
#
# PLACEHOLDER: regenerate on the installed guest before the first
# `nixos-rebuild switch` from this flake:
#
#   nixos-generate-config --show-hardware-config > hosts/nestor/hardware-configuration.nix
#
# The filesystem stanza below assumes the nixos-anywhere install layout
# (a single ext4 root labelled "nixos"; see ./README.md). If the install
# used a different layout, the regenerated file is authoritative.
{
  config,
  lib,
  modulesPath,
  ...
}:

{
  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ohci_pci"
    "ehci_pci"
    "virtio_pci"
    "virtio_scsi"
    "virtio_blk"
    "sr_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [
    "kvm-intel"
    "virtio_net"
  ];
  boot.extraModulePackages = [ ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/ESP";
    fsType = "vfat";
  };

  swapDevices = [ ];

  nixpkgs.hostPlatform = "x86_64-linux";
}
