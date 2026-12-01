#!/usr/bin/env bash
# The recipe of the Motor toolchain release that build-toolchain.sh builds:
# its sources and build configuration. Data only.
#
# The sources are the heads of the branches named here. The release is named
# after the Rust version on MOTOR_RUST_BRANCH (its src/version):
# x86_64-unknown-motor-1.99.1. A fork of a Rust beta adds -beta, and the
# second and later releases of one Rust version add their number, as in
# x86_64-unknown-motor-1.99.1-2. A published release never changes.
#
# A repository may also be a local path; see "Changing the toolchain" in
# README.md.

MOTOR_TOOLCHAIN_RELEASE="5"

# The Rust fork. Its gitlinks select LLVM, Cargo, and the other submodules.
MOTOR_RUST_REPOSITORY="https://github.com/moturus/rust.git"
MOTOR_RUST_BRANCH="motor-os-1.99.1"
# Where the commit that the fork's src/llvm-project names is fetched from.
MOTOR_LLVM_REPOSITORY="https://github.com/moturus/llvm-project.git"
# Rust bootstrap's channel: the compilers report version 1.99.1-dev.
MOTOR_RUST_CHANNEL="dev"

MOTOR_MLIBC_REPOSITORY="https://github.com/moturus/mlibc.git"
MOTOR_MLIBC_BRANCH="motor-os-rustc"

# Programs of the standard image, which Motor OS takes from the native archive:
# ripgrep, and tar with zstd.
MOTOR_RIPGREP_REPOSITORY="https://github.com/moturus/ripgrep.git"
MOTOR_RIPGREP_BRANCH="master"
MOTOR_TAR_REPOSITORY="https://github.com/moturus/motor-os-tar.git"
MOTOR_TAR_BRANCH="master"

# Sources of Lorry, mdbg, the Linux imager, the documentation site, and the
# configuration defaults; --motor-os copies a local checkout instead.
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

# Upstream releases, checked against these digests and this revision. Javy's
# default plugin is the one upstream publishes for the fork's Javy version;
# the fork's motor-build.sh checks the same digest.
MOTOR_LUA_VERSION="5.4.8"
MOTOR_LUA_SHA256="4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae"
MOTOR_QUICKJS_REPOSITORY="https://github.com/quickjs-ng/quickjs.git"
MOTOR_QUICKJS_VERSION="0.18.0"
MOTOR_QUICKJS_REVISION="d7215b0ad3fc2c562e8317fd9bca058fd4863804"
MOTOR_JAVY_PLUGIN_URL="https://github.com/bytecodealliance/javy/releases/download/v9.1.0/plugin.wasm.gz"
MOTOR_JAVY_PLUGIN_GZ_SHA256="dc237a6fb9c7e58423456a12fc3c4e7a97d9d1eeb91b89ca73db76b78ae95e83"
MOTOR_JAVY_PLUGIN_SHA256="180230f9346dc4b7d7139791280c9f4da09b2292eef751a3d35ae80154d88350"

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
