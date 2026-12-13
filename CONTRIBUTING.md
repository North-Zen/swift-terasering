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

## For each new Swift release

The value claims in the docs compare Terasering with baselines that allocate on every iteration. A newer optimizer may
remove those allocations, and then the comparison no longer holds. For each new Swift release, once its container image
exists, run:

  `sh scripts/optimizer-watch.sh docker.io/library/swift:<new version>`

The workflow `.github/workflows/toolchain-watch.yml` does this once a week for the latest release and for the next
and development snapshots, together with the tests, the zero reference counting check and the compile checks. A
failure there is a warning to act on, not a broken build: see the comment at the top of that file.

It runs only the validity step of `scripts/bench-linux.sh` (no timing) and prints, per toolchain, which variants
allocate per iteration. It fails if a baseline that must allocate stopped allocating, or a Terasering variant (or
another variant that must not allocate) started allocating. On a failure, record the result in `docs/RESULTS.md` and
update the docs that cite the affected baseline (`docs/CHOOSING.md`, `docs/SWIFT-PLATFORM.md`, `README.md`) before
the next release. Also run the compile checks and the zero reference counting check on the new image.

## Rules for this repository

- English only. No em dashes or en dashes.
- Label claims honestly: Measured (you ran it and saw the output), Hypothesis, or Assessment. Do not write a
  performance or reference counting claim that you did not measure. Record measurements with the toolchain version,
  machine, power state and exact commands in `docs/RESULTS.md`.
- The library target has no dependencies and does not import Foundation. Test targets may.
- Public methods on the hot path stay `@inlinable`; check `scripts/check-zero-arc.sh` after changing them.
