#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Build only: never install or start a scheduler. Linux x86_64 build host.
set -euo pipefail
: "${SCX_WORK:?Set SCX_WORK to a build directory}"
SCX_TOOLS=${SCX_TOOLS:-$SCX_WORK/tools}
mkdir -p "$SCX_WORK" "$SCX_TOOLS"
SCX_WORK=$(realpath "$SCX_WORK")
SCX_TOOLS=$(realpath "$SCX_TOOLS")
revision=e7b3a219617472cf78880ac424714e52c932db61
cross=$SCX_TOOLS/aarch64-linux-musl-cross
if [ ! -x "$cross/bin/aarch64-linux-musl-gcc" ]; then
    curl --fail --location --retry 3 https://musl.cc/aarch64-linux-musl-cross.tgz -o "$SCX_TOOLS/cross.tgz"
    echo "c909817856d6ceda86aa510894fa3527eac7989f0ef6e87b5721c58737a06c38  $SCX_TOOLS/cross.tgz" | sha256sum -c -
    tar -xzf "$SCX_TOOLS/cross.tgz" -C "$SCX_TOOLS"
fi
export CC_aarch64_unknown_linux_musl=$cross/bin/aarch64-linux-musl-gcc
export AR_aarch64_unknown_linux_musl=$cross/bin/aarch64-linux-musl-ar
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER=$CC_aarch64_unknown_linux_musl
export PATH="$cross/bin:$PATH"
sysroot=$cross/aarch64-linux-musl
for entry in \
    argp-standalone:argp:b931da3e7e9a999b0d9515c087488e96821845fb:argp-standalone \
    musl-fts:fts:0bde52df588e8969879a2cae51c3a4774ec62472:void-linux \
    musl-obstack:obstack:362629706cb24a68b5e02876f0250df95e2e3f8d:void-linux; do
    IFS=: read -r repo library commit owner <<< "$entry"
    if [ ! -f "$sysroot/lib/lib$library.a" ]; then
        source=$SCX_TOOLS/$repo
        git clone "https://github.com/$owner/$repo.git" "$source"
        git -C "$source" checkout --detach "$commit"
        (
            cd "$source"
            autoreconf -fi
            CC="$CC_aarch64_unknown_linux_musl" ./configure --host=aarch64-linux-musl --prefix="$sysroot" --disable-shared
            make -j"$(nproc)"
            make install
        )
    fi
done
if [ -x "$SCX_TOOLS/cargo/bin/cargo" ]; then
    export CARGO_HOME=$SCX_TOOLS/cargo RUSTUP_HOME=$SCX_TOOLS/rustup
    export PATH="$CARGO_HOME/bin:$PATH"
fi
rustup toolchain install 1.100.1 --profile minimal --target aarch64-unknown-linux-musl
export RUSTUP_TOOLCHAIN=1.100.1
export BPF_CLANG=${BPF_CLANG:-$(command -v clang)}
: "${LIBCLANG_PATH:?Set LIBCLANG_PATH to the libclang directory}"
clang_version=$("$BPF_CLANG" -dumpversion)
[ "${clang_version%%.*}" -ge 22 ] || { echo "LAVD requires Clang 22 or newer" >&2; exit 1; }
unset SCX_ALLOW_OLD_CLANG
if [ ! -e "$SCX_WORK/scx" ]; then
    git clone https://github.com/sched-ext/scx.git "$SCX_WORK/scx"
fi
[ "$(git -C "$SCX_WORK/scx" remote get-url origin)" = https://github.com/sched-ext/scx.git ]
git -C "$SCX_WORK/scx" diff --quiet
git -C "$SCX_WORK/scx" diff --cached --quiet
git -C "$SCX_WORK/scx" checkout --detach "$revision"
cd "$SCX_WORK/scx"
cargo build --locked --profile release-fast --target aarch64-unknown-linux-musl -p scx_lavd --features libbpf-rs/vendored
printf 'Built: %s\n' "$SCX_WORK/scx/target/aarch64-unknown-linux-musl/release-fast/scx_lavd"
