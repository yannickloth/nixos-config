_:

{
  # enable bluetooth support on all workstations
  hardware.bluetooth.enable = true;

  # fix pairing failures (e.g. Corsair Harpoon RGB) caused by broken ERTM
  boot.extraModprobeConfig = ''
    options bluetooth disable_ertm=1
  '';

  # Keep Intel Bluetooth controllers (Intel vendor id 8087: AX2xx CNVi/USB
  # adapters, e.g. the AX210 on laptop-xps and AX211 on laptop-p16) out of USB
  # autosuspend. Autosuspend can suspend the controller mid-connection, causing
  # supervision timeouts / dropped links that look like device pairing failures.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="8087", ATTR{power/control}="on"
  '';

  # Enable all supported bluetoothd features from bluez main.conf:
  # https://github.com/bluez/bluez/blob/master/src/main.conf
  #
  # NOTE: this option is a sectioned INI, so every key must live under the
  # section it belongs to ([General], [GATT], [Policy], [AVRCP], …).
  # ControllerMode=dual and Policy.AutoEnable are supplied by the module
  # defaults already.
  hardware.bluetooth.settings = {
    General = {
      # Always accept pairing requests — paired devices reconnect cleanly and
      # first-time pairing from Plasma's Bluetooth GUI does not fail with
      # "no agent available".
      AlwaysPairable = true;

      # Persist link keys across reboots so paired devices reconnect without
      # re-pairing (safe for a desktop).
      DebugKeys = true;

      # Use the USB vendor/product for the DID (Device ID) profile so HID
      # devices (gamepads, keyboards, mice) are identified correctly.
      DeviceID = "usb:37ad:0600";

      # Support both MPSD and MPMD multi-profile configurations; default
      # "off" breaks devices that expose several profiles at once
      # (e.g. A2DP + AVRCP + HFP).
      MultiProfile = "multiple";

      # Other devices can connect faster (Bluetooth 4.0+ controllers).
      # Worth the small power cost on a desktop USB dongle.
      FastConnectable = true;

      # Keep temporary devices around longer so reconnections succeed quickly.
      TemporaryTimeout = 60;
    };

    GATT = {
      # Cache GATT attributes for every device — faster reconnection and
      # correct notification tracking.
      Cache = "always";

      # Maximum ATT MTU for faster LE data transfer (HID report maps).
      ExchangeMTU = 517;

      # EATT with up to 6 channels for higher throughput / parallel links.
      Channels = 6;

      # Let other plugins/apps access claimed services.
      ExportClaimedServices = "read-write";
    };

    Policy = {
      # Reconnection backoff intervals (seconds) between the 7 default attempts.
      ReconnectIntervals = "1,2,4,8,16,32,64";

      # Profiles that should auto-reconnect after a link loss: A2DP source/sink
      # and AVRCP, so speakers reconnect on their own.
      ReconnectUUIDs = "0000110a-0000-1000-8000-00805f9b34fb,"
        + "0000110b-0000-1000-8000-00805f9b34fb,"
        + "0000110e-0000-1000-8000-00805f9b34fb,"
        + "0000110f-0000-1000-8000-00805f9b34fb,"
        + "0000111f-0000-1000-8000-00805f9b34fb";
    };

    # [AVDTP] SessionMode/StreamMode keep their "basic" defaults; ERTM is
    # disabled at the kernel level anyway (see modprobe option above).
    #
    # [AVRCP] Allow volume control for peers that do not advertise the full
    # Remote Control Target hierarchy.
    AVRCP = {
      VolumeWithoutTarget = false;
    };
  };
}
