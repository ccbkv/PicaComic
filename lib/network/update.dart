import 'package:dio/dio.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/network/app_dio.dart';

String? _updateInfo;

bool get _useCodeberg =>
    appdata.settings.length > 105 && appdata.settings[105] == "1";

const _githubComicSourceRepositoryUrl =
    "https://raw.githubusercontent.com/ccbkv/pica_configs/refs/heads/master/";
const _codebergComicSourceRepositoryUrl =
    "https://codeberg.org/ccbkv/pica_configs/raw/branch/master/";

String get kProjectRepoUrl => _useCodeberg
    ? "https://codeberg.org/ccbkv/PicaComic"
    : "https://github.com/ccbkv/PicaComic";
String get kProjectIssuesUrl => "$kProjectRepoUrl/issues";
String get kProjectReleasesApiUrl => _useCodeberg
    ? "https://codeberg.org/api/v1/repos/ccbkv/PicaComic/releases"
    : "https://api.github.com/repos/ccbkv/PicaComic/releases";
String get kProjectLatestReleaseApiUrl => "$kProjectReleasesApiUrl/latest";
String get kProjectLatestReleaseUrl => "$kProjectRepoUrl/releases/latest";
String get kComicSourceRepositoryUrl => _useCodeberg
    ? _codebergComicSourceRepositoryUrl
    : _githubComicSourceRepositoryUrl;
String get kComicSourceHelpUrl => _useCodeberg
    ? "$kProjectRepoUrl/src/branch/master/doc/comic_source.md"
    : "$kProjectRepoUrl/blob/master/doc/comic_source.md";
String get kHtApiListUrl => _useCodeberg
    ? "https://codeberg.org/ccbkv/PicaComicapitxt/raw/branch/main/htmanga_api_list.txt"
    : "https://raw.githubusercontent.com/ccbkv/PicaComicapitxt/refs/heads/main/htmanga_api_list.txt";
String get kGroupUrl => _useCodeberg
    ? "https://codeberg.org/ccbkv/PicaComicapitxt/raw/branch/main/group"
    : "https://raw.githubusercontent.com/ccbkv/PicaComicapitxt/refs/heads/main/group";

String get kJmDomainsListUrl => _useCodeberg
    ? "https://codeberg.org/ccbkv/pica_configs/raw/branch/master/jm_domains.json"
    : "https://raw.githubusercontent.com/ccbkv/pica_configs/refs/heads/master/jm_domains.json";

String resolveComicSourceUrl(String url) {
  if (_useCodeberg && url.startsWith(_githubComicSourceRepositoryUrl)) {
    return url.replaceFirst(
        _githubComicSourceRepositoryUrl, _codebergComicSourceRepositoryUrl);
  }
  if (!_useCodeberg && url.startsWith(_codebergComicSourceRepositoryUrl)) {
    return url.replaceFirst(
        _codebergComicSourceRepositoryUrl, _githubComicSourceRepositoryUrl);
  }
  return url;
}

Future<String> getLatestVersion() async {
  var dio = logDio();
  var res = await dio.get(kProjectLatestReleaseApiUrl);
  _updateInfo = res.data["body"];
  return (res.data["tag_name"] as String).replaceFirst("v", "");
}

Future<bool?> checkUpdate() async {
  try {
    var version = appVersion;
    var res = await getLatestVersion();
    return compareSemVer(res, version);
  } catch (e) {
    return null;
  }
}

bool compareSemVer(String ver1, String ver2) {
  ver1 = ver1.replaceFirst("-", ".");
  ver2 = ver2.replaceFirst("-", ".");
  List<String> v1 = ver1.split('.');
  List<String> v2 = ver2.split('.');

  for (int i = 0; i < 3; i++) {
    int num1 = int.parse(v1[i]);
    int num2 = int.parse(v2[i]);

    if (num1 > num2) {
      return true;
    } else if (num1 < num2) {
      return false;
    }
  }

  var v14 = v1.elementAtOrNull(3);
  var v24 = v2.elementAtOrNull(3);

  if (v14 != v24) {
    if (v14 == null && v24 != "hotfix") {
      return true;
    } else if (v14 == null) {
      return false;
    }
    if (v24 == null) {
      if (v14 == "hotfix") {
        return true;
      }
      return false;
    }
    return v14.compareTo(v24) > 0;
  }

  return false;
}

Future<String?> getUpdatesInfo() async {
  if (_updateInfo == null) return null;
  _updateInfo!.replaceAll('\r\n', '\n');
  var lines = _updateInfo!.split("\n");
  if (lines.length > 5) {
    lines.add("...");
    return lines.sublist(5).join("\n");
  }
  return _updateInfo;
}

Future<String> getDownloadUrl() async {
  return kProjectLatestReleaseUrl;
}
