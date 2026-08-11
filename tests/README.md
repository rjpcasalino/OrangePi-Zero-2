# Tests

On-device shell tests for verifying hardware functionality after booting the image.

## Requirements

Run as **root** (or with `sudo`) on the board itself.

```sh
sudo bash tests/run-tests.sh
```

Pass `--verbose` to see failure details inline:

```sh
sudo bash tests/run-tests.sh --verbose
```

## What is tested

| Section | What it checks |
|---|---|
| **USB Controllers** | `ehci-platform` / `ohci-platform` drivers loaded; `lsusb` enumerates devices; host controllers visible in `/sys/class/usb_host` |
| **HDMI / DRM** | `/dev/dri/card*` device present; Allwinner DRM module loaded; HDMI connector status via `/sys/class/drm` |
| **Framebuffer** | `/dev/fb*` legacy framebuffer device (informational — DRM-only pipelines may skip this) |
| **Networking** | Wi-Fi (`wlan*`) interface present; Ethernet interface detected |
| **SSH** | `sshd` service active; port 22 listening |

## Interpreting results

* **PASS** — the check succeeded.
* **FAIL** — the check failed; follow the hint printed on screen and re-run with `--verbose`.
* **SKIP** — the check was skipped because a prerequisite is not met (e.g. no HDMI monitor connected, no USB device plugged in). SKIPs do not cause the script to exit non-zero.

## Typical workflow

1. Build and flash the image.
2. Boot the board (serial cable recommended for first boot).
3. Copy the repo to the board over SSH or embed it in the image.
4. Run the test suite and address any FAILs.
