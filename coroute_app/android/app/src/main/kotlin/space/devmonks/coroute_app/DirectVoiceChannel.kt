package space.devmonks.coroute_app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.nearby.Nearby
import com.google.android.gms.nearby.connection.AdvertisingOptions
import com.google.android.gms.nearby.connection.ConnectionInfo
import com.google.android.gms.nearby.connection.ConnectionLifecycleCallback
import com.google.android.gms.nearby.connection.ConnectionResolution
import com.google.android.gms.nearby.connection.ConnectionsClient
import com.google.android.gms.nearby.connection.DiscoveredEndpointInfo
import com.google.android.gms.nearby.connection.DiscoveryOptions
import com.google.android.gms.nearby.connection.EndpointDiscoveryCallback
import com.google.android.gms.nearby.connection.Payload
import com.google.android.gms.nearby.connection.PayloadCallback
import com.google.android.gms.nearby.connection.PayloadTransferUpdate
import com.google.android.gms.nearby.connection.Strategy
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Collections

/**
 * Phase 1 Talk, build 2: phone-to-phone close path over Google Nearby Connections (`P2P_CLUSTER`).
 *
 * Channels:
 * - MethodChannel `coroute/direct_voice`: `isAvailable`, `start { endpointName, keyPrefix }`,
 *   `send { endpointIds?, data }`, `stop`
 * - EventChannel `coroute/direct_voice_events`: `{ type: 'peer'|'data'|'state', ... }`
 *
 * Security & privacy:
 * - Reuses existing Bluetooth "Nearby devices" permissions (never requests location permissions).
 * - Advertised `endpointName` is `cv1_<8-hex-key-hash>_<ephemeral>` (no name, phone, userId or location).
 * - Incoming connections whose endpointName lacks `keyPrefix` are rejected immediately.
 * - Audio packets inside the byte payloads are AES-256-GCM encrypted with the ride key in Dart.
 * - If Play services is missing, `isAvailable` cleanly returns false without error.
 */
class DirectVoiceChannel(context: Context) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private val app: Context = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null

    private var client: ConnectionsClient? = null
    private var active = false
    private var myEndpointName = ""
    private var myKeyPrefix = ""

    private val connected = Collections.synchronizedSet(HashSet<String>())
    private val connecting = Collections.synchronizedSet(HashSet<String>())

    companion object {
        private const val TAG = "DirectVoiceChannel"
        private const val SERVICE_ID = "space.devmonks.coroute.directvoice.v1"
        private val STRATEGY = Strategy.P2P_CLUSTER
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> result.success(availability())
            "start" -> {
                val endpointName = (call.argument<String>("endpointName") ?: "").trim()
                val keyPrefix = (call.argument<String>("keyPrefix") ?: "").trim()
                result.success(start(endpointName, keyPrefix))
            }
            "send" -> {
                val data = call.argument<ByteArray>("data")
                val endpointIds = call.argument<List<String>>("endpointIds")
                result.success(send(data, endpointIds))
            }
            "stop" -> {
                stop()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun hasPlayServices(): Boolean {
        return try {
            GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(app) == ConnectionResult.SUCCESS
        } catch (_: Throwable) {
            false
        }
    }

    private fun hasNearbyPermission(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= 31) {
                ContextCompat.checkSelfPermission(app, Manifest.permission.BLUETOOTH_ADVERTISE) == PackageManager.PERMISSION_GRANTED &&
                    ContextCompat.checkSelfPermission(app, Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED &&
                    ContextCompat.checkSelfPermission(app, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
            } else {
                // On Android <= 11 Nearby uses already-held Bluetooth + fine location (never prompts here).
                ContextCompat.checkSelfPermission(app, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun availability(): Map<String, Any> {
        val ps = hasPlayServices()
        val perm = hasNearbyPermission()
        return mapOf(
            "available" to (ps && perm),
            "playServices" to ps,
            "permission" to perm,
        )
    }

    private fun start(endpointName: String, keyPrefix: String): Boolean {
        if (endpointName.isEmpty() || keyPrefix.isEmpty()) return false
        if (!hasPlayServices() || !hasNearbyPermission()) {
            stop()
            return false
        }
        if (active && myEndpointName == endpointName && myKeyPrefix == keyPrefix) {
            return true
        }
        stop()
        return try {
            val c = client ?: Nearby.getConnectionsClient(app).also { client = it }
            myEndpointName = endpointName
            myKeyPrefix = keyPrefix
            active = true

            val advOpts = AdvertisingOptions.Builder().setStrategy(STRATEGY).build()
            c.startAdvertising(endpointName, SERVICE_ID, connCallback, advOpts)
                .addOnFailureListener { e ->
                    Log.w(TAG, "advertising failed: ${e.javaClass.simpleName}")
                }

            val discOpts = DiscoveryOptions.Builder().setStrategy(STRATEGY).build()
            c.startDiscovery(SERVICE_ID, discCallback, discOpts)
                .addOnFailureListener { e ->
                    Log.w(TAG, "discovery failed: ${e.javaClass.simpleName}")
                }

            emit(mapOf("type" to "state", "active" to true))
            true
        } catch (t: Throwable) {
            Log.w(TAG, "start failed: ${t.javaClass.simpleName}")
            stop()
            false
        }
    }

    private fun send(data: ByteArray?, targets: List<String>?): Boolean {
        if (!active || data == null || data.isEmpty()) return false
        val c = client ?: return false
        val ids = synchronized(connected) {
            if (targets != null && targets.isNotEmpty()) {
                targets.filter { connected.contains(it) }
            } else {
                connected.toList()
            }
        }
        if (ids.isEmpty()) return false
        return try {
            c.sendPayload(ids, Payload.fromBytes(data))
            true
        } catch (t: Throwable) {
            Log.w(TAG, "sendPayload failed: ${t.javaClass.simpleName}")
            false
        }
    }

    private fun stop() {
        val was = active
        active = false
        myEndpointName = ""
        myKeyPrefix = ""
        connected.clear()
        connecting.clear()
        try {
            client?.stopAdvertising()
            client?.stopDiscovery()
            client?.stopAllEndpoints()
        } catch (_: Throwable) {
        }
        if (was) {
            emit(mapOf("type" to "state", "active" to false))
        }
    }

    fun dispose() {
        stop()
        sink = null
        client = null
    }

    private val discCallback = object : EndpointDiscoveryCallback() {
        override fun onEndpointFound(endpointId: String, info: DiscoveredEndpointInfo) {
            if (!active) return
            val remoteName = info.endpointName
            if (!remoteName.startsWith(myKeyPrefix)) return
            if (connected.contains(endpointId) || connecting.contains(endpointId)) return
            // Avoid double-initiation collision: lexicographically higher endpointName initiates (ties fallback).
            if (myEndpointName < remoteName) return
            connecting.add(endpointId)
            try {
                client?.requestConnection(myEndpointName, endpointId, connCallback)
                    ?.addOnFailureListener {
                        connecting.remove(endpointId)
                    }
            } catch (_: Throwable) {
                connecting.remove(endpointId)
            }
        }

        override fun onEndpointLost(endpointId: String) {
            connecting.remove(endpointId)
            if (connected.remove(endpointId)) {
                emit(mapOf("type" to "peer", "endpointId" to endpointId, "state" to "disconnected"))
            }
        }
    }

    private val connCallback = object : ConnectionLifecycleCallback() {
        override fun onConnectionInitiated(endpointId: String, info: ConnectionInfo) {
            if (!active || !info.endpointName.startsWith(myKeyPrefix)) {
                try {
                    client?.rejectConnection(endpointId)
                } catch (_: Throwable) {
                }
                return
            }
            try {
                client?.acceptConnection(endpointId, payloadCallback)
            } catch (_: Throwable) {
                connecting.remove(endpointId)
            }
        }

        override fun onConnectionResult(endpointId: String, resolution: ConnectionResolution) {
            connecting.remove(endpointId)
            if (!active) return
            if (resolution.status.isSuccess) {
                connected.add(endpointId)
                emit(mapOf("type" to "peer", "endpointId" to endpointId, "state" to "connected"))
            }
        }

        override fun onDisconnected(endpointId: String) {
            connecting.remove(endpointId)
            if (connected.remove(endpointId)) {
                emit(mapOf("type" to "peer", "endpointId" to endpointId, "state" to "disconnected"))
            }
        }
    }

    private val payloadCallback = object : PayloadCallback() {
        override fun onPayloadReceived(endpointId: String, payload: Payload) {
            if (payload.type != Payload.Type.BYTES) return
            val bytes = payload.asBytes() ?: return
            emit(mapOf("type" to "data", "endpointId" to endpointId, "data" to bytes))
        }

        override fun onPayloadTransferUpdate(endpointId: String, update: PayloadTransferUpdate) {
            // Byte payloads arrive atomically.
        }
    }

    private fun emit(event: Map<String, Any>) {
        val target = sink ?: return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            target.success(event)
        } else {
            main.post { sink?.success(event) }
        }
    }
}
