#!/usr/bin/env bash
# The development programs of the native toolchain and the standalone tools
# shipped under tools/ in the Linux archive, built with the new Linux-host
# toolchain: Lorry, packager, mdbg, the Linux imager, kloader (with the release
# kernel embedded), the documentation site, and the configuration defaults from
# Motor OS; gix, jj, Helix, rlc, and sed from their repositories; Lua and
# QuickJS-NG from upstream releases. Javy and Wasmtime are in toolchain-wasm.sh.
# ripgrep, tar, and zstd are built here too: they are programs of the standard
# image, which Motor OS takes from their overlays as it takes mlibc's
# configuration.
#
# Everything is fetched into and built under the build directory. Motor OS
# only supplies sources: nothing here runs its build scripts or writes into
# a checkout of it. The functions rely on the caller's errexit.

# A copy of a checkout's working tree: its tracked files and its untracked
# ones that Git does not ignore, so uncommitted work is built and build
# outputs are not.
toolchain_snapshot_checkout() {
	local checkout="$1" directory="$2" file
	mkdir -p "$directory" || return
	git -C "$checkout" ls-files -z --cached --others --exclude-standard |
		while IFS= read -r -d '' file; do
			# A tracked file deleted in the working tree is not copied.
			if [ -e "$checkout/$file" ] || [ -L "$checkout/$file" ]; then
				printf '%s\0' "$file"
			fi
		done |
		(cd "$checkout" && xargs -0 -r cp -a --parents -t "$directory" --)
}

# A published file, accepted only with its declared SHA-256.
toolchain_download() {
	local url="$1" checksum="$2" output="$3"
	curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
		"$url" -o "$output.part" || return
	printf '%s  %s\n' "$checksum" "$output.part" | sha256sum --quiet -c - || return
	mv "$output.part" "$output"
}

toolchain_unpack_input() {
	local url="$1" digest="$2" directory="$3" archive="$WORK/${1##*/}"
	toolchain_download "$url" "$digest" "$archive" || return
	mkdir -p "$directory" || return
	tar -xf "$archive" --strip-components=1 -C "$directory"
}

toolchain_fetch_lua() {
	local name="lua-$MOTOR_LUA_VERSION"
	toolchain_log "fetching Lua $MOTOR_LUA_VERSION"
	toolchain_download "https://www.lua.org/ftp/$name.tar.gz" "$MOTOR_LUA_SHA256" \
		"$PROGRAM_SOURCES/$name.tar.gz" ||
		toolchain_download "https://moturus.com/$name.tar.gz" "$MOTOR_LUA_SHA256" \
			"$PROGRAM_SOURCES/$name.tar.gz" || return
	tar -xzf "$PROGRAM_SOURCES/$name.tar.gz" --no-same-owner -C "$PROGRAM_SOURCES" || return
	[ -f "$PROGRAM_SOURCES/$name/src/lua.c" ] || toolchain_die "the Lua archive lacks src/lua.c"
}

# Upstream publishes no source archive, so the tag is cloned and checked
# against its commit.
toolchain_fetch_quickjs() {
	local source="$PROGRAM_SOURCES/quickjs"
	toolchain_log "fetching QuickJS-NG $MOTOR_QUICKJS_VERSION"
	git -c advice.detachedHead=false clone --quiet --depth 1 \
		--branch "v$MOTOR_QUICKJS_VERSION" "$MOTOR_QUICKJS_REPOSITORY" "$source" || return
	[ "$(git -C "$source" rev-parse HEAD)" = "$MOTOR_QUICKJS_REVISION" ] ||
		toolchain_die "QuickJS-NG v$MOTOR_QUICKJS_VERSION is not $MOTOR_QUICKJS_REVISION"
}

# Keep the source identity for jj's version string when the copy has no .git.
toolchain_fetch_jj() {
	local directory="$PROGRAM_SOURCES/jj"
	if [ -n "${JJ_CHECKOUT:-}" ]; then
		toolchain_log "copying the jj working tree from $JJ_CHECKOUT"
		JJ_REV="$(git -C "$JJ_CHECKOUT" describe --always --abbrev=40 --dirty --match='')" || return
		toolchain_snapshot_checkout "$JJ_CHECKOUT" "$directory"
	else
		toolchain_fetch_branch "$MOTOR_JJ_REPOSITORY" "$MOTOR_JJ_BRANCH" "$directory" ||
			{ toolchain_die "cannot fetch the jj port. Use --jj PATH to build a local checkout."; return 1; }
		JJ_REV="$(git -C "$directory" rev-parse HEAD)"
	fi
}

# All sources of the development programs, fetched before the compilers are
# built so that an unreachable one fails the build early.
toolchain_fetch_program_sources() {
	local name repository branch
	mkdir -p "$PROGRAM_SOURCES" || return
	for name in GIX HELIX RLC SED WASMTIME RIPGREP TAR; do
		repository="MOTOR_${name}_REPOSITORY"
		branch="MOTOR_${name}_BRANCH"
		toolchain_fetch_branch "${!repository}" "${!branch}" \
			"$PROGRAM_SOURCES/${name,,}" || return
	done
	toolchain_fetch_javy || return
	toolchain_fetch_jj || return
	toolchain_check_gitoxide || return
	toolchain_fetch_lua || return
	toolchain_fetch_quickjs || return
	toolchain_fetch_wasi_inputs
}

# Both shipped clients must use the same revision of the Motor gitoxide fork.
toolchain_check_gitoxide() {
	local client pin expected=
	local source='source = "git+https://github.com/moturus/gitoxide.git'
	local pattern='^source = "git\+https://github\.com/moturus/gitoxide\.git\?branch=gix-moturus-cli#[0-9a-f]{40}"$'
	for client in gix jj; do
		pin="$(grep -F "$source" "$PROGRAM_SOURCES/$client/Cargo.lock" | sort -u)"
		[[ "$pin" =~ $pattern ]] && [ "$pin" = "${expected:-$pin}" ] ||
			{ toolchain_die "gix and jj must lock the same gix-moturus-cli revision"; return 1; }
		expected="$pin"
	done
}

# A stripped copy of a Motor OS executable in an overlay. Further arguments go
# to llvm-strip.
toolchain_install_program() {
	local binary="$1" destination="$2"
	shift 2
	[ -x "$binary" ] || { toolchain_die "program was not built: $binary"; return 1; }
	mkdir -p "$(dirname "$destination")" || return
	"$HOST_LLVM_TOOLS/llvm-strip" "$@" -o "$destination" "$binary" || return
	chmod 755 "$destination"
}

# The compiler, Clang, and linker identities are in the non-allocated .comment
# section. Motor OS compares the release Lorry's with its installed toolchain,
# so its own programs and gix keep the section.
TOOLCHAIN_KEEP_IDENTITY=(--keep-section=.comment)

# Cargo hashes absolute paths for local dependencies outside a standalone crate.
# Give each build the same path to its own checkout. Remap rustc's physical
# working directory too, so it stays out of debug information.
toolchain_standalone_cargo() (
	local crate=$1 command=$2
	shift 2
	cd "$MOTOR_SOURCE/$crate" || return
	cargo "$command" --manifest-path "/proc/self/fd/8/$crate/Cargo.toml" \
		--config 'build.dep-info-basedir="/proc/self/fd/8"' -Zprofile-rustflags \
		--config 'profile.release.rustflags=["-Zremap-cwd-prefix=."]' "$@"
) 8<"$MOTOR_SOURCE"

# Lorry, packager and mdbg for Motor OS and the imager for Linux hosts, with the
# lockfiles of the Motor OS sources. Each builds in its own directory, where
# Cargo finds the crate's configuration.
toolchain_build_motor_programs() {
	local build="$PROGRAM_BUILD" overlay="$TOOLCHAIN_IMAGES/motor"
	local musl=x86_64-unknown-linux-musl imager_target=
	toolchain_log "building Lorry, packager, mdbg, and the Linux imager from Motor OS"
	(cd "$MOTOR_SOURCE/src/bin/lorry" && toolchain_trim_cargo_paths &&
		CARGO_TARGET_X86_64_UNKNOWN_MOTOR_LINKER="$SYSROOT/bin/motor-clang" \
		cargo build --locked --release --target "$TARGET" --target-dir "$build/lorry")
	(toolchain_trim_cargo_paths &&
		CARGO_TARGET_X86_64_UNKNOWN_MOTOR_LINKER="$SYSROOT/bin/motor-clang" \
		toolchain_standalone_cargo src/bin/packager build --locked --release --target "$TARGET" --target-dir "$build/packager" --bin packager)
	(cd "$MOTOR_SOURCE/src/sys/tools/mdbg" && toolchain_trim_cargo_paths &&
		CARGO_TARGET_X86_64_UNKNOWN_MOTOR_LINKER="$SYSROOT/bin/motor-clang" \
		cargo build --locked --release --target "$TARGET" --target-dir "$build/mdbg")
	if [ -f "$TOOLCHAIN_PREFIX/lib/rustlib/$musl/lib/self-contained/libc.a" ]; then
		CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER="$HOST_LLVM_TOOLS/ld.lld" \
			toolchain_standalone_cargo src/imager build --locked --release --target "$musl" --target-dir "$build/imager" \
				--config 'profile.release.trim-paths="all"' --bin imager
		imager_target="$musl"
	else
		# Standalone packaging tests can select an earlier installed toolchain.
		(toolchain_trim_cargo_paths &&
			CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER="$HOST_LLVM_TOOLS/clang" \
			toolchain_standalone_cargo src/imager rustc --locked --release --target-dir "$build/imager" \
			--bin imager -- -C target-feature=+crt-static -A linker-messages)
	fi
	toolchain_install_program "$build/lorry/$TARGET/release/lorry" \
		"$overlay/user/bin/dev/lorry" "${TOOLCHAIN_KEEP_IDENTITY[@]}"
	toolchain_install_program "$build/packager/$TARGET/release/packager" \
		"$overlay/user/bin/dev/packager" "${TOOLCHAIN_KEEP_IDENTITY[@]}"
	toolchain_install_program "$build/mdbg/$TARGET/release/mdbg" \
		"$overlay/user/bin/dev/mdbg" "${TOOLCHAIN_KEEP_IDENTITY[@]}"
	"$HOST_LLVM_TOOLS/llvm-readelf" -p .comment "$overlay/user/bin/dev/lorry" |
		grep -q 'rustc version' ||
		{ toolchain_die "the staged Lorry lacks the compiler identities"; return 1; }
	toolchain_install_program "$build/imager/${imager_target:+$imager_target/}release/imager" "$overlay/user/lib/imager/imager"
	# The input writer distinguishes caller overrides from the recipe itself.
	(
	if [ "${MOTOR_BUILD_ENVIRONMENT:-}" = true ]; then
		unset CC CXX CC_x86_64_unknown_{linux_gnu,motor} CXX_x86_64_unknown_{linux_gnu,motor} \
			CARGO_TARGET_X86_64_UNKNOWN_{LINUX_GNU,MOTOR}_LINKER CARGO_PROFILE_RELEASE_TRIM_PATHS
	fi
	MOTOR_IMAGER_TARGET="$imager_target" bash "$TOOLCHAIN_ROOT/lib/toolchain-motor-inputs.sh" "$MOTOR_SOURCE" "$build" release \
		"$WORK/motor-inputs-v1" "$overlay/user/bin/dev/"{lorry,packager,mdbg} \
		"$overlay/user/lib/imager/imager")
}

# Validate the release kloader ELF the same way Motor OS's build and host test
# do: stripped, within the size bound that catches merged segments, and
# embedding the stripped kernel byte for byte.
toolchain_validate_kloader_elf() (
	set -euo pipefail
	local kloader="$1" kernel="$2" readelf="$HOST_LLVM_TOOLS/llvm-readelf"
	local objcopy="$HOST_LLVM_TOOLS/llvm-objcopy" extracted
	[ -x "$kloader" ] || { toolchain_die "kloader was not built: $kloader"; exit 1; }
	if [ "$(stat -c %s "$kloader")" -ge $((4 << 20)) ]; then
		toolchain_die "kloader ELF is over 4 MiB: .kernel_image shares a segment: $kloader"
		exit 1
	fi
	if "$readelf" -SW "$kloader" | awk '
		/[[:space:]]\.(debug_[^[:space:]]*|symtab|strtab)[[:space:]]/ { found = 1 }
		END { exit !found }
	'; then
		toolchain_die "staged kloader still contains debug information or symbols: $kloader"
		exit 1
	fi
	extracted="$(mktemp "$WORK/kloader-kernel.XXXXXX")"
	trap 'rm -f "$extracted"' EXIT
	"$objcopy" -O binary --only-section=.kernel_image "$kloader" "$extracted"
	cmp -s "$kernel" "$extracted" || {
		toolchain_die "kloader .kernel_image does not match the built kernel"
		exit 1
	}
)

# Standalone binaries packaged under tools/ at the top level of the Linux
# archive (not installed by install.sh): static Linux imager and Lorry, and the
# release PVH kloader ELF with the release Motor OS kernel embedded.
toolchain_build_host_tools() {
	local build="$PROGRAM_BUILD" tools="$TOOLCHAIN_TOOLS"
	local musl=x86_64-unknown-linux-musl
	local kernel_bin="$build/kernel-bin" kloader_bin="$build/kloader-as"
	toolchain_log "building Linux archive tools (imager, host Lorry, and kloader)"
	mkdir -p "$tools" "$kernel_bin" "$kloader_bin"

	# Reuse the static Linux imager already built for the native archive.
	install -m 755 "$TOOLCHAIN_IMAGES/motor/user/lib/imager/imager" "$tools/imager"

	# Static Linux-host Lorry, matching the musl build used for imager and motor-zstd.
	(toolchain_trim_cargo_paths &&
		CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER="$HOST_LLVM_TOOLS/ld.lld" \
		toolchain_standalone_cargo src/bin/lorry build --locked --release --target "$musl" \
			--target-dir "$build/lorry-host" --config 'profile.release.trim-paths="all"' --bin lorry)
	toolchain_install_program "$build/lorry-host/$musl/release/lorry" "$tools/lorry"

	# Release Motor OS kernel, embedded into kloader's .kernel_image section.
	# Mirror src/sys/kernel/build.sh --release while keeping paths reproducible
	# across checkout locations and stripping with the toolchain's llvm-strip.
	(toolchain_trim_cargo_paths &&
		toolchain_standalone_cargo src/sys/kernel build --locked --release --no-default-features \
			--target /proc/self/fd/8/src/sys/kernel/kernel.json -Zjson-target-spec \
			-Zbuild-std=core,alloc -Zbuild-std-features=compiler-builtins-mem \
			--target-dir "$build/kernel" \
			--config 'profile.release.trim-paths="all"' \
			--config 'profile.release.rustflags=["-Cforce-frame-pointers=yes"]')
	toolchain_install_program "$build/kernel/kernel/release/kernel" "$kernel_bin/kernel"

	# Assemble bootup_bsp.s with the toolchain's pinned Clang instead of the
	# build host's GNU as, so kloader does not depend on host binutils.
	{
		printf '#!/bin/sh\nexec '
		printf '%q ' "$HOST_LLVM_TOOLS/clang" --no-default-config \
			--target=x86_64-unknown-none-elf -x assembler -c
		printf '"$@"\n'
	} > "$kloader_bin/as"
	chmod 755 "$kloader_bin/as"

	# Release PVH kloader ELF. Expose the stripped kernel through a fixed fd
	# path so env!("MOTO_KERNEL_ELF") does not depend on the build directory.
	(toolchain_trim_cargo_paths &&
		PATH="$kloader_bin:$PATH" \
		MOTO_KERNEL_ELF=/proc/self/fd/9/kernel \
		toolchain_standalone_cargo src/boot/x64.kloader build --locked --release --no-default-features \
			--target /proc/self/fd/8/src/boot/x64.kloader/kloader.json -Zjson-target-spec \
			-Zbuild-std=core -Zbuild-std-features=compiler-builtins-mem \
			--target-dir "$build/kloader" \
			--config 'profile.release.trim-paths="all"') 9<"$kernel_bin"
	toolchain_install_program "$build/kloader/kloader/release/kloader" "$tools/kloader"
	toolchain_validate_kloader_elf "$tools/kloader" "$kernel_bin/kernel"
}

# Motor OS's launchers, documentation site, and configuration defaults.
toolchain_stage_motor_files() {
	local defaults="$MOTOR_SOURCE/img_files/motor-toolchain" overlay="$TOOLCHAIN_IMAGES/motor"
	toolchain_log "staging the documentation site and configuration defaults from Motor OS"
	mkdir -p "$overlay/user/bin" "$overlay/user/lib" "$overlay/none"
	cp -a "$defaults/user/bin/dev" "$overlay/user/bin/"
	cp -a "$defaults/user/lib/www" "$overlay/user/lib/"
	cp -a "$defaults/user/cfg" "$overlay/user/"
	# The image owns these; the installer extends the profile's PATH instead.
	rm -f "$overlay/user/cfg/profile" "$overlay/user/cfg/sshd.toml"
	cp -a "$defaults/none/cfg" "$overlay/none/"
}

toolchain_build_gix() {
	local target="$PROGRAM_BUILD/gix" staged="$TOOLCHAIN_IMAGES/motor/user/bin/dev/gix"
	toolchain_log "building gix"
	(cd "$PROGRAM_SOURCES/gix" && cargo fetch --locked &&
		CARGO_TARGET_X86_64_UNKNOWN_MOTOR_LINKER="$SYSROOT/bin/motor-clang" \
		cargo build --locked --offline --release --target "$TARGET" --target-dir "$target")
	toolchain_validate_native_elf "$target/$TARGET/release/gix" "$HOST_LLVM_TOOLS/llvm-readelf"
	toolchain_install_program "$target/$TARGET/release/gix" "$staged" "${TOOLCHAIN_KEEP_IDENTITY[@]}"
	toolchain_validate_native_elf "$staged" "$HOST_LLVM_TOOLS/llvm-readelf"
}

toolchain_build_jj() {
	local target="$PROGRAM_BUILD/jj" staged="$TOOLCHAIN_IMAGES/jj/user/bin/dev/jj"
	toolchain_log "building jj"
	(cd "$PROGRAM_SOURCES/jj" && cargo fetch --locked &&
		NIX_JJ_GIT_HASH="$JJ_REV" \
		CC_x86_64_unknown_motor="$SYSROOT/bin/motor-clang" \
		AR_x86_64_unknown_motor="$HOST_LLVM_TOOLS/llvm-ar" \
		CARGO_TARGET_X86_64_UNKNOWN_MOTOR_LINKER="$SYSROOT/bin/motor-clang" \
		cargo build --locked --offline --release --target "$TARGET" --target-dir "$target" \
			-p jj-cli --bin jj --no-default-features --features git)
	toolchain_validate_native_elf "$target/$TARGET/release/jj" "$HOST_LLVM_TOOLS/llvm-readelf"
	toolchain_install_program "$target/$TARGET/release/jj" "$staged" "${TOOLCHAIN_KEEP_IDENTITY[@]}"
	toolchain_validate_native_elf "$staged" "$HOST_LLVM_TOOLS/llvm-readelf"
}

# Helix links its grammars and the C++ runtime statically and must not need a
# loader.
toolchain_validate_helix_elf() {
	local binary="$1" readelf="$HOST_LLVM_TOOLS/llvm-readelf" stack
	"$readelf" -h "$binary" | awk '/Type:.*DYN/ { found = 1 } END { exit !found }' ||
		{ toolchain_die "Helix is not a static PIE (ELF DYN): $binary"; return 1; }
	if "$readelf" -d "$binary" | grep -q '(NEEDED)'; then
		toolchain_die "Helix has a dynamic library dependency: $binary"; return 1
	fi
	if "$readelf" -l "$binary" | awk '$1 == "TLS" { found = 1 } END { exit !found }'; then
		toolchain_die "Helix has a loader-incompatible TLS segment: $binary"; return 1
	fi
	stack="$("$readelf" -l "$binary" |
		awk '$1 == "GNU_STACK" { print; found++ } END { if (found != 1) exit 1 }')" ||
		{ toolchain_die "Helix lacks one GNU_STACK program header: $binary"; return 1; }
	case "$stack" in
		*E*) toolchain_die "Helix requests an executable stack: $binary"; return 1 ;;
	esac
	"$readelf" --dyn-syms "$binary" |
		awk '$7 == "UND" && $1 != "0:" { bad = 1 } END { exit bad }' ||
		{ toolchain_die "Helix has unresolved dynamic symbols: $binary"; return 1; }
	if "$HOST_LLVM_TOOLS/llvm-nm" -u "$binary" 2>/dev/null |
		grep -Eq '(^|[[:space:]])(dlopen|dlsym|tree_sitter_|__cxa_|_Z)'; then
		toolchain_die "Helix has an unresolved loader, grammar, or C++ runtime symbol: $binary"
		return 1
	fi
}

toolchain_build_helix() {
	local source="$PROGRAM_SOURCES/helix" target="$PROGRAM_BUILD/helix"
	local overlay="$TOOLCHAIN_IMAGES/helix" component
	toolchain_log "building Helix"
	(cd "$source" && cargo fetch --locked &&
		CARGO_TARGET_X86_64_UNKNOWN_MOTOR_LINKER="$SYSROOT/bin/motor-clang" \
		CC_x86_64_unknown_motor="$SYSROOT/bin/motor-clang" \
		CXX_x86_64_unknown_motor="$SYSROOT/bin/motor-clang++" \
		CXXSTDLIB_x86_64_unknown_motor=c++ \
		AR_x86_64_unknown_motor="$HOST_LLVM_TOOLS/llvm-ar" \
		ARFLAGS_x86_64_unknown_motor= \
		HELIX_DEFAULT_RUNTIME=/user/lib/helix/runtime \
		HELIX_DISABLE_AUTO_GRAMMAR_BUILD=1 \
		cargo build --locked --offline --release --target "$TARGET" \
			--target-dir "$target" -p helix-term --bin hx)
	toolchain_validate_helix_elf "$target/$TARGET/release/hx"
	toolchain_install_program "$target/$TARGET/release/hx" "$overlay/user/lib/helix/hx"
	toolchain_validate_helix_elf "$overlay/user/lib/helix/hx"
	mkdir -p "$overlay/user/lib/helix/runtime"
	for component in queries themes tutor; do
		[ -e "$source/runtime/$component" ] ||
			{ toolchain_die "Helix runtime component is missing: $component"; return 1; }
		cp -a "$source/runtime/$component" "$overlay/user/lib/helix/runtime/"
	done
}

toolchain_build_rlc() {
	local target="$PROGRAM_BUILD/rlc"
	toolchain_log "building rlc"
	(cd "$PROGRAM_SOURCES/rlc" &&
		cargo build --locked --release --target "$TARGET" --target-dir "$target" --bin rlc)
	toolchain_install_program "$target/$TARGET/release/rlc" \
		"$TOOLCHAIN_IMAGES/rlc/user/bin/dev/rlc"
}

toolchain_build_sed() {
	local target="$PROGRAM_BUILD/sed"
	toolchain_log "building sed"
	# One codegen unit, as sed's Cargo.toml suggests: smaller, and no slower.
	(cd "$PROGRAM_SOURCES/sed" && CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 \
		CARGO_TARGET_X86_64_UNKNOWN_MOTOR_LINKER="$SYSROOT/bin/motor-clang" \
		cargo build --locked --release --target "$TARGET" --target-dir "$target")
	toolchain_install_program "$target/$TARGET/release/sed" \
		"$TOOLCHAIN_IMAGES/sed/user/bin/dev/sed"
}

# The native installer leaves the rg and tar overlays alone: it installs
# development commands, and these are in /user/bin of every standard image.
toolchain_build_ripgrep() {
	local target="$PROGRAM_BUILD/ripgrep"
	toolchain_log "building ripgrep"
	(cd "$PROGRAM_SOURCES/ripgrep" &&
		cargo build --locked --release --target "$TARGET" --target-dir "$target")
	toolchain_install_program "$target/$TARGET/release/rg" "$TOOLCHAIN_IMAGES/rg/user/bin/rg"
}

toolchain_build_tar() {
	local target="$PROGRAM_BUILD/tar" tool musl=x86_64-unknown-linux-musl
	toolchain_log "building tar and zstd"
	(cd "$PROGRAM_SOURCES/tar" &&
		cargo build --locked --release --target "$TARGET" --target-dir "$target")
	for tool in tar zstd; do
		toolchain_install_program "$target/$TARGET/release/$tool" \
			"$TOOLCHAIN_IMAGES/tar/user/bin/$tool"
	done
	(cd "$PROGRAM_SOURCES/tar" && CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER="$HOST_LLVM_TOOLS/ld.lld" \
		cargo build --locked --release --target "$musl" --target-dir "$target" --bin zstd \
			--config 'profile.release.trim-paths="all"')
	toolchain_install_program "$target/$musl/release/zstd" "$TOOLCHAIN_PREFIX/libexec/motor-zstd"
}

# An end-to-end native C program: motor-clang compiles for the cross sysroot,
# and clang's Motor driver links crt1.o and mlibc's link group, as the native
# cc does on Motor OS.
toolchain_build_lua() {
	local source="$PROGRAM_SOURCES/lua-$MOTOR_LUA_VERSION/src" build="$PROGRAM_BUILD/lua"
	local cc="$SYSROOT/bin/motor-clang" file name
	toolchain_log "building Lua $MOTOR_LUA_VERSION"
	mkdir -p "$build"
	for file in "$source"/*.c; do
		name="$(basename "${file%.c}")"
		case "$name" in lua|luac) continue ;; esac
		"$cc" -O2 -DLUA_USE_POSIX -c "$file" -o "$build/$name.o"
	done
	"$HOST_LLVM_TOOLS/llvm-ar" rcs "$build/liblua.a" "$build"/*.o
	"$cc" -O2 -DLUA_USE_POSIX "$source/lua.c" "$build/liblua.a" -o "$build/lua"
	toolchain_install_program "$build/lua" "$TOOLCHAIN_IMAGES/lua/user/bin/dev/lua"
}

# QuickJS-NG with patches/quickjs-<version>-motor.patch. libqjs.a holds only
# QuickJS's C objects; the normal C toolchain supplies mlibc.
toolchain_build_quickjs() {
	local source="$PROGRAM_SOURCES/quickjs" build="$PROGRAM_BUILD/quickjs"
	local overlay="$TOOLCHAIN_IMAGES/quickjs" cc="$SYSROOT/bin/motor-clang"
	local patch="$TOOLCHAIN_ROOT/patches/quickjs-$MOTOR_QUICKJS_VERSION-motor.patch"
	local sources=(dtoa.c libregexp.c libunicode.c quickjs.c quickjs-libc.c)
	local file name objects=()
	toolchain_log "building QuickJS-NG $MOTOR_QUICKJS_VERSION"
	mkdir -p "$build"
	# Bytecode belongs to this engine revision. Its host compiler is built
	# from the unpatched source, then compiles the patched REPL.
	(cd "$source" && "$CC" -D_GNU_SOURCE qjsc.c "${sources[@]}" -lm -ldl -pthread \
		-o "$build/host-qjsc")
	git -C "$source" apply --check "$patch"
	git -C "$source" apply "$patch"
	(cd "$source" && "$build/host-qjsc" -ss -o gen/repl.c -m repl.js)
	for file in "${sources[@]}"; do
		name="${file%.c}"
		"$cc" -O2 -D_GNU_SOURCE -I"$source" -c "$source/$file" -o "$build/$name.o"
		objects+=("$build/$name.o")
	done
	"$HOST_LLVM_TOOLS/llvm-ar" rcs "$build/libqjs.a" "${objects[@]}"
	"$cc" -O2 -I"$source" "$source/qjs.c" "$source/gen/repl.c" "$source/gen/standalone.c" \
		"$build/libqjs.a" -o "$build/qjs"
	"$cc" -O2 -I"$source" "$source/qjsc.c" "$build/libqjs.a" -o "$build/qjsc"
	for name in qjs qjsc; do
		toolchain_install_program "$build/$name" "$overlay/user/bin/dev/$name"
		toolchain_validate_native_elf "$overlay/user/bin/dev/$name" "$HOST_LLVM_TOOLS/llvm-readelf"
	done
	mkdir -p "$overlay/user/lib/quickjs/include" "$overlay/user/lib/quickjs/lib"
	cp "$build/libqjs.a" "$overlay/user/lib/quickjs/lib/"
	cp "$source/quickjs.h" "$source/quickjs-libc.h" "$overlay/user/lib/quickjs/include/"
	cp "$source/LICENSE" "$overlay/user/lib/quickjs/"
}

# The new host toolchain's cargo and compilers come first on PATH, so no
# rustup selection or rust-toolchain.toml takes part. The forks'
# motor-build.sh scripts require RUSTUP_TOOLCHAIN to be set.
toolchain_build_programs() (
	export PATH="$TOOLCHAIN_PREFIX/bin:$PATH" RUSTUP_TOOLCHAIN="$TOOLCHAIN_PREFIX"
	toolchain_build_motor_programs
	toolchain_build_host_tools
	toolchain_stage_motor_files
	toolchain_build_gix
	toolchain_build_jj
	toolchain_build_helix
	toolchain_build_rlc
	toolchain_build_sed
	toolchain_build_lua
	toolchain_build_quickjs
	toolchain_build_javy
	toolchain_build_wasmtime
	toolchain_build_ripgrep
	toolchain_build_tar
)
