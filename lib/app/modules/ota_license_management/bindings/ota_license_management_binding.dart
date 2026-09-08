import 'package:get/get.dart';
import '../controllers/ota_license_management_controller.dart';

class OtaLicenseManagementBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<OtaLicenseManagementController>(
      () => OtaLicenseManagementController(),
    );
  }
}
