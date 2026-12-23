class HentaiCosplaySource extends ComicSource {
    name = "HentaiCosplay"
    key = "hentaicosplay"
    version = "1.0.0"
    minAppVersion = "3.1.0"
    url = ""

    static defaultBaseUrl = "https://hentai-cosplay-xxx.com"
    static defaultUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    get baseUrl() {
        let raw = this.loadSetting("baseUrl");
        let s = (raw == null ? "" : String(raw)).trim();
        if (!s) return HentaiCosplaySource.defaultBaseUrl;
        if (!/^https?:\/\//i.test(s)) s = "https://" + s;
        return s.replace(/\/+$/, "");
    }

    _headers(referer) {
        return {
            "User-Agent": HentaiCosplaySource.defaultUA,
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

    _parseCards(html) {
        if (!html) return [];
        let parts = html.split(/class=["']image-list-item["']/i);
        let comics = [];
        let seen = {};
        for (let i = 1; i < parts.length; i++) {
            let block = parts[i];
            if (block.length > 2200) block = block.slice(0, 2200);

            let linkMatch = block.match(/href=["']\/image\/([^"'/]+)\/?["']/i);
            if (!linkMatch) continue;
            let slug = linkMatch[1].trim();
            if (!slug || seen[slug]) continue;

            let titleMatch = block.match(/class=["']image-list-item-title["'][^>]*>[\s\S]*?<a[^>]*>([\s\S]*?)<\/a>/i);
            let altMatch = block.match(/alt=["']([^"']+)["']/i);
            let title = titleMatch ? this._stripTags(titleMatch[1]) : (altMatch ? this._decodeEntities(altMatch[1]).trim() : "");
            if (!title) continue;

            let imgMatch = block.match(/<img[^>]+src=["'](https?:\/\/[^"']+)["']/i);
            let cover = imgMatch ? this._decodeEntities(imgMatch[1]).trim() : "";
            // Upgrade tiny 160x200 thumbnail to sharper 700px preview
            if (cover) {
                cover = cover.replace(/\/p=160x200\//i, "/p=700/");
            }

            let dateMatch = block.match(/class=["']image-list-item-regist-date["'][^>]*>[\s\S]*?<span>([^<]+)<\/span>/i);
            let date = dateMatch ? this._stripTags(dateMatch[1]) : "";

            seen[slug] = true;
            comics.push({
                id: slug,
                title: title,
                subTitle: date,
                cover: cover,
                tags: [],
                description: date,
            });
        }
        return comics;
    }

    _parseMaxPage(html, currentPage) {
        let fallback = currentPage || 1;
        if (!html) return fallback;
        let pIdx = html.search(/class=["']wp-pagenavi["']/i);
        if (pIdx < 0) return fallback;
        let pagHtml = html.slice(pIdx, pIdx + 4000);
        let maxN = fallback;
        let lastMatch = pagHtml.match(/class=["']last["'][^>]+href=["'][^"']*\/page\/(\d+)\/?["']/i);
        if (lastMatch) {
            let n = parseInt(lastMatch[1], 10);
            if (!isNaN(n) && n > maxN) maxN = n;
        }
        let re = /\/page\/(\d+)\/?["']/gi;
        let m;
        while ((m = re.exec(pagHtml)) !== null) {
            let n = parseInt(m[1], 10);
            if (!isNaN(n) && n > maxN) maxN = n;
        }
        if (pagHtml.includes("nextpostslink") && maxN <= fallback) {
            maxN = fallback + 1;
        }
        return maxN;
    }

    _categoryPath(param, page) {
        let p = page && page > 1 ? page : 1;
        let base;
        if (!param || param === "recently") base = "/recently/";
        else if (param === "ranking") base = "/ranking/";
        else if (param === "dl_day") base = "/ranking-download/type/day/";
        else if (param === "dl_week") base = "/ranking-download/type/week/";
        else if (param === "dl_month") base = "/ranking-download/type/month/";
        else if (param === "like_day") base = "/ranking-like/type/day/";
        else if (param === "like_week") base = "/ranking-like/type/week/";
        else if (param === "like_month") base = "/ranking-like/type/month/";
        else if (param.startsWith("tag:")) base = `/search/tag/${encodeURIComponent(param.slice(4))}/`;
        else base = "/recently/";
        return p > 1 ? `${this.baseUrl}${base}page/${p}/` : `${this.baseUrl}${base}`;
    }

    _extractStoryImages(html) {
        let area = html;
        let startIdx = html.search(/id=["'](?:display_image_detail|post|main_contents)["']/i);
        if (startIdx >= 0) area = html.slice(startIdx);
        let endIdx = area.search(/id=["'](?:side|related|footer|comment)["']|class=["'](?:related|side|wp-pagenavi)["']/i);
        if (endIdx > 0) area = area.slice(0, endIdx);

        let imgs = [];
        let seen = {};
        let re = /(?:data-original|data-lazy-src|data-src|src)=["'](https?:\/\/[^"']+\/upload\/[^"']+\.(?:jpg|jpeg|png|webp|gif)(?:\?[^"']*)?)["']/gi;
        let m;
        while ((m = re.exec(area)) !== null) {
            let u = this._decodeEntities(m[1]).trim();
            // Strip resizing path segment so full-resolution original is loaded
            u = u.replace(/\/p=\d+(?:x\d+)?\//i, "/");
            if (!seen[u]) {
                seen[u] = true;
                imgs.push(u);
            }
        }
        return imgs;
    }

    explore = [
        {
            title: "HentaiCosplay 推荐",
            type: "singlePageWithMultiPart",
            load: async () => {
                let defs = [
                    { name: "今日下载榜", url: `${this.baseUrl}/ranking-download/type/day/` },
                    { name: "本周下载榜", url: `${this.baseUrl}/ranking-download/type/week/` },
                    { name: "今日点赞榜", url: `${this.baseUrl}/ranking-like/type/day/` },
                    { name: "热门排行", url: `${this.baseUrl}/ranking/` },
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
            title: "HentaiCosplay 最新",
            type: "multiPageComicList",
            load: async (page) => {
                let p = page || 1;
                let url = this._categoryPath("recently", p);
                let html = await this._getText(url);
                return {
                    comics: this._parseCards(html),
                    maxPage: this._parseMaxPage(html, p),
                };
            },
        },
    ]

    category = {
        title: "HentaiCosplay",
        parts: [
            {
                name: "榜单",
                type: "fixed",
                categories: [
                    "最新图集",
                    "热门排行",
                    "日下载榜",
                    "周下载榜",
                    "月下载榜",
                    "日点赞榜",
                    "周点赞榜",
                    "月点赞榜",
                ],
                itemType: "category",
                categoryParams: [
                    "recently",
                    "ranking",
                    "dl_day",
                    "dl_week",
                    "dl_month",
                    "like_day",
                    "like_week",
                    "like_month",
                ],
            },
            {
                name: "热门标签",
                type: "fixed",
                categories: [
                    "Cosplay",
                    "Bikini",
                    "Swimsuit",
                    "Stockings",
                    "Pantyhose",
                    "Bunny Girl",
                    "Uniform",
                    "Seifuku",
                    "Lingerie",
                    "Genshin Impact",
                    "FGO",
                    "Nier Automata",
                    "Touhou",
                    "Vocaloid",
                    "Shiranui Mai",
                    "LoveLive",
                    "China",
                    "Taiwan",
                    "Katyuska",
                    "Geisha",
                ],
                itemType: "category",
                categoryParams: [
                    "tag:cosplay",
                    "tag:bikini",
                    "tag:swimsuit",
                    "tag:stockings",
                    "tag:pantyhose",
                    "tag:bunny-girl",
                    "tag:uniform",
                    "tag:seifuku",
                    "tag:lingerie",
                    "tag:genshin-impact",
                    "tag:fgo",
                    "tag:nier-automata",
                    "tag:touhou-project",
                    "tag:vocaloid",
                    "tag:mai-shiranui",
                    "tag:lovelive",
                    "tag:china",
                    "tag:taiwan",
                    "tag:katyuska",
                    "tag:geisha",
                ],
            },
        ],
        enableRankingPage: false,
    }

    categoryComics = {
        load: async (category, param, options, page) => {
            let p = page || 1;
            let url = this._categoryPath(param || "recently", p);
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
            let scope = (Array.isArray(options) && options[0]) ? options[0] : "keyword";
            let kw = encodeURIComponent(String(keyword || "").trim());
            let base = scope === "tag" ? `/search/tag/${kw}/` : `/search/keyword/${kw}/`;
            let url = p > 1 ? `${this.baseUrl}${base}page/${p}/` : `${this.baseUrl}${base}`;
            let html = await this._getText(url);
            return {
                comics: this._parseCards(html),
                maxPage: this._parseMaxPage(html, p),
            };
        },
        optionList: [
            {
                label: "搜索方式",
                options: [
                    "keyword-关键词",
                    "tag-标签",
                ],
            },
        ],
    }

    comic = {
        loadInfo: async (id) => {
            let slug = String(id || "").trim();
            let safeSlug = encodeURIComponent(slug);
            let imageUrl = `${this.baseUrl}/image/${safeSlug}/`;
            let storyUrl = `${this.baseUrl}/story/${safeSlug}/`;
            let [imgHtml, storyHtml] = await Promise.all([
                this._getText(imageUrl).catch(() => ""),
                this._getText(storyUrl).catch(() => ""),
            ]);
            let html = imgHtml || storyHtml;
            if (!html) throw `无法加载图集: ${slug}`;

            let titleMatch = html.match(/id=["']title["'][^>]*>\s*<h2[^>]*>([\s\S]*?)<\/h2>/i)
                || html.match(/<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']/i)
                || html.match(/<title[^>]*>([\s\S]*?)<\/title>/i);
            let title = titleMatch ? this._stripTags(titleMatch[1]).replace(/\s*[-–|]\s*Hentai Cosplay.*$/i, "").trim() : slug;

            let images = storyHtml ? this._extractStoryImages(storyHtml) : [];
            if (images.length === 0 && imgHtml) {
                images = this._extractStoryImages(imgHtml);
            }
            let cover = images.length > 0 ? images[0] : "";

            // Limit tag extraction to #detail_tag container so sidebar tags don't leak in
            let tags = [];
            let tagSeen = {};
            let dtMatch = (imgHtml || html).match(/<p[^>]+id=["']detail_tag["'][^>]*>([\s\S]*?)<\/p>/i);
            if (dtMatch) {
                let tagRe = /href=["']\/search\/tag\/[^"']+["'][^>]*>([\s\S]*?)<\/a>/gi;
                let tm;
                while ((tm = tagRe.exec(dtMatch[1])) !== null) {
                    let name = this._stripTags(tm[1]);
                    if (name && !tagSeen[name] && tags.length < 30) {
                        tagSeen[name] = true;
                        tags.push(name);
                    }
                }
            }

            let tagMap = {};
            if (tags.length > 0) tagMap["标签"] = tags;
            if (images.length > 0) tagMap["页数"] = [`${images.length}P`];

            let chapters = {};
            chapters[slug] = images.length > 0 ? `图集 (${images.length}P)` : "图集浏览";

            return {
                title: title,
                cover: cover,
                tags: tagMap,
                chapters: chapters,
            };
        },
        loadEp: async (id, epId) => {
            let slug = String(epId || id).trim();
            let safeSlug = encodeURIComponent(slug);
            let storyUrl = `${this.baseUrl}/story/${safeSlug}/`;
            let html = await this._getText(storyUrl).catch(() => "");
            let images = html ? this._extractStoryImages(html) : [];
            if (images.length === 0) {
                let imgHtml = await this._getText(`${this.baseUrl}/image/${safeSlug}/`);
                images = this._extractStoryImages(imgHtml);
            }
            return {
                images: images,
            };
        },
        onImageLoad: (url, comicId, epId) => {
            return {
                headers: {
                    "User-Agent": HentaiCosplaySource.defaultUA,
                    "Referer": `${this.baseUrl}/`,
                },
            };
        },
        onThumbnailLoad: (url) => {
            return {
                headers: {
                    "User-Agent": HentaiCosplaySource.defaultUA,
                    "Referer": `${this.baseUrl}/`,
                },
            };
        },
    }

    settings = {
        baseUrl: {
            title: "访问域名",
            type: "input",
            default: HentaiCosplaySource.defaultBaseUrl,
        },
    }
}
