package com.example.pos_app

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Hosts the Flutter app and a small bridge to Bluetooth receipt printers.
 *
 * Most Bluetooth thermal printers (and the built-in printer on Sunmi-style
 * handhelds) speak the Bluetooth Classic serial profile, so the till lists the
 * printers already paired in Android settings and sends ESC/POS bytes over an
 * RFCOMM socket.
 */
class MainActivity : FlutterActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private var pendingPermission: ((Boolean) -> Unit)? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "paired" -> withBluetooth(result) { result.success(paired()) }
                "print" -> {
                    val address = call.argument<String>("address")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (address.isNullOrEmpty() || bytes == null) {
                        result.error("bad_args", "Choose a printer first.", null)
                        return@setMethodCallHandler
                    }
                    withBluetooth(result) {
                        io.execute {
                            try {
                                send(address, bytes)
                                runOnUiThread { result.success(null) }
                            } catch (e: Exception) {
                                val message = "Couldn't reach the printer. Check it is on, has paper and is near the till."
                                runOnUiThread { result.error("print_failed", message, e.toString()) }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun adapter(): BluetoothAdapter? =
        (getSystemService(BLUETOOTH_SERVICE) as BluetoothManager?)?.adapter

    /** Runs [then] once Bluetooth is on and, on Android 12+, allowed. */
    private fun withBluetooth(result: MethodChannel.Result, then: () -> Unit) {
        val adapter = adapter()
        if (adapter == null) {
            result.error("no_bluetooth", "This device has no Bluetooth.", null)
            return
        }
        val allowed = Build.VERSION.SDK_INT < 31 ||
            checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
        if (allowed) {
            if (!adapter.isEnabled) {
                result.error("bluetooth_off", "Bluetooth is off. Turn it on and try again.", null)
                return
            }
            then()
            return
        }
        if (pendingPermission != null) {
            result.error("busy", "Already asking for Bluetooth permission.", null)
            return
        }
        pendingPermission = { granted ->
            if (granted) {
                withBluetooth(result, then)
            } else {
                result.error(
                    "permission_denied",
                    "Allow \"Nearby devices\" for Dukaflow POS in Android settings to use a Bluetooth printer.",
                    null,
                )
            }
        }
        requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), PERMISSION_REQUEST)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != PERMISSION_REQUEST) return
        val callback = pendingPermission
        pendingPermission = null
        callback?.invoke(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
    }

    @SuppressLint("MissingPermission")
    private fun paired(): List<Map<String, String>> =
        adapter()?.bondedDevices.orEmpty()
            .map { mapOf("name" to (it.name ?: it.address), "address" to it.address) }
            .sortedBy { it["name"] }

    @SuppressLint("MissingPermission")
    private fun send(address: String, bytes: ByteArray) {
        val adapter = adapter() ?: throw IOException("no Bluetooth")
        try {
            // Discovery slows connections down; cancelling needs scan permission on Android 12+.
            adapter.cancelDiscovery()
        } catch (_: SecurityException) {
        }
        val device = adapter.getRemoteDevice(address)
        val socket = connect { device.createRfcommSocketToServiceRecord(SPP) }
            ?: connect { device.createInsecureRfcommSocketToServiceRecord(SPP) }
            ?: throw IOException("couldn't connect to $address")
        socket.use {
            val out = it.outputStream
            // Small chunks so cheap printers with tiny buffers keep up.
            var offset = 0
            while (offset < bytes.size) {
                val n = minOf(CHUNK, bytes.size - offset)
                out.write(bytes, offset, n)
                out.flush()
                offset += n
                Thread.sleep(15)
            }
            // Let the printer take the last bytes before the link drops.
            Thread.sleep(400)
        }
    }

    private fun connect(open: () -> BluetoothSocket): BluetoothSocket? {
        val socket = try {
            open()
        } catch (_: IOException) {
            return null
        }
        return try {
            socket.connect()
            socket
        } catch (_: IOException) {
            try {
                socket.close()
            } catch (_: IOException) {
            }
            null
        }
    }

    companion object {
        private const val CHANNEL = "dukaflow/bluetooth_printer"
        private const val PERMISSION_REQUEST = 4201
        private const val CHUNK = 512
        private val SPP: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    }
}
