# Screen OCR to Clipboard Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** Let the user say a screen-capture command while any app is in front, OCR the visible screen on-device, and copy the extracted text to the clipboard for pasting into ChatGPT.

**Architecture:** The existing AccessibilityService captures the current display with `takeScreenshot` (Android 11+). ML Kit text recognition runs on the bitmap on-device. The Flutter voice intent calls a new native `capture_screen_text` method, copies the returned text through the existing clipboard channel, and speaks only a character-count confirmation. No image or OCR text is written to disk or sent to a provider.

**Tech Stack:** Flutter/Dart, Android Kotlin, AccessibilityService, ML Kit Text Recognition, existing `com.vigil/native` MethodChannel.

## Global Constraints

- On-device OCR only for the copy path; no backend upload.
- Explicit voice trigger only; no passive or scheduled screenshots.
- Do not speak, log, or persist screen contents.
- Android 11 (API 30) minimum for screenshot capture; return `unsupported` on older versions.
- Accessibility service must be enabled; return `accessibility_off` when it is not.
- Preserve existing `read the screen` behavior (`a11y_read`).
- Never claim device behavior was tested without a physical device.
- Backend vision is an optional future analysis path, never a dependency of OCR-to-clipboard.

## Optional vision fallback (documented, not required for this build)

Provider inventory checked 2026-10-27:

| Provider | Current state | Vision candidates |
|---|---|---|
| GMI | key configured, but live OCR test returned 429 for NVIDIA Nemotron 3.5 Super VL and 402 for MiniMax-M3 | `nvidia/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-BF16`, `MiniMaxAI/MiniMax-M3`, Qwen3.8 27B/35B |
| Groq | key returned 401 | Qwen3.8 27B vision |
| OpenRouter | chat returned 401 | `nvidia/nemotron-3.5-super-vl:free` |
| NVIDIA NIM | not configured | Llama 3.2 11B/90B Vision, Llama 4 Scout/Maverick, Nemotron Nano VL 8B/12B, Qwen3.5 35B-A3B |
| OpenAI | not configured | `gpt-4o-mini` default |

NVIDIA NIM is OpenAI-compatible (`https://integrate.api.nvidia.com/v1`). Adding it requires `NVIDIA_API_KEY`, a documented model ID, and an explicit user action such as "ask AI about this screen". Do not wire cloud vision into the clipboard path.

## File Structure

- `vigil-app/lib/services/assistant_services.dart` - add `ScreenOcrService`; make clipboard copy return success.
- `vigil-app/lib/state/app_state.dart` - add `screenOcr` intent, handler, truthful confirmations; preserve existing `screen`.
- `vigil-app/android/app/src/main/kotlin/com/vigil/vigil_app/VigilAccessibilityService.kt` - retain service instance, capture display, run ML Kit.
- `vigil-app/android/app/src/main/kotlin/com/vigil/vigil_app/VigilVoicePlugin.kt` - add `capture_screen_text` method channel case.
- `vigil-app/android/app/build.gradle` - add bundled ML Kit text-recognition dependency.
- `vigil-app/test/state/app_state_test.dart` - OCR intent, copy, error, and sequential app-launch tests.
- `VIGIL/docs/production/04-VOICE-ROUTER.md`, `06-CAPABILITY-REGISTRY.md`, `07-CONNECTORS.md`, `08-SECURITY-PRIVACY-COMPLIANCE.md`, `09-TESTING.md`, `10-ROADMAP.md`, `12-DESIGN-REQUIREMENTS.md` - truthfully document the capability and fallback.
- `Hackathon/PLAN_PROGRESS_APP_STATE.md`, `progress.md`, `README.md` - build status and verification.

## Tasks

### Task 1: Voice intent and clipboard behavior (TDD)

**Files:**
- Modify: `vigil-app/test/state/app_state_test.dart`
- Modify: `vigil-app/lib/services/assistant_services.dart`
- Modify: `vigil-app/lib/state/app_state.dart`

**Interfaces:**
- Produces: `ScreenOcrService.capture() -> Future<ScreenOcrResult>` where `ScreenOcrResult` has `text`, `chars`, `error`.
- Produces: `ClipboardService.copy(String) -> Future<bool>`.
- Produces intent `screenOcr`.

- [x] Write failing tests for "screenshot", "copy screen text", "OCR this screen", "read the screen into my clipboard".
- [x] Write failing tests for `accessibility_off`, `unsupported`, empty text, and clipboard success.
- [x] Write a failing sequential-command test: open WhatsApp, open Facebook, torch on.
- [x] Run `flutter test test/state/app_state_test.dart` and confirm the new tests fail for missing behavior.
- [x] Implement the intent parser, service wrapper, handler, and boolean clipboard result.
- [x] Re-run the focused test file until green.

### Task 2: Native screenshot and on-device OCR

**Files:**
- Modify: `vigil-app/android/app/build.gradle`
- Modify: `vigil-app/android/app/src/main/kotlin/com/vigil/vigil_app/VigilAccessibilityService.kt`
- Modify: `vigil-app/android/app/src/main/kotlin/com/vigil/vigil_app/VigilVoicePlugin.kt`

**Interfaces:**
- Produces: native method `capture_screen_text` returning a map `{text, chars, error}`.
- Error tokens: `accessibility_off`, `unsupported`, `secure_window`, `busy`, `timeout`, `ocr_failed`, `capture_failed`.

- [x] Add bundled `com.google.mlkit:text-recognition`.
- [x] Keep a static service reference and implement API-gated `takeScreenshot`.
- [x] Convert `HardwareBuffer` to a software bitmap, OCR it, recycle the software bitmap and close the buffer.
- [x] Add a single-flight guard and timeout.
- [x] Add the method-channel case.
- [x] Compile release Kotlin.

### Task 3: Documentation and verification

- [x] Update production docs and project progress files with exact verified results and unverified device behavior.
- [x] Run `flutter analyze`, full Flutter tests, backend pytest, and Kotlin release compilation.
- [x] Review the OCR/voice path and connector demo path for production risks; fix findings.
  - Reviewed 2026-10-27/28. OCR path: no content logging/upload/storage found; native
    single-flight/timeout/resource handling acceptable. Release signing was
    configured after review; no open OCR-path finding.
- [x] Rebuild the release APK and record size, timestamp, and SHA256.
  - Built 87,513,443 bytes, 2026-10-28 15:18, SHA256 `06F18068...9704`.
  - Release-signed with CN=VIGIL; keystore outside git, signing values in .env.

## Background-listening confirmation

The native recognizer is independent of the visible activity; `VigilForegroundService` keeps the process alive and `_openApp` does not stop recognition. Chained commands are unit-tested, but Android background microphone behavior must still be confirmed on the physical phone because no adb device is available here.
