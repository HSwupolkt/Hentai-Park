package com.hentaipark.hentai_park

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SiteGroupsTest {
    @Test
    fun `only url origin belongs to third-party sites`() {
        assertTrue(isThirdPartySite("url"))
        assertFalse(isThirdPartySite("builtin"))
        assertFalse(isThirdPartySite("official"))
    }
}
