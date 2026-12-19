#!/usr/bin/env python3
"""详情页按作品 mediaKind 判型的静态验收：混合类型站点（如夜社）不再把图片/小说当视频。"""
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[1]
pkg = root / "clients/android/app/src/main/kotlin/com/hentaipark/hentai_park"
detail = (pkg / "OnlineDetail.kt").read_text(encoding="utf-8")
overview = (pkg / "DetailOverview.kt").read_text(encoding="utf-8")

checks = []
def check(name, ok):
    checks.append((name, bool(ok)))

check("详情页读取作品 mediaKind", 'val workKind=item.optString("mediaKind")' in detail)
check("预览与站点类型兜底", 'preview?.optString("mediaKind")?.takeIf(String::isNotBlank) ?: siteType' in detail)
check("视频分支按作品类型", 'val isVideo=!live && !metadata && siteType!="voice" && (workKind=="video" || workKind=="voice")' in detail)
check("漫画分支按作品类型", 'val isComic=!metadata && workKind=="comic" && capabilities?.optBoolean("chapter")==true' in detail)
check("小说分支按作品类型", 'val isNovel=!metadata && workKind=="novel" && capabilities?.optBoolean("textChapter")==true' in detail)
check("详情页不再用清单 type 直接判三种类型",
      'isVideo=!live && !metadata && site.optString("type")=="video"' not in detail and
      'isComic=!metadata && site.optString("type")=="comic"' not in detail and
      'isNovel=!metadata && site.optString("type")=="novel"' not in detail)
check("阅读上下文携带作品类型", 'LibraryWork(false,false,null,null,null,workKind,' in detail)
check("下载书籍携带作品类型", 'DownloadBook(source,id,title,workKind,' in detail)
check("图文作品按作品类型判断", 'if (workKind == "article") articleLinks(item, site)' in detail)
check("概览组件按作品类型兜底", 'val kind=item.optString("mediaKind").ifBlank { preview?.optString("mediaKind")?.takeIf(String::isNotBlank) ?: site.optString("type") }' in overview)
check("版本号递增到 95 及以上", int(re.search(r"(?m)^version: 0\.17\.0\+(\d+)", (root / "pubspec.yaml").read_text(encoding="utf-8")).group(1)) >= 95)

failed = [name for name, ok in checks if not ok]
for name, ok in checks:
    print(("PASS " if ok else "FAIL ") + name)
print(f"{len(checks) - len(failed)}/{len(checks)} 项通过")
sys.exit(1 if failed else 0)
