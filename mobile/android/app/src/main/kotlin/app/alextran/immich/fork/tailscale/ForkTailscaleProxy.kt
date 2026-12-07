package app.alextran.immich.fork.tailscale

import okhttp3.Authenticator
import okhttp3.Credentials
import okhttp3.Interceptor
import java.net.InetSocketAddress
import java.net.PasswordAuthentication
import java.net.Proxy
import java.net.ProxySelector
import java.net.SocketAddress
import java.net.URI
import java.net.URL

/**
 * FORK(tailscale): plugs the app's HTTP stacks into the embedded node's local proxy.
 *
 * Only hosts that can exist on a tailnet are sent to the proxy (see Go: routing.Allows). Everything else is left to the
 * normal selector, so turning Tailscale on does not change how the rest of the app connects. For a tailnet host, a
 * proxy that is not available means the request FAILS; it never falls back to the normal network, where a short name
 * like "homeserver" would be looked up on the phone's DNS.
 */
object ForkTailscaleProxy {
  /** An address nothing listens on: a request sent here fails at once. */
  private val failClosed = Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved("127.0.0.1", 9))

  private fun httpProxy(info: ForkTailscale.ProxyInfo) =
    Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved(info.host, info.port))

  /** Decides per request. [fallback] is whatever the stack used before (usually the system selector). */
  class Selector(private val fallback: () -> ProxySelector?) : ProxySelector() {
    override fun select(uri: URI?): List<Proxy> {
      if (ForkTailscale.routes(uri?.host)) {
        val info = ForkTailscale.awaitProxy()
        return listOf(if (info != null) httpProxy(info) else failClosed)
      }
      return fallback()?.select(uri) ?: listOf(Proxy.NO_PROXY)
    }

    override fun connectFailed(uri: URI?, sa: SocketAddress?, ioe: java.io.IOException?) {
      fallback()?.connectFailed(uri, sa, ioe)
    }
  }

  val selector: ProxySelector = Selector { ProxySelector.getDefault() }

  private fun isOurProxy(host: String?, port: Int): Boolean {
    val info = ForkTailscale.currentProxy() ?: return false
    return port == info.port && (host == info.host || host == "localhost")
  }

  /** CONNECT tunnels (https): OkHttp answers the proxy's 407 with the credentials. */
  val authenticator = Authenticator { route, response ->
    val address = route?.proxy?.address() as? InetSocketAddress
    val info = ForkTailscale.currentProxy()
    if (info == null || address == null || !isOurProxy(address.hostString, address.port) ||
      response.request.header("Proxy-Authorization") != null
    ) {
      null // not our proxy, or the credentials were already refused: give up
    } else {
      response.request.newBuilder().header("Proxy-Authorization", Credentials.basic(info.user, info.password)).build()
    }
  }

  /**
   * Plain-http requests through the proxy carry the credentials from the start. Waiting for the 407 would make OkHttp
   * send a whole upload body twice.
   */
  val networkInterceptor = Interceptor { chain ->
    val proxyAddress = chain.connection()?.route()?.proxy?.address() as? InetSocketAddress
    val info = ForkTailscale.currentProxy()
    val request = chain.request()
    if (info != null && proxyAddress != null && isOurProxy(proxyAddress.hostString, proxyAddress.port)) {
      chain.proceed(request.newBuilder().header("Proxy-Authorization", Credentials.basic(info.user, info.password)).build())
    } else {
      chain.proceed(request)
    }
  }

  /** java.net stacks (the home-screen widgets): the credentials come through the default Authenticator. */
  fun javaProxyCredentials(host: String?, port: Int): PasswordAuthentication? {
    val info = ForkTailscale.currentProxy() ?: return null
    if (!isOurProxy(host, port)) return null
    return PasswordAuthentication(info.user, info.password.toCharArray())
  }

  /** java.net connection that goes through the node when [url] is a tailnet host; the normal route otherwise. */
  fun open(url: URL): java.net.URLConnection {
    if (!ForkTailscale.routes(url.host)) return url.openConnection()
    val info = ForkTailscale.awaitProxy()
    return url.openConnection(if (info != null) httpProxy(info) else failClosed)
  }
}
