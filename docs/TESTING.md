# Tests, evidence and platforms

## Evidence

Measured results with toolchain versions and commands are in [RESULTS.md](RESULTS.md), including the audit
of 2026-12-11 (mutation testing, a 15 minute fuzz run, an API comparison against the previous release). Nothing is
claimed beyond what is recorded there.

## Tests

`./scripts/test.sh` (adds the Testing framework path when only the Command Line Tools are installed).
The conformance test runs every case in `vectors/`.

Requires Swift 6.4 or newer (since 0.5.0; 0.4.0 needed 6.2). Platforms: macOS 15 or newer and Linux are tested (Linux x86_64 and aarch64, macOS arm64); iOS, tvOS, watchOS, visionOS, Android and WASI are not built or tested; 32-bit and bare metal targets are built in Embedded mode, and run on wasm32, by `scripts/check-embedded.sh` (see SWIFT-PLATFORM.md); Windows is not supported (no aligned allocation function is wired up). Safe mode needs the compiler's lifetime dependency feature, which is still experimental in Swift 6.2; the package enables it for its own target, and code that only calls the library does not need to enable anything (Measured: `scripts/check-safety-compile.sh` builds consumers without the flag). See [STABILITY.md](STABILITY.md). Measured: tests, the sanitizer run, the compile checks and the zero reference counting check pass on Linux with Swift 6.4.3 (aarch64 locally, x86_64 and aarch64 in CI), and tests, the compile checks and the doc examples pass on macOS with Swift 6.4.3. `scripts/test.sh` picks a Swift 6.4 toolchain on a Mac whose default Swift is older. Usage is in [USAGE.md](USAGE.md),
changes are in [CHANGELOG.md](../CHANGELOG.md), and contributions are described in [CONTRIBUTING.md](../CONTRIBUTING.md).
