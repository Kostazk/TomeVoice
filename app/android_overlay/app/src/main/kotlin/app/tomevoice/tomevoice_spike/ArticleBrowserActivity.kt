package app.tomevoice.tomevoice_spike

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.graphics.Bitmap
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File

/**
 * A browser solely for articles. Its own process and data directory keep
 * reader logins away from the source plugins' temporary cookie jars.
 */
class ArticleBrowserActivity : Activity() {
    companion object {
        private var profileReady = false
        private const val MAX_RESULT = 2 * 1024 * 1024
        private const val MAX_RECOVERIES = 2

        // How often, and how many times, YouTube's transcript is looked for
        // once it has been asked to show it.
        private const val TRANSCRIPT_WAIT = 700L
        private const val TRANSCRIPT_LOOKS = 14
    }

    private lateinit var root: LinearLayout
    private lateinit var holder: LinearLayout
    private lateinit var address: EditText
    private lateinit var status: TextView
    private lateinit var extract: Button
    private var web: WebView? = null
    private var current = ""
    private var recoveries = 0
    private var loadFailed = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < 28) {
            setResult(RESULT_CANCELED)
            finish()
            return
        }
        try {
            if (!profileReady) {
                WebView.setDataDirectorySuffix("articles")
                profileReady = true
            }
        } catch (_: Exception) {
            finish()
            return
        }
        if (intent.getBooleanExtra("clear", false)) {
            clearProfile()
            return
        }
        current = savedInstanceState?.getString("url") ?: intent.getStringExtra("url").orEmpty()
        if (!isPage(current)) {
            finish()
            return
        }
        root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val controls = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        controls.addView(button("Close") { finish() })
        address = EditText(this).apply {
            isSingleLine = true
            setText(current)
            contentDescription = "Article address"
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_URI
            imeOptions = EditorInfo.IME_ACTION_GO
            setOnEditorActionListener { _, action, _ ->
                if (action == EditorInfo.IME_ACTION_GO) {
                    navigate(text.toString())
                    true
                } else false
            }
        }
        controls.addView(address, LinearLayout.LayoutParams(0, -2, 1f))
        controls.addView(button("Reload") {
            recoveries = 0
            if (web == null) createWeb(current) else web?.reload()
        })
        root.addView(controls)
        status = TextView(this).apply {
            setPadding(16, 8, 16, 8)
            text = "Open the article and sign in if the site asks. Then extract it."
        }
        root.addView(status)
        holder = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        root.addView(holder, LinearLayout.LayoutParams(-1, 0, 1f))
        extract = button("Extract article") { extractPage() }
        nameButton(current)
        root.addView(extract, LinearLayout.LayoutParams(-1, -2))
        root.setOnApplyWindowInsetsListener { v, insets ->
            if (Build.VERSION.SDK_INT >= 30) {
                val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            } else {
                @Suppress("DEPRECATION")
                v.setPadding(insets.systemWindowInsetLeft, insets.systemWindowInsetTop,
                    insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
            }
            insets
        }
        setContentView(root)
        root.requestApplyInsets()
        createWeb(current)
    }

    private fun button(label: String, action: () -> Unit) = Button(this).apply {
        text = label
        setOnClickListener { action() }
    }

    private fun isPage(url: String): Boolean {
        val uri = Uri.parse(url)
        return (uri.scheme == "https" || uri.scheme == "http") && !uri.host.isNullOrEmpty()
    }

    // Whether [url] is a video of YouTube, whose transcript is what is taken.
    private fun isVideo(url: String): Boolean {
        val host = Uri.parse(url).host.orEmpty().lowercase()
        return host == "youtube.com" || host.endsWith(".youtube.com")
    }

    private fun nameButton(url: String) {
        extract.text = if (isVideo(url)) "Get its words" else "Extract article"
    }

    private fun navigate(raw: String) {
        val url = raw.trim().let { if (it.contains("://")) it else "https://$it" }
        if (!isPage(url)) {
            status.text = "Enter a web address."
            return
        }
        val keyboard = getSystemService(INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager
        keyboard.hideSoftInputFromWindow(address.windowToken, 0)
        current = url
        recoveries = 0
        if (web == null) createWeb(url) else web?.loadUrl(url)
    }

    private fun createWeb(url: String) {
        if (isFinishing || isDestroyed) return
        val page = try {
            WebView(this)
        } catch (_: Exception) {
            status.text = "The browser is unavailable. Try Reload."
            extract.isEnabled = false
            return
        }
        web = page
        page.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            userAgentString = userAgentString.replace("; wv", "").replace("Version/4.0 ", "")
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(page, true)
        page.webChromeClient = WebChromeClient()
        page.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                !isPage(request.url.toString())

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                if (web !== view) return
                loadFailed = false
                extract.isEnabled = false
                status.text = "Loading the page…"
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (web !== view || loadFailed) return
                current = url
                address.setText(url)
                extract.isEnabled = true
                nameButton(url)
                status.text = if (isVideo(url)) {
                    "Once the page shows the video, tap “Get its words” below. Answer YouTube's question about cookies first, if it asks."
                } else {
                    "Ready to extract. Sign in or dismiss site banners if needed."
                }
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame && web === view) {
                    loadFailed = true
                    extract.isEnabled = false
                    status.text = "The page could not load. Check the connection or use Reload."
                }
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (web !== view) return true
                holder.removeView(view)
                view.destroy()
                web = null
                extract.isEnabled = false
                if (recoveries++ < MAX_RECOVERIES) {
                    status.text = "The browser stopped. Reopening the article…"
                    holder.post { createWeb(current) }
                } else {
                    status.text = "The browser stopped again. Use Reload to try again, or Close."
                }
                return true
            }
        }
        holder.addView(page, LinearLayout.LayoutParams(-1, -1))
        extract.isEnabled = false
        page.loadUrl(url, mapOf("Accept-Language" to "el,en;q=0.9"))
    }

    // What is said in the video: the page is asked to show its transcript,
    // as a tap on its own button does, and that is read once it is there.
    // [asking] is one tap here: the button is clicked once for it on each
    // page, which may be another by now, after YouTube's question on cookies.
    private fun takeTranscript(page: WebView, look: Int, asking: Long = System.nanoTime()) {
        val script = """
            (function() {
              const lines = 'transcript-segment-view-model, ytd-transcript-segment-renderer';
              const heads = 'timeline-chapter-view-model h3, ytd-transcript-section-header-renderer';
              if (!document.querySelector(lines)) {
                const ask = document.querySelector('ytd-video-description-transcript-section-renderer button');
                if (ask && window.tvAsking !== '$asking') {
                  window.tvAsking = '$asking';
                  ask.click();
                }
                return JSON.stringify({asked: !!ask});
              }
              document.querySelectorAll('video').forEach(v => v.pause());
              const out = document.implementation.createHTMLDocument(document.title);
              const body = out.createElement('article');
              body.setAttribute('data-tv-transcript', '');
              document.querySelectorAll(lines + ', ' + heads).forEach(e => {
                const head = e.matches(heads);
                const said = head ? e : e.querySelector('.segment-text, [role="text"]');
                const at = e.querySelector('.segment-timestamp, [class*="Timestamp"]:not([class*="A11y"])');
                if (!said || !said.textContent.trim()) return;
                const p = out.createElement(head ? 'h2' : 'p');
                p.setAttribute('data-at', at ? at.textContent.trim() : '');
                p.textContent = said.textContent.trim();
                body.appendChild(p);
              });
              out.body.appendChild(body);
              return JSON.stringify({url: location.href, html: out.documentElement.outerHTML});
            })()
        """.trimIndent()
        page.evaluateJavascript(script) { result ->
            if (web !== page || isFinishing || isDestroyed) return@evaluateJavascript
            val json = try {
                JSONTokener(result).nextValue() as? String
            } catch (_: Exception) {
                null
            }
            val said = try {
                json?.let { JSONObject(it) }
            } catch (_: Exception) {
                null
            }
            when {
                said != null && said.has("html") -> give(json!!)
                look < TRANSCRIPT_LOOKS -> page.postDelayed({
                    if (web === page && !isFinishing && !isDestroyed) takeTranscript(page, look + 1, asking)
                }, TRANSCRIPT_WAIT)
                else -> {
                    status.text = if (said?.optBoolean("asked") == true) {
                        "YouTube has not shown the transcript yet. Try again in a moment."
                    } else {
                        "There is no transcript on this page. Wait until the video shows and try again; some videos have none."
                    }
                    extract.isEnabled = true
                }
            }
        }
    }

    // What was read from the page, handed to the app.
    private fun give(json: String) {
        try {
            if (json.toByteArray(Charsets.UTF_8).size > MAX_RESULT) throw IllegalStateException("Article too large")
            val file = File.createTempFile("article-", ".json", cacheDir)
            file.writeText(json)
            CookieManager.getInstance().flush()
            setResult(RESULT_OK, Intent().putExtra("file", file.absolutePath))
            finish()
        } catch (_: Exception) {
            status.text = "Could not extract this page. Try again after it has loaded."
            extract.isEnabled = true
        }
    }

    private fun extractPage() {
        val page = web ?: return
        extract.isEnabled = false
        if (isVideo(page.url ?: current)) {
            status.text = "Asking YouTube for the transcript…"
            takeTranscript(page, 0)
            return
        }
        status.text = "Finding the article…"
        val readability = assets.open("readability/Readability.js").bufferedReader().use { it.readText() }
        // Run against a clone. Keep the actual page intact so the reader can
        // continue a login or dismiss a banner. Never expose a cookie bridge.
        val script = """
            (function() {
              $readability
              const clone = document.cloneNode(true);
              const images = document.querySelectorAll('img');
              clone.querySelectorAll('img').forEach((img, i) => {
                const live = images[i];
                const src = img.getAttribute('data-src') || img.getAttribute('data-original') ||
                  img.getAttribute('data-lazy-src') || (live && live.currentSrc);
                if (src) img.setAttribute('src', src);
              });
              let article = null;
              try { article = new Readability(clone, {maxElemsToParse: 60000}).parse(); } catch (_) {}
              const out = document.implementation.createHTMLDocument(document.title);
              out.documentElement.lang = document.documentElement.lang || '';
              if (document.head) out.head.innerHTML = document.head.innerHTML;
              // The picture over the text is outside what Readability keeps.
              // Dart takes the page's sharing picture for it; a page that
              // names none is given the first large one it shows.
              if (!out.head.querySelector('meta[property="og:image"], meta[name="twitter:image"]')) {
                const lead = Array.from(images).find(img => img.naturalWidth >= 480 && img.naturalHeight >= 240 &&
                  /^https?:/.test(img.currentSrc || img.src) && !img.closest('nav, footer, aside'));
                if (lead) {
                  const meta = out.createElement('meta');
                  meta.setAttribute('property', 'og:image');
                  meta.setAttribute('content', lead.currentSrc || lead.src);
                  out.head.appendChild(meta);
                }
              }
              // So is the line saying who wrote it, which Readability often
              // misses: then the page's own author link. Dart takes this one
              // last, after any author the page's head names.
              const byline = (article && article.byline || Array.from(document.querySelectorAll(
                '[rel~="author"], [itemprop~="author"] [itemprop~="name"], [itemprop~="author"], .byline, .author'))
                .filter(e => !e.closest('aside, footer, nav, [class*="comment"]'))
                .map(e => e.textContent.trim()).find(t => t && t.length <= 100) || '').trim();
              if (byline && byline.length <= 200 && !out.head.querySelector('meta[name="byl"]')) {
                const meta = out.createElement('meta');
                meta.setAttribute('name', 'byl');
                meta.setAttribute('content', byline);
                out.head.appendChild(meta);
              }
              if (article && article.content) {
                out.body.innerHTML = '<article>' + article.content + '</article>';
              } else {
                const body = out.createElement('article');
                (document.body ? document.body.innerText : '').split(/\n+/).forEach(line => {
                  if (!line.trim()) return;
                  const p = out.createElement('p');
                  p.textContent = line;
                  body.appendChild(p);
                });
                out.body.appendChild(body);
              }
              return JSON.stringify({url: location.href, html: out.documentElement.outerHTML});
            })()
        """.trimIndent()
        page.evaluateJavascript(script) { result ->
            if (web !== page || isFinishing || isDestroyed) return@evaluateJavascript
            val json = try {
                JSONTokener(result).nextValue() as? String
            } catch (_: Exception) {
                null
            }
            // Nothing received is too little to hand on: said, to try again.
            if (json == null) {
                status.text = "Could not extract this page. Try again after it has loaded."
                extract.isEnabled = true
            } else {
                give(json)
            }
        }
    }

    private fun clearProfile() {
        val cookies = CookieManager.getInstance()
        cookies.removeAllCookies {
            cookies.flush()
            WebStorage.getInstance().deleteAllData()
            val page = WebView(this)
            page.clearCache(true)
            page.destroy()
            setResult(RESULT_OK, Intent().putExtra("cleared", true))
            finish()
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("url", current)
        super.onSaveInstanceState(outState)
    }

    override fun onPause() {
        if (profileReady) CookieManager.getInstance().flush()
        super.onPause()
    }

    override fun onDestroy() {
        web?.let { page ->
            holder.removeView(page)
            page.destroy()
        }
        web = null
        super.onDestroy()
    }
}
