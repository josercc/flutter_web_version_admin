import 'package:appwrite/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../../../commons/appwrite_manager.dart';
import '../../../commons/error_dialog.dart';

class OtaLicenseManagementController extends GetxController {
  final AppwriteManager _appwriteManager = Get.find<AppwriteManager>();

  final RxBool isLoading = false.obs;
  final RxBool isSaving = false.obs;
  final RxList<Document> licenseList = <Document>[].obs;
  final RxInt currentPage = 1.obs;
  final RxInt totalPages = 1.obs;
  final RxInt totalCount = 0.obs;
  final RxString searchKeyword = ''.obs;

  final int pageSize = 20;

  @override
  void onReady() {
    super.onReady();
    loadLicenseList();
  }

  Future<void> loadLicenseList() async {
    try {
      isLoading.value = true;
      final keyword = searchKeyword.value.trim();
      final result = await _appwriteManager.getOtaLicenseList(
        page: currentPage.value,
        limit: pageSize,
        searchKeyword: keyword.isEmpty ? null : keyword,
      );
      licenseList.value = result.documents;
      totalCount.value = result.total;
      totalPages.value = (result.total / pageSize).ceil().clamp(1, 999999);
    } catch (e) {
      showCopyableErrorDialog(
        title: '加载失败',
        context: '加载热更服务授权列表失败',
        error: e,
      );
    } finally {
      isLoading.value = false;
    }
  }

  @override
  Future<void> refresh() async {
    currentPage.value = 1;
    await loadLicenseList();
  }

  void search(String keyword) {
    searchKeyword.value = keyword;
    currentPage.value = 1;
    loadLicenseList();
  }

  void goToPage(int page) {
    if (page < 1 || page > totalPages.value) return;
    currentPage.value = page;
    loadLicenseList();
  }

  Future<Document?> createLicense({
    required String deviceId,
    required DateTime expiresAt,
    String? note,
  }) async {
    if (deviceId.trim().isEmpty) {
      Get.snackbar('提示', '请输入设备 ID');
      return null;
    }
    try {
      isSaving.value = true;
      final doc = await _appwriteManager.createOtaLicense(
        deviceId: deviceId,
        expiresAt: expiresAt,
        note: note,
      );
      final tenantId = '${doc.data['tenant_id'] ?? ''}';
      await Get.dialog<void>(
        AlertDialog(
          title: const Text('授权创建成功'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('请将以下租客 ID 配置到客户端 META_OTA_LICENSE_TENANT_ID：'),
              const SizedBox(height: 12),
              SelectableText(
                tenantId,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: tenantId));
                Get.snackbar('成功', '已复制租客 ID');
              },
              child: const Text('复制租客 ID'),
            ),
            ElevatedButton(
              onPressed: () => Get.back(),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
      await refresh();
      return doc;
    } catch (e) {
      showCopyableErrorDialog(
        title: '创建失败',
        context: '创建热更服务授权失败',
        error: e,
      );
      return null;
    } finally {
      isSaving.value = false;
    }
  }

  Future<void> updateLicense({
    required String documentId,
    DateTime? expiresAt,
    int? checkIntervalSec,
    String? status,
    String? note,
    String? deviceId,
    bool clearDeviceId = false,
  }) async {
    try {
      isSaving.value = true;
      await _appwriteManager.updateOtaLicense(
        documentId: documentId,
        expiresAt: expiresAt,
        checkIntervalSec: checkIntervalSec,
        status: status,
        note: note,
        deviceId: deviceId,
        clearDeviceId: clearDeviceId,
      );
      Get.snackbar(
        '成功',
        '授权更新成功',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.green.shade100,
        colorText: Colors.green.shade800,
      );
      await loadLicenseList();
    } catch (e) {
      showCopyableErrorDialog(
        title: '更新失败',
        context: '更新热更服务授权失败',
        error: e,
      );
    } finally {
      isSaving.value = false;
    }
  }

  Future<void> deleteLicense(Document document) async {
    final deviceId = '${document.data['device_id'] ?? ''}'.trim();
    final tenantId = '${document.data['tenant_id'] ?? ''}';
    final label = deviceId.isNotEmpty ? deviceId : tenantId;
    final confirmed = await Get.dialog<bool>(
      AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除设备「$label」的授权记录吗？'),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Get.back(result: true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      isSaving.value = true;
      await _appwriteManager.deleteOtaLicense(document.$id);
      Get.snackbar(
        '成功',
        '授权已删除',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.green.shade100,
        colorText: Colors.green.shade800,
      );
      await loadLicenseList();
    } catch (e) {
      showCopyableErrorDialog(
        title: '删除失败',
        context: '删除热更服务授权失败',
        error: e,
      );
    } finally {
      isSaving.value = false;
    }
  }

  static DateTime? parseExpiresAt(dynamic raw) {
    if (raw == null) return null;
    try {
      return DateTime.parse('$raw').toLocal();
    } catch (_) {
      return null;
    }
  }

  static String formatDateTime(DateTime? dt) {
    if (dt == null) return '-';
    final local = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  static String formatCheckInterval(int? seconds) {
    if (seconds == null) return '-';
    if (seconds >= 86400 && seconds % 86400 == 0) {
      return '${seconds ~/ 86400} 天';
    }
    if (seconds >= 3600 && seconds % 3600 == 0) {
      return '${seconds ~/ 3600} 小时';
    }
    return '$seconds 秒';
  }

  static bool isExpired(Document document) {
    final expiresAt = parseExpiresAt(document.data['expires_at']);
    if (expiresAt == null) return false;
    return !expiresAt.isAfter(DateTime.now());
  }
}
