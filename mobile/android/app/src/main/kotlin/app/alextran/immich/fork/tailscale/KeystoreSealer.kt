package app.alextran.immich.fork.tailscale

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import forkts.Sealer
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * FORK(tailscale): encrypts the Tailscale node's secret keys with an AES-256-GCM key that lives in the Android Keystore.
 *
 * The key is created inside the Keystore and can never be read out of it (not by this app, not from a copy of the app's
 * files). StrongBox (a separate secure chip) is used when the phone has one. The stored name of each secret is
 * authenticated together with it (AAD), so an encrypted file cannot be moved to another slot.
 *
 * Format of a sealed blob: [version=1][12-byte IV][ciphertext + 16-byte tag].
 */
class KeystoreSealer : Sealer {
  override fun seal(plain: ByteArray, aad: String): ByteArray {
    val cipher = Cipher.getInstance(TRANSFORM)
    cipher.init(Cipher.ENCRYPT_MODE, key()) // the Keystore picks a fresh random IV
    cipher.updateAAD(aad.toByteArray(Charsets.UTF_8))
    val iv = cipher.iv
    check(iv.size == IV_BYTES) { "unexpected IV size" }
    return byteArrayOf(VERSION) + iv + cipher.doFinal(plain)
  }

  override fun open(sealed: ByteArray, aad: String): ByteArray {
    require(sealed.size > 1 + IV_BYTES + TAG_BITS / 8 && sealed[0] == VERSION) { "unknown sealed format" }
    val iv = sealed.copyOfRange(1, 1 + IV_BYTES)
    val cipher = Cipher.getInstance(TRANSFORM)
    cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, iv))
    cipher.updateAAD(aad.toByteArray(Charsets.UTF_8))
    return cipher.doFinal(sealed, 1 + IV_BYTES, sealed.size - 1 - IV_BYTES)
  }

  @Synchronized
  private fun key(): SecretKey {
    val store = KeyStore.getInstance(PROVIDER).apply { load(null) }
    (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
    return try {
      generate(strongBox = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
    } catch (_: StrongBoxUnavailableException) {
      generate(strongBox = false)
    }
  }

  private fun generate(strongBox: Boolean): SecretKey {
    val spec = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
      .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
      .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
      .setKeySize(256)
      // No unlock requirement: backups and syncs must be able to reach the home server while the phone is locked.
      .setUserAuthenticationRequired(false)
      .apply { if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) setIsStrongBoxBacked(true) }
      .build()
    return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).apply { init(spec) }.generateKey()
  }

  /** Removes the Keystore key (used when the identity is reset and the old, unreadable files are discarded). */
  fun deleteKey() {
    val store = KeyStore.getInstance(PROVIDER).apply { load(null) }
    if (store.containsAlias(ALIAS)) store.deleteEntry(ALIAS)
  }

  private companion object {
    const val PROVIDER = "AndroidKeyStore"
    const val ALIAS = "fork_tailscale_state_v1"
    const val TRANSFORM = "AES/GCM/NoPadding"
    const val VERSION: Byte = 1
    const val IV_BYTES = 12
    const val TAG_BITS = 128
  }
}
