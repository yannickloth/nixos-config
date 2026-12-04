# The host-facing switch for the fleet PostgreSQL cluster.
#
# Declared in its own module because a NixOS module may not mix a top-level
# `options` attribute with top-level configuration keys: services/postgresql.nix
# is written in this repo's house style (config keys at the top level, like
# services/nix-serve.nix), so the option declaration lives here and is pulled in
# through `imports`.
{ lib, ... }:
{
  options.roles.postgres.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    example = false;
    description = ''
      Run the fleet PostgreSQL 18 cluster on this host. Hosts that host an
      inference/LiteLLM stack want it; a host with nothing consuming a cluster
      gets an unused server and a data directory it never reads, so it can opt
      out. A host that sets this to false also stops creating the cluster's
      directory under /data, which matters where /data is the secondary volume.
    '';
  };
}
