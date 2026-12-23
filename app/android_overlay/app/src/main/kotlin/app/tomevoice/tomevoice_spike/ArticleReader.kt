package app.tomevoice.tomevoice_spike

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONObject
import org.json.JSONTokener

/**
 * Mozilla's Readability over a page the app has already fetched, as a second
 * reading of it beside the app's own (article.dart). It runs in a web view
 * nobody sees, which loads nothing: the page is parsed as a document apart,
 * so none of its scripts run and none of its pictures are asked for.
 */
object ArticleReader {
    private const val TIMEOUT_MS = 10_000L

    /** Main thread only. [done] is called once, with the article's HTML or null. */
    @SuppressLint("SetJavaScriptEnabled")
    fun read(context: Context, url: String, html: String, done: (String?) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        var finished = false
        var web: WebView? = null
        fun finish(content: String?) {
            if (finished) return
            finished = true
            main.removeCallbacksAndMessages(null)
            // Not from inside one of its own callbacks.
            web?.let { page -> Handler(Looper.getMainLooper()).post { page.destroy() } }
            web = null
            done(content)
        }
        try {
            val readability =
                context.assets.open("readability/Readability.js").bufferedReader().use { it.readText() }
            val script = """
                (function() {
                  $readability
                  try {
                    const page = new DOMParser().parseFromString(${JSONObject.quote(html)}, 'text/html');
                    if (!page.querySelector('base[href]')) {
                      const base = page.createElement('base');
                      base.setAttribute('href', ${JSONObject.quote(url)});
                      page.head.prepend(base);
                    }
                    const article = new Readability(page, {maxElemsToParse: 60000}).parse();
                    return article && article.content || null;
                  } catch (_) {
                    return null;
                  }
                })()
            """.trimIndent()
            val page = WebView(context.applicationContext)
            web = page
            page.settings.apply {
                javaScriptEnabled = true
                blockNetworkLoads = true
                allowFileAccess = false
                allowContentAccess = false
            }
            var asked = false
            page.webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, loaded: String?) {
                    if (finished || asked) return
                    asked = true
                    view.evaluateJavascript(script) { result ->
                        finish(
                            try {
                                JSONTokener(result).nextValue() as? String
                            } catch (_: Exception) {
                                null
                            },
                        )
                    }
                }

                override fun onRenderProcessGone(
                    view: WebView,
                    detail: android.webkit.RenderProcessGoneDetail,
                ): Boolean {
                    finish(null)
                    return true
                }
            }
            main.postDelayed({ finish(null) }, TIMEOUT_MS)
            page.loadDataWithBaseURL(null, "<!DOCTYPE html><title></title>", "text/html", "utf-8", null)
        } catch (_: Exception) {
            // No web view on this phone: the app's own reading stands.
            finish(null)
        }
    }
}
