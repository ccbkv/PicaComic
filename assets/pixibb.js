class PixiBBSource extends ComicSource {
    name = "PixiBB"
    key = "pixibb"
    version = "1.0.0"
    minAppVersion = "3.1.0"
    url = ""

    static defaultBaseUrl = "https://hub.pixibb.com"
    static defaultCosplayUrl = "https://cosplay.pixibb.com"
    static defaultSexyUrl = "https://sexy.pixibb.com"
    static defaultEuUrl = "https://www.pixieugirls.com"
    static defaultUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    get baseUrl() {
        return this._normalizeUrl(this.loadSetting("baseUrl"), PixiBBSource.defaultBaseUrl);
    }

    _normalizeUrl(raw, fallback) {
        let s = (raw == null ? "" : String(raw)).trim();
        if (!s) return fallback;
        if (!/^https?:\/\//i.test(s)) s = "https://" + s;
        return s.replace(/\/+$/, "");
    }

    _headers(referer) {
        return {
            "User-Agent": PixiBBSource.defaultUA,
            "Accept": "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8",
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
            .replace(/&ndash;/g, "–")
            .replace(/&mdash;/g, "—")
            .replace(/&hellip;/g, "…")
            .replace(/&rsquo;/g, "’")
            .replace(/&lsquo;/g, "‘")
            .replace(/&rdquo;/g, "”")
            .replace(/&ldquo;/g, "“")
            .replace(/&amp;/g, "&");
    }

    _stripTags(html) {
        if (!html) return "";
        return this._decodeEntities(String(html).replace(/<[^>]+>/g, " "))
            .replace(/\s+/g, " ")
            .trim();
    }

    _hostMap() {
        return {
            hub: this.baseUrl,
            cosplay: PixiBBSource.defaultCosplayUrl,
            sexy: PixiBBSource.defaultSexyUrl,
            eu: PixiBBSource.defaultEuUrl,
        };
    }

    _encodeId(url) {
        if (!url) return "";
        let m = String(url).trim().match(/^https?:\/\/([^/]+)\/([^?#]+?)\/?(?:[?#].*)?$/i);
        if (!m) return encodeURIComponent(String(url));
        let host = m[1].toLowerCase();
        let slug = m[2].replace(/^\/+|\/+$/g, "");
        let prefix = "hub";
        if (host.includes("cosplay.pixibb.com")) prefix = "cosplay";
        else if (host.includes("sexy.pixibb.com")) prefix = "sexy";
        else if (host.includes("pixieugirls.com")) prefix = "eu";
        else if (host.includes("hub.pixibb.com")) prefix = "hub";
        else prefix = `ext_${host.replace(/[^a-z0-9.-]/g, "")}`;
        return `${prefix}__${encodeURIComponent(slug)}`;
    }

    _originOf(url) {
        let m = String(url || "").match(/^(https?:\/\/[^/]+)/i);
        return m ? `${m[1]}/` : `${this.baseUrl}/`;
    }

    _decodeId(id) {
        let s = String(id || "").trim();
        if (/^https?:\/\//i.test(s)) return s;
        let idx = s.indexOf("__");
        if (idx === -1) {
            let decoded = s;
            try { decoded = decodeURIComponent(s); } catch (_) {}
            if (/^https?:\/\//i.test(decoded)) return decoded;
            return `${this.baseUrl}/${decoded.replace(/^\/+|\/+$/g, "")}/`;
        }
        let prefix = s.slice(0, idx);
        let rawSlug = s.slice(idx + 2);
        let slug = rawSlug;
        try { slug = decodeURIComponent(rawSlug); } catch (_) {}
        slug = slug.replace(/^\/+|\/+$/g, "");
        let hosts = this._hostMap();
        if (hosts[prefix]) return `${hosts[prefix]}/${slug}/`;
        if (prefix.startsWith("ext_")) return `https://${prefix.slice(4)}/${slug}/`;
        return `${this.baseUrl}/${slug}/`;
    }

    _isValidAlbumUrl(url) {
        if (!url || !/^https?:\/\//i.test(url)) return false;
        let lower = url.toLowerCase();
        if (!lower.includes("pixibb.com") && !lower.includes("pixieugirls.com")) return false;
        if (lower.includes("members.pixibb.com")) return false;
        let excluded = [
            "/category/", "/tag/", "/page/", "/home/", "/home1/", "/home2/", "/home3/",
            "/albums/", "/models/", "/model/", "/videos/", "/premium", "/wp-content/",
            "/wp-json/", "/wp-admin", "/about", "/contact", "/dmca", "/privacy",
            "/terms", "/feed/", "/download/", "/search/", "/author/"
        ];
        for (let i = 0; i < excluded.length; i++) {
            if (lower.includes(excluded[i])) return false;
        }
        return true;
    }

    _parseCards(html) {
        if (!html) return [];
        // Exclude footer "Recent Post" area so cards aren't polluted
        let mainHtml = html;
        let footerIdx = html.search(/<footer\b/i);
        if (footerIdx > 0) mainHtml = html.slice(0, footerIdx);

        let parts = mainHtml.split(/featured__post-single/);
        let comics = [];
        let seen = {};
        for (let i = 1; i < parts.length; i++) {
            let block = parts[i];
            // Bound block to avoid bleeding far beyond the card
            if (block.length > 4000) block = block.slice(0, 4000);

            let thumbMatch = block.match(/<a[^>]+href=["']([^"']+)["'][^>]*>\s*<img[^>]+?(?:data-lazy-src|data-src|src)=["']([^"']+)["']/i);
            let titleMatch = block.match(/<h[234][^>]*>\s*<a[^>]+href=["']([^"']+)["'][^>]*>([\s\S]*?)<\/a>/i);
            let link = (titleMatch && titleMatch[1]) || (thumbMatch && thumbMatch[1]) || "";
            if (!link || !this._isValidAlbumUrl(link)) continue;

            let id = this._encodeId(link);
            if (!id || seen[id]) continue;

            let title = titleMatch ? this._stripTags(titleMatch[2]) : "";
            if (!title) {
                let altMatch = block.match(/<img[^>]+alt=["']([^"']+)["']/i);
                title = altMatch ? this._decodeEntities(altMatch[1]).trim() : "";
            }
            if (!title) continue;

            let cover = thumbMatch ? this._decodeEntities(thumbMatch[2]).trim() : "";
            if (cover.startsWith("data:")) {
                let realImg = block.match(/(?:data-lazy-src|data-src)=["'](https?:\/\/[^"']+)["']/i);
                cover = realImg ? this._decodeEntities(realImg[1]).trim() : "";
            }

            let catMatch = block.match(/class=["'][^"']*post-cat[^"']*["'][^>]*>([\s\S]*?)<\/a>/i);
            let cat = catMatch ? this._stripTags(catMatch[1]).replace(/^#/, "") : "";
            let dateMatch = block.match(/fa-calendar-alt[^>]*><\/i>\s*([^<]+)</i);
            let date = dateMatch ? this._stripTags(dateMatch[1]) : "";

            seen[id] = true;
            comics.push({
                id: id,
                title: title,
                subTitle: cat || "",
                cover: cover,
                tags: cat ? [cat] : [],
                description: date || "",
            });
        }
        return comics;
    }

    _parseMaxPage(html, currentPage) {
        let fallback = currentPage || 1;
        if (!html) return fallback;
        let pagMatch = html.match(/class=["'][^"']*page-numbers[^"']*["'][^>]*>([\s\S]*?)<\/(?:ul|div|nav)>/i);
        if (!pagMatch) return fallback;
        let pagHtml = pagMatch[1];
        let nums = [];
        let re = />([\d,]+)<\/(?:a|span)>/g;
        let m;
        while ((m = re.exec(pagHtml)) !== null) {
            let n = parseInt(m[1].replace(/,/g, ""), 10);
            if (!isNaN(n) && n > 0) nums.push(n);
        }
        let maxN = fallback;
        for (let i = 0; i < nums.length; i++) {
            if (nums[i] > maxN) maxN = nums[i];
        }
        if (/next\s+page-numbers/i.test(pagHtml) && maxN <= fallback) {
            maxN = fallback + 1;
        }
        return maxN;
    }

    _parseSectionMap(homeHtml) {
        let map = {};
        if (!homeHtml) return map;
        let footerIdx = homeHtml.search(/<footer\b/i);
        let body = footerIdx > 0 ? homeHtml.slice(0, footerIdx) : homeHtml;

        let headingDefs = [
            { key: "Cosplay 最新", regex: /<h2[^>]*class=["'][^"']*tx-section-heading[^"']*["'][^>]*>\s*<span[^>]*>\s*Cosplay\s*<\/span>/i },
            { key: "Sexy Girls 最新", regex: /<h2[^>]*class=["'][^"']*tx-section-heading[^"']*["'][^>]*>\s*<span[^>]*>\s*Sexy Girls\s*<\/span>/i },
            { key: "欧美精选", regex: /<h2[^>]*class=["'][^"']*tx-section-heading[^"']*["'][^>]*>\s*<span[^>]*>\s*Western European Girls\s*<\/span>/i },
            { key: "逼真风格", regex: /<h2[^>]*class=["'][^"']*tx-section-heading[^"']*["'][^>]*>\s*<span[^>]*>\s*Almost Real\s*<\/span>/i },
        ];

        let markers = [];
        for (let i = 0; i < headingDefs.length; i++) {
            let m = body.match(headingDefs[i].regex);
            if (m && typeof m.index === "number") {
                markers.push({ key: headingDefs[i].key, start: m.index });
            }
        }
        markers.sort((a, b) => a.start - b.start);

        if (markers.length > 0 && markers[0].start > 0) {
            let featured = this._parseCards(body.slice(0, markers[0].start));
            if (featured.length > 0) {
                map["首页精选"] = featured;
            }
        }

        for (let i = 0; i < markers.length; i++) {
            let start = markers[i].start;
            let end = i + 1 < markers.length ? markers[i + 1].start : body.length;
            let cards = this._parseCards(body.slice(start, end));
            if (cards.length > 0) {
                map[markers[i].key] = cards;
            }
        }
        return map;
    }

    _categoryUrl(param, page) {
        let p = page && page > 1 ? page : 1;
        let base;
        if (param === "hub_albums") {
            base = `${this.baseUrl}/albums/`;
        } else if (param === "cosplay_albums") {
            base = `${PixiBBSource.defaultCosplayUrl}/albums/`;
        } else if (param === "sexy_albums") {
            base = `${PixiBBSource.defaultSexyUrl}/albums/`;
        } else if (param === "eu_albums") {
            base = `${PixiBBSource.defaultEuUrl}/albums/`;
        } else {
            base = `${this.baseUrl}/category/${encodeURIComponent(param)}/`;
        }
        return p > 1 ? `${base}page/${p}/` : base;
    }

    _searchBaseUrl(scope) {
        if (scope === "cosplay") return PixiBBSource.defaultCosplayUrl;
        if (scope === "sexy") return PixiBBSource.defaultSexyUrl;
        if (scope === "eu") return PixiBBSource.defaultEuUrl;
        return this.baseUrl;
    }

    async _fetchGalleryImages(postId, postUrl) {
        if (!postId || !/^\d+$/.test(String(postId))) return [];
        let hosts = [];
        let hm = String(postUrl || "").match(/^(https?:\/\/[^/]+)/i);
        // Query the post's own origin first because subdomains have independent WP post IDs
        if (hm) hosts.push(hm[1]);
        if (!hosts.some((h) => h.toLowerCase() === this.baseUrl.toLowerCase())) {
            hosts.push(this.baseUrl);
        }
        for (let i = 0; i < hosts.length; i++) {
            try {
                let apiUrl = `${hosts[i]}/wp-json/v1/gallery-images/${postId}`;
                let text = await this._getText(apiUrl, postUrl || `${hosts[i]}/`);
                let json = JSON.parse(text);
                if (json && json.success && Array.isArray(json.images) && json.images.length > 0) {
                    return json.images.map((u) => String(u).trim()).filter(Boolean);
                }
            } catch (_) {}
        }
        return [];
    }

    _extractPostId(html) {
        if (!html) return "";
        let m = html.match(/data-postid=["'](\d+)["']/i)
            || html.match(/postid-(\d+)/i)
            || html.match(/wp\/v2\/posts\/(\d+)/i)
            || html.match(/"post_id"\s*:\s*(\d+)/i);
        return m ? m[1] : "";
    }

    _extractInlineImages(html) {
        if (!html) return [];
        let area = html;
        let pcMatch = html.match(/<div[^>]+class=["'][^"']*(?:entry-content|post-content|tx-post-content|single-post-content)[^"']*["'][^>]*>([\s\S]*?)<\/article>/i);
        if (pcMatch) {
            area = pcMatch[1];
        } else {
            let startIdx = html.search(/<div[^>]+class=["'][^"']*(?:entry-content|post-content|tx-post-content|single-post-content)[^"']*["'][^>]*>/i);
            if (startIdx >= 0) area = html.slice(startIdx);
            let endIdx = area.search(/<(?:aside\b|footer\b|div[^>]+class=["'][^"']*(?:blog-sidebar|post-tags-share|related-post))/i);
            if (endIdx > 0) area = area.slice(0, endIdx);
        }

        let imgs = [];
        let seen = {};
        let re = /(?:data-lazy-src|data-src|src)=["'](https?:\/\/[^"']+\.(?:jpg|jpeg|png|webp|gif)(?:\?[^"']*)?)["']/gi;
        let m;
        while ((m = re.exec(area)) !== null) {
            let u = this._decodeEntities(m[1]).trim();
            let low = u.toLowerCase();
            if (!low.includes("pixibb.com") && !low.includes("pixieugirls.com")) continue;
            if (low.includes("logo") || low.includes("favicon") || low.includes("avatar") || low.includes("banner") || low.includes("cropped-") || low.includes("themes/")) continue;
            if (!seen[u]) {
                seen[u] = true;
                imgs.push(u);
            }
        }
        return imgs;
    }

    _extractPostPageUrls(html, firstUrl) {
        let urls = [];
        let seen = {};
        let normFirst = String(firstUrl || "").replace(/\/+$/, "");
        seen[normFirst] = true;
        let plMatch = html.match(/class=["'][^"']*page-links[^"']*["'][^>]*>([\s\S]*?)<\/div>/i);
        if (!plMatch) return urls;
        let re = /href=["'](https?:\/\/[^"']+)["']/gi;
        let m;
        while ((m = re.exec(plMatch[1])) !== null) {
            let u = this._decodeEntities(m[1]).trim();
            let norm = u.replace(/\/+$/, "");
            if (!seen[norm]) {
                seen[norm] = true;
                urls.push(u);
            }
        }
        return urls;
    }

    _extractMeta(html, property) {
        let re = new RegExp(`<meta[^>]+(?:property|name)=["']${property}["'][^>]+content=["']([^"']+)["']`, "i");
        let m = html.match(re);
        if (m) return this._decodeEntities(m[1]).trim();
        let re2 = new RegExp(`<meta[^>]+content=["']([^"']+)["'][^>]+(?:property|name)=["']${property}["']`, "i");
        let m2 = html.match(re2);
        return m2 ? this._decodeEntities(m2[1]).trim() : "";
    }

    explore = [
        {
            title: "PixiBB 推荐",
            type: "singlePageWithMultiPart",
            load: async () => {
                let result = {};
                let [rootHtml, homeHtml] = await Promise.all([
                    this._getText(`${this.baseUrl}/`, `${this.baseUrl}/`).catch(() => ""),
                    this._getText(`${this.baseUrl}/home/`, `${this.baseUrl}/`).catch(() => ""),
                ]);

                if (rootHtml) {
                    let ecIdx = rootHtml.indexOf("Editor's Choice");
                    if (ecIdx !== -1) {
                        let ecCards = this._parseCards(rootHtml.slice(ecIdx, ecIdx + 25000));
                        if (ecCards.length > 0) {
                            result["编辑推荐"] = ecCards;
                        }
                    }
                }

                if (homeHtml) {
                    let sectionMap = this._parseSectionMap(homeHtml);
                    let keys = Object.keys(sectionMap);
                    for (let i = 0; i < keys.length; i++) {
                        result[keys[i]] = sectionMap[keys[i]];
                    }
                }

                if (Object.keys(result).length === 0) {
                    // Final fallback: load /albums/
                    let albumsHtml = await this._getText(`${this.baseUrl}/albums/`, `${this.baseUrl}/`);
                    let cards = this._parseCards(albumsHtml);
                    if (cards.length > 0) {
                        result["最新图集"] = cards;
                    }
                }
                return result;
            },
        },
        {
            title: "PixiBB 最新",
            type: "multiPageComicList",
            load: async (page) => {
                let p = page || 1;
                let url = this._categoryUrl("hub_albums", p);
                let html = await this._getText(url, `${this.baseUrl}/`);
                return {
                    comics: this._parseCards(html),
                    maxPage: this._parseMaxPage(html, p),
                };
            },
        },
    ]

    category = {
        title: "PixiBB",
        parts: [
            {
                name: "频道",
                type: "fixed",
                categories: ["全部图集", "Cosplay", "Sexy Girls", "EU Girls"],
                itemType: "category",
                categoryParams: ["hub_albums", "cosplay_albums", "sexy_albums", "eu_albums"],
            },
            {
                name: "分类",
                type: "fixed",
                categories: ["AI 写真", "逼真风格", "动漫", "热门游戏", "卡通女孩", "未分类"],
                itemType: "category",
                categoryParams: ["ai-lookbook", "almost-real", "anime", "hot-games", "toon-girls", "uncategorized"],
            },
        ],
        enableRankingPage: false,
    }

    categoryComics = {
        load: async (category, param, options, page) => {
            let p = page || 1;
            let url = this._categoryUrl(param || "hub_albums", p);
            let html = await this._getText(url, this._originOf(url));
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
            let scope = (Array.isArray(options) && options[0]) ? options[0] : "all";
            let host = this._searchBaseUrl(scope);
            let url = p > 1 ? `${host}/page/${p}/?s=${kw}` : `${host}/?s=${kw}`;
            let html = await this._getText(url, `${host}/`);
            return {
                comics: this._parseCards(html),
                maxPage: this._parseMaxPage(html, p),
            };
        },
        optionList: [
            {
                label: "搜索范围",
                options: [
                    "all-全站",
                    "cosplay-Cosplay",
                    "sexy-Sexy Girls",
                    "eu-EU Girls",
                ],
            },
        ],
    }

    comic = {
        loadInfo: async (id) => {
            let postUrl = this._decodeId(id);
            let html = await this._getText(postUrl, this._originOf(postUrl));

            let title = this._extractMeta(html, "og:title");
            if (!title) {
                let h1Match = html.match(/<h1[^>]*>([\s\S]*?)<\/h1>/i);
                title = h1Match ? this._stripTags(h1Match[1]) : postUrl;
            } else {
                title = title.replace(/\s*[-–|]\s*PixiBB.*$/i, "").trim();
            }

            let cover = this._extractMeta(html, "og:image");
            let description = this._extractMeta(html, "og:description") || this._extractMeta(html, "description");
            let postId = this._extractPostId(html);

            // Only parse categories and tags inside the post main area (exclude header nav, sidebar, and footer)
            let mainArea = html;
            let startIdx = mainArea.search(/class=["'][^"']*(?:post-details__meta|post-information|entry-header)/i);
            if (startIdx > 0) mainArea = mainArea.slice(startIdx);
            let sidebarIdx = mainArea.search(/<(?:aside\b|div[^>]+class=["'][^"']*blog-sidebar)/i);
            if (sidebarIdx > 0) mainArea = mainArea.slice(0, sidebarIdx);
            let footerIdx = mainArea.search(/<footer\b/i);
            if (footerIdx > 0) mainArea = mainArea.slice(0, footerIdx);
            let metaArea = mainArea;

            let cats = [];
            let catSeen = {};
            let catRe = /href=["']https?:\/\/[^"']*\/category\/([^"'/]+)\/?["'][^>]*>([\s\S]*?)<\/a>/gi;
            let cm;
            while ((cm = catRe.exec(metaArea)) !== null) {
                let name = this._stripTags(cm[2]).replace(/\(\d+\)/g, "").trim();
                if (name && !catSeen[name] && cats.length < 6) {
                    catSeen[name] = true;
                    cats.push(name);
                }
            }

            let tags = [];
            let tagSeen = {};
            let tagRe = /href=["']https?:\/\/[^"']*\/tag\/[^"']+["'][^>]*>([\s\S]*?)<\/a>/gi;
            let tm;
            while ((tm = tagRe.exec(metaArea)) !== null) {
                let name = this._stripTags(tm[1]);
                if (name && !tagSeen[name] && tags.length < 30) {
                    tagSeen[name] = true;
                    tags.push(name);
                }
            }

            let date = this._extractMeta(html, "article:published_time");
            if (date) {
                date = date.slice(0, 10);
            } else {
                let dm = html.match(/fa-calendar-alt[^>]*><\/i>\s*([^<]+)</i);
                date = dm ? this._stripTags(dm[1]) : "";
            }

            let epKey = postId ? `api_${postId}` : "html_1";
            let imgCount = 0;
            if (postId) {
                let apiImgs = await this._fetchGalleryImages(postId, postUrl);
                imgCount = apiImgs.length;
                if (imgCount === 0) {
                    epKey = "html_1";
                }
            }
            if (imgCount === 0) {
                let inlineImgs = this._extractInlineImages(html);
                imgCount = inlineImgs.length;
                if (!cover && inlineImgs.length > 0) cover = inlineImgs[0];
            }

            let chapters = {};
            chapters[epKey] = imgCount > 0 ? `图集 (${imgCount}P)` : "图集浏览";

            let tagMap = {};
            if (cats.length > 0) tagMap["分类"] = cats;
            if (tags.length > 0) tagMap["标签"] = tags;
            if (date) tagMap["日期"] = [date];
            if (imgCount > 0) tagMap["页数"] = [`${imgCount}P`];

            return {
                title: title,
                cover: cover,
                description: description || "",
                tags: tagMap,
                chapters: chapters,
            };
        },
        loadEp: async (id, epId) => {
            let postUrl = this._decodeId(id);
            let images = [];

            if (epId && String(epId).startsWith("api_")) {
                let pid = String(epId).slice(4);
                images = await this._fetchGalleryImages(pid, postUrl);
            }

            if (images.length === 0) {
                let html = await this._getText(postUrl, this._originOf(postUrl));
                let pid = this._extractPostId(html);
                if (pid) {
                    images = await this._fetchGalleryImages(pid, postUrl);
                }
                if (images.length === 0) {
                    let seen = {};
                    let addAll = (list) => {
                        for (let i = 0; i < list.length; i++) {
                            if (!seen[list[i]]) {
                                seen[list[i]] = true;
                                images.push(list[i]);
                            }
                        }
                    };
                    addAll(this._extractInlineImages(html));
                    let extraPages = this._extractPostPageUrls(html, postUrl).slice(0, 10);
                    for (let i = 0; i < extraPages.length; i++) {
                        try {
                            let pHtml = await this._getText(extraPages[i], postUrl);
                            addAll(this._extractInlineImages(pHtml));
                        } catch (_) {}
                    }
                }
            }

            return {
                images: images,
            };
        },
        onImageLoad: (url, comicId, epId) => {
            let ref = comicId ? this._originOf(this._decodeId(comicId)) : this._originOf(url);
            return {
                headers: {
                    "User-Agent": PixiBBSource.defaultUA,
                    "Referer": ref,
                },
            };
        },
        onThumbnailLoad: (url) => {
            return {
                headers: {
                    "User-Agent": PixiBBSource.defaultUA,
                    "Referer": this._originOf(url),
                },
            };
        },
    }

    settings = {
        baseUrl: {
            title: "主站域名 (Hub)",
            type: "input",
            default: PixiBBSource.defaultBaseUrl,
        },
    }
}
