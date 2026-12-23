class HentaiClubSource extends ComicSource {
    name = "绅士会所"
    key = "hentaiclub"
    version = "1.0.0"
    minAppVersion = "3.1.0"
    url = ""

    static defaultBaseUrl = "https://www.hentaiclub.net"
    static defaultUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    get baseUrl() {
        let raw = this.loadSetting("baseUrl");
        let s = (raw == null ? "" : String(raw)).trim();
        if (!s) return HentaiClubSource.defaultBaseUrl;
        if (!/^https?:\/\//i.test(s)) s = "https://" + s;
        return s.replace(/\/+$/, "");
    }

    _headers(referer) {
        return {
            "User-Agent": HentaiClubSource.defaultUA,
            "Accept": "text/html,application/xhtml+xml,*/*;q=0.8",
            "Referer": referer || `${this.baseUrl}/`,
        };
    }

    async _getText(url, referer) {
        let res = await Network.get(url, this._headers(referer));
        if (res.status !== 200) {
            throw `HTTP ${res.status}: ${url}`;
        }
        return res.body || "";
    }

    _decodeEntities(str) {
        if (!str) return "";
        const cp = (n, fallback) => (!isNaN(n) && n >= 0 && n <= 0x10FFFF) ? String.fromCodePoint(n) : fallback;
        return String(str)
            .replace(/&#(\d+);/g, (_, dec) => cp(parseInt(dec, 10), _))
            .replace(/&#x([0-9a-fA-F]+);/g, (_, hex) => cp(parseInt(hex, 16), _))
            .replace(/&lt;/g, "<")
            .replace(/&gt;/g, ">")
            .replace(/&quot;/g, "\"")
            .replace(/&#039;/g, "'")
            .replace(/&apos;/g, "'")
            .replace(/&nbsp;/g, " ")
            .replace(/&amp;/g, "&");
    }

    _stripTags(html) {
        if (!html) return "";
        return this._decodeEntities(String(html).replace(/<[^>]+>/g, " "))
            .replace(/\s+/g, " ")
            .trim();
    }

    _absUrl(url) {
        if (!url) return "";
        let u = this._decodeEntities(String(url)).trim();
        if (u.startsWith("http://") || u.startsWith("https://")) return u;
        if (u.startsWith("//")) return "https:" + u;
        if (u.startsWith("/")) return this.baseUrl + u;
        return `${this.baseUrl}/${u}`;
    }

    _encodeId(href) {
        let m = String(href || "").match(/\/(r15|r18)\/(\d+)\.html/i);
        if (m) return `${m[1].toLowerCase()}_${m[2]}`;
        return encodeURIComponent(String(href || ""));
    }

    _decodeId(id) {
        let s = String(id || "").trim();
        let m = s.match(/^(r15|r18)_(\d+)$/i);
        if (m) return `${this.baseUrl}/${m[1].toLowerCase()}/${m[2]}.html`;
        if (s.startsWith("/")) return `${this.baseUrl}${s}`;
        if (/^https?:\/\//i.test(s)) return s;
        let decoded = s;
        try { decoded = decodeURIComponent(s); } catch (_) {}
        return `${this.baseUrl}/${decoded.replace(/^\/+/, "")}`;
    }

    _parseCards(html) {
        if (!html) return [];
        let parts = html.split(/<div\s+class=["']item\s+col-/i);
        let comics = [];
        let seen = {};
        for (let i = 1; i < parts.length; i++) {
            let block = parts[i];
            if (block.length > 2500) block = block.slice(0, 2500);

            let linkMatch = block.match(/href=["'](?:https?:\/\/[^/"']+)?(\/(?:r15|r18)\/\d+\.html)["']/i);
            if (!linkMatch) continue;
            let id = this._encodeId(linkMatch[1]);
            if (seen[id]) continue;

            let titleMatch = block.match(/class=["']item-link-text["'][^>]*>([\s\S]*?)<\/span>/i);
            let altMatch = block.match(/alt=["']([^"']+)["']/i);
            let title = titleMatch ? this._stripTags(titleMatch[1]) : (altMatch ? this._decodeEntities(altMatch[1]).trim() : "");
            if (!title) continue;

            let imgMatch = block.match(/data-original=["']([^"']+)["']/i)
                || block.match(/data-src=["']([^"']+)["']/i)
                || block.match(/<img[^>]+src=["']([^"']+)["']/i);
            let cover = imgMatch ? this._absUrl(imgMatch[1]) : "";
            if (cover.includes("thumbnail.gif")) cover = "";

            let sortMatch = block.match(/class=["']item-sort["'][^>]*>([\s\S]*?)<\/span>/i);
            let sort = sortMatch ? this._stripTags(sortMatch[1]) : "";

            let numMatch = block.match(/class=["']item-num["'][^>]*>\s*(\[\d+P\])/i);
            let num = numMatch ? numMatch[1] : "";

            seen[id] = true;
            comics.push({
                id: id,
                title: title,
                subTitle: [sort, num].filter(Boolean).join(" "),
                cover: cover,
                tags: sort ? [sort] : [],
                description: num,
            });
        }
        return comics;
    }

    _parseMaxPage(html, currentPage) {
        let fallback = currentPage || 1;
        if (!html) return fallback;
        let navMatch = html.match(/class=["']page-navigator["'][^>]*>([\s\S]*?)<\/ol>/i);
        if (!navMatch) return fallback;
        let navHtml = navMatch[1];
        let re = />([\d,]+)<\/(?:a|span)>/g;
        let maxN = fallback;
        let m;
        while ((m = re.exec(navHtml)) !== null) {
            let n = parseInt(m[1].replace(/,/g, ""), 10);
            if (!isNaN(n) && n > maxN) maxN = n;
        }
        if (/rel=["']next["']/i.test(navHtml) && maxN <= fallback) {
            maxN = fallback + 1;
        }
        return maxN;
    }

    _categoryUrl(param, page) {
        let p = page && page > 1 ? page : 1;
        if (!param || param === "all") {
            return p > 1 ? `${this.baseUrl}/page/${p}/` : `${this.baseUrl}/`;
        }
        if (param === "r15" || param === "r18") {
            return p > 1 ? `${this.baseUrl}/sort/${param}-${p}.html` : `${this.baseUrl}/sort/${param}.html`;
        }
        if (param.startsWith("tag:")) {
            let tag = encodeURIComponent(param.slice(4));
            return p > 1 ? `${this.baseUrl}/tag/${tag}/${p}/` : `${this.baseUrl}/tag/${tag}/`;
        }
        return p > 1 ? `${this.baseUrl}/page/${p}/` : `${this.baseUrl}/`;
    }

    explore = [
        {
            title: "绅士会所 推荐",
            type: "singlePageWithMultiPart",
            load: async () => {
                let defs = [
                    { name: "R-15 最新", url: `${this.baseUrl}/sort/r15.html` },
                    { name: "R-18 最新", url: `${this.baseUrl}/sort/r18.html` },
                    { name: "蠢沫沫", url: `${this.baseUrl}/tag/${encodeURIComponent("蠢沫沫")}/` },
                    { name: "桜桃喵", url: `${this.baseUrl}/tag/${encodeURIComponent("桜桃喵")}/` },
                ];
                let settled = await Promise.all(defs.map((d) =>
                    this._getText(d.url).then((html) => ({ name: d.name, comics: this._parseCards(html).slice(0, 12) })).catch(() => ({ name: d.name, comics: [] }))
                ));
                let result = {};
                for (let i = 0; i < settled.length; i++) {
                    if (settled[i].comics.length > 0) {
                        result[settled[i].name] = settled[i].comics;
                    }
                }
                return result;
            },
        },
        {
            title: "绅士会所 最新",
            type: "multiPageComicList",
            load: async (page) => {
                let p = page || 1;
                let url = this._categoryUrl("all", p);
                let html = await this._getText(url);
                return {
                    comics: this._parseCards(html),
                    maxPage: this._parseMaxPage(html, p),
                };
            },
        },
    ]

    category = {
        title: "绅士会所",
        parts: [
            {
                name: "分区",
                type: "fixed",
                categories: ["全部最新", "R-15", "R-18"],
                itemType: "category",
                categoryParams: ["all", "r15", "r18"],
            },
            {
                name: "热门标签",
                type: "fixed",
                categories: [
                    "蠢沫沫",
                    "桜桃喵",
                    "神楽坂真冬",
                    "木绵绵OwO",
                    "南桃",
                    "鳗鱼霏儿",
                    "疯猫ss",
                    "风之领域",
                    "秋山AkI",
                    "猫性少女",
                    "少女映畫",
                    "污神映画",
                    "童贞杀手毛衣",
                    "露背毛衣",
                    "碧蓝航线",
                    "原神",
                ],
                itemType: "category",
                categoryParams: [
                    "tag:蠢沫沫",
                    "tag:桜桃喵",
                    "tag:神楽坂真冬",
                    "tag:木绵绵OwO",
                    "tag:南桃",
                    "tag:鳗鱼霏儿",
                    "tag:疯猫ss",
                    "tag:风之领域",
                    "tag:秋山AkI",
                    "tag:猫性少女",
                    "tag:少女映畫",
                    "tag:污神映画",
                    "tag:童贞杀手毛衣",
                    "tag:露背毛衣",
                    "tag:碧蓝航线",
                    "tag:原神",
                ],
            },
        ],
        enableRankingPage: false,
    }

    categoryComics = {
        load: async (category, param, options, page) => {
            let p = page || 1;
            let url = this._categoryUrl(param || "all", p);
            let html = await this._getText(url);
            return {
                comics: this._parseCards(html),
                maxPage: this._parseMaxPage(html, p),
            };
        },
        optionList: [],
    }

    search = {
        load: async (keyword, options, page) => {
            let p = page || 1;
            let kw = encodeURIComponent(String(keyword || "").trim());
            let url = p > 1 ? `${this.baseUrl}/search/?q=${kw}&page=${p}` : `${this.baseUrl}/search/?q=${kw}`;
            let html = await this._getText(url);
            return {
                comics: this._parseCards(html),
                maxPage: this._parseMaxPage(html, p),
            };
        },
        optionList: [],
    }

    _extractGalleryImages(html) {
        let area = html;
        let mainMatch = html.match(/<main\b[\s\S]*?<\/main>/i);
        if (mainMatch) area = mainMatch[0];
        let imgs = [];
        let seen = {};
        let re = /(?:data-original|data-src|src)=["']((?:https?:\/\/|\/\/)[^"']+\.(?:jpg|jpeg|png|webp|gif)(?:\?[^"']*)?)["']/gi;
        let m;
        while ((m = re.exec(area)) !== null) {
            let u = this._absUrl(m[1]);
            let low = u.toLowerCase();
            if (low.includes("/static/") || low.includes("thumbnail.gif") || low.includes("favicon") || low.includes("logo") || low.includes("banner")) continue;
            if (!seen[u]) {
                seen[u] = true;
                imgs.push(u);
            }
        }
        return imgs;
    }

    comic = {
        loadInfo: async (id) => {
            let url = this._decodeId(id);
            let html = await this._getText(url);

            let hMatch = html.match(/<h1[^>]*>([\s\S]*?)<\/h1>/i)
                || html.match(/<h2[^>]*>([\s\S]*?)<\/h2>/i)
                || html.match(/<title[^>]*>([\s\S]*?)<\/title>/i);
            let title = hMatch ? this._stripTags(hMatch[1]).replace(/\s*[-–|]\s*绅士会所.*$/i, "").trim() : id;

            let images = this._extractGalleryImages(html);
            let cover = images.length > 0 ? images[0] : "";

            let tagArea = html;
            let mainMatch = html.match(/<main\b[\s\S]*?<\/main>/i);
            if (mainMatch) tagArea = mainMatch[0];
            let tags = [];
            let tagSeen = {};
            let tagRe = /href=["'](?:https?:\/\/[^/"']+)?\/tag\/[^"']+["'][^>]*>([\s\S]*?)<\/a>/gi;
            let tm;
            while ((tm = tagRe.exec(tagArea)) !== null) {
                let name = this._stripTags(tm[1]);
                if (name && !tagSeen[name] && tags.length < 30) {
                    tagSeen[name] = true;
                    tags.push(name);
                }
            }

            let sortMatch = String(id).match(/^(r15|r18)_/i);
            let sort = sortMatch ? sortMatch[1].toUpperCase() : "";

            let tagMap = {};
            if (sort) tagMap["分区"] = [sort];
            if (tags.length > 0) tagMap["标签"] = tags;
            if (images.length > 0) tagMap["页数"] = [`${images.length}P`];

            let chapters = {};
            chapters[String(id)] = images.length > 0 ? `图集 (${images.length}P)` : "图集浏览";

            return {
                title: title,
                cover: cover,
                tags: tagMap,
                chapters: chapters,
            };
        },
        loadEp: async (id, epId) => {
            let url = this._decodeId(epId || id);
            let html = await this._getText(url);
            return {
                images: this._extractGalleryImages(html),
            };
        },
        onImageLoad: (url, comicId, epId) => {
            return {
                headers: {
                    "User-Agent": HentaiClubSource.defaultUA,
                    "Referer": `${this.baseUrl}/`,
                },
            };
        },
        onThumbnailLoad: (url) => {
            return {
                headers: {
                    "User-Agent": HentaiClubSource.defaultUA,
                    "Referer": `${this.baseUrl}/`,
                },
            };
        },
    }

    settings = {
        baseUrl: {
            title: "访问域名（默认 hentaiclub.net，可改备用域名 31977604.xyz）",
            type: "input",
            default: HentaiClubSource.defaultBaseUrl,
        },
    }
}
