{ config, pkgs, lib, ... }:
let
  crecSync = pkgs.writeScript "crec-sync" ''
    #!${pkgs.python3}/bin/python3
    import concurrent.futures
    import datetime
    import html
    import json
    import os
    import pathlib
    import re
    import sys
    import urllib.request
    import xml.etree.ElementTree as ET
    import zipfile

    DATA_DIR = pathlib.Path(os.environ.get("CREC_DATA_DIR", "/var/lib/crec-epub"))
    EPUB_DIR = DATA_DIR / "epubs"
    CATALOG_PATH = DATA_DIR / "catalog.json"
    RSS_URL = "https://www.govinfo.gov/rss/crec.xml"
    UA = "arcade-crec-epub/1.0 (+https://home.arpa)"
    MAX_ISSUES = int(os.environ.get("CREC_MAX_ISSUES", "7"))

    SECTION_ORDER = [
        ("D", "Daily Digest"),
        ("S", "Senate"),
        ("H", "House of Representatives"),
        ("E", "Extensions of Remarks"),
        ("O", "Other"),
    ]
    SECTION_NAMES = dict(SECTION_ORDER)

    def fetch(url: str, timeout: int = 30) -> bytes:
        req = urllib.request.Request(url, headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.read()

    def clean_crec_html(raw: bytes) -> str:
        text = raw.decode("utf-8", errors="replace")
        m = re.search(r"<pre[^>]*>(.*?)</pre>", text, flags=re.I | re.S)
        body = m.group(1) if m else re.sub(r"(?is)^.*?<body[^>]*>|</body>.*$", "", text)
        body = re.sub(r"(?is)<[^>]+>", "", body)
        body = html.unescape(body)
        # Drop the boilerplate [Page ...] header line if present at top
        lines = [ln.rstrip() for ln in body.splitlines()]
        out_paras = []
        buf = []
        for ln in lines:
            s = ln.strip()
            if not s:
                if buf:
                    out_paras.append(" ".join(buf))
                    buf = []
                continue
            if re.match(r"^\[?Page [SHED]\d+", s) or s.startswith("From the Congressional Record Online"):
                continue
            if re.match(r"^[=\-_]{5,}$", s):
                if buf:
                    out_paras.append(" ".join(buf))
                    buf = []
                continue
            # Keep indented / speaker / heading lines as paragraph breaks
            if ln.startswith("  ") and buf:
                out_paras.append(" ".join(buf))
                buf = [s]
            else:
                buf.append(s)
        if buf:
            out_paras.append(" ".join(buf))
        if not out_paras:
            return "<p>(No text extracted.)</p>"
        return "\n".join(f"<p>{html.escape(p)}</p>" for p in out_paras)

    def parse_mods(mods_bytes: bytes):
        root = ET.fromstring(mods_bytes)
        ns = {"m": "http://www.loc.gov/mods/v3"}
        part_num = ""
        ti = root.find("m:titleInfo/m:partNumber", ns)
        if ti is not None and ti.text:
            part_num = ti.text.strip()
        granules = []
        for item in root.findall("m:relatedItem[@type='constituent']", ns):
            gid = item.attrib.get("ID", "").removeprefix("id-")
            t_el = item.find("m:titleInfo/m:title", ns)
            title = (t_el.text or gid).strip() if t_el is not None else gid
            url = None
            for u in item.findall("m:location/m:url", ns):
                if u.attrib.get("displayLabel") == "HTML rendition" and u.text:
                    url = u.text.strip()
                    break
            if not url:
                continue
            m = re.search(r"-Pg([DSHE])\d+", gid)
            sec = m.group(1) if m else "O"
            granules.append({"id": gid, "title": title, "section": sec, "url": url})
        return part_num, granules

    def build_epub(pkg_id: str, issue_title: str, pub_date: str, part_num: str, chapters: list, out_path: pathlib.Path):
        tmp_path = out_path.with_suffix(".epub.tmp")
        uid = f"urn:govinfo:{pkg_id}"
        modified = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        css = (
            "body{font-family:Georgia,serif;line-height:1.5;margin:1em;}"
            "h1,h2{font-family:sans-serif;line-height:1.25;}"
            "p{margin:0.6em 0;text-align:justify;}"
            ".meta{color:#555;font-size:0.9em;margin-bottom:1.2em;}"
        )

        # Group chapters by section order
        grouped = []
        for code, sec_name in SECTION_ORDER:
            sec_chaps = [c for c in chapters if c["section"] == code]
            if sec_chaps:
                grouped.append((sec_name, sec_chaps))

        manifest_items = [
            '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
            '<item id="css" href="style.css" media-type="text/css"/>',
        ]
        spine_items = []
        nav_lis = []
        chap_files = []

        idx = 0
        for sec_name, sec_chaps in grouped:
            sub_lis = []
            for ch in sec_chaps:
                idx += 1
                fname = f"ch{idx:04d}.xhtml"
                cid = f"ch{idx:04d}"
                manifest_items.append(f'<item id="{cid}" href="{fname}" media-type="application/xhtml+xml"/>')
                spine_items.append(f'<itemref idref="{cid}"/>')
                sub_lis.append(f'<li><a href="{fname}">{html.escape(ch["title"])}</a></li>')
                xhtml = (
                    '<?xml version="1.0" encoding="utf-8"?>\n'
                    '<!DOCTYPE html>\n'
                    '<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en">\n'
                    f'<head><title>{html.escape(ch["title"])}</title><link rel="stylesheet" href="style.css"/></head>\n'
                    f'<body><div class="meta">{html.escape(sec_name)} &middot; {html.escape(ch["id"])}</div>'
                    f'<h2>{html.escape(ch["title"])}</h2>\n{ch["body"]}\n</body></html>\n'
                )
                chap_files.append((fname, xhtml))
            nav_lis.append(f'<li><span>{html.escape(sec_name)}</span><ol>{"".join(sub_lis)}</ol></li>')

        nav_xhtml = (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<!DOCTYPE html>\n'
            '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="en">\n'
            f'<head><title>{html.escape(issue_title)}</title><link rel="stylesheet" href="style.css"/></head>\n'
            f'<body><h1>{html.escape(issue_title)}</h1>'
            f'<p class="meta">{html.escape(part_num)} &middot; {len(chap_files)} entries</p>'
            f'<nav epub:type="toc" id="toc"><h2>Contents</h2><ol>{"".join(nav_lis)}</ol></nav>'
            '</body></html>\n'
        )

        opf = (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">\n'
            '  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
            f'    <dc:identifier id="uid">{html.escape(uid)}</dc:identifier>\n'
            f'    <dc:title>{html.escape(issue_title)}</dc:title>\n'
            '    <dc:creator>United States Congress</dc:creator>\n'
            '    <dc:publisher>U.S. Government Publishing Office (GovInfo)</dc:publisher>\n'
            '    <dc:language>en</dc:language>\n'
            f'    <dc:date>{html.escape(pub_date)}</dc:date>\n'
            f'    <meta property="dcterms:modified">{modified}</meta>\n'
            '  </metadata>\n'
            f'  <manifest>{"".join(manifest_items)}</manifest>\n'
            f'  <spine>{"".join(spine_items)}</spine>\n'
            '</package>\n'
        )

        container = (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">\n'
            '  <rootfiles>\n'
            '    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>\n'
            '  </rootfiles>\n'
            '</container>\n'
        )

        with zipfile.ZipFile(tmp_path, "w") as zf:
            zf.writestr("mimetype", "application/epub+zip", compress_type=zipfile.ZIP_STORED)
            zf.writestr("META-INF/container.xml", container, compress_type=zipfile.ZIP_DEFLATED)
            zf.writestr("OEBPS/style.css", css, compress_type=zipfile.ZIP_DEFLATED)
            zf.writestr("OEBPS/content.opf", opf, compress_type=zipfile.ZIP_DEFLATED)
            zf.writestr("OEBPS/nav.xhtml", nav_xhtml, compress_type=zipfile.ZIP_DEFLATED)
            for fname, xhtml in chap_files:
                zf.writestr(f"OEBPS/{fname}", xhtml, compress_type=zipfile.ZIP_DEFLATED)
        os.replace(tmp_path, out_path)

    def main():
        EPUB_DIR.mkdir(parents=True, exist_ok=True)
        catalog = {}
        if CATALOG_PATH.exists():
            try:
                catalog = json.loads(CATALOG_PATH.read_text())
            except Exception:
                catalog = {}

        rss_root = ET.fromstring(fetch(RSS_URL))
        items = []
        for it in rss_root.findall("./channel/item"):
            guid = (it.findtext("guid") or "").strip()
            title = (it.findtext("title") or guid).strip()
            if guid.startswith("CREC-"):
                items.append((guid, title))

        # Take the most recent MAX_ISSUES by package ID (ISO date)
        items.sort(key=lambda x: x[0], reverse=True)
        targets = items[:MAX_ISSUES]

        for pkg_id, issue_title in targets:
            out_path = EPUB_DIR / f"{pkg_id}.epub"
            if out_path.exists() and pkg_id in catalog:
                continue
            print(f"[crec-sync] building {pkg_id}: {issue_title}", flush=True)
            mods_url = f"https://www.govinfo.gov/metadata/pkg/{pkg_id}/mods.xml"
            part_num, granules = parse_mods(fetch(mods_url))
            if not granules:
                print(f"[crec-sync] no HTML granules for {pkg_id}, skipping", flush=True)
                continue

            def fetch_one(g):
                try:
                    body = clean_crec_html(fetch(g["url"], timeout=25))
                    return {**g, "body": body}
                except Exception as e:
                    return {**g, "body": f"<p>(Failed to fetch granule: {html.escape(str(e))})</p>"}

            with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:
                chapters = list(ex.map(fetch_one, granules))

            pub_date = pkg_id.removeprefix("CREC-")
            build_epub(pkg_id, issue_title, pub_date, part_num, chapters, out_path)
            catalog[pkg_id] = {
                "id": pkg_id,
                "title": issue_title,
                "part": part_num,
                "date": pub_date,
                "entries": len(chapters),
                "size": out_path.stat().st_size,
                "updated": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            }
            CATALOG_PATH.write_text(json.dumps(catalog, indent=2, sort_keys=True))
            print(f"[crec-sync] wrote {out_path.name} ({out_path.stat().st_size // 1024} KB, {len(chapters)} entries)", flush=True)

    if __name__ == "__main__":
        main()
  '';

  crecOpds = pkgs.writeScript "crec-opds" ''
    #!${pkgs.python3}/bin/python3
    import datetime
    import html
    import http.server
    import json
    import os
    import pathlib
    import socketserver
    import urllib.parse

    DATA_DIR = pathlib.Path(os.environ.get("CREC_DATA_DIR", "/var/lib/crec-epub"))
    EPUB_DIR = DATA_DIR / "epubs"
    CATALOG_PATH = DATA_DIR / "catalog.json"
    PORT = int(os.environ.get("CREC_PORT", "8088"))

    def load_catalog():
        if not CATALOG_PATH.exists():
            return []
        try:
            data = json.loads(CATALOG_PATH.read_text())
            items = list(data.values())
            items.sort(key=lambda x: x.get("date", ""), reverse=True)
            return items
        except Exception:
            return []

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            path = urllib.parse.urlparse(self.path).path
            if path in ("/opds", "/opds/"):
                items = load_catalog()
                updated = items[0]["updated"] if items else datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
                entries = []
                for it in items:
                    pid = it["id"]
                    sz = it.get("size", 0)
                    summary = f'{it.get("part", "")} — {it.get("entries", 0)} entries ({sz // 1024} KB)'
                    entries.append(
                        "<entry>"
                        f"<title>{html.escape(it['title'])}</title>"
                        f"<id>urn:govinfo:{html.escape(pid)}</id>"
                        f"<updated>{html.escape(it.get('updated', updated))}</updated>"
                        "<author><name>United States Congress</name></author>"
                        f"<summary>{html.escape(summary)}</summary>"
                        f'<link rel="http://opds-spec.org/acquisition" href="/epub/{urllib.parse.quote(pid)}.epub" type="application/epub+zip" length="{sz}"/>'
                        "</entry>"
                    )
                xml = (
                    '<?xml version="1.0" encoding="UTF-8"?>\n'
                    '<feed xmlns="http://www.w3.org/2005/Atom">\n'
                    '  <id>urn:arcade:crec-opds</id>\n'
                    '  <title>Congressional Record (EPUB3)</title>\n'
                    f'  <updated>{updated}</updated>\n'
                    '  <author><name>GovInfo / arcade.home.arpa</name></author>\n'
                    '  <link rel="self" href="/opds" type="application/atom+xml;profile=opds-catalog;kind=acquisition"/>\n'
                    '  <link rel="start" href="/opds" type="application/atom+xml;profile=opds-catalog;kind=acquisition"/>\n'
                    + "\n".join(entries)
                    + "\n</feed>\n"
                ).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/atom+xml; charset=utf-8")
                self.send_header("Content-Length", str(len(xml)))
                self.end_headers()
                self.wfile.write(xml)
                return

            if path.startswith("/epub/") and path.endswith(".epub"):
                fname = pathlib.Path(path).name
                fpath = EPUB_DIR / fname
                if fpath.is_file():
                    data = fpath.read_bytes()
                    self.send_response(200)
                    self.send_header("Content-Type", "application/epub+zip")
                    self.send_header("Content-Disposition", f'attachment; filename="{fname}"')
                    self.send_header("Content-Length", str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
                    return
                self.send_error(404, "EPUB not found")
                return

            items = load_catalog()
            rows = []
            for it in items:
                pid = it["id"]
                rows.append(
                    f'<tr><td>{html.escape(it["date"])}</td>'
                    f'<td>{html.escape(it["title"])}</td>'
                    f'<td>{it.get("entries", 0)}</td>'
                    f'<td>{it.get("size", 0) // 1024} KB</td>'
                    f'<td><a href="/epub/{urllib.parse.quote(pid)}.epub">Download EPUB3</a></td></tr>'
                )
            tbody = "".join(rows) or "<tr><td colspan=5>Syncing first issues...</td></tr>"
            page = (
                "<!doctype html><html><head><meta charset='utf-8'><title>Congressional Record EPUB3</title>"
                "<style>body{font-family:system-ui,sans-serif;background:#111;color:#eee;max-width:920px;margin:2rem auto;padding:0 1rem;}"
                "a{color:#7cc4ff;}table{width:100%;border-collapse:collapse;margin-top:1rem;}"
                "th,td{padding:0.55rem 0.7rem;border-bottom:1px solid #333;text-align:left;}</style></head><body>"
                "<h1>Congressional Record (EPUB3 Archive)</h1>"
                "<p>OPDS Catalog URL for e-readers (KOReader / Moon+ / Kobo): <a href='/opds'><code>/opds</code></a></p>"
                "<table><thead><tr><th>Date</th><th>Issue</th><th>Entries</th><th>Size</th><th>File</th></tr></thead>"
                f"<tbody>{tbody}</tbody></table>"
                "</body></html>"
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(page)))
            self.end_headers()
            self.wfile.write(page)

        def log_message(self, *args):
            pass

    class ThreadingTCPServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
        allow_reuse_address = True

    with ThreadingTCPServer(("0.0.0.0", PORT), Handler) as srv:
        srv.serve_forever()
  '';
in
{
  networking.firewall.allowedTCPPorts = [ 8088 ];

  systemd.tmpfiles.rules = [
    "d /var/lib/crec-epub 0755 root root -"
    "d /var/lib/crec-epub/epubs 0755 root root -"
  ];

  systemd.services.crec-opds = {
    description = "Congressional Record EPUB3 OPDS & Web Server";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${crecOpds}";
      Restart = "always";
      RestartSec = 3;
    };
  };

  systemd.services.crec-sync = {
    description = "Fetch latest Congressional Record issues from GovInfo and build EPUB3";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${crecSync}";
      Environment = "CREC_MAX_ISSUES=7";
    };
  };

  systemd.timers.crec-sync = {
    description = "Daily Congressional Record EPUB3 sync";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = [ "08:00" "14:00" ];
      Persistent = true;
      RandomizedDelaySec = "15m";
    };
  };
}
