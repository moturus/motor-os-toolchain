#!/usr/bin/env bash
# Javy with Wasmi, and the full and runtime-only Wasmtime, from the Motor
# branches of their forks. Each fork's motor-build.sh holds its build recipe;
# the staged overlay records what was built. Sourced after
# toolchain-programs.sh; the functions rely on the caller's errexit.

toolchain_fetch_javy_plugin() {
	JAVY_PLUGIN="$PROGRAM_SOURCES/javy-plugin.wasm"
	toolchain_log "fetching Javy's default plugin"
	toolchain_download "$MOTOR_JAVY_PLUGIN_URL" "$MOTOR_JAVY_PLUGIN_GZ_SHA256" \
		"$JAVY_PLUGIN.gz" || return
	gzip -dc "$JAVY_PLUGIN.gz" > "$JAVY_PLUGIN" || return
	printf '%s  %s\n' "$MOTOR_JAVY_PLUGIN_SHA256" "$JAVY_PLUGIN" | sha256sum --quiet -c -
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
	printf 'rustc=%s\ntarget=%s\nprofile=release\n' "$(rustc --version)" "$TARGET"
	printf '%s=%s %s %s\n' "$name" "$repository" "$branch" "$(git -C "$source" rev-parse HEAD)"
	(cd "$source" && git ls-files -z '*Cargo.lock' |
		xargs -0 sed -n 's/^source = \("git+.*"\)$/  \1/p' | LC_ALL=C sort -u)
	(cd "$TOOLCHAIN_ROOT" && sha256sum versions.sh lib/toolchain-wasm.sh)
}

toolchain_build_javy() {
	local source="$PROGRAM_SOURCES/javy" target="$PROGRAM_BUILD/javy"
	local overlay="$TOOLCHAIN_IMAGES/javy" data tool
	data="$overlay/user/lib/javy"
	toolchain_log "building Javy and Wasmi"
	# The fetch covers the complete locked graph, including host build
	# dependencies; the build itself runs offline.
	(cd "$source" && cargo fetch --locked &&
		CARGO_NET_OFFLINE=true CARGO_TARGET_DIR="$target" JOBS="$(toolchain_wasm_jobs)" \
		MOTOR_SYSROOT="$SYSROOT" JAVY_DEFAULT_PLUGIN="$JAVY_PLUGIN" ./motor-build.sh)
	mkdir -p "$overlay/user/bin/dev" "$data/plugins"
	for tool in javy wasmi; do
		install -m 755 "$target/$TARGET/release/$tool" "$overlay/user/bin/dev/$tool"
	done
	install -m 644 "$JAVY_PLUGIN" "$data/plugins/default.wasm"
	toolchain_program_manifest javy "$MOTOR_JAVY_REPOSITORY" "$MOTOR_JAVY_BRANCH" \
		"$source" > "$data/sources.txt"
	printf 'plugin=%s\n' "$MOTOR_JAVY_PLUGIN_SHA256" >> "$data/sources.txt"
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
