{
  lib,
  config,
  ...
}:

with lib;

let
  cfg = config.services.clamav;
in
{
  # ClamAV antivirus: no resident clamd. Signature DB is kept current by
  # freshclam (independent of the daemon), and scans run on demand through
  # the clamscan CLI: one scheduled sweep (timer below) and one run per
  # inserted USB drive (services/usb-scan.sh).
  #
  # Why no daemon: clamd exists to keep the signature DB loaded so clamdscan
  # is instant, and that resident DB is the whole memory cost. On
  # desktop-leto it was 992 MB peak RSS at start, idle at VmRSS 91 MB +
  # VmSwap 901 MB - most of the host's swap - for a service nothing called
  # except USB insertion. clamscan loads the DB (~10 s, ~1 GB peak RSS) per
  # run and exits, so that memory only exists while a scan is running.
  #
  # nixpkgs' services.clamav.scanner is NOT used: its module asserts
  # scanner.enable -> daemon.enable (pinned services/security/clamav.nix:205)
  # and its unit calls clamdscan (pinned services/security/clamav.nix:409),
  # i.e. it would bring the resident daemon back. The timer/service below
  # call clamscan instead.
  services.clamav = {
    daemon.enable = false;
    updater.enable = true;
  };

  # Daily sweep over the nixpkgs scanner defaults (/home /var/lib /tmp /etc
  # /var/tmp; override with services.clamav.scanner.scanDirectories if a host
  # wants narrower scope). 11:00 starts after the scheduled bees windows end
  # (desktop-leto 02:00-06:00, laptop-xps 07:00-10:00), so the two memory
  # peaks do not start together; Persistent catches up a missed run after
  # suspend or power-off, like home-snapshots. Low CPU/IO priority so a
  # running scan does not fight an interactive session.
  systemd.timers.clamav-scan = {
    description = "Scheduled ClamAV scan with the clamscan CLI";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 11:00:00";
      Persistent = true;
      RandomizedDelaySec = "10m";
    };
  };

  systemd.services.clamav-scan = {
    description = "ClamAV scan with clamscan (signature DB loaded per run, freed on exit)";
    documentation = [ "man:clamscan(1)" ];
    # Same ordering as the nixpkgs clamdscan unit (pinned
    # services/security/clamav.nix:404-405): let a freshclam run at the same
    # minute finish updating the DB first; wants, not requires, so a network
    # failure does not cancel the scan.
    after = optional cfg.updater.enable "clamav-freshclam.service" ++ [ "local-fs.target" ];
    wants = optional cfg.updater.enable "clamav-freshclam.service";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${cfg.package}/bin/clamscan -r --infected --allmatch ${concatStringsSep " " (map escapeShellArg cfg.scanner.scanDirectories)}";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  };
}
