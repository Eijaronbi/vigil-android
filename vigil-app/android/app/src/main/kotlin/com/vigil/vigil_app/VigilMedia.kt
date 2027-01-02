package com.vigil.vigil_app

import android.content.ContentUris
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.AudioFocusRequest
import android.content.Intent
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import java.io.File

object VigilMedia {

    private var player: MediaPlayer? = null
    private var recorder: MediaRecorder? = null
    private var recording: File? = null
    private var queue: List<Map<String, Any>> = emptyList()
    private var index: Int = -1
    private var lastError: String = ""

    fun list(context: Context, query: String): List<Map<String, Any>> {
        val projection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.DATA,
        )
        val trimmed = query.trim()
        val selection: String?
        val args: Array<String>?
        if (trimmed.isEmpty()) {
            selection = null
            args = null
        } else {
            selection = "(${MediaStore.Audio.Media.TITLE} LIKE ? OR " +
                "${MediaStore.Audio.Media.ARTIST} LIKE ? OR " +
                "${MediaStore.Audio.Media.ALBUM} LIKE ?)"
            args = arrayOf("%$trimmed%", "%$trimmed%", "%$trimmed%")
        }
        val rows = mutableListOf<Map<String, Any>>()
        try {
            context.contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                args,
                "${MediaStore.Audio.Media.TITLE} ASC",
            )?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
                val artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
                val albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
                val durationCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
                val dataCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
                while (cursor.moveToNext() && rows.size < 500) {
                    rows.add(
                        mapOf(
                            "id" to cursor.getLong(idCol),
                            "title" to cleanTitle(cursor.getString(titleCol) ?: ""),
                            "artist" to cleanTitle(cursor.getString(artistCol) ?: ""),
                            "album" to cleanTitle(cursor.getString(albumCol) ?: ""),
                            "raw_title" to (cursor.getString(titleCol) ?: ""),
                            "path" to (cursor.getString(dataCol) ?: ""),
                            "duration_ms" to cursor.getLong(durationCol),
                        ),
                    )
                }
            }
        } catch (_: Exception) {
            return emptyList()
        }
        return rows
    }

    fun hasPermission(context: Context) = VigilPermissions.check(context, "media_audio")

    private var musicContext: Context? = null
    private var focus: AudioFocusRequest? = null

    private fun startMusic(context: Context, current: MediaPlayer) {
        val app = context.applicationContext
        val manager = app.getSystemService(AudioManager::class.java)
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener { change ->
                if (change < 0 && player === current) pause()
            }.build()
        check(manager.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            "Audio focus unavailable. Open Vigil and try again."
        }
        musicContext = app
        focus = request
        current.start()
        app.startForegroundService(Intent(app, VigilPlaybackService::class.java))
    }

    private fun abandonMusic() {
        val app = musicContext ?: return
        focus?.let { app.getSystemService(AudioManager::class.java).abandonAudioFocusRequest(it) }
        focus = null
        app.stopService(Intent(app, VigilPlaybackService::class.java))
    }

    fun play(context: Context, trackId: Long): Boolean = playResult(context, trackId)["ok"] == true

    fun playResult(context: Context, trackId: Long): Map<String, Any> {
        if (!hasPermission(context)) return mapOf("ok" to false, "reason" to "Allow music access in Vigil.")
        val uri = ContentUris.withAppendedId(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            trackId,
        )
        if (startUri(context, uri, null)) {
            return mapOf("ok" to true, "id" to trackId, "reason" to "")
        }
        val path = pathFor(context, trackId)
        val ok = if (path.isEmpty()) false else startUri(context, null, path)
        val track = queue.getOrNull(index)
        return mapOf(
            "ok" to ok,
            "id" to trackId,
            "title" to (track?.get("title") ?: ""),
            "reason" to if (ok) "" else "the phone could not play that file: $lastError",
        )
    }

    private fun pathFor(context: Context, trackId: Long): String {
        return try {
            context.contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                arrayOf(MediaStore.Audio.Media.DATA),
                "${MediaStore.Audio.Media._ID} = ?",
                arrayOf(trackId.toString()),
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) ?: "" else ""
            } ?: ""
        } catch (_: Exception) {
            ""
        }
    }

    fun cleanTitle(raw: String): String {
        var text = raw
        text = text.replace(Regex("\\([^)]*\\)"), " ")
        text = text.replace(Regex("\\[[^]]*]"), " ")
        text = text.replace("_", " ")
        text = text.replace(Regex("\\s*[-–—]\\s*"), " - ")
        text = text.replace(Regex("\\s+"), " ").trim()
        return text
    }

    private fun tokens(value: String): Set<String> {
        return cleanTitle(value)
            .lowercase()
            .split(Regex("[^a-z0-9]+"))
            .filter { it.isNotBlank() && it.length > 1 }
            .toSet()
    }

    private fun score(row: Map<String, Any>, wanted: String): Double {
        val wantedTokens = tokens(wanted)
        if (wantedTokens.isEmpty()) return 0.0
        val title = cleanTitle((row["title"] as String).lowercase())
        val artist = cleanTitle((row["artist"] as String).lowercase())
        val album = cleanTitle((row["album"] as String).lowercase())
        val titleTokens = tokens(title)
        val artistTokens = tokens(artist)
        val albumTokens = tokens(album)
        if (titleTokens.containsAll(wantedTokens)) return 1.0
        if (titleTokens.intersect(wantedTokens).isEmpty() &&
            artistTokens.intersect(wantedTokens).isEmpty() &&
            albumTokens.intersect(wantedTokens).isEmpty()
        ) {
            return 0.0
        }
        val overlap = wantedTokens.intersect(titleTokens).size
        val artistHit = wantedTokens.intersect(artistTokens).size
        val albumHit = wantedTokens.intersect(albumTokens).size
        val coverage = overlap.toDouble() / wantedTokens.size
        val boost = if (artistHit > 0) 0.15 else 0.0
        val albumBoost = if (albumHit > 0) 0.05 else 0.0
        return (coverage * 0.8 + boost + albumBoost).coerceAtMost(0.99)
    }

    fun playTitle(context: Context, title: String): Map<String, Any> {
        if (!hasPermission(context)) return mapOf("ok" to false, "permission" to true,
            "reason" to "Open Music and grant music access to play a song.")
        val wanted = title.trim().lowercase()
        val all = list(context, "")
        if (all.isEmpty()) {
            return mapOf("ok" to false, "reason" to "the phone has no audio files yet")
        }
        val ranked = all
            .map { row -> Pair(row, score(row, wanted)) }
            .filter { it.second >= 0.45 }
            .sortedByDescending { it.second }
        val candidates = all
            .map { row -> Pair(row, score(row, wanted)) }
            .sortedByDescending { it.second }
            .take(5)
            .map { it.first["title"] as String }
        val match = ranked.firstOrNull()
        if (match == null) {
            return mapOf(
                "ok" to false,
                "reason" to "no song called $title is on this phone",
                "candidates" to candidates,
            )
        }
        val row = match.first
        val id = (row["id"] as Long)
        val ok = play(context, id)
        return mapOf(
            "ok" to ok,
            "id" to id,
            "title" to cleanTitle(row["title"] as String),
            "artist" to cleanTitle(row["artist"] as String),
            "score" to match.second,
            "candidates" to candidates,
            "reason" to if (ok) "" else "the phone could not play that file: $lastError",
        )
    }

    fun playQueue(context: Context, rows: List<Map<String, Any>>, startIndex: Int): Boolean {
        queue = rows
        index = startIndex.coerceIn(0, (rows.size - 1).coerceAtLeast(0))
        val track = queue.getOrNull(index) ?: return false
        return play(context, (track["id"] as Number).toLong())
    }

    private fun startUri(context: Context, uri: Uri?, path: String?): Boolean {
        releasePlayer()
        return try {
            val next = MediaPlayer()
            player = next
            next.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            if (uri != null) {
                next.setDataSource(context, uri)
            } else if (path != null) {
                next.setDataSource(path)
            }
            next.setOnErrorListener { failed, _, _ ->
                if (player === failed) releasePlayer()
                true
            }
            next.setOnCompletionListener { completed ->
                if (player !== completed) return@setOnCompletionListener
                if (queue.isNotEmpty() && index >= 0 && index < queue.size - 1) {
                    index += 1
                    val track = queue.getOrNull(index)
                    if (track != null) {
                        play(context, (track["id"] as Number).toLong())
                    }
                } else releasePlayer()
            }
            next.prepare()
            startMusic(context, next)
            lastError = ""
            true
        } catch (exc: Exception) {
            releasePlayer()
            lastError = exc.message ?: exc.javaClass.simpleName
            false
        }
    }

    fun pause(): Boolean {
        val p = player ?: return false
        return try {
            if (p.isPlaying) p.pause()
            abandonMusic()
            true
        } catch (_: Exception) {
            false
        }
    }

    fun resume(): Boolean {
        val p = player ?: return false
        return try {
            if (!p.isPlaying) {
                val app = musicContext
                if (app == null) p.start() else {
                    if (!hasPermission(app)) return false
                    startMusic(app, p)
                }
            }
            true
        } catch (_: Exception) {
            releasePlayer()
            false
        }
    }

    fun stop() {
        releasePlayer()
    }

    fun next(context: Context): Boolean {
        if (queue.isEmpty()) return false
        index = (index + 1).coerceAtMost(queue.size - 1)
        val track = queue.getOrNull(index) ?: return false
        return play(context, (track["id"] as Number).toLong())
    }

    fun previous(context: Context): Boolean {
        if (queue.isEmpty()) return false
        index = (index - 1).coerceAtLeast(0)
        val track = queue.getOrNull(index) ?: return false
        return play(context, (track["id"] as Number).toLong())
    }

    fun seek(seconds: Int): Boolean {
        val p = player ?: return false
        return try {
            val target = (p.currentPosition + seconds * 1000)
                .coerceIn(0, p.duration)
            p.seekTo(target)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun status(): Map<String, Any> {
        val p = player
        val track = queue.getOrNull(index)
        val playing = try {
            p != null && p.isPlaying
        } catch (_: Exception) {
            false
        }
        val position = try {
            p?.currentPosition?.toLong() ?: 0L
        } catch (_: Exception) {
            0L
        }
        val duration = try {
            p?.duration?.toLong() ?: 0L
        } catch (_: Exception) {
            0L
        }
        return mapOf(
            "playing" to playing,
            "title" to (track?.get("title") ?: ""),
            "artist" to (track?.get("artist") ?: ""),
            "position_ms" to position,
            "duration_ms" to duration,
            "queue_size" to queue.size,
            "index" to index,
        )
    }

    fun recordStart(context: Context): String {
        stopRecording()
        val file = File(context.cacheDir, "vigil_clip_${System.currentTimeMillis()}.m4a")
        val next = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(context)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }
        next.setAudioSource(MediaRecorder.AudioSource.MIC)
        next.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
        next.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
        next.setAudioEncodingBitRate(64000)
        next.setAudioSamplingRate(16000)
        next.setOutputFile(file.absolutePath)
        next.prepare()
        next.start()
        recorder = next
        recording = file
        return file.absolutePath
    }

    fun recordStop(): String {
        val active = recorder
        val file = recording
        recorder = null
        recording = null
        if (active != null) {
            try {
                active.stop()
            } catch (_: Exception) {
            }
            try {
                active.release()
            } catch (_: Exception) {
            }
        }
        return file?.absolutePath ?: ""
    }

    fun playFile(path: String): Boolean {
        if (path.isEmpty()) return false
        releasePlayer()
        return try {
            val next = MediaPlayer()
            player = next
            next.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            next.setDataSource(path)
            next.setOnCompletionListener { releasePlayer() }
            next.prepare()
            next.start()
            player = next
            true
        } catch (_: Exception) {
            releasePlayer()
            false
        }
    }

    private fun releasePlayer() {
        abandonMusic()
        musicContext = null
        val p = player ?: return
        player = null
        try {
            if (p.isPlaying) p.stop()
        } catch (_: Exception) {
        }
        try {
            p.release()
        } catch (_: Exception) {
        }
    }

    private fun stopRecording() {
        val active = recorder ?: return
        recorder = null
        recording = null
        try {
            active.stop()
        } catch (_: Exception) {
        }
        try {
            active.release()
        } catch (_: Exception) {
        }
    }
}
