import 'package:get/get.dart';

import '../modules/home/bindings/home_binding.dart';
import '../modules/home/views/home_view.dart';
import '../modules/login/bindings/login_binding.dart';
import '../modules/login/views/login_view.dart';
import '../modules/cache_management/bindings/cache_management_binding.dart';
import '../modules/cache_management/views/cache_management_view.dart';
import '../modules/build_management/bindings/build_management_binding.dart';
import '../modules/build_management/views/build_management_view.dart';
import '../modules/packager_management/bindings/packager_management_binding.dart';
import '../modules/packager_management/views/packager_management_view.dart';
import '../modules/device_debug/bindings/device_debug_binding.dart';
import '../modules/device_debug/views/device_debug_view.dart';
import '../modules/allow_user_management/bindings/allow_user_management_binding.dart';
import '../modules/allow_user_management/views/allow_user_management_view.dart';
import '../modules/privacy_detect/bindings/privacy_detect_binding.dart';
import '../modules/privacy_detect/views/privacy_detect_view.dart';
import '../modules/store_release/bindings/store_release_binding.dart';
import '../modules/store_release/views/store_release_view.dart';
import 'admin_middleware.dart';

part 'app_routes.dart';

class AppPages {
  AppPages._();

  static const INITIAL = Routes.LOGIN;

  static final _adminOnly = [AdminMiddleware()];

  static final routes = [
    GetPage(
      name: _Paths.HOME,
      page: () => const HomeView(),
      binding: HomeBinding(),
    ),
    GetPage(
      name: _Paths.LOGIN,
      page: () => LoginView(),
      binding: LoginBinding(),
    ),
    GetPage(
      name: _Paths.CACHE_MANAGEMENT,
      page: () => const CacheManagementView(),
      binding: CacheManagementBinding(),
      middlewares: _adminOnly,
    ),
    GetPage(
      name: _Paths.BUILD_MANAGEMENT,
      page: () => const BuildManagementView(),
      binding: BuildManagementBinding(),
    ),
    GetPage(
      name: _Paths.PACKAGER_MANAGEMENT,
      page: () => const PackagerManagementView(),
      binding: PackagerManagementBinding(),
      middlewares: _adminOnly,
    ),
    GetPage(
      name: _Paths.ALLOW_USER_MANAGEMENT,
      page: () => const AllowUserManagementView(),
      binding: AllowUserManagementBinding(),
      middlewares: _adminOnly,
    ),
    GetPage(
      name: _Paths.DEVICE_DEBUG,
      page: () => const DeviceDebugView(),
      binding: DeviceDebugBinding(),
    ),
    GetPage(
      name: _Paths.PRIVACY_DETECT,
      page: () => const PrivacyDetectView(),
      binding: PrivacyDetectBinding(),
      middlewares: _adminOnly,
    ),
    GetPage(
      name: _Paths.STORE_RELEASE,
      page: () => const StoreReleaseView(),
      binding: StoreReleaseBinding(),
      middlewares: _adminOnly,
    ),
  ];
}
