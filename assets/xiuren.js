class XiuRenSource extends ComicSource {
    name = "XiuRen"
    key = "xiuren"
    version = "1.0.0"
    minAppVersion = "3.1.0"
    url = ""

    static defaultBaseUrl = "https://xiuren.biz"
    static defaultUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    get baseUrl() {
        let raw = this.loadSetting("baseUrl");
        let s = (raw == null ? "" : String(raw)).trim();
        if (!s) return XiuRenSource.defaultBaseUrl;
        if (!/^https?:\/\//i.test(s)) s = "https://" + s;
        return s.replace(/\/+$/, "");
    }

    _headers() {
        return {
            "User-Agent": XiuRenSource.defaultUA,
            "Accept": "application/json,text/html;q=0.9,*/*;q=0.8",
            "Referer": `${this.baseUrl}/`,
        };
    }

    async _getJson(url) {
        let res = await Network.get(url, this._headers());
        if (res.status !== 200) {
            throw `HTTP ${res.status}: ${url}`;
        }
        let maxPage = null;
        let hdrs = res.headers || {};
        let tp = hdrs["x-wp-totalpages"] || hdrs["X-WP-TotalPages"];
        if (tp) {
            let n = parseInt(String(tp), 10);
            if (!isNaN(n) && n > 0) maxPage = n;
        }
        let data;
        try {
            data = JSON.parse(res.body || "null");
        } catch (e) {
            throw `JSON 解析失败 (${url}): ${e}`;
        }
        return {
            data: data,
            maxPage: maxPage,
        };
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
            .replace(/&ndash;/g, "–")
            .replace(/&mdash;/g, "—")
            .replace(/&ldquo;/g, "“")
            .replace(/&rdquo;/g, "”")
            .replace(/&hellip;/g, "…")
            .replace(/&amp;/g, "&");
    }

    _stripTags(html) {
        if (!html) return "";
        return this._decodeEntities(String(html).replace(/<[^>]+>/g, " "))
            .replace(/\s+/g, " ")
            .trim();
    }

    _extractImages(html) {
        if (!html) return [];
        let imgs = [];
        let seen = {};
        let canonical = (u) => u.replace(/\?.*$/, "").replace(/-\d{2,4}x\d{2,4}(?=\.(?:jpg|jpeg|png|webp|gif)$)/i, "");
        let add = (u) => {
            if (!u) return;
            u = this._decodeEntities(String(u)).trim();
            if (!/^https?:\/\//i.test(u)) return;
            let low = u.toLowerCase();
            if (low.includes("jeg-empty") || low.includes("themes/") || low.includes("favicon") || low.includes("logo")) return;
            if (!/\.(?:jpg|jpeg|png|webp|gif)(?:\?|$)/i.test(low)) return;
            if (/-\d{2,4}x\d{2,4}\.(?:jpg|jpeg|png|webp|gif)(?:\?|$)/i.test(low)) return;
            let key = canonical(low);
            if (!seen[key]) {
                seen[key] = true;
                imgs.push(u);
            }
        };

        let hrefRe = /<a[^>]+href=["'](https?:\/\/[^"']+\/wp-content\/uploads\/[^"']+\.(?:jpg|jpeg|png|webp|gif)(?:\?[^"']*)?)["']/gi;
        let m;
        while ((m = hrefRe.exec(html)) !== null) {
            add(m[1]);
        }
        let srcRe = /(?:data-src|data-lazy-src|src)=["'](https?:\/\/[^"']+\/wp-content\/uploads\/[^"']+\.(?:jpg|jpeg|png|webp|gif)(?:\?[^"']*)?)["']/gi;
        while ((m = srcRe.exec(html)) !== null) {
            add(m[1]);
        }
        if (imgs.length === 0) {
            let anyRe = /(?:data-lazy-src|data-src|src)=["'](https?:\/\/[^"']+\.(?:jpg|jpeg|png|webp|gif)(?:\?[^"']*)?)["']/gi;
            while ((m = anyRe.exec(html)) !== null) {
                add(m[1]);
            }
        }
        return imgs;
    }

    _extractCover(post, imgs) {
        try {
            let fm = post._embedded && post._embedded["wp:featuredmedia"];
            if (Array.isArray(fm) && fm.length > 0 && fm[0] && fm[0].source_url) {
                return String(fm[0].source_url);
            }
        } catch (_) {}
        if (Array.isArray(imgs) && imgs.length > 0) return imgs[0];
        return "";
    }

    _extractTerms(post, taxonomy) {
        let out = [];
        try {
            let groups = post._embedded && post._embedded["wp:term"];
            if (!Array.isArray(groups)) return out;
            for (let i = 0; i < groups.length; i++) {
                let g = groups[i];
                if (!Array.isArray(g)) continue;
                for (let j = 0; j < g.length; j++) {
                    let t = g[j];
                    if (t && t.taxonomy === taxonomy && t.name) {
                        out.push(this._decodeEntities(t.name));
                    }
                }
            }
        } catch (_) {}
        return out;
    }

    _parsePostCard(post) {
        let title = this._stripTags((post.title && post.title.rendered) || "");
        let cats = this._extractTerms(post, "category");
        let date = post.date ? String(post.date).slice(0, 10) : "";
        let imgs = this._extractImages((post.content && post.content.rendered) || "");
        return {
            id: String(post.id),
            title: title || `#${post.id}`,
            subTitle: cats.slice(0, 2).join(" / "),
            cover: this._extractCover(post, imgs),
            tags: cats.slice(0, 5),
            description: imgs.length > 0 ? `${date} · ${imgs.length}P` : date,
        };
    }

    async _loadPosts(queryParams, page) {
        let p = page && page > 0 ? page : 1;
        let url = `${this.baseUrl}/wp-json/wp/v2/posts?${queryParams}&page=${p}&_embed=1&_fields=id,date,title,link,content,_links,_embedded`;
        let res = await this._getJson(url);
        let list = Array.isArray(res.data) ? res.data : [];
        return {
            comics: list.map((item) => this._parsePostCard(item)),
            maxPage: res.maxPage != null ? res.maxPage : (list.length >= 20 ? p + 1 : p),
        };
    }

    explore = [
        {
            title: "XiuRen 推荐",
            type: "singlePageWithMultiPart",
            load: async () => {
                let sections = [
                    { name: "编辑推荐", query: "categories=17&per_page=10" },
                    { name: "XiuRen 精选", query: "categories=57&per_page=10" },
                    { name: "XiuRen Extra", query: "categories=1550&per_page=10" },
                    { name: "Hot Girl", query: "categories=23&per_page=10" },
                    { name: "Cosplay", query: "categories=1562&per_page=10" },
                ];
                let settled = await Promise.all(sections.map((s) =>
                    this._loadPosts(s.query, 1).then((r) => ({ name: s.name, comics: r.comics })).catch(() => ({ name: s.name, comics: [] }))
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
            title: "XiuRen 最新",
            type: "multiPageComicList",
            load: async (page) => {
                return await this._loadPosts("per_page=20", page || 1);
            },
        },
    ]

    category = {
        title: "XiuRen",
        parts: [
            {
                name: "机构 / 分类",
                type: "fixed",
                categories: [
                    "全部最新",
                    "Featured 推荐",
                    "XiuRen 秀人",
                    "XiuRen Extra",
                    "Hot Girl",
                    "Ugirls 尤果",
                    "YouMi 尤蜜",
                    "XiaoYu 语画界",
                    "XINGYAN 星颜",
                    "HuaYang 花漾",
                    "AI Generated",
                    "Cosplay",
                    "IMISS 爱蜜",
                    "FeiLin 嗲囡囡",
                    "DJAWA",
                    "MFStar 模范",
                    "MyGirl 美媛馆",
                    "MiiTao 蜜桃",
                    "MiStar 魅妍",
                ],
                itemType: "category",
                categoryParams: [
                    "all", "17", "57", "1550", "23", "19", "41", "35", "616",
                    "71", "1558", "1562", "50", "53", "433", "26", "44", "30", "47",
                ],
            },
        ],
        enableRankingPage: false,
    }

    categoryComics = {
        load: async (category, param, options, page) => {
            let orderby = (Array.isArray(options) && options[0]) ? options[0] : "date";
            let q = `per_page=20&orderby=${encodeURIComponent(orderby)}`;
            if (param && param !== "all") {
                q += `&categories=${encodeURIComponent(param)}`;
            }
            return await this._loadPosts(q, page || 1);
        },
        optionList: [
            {
                options: [
                    "date-最新发布",
                    "title-标题排序",
                    "modified-最近更新",
                ],
            },
        ],
    }

    search = {
        load: async (keyword, options, page) => {
            let rawKw = String(keyword || "").trim();
            let orderby = (Array.isArray(options) && options[0]) ? options[0] : "relevance";
            let q;
            if (!rawKw) {
                if (orderby === "relevance") orderby = "date";
                q = `per_page=20&orderby=${encodeURIComponent(orderby)}`;
            } else {
                q = `search=${encodeURIComponent(rawKw)}&per_page=20&orderby=${encodeURIComponent(orderby)}`;
            }
            return await this._loadPosts(q, page || 1);
        },
        optionList: [
            {
                label: "排序",
                options: [
                    "relevance-相关度",
                    "date-最新发布",
                    "title-标题排序",
                ],
            },
        ],
    }

    comic = {
        loadInfo: async (id) => {
            let url = `${this.baseUrl}/wp-json/wp/v2/posts/${encodeURIComponent(id)}?_embed=1&_fields=id,date,title,link,content,_links,_embedded`;
            let res = await this._getJson(url);
            let post = res.data;
            if (!post || !post.id) throw "图集不存在";

            let title = this._stripTags((post.title && post.title.rendered) || "");
            let imgs = this._extractImages((post.content && post.content.rendered) || "");
            let cover = this._extractCover(post, imgs);
            let cats = this._extractTerms(post, "category");
            let tags = this._extractTerms(post, "post_tag");
            let date = post.date ? String(post.date).slice(0, 10) : "";

            let tagMap = {};
            if (cats.length > 0) tagMap["分类"] = cats;
            if (tags.length > 0) tagMap["标签"] = tags;
            if (date) tagMap["日期"] = [date];
            if (imgs.length > 0) tagMap["页数"] = [`${imgs.length}P`];

            let chapters = {};
            chapters[String(post.id)] = imgs.length > 0 ? `图集 (${imgs.length}P)` : "图集浏览";

            return {
                title: title || `#${post.id}`,
                cover: cover,
                tags: tagMap,
                chapters: chapters,
            };
        },
        loadEp: async (id, epId) => {
            let pid = epId || id;
            let url = `${this.baseUrl}/wp-json/wp/v2/posts/${encodeURIComponent(pid)}?_fields=id,content`;
            let res = await this._getJson(url);
            let post = res.data || {};
            return {
                images: this._extractImages((post.content && post.content.rendered) || ""),
            };
        },
        onImageLoad: (url, comicId, epId) => {
            return {
                headers: {
                    "User-Agent": XiuRenSource.defaultUA,
                    "Referer": `${this.baseUrl}/`,
                },
            };
        },
        onThumbnailLoad: (url) => {
            return {
                headers: {
                    "User-Agent": XiuRenSource.defaultUA,
                    "Referer": `${this.baseUrl}/`,
                },
            };
        },
    }

    settings = {
        baseUrl: {
            title: "访问域名",
            type: "input",
            default: XiuRenSource.defaultBaseUrl,
        },
    }
}
