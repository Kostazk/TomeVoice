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
 * Mozilla's Readability and Defuddle over a page the app has already fetched,
 * two more readings of it beside the app's own (article.dart). They run in a
 * web view nobody sees, which loads nothing: the page is parsed as a document
 * apart, so none of its scripts run and none of its pictures are asked for.
 * The readings come one by one, so a slow second one does not lose the first.
 */
object ArticleReader {
    private const val TIMEOUT_MS = 12_000L

    /** Main thread only. [done] is called once, with the HTML of each reading that found an article. */
    @SuppressLint("SetJavaScriptEnabled")
    fun read(context: Context, url: String, html: String, done: (List<String>) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        var finished = false
        var web: WebView? = null
        val found = mutableListOf<String>()
        fun finish() {
            if (finished) return
            finished = true
            main.removeCallbacksAndMessages(null)
            // Not from inside one of its own callbacks.
            web?.let { page -> Handler(Looper.getMainLooper()).post { page.destroy() } }
            web = null
            done(found.toList())
        }
        try {
            fun asset(name: String) = context.assets.open(name).bufferedReader().use { it.readText() }
            // The page's text once, and a fresh document of it for each: both
            // change the one they are given.
            val scripts = listOf(
                """
                (function() {
                  const html = ${JSONObject.quote(html)};
                  window.articlePage = function() {
                    const page = new DOMParser().parseFromString(html, 'text/html');
                    if (!page.querySelector('base[href]')) {
                      const base = page.createElement('base');
                      base.setAttribute('href', ${JSONObject.quote(url)});
                      page.head.prepend(base);
                    }
                    return page;
                  };
                  ${asset("readability/Readability.js")}
                  try {
                    const article = new Readability(window.articlePage(), {maxElemsToParse: 60000}).parse();
                    return article && article.content || null;
                  } catch (_) {
                    return null;
                  }
                })()
                """.trimIndent(),
                """
                (function() {
                  ${asset("defuddle/defuddle.js")}
                  try {
                    const Reader = window.Defuddle.default || window.Defuddle;
                    return new Reader(window.articlePage(), {url: ${JSONObject.quote(url)}}).parse().content || null;
                  } catch (_) {
                    return null;
                  }
                })()
                """.trimIndent(),
            )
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
                    fun run(i: Int) {
                        if (finished) return
                        if (i == scripts.size) return finish()
                        view.evaluateJavascript(scripts[i]) { result ->
                            try {
                                (JSONTokener(result).nextValue() as? String)?.let(found::add)
                            } catch (_: Exception) {
                                // The other readings stand.
                            }
                            run(i + 1)
                        }
                    }
                    run(0)
                }

                override fun onRenderProcessGone(
                    view: WebView,
                    detail: android.webkit.RenderProcessGoneDetail,
                ): Boolean {
                    finish()
                    return true
                }
            }
            main.postDelayed({ finish() }, TIMEOUT_MS)
            page.loadDataWithBaseURL(null, "<!DOCTYPE html><title></title>", "text/html", "utf-8", null)
        } catch (_: Exception) {
            // No web view on this phone: the app's own reading stands.
            finish()
        }
    }
}
