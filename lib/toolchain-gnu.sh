#!/usr/bin/env bash
# rustc and the other GNU-host programs take their headers, startup objects
# and libraries from a pinned glibc SDK, and rustc links LLVM libraries that
# the new Clang builds against it. The build host's own compiler, headers and
# libraries reach none of them.

toolchain_fetch_gnu_sdk() {
	local base=https://toolchains.bootlin.com/downloads/releases/toolchains/x86-64/tarballs
	toolchain_unpack_input "$base/$MOTOR_GNU_SDK.tar.xz" \
		"$MOTOR_GNU_SDK_SHA256" "$GNU_SDK" || return
	"$GNU_SDK/relocate-sdk.sh"
}

toolchain_prepare_gnu_compilers() {
	toolchain_prepare_sdk_compilers gnu "$GNU_SDK" "$GNU_TRIPLE"
}

# Bootstrap takes more than the libraries from llvm-config's directory: the
# tools it copies into its sysroots, llvm-tblgen for the Motor LLVM, and the
# archiver of the Motor target.
toolchain_build_gnu_llvm() (
	local llvm="$1"
	local -a programs=(llvm-config llvm-tblgen llvm-ranlib "${MOTOR_RUST_BOOTSTRAP_LLVM_TOOLS[@]}")
	export PKG_CONFIG_SYSROOT_DIR="$GNU_SYSROOT"
	export PKG_CONFIG_LIBDIR="$GNU_SYSROOT/usr/lib/pkgconfig:$GNU_SYSROOT/usr/share/pkgconfig"
	unset PKG_CONFIG_PATH
	toolchain_write_sdk_cmake gnu "$GNU_SYSROOT" || return
	# rustc links this zlib statically, librustc_driver.so included. LLVM
	# found neither zstd nor libxml2 on a provisioned build host; keep it so.
	toolchain_build_sdk_library gnu "$WORK/zlib" "$WORK/zlib-gnu-build" "$GNU_SYSROOT" \
		-DZLIB_BUILD_SHARED=OFF -DZLIB_BUILD_TESTING=OFF \
		-DCMAKE_POSITION_INDEPENDENT_CODE=ON || return
	toolchain_log "configuring GNU-host LLVM libraries"
	toolchain_configure_llvm "$llvm" "$GNU_LLVM_BUILD" \
		-DCMAKE_TOOLCHAIN_FILE="$WORK/gnu.cmake" \
		-DLLVM_NATIVE_TOOL_DIR="$STANDALONE_LLVM_BIN" \
		-DLLVM_INCLUDE_BENCHMARKS=OFF \
		-DLLVM_ENABLE_ZLIB=FORCE_ON -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF || return
	toolchain_log "building GNU-host LLVM libraries"
	ninja -C "$GNU_LLVM_BUILD" llvm-libraries "${programs[@]}" || return
	toolchain_log "validating GNU-host LLVM libraries"
	toolchain_validate_llvm GNU-host "$GNU_LLVM_BUILD" "${programs[@]}"
)
