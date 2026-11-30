# LAVD in KazeTune

The LAVD section starts a manual session for the current boot. It never writes
a boot service or starts from a profile, import, app launch, or refresh. Start
temporarily disables BORE; normal exit, Stop, and a child-process crash restore
the previous BORE enable value. Existing BORE persistence settings are retained.

An active scheduler owned by another tool blocks Start. Stop checks the root
supervisor command line or the payload executable and PID start time before
signalling it. Logs are stored in `/data/adb/kazetune-lavd/lavd.log`. The kernel
must support sched_ext and expose `/sys/kernel/btf/vmlinux`; the included payload
targets ARM64. Runtime attachment still needs testing on the target kernel.

## Build

GitHub's **Build Manager** workflow builds the payload once, then packages it in
each manager variant. No additional signing secrets are needed for LAVD. Keep
using the manager's existing signing keystore and kernel certificate pin.

For a manual build on a Linux x86_64 build server, install Clang 22 or newer, matching libclang,
libelf and zlib development files, pkg-config, autoconf, automake, libtool, make,
GCC/G++, flex, bison, curl, Git, and rustup. Then run:

```sh
export SCX_WORK=/absolute/path/to/lavd-build
export LIBCLANG_PATH=/absolute/path/to/libclang-directory
bash tools/build-lavd.sh
./gradlew assembleRelease \
  -PLAVD_BINARY="$SCX_WORK/scx/target/aarch64-unknown-linux-musl/release-fast/scx_lavd"
```

Run these commands from `manager`. `BPF_CLANG` can select a specific Clang;
`SCX_TOOLS` can select an existing musl cross toolchain directory. Without
`LAVD_BINARY`, the APK builds normally and reports that the LAVD payload is
absent. The Gradle task validates the ELF architecture and generates its SHA-256
manifest. The manager checks the digest again before installation.

The builder uses unmodified GPL-2.0 scx sources at
[`e7b3a219617472cf78880ac424714e52c932db61` (v1.1.4)](https://github.com/sched-ext/scx/tree/e7b3a219617472cf78880ac424714e52c932db61).
GitHub Actions pins AOSP Clang r596125 at prebuilt repository commit
`29182889399818f97baa65ea238c80e8117981eb`. The script pins Rust 1.100.1, the cross-toolchain archive digest, and source
revisions for argp, fts, and obstack. Keep this source information and the
upstream licensing information with redistributed payloads.

## Launcher regression checks

Run on the build server, without loading a scheduler or changing its kernel:

```sh
cc -Wall -Wextra -Werror tools/tests/lavd-fixture.c -o /tmp/lavd-fixture
python3 tools/tests/test-lavd.py /tmp/lavd-fixture
```

The fixture simulates scheduler registration in a temporary directory. It tests
startup, stop, BORE restoration from both initial states, startup failure, child
crash, duplicate start, external scheduler protection, and stale/PID reuse.
