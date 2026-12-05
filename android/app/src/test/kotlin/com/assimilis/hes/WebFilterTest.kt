package com.assimilis.hes

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class WebFilterTest {
    private fun blocked(s: String, adult: Boolean = true, sites: List<String> = emptyList()) = WebFilter.check(s, adult, sites)

    @Test fun hostFromWhatTheBarShows() {
        assertEquals("m.pornhub.com", WebFilter.hostOf("https://m.Pornhub.com/view_video.php?x=1"))
        assertEquals("nhentai.net", WebFilter.hostOf("nhentai.net/g/1234/"))
        assertEquals("example.com", WebFilter.hostOf("user@example.com:8080/path"))
        assertNull(WebFilter.hostOf("how to cook rice"))
        assertNull(WebFilter.hostOf("hello"))
    }

    @Test fun knownAdultSitesAndSubdomains() {
        for (u in listOf("pornhub.com", "https://www.xvideos.com/", "m.xhamster.com/videos", "nhentai.net/g/1", "hanime.tv", "e-hentai.org", "rule34.xxx/index.php")) {
            assertNotNull(u, blocked(u))
        }
        assertEquals("adult", blocked("something.xxx")?.reason)
    }

    @Test fun adultWordsInAddressesAndSearches() {
        assertNotNull(blocked("free-porn-tube.net/watch"))
        assertNotNull(blocked("best hentai 2026"))
        assertNotNull(blocked("google.com/search?q=hentai+manga"))
        assertNotNull(blocked("r34 overwatch"))
    }

    @Test fun normalSitesPass() {
        for (u in listOf("youtube.com/watch?v=1", "essex.ac.uk", "github.com", "xxxtentacion lyrics", "spotify.com", "how to grow muscle", "middlesex university")) {
            assertNull(u, blocked(u))
        }
    }

    @Test fun searchesForHelpPass() {
        assertNull(blocked("porn addiction help"))
        assertNull(blocked("google.com/search?q=how+to+quit+porn"))
        assertNull(blocked("nofap recovery tips"))
        assertNotNull("a site is a site, even with help in the path", blocked("pornhub.com/help"))
    }

    @Test fun ownSitesWithSubdomains() {
        val mine = listOf("reddit.com", " https://www.Stake.com/ ")
        assertEquals("site", blocked("old.reddit.com/r/all", adult = false, sites = mine)?.reason)
        assertEquals("stake.com", blocked("stake.com/casino", adult = false, sites = mine)?.match)
        assertNull(blocked("notreddit.com", adult = false, sites = mine))
    }

    @Test fun adultListCanBeTurnedOff() {
        assertNull(blocked("pornhub.com", adult = false))
    }
}
