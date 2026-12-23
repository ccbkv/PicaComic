class NoyAcgSource extends ComicSource {
    name = "NoyAcg"
    key = "noyacg"
    version = "1.1.0"
    minAppVersion = "3.1.0"
    url = ""

    static defaultWebUrl = "https://noymanga.com"
    static defaultImgUrl = "https://img.noymanga.com"
    static defaultBucketUrl = "https://bucket.noymanga.com"

    dailyCheckInInProgress = false

    get webUrl() {
        let raw = this.loadSetting("webDomain") || NoyAcgSource.defaultWebUrl;
        raw = String(raw).trim();
        if (!raw) return NoyAcgSource.defaultWebUrl;
        if (!/^https?:\/\//i.test(raw)) raw = "https://" + raw;
        return raw.replace(/\/+$/, "");
    }

    get imgUrl() {
        let raw = this.loadSetting("imgDomain") || NoyAcgSource.defaultImgUrl;
        raw = String(raw).trim();
        if (!raw) return NoyAcgSource.defaultImgUrl;
        if (!/^https?:\/\//i.test(raw)) raw = "https://" + raw;
        return raw.replace(/\/+$/, "");
    }

    get bucketUrl() {
        let raw = this.loadSetting("bucketDomain") || NoyAcgSource.defaultBucketUrl;
        raw = String(raw).trim();
        if (!raw) return NoyAcgSource.defaultBucketUrl;
        if (!/^https?:\/\//i.test(raw)) raw = "https://" + raw;
        return raw.replace(/\/+$/, "");
    }

    formatDate(timestamp) {
        let d = new Date(timestamp * 1000);
        let pad = (n) => String(n).padStart(2, "0");
        return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
    }

    todayKey() {
        let d = new Date();
        let pad = (n) => String(n).padStart(2, "0");
        return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
    }

    isOkStatus(status) {
        return status === 200 || status === "ok" || status === "200";
    }

    init() {
        Date.prototype.format = function () {
            let padLeft = function (str, length) {
                str = str.toString();
                if (str.length >= length) return str;
                return "0".repeat(length - str.length) + str;
            };
            return `${padLeft(this.getFullYear(), 4)}-${padLeft(this.getMonth() + 1, 2)}-${padLeft(this.getDate(), 2)}`;
        };
        if (this.account) {
            this.account.registerWebsite = `${this.webUrl}/#/reg`;
        }
        if (this.loadSetting("dailyCheckInTask") !== false && this.isLogged) {
            setTimeout(() => {
                this.dailyCheckIn(true).catch((e) => console.error(String(e)));
            }, 1500);
        }
    }

    parseComic = (comic) => {
        let title = `${comic.Bookname}`;
        if (comic.Len) {
            title = `[${comic.Len}P]${comic.Bookname}`;
        }
        return {
            id: `${comic.Bid}#${comic.Len}`,
            title: title,
            subTitle: comic.Author || "",
            cover: `${this.imgUrl}/${comic.Bid}/1.webp`,
            tags: (comic.Ptag || "").split(" ").filter(Boolean),
            description: this.formatDate(comic.Time || 0),
        };
    }

    post = async (path, data = "", options = {}) => {
        let url = path.startsWith("http") ? path : `${this.webUrl}${path}`;
        let headers = {
            "Content-Type": "application/x-www-form-urlencoded",
            "Referer": `${this.webUrl}/`,
            "Origin": this.webUrl,
        };
        let res = await Network.post(url, headers, data);
        if (res.status !== 200) {
            throw `Invalid status code: ${res.status}`;
        }
        let resp = JSON.parse(res.body);
        if (resp && typeof resp === "object" && !Array.isArray(resp) && "status" in resp) {
            if (resp.status === "login") {
                if (this.isLogged && !options.skipAuthError) {
                    throw "Login expired";
                }
                throw "请先登录";
            }
            if (!this.isOkStatus(resp.status)) {
                throw String(resp.status || resp.msg || "Request failed");
            }
        }
        if (Array.isArray(resp) && resp.length === 1 && resp[0] === "login") {
            if (this.isLogged && !options.skipAuthError) {
                throw "Login expired";
            }
            throw "请先登录";
        }
        return resp;
    }

    async dailyCheckIn(isTask = false) {
        if (this.dailyCheckInInProgress) return;
        this.dailyCheckInInProgress = true;
        try {
            let today = this.todayKey();
            let lastCheckInDate = this.loadData("lastCheckInDate");
            if (isTask && lastCheckInDate === today) {
                return;
            }
            if (!this.isLogged) {
                if (isTask) return;
                let msg = "请先登录再签到";
                UI.showMessage(msg);
                throw msg;
            }

            let record = await this.post("/api/v4/signin/record", "");
            let continuous = (record && typeof record.continuous === "number" && record.continuous > 0)
                ? record.continuous
                : 0;
            if (record && record.today) {
                this.saveData("lastCheckInDate", today);
                let msg = continuous > 0
                    ? `今日已签到（连续签到 ${continuous} 天）`
                    : "今日已签到";
                if (!isTask) {
                    UI.showMessage(msg);
                } else {
                    console.log(`NoyAcg: ${msg}`);
                }
                return msg;
            }

            let signRes = await this.post("/api/v4/signin/sign", "");
            let newContinuous = (signRes && typeof signRes.continuous === "number" && signRes.continuous > 0)
                ? signRes.continuous
                : continuous + 1;
            this.saveData("lastCheckInDate", today);
            let msg = `签到成功（连续签到 ${newContinuous} 天）`;
            if (!isTask) {
                UI.showMessage(msg);
            } else {
                console.log(`NoyAcg: ${msg}`);
            }
            return msg;
        } catch (e) {
            let msg = `签到失败: ${e}`;
            if (!isTask) {
                console.error(`NoyAcg ${msg}`);
                throw msg;
            }
            console.error(`NoyAcg ${msg}`);
        } finally {
            this.dailyCheckInInProgress = false;
        }
    }

    searchComic = async ({ info, type, sort, page }) => {
        let encodedInfo = encodeURIComponent(info || "");
        let encodedType = encodeURIComponent(type || "de");
        let encodedSort = encodeURIComponent(sort || "bid");
        let data = await this.post(
            "/api/search_v2",
            `info=${encodedInfo}&type=${encodedType}&sort=${encodedSort}&page=${page}`
        );
        let list = Array.isArray(data.Info) ? data.Info : [];
        let maxPage = Math.max(1, Math.ceil((data.len || 0) / 20));
        return {
            comics: list.map(this.parseComic),
            maxPage: maxPage,
        };
    }

    getThumbnails = (comicId, length) => {
        let images = [];
        let total = parseInt(length) || 0;
        for (let i = 1; i <= total; i++) {
            images.push(`${this.imgUrl}/${comicId}/${i}.webp`);
        }
        return images;
    }

    account = {
        login: async (user, pass) => {
            let body = `user=${encodeURIComponent(user)}&pass=${encodeURIComponent(pass)}`;
            let data = await this.post("/api/login", body, { skipAuthError: true });
            if (!this.isOkStatus(data.status)) {
                throw "Failed to login";
            }
            if (this.loadSetting("dailyCheckInTask") !== false) {
                setTimeout(() => {
                    this.dailyCheckIn(true).catch((e) => console.error(String(e)));
                }, 500);
            }
            return "ok";
        },
        logout: () => {
            Network.deleteCookies(this.webUrl);
            Network.deleteCookies("https://noy1.top");
        },
        registerWebsite: "https://noymanga.com/#/reg",
    }

    explore = [
        {
            title: "NoyAcg",
            type: "singlePageWithMultiPart",
            load: async () => {
                let data = await this.post("/api/home", "");
                let comics = {};
                let size = 18;
                comics["阅读榜"] = (data["readDay"] || []).slice(0, size).map(this.parseComic);
                comics["收藏榜"] = (data["favDay"] || []).slice(0, size).map(this.parseComic);
                comics["高质量榜"] = (data["proportion"] || []).slice(0, size).map(this.parseComic);
                comics["收藏推荐"] = (data["fs"] || []).slice(0, size).map(this.parseComic);
                return comics;
            },
        },
    ]

    category = {
        title: "NoyAcg",
        parts: [
            {
                name: "标签",
                type: "fixed",
                categories: ["纯爱", "全彩", "NTR", "伪娘", "扶她", "姐妹", "后宫", "重口", "束缚", "性转换", "无修正", "单行本", "强奸", "萝莉", "东方", "原神", "舰C", "原创"],
                itemType: "category",
                categoryParams: ["純愛", "全彩", "NTR", "偽娘", "扶她", "姐妹", "多人運動", "重口", "束縛", "性轉換", "無修正", "單行本", "強姦", "蘿莉", "東方Project", "原神", "艦隊Collection", "原創"],
            },
        ],
        enableRankingPage: false,
    }

    categoryComics = {
        load: async (category, param, options, page) => {
            return await this.searchComic({
                info: param,
                type: "tag",
                sort: (Array.isArray(options) && options[0]) ? options[0] : "bid",
                page: page,
            });
        },
        optionList: [
            {
                options: [
                    "bid-时间排序",
                    "views-阅读量排序",
                    "favorites-收藏排序",
                ],
                notShowWhen: null,
                showWhen: null,
            },
        ],
    }

    search = {
        load: async (keyword, options, page) => {
            return await this.searchComic({
                info: keyword,
                type: (Array.isArray(options) && options[0]) ? options[0] : "de",
                sort: (Array.isArray(options) && options[1]) ? options[1] : "bid",
                page: page,
            });
        },
        optionList: [
            {
                options: ["de-综合", "tag-标签", "author-作者"],
                label: "搜索设置",
            },
            {
                options: [
                    "bid-时间排序",
                    "views-阅读量排序",
                    "favorites-收藏排序",
                ],
                label: "排序",
            },
        ],
    }

    favorites = {
        multiFolder: false,
        addOrDelFavorite: async (id, folderId, isAdding) => {
            let [comicId] = id.split("#");
            let res = await Network.post(
                `${this.webUrl}/api/adfavorites`,
                {
                    "Content-Type": "application/x-www-form-urlencoded",
                    "Referer": `${this.webUrl}/`,
                    "Origin": this.webUrl,
                },
                `bid=${encodeURIComponent(comicId)}`
            );
            if (res.status !== 200) {
                throw `Invalid status code: ${res.status}`;
            }
            let data = (res.body || "").trim();
            if (data === "ok") {
                return "ok";
            }
            if (data === "login") {
                throw this.isLogged ? "Login expired" : "请先登录";
            }
            let json = null;
            try {
                json = JSON.parse(data);
            } catch (_) {}
            if (json && typeof json === "object") {
                if (this.isOkStatus(json.status)) return "ok";
                if (json.status === "login") throw this.isLogged ? "Login expired" : "请先登录";
            }
            throw data;
        },
        loadFolders: async (comicId) => {},
        loadComics: async (page, folder) => {
            let data = await this.post("/api/favoriteslist_v2", `page=${page}`);
            let list = Array.isArray(data.info) ? data.info : [];
            return {
                comics: list.map(this.parseComic),
                maxPage: Math.max(1, Math.ceil((data.len || 0) / 20)),
            };
        },
    }

    comic = {
        loadInfo: async (id) => {
            let [comicId] = id.split("#");
            let data = await this.post(
                "/api/getbookinfo",
                `bid=${encodeURIComponent(comicId)}`
            );
            return {
                title: data.Bookname,
                cover: `${this.imgUrl}/${comicId}/m1.webp`,
                tags: {
                    "作者": data.Author ? [data.Author] : [],
                    "角色": (data.Pname || "").split(" ").filter(Boolean),
                    "标签": (data.Ptag || "").split(" ").filter(Boolean),
                    "其他": (data.Otag || "").split(" ").filter(Boolean),
                    "页数": [`${data.Len}P`],
                    "日期": [this.formatDate(data.Time || 0)],
                },
                chapters: null,
                isFavorite: data.F,
            };
        },
        loadEp: async (id, epId) => {
            let [comicId, len] = String(id || "").split("#");
            if (!len || !(parseInt(len, 10) > 0)) {
                let data = await this.post(
                    "/api/getbookinfo",
                    `bid=${encodeURIComponent(comicId)}`
                );
                len = data && data.Len ? String(data.Len) : "0";
            }
            return {
                images: this.getThumbnails(comicId, len),
            };
        },
        onImageLoad: (url, comicId, epId) => {
            return {
                headers: {
                    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
                    "Referer": `${this.webUrl}/`,
                },
            };
        },
        onThumbnailLoad: (url) => {
            return {
                headers: {
                    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
                    "Referer": `${this.webUrl}/`,
                },
            };
        },
        loadComments: async (id, subId, page, replyTo) => {
            let [comicId] = id.split("#");
            let data = await this.post(
                "/api/getComment",
                `bid=${encodeURIComponent(comicId)}&page=${page}`
            );
            let over = data.over;
            let allComments = Array.isArray(data.info) ? data.info : [];
            let getReplyCount = (cid) => allComments.filter((c) => c.reply == cid).length;
            let comments = replyTo
                ? allComments.filter((c) => c.reply == replyTo)
                : allComments;
            let maxPage = over ? page : page + 1;
            return {
                comments: comments.map((c) => ({
                    userName: c.username,
                    avatar: c.avatarUrl ? `${this.bucketUrl}/${c.avatarUrl}` : "",
                    content: c.content,
                    time: this.formatDate(c.time || 0),
                    replyCount: getReplyCount(c.cid),
                    id: c.cid,
                })),
                maxPage: maxPage,
            };
        },
        sendComment: async (id, subId, content, replyTo) => {
            if (!replyTo) replyTo = -1;
            let [comicId] = id.split("#");
            let body = `bid=${encodeURIComponent(comicId)}&platform=web&content=${encodeURIComponent(content)}&reply=${encodeURIComponent(replyTo)}`;
            let data = await this.post("/api/sendComment", body);
            if (this.isOkStatus(data.status)) {
                return "ok";
            }
            throw data.status;
        },
    }

    settings = {
        webDomain: {
            title: "访问域名 (Web)",
            type: "input",
            default: NoyAcgSource.defaultWebUrl,
        },
        imgDomain: {
            title: "图片CDN域名",
            type: "input",
            default: NoyAcgSource.defaultImgUrl,
        },
        bucketDomain: {
            title: "头像CDN域名",
            type: "input",
            default: NoyAcgSource.defaultBucketUrl,
        },
        dailyCheckInTask: {
            title: "每日自动签到",
            type: "switch",
            default: true,
        },
        dailyCheckIn: {
            title: "手动签到",
            type: "callback",
            buttonText: "签到",
            callback: () => this.dailyCheckIn(false),
        },
    }
}
