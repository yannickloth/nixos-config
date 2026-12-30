# Nestor — the NixOS guest on the Synology DS718+ (nestor, the family NAS).
#
# Why this host exists: DSM stays the storage owner (SHR, btrfs snapshots,
# Hyper Backup, its own Tailscale); the guest is the fleet's declarative
# services box. First tenant: the LLM monitoring stack (Prometheus + Grafana,
# services/monitoring/) scraping server-nike's engines and LiteLLM proxy, so
# no inference host spends RAM on monitoring. DSM's Virtual Machine Manager
# hosts the guest; install once with nixos-anywhere (see ./README.md), then
# this flake owns the machine.
#
# Deliberately NOT imported here, and why:
# - roles/base.nix + roles/system.nix: the family-host desktop/storage layer
#   (usb-mount/scan, snapshots, ananicy, colord) is dead weight on an infra
#   guest. The few bits that matter are set below explicitly.
# - users/users.nix: pulls the agenix password-hash secrets for the whole
#   family; nestor has one maintenance account (nicky, key-only) and no
#   password secrets.
{ config, lib, ... }:

with lib;

{
  imports = [
    ./hardware-configuration.nix

    # The monitoring tenant (see the module headers for the phase plan;
    # LiteLLM scraping stays off until the proxy's prometheus callback is
    # enabled and verified).
    ../../services/monitoring/prometheus.nix
    ../../services/monitoring/grafana.nix

    # Minimal host plumbing.
    ../../services/openssh.nix
    ../../services/tailscale.nix
    ../../security/sudo.nix
    ../../users/common-groups.nix
    ../../users/nicky/nicky.nix
  ];

  networking.hostName = "nestor";

  services.monitoring.prometheus.enable = true;
  services.monitoring.grafana.enable = true;

  # Same nftables constraint as hosts/server-nike/server-nike.nix:
  # privateNetRules emits nftables-only text, inert with the iptables
  # backend.
  networking.nftables.enable = true;

  # Prometheus (9090) and Grafana (3000) from the LAN + tailnet only.
  # v6 = false: both services bind IPv4 only (prometheus' nixpkgs module
  # composes listenAddress:port into --web.listen-address, so an IPv6
  # literal would produce an invalid flag; grafana matches for symmetry).
  # Tailscale peers reach nestor over its IPv4 CGNAT address, so nothing
  # is lost; an ip6 accept rule would be dead text in the ruleset.
  networking.firewall.extraInputRules = (import ../../lib).privateNetRules {
    tcp = [
      "3000"
      "9090"
    ];
    v6 = false;
  };

  # Sudo: nicky is the only account and has no password (key-only login),
  # so wheel sudo must be passwordless - otherwise there is no root path at
  # all. This is the one deliberate deviation from security/sudo.nix's
  # wheelNeedsPassword = true (mkForce: that file sets a plain value); the
  # box is single-purpose, tailnet/LAN-scoped, and its only secret-bearing
  # surface would be added with agenix anyway.
  security.sudo.wheelNeedsPassword = mkForce false;

  # nicky's login shell (users/nicky/nicky.nix); the family hosts pull zsh
  # in via their desktop roles, this guest declares its own programs.
  programs.zsh.enable = true;

  # Infra guest: never sleep.
  systemd.sleep.settings.Sleep = {
    AllowSuspend = false;
    AllowHibernation = false;
    AllowSuspendThenHibernate = false;
    AllowHybridSleep = false;
  };

  # The bits of roles/base.nix a VM actually wants, set explicitly.
  time.timeZone = "Europe/Luxembourg";
  boot.tmp.cleanOnBoot = true;
  nix.settings.auto-optimise-store = true;
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # UEFI guest under VMM.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # No mutable accounts: nicky is declared here, root login is disabled in
  # services/openssh.nix, and there are no password secrets on this host.
  users.mutableUsers = false;
}
