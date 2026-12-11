package com.hentaipark.hentai_park

import android.content.Context
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.OpenDocument
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import uniffi.park_ffi.PluginOffer
import java.io.ByteArrayOutputStream

private fun JSONArray.entries() = List(length()) { getJSONObject(it) }

/** 第三方站点列表与安装、更新、卸载操作。站点账号和站点设置沿用手动打开的 SourceOptions。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ThirdPartySitesPage(prefs: ReaderPreferences, sites: List<JSONObject>, onOpenSite: (String) -> Unit,
                                 onChanged: () -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val phone = LocalConfiguration.current.smallestScreenWidthDp < 600
    val version = remember {
        runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty() }.getOrDefault("")
    }
    var busy by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    var adding by remember { mutableStateOf(false) }
    var address by rememberSaveable { mutableStateOf<String?>(null) }
    var repository by remember { mutableStateOf<List<JSONObject>?>(null) }
    var offer by remember { mutableStateOf<PluginOffer?>(null) }
    val descriptions = remember { mutableStateMapOf<String, JSONObject>() }
    DisposableEffect(offer) {
        val previous = offer
        onDispose { previous?.close() }
    }
    fun work(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = null
        scope.launch {
            try { action(); failed = false }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { failed = true; error = "站点加载失败，请重试" }
            finally { busy = false }
        }
    }
    fun installed(site: JSONObject, action: String) {
        work {
            offer = sourceCall(context, prefs.proxy) { s, r ->
                s.previewInstalledPlugin(site.toString(), action, null, version, r)
            }
        }
    }
    val file = rememberLauncherForActivityResult(OpenDocument()) { uri ->
        if (uri != null) work {
            val bytes = requireNotNull(context.contentResolver.openInputStream(uri)).use { input ->
                val out = ByteArrayOutputStream()
                val buffer = ByteArray(16 * 1024)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    require(out.size() + count <= 4 * 1024 * 1024)
                    out.write(buffer, 0, count)
                }
                out.toByteArray()
            }
            offer = sourceCall(context, prefs.proxy) { s, r -> s.previewPluginFile(bytes, version, r) }
        }
    }
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyColumn(Modifier.widthIn(max = 760.dp).fillMaxSize(),
            contentPadding = PaddingValues(top = 8.dp, bottom = 96.dp)) {
            item {
                Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(prefs.tr("第三方站点由各自的作者独立发布和维护。安装前请核对来源与校验值。"),
                        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    if (!phone) {
                        OutlinedButton(enabled = !busy, onClick = { adding = true }) {
                            Text(prefs.tr("从链接或文件添加"))
                        }
                    }
                    if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                    notice?.let { Text(prefs.tr(it)) }
                }
            }
            if (failed) item { Failure("站点加载失败，请重试", prefs::tr) { onChanged() } }
            if (sites.isEmpty() && !failed) item {
                LibraryEmptyState(prefs, R.drawable.tune, "还没有第三方站点",
                    "通过链接或文件安装站点；安装前会显示脚本来源与校验值。") {
                    Button(enabled = !busy, onClick = { adding = true }) { Text(prefs.tr("添加站点")) }
                }
            }
            items(sites, key = { it.getString("key") }) { site ->
                val id = site.getString("key")
                val identity = site.optString("installGeneration", site.optString("version"))
                LaunchedEffect(identity) {
                    if (id !in descriptions) {
                        try {
                            descriptions[id] = JSONObject(sourceCall(context, prefs.proxy) { s, r ->
                                s.pluginDescription(id, r)
                            })
                        } catch (e: CancellationException) { throw e }
                        catch (_: Exception) { /* 损坏的站点仍可按登记的标识管理。 */ }
                    }
                }
                val info = descriptions[id]
                val enabled = site.optBoolean("enabled", true)
                val name = info?.optString("name")?.takeIf { it.isNotBlank() } ?: id
                val subtitle = listOfNotNull(
                    site.optString("version").takeIf(String::isNotBlank)?.let { "v$it" },
                    prefs.tr("第三方站点"),
                    site.optString("sha256").take(8).takeIf(String::isNotBlank),
                    prefs.tr("已停用").takeIf { !enabled },
                ).joinToString(" · ")
                var menu by remember { mutableStateOf(false) }
                Surface(color = MaterialTheme.colorScheme.surface) {
                    SitePhoneTile(name, subtitle, modifier = Modifier.clickable(enabled = !busy) { onOpenSite(id) },
                        minHeight = 64.dp, detailMaxLines = 2, titleWeight = FontWeight.SemiBold,
                        endInset = 8.dp, leading = { SiteMark(id, info, prefs, 40.dp) },
                        trailing = {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Switch(enabled, enabled = !busy, onCheckedChange = { value ->
                                    work {
                                        sourceCall(context, prefs.proxy) { s, r -> s.setPluginEnabled(id, value, r) }
                                        prefs.displayOrder.clear()
                                        onChanged()
                                    }
                                })
                                Box {
                                    IconButton(enabled = !busy, onClick = { menu = true }) {
                                        Icon(painterResource(R.drawable.more_action), prefs.tr("更多"))
                                    }
                                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                                        DropdownMenuItem(text = { Text(prefs.tr("站点设置")) }, onClick = {
                                            menu = false
                                            onOpenSite(id)
                                        })
                                        if (site.optString("url").isNotBlank()) DropdownMenuItem(
                                            text = { Text(prefs.tr("检查更新")) },
                                            onClick = { menu = false; installed(site, "update") })
                                        DropdownMenuItem(text = { Text(prefs.tr("卸载")) }, onClick = {
                                            menu = false
                                            installed(site, "uninstall")
                                        })
                                    }
                                }
                            }
                        })
                }
            }
        }
        if (phone && sites.isNotEmpty()) {
            Surface(onClick = { if (!busy) adding = true }, enabled = !busy,
                modifier = Modifier.align(Alignment.BottomEnd).padding(16.dp),
                shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.primary,
                contentColor = MaterialTheme.colorScheme.onPrimary, shadowElevation = 2.dp) {
                Row(Modifier.heightIn(min = 56.dp).padding(start = 16.dp, end = 16.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                    Icon(painterResource(R.drawable.add_action), null)
                    Text(prefs.tr("添加站点"), style = MaterialTheme.typography.labelLarge)
                }
            }
        }
    }
    if (adding) {
        ModalBottomSheet(onDismissRequest = { if (!busy) adding = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(prefs.tr("添加第三方站点"), style = MaterialTheme.typography.titleLarge)
                Text(prefs.tr("通过链接或文件安装站点；安装前会显示脚本来源与校验值。"),
                    style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                SitePhoneTile(prefs.tr("从链接添加"), prefs.tr("填写 .js 脚本或 .json 索引地址"),
                    modifier = Modifier.clickable(enabled = !busy) { adding = false; address = "" },
                    leading = { Icon(painterResource(R.drawable.add_action), null) },
                    trailing = { Icon(painterResource(R.drawable.settings_next), null) })
                SitePhoneTile(prefs.tr("从文件添加"), "JS",
                    modifier = Modifier.clickable(enabled = !busy) { adding = false; file.launch(arrayOf("*/*")) },
                    leading = { Icon(painterResource(R.drawable.folder_action), null) },
                    trailing = { Icon(painterResource(R.drawable.settings_next), null) })
                TextButton(enabled = !busy, modifier = Modifier.align(Alignment.End),
                    onClick = { adding = false }) { Text(prefs.tr("取消")) }
            }
        }
    }
    address?.let { url ->
        var pasteFailed by remember { mutableStateOf(false) }
        AlertDialog(onDismissRequest = { if (!busy) address = null },
            title = { Text(prefs.tr("从链接添加")) },
            text = {
                Column {
                    OutlinedTextField(value = url, onValueChange = { address = it; pasteFailed = false },
                        singleLine = true, label = { Text("HTTPS URL") }, trailingIcon = {
                            TextButton(onClick = {
                                try {
                                    val clipboard = context.getSystemService(android.content.ClipboardManager::class.java)
                                    val clip = clipboard?.primaryClip
                                    if (clip != null && clip.itemCount > 0) clip.getItemAt(0).text?.let { address = it.toString().trim() }
                                    pasteFailed = false
                                } catch (_: SecurityException) { pasteFailed = true }
                            }) { Text(prefs.tr("粘贴")) }
                        })
                    if (pasteFailed) Text(prefs.tr("无法读取剪贴板，请重试"), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = { TextButton(onClick = { address = null }) { Text(prefs.tr("取消")) } },
            confirmButton = {
                TextButton(enabled = url.isNotBlank() && !busy, onClick = {
                    val target = url.trim()
                    address = null
                    work {
                        if (target.substringBefore('?').substringBefore('#').endsWith(".json", true)) {
                            repository = JSONArray(sourceCall(context, prefs.proxy) { s, r -> s.pluginRepository(target, r) }).entries()
                        } else {
                            offer = sourceCall(context, prefs.proxy) { s, r -> s.previewPluginUrl(target, null, version, r) }
                        }
                    }
                }) { Text(prefs.tr("下一步")) }
            })
    }
    repository?.let { list ->
        AlertDialog(onDismissRequest = { if (!busy) repository = null },
            title = { Text(prefs.tr("选择站点")) },
            text = {
                Column(Modifier.heightIn(max = 360.dp).verticalScroll(rememberScrollState())) {
                    for (entry in list) {
                        TextButton(enabled = !busy, onClick = {
                            repository = null
                            work {
                                offer = sourceCall(context, prefs.proxy) { s, r ->
                                    s.previewPluginUrl(entry.getString("url"),
                                        if (entry.isNull("sha256")) null else entry.getString("sha256"), version, r)
                                }
                            }
                        }) {
                            Column(Modifier.fillMaxWidth()) {
                                Text(entry.optString("name").ifBlank { entry.optString("key") }, maxLines = 1,
                                    overflow = TextOverflow.Ellipsis)
                                Text(entry.optString("version"), style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { repository = null }) { Text(prefs.tr("取消")) } })
    }
    offer?.let { candidate ->
        PluginReview(prefs, candidate, busy, error, { if (!busy) offer = null }) {
            work {
                val info = JSONObject(candidate.description())
                val removing = info.optBoolean("personal")
                val updating = info.optJSONObject("existing") != null
                sourceCall(context, prefs.proxy) { s, r -> s.confirmPlugin(candidate, AndroidRecoveryBrowser, r) }
                offer = null
                prefs.displayOrder.clear()
                onChanged()
                notice = when {
                    removing -> "站点已卸载"
                    updating -> "站点已更新"
                    else -> "站点已安装"
                }
            }
        }
    }
}
