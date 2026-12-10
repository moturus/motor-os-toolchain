#!/usr/bin/env bash
# The Linux-host toolchain: the LLVM tools it carries, then rustc, Cargo, and
# the host and Motor standard libraries, installed by Rust bootstrap.

# The tools the cross wrappers and the Motor OS build run, as real files: the
# LLVM build's aliases are symlinks, which the archives cannot carry. ld.lld,
# which clang's Motor driver looks for beside clang, runs rust-lld instead of
# being another copy of lld.
TOOLCHAIN_HOST_LLVM_TOOLS=(clang llvm-ar llvm-ranlib llvm-nm llvm-objcopy llvm-strip llvm-readelf)

toolchain_stage_host_tools() {
	local prefix="$1" llvm_build="$2" clang_major="$3" host tool
	host="$prefix/lib/rustlib/x86_64-unknown-linux-gnu"
	mkdir -p "$host/bin" "$host/lib/clang/$clang_major" || return
	for tool in "${TOOLCHAIN_HOST_LLVM_TOOLS[@]}"; do
		cp -L "$llvm_build/bin/$tool" "$host/bin/$tool" || return
	done
	printf '%s\n' '#!/bin/sh' \
		'exec "$(dirname "$(readlink -f "$0")")/clang" --driver-mode=g++ "$@"' > "$host/bin/clang++" || return
	chmod 0755 "$host/bin/clang++" || return
	cp -L "$llvm_build/bin/lld" "$host/bin/rust-lld" || return
	printf '%s\n' '#!/bin/sh' \
		'exec "$(dirname "$(readlink -f "$0")")/rust-lld" -flavor gnu "$@"' \
		> "$host/bin/ld.lld" || return
	chmod 0755 "$host/bin/ld.lld" || return
	cp -R "$llvm_build/lib/clang/$clang_major/include" "$host/lib/clang/$clang_major/"
}

# The LLVM tools and the cross wrappers go in first: the bootstrap's Motor
# target compiles and links with them.
toolchain_build_host() {
	local rust="$1" llvm_version
	toolchain_prepare_rust_analyzer "$rust" || return
	toolchain_build_standalone_llvm "$rust/src/llvm-project" "$STANDALONE_LLVM_BUILD" || return
	toolchain_select_host_clang "$STANDALONE_LLVM_BIN/clang" "$STANDALONE_LLVM_BIN/clang++" \
		--start-no-unused-arguments -fuse-ld=lld --end-no-unused-arguments || return
	toolchain_prepare_musl_compilers || return
	toolchain_prepare_gnu_compilers || return
	toolchain_build_gnu_llvm "$rust/src/llvm-project" || return
	llvm_version="$("$STANDALONE_LLVM_BIN/llvm-config" --version)" || return
	CLANG_MAJOR="${llvm_version%%.*}"
	toolchain_log "staging host LLVM tools (Clang $CLANG_MAJOR) and cross wrappers"
	toolchain_stage_host_tools "$TOOLCHAIN_PREFIX" "$STANDALONE_LLVM_BUILD" "$CLANG_MAJOR" || return
	toolchain_generate_cross_wrappers "$SYSROOT" "$CLANG_MAJOR" "$CC" || return
	BOOTSTRAP_CONFIG="$WORK/bootstrap.toml"
	toolchain_render_bootstrap_config "$TOOLCHAIN_PREFIX" "$SYSROOT" \
		"$GNU_LLVM_BUILD/bin" "$BOOTSTRAP_CACHE" "$TOOLCHAIN_NAME" \
		"$RUST_BUILD_DIR" > "$BOOTSTRAP_CONFIG" || return
	toolchain_log "running Rust stage-2 bootstrap (host and x86_64-unknown-motor)"
	if ! (cd "$rust" && PYTHONDONTWRITEBYTECODE=1 \
		MOTOR_RUST_ANALYZER_CARGO_CONFIG="$RUST_ANALYZER_CARGO_CONFIG" \
		./x.py --config "$BOOTSTRAP_CONFIG" install --stage 2 --skip cargo); then
		toolchain_die "Rust bootstrap install failed"
		return 1
	fi
	# Cargo, the archive encoder and the Linux imager link to this musl SDK.
	# rustc and build scripts keep their GNU host triple.
	toolchain_build_musl_openssl "$rust/src/tools/cargo/Cargo.lock" || return
	cp "$BOOTSTRAP_CONFIG" "$WORK/cargo-bootstrap.toml" || return
	cat >> "$WORK/cargo-bootstrap.toml" <<EOF

[target.x86_64-unknown-linux-musl]
cc = "$BUILD_BIN/musl-clang"
cxx = "$BUILD_BIN/musl-clang++"
ar = "$STANDALONE_LLVM_BIN/llvm-ar"
ranlib = "$STANDALONE_LLVM_BIN/llvm-ranlib"
linker = "$BUILD_BIN/musl-clang"
rustflags = [$BOOTSTRAP_PATH_FLAGS, "-Clink-arg=-lgcc"]
crt-static = true
musl-root = "$MUSL_SYSROOT"
EOF
	(cd "$rust" && X86_64_UNKNOWN_LINUX_MUSL_OPENSSL_NO_VENDOR=1 \
		X86_64_UNKNOWN_LINUX_MUSL_OPENSSL_STATIC=1 X86_64_UNKNOWN_LINUX_MUSL_OPENSSL_DIR="$MUSL_SYSROOT/usr" \
		./x.py --config "$WORK/cargo-bootstrap.toml" \
		--set build.cargo-native-static=true install --stage 2 \
		--host x86_64-unknown-linux-musl --target x86_64-unknown-linux-musl cargo library/std) || return
	# Bootstrap builds this archive with the cc crate.
	toolchain_strip_cc_member_hashes \
		"$TOOLCHAIN_PREFIX/lib/rustlib/x86_64-unknown-linux-musl/lib/self-contained/libunwind.a" \
		"$STANDALONE_LLVM_BIN/llvm-ar" || return
	toolchain_configure_musl_llvm "$rust/src/llvm-project" || return
	ninja -C "$MUSL_LLVM_BUILD" lld "${TOOLCHAIN_HOST_LLVM_TOOLS[@]}" || return
	toolchain_stage_host_tools "$TOOLCHAIN_PREFIX" "$MUSL_LLVM_BUILD" "$CLANG_MAJOR" || return
	# Bootstrap also installs llvm-objcopy under its rustc-facing name.
	cp "$HOST_LLVM_TOOLS/llvm-objcopy" "$HOST_LLVM_TOOLS/rust-objcopy" || return
	toolchain_log "validating installed Linux-host toolchain"
	toolchain_validate_prefix "$TOOLCHAIN_PREFIX"
}
