#!/usr/bin/env bash
# The standalone LLVM/Clang that System Clang builds: the compilers and tools
# of every later stage. Nothing compiled by System Clang is shipped.

# An LLVM build tree holds the named programs and its static libraries.
toolchain_validate_llvm() {
	local name="$1" build="$2" binary library library_files
	shift 2
	for binary in "$@"; do
		[ -x "$build/bin/$binary" ] ||
			toolchain_die "$name LLVM lacks $binary: $build" || return
	done
	library_files="$("$build/bin/llvm-config" --link-static --libfiles)" ||
		toolchain_die "$name llvm-config cannot list static libraries" || return
	[ -n "$library_files" ] ||
		toolchain_die "$name llvm-config listed no static libraries" || return
	for library in $library_files; do
		[ -f "$library" ] ||
			toolchain_die "$name LLVM lacks static library: $library" || return
	done
}

toolchain_validate_standalone_llvm() {
	toolchain_validate_llvm standalone "$1" clang clang++ lld ld.lld llvm-ranlib \
		llvm-readelf llvm-config "${MOTOR_RUST_BOOTSTRAP_LLVM_TOOLS[@]}"
}

toolchain_configure_llvm() {
	local llvm="$1" build="$2"
	shift 2
	cmake -S "$llvm/llvm" -B "$build" \
		-G "$MOTOR_STANDALONE_LLVM_GENERATOR" \
		-DCMAKE_BUILD_TYPE="$MOTOR_STANDALONE_LLVM_BUILD_TYPE" \
		-DLLVM_ENABLE_ASSERTIONS="$MOTOR_STANDALONE_LLVM_ASSERTIONS" \
		-DLLVM_ENABLE_PROJECTS="$MOTOR_STANDALONE_LLVM_PROJECTS" \
		-DLLVM_TARGETS_TO_BUILD="$MOTOR_LLVM_TARGETS" \
		-DLLVM_INCLUDE_TESTS="$MOTOR_STANDALONE_LLVM_INCLUDE_TESTS" "$@"
}

toolchain_build_standalone_llvm() {
	local llvm="$1" build="$2"
	toolchain_log "configuring standalone host LLVM/Clang/LLD"
	toolchain_configure_llvm "$llvm" "$build" \
		-DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" || return
	toolchain_log "building standalone host LLVM/Clang/LLD"
	ninja -C "$build" "${MOTOR_STANDALONE_LLVM_NINJA_TARGETS[@]}" || return
	toolchain_log "validating standalone host LLVM/Clang/LLD"
	toolchain_validate_standalone_llvm "$build"
}
