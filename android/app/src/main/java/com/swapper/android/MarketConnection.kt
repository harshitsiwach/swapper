package com.swapper.android

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext

private fun NetworkCapabilities?.usable() = this != null &&
    hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
    hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)

@Composable
internal fun marketOnline(): Boolean {
    val manager = LocalContext.current.getSystemService(ConnectivityManager::class.java) ?: return false
    var online by remember(manager) { mutableStateOf(manager.getNetworkCapabilities(manager.activeNetwork).usable()) }
    DisposableEffect(manager) {
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                online = capabilities.usable()
            }
            override fun onLost(network: Network) { online = false }
        }
        manager.registerDefaultNetworkCallback(callback)
        onDispose { manager.unregisterNetworkCallback(callback) }
    }
    return online
}
