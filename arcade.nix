{ config, pkgs, lib, ... }:
let
  retroarchWithCores = pkgs.retroarch.withCores (cores: with cores; [
    fbneo
    mame2003-plus
    snes9x
    fceumm
    genesis-plus-gx
    pcsx-rearmed
  ]);
in
{
  imports = [ ./crec-epub.nix ];
  nixpkgs.config.allowUnfree = true;
  networking.hostName = lib.mkForce "arcade";
  networking.networkmanager.unmanaged = lib.mkForce [ ];
  networking.interfaces.end0.ipv4.addresses = lib.mkForce [ ];
  networking.interfaces.end0.useDHCP = lib.mkForce true;
  # Route + NAT 12AngryPeople (wlan0) -> 1AngryPerson / Beryl AX (end0)
  networking.nat = {
    enable = lib.mkForce true;
    externalInterface = lib.mkForce "end0";
    internalInterfaces = lib.mkForce [ "wlan0" ];
    extraCommands = lib.mkForce "";
  };
  networking.firewall.trustedInterfaces = lib.mkForce [ "end0" "wlan0" ];
  services.dnsmasq.enable = lib.mkForce false;

  # Re-enable onboard UWE5622 Wi-Fi (blacklisted on rexII) + disable NM powersave
  boot.blacklistedKernelModules = lib.mkForce [ ];
  networking.networkmanager.wifi.powersave = false;

  # Enable mmc1 SDIO bus + PG18 power/reset sequence + addr-mgt for onboard UWE5622 Wi-Fi/BT.
  # Adapted from misuzu/uwe5622-nixos orangepi-zero3-uwe5622.dts for Orange Pi Zero 2 (H616).
  hardware.deviceTree.overlays = [
    {
      name = "sun50i-h616-orangepi-zero2-uwe5622.dtbo";
      dtsText = ''
        /dts-v1/;
        /plugin/;
        / {
          compatible = "xunlong,orangepi-zero2", "allwinner,sun50i-h616";
        };
        &{/} {
          reg_vcc33_wifi: vcc33-wifi {
            compatible = "regulator-fixed";
            regulator-name = "vcc33-wifi";
            regulator-min-microvolt = <3300000>;
            regulator-max-microvolt = <3300000>;
            gpio = <&pio 6 18 0>; /* PG18, GPIO_ACTIVE_HIGH (chip out of reset when high) */
            enable-active-high;
            vin-supply = <&reg_vcc5v>;
          };

          reg_vcc_wifi_io: vcc-wifi-io {
            compatible = "regulator-fixed";
            regulator-name = "vcc-wifi-io";
            regulator-min-microvolt = <1800000>;
            regulator-max-microvolt = <1800000>;
            vin-supply = <&reg_vcc33_wifi>;
          };

          wifi_pwrseq: wifi-pwrseq {
            compatible = "mmc-pwrseq-simple";
            clocks = <&rtc 1>;
            clock-names = "ext_clock";
            post-power-on-delay-ms = <200>;
          };

          addr-mgt {
            compatible = "allwinner,sunxi-addr_mgt";
            type_addr_wifi = <0x2>;
            type_addr_bt = <0x2>;
            type_addr_eth = <0x2>;
            status = "okay";
          };
        };

        &mmc1 {
          vmmc-supply = <&reg_vcc33_wifi>;
          vqmmc-supply = <&reg_vcc_wifi_io>;
          mmc-pwrseq = <&wifi_pwrseq>;
          bus-width = <4>;
          non-removable;
          mmc-ddr-1_8v;
          status = "okay";
        };
      '';
    }
  ];

  # Mesa / KMS-DRM GPU acceleration for RetroArch on H616
  hardware.graphics.enable = true;

  # Enable Bluetooth for wireless arcade sticks / controllers
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  # Audio over HDMI (ALSA / PipeWire)
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };

  # Dedicated arcade user with direct KMS/DRM, input, and audio access
  users.users.arcade = {
    isNormalUser = true;
    extraGroups = [ "video" "render" "input" "audio" "wheel" "networkmanager" ];
    initialPassword = "nixos";
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJNo24kFmOht87GEejqv4uWquucROWu4Fw8v8JaElomJ rjpc@zits"
    ];
  };

  # Pre-create ROM directories on the 128 GB SD card
  systemd.tmpfiles.rules = [
    "d /home/arcade/roms 0755 arcade users -"
    "d /home/arcade/roms/arcade 0755 arcade users -"
    "d /home/arcade/roms/neogeo 0755 arcade users -"
    "d /home/arcade/roms/snes 0755 arcade users -"
    "d /home/arcade/roms/nes 0755 arcade users -"
    "d /home/arcade/roms/genesis 0755 arcade users -"
    "d /home/arcade/roms/ps1 0755 arcade users -"
  ];

  environment.systemPackages = [
    retroarchWithCores
    pkgs.bluez
    pkgs.alsa-utils
  ];

  # Boot straight into RetroArch KMS/DRM on tty1 (no X11/Wayland overhead)
  systemd.services."getty@tty1".enable = false;
  systemd.services."autovt@tty1".enable = false;
  systemd.services.retroarch-kiosk = {
    description = "RetroArch KMS/DRM Arcade Kiosk";
    after = [ "systemd-user-sessions.service" "sound.target" "multi-user.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      User = "arcade";
      Group = "users";
      TTYPath = "/dev/tty1";
      StandardInput = "tty";
      StandardOutput = "tty";
      StandardError = "journal";
      TTYReset = true;
      TTYVHangup = true;
      Restart = "always";
      RestartSec = 2;
      ExecStart = "${retroarchWithCores}/bin/retroarch --menu";
    };
  };
}
