import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:flutter_web_version_admin/app/commons/appwrite_manager.dart';
import 'package:flutter_web_version_admin/app/commons/auth_session.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_web_version_admin/app/routes/app_pages.dart';

class _MenuItem {
  const _MenuItem({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.route,
    this.adminOnly = true,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final String route;
  final bool adminOnly;
}

class HomeView extends StatelessWidget {
  const HomeView({super.key});

  static const _menuItems = <_MenuItem>[
    _MenuItem(
      title: '缓存管理',
      subtitle: '管理缓存文件',
      icon: Icons.storage,
      color: Colors.indigo,
      route: Routes.CACHE_MANAGEMENT,
    ),
    _MenuItem(
      title: '打包管理',
      subtitle: '查看打包版本信息',
      icon: Icons.build,
      color: Colors.teal,
      route: Routes.BUILD_MANAGEMENT,
      adminOnly: false,
    ),
    _MenuItem(
      title: '打包机管理',
      subtitle: '管理打包机状态',
      icon: Icons.computer,
      color: Colors.cyan,
      route: Routes.PACKAGER_MANAGEMENT,
    ),
    _MenuItem(
      title: '允许用户',
      subtitle: '管理用户白名单',
      icon: Icons.person_add_alt_1,
      color: Colors.orange,
      route: Routes.ALLOW_USER_MANAGEMENT,
    ),
    _MenuItem(
      title: '远程调试',
      subtitle: '实时日志请求流',
      icon: Icons.bug_report,
      color: Colors.deepOrange,
      route: Routes.DEVICE_DEBUG,
      adminOnly: false,
    ),
    _MenuItem(
      title: '安卓隐私检测',
      subtitle: 'Zealot → vivo 隐私测试',
      icon: Icons.privacy_tip_outlined,
      color: Colors.purple,
      route: Routes.PRIVACY_DETECT,
    ),
    _MenuItem(
      title: '多渠道提审',
      subtitle: '安卓/iOS 提审 · 审核同步飞书',
      icon: Icons.storefront_outlined,
      color: Colors.green,
      route: Routes.STORE_RELEASE,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final auth = Get.find<AuthSession>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Flutter 管理后台'),
        centerTitle: true,
        backgroundColor: Colors.blue.shade600,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: '退出登录',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('确认退出'),
                  content: const Text('确定要退出当前账号吗？'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('取消'),
                    ),
                    ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('退出'),
                    ),
                  ],
                ),
              );

              if (confirm != true) return;

              // 清理本地缓存的账号信息
              final prefs = await SharedPreferences.getInstance();
              await prefs.remove('email');
              await prefs.remove('password');

              // 调用 Appwrite 退出接口
              final appwriteManager = Get.find<AppwriteManager>();
              await appwriteManager.logout();
              Get.find<AuthSession>().clear();

              // 回到登录页
              Get.offAllNamed(Routes.LOGIN);
            },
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
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20.0),
            child: Obx(() {
              final isAdmin = auth.isAdmin.value;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildWelcomeSection(),
                  const SizedBox(height: 20),
                  _buildMenuSection(isAdmin: isAdmin),
                  const SizedBox(height: 20),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _buildWelcomeSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withOpacity(0.1),
            spreadRadius: 1,
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.blue.shade100,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.rocket_launch,
              size: 28,
              color: Colors.blue.shade600,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '欢迎使用管理后台',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.grey.shade800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '管理缓存、打包与远程调试等功能',
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMenuSection({required bool isAdmin}) {
    final visibleItems = _menuItems
        .where((item) => isAdmin || !item.adminOnly)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '功能菜单',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Colors.grey.shade800,
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final item in visibleItems)
              SizedBox(
                width: 100,
                height: 108,
                child: _buildMenuCard(
                  title: item.title,
                  subtitle: item.subtitle,
                  icon: item.icon,
                  color: item.color,
                  onTap: () => Get.toNamed(item.route),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildMenuCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                color.withOpacity(0.1),
                color.withOpacity(0.05),
              ],
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(
                  icon,
                  size: 18,
                  color: color,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                title,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey.shade800,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Expanded(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 9,
                      color: Colors.grey.shade600,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

}
