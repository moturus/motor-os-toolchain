#!/usr/bin/env bash
# The GNU LLVM libraries are linked into the GNU-host rustc. Build the LLVM
# executables we distribute separately, with the same sources and a musl SDK.

toolchain_fetch_musl_inputs() {
	local base=https://toolchains.bootlin.com/downloads/releases/toolchains/x86-64/tarballs
	toolchain_unpack_input "$base/$MOTOR_MUSL_SDK.tar.xz" \
		"$MOTOR_MUSL_SDK_SHA256" "$MUSL_SDK" || return
	"$MUSL_SDK/relocate-sdk.sh" || return
	toolchain_unpack_input "https://zlib.net/fossils/zlib-$MOTOR_ZLIB_VERSION.tar.gz" \
		"$MOTOR_ZLIB_SHA256" "$WORK/zlib" || return
	toolchain_unpack_input "https://github.com/meta/zstd/releases/download/v$MOTOR_ZSTD_VERSION/zstd-$MOTOR_ZSTD_VERSION.tar.gz" \
		"$MOTOR_ZSTD_SHA256" "$WORK/zstd" || return
	toolchain_unpack_input "https://download.gnome.org/sources/libxml2/${MOTOR_LIBXML2_VERSION%.*}/libxml2-$MOTOR_LIBXML2_VERSION.tar.xz" \
		"$MOTOR_LIBXML2_SHA256" "$WORK/libxml2"
}

toolchain_prepare_musl_compilers() {
	local gcc_lib=("$MUSL_SDK/lib/gcc/$MUSL_TRIPLE"/*)
	[ "${#gcc_lib[@]}" -eq 1 ] && [ -f "${gcc_lib[0]}/libgcc.a" ] ||
		{ toolchain_die "cannot locate libgcc in the pinned musl SDK"; return 1; }
	local flags=(--target="$MUSL_TRIPLE" --sysroot="$MUSL_SYSROOT" --gcc-install-dir="${gcc_lib[0]}"
		--start-no-unused-arguments -fuse-ld=lld --end-no-unused-arguments)
	toolchain_write_clang_driver "$BUILD_BIN/musl-clang" "$STANDALONE_LLVM_BIN/clang" "${flags[@]}" || return
	toolchain_write_clang_driver "$BUILD_BIN/musl-clang++" "$STANDALONE_LLVM_BIN/clang++" "${flags[@]}" || return
	# These precompiled inputs carry the SDK producer's source directory in
	# DWARF. Rust distributes libc.a and the startup objects verbatim.
	find "$MUSL_SYSROOT" "$MUSL_SDK/$MUSL_TRIPLE/lib64" "${gcc_lib[0]}" -type f \
		\( -name '*.a' -o -name '*.o' \) -exec "$STANDALONE_LLVM_BIN/llvm-strip" --strip-debug {} +
}

# Cargo's vendored recipe sets OpenSSL's runtime module directories to
# Cargo's OUT_DIR. Use the same locked source and stage a Linux /usr install.
toolchain_build_musl_openssl() (
	set -e
	local lock="$1" version checksum
	read -r version checksum < <(awk -F '"' '
		/^name = / { selected = $2 == "openssl-src" }
		selected && /^version = / { version = $2 }
		selected && /^checksum = / { print version, $2; exit }
	' "$lock") || { toolchain_die "missing openssl-src in $lock"; return 1; }
	toolchain_unpack_input "https://static.crates.io/crates/openssl-src/openssl-src-$version.crate" \
		"$checksum" "$WORK/openssl-src" || return
	mkdir -p "$WORK/openssl-build" && cd "$WORK/openssl-build" || return
	CC=musl-clang AR="$STANDALONE_LLVM_BIN/llvm-ar" RANLIB="$STANDALONE_LLVM_BIN/llvm-ranlib" \
		perl "$WORK/openssl-src/openssl/Configure" linux-x86_64 --prefix=/usr --libdir=lib \
			--openssldir=/usr/local/ssl no-shared no-module no-tests no-comp no-zlib no-zlib-dynamic \
			no-engine no-async no-ssl3 no-md2 no-rc5 no-weak-ssl-ciphers no-camellia no-idea no-seed \
			-DOPENSSL_NO_SECURE_MEMORY || return
	make -j"$(nproc)" build_libs && make DESTDIR="$MUSL_SYSROOT" install_dev
)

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
	local llvm="$1" sysroot="$MUSL_SYSROOT"
	export PKG_CONFIG_SYSROOT_DIR="$sysroot"
	export PKG_CONFIG_LIBDIR="$sysroot/usr/lib/pkgconfig:$sysroot/usr/share/pkgconfig"
	unset PKG_CONFIG_PATH
	cat > "$WORK/musl.cmake" <<EOF
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER "$BUILD_BIN/musl-clang")
set(CMAKE_CXX_COMPILER "$BUILD_BIN/musl-clang++")
set(CMAKE_AR "$STANDALONE_LLVM_BIN/llvm-ar")
set(CMAKE_RANLIB "$STANDALONE_LLVM_BIN/llvm-ranlib")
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
