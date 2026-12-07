package cc.hafa.inbox.auth

import com.google.firebase.auth.GoogleAuthCredential
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class SignInResultTest {
    @Test
    fun `builds a Google credential from the tokens signIn returns`() {
        val result = SignInResult.parse(
            mapOf("idToken" to "id", "accessToken" to "access", "email" to "someone@example.com"),
        )
        assertEquals(SignInResult("id", "access", "someone@example.com"), result)
        val credential = result.credential()
        assertTrue(credential is GoogleAuthCredential)
        assertEquals("google.com", credential.provider)
    }

    @Test
    fun `leaves the access token out when signIn sent none`() {
        val result = SignInResult.parse(mapOf("idToken" to "id"))
        assertNull(result.accessToken)
        assertEquals("", result.email)
    }

    @Test
    fun `refuses an answer without an id token`() {
        assertThrows(IllegalStateException::class.java) {
            SignInResult.parse(mapOf("customToken" to "old"))
        }
        assertThrows(IllegalStateException::class.java) { SignInResult.parse(null) }
    }
}
