# Contributing

Terasering is experimental and small on purpose. Before changing behavior, read [SPEC.md](SPEC.md): this package
implements it, and changes to the meaning of an operation belong in the specification first.

## Checks that must pass

- `./scripts/verify.sh` runs the repository rules, the hook tests, the build and all tests. Add `--linux` to also run
  the Linux checks below in a container. It lists any check it did not run.

- `./scripts/test.sh` (or `swift test`): unit tests, model-based tests and the conformance test over `vectors/`.
- Linux, from the repository root, with a Swift container image:
  `podman run --rm -v "$PWD":/src:ro swift:6.4.3 sh /src/scripts/asan-linux.sh`
  `podman run --rm -v "$PWD":/src:ro swift:6.4.3 sh /src/scripts/check-zero-arc.sh`
  `podman run --rm -v "$PWD":/src:ro swift:6.4.3 sh /src/scripts/check-safety-compile.sh`
  `podman run --rm -v "$PWD":/src:ro swift:6.4.3 sh /src/scripts/bench-linux.sh` (baseline benchmark, about 5 minutes, prints BENCH VALID or BENCH INVALID)
  The second one fails if the hot path starts to reference count or allocate (in either mode). The third checks what the
  compiler must accept and refuse for safe mode and for moving types between tasks (it also runs on macOS).

## Rules for this repository

- English only. No em dashes or en dashes.
- Label claims honestly: Measured (you ran it and saw the output), Hypothesis, or Assessment. Do not write a
  performance or reference counting claim that you did not measure. Record measurements with the toolchain version,
  machine, power state and exact commands in `docs/RESULTS.md`.
- The library target has no dependencies and does not import Foundation. Test targets may.
- Public methods on the hot path stay `@inlinable`; check `scripts/check-zero-arc.sh` after changing them.
