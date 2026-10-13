import 'package:appwrite/appwrite.dart';
import 'package:appwrite/models.dart';
import 'package:appwrite/src/enums.dart';
import 'package:get/get.dart';
import 'appwrite_client.dart';

class AppwriteManager extends GetxService {
  final client = AppwriteClient();
  late Account _account;
  late Databases _databases;
  late Storage _storage;

  @override
  void onInit() {
    super.onInit();
    // 客户端已在构造函数中配置好端点等信息
    _account = Account(client);
    _databases = Databases(client);
    _storage = Storage(client);
  }

  // 公共访问器
  Databases get databases => _databases;
  Storage get storage => _storage;

  /// 获取当前限速信息（最新一次响应的限速信息）
  AppwriteRateLimit? get rateLimit => client.rateLimit;

  /// 进行登录
  Future<void> login({required String email, required String password}) async {
    /// 查找当前是否已经登录
    final session = await _account
        .getSession(sessionId: 'current')
        .then<Session?>((e) => e)
        .catchError((e) {
      return null;
    });
    if (session == null ||
        DateTime.parse(session.expire).difference(DateTime.now()).inSeconds <=
            10 * 60) {
      await _account.createEmailPasswordSession(
        email: email,
        password: password,
      );
    }
  }

  /// 退出登录
  Future<void> logout() async {
    try {
      await _account.deleteSession(sessionId: 'current');
    } catch (_) {
      // 如果当前没有会话，忽略错误
    }
  }

  /// 获取当前登录用户信息（绕过 SDK User.fromMap，避免 targets.expired 为 null 时崩溃）
  Future<Map<String, dynamic>> getCurrentAccountMap() async {
    final res = await client.call(
      HttpMethod.get,
      path: '/account',
    );
    final data = res.data;
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return <String, dynamic>{};
  }

  /// 当前用户 labels
  Future<List<String>> getCurrentUserLabels() async {
    final account = await getCurrentAccountMap();
    final labels = account['labels'];
    if (labels is List) {
      return labels.map((e) => e.toString()).toList();
    }
    return const [];
  }

  // ========== 打包管理相关方法 ==========

  /// 获取打包信息列表
  Future<DocumentList> getBuildList({
    required int page,
    required int limit,
    Map<String, dynamic>? filters,
  }) async {
    List<String> queries = [
      Query.orderDesc('\$createdAt'),
      Query.limit(limit),
      Query.offset((page - 1) * limit),
    ];

    // 添加筛选条件
    if (filters != null && filters.isNotEmpty) {
      if (filters.containsKey('platform') && filters['platform'] != '全部') {
        queries.add(Query.equal('platform', filters['platform']));
      }
      if (filters.containsKey('build_name') && filters['build_name'] != '全部') {
        queries.add(Query.equal('build_name', filters['build_name']));
      }
      if (filters.containsKey('melos_branch') &&
          filters['melos_branch'] != '全部') {
        queries.add(Query.equal('melos_branch', filters['melos_branch']));
      }
      if (filters.containsKey('unity_branch') &&
          filters['unity_branch'] != '全部') {
        queries.add(Query.equal('unity_branch', filters['unity_branch']));
      }
    }

    return await _databases.listDocuments(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '6846368d0020a564ca80',
      queries: queries,
    );
  }

  /// 获取所有打包信息用于筛选选项提取
  Future<DocumentList> getAllBuildsForFiltering() async {
    List<String> queries = [
      Query.orderDesc('\$createdAt'),
      Query.limit(1000), // 获取大量数据用于提取筛选选项
    ];

    return await _databases.listDocuments(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '6846368d0020a564ca80',
      queries: queries,
    );
  }

  /// 获取分支信息列表
  Future<DocumentList> getBranchList() async {
    List<String> queries = [
      Query.orderDesc('\$createdAt'),
      Query.limit(1000),
    ];

    return await _databases.listDocuments(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '68463b340010d6142dd1',
      queries: queries,
    );
  }

  /// 按 melos_build_id（打包文档 $id）获取对应仓库节点
  Future<DocumentList> getBranchesByMelosBuildId(String melosBuildId) async {
    return await _databases.listDocuments(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '68463b340010d6142dd1',
      queries: [
        Query.equal('melos_build_id', melosBuildId),
        Query.orderAsc('path'),
        Query.limit(500),
      ],
    );
  }

  /// 创建打包信息
  Future<void> createBuildInfo({
    required String platform,
    required String buildName,
    required String buildNumber,
    required String melosBranch,
    required String unityBranch,
    required String unityCommitId,
    required String unityBuildVersion,
    bool shorebirdEnabled = false,
  }) async {
    await _databases.createDocument(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '6846368d0020a564ca80',
      documentId: 'unique()',
      data: {
        'platform': platform,
        'build_name': buildName,
        'build_number': buildNumber,
        'melos_branch': melosBranch,
        'unity_branch': unityBranch,
        'unity_commit_id': unityCommitId,
        'unity_build_version': unityBuildVersion,
        'shorebird_enabled': shorebirdEnabled,
      },
    );
  }

  /// 更新打包信息
  Future<void> updateBuildInfo({
    required String documentId,
    String? platform,
    String? buildName,
    String? buildNumber,
    String? melosBranch,
    String? unityBranch,
    String? unityCommitId,
    String? unityBuildVersion,
    bool? shorebirdEnabled,
  }) async {
    Map<String, dynamic> data = {};

    if (platform != null) data['platform'] = platform;
    if (buildName != null) data['build_name'] = buildName;
    if (buildNumber != null) data['build_number'] = buildNumber;
    if (melosBranch != null) data['melos_branch'] = melosBranch;
    if (unityBranch != null) data['unity_branch'] = unityBranch;
    if (unityCommitId != null) data['unity_commit_id'] = unityCommitId;
    if (unityBuildVersion != null) {
      data['unity_build_version'] = unityBuildVersion;
    }
    if (shorebirdEnabled != null) {
      data['shorebird_enabled'] = shorebirdEnabled;
    }

    if (data.isEmpty) {
      return;
    }

    await _databases.updateDocument(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '6846368d0020a564ca80',
      documentId: documentId,
      data: data,
    );
  }

  /// 删除打包信息
  Future<void> deleteBuildInfo(String documentId) async {
    await _databases.deleteDocument(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '6846368d0020a564ca80',
      documentId: documentId,
    );
  }

  /// 批量删除打包信息
  Future<void> deleteMultipleBuildInfo(List<String> documentIds) async {
    for (final documentId in documentIds) {
      await _databases.deleteDocument(
        databaseId: '67c566f20023fc5bd074',
        collectionId: '6846368d0020a564ca80',
        documentId: documentId,
      );
    }
  }

  /// 创建分支信息
  Future<void> createBranchInfo({
    required String melosBuildId,
    required String path,
    required String branch,
    required String commitId,
  }) async {
    await _databases.createDocument(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '68463b340010d6142dd1',
      documentId: 'unique()',
      data: {
        'melos_build_id': melosBuildId,
        'path': path,
        'branch': branch,
        'commit_id': commitId,
      },
    );
  }

  /// 更新分支信息
  Future<void> updateBranchInfo({
    required String documentId,
    String? melosBuildId,
    String? path,
    String? branch,
    String? commitId,
  }) async {
    Map<String, dynamic> data = {};

    if (melosBuildId != null) data['melos_build_id'] = melosBuildId;
    if (path != null) data['path'] = path;
    if (branch != null) data['branch'] = branch;
    if (commitId != null) data['commit_id'] = commitId;

    if (data.isEmpty) {
      return;
    }

    await _databases.updateDocument(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '68463b340010d6142dd1',
      documentId: documentId,
      data: data,
    );
  }

  /// 删除分支信息
  Future<void> deleteBranchInfo(String documentId) async {
    await _databases.deleteDocument(
      databaseId: '67c566f20023fc5bd074',
      collectionId: '68463b340010d6142dd1',
      documentId: documentId,
    );
  }

  // ========== 用户管理相关方法 ==========
  // 注意：Appwrite Flutter 客户端 SDK 不支持 Users API（这是服务端 API）
  // 要获取用户列表，需要通过服务端 API 端点实现

  // ========== 允许用户白名单相关方法 ==========

  static const String _allowUserDatabaseId = '677f63ac003be28fb635';
  static const String _allowUserCollectionId = '6a74204600176b048060';
  static const String _allowUserDocumentId = '6a7421d4002736fb3317';
  static const String _allowUserIdsField = 'allow_user_ids';

  /// 获取允许用户 ID 白名单（文档不存在时自动创建空列表）
  Future<List<String>> getAllowUserIds() async {
    try {
      final document = await _databases.getDocument(
        databaseId: _allowUserDatabaseId,
        collectionId: _allowUserCollectionId,
        documentId: _allowUserDocumentId,
      );
      return _parseAllowUserIds(document.data[_allowUserIdsField]);
    } on AppwriteException catch (e) {
      if (e.type == 'document_not_found' || e.code == 404) {
        await _ensureAllowUserDocument(const []);
        return <String>[];
      }
      rethrow;
    }
  }

  /// 更新允许用户 ID 白名单（文档不存在时自动创建）
  Future<void> updateAllowUserIds(List<String> userIds) async {
    try {
      await _databases.updateDocument(
        databaseId: _allowUserDatabaseId,
        collectionId: _allowUserCollectionId,
        documentId: _allowUserDocumentId,
        data: {_allowUserIdsField: userIds},
      );
    } on AppwriteException catch (e) {
      if (e.type == 'document_not_found' || e.code == 404) {
        await _ensureAllowUserDocument(userIds);
        return;
      }
      rethrow;
    }
  }

  Future<void> _ensureAllowUserDocument(List<String> userIds) async {
    try {
      await _databases.createDocument(
        databaseId: _allowUserDatabaseId,
        collectionId: _allowUserCollectionId,
        documentId: _allowUserDocumentId,
        data: {_allowUserIdsField: userIds},
      );
    } on AppwriteException catch (e) {
      // 并发创建时可能已存在，改为更新
      if (e.type == 'document_already_exists' || e.code == 409) {
        await _databases.updateDocument(
          databaseId: _allowUserDatabaseId,
          collectionId: _allowUserCollectionId,
          documentId: _allowUserDocumentId,
          data: {_allowUserIdsField: userIds},
        );
        return;
      }
      rethrow;
    }
  }

  List<String> _parseAllowUserIds(dynamic raw) {
    if (raw is List) {
      return raw.map((e) => e.toString()).toList();
    }
    return <String>[];
  }

  // ========== 打包机管理相关方法 ==========

  static const String _packagerDatabaseId = '6a6aaced00065290a69c';
  static const String _packagerCollectionId = '6a6aacfb00024a65ba3d';

  /// 获取打包机列表
  Future<DocumentList> getPackagerList({
    int page = 1,
    int limit = 100,
  }) async {
    return await _databases.listDocuments(
      databaseId: _packagerDatabaseId,
      collectionId: _packagerCollectionId,
      queries: [
        Query.orderDesc('\$createdAt'),
        Query.limit(limit),
        Query.offset((page - 1) * limit),
      ],
    );
  }

  /// 更新打包机 active 状态
  Future<void> updatePackagerActive({
    required String documentId,
    required bool active,
  }) async {
    await _databases.updateDocument(
      databaseId: _packagerDatabaseId,
      collectionId: _packagerCollectionId,
      documentId: documentId,
      data: {'active': active},
    );
  }

}
