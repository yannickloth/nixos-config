# Secret provisioning via agenix (age-encrypted secrets, committed to git).
#
# `secrets/` (repo root) holds the encrypted `.age` files; `secrets.nix` lists
# the recipient SSH keys. agenix decrypts each secret on the target host using
# that host's SSH host key (`age.identityPaths`), then mounts it at the path the
# consuming service reads. No plaintext is ever committed or copied at build
# time — decryption happens at activation on the machine itself.
#
# See secrets-structure/README.md for the full workflow (rekey, backup, new
# host bring-up).

{ config, lib, ... }:

with lib;

{
  config = {
    # Runtime directory for secrets shared by services (same group model as the
    # old provisioning script, kept so existing consumers continue to work
    # unchanged).
    users.groups.secrets = {
      # Every account whose home-manager activation materializes provider
      # keys from /etc/secrets/opencode-keys.env must be a member: the
      # activations (users/opencode.nix setupOpenCodeKeys, and the per-user
      # writeHermesEnv in users/{nicky,aeiuno,kid}-hm.nix) run AS THE USER
      # (home-manager-<user> service, User=<user>), and the secret is
      # root:secrets 0660. The kids use the same LLM stack as the adults
      # (users/ai-pkgs.nix, users/kid-hm.nix), so they need the group too.
      members = [
        "nicky"
        "aeiuno"
        "sven"
        "aaron"
      ];
    };

    systemd.tmpfiles.rules = [
      # 3770 + group rw so nicky/aeiuno can still edit secrets in place, but
      # the sticky bit stops them from unlinking/replacing root-owned files
      # (which would defeat the per-secret owner/mode settings).
      "d /etc/secrets 3770 root secrets -"
    ]
    # The Syncthing secret is 0640 root:syncthing, but this directory is
    # group-traversable only for `secrets`. Give the syncthing user the
    # traverse bit so the daemon can open its own password file.
    ++ lib.optionals config.services.syncthing.enable [
      "A /etc/secrets - - - - u:syncthing:--x"
    ];

    # Versioned instructions for the secrets dir (linked into /etc/secrets).
    environment.etc."secrets/README.md".source = ./secrets-README.md;

    # agenix secrets. Each decrypts on this host (using its SSH host key) to the
    # conventional runtime path the consuming service reads.
    age.secrets = {
      # Syncthing web-UI password. Only mounted when syncthing is enabled.
      syncthing-gui-password = mkIf config.services.syncthing.enable {
        file = ../secrets/syncthing-gui-password.age;
        path = "/etc/secrets/syncthing-gui-password";
        mode = "0640";
        owner = "root";
        group = "syncthing";
      };

      # Shared LLM provider keys for opencode (OPENAI_API_KEYS JSON). The
      # home-manager activation in users/opencode.nix materializes the
      # per-provider key files from it (see /etc/secrets/README.md).
      opencode-keys-env = {
        file = ../secrets/opencode-keys.env.age;
        path = "/etc/secrets/opencode-keys.env";
        mode = "0660";
        owner = "root";
        group = "secrets";
      };

      # PostgreSQL nicky role password.
      # Mounted for root:postgres so the systemd oneshot (system) can read it.
      # Decrypted from the same .age file that home-manager reads — the file is
      # encrypted to both host SSH keys and the user SSH key.
      #
      # Gated on the service, not declared everywhere: the group `postgres` is
      # created by the postgresql module only while it is enabled (pinned
      # services/databases/postgresql.nix:607 `config = mkIf cfg.enable`, :717,
      # :726), and agenix's activation runs `chown root:<group>` on the decrypted
      # file. On a host with no cluster (desktop-leto, roles.postgres.enable =
      # false) the group does not exist, that chown fails, and the activation
      # aborts with exit 1 — the units are never reloaded, so the switch half
      # applies. The system-side consumers are the password units in
      # services/postgresql.nix, themselves gated on the same flag, and nicky's
      # home-manager agenix + .pgpass wiring reads the .age file with the user
      # key, which this does not touch.
      pg-nicky-password = mkIf (config.services.postgresql.enable or false) {
        file = ../secrets/pg-nicky-password.age;
        path = "/run/agenix/pg-nicky-password";
        mode = "0640";
        owner = "root";
        group = "postgres";
      };

      # LiteLLM proxy database role password. server-nike and laptop-p16 run the
      # proxy (hosts/laptop-p16/laptop-p16.nix:233 sets
      # `services.litellm-proxy.enable = true;`, import at :60; both hosts' evals
      # mount the secret); the conditional keeps the other hosts from mounting an
      # unused secret. Both
      # conditions are required: this secret is root:postgres too, and its
      # consumer is the proxy talking to the system cluster, so a host with the
      # proxy on and the cluster off would hit the same missing-group chown.
      # No `or true` on the postgres test: nixpkgs declares
      # services.postgresql.enable (services/databases/postgresql.nix, imported by
      # every host), so an `or` default here could only ever fire as a silent
      # open-gate - exactly the secret mounted on a host with no cluster, and a
      # chown against a group that does not exist.
      litellm-db-password =
        mkIf (config.services.litellm-proxy.enable or false && config.services.postgresql.enable)
          {
            file = ../secrets/litellm-db-password.age;
            path = "/run/agenix/litellm-db-password";
            mode = "0640";
            owner = "root";
            group = "postgres";
          };

      # CIFS client credentials for the nestor mount. NOTE: services/cifs-nestor.nix
      # is not currently imported by any host; enable this once the mount is wired up.
      # cifs-nestor = {
      #   file = ../secrets/cifs/nestor.secrets.age;
      #   path = "/etc/nixos/cifs/nestor.secrets";
      #   mode = "0600";
      #   owner = "root";
      #   group = "root";
      # };
    };
  };
}
