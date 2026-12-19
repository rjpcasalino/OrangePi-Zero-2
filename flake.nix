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

          # Stock 6.12 kernel (binary-cached, tracks nixos-unstable cleanly; rexII is headless).
          # Switch back to `linuxPackages_h616_hdmi` if HDMI output is ever needed again.
          boot.kernelPackages = pkgs.linuxPackages_6_12;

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
          nixpkgs.config.allowUnfree = true;
          networking.nameservers = [ "192.168.12.80" "192.168.12.122" ];
          networking.networkmanager.enable = true;
          networking.networkmanager.wifi.powersave = false;
          networking.networkmanager.insertNameservers = [ "192.168.12.80" "192.168.12.122" ];
          networking.networkmanager.unmanaged = [ "end0" ];
          # Prevent USB autosuspend from wedging MediaTek MT7921U (0e8d:7961) mid-scan
          services.udev.extraRules = ''
            ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="0e8d", ATTR{idProduct}=="7961", TEST=="power/control", ATTR{power/control}="on"
          '';
          networking.interfaces.end0.ipv4.addresses = [
            { address = "192.168.14.1"; prefixLength = 24; }
          ];
          networking.nat = {
            enable = true;
            externalInterface = "wlu1";
            internalInterfaces = [ "end0" ];
            # Force external/hardcoded DNS (e.g. Samsung TV 8.8.8.8) to rock AdGuard Home,
            # while allowing failover to bufflehead (192.168.12.122) if rock is ever offline
            extraCommands = ''
              iptables -t nat -A nixos-nat-pre -i end0 -d 192.168.12.122 -p udp --dport 53 -j RETURN
              iptables -t nat -A nixos-nat-pre -i end0 -d 192.168.12.122 -p tcp --dport 53 -j RETURN
              iptables -t nat -A nixos-nat-pre -i end0 ! -d 192.168.12.80 -p udp --dport 53 -j DNAT --to-destination 192.168.12.80:53
              iptables -t nat -A nixos-nat-pre -i end0 ! -d 192.168.12.80 -p tcp --dport 53 -j DNAT --to-destination 192.168.12.80:53
            '';
          };
          networking.firewall = {
            trustedInterfaces = [ "end0" ];
            allowedTCPPorts = [ 61208 ];
            # Block DNS-over-TLS (port 853) from end0 so TV cannot bypass rock AdGuard Home
            extraCommands = ''
              iptables -C FORWARD -i end0 -p tcp --dport 853 -j DROP 2>/dev/null || iptables -I FORWARD 1 -i end0 -p tcp --dport 853 -j DROP
              iptables -C FORWARD -i end0 -p udp --dport 853 -j DROP 2>/dev/null || iptables -I FORWARD 1 -i end0 -p udp --dport 853 -j DROP
            '';
            extraStopCommands = ''
              iptables -D FORWARD -i end0 -p tcp --dport 853 -j DROP 2>/dev/null || true
              iptables -D FORWARD -i end0 -p udp --dport 853 -j DROP 2>/dev/null || true
            '';
          };
          systemd.services.glances-shim = let
            glancesShim = pkgs.writeScript "glances-shim.py" ''
              #!${pkgs.python3}/bin/python3
              import http.server, json, os, socketserver, time

              def read_model():
                  try:
                      with open("/proc/device-tree/model") as f:
                          return f.read().replace("\x00", "").strip()
                  except Exception:
                      return "OrangePi Zero2"

              CPU_NAME = read_model()

              def read_cpu():
                  def snap():
                      with open("/proc/stat") as f:
                          p = list(map(int, f.readline().split()[1:]))
                      return sum(p), p[3] + (p[4] if len(p) > 4 else 0)
                  t1, i1 = snap(); time.sleep(0.15); t2, i2 = snap()
                  dt = max(1, t2 - t1)
                  return round(100.0 * (dt - (i2 - i1)) / dt, 1)

              def read_mem():
                  m = {}
                  with open("/proc/meminfo") as f:
                      for ln in f:
                          k, v = ln.split(":", 1)
                          m[k] = int(v.strip().split()[0]) * 1024
                  tot = m.get("MemTotal", 1)
                  avail = m.get("MemAvailable", m.get("MemFree", 0))
                  used = tot - avail
                  return {"total": tot, "available": avail, "used": used, "free": avail, "percent": round(100.0 * used / tot, 1)}

              def read_temp():
                  try:
                      with open("/sys/class/thermal/thermal_zone0/temp") as f:
                          return round(int(f.read().strip()) / 1000.0, 1)
                  except Exception:
                      return 0.0

              def read_fs():
                  st = os.statvfs("/")
                  tot = st.f_blocks * st.f_frsize
                  free = st.f_bavail * st.f_frsize
                  used = tot - free
                  return [{"mnt_point": "/", "size": tot, "used": used, "free": free, "percent": round(100.0 * used / max(1, tot), 1)}]

              def read_system():
                  distro = "Linux"
                  try:
                      name, ver = "", ""
                      with open("/etc/os-release") as f:
                          for ln in f:
                              if ln.startswith("NAME="):
                                  name = ln.split("=", 1)[1].strip().strip('"')
                              elif ln.startswith("VERSION_ID="):
                                  ver = ln.split("=", 1)[1].strip().strip('"')
                      distro = f"{name} {ver}".strip() or "Linux"
                  except Exception:
                      pass
                  return {
                      "hostname": os.uname().nodename,
                      "os_name": "Linux",
                      "os_version": os.uname().release,
                      "linux_distro": distro,
                      "platform": "64bit",
                      "hr_name": f"{distro} 64bit",
                  }

              class H(http.server.BaseHTTPRequestHandler):
                  def do_GET(self):
                      p = self.path.split("?")[0].rstrip("/")
                      if p.endswith("/quicklook"):
                          cpu = read_cpu()
                          mem = read_mem()
                          cores = os.cpu_count() or 4
                          percpu = [{"cpu_number": i, "total": cpu} for i in range(cores)]
                          body = {"cpu": cpu, "mem": mem["percent"], "swap": 0.0, "cpu_name": CPU_NAME, "percpu": percpu}
                      elif p.endswith("/percpu"):
                          cpu = read_cpu()
                          cores = os.cpu_count() or 4
                          body = [{"cpu_number": i, "total": cpu} for i in range(cores)]
                      elif p.endswith("/cpu"):
                          body = {"total": read_cpu()}
                      elif p.endswith("/mem"):
                          body = read_mem()
                      elif p.endswith("/fs"):
                          body = read_fs()
                      elif p.endswith("/sensors"):
                          body = [{"label": "cpu_thermal", "value": read_temp(), "unit": "C", "type": "temperature_core"}]
                      elif p.endswith("/load"):
                          l1, l5, l15 = os.getloadavg()
                          body = {"min1": l1, "min5": l5, "min15": l15, "cpucore": os.cpu_count() or 4}
                      elif p.endswith("/system"):
                          body = read_system()
                      else:
                          body = {"status": "ok", "host": os.uname().nodename}
                      raw = json.dumps(body).encode()
                      self.send_response(200)
                      self.send_header("Content-Type", "application/json")
                      self.send_header("Content-Length", str(len(raw)))
                      self.end_headers()
                      self.wfile.write(raw)
                  def log_message(self, *args):
                      pass

              socketserver.TCPServer.allow_reuse_address = True
              with socketserver.TCPServer(("0.0.0.0", 61208), H) as srv:
                  srv.serve_forever()
            '';
          in {
            description = "Lightweight Glances API v4 shim for rexII";
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              ExecStart = "${glancesShim}";
              Restart = "always";
              RestartSec = 3;
            };
          };
          services.dnsmasq = {
            enable = true;
            settings = {
              interface = "end0";
              bind-dynamic = true;
              no-resolv = true;
              server = [ "192.168.12.80" "192.168.12.122" ];
              dhcp-range = "192.168.14.50,192.168.14.100,12h";
              dhcp-option = [ "3,192.168.14.1" "6,192.168.12.80,192.168.12.122" ];
            };
          };
          # Self-healing Wi-Fi watchdog: recovers MT7921U / wpa_supplicant scan wedges after router reboots
          systemd.services.rexii-wifi-watchdog = {
            description = "Self-healing Wi-Fi reconnect watchdog for MT7921U";
            after = [ "NetworkManager.service" ];
            script = ''
              set -u
              export PATH="/run/current-system/sw/bin:/run/wrappers/bin:$PATH"
              GW="192.168.12.1"
              STATE="/run/rexii-wifi-failcount"

              if ping -4 -c 2 -W 2 "$GW" >/dev/null 2>&1; then
                echo 0 > "$STATE"
                exit 0
              fi

              fails=0
              [ -f "$STATE" ] && fails=$(cat "$STATE" 2>/dev/null || echo 0)
              fails=$((fails + 1))
              echo "$fails" > "$STATE"

              conn=$(nmcli -t -f NAME,TYPE con show 2>/dev/null | awk -F: '$2=="802-11-wireless"{print $1; exit}')
              [ -z "$conn" ] && conn="12AngryPeople"
              echo "rexii-wifi-watchdog: gateway $GW unreachable (fail #$fails, profile=$conn)"

              if [ "$fails" -eq 2 ]; then
                echo "rexii-wifi-watchdog: attempting nmcli reconnect to $conn"
                nmcli -w 15 con up "$conn" || true
              elif [ "$fails" -ge 3 ]; then
                echo "rexii-wifi-watchdog: hard-resetting mt7921u + wpa_supplicant + NetworkManager"
                systemctl stop wpa_supplicant.service || true
                modprobe -r mt7921u mt7921_common mt792x_usb mt792x_lib 2>/dev/null || modprobe -r mt7921u || true
                sleep 2
                modprobe mt7921u || true
                sleep 3
                systemctl start wpa_supplicant.service || true
                systemctl restart NetworkManager.service || true
                sleep 5
                nmcli -w 20 con up "$conn" || true
                echo 1 > "$STATE"
              fi
            '';
            serviceConfig = {
              Type = "oneshot";
            };
          };
          systemd.timers.rexii-wifi-watchdog = {
            description = "Check LAN gateway reachability every 60s and recover wedged Wi-Fi";
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnBootSec = "90s";
              OnUnitActiveSec = "60s";
              AccuracySec = "5s";
            };
          };

          environment.systemPackages = with pkgs; [ iw ethtool ];

          # Faster boot on H616 Cortex-A53 + microSD; disable flaky onboard uwe5622 Wi-Fi
          boot.initrd.compressor = "lz4";
          boot.blacklistedKernelModules = [ "sprdwl_ng" "uwe5622_bsp_sdio" ];
          systemd.services.NetworkManager-wait-online.enable = false;
          boot.kernelParams = [
            "console=ttyS0,115200n8"
            "console=tty1"
            "cfg80211.ieee80211_regdom=US"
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
      arcadeSystem = nixpkgs.lib.nixosSystem rec {
        inherit system;
        modules = [
          "${nixpkgs}/nixos/modules/installer/sd-card/sd-image-aarch64.nix"
          "${nixpkgs}/nixos/modules/profiles/minimal.nix"
          uwe5622-nixos.nixosModules.uwe5622
          { config = bootConfig; }
          ./arcade.nix
        ];
      };
    in
    {
      inherit system;
      nixosConfigurations = {
        rexII = nixosSystem;
        arcade = arcadeSystem;
      };
      images = {
        orangePiZero2 = nixosSystem.config.system.build.sdImage;
        arcade = arcadeSystem.config.system.build.sdImage;
      };
    };
}
