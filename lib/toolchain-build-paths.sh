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

# A crate can compile its build location into its code, as
# env!("CARGO_MANIFEST_DIR") does, and no prefix map rewrites that. The linker
# may drop the code, and the path with it, yet keep unwind tables that depend
# on the path's length. Scan the Rust libraries a program was linked from.
toolchain_check_rlib_paths() {
	local tree="$1" files status=0
	[ -n "$(find "$tree" -name '*.rlib' -print -quit)" ] ||
		toolchain_die "no Rust libraries under $tree" || return
	files="$(LC_ALL=C grep -rlaF --include='*.rlib' -e "$WORK" -e "$CARGO_HOME" -- "$tree")" ||
		status=$?
	case "$status" in
		0) printf 'toolchain: build-host path in a Rust library\n%s\n' "$files" >&2; return 1 ;;
		1) ;;
		*) return "$status" ;;
	esac
}

# The cc crate starts the name of each object it archives with a hash of the
# source directory's absolute path. Drop the hash from an archive's member
# names; the members keep their contents and order.
toolchain_strip_cc_member_hashes() (
	set -euo pipefail
	local archive ar="$2" listing scratch member name i
	local -a members names=()
	local -A taken=()
	archive="$(realpath -e "$1")"
	listing="$("$ar" t "$archive")"
	[ -n "$listing" ] || { toolchain_die "no members in $archive"; exit 1; }
	mapfile -t members <<< "$listing"
	for member in "${members[@]}"; do
		name="$member"
		if [[ "$member" =~ ^[0-9a-f]{16}-(.+)$ ]]; then name="${BASH_REMATCH[1]}"; fi
		[ -z "${taken[$name]:-}" ] ||
			{ toolchain_die "two members of $archive would be named $name"; exit 1; }
		taken[$name]=1
		names+=("$name")
	done
	scratch="$(mktemp -d)"
	trap 'rm -rf "$scratch"' EXIT
	mkdir "$scratch/members"
	(cd "$scratch/members" && "$ar" x "$archive")
	for i in "${!members[@]}"; do
		[ "${members[i]}" = "${names[i]}" ] ||
			mv "$scratch/members/${members[i]}" "$scratch/members/${names[i]}"
	done
	(cd "$scratch/members" && "$ar" --format=gnu rcsD "$scratch/archive.a" "${names[@]}")
	chmod --reference="$archive" "$scratch/archive.a"
	mv "$scratch/archive.a" "$archive"
)
