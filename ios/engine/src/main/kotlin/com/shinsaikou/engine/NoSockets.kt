package com.shinsaikou.engine

import java.net.InetAddress
import java.net.Socket
import java.security.cert.X509Certificate
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.X509TrustManager

/** What OkHttp must be given and never uses: no connection is opened on this side of the app. */
internal object NoSockets : SSLSocketFactory() {
    private fun none(): Nothing = throw UnsupportedOperationException("The app makes the connections")

    override fun createSocket(s: Socket?, host: String?, port: Int, autoClose: Boolean): Socket = none()
    override fun createSocket(host: String?, port: Int): Socket = none()
    override fun createSocket(host: String?, port: Int, localHost: InetAddress?, localPort: Int): Socket = none()
    override fun createSocket(host: InetAddress?, port: Int): Socket = none()
    override fun createSocket(address: InetAddress?, port: Int, localAddress: InetAddress?, localPort: Int): Socket = none()
    override fun getDefaultCipherSuites(): Array<String> = emptyArray()
    override fun getSupportedCipherSuites(): Array<String> = emptyArray()

    object TrustNobody : X509TrustManager {
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) = none()
        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) = none()
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }
}
