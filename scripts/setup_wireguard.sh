#!/usr/bin/env bash
# =============================================================================
# setup_wireguard.sh — Integrate WireGuard into a Linux 5.4 Android kernel
#
# Strategy: clone wireguard-linux-compat, copy its src/ tree into net/wireguard/
# with the compat shims (compat.h + compat/) that make it build on 5.4.
# Then hook it into net/Kconfig and net/Makefile.
# =============================================================================
set -euo pipefail

KERNEL_DIR="${KERNEL_DIR:-/kernel}"
WG_COMPAT_REPO="https://git.zx2c4.com/wireguard-linux-compat"
WG_DEST="${KERNEL_DIR}/net/wireguard"
WORK_DIR="/tmp/wireguard-linux-compat"

echo "[WireGuard] Integrating wireguard-linux-compat into ${KERNEL_DIR}"

# ── 1. Clone wireguard-linux-compat ──────────────────────────────────────────
if [[ -d "${WORK_DIR}" ]]; then
    echo "[WireGuard] Reusing cached clone at ${WORK_DIR}"
else
    git clone --depth=1 "${WG_COMPAT_REPO}" "${WORK_DIR}"
fi

# ── 2. Copy WireGuard source into net/wireguard/ ──────────────────────────────
if [[ -d "${WG_DEST}" ]]; then
    echo "[WireGuard] net/wireguard already exists — skipping copy"
else
    echo "[WireGuard] Copying source to ${WG_DEST}"
    cp -r "${WORK_DIR}/src" "${WG_DEST}"
fi

# ── 3. Write Kconfig (5.4-compatible, compat layer provides the crypto) ───────
cat > "${WG_DEST}/Kconfig" << 'EOF'
# SPDX-License-Identifier: GPL-2.0
#
# WireGuard — integrated via wireguard-linux-compat for kernel 5.4
#
config WIREGUARD
	tristate "WireGuard secure network tunnel"
	depends on NET && INET
	depends on IPV6 || !IPV6
	select NET_UDP_TUNNEL
	select DST_CACHE
	select CRYPTO
	help
	  WireGuard is a fast, modern, secure VPN tunnel.
	  The compat layer bundles its own Curve25519/ChaCha20/Poly1305/BLAKE2s
	  implementations, so no extra crypto selects are needed on 5.4.

	  To compile as a module, choose M.  The module will be wireguard.ko.

config WIREGUARD_DEBUG
	bool "WireGuard debugging checks and verbose messages"
	depends on WIREGUARD
	help
	  Enables extra sanity checks and debug printk()s. Only for development.
EOF

# ── 4. Write Makefile ─────────────────────────────────────────────────────────
# The wireguard-linux-compat src/ already has a Makefile, but it may reference
# $(src) or $(M) for out-of-tree builds. Rewrite it for in-tree.
cat > "${WG_DEST}/Makefile" << 'EOF'
# SPDX-License-Identifier: GPL-2.0
#
# WireGuard kernel module — in-tree build via wireguard-linux-compat
#
wireguard-y := \
	device.o \
	noise.o \
	peer.o \
	timers.o \
	queueing.o \
	send.o \
	receive.o \
	socket.o \
	peerlookup.o \
	allowedips.o \
	ratelimiter.o \
	cookie.o \
	netlink.o

obj-$(CONFIG_WIREGUARD) := wireguard.o
EOF

# ── 5. Hook into net/Kconfig ──────────────────────────────────────────────────
NET_KCONFIG="${KERNEL_DIR}/net/Kconfig"
if grep -q 'wireguard/Kconfig' "${NET_KCONFIG}"; then
    echo "[WireGuard] net/Kconfig already patched"
else
    echo "[WireGuard] Patching net/Kconfig"
    # Insert after the first 'if NET' block opens, before 'source "net/socket.c"'
    # A safe anchor: insert right before "source "net/ipv4/Kconfig""
    sed -i '/^source "net\/ipv4\/Kconfig"/i source "net/wireguard/Kconfig"\n' \
        "${NET_KCONFIG}"
fi

# ── 6. Hook into net/Makefile ─────────────────────────────────────────────────
NET_MAKEFILE="${KERNEL_DIR}/net/Makefile"
if grep -q 'wireguard' "${NET_MAKEFILE}"; then
    echo "[WireGuard] net/Makefile already patched"
else
    echo "[WireGuard] Patching net/Makefile"
    # Append at end — safe for any ordering
    echo 'obj-$(CONFIG_WIREGUARD) += wireguard/' >> "${NET_MAKEFILE}"
fi

# ── 7. Enable in out-of-tree .config (applied later by build_kernel.sh) ───────
echo "[WireGuard] Done — CONFIG_WIREGUARD will be enabled during defconfig merge"
