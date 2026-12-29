package com.vigil.vigil_app

import android.content.Intent
import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var deepLink: VigilDeepLinkPlugin? = null

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Register through the engine plugin registry: this constructs the
        // FlutterPluginBinding for us (the brief's onAttachedToEngine(binaryMessenger)
        // snippet does not type-check) and guarantees onDetachedFromEngine fires.
        flutterEngine.plugins.add(VigilVoicePlugin())
        val links = VigilDeepLinkPlugin()
        deepLink = links
        flutterEngine.plugins.add(links)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        deepLink?.handleIntent(intent)
    }
}
