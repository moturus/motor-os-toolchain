#!/usr/bin/env bash
# The two archives of a built toolchain and their checksums. GNU tar writes
# them on Linux, and Motor OS's tar unpacks the native one on Motor OS: the two
# programs read each other's archives.

# These options make GNU tar write what Motor OS's tar writes, byte for byte:
# GNU long-name records, members sorted by name, no times or owners, and modes
# reduced to executable or not.
TOOLCHAIN_TAR_FORMAT=(--format=gnu --sort=name --mtime=@0 --owner=0 --group=0
	--numeric-owner --mode=a=rX,u+w --hard-dereference)

toolchain_require_gnu_tar() {
	tar --version 2>/dev/null | grep -q '^tar (GNU tar)' ||
		{ echo 'toolchain: the archives need GNU tar as tar' >&2; return 1; }
	command -v zstd > /dev/null ||
		{ echo 'toolchain: GNU tar needs the zstd program for the archives' >&2; return 1; }
}

toolchain_render_linux_install() {
	local name="$1"
	cat <<EOF
#!/bin/sh
# Installs the Motor toolchain $name and links it into rustup, under that name
# and as x86_64-unknown-motor:
#   install.sh [--prefix DIR]
# DIR defaults to ~/.local/share/motor/toolchains/$name; an earlier
# installation there is replaced.
set -eu
name=$name
EOF
	cat <<'EOF'
prefix="$HOME/.local/share/motor/toolchains/$name"
usage() { echo "usage: $0 [--prefix DIR]"; }
while [ "$#" -gt 0 ]; do
	case "$1" in
		--prefix) [ "$#" -ge 2 ] || { usage >&2; exit 2; }; prefix="$2"; shift 2 ;;
		-h|--help) usage; exit 0 ;;
		*) usage >&2; exit 2 ;;
	esac
done
rustup_bin="$(command -v rustup)" || rustup_bin="${CARGO_HOME:-$HOME/.cargo}/bin/rustup"
if [ ! -f "$rustup_bin" ] || [ ! -x "$rustup_bin" ]; then
	echo "install.sh: $name needs rustup. Looked on PATH and at $rustup_bin." >&2
	echo "Install rustup from https://rustup.rs or add its bin directory to PATH, then rerun this installer." >&2
	exit 1
fi
case "$prefix" in /*) ;; *) prefix="$PWD/$prefix" ;; esac
payload="$(cd "$(dirname "$0")" && pwd)/toolchain"
[ -x "$payload/bin/rustc" ] || {
	echo "install.sh: toolchain payload is missing its compiler: $payload" >&2
	exit 1
}
if [ -e "$prefix" ]; then
	[ -x "$prefix/bin/rustc" ] || {
		echo "install.sh: $prefix exists and is not a Motor toolchain" >&2
		exit 1
	}
	rm -rf "$prefix"
fi
mkdir -p "$(dirname "$prefix")"
cp -R "$payload" "$prefix"
"$rustup_bin" toolchain link "$name" "$prefix"
# Repositories that follow the current toolchain name the target alone; that
# name moves to the toolchain installed last.
"$rustup_bin" toolchain link x86_64-unknown-motor "$prefix"
echo "installed $name in $prefix; rustup also knows it as x86_64-unknown-motor"
EOF
}

# The rustup that the Linux installer links a toolchain into: the one on PATH,
# or the one in Cargo's home.
toolchain_require_rustup() {
	local rustup_bin
	rustup_bin="$(command -v rustup)" || rustup_bin="${CARGO_HOME:-$HOME/.cargo}/bin/rustup"
	[ -f "$rustup_bin" ] && [ -x "$rustup_bin" ] || {
		echo "toolchain: rustup is neither on PATH nor at $rustup_bin" >&2; return 1;
	}
}

# Installs the Linux-host toolchain the way its user does: from the archive in
# OUT, with the installer inside it. SCRATCH is a disposable directory.
toolchain_install_linux_archive() (
	set -euo pipefail
	local out="$1" name="$2" scratch="$3" package="motor-toolchain-$2-x86_64-linux"
	rm -rf "$scratch"
	mkdir -p "$scratch"
	tar --extract --zstd --file "$out/$package.tar.zst" -C "$scratch"
	"$scratch/$package/install.sh"
	rm -rf "$scratch"
)

toolchain_render_native_install() {
	printf '#!/user/bin/rush\nname=%s\n' "$1" || return
	cat "$(dirname "${BASH_SOURCE[0]}")/toolchain-native-install.sh"
}

toolchain_check_compiled_paths() (
	set -euo pipefail
	local root="$1" path status
	find "$root" -type f \( -perm /111 -o -name '*.a' \) -print0 |
	while IFS= read -r -d '' path; do
		status=0
		LC_ALL=C grep -aEq '/devtools/|/system/bin/(rush|sh)|/system/bin:' "$path" || status=$?
		case "$status" in
			1) ;;
			0) echo "toolchain: obsolete compiled path in $path" >&2; exit 1 ;;
			*) exit "$status" ;;
		esac
	done
)

toolchain_validate_images() (
	set -euo pipefail
	local images="$1" name="${2:-}" path overlay
	# Motor OS repackages a release with its own Lorry, packager, mdbg, imager, and
	# documentation; every other program must already be in the release.
	# The standard image takes libc, rg, and tar; the installer skips them.
	local overlays=(llvm rustc rust-analyzer libc rg tar
		motor helix rlc sed lua quickjs javy wasmtime)
	local executables=(llvm/user/lib/llvm/bin/llvm rustc/user/lib/rust/bin/rustc
		rustc/user/lib/rust/bin/rustfmt rustc/user/lib/rust/bin/clippy-driver
		rust-analyzer/user/lib/rust/bin/rust-analyzer
		rg/user/bin/rg tar/user/bin/tar tar/user/bin/zstd
		motor/user/bin/dev/lorry motor/user/bin/dev/gix motor/user/bin/dev/mdbg
		motor/user/lib/imager/imager helix/user/lib/helix/hx rlc/user/bin/dev/rlc
		sed/user/bin/dev/sed lua/user/bin/dev/lua
		quickjs/user/bin/dev/qjs quickjs/user/bin/dev/qjsc
		javy/user/bin/dev/javy javy/user/bin/dev/wasmi
		wasmtime/user/bin/dev/wasmtime wasmtime/user/bin/dev/wasmtime-rt)
	# The Motor OS repackager also reads releases that predate jj and packager.
	case "${name%-dev}" in
		''|x86_64-unknown-motor-1.99.1|x86_64-unknown-motor-1.99.1-[234]) ;;
		*) overlays+=(jj); executables+=(motor/user/bin/dev/packager) ;;
	esac
	[ ! -e "$images/jj" ] || executables+=(jj/user/bin/dev/jj)
	for overlay in "${overlays[@]}"; do
		[ -d "$images/$overlay" ] || {
			echo "toolchain: missing overlay: $overlay" >&2; exit 1;
		}
	done
	# Motor tar accepts regular files and directories. Newline-free names also
	# let the guest installer batch find output without interpreting filenames.
	find "$images" -mindepth 1 -print0 | while IFS= read -r -d '' path; do
		[[ "$path" != *$'\n'* ]] && [ ! -L "$path" ] &&
			{ [ -f "$path" ] || [ -d "$path" ]; } || {
			echo "toolchain: unsupported archive member: $path" >&2; exit 1;
		}
	done
	for overlay in "$images"/*; do
		[ ! -e "$overlay/devtools" ] && [ ! -e "$overlay/system/bin" ] || {
			echo "toolchain: obsolete image layout in $overlay" >&2; exit 1;
		}
	done
	for path in "${executables[@]}"; do
		[ -f "$images/$path" ] && [ -x "$images/$path" ] || {
			echo "toolchain: missing executable: $path" >&2; exit 1;
		}
	done
	toolchain_check_compiled_paths "$images"
)

# Explicit inputs let the main repository repackage a release with its own
# payloads, without a compiler build or writes to the release directory.
# PREFIX adds the host archive. INPUTS is the optional native build record.
# Both input trees are disposable and are consumed after validation.
toolchain_package() (
	set -euo pipefail
	local out="$1" name="$2" images="$3" prefix="${4:-}" inputs="${5:-}" stage package
	[[ "$name" =~ ^x86_64-unknown-motor-[0-9][0-9A-Za-z.-]*$ ]] || {
		echo "toolchain: invalid release name: $name" >&2; exit 1;
	}
	toolchain_require_gnu_tar
	images="$(realpath "$images")"
	toolchain_validate_images "$images" "$name"
	if [ -n "$prefix" ]; then
		toolchain_check_compiled_paths "$prefix"
		[ ! -e "$prefix/lib/rustlib/x86_64-unknown-motor/sysroot/devtools" ] || {
			echo 'toolchain: obsolete cross-sysroot layout' >&2; exit 1;
		}
	fi
	mkdir -p "$out"
	out="$(realpath "$out")"
	stage="$(mktemp -d "$out/.package.XXXXXX")"
	trap 'rm -rf "$stage"' EXIT
	package="motor-toolchain-$name"
	mkdir "$stage/$package"
	mv "$images" "$stage/$package/images"
	toolchain_render_native_install "$name" > "$stage/$package/install.sh"
	chmod 0755 "$stage/$package/install.sh"
	toolchain_check_compiled_paths "$stage/$package/install.sh"
	if [ -n "$inputs" ]; then
		install -m 644 "$inputs" "$stage/$package/motor-inputs-v1"
	fi
	if [ -n "$prefix" ]; then
		mkdir "$stage/$package-x86_64-linux"
		mv "$prefix" "$stage/$package-x86_64-linux/toolchain"
		toolchain_render_linux_install "$name" > "$stage/$package-x86_64-linux/install.sh"
		chmod 0755 "$stage/$package-x86_64-linux/install.sh"
	fi
	for package in "$stage"/motor-toolchain-*; do
		package="${package##*/}"
		printf 'toolchain: writing archive %s\n' "$out/$package.tar.zst" >&2
		tar --create --zstd --file "$stage/$package.tar.zst" "${TOOLCHAIN_TAR_FORMAT[@]}" \
			-C "$stage" "$package"
		printf 'toolchain: computing sha256 checksum for %s\n' "$package.tar.zst" >&2
		(cd "$stage" && sha256sum "$package.tar.zst" > "$package.tar.zst.sha256")
		mv "$stage/$package.tar.zst" "$stage/$package.tar.zst.sha256" "$out/"
	done
)

# The same entry point is used by make toolchain-archive.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	if [ "$#" -lt 3 ] || [ "$#" -gt 5 ]; then
		echo "usage: $0 OUTPUT NAME IMAGES [HOST_PREFIX [MOTOR_INPUTS]]" >&2
		exit 2
	fi
	toolchain_package "$@"
fi
