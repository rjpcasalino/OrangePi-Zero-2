# see: https://github.com/misuzu/uwe5622-nixos/tree/main
# local copy contains a patch
{
  description = "Build image for OrangePi Zero 2";
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    # Drop the GitHub URL and point it to your local patched directory
    uwe5622-nixos.url = "path:./uwe5622-nixos";
  };

  outputs = { self, nixpkgs, uwe5622-nixos }:
    let
      system = "aarch64-linux";
      stateVersion = "24.05";
      useUnstableKernel = true;
      compressImage = true;

      # Setup cross-compilation from x86_64
      #pkgs = nixpkgs.legacyPackages.x86_64-linux.pkgsCross.aarch64-multiplatform;
      pkgs = nixpkgs.legacyPackages.x86_64-linux.pkgsCross.aarch64-multiplatform.extend uwe5622-nixos.overlays.default;

      # Build kernel with H616 support
      kernel = with pkgs; with lib; buildLinux rec {
        kernelPatches = [
          linuxKernel.kernelPatches.bridge_stp_helper
          linuxKernel.kernelPatches.request_key_helper
        ];
        src = fetchGit {
          url = "git://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git";
          rev = "8395ae05cb5a2e31d36106e8c85efa11cda849be";
        };
        version = "6.1.0";
        modDirVersion = version;
        extraMeta.branch = versions.majorMinor version;
      };
      bootConfig =
        let
          bootloaderPackage = pkgs.ubootOrangePiZero2;
          bootloaderSubpath = "/u-boot-sunxi-with-spl.bin";
          filesystems = pkgs.lib.mkForce [
            "btrfs"
            "reiserfs"
            "vfat"
            "f2fs"
            "xfs"
            "ntfs"
            "cifs"
            "ext4"
          ];
        in
        {
          system.stateVersion = stateVersion;

          nixpkgs.overlays = [ uwe5622-nixos.overlays.default ];

          # Replace pkgs.linuxPackages_latest with this specific kernel build
          boot.kernelPackages = pkgs.linuxPackages_6_12_uwe5622_sunxi;

          # Force the Wi-Fi and Bluetooth modules to load
          boot.kernelModules = [
            "sprdwl_ng"
            "sprdbt_tty"
            # HDMI / display pipeline (sun50i / H616)
            "sun8i_mixer"
            "sun8i_tcon_top"
            "sun4i_drm"
            "sun50i_de33_comp"
            "dw_hdmi"
            "sun8i_hdmi_phy"
          ];

          # Include the proprietary firmware blob required by the UWE5622 chip
          hardware.firmware = [ pkgs.uwe5622-firmware ];

          # Ensure NetworkManager is enabled to handle the Wi-Fi connections
          networking.networkmanager.enable = true;
          boot.kernelParams = [
            "console=tty1"
            "console=ttyS0,115200n8"
            # Request the simple-framebuffer / DRM driver instead of VGA
            "drm.debug=0"
            "video=HDMI-A-1:1920x1080@60"
          ];

          # Remove the invalid string references; let the initrd load 
          # basic storage/fs modules and let udev handle the display subsystem.
          boot.initrd.availableKernelModules = [ ];

          boot.supportedFilesystems = filesystems;
          boot.initrd.supportedFilesystems = filesystems;

          hardware.deviceTree = {
            enable = true;
            filter = "sun50i-h616-orangepi-zero2.dtb";
            overlays = [
              {
                # Enable all four USB EHCI + OHCI host controller instances.
                # HDMI pipeline nodes are intentionally omitted here: the base
                # sun50i-h616-orangepi-zero2.dtb does not export the required
                # phandle labels (&de, &hdmi, &tcon_top, &mixer1) so referencing
                # them in a DT overlay causes FDT_ERR_NOTFOUND at build time.
                # HDMI bring-up will be handled via a mainline DTS patch once the
                # correct node labels are confirmed from the upstream H616 DTS.
                name = "sun50i-h616-orangepi-zero2-usb.dtbo";
                dtsText = ''
                  /dts-v1/;
                  /plugin/;
                  / {
                    compatible = "xunlong,orangepi-zero2", "allwinner,sun50i-h616";
                  };
                  &ehci0 { status = "okay"; };
                  &ehci1 { status = "okay"; };
                  &ehci2 { status = "okay"; };
                  &ehci3 { status = "okay"; };
                  &ohci0 { status = "okay"; };
                  &ohci1 { status = "okay"; };
                  &ohci2 { status = "okay"; };
                  &ohci3 { status = "okay"; };
                '';
              }
            ];
          };

          sdImage = {
            postBuildCommands = ''
              dd if=${bootloaderPackage}${bootloaderSubpath} of=$img \
              bs=8 seek=1024 \
              conv=notrunc
            '';
            inherit compressImage;
          };

          # Unlock root with a temporary password
          users.users.root.initialPassword = "nixos";

          # Create your standard user account with sudo privileges
          users.users.you = {
            isNormalUser = true;
            extraGroups = [ "wheel" "networkmanager" ];
            # remember passwd!
            initialPassword = "nixos";
          };

          # Optional but recommended: Enable SSH so you don't have to rely on the serial cable
          services.openssh = {
            enable = true;
            settings.PermitRootLogin = "yes";
          };
        };
      nixosSystem = nixpkgs.lib.nixosSystem rec {
        inherit system;
        modules = [
          "${nixpkgs}/nixos/modules/installer/sd-card/sd-image-aarch64.nix"
          "${nixpkgs}/nixos/modules/profiles/minimal.nix"
          { config = bootConfig; }
        ];
      };
    in
    {
      inherit system;
      images = {
        orangePiZero2 = nixosSystem.config.system.build.sdImage;
      };
    };
}
