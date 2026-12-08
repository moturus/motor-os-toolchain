#!/usr/bin/env bash
# These compiler drivers exist only in build/. Keep prefix maps out of
# OpenSSL's recorded compiler options and out of the installed cross drivers.
toolchain_write_clang_driver() {
	local output="$1"
	shift
	{
		printf '#!/usr/bin/env bash\nexec '
		printf '%q ' "$@" "-ffile-prefix-map=$WORK=/motor-build" \
			"-ffile-prefix-map=$CARGO_HOME=/cargo"
		printf '"$@"\n'
	} > "$output" && chmod 755 "$output"
}

toolchain_select_host_clang() {
	local clang="$1" clangxx="$2"
	shift 2
	toolchain_write_clang_driver "$BUILD_BIN/clang" "$clang" "$@" || return
	toolchain_write_clang_driver "$BUILD_BIN/clang++" "$clangxx" "$@"
}

toolchain_build_environment() {
	local clang clangxx
	MOTOR_BUILD_ENVIRONMENT=true
	clang="$(type -P "$MOTOR_STANDALONE_LLVM_C_COMPILER")" || return
	clangxx="$(type -P "$MOTOR_STANDALONE_LLVM_CXX_COMPILER")" || return
	CARGO_HOME="$(realpath -m "${CARGO_HOME:-$HOME/.cargo}")" || return
	export CARGO_HOME
	# Bootstrap maps Rust's tree and registry crates itself. Include git
	# checkouts and sources built outside the Rust tree in every target.
	printf -v BOOTSTRAP_PATH_FLAGS '"--remap-path-prefix=%s=/motor-build", "--remap-path-prefix=%s=/cargo"' "$WORK" "$CARGO_HOME"
	export TMPDIR="$WORK/tmp"
	mkdir -p "$BUILD_BIN" "$TMPDIR" || return
	toolchain_select_host_clang "$clang" "$clangxx" || return
	ln -sfn clang "$BUILD_BIN/cc" && ln -sfn clang++ "$BUILD_BIN/c++" || return
	export PATH="$BUILD_BIN:$PATH" CC="$BUILD_BIN/clang" CXX="$BUILD_BIN/clang++"
	export CC_x86_64_unknown_linux_gnu="$CC" CXX_x86_64_unknown_linux_gnu="$CXX"
	export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER="$CC"
}

# Cargo applies its own per-crate mappings without replacing target-specific
# Rust flags set by the Motor ports. Bootstrap has its own remapping scheme.
toolchain_trim_cargo_paths() {
	export CARGO_UNSTABLE_TRIM_PATHS=true CARGO_PROFILE_RELEASE_TRIM_PATHS=all
}
