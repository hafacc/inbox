package cc.hafa.inbox.auth

import com.google.firebase.auth.AuthCredential
import com.google.firebase.auth.GoogleAuthProvider

/** What the `signIn` function returns: Google's tokens from the code exchange and the account's email. */
data class SignInResult(
    /** Google id token, issued to the Web client. */
    val idToken: String,
    /** Google access token from the same exchange, or null when none came. */
    val accessToken: String?,
    /** Google account email. */
    val email: String,
) {
    /** The Firebase credential for Google's sign-in with these tokens. */
    fun credential(): AuthCredential = GoogleAuthProvider.getCredential(idToken, accessToken)

    /** Reads and checks the callable's answer. */
    companion object {
        /** Reads the callable's answer, throwing when it lacks the id token. */
        fun parse(data: Any?): SignInResult {
            val map = data as? Map<*, *> ?: error("signIn returned no data")
            val idToken = (map["idToken"] as? String)?.takeIf { it.isNotEmpty() }
                ?: error("signIn returned no id token")
            return SignInResult(
                idToken = idToken,
                accessToken = (map["accessToken"] as? String)?.takeIf { it.isNotEmpty() },
                email = map["email"] as? String ?: "",
            )
        }
    }
}
