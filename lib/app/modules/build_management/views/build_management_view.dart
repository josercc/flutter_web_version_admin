import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../controllers/build_management_controller.dart';

class BuildManagementView extends StatelessWidget {
  const BuildManagementView({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<BuildManagementController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('打包管理'),
        centerTitle: true,
        backgroundColor: Colors.blue.shade600,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () => _showAddBuildDialog(context, controller),
            tooltip: '添加打包信息',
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
            mainAxisSize: MainAxisSize.max,
            children: [
              // 搜索和筛选区域
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxHeight: 200, // 限制筛选区域最大高度
                  ),
                  child: _buildSearchAndFilterSection(controller),
                ),
              ),

              // 数据表格
              Expanded(
                child: _buildDataTable(controller),
              ),

              // 分页控件
              Flexible(
                flex: 0,
                child: _buildPaginationSection(controller),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchAndFilterSection(BuildManagementController controller) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withOpacity(0.1),
            spreadRadius: 1,
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 操作按钮
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // 批量操作按钮
                Obx(() => Row(
                      children: [
                        if (controller.selectedItems.isNotEmpty) ...[
                          Text(
                            '已选择 ${controller.selectedItems.length} 项',
                            style: TextStyle(
                              color: Colors.blue.shade600,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton.icon(
                            onPressed: controller.deleteSelectedItems,
                            icon: const Icon(Icons.delete, size: 18),
                            label: const Text('批量删除'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.red,
                              foregroundColor: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                      ],
                    )),
                // 右侧操作按钮
                Row(
                  children: [
                    // 清除筛选按钮
                    IconButton(
                      icon: const Icon(Icons.clear_all),
                      onPressed: controller.clearAllFilters,
                      tooltip: '清除所有筛选',
                    ),
                    const SizedBox(width: 12),
                    // 刷新按钮
                    IconButton(
                      icon: const Icon(Icons.refresh),
                      onPressed: controller.refresh,
                      tooltip: '刷新',
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            // 筛选下拉框
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                // 平台筛选
                Obx(() => _SearchableFilterDropdown(
                      label: '平台',
                      value: controller.selectedPlatform.value,
                      options: controller.platformOptions.toList(),
                      onChanged: controller.filterByPlatform,
                      width: 220,
                    )),
                // 打包名称筛选
                Obx(() => _SearchableFilterDropdown(
                      label: '打包名称',
                      value: controller.selectedBuildName.value,
                      options: controller.buildNameOptions.toList(),
                      onChanged: controller.filterByBuildName,
                      width: 300,
                    )),
                // Melos分支筛选
                Obx(() => _SearchableFilterDropdown(
                      label: 'Melos分支',
                      value: controller.selectedMelosBranch.value,
                      options: controller.melosBranchOptions.toList(),
                      onChanged: controller.filterByMelosBranch,
                      width: 300,
                    )),
                // Unity分支筛选
                Obx(() => _SearchableFilterDropdown(
                      label: 'Unity分支',
                      value: controller.selectedUnityBranch.value,
                      options: controller.unityBranchOptions.toList(),
                      onChanged: controller.filterByUnityBranch,
                      width: 300,
                    )),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDataTable(BuildManagementController controller) {
    return Obx(() {
      if (controller.isLoading.value) {
        return const Center(
          child: CircularProgressIndicator(),
        );
      }

      if (controller.buildList.isEmpty) {
        return const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.inbox,
                size: 64,
                color: Colors.grey,
              ),
              SizedBox(height: 16),
              Text(
                '暂无打包信息',
                style: TextStyle(
                  fontSize: 16,
                  color: Colors.grey,
                ),
              ),
            ],
          ),
        );
      }

      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: 800, // 设置最小宽度
          ),
          child: DataTable(
            columns: [
              // 全选列
              DataColumn(
                label: Obx(() => Checkbox(
                      value: controller.isAllSelected.value,
                      onChanged: (bool? value) => controller.toggleSelectAll(),
                    )),
              ),
              const DataColumn(label: Text('平台')),
              const DataColumn(label: Text('打包名称')),
              const DataColumn(label: Text('打包号')),
              const DataColumn(label: Text('Shorebird')),
              const DataColumn(label: Text('Melos分支')),
              const DataColumn(label: Text('Unity分支')),
              const DataColumn(label: Text('Unity提交ID')),
              const DataColumn(label: Text('Unity版本')),
              const DataColumn(label: Text('操作')),
            ],
            rows: controller.buildList.map((build) {
              final shorebirdEnabled =
                  _isShorebirdEnabled(build.data['shorebird_enabled']);
              return DataRow(
                color: shorebirdEnabled
                    ? WidgetStateProperty.all(
                        const Color(0xFFFFF3C4),
                      )
                    : null,
                cells: [
                  // 选择复选框
                  DataCell(
                    Obx(() => Checkbox(
                          value: controller.selectedItems.contains(build.$id),
                          onChanged: (bool? value) =>
                              controller.toggleItemSelection(build.$id),
                        )),
                  ),
                  // 平台
                  DataCell(
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _getPlatformColor(build.data['platform'])
                            .withOpacity(0.1),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        build.data['platform'] ?? '',
                        style: TextStyle(
                          color: _getPlatformColor(build.data['platform']),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  DataCell(Text(build.data['build_name'] ?? '')),
                  DataCell(Text(build.data['build_number'] ?? '')),
                  DataCell(
                    shorebirdEnabled
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF9800),
                              borderRadius: BorderRadius.circular(6),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.orange.withOpacity(0.35),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.bolt,
                                  size: 14,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  '支持热更',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : Text(
                            '不支持',
                            style: TextStyle(
                              color: Colors.grey.shade500,
                              fontSize: 12,
                            ),
                          ),
                  ),
                  DataCell(Text(build.data['melos_branch'] ?? '')),
                  DataCell(Text(build.data['unity_branch'] ?? '')),
                  DataCell(
                    Text(
                      build.data['unity_commit_id'] ?? '',
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ),
                  DataCell(Text(build.data['unity_build_version'] ?? '')),
                  DataCell(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.account_tree, size: 18),
                          onPressed: () => _showRepoNodesDialog(
                            Get.context!,
                            controller,
                            build,
                          ),
                          tooltip: '查看仓库节点',
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit, size: 18),
                          onPressed: () => _showEditBuildDialog(
                            Get.context!,
                            controller,
                            build,
                          ),
                          tooltip: '编辑',
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete,
                              size: 18, color: Colors.red),
                          onPressed: () => _showDeleteConfirmDialog(
                            Get.context!,
                            controller,
                            build,
                          ),
                          tooltip: '删除',
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        ),
      );
    });
  }

  Widget _buildPaginationSection(BuildManagementController controller) {
    return Obx(() {
      if (controller.totalPages.value <= 1) {
        return const SizedBox.shrink();
      }

      final currentPage = controller.currentPage.value;
      final totalPages = controller.totalPages.value;
      final visiblePages = controller.getVisiblePages();

      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: Colors.grey.withOpacity(0.1),
              spreadRadius: 1,
              blurRadius: 5,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '共 ${controller.totalCount.value} 条，第 $currentPage / $totalPages 页',
                style: TextStyle(
                  color: Colors.grey.shade600,
                  fontSize: 14,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: '上一页',
              onPressed: currentPage > 1 ? controller.previousPage : null,
            ),
            ...visiblePages.map((page) {
              final isCurrentPage = page == currentPage;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: InkWell(
                  onTap: () => controller.goToPage(page),
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: isCurrentPage
                          ? Colors.blue.shade600
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Center(
                      child: Text(
                        '$page',
                        style: TextStyle(
                          color: isCurrentPage
                              ? Colors.white
                              : Colors.grey.shade700,
                          fontWeight: isCurrentPage
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              tooltip: '下一页',
              onPressed:
                  currentPage < totalPages ? controller.nextPage : null,
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 64,
              height: 32,
              child: TextField(
                controller: controller.pageInputController,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: '页码',
                  hintStyle: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                  border: const OutlineInputBorder(),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                  isDense: true,
                ),
                onSubmitted: (_) => controller.jumpToInputPage(),
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              height: 32,
              child: ElevatedButton(
                onPressed: controller.jumpToInputPage,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue.shade600,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('跳转', style: TextStyle(fontSize: 13)),
              ),
            ),
          ],
        ),
      );
    });
  }

  static const List<String> _platformChoices = [
    'iOS',
    'Android',
    'Web',
    'ohos',
  ];

  bool _isShorebirdEnabled(dynamic value) {
    if (value is bool) return value;
    if (value is String) {
      return value.toLowerCase() == 'true' || value == '1';
    }
    if (value is num) return value != 0;
    return false;
  }

  Color _getPlatformColor(String? platform) {
    switch (platform) {
      case 'iOS':
        return Colors.grey;
      case 'Android':
        return Colors.green;
      case 'Web':
        return Colors.blue;
      case 'ohos':
        return Colors.orange;
      default:
        return Colors.grey;
    }
  }

  List<String> _platformDropdownItems({String? current}) {
    final items = List<String>.from(_platformChoices);
    if (current != null &&
        current.isNotEmpty &&
        !items.contains(current)) {
      items.add(current);
    }
    return items;
  }

  void _showAddBuildDialog(
      BuildContext context, BuildManagementController controller) {
    final formKey = GlobalKey<FormState>();
    final platformController = TextEditingController();
    final buildNameController = TextEditingController();
    final buildNumberController = TextEditingController();
    final melosBranchController = TextEditingController();
    final unityBranchController = TextEditingController();
    final unityCommitIdController = TextEditingController();
    final unityBuildVersionController = TextEditingController();
    var shorebirdEnabled = false;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('添加打包信息'),
          content: SizedBox(
            width: 500,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      decoration: const InputDecoration(
                        labelText: '平台',
                        border: OutlineInputBorder(),
                      ),
                      items: _platformDropdownItems().map((String platform) {
                        return DropdownMenuItem<String>(
                          value: platform,
                          child: Text(platform),
                        );
                      }).toList(),
                      onChanged: (String? value) {
                        platformController.text = value ?? '';
                      },
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请选择平台';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: buildNameController,
                      decoration: const InputDecoration(
                        labelText: '打包名称',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入打包名称';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: buildNumberController,
                      decoration: const InputDecoration(
                        labelText: '打包号',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入打包号';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('支持 Shorebird 热更'),
                      subtitle: const Text('开启后该版本在列表中会高亮显示'),
                      value: shorebirdEnabled,
                      onChanged: (value) {
                        setState(() => shorebirdEnabled = value);
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: melosBranchController,
                      decoration: const InputDecoration(
                        labelText: 'Melos分支',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入Melos分支';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: unityBranchController,
                      decoration: const InputDecoration(
                        labelText: 'Unity分支',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入Unity分支';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: unityCommitIdController,
                      decoration: const InputDecoration(
                        labelText: 'Unity提交ID',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入Unity提交ID';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: unityBuildVersionController,
                      decoration: const InputDecoration(
                        labelText: 'Unity版本',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入Unity版本';
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (formKey.currentState!.validate()) {
                  await controller.addBuildInfo(
                    platform: platformController.text,
                    buildName: buildNameController.text,
                    buildNumber: buildNumberController.text,
                    melosBranch: melosBranchController.text,
                    unityBranch: unityBranchController.text,
                    unityCommitId: unityCommitIdController.text,
                    unityBuildVersion: unityBuildVersionController.text,
                    shorebirdEnabled: shorebirdEnabled,
                  );
                  if (context.mounted) {
                    Navigator.of(context).pop();
                  }
                }
              },
              child: const Text('添加'),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditBuildDialog(BuildContext context,
      BuildManagementController controller, dynamic build) {
    final formKey = GlobalKey<FormState>();
    final platformController =
        TextEditingController(text: build.data['platform'] ?? '');
    final buildNameController =
        TextEditingController(text: build.data['build_name'] ?? '');
    final buildNumberController =
        TextEditingController(text: build.data['build_number'] ?? '');
    final melosBranchController =
        TextEditingController(text: build.data['melos_branch'] ?? '');
    final unityBranchController =
        TextEditingController(text: build.data['unity_branch'] ?? '');
    final unityCommitIdController =
        TextEditingController(text: build.data['unity_commit_id'] ?? '');
    final unityBuildVersionController =
        TextEditingController(text: build.data['unity_build_version'] ?? '');
    var shorebirdEnabled =
        _isShorebirdEnabled(build.data['shorebird_enabled']);

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('编辑打包信息'),
          content: SizedBox(
            width: 500,
            child: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      value: build.data['platform'],
                      decoration: const InputDecoration(
                        labelText: '平台',
                        border: OutlineInputBorder(),
                      ),
                      items: _platformDropdownItems(
                        current: build.data['platform']?.toString(),
                      ).map((String platform) {
                        return DropdownMenuItem<String>(
                          value: platform,
                          child: Text(platform),
                        );
                      }).toList(),
                      onChanged: (String? value) {
                        platformController.text = value ?? '';
                      },
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请选择平台';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: buildNameController,
                      decoration: const InputDecoration(
                        labelText: '打包名称',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入打包名称';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: buildNumberController,
                      decoration: const InputDecoration(
                        labelText: '打包号',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入打包号';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('支持 Shorebird 热更'),
                      subtitle: const Text('开启后该版本在列表中会高亮显示'),
                      value: shorebirdEnabled,
                      onChanged: (value) {
                        setState(() => shorebirdEnabled = value);
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: melosBranchController,
                      decoration: const InputDecoration(
                        labelText: 'Melos分支',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入Melos分支';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: unityBranchController,
                      decoration: const InputDecoration(
                        labelText: 'Unity分支',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入Unity分支';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: unityCommitIdController,
                      decoration: const InputDecoration(
                        labelText: 'Unity提交ID',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入Unity提交ID';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: unityBuildVersionController,
                      decoration: const InputDecoration(
                        labelText: 'Unity版本',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return '请输入Unity版本';
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (formKey.currentState!.validate()) {
                  await controller.updateBuildInfo(
                    documentId: build.$id,
                    platform: platformController.text,
                    buildName: buildNameController.text,
                    buildNumber: buildNumberController.text,
                    melosBranch: melosBranchController.text,
                    unityBranch: unityBranchController.text,
                    unityCommitId: unityCommitIdController.text,
                    unityBuildVersion: unityBuildVersionController.text,
                    shorebirdEnabled: shorebirdEnabled,
                  );
                  if (context.mounted) {
                    Navigator.of(context).pop();
                  }
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  void _showDeleteConfirmDialog(BuildContext context,
      BuildManagementController controller, dynamic build) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除打包信息 "${build.data['build_name']}" 吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () async {
              await controller.deleteBuildInfo(build.$id);
              if (context.mounted) {
                Navigator.of(context).pop();
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  Future<void> _showRepoNodesDialog(
    BuildContext context,
    BuildManagementController controller,
    dynamic build,
  ) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    final branches = await controller.loadBranchesForBuild(build.$id);

    if (!context.mounted) return;
    Navigator.of(context).pop();

    if (branches == null) return;

    final buildName = (build.data['build_name'] ?? '').toString();
    final buildNumber = (build.data['build_number'] ?? '').toString();
    final titleSuffix = [
      if (buildName.isNotEmpty) buildName,
      if (buildNumber.isNotEmpty) '#$buildNumber',
    ].join(' ');

    await showDialog(
      context: context,
      builder: (context) {
        final size = MediaQuery.of(context).size;
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: SizedBox(
            width: size.width * 0.92,
            height: size.height * 0.85,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          titleSuffix.isEmpty
                              ? '仓库节点'
                              : '仓库节点 · $titleSuffix',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      Text(
                        '共 ${branches.length} 个',
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 13,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: branches.isEmpty
                        ? Center(
                            child: Text(
                              '暂无仓库节点',
                              style: TextStyle(color: Colors.grey.shade600),
                            ),
                          )
                        : _RepoNodesTable(branches: branches),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('关闭'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 仓库节点表格：外层横滚、内层纵滚，避免列宽被弹窗裁切
class _RepoNodesTable extends StatefulWidget {
  const _RepoNodesTable({required this.branches});

  final List branches;

  @override
  State<_RepoNodesTable> createState() => _RepoNodesTableState();
}

class _RepoNodesTableState extends State<_RepoNodesTable> {
  final ScrollController _horizontalController = ScrollController();
  final ScrollController _verticalController = ScrollController();

  @override
  void dispose() {
    _horizontalController.dispose();
    _verticalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Scrollbar(
          controller: _horizontalController,
          thumbVisibility: true,
          notificationPredicate: (notification) =>
              notification.metrics.axis == Axis.horizontal,
          child: SingleChildScrollView(
            controller: _horizontalController,
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Scrollbar(
                controller: _verticalController,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: _verticalController,
                  child: DataTable(
                    headingRowHeight: 44,
                    dataRowMinHeight: 40,
                    dataRowMaxHeight: 72,
                    columnSpacing: 28,
                    columns: const [
                      DataColumn(label: Text('仓库路径')),
                      DataColumn(label: Text('分支')),
                      DataColumn(label: Text('Commit')),
                    ],
                    rows: widget.branches.map<DataRow>((doc) {
                      final data = doc.data as Map<String, dynamic>;
                      return DataRow(
                        cells: [
                          DataCell(
                            _RepoNodeCell((data['path'] ?? '').toString()),
                          ),
                          DataCell(
                            _RepoNodeCell((data['branch'] ?? '').toString()),
                          ),
                          DataCell(
                            _RepoNodeCell(
                              (data['commit_id'] ?? '').toString(),
                              monospace: true,
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 仓库节点单元格：完整展示且可选中复制
class _RepoNodeCell extends StatelessWidget {
  const _RepoNodeCell(this.text, {this.monospace = false});

  final String text;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    return SelectableText(
      text,
      style: TextStyle(
        fontFamily: monospace ? 'monospace' : null,
        fontSize: 13,
      ),
    );
  }
}

/// 下拉 + 输入框一体筛选组件：输入关键字过滤下拉选项
class _SearchableFilterDropdown extends StatefulWidget {
  const _SearchableFilterDropdown({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    required this.width,
  });

  final String label;
  final String value;
  final List<String> options;
  final ValueChanged<String> onChanged;
  final double width;

  @override
  State<_SearchableFilterDropdown> createState() =>
      _SearchableFilterDropdownState();
}

class _SearchableFilterDropdownState extends State<_SearchableFilterDropdown> {
  final TextEditingController _searchController = TextEditingController();

  List<String> get _filteredOptions {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return widget.options;
    return widget.options
        .where((option) => option.toLowerCase().contains(query))
        .toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredOptions;
    final dropdownValue =
        filtered.contains(widget.value) ? widget.value : null;

    return SizedBox(
      width: widget.width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.label,
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey.shade600,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            height: 40,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: dropdownValue,
                        hint: Text(
                          widget.value,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            color: Colors.black87,
                          ),
                        ),
                        isExpanded: true,
                        icon: const Icon(Icons.arrow_drop_down, size: 20),
                        items: filtered
                            .map(
                              (option) => DropdownMenuItem<String>(
                                value: option,
                                child: Text(
                                  option,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 14),
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: filtered.isEmpty
                            ? null
                            : (newValue) {
                                if (newValue != null) {
                                  widget.onChanged(newValue);
                                }
                              },
                      ),
                    ),
                  ),
                ),
                Container(
                  width: 1,
                  height: 24,
                  color: Colors.grey.shade400,
                ),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '输入筛选',
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade500,
                      ),
                      prefixIcon: Icon(
                        Icons.search,
                        size: 16,
                        color: Colors.grey.shade600,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 14),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                            )
                          : null,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 10,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
