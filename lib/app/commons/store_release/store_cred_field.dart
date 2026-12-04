import 'store_channel.dart';

/// apkgo / 本机设置里单个商店凭证字段。
class StoreCredField {
  const StoreCredField({
    required this.key,
    required this.label,
    this.secret = false,
    this.hint = '',
    this.multiline = false,
    this.optional = false,
  });

  /// 写入 apkgo.yaml 的键名（如 client_id）。
  final String key;
  final String label;
  final bool secret;
  final String hint;
  final bool multiline;
  final bool optional;
}

/// 各安卓商店在设置页展示的凭证字段（与 apkgo.yaml stores.* 对齐）。
const kStoreCredentialFields = <String, List<StoreCredField>>{
  'huawei': [
    StoreCredField(
      key: 'client_id',
      label: 'Client ID',
      hint: '华为 AGC 客户端 ID（也可用下方服务账号文件）',
    ),
    StoreCredField(
      key: 'client_secret',
      label: 'Client Secret',
      secret: true,
    ),
    StoreCredField(
      key: 'service_account_file',
      label: '服务账号 JSON 路径',
      hint: '推荐：本机绝对路径；填了可替代 client_id/secret',
      optional: true,
    ),
  ],
  'xiaomi': [
    StoreCredField(
      key: 'email',
      label: '账号邮箱（用户名）',
      hint: '小米开放平台登录邮箱',
    ),
    StoreCredField(
      key: 'private_key',
      label: '接口密钥（密码）',
      secret: true,
      hint: '小米后台「接口密钥」',
    ),
  ],
  'oppo': [
    StoreCredField(
      key: 'client_id',
      label: 'Client ID',
      hint: '一般为 19 位数字',
    ),
    StoreCredField(
      key: 'client_secret',
      label: 'Client Secret',
      secret: true,
    ),
  ],
  'vivo': [
    StoreCredField(key: 'access_key', label: 'Access Key'),
    StoreCredField(
      key: 'access_secret',
      label: 'Access Secret',
      secret: true,
    ),
  ],
  'honor': [
    StoreCredField(key: 'client_id', label: 'Client ID'),
    StoreCredField(
      key: 'client_secret',
      label: 'Client Secret',
      secret: true,
    ),
    StoreCredField(
      key: 'app_id',
      label: 'App ID',
      hint: '可选；不填则按包名自动查',
      optional: true,
    ),
  ],
  'meizu': [
    StoreCredField(
      key: 'client_id',
      label: 'Client ID',
      hint: '魅族开放平台客户端凭证',
    ),
    StoreCredField(
      key: 'client_secret',
      label: 'Client Secret',
      secret: true,
    ),
  ],
  'tencent': [
    StoreCredField(key: 'user_id', label: 'User ID（用户名）'),
    StoreCredField(
      key: 'access_secret',
      label: 'Access Secret（密钥）',
      secret: true,
    ),
    StoreCredField(key: 'app_id', label: 'App ID'),
  ],
  'samsung': [
    StoreCredField(
      key: 'service_account_id',
      label: 'Service Account ID',
    ),
    StoreCredField(
      key: 'private_key',
      label: 'RSA 私钥（PEM）',
      secret: true,
      multiline: true,
      hint: 'Seller Portal 下载的私钥全文',
    ),
    StoreCredField(key: 'content_id', label: 'Content ID'),
  ],
};

List<StoreCredField> credentialFieldsForStore(String apkgoStore) {
  return kStoreCredentialFields[apkgoStore] ?? const [];
}

/// 网页登录专用字段（仅本机保存，不写入 apkgo.yaml）。
const kWebUsernameKey = 'web_username';
const kWebPasswordKey = 'web_password';

const kWebLoginCredFields = <StoreCredField>[
  StoreCredField(
    key: kWebUsernameKey,
    label: '网页登录账号',
    hint: '后台网页登录用的手机号 / 邮箱 / 账号；点「打开登录」时自动填入',
  ),
  StoreCredField(
    key: kWebPasswordKey,
    label: '网页登录密码',
    secret: true,
    hint: '后台网页登录密码（不是上方的 API Client Secret / 接口密钥）',
  ),
];

/// 设置页展示：API 凭证 +（仅需网页授权的渠道）网页登录账号密码。
List<StoreCredField> settingsCredFieldsForChannel(StoreChannel? channel) {
  if (channel == null) return const [];
  final api = channel.apkgoStore.isEmpty
      ? const <StoreCredField>[]
      : credentialFieldsForStore(channel.apkgoStore);
  if (!channel.needsBrowserLogin) return api;
  return [...api, ...kWebLoginCredFields];
}

List<StoreCredField> apiCredFieldsForChannel(StoreChannel? channel) {
  if (channel == null || channel.apkgoStore.isEmpty) return const [];
  return credentialFieldsForStore(channel.apkgoStore);
}

List<StoreCredField> webLoginCredFieldsForChannel(StoreChannel? channel) {
  if (channel == null || !channel.needsBrowserLogin) return const [];
  return kWebLoginCredFields;
}

/// 从本机凭证里取网页登录账号（小米可回退到 API 邮箱）。
String webLoginUsernameOf(Map<String, String> creds, {String channelId = ''}) {
  final web = (creds[kWebUsernameKey] ?? '').trim();
  if (web.isNotEmpty) return web;
  if (channelId == 'xiaomi') {
    return (creds['email'] ?? '').trim();
  }
  return '';
}

String webLoginPasswordOf(Map<String, String> creds) {
  return (creds[kWebPasswordKey] ?? '').trim();
}

/// 各商店 API 凭证「怎么拿到」的说明（设置页问号展开）。
///
/// 菜单名以后台实际为准；密钥一般是账号级，同一组可用于该账号下多个应用。
const kStoreCredentialGuides = <String, String>{
  'huawei': '''后台：AppGallery Connect / HarmonyOS 开发者中心
入口：用户与访问 → Connect API，或「ID、证书和 Profile → 凭证」

推荐（服务账号）：
1. 创建「服务账号凭证」（开发者级），生成公私钥后确认
2. 平台会下载 ******private.json
3. 把该 JSON 的本机绝对路径填到「服务账号 JSON 路径」即可（可不必再填 Client ID/Secret）

备选（API 客户端）：
1. 创建「API 客户端凭证」
2. 复制「凭证 ID」→ Client ID、「密钥」→ Client Secret

注意：不是推送、不是项目级认证服务那组密钥。''',
  'xiaomi': '''后台：https://dev.mi.com
入口：应用管理 →「自动发布接口」

1. 用开放平台登录邮箱（不是小米账号随便一个邮箱）
2. 生成「访问密码 / 接口密钥」（这是 API 私钥，不是登录密码）
3. 「账号邮箱」填登录邮箱，「接口密钥」填该访问密码

说明：公钥证书 apkgo 一般有内置，通常不必再填。''',
  'oppo': '''后台：https://open.oppomobile.com
入口：管理中心 → 产品 → 我的 API → API 服务

1. 用主账号登录
2. 新建「服务端应用」
3. 得到约 19 位 Client ID，以及 Client Secret

注意：不要用「应用信息」里的 AppID / AppSecret，那组不能传包；也不是推送密钥。''',
  'vivo': '''后台：https://dev.vivo.com.cn
入口：API 管理

1. 开通「应用传包 API」（不是推送服务）
2. 开通后得到 Access Key、Access Secret
3. 填到本页对应字段

说明：正式环境与沙箱凭证相互隔离；本应用默认用正式环境。''',
  'honor': '''后台：https://developer.honor.com（或 hihonor）
入口：管理中心 → API 服务 / 开放能力 → 凭证

1. 新建 API 客户端，类型选「应用市场发布」
2. 得到 Client ID、Client Secret
3. App ID 可选：不填则按包名自动查

注意：客户端类型要选应用市场发布，不要选错成别的开放能力。''',
  'meizu': '''后台：http://open.flyme.cn 或 developer.meizu.com
入口：开放 API → 应用发布 API

1. 创建客户端
2. 得到 Client ID、Client Secret

说明：API 通常只支持已上架应用的版本更新；首次上架需在后台人工完成。''',
  'tencent': '''后台：https://app.open.qq.com / open.qq.com
入口：账户管理 → API 发布接口（需主账号）

1. 点击「申请开通」，得到 Access Secret
2. User ID：右上角账号信息里复制
3. App ID：应用管理页复制

注意：
· 仅主账号可申请，子账号通常无入口
· API 一般只支持「已上架应用」的更新，不支持全新首次发布
· 审核状态走 apkgo audit（API）''',
  'samsung': '''后台：Samsung Seller Portal（seller.samsungapps.com）
入口：Assistance → API Service

1. Create Service Account，勾选 Publishing 相关权限
2. 创建后立即 Download Key（私钥只显示一次，务必保存）
3. Service Account ID 填本页；私钥 PEM 全文粘贴到「RSA 私钥」
4. Content ID：Seller Portal「Apps」列表里该应用的 12 位 ID

说明：
· 须先在 Seller Portal 建好应用；API 不能代替首次建应用
· 提审用上方 API；本工具不支持三星审核查询''',
};

/// App Store Connect API 密钥获取说明。
const kAscCredentialGuide = '''后台：https://appstoreconnect.apple.com
入口：用户和访问 → 密钥 → App Store Connect API

1. 生成密钥（角色需能管理该 App，如 Admin / App Manager）
2. 下载一次 .p8 文件（只此一次，请妥善保存）
3. Key ID、Issuer ID 在同一页可见
4. 「ASC .p8 私钥绝对路径」填本机 .p8 的完整路径
5. App ID：App 信息页的 Apple ID（数字），不是 Bundle ID

说明：这是 API 密钥，不是 Apple ID 登录密码。''';

String credentialGuideForStore(String apkgoStore) {
  return kStoreCredentialGuides[apkgoStore] ?? '';
}
