package app.alextran.immich.fork.tailscale

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import forkts.Forkts
import forkts.Node
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

/**
 * FORK(tailscale): owns the embedded Tailscale node for the whole app process (UI, background sync and widgets share it).
 * See mobile/lib/fork/tailscale/ for the Dart side and mobile/fork_tailscale/ for the Go library.
 *
 * What is stored, and where:
 *  - On/off, device name, verbose-log flag: plain SharedPreferences. They are settings, not secrets, and they must be
 *    readable before Flutter starts (a background upload runs without the UI).
 *  - The node's keys: encrypted by [KeystoreSealer], in the app's no-backup folder (handled inside the Go library).
 *  - An auth key typed by the user: never stored; it is passed to the node once and forgotten.
 *
 * The Go library (and its native code) is only loaded when the feature is turned on.
 */
object ForkTailscale {
  private const val TAG = "ForkTailscale"
  private const val PREFS = "fork.tailscale"
  private const val KEY_ENABLED = "enabled"
  private const val KEY_HOSTNAME = "hostname"
  private const val KEY_VERBOSE = "verbose"
  const val DEFAULT_HOSTNAME = "immich-android"

  /** Where the local proxy listens and how to authenticate to it. */
  data class ProxyInfo(val host: String, val port: Int, val user: String, val password: String)

  private val lock = Any()
  private var appContext: Context? = null
  private var prefs: SharedPreferences? = null
  private var node: Node? = null
  private val sealer by lazy { KeystoreSealer() }

  @Volatile private var cached: ProxyInfo? = null
  @Volatile private var startError: String? = null

  /** True while the user has switched Tailscale on. Read on every request, so it is a plain field. */
  @Volatile var isEnabled: Boolean = false
    private set

  // Starting, stopping and signing out can block (the Go library talks to Tailscale), so they never run on the caller.
  private val worker = Executors.newSingleThreadExecutor { Thread(it, "fork-tailscale").apply { isDaemon = true } }

  val hostname: String get() = prefs?.getString(KEY_HOSTNAME, DEFAULT_HOSTNAME) ?: DEFAULT_HOSTNAME
  val verbose: Boolean get() = prefs?.getBoolean(KEY_VERBOSE, false) ?: false

  /** Call once from Application.onCreate. Cheap when the feature is off. */
  fun init(ctx: Context) {
    synchronized(lock) {
      if (appContext != null) return
      appContext = ctx.applicationContext
      prefs = appContext!!.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
      isEnabled = prefs!!.getBoolean(KEY_ENABLED, false)
    }
    if (isEnabled) startAsync(authKey = null)
  }

  private fun stateDir(): String = File(appContext!!.noBackupFilesDir, "fork_tailscale").absolutePath

  private fun ensureNode(): Node = synchronized(lock) {
    node ?: Forkts.newNode(stateDir(), sealer).also { node = it }
  }

  private fun startAsync(authKey: String?, restart: Boolean = false) {
    worker.execute {
      try {
        val n = ensureNode()
        if (restart) {
          n.stop()
          cached = null
        }
        startError = null
        n.start(hostname, authKey.orEmpty(), verbose)
      } catch (t: Throwable) {
        // Only the class of the problem: messages from the Go side can contain addresses.
        startError = t.javaClass.simpleName
        Log.w(TAG, "start failed: ${t.javaClass.simpleName}")
      }
    }
  }

  // ------------------------------------------------------------------ settings and actions (from the Dart channel)

  fun setEnabled(on: Boolean) {
    prefs?.edit()?.putBoolean(KEY_ENABLED, on)?.apply()
    isEnabled = on
    if (on) {
      startAsync(authKey = null)
      routeChanged()
    } else {
      worker.execute {
        try { node?.stop() } catch (t: Throwable) { Log.w(TAG, "stop failed: ${t.javaClass.simpleName}") }
        cached = null
        routeChanged()
      }
    }
  }

  fun setHostname(name: String) {
    prefs?.edit()?.putString(KEY_HOSTNAME, name.trim().ifEmpty { DEFAULT_HOSTNAME })?.apply()
  }

  fun setVerbose(on: Boolean) {
    prefs?.edit()?.putBoolean(KEY_VERBOSE, on)?.apply()
    if (isEnabled) startAsync(authKey = null, restart = true) // the flag is read when the node starts
  }

  /** Turns the feature on and (re)starts the node. A non-empty [authKey] signs in without opening a browser. */
  fun signIn(authKey: String?) {
    prefs?.edit()?.putBoolean(KEY_ENABLED, true)?.apply()
    isEnabled = true
    startAsync(authKey = authKey?.trim()?.ifEmpty { null }, restart = !authKey.isNullOrBlank())
    routeChanged()
  }

  /** Signs this device out of the tailnet and deletes its saved identity. Blocks; call from a worker thread. */
  fun signOut() {
    val n = synchronized(lock) { node } ?: throw IllegalStateException("Tailscale is not running")
    n.logout()
    cached = null
  }

  /** Deletes the saved identity on this phone only. Blocks; call from a worker thread. */
  fun resetIdentity() {
    synchronized(lock) { node }?.reset()
    sealer.deleteKey()
    cached = null
    if (isEnabled) startAsync(authKey = null)
  }

  fun verboseLog(): String = try { synchronized(lock) { node }?.verboseLog().orEmpty() } catch (t: Throwable) { "" }

  /** Status for the settings page: our settings plus the node's own status. */
  fun statusJson(): String {
    val out = JSONObject()
      .put("enabled", isEnabled)
      .put("hostname", hostname)
      .put("verbose", verbose)
    try {
      val n = synchronized(lock) { node }
      val nodeJson = if (n != null) JSONObject(n.statusJSON()) else JSONObject().put("state", "stopped")
      out.put("node", nodeJson)
      startError?.let { out.put("startError", it) }
    } catch (t: Throwable) {
      out.put("unavailable", t.javaClass.simpleName)
    }
    return out.toString()
  }

  // ------------------------------------------------------------------ proxy for the app's HTTP clients

  /** Non-blocking: the proxy if it is already known. */
  fun currentProxy(): ProxyInfo? {
    cached?.let { return it }
    if (!isEnabled) return null
    return readProxy()
  }

  /** Waits (up to [timeoutMs]) for the node's local proxy to come up. Null means it is not available: fail closed. */
  fun awaitProxy(timeoutMs: Long = 10_000): ProxyInfo? {
    if (!isEnabled) return null
    val deadline = System.currentTimeMillis() + timeoutMs
    while (System.currentTimeMillis() < deadline) {
      cached?.let { return it }
      readProxy()?.let { return it }
      if (startError != null) return null
      Thread.sleep(50)
    }
    return null
  }

  private fun readProxy(): ProxyInfo? {
    val n = synchronized(lock) { node } ?: return null
    return try {
      val addr = n.proxyAddress()
      if (addr.isEmpty()) return null
      val password = n.proxyPassword()
      if (password.isEmpty()) return null
      val host = addr.substringBeforeLast(':')
      val port = addr.substringAfterLast(':').toIntOrNull() ?: return null
      ProxyInfo(host, port, n.proxyUsername(), password).also { cached = it }
    } catch (t: Throwable) {
      null
    }
  }

  /** Should this host go through Tailscale? Same rule the Go proxy enforces. */
  fun routes(host: String?): Boolean {
    if (host == null || !isEnabled) return false
    return try { Forkts.routeAllowed(host) } catch (t: Throwable) { false }
  }

  /** Called when the on/off state changes: drop pooled connections so new requests take the new route. */
  private fun routeChanged() {
    app.alextran.immich.core.HttpClientManager.forkRouteChanged()
  }
}
