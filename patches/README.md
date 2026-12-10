# Dependency patches

## Rust compiler

The builder fetches the head of `MOTOR_JOBSERVER_BRANCH` from
[`moturus/jobserver-rs`](https://github.com/moturus/jobserver-rs)
into `src/tools/motor-jobserver` in its disposable Rust checkout.
`rust-jobserver.patch` makes Rust's manifest and lockfile use that relative path.
The fallback backend used on Motor must cancel a pending token acquisition when
its helper shuts down; otherwise native rustc can deadlock during codegen cleanup.
Bootstrap builds the Rust compiler driver against this checkout with Cargo's
locked dependencies. Native rustc and Clippy use that driver. Remove the
override when Rust selects an upstream release containing the fix.

## rust-analyzer

`rust-analyzer-test-utils.patch` applies to the same checkout, for the host
and the native analyzer. `project_root()` in the analyzer's `test-utils` crate
expanded `env!("CARGO_MANIFEST_DIR")`: the crate's absolute build directory,
which no path mapping rewrites. The analyzer links the crate and never calls
the function. The linker removes it and keeps its unwind table, whose offsets
follow the length of that path, so the host analyzer differed between checkout
locations. The patch reads the variable when the function runs; Cargo sets it
for the tests and benchmarks that call it. The builder's scan of the native
analyzer's Rust libraries fails if a build path comes back. Remove the patch
when the function no longer embeds the path.

## Native rust-analyzer

The native analyzer builds against the installed standard library. Besides
the patch above, its source rewrites are limited to the published dependencies
below. Use the published crates.io archive, not a Git checkout. Preserve its
licenses.
The build downloads the archive from crates.io, verifies its
checksum (declared in `crates.sh`), and applies the patch to a fresh source
copy in `src/tools/rust-analyzer/motor-patched-crates/` of its disposable
Rust checkout. The host and native rust-analyzer builds both use that copy.
Inside the analyzer's workspace, Cargo identifies the crate by its location
relative to the workspace root, so the analyzer does not depend on the build
directory. The copy's manifest gets an empty `[workspace]` table: the crate is
not a member of the analyzer's workspace, and Cargo fetches its locked
dependencies separately.

| Crate | Version | Published archive SHA-256 | Patch |
|---|---|---|---|
| url | 2.5.8 | `ff67a8a4397373c3ef660812acab3268222035010ab8680ec4215f38ba3d0eed` | `url-2.5.8-motor.patch` |
| inventory | 0.3.24 | `a4f0c30c76f2f4ccee3fe55a2435f691ca00c0e4bd87abe4f4a851b1d4dac39b` | `inventory-0.3.24-motor.patch` |

The URL patch drops benchmark and wasm-only test dependencies. The crates'
own unit tests are not run by the build; Motor OS's installed-tool tests
exercise them through the native rust-analyzer on a standard-image copy.

## QuickJS-NG

`quickjs-0.18.0-motor.patch` adapts the upstream `v0.18.0` tag to Motor OS:
the platform layer in `quickjs-libc.c`, a helper in `cutils.h`, and EOF
handling in the REPL. `versions.sh` names the tag and the commit it must
resolve to. The build compiles the host `qjsc` from the unpatched clone,
applies the patch to that clone, and regenerates the REPL bytecode with the
host `qjsc`. To change the patch, edit a patched clone of the tag and write
the result back with `git diff`; to move to a new release, rebase the patch
and update `MOTOR_QUICKJS_VERSION` and `MOTOR_QUICKJS_REVISION`.
