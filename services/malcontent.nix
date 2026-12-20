{
  config,
  lib,
  pkgs,
  ...
}:

with lib;

let
  # Daily schedule for sven and aaron, in LOCAL wall-clock time: allowed
  # 06:00-24:00 (school hours are unrestricted because they are at school
  # anyway). Seconds since local midnight.
  dailyStart = 6 * 60 * 60;
  dailyEnd = 24 * 60 * 60;

  # HH:MM rendering of a seconds-since-midnight boundary. 24:00 stays "24:00"
  # (not "00:00"): the reminder script resolves it as tomorrow's midnight, while
  # GNU date reads a bare 00:00 as today's, i.e. already past.
  formatHm =
    secs:
    let
      h = secs / 3600;
      m = (secs - h * 3600) / 60;
    in
    "${if h < 10 then "0" else ""}${toString h}:${if m < 10 then "0" else ""}${toString m}";

  startHm = formatHm dailyStart;

  # Lock time as HH:MM, derived from the daily schedule above.
  lockAt = formatHm dailyEnd;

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

  # DailySchedule lands in the accountsservice keyfile as UTC seconds since
  # midnight, NOT local ones. malcontent 0.13.1 builds "now" with
  # g_date_time_new_from_unix_utc() and compares its hour/minute against the
  # stored pair (libmalcontent/session-limits.c,
  # mct_session_limits_check_time_remaining), and pam_malcontent's account hook
  # turns "outside the window" into PAM_AUTH_ERR (pam/pam_malcontent.c) — which
  # SDDM reports as a failed login, indistinguishable from a wrong password.
  # Writing dailyStart/dailyEnd verbatim therefore made the rule 06:00-24:00 UTC:
  # 07:00-01:00 local in CET, 08:00-02:00 in CEST. Measured 2026-12-12 06:53
  # CET (05:53 UTC): sven's SDDM login was refused while `su - sven` worked
  # (/etc/pam.d/su has no malcontent rule).
  # The script below converts the local boundaries at write time, and a daily
  # timer re-runs it, so the rule stays local across DST changes.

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

  # The kids this policy applies to, one entry per account that exists here.
  kidUsers =
    (if config.users.users ? sven then [ "sven" ] else [ ])
    ++ (if config.users.users ? aaron then [ "aaron" ] else [ ]);

  # Java's single-file launcher derives the class name from the file basename,
  # but the nix store path is <hash>-MalcontentMerge.java (a leading digit is
  # not a valid class name). Stage a clean-named copy in a root-only scratch
  # dir: /tmp is world-writable, so a pre-created file or symlink there would
  # let an unprivileged user swap the source that root is about to execute.
  javaDir = "/run/malcontent-kids";
  javaFile = "${javaDir}/MalcontentMerge.java";

  # GNU date rejects hour 24, so a 24:00 boundary is spelt as tomorrow 00:00.
  endDateSpec = if dailyEnd >= 24 * 60 * 60 then "tomorrow 00:00" else "today ${lockAt}";

  mkKidKeyfile = user: ''
    {
      cat <<EOF
    [User]
    SystemAccount=false

    [com.endlessm.ParentalControls.SessionLimits]
    LimitType=1
    DailySchedule=($start_utc, $end_utc)

    EOF
      cat <<'EOF'
    ${appFilterSection}
    EOF
    } > /var/lib/AccountsService/users/.${user}-malcontent
    ${pkgs.jdk25}/bin/java ${javaFile} /var/lib/AccountsService/users/.${user}-malcontent /var/lib/AccountsService/users/${user}
    ${pkgs.coreutils}/bin/rm -f /var/lib/AccountsService/users/.${user}-malcontent
    ${pkgs.coreutils}/bin/chmod 0600 /var/lib/AccountsService/users/${user}
    ${pkgs.coreutils}/bin/chown root:root /var/lib/AccountsService/users/${user}
  '';

  # One script, two callers: the activation script, and a daily systemd timer
  # that redoes the local-to-UTC conversion so the rule survives DST without a
  # rebuild. Idempotent: MalcontentMerge.java rewrites only the keys we own.
  malcontentKidsSetup = pkgs.writeShellScript "malcontent-kids-setup" ''
    set -eu

    # Convert the local boundaries to the UTC time of day malcontent stores: the
    # epoch of a local boundary, modulo 86400, IS that boundary's UTC
    # seconds-since-midnight, so no manual UTC-offset arithmetic is needed and
    # the answer follows the live tzdata (including DST).
    start_utc=$(( $(${pkgs.coreutils}/bin/date -d "today ${startHm}" +%s) % 86400 ))
    end_utc=$(( $(${pkgs.coreutils}/bin/date -d "${endDateSpec}" +%s) % 86400 ))
    if [ "$end_utc" -le "$start_utc" ]; then
      echo "malcontent-kids: local window ${startHm}-${lockAt} maps to UTC (''${start_utc}, ''${end_utc}), which malcontent rejects (it needs start < end)" >&2
      exit 1
    fi

    ${pkgs.coreutils}/bin/install -d -m 0700 -o root -g root ${javaDir}
    ${pkgs.coreutils}/bin/install -m 0600 -o root -g root ${./MalcontentMerge.java} ${javaFile}
    trap '${pkgs.coreutils}/bin/rm -f ${javaFile}' EXIT

    ${pkgs.coreutils}/bin/install -d -m 0700 -o root -g root /var/lib/AccountsService/users
    ${lib.concatStringsSep "\n" (map mkKidKeyfile kidUsers)}
  '';

  # --- greeter notice ---------------------------------------------------------
  # A refused login must say why, and nothing in the stack does it on its own:
  # pam_malcontent raises PAM_ERROR_MSG; sddm-helper sends it as Msg::ERROR
  # (src/helper/HelperApp.cpp, 0.21.0); the daemon re-emits it only as
  # DaemonMessages::InformationMessage (src/daemon/Display.cpp, slotAuthError),
  # which the greeter turns into the `informationMessage` signal - and this
  # theme's Main.qml handles loginFailed, not informationMessage, while its own
  # notice is the hardcoded string "Login Failed". So the theme states the rule
  # in the footer area it already uses, gated on the same local window the
  # keyfile enforces.
  #
  # The gate is the window itself, not the PAM text: malcontent's string is
  # translated (gettext) and a wrong password at those hours is refused before
  # the account phase runs at all, while the rule holds either way.
  kidsNotice =
    "Kids are not allowed to use the computer between "
    + (if dailyEnd >= 24 * 60 * 60 then "midnight" else lockAt)
    + " and ${startHm}";

  # One QML statement per string, indented here: Nix strips the common
  # indentation of an indented string, which would flatten a QML block pasted
  # whole and lose the 4-space level the theme uses.
  qmlIndent = lines: lib.concatStringsSep "\n" (map (l: if l == "" then "" else "    ${l}") lines);

  kidsNoticeQml = qmlIndent [
    ""
    "// nixos-config: parental-control notice (services/malcontent.nix)."
    "// sddm 0.21 re-emits PAM's failure text only as informationMessage, which"
    "// this theme does not render, and its own loginFailed notice is the fixed"
    "// string \"Login Failed\". State the rule instead; the window is injected at"
    "// build time from the same values that produce the accountsservice keyfile."
    "readonly property real kidsWindowStart: ${toString dailyStart}"
    "readonly property real kidsWindowEnd: ${toString dailyEnd}"
    ""
    "// A function, not a property: a binding on new Date() would be evaluated"
    "// once when the greeter starts, and a greeter outlives the 06:00 boundary"
    "// (screen locked overnight)."
    "function kidsWindowClosed() {"
    "    const d = new Date()"
    "    const secs = d.getHours() * 3600 + d.getMinutes() * 60 + d.getSeconds()"
    "    return secs < root.kidsWindowStart || secs >= root.kidsWindowEnd"
    "}"
    ""
    "// Stock breeze clears a notice after 3s; this one has to stay readable."
    "Component.onCompleted: notificationResetTimer.interval = 20000"
    ""
    "Connections {"
    "    target: sddm"
    ""
    "    function onLoginFailed() {"
    "        if (!root.kidsWindowClosed())"
    "            return"
    "        // Defer: the theme's own handler sets \"Login Failed\" later in the"
    "        // file, and the daemon emits LoginFailed twice for one PAM refusal"
    "        // (Display::slotAuthError and slotAuthenticationFinished), so append"
    "        // the reason once only."
    "        Qt.callLater(function() {"
    "            const reason = \"${kidsNotice}\""
    "            if (root.notificationMessage.indexOf(reason) !== -1)"
    "                return"
    "            root.notificationMessage ="
    "                root.notificationMessage ? root.notificationMessage + \" • \" + reason : reason"
    "        })"
    "    }"
    "}"
    ""
  ];

  # Copy of Plasma's Breeze theme with only that block added: the greeter
  # (Breeze) is what this host logs in through, so the delta has to live where
  # sddm reads themes (/run/current-system/sw/share/sddm/themes). The block is
  # inserted from a file (sed's `r`) rather than as a shell argument - the QML
  # contains apostrophes and quotes - and the build asserts both that the anchor
  # is present and that the block landed, so a Plasma update that renames the
  # property fails here instead of shipping a theme without the notice.
  kidsNoticeQmlFile = pkgs.writeText "kids-notice.qml" kidsNoticeQml;

  sddmThemeKids = pkgs.runCommand "sddm-theme-breeze-kids" { } ''
    ${pkgs.coreutils}/bin/install -d $out/share/sddm/themes
    cp -r ${pkgs.kdePackages.plasma-desktop}/share/sddm/themes/breeze \
      $out/share/sddm/themes/breeze-kids
    chmod -R u+w $out/share/sddm/themes/breeze-kids

    substituteInPlace $out/share/sddm/themes/breeze-kids/metadata.desktop \
      --replace-fail 'Name=Breeze' 'Name=Breeze (kids)' \
      --replace-fail 'Theme-Id=breeze' 'Theme-Id=breeze-kids'

    ${pkgs.gnugrep}/bin/grep -qx '    property string notificationMessage' \
      $out/share/sddm/themes/breeze-kids/Main.qml
    ${pkgs.gnused}/bin/sed -i \
      '/^    property string notificationMessage$/r ${kidsNoticeQmlFile}' \
      $out/share/sddm/themes/breeze-kids/Main.qml
    ${pkgs.gnugrep}/bin/grep -q 'nixos-config: parental-control notice' $out/share/sddm/themes/breeze-kids/Main.qml
  '';
in
{
  config = {
    services.malcontent.enable = mkDefault true;

    # Explicit dependency: the malcontent-kids setup script (activation + daily
    # DST timer) runs ${pkgs.jdk25}/bin/java (MalcontentMerge.java).
    # system.activationScripts only guarantee a fixed tool set, so declare the
    # JDK here to keep it in the system closure even if apps/java.nix changes.
    # The greeter theme rides along for the same reason: sddm reads themes from
    # /run/current-system/sw/share/sddm/themes (sddm.nix:76 ThemeDir).
    environment.systemPackages = [ pkgs.jdk25 ] ++ optional (kidUsers != [ ]) sddmThemeKids;

    # Only host sections that actually have kid accounts get the notice; the
    # rest of the fleet keeps Plasma's stock Breeze theme.
    services.displayManager.sddm.theme = mkIf (kidUsers != [ ]) "breeze-kids";

    # Seed sven's and aaron's parental-control restrictions into the accountsservice
    # per-user keyfile. The daemon reads this on startup and reloads when it changes.
    # MalcontentMerge.java merges per key: only the AppFilter and SessionLimits
    # entries we manage are (re)written on every rebuild, while everything else
    # in the keyfile (accountsservice state such as the remembered Session, and
    # any keys malcontent doesn't own) is preserved across boots and rebuilds.
    # Note: GUI edits to the managed keys themselves (app allowlist, OARS
    # filter, installation bans, schedule) are reset to the Nix config on
    # rebuild — the Nix config is the source of truth for those.
    system.activationScripts.malcontent-kids = mkIf (
      config.users.users ? sven || config.users.users ? aaron
    ) { text = "${malcontentKidsSetup}"; };

    # The stored schedule is UTC, the rule is local: re-run the same script once
    # a day so the DST switchover shifts the window back to 06:00-24:00 local
    # without waiting for the next rebuild. 03:10 local is after both
    # switchovers (02:00->03:00 in March, 03:00->02:00 in October);
    # Persistent=true covers a machine that was off at that hour.
    systemd.services.malcontent-schedule =
      mkIf (config.users.users ? sven || config.users.users ? aaron)
        {
          description = "Recompute sven/aaron parental-control schedule in UTC";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${malcontentKidsSetup}";
          };
        };
    systemd.timers.malcontent-schedule =
      mkIf (config.users.users ? sven || config.users.users ? aaron)
        {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "*-*-* 03:10:00";
            Persistent = true;
          };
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
