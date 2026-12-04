/// 应用商店渠道定义。
enum StoreStatusStrategy { api, scrape, none }

enum StoreSubmitStrategy { apkgo, asc, none }

class StoreChannel {
  const StoreChannel({
    required this.id,
    required this.name,
    required this.platform,
    required this.statusStrategy,
    required this.submitStrategy,
    required this.consoleUrl,
    required this.statusUrl,
    this.apkgoStore = '',
    this.jenkinsChannel = '',
    this.scrapeFallback = false,
    this.keywordsReviewing = const ['审核中', '待审核'],
    this.keywordsReleased = const ['已上架', '已发布', '上架'],
    this.keywordsRejected = const ['未通过', '审核不通过', '驳回', '拒绝'],
    // 避免把审核中页面上的「撤销审核」按钮文案误判为已撤回。
    this.keywordsWithdrawn = const [
      '已撤回',
      '已撤销',
      '撤回成功',
      '撤销成功',
      '开发者申请撤销',
      '开发者撤销',
      '开发者申请撤销审核',
    ],
  });

  final String id;
  final String name;
  final String platform; // ios | android
  final StoreStatusStrategy statusStrategy;
  final StoreSubmitStrategy submitStrategy;
  final String consoleUrl;
  final String statusUrl;
  final String apkgoStore;
  final String jenkinsChannel;
  final bool scrapeFallback;
  final List<String> keywordsReviewing;
  final List<String> keywordsReleased;
  final List<String> keywordsRejected;
  final List<String> keywordsWithdrawn;

  bool get isAndroid => platform == 'android';
  bool get isIos => platform == 'ios';

  /// 是否支持「审核查询」页批量查状态（提审能力见 [submitStrategy]）。
  bool get supportsAuditQuery =>
      statusStrategy != StoreStatusStrategy.none;

  /// 审核/提审流程里需要持久化 WebView 登录态的渠道（会话可能过期）。
  bool get needsBrowserLogin =>
      statusStrategy == StoreStatusStrategy.scrape || scrapeFallback;
}

/// 与业务清单对齐的默认渠道。
const kStoreChannels = <StoreChannel>[
  StoreChannel(
    id: 'appstore',
    name: 'App Store',
    platform: 'ios',
    statusStrategy: StoreStatusStrategy.api,
    submitStrategy: StoreSubmitStrategy.asc,
    consoleUrl: 'https://appstoreconnect.apple.com/',
    statusUrl:
        'https://appstoreconnect.apple.com/apps/6446107103/distribution/ratings/ios',
  ),
  StoreChannel(
    id: 'tencent',
    name: '腾讯应用宝',
    platform: 'android',
    statusStrategy: StoreStatusStrategy.api,
    submitStrategy: StoreSubmitStrategy.apkgo,
    apkgoStore: 'tencent',
    jenkinsChannel: 'Tencent',
    consoleUrl: 'https://app.open.qq.com/',
    statusUrl:
        'https://app.open.qq.com/p/basic/distribution/update/info?appId=1112238189',
  ),
  StoreChannel(
    id: 'huawei',
    name: '华为',
    platform: 'android',
    statusStrategy: StoreStatusStrategy.api,
    submitStrategy: StoreSubmitStrategy.apkgo,
    apkgoStore: 'huawei',
    jenkinsChannel: 'Huawei',
    consoleUrl:
        'https://developer.huawei.com/consumer/cn/service/josp/agc/index.html',
    statusUrl:
        'https://developer.huawei.com/consumer/cn/service/josp/agc/index.html#/myApp/111635401/97458334310914217',
  ),
  StoreChannel(
    id: 'xiaomi',
    name: '小米',
    platform: 'android',
    statusStrategy: StoreStatusStrategy.api,
    submitStrategy: StoreSubmitStrategy.apkgo,
    apkgoStore: 'xiaomi',
    jenkinsChannel: 'Xiaomi',
    consoleUrl: 'https://dev.mi.com/console/',
    statusUrl:
        'https://dev.mi.com/distribute/app/2882303761520259018/comment?packageName=com.winner.metaapp&namespaceValue=0&userId=2733223933',
  ),
  StoreChannel(
    id: 'oppo',
    name: 'OPPO',
    platform: 'android',
    statusStrategy: StoreStatusStrategy.api,
    submitStrategy: StoreSubmitStrategy.apkgo,
    apkgoStore: 'oppo',
    jenkinsChannel: 'Oppo',
    consoleUrl: 'https://open.oppomobile.com/',
    statusUrl:
        'https://open.oppomobile.com/new/mcom#/home/management/app-admin#/resource/comment/index?app_id=31168341',
  ),
  StoreChannel(
    id: 'vivo',
    name: 'vivo',
    platform: 'android',
    statusStrategy: StoreStatusStrategy.api,
    submitStrategy: StoreSubmitStrategy.apkgo,
    apkgoStore: 'vivo',
    jenkinsChannel: 'Vivo',
    consoleUrl: 'https://dev.vivo.com.cn/',
    statusUrl:
        'https://dev.vivo.com.cn/comment/tab/appStoreDetails?id=553755&packageName=com.winner.metaapp&appType=1',
  ),
  StoreChannel(
    id: 'meizu',
    name: '魅族',
    platform: 'android',
    statusStrategy: StoreStatusStrategy.api,
    submitStrategy: StoreSubmitStrategy.apkgo,
    apkgoStore: 'meizu',
    jenkinsChannel: 'Meizu',
    consoleUrl: 'http://open.flyme.cn/',
    statusUrl:
        'https://developer.meizu.com/console/apps/comments/3451845?product=app',
  ),
  StoreChannel(
    id: 'honor',
    name: '荣耀',
    platform: 'android',
    statusStrategy: StoreStatusStrategy.api,
    submitStrategy: StoreSubmitStrategy.apkgo,
    apkgoStore: 'honor',
    jenkinsChannel: 'Honor',
    consoleUrl: 'https://developer.hihonor.com/cn/manageCenter/',
    statusUrl: 'https://developer.honor.com/cn/manageCenter/app/E00006?~id=11',
  ),
  // 三星仅支持 API 提审；审核查询已下线（无可靠 API / 网页抓取已去掉）。
  StoreChannel(
    id: 'samsung',
    name: '三星',
    platform: 'android',
    statusStrategy: StoreStatusStrategy.none,
    submitStrategy: StoreSubmitStrategy.apkgo,
    apkgoStore: 'samsung',
    jenkinsChannel: 'Samsung',
    consoleUrl: 'https://seller.samsungapps.com/',
    statusUrl: 'https://seller.samsungapps.com/comment/getCommentList.as',
  ),
];

StoreChannel? storeChannelById(String id) {
  for (final c in kStoreChannels) {
    if (c.id == id) return c;
  }
  return null;
}
