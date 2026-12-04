package com.example.mesh_chat_app

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.nearby.Nearby
import com.google.android.gms.nearby.connection.AdvertisingOptions
import com.google.android.gms.nearby.connection.ConnectionInfo
import com.google.android.gms.nearby.connection.ConnectionLifecycleCallback
import com.google.android.gms.nearby.connection.ConnectionResolution
import com.google.android.gms.nearby.connection.DiscoveredEndpointInfo
import com.google.android.gms.nearby.connection.DiscoveryOptions
import com.google.android.gms.nearby.connection.EndpointDiscoveryCallback
import com.google.android.gms.nearby.connection.Payload
import com.google.android.gms.nearby.connection.PayloadCallback
import com.google.android.gms.nearby.connection.PayloadTransferUpdate
import com.google.android.gms.nearby.connection.Strategy
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Android ↔ Android links over Google Nearby Connections.
 *
 * Strategy P2P_CLUSTER = M-to-N connections (a real mesh), using Bluetooth
 * Classic, BLE and Wi-Fi LAN. Longer range and much faster than BLE GATT.
 * (True Wi-Fi Direct/hotspot upgrades only exist in P2P_STAR, which forces a
 * single hub and cannot form a mesh.)
 *
 * Our node id is the endpoint name. To avoid both phones dialing at once,
 * the lower id dials immediately and the higher id only after a delay.
 * Encryption is end-to-end in Dart, so connections are auto-accepted.
 *
 * Battery: discovery is the expensive part, so it only runs while the app is
 * in the foreground (`power {background}`); advertising and open links stay
 * up, so phones whose app is open still find this one.
 */
class NearbyMeshChannel(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val TAG = "NearbyMesh"
        private const val SERVICE_ID = "chat.mesh.v1"
        private const val VIA = "Nearby (Bluetooth/Wi-Fi)"
        private const val FALLBACK_DIAL_MS = 6000L
    }

    private val method = MethodChannel(messenger, "meshchat/p2p")
    private val events = EventChannel(messenger, "meshchat/p2p/events")
    private val main = Handler(Looper.getMainLooper())
    private val client by lazy { Nearby.getConnectionsClient(context) }

    private var sink: EventChannel.EventSink? = null
    private var myName: String? = null
    private var running = false
    private var discovering = false
    private var background = false

    /** endpointId → node id, for connected endpoints. */
    private val connected = mutableMapOf<String, String>()
    private val pendingNames = mutableMapOf<String, String>()
    private val dialing = mutableSetOf<String>()

    init {
        method.setMethodCallHandler(this)
        events.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> start(call.argument<String>("node") ?: "", result)
            "stop" -> {
                stop()
                result.success(null)
            }
            "power" -> {
                background = call.argument<Boolean>("background") ?: false
                if (background) stopDiscovery() else startDiscovery()
                result.success(null)
            }
            "send" -> {
                val peer = call.argument<String>("peer")
                val bytes = call.argument<ByteArray>("bytes")
                if (peer == null || bytes == null || !connected.containsKey(peer)) {
                    result.error("NOT_CONNECTED", "No Nearby link to $peer", null)
                    return
                }
                client.sendPayload(peer, Payload.fromBytes(bytes))
                    .addOnSuccessListener { result.success(true) }
                    .addOnFailureListener { e -> result.error("SEND_FAILED", e.message, null) }
            }
            else -> result.notImplemented()
        }
    }

    private fun start(name: String, result: MethodChannel.Result) {
        if (running) {
            result.success(true)
            return
        }
        val gms = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context)
        if (gms != ConnectionResult.SUCCESS) {
            emit(mapOf("t" to "state", "value" to "unsupported",
                "message" to "Google Play services unavailable ($gms)"))
            result.success(false)
            return
        }
        myName = name
        running = true
        val strategy = Strategy.P2P_CLUSTER
        client.startAdvertising(
            name, SERVICE_ID, lifecycle,
            AdvertisingOptions.Builder().setStrategy(strategy).build(),
        ).addOnFailureListener { e ->
            Log.w(TAG, "advertising failed: ${e.message}")
            emit(mapOf("t" to "state", "value" to "error", "message" to "advertise: ${e.message}"))
        }
        if (!background) startDiscovery()
        result.success(true)
    }

    private fun startDiscovery() {
        if (!running || discovering) return
        discovering = true
        client.startDiscovery(
            SERVICE_ID, discovery,
            DiscoveryOptions.Builder().setStrategy(Strategy.P2P_CLUSTER).build(),
        ).addOnFailureListener { e ->
            discovering = false
            Log.w(TAG, "discovery failed: ${e.message}")
            emit(mapOf("t" to "state", "value" to "error", "message" to "discover: ${e.message}"))
        }
    }

    private fun stopDiscovery() {
        if (!discovering) return
        discovering = false
        client.stopDiscovery()
    }

    private fun stop() {
        if (!running) return
        running = false
        client.stopAdvertising()
        stopDiscovery()
        client.stopAllEndpoints()
        for (id in connected.keys.toList()) emit(mapOf("t" to "down", "peer" to id))
        connected.clear()
        pendingNames.clear()
        dialing.clear()
    }

    private fun dial(endpointId: String) {
        val me = myName ?: return
        if (!running || connected.containsKey(endpointId) || !dialing.add(endpointId)) return
        client.requestConnection(me, endpointId, lifecycle)
            .addOnFailureListener { e ->
                Log.d(TAG, "requestConnection $endpointId: ${e.message}")
                dialing.remove(endpointId)
            }
    }

    private val discovery = object : EndpointDiscoveryCallback() {
        override fun onEndpointFound(endpointId: String, info: DiscoveredEndpointInfo) {
            if (info.serviceId != SERVICE_ID) return
            val other = info.endpointName
            val me = myName ?: return
            if (other == me || connected.containsKey(endpointId)) return
            val delay = if (me < other) 0L else FALLBACK_DIAL_MS
            main.postDelayed({ dial(endpointId) }, delay)
        }

        override fun onEndpointLost(endpointId: String) {
            dialing.remove(endpointId)
        }
    }

    private val lifecycle = object : ConnectionLifecycleCallback() {
        override fun onConnectionInitiated(endpointId: String, info: ConnectionInfo) {
            pendingNames[endpointId] = info.endpointName
            client.acceptConnection(endpointId, payloads)
        }

        override fun onConnectionResult(endpointId: String, resolution: ConnectionResolution) {
            dialing.remove(endpointId)
            val name = pendingNames.remove(endpointId)
            if (resolution.status.isSuccess && name != null) {
                connected[endpointId] = name
                emit(mapOf("t" to "up", "peer" to endpointId, "node" to name, "via" to VIA))
            }
        }

        override fun onDisconnected(endpointId: String) {
            if (connected.remove(endpointId) != null) {
                emit(mapOf("t" to "down", "peer" to endpointId))
            }
        }
    }

    private val payloads = object : PayloadCallback() {
        override fun onPayloadReceived(endpointId: String, payload: Payload) {
            if (payload.type == Payload.Type.BYTES) {
                val bytes = payload.asBytes() ?: return
                emit(mapOf("t" to "data", "peer" to endpointId, "bytes" to bytes))
            }
        }

        override fun onPayloadTransferUpdate(endpointId: String, update: PayloadTransferUpdate) {}
    }

    private fun emit(event: Map<String, Any>) {
        main.post { sink?.success(event) }
    }
}
