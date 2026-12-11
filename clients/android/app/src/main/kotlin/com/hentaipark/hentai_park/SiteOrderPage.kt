package com.hentaipark.hentai_park

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import org.json.JSONObject

@Composable
internal fun SitePhoneTile(title: String, detail: String? = null, modifier: Modifier = Modifier,
                          minHeight: Dp = if(detail==null) 56.dp else 64.dp,
                          detailMaxLines: Int = Int.MAX_VALUE, titleWeight: FontWeight = FontWeight.Normal, endInset: Dp=16.dp,
                          leading: @Composable () -> Unit, trailing: (@Composable () -> Unit)? = null) {
    val line=(16f+.5f*(LocalDensity.current.fontScale-1f).coerceIn(0f,1f)).sp
    Row(modifier.fillMaxWidth().heightIn(min=minHeight).padding(start=16.dp,end=endInset,top=8.dp,bottom=8.dp),
        verticalAlignment=Alignment.CenterVertically) {
        leading()
        Spacer(Modifier.width(16.dp))
        Column(Modifier.weight(1f)) {
            Text(title,fontSize=14.sp,lineHeight=line,letterSpacing=0.sp,fontWeight=titleWeight)
            if(detail!=null) Text(detail,fontSize=14.sp,lineHeight=line,letterSpacing=0.sp,
                maxLines=detailMaxLines,overflow=TextOverflow.Ellipsis,color=MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if(trailing!=null) { Spacer(Modifier.width(16.dp));trailing() }
    }
}

@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
internal fun SiteOrderPage(prefs: ReaderPreferences, manage: () -> Unit, review: (List<uniffi.park_ffi.PluginChange>) -> Unit,
                           initialTab: Int = 0, leave: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val list = rememberLazyListState()
    var sites by remember { mutableStateOf(emptyList<JSONObject>()) }
    var bundled by remember { mutableStateOf(emptyMap<String, JSONObject>()) }
    val descriptions = remember { mutableStateMapOf<Pair<String,String>,JSONObject>() }
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    var failed by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var probe by remember { mutableStateOf<Job?>(null) }
    var confirmReset by remember { mutableStateOf(false) }
    var categories by rememberSaveable { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    var dragged by remember { mutableStateOf<String?>(null) }
    var category by rememberSaveable { mutableStateOf<String?>(null) }
    var checking by remember { mutableStateOf(false) }
    var updateNotice by remember { mutableStateOf<String?>(null) }
    var tab by rememberSaveable { mutableIntStateOf(initialTab.coerceIn(0, 2)) }
    val domains = remember(prefs.domainOrder) { uniffi.park_ffi.discoveryDomains(prefs.domainOrder, "all", "all") }
    fun identity(site: JSONObject) = site.getString("key") to
        site.optString("sha256").ifEmpty { site.optString("installGeneration", site.optString("version")) }
    fun info(site: JSONObject) = descriptions[identity(site)] ?: bundled[site.getString("key")]
    LaunchedEffect(sites, category) {
        if (category == null) return@LaunchedEffect
        // 筛选前也要读取屏外第三方站点的分类。
        for (site in sites) {
            val key = identity(site)
            if (key in descriptions) continue
            try {
                descriptions[key] = JSONObject(sourceCall(context, prefs.proxy) { service, request ->
                    service.pluginDescription(key.first, request)
                })
            } catch (e: CancellationException) { throw e }
            catch (_: Exception) { /* 无法加载的站点保留在全部列表中。 */ }
        }
    }
    val builtinSites = sites.filter { !isThirdPartySite(it.optString("origin", "builtin")) }
    val thirdPartySites = sites.filter { isThirdPartySite(it.optString("origin", "builtin")) }
    val listSites = when (tab) {
        0 -> if (category == null) sites else sites.filter { (info(it)?.optString("category") ?: "other") == category }
        1 -> builtinSites
        else -> thirdPartySites
    }
    val order = prefs.displayOrder
    LaunchedEffect(revision) {
        try {
            sites = JSONObject(sourceCall(context,prefs.proxy) { s,r -> s.pluginRegistry(r) })
                .getJSONArray("sources").objects().sortedBy { it.optLong("order") }
            if (bundled.isEmpty()) bundled = withContext(Dispatchers.IO) {
                context.assets.open("sources/index.json").bufferedReader().use { JSONObject(it.readText()) }
                    .getJSONArray("sources").objects().associateBy { it.getString("key") }
            }
        } catch (e: CancellationException) { throw e }
        catch (_: Exception) { failed = true }
    }
    fun write(action: suspend () -> Unit) {
        if (saving || probe != null) return
        saving = true
        scope.launch {
            try { action(); order.clear(); revision++; failed=false }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { failed=true }
            finally { saving=false }
        }
    }
    fun move(id: String, destination: String) {
        val before = sites.indexOfFirst { it.getString("key")==id }
        val after = sites.indexOfFirst { it.getString("key")==destination }
        if (before == after || before < 0 || after < 0) return
        write { sourceCall(context,prefs.proxy) { s,r -> s.movePlugin(id,destination,after > before,r) } }
    }
    val checkUpdates: () -> Unit = {
        if (!checking) {
            checking = true
            updateNotice = null
            scope.launch {
                try {
                    val (changes, notice) = checkOfficialPlugins(context, prefs)
                    updateNotice = notice
                    if (changes.isNotEmpty()) review(changes)
                } catch (e: CancellationException) { throw e }
                catch (_: Exception) { updateNotice = "无法检查官方插件更新，请检查网络后重试" }
                finally { checking = false }
            }
        }
    }
    selected?.let { id ->
        val site = sites.firstOrNull { it.getString("key") == id }
        if (site != null) {
            key(id) {
                SourceOptions(id, prefs, disabled = !site.optBoolean("enabled", true)) {
                    selected = null
                    revision++
                }
            }
            return
        }
    }
    if (categories) {
        DomainOrderPage(prefs) { categories = false }
        return
    }
    BackHandler(onBack=leave)
    val phone = LocalConfiguration.current.smallestScreenWidthDp < 600
    Box(Modifier.fillMaxSize().systemBarsPadding()) {
    Column(Modifier.fillMaxSize().then(if (phone) Modifier else Modifier.padding(horizontal=16.dp)), horizontalAlignment=Alignment.CenterHorizontally) {
        if (phone) {
            Row(Modifier.fillMaxWidth().height(56.dp).padding(start=4.dp), verticalAlignment=Alignment.CenterVertically) {
                IconButton(onClick=leave) { Icon(painterResource(R.drawable.back_action),prefs.tr("返回")) }
                Spacer(Modifier.width(20.dp))
                val density=LocalDensity.current
                val size=with(density) { 14.sp.toDp().coerceAtMost(18.9.dp).toSp() }
                val line=with(density) { 16.sp.toDp().coerceAtMost(21.6.dp).toSp() }
                Text(prefs.tr("站点管理"),fontSize=size,lineHeight=line,letterSpacing=.12.sp)

            }
        } else Row(verticalAlignment=Alignment.CenterVertically) {
            TextButton(onClick=leave) { Text(prefs.tr("返回")) }
            Text(prefs.tr("站点管理"),Modifier.weight(1f),style=MaterialTheme.typography.titleLarge)
            TextButton(enabled=!saving && probe==null && tab==0,onClick=manage){ Text(prefs.tr("添加站点")) }
        }
        PrimaryTabRow(selectedTabIndex=tab, modifier=Modifier.fillMaxWidth()) {
            listOf("全部站点","内置站点","第三方站点").forEachIndexed { index,label ->
                Tab(selected=tab==index,onClick={ tab=index },text={ Text(prefs.tr(label)) })
            }
        }
        if (failed) Failure("站点加载失败，请重试",prefs::tr) { failed=false; revision++ }
        if (tab == 2) {
            ThirdPartySitesPage(prefs, thirdPartySites, onOpenSite = { selected = it }, onChanged = { revision++ },
                modifier = Modifier.weight(1f))
        } else {
        LazyColumn(state=list, modifier=Modifier.weight(1f).widthIn(max=760.dp).fillMaxWidth(),
            horizontalAlignment=Alignment.Start, contentPadding=if(phone) PaddingValues(top=8.dp,bottom=96.dp) else PaddingValues(bottom=64.dp)) {
            if (tab == 0) {
            item { Column(if(phone) Modifier.fillMaxWidth().padding(horizontal=16.dp) else Modifier) {
                if (phone) {
                    Spacer(Modifier.height(12.dp))
                    SitePhoneTile(title=prefs.tr("站点测速排序"),
                        detail=prefs.tr("仅手动探测一次，按列表可用性和加载耗时调整资源站点的显示顺序；不改变默认或手动顺序，不含排行榜与反搜。结果仅本次运行有效。"),
                        leading={Icon(painterResource(R.drawable.settings_network),null)})
                    Spacer(Modifier.height(1.dp))
                } else {
                Text(prefs.tr("站点测速排序"), style=MaterialTheme.typography.titleMedium)
                Text(prefs.tr("仅手动探测一次，按列表可用性和加载耗时调整资源站点的显示顺序；不改变默认或手动顺序，不含排行榜与反搜。结果仅本次运行有效。"), style=MaterialTheme.typography.bodyMedium)
                }
                FlowRow(Modifier.fillMaxWidth().then(if(phone) Modifier.padding(horizontal=16.dp) else Modifier)) {
                    if (probe == null) TextButton(enabled=!saving && sites.isNotEmpty(),
                        modifier=if(phone) Modifier.heightIn(min=48.dp) else Modifier,
                        contentPadding=if(phone) PaddingValues(horizontal=8.dp) else ButtonDefaults.TextButtonContentPadding,
                        onClick={
                        failed=false
                        probe=scope.launch {
                            try { order.measure(context,prefs.proxy) }
                            catch (e: CancellationException) { throw e }
                            catch (_: Exception) { failed=true }
                            finally { probe=null }
                        }
                    }) {
                        if(phone) {
                            Icon(painterResource(R.drawable.settings_network),null,Modifier.size(18.dp))
                            Spacer(Modifier.width(8.dp))
                        }
                        val labelStyle=MaterialTheme.typography.labelMedium
                        Text(prefs.tr("测速并自动排序"),style=if(phone) labelStyle.copy(
                            letterSpacing=with(LocalDensity.current) { labelStyle.letterSpacing.value.dp.toSp() }
                        ) else LocalTextStyle.current)
                    }
                    if (probe != null) TextButton(onClick={probe?.cancel()}) { Text(prefs.tr("取消探测")) }
                    else if (order.results.isNotEmpty()) TextButton(onClick=order::clear) { Text(prefs.tr("恢复原显示顺序")) }
                }
                if (probe != null) Text(prefs.tr("正在探测：{done}/{total}",mapOf("done" to order.done.toString(),"total" to order.total.toString())))
                else if (order.results.isNotEmpty()) {
                    val counts = order.results.values.groupingBy { it.group }.eachCount()
                    Text(prefs.tr("探测完成：可用 {available}，未测速或需处理 {other}，加载失败 {unavailable}",
                        mapOf("available" to (counts[0] ?: 0).toString(),"other" to (counts[1] ?: 0).toString(),"unavailable" to (counts[2] ?: 0).toString())))
                }
            } }
            item { Column(if(phone) Modifier.fillMaxWidth().padding(horizontal=16.dp) else Modifier) {
                if(phone) Spacer(Modifier.height(12.dp))
                Text(prefs.tr("站点设置"),modifier=if(phone) Modifier.padding(start=4.dp,top=24.dp,bottom=8.dp) else Modifier,
                    style=if(phone) MaterialTheme.typography.labelLarge else MaterialTheme.typography.titleMedium)
                if(phone) {
                    val next:@Composable ()->Unit={ Icon(painterResource(R.drawable.settings_next),null) }
                    SitePhoneTile(prefs.tr("分类顺序"),leading={Icon(painterResource(R.drawable.swap_vertical),null)},trailing=next,
                        modifier=Modifier.clickable(enabled=probe==null && !saving) { categories=true })
                    HorizontalDivider(thickness=1.dp)
                    SitePhoneTile(prefs.tr("恢复站点默认顺序"),prefs.tr("按内容质量、站点口碑和接入完整度推荐排列。"),
                        leading={Icon(painterResource(R.drawable.restore_order),null)},trailing=next,
                        modifier=Modifier.clickable(enabled=probe==null && !saving && sites.isNotEmpty()) { confirmReset=true })
                } else {
                ListItem(headlineContent={ Text(prefs.tr("分类顺序")) },
                    modifier=Modifier.clickable(enabled=probe==null && !saving) { categories=true })
                ListItem(headlineContent={ Text(prefs.tr("恢复站点默认顺序")) },
                    supportingContent={ Text(prefs.tr("按内容质量、站点口碑和接入完整度推荐排列。")) },
                    modifier=Modifier.clickable(enabled=probe==null && !saving && sites.isNotEmpty()) { confirmReset=true })
                }
            } }
            item { Column(if(phone) Modifier.fillMaxWidth().padding(horizontal=16.dp) else Modifier) {
                Text(prefs.tr("检查更新"),style=MaterialTheme.typography.titleMedium)
                ListItem(headlineContent={ Text(prefs.tr("启动时检查插件更新")) },
                    supportingContent={ Text(prefs.tr("每次启动检查官方插件，有更新时提示，确认后才安装。")) },
                    trailingContent={ Switch(prefs.autoSourceUpdates,onCheckedChange={ enabled ->
                        scope.launch {
                            try { prefs.updateChecks(false, enabled) }
                            catch (e: CancellationException) { throw e }
                            catch (_: Exception) { updateNotice="保存失败，请重试" }
                        }
                    }) })
                OutlinedButton(enabled=!checking,onClick=checkUpdates) { Text(prefs.tr(if (checking) "正在检查官方站点更新…" else "立即检查更新")) }
                updateNotice?.let { Text(prefs.tr(it)) }
            } }
            item { Column(if(phone) Modifier.fillMaxWidth().padding(horizontal=16.dp) else Modifier) {
                FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                    FilterChip(selected=category==null,onClick={ category=null },label={ Text(prefs.tr("全部")) })
                    for (domain in domains) FilterChip(selected=category==domain,onClick={ category=domain },
                        label={ Text(prefs.tr(domainNames[domain] ?: domain)) })
                }
                Text(prefs.tr("拖动修改保存的站点顺序。测速只临时调整显示，恢复原显示顺序后按此排列。"),style=MaterialTheme.typography.bodySmall)
            } }
            } else {
            item { Column(if(phone) Modifier.fillMaxWidth().padding(horizontal=16.dp) else Modifier) {
                if(phone) Spacer(Modifier.height(12.dp))
                Text(prefs.tr("内置站点"),modifier=if(phone) Modifier.padding(start=4.dp,top=8.dp,bottom=8.dp) else Modifier,
                    style=if(phone) MaterialTheme.typography.labelLarge else MaterialTheme.typography.titleMedium)
                Text(prefs.tr("内置站点随应用更新提供，可停用或恢复内置版本。"),style=MaterialTheme.typography.bodyMedium)
                FlowRow(Modifier.padding(top=8.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                    TextButton(enabled=!saving && probe==null && builtinSites.isNotEmpty(),onClick={ confirmReset=true }) {
                        Text(prefs.tr("恢复站点默认顺序"))
                    }
                    TextButton(enabled=!checking,onClick=checkUpdates) {
                        Text(prefs.tr(if (checking) "正在检查官方站点更新…" else "检查更新"))
                    }
                }
                updateNotice?.let { Text(prefs.tr(it)) }
            } }
            }
            itemsIndexed(listSites,key={_,site->site.getString("key")}) { i,site ->
                val id=site.getString("key")
                val identity = identity(site)
                LaunchedEffect(identity) {
                    if (identity !in descriptions) {
                        try {
                            descriptions[identity] = JSONObject(sourceCall(context, prefs.proxy) { service, request ->
                                service.pluginDescription(id, request)
                            })
                        } catch (e: CancellationException) { throw e }
                        catch (_: Exception) { /* 损坏的站点仍可按登记的标识管理。 */ }
                    }
                }
                val info = info(site)
                val enabled = site.optBoolean("enabled", true)
                val name = info?.optString("name")?.takeIf { it.isNotBlank() } ?: id
                Surface(color=if(dragged==id) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surface) {
                    val categoryLabel=info?.optString("category")?.let { domainNames[it] }?.let(prefs::tr)
                    val subtitle=if(phone) listOfNotNull(
                        site.optString("version").takeIf(String::isNotBlank)?.let { "v$it" },categoryLabel,
                        when(site.optString("origin")) { "builtin" -> prefs.tr("内置"); "official" -> prefs.tr("官方"); else -> null },
                        site.optString("sha256").take(8).takeIf(String::isNotBlank)
                    ).joinToString(" · ") else listOfNotNull(id.takeIf { name != id },
                        site.optString("version").takeIf(String::isNotBlank), categoryLabel).joinToString(" · ")
                    val tools:@Composable ()->Unit = {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Switch(enabled, onCheckedChange={ value ->
                                write { sourceCall(context,prefs.proxy) { service, request -> service.setPluginEnabled(id,value,request) } }
                            }, enabled=!saving && probe == null)
                            if(phone && info!=null) Icon(painterResource(R.drawable.settings_next),null)
                            Box(Modifier.size(48.dp), contentAlignment=Alignment.Center) {
                                OrderHandle(list,id,!saving && probe==null,prefs.tr("排序")+" "+name,compact=phone,
                                    moving={ active -> if (active) dragged=id else if (dragged==id) dragged=null }) {
                                    target -> (target as? String)?.let { move(id,it) }
                                }
                            }
                        }
                    }
                    val openSite=Modifier.clickable(enabled=!saving && probe==null) { selected=id }.semantics {
                        customActions = buildList {
                            if (i>0) add(CustomAccessibilityAction(prefs.tr("上移")) { move(id,listSites[i-1].getString("key")); true })
                            if (i+1<listSites.size) add(CustomAccessibilityAction(prefs.tr("下移")) { move(id,listSites[i+1].getString("key")); true })
                        }
                    }
                    if(phone) SitePhoneTile(name,subtitle,modifier=openSite,minHeight=64.dp,detailMaxLines=2,endInset=12.dp,
                        titleWeight=FontWeight.SemiBold,leading={SiteMark(id,info,prefs,40.dp)},trailing=tools)
                    else ListItem(headlineContent={Text(name)}, supportingContent={Text(subtitle)},trailingContent=tools,
                        modifier=openSite,colors=ListItemDefaults.colors(containerColor=androidx.compose.ui.graphics.Color.Transparent))
                }
            }
        }
        }
    }
    if (phone && tab == 0) {
        val canAdd = !saving && probe == null
        Surface(onClick=manage,enabled=canAdd,
            modifier=Modifier.align(Alignment.BottomEnd).padding(16.dp),
            shape=MaterialTheme.shapes.medium, color=MaterialTheme.colorScheme.primary,
            contentColor=MaterialTheme.colorScheme.onPrimary, shadowElevation=2.dp) {
            Row(Modifier.heightIn(min=56.dp).padding(start=16.dp,end=16.dp),
                verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(11.dp)) {
                Icon(painterResource(R.drawable.add_action),null)
                Text(prefs.tr("添加站点"),style=MaterialTheme.typography.labelLarge)
            }
        }
    }
    }
    if (confirmReset) AlertDialog(onDismissRequest={confirmReset=false},title={Text(prefs.tr("恢复站点默认顺序"))},
        text={Text(prefs.tr("将替换当前手动排列的站点顺序，是否继续？"))}, dismissButton={TextButton(onClick={confirmReset=false}){Text(prefs.tr("取消"))}},
        confirmButton={TextButton(onClick={
            confirmReset=false
            write {
                sourceCall(context,prefs.proxy) { s,r ->
                    val index=context.assets.open("sources/index.json").bufferedReader().use { JSONObject(it.readText()) }
                    s.resetPluginOrder(index.getJSONArray("sources").objects().map { it.getString("key") },r)
                }
            }
        }) { Text(prefs.tr("恢复站点默认顺序")) }})
}

@Composable
private fun DomainOrderPage(prefs: ReaderPreferences, leave: () -> Unit) {
    val defaults = remember { uniffi.park_ffi.discoveryDomains(emptyList(),"all","all") }
    val domains = remember(prefs.domainOrder) { uniffi.park_ffi.discoveryDomains(prefs.domainOrder,"all","all") }
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    var saving by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    var reset by rememberSaveable { mutableStateOf(false) }
    fun save(values: List<String>) {
        if (saving) return
        saving = true
        scope.launch {
            try { prefs.saveDomainOrder(values); failed = false }
            catch (e: CancellationException) { throw e }
            catch (_: Exception) { failed = true }
            finally { saving = false }
        }
    }
    fun move(from: Int, to: Int) {
        if (from in domains.indices && to in domains.indices && from != to)
            save(domains.toMutableList().apply { add(to, removeAt(from)) })
    }
    BackHandler { if (!saving) leave() }
    Column(Modifier.fillMaxSize().systemBarsPadding().padding(horizontal=16.dp)) {
        Row(verticalAlignment=Alignment.CenterVertically) {
            TextButton(enabled=!saving,onClick=leave) { Text(prefs.tr("返回")) }
            Text(prefs.tr("分类顺序"),style=MaterialTheme.typography.titleLarge)
        }
        Text(prefs.tr("拖动调整分类的顺序；发现页、搜索和分类栏都会按这个顺序排列。"))
        TextButton(enabled=!saving,onClick={reset=true}) { Text(prefs.tr("恢复默认顺序")) }
        if (failed) Text(prefs.tr("保存失败，请重试"))
        LazyColumn(state=list) {
            itemsIndexed(domains,key={_,domain -> domain}) { i,domain ->
                val label = prefs.tr(domainNames[domain] ?: domain)
                ListItem(headlineContent={Text(label)},trailingContent={
                    OrderHandle(list,domain,!saving,prefs.tr("排序")+" "+label,moving={}) { target ->
                        move(i,domains.indexOf(target as? String))
                    }
                }, modifier=Modifier.semantics {
                    customActions = buildList {
                        if (!saving && i>0) add(CustomAccessibilityAction(prefs.tr("上移")) { move(i,i-1); true })
                        if (!saving && i+1<domains.size) add(CustomAccessibilityAction(prefs.tr("下移")) { move(i,i+1); true })
                    }
                })
            }
        }
    }
    if (reset) AlertDialog(onDismissRequest={reset=false},title={Text(prefs.tr("恢复默认顺序"))},
        text={Text(prefs.tr("将替换当前手动排列的分类顺序，是否继续？"))},
        dismissButton={TextButton(onClick={reset=false}) { Text(prefs.tr("取消")) }},
        confirmButton={TextButton(onClick={reset=false;save(defaults)}) { Text(prefs.tr("恢复")) }})
}
