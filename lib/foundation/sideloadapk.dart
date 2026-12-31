const int kDisclaimerVersion = 1;
const String kDisclaimerDate = '2026-12-31';
const String kDisclaimerTitle = '安装APK方法';

// Bump the version and update this summary for material agreement changes.
const kDisclaimerChanges = [
  '第三方内容、扩展及服务的责任边界',
  '软件风险、担保排除与责任限制',
  '隐私、同步及翻译的独立选择', 
];

/// Titles and paragraphs are translation keys with English fallback.
const List<(String, List<String>)> kDisclaimerSections = [
  (
    "安装方法",
    [
      "1.开启开发者模式：进入「设定」->「系统」->「开发者模式」，寻找并开启「允许未验证套件（Allow Unverified Packages）」选项。",
      "2.安全验证与重启：须通过防诈胁迫检查，系统会主动确认用家是否正在通话中，或疑似受到社交工程引导。",
      "3.身份验证：输入 PIN 码或密码验证身份，并重启手机。",
      "4.强制等待 24 小时：完成重启后，系统会启动 24 小时安全延迟时间，期间无法立即安装。",
      "5.再次确认授权：待 24 小时过后，需重新进入选单，选择「暂时开启（7 天）」或「永久开启（Turn on indefinitely）」，才可正式完成安装。",
      "6.一次性解锁：完成一次完整验证后，不用每次都等 24 小时，亦可在开发者模式调整相关开关。",
      "7.ADB 命令不受限制：用户可透过电脑使用 ADB (Android Debug Bridge) 指令进行安装，将完全不受 24 小时冷却期影响。",
      "8.官方管道不受影响：经由 Google Play 及三星、OPPO、小米等官方认证商店下载完全不受影响。 （包括 Galaxy Store、Honor App Market、Oppo App Market、V-Appstore、GetApps、Palm Store）",
    ],
  ),
  (
    "请注意",
    [
      "在某地区的银行APP最新安全防护机制中，「开启开发者模式（Developer Options）」或「USB 侦错（USB Debugging）」已经被列为高度风险行为",
      "因此，为了完成 Android 17 的 24 小时侧载解锁而开启开发者模式，会为您的银行 App 带来以下影响与操作限制",
      "银行 App 的直接连锁反应强制阻挡登入：当您在 Android 系统中启用「开发者模式」后，绝大多数某地区银行 App在启动时会进行安全扫描"
      "一旦侦测到此开发者模式处于「开启」状态，App 会立刻弹出安全警告并强制闪退或拒绝进入登入画面部分功能受限（如无法转帐）"
      "少数银行 App 虽允许您登入查看余额，但当您尝试使用转帐、 或修改帐户资料等高风险交易时，系统会因为检测到开发者环境而直接中断交易。",
    ],
  ),
  (
    "Android 17 机制与银行的「两难局面」",
    [
      "验证的 24 小时内无法使用银行 App,由于 Android 17 的完整验证流程要求您维持开发者模式并等待 24 小时"
      "这意味着在这 24 小时的冷却期内，您手机上的某地区银行 App 基本上是处于「半瘫痪」或「无法登入」的状态"
      "「一次性解锁」后的关键操作：好消息是，Google 提到这项设定在「成功解锁一次」后就可以在系统内永久允许"
      "因此，最完美的解决操作是："
      "忍受 24 小时 ──> 成功完成首次解锁 ──> 立刻去系统设定将「开发者模式」彻底关闭（Turn Off）。"
      "只要您关闭了开发者选项，银行 App 就会恢复正常",
    ],
  ),
];
