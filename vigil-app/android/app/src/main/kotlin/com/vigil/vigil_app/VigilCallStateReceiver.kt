package com.vigil.vigil_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.telephony.TelephonyManager

class VigilCallStateReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != "android.intent.action.PHONE_STATE") return
        val state = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
        val number = intent.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)
        val event = when (state) {
            TelephonyManager.EXTRA_STATE_RINGING -> "ringing"
            TelephonyManager.EXTRA_STATE_OFFHOOK -> "offhook"
            TelephonyManager.EXTRA_STATE_IDLE -> "idle"
            else -> return
        }
        val payload = mutableMapOf<String, Any?>("state" to event, "number" to number)
        if (event == "ringing" && !number.isNullOrEmpty()) {
            payload["callerName"] = VigilDeviceCapabilities.contactNameForNumber(context, number)
        }
        VigilVoicePlugin.eventSink?.invoke("call_state", payload)
    }
}
