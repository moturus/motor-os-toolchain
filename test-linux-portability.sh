#!/usr/bin/env bash
# Run on each supported Linux host with the same archive, or an installed prefix.
set -euo pipefail

check_static_executable() {
	local binary="$1" elf
	[ -x "$binary" ] || { echo "missing executable: $binary" >&2; return 1; }
	elf="$(LC_ALL=C readelf -Whld "$binary")" || return
	if ! awk '
		/Machine:.*X86-64/ { x86 = 1 }
		/Type:.*(EXEC|DYN)/ { executable = 1 }
		$1 == "LOAD" { load = 1 }
		$1 == "INTERP" || $2 == "(NEEDED)" { dynamic = 1; print > "/dev/stderr" }
		END { exit !(x86 && executable && load && !dynamic) }
	' <<< "$elf"; then
		echo "expected a static x86-64 Linux executable: $binary" >&2
		return 1
	fi
}

check_kloader_elf() {
	local binary="$1" elf sections
	[ -f "$binary" ] && [ -x "$binary" ] || { echo "missing kloader ELF: $binary" >&2; return 1; }
	if [ "$(stat -c %s "$binary")" -ge $((4 << 20)) ]; then
		echo "kloader ELF exceeds 4 MiB: $binary" >&2
		return 1
	fi
	elf="$(LC_ALL=C readelf -Whld "$binary")" || return
	if ! awk '
		/Class:.*ELF64/ { elf64 = 1 }
		/Data:.*little endian/ { little = 1 }
		/Machine:.*X86-64/ { x86 = 1 }
		/Type:.*(EXEC|DYN)/ { executable = 1 }
		$1 == "LOAD" { load = 1 }
		$1 == "INTERP" || $2 == "(NEEDED)" { dynamic = 1; print > "/dev/stderr" }
		END { exit !(elf64 && little && x86 && executable && load && !dynamic) }
	' <<< "$elf"; then
		echo "expected a static x86-64 PVH ELF for kloader: $binary" >&2
		return 1
	fi
	sections="$(LC_ALL=C readelf -SW "$binary")" || return
	if ! awk '
		{ sub(/^.*\] +/, "") }
		$1 == ".kernel_image" && $5 !~ /^0+$/ { kernel = 1 }
		$1 ~ /^\.(debug_.*|symtab|strtab)$/ { unstripped = 1 }
		END { exit !(kernel && !unstripped) }
	' <<< "$sections"; then
		echo "expected a stripped kloader ELF with a non-empty .kernel_image section: $binary" >&2
		return 1
	fi
}

archive_expects_tools() {
	case "$1" in
		motor-toolchain-x86_64-unknown-motor-1.99.1-x86_64-linux|\
		motor-toolchain-x86_64-unknown-motor-1.99.1-*-x86_64-linux|\
		motor-toolchain-x86_64-unknown-motor-1.100.*-x86_64-linux|\
		motor-toolchain-x86_64-unknown-motor-1.101.0-x86_64-linux|\
		motor-toolchain-x86_64-unknown-motor-1.101.0-dev-x86_64-linux)
			return 1 ;;
		*) return 0 ;;
	esac
}

compile_motor_probe() (
	local prefix="$1" work="$2" target=x86_64-unknown-motor
	mkdir -p "$work/src" "$work/answer/src"
	cd "$work"
	cat > Cargo.toml <<'EOF'
[package]
name = "portability"
version = "0.0.0"
edition = "2021"
[dependencies]
answer = { path = "answer" }
EOF
	cat > answer/Cargo.toml <<'EOF'
[package]
name = "answer"
version = "0.0.0"
edition = "2021"
[lib]
proc-macro = true
EOF
	cat > answer/src/lib.rs <<'EOF'
extern crate proc_macro;
use proc_macro::TokenStream;
#[proc_macro]
pub fn answer(_: TokenStream) -> TokenStream {
    "42u32".parse().unwrap()
}
EOF
	cat > src/main.rs <<'EOF'
#[cfg(not(target_os = "motor"))]
compile_error!("the portability probe must target Motor OS");
fn main() {
    println!("{}", answer::answer!());
}
EOF
	# Use the unpacked tools even on a machine with another rustup toolchain or
	# Cargo wrapper selected. The two local crates and empty cache need no network.
	local clean=(env -i "HOME=$HOME" "PATH=$prefix/bin:/usr/bin:/bin" "CARGO_HOME=$work/cargo-home")
	"${clean[@]}" "$prefix/bin/rust-analyzer" --version
	"${clean[@]}" RUSTC="$prefix/bin/rustc" \
		CARGO_TARGET_X86_64_UNKNOWN_MOTOR_LINKER="$prefix/lib/rustlib/$target/sysroot/bin/motor-clang" \
		CARGO_TARGET_X86_64_UNKNOWN_MOTOR_RUSTFLAGS="-Clink-self-contained=no -Cdefault-linker-libraries=yes" \
		"$prefix/bin/cargo" build --offline --target "$target"
	LC_ALL=C readelf -Ws "target/$target/debug/portability" |
		awk '$7 != "UND" && $NF == "motor_start" { found = 1 } END { exit !found }'
)

main() (
	[ "$#" = 1 ] || { echo "usage: $0 LINUX_ARCHIVE_OR_TOOLCHAIN_PREFIX" >&2; exit 2; }
	local input scratch prefix tool path package_root= package_name=
	input="$(realpath -e "$1")"
	scratch="$(mktemp -d)"
	trap 'rm -rf "$scratch"' EXIT
	if [ -d "$input" ]; then
		prefix="$input"
	else
		mkdir "$scratch/unpacked"
		tar -xf "$input" -C "$scratch/unpacked"
		local prefixes=("$scratch/unpacked"/*/toolchain)
		[ "${#prefixes[@]}" = 1 ] && [ -d "${prefixes[0]}" ] || {
			echo "expected one toolchain directory in $input" >&2; exit 1;
		}
		prefix="${prefixes[0]}"
		package_root="${prefix%/toolchain}"
		package_name="${package_root##*/}"
	fi
	check_static_executable "$prefix/bin/cargo"
	if [ -d "$prefix/lib/rustlib/x86_64-unknown-linux-musl" ]; then
		for path in 'ENGINESDIR: "/usr/lib/engines-3"' 'MODULESDIR: "/usr/lib/ossl-modules"'; do
			LC_ALL=C grep -aFq "$path" "$prefix/bin/cargo" || {
				echo "Cargo lacks its configured OpenSSL path: $path" >&2; exit 1;
			}
		done
		check_static_executable "$prefix/libexec/motor-zstd"
		printf 'Motor archive encoder\n' > "$scratch/input"
		"$prefix/libexec/motor-zstd" -3 -c < "$scratch/input" | zstd -dc | cmp - "$scratch/input"
	fi
	if [ -n "$package_root" ] && { [ -d "$package_root/tools" ] || archive_expects_tools "$package_name"; }; then
		[ -d "$package_root/tools" ] || { echo "missing tools/ directory in $input" >&2; exit 1; }
		for tool in imager lorry; do
			check_static_executable "$package_root/tools/$tool"
			"$package_root/tools/$tool" --help > /dev/null
		done
		check_kloader_elf "$package_root/tools/kloader"
	fi
	for tool in rust-lld clang llvm-ar llvm-ranlib llvm-nm llvm-objcopy llvm-strip llvm-readelf rust-objcopy; do
		check_static_executable "$prefix/lib/rustlib/x86_64-unknown-linux-gnu/bin/$tool"
	done
	compile_motor_probe "$prefix" "$scratch/probe"
	echo 'Linux-host toolchain portability test passed'
)

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
