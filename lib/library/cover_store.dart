// Выбор хранилища обложек под текущую платформу.
export 'cover_store_base.dart';
import 'cover_store_base.dart';
import 'cover_store_web.dart'
    if (dart.library.io) 'cover_store_io.dart'
    as platform;

final CoverStore coverStore = platform.createCoverStore();
