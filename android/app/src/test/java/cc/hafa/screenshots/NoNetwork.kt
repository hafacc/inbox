package cc.hafa.screenshots

import java.io.IOException
import java.net.Proxy
import java.net.ProxySelector
import java.net.SocketAddress
import java.net.URI
import java.util.Collections
import org.junit.rules.TestRule
import org.junit.runner.Description
import org.junit.runners.model.Statement

/**
 * Fails a test that tries to reach any server. Every connection the JVM opens through a [java.net.Socket], an
 * HttpURLConnection, OkHttp or gRPC first asks the default [ProxySelector] how to reach its address; this one refuses
 * them all and the test fails, naming each address tried, even when the try was on a background thread.
 */
class NoNetwork : TestRule {
    private val tried: MutableList<URI> = Collections.synchronizedList(mutableListOf())

    private val refuse = object : ProxySelector() {
        override fun select(uri: URI): List<Proxy> {
            tried += uri
            throw IllegalStateException("network blocked in this test: $uri")
        }

        override fun connectFailed(uri: URI?, address: SocketAddress?, error: IOException?) = Unit
    }

    override fun apply(base: Statement, description: Description): Statement = object : Statement() {
        override fun evaluate() {
            val before = ProxySelector.getDefault()
            ProxySelector.setDefault(refuse)
            try {
                base.evaluate()
            } finally {
                ProxySelector.setDefault(before)
            }
            check(tried.isEmpty()) { "tried to reach: ${tried.toSet().joinToString()}" }
        }
    }
}
