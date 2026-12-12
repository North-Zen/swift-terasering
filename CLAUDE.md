# CLAUDE.md

Terasering: two allocators for hot paths (a bump arena and a pool with generational handles), implemented in Swift.
`SPEC.md` is the source of truth and `vectors/` are the conformance cases. Do not change the meaning of the
specification here; if it is unclear or wrong, say so in the report instead of working around it.

## Commands

- Verify a change: `./scripts/verify.sh` (rules, hook tests, build, all tests). Add `--linux` to also run the Linux
  checks in a container (needs `podman machine start`; stop it afterwards, the machine has limited memory).
- Code examples: `sh scripts/check-doc-examples.sh` builds and runs every ```swift block marked `<!-- compile -->` in
  README.md and docs/USAGE.md. README.md holds usage examples only; explanations go to docs/ (SAFETY, PERFORMANCE,
  TESTING, USAGE).
- Command plugin: `sh scripts/check-plugin.sh` checks that `swift package terasering-check` refuses
  `@preconcurrency import Terasering` in a client and passes a clean one.
- Tests only: `./scripts/test.sh` (it picks a Swift 6.4 toolchain on a Mac whose default Swift is older, see
  `scripts/use-swift-6.4.sh`; the minimum is Swift 6.4 since 0.5.0).
- Hot path proof (Linux container): `sh scripts/check-zero-arc.sh`. It fails if the hot loop starts to reference
  count or allocate. Run it after touching `Arena.swift` or `Pool.swift`.
- Linux commands run as `podman run --rm -v "$PWD":/src:ro docker.io/library/swift:6.4.3 sh /src/scripts/<script>.sh`.

## Rules

- Everything is written in English. No em dashes or en dashes anywhere.
- README, docs and code comments do not name or compare with other programming languages. The one exception is the
  C shim in `tools/arc-shim/`, which only the measurement harness uses.
- Label claims honestly: Measured (you ran it and saw the output), Hypothesis, or Assessment. Never write a
  performance or zero-ARC claim that was not measured. Record measurements in `docs/RESULTS.md` with toolchain
  version, machine, power state and exact commands.
- The library target has no dependencies and does not import Foundation. Test targets may.
- Use the git identity configured on the machine. Never pass `-c user.name`, `-c user.email` or `--author`, and never
  set `GIT_AUTHOR_*` or `GIT_COMMITTER_*`. Never force push. A hook in `.claude/` blocks these.
- The repository is public. Tags, releases, visibility, license and anything else outward facing need the owner's
  approval first. Published tags are not moved.
- Hot methods in `Arena` and `Pool` are `@inlinable`; keep it that way (the measured difference is large, see RESULTS).

## Gotchas

- On a Mac with only the Command Line Tools, `Testing` is not on the default search path. `scripts/test.sh` adds it.
- Never put `import Foundation` and `import Testing` in the same test file (the cross import module is missing there).
  Foundation work lives in `VectorLoader.swift`.
- Typed `throws` closures in tests need an explicit annotation, or use the `expectError` helpers. `#expect` hides
  typed errors.
- Never create a `Pool` with a capacity near 4294967295 in a test: creation touches tens of GB.
- Do not rely on `timeout`, `bc` or `perf` being present in a container; check first.
