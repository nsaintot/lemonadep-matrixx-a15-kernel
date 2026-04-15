# OnePlus 9 Pro (lemonadep) — Custom matrixx rom (A15) kernel build

Custom kernel for the **OnePlus 9 Pro (SM8350 / Lahaina)** based on the
[Matrixx 15.0](https://github.com/Matrixx-Devices/android_kernel_oneplus_sm8350) source,
with two missing additions from the custom rom kernel build:

- **WireGuard** — in-kernel VPN tunnel (backported via
  [wireguard-linux-compat](https://git.zx2c4.com/wireguard-linux-compat) for Linux 5.4)
- **SukiSU-Ultra v4.1.2** — KernelSU fork with built-in
  [SusFS](https://github.com/SukiSU-Ultra/SukiSU-Ultra) root-hiding support
  (non-GKI manual-hook build, no kprobes required)

> **Tested and working** on OxygenOS / Matrixx ROM, boot header v3
> (`boot.img` + `vendor_boot.img`).

---

## Download pre-built images

Grab the latest `boot.img` and `vendor_boot.img` from the
[Releases](../../releases/latest) page and flash with fastboot:

```bash
fastboot flash boot        boot.img
fastboot flash vendor_boot vendor_boot.img
fastboot reboot
```

> These images are built on top of **Matrixx-v11.4.0-Official-lemonadep-Gapps-20250501-1819**.
> You must be running that exact ROM build for the images to be compatible.
> Download it from the official Matrixx SourceForge page:
> <https://sourceforge.net/projects/projectmatrixx/files/Android-15/lemonadep/>

---

## Build from source

### Requirements

- **Linux x86\_64 host** with Docker installed
- Git, bash

> **macOS users — important warning**
>
> The build **might fail** on a macOS host because macOS uses a
> case-insensitive filesystem by default.

### Get the stock boot images

You need the **Matrixx OS 15.0 `boot.img` and `vendor_boot.img`** for lemonadep
as the base to repack against.  Download the zip from SourceForge and extract them:

```
https://sourceforge.net/projects/projectmatrixx/files/Android-15/lemonadep/
```

```bash
unzip Matrixx-v11.4.0-Official-lemonadep-Gapps-20250501-1819.zip boot.img vendor_boot.img
```

### Clone and build

```bash
git clone https://github.com/<your-org>/<this-repo>.git
cd <this-repo>

# WireGuard only
./build.sh

# WireGuard + SukiSU-Ultra (KSU + SusFS)
./build.sh --susfs

# Build and repack boot images in one step
./build.sh --susfs \
           --boot        /path/to/stock/boot.img \
           --vendor-boot /path/to/stock/vendor_boot.img
```

The first run builds the Docker image automatically (Ubuntu 20.04 +
Clang 12 + aarch64 cross-toolchain).  Subsequent runs reuse it unless
you pass `--rebuild-image`.

Output lands in `out/`:

| Path | Contents |
|---|---|
| `out/artifacts/Image.gz` | Kernel image |
| `out/artifacts/dtbs/` | Device tree blobs |
| `out/repacked/boot.img` | Ready to flash |
| `out/repacked/vendor_boot.img` | Ready to flash |

### Options

```
--susfs              Enable SukiSU-Ultra (KSU + SusFS)
--no-wireguard       Skip WireGuard
--boot <file>        Stock boot.img to repack
--vendor-boot <file> Stock vendor_boot.img to repack
--jobs <n>           Parallel jobs (default: all cores)
--rebuild-image      Force rebuild the Docker image
```

---

## What was changed

| Component | Source | Change |
|---|---|---|
| Kernel base | Matrixx-Devices/android_kernel_oneplus_sm8350 @ 15.0 | None — unmodified |
| WireGuard | wireguard-linux-compat (latest) | Added `net/wireguard/` in-tree |
| SukiSU-Ultra | SukiSU-Ultra/SukiSU-Ultra @ **v4.1.2** | Added `drivers/kernelsu/` via upstream `setup.sh` |
| Kernel config | `vendor/lahaina-qgki_defconfig` | `CONFIG_WIREGUARD=y`, `CONFIG_KSU=y`, `CONFIG_KSU_MANUAL_HOOK=y` |

