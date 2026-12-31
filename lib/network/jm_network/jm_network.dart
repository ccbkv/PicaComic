import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:html/parser.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/comic_source/built_in/jm.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/network/cache_network.dart';
import 'package:pica_comic/pages/pre_search_page.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/ecb.dart';

import '../../foundation/cache_manager.dart';
import '../../foundation/log.dart';
import '../app_dio.dart';
import '../http_client.dart';
import '../res.dart';
import '../update.dart';
import 'headers.dart';
import 'jm_image.dart';
import 'jm_models.dart';

extension _CachedNetwork on CachedNetwork {
  Future<CachedNetworkRes<String>> getJm(
      String url, BaseOptions options, int time,
      {CacheExpiredTime expiredTime = CacheExpiredTime.short,
      CookieJar? cookieJar}) async {
    await setNetworkProxy();
    final key = url;
    var cache = await CacheManager().findCache(key);
    if (cache != null) {
      var file = File(cache);
      return CachedNetworkRes(await file.readAsString(), 200, url);
    }
    options.responseType = ResponseType.bytes;
    var dio = logDio(options);
    if (cookieJar != null) {
      dio.interceptors.add(CookieManager(cookieJar));
    }
    var res = await dio.get<Uint8List>(url);
    if (res.data == null) {
      throw Exception("Empty data");
    }
    var decodedBytes = _decodeJmResponseBytes(res.data!, res.headers);
    var body = utf8.decoder.convert(decodedBytes);
    if (res.statusCode != 200) {
      return CachedNetworkRes(body, res.statusCode, res.realUri.toString());
    }
    var json = const JsonDecoder().convert(body);
    var data = json["data"];
    if (data is List && data.isEmpty) {
      throw Exception("Empty data");
    } else if (data is List) {
      throw Exception("Data parsing error");
    }
    var decodedData = JmNetwork.convertData(
        data,
        "$time${JmNetwork.kJmSecret}"
    );
    if (expiredTime != CacheExpiredTime.no) {
      await CacheManager().writeCache(key, decodedBytes, expiredTime.time);
    }
    return CachedNetworkRes(
        decodedData, res.statusCode, res.realUri.toString());
  }
}

Uint8List _decodeJmResponseBytes(Uint8List data, Headers headers) {
  final encodingHeader = headers.value(Headers.contentEncodingHeader);
  if (encodingHeader == null || encodingHeader.isEmpty) {
    return data;
  }
  var decoded = data;
  for (final encoding in encodingHeader.split(',').reversed) {
    final normalized = encoding.trim().toLowerCase();
    if (normalized.isEmpty || normalized == "identity") {
      continue;
    }
    try {
      if (normalized == "gzip" || normalized == "x-gzip") {
        // Dio/HttpClient may already have transparently decompressed the body
        // while keeping the Content-Encoding header. Check gzip magic bytes.
        if (decoded.length >= 2 && decoded[0] == 0x1f && decoded[1] == 0x8b) {
          decoded = Uint8List.fromList(GZipCodec().decode(decoded));
        }
      } else if (normalized == "deflate") {
        if (decoded.length >= 2 && decoded[0] == 0x78) {
          decoded = Uint8List.fromList(ZLibCodec().decode(decoded));
        }
      }
    } catch (e, s) {
      if (kDebugMode) {
        print("Failed to decode JM response: $normalized\n$e");
      }
      LogManager.addLog(LogLevel.warning, "Network",
          "Failed to decode JM response: $normalized\n$e\n$s");
      return data;
    }
  }
  return decoded;
}

class JmDomainGroup {
  final String key;
  final String label;
  final List<String> domains;

  const JmDomainGroup({
    required this.key,
    required this.label,
    required this.domains,
  });
}

class JmDomainList {
  final List<String> builtIn;
  final List<JmDomainGroup> groups;
  final List<String> allDomains;
  final List<String> apiDomains;
  final String? updatedAt;

  const JmDomainList({
    required this.builtIn,
    required this.groups,
    required this.allDomains,
    required this.apiDomains,
    this.updatedAt,
  });
}

class JmNetwork {
  static const baseData = "";

  static const builtInDomains = <String>[
    "https://18comic.vip",
    "https://18comic.ink",
  ];

  /// Verified JM App JSON API endpoints (distinct from Web HTML domains above).
  static const builtInApiDomains = <String>[
    "https://www.cdnhth.club",
    "https://www.cdngwc.cc",
    "https://www.cdngwc.net",
    "https://www.cdngwc.club",
  ];

  static bool isLikelyWebOnlyDomain(String raw) {
    final host = extractHost(raw).toLowerCase();
    return host == '18comic.vip' ||
        host == '18comic.ink' ||
        host.startsWith('jmcomic-') ||
        host.startsWith('comic18j-') ||
        host.endsWith('.18comic.vip') ||
        host.endsWith('.18comic.ink');
  }

  static String normalizeDomain(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return "";
    if (!text.startsWith("http://") && !text.startsWith("https://")) {
      text = "https://$text";
    }
    while (text.endsWith('/')) {
      text = text.substring(0, text.length - 1);
    }
    return text;
  }

  static String extractHost(String raw) {
    final normalized = normalizeDomain(raw);
    if (normalized.isEmpty) return "";
    final uri = Uri.tryParse(normalized);
    if (uri != null && uri.host.isNotEmpty) {
      return uri.host;
    }
    return normalized
        .replaceFirst(RegExp(r'^https?://'), '')
        .split('/')
        .first;
  }

  // 禁漫的cookie无需持久化储存, 因为有效期非常短
  final cookieJar = CookieJar(ignoreExpires: true);

  var hotTags = <String>[];

  factory JmNetwork() => cache == null ? (cache = JmNetwork.create()) : cache!;

  JmNetwork.create();

  static JmNetwork? cache;

  static List<String> get domains => appdata.appSettings.jmApiDomains;

  /// Current Web access domain (e.g. https://18comic.vip, https://18comic.ink).
  static String get webDomain {
    final normalized = normalizeDomain(appdata.settings[56]);
    return normalized.isEmpty ? builtInDomains.first : normalized;
  }

  /// Current App API base URL (must be a JSON API host, never a Web-only HTML host).
  String get baseUrl {
    final list = domains;
    if (list.isEmpty) return builtInApiDomains.first;
    var index = int.tryParse(appdata.settings[17]) ?? 0;
    if (index < 0 || index >= list.length) {
      index = 0;
    }
    return normalizeDomain(list[index]);
  }

  static const kJmSecret = '185Hcomic3PAPP7R';

  static const builtInImgUrls = <String>[
    "https://cdn-msp3.jmapiproxy1.cc",
    "https://cdn-msp.jmapiproxy3.cc",
    "https://cdn-msp2.jmapiproxy2.cc",
    "https://cdn-msp3.jmapiproxy3.cc"
  ];

  bool _performingLogin = false;

  ///解密数据
  static String convertData(String input, String secret) {
    //hash得到密钥
    var key = md5.convert(const Utf8Encoder().convert(secret));
    //先将数据进行base64解码
    final data = base64Decode(input);
    //再进行AES-ECB解密
    BlockCipher cipher = ECBBlockCipher(AESEngine())
      ..init(false, KeyParameter(const Utf8Encoder().convert(key.toString())));
    var offset = 0;
    var paddedPlainText = Uint8List(data.length);
    while (offset < data.length) {
      offset += cipher.processBlock(data, offset, paddedPlainText, offset);
    }
    //将得到的数据进行Utf8解码
    var res = const Utf8Decoder().convert(paddedPlainText);
    //得到的数据在末尾有一些乱码
    int i = res.length - 1;
    for (; i >= 0; i--) {
      if (res[i] == '}' || res[i] == ']') {
        break;
      }
    }
    return res.substring(0, i + 1);
  }

  Future<void> init() async {
    loginFromAppdata();
  }

  Future<Res<dynamic>> getAppVersionCode() async {
    var dio = logDio(
        BaseOptions(
          headers: {
            ...getBaseHeaders(),
            "Accept-Encoding": "gzip",
            "user-agent": ua,
          },
        )
    );
    try {
      var res = await dio.get("$baseUrl/static/jmapp3apk/version.json");
      try {
        String version = res.data['version'];
        if (version.isNotEmpty) {
          return Res(version);
        } else {
          return const Res.error("No version code in response.");
        }
      } catch (e) {
        return Res(null, errorMessage: e.toString());
      }
    } catch (e) {
      if (kDebugMode) {
        print(e);
      }
      return Res(null, errorMessage: e.toString());
    }
  }


  Future<Res<JmDomainList>> fetchDomainListFromGitHub() async {
    try {
      await setNetworkProxy();
      final dio = logDio(BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
      ));
      final res = await dio.get(
        kJmDomainsListUrl,
        options: Options(responseType: ResponseType.plain),
      );
      final raw = res.data;
      final Map<String, dynamic> jsonData;
      if (raw is String) {
        jsonData = json.decode(raw) as Map<String, dynamic>;
      } else if (raw is Map<String, dynamic>) {
        jsonData = raw;
      } else if (raw is Map) {
        jsonData = Map<String, dynamic>.from(raw);
      } else {
        return const Res.error("Invalid JM domain list response");
      }

      final builtIn = <String>[];
      final seenAll = <String>{};
      final allDomains = <String>[];

      void addAllUnique(String domain) {
        final normalized = normalizeDomain(domain);
        if (normalized.isNotEmpty && seenAll.add(normalized)) {
          allDomains.add(normalized);
        }
      }

      for (final d in builtInDomains) {
        builtIn.add(d);
        addAllUnique(d);
      }
      final rawBuiltIn = jsonData['built_in'];
      if (rawBuiltIn is List) {
        for (final item in rawBuiltIn) {
          final normalized = normalizeDomain(item.toString());
          if (normalized.isNotEmpty && !builtIn.contains(normalized)) {
            builtIn.add(normalized);
          }
          addAllUnique(normalized);
        }
      }

      final groups = <JmDomainGroup>[];
      final rawCategories = jsonData['categories'];
      if (rawCategories is List) {
        for (final cat in rawCategories) {
          if (cat is! Map) continue;
          final key = cat['key']?.toString() ?? '';
          final label = cat['label']?.toString() ?? key;
          final rawDomains = cat['domains'];
          final catDomains = <String>[];
          final seenCat = <String>{};
          if (rawDomains is List) {
            for (final item in rawDomains) {
              final normalized = normalizeDomain(item.toString());
              if (normalized.isNotEmpty && seenCat.add(normalized)) {
                catDomains.add(normalized);
                addAllUnique(normalized);
              }
            }
          }
          if (catDomains.isNotEmpty) {
            groups.add(JmDomainGroup(
              key: key,
              label: label,
              domains: catDomains,
            ));
          }
        }
      }

      final rawFlat = jsonData['domains'];
      if (rawFlat is List) {
        for (final item in rawFlat) {
          addAllUnique(item.toString());
        }
      }

      final apiDomains = <String>[];
      final seenApi = <String>{};
      final rawApi = jsonData['api_domains'];
      if (rawApi is List) {
        for (final item in rawApi) {
          final normalized = normalizeDomain(item.toString());
          if (normalized.isNotEmpty &&
              !isLikelyWebOnlyDomain(normalized) &&
              seenApi.add(normalized)) {
            apiDomains.add(normalized);
          }
        }
      }
      if (apiDomains.isEmpty) {
        apiDomains.addAll(builtInApiDomains);
      }

      return Res(JmDomainList(
        builtIn: builtIn,
        groups: groups,
        allDomains: allDomains,
        apiDomains: apiDomains,
        updatedAt: jsonData['updated_at']?.toString(),
      ));
    } catch (e, s) {
      if (kDebugMode) {
        print(e);
      }
      LogManager.addLog(LogLevel.error, "Network", "Fetch JM domains failed: $e\n$s");
      return Res.error(e.toString());
    }
  }

  Future<Res<List<String>>> getApiDomains() async {
    final res = await fetchDomainListFromGitHub();
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    return Res(res.data.apiDomains);
  }

  static Future<int> probeApiDomain(String raw) async {
    try {
      final url = normalizeDomain(raw);
      final time = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final dio = Dio(getApiOptions(time, post: true));
      dio.options.validateStatus = (_) => true;
      final stopwatch = Stopwatch()..start();
      final res = await dio
          .post("$url/login", data: "&")
          .timeout(const Duration(seconds: 3));
      stopwatch.stop();
      if (res.statusCode != 200 && res.statusCode != 401) {
        return 9999;
      }
      return stopwatch.elapsedMilliseconds;
    } catch (_) {
      return 9999;
    }
  }

  Future<int?> selectDomain() async {
    final list = domains;
    if (list.isEmpty) return null;
    int time = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var dio = Dio(getApiOptions(time, post: true));
    dio.options.validateStatus = (status) => true;
    dio.options.connectTimeout = const Duration(seconds: 8);
    dio.options.receiveTimeout = const Duration(seconds: 8);

    final completer = Completer<int?>();
    bool passed = false;
    int finished = 0;

    final timer = Timer(const Duration(seconds: 8), () {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    });

    for (var i = 0; i < list.length; i++) {
      final url = normalizeDomain(list[i]);
      final index = i;
      () async {
        try {
          var res = await dio.post(
            "$url/login",
            data: "&",
          );

          if ((res.statusCode == 401 || res.statusCode == 200) && !passed) {
            passed = true;
            if (!completer.isCompleted) {
              completer.complete(index);
            }
          }
        } catch (e) {
          if (kDebugMode) {
            LogManager.addLog(LogLevel.error, "Network", "$e");
          }
        } finally {
          finished++;
          if (finished >= list.length && !completer.isCompleted) {
            completer.complete(null);
          }
        }
      }();
    }

    final result = await completer.future;
    timer.cancel();
    return result;
  }

  ///get请求, 返回Json数据中的data
  Future<Res<dynamic>> get(String url,
      {Map<String, String>? header,
      CacheExpiredTime expiredTime = CacheExpiredTime.long,
      bool isRetry = false}) async {
    while (_performingLogin) {
      await Future.delayed(const Duration(milliseconds: 100));
    }

    int time = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var dio = CachedNetwork();
    var options = getApiOptions(time);
    options.validateStatus = (i) => i == 200 || i == 401;
    try {
      var res = await dio.getJm(url, options, time,
          cookieJar: cookieJar, expiredTime: CacheExpiredTime.no);
      if (res.statusCode == 401) {
        var message =
            const JsonDecoder().convert(res.data)["errorMsg"] ?? "Error";
        if (message == "請先登入會員" && jm.isLogin && !isRetry) {
          var res = await jm.reLogin();
          if (res) {
            return get(
              url,
              header: header,
              expiredTime: expiredTime,
              isRetry: true,
            );
          }
        }
        return Res(null, errorMessage: message);
      }

      final data = const JsonDecoder().convert(res.data);

      return Res<dynamic>(data);
    } on DioException catch (e) {
      if (kDebugMode) {
        print(e);
      }
      if (e.type != DioExceptionType.unknown) {
        return Res<String>(null, errorMessage: e.message ?? "Network Error");
      } else {
        final lines = e.toString().split("\n");
        return Res<String>(null,
            errorMessage: lines.length > 1 ? lines[1] : lines.first);
      }
    } catch (e, s) {
      if (kDebugMode) {
        print(e);
      }
      LogManager.addLog(LogLevel.error, "Network", "$e\n$s");
      return Res<String>(null, errorMessage: e.toString());
    }
  }

  /// post请求
  Future<Res<dynamic>> post(String url, String data,
      {bool isRetry = false}) async {
    try {
      await setNetworkProxy();
      int time = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      var dio = logDio(getApiOptions(time, post: true));
      dio.interceptors.add(CookieManager(cookieJar));
      var res = await dio.post(url,
          options: Options(validateStatus: (i) => i == 200 || i == 401),
          data: data);
      final rawBytes = res.data is Uint8List
          ? res.data as Uint8List
          : Uint8List.fromList(utf8.encode(res.data?.toString() ?? ''));
      final decodedBytes = _decodeJmResponseBytes(rawBytes, res.headers);
      final bodyStr = const Utf8Decoder(allowMalformed: true).convert(decodedBytes);
      final bodyJson = const JsonDecoder().convert(bodyStr);
      if (res.statusCode == 401) {
        final message = bodyJson is Map
            ? (bodyJson["errorMsg"]?.toString() ?? "Unknown Error")
            : "Unknown Error";
        if (message == "請先登入會員" &&
            !isRetry &&
            !url.endsWith('/login') &&
            jm.isLogin) {
          final relogged = await jm.reLogin();
          if (relogged) {
            return await post(url, data, isRetry: true);
          }
        }
        return Res(null, errorMessage: message);
      }
      final payload = bodyJson is Map ? bodyJson["data"] : null;
      if (payload is! String || payload.isEmpty) {
        if (bodyJson is Map && bodyJson["errorMsg"] != null) {
          return Res.error(bodyJson["errorMsg"].toString());
        }
        return const Res.error("Empty data");
      }
      var resData = convertData(payload, "$time$kJmSecret");
      return Res<dynamic>(const JsonDecoder().convert(resData));
    } on DioException catch (e) {
      if (kDebugMode) {
        print(e);
      }
      if (e.type != DioExceptionType.unknown) {
        return const Res.error("Network Error");
      } else {
        return Res.error(e.toString());
      }
    } catch (e, s) {
      if (kDebugMode) {
        print(e);
      }
      LogManager.addLog(LogLevel.error, "Network", "$e\n$s");
      return Res.error(e.toString());
    }
  }

  Future<void> updateImgUrl(int index, {bool isRetry = false}) async {
    try {
      var res = await get(
        "$baseUrl/setting?app_img_shunt=$index",
        isRetry: isRetry,
      );
      if (res.error || res.data is! Map) return;
      var url = res.data["img_host"];
      if (url is! String || url.isEmpty) return;
      appdata.settings[86] = url;
      appdata.updateSettings();
      LogManager.addLog(LogLevel.info, "Network", "Updated JM Image URL: $url");
    } on DioException catch (e) {
      if (kDebugMode) {
        print(e);
      }
    } catch (e, s) {
      if (kDebugMode) {
        print(e);
      }
      LogManager.addLog(LogLevel.error, "Network", "$e\n$s");
    }
  }

  ///获取主页
  Future<Res<HomePageData>> getHomePage() async {
    var res = await get("$baseUrl/promote?$baseData&page=0",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var data = HomePageData([]);
      for (var item in res.data) {
        var comics = <JmComicBrief>[];
        for (var comic in item["content"]) {
          try {
            var categories = <ComicCategoryInfo>[];
            if (comic["category"]["id"] != null &&
                comic["category"]["title"] != null) {
              categories.add(ComicCategoryInfo(
                  comic["category"]["id"], comic["category"]["title"]));
            }
            if (comic["category_sub"]["id"] != null &&
                comic["category_sub"]["title"] != null) {
              categories.add(ComicCategoryInfo(
                  comic["category_sub"]["id"], comic["category_sub"]["title"]));
            }
            comics.add(JmComicBrief(comic["id"], comic["author"], comic["name"],
                comic["description"] ?? "", categories,
                pages: null));
          } catch (e) {
            continue;
          }
        }
        String type = item["type"];
        String id = item["id"].toString();
        if (type == "category_id") {
          id = item["slug"];
        }
        data.items
            .add(HomePageItem(item["title"], id, comics, type != "promote"));
      }
      return Res(data);
    } catch (e, s) {
      if (kDebugMode) {
        print(e);
      }
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<PromoteList>> getPromoteList(String id) async {
    var res = await get("$baseUrl/promote_list?$baseData&id=$id&page=0",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var list = PromoteList(id, []);
      Object total = res.data["total"];
      if (total is String) {
        total = int.parse(total);
      }
      list.total = total as int;
      for (var comic in (res.data["list"])) {
        var categories = <ComicCategoryInfo>[];
        if (comic["category"]["id"] != null &&
            comic["category"]["title"] != null) {
          categories.add(ComicCategoryInfo(
              comic["category"]["id"], comic["category"]["title"]));
        }
        if (comic["category_sub"]["id"] != null &&
            comic["category_sub"]["title"] != null) {
          categories.add(ComicCategoryInfo(
              comic["category_sub"]["id"], comic["category_sub"]["title"]));
        }
        try {
          list.comics.add(JmComicBrief(comic["id"], comic["author"],
              comic["name"], comic["description"] ?? "", categories,
              pages: null));
        } catch (e) {
          //忽略
        }
        list.loaded++;
      }
      list.page++;
      return Res(list);
    } catch (e, s) {
      if (kDebugMode) {
        print(e);
      }
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<void> loadMorePromoteListComics(PromoteList list) async {
    if (list.loaded >= list.total) {
      return;
    }
    var res = await get(
        "$baseUrl/promote_list?$baseData&id=${list.id}&page=${list.page}",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return;
    }
    try {
      for (var comic in (res.data["list"])) {
        var categories = <ComicCategoryInfo>[];
        if (comic["category"]["id"] != null &&
            comic["category"]["title"] != null) {
          categories.add(ComicCategoryInfo(
              comic["category"]["id"], comic["category"]["title"]));
        }
        if (comic["category_sub"]["id"] != null &&
            comic["category_sub"]["title"] != null) {
          categories.add(ComicCategoryInfo(
              comic["category_sub"]["id"], comic["category_sub"]["title"]));
        }
        try {
          list.comics.add(JmComicBrief(comic["id"], comic["author"],
              comic["name"], comic["description"] ?? "", categories,
              pages: null));
        } catch (e) {
          //忽视
        }
        list.loaded++;
      }
      list.page++;
      return;
    } catch (e, s) {
      if (kDebugMode) {
        print(e);
      }
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return;
    }
  }

  Future<Res<List<JmComicBrief>>> getLatest(int page) async {
    var res = await get("$baseUrl/latest?$baseData&page=$page",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var comics = <JmComicBrief>[];
      for (var comic in (res.data)) {
        try {
          var categories = <ComicCategoryInfo>[];
          if (comic["category"]["id"] != null &&
              comic["category"]["title"] != null) {
            categories.add(ComicCategoryInfo(
                comic["category"]["id"], comic["category"]["title"]));
          }
          if (comic["category_sub"]["id"] != null &&
              comic["category_sub"]["title"] != null) {
            categories.add(ComicCategoryInfo(
                comic["category_sub"]["id"], comic["category_sub"]["title"]));
          }
          comics.add(JmComicBrief(comic["id"], comic["author"], comic["name"],
              comic["description"] ?? "", categories,
              pages: null));
        } catch (e) {
          continue;
        }
      }
      return Res(comics, subData: 99999);
    } catch (e, s) {
      if (kDebugMode) {
        print(e);
      }
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  ///获取热搜词
  Future<Res<bool>> getHotTags() async {
    var res = await get("$baseUrl/hot_tags?$baseData",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    hotTags.clear();
    for (var s in res.data) {
      hotTags.add(s);
    }
    return const Res(true);
  }

  Future<Res<List<JmComicBrief>>> searchNew(
      String keyword, int page, ComicsOrder order) async {
    keyword = keyword.trim();
    keyword = keyword.replaceAll('  ', ' ');
    keyword = Uri.encodeComponent(keyword);
    keyword = keyword.replaceAll('%20', '+');
    Res res;
    if (page != 1) {
      res = await get(
          "$baseUrl/search?&search_query=$keyword&o=$order&page=$page",
          expiredTime: CacheExpiredTime.no);
    } else {
      res = await get("$baseUrl/search?&search_query=$keyword&o=$order",
          expiredTime: CacheExpiredTime.no);
    }
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var comics = <JmComicBrief>[];
      for (var comic in (res.data["content"])) {
        try {
          var categories = <ComicCategoryInfo>[];
          if (comic["category"]["id"] != null &&
              comic["category"]["title"] != null) {
            categories.add(ComicCategoryInfo(
                comic["category"]["id"], comic["category"]["title"]));
          }
          if (comic["category_sub"]["id"] != null &&
              comic["category_sub"]["title"] != null) {
            categories.add(ComicCategoryInfo(
                comic["category_sub"]["id"], comic["category_sub"]["title"]));
          }
          comics.add(JmComicBrief(comic["id"], comic["author"], comic["name"],
              comic["description"] ?? "", categories,
              pages: null));
        } catch (e) {
          continue;
        }
      }
      Future.delayed(const Duration(microseconds: 500), () {
        try {
          StateController.find<PreSearchController>().update();
        } catch (e) {
          //跳过
        }
      });
      Object total = res.data["total"];
      if (total is String) {
        total = int.parse(total);
      }
      return Res(comics,
          subData: comics.isEmpty
              ? 0
              : ((total as int) / res.data["content"].length).ceil());
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      Future.delayed(const Duration(microseconds: 500),
          () => StateController.find<PreSearchController>().update());
      return Res(null, errorMessage: e.toString());
    }
  }

  ///获取分类信息
  Future<Res<List<Category>>> getCategories() async {
    var res = await get("$baseUrl/categories?$baseData");
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var categories = <Category>[];
      for (var c in res.data["categories"]) {
        var subCategories = <SubCategory>[];
        for (var sc in c["sub_categories"] ?? []) {
          subCategories.add(SubCategory(sc["CID"], sc["name"], sc["slug"]));
        }
        categories.add(Category(c["name"], c["slug"], subCategories));
      }
      return Res(categories);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<List<JmComicBrief>>> getCategoryComics(
      String category, ComicsOrder order, int page) async {
    var res = await get(
        "$baseUrl/categories/filter?$baseData&o=$order&c=${Uri.encodeComponent(category)}&page=$page",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var comics = <JmComicBrief>[];
      for (var comic in (res.data["content"])) {
        try {
          var categories = <ComicCategoryInfo>[];
          if (comic["category"]["id"] != null &&
              comic["category"]["title"] != null) {
            categories.add(ComicCategoryInfo(
                comic["category"]["id"], comic["category"]["title"]));
          }
          if (comic["category_sub"]["id"] != null &&
              comic["category_sub"]["title"] != null) {
            categories.add(ComicCategoryInfo(
                comic["category_sub"]["id"], comic["category_sub"]["title"]));
          }
          comics.add(JmComicBrief(comic["id"], comic["author"], comic["name"],
             comic["description"] ?? "", categories,
              pages: null));
        } catch (e) {
          continue;
        }
      }
      Object total = res.data["total"];
      if (total is String) {
        total = int.parse(total);
      }
      var current = res.data["content"].length;
      var pagesCount = 1;
      if (current != 0) {
        pagesCount = ((total as int) / current).ceil();
      }
      return Res(comics, subData: pagesCount);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<JmComicInfo>> getComicInfo(String id) async {
    var res = await get("$baseUrl/album?id=$id",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      if (res.errorMessage!.contains("Empty data")) {
        throw Exception("漫畫不存在: id = $id");
      }
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var author = <String>[];
      for (var s in res.data["author"] ?? "未知") {
        author.add(s);
      }
      var series = <int, String>{};
      var epNames = <String>[];
      int sort = 1;
      for (var s in res.data["series"] ?? []) {
        series[sort] = s["id"];
        sort++;
        var name = s["name"] as String;
        if (name.isEmpty) {
          name = "第${s["sort"]}話";
        }
        epNames.add(name);
      }
      var tags = <String>[];
      for (var s in res.data["tags"] ?? []) {
        tags.add(s);
      }
      var works = <String>[];
      for (var s in res.data["works"] ?? []) {
        works.add(s);
      }
      var actors = <String>[];
      for (var s in res.data["actors"] ?? []) {
        actors.add(s);
      }
      var related = <JmComicBrief>[];
      for (var c in res.data["related_list"] ?? []) {
        related.add(JmComicBrief(c["id"], c["author"] ?? "Unknown",
             c["name"] ?? "Unknown", c["description"] ?? "None", [],
            pages: null));
      }
      return Res(JmComicInfo(
          res.data["name"] ?? "未知",
          id,
          author,
          res.data["description"] ?? "无",
          int.parse(res.data["likes"] ?? "0"),
          int.parse(res.data["total_views"] ?? "0"),
          series,
          tags,
          works,
          actors,
          related,
          res.data["liked"] ?? false,
          res.data["is_favorite"] ?? false,
          int.parse(res.data["comment_total"] ?? "0"),
          epNames));
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<bool>> login(String account, String pwd) async {

    if (appdata.settings[15] == "1") {
      var i = await selectDomain();
      if (i != null) {
        appdata.settings[17] = i.toString();
        LogManager.addLog(LogLevel.info, "Network", "Selected JM API Stream ${i + 1}: ${domains[i]}");
      }
    }
    _performingLogin = true;
    bool loginOk = false;
    try {
      var res = await post("$baseUrl/login",
          "username=${Uri.encodeComponent(account)}&password=${Uri.encodeComponent(pwd)}");
      if (res.error) {
        return Res(null, errorMessage: res.errorMessage);
      }
      jm.data['name'] = res.data['username'];
      jm.data['id'] = res.data['uid'];
      jm.data['uid'] = res.data['uid'];
      loginOk = true;
      await jm.saveData();
      appdata.writeData();
      return const Res(true);
    } finally {
      _performingLogin = false;
      if (loginOk) {
        await updateImgUrl(int.parse(appdata.settings[37]) + 1, isRetry: true);
        if (appdata.settings[88] == "1") {
          var chkRes = await dailyChk(isRetry: true);
          LogManager.addLog(
              chkRes.error ? LogLevel.error : LogLevel.info,
              "Network",
              chkRes.error
                  ? "JM auto check-in failed\n${chkRes.errorMessage}"
                  : "JM auto check-in succeed\n${chkRes.subData}"
          );
        }
      }
    }
  }

  /// 使用储存的数据进行登录
  Future<Res<bool>> loginFromAppdata() async {
    var res = await jm.reLogin();
    return res ? const Res(true) : const Res.error("error");
  }

  Future<void> logout() async {
    await cookieJar.deleteAll();
  }

  Future<void> likeComic(String id) async {
    await post("$baseUrl/like", "id=$id&$baseData");
  }

  ///创建收藏夹
  Future<Res<bool>> createFolder(String name) async {
    var res = await post(
        "$baseUrl/favorite_folder", "type=add&folder_name=$name&$baseData");
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    } else {
      return const Res(true);
    }
  }

  Future<Res<List<JmComicBrief>>> getFolderComicsPage(
      String id, int page) async {
    ComicsOrder order =
        appdata.settings[42] == "0" ? ComicsOrder.latest : ComicsOrder.update;
    var res = await get(
        "$baseUrl/favorite?$baseData&page=$page&folder_id=$id&o=$order",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var comics = <JmComicBrief>[];
      for (var comic in (res.data["list"])) {
        var categories = <ComicCategoryInfo>[];
        if (comic["category"]["id"] != null &&
            comic["category"]["title"] != null) {
          categories.add(ComicCategoryInfo(
              comic["category"]["id"], comic["category"]["title"]));
        }
        if (comic["category_sub"]["id"] != null &&
            comic["category_sub"]["title"] != null) {
          categories.add(ComicCategoryInfo(
              comic["category_sub"]["id"], comic["category_sub"]["title"]));
        }
        comics.add(JmComicBrief(comic["id"], comic["author"], comic["name"],
            comic["description"] ?? "", categories,
            pages: null));
      }
      Object total = res.data["total"];
      if (total is String) {
        total = int.parse(total);
      }
      int pages;
      if (comics.isNotEmpty) {
        pages = ((total as int) / comics.length).ceil();
      } else {
        pages = 0;
      }
      return Res(comics, subData: pages);
    } catch (e, s) {
      if (kDebugMode) {
        print(e);
      }
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  ///获取收藏夹
  Future<Res<Map<String, String>>> getFolders() async {
    var res = await get("$baseUrl/favorite?$baseData",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var folders = <String, String>{};
      for (var folder in res.data["folder_list"]) {
        folders[folder["FID"]] = folder["name"];
      }
      return Res(folders);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  ///移动漫画至指定的收藏夹
  Future<Res<bool>> moveToFolder(String comicId, String folderId) async {
    var res = await post("$baseUrl/favorite_folder",
        "type=move&folder_id=$folderId&aid=$comicId&$baseData");
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    } else {
      return const Res(true);
    }
  }

  ///收藏漫画, 如果folder为null, 则为取消收藏
  Future<Res<bool>> favorite(String id, String? folder) async {
    try {
      if (folder != null) {
        var res = await post("$baseUrl/favorite", "aid=$id&$baseData");
        if (res.data["type"] != "add") {
          res = await post("$baseUrl/favorite", "aid=$id&$baseData");
        }
        Res res2 = const Res(true);
        if (folder != "0") {
          res2 = await moveToFolder(id, folder);
        }
        if (res.error || res2.error) {
          return Res(null, errorMessage: res.errorMessage);
        } else {
          return const Res(true);
        }
      } else {
        var res = await post("$baseUrl/favorite", "aid=$id&$baseData");
        if (res.data["type"] == "add") {
          res = await post("$baseUrl/favorite", "aid=$id&$baseData");
        }
        return const Res(false);
      }
    } catch (e) {
      return Res(null, errorMessage: e.toString());
    }
  }

  ///获取漫画图片
  Future<Res<List<String>>> getChapter(String id) async {
    var res = await get("$baseUrl/chapter?&id=$id");
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var images = <String>[];
      for (var s in res.data["images"]) {
        images.add(getJmImageUrl(s, id));
      }
      return Res(images);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  ///获取scramble
  ///
  /// 此函数未使用, 因为似乎所有漫画的scramble都一样
  Future<String?> getScramble(String id) async {
    var dio = Dio(
        getApiOptions(DateTime.now().millisecondsSinceEpoch ~/ 1000, byte: false))
      ..interceptors.add(LogInterceptor());
    dio.interceptors.add(CookieManager(cookieJar));
    var res = await dio.get(
        "$baseUrl/chapter_view_template?id=$id&mode=vertical&page=0&app_ima_shunt=NaN&express=off");
    var exp = RegExp(r"(?<=var scramble_id = )\w+");
    return exp.firstMatch(res.data)!.group(0);
  }

  /// 获取评论, 获取章节评论需要mode = all
  Future<Res<List<Comment>>> getComment(String id, int page,
      [String mode = "manhua"]) async {
    var res = await get("$baseUrl/forum?mode=$mode&aid=$id&page=$page",
        expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      String parseContent(String input) {
        var fragment = parseFragment(input);
        return fragment.querySelector("div")?.text ?? "";
      }

      var comments = <Comment>[];
      for (var c in res.data["list"]) {
        var reply = <Comment>[];
        for (var r in c["replys"] ?? []) {
          reply.add(Comment(r["CID"], getJmAvatarUrl(r["photo"]), r["username"],
              r["addtime"], parseContent(r["content"]), []));
        }
        comments.add(Comment(c["CID"], getJmAvatarUrl(c["photo"]),
            c["username"], c["addtime"], parseContent(c["content"]), reply));
      }
      return Res(
        comments,
        subData: res.data["total"] is int
            ? res.data["total"]
            : (int.tryParse(res.data["total"]) ?? 1),
      );
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<bool>> deleteFolder(String id) async {
    var res = await post(
        "$baseUrl/favorite_folder", "type=del&folder_id=$id&$baseData");
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    } else {
      if (res.data["code"] == 400) {
        return Res(null, errorMessage: res.data["msg"]);
      }
      return const Res(true);
    }
  }

  ///获取每周必看列表
  ///
  /// 返回Map, 键为ID, 值为名称
  Future<Res<Map<String, String>>> getWeekRecommendation() async {
    var res =
        await get("$baseUrl/week?$baseData", expiredTime: CacheExpiredTime.no);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage!);
    }
    try {
      Map<String, String> categories = {};
      for (var c in res.data["categories"]) {
        categories[c["id"]] = c["time"];
      }
      return Res(categories);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  ///获取单个每周必看中的漫画
  ///
  /// 不需要传递page变量, 因为只有一页
  Future<Res<List<JmComicBrief>>> getWeekRecommendationComics(
      String id, WeekRecommendationType type) async {
    var res = await get("$baseUrl/week/filter?$baseData&id=$id&page=0$type");
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage!);
    }
    try {
      var comics = <JmComicBrief>[];
      for (var comic in (res.data["list"])) {
        var categories = <ComicCategoryInfo>[];
        if (comic["category"]["id"] != null &&
            comic["category"]["title"] != null) {
          categories.add(ComicCategoryInfo(
              comic["category"]["id"], comic["category"]["title"]));
        }
        if (comic["category_sub"]["id"] != null &&
            comic["category_sub"]["title"] != null) {
          categories.add(ComicCategoryInfo(
              comic["category_sub"]["id"], comic["category_sub"]["title"]));
        }
        comics.add(JmComicBrief(comic["id"], comic["author"], comic["name"],
            comic["description"] ?? "", categories,
            pages: null));
      }
      return Res(comics);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analysis", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<dynamic>> comment(String aid, String content) async {
    var res = await post("$baseUrl/comment",
        "comment=${Uri.encodeComponent(content)}&status=undefined&aid=$aid&$baseData");
    if (res.error) {
      return res;
    } else {
      return Res(res.data["msg"]);
    }
  }

  Future<Res<bool>> dailyChk({bool isRetry = false}) async {
    try {
      final uid = jm.data['id']?.toString() ?? jm.data['uid']?.toString() ?? '';
      if (uid.isEmpty) {
        return const Res.error("无效的用户ID，请先登录");
      }
      final checkRes = await get(
        "$baseUrl/daily?user_id=$uid",
        isRetry: isRetry,
      );
      if (checkRes.error) {
        return Res.error(checkRes.errorMessage ?? "获取签到信息失败");
      }
      final dailyData = checkRes.data;
      final dailyId = dailyData is Map ? dailyData['daily_id'] : null;
      if (dailyId == null) {
        return const Res.error("无效的签到ID，签到失败");
      }
      final res = await post(
        "$baseUrl/daily_chk",
        "user_id=$uid&daily_id=$dailyId&",
        isRetry: isRetry,
      );
      if (res.error) {
        if (!isRetry &&
            res.errorMessage == "Empty data" &&
            !_performingLogin &&
            jm.data['account'] is List) {
          final relogged = await jm.reLogin();
          if (relogged) {
            return await dailyChk(isRetry: true);
          }
        }
        return Res.error(res.errorMessage ?? "签到失败");
      }
      final msg = res.data is Map ? res.data['msg']?.toString() ?? '' : '';
      if (msg.isEmpty) {
        return const Res.error("签到结果无效，签到失败");
      }
      if (msg.startsWith("今天") ||
          msg.contains("Jcoin") ||
          msg.contains("EXP") ||
          msg.contains("已簽到") ||
          msg.contains("已經簽到") ||
          msg.contains("已签到") ||
          msg.contains("已经签到")) {
        jm.data['lastCheckInDate'] =
            "${DateTime.now().year}/${DateTime.now().month}/${DateTime.now().day}";
        await jm.saveData();
        return Res(true, subData: msg);
      }
      return Res.error(msg);
    } catch (e) {
      return Res.error(e.toString());
    }
  }
}

///禁漫漫画排序模式
enum ComicsOrder {
  ///最新
  latest("mr"),

  ///总排行, 或者最多点击
  totalRanking("mv"),

  ///月排行, 仅分类中
  monthRanking("mv_m"),

  ///周排行, 仅分类中
  weekRanking("mv_w"),

  ///日排行, 仅分类中
  dayRanking("mv_t"),

  ///最多图片
  maxPictures("mp"),

  ///最多喜欢
  maxLikes("tf"),

  /// 最新更新(收藏夹)
  update("mp");

  @override
  String toString() => value;

  final String value;

  const ComicsOrder(this.value);

  static ComicsOrder fromValue(String value) {
    for (var v in ComicsOrder.values) {
      if (v.value == value) return v;
    }
    throw UnimplementedError();
  }
}

///每周必看的类型
enum WeekRecommendationType {
  korean("&type=hanman"),
  manga("&type=manga"),
  another("&type=another");

  const WeekRecommendationType(this.value);

  final String value;

  @override
  String toString() => value;
}

var jmNetwork = JmNetwork();
