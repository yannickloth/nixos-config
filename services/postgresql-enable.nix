# The host-facing switch for the fleet PostgreSQL cluster.
#
# Declared in its own module, imported by services/postgresql.nix. That module
# writes its configuration the way this repo's service modules do - bare option
# paths at the top level, `services.postgresql = { ... }` - and a module body
# cannot put a bare option path next to a top-level `options` key: doing so fails
# with "has an unsupported attribute `services'. This is caused by introducing a
# top-level `config' or `options' attribute". Measured on the pinned lib: a body
# with `options.q` + `config.q` evaluates, the same body with `options.q` + a bare
# `q` does not. (roles/bees.nix declares its option in the same file as its
# configuration precisely because its configuration keys carry the `config.`
# prefix.) Splitting the option out keeps postgresql.nix in the house style.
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
