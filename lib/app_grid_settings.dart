import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppGridSettings {
  static const String _legacyStorageKey = 'app_grid_column_count';
  static const String _stockOrderKey = 'app_grid_column_count_stock_order';
  static const String _stockReceivingKey =
      'app_grid_column_count_stock_receiving';
  static const String _billingKey = 'app_grid_column_count_billing';
  static const String _returnOrderKey = 'app_grid_column_count_return_order';

  static final ValueNotifier<int> stockOrderColumnCount = ValueNotifier<int>(2);
  static final ValueNotifier<int> stockReceivingColumnCount =
      ValueNotifier<int>(2);
  static final ValueNotifier<int> billingColumnCount = ValueNotifier<int>(2);
  static final ValueNotifier<int> returnOrderColumnCount = ValueNotifier<int>(
    2,
  );

  /// Backwards-compatible alias pointing to Stock Order Sending.
  static ValueNotifier<int> get columnCount => stockOrderColumnCount;

  static Future<void>? _initFuture;

  static int _normalizeCount(int? value) => value == 3 ? 3 : 2;

  static Future<void> init({bool forceReload = false}) {
    if (!forceReload && _initFuture != null) {
      return _initFuture!;
    }
    _initFuture = _loadAll();
    return _initFuture!;
  }

  static Future<void> _loadAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final legacy = prefs.getInt(_legacyStorageKey);

      stockOrderColumnCount.value = _normalizeCount(
        prefs.getInt(_stockOrderKey) ?? legacy,
      );
      stockReceivingColumnCount.value = _normalizeCount(
        prefs.getInt(_stockReceivingKey) ?? legacy,
      );
      billingColumnCount.value = _normalizeCount(prefs.getInt(_billingKey));
      returnOrderColumnCount.value = _normalizeCount(
        prefs.getInt(_returnOrderKey),
      );
    } catch (_) {
      stockOrderColumnCount.value = 2;
      stockReceivingColumnCount.value = 2;
      billingColumnCount.value = 2;
      returnOrderColumnCount.value = 2;
    }
  }

  static Future<void> _setModuleCount(
    String storageKey,
    ValueNotifier<int> notifier,
    int count,
  ) async {
    final normalized = _normalizeCount(count);
    if (notifier.value != normalized) {
      notifier.value = normalized;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(storageKey, normalized);
    } catch (_) {}
  }

  static Future<void> setStockOrderColumnCount(int count) =>
      _setModuleCount(_stockOrderKey, stockOrderColumnCount, count);

  static Future<void> setStockReceivingColumnCount(int count) =>
      _setModuleCount(_stockReceivingKey, stockReceivingColumnCount, count);

  static Future<void> setBillingColumnCount(int count) =>
      _setModuleCount(_billingKey, billingColumnCount, count);

  static Future<void> setReturnOrderColumnCount(int count) =>
      _setModuleCount(_returnOrderKey, returnOrderColumnCount, count);

  static Future<void> setColumnCount(int count) =>
      setStockOrderColumnCount(count);

  static Future<void> toggle() =>
      setStockOrderColumnCount(stockOrderColumnCount.value == 3 ? 2 : 3);
}
