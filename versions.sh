#!/usr/bin/env bash
# The recipe of the Motor toolchain release that build-toolchain.sh builds:
# its sources and build configuration. Data only.
#
# The sources are the heads of the branches named here. The release is named
# after the Rust version on MOTOR_RUST_BRANCH (its src/version):
# x86_64-unknown-motor-1.101.0. A fork of a Rust beta adds -beta, and the
# second and later releases of one Rust version add their number, as in
# x86_64-unknown-motor-1.101.0-2. A published release never changes.
#
# A repository may also be a local path; see "Changing the toolchain" in
# README.md.

MOTOR_TOOLCHAIN_RELEASE="3"

# Build-only musl C/C++ SDK and the libraries used by the shipped LLVM tools.
MOTOR_MUSL_SDK="x86-64--musl--stable-2025.08-1"
MOTOR_MUSL_SDK_SHA256="09fca3aa89540f1b01b5f4210d488cbeb00f522044c53e9989b1dd8a38076912"
MOTOR_ZLIB_VERSION="1.4"
MOTOR_ZLIB_SHA256="02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584"
MOTOR_ZSTD_VERSION="1.6.0"
MOTOR_ZSTD_SHA256="2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8"
MOTOR_LIBXML2_VERSION="2.15.4"
MOTOR_LIBXML2_SHA256="98087fd181d9070724f3fbc65c7377db03038eb92bd882374daff44940138821"

# Build-only glibc C/C++ SDK for rustc and the other GNU-host programs: glibc
# 2.39 and the libstdc++ of GCC 13.3. The build runs these programs, so neither
# may be newer than on the oldest supported build host, Ubuntu 24.04.
MOTOR_GNU_SDK="x86-64--glibc--stable-2024.05-1"
MOTOR_GNU_SDK_SHA256="932823ca9a3e067e7e2a29810a666d20c9cc5bb550de947f6879e38ace1aa955"

# The Rust fork. Its gitlinks select LLVM, Cargo, and the other submodules.
MOTOR_RUST_REPOSITORY="https://github.com/moturus/rust.git"
MOTOR_RUST_BRANCH="motor-os-toolchain-1.101.0"
# Where the commit that the fork's src/llvm-project names is fetched from.
MOTOR_LLVM_REPOSITORY="https://github.com/moturus/llvm-project.git"
# Rust bootstrap's channel: the compilers report version 1.101.0-dev.
MOTOR_RUST_CHANNEL="dev"

# Rust and Clippy use the Motor jobserver fallback during native codegen.
MOTOR_JOBSERVER_REPOSITORY="https://github.com/moturus/jobserver-rs.git"
MOTOR_JOBSERVER_BRANCH="wasm-jobserver-fix"

MOTOR_MLIBC_REPOSITORY="https://github.com/moturus/mlibc.git"
MOTOR_MLIBC_BRANCH="motor-os-rustc"

# Programs of the standard image, which Motor OS takes from the native archive:
# ripgrep, and tar with zstd.
MOTOR_RIPGREP_REPOSITORY="https://github.com/moturus/ripgrep.git"
MOTOR_RIPGREP_BRANCH="master"
MOTOR_TAR_REPOSITORY="https://github.com/moturus/motor-os-tar.git"
MOTOR_TAR_BRANCH="master"

# Sources of Lorry, packager, mdbg, the Linux imager, kloader (with the
# kernel), the documentation site, and the configuration defaults; --motor-os
# copies a local checkout instead.
MOTOR_OS_REPOSITORY="https://github.com/moturus/motor-os.git"
MOTOR_OS_BRANCH="main"

# Development programs with repositories of their own.
MOTOR_GIX_REPOSITORY="https://github.com/moturus/gix.git"
MOTOR_GIX_BRANCH="main"
MOTOR_JJ_REPOSITORY="https://github.com/moturus/jj.git"
MOTOR_JJ_BRANCH="motor-os"
MOTOR_HELIX_REPOSITORY="https://github.com/moturus/helix.git"
MOTOR_HELIX_BRANCH="helix-motor-25.7.1_2026-08-31"
MOTOR_RLC_REPOSITORY="https://github.com/moturus/rlc.git"
MOTOR_RLC_BRANCH="master"
MOTOR_SED_REPOSITORY="https://github.com/moturus/sed.git"
MOTOR_SED_BRANCH="main"
MOTOR_JAVY_REPOSITORY="https://github.com/moturus/javy.git"
MOTOR_JAVY_BRANCH="motor-9.1.0"
MOTOR_WASMTIME_REPOSITORY="https://github.com/moturus/wasmtime.git"
MOTOR_WASMTIME_BRANCH="motor-50.0.0"

# Upstream inputs for Lua, QuickJS and the C code of Javy's WASI plugin.
MOTOR_LUA_VERSION="5.4.8"
MOTOR_LUA_SHA256="4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae"
MOTOR_QUICKJS_REPOSITORY="https://github.com/quickjs-ng/quickjs.git"
MOTOR_QUICKJS_VERSION="0.18.0"
MOTOR_QUICKJS_REVISION="d7215b0ad3fc2c562e8317fd9bca058fd4863804"
MOTOR_WASI_SDK_VERSION="24.0"
MOTOR_WASI_SDK_SHA256="c6c38aab56e5de88adf6c1ebc9c3ae8da72f88ec2b656fb024eda8d4167a0bc5"

MOTOR_LLVM_TARGETS="X86"

MOTOR_STANDALONE_LLVM_GENERATOR="Ninja"
MOTOR_STANDALONE_LLVM_BUILD_TYPE="Release"
MOTOR_STANDALONE_LLVM_ASSERTIONS="OFF"
MOTOR_STANDALONE_LLVM_PROJECTS="clang;lld"
MOTOR_STANDALONE_LLVM_INCLUDE_TESTS="OFF"
MOTOR_STANDALONE_LLVM_C_COMPILER="clang"
MOTOR_STANDALONE_LLVM_CXX_COMPILER="clang++"
MOTOR_RUST_BOOTSTRAP_LLVM_TOOLS=(
  llvm-cov llvm-nm llvm-objcopy llvm-objdump llvm-profdata llvm-readobj
  llvm-size llvm-strip llvm-ar llvm-as llvm-dis llvm-link llc opt
)
MOTOR_STANDALONE_LLVM_NINJA_TARGETS=(
  clang lld llvm-ranlib llvm-readelf llvm-config llvm-libraries
  "${MOTOR_RUST_BOOTSTRAP_LLVM_TOOLS[@]}"
)
