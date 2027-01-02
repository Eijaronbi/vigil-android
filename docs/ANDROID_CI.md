# Android CI acceptance

Every push and PR runs the Flutter suite (including widget tests), static analysis,
selector tests and APK builds. Only main/master outside PRs may receive signing
inputs. Unsigned builds are compile checks, not releases.

Pushes get a single Android 34 smoke test. PRs and manual runs expand to five
API levels × four size/density combinations, up to 20 concurrent jobs subject to
runner capacity. This avoids running two full matrices per PR update. Each runner
boots one clean SDK AVD with KVM, downloads the same debug APK from this run,
and uses UI Automator via adb. No external farm credentials or third-party
emulator action are needed. See tools/ci/run_avd.sh for runner prerequisites.

The test expects no backend on localhost:8002. It proceeds without granting
permissions, checks the offline indicator, opens Links and verifies the screen
survives background/foreground. Inspect per-job artifacts on failure. This is
not a live connector, microphone, lock screen, ARM or signed-release test.
