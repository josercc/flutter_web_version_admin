import 'package:get/get.dart';

import '../controllers/privacy_detect_controller.dart';

class PrivacyDetectBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<PrivacyDetectController>(() => PrivacyDetectController());
  }
}
