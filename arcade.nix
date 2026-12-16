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
  networking.hostName = lib.mkForce "arcade";
  networking.networkmanager.unmanaged = lib.mkForce [ ];
  networking.nat.enable = lib.mkForce false;
  services.dnsmasq.enable = lib.mkForce false;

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
