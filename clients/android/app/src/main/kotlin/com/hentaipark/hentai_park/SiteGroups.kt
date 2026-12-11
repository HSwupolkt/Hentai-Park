package com.hentaipark.hentai_park

/** 站点登记来源：内置/官方站点不是 url，通过链接或文件安装的第三方站点是 url。 */
internal fun isThirdPartySite(origin: String): Boolean = origin == "url"
