#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# Orange Pi Zero 2 — on-device hardware test suite
# Run this script on the board after booting the NixOS image.
#
# Usage:
#   sudo bash tests/run-tests.sh [--verbose]
#
# Exit code: 0 = all tests passed, non-zero = one or more failures
# ---------------------------------------------------------------------------
set -euo pipefail

VERBOSE=0
[[ "${1:-}" == "--verbose" ]] && VERBOSE=1

PASS=0
FAIL=0
SKIP=0

# ── helpers ────────────────────────────────────────────────────────────────
green() { printf '\033[0;32m%s\033[0m\n' "$*"; }
red()   { printf '\033[0;31m%s\033[0m\n' "$*"; }
yellow(){ printf '\033[0;33m%s\033[0m\n' "$*"; }

pass() { PASS=$((PASS+1)); green  "  [PASS] $1"; }
fail() { FAIL=$((FAIL+1)); red    "  [FAIL] $1"; [[ $VERBOSE -eq 1 ]] && echo "         → $2" || true; }
skip() { SKIP=$((SKIP+1)); yellow "  [SKIP] $1 ($2)"; }

section() { echo; echo "── $* ──────────────────────────────────────────"; }

# ── USB ────────────────────────────────────────────────────────────────────
section "USB Controllers"

for ctrl in ehci-platform ohci-platform; do
  if find /sys/bus/platform/drivers/ -maxdepth 1 -name "$ctrl" | grep -q .; then
    pass "$ctrl driver loaded"
  else
    fail "$ctrl driver not found" "check dmesg | grep -i usb"
  fi
done

USB_DEVS=$(lsusb 2>/dev/null | wc -l)
if [[ $USB_DEVS -gt 0 ]]; then
  pass "lsusb reports $USB_DEVS USB device(s)"
else
  skip "lsusb shows no devices" "nothing plugged in — plug a USB device and re-run"
fi

# Check each EHCI/OHCI instance shows up in sysfs
for i in 0 1 2 3; do
  found=0
  for base in /sys/bus/platform/devices; do
    ls "$base" 2>/dev/null | grep -qE "^[0-9a-f]+\.ehci" && found=1
    ls "$base" 2>/dev/null | grep -qE "^[0-9a-f]+\.ohci" && found=1
  done
  # Simpler: look via /sys/class/usb_host
  if ls /sys/class/usb_host/ 2>/dev/null | grep -q .; then
    pass "USB host controller(s) visible in /sys/class/usb_host"
    break
  fi
done

# ── HDMI / DRM ─────────────────────────────────────────────────────────────
# NOTE: The H616 base DTB for OrangePi Zero 2 does not yet expose the HDMI
# pipeline node labels needed for a DT overlay (&de, &hdmi, &tcon_top, etc.).
# HDMI is being brought up via a mainline DTS patch; until that lands these
# checks may report SKIP rather than PASS.
section "HDMI / DRM"

if ls /dev/dri/card* &>/dev/null; then
  CARD=$(ls /dev/dri/card* | head -1)
  pass "DRM device found: $CARD"
else
  skip "No DRM card device found" "HDMI DT overlay not yet applied — see flake.nix notes"
fi

if ls /dev/dri/renderD* &>/dev/null; then
  pass "DRM render node found"
else
  skip "No DRM render node" "expected for display-only pipelines"
fi

# Check that the sun4i/sun50i DRM driver is loaded
if lsmod 2>/dev/null | grep -qE 'sun4i_drm|sun8i_drm|sun50i'; then
  pass "Allwinner DRM driver module loaded"
elif grep -qr 'sun4i\|sun50i' /sys/module 2>/dev/null; then
  pass "Allwinner DRM built-in and active"
else
  skip "Allwinner DRM driver not detected" "will activate once HDMI DT patch is applied"
fi

# Check HDMI connector status
CONNECTOR_STATUS=""
if [[ -d /sys/class/drm ]]; then
  for connector in /sys/class/drm/card*-HDMI-A-*; do
    [[ -f "$connector/status" ]] && CONNECTOR_STATUS=$(cat "$connector/status") && break
  done
fi

if [[ "$CONNECTOR_STATUS" == "connected" ]]; then
  pass "HDMI connector: connected"
elif [[ "$CONNECTOR_STATUS" == "disconnected" ]]; then
  skip "HDMI connector: disconnected" "plug in an HDMI monitor and re-run"
elif [[ -n "$CONNECTOR_STATUS" ]]; then
  pass "HDMI connector status: $CONNECTOR_STATUS"
else
  skip "HDMI connector sysfs entry not found" "no DT overlay applied yet — expected until HDMI DTS patch lands"
fi

# ── Framebuffer ─────────────────────────────────────────────────────────────
section "Framebuffer"

if ls /dev/fb* &>/dev/null; then
  pass "Framebuffer device found: $(ls /dev/fb*)"
else
  skip "No /dev/fb* device" "DRM-only drivers may not create a legacy fbdev"
fi

# ── Networking ──────────────────────────────────────────────────────────────
section "Networking"

if ip link show 2>/dev/null | grep -qE 'wlan|wlp'; then
  WLAN=$(ip link show 2>/dev/null | grep -Eo 'wlan[0-9]+|wlp[^ :]+' | head -1)
  pass "Wi-Fi interface found: $WLAN"
else
  fail "No Wi-Fi interface found" "check dmesg | grep -i sprd"
fi

if ip link show eth0 &>/dev/null || ip link show | grep -qE 'eth[0-9]'; then
  pass "Ethernet interface detected"
else
  skip "No Ethernet interface" "device may not be cabled"
fi

# ── SSH ──────────────────────────────────────────────────────────────────────
section "SSH"

if systemctl is-active --quiet sshd 2>/dev/null; then
  pass "sshd is running"
elif systemctl is-active --quiet ssh 2>/dev/null; then
  pass "ssh service is running"
else
  fail "SSH daemon not running" "systemctl status sshd"
fi

if ss -tlnp 2>/dev/null | grep -q ':22 '; then
  pass "Port 22 is listening"
else
  fail "Port 22 not listening" "check sshd config"
fi

# ── Summary ──────────────────────────────────────────────────────────────────
echo
echo "════════════════════════════════════════════════"
echo "  Results:  PASS=$PASS  FAIL=$FAIL  SKIP=$SKIP"
echo "════════════════════════════════════════════════"

if [[ $FAIL -gt 0 ]]; then
  red "One or more tests FAILED — see output above."
  exit 1
fi
green "All tests passed (skips are informational)."
exit 0
