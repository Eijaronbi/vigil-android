# Android CI acceptance

Every push and PR runs analysis, Flutter (including widgets), selector and deployment-script tests and APK builds. Only non-PR main/master builds may receive signing inputs. Unsigned builds are not releases. The backend checks run independently. A push-only NVIDIA probe prints each missing secret name through the profile gate; PR code never needs model credentials.

Pushes get one Android 34 smoke test. PRs and manual runs expand to five API levels × four size/density combinations, up to 20 concurrent runners subject to capacity. GitHub's matrix isolates each Android SDK AVD. ReactiveCircus/android-emulator-runner (pinned commit) manages KVM boot and teardown; `tools/ci/run_avd.sh` sizes the display and installs the shared debug APK. ADB UI Automator checks permission onboarding, offline status, Links and resume. Failed UI runs retain diagnostics. This does not test live connectors, mic, lock screen, ARM or signed release.
