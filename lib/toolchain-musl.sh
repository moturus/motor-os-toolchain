#!/usr/bin/env bash
# The GNU LLVM libraries are linked into the GNU-host rustc. Build the LLVM
# executables we distribute separately, with the same sources and a musl SDK.

toolchain_unpack_musl_input() {
	local url="$1" digest="$2" directory="$3" archive="$WORK/${1##*/}"
	toolchain_download "$url" "$digest" "$archive" || return
	mkdir -p "$directory" || return
	tar -xf "$archive" --strip-components=1 -C "$directory"
}

toolchain_fetch_musl_inputs() {
	local base=https://toolchains.bootlin.com/downloads/releases/toolchains/x86-64/tarballs
	toolchain_unpack_musl_input "$base/$MOTOR_MUSL_SDK.tar.xz" \
		"$MOTOR_MUSL_SDK_SHA256" "$MUSL_SDK" || return
	"$MUSL_SDK/relocate-sdk.sh" || return
	toolchain_unpack_musl_input "https://zlib.net/fossils/zlib-$MOTOR_ZLIB_VERSION.tar.gz" \
		"$MOTOR_ZLIB_SHA256" "$WORK/zlib" || return
	toolchain_unpack_musl_input "https://github.com/meta/zstd/releases/download/v$MOTOR_ZSTD_VERSION/zstd-$MOTOR_ZSTD_VERSION.tar.gz" \
		"$MOTOR_ZSTD_SHA256" "$WORK/zstd" || return
	toolchain_unpack_musl_input "https://download.gnome.org/sources/libxml2/${MOTOR_LIBXML2_VERSION%.*}/libxml2-$MOTOR_LIBXML2_VERSION.tar.xz" \
		"$MOTOR_LIBXML2_SHA256" "$WORK/libxml2"
}

toolchain_build_musl_library() {
	local source="$1" build="$2" sysroot="$3"
	shift 3
	cmake -G Ninja -S "$source" -B "$build" \
		-DCMAKE_TOOLCHAIN_FILE="$WORK/musl.cmake" -DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR=lib "$@" || return
	cmake --build "$build" || return
	DESTDIR="$sysroot" cmake --install "$build"
}

toolchain_configure_musl_llvm() (
	local llvm="$1" sysroot
	sysroot="$("$MUSL_CC_PREFIX-gcc" -print-sysroot)" || return
	export PKG_CONFIG_SYSROOT_DIR="$sysroot"
	export PKG_CONFIG_LIBDIR="$sysroot/usr/lib/pkgconfig:$sysroot/usr/share/pkgconfig"
	unset PKG_CONFIG_PATH
	cat > "$WORK/musl.cmake" <<EOF
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER "$MUSL_CC_PREFIX-gcc")
set(CMAKE_CXX_COMPILER "$MUSL_CC_PREFIX-g++")
set(CMAKE_SYSROOT "$sysroot")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
set(CMAKE_EXE_LINKER_FLAGS_INIT "-static")
EOF
	toolchain_build_musl_library "$WORK/zlib" "$WORK/zlib-build" "$sysroot" \
		-DZLIB_BUILD_SHARED=OFF -DZLIB_BUILD_TESTING=OFF || return
	toolchain_build_musl_library "$WORK/zstd/build/cmake" "$WORK/zstd-build" "$sysroot" \
		-DZSTD_BUILD_SHARED=OFF -DZSTD_BUILD_PROGRAMS=OFF -DZSTD_BUILD_TESTS=OFF || return
	toolchain_build_musl_library "$WORK/libxml2" "$WORK/libxml2-build" "$sysroot" \
		-DBUILD_SHARED_LIBS=OFF -DLIBXML2_WITH_PROGRAMS=OFF \
		-DLIBXML2_WITH_TESTS=OFF -DLIBXML2_WITH_MODULES=OFF || return
	toolchain_log "configuring static Linux-host LLVM tools"
	toolchain_configure_llvm "$llvm" "$MUSL_LLVM_BUILD" \
		-DCMAKE_TOOLCHAIN_FILE="$WORK/musl.cmake" \
		-DLLVM_NATIVE_TOOL_DIR="$STANDALONE_LLVM_BIN" \
		-DLLVM_DEFAULT_TARGET_TRIPLE=x86_64-unknown-linux-gnu \
		-DLLVM_INCLUDE_BENCHMARKS=OFF \
		-DLLVM_ENABLE_ZLIB=FORCE_ON -DLLVM_ENABLE_ZSTD=FORCE_ON -DLLVM_USE_STATIC_ZSTD=ON \
		-DLLVM_ENABLE_LIBXML2=FORCE_ON -DLLVM_USE_STATIC_LIBXML2=ON -DLLVM_ENABLE_PLUGINS=OFF
)
