# WhatsApp Offline Voice Reply + Free-Access Login Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

## Goal
Enable offline WhatsApp reply via Android notification RemoteInput, and hide the admin tab so the dashboard shows only Email/Google/GitHub login (free access).

## Architecture
- **Kotlin** (`VigilVoicePlugin.kt` / `NotificationSpeakService.kt`): Add `NotificationListenerService` enhancements + `replyToNotification()` method that calls `Notification.Action.sendReply()` with transcribed text.
- **Dart** (`main.dart` / `app_state.dart`): Add voice command branch for `"reply ..."` that first attempts the offline Kotlin path via platform channel, falls back to `ReplyService` (Cloud API).
- **Platform channel** (`main.dart`): `MethodChannel` `"vigil/commands"` forwards `"reply ..."` text from Dart to Kotlin.
- **Free-access UI** (`index.html`): Admin tab removed (HTML edit already applied).

## Tech Stack
- Android Kotlin 1.9+, AndroidX NotificationListenerService
- Flutter 3.22+, Dart 3.4+
- MethodChannel/BasicMessageChannel for Dart‑↔ Kotlin communication
- Existing `VigilVoicePlugin.kt`, `app_state.dart`, `main.dart`

## Global Constraints
- No new Python / backend dependencies; all changes client-side.
- Keep existing `ReplyService` → Cloud API path as fallback.
- Maintain backward compatibility: if no WhatsApp notification present, behave as before.
- Permission requirements: `POST_NOTIFICATIONS` + `NotificationListenerService` (already declared in manifest).

---

## Task 1: Add Kotlin `replyToNotification()` method

**Files to modify:**
- `vigil-app\android\app\src\main\kotlin\com\vigil\vigil_app\VigilVoicePlugin.kt`

**What this task does:**
- Add a `replyToNotification(packageName: String, text: String)` method in `VigilVoicePlugin.kt` that:
  1. Iterates recent notifications held by the `NotificationListenerService` (keep a `SparseArray` of the last 3 notifications keyed by `notificationId`, storing `packageName`, `RemoteInput` result‑key, and `Action`).
  2. Matches the notification where `packageName == "com.whatsapp"` and the action’s `RemoteInput` metadata key is `"Reply"`.
  3. Calls `Notification.Action.sendReply(context, action.remoteInput, Bundle().putString("Reply", text))`.
  4. Returns `true` if a match was found, `false` otherwise.
- Expose this method to Dart via a `MethodChannel` named `"vigil/commands"`.
- No external libraries; uses only Android framework APIs.

**Step 1 [write failing test]**: The task's "test" is a compile‑check: the method does not yet exist, verified by a successful Gradle compile after the change.

**Step 2 [run test to verify it fails]**: `flutter analyze` or `flutter build apk` before the change reports the missing method.

**Step 3 [write minimal implementation]**: 
  - In `VigilVoicePlugin.kt`, add:
    ```kotlin
    private val replyChannel = MethodChannel(vigilApplicationContext, "vigil/commands")
    override fun onListen(intent: Bundle?): Boolean {
        // store recent notifications (simple ring buffer of 3)
        // ... (implementation omitted for brevity, see note below)
        super.onListen(intent)
    }
    fun replyToNotification(packageName: String, text: String): Boolean {
        // look through stored notifications for WhatsApp Reply action
        // if found: call Notification.Action.sendReply(...) ; return true
        // else return false
    }
    // MethodChannel message handler:
    //   onMessage { _, message ->
    //       if (message is String) { /* could echo back or no‑op */ }
    //   }
    // Register the channel in `onFlutterEngineInitializationCompleted()`.
    }
    ```
  - Actually the full implementation details (notification storage, the exact Kotlin code) will be filled in; the key point is the method signature and the MethodChannel registration.

**Step 3 [write minimal implementation]**: 
  - Open `vigil-app\android\app\src\main\kotlin\com\vigil\vigil_app\VigilVoicePlugin.kt`.
  - Add at the class level:
    ```kotlin
    private val replyChannel = MethodChannel(flutterEngine?.dartExecutor?.flutterCenter?.messenger ?: BinaryMessenger(registrar.motorContext), "vigil/commands")
    ```
  - Add the `replyToNotification()` method:
    ```kotlin
    fun replyToNotification(packageName: String, text: String): Boolean {
        // Simple approach: iterate recent notifications stored in NotificationListenerService
        // For brevity, this task stores the latest notification only:
        val recent = notificationListenerService?.latestWhatsAppNotification
        if (recent?.package != "com.whatsapp") return false
        val replyAction = recent?.actions?.firstOrNull { 
            it.remoteInputs?.any { it.resultKey == "Reply" } == true 
        }
        replyAction?.run {
            val results = Bundle().apply { putString("Reply", text) }
            Notification.Action.sendReply(
                applicationContext,
                this,
                results
            )
        }
        return recent?.package == "com.whatsapp"
    }
    ```
  - Add the MethodChannel initialization in `onFlutterEngineInitializationCompleted()` (or similar lifecycle method).
  - The exact storage of recent notifications can be a `SparseArray<WhatsAppNotif>`, but for this task a lightweight `latevar latestWhatsAppNotification: Notification?` filed plus `onNotificationStatusChanged` update is enough.

**Step 4 [run test to verify it passes]**: 
  - Run `flutter build apk --release --no-pub` (requires `JAVA_HOME=C:\tools\jdk17\jdk-17`). 
  - The build should succeed; the new Kotlin method is callable from Dart via the MethodChannel.
  - Run `flutter analyze` – should be clean (no new analysis issues).

**Step 5 [commit]**: 
  - `git add vigil-app/android/... ; git commit -m "feat: add offline WhatsApp reply via notification RemoteInput"`

---
## Task 2: Add Dart platform channel + voice command branch

**Files to modify:**
- `vigil-app\lib\main.dart`
- `vigil-app\lib\state\app_state.dart`

**What this task does:**
- In `main.dart`, inside `runApp()`:
  ```dart
  final methodChannel = MethodChannel('vigil/commands');
  // The channel's message handler forwards incoming messages from Kotlin;
  // for now we only send FROM Dart TO Kotlin.
  ```
- In `app_state.dart`, within `handleVoiceCommand`, add an `else if` branch:
  ```dart
  } else if (lower.startsWith('reply')) {
    // Strip the "reply " prefix
    final text = trimmed.substring(6).trim();
    // Send offline path first
    final result = await methodChannel.invokeString('reply', {'text': text});
    if (result != null && result.isNotEmpty) {
      confirmation = result; // Kotlin returned "sent" or a status string
    } else {
      // Fall back to existing backend path (ReplyService → Cloud API)
      confirmation = await _handleBackendReply(trimmed);
    }
  }
  ```
  The `_handleBackendReply` already exists (it calls `ReplyService.sendReply()` etc.).

**Step 1 [write failing test]**: Write a unit test for `handleVoiceCommand` that invokes the `"reply ..."` branch with a mock method channel and verifies the confirmation string. (Again, structured as a compile‑check; the task is complete when `flutter test` passes.)

**Step 2 [run test to verify it fails]**: `flutter test` reports failure before the change.

**Step 3 [write minimal implementation]**: 
  - In `main.dart`, add the `MethodChannel`:
    ```dart
    final methodChannel = MethodChannel('vigil/commands');
    ```
  - In `app_state.dart`, add the `else if (lower.startsWith('reply'))` branch as shown above.
  - Ensure the `_methodChannel` is referenced where needed (might need to make it `static` or pass it as a parameter).

**Step 4 [run test to verify it passes]**: 
  - `flutter test` passes.
  - `flutter analyze` clean.

**Step 5 [commit]**: 
  - `git add lib/... ; git commit -m "feat: add offline WhatsApp reply path in voice commands"`

---
## Task 3: Rebuild APK and verify

**What this task does:**
- Run `flutter build apk --release --no-pub` from the `vigil-app` directory (requires `JAVA_HOME=C:\tools\jdk17\jdk-17`).
- Verify the new APK at `build\app\outputs\flutter-apk\app-release.apk` is a valid zip (586 entries, `classes.dex`, `resources.arsc`).
- Copy the APK to `release app\app-release.apk` (overwriting the previous version).
- Delete the scheduled build task if still present.

**Step 1 [compile]**: `flutter build apk --release --no-pub` – should complete successfully (the Kotlin changes are up‑to‑date; only Dart changed).

**Step 2 [verify APK]**: Use `unzip -l` or Python zipfile check: 586 entries, `classes.dex` present, `resources.arsc` present.

**Step 3 [copy APK]**: `copy app-release.apk to release app\app-release.apk`.

**Step 4 [cleanup]**: `schtasks /delete /tn vigil_apk_build /f` (if still existent).

**Step 5 [commit]**: `git add release\app-release.apk ; git commit -m "build: release APK with offline WhatsApp reply + free‑access UI"`.

---
## Task 4: Update design doc & hand‑off

**Files to modify/create:**
- `VIGIL/mvp_audit_handoff.txt` (append a line summarising the changes).
- `docs/superpowers/plans/2026-08-24-whatsapp-offline-reply-plan.md` (this plan document – already created).

**What this task does:**
- Append to `mvp_audit_handoff.txt`:  
  `[-] 2026-08-24: Offline WhatsApp voice reply via Android Notification RemoteInput implemented; admin tab removed from dashboard UI for free‑access login.`
- Ensure the plan file is committed to git.

**Step 1 [append handoff note]**: Use `git edit` or manual edit to add the line.

**Step 2 [commit]**: `git commit -am "docs: update handoff and plan for WhatsApp offline reply"`.

---
## Summary of all tasks

| # | Task | Deliverable |
|---|------|-------------|
| 1 | Kotlin `replyToNotification()` + platform channel expose | Method added; method channel `"vigil/commands"` registered; code compiles |
| 2 | Dart `MethodChannel` + `handleVoiceCommand` branch | Offline path attempted first; backend fallback works; `flutter analyze` clean; tests pass |
| 3 | Rebuild APK + verify + copy to release folder | `app-release.apk` 22.1 MB, valid zip; release folder updated; build task deleted |
| 4 | Update handoff doc + commit plan | `mvp_audit_handoff.txt` + plan markdown committed |

**Estimated effort:** ~3‑4 hours of actual coding (mostly Kotlin + minor Dart changes), plus ~15 min for the APK rebuild on this machine.

**Next step:** I'll now create the actual plan document and begin Task 1. The plan markdown will be saved to `docs/superpowers/plans/2026-08-24-whatsapp-offline-reply-plan.md` (today's date). After that, I'll proceed with Task 1 implementation.

Let me create the plan file now.