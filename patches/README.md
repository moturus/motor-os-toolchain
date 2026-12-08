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

## Native rust-analyzer

The native analyzer builds against the installed standard library. Its
remaining source rewrites are limited to the published dependencies below.
Use the published crates.io archive, not a Git checkout. Preserve its licenses.
The build downloads the archive from crates.io, verifies its
checksum (declared in `crates.sh`), and applies the patch to a fresh source
copy under `build/patched-crates/`. The host and native
rust-analyzer builds both use that copy.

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
