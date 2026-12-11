{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  # Daily schedule for sven and aaron: allowed 06:00-22:00 (school hours are
  # unrestricted because they are at school anyway). Seconds since midnight.
  dailyStart = 6 * 60 * 60;
  dailyEnd = 22 * 60 * 60;

  # Lock time as HH:MM, derived from the daily schedule above.
  lockAt =
    let
      h = dailyEnd / 3600;
      m = (dailyEnd - h * 3600) / 60;
      mm = if m == 0 then "00" else toString m;
    in
    "${toString h}:${mm}";

  # Kid-safe flatpak app IDs sven and aaron may run. Malcontent only enforces app
  # filtering for flatpak apps. Native kid games are gated by per-binary
  # AppArmor profiles (security/apparmor.nix: `kid-<pkg>-<bin>`), and the rest
  # of the native tooling is scoped by per-user home-manager package lists.
  # Keep in sync with apps.flatpak.apps (roles/base.nix). The KDE mini-games
  # are flatpak for kids, native home-manager for adults; GNOME Sudoku,
  # Quadrapassel and Mines were removed because they duplicate the KDE games
  # (ksudoku, kblocks, kmines).
  allowlistApps = [
    "org.gnome.Maps"
    "org.gnome.Cheese"
    "org.gnome.clocks"
    "org.gnome.Logs"
    "org.gnome.Geary"
    "org.videolan.VLC"
    "org.atheme.audacious"
    "org.kde.okular"
    "org.kde.filelight"
    "org.kde.gwenview"
    "org.kde.kalk"
    "org.kde.granatier"
    "org.kde.katomic"
    "org.kde.kblocks"
    "org.kde.kbreakout"
    "org.kde.kdiamond"
    "org.kde.kmahjongg"
    "org.kde.kmines"
    "org.kde.kpat"
    "org.kde.kshisen"
    "org.kde.ksudoku"
    "org.gimp.GIMP"
    "org.kde.krita"
    "org.kde.kwordquiz"
    "org.kde.khangman"
    "org.kde.kanagram"
    "org.kde.kturtle"
    "org.kde.kgeography"
    "org.kde.kalgebra"
    "org.kde.kig"
    "org.kde.kstars"
    "com.calibre_ebook.calibre"
    "org.libreoffice.LibreOffice"
    "org.mozilla.firefox"
    "org.gnome.Chess"
    "org.gnome.Nibbles"
    "md.obsidian.Obsidian"
    "org.stellarium.Stellarium"
    "edu.mit.Scratch"
    "io.gdevelop.ide"
    "org.geogebra.GeoGebra"
  ];

  # OARS content-ratings filter: allow up to 'moderate' for most sections
  # (teen-appropriate), keep sexual content, narcotics and gambling at 'none'
  # and alcohol/tobacco at 'mild'.
  oarsFilter = {
    "violence-realistic" = "moderate";
    "violence-bloodshed" = "moderate";
    "violence-sexual" = "none";
    "violence-cartoon" = "intense";
    "violence-fantasy" = "moderate";
    "drugs-alcohol" = "mild";
    "drugs-narcotics" = "none";
    "drugs-tobacco" = "mild";
    "sex-nudity" = "mild";
    "sex-themes" = "mild";
    "language-profanity" = "moderate";
    "language-humor" = "intense";
    "language-discrimination" = "mild";
    "social-chat" = "moderate";
    "social-audio" = "moderate";
    "social-info" = "moderate";
    "social-contacts" = "moderate";
    "money-purchasing" = "moderate";
    "money-gambling" = "none";
  };

  # GVariant text-format values (g_variant_print output) as stored by
  # accountsservice in the per-user keyfile.
  sessionLimitsSection = ''
    [com.endlessm.ParentalControls.SessionLimits]
    LimitType=1
    DailySchedule=(${toString dailyStart}, ${toString dailyEnd})
  '';

  # AllowUserInstallation must stay true while apps/flatpak.nix installs with
  # `flatpak install --user`. With it false, every install by sven/aaron is
  # refused at commit time - "Installing app/… is not allowed by the policy set
  # by your administrator" - even for allowlisted ids: the pull succeeds, the
  # install is denied (measured 2026-12-11, all 17 refs, 3-6 attempts each).
  # It does not widen what a kid can RUN: AppFilter above still decides that and
  # OarsFilter still applies. AllowSystemInstallation stays false.
  appFilterSection = ''
    [com.endlessm.ParentalControls.AppFilter]
    AppFilter=(true, [${concatMapStringsSep ", " (app: "'${app}'") allowlistApps}])
    OarsFilter=('oars-1.1', {${
      concatStringsSep ", " (mapAttrsToList (section: value: "'${section}': '${value}'") oarsFilter)
    }})
    AllowUserInstallation=true
    AllowSystemInstallation=false
  '';
in
{
  config = {
    services.malcontent.enable = mkDefault true;

    # Explicit dependency: the malcontent-kids activation script below runs
    # ${pkgs.jdk25}/bin/java (MalcontentMerge.java). system.activationScripts
    # only guarantee a fixed tool set, so declare the JDK here to keep it in the
    # system closure even if apps/java.nix changes.
    environment.systemPackages = [ pkgs.jdk25 ];

    # Seed sven's and aaron's parental-control restrictions into the accountsservice
    # per-user keyfile. The daemon reads this on startup and reloads when it changes.
    # MalcontentMerge.java merges per key: only the AppFilter and SessionLimits
    # entries we manage are (re)written on every rebuild, while everything else
    # in the keyfile (accountsservice state such as the remembered Session, and
    # any keys malcontent doesn't own) is preserved across boots and rebuilds.
    # Note: GUI edits to the managed keys themselves (app allowlist, OARS
    # filter, installation bans, schedule) are reset to the Nix config on
    # rebuild — the Nix config is the source of truth for those.
    system.activationScripts.malcontent-kids =
      mkIf (config.users.users ? sven || config.users.users ? aaron)
        {
          text =
            let
              # Java's single-file launcher derives the class name from the file
              # basename, but the nix store path is <hash>-MalcontentMerge.java (a
              # leading digit is not a valid class name). Stage a clean-named copy
              # in a root-only scratch dir: /tmp is world-writable, so a pre-created
              # file or symlink there would let an unprivileged user swap the source
              # that root is about to execute.
              javaDir = "/run/malcontent-kids";
              javaFile = "${javaDir}/MalcontentMerge.java";
              javaSrc = ''
                ${pkgs.coreutils}/bin/install -d -m 0700 -o root -g root ${javaDir}
                ${pkgs.coreutils}/bin/install -m 0600 -o root -g root ${./MalcontentMerge.java} ${javaFile}
              '';
              mkUser = user: ''
                install -d -m 0700 -o root -g root /var/lib/AccountsService/users
                cat > /var/lib/AccountsService/users/.${user}-malcontent <<'EOF'
                [User]
                SystemAccount=false

                ${sessionLimitsSection}
                ${appFilterSection}
                EOF
                ${pkgs.jdk25}/bin/java ${javaFile} /var/lib/AccountsService/users/.${user}-malcontent /var/lib/AccountsService/users/${user}
                rm -f /var/lib/AccountsService/users/.${user}-malcontent
                chmod 0600 /var/lib/AccountsService/users/${user}
                chown root:root /var/lib/AccountsService/users/${user}
              '';
              users =
                (if config.users.users ? sven then [ "sven" ] else [ ])
                ++ (if config.users.users ? aaron then [ "aaron" ] else [ ]);
            in
            ''
              ${javaSrc}
              ${lib.concatStringsSep "\n" (map mkUser users)}
              ${pkgs.coreutils}/bin/rm -f ${javaFile}
            '';
        };

    # Enforce session time limits at login for sven/aaron via pam_malcontent.
    # It must be attached to every entry point to a session: `login` covers the
    # TTY, `sddm` the graphical login (Plasma uses SDDM, so a rule on
    # `login` alone would leave the limits unenforced at the GUI).
    security.pam.services = mkIf (config.users.users ? sven || config.users.users ? aaron) {
      login.rules.account.malcontent = {
        control = "required";
        modulePath = "${pkgs.malcontent.pam}/lib/security/pam_malcontent.so";
        # Run before the other account rules.
        order = config.security.pam.services.login.rules.account.unix.order - 10;
      };
      sddm.rules.account.malcontent = {
        control = "required";
        modulePath = "${pkgs.malcontent.pam}/lib/security/pam_malcontent.so";
        order = (config.security.pam.services.sddm.rules.account.unix.order or 100) - 10;
      };
    };

    # Must-click (modal kdialog) warnings 30/15/5 minutes before the daily lock,
    # running in the kid's graphical session.
    home-manager.sharedModules = [
      ({ config, pkgs, ... }: {
        config = mkIf (config.home.username == "sven" || config.home.username == "aaron") {
          home.packages = [ pkgs.kdePackages.kdialog ];
          # Lock the screen after idle (10 min on AC, 5 min on battery) so a kid
          # can't wander off with an unlocked session.
          home.file = {
            ".config/kscreenlockerrc" = {
              force = true;
              text = ''
                [Daemon]
                Autolock=true
                LockOnResume=false
              '';
            };
            ".config/powermanagementprofilesrc" = {
              force = true;
              text = ''
                [AC][DPMSControl]
                idleTime=600
                lockBeforeTurnOff=10
                [Battery][DPMSControl]
                idleTime=300
                lockBeforeTurnOff=10
              '';
            };
          };
          systemd.user.services.session-limit-reminder = {
            Unit.Description = "Warn before the daily session lock";
            Install.WantedBy = [ "default.target" ];
            Service = {
              Type = "simple";
              Restart = "always";
              RestartSec = "30";
              ExecStart = "${pkgs.bash}/bin/bash ${./session-limit-reminder.sh} ${lockAt} kdialog 1800,900,300";
            };
          };
        };
      })
    ];
  };
}
