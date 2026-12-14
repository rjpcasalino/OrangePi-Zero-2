# CHAT CONTEXT: NixOS on Orange Pi Zero 2 (Allwinner H616)

## Project Goal
Cross-compile and successfully boot a declarative NixOS SD card image for the Orange Pi Zero 2 from an x86_64-linux host.

## Hardware & Debugging Setup
*   **Board:** Orange Pi Zero 2 (Allwinner H616 SoC).
*   **Initial Issue:** Blind boot (blank HDMI, solid red LED).
*   **Power:** USB-C power from PC caused `sunxi-mmc` SD card controller I/O errors and read-only filesystem remounts due to brownouts. Fixed by using a dedicated 5V/3A wall adapter.
*   **Serial Debugging:** Connected 3.3V USB-to-TTL serial adapter to the 3-pin debug header (GND->GND, TX->RX, RX->TX). Required baud rate: `115200`.

## NixOS Configuration Fixes
1.  **User Authentication:** The `minimal.nix` profile locks the root password. Added declarative passwords in `flake.nix` (`users.users.root.initialPassword = "nixos";` and `users.users.rjpcasalino.initialPassword = "nixos";`).
2.  **HDMI/Console Output:** Added `boot.kernelParams = [ "console=tty1" "console=ttyS0,115200n8" ];` to force framebuffer and serial logging.

## Wi-Fi Driver Integration (The Hard Part)
*   **Issue:** The Orange Pi Zero 2 uses an AW859A (Unisoc UWE5622) combo chip, which lacks mainline Linux drivers.
*   **Solution:** Integrated an out-of-tree Armbian patch via the `misuzu/uwe5622-nixos` flake overlay.
*   **Obstacle 1 (Nixpkgs Deprecation):** The upstream repository used `extraStructuredConfig`, which caused evaluation failures in `nixos-unstable`. 
    *   *Fix:* Cloned the overlay locally and used `sed` to patch `overlay.nix`, changing `extraStructuredConfig` to `structuredExtraConfig`.
*   **Obstacle 2 (Overlay Scoping):** The overlay was not applying to the cross-compiled package set. 
    *   *Fix:* Applied the overlay directly to the `pkgs` definition in the flake: `pkgs = nixpkgs.legacyPackages.x86_64-linux.pkgsCross.aarch64-multiplatform.extend uwe5622-nixos.overlays.default;`
*   **Kernel Config:** Swapped standard kernel to the patched 6.12 kernel: `boot.kernelPackages = pkgs.linuxPackages_6_12_uwe5622_sunxi;`, and loaded required modules (`sprdwl_ng`, `sprdbt_tty`) and firmware (`uwe5622-firmware`).

## Building the Image

Cross-compile from an x86\_64-linux host (requires Nix with flakes and `binfmt_misc` / `qemu-aarch64-static` support):

```sh
# Clone the uwe5622-nixos overlay into the repo directory first:
git clone https://github.com/misuzu/uwe5622-nixos uwe5622-nixos
cp uwe5622-nixos-overlay.nix uwe5622-nixos/overlay.nix   # apply local patch

# Build the SD image (may take a long time on first build):
nix build .#images.orangePiZero2 --extra-experimental-features 'nix-command flakes'

# Flash to SD card (replace /dev/sdX with your card):
zstd -d result/sd-image/*.img.zst -o /tmp/orangepi.img
sudo dd if=/tmp/orangepi.img of=/dev/sdX bs=4M status=progress conv=fsync
```

## Running the Test Suite

After booting the image, copy the `tests/` directory to the board (or clone the repo) and run:

```sh
sudo bash tests/run-tests.sh
# or with verbose failure output:
sudo bash tests/run-tests.sh --verbose
```

See [`tests/README.md`](tests/README.md) for details on what each test checks.

## Final Network Setup
*   Wi-Fi interface initialized and successfully scanned SSIDs via NetworkManager.
*   Ran `sudo nmtui` temporarily, and permanently added the user to the `networkmanager` group (`extraGroups = [ "wheel" "networkmanager" ];`) for future passwordless control.

## Connect
`nix-shell -p picocom --run "sudo picocom -b 115200 /dev/ttyUSB0"`


## Dec 2026 Updates
*   **Upstream `uwe5622-nixos` (No Kernel Patches Required):** Updated `flake.nix` to consume `github:misuzu/uwe5622-nixos` directly via `uwe5622-nixos.nixosModules.uwe5622` (no local clone or `overlay.nix` patch needed; builds as an out-of-tree module against standard `pkgs.linuxPackages_6_12`).
*   **Gigabit Ethernet (`RTL8211F`) TX Fix:** Mainline `sun50i-h616-orangepi-zero2.dtb` sets `phy-mode = "rgmii"` with `allwinner,tx-delay-ps = <700>`, which causes 100% TX packet loss on boards with the `RTL8211F` Gigabit PHY (RX works, TX is dead). Added the `sun50i-h616-orangepi-zero2-emac-rgmii-id.dtbo` device-tree overlay in `flake.nix` (`phy-mode = "rgmii-id"`, `allwinner,tx-delay-ps = <0>`, `allwinner,rx-delay-ps = <0>`) so the PHY applies its internal 2ns delays cleanly.
*   **Faster Boot:** Enabled `boot.initrd.compressor = "lz4"` and `boot.initrd.systemd.enable = true`.
