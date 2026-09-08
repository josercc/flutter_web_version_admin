import 'package:appwrite/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../../../commons/appwrite_manager.dart';
import '../controllers/ota_license_management_controller.dart';

class OtaLicenseManagementView extends StatelessWidget {
  const OtaLicenseManagementView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<OtaLicenseManagementController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('热更服务授权'),
        centerTitle: true,
        backgroundColor: Colors.blue.shade600,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: '新增授权',
            onPressed: () => _showCreateDialog(context, controller),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: controller.refresh,
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.blue.shade50,
              Colors.white,
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _buildSearchBar(controller),
              Expanded(child: _buildList(controller)),
              _buildPagination(controller),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBar(OtaLicenseManagementController controller) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withOpacity(0.1),
            spreadRadius: 1,
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: TextField(
        decoration: InputDecoration(
          hintText: '搜索设备 ID 或租客 ID（mota_ 开头）',
          prefixIcon: const Icon(Icons.search),
          border: InputBorder.none,
          suffixIcon: Obx(() => controller.searchKeyword.value.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear, size: 20),
                  onPressed: () => controller.search(''),
                )
              : const SizedBox.shrink()),
        ),
        onSubmitted: controller.search,
        onChanged: (value) {
          if (value.isEmpty) controller.search('');
        },
      ),
    );
  }

  Widget _buildList(OtaLicenseManagementController controller) {
    return Obx(() {
      if (controller.isLoading.value && controller.licenseList.isEmpty) {
        return const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('加载中...', style: TextStyle(color: Colors.grey)),
            ],
          ),
        );
      }

      if (controller.licenseList.isEmpty) {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.verified_user_outlined,
                  size: 64, color: Colors.grey.shade400),
              const SizedBox(height: 16),
              Text(
                '暂无授权记录',
                style: TextStyle(fontSize: 16, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: () =>
                    _showCreateDialog(Get.context!, controller),
                icon: const Icon(Icons.add),
                label: const Text('新增授权'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue.shade600,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        );
      }

      return RefreshIndicator(
        onRefresh: controller.refresh,
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          itemCount: controller.licenseList.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final doc = controller.licenseList[index];
            return _buildLicenseCard(context, controller, doc);
          },
        ),
      );
    });
  }

  Widget _buildLicenseCard(
    BuildContext context,
    OtaLicenseManagementController controller,
    Document doc,
  ) {
    final tenantId = '${doc.data['tenant_id'] ?? ''}';
    final deviceId = '${doc.data['device_id'] ?? ''}'.trim();
    final status = '${doc.data['status'] ?? 'active'}';
    final note = '${doc.data['note'] ?? ''}'.trim();
    final expiresAt =
        OtaLicenseManagementController.parseExpiresAt(doc.data['expires_at']);
    final checkInterval = doc.data['check_interval_sec'] as int? ??
        AppwriteManager.otaLicenseDefaultCheckIntervalSec;
    final expired = OtaLicenseManagementController.isExpired(doc);
    final isActive = status == 'active' && !expired;
    final displayTitle = deviceId.isNotEmpty ? deviceId : tenantId;

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.devices, color: Colors.blue.shade600, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(
                    displayTitle,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                ),
                _buildStatusChip(isActive: isActive, status: status, expired: expired),
              ],
            ),
            if (deviceId.isNotEmpty && tenantId.isNotEmpty) ...[
              const SizedBox(height: 6),
              _buildInfoRow(Icons.key, '租客 ID', tenantId),
            ],
            const SizedBox(height: 12),
            _buildInfoRow(
              Icons.schedule,
              '过期时间',
              OtaLicenseManagementController.formatDateTime(expiresAt),
              color: expired ? Colors.red.shade600 : null,
            ),
            const SizedBox(height: 6),
            _buildInfoRow(
              Icons.timer_outlined,
              '定时刷新',
              OtaLicenseManagementController.formatCheckInterval(checkInterval),
            ),
            if (note.isNotEmpty) ...[
              const SizedBox(height: 6),
              _buildInfoRow(Icons.notes, '备注', note),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (tenantId.isNotEmpty)
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: tenantId));
                      Get.snackbar('成功', '已复制租客 ID');
                    },
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('复制租客 ID'),
                  ),
                TextButton.icon(
                  onPressed: controller.isSaving.value
                      ? null
                      : () => _showEditDialog(context, controller, doc),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('编辑'),
                ),
                TextButton.icon(
                  onPressed: controller.isSaving.value
                      ? null
                      : () => controller.deleteLicense(doc),
                  icon: Icon(Icons.delete_outline,
                      size: 18, color: Colors.red.shade400),
                  label: Text('删除', style: TextStyle(color: Colors.red.shade400)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusChip({
    required bool isActive,
    required String status,
    required bool expired,
  }) {
    Color bg;
    Color fg;
    String label;
    if (expired) {
      bg = Colors.red.shade50;
      fg = Colors.red.shade700;
      label = '已过期';
    } else if (status != 'active') {
      bg = Colors.grey.shade100;
      fg = Colors.grey.shade700;
      label = '已停用';
    } else {
      bg = Colors.green.shade50;
      fg = Colors.green.shade700;
      label = '生效中';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 12, color: fg, fontWeight: FontWeight.w500),
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String label, String value,
      {Color? color}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: Colors.grey.shade500),
        const SizedBox(width: 6),
        Text(
          '$label：',
          style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13,
              color: color ?? Colors.grey.shade800,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPagination(OtaLicenseManagementController controller) {
    return Obx(() {
      if (controller.totalPages.value <= 1) return const SizedBox.shrink();
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: Colors.grey.withOpacity(0.1),
              blurRadius: 4,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              onPressed: controller.currentPage.value > 1
                  ? () => controller.goToPage(controller.currentPage.value - 1)
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Text(
              '${controller.currentPage.value} / ${controller.totalPages.value}'
              '（共 ${controller.totalCount.value} 条）',
              style: TextStyle(color: Colors.grey.shade700),
            ),
            IconButton(
              onPressed: controller.currentPage.value < controller.totalPages.value
                  ? () => controller.goToPage(controller.currentPage.value + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      );
    });
  }

  void _showCreateDialog(
    BuildContext context,
    OtaLicenseManagementController controller,
  ) {
    final formKey = GlobalKey<FormState>();
    final deviceIdController = TextEditingController();
    final noteController = TextEditingController();
    var expiresAt = DateTime.now().add(const Duration(days: 30));

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('新增热更服务授权'),
          content: SizedBox(
            width: 420,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: deviceIdController,
                      decoration: const InputDecoration(
                        labelText: '设备 ID',
                        hintText: '设备的唯一标识',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.devices),
                      ),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? '请输入设备 ID' : null,
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.green.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.auto_awesome,
                              size: 18, color: Colors.green.shade700),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '租客 ID（mota_ 开头）将自动生成，创建后请配置到客户端 META_OTA_LICENSE_TENANT_ID',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.green.shade700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.event, color: Colors.blue.shade600),
                      title: const Text('过期时间'),
                      subtitle: Text(
                        OtaLicenseManagementController.formatDateTime(expiresAt),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        final date = await showDatePicker(
                          context: ctx,
                          initialDate: expiresAt,
                          firstDate: DateTime.now(),
                          lastDate: DateTime.now().add(const Duration(days: 3650)),
                        );
                        if (date == null) return;
                        if (!ctx.mounted) return;
                        final time = await showTimePicker(
                          context: ctx,
                          initialTime: TimeOfDay.fromDateTime(expiresAt),
                        );
                        if (time == null) return;
                        setState(() {
                          expiresAt = DateTime(
                            date.year,
                            date.month,
                            date.day,
                            time.hour,
                            time.minute,
                          );
                        });
                      },
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.info_outline,
                              size: 18, color: Colors.blue.shade700),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '定时刷新间隔默认为 1 天（86400 秒），可在编辑时修改',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.blue.shade700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: noteController,
                      decoration: const InputDecoration(
                        labelText: '备注（可选）',
                        border: OutlineInputBorder(),
                      ),
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            Obx(() => ElevatedButton(
                  onPressed: controller.isSaving.value
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          await controller.createLicense(
                            deviceId: deviceIdController.text,
                            expiresAt: expiresAt,
                            note: noteController.text,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue.shade600,
                    foregroundColor: Colors.white,
                  ),
                  child: controller.isSaving.value
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('创建'),
                )),
          ],
        ),
      ),
    );
  }

  void _showEditDialog(
    BuildContext context,
    OtaLicenseManagementController controller,
    Document doc,
  ) {
    final formKey = GlobalKey<FormState>();
    final noteController =
        TextEditingController(text: '${doc.data['note'] ?? ''}');
    final deviceIdController =
        TextEditingController(text: '${doc.data['device_id'] ?? ''}');
    final checkIntervalController = TextEditingController(
      text: '${doc.data['check_interval_sec'] ?? AppwriteManager.otaLicenseDefaultCheckIntervalSec}',
    );
    var expiresAt = OtaLicenseManagementController.parseExpiresAt(
          doc.data['expires_at'],
        ) ??
        DateTime.now().add(const Duration(days: 30));
    var status = '${doc.data['status'] ?? 'active'}';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('编辑热更服务授权'),
          content: SizedBox(
            width: 420,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '设备 ID：${doc.data['device_id'] ?? '-'}',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '租客 ID：${doc.data['tenant_id'] ?? '-'}',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.event, color: Colors.blue.shade600),
                      title: const Text('过期时间'),
                      subtitle: Text(
                        OtaLicenseManagementController.formatDateTime(expiresAt),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        final date = await showDatePicker(
                          context: ctx,
                          initialDate: expiresAt,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now().add(const Duration(days: 3650)),
                        );
                        if (date == null) return;
                        if (!ctx.mounted) return;
                        final time = await showTimePicker(
                          context: ctx,
                          initialTime: TimeOfDay.fromDateTime(expiresAt),
                        );
                        if (time == null) return;
                        setState(() {
                          expiresAt = DateTime(
                            date.year,
                            date.month,
                            date.day,
                            time.hour,
                            time.minute,
                          );
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: checkIntervalController,
                      decoration: const InputDecoration(
                        labelText: '定时刷新间隔（秒）',
                        hintText: '86400 = 1 天',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.timer_outlined),
                      ),
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      validator: (v) {
                        final n = int.tryParse(v ?? '');
                        if (n == null) return '请输入有效数字';
                        if (n < 60 || n > 86400) return '范围：60 ~ 86400 秒';
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      value: status,
                      decoration: const InputDecoration(
                        labelText: '状态',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'active', child: Text('生效中')),
                        DropdownMenuItem(value: 'inactive', child: Text('已停用')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => status = v);
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: deviceIdController,
                      decoration: const InputDecoration(
                        labelText: '设备 ID',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: noteController,
                      decoration: const InputDecoration(
                        labelText: '备注',
                        border: OutlineInputBorder(),
                      ),
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            Obx(() => ElevatedButton(
                  onPressed: controller.isSaving.value
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          await controller.updateLicense(
                            documentId: doc.$id,
                            expiresAt: expiresAt,
                            checkIntervalSec:
                                int.parse(checkIntervalController.text),
                            status: status,
                            note: noteController.text,
                            deviceId: deviceIdController.text,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue.shade600,
                    foregroundColor: Colors.white,
                  ),
                  child: controller.isSaving.value
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('保存'),
                )),
          ],
        ),
      ),
    );
  }
}
