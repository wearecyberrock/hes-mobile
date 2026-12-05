package com.assimilis.hes

/**
 * Decides whether what a browser's address bar shows should be blocked. Pure, so it is unit tested on the JVM.
 *
 * Two lists:
 *  - adult (on by default): known adult/hentai domains, and words that only appear in adult addresses or searches;
 *  - the player's own sites (any domain they add: a casino, a forum, a feed), matched with their subdomains.
 * A search about quitting ("porn addiction help", "nofap recovery") is allowed: that is the user getting help.
 */
object WebFilter {
    private val ADULT_DOMAINS = setOf(
        "pornhub.com", "xvideos.com", "xnxx.com", "xhamster.com", "redtube.com", "youporn.com", "spankbang.com",
        "tube8.com", "beeg.com", "eporner.com", "motherless.com", "porntrex.com", "txxx.com", "hqporner.com",
        "youjizz.com", "tnaflix.com", "drtuber.com", "sunporno.com", "porn.com", "pornone.com", "4tube.com",
        "fuq.com", "ixxx.com", "thumbzilla.com", "brazzers.com", "realitykings.com", "bangbros.com",
        "onlyfans.com", "fansly.com", "chaturbate.com", "stripchat.com", "bongacams.com", "cam4.com", "camsoda.com",
        "livejasmin.com", "myfreecams.com", "erome.com", "fapello.com", "thothub.tv", "coomer.su", "kemono.su",
        "nhentai.net", "nhentai.to", "hanime.tv", "hentaihaven.xxx", "hentai.tv", "e-hentai.org", "exhentai.org",
        "rule34.xxx", "rule34.paheal.net", "rule34video.com", "gelbooru.com", "danbooru.donmai.us", "hentaifox.com",
        "hitomi.la", "tsumino.com", "pururin.to", "simply-hentai.com", "luscious.net", "f95zone.to", "literotica.com",
        "sex.com", "xxx.com", "redgifs.com", "scrolller.com", "imagefap.com", "eroprofile.com", "manyvids.com",
        "clips4sale.com", "spankwire.com", "xtube.com", "porndig.com", "pornpics.com", "pichunter.com",
    )

    /** Words that, inside an address or a search, are adult on their own. */
    private val ADULT_WORDS = listOf(
        "porn", "hentai", "xxx", "nsfw", "xvideo", "xnxx", "xhamster", "rule34", "onlyfans", "camgirl", "nudes",
        "milf", "hardcore sex", "sex video", "sex tape", "nude video", "naked girls", "boobs", "blowjob", "r34",
    )

    /** Searches about getting free of it. */
    private val HELP_WORDS = listOf("addiction", "addicted", "recovery", "quit", "quitting", "stop watching", "nofap", "help", "therapy", "blocker")

    data class Verdict(val reason: String, val match: String)

    /** "https://m.Pornhub.com/view?x" → "m.pornhub.com"; plain search text → null. */
    fun hostOf(text: String): String? {
        var t = text.trim().lowercase()
        if (t.isEmpty() || t.contains(' ')) return null
        t = t.substringAfter("://").substringBefore('/').substringBefore('?').substringBefore('#').substringBefore(':')
        t = t.substringAfter('@')
        return if (t.contains('.') && t.length > 3 && t.all { it.isLetterOrDigit() || it == '.' || it == '-' }) t else null
    }

    private fun under(host: String, domain: String) = host == domain || host.endsWith(".$domain")

    /**
     * [shown] = the address bar's text (a URL, or the search words some browsers show on a results page).
     * [adult] = the default adult list is on. [sites] = the player's own blocked domains.
     */
    fun check(shown: String, adult: Boolean, sites: Collection<String>): Verdict? {
        val text = shown.trim().lowercase()
        if (text.isEmpty()) return null
        val host = hostOf(text)
        for (s in sites) {
            val d = (hostOf(s) ?: s.trim().lowercase()).removePrefix("www.") // "www.stake.com" also blocks stake.com
            if (d.isEmpty()) continue
            if (host != null && under(host, d)) return Verdict("site", d)
        }
        if (!adult) return null
        if (host != null) {
            ADULT_DOMAINS.firstOrNull { under(host, it) }?.let { return Verdict("adult", it) }
            if (host.endsWith(".xxx") || host.endsWith(".porn") || host.endsWith(".sex") || host.endsWith(".adult")) {
                return Verdict("adult", host.substringAfterLast('.'))
            }
        }
        // Words: in a URL look at host and path; in a search, skip if it is about quitting.
        val searchy = host == null || text.contains("search") || text.contains("q=")
        val decoded = text.replace('+', ' ').replace("%20", " ").replace('-', ' ').replace('_', ' ')
        if (searchy && HELP_WORDS.any { decoded.contains(it) }) return null
        ADULT_WORDS.firstOrNull { w -> matchesWord(decoded, w) }?.let { return Verdict("adult", it) }
        return null
    }

    /** Words that only count on their own ("xxx" is not "xxxtentacion"); the rest may sit inside a name ("freepornsite"). */
    private val EDGED = setOf("xxx", "milf", "nudes", "boobs", "r34")

    private fun matchesWord(text: String, w: String): Boolean {
        if (w !in EDGED && !w.contains(' ')) return text.contains(w)
        return Regex("(^|[^a-z0-9])${Regex.escape(w)}([^a-z0-9]|$)").containsMatchIn(text)
    }

    /** Address-bar view ids of the common Android browsers (Samsung Internet first: Galaxy phones). */
    val URL_BAR_IDS = mapOf(
        "com.sec.android.app.sbrowser" to listOf("com.sec.android.app.sbrowser:id/location_bar_edit_text", "com.sec.android.app.sbrowser:id/url_bar_text"),
        "com.android.chrome" to listOf("com.android.chrome:id/url_bar", "com.android.chrome:id/search_box_text"),
        "com.chrome.beta" to listOf("com.chrome.beta:id/url_bar"),
        "com.brave.browser" to listOf("com.brave.browser:id/url_bar"),
        "com.microsoft.emmx" to listOf("com.microsoft.emmx:id/url_bar"),
        "com.opera.browser" to listOf("com.opera.browser:id/url_field"),
        "com.opera.mini.native" to listOf("com.opera.mini.native:id/url_field"),
        "org.mozilla.firefox" to listOf("org.mozilla.firefox:id/mozac_browser_toolbar_url_view", "org.mozilla.firefox:id/url_bar_title"),
        "org.mozilla.focus" to listOf("org.mozilla.focus:id/display_url", "org.mozilla.focus:id/mozac_browser_toolbar_url_view"),
        "com.duckduckgo.mobile.android" to listOf("com.duckduckgo.mobile.android:id/omnibarTextInput"),
        "com.vivaldi.browser" to listOf("com.vivaldi.browser:id/url_bar"),
        "com.kiwibrowser.browser" to listOf("com.kiwibrowser.browser:id/url_bar"),
        "com.mi.globalbrowser" to listOf("com.mi.globalbrowser:id/url"),
        "com.UCMobile.intl" to listOf("com.UCMobile.intl:id/titlebar_url"),
    )
}
