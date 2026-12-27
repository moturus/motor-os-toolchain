# Motor OS toolchain

`build-toolchain.sh` builds one release of the Motor OS toolchain from the
moturus forks of Rust (with its LLVM and Cargo gitlinks) and mlibc, and
packages it as two archives. A release is named like Rust's own toolchains,
by the target and the Rust version it is based on:
`x86_64-unknown-motor-1.101.0`. That name is what rustup and the Motor OS
checkout know it by. A beta is `x86_64-unknown-motor-1.101.0-beta`; a third
release of the same Rust version, after a Motor-side change, is
`x86_64-unknown-motor-1.101.0-3`. A published release never changes.

The toolchain consists of:

- the Linux-host cross toolchain: rustc, rustdoc, Cargo, Clippy, rustfmt,
  rust-analyzer with its proc-macro server, the host and Motor standard
  libraries, `rust-src`, Clang and LLD with the LLVM tools Motor OS builds
  use, and the C/C++ cross sysroot (mlibc, libc++, libc++abi, libunwind,
  compiler-rt builtins, and the `moto-rt-cabi` shim) with its compiler
  wrappers; its archive also carries standalone `tools/` binaries (`imager`,
  host `lorry`, and the release PVH `kloader` ELF) at archive top level, which
  `install.sh` does not install;
- the native toolchain, which runs inside Motor OS: rustc, rustfmt,
  clippy-driver, rust-analyzer, Clang, LLD, and the LLVM tools, with their
  launchers, headers, libraries, Rust sources, and configuration; Lorry,
  packager, gix, jj, mdbg, Helix, rlc, sed, Lua, QuickJS, Javy/Wasmi, Wasmtime,
  and the documentation site, plus the Linux-host imager. Its archive also
  carries what the standard Motor OS image takes from outside the Motor OS
  repository: mlibc's configuration, ripgrep, tar, and zstd.

The build recipes of all of these are in this repository. Motor OS supplies
only sources: Lorry, packager, mdbg, the imager, kloader (with the kernel),
the documentation site, and the configuration defaults. The build clones it
alongside the compiler sources;
`--motor-os PATH` copies the working tree of an existing Motor OS checkout
instead, including its uncommitted changes. The other development programs
come from repositories and upstream releases of their own. For a local jj port,
run `./build-toolchain.sh --dev --jj ../jj`. This copies the working tree,
including uncommitted changes, into the build directory.
Use `./build-toolchain.sh --motor-os ../motor-os --javy ../javy` to build the
named release from both local working trees.
See "The development programs" below. Runtime crates remain published dependencies
unless explicitly overridden; see "The Motor runtime crates" below.

## Building

On Ubuntu 24.04 or 26.04:

```sh
git clone https://github.com/moturus/motor-os-toolchain.git
cd motor-os-toolchain
./build-toolchain.sh --provision --install
```

`--provision` installs missing host packages with `sudo` (clang, cmake,
ninja, meson, and the rest of `PACKAGES` in the script) and rustup, before
anything is built; leave it out once the host is set up. The rustup it
installs has no toolchain: `--provision` does not install the Motor toolchain.

`--install` installs the Linux-host toolchain when the build is done, the way
"The archives" below describes: it unpacks the archive it has just written
and runs the `install.sh` inside, which links the toolchain into rustup. It
needs rustup, and a build that cannot find it stops before it starts. Without
`--install`, the build only writes the archives.

Every run builds everything from nothing. It fetches the heads of the branches
that `versions.sh` names (shallow clones of the Rust fork with the submodules
bootstrap needs, of mlibc, Motor OS, motor-os-tar, and the development
programs) and the upstream releases into `build/`, builds there,
writes the two archives and a checksum file for each next to the checkout,
and removes `build/`:

```text
../motor-toolchain-x86_64-unknown-motor-1.101.0-2-x86_64-linux.tar.zst
../motor-toolchain-x86_64-unknown-motor-1.101.0-2-x86_64-linux.tar.zst.sha256
../motor-toolchain-x86_64-unknown-motor-1.101.0-2.tar.zst
../motor-toolchain-x86_64-unknown-motor-1.101.0-2.tar.zst.sha256
```

A build replaces earlier archives of the same name there. With this checkout
beside a Motor OS checkout, the native archive is where the Motor OS build
looks for it.

A failed build leaves `build/` for inspection, and the next run deletes it
and starts over. The build uses the network for the sources, Rust's Stage 0
compiler, and the crates the build locks; Rust bootstrap runs Cargo with
`--locked`, so a lockfile that does not match its manifests fails the build.
The development programs build after the compilers, with the new host
toolchain's Cargo and compilers run directly from its directory. This stage
needs no rustup selection, previously installed Motor compiler, native
archive, image construction, or VM. The build runs no script of Motor OS and
writes nothing into a Motor OS checkout: with `--motor-os`, the checkout is
only read, and its copy is built under `build/` like everything else.
Only one build may run in a checkout at a time.

## The archives

Each archive holds one directory named like it, the way Rust's tarballs do.
GNU tar writes them, with zstd, using the options that make its output what
Motor OS's `tar` writes, byte for byte: GNU long-name records, members sorted
by name, no times or owners, and modes reduced to executable or not. GNU tar
on Linux and `tar` on Motor OS read each other's archives. Both release
archives use level 3 of the Linux `libexec/motor-zstd`. The builder compiles it
and Motor's encoder from the same motor-os-tar checkout and Cargo.lock. For an
older host installation, local repackaging builds the encoder offline from
the tar dependency in the Motor OS packager's Cargo.lock.

| Archive | Contents | Used by |
|---|---|---|
| `motor-toolchain-<name>-x86_64-linux.tar.zst` | `install.sh`, `toolchain/` (the Linux-host toolchain), and `tools/` (`imager`, host `lorry`, and `kloader`, not installed by `install.sh`) | Linux cross builds: the Motor OS repository, programs built beside it, third parties |
| `motor-toolchain-<name>.tar.zst` | `install.sh`, the native toolchain files in `images/`, and the build record `motor-inputs-v1` | the Motor OS imager on Linux, and a user of a running Motor OS VM |

The host installer looks for rustup on `PATH`, then in `$CARGO_HOME/bin`
(normally `~/.cargo/bin`). To install rustup without selecting a default
and load it into the current shell, run

```sh
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs |
  sh -s -- -y --default-toolchain none
. "$HOME/.cargo/env"
```

The examples below use release `x86_64-unknown-motor-1.101.0-2`; substitute
the name of the release you built throughout. On Linux, extraction with
GNU tar requires `zstd` on `PATH`.

A build with `--install` has done the following already. To install by hand
after a build without it, start in the `motor-os-toolchain` checkout and
change to its parent directory, where the build wrote the archives. Verify
and install the Linux-host archive there:

```sh
cd ..
sha256sum -c motor-toolchain-x86_64-unknown-motor-1.101.0-2-x86_64-linux.tar.zst.sha256
tar -xaf motor-toolchain-x86_64-unknown-motor-1.101.0-2-x86_64-linux.tar.zst
motor-toolchain-x86_64-unknown-motor-1.101.0-2-x86_64-linux/install.sh
```

If you obtained the archives separately, start in the directory containing
the Linux-host archive and its checksum file, and omit `cd ..`.

`install.sh` copies `toolchain/` (and not `tools/`) to
`~/.local/share/motor/toolchains/<name>`, or the directory given with
`--prefix DIR`, replacing an earlier installation there, and runs
`rustup toolchain link <name> <directory>`. The unpacked archive can be
deleted afterwards. A `rust-toolchain.toml` with
`channel = "x86_64-unknown-motor-1.101.0-2"` then selects it.

The installer links the same directory a second time under the target's name
alone, `x86_64-unknown-motor`. That name always selects the Motor toolchain
that was installed last, release or local build. Repositories that follow
the current toolchain name it in their `rust-toolchain.toml`: Motor OS and
[gix](https://github.com/moturus/gix) do.

The native archive is a separate file on the Linux build host; installing
the Linux-host archive does not transfer it into a VM. First copy
`motor-toolchain-x86_64-unknown-motor-1.101.0-2.tar.zst` from the build output
directory into `/user/` in the Motor OS VM using your file-transfer setup.
Then run the following commands inside the VM as Interactive. The native
`install.sh` installs commands in `/user/bin/dev` and libraries in `/user/lib`:

```sh
mkdir /user/toolchain
cd /user/toolchain
tar -x -f /user/motor-toolchain-x86_64-unknown-motor-1.101.0-2.tar.zst
motor-toolchain-x86_64-unknown-motor-1.101.0-2/install.sh
```

Use an empty extraction directory; if `/user/toolchain` already exists,
choose another directory for the first two commands.

It replaces the owned library trees, installs commands through temporary
files, and adds examples in `/none/dev/hello-world`. Existing configuration
and examples are preserved. Programs receive mode `rwxrwxr-x` and library
data `rwxrw-r--`; None can use the toolchain but cannot modify it. mlibc's
configuration stays in the image's `/system/cfg/libc`. Existing directory modes
are preserved; newly installed examples use `rwxrw-rw-` for data files.

The installer adds `/user/bin/dev` once to the console and SSH PATH settings
and asks for a reboot. `/user/cfg/cargo/config.toml` supplies shared C/C++
target defaults for Cargo and Lorry. Reinstallation preserves that file.

`make toolchain-archive BUILD=release` in Motor OS reuses the native archive
when its payloads match. For Lorry, packager, mdbg, and the Linux imager,
`motor-inputs-v1` records the build-input digest alongside the executable
digest. This lets the same sources built in a different directory reuse the
released executable. Custom compiler overrides and archives without a matching
record use the executable bytes for comparison.

When a payload changes, Motor OS uses `toolchain_package` from this checkout
to build an updated archive under its own `build/` directory.

## The development and image programs

The build fetches every source in its first stage and builds the programs in
stage 12, after the compilers. Each program is staged as an overlay of the
native archive. The `rg` and `tar` overlays are for the standard image, like
`libc`: Motor OS puts them into the image it builds, and the VM installer,
which installs development commands and libraries, skips them.

| Overlay | Programs and files | Source |
|---|---|---|
| `motor` | Lorry, mdbg, the Linux-host imager, the documentation site, launchers, and configuration defaults | Motor OS: `src/bin/lorry`, `src/sys/tools/mdbg`, `src/imager`, `img_files/motor-toolchain` |
| `motor` | gix | [moturus/gix](https://github.com/moturus/gix) |
| `jj` | Jujutsu at `/user/bin/dev/jj` | The `motor-os` branch in `MOTOR_JJ_REPOSITORY`, or the checkout selected by `--jj` |
| `helix` | Helix with its queries, themes, and tutor | [moturus/helix](https://github.com/moturus/helix) |
| `rlc` | rlc | [moturus/rlc](https://github.com/moturus/rlc) |
| `sed` | uutils sed | [moturus/sed](https://github.com/moturus/sed) |
| `lua` | Lua | the lua.org release, checked against its SHA-256 |
| `quickjs` | `qjs`, `qjsc`, `libqjs.a`, and its headers | the QuickJS-NG release tag, checked against its commit, with `patches/quickjs-<version>-motor.patch` |
| `javy` | Javy, Wasmi, and Javy's default plugin | [moturus/javy](https://github.com/moturus/javy), including the locked QuickJS plugin sources |
| `wasmtime` | the full and the runtime-only Wasmtime | [moturus/wasmtime](https://github.com/moturus/wasmtime) |
| `rg` | ripgrep, as `/user/bin/rg` | [moturus/ripgrep](https://github.com/moturus/ripgrep) |
| `tar` | `/user/bin/tar` and `/user/bin/zstd` | [moturus/motor-os-tar](https://github.com/moturus/motor-os-tar) |

The native jj build enables its Git backend and links the standalone Motor gix
library. The recipe checks that both programs lock the same gitoxide revision.
The guest installer puts both commands in `/user/bin/dev`. Motor OS preserves
the jj overlay when it repackages a release. The Linux archive supplies the
cross compiler used to build these programs.

Lorry and gix use `/user/bin/curl` for HTTPS on Motor OS. The Motor OS image
build supplies that executable. After building host Cargo, the toolchain
fetches curl's locked dependencies into the host Cargo cache. The selected
Motor OS checkout's `src/bin/curl/Cargo.lock` pins `moturus/aws-lc-rs`, and
its `aws-lc-sys/aws-lc` submodule pins the C library in `moturus/aws-lc`.

The builder compiles Javy's WebAssembly plugin with the bootstrap Rust
compiler, its matching WASI standard library, and the pinned WASI SDK's
Clang. Javy's host tool initializes the plugin deterministically. Its
recorded SHA-256 identifies both the installed plugin and Javy's embedded copy.

The repositories are built at the heads of the branches `versions.sh` names,
with their own lockfiles. Javy's and Wasmtime's overlays record the commit
that was built in `/user/lib/javy/sources.txt` and
`/user/lib/wasmtime/sources.txt`. The forks' `motor-build.sh` scripts hold
their build settings. Motor OS builds none of these programs. Its full test
gate keeps their tests: it fetches the sources they need at the branches this
repository names, builds the Wasmtime fixtures from the fork revision that
`/user/lib/wasmtime/sources.txt` records, and prepares QuickJS-NG's
conformance runner from the release and patch that this repository names.

## The host toolchain

Starting with release `1.99.1-6`, Cargo, Clang, LLD, and the shipped LLVM
utilities are static x86-64 Linux executables. The build uses a checksum-pinned
Bootlin musl SDK for these programs. System Clang bootstraps the pinned LLVM.
That Clang then builds the GNU, musl and Motor C and C++ code. The musl SDK
supplies the headers, startup objects and C/C++ libraries. Rust bootstrap
builds Cargo from the Rust fork's gitlink. Its locked OpenSSL source is built
with a Linux `/usr` prefix and installed in the private musl sysroot with
`DESTDIR`. The LLVM tools link the pinned
zlib, zstd, and libxml2 archives. The Rust compiler and host procedural macros
use the `x86_64-unknown-linux-gnu` ABI.

The Rust compiler, rustdoc, Clippy, rustfmt and rust-analyzer are built against
a second checksum-pinned Bootlin SDK, with glibc 2.39 and the libstdc++ of
GCC 13.3. It supplies their headers, startup objects and link-time libraries.
The compiler links LLVM libraries that the new Clang builds against that SDK,
and the pinned zlib archive. These programs need no newer glibc or libstdc++
than the SDK's, whichever host builds them, and nothing that System Clang
compiled is shipped. The SDK must not be newer than the oldest supported build
host, because the build runs these programs.

Rust and Clang map checkout and dependency paths while compiling. OpenSSL
gets its timestamp from the Rust commit. The Linux component manifests use
paths relative to the installation. Before writing either archive the builder
scans the staged files, including executables and Rust metadata, for the
build account's home, checkout and cache directories.

Two build steps hash a path rather than record it, so neither the mappings
nor the scan catch them. Cargo derives the identity of a path dependency, and
of every crate that depends on it, from the dependency's location, which it
makes relative to the workspace root only inside the workspace: the builder
prepares rust-analyzer's patched crates inside the analyzer's workspace. The
cc crate starts the name of each object in the musl target's `libunwind.a`
with a hash of the source directory, and the builder removes the hash.

A crate can also compile its build directory into its code:
`env!("CARGO_MANIFEST_DIR")` expands to an absolute path that no mapping
rewrites. rust-analyzer's `test-utils` crate did, in a function the analyzer
never calls. The linker removes such a function and the path with it, so the
scan finds nothing, but it keeps the function's unwind table, whose offsets
follow the length of the path. `patches/rust-analyzer-test-utils.patch` makes
the function read the variable when it runs. After the native analyzer build,
the builder also scans the Rust libraries it was linked from for the build and
Cargo cache directories. Only a build from a second checkout location,
compared byte for byte, tests all of this.

The builder unpacks the Linux archive in a fresh directory and checks the ELF
interpreter and shared-library dependencies of the static tools, including
`tools/imager` and `tools/lorry`, and validates the stripped `tools/kloader`
PVH ELF. It also starts rust-analyzer and builds an offline Motor executable
through the packaged linker using a procedural macro compiled for Linux. To
run the same test on another host, copy the test script and the original
release archive, then run:

```sh
./test-linux-portability.sh motor-toolchain-x86_64-unknown-motor-1.101.0-2-x86_64-linux.tar.zst
```

The test also accepts an installed toolchain directory. It requires Bash,
GNU binutils and a Linux C linker for host procedural macros. Testing an
archive additionally uses tar and zstd.

The host toolchain is a rustup toolchain directory, laid out the way Rust
lays out its own:

```text
x86_64-unknown-motor-1.101.0-2/
  bin/                                          rustc, rustdoc, cargo, cargo-clippy,
                                                clippy-driver, rustfmt, cargo-fmt,
                                                rust-analyzer
  libexec/rust-analyzer-proc-macro-srv
  libexec/motor-zstd                            release archive encoder
  etc/, share/                                  Cargo's shell completions, manual pages
  lib/rustlib/x86_64-unknown-linux-gnu/lib/     host std
  lib/rustlib/x86_64-unknown-linux-musl/lib/    static Linux imager, Lorry, and encoder target
  lib/rustlib/x86_64-unknown-linux-gnu/bin/     rust-lld, rust-objcopy, clang, ld.lld,
                                                llvm-ar, llvm-ranlib, llvm-nm,
                                                llvm-objcopy, llvm-strip, llvm-readelf
  lib/rustlib/x86_64-unknown-linux-gnu/lib/clang/23/   clang's resource directory
  lib/rustlib/x86_64-unknown-motor/lib/         Motor std
  lib/rustlib/x86_64-unknown-motor/sysroot/     the cross sysroot: bin/{motor-clang,
                                                motor-clang++, motor-rust-cc} and
                                                user/lib/llvm/{include,lib}
  lib/rustlib/src/rust/library/                 rust-src
```

It contains no symlinks: the LLVM tools are real files, and `ld.lld`, which
clang's Motor driver runs, is a small script that runs `rust-lld` as a GNU
linker. The wrappers find clang, its resource directory, and the sysroot
from their own location, so the directory works wherever it is installed.
Every path follows from the sysroot rustc reports:

```sh
"$(rustc --print sysroot)/lib/rustlib/x86_64-unknown-motor/sysroot/bin/motor-clang"
"$(rustc --print sysroot)/lib/rustlib/x86_64-unknown-linux-gnu/bin/llvm-ar"
```

`motor-clang` and `motor-clang++` compile and link C and C++ for Motor OS;
clang's Motor driver adds `crt1.o`, mlibc, and the C++ runtime. Cargo builds
that contain C or C++ point `CARGO_TARGET_X86_64_UNKNOWN_MOTOR_LINKER`,
`CC_x86_64_unknown_motor`, and `CXX_x86_64_unknown_motor` at them, as the
Motor OS build does. `motor-rust-cc` is the linker Rust bootstrap uses for
Motor; it names the C runtime libraries itself.

## The native toolchain

The native toolchain compiles and analyzes programs inside a Motor OS VM.
Its compiler components have five executable binaries, installed at these paths:

| File | Purpose |
|---|---|
| `/user/lib/llvm/bin/llvm` | Clang, LLD, and the LLVM tools in one multicall binary; the first argument selects the tool |
| `/user/lib/rust/bin/rustc` | Rust compiler |
| `/user/lib/rust/bin/rustfmt` | Rust formatter |
| `/user/lib/rust/bin/clippy-driver` | Rust compiler driver with Clippy's lints |
| `/user/lib/rust/bin/rust-analyzer` | Rust language server |

Rush launcher scripts provide the compiler commands in `/user/bin/dev`:

| File | Command it runs |
|---|---|
| `/user/bin/dev/cc` | `/user/lib/llvm/bin/llvm clang` |
| `/user/bin/dev/c++` | `/user/lib/llvm/bin/llvm clang --driver-mode=g++` |
| `/user/bin/dev/ar` | `/user/lib/llvm/bin/llvm ar` |
| `/user/bin/dev/rustc` | `/user/lib/rust/bin/rustc` |
| `/user/bin/dev/rustfmt` | `/user/lib/rust/bin/rustfmt` |
| `/user/bin/dev/clippy-driver` | `/user/lib/rust/bin/clippy-driver` |
| `/user/bin/dev/rust-analyzer` | `/user/lib/rust/bin/rust-analyzer` |

Each launcher forwards its arguments. Rustc uses `cc` as its default linker.

The archive also installs `/user/bin/dev/rlc` from
[moturus/rlc](https://github.com/moturus/rlc). Run `rlc .` to count code,
comment, and blank lines by language in the current directory.

The supporting files are installed below. Header, Rust library, and source
trees are listed as directories because their individual filenames depend
on the compiler version; `23` is the Clang major version in this release.

```text
/user/lib/
  llvm/
    cfg/x86_64-unknown-motor.cfg       Clang's resource-directory setting
    include/                         mlibc headers and moto_rt.h
      c++/v1/                        libc++ headers
    lib/
      clang/23/include/              Clang's builtin and intrinsic headers
      crt1.o                         C runtime startup
      libc.a                         mlibc
      libc++.a                       C++ standard library
      libc++abi.a                    C++ ABI runtime
      libunwind.a                    stack unwinding
      libmoto_rt_cabi.a               Motor runtime C-ABI shim
      libclang_rt.builtins-x86_64.a   compiler builtins
      libdl.a
      libm.a
      libpthread.a
      librt.a
      libresolv.a
      libutil.a
      libssp.a
      libssp_nonshared.a
  rust/lib/rustlib/
    x86_64-unknown-motor/lib/         Rust libraries (.rlib and .rmeta files,
                                     plus self-contained linker support)
    src/rust/library/                rust-src, used by rust-analyzer
/none/dev/hello-world/
  hello.c                            C example
  hello.cpp                          C++ example
  hello.rs                           Rust example
```

The `libdl.a` through `libssp_nonshared.a` archives are mlibc's companion
libraries. The native archive also supplies `/system/cfg/libc/hosts`,
`/system/cfg/libc/services`, `/system/cfg/libc/shells`, `/user/bin/rg`,
`/user/bin/tar`, and `/user/bin/zstd`. The VM installer leaves these
unchanged; they are supplied when the Motor OS image is built.

## Changing the toolchain

A build takes the heads of the branches that `versions.sh` names:

1. Push the fork branches: LLVM first when its patches changed, then Rust
   with the updated gitlink, and mlibc.
2. Name the branches: `MOTOR_RUST_BRANCH` (whose head selects LLVM, Cargo, and
   the other submodules through its gitlinks), `MOTOR_MLIBC_BRANCH`,
   `MOTOR_JOBSERVER_BRANCH`, `MOTOR_OS_BRANCH`, `MOTOR_TAR_BRANCH`, and the
   branches of the development programs. For Lua, QuickJS-NG, and the WASI
   SDK, name the release with its digest or commit.
3. Name the release: a new Rust version restarts `MOTOR_TOOLCHAIN_RELEASE` at
   1, and any change under an already published name increments it. The
   Rust version and the beta suffix come from the fork's `src/version` and
   `src/ci/channel`.
4. Run `./build-toolchain.sh`, and run the Motor OS gates with the result.
5. Commit `versions.sh`.

For a local build with uncommitted changes in the compiler forks, run

```sh
./build-toolchain.sh --dev --install --rust ../rust --llvm ../llvm-project --motor-os ../motor-os
```

Each override copies the working tree, including untracked source files and
excluding ignored build outputs. The compiler revisions identify the base
commits. Rust's checked-out commit still selects Cargo and the other
submodules. Omit `--llvm` to use its `src/llvm-project` gitlink, or omit
`--rust` to use the configured Rust branch. The builder applies its own
jobserver and rust-analyzer patches to the copy.

A repository in `versions.sh` can also be a local path to a committed
branch. The `--dev` flag names the result `<name>-dev`. Local builds use the
same archives and installation process as releases.

## The Motor runtime crates

The compiler builds use three Motor OS crates: `moto-rt` (linked by Rust std and,
through the `ctrlc` fork, by the compiler tools built for Motor), `moto-sys`
(used by the shim), and `moto-rt-cabi` (the shim itself). The first two come
from crates.io and the third from the mlibc fork. In these compiler recipes, no
path, Git source, or `[patch]` points at a Motor OS checkout. Development
programs use the dependencies selected by Motor OS and their own forks.
The compiler references are:

| Repository | File | Reference |
|---|---|---|
| `moturus/rust` | `library/std/Cargo.toml` | `[target.'cfg(target_os = "motor")'.dependencies]` `moto-rt = { version = "0.17", features = ['rustc-dep-of-std'], public = true }` |
| `moturus/rust` | `library/Cargo.toml`, `[patch.crates-io]` | no Motor entry; this is where a local `moto-rt` goes for std |
| `moturus/rust` | `library/Cargo.lock` | `moto-rt 0.17.10` from the registry, a dependency of `std` |
| `moturus/rust` | `Cargo.toml` (root), `[patch.crates-io]` | `ctrlc = { git = "https://github.com/moturus/rust-ctrlc.git", branch = "motor-os-rustc" }`, plus the `libc`, `libloading`, and `stacker` forks, which do not use the runtime crates |
| `moturus/rust-ctrlc` | `Cargo.toml` | `[target.'cfg(target_os = "motor")'.dependencies]` `moto-rt = "0.17"` |
| `moturus/rust` | `Cargo.lock` (root) | `moto-rt 0.17.10` from the registry, a dependency of `ctrlc` |
| `moturus/mlibc` | `sysdeps/motor/moto-rt-cabi/Cargo.toml` | `moto-rt = { version = "0.17.9", features = ["libc"] }`, `moto-sys = "0.5"` |
| `moturus/mlibc` | `sysdeps/motor/moto-rt-cabi/Cargo.lock` | both from the registry; the build runs `cargo fetch --locked`, then builds `--locked --offline` |
| `moturus/mlibc` | `sysdeps/motor/moto-rt-cabi/moto_rt.h` | `#define MOTO_RT_VERSION 17u`; the crate's `build.rs` asserts it equals `moto_rt::RT_VERSION` of the `moto-rt` actually selected |
| this repository | `versions.sh` | `MOTOR_MLIBC_BRANCH` selects the shim source; only shim changes committed to that branch are built |

No build script compares these versions with the `moto-rt` in a Motor OS
checkout. The toolchain builds std against the `moto-rt` its lockfile
references from crates.io, and the Motor OS build uses the toolchain to build
whatever is in its repository; `rt.vdso` checks compatibility at runtime.

The supported way to change the runtime is to publish `moto-rt` (and
`moto-sys` if it changed), refresh the lockfiles, and push the fork branches.
Keep manifest requirements that already admit the published versions.
Building against a Motor OS checkout's `src/sys/lib/moto-rt` and `moto-sys`
before publishing is a local build. In the TOML examples below, replace
`/absolute/path/to/motor-os` with the checkout's actual absolute path.
Cargo does not expand shell variables such as `$MOTOR` in TOML paths.

1. Rust fork, `library/Cargo.toml`, under `[patch.crates-io]`:
   `moto-rt = { path = "/absolute/path/to/motor-os/src/sys/lib/moto-rt" }`.
   If the local version is outside `0.17`'s requirement, also bump the version in
   `library/std/Cargo.toml`, or Cargo reports the patch as unused.
2. Rust fork, root `Cargo.toml`: the same line under its `[patch.crates-io]`,
   for `ctrlc`'s `moto-rt` (`"0.17"`; update that fork's requirement if the
   local version is incompatible, including a change from `0.17` to `0.18`).
3. Rust fork: refresh both lockfiles with `cargo update -p moto-rt
   --manifest-path library/Cargo.toml` and `cargo update -p moto-rt`, since
   the build refuses to change them, and commit.
4. mlibc fork, `sysdeps/motor/moto-rt-cabi/Cargo.toml`: add
   `[patch.crates-io]` with `moto-rt = { path = "/absolute/path/to/motor-os/src/sys/lib/moto-rt" }`
   and `moto-sys = { path = "/absolute/path/to/motor-os/src/sys/lib/moto-sys" }`
   (bumping the two version requirements if needed), run `cargo update -p moto-rt -p moto-sys`
   in that directory, and commit. Keep `MOTO_RT_VERSION` in `moto_rt.h` equal
   to the local `moto_rt::RT_VERSION`, or the shim fails to compile.
5. Point `MOTOR_RUST_REPOSITORY`, `MOTOR_RUST_BRANCH`,
   `MOTOR_MLIBC_REPOSITORY`, and `MOTOR_MLIBC_BRANCH` at the local checkouts
   and their branches, and build with `--dev`.
