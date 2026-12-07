package app.alextran.immich.fork.tailscale

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * FORK(tailscale): the Dart settings page talks to [ForkTailscale] through this channel. See
 * mobile/lib/fork/tailscale/data/tailscale_channel.dart (the method names must match).
 */
object TailscaleChannel {
  private const val CHANNEL = "fork.tailscale/control"
  private val io = Executors.newCachedThreadPool { Thread(it, "fork-tailscale-io").apply { isDaemon = true } }
  private val main = Handler(Looper.getMainLooper())

  fun setUp(messenger: BinaryMessenger) {
    MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result -> handle(call, result) }
  }

  /** Runs [block] off the main thread (some calls wait for the network) and delivers its outcome on the main thread. */
  private fun async(result: MethodChannel.Result, block: () -> Any?) {
    io.execute {
      try {
        val value = block()
        main.post { result.success(value) }
      } catch (t: Throwable) {
        // The class and message of what the user can act on; never a stack trace.
        main.post { result.error("tailscale_error", t.message ?: t.javaClass.simpleName, null) }
      }
    }
  }

  private fun handle(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "getStatus" -> result.success(ForkTailscale.statusJson())
      "setEnabled" -> { ForkTailscale.setEnabled(call.argument<Boolean>("enabled") == true); result.success(null) }
      "setHostname" -> { ForkTailscale.setHostname(call.argument<String>("hostname").orEmpty()); result.success(null) }
      "setVerbose" -> { ForkTailscale.setVerbose(call.argument<Boolean>("verbose") == true); result.success(null) }
      "signIn" -> { ForkTailscale.signIn(call.argument<String>("authKey")); result.success(null) }
      "signOut" -> async(result) { ForkTailscale.signOut(); null }
      "resetIdentity" -> async(result) { ForkTailscale.resetIdentity(); null }
      "getVerboseLog" -> async(result) { ForkTailscale.verboseLog() }
      "getProxy" -> {
        // Dart's own HttpClient (the websocket) needs the proxy address; it is looked up without waiting.
        val p = ForkTailscale.currentProxy()
        val reply = hashMapOf<String, Any?>("enabled" to ForkTailscale.isEnabled)
        if (p != null) reply.putAll(mapOf("host" to p.host, "port" to p.port, "user" to p.user, "password" to p.password))
        result.success(reply)
      }
      else -> result.notImplemented()
    }
  }
}
