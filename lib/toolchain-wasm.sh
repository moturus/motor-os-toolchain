#!/usr/bin/env bash
# Javy with Wasmi, and the full and runtime-only Wasmtime, from the Motor
# branches of their forks. Each fork's motor-build.sh holds its build recipe;
# the staged overlay records what was built. Sourced after
# toolchain-programs.sh; the functions rely on the caller's errexit.

toolchain_fetch_javy() {
	local directory="$PROGRAM_SOURCES/javy"
	if [ -z "${JAVY_CHECKOUT:-}" ]; then
		toolchain_fetch_branch "$MOTOR_JAVY_REPOSITORY" "$MOTOR_JAVY_BRANCH" "$directory"
	else
		# Keep the selected commit and index in the snapshot for sources.txt.
		toolchain_log "copying the Javy working tree from $JAVY_CHECKOUT"
		git clone --quiet --no-checkout --no-local --depth 1 "$JAVY_CHECKOUT" "$directory" &&
			toolchain_snapshot_checkout "$JAVY_CHECKOUT" "$directory" &&
			git -C "$directory" add -A
	fi
}

toolchain_fetch_wasi_inputs() {
	local version="$MOTOR_WASI_SDK_VERSION" path digest
	toolchain_log "fetching the WASI SDK and bootstrap standard library for Javy's plugin"
	toolchain_unpack_input "https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-${version%.*}/wasi-sdk-$version-x86_64-linux.tar.gz" \
		"$MOTOR_WASI_SDK_SHA256" "$WORK/wasi-sdk" || return
	IFS='=' read -r path digest < <(awk -F= '$1 ~ /^dist\/[^/]+\/rust-std-[^/]+-wasm32-wasip1\.tar\.xz$/ { print; exit }' "$RUST/src/stage0") ||
		{ toolchain_die "Rust bootstrap manifest lacks the wasm32-wasip1 standard library"; return 1; }
	toolchain_unpack_input "https://static.rust-lang.org/$path" "$digest" "$WORK/wasi-std"
}

# Binaryen's C++ units and fat-LTO links are memory-hungry: allow 1.5 GiB per
# job and bound by CPUs. The forks' own default is two jobs.
toolchain_wasm_jobs() {
	local cpus memory
	cpus="$(nproc)"
	memory="$(awk '/^MemAvailable:/ { print int($2 / 1572864) }' /proc/meminfo)"
	[ "${memory:-0}" -ge 2 ] || memory=2
	[ "$memory" -le "$cpus" ] && echo "$memory" || echo "$cpus"
}

# What an overlay's sources.txt records: the compiler, the fork at the commit
# that was built with the Git dependencies its lockfiles select, and this
# recipe.
toolchain_program_manifest() {
	local name="$1" repository="$2" branch="$3" source="$4"
	case "$repository" in /*|./*|../*|file://*) repository=local ;; esac
	printf 'rustc=%s\ntarget=%s\nprofile=release\n' "$(rustc --version)" "$TARGET"
	printf '%s=%s %s %s\n' "$name" "$repository" "$branch" \
		"$(git -C "$source" describe --always --abbrev=40 --dirty --match='')"
	(cd "$source" && git ls-files -z '*Cargo.lock' |
		xargs -0 sed -n 's/^source = \("git+.*"\)$/  \1/p' | LC_ALL=C sort -u)
	(cd "$TOOLCHAIN_ROOT" && sha256sum versions.sh lib/toolchain-wasm.sh)
}

toolchain_build_javy() {
	local source="$PROGRAM_SOURCES/javy" target="$PROGRAM_BUILD/javy"
	local overlay="$TOOLCHAIN_IMAGES/javy" stage0="$RUST_BUILD_DIR/x86_64-unknown-linux-gnu/stage0" data tool
	data="$overlay/user/lib/javy"
	toolchain_log "building Javy and Wasmi"
	"$WORK/wasi-std/install.sh" --prefix="$stage0" --disable-ldconfig || return
	# The fetch covers the complete locked graph, including host build
	# dependencies; the build itself runs offline.
	(cd "$source" && cargo fetch --locked &&
		CARGO_NET_OFFLINE=true CARGO_TARGET_DIR="$target" JOBS="$(toolchain_wasm_jobs)" \
		MOTOR_SYSROOT="$SYSROOT" WASI_SDK="$WORK/wasi-sdk" JAVY_WASM_RUSTC="$stage0/bin/rustc" ./motor-build.sh)
	mkdir -p "$overlay/user/bin/dev" "$data/plugins"
	for tool in javy wasmi; do
		install -m 755 "$target/$TARGET/release/$tool" "$overlay/user/bin/dev/$tool"
	done
	install -m 644 "$target/default-plugin.wasm" "$data/plugins/default.wasm"
	toolchain_program_manifest javy "$MOTOR_JAVY_REPOSITORY" "$MOTOR_JAVY_BRANCH" \
		"$source" > "$data/sources.txt"
	printf 'plugin=%s\n' "$(sha256sum < "$data/plugins/default.wasm" | cut -d ' ' -f 1)" >> "$data/sources.txt"
	(cd "$overlay" && sha256sum user/bin/dev/javy user/bin/dev/wasmi \
		user/lib/javy/plugins/default.wasm user/lib/javy/sources.txt > "$data/SHA256SUMS")
}

toolchain_build_wasmtime() {
	local source="$PROGRAM_SOURCES/wasmtime" target="$PROGRAM_BUILD/wasmtime"
	local overlay="$TOOLCHAIN_IMAGES/wasmtime" data
	data="$overlay/user/lib/wasmtime"
	toolchain_log "building the full and runtime-only Wasmtime"
	# Separate target-filtered fetches miss host dependencies below a
	# Motor-only edge; Cargo's offline build still needs those packages.
	(cd "$source" && cargo fetch --locked &&
		CARGO_NET_OFFLINE=true MOTOR_BUILD_DIR="$target" MOTOR_SYSROOT="$SYSROOT" \
		JOBS="$(toolchain_wasm_jobs)" ./motor-build.sh all)
	mkdir -p "$overlay/user/bin/dev" "$data"
	install -m 755 "$target/full/$TARGET/release/wasmtime" "$overlay/user/bin/dev/wasmtime"
	install -m 755 "$target/runtime/$TARGET/release/wasmtime-rt" \
		"$overlay/user/bin/dev/wasmtime-rt"
	toolchain_program_manifest wasmtime "$MOTOR_WASMTIME_REPOSITORY" "$MOTOR_WASMTIME_BRANCH" \
		"$source" > "$data/sources.txt"
	(cd "$overlay" && sha256sum user/bin/dev/wasmtime user/bin/dev/wasmtime-rt \
		user/lib/wasmtime/sources.txt > "$data/SHA256SUMS")
}
