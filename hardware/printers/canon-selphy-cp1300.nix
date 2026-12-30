{ pkgs, ... }:
let
  selphy = "Canon SELPHY CP1300";
  selphy_name = "SELPHY-CP1300";
  selphy_ip = "192.168.178.130";

  # The printer answers CUPS's `everywhere` model generation with
  # server-error-internal-error: CUPS requests `all,media-col-database` in one
  # Get-Printer-Attributes call and the CP1300 drops the connection on it.
  # `cups-filters`' `driverless` tool succeeds because it asks only for the
  # attributes it needs, so the PPD is generated once with it and shipped here:
  #
  #   driverless ipp://192.168.178.130/ipp/print > canon-selphy-cp1300.ppd
  #
  # The PPD is a driverless IPP one (image/urf), with its DefaultPageSize
  # changed from Postcard to Postcard.Borderless so the queue's default
  # margins are 0 mm on all four sides. The Gutenprint driver from
  # services/printing.nix is USB-only (gutenprint53+usb) and cannot print to
  # this printer over the network.
  ppd = pkgs.runCommandLocal "canon-selphy-cp1300-ppd" { } ''
    mkdir -p $out/share/cups/model
    cp ${./canon-selphy-cp1300.ppd} $out/share/cups/model/canon-selphy-cp1300.ppd
  '';
in
{
  # `lpadmin -m` resolves the model name under $CUPS_DATADIR/model, which
  # services/printing.nix merges into the CUPS DataDir from its drivers list.
  services.printing.drivers = [ ppd ];

  hardware = {
    printers = {
      # Declarative queue: exists for every user after each rebuild.
      ensurePrinters = [
        {
          name = selphy_name;
          deviceUri = "ipp://${selphy_ip}/ipp/print";
          model = "canon-selphy-cp1300.ppd";
          description = selphy;
          location = "";
        }
      ];
    };
  };
}
