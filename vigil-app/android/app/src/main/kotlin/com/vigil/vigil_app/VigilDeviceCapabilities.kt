package com.vigil.vigil_app

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.app.role.RoleManager
import android.content.pm.PackageManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.BatteryManager
import android.net.Uri
import android.os.Build
import android.provider.ContactsContract
import android.provider.MediaStore
import android.telecom.TelecomManager
import android.telephony.TelephonyManager
import android.view.KeyEvent
import kotlin.math.max
import kotlin.math.min

object VigilDeviceCapabilities {

    private var previousVolume: Int? = null

    fun torchAvailable(context: Context): Boolean {
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return false
        return try {
            manager.cameraIdList.any { id ->
                manager.getCameraCharacteristics(id).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
            }
        } catch (_: Exception) {
            false
        }
    }

    fun torchSet(context: Context, on: Boolean): Boolean {
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return false
        return try {
            val id = manager.cameraIdList.firstOrNull { camId ->
                manager.getCameraCharacteristics(camId).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
            } ?: return false
            manager.setTorchMode(id, on)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun volumeGet(context: Context): Int {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0
        return am.getStreamVolume(AudioManager.STREAM_MUSIC)
    }

    fun volumeMax(context: Context): Int {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0
        return am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
    }

    fun volumeSet(context: Context, level: Int): Int {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val target = min(max, max(0, level))
        am.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
        return target
    }

    fun volumeAdjust(context: Context, delta: Int): Int {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0
        am.adjustStreamVolume(AudioManager.STREAM_MUSIC, delta, 0)
        return am.getStreamVolume(AudioManager.STREAM_MUSIC)
    }

    fun volumeDuck(context: Context): Int {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val current = am.getStreamVolume(AudioManager.STREAM_MUSIC)
        if (previousVolume == null) previousVolume = current
        val ducked = (max * DUCK_PERCENT) / 100
        am.setStreamVolume(AudioManager.STREAM_MUSIC, ducked, 0)
        return ducked
    }

    fun volumeRestore(context: Context): Int? {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return null
        val saved = previousVolume ?: return null
        previousVolume = null
        am.setStreamVolume(AudioManager.STREAM_MUSIC, saved, 0)
        return saved
    }

    fun mediaKey(context: Context, keyCode: Int) {
        val down = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
            putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        }
        val up = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
            putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_UP, keyCode))
        }
        context.sendBroadcast(down)
        context.sendBroadcast(up)
    }

    fun mediaPrevious(context: Context) = mediaKey(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS)

    fun appLabels(context: Context): List<Map<String, Any>> {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val resolved = pm.queryIntentActivities(intent, 0)
        return resolved.mapNotNull { info ->
            val label = info.loadLabel(pm)?.toString() ?: return@mapNotNull null
            mapOf(
                "label" to label,
                "package" to info.activityInfo.packageName,
                "component" to info.activityInfo.name
            )
        }.sortedBy { (it["label"] as String).lowercase() }
    }

    fun launchIntentByLabel(context: Context, label: String): Intent? {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val candidates: List<Pair<String, android.content.pm.ResolveInfo>> =
            pm.queryIntentActivities(intent, 0).map { info ->
            val appLabel = info.loadLabel(pm)?.toString() ?: ""
            appLabel to info
        }
        val wanted = normalizeLabel(label)
        val exact = candidates.firstOrNull {
            normalizeLabel(it.first) == wanted ||
                normalizeLabel(it.second.activityInfo?.packageName ?: "") == wanted
        }
        val loose = candidates.firstOrNull {
            val appLabel = normalizeLabel(it.first)
            appLabel.isNotEmpty() && wanted.isNotEmpty() &&
                (appLabel.contains(wanted) || wanted.contains(appLabel)) &&
                (appLabel.length <= wanted.length + 3 || wanted.length <= appLabel.length + 3)
        }
        val chosen: Pair<String, android.content.pm.ResolveInfo>? =
            exact ?: loose ?: candidates
                .map { Triple(it.first, it.second, similarity(it.first, label)) }
                .filter { it.third >= APP_MATCH_THRESHOLD }
                .maxByOrNull { it.third }
                ?.let { it.first to it.second }
        val target = chosen ?: return null
        val packageName = target.second.activityInfo?.packageName ?: return null
        val launch = pm.getLaunchIntentForPackage(packageName) ?: return null
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return launch
    }

    /** Lowercases and drops every non-letter and non-digit, so "Whats App",
     * "whatsapp" and "WhatsApp" all become the same key. */
    fun normalizeLabel(value: String): String {
        return value.lowercase().filter { it.isLetterOrDigit() }
    }

    fun similarity(a: String, b: String): Double {
        val left = a.lowercase().replace(Regex("[^a-z0-9 ]"), "").trim()
        val right = b.lowercase().replace(Regex("[^a-z0-9 ]"), "").trim()
        if (left.isEmpty() || right.isEmpty()) return 0.0
        if (left == right) return 1.0
        val leftTokens = left.split(Regex("\\s+")).toSet()
        val rightTokens = right.split(Regex("\\s+")).toSet()
        if (leftTokens.isEmpty() || rightTokens.isEmpty()) return 0.0
        val overlap = leftTokens.intersect(rightTokens).size
        return 2.0 * overlap / (leftTokens.size + rightTokens.size)
    }

    fun searchContacts(context: Context, query: String): List<Map<String, Any>> {
        if (query.isBlank()) return emptyList()

        // Fast path: a single token still works through the indexed LIKE query.
        val trimmed = query.trim()
        if (!trimmed.contains(" ")) {
            return queryContactsLike(context, trimmed)
        }

        // Fuzzy path: spoken names arrive as several tokens ("bro dayo"), and
        // the speaker may mangle one of them. Pull the name list once and score
        // every contact against the token set so a near match still resolves.
        val names = queryAllContactNames(context)
        if (names.isEmpty()) return emptyList()

        val wanted = trimmed.lowercase()
            .split(Regex("[^a-z0-9]+"))
            .filter { it.length > 1 }
        if (wanted.isEmpty()) return emptyList()

        data class Hit(val score: Double, val id: String, val name: String)

        val hits = mutableListOf<Hit>()
        for ((id, name) in names) {
            val lower = name.lowercase()
            var score = 0.0

            // Whole phrase containment is the strongest signal.
            if (lower.contains(trimmed.lowercase())) score += 3.0

            // Every requested token present somewhere in the name.
            var matchedTokens = 0
            for (token in wanted) {
                if (lower.contains(token)) {
                    matchedTokens++
                    score += 1.0
                } else if (closestTokenDistance(lower, token) <= 2) {
                    // Near miss, e.g. "dayo" typed for "dayo"/"dayo" spelling drift.
                    score += 0.4
                }
            }
            if (matchedTokens == wanted.size && wanted.size > 1) score += 1.5

            // Token-set overlap against the contact name.
            score += similarity(wanted.joinToString(" "), lower)

            if (score > 0.0) hits.add(Hit(score, id, name))
        }

        hits.sortByDescending { it.score }
        val top = hits.take(CONTACT_LIMIT)
        return top.map { hit ->
            mapOf(
                "id" to hit.id,
                "name" to hit.name,
                "number" to (contactNumber(context, hit.id) ?: ""),
                "score" to hit.score,
            )
        }
    }

    /** Small edit-distance style check so a misheard name still ranks. */
    private fun closestTokenDistance(haystack: String, token: String): Int {
        var best = Int.MAX_VALUE
        var start = 0
        while (true) {
            val found = haystack.indexOf(token.first(), start)
            if (found < 0) break
            val slice = haystack.substring(found, minOf(haystack.length, found + token.length + 2))
            val distance = kotlin.math.abs(slice.length - token.length)
            if (distance < best) best = distance
            start = found + 1
        }
        return best
    }

    private fun queryContactsLike(context: Context, query: String): List<Map<String, Any>> {
        val projection = arrayOf(
            ContactsContract.Contacts._ID,
            ContactsContract.Contacts.DISPLAY_NAME_PRIMARY,
            ContactsContract.Contacts.HAS_PHONE_NUMBER
        )
        val results = mutableListOf<Map<String, Any>>()
        try {
            context.contentResolver.query(
                ContactsContract.Contacts.CONTENT_URI,
                projection,
                "${ContactsContract.Contacts.DISPLAY_NAME_PRIMARY} LIKE ?",
                arrayOf("%$query%"),
                "${ContactsContract.Contacts.DISPLAY_NAME_PRIMARY} ASC"
            )?.use { cursor ->
                val idIndex = cursor.getColumnIndex(ContactsContract.Contacts._ID)
                val nameIndex = cursor.getColumnIndex(ContactsContract.Contacts.DISPLAY_NAME_PRIMARY)
                while (cursor.moveToNext() && results.size < CONTACT_LIMIT) {
                    val name = cursor.getString(nameIndex) ?: continue
                    val contactId = cursor.getString(idIndex)
                    val number = contactNumber(context, contactId) ?: ""
                    results.add(mapOf("id" to contactId, "name" to name, "number" to number))
                }
            }
        } catch (_: Exception) {
            return emptyList()
        }
        return results
    }

    /** Every contact id and display name, used by the fuzzy matcher. */
    private fun queryAllContactNames(context: Context): List<Pair<String, String>> {
        val projection = arrayOf(
            ContactsContract.Contacts._ID,
            ContactsContract.Contacts.DISPLAY_NAME_PRIMARY
        )
        val out = mutableListOf<Pair<String, String>>()
        try {
            context.contentResolver.query(
                ContactsContract.Contacts.CONTENT_URI,
                projection,
                null,
                null,
                "${ContactsContract.Contacts.DISPLAY_NAME_PRIMARY} ASC"
            )?.use { cursor ->
                val idIndex = cursor.getColumnIndex(ContactsContract.Contacts._ID)
                val nameIndex = cursor.getColumnIndex(ContactsContract.Contacts.DISPLAY_NAME_PRIMARY)
                while (cursor.moveToNext()) {
                    val name = cursor.getString(nameIndex) ?: continue
                    val id = cursor.getString(idIndex) ?: continue
                    out.add(id to name)
                }
            }
        } catch (_: Exception) {
            return emptyList()
        }
        return out
    }

    fun contactNumber(context: Context, contactId: String): String? {
        val projection = arrayOf(ContactsContract.CommonDataKinds.Phone.NUMBER)
        try {
            context.contentResolver.query(
                ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                projection,
                "${ContactsContract.CommonDataKinds.Phone.CONTACT_ID} = ?",
                arrayOf(contactId),
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    return cursor.getString(0)
                }
            }
        } catch (_: Exception) {
            return null
        }
        return null
    }

    fun contactNameForNumber(context: Context, number: String): String? {
        val uri = Uri.withAppendedPath(
            ContactsContract.PhoneLookup.CONTENT_FILTER_URI,
            Uri.encode(number)
        )
        return try {
            context.contentResolver.query(
                uri,
                arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME),
                null,
                null,
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    fun activeMediaController(context: Context): MediaController? {
        val manager =
            context.getSystemService(Context.MEDIA_SESSION_SERVICE) as? MediaSessionManager
                ?: return null
        if (android.os.Build.VERSION.SDK_INT < 23) return null
        val controllers = manager.getActiveSessions(null as android.content.ComponentName?)
        return controllers.firstOrNull { controller ->
            controller.sessionInfo != null || controller.playbackState != null
        } ?: controllers.firstOrNull()
    }

    fun mediaSeek(context: Context, seconds: Int): Boolean {
        val controller = activeMediaController(context) ?: return false
        val state = controller.playbackState ?: return false
        val current = state.position
        val target = (current + seconds * 1000L).coerceAtLeast(0L)
        controller.transportControls.seekTo(target)
        return true
    }

    fun mediaPosition(context: Context): Long? {
        val controller = activeMediaController(context) ?: return null
        val state = controller.playbackState ?: return null
        if (state.state != PlaybackState.STATE_PLAYING &&
            state.state != PlaybackState.STATE_PAUSED
        ) {
            return null
        }
        return state.position
    }

    fun batteryLevel(context: Context): Int {
        val intent = context.registerReceiver(
            null,
            IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        ) ?: return 0
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        if (level < 0 || scale <= 0) return 0
        return ((level * 100f) / scale).toInt()
    }

    fun placeCall(context: Context, number: String): Boolean {
        return try {
            val intent = Intent(Intent.ACTION_CALL, Uri.parse("tel:${number.trim()}"))
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun answerCall(context: Context): Map<String, Any> {
        val telecom = context.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
            ?: return mapOf("ok" to false, "reason" to "no_telecom")
        if (callState(context) != "ringing") {
            return mapOf("ok" to false, "reason" to "not_ringing")
        }
        return try {
            telecom.acceptRingingCall()
            mapOf("ok" to true, "reason" to "answered")
        } catch (_: SecurityException) {
            mapOf("ok" to false, "reason" to "needs_default_dialer")
        } catch (_: Exception) {
            mapOf("ok" to false, "reason" to "failed")
        }
    }

    fun requestDialerRole(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val roleManager = context.getSystemService(Context.ROLE_SERVICE) as? RoleManager
            ?: return false
        if (!roleManager.isRoleAvailable(RoleManager.ROLE_DIALER)) return false
        if (roleManager.isRoleHeld(RoleManager.ROLE_DIALER)) return true
        return try {
            val intent = roleManager.createRequestRoleIntent(RoleManager.ROLE_DIALER)
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun callState(context: Context): String {
        val tm = context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager ?: return "unknown"
        return try {
            when (tm.callState) {
                TelephonyManager.CALL_STATE_RINGING -> "ringing"
                TelephonyManager.CALL_STATE_OFFHOOK -> "in_call"
                TelephonyManager.CALL_STATE_IDLE -> "idle"
                else -> "unknown"
            }
        } catch (_: SecurityException) {
            "unknown"
        }
    }

    fun musicApps(context: Context): List<String> {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_VIEW).setType("audio/*")
        return try {
            pm.queryIntentActivities(intent, 0)
                .map { it.activityInfo.packageName }
                .distinct()
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun openAppStore(context: Context, packageName: String): Boolean {
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$packageName"))
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    const val DUCK_PERCENT = 35
    const val APP_MATCH_THRESHOLD = 0.82
    const val CONTACT_LIMIT = 20
}
