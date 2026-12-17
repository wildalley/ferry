package com.wildalley.ferry

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.system.OsConstants
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.Notification
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.TunOptions
import io.nekohasekai.libbox.WIFIState
import java.net.InetSocketAddress
import java.net.NetworkInterface as JavaNetworkInterface

/**
 * Bridges libbox's platform requirements onto Android APIs.
 *
 * The important method is [openTun]: libbox hands us the tun parameters it
 * derived from the config, we translate them into a [android.net.VpnService.Builder],
 * and return the raw file descriptor for sing-box to drive.
 */
class BoxPlatform(private val service: SingBoxVpnService) : PlatformInterface {

    private val connectivity: ConnectivityManager
        get() = service.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    // ------------------------------------------------------------------ tun

    override fun openTun(options: TunOptions): Int {
        val builder = service.newBuilder()
            .setSession(SESSION_NAME)
            .setMtu(options.mtu)

        options.inet4Address.forEach { builder.addAddress(it.address(), it.prefix()) }
        options.inet6Address.forEach { builder.addAddress(it.address(), it.prefix()) }

        if (options.autoRoute) {
            // Route ranges already account for the configured excludes, so add
            // them verbatim rather than defaulting to 0.0.0.0/0.
            val v4Ranges = options.inet4RouteRange.toList()
            if (v4Ranges.isEmpty()) {
                builder.addRoute("0.0.0.0", 0)
            } else {
                v4Ranges.forEach { builder.addRoute(it.address(), it.prefix()) }
            }

            val v6Ranges = options.inet6RouteRange.toList()
            if (v6Ranges.isNotEmpty()) {
                v6Ranges.forEach { builder.addRoute(it.address(), it.prefix()) }
            } else if (options.inet6Address.toList().isNotEmpty()) {
                builder.addRoute("::", 0)
            }

            // 1.14 can provide more than one DNS server. Do not silently start
            // a tunnel with no DNS if the platform rejects an address.
            options.dnsServerAddress.toList().forEach { builder.addDnsServer(it) }
        }

        // Per-app routing. Our own package must stay outside the tunnel or the
        // subscription fetch would loop back through a proxy that isn't up yet.
        val include = options.includePackage.toList()
        val exclude = options.excludePackage.toList()
        if (include.isNotEmpty()) {
            include.forEach { pkg -> runCatching { builder.addAllowedApplication(pkg) } }
        } else {
            runCatching { builder.addDisallowedApplication(service.packageName) }
            exclude.forEach { pkg -> runCatching { builder.addDisallowedApplication(pkg) } }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        if (options.isHTTPProxyEnabled && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            runCatching {
                builder.setHttpProxy(
                    android.net.ProxyInfo.buildDirectProxy(
                        options.httpProxyServer,
                        options.httpProxyServerPort,
                        options.httpProxyBypassDomain.toList(),
                    )
                )
            }
        }

        val descriptor = builder.establish()
            ?: error("VPN permission was revoked or another VPN is active")

        // Keep the ParcelFileDescriptor alive: closing it tears down the tun.
        service.retainTunDescriptor(descriptor)
        return descriptor.fd
    }

    // -------------------------------------------------------- interface info

    override fun usePlatformAutoDetectInterfaceControl(): Boolean = true

    override fun autoDetectInterfaceControl(fd: Int) {
        // Protect sing-box's own sockets from being routed back into the tun.
        service.protect(fd)
    }

    override fun findConnectionOwner(
        ipProtocol: Int,
        sourceAddress: String,
        sourcePort: Int,
        destinationAddress: String,
        destinationPort: Int,
    ): io.nekohasekai.libbox.ConnectionOwner {
        // 1.14 moved the pre-Android-10 procfs fallback into this public API.
        val uid = if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            io.nekohasekai.libbox.Libbox.findConnectionOwner(
                ipProtocol, sourceAddress, sourcePort, destinationAddress, destinationPort,
            ).userId
        } else {
            connectivity.getConnectionOwnerUid(
                ipProtocol,
                InetSocketAddress(sourceAddress, sourcePort),
                InetSocketAddress(destinationAddress, destinationPort),
            )
        }
        if (uid == android.os.Process.INVALID_UID) error("connection owner not found")

        val owner = io.nekohasekai.libbox.ConnectionOwner()
        owner.userId = uid
        val packages = service.packageManager.getPackagesForUid(uid)
        if (packages != null && packages.isNotEmpty()) {
            owner.userName = packages[0]
            owner.setAndroidPackageNames(StringArrayIterator(packages.toList()))
        }
        return owner
    }

    override fun getInterfaces(): NetworkInterfaceIterator {
        val result = mutableListOf<io.nekohasekai.libbox.NetworkInterface>()
        val networkInfoByName = collectNetworkInfoByInterface()

        val enumeration = JavaNetworkInterface.getNetworkInterfaces()
            ?: return InterfaceArrayIterator(result)

        for (java in enumeration) {
            val name = java.name ?: continue
            val info = networkInfoByName[name]
            val item = io.nekohasekai.libbox.NetworkInterface()
            item.name = name
            item.index = java.index
            item.mtu = runCatching { java.mtu }.getOrDefault(1500)
            item.addresses = StringArrayIterator(cidrAddresses(java))
            item.dnsServer = StringArrayIterator(dnsAddresses(info?.first))
            item.gateway = StringArrayIterator(gatewayAddresses(info?.first))
            item.flags = buildFlags(java)
            item.type = interfaceType(name, info?.second)
            item.metered = isMetered(info?.second)
            result.add(item)
        }
        return InterfaceArrayIterator(result)
    }

    @Suppress("DEPRECATION")
    private fun collectNetworkInfoByInterface(): Map<String, Pair<LinkProperties, NetworkCapabilities?>> {
        val info = mutableMapOf<String, Pair<LinkProperties, NetworkCapabilities?>>()
        val networks = runCatching { connectivity.allNetworks }.getOrNull() ?: return info
        for (network in networks) {
            val properties = runCatching { connectivity.getLinkProperties(network) }.getOrNull()
                ?: continue
            val name = properties.interfaceName ?: continue
            val capabilities = runCatching { connectivity.getNetworkCapabilities(network) }.getOrNull()
            val isVpn = capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
            if (isVpn && info.containsKey(name)) continue
            info[name] = properties to capabilities
        }
        return info
    }

    private fun dnsAddresses(properties: LinkProperties?): List<String> =
        properties?.dnsServers
            ?.mapNotNull { it.hostAddress?.substringBefore('%')?.takeIf(String::isNotEmpty) }
            ?.distinct()
            ?: emptyList()

    private fun gatewayAddresses(properties: LinkProperties?): List<String> =
        properties?.routes
            ?.mapNotNull { route ->
                val gateway = route.gateway ?: return@mapNotNull null
                if (gateway.isAnyLocalAddress) return@mapNotNull null
                gateway.hostAddress?.substringBefore('%')?.takeIf(String::isNotEmpty)
            }
            ?.distinct()
            ?: emptyList()

    /**
     * Interface addresses as CIDR strings, filtered to what libbox can parse.
     *
     * libbox hands each string to Go's `netip.MustParsePrefix`, which **panics**
     * rather than returning an error — and a Go panic crossing the gomobile JNI
     * boundary aborts the whole process, so a single bad string here is a hard
     * crash, not a logged warning. Three shapes have to be filtered out:
     *
     *  - **Scoped IPv6.** `Inet6Address.getHostAddress()` appends the zone for
     *    link-local addresses (`fe80::1%wlan0`), and netip rejects zones inside
     *    a prefix. Every Wi-Fi interface carries one, so this is not an edge
     *    case: unfiltered, it crashes on essentially every device.
     *  - **Null host addresses**, which would stringify to `"null/24"`.
     *  - **Out-of-range prefix lengths**, which netip also rejects.
     */
    private fun cidrAddresses(java: JavaNetworkInterface): List<String> =
        runCatching {
            java.interfaceAddresses.mapNotNull { entry ->
                val address = entry.address ?: return@mapNotNull null
                // Drop the "%wlan0" / "%15" zone suffix.
                val host = address.hostAddress?.substringBefore('%')
                if (host.isNullOrEmpty()) return@mapNotNull null
                val bits = entry.networkPrefixLength.toInt()
                val max = if (address is java.net.Inet4Address) 32 else 128
                if (bits !in 0..max) return@mapNotNull null
                "$host/$bits"
            }
        }.getOrDefault(emptyList())

    private fun buildFlags(java: JavaNetworkInterface): Int {
        var flags = 0
        runCatching {
            if (java.isUp) flags = flags or OsConstants.IFF_UP or OsConstants.IFF_RUNNING
        }
        runCatching { if (java.isLoopback) flags = flags or OsConstants.IFF_LOOPBACK }
        runCatching { if (java.isPointToPoint) flags = flags or OsConstants.IFF_POINTOPOINT }
        runCatching { if (java.supportsMulticast()) flags = flags or OsConstants.IFF_MULTICAST }
        return flags
    }

    private fun interfaceType(name: String, capabilities: NetworkCapabilities?): Int = when {
        capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true ->
            io.nekohasekai.libbox.Libbox.InterfaceTypeWIFI
        capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true ->
            io.nekohasekai.libbox.Libbox.InterfaceTypeCellular
        capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true ->
            io.nekohasekai.libbox.Libbox.InterfaceTypeEthernet
        name.startsWith("wlan") -> io.nekohasekai.libbox.Libbox.InterfaceTypeWIFI
        name.startsWith("rmnet") || name.startsWith("ccmni") ->
            io.nekohasekai.libbox.Libbox.InterfaceTypeCellular
        name.startsWith("eth") -> io.nekohasekai.libbox.Libbox.InterfaceTypeEthernet
        else -> io.nekohasekai.libbox.Libbox.InterfaceTypeOther
    }

    private fun isMetered(capabilities: NetworkCapabilities?): Boolean {
        if (capabilities == null) return false
        if (capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_TEMPORARILY_NOT_METERED)
        ) {
            return false
        }
        return true
    }

    private fun isConstrained(capabilities: NetworkCapabilities?): Boolean {
        if (capabilities == null) return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_CONGESTED)
        } else {
            false
        }
    }

    // ---------------------------------------------------- default interface

    private data class DefaultInterfaceState(
        val name: String,
        val index: Int,
        val expensive: Boolean,
        val constrained: Boolean,
    )

    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    @Volatile
    private var defaultNetwork: Network? = null
    @Volatile
    private var lastDefaultState: DefaultInterfaceState? = null

    private fun reportDefaultInterface(network: Network, listener: InterfaceUpdateListener) {
        val capabilities = connectivity.getNetworkCapabilities(network) ?: return
        if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return
        val properties = connectivity.getLinkProperties(network) ?: return
        val name = properties.interfaceName ?: return
        defaultNetwork = network
        val index = runCatching { JavaNetworkInterface.getByName(name)?.index }.getOrNull() ?: -1
        val state = DefaultInterfaceState(
            name = name,
            index = index,
            expensive = isMetered(capabilities),
            constrained = isConstrained(capabilities),
        )
        if (lastDefaultState == state) return
        lastDefaultState = state
        listener.updateDefaultInterface(state.name, state.index, state.expensive, state.constrained)
    }

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) =
                reportDefaultInterface(network, listener)

            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) =
                reportDefaultInterface(network, listener)

            override fun onCapabilitiesChanged(
                network: Network,
                capabilities: NetworkCapabilities,
            ) = reportDefaultInterface(network, listener)

            override fun onLost(network: Network) {
                if (defaultNetwork == network) {
                    defaultNetwork = null
                    lastDefaultState = null
                    listener.updateDefaultInterface("", -1, false, false)
                }
            }
        }
        networkCallback = callback
        // minSdk is 24, where registerDefaultNetworkCallback tracks only the
        // system's underlying default network (never our own tun0 VPN).
        connectivity.registerDefaultNetworkCallback(callback)
        // Report the current non-VPN default immediately so sing-box does not
        // wait for the first network change.
        connectivity.activeNetwork?.let { reportDefaultInterface(it, listener) }
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) {
        networkCallback?.let { runCatching { connectivity.unregisterNetworkCallback(it) } }
        networkCallback = null
        defaultNetwork = null
        lastDefaultState = null
    }

    // --------------------------------------------------------------- unused

    /** Returning null makes libbox use its own resolver instead of Android's. */
    override fun localDNSTransport(): LocalDNSTransport? = null

    override fun underNetworkExtension(): Boolean = false

    override fun includeAllNetworks(): Boolean = false

    override fun readWIFIState(): WIFIState? = null

    override fun clearDNSCache() = Unit

    override fun sendNotification(notification: Notification) = Unit

    override fun cancelNotification(identifier: String, typeID: Int) = Unit

    // Android does not expose a neighbor table to unprivileged VPN apps.
    override fun startNeighborMonitor(listener: io.nekohasekai.libbox.NeighborUpdateListener) {
        throw UnsupportedOperationException("Neighbor monitoring is unavailable on Android")
    }
    override fun closeNeighborMonitor(listener: io.nekohasekai.libbox.NeighborUpdateListener) = Unit
    override fun registerMyInterface(name: String) = Unit

    override fun usePlatformShell(): Boolean = false
    override fun checkPlatformShell() { unsupportedPlatformFeature() }
    override fun openShellSession(
        user: io.nekohasekai.libbox.PlatformUser?, command: String,
        environ: StringIterator?, term: String, rows: Int, cols: Int,
    ): io.nekohasekai.libbox.ShellSession = unsupportedPlatformFeature()
    override fun lookupUser(username: String): io.nekohasekai.libbox.PlatformUser =
        unsupportedPlatformFeature()
    override fun lookupSFTPServer(): String = unsupportedPlatformFeature()
    override fun readSystemSSHHostKey(): String = unsupportedPlatformFeature()
    override fun tailscaleHostname(): String = ""
    override fun usePlatformBridge(): Boolean = false
    override fun createBridge(options: io.nekohasekai.libbox.BridgeOptions?):
        io.nekohasekai.libbox.BridgeSession = unsupportedPlatformFeature()

    private fun unsupportedPlatformFeature(): Nothing =
        throw UnsupportedOperationException("Shell and bridge services are unavailable")

    private companion object {
        const val SESSION_NAME = "渡"
    }
}

// ------------------------------------------------------------------ iterators

/** libbox consumes lists through its own iterator interfaces. */
class StringArrayIterator(private val items: List<String>) : StringIterator {
    private var index = 0
    override fun len(): Int = items.size
    override fun hasNext(): Boolean = index < items.size
    override fun next(): String = items[index++]
}

private class InterfaceArrayIterator(
    private val items: List<io.nekohasekai.libbox.NetworkInterface>,
) : NetworkInterfaceIterator {
    private var index = 0
    override fun hasNext(): Boolean = index < items.size
    override fun next(): io.nekohasekai.libbox.NetworkInterface = items[index++]
}

// Kotlin `for`/`map` over libbox iterators.
private inline fun io.nekohasekai.libbox.RoutePrefixIterator.forEach(
    action: (io.nekohasekai.libbox.RoutePrefix) -> Unit,
) {
    while (hasNext()) action(next())
}

private fun io.nekohasekai.libbox.RoutePrefixIterator.toList():
    List<io.nekohasekai.libbox.RoutePrefix> {
    val result = mutableListOf<io.nekohasekai.libbox.RoutePrefix>()
    while (hasNext()) result.add(next())
    return result
}

private fun StringIterator.toList(): List<String> {
    val result = mutableListOf<String>()
    while (hasNext()) result.add(next())
    return result
}
