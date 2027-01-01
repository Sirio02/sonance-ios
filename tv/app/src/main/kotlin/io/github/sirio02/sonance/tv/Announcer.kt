package io.github.sirio02.sonance.tv

import android.content.Context
import android.net.ConnectivityManager
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import java.net.Inet4Address

/** The television on the home network: its announcement, its address, and a radio that stays awake. Screen's thread. */
class Announcer(context: Context) {
    private val app = context.applicationContext
    private val nsd = app.getSystemService(NsdManager::class.java)
    private val network = app.getSystemService(ConnectivityManager::class.java)
    private val wifi = app.getSystemService(WifiManager::class.java)
    private var multicast: WifiManager.MulticastLock? = null
    private var awake: WifiManager.WifiLock? = null
    private var listener: NsdManager.RegistrationListener? = null

    /** For the screen. */
    @Volatile
    var status = "in corso"
        private set

    fun start(port: Int) {
        multicast = wifi?.createMulticastLock("sonance-tv")?.also {
            it.setReferenceCounted(false)
            it.acquire()
        }
        @Suppress("DEPRECATION")
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            WifiManager.WIFI_MODE_FULL_LOW_LATENCY
        } else {
            WifiManager.WIFI_MODE_FULL_HIGH_PERF
        }
        awake = wifi?.createWifiLock(mode, "sonance-tv")?.also {
            it.setReferenceCounted(false)
            it.acquire()
        }

        val service = NsdServiceInfo()
        service.serviceName = "Sonance TV"
        service.serviceType = "_sonance-tv._tcp"
        service.port = port
        val registration = Registration()
        try {
            nsd?.registerService(service, NsdManager.PROTOCOL_DNS_SD, registration)
            listener = registration
        } catch (problem: RuntimeException) {
            status = "non riuscito (${problem.javaClass.simpleName})"
        }
    }

    fun stop() {
        listener?.let {
            try {
                nsd?.unregisterService(it)
            } catch (ignored: IllegalArgumentException) {
                // The registration had failed: there is nothing to take back.
            }
        }
        listener = null
        multicast?.release()
        awake?.release()
        multicast = null
        awake = null
    }

    /** Asked to the system each time, kept nowhere. */
    fun address(): String? {
        val links = network?.getLinkProperties(network.activeNetwork) ?: return null
        return links.linkAddresses.map { it.address }
            .firstOrNull { it is Inet4Address && !it.isLoopbackAddress }
            ?.hostAddress
    }

    private inner class Registration : NsdManager.RegistrationListener {
        override fun onServiceRegistered(info: NsdServiceInfo) {
            status = "attivo, \"${info.serviceName}\""
        }

        override fun onRegistrationFailed(info: NsdServiceInfo, code: Int) {
            status = "non riuscito ($code)"
        }

        override fun onServiceUnregistered(info: NsdServiceInfo) = Unit

        override fun onUnregistrationFailed(info: NsdServiceInfo, code: Int) = Unit
    }
}
