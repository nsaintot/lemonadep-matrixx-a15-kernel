FROM ubuntu:20.04

ENV DEBIAN_FRONTEND=noninteractive
ENV TZ=UTC

# Base build dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    git curl wget ca-certificates gnupg lsb-release \
    build-essential flex bison bc cpio kmod \
    libssl-dev libelf-dev libncurses-dev \
    python3 python3-pip python3-setuptools \
    zip unzip rsync \
    && rm -rf /var/lib/apt/lists/*

# Install LLVM/Clang 12 from official LLVM apt repo
RUN wget -qO- https://apt.llvm.org/llvm-snapshot.gpg.key | apt-key add - && \
    echo "deb http://apt.llvm.org/focal/ llvm-toolchain-focal-12 main" \
        > /etc/apt/sources.list.d/llvm.list && \
    apt-get update && apt-get install -y --no-install-recommends \
        clang-12 lld-12 llvm-12 \
    && rm -rf /var/lib/apt/lists/*

# Install aarch64 cross-compile toolchain
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc-aarch64-linux-gnu \
    binutils-aarch64-linux-gnu \
    && rm -rf /var/lib/apt/lists/*

# Symlink LLVM tools to unversioned names
RUN ln -sf /usr/bin/clang-12          /usr/local/bin/clang   && \
    ln -sf /usr/bin/clang++-12        /usr/local/bin/clang++ && \
    ln -sf /usr/bin/ld.lld-12         /usr/local/bin/ld.lld  && \
    ln -sf /usr/bin/llvm-ar-12        /usr/local/bin/llvm-ar && \
    ln -sf /usr/bin/llvm-nm-12        /usr/local/bin/llvm-nm && \
    ln -sf /usr/bin/llvm-objcopy-12   /usr/local/bin/llvm-objcopy && \
    ln -sf /usr/bin/llvm-objdump-12   /usr/local/bin/llvm-objdump && \
    ln -sf /usr/bin/llvm-strip-12     /usr/local/bin/llvm-strip && \
    ln -sf /usr/bin/llvm-readelf-12   /usr/local/bin/llvm-readelf && \
    ln -sf /usr/bin/llvm-size-12      /usr/local/bin/llvm-size

# Download magiskboot (static x86_64 binary) for boot image repacking
# Using a pinned Magisk release for reproducibility
ARG MAGISK_VERSION=v27.0
RUN wget -q "https://github.com/topjohnwu/Magisk/releases/download/${MAGISK_VERSION}/Magisk-${MAGISK_VERSION}.apk" \
        -O /tmp/magisk.apk && \
    unzip -p /tmp/magisk.apk lib/x86_64/libmagiskboot.so > /usr/local/bin/magiskboot && \
    chmod +x /usr/local/bin/magiskboot && \
    rm /tmp/magisk.apk

# Install AOSP mkbootimg (Python, supports boot header v3)
RUN pip3 install --quiet \
    https://android.googlesource.com/platform/system/tools/mkbootimg/+archive/refs/heads/master.tar.gz \
    2>/dev/null || pip3 install --quiet mkbootimg || true

WORKDIR /build

CMD ["/bin/bash"]
