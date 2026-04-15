#!/usr/bin/env bash
# =============================================================================
# repack_boot.sh — Repack boot.img (and optionally vendor_boot.img) with a
#                  new kernel image. Handles Android boot header v3 (GKI).
#
# Usage:
#   ./repack_boot.sh \
#       --boot   <path/to/original/boot.img> \
#       --kernel <path/to/new/Image.gz> \
#       [--vendor-boot <path/to/original/vendor_boot.img>] \
#       [--dtb-dir     <path/to/new/dtbs/>] \
#       [--out         <output-dir>]
#
# Requires: magiskboot in PATH (or in the same dir), OR mkbootimg/unpackbootimg
# =============================================================================
set -euo pipefail

# ── Argument parsing ──────────────────────────────────────────────────────────
BOOT_IMG=""
KERNEL_IMG=""
VENDOR_BOOT_IMG=""
DTB_DIR=""
OUT_DIR="${PWD}/repacked"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --boot)         BOOT_IMG="$(realpath "$2")";         shift 2 ;;
        --kernel)       KERNEL_IMG="$(realpath "$2")";       shift 2 ;;
        --vendor-boot)  VENDOR_BOOT_IMG="$(realpath "$2")";  shift 2 ;;
        --dtb-dir)      DTB_DIR="$(realpath "$2")";          shift 2 ;;
        --out)          OUT_DIR="$(realpath "$2")";           shift 2 ;;
        *) echo "Unknown argument: $1"; exit 1 ;;
    esac
done

# ── Validate inputs ───────────────────────────────────────────────────────────
[[ -z "${BOOT_IMG}" ]]   && echo "ERROR: --boot is required"   && exit 1
[[ -z "${KERNEL_IMG}" ]] && echo "ERROR: --kernel is required" && exit 1
[[ -f "${BOOT_IMG}" ]]   || { echo "ERROR: boot.img not found: ${BOOT_IMG}";   exit 1; }
[[ -f "${KERNEL_IMG}" ]] || { echo "ERROR: kernel not found: ${KERNEL_IMG}"; exit 1; }

mkdir -p "${OUT_DIR}"

# ── Detect magiskboot ─────────────────────────────────────────────────────────
MAGISKBOOT=""
for candidate in \
    "$(dirname "$0")/magiskboot" \
    "${OUT_DIR}/magiskboot" \
    "$(command -v magiskboot 2>/dev/null)" \
    "/usr/local/bin/magiskboot"
do
    if [[ -x "${candidate}" ]]; then
        MAGISKBOOT="${candidate}"
        break
    fi
done

if [[ -z "${MAGISKBOOT}" ]]; then
    echo "[repack] magiskboot not found — attempting to download..."
    MAGISK_VER="v27.0"
    MAGISK_APK="${OUT_DIR}/magisk.apk"
    wget -q "https://github.com/topjohnwu/Magisk/releases/download/${MAGISK_VER}/Magisk-${MAGISK_VER}.apk" \
        -O "${MAGISK_APK}" || {
        echo "ERROR: Could not download magiskboot. Get it from https://github.com/topjohnwu/Magisk/releases"
        exit 1
    }
    unzip -p "${MAGISK_APK}" lib/x86_64/libmagiskboot.so > "${OUT_DIR}/magiskboot"
    chmod +x "${OUT_DIR}/magiskboot"
    rm "${MAGISK_APK}"
    MAGISKBOOT="${OUT_DIR}/magiskboot"
fi

echo "[repack] Using magiskboot: ${MAGISKBOOT}"

# ─────────────────────────────────────────────────────────────────────────────
# Repack boot.img
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo ">>> Repacking boot.img..."
BOOT_WORK="${OUT_DIR}/boot_work"
mkdir -p "${BOOT_WORK}"
cp "${BOOT_IMG}" "${BOOT_WORK}/boot.img"

pushd "${BOOT_WORK}" > /dev/null
    "${MAGISKBOOT}" unpack boot.img

    echo "[repack] Boot image components:"
    ls -lh .

    # Show header info
    if [[ -f header ]]; then
        echo "[repack] Header info:"
        cat header
    fi

    # Replace kernel (Image.gz, Image, or zImage)
    if [[ -f kernel ]]; then
        echo "[repack] Replacing kernel..."
        cp "${KERNEL_IMG}" kernel
    else
        echo "ERROR: No 'kernel' file found after unpack. Boot image format unexpected."
        exit 1
    fi

    echo "[repack] Repacking..."
    "${MAGISKBOOT}" repack boot.img

    cp new-boot.img "${OUT_DIR}/boot.img"
    echo "[repack] Output: ${OUT_DIR}/boot.img"
popd > /dev/null

rm -rf "${BOOT_WORK}"

# ─────────────────────────────────────────────────────────────────────────────
# Repack vendor_boot.img (only if --vendor-boot and --dtb-dir are provided)
# ─────────────────────────────────────────────────────────────────────────────
if [[ -n "${VENDOR_BOOT_IMG}" ]] && [[ -n "${DTB_DIR}" ]]; then
    echo ""
    echo ">>> Repacking vendor_boot.img with new DTBs..."
    VBOOT_WORK="${OUT_DIR}/vendor_boot_work"
    mkdir -p "${VBOOT_WORK}"
    cp "${VENDOR_BOOT_IMG}" "${VBOOT_WORK}/vendor_boot.img"

    pushd "${VBOOT_WORK}" > /dev/null
        "${MAGISKBOOT}" unpack vendor_boot.img

        echo "[repack] vendor_boot components:"
        ls -lh .

        # Replace dtb blob if present and new DTBs were provided
        if [[ -f dtb ]]; then
            DTB_BLOB="${VBOOT_WORK}/dtb"
            DTB_TMP="${VBOOT_WORK}/dtb.new"
            rm -f "${DTB_TMP}"

            # Concatenate all *.dtb from DTB_DIR into a temp blob
            dtb_count=0
            for dtb_file in "${DTB_DIR}"/*.dtb; do
                if [[ -f "${dtb_file}" ]]; then
                    cat "${dtb_file}" >> "${DTB_TMP}"
                    (( dtb_count++ )) || true
                fi
            done

            if [[ ${dtb_count} -gt 0 ]]; then
                echo "[repack] Replacing DTB blob with ${dtb_count} DTB(s)..."
                mv "${DTB_TMP}" "${DTB_BLOB}"
                echo "[repack] DTB blob size: $(wc -c < "${DTB_BLOB}") bytes"
            else
                echo "[repack] No .dtb files found in ${DTB_DIR} — keeping original DTB from vendor_boot"
                rm -f "${DTB_TMP}"
            fi
        else
            echo "[repack] No dtb blob in vendor_boot — skipping DTB replacement"
        fi

        "${MAGISKBOOT}" repack vendor_boot.img
        cp new-boot.img "${OUT_DIR}/vendor_boot.img"
        echo "[repack] Output: ${OUT_DIR}/vendor_boot.img"
    popd > /dev/null

    rm -rf "${VBOOT_WORK}"
elif [[ -n "${VENDOR_BOOT_IMG}" ]]; then
    echo ""
    echo "[repack] vendor_boot.img provided but no --dtb-dir — skipping vendor_boot repack"
    echo "         (If DTBs did not change, the original vendor_boot.img can be used as-is)"
fi

# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "============================================================"
echo " Repack complete!"
echo " Output:"
ls -lh "${OUT_DIR}"/*.img 2>/dev/null || echo "  (none)"
echo ""
echo " Flash commands (fastboot):"
if [[ -f "${OUT_DIR}/boot.img" ]]; then
    echo "  fastboot flash boot ${OUT_DIR}/boot.img"
fi
if [[ -f "${OUT_DIR}/vendor_boot.img" ]]; then
    echo "  fastboot flash vendor_boot ${OUT_DIR}/vendor_boot.img"
fi
echo "============================================================"
