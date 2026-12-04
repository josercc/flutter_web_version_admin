import 'package:get/get.dart';

import '../controllers/store_release_controller.dart';

class StoreReleaseBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<StoreReleaseController>(() => StoreReleaseController());
  }
}
