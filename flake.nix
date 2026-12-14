# see: https://github.com/misuzu/uwe5622-nixos/tree/main
{
  description = "Build image for OrangePi Zero 2";
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    uwe5622-nixos.url = "github:misuzu/uwe5622-nixos";
  };

  outputs = { self, nixpkgs, uwe5622-nixos }:
    let
      system = "aarch64-linux";
      stateVersion = "24.05";
      useUnstableKernel = true;
      compressImage = true;

      # Setup cross-compilation from x86_64
      pkgs = nixpkgs.legacyPackages.x86_64-linux.pkgsCross.aarch64-multiplatform;

      # Armbian sunxi-6.12 patch series for H616 DE33 display engine and HDMI.
      # Patches 01-28: DRM driver series (DE33 mixer, VI scaler, FMT, CSC, HDMI PHY).
      # Patch  29:     DTS additions for sun50i-h616 display pipeline + OrangePi Zero 2 board.
      # Source: https://github.com/armbian/build/tree/main/patch/kernel/archive/sunxi-6.12
      hdmiKernelPatches = map (p: { name = p; patch = ./patches + ("/" + p); }) [
        "hdmi-01-drm-sun4i-de2-de3-Change-CSC-argument.patch"
        "hdmi-02-drm-sun4i-de2-de3-Merge-CSC-functions-into-one.patch"
        "hdmi-03-drm-sun4i-de2-de3-call-csc-setup-also-for-UI-layer.patch"
        "hdmi-04-drm-sun4i-de2-Initialize-layer-fields-earlier.patch"
        "hdmi-05-drm-sun4i-de3-Add-YUV-formatter-module.patch"
        "hdmi-06-drm-sun4i-de3-add-format-enumeration-function-to-engine.patch"
        "hdmi-07-drm-sun4i-de3-add-formatter-flag-to-mixer-config.patch"
        "hdmi-08-drm-sun4i-de3-add-YUV-support-to-the-DE3-mixer.patch"
        "hdmi-09-drm-sun4i-de3-pass-engine-reference-to-ccsc-setup-function.patch"
        "hdmi-10-drm-sun4i-de3-add-YUV-support-to-the-color-space-correction-mod.patch"
        "hdmi-11-drm-sun4i-de3-add-YUV-support-to-the-TCON.patch"
        "hdmi-12-drm-sun4i-support-YUV-formats-in-VI-scaler.patch"
        "hdmi-13-drm-sun4i-de2-de3-add-mixer-version-enum.patch"
        "hdmi-14-drm-sun4i-de2-de3-refactor-mixer-initialisation.patch"
        "hdmi-15-drm-sun4i-vi_scaler-refactor-vi_scaler-enablement.patch"
        "hdmi-16-drm-sun4i-de2-de3-add-generic-blender-register-reference-functi.patch"
        "hdmi-17-drm-sun4i-de2-de3-use-generic-register-reference-function-for-l.patch"
        "hdmi-18-drm-sun4i-de3-Implement-AFBC-support.patch"
        "hdmi-19-dt-bindings-allwinner-add-H616-DE33-bus-binding.patch"
        "hdmi-20-dt-bindings-allwinner-add-H616-DE33-clock-binding.patch"
        "hdmi-21-dt-bindings-allwinner-add-H616-DE33-mixer-binding.patch"
        "hdmi-22-clk-sunxi-ng-ccu-add-Display-Engine-3.3-DE33-support.patch"
        "hdmi-23-drm-sun4i-de33-mixer-add-Display-Engine-3.3-DE33-support.patch"
        "hdmi-24-drm-sun4i-de33-vi_scaler-add-Display-Engine-3.3-DE33-support.patch"
        "hdmi-25-drm-sun4i-de33-fmt-add-Display-Engine-3.3-DE33-support.patch"
        "hdmi-26-drm-sun4i-de33-csc-add-Display-Engine-3.3-DE33-support.patch"
        "hdmi-27-drm-sun4i-add-sun50i-h616-hdmi-phy-support.patch"
        "hdmi-28-add-TCON-global-control-reg-for-pad-selection.patch"
        "hdmi-29-arm64-dts-h616-add-hdmi-support-for-zero2-and-zero3.patch"
      ];

      # Extend the UWE5622 kernel package set with the HDMI patch series.
      # The DTS patch (29) adds H616 display-pipeline nodes to sun50i-h616.dtsi
      # and enables them for OrangePi Zero 2, so no separate DT overlay is needed
      # for HDMI — the compiled DTB already has the nodes present and enabled.
      linuxPackages_h616_hdmi = pkgs.linuxPackages_6_12.extend (
        self: super: {
          kernel = super.kernel.override (old: {
            kernelPatches = (old.kernelPatches or []) ++ hdmiKernelPatches;
          });
        }
      );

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

          # Kernel 6.12 with H616 DE33/HDMI patch series (UWE5622 is now an out-of-tree module)
          boot.kernelPackages = linuxPackages_h616_hdmi;

          # HDMI / display pipeline (sun50i / H616)
          boot.kernelModules = [
            "sun8i_mixer"
            "sun8i_tcon_top"
            "sun4i_drm"
            "sun50i_de33_comp"
            "dw_hdmi"
            "sun8i_hdmi_phy"
          ];

          # Ensure NetworkManager is enabled to handle the Wi-Fi connections
          networking.hostName = "rexII";
          networking.networkmanager.enable = true;
          networking.networkmanager.unmanaged = [ "end0" ];
          networking.interfaces.end0.ipv4.addresses = [
            { address = "192.168.14.1"; prefixLength = 24; }
          ];
          networking.nat = {
            enable = true;
            externalInterface = "wlu1";
            internalInterfaces = [ "end0" ];
          };
          networking.firewall.trustedInterfaces = [ "end0" ];
          services.dnsmasq = {
            enable = true;
            settings = {
              interface = "end0";
              bind-dynamic = true;
              dhcp-range = "192.168.14.50,192.168.14.100,12h";
              dhcp-option = [ "3,192.168.14.1" "6,192.168.12.122,192.168.12.80" ];
            };
          };
          environment.systemPackages = with pkgs; [ iw ethtool ];

          # Faster boot on H616 Cortex-A53 + microSD; disable flaky onboard uwe5622 Wi-Fi
          boot.initrd.compressor = "lz4";
          boot.initrd.systemd.enable = true;
          boot.blacklistedKernelModules = [ "sprdwl_ng" "uwe5622_bsp_sdio" ];
          systemd.services.NetworkManager-wait-online.enable = false;
          boot.kernelParams = [
            "console=ttyS0,115200n8"
            "console=tty1"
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
                # HDMI pipeline nodes are added directly to the DTB via kernel patch
                # hdmi-29 (arm64-dts-h616-add-hdmi-support-for-zero2-and-zero3.patch),
                # which patches sun50i-h616.dtsi to add DE33/HDMI nodes and enables
                # them in sun50i-h616-orangepi-zero.dtsi — no overlay needed for HDMI.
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
              {
                # Fix RTL8211F Gigabit Ethernet TX on Orange Pi Zero 2 (H616):
                # mainline DTS uses phy-mode="rgmii" with 700ps SoC TX delay, which
                # causes 100% TX failure on RTL8211F. Switch to rgmii-id so the PHY
                # applies its internal 2ns TX/RX delays cleanly.
                name = "sun50i-h616-orangepi-zero2-emac-rgmii-id.dtbo";
                dtsText = ''
                  /dts-v1/;
                  /plugin/;
                  / {
                    compatible = "xunlong,orangepi-zero2", "allwinner,sun50i-h616";
                  };
                  &emac0 {
                    phy-mode = "rgmii-id";
                    allwinner,tx-delay-ps = <0>;
                    allwinner,rx-delay-ps = <0>;
                  };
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

          # Unlock root with a temporary password + zits SSH key
          users.users.root.initialPassword = "nixos";
          users.users.root.openssh.authorizedKeys.keys = [
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJNo24kFmOht87GEejqv4uWquucROWu4Fw8v8JaElomJ rjpc@zits"
          ];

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
          uwe5622-nixos.nixosModules.uwe5622
          { config = bootConfig; }
        ];
      };
    in
    {
      inherit system;
      nixosConfigurations = {
        rexII = nixosSystem;
      };
      images = {
        orangePiZero2 = nixosSystem.config.system.build.sdImage;
      };
    };
}
