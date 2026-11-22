import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:blackforest_app/app_http.dart' as http;
import 'package:blackforest_app/api_server_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:blackforest_app/notification_service.dart';
import 'package:blackforest_app/cart_page.dart';
import 'package:blackforest_app/kot_status_source_prefs.dart';
import 'package:blackforest_app/waiter_call_range_filter_service.dart';
import 'package:blackforest_app/global_kot_realtime_service.dart';

class CartItem {
  final String id;
  final String? billingItemId; // Billing sub-item id from server
  final String name;
  final double price;
  final double gstPercent;
  final String? imageUrl;
  double quantity; // ✅ changed from int → double
  final String? unit; // ✅ optional, e.g. "pcs" or "kg"
  final String? department; // ✅ New field
  final String? categoryId; // ✅ For KOT routing
  String? specialNote; // ✅ Optional note for KOT
  final String? status; // ✅ New field for item status
  final bool isOfferFreeItem;
  final String? offerRuleKey;
  final String? offerTriggerProductId;
  final bool isRandomCustomerOfferItem;
  final String? randomCustomerOfferCampaignCode;
  final bool isPriceOfferApplied;
  final String? priceOfferRuleKey;
  final double priceOfferDiscountPerUnit;
  final double priceOfferAppliedUnits;
  final double? effectiveUnitPrice;
  final double? lineSubtotal;

  CartItem({
    required this.id,
    this.billingItemId,
    required this.name,
    required this.price,
    this.gstPercent = 0.0,
    this.imageUrl,
    required this.quantity,
    this.unit,
    this.department,
    this.categoryId,
    this.specialNote,
    this.status,
    this.isOfferFreeItem = false,
    this.offerRuleKey,
    this.offerTriggerProductId,
    this.isRandomCustomerOfferItem = false,
    this.randomCustomerOfferCampaignCode,
    this.isPriceOfferApplied = false,
    this.priceOfferRuleKey,
    this.priceOfferDiscountPerUnit = 0,
    this.priceOfferAppliedUnits = 0,
    this.effectiveUnitPrice,
    this.lineSubtotal,
  });

  factory CartItem.fromProduct(
    dynamic product,
    double quantity, {
    double? branchPrice,
    String? branchId,
    String? tableSection,
  }) {
    final imageUrl = resolveImageUrlFromProduct(product);

    double price =
        branchPrice ??
        resolveProductPrice(
          product,
          branchId: branchId,
          tableSection: tableSection,
        );
    final gstPercent = extractEffectiveGstPercent(product, branchId: branchId);

    // ✅ read unit from product (handle nesting)
    String? unit;
    if (branchId != null && product['branchOverrides'] is List) {
      final overrides = product['branchOverrides'] as List;
      for (final override in overrides) {
        if (override is Map) {
          final overrideBranchId = extractRefId(override['branch']);
          if (overrideBranchId == branchId && override['unit'] != null) {
            unit = override['unit'].toString().toLowerCase();
            break;
          }
        }
      }
    }
    unit ??=
        product['unit']?.toString().toLowerCase() ??
        product['defaultPriceDetails']?['unit']?.toString().toLowerCase() ??
        'pcs';

    // ✅ Extract department
    String? dept;
    if (product['department'] != null) {
      dept = (product['department'] is Map)
          ? product['department']['name']
          : product['department'].toString();
    } else if (product['category'] != null &&
        product['category'] is Map &&
        product['category']['department'] != null) {
      var catDept = product['category']['department'];
      dept = (catDept is Map) ? catDept['name'] : catDept.toString();
    }

    String? categoryId;
    if (product['category'] != null) {
      categoryId = (product['category'] is Map)
          ? product['category']['id']?.toString()
          : product['category'].toString();
    }
    categoryId ??= product['categoryId']?.toString();

    return CartItem(
      id: product['id'],
      name: product['name'] ?? 'Unknown',
      price: price,
      gstPercent: gstPercent,
      imageUrl: imageUrl,
      quantity: quantity,
      unit: unit,
      department: dept,
      categoryId: categoryId,
      specialNote: null,
      status: null, // New items carry no status until submitted
      isOfferFreeItem: false,
      offerRuleKey: null,
      offerTriggerProductId: null,
      isRandomCustomerOfferItem: false,
      randomCustomerOfferCampaignCode: null,
      isPriceOfferApplied: false,
      priceOfferRuleKey: null,
      priceOfferDiscountPerUnit: 0,
      priceOfferAppliedUnits: 0,
      effectiveUnitPrice: null,
      lineSubtotal: null,
    );
  }

  static String? _normalizeImageUrlValue(dynamic rawUrl) {
    if (rawUrl == null || rawUrl is Map || rawUrl is List) return null;
    final value = rawUrl.toString().trim();
    if (value.isEmpty) return null;
    if (value.startsWith('data:image/')) return value;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return resolveApiAssetUrl(value);
    }
    if (value.startsWith('//')) {
      return resolveApiAssetUrl('https:$value');
    }
    if (value.startsWith('app.theblackforestcakes.com')) {
      return resolveApiAssetUrl('https://$value');
    }
    if (value.startsWith('/')) {
      return resolveApiAssetUrl(value);
    }
    final lower = value.toLowerCase();
    final maybeFilePath =
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.svg') ||
        lower.endsWith('.avif');
    if (value.startsWith('uploads/') ||
        value.startsWith('media/') ||
        value.startsWith('files/') ||
        value.startsWith('api/') ||
        maybeFilePath) {
      return resolveApiAssetUrl('/$value');
    }
    return null;
  }

  static String? _extractImageFromNode(dynamic node) {
    final direct = _normalizeImageUrlValue(node);
    if (direct != null) return direct;

    if (node is List) {
      for (final child in node) {
        final nested = _extractImageFromNode(child);
        if (nested != null) return nested;
      }
      return null;
    }

    if (node is! Map) return null;

    for (final key in const [
      'url',
      'imageUrl',
      'thumbnail',
      'thumbnailURL',
      'thumbnailUrl',
      'productImage',
    ]) {
      final candidate = _normalizeImageUrlValue(node[key]);
      if (candidate != null) return candidate;
    }

    final nestedImage = _extractImageFromNode(node['image']);
    if (nestedImage != null) return nestedImage;

    final nestedImages = _extractImageFromNode(node['images']);
    if (nestedImages != null) return nestedImages;

    return null;
  }

  static String? resolveImageUrlFromProduct(
    dynamic product, {
    Map<String, dynamic>? itemMap,
  }) {
    final fromProduct = _extractImageFromNode(product);
    if (fromProduct != null) return fromProduct;

    if (itemMap != null) {
      for (final key in const [
        'imageUrl',
        'thumbnail',
        'productImage',
        'image',
        'thumbnailURL',
        'thumbnailUrl',
      ]) {
        final candidate = _extractImageFromNode(itemMap[key]);
        if (candidate != null) return candidate;
      }
    }

    return null;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'billingItemId': billingItemId,
      'name': name,
      'price': price,
      'gstPercent': gstPercent,
      'imageUrl': imageUrl,
      'quantity': quantity,
      'unit': unit,
      'department': department,
      'categoryId': categoryId,
      'specialNote': specialNote,
      'status': status,
      'isOfferFreeItem': isOfferFreeItem,
      'offerRuleKey': offerRuleKey,
      'offerTriggerProductId': offerTriggerProductId,
      'isRandomCustomerOfferItem': isRandomCustomerOfferItem,
      'randomCustomerOfferCampaignCode': randomCustomerOfferCampaignCode,
      'isPriceOfferApplied': isPriceOfferApplied,
      'priceOfferRuleKey': priceOfferRuleKey,
      'priceOfferDiscountPerUnit': priceOfferDiscountPerUnit,
      'priceOfferAppliedUnits': priceOfferAppliedUnits,
      'effectiveUnitPrice': effectiveUnitPrice,
      'lineSubtotal': lineSubtotal,
    };
  }

  factory CartItem.fromJson(Map<String, dynamic> json) {
    double toSafeDouble(dynamic value) {
      if (value is num) return value.toDouble();
      if (value is String) return double.tryParse(value) ?? 0.0;
      return 0.0;
    }

    double? toSafeNullableDouble(dynamic value) {
      if (value == null) return null;
      if (value is num) return value.toDouble();
      if (value is String) return double.tryParse(value);
      return null;
    }

    return CartItem(
      id: json['id'],
      billingItemId: json['billingItemId']?.toString(),
      name: json['name'],
      price: toSafeDouble(json['price']),
      gstPercent: parsePercent(json['gstPercent']),
      imageUrl: json['imageUrl'],
      quantity: toSafeDouble(json['quantity']),
      unit: json['unit'],
      department: json['department'],
      categoryId: json['categoryId'],
      specialNote: json['specialNote'],
      status: json['status'],
      isOfferFreeItem: json['isOfferFreeItem'] == true,
      offerRuleKey: json['offerRuleKey']?.toString(),
      offerTriggerProductId: json['offerTriggerProductId']?.toString(),
      isRandomCustomerOfferItem: json['isRandomCustomerOfferItem'] == true,
      randomCustomerOfferCampaignCode: json['randomCustomerOfferCampaignCode']
          ?.toString(),
      isPriceOfferApplied: json['isPriceOfferApplied'] == true,
      priceOfferRuleKey: json['priceOfferRuleKey']?.toString(),
      priceOfferDiscountPerUnit: toSafeDouble(
        json['priceOfferDiscountPerUnit'],
      ),
      priceOfferAppliedUnits: toSafeDouble(json['priceOfferAppliedUnits']),
      effectiveUnitPrice: toSafeNullableDouble(json['effectiveUnitPrice']),
      lineSubtotal: toSafeNullableDouble(json['lineSubtotal']),
    );
  }

  Map<String, dynamic> toBillingPayload({
    bool includeSubtotal = true,
    bool includeBranchOverride = false,
    bool branchOverrideValue = false,
  }) {
    final isForcedRandomOfferItem = isRandomCustomerOfferItem;
    final payloadQuantity = isForcedRandomOfferItem ? 1.0 : quantity;
    final payloadUnitPrice = isForcedRandomOfferItem ? 0.0 : price;
    final payloadSubtotal = isForcedRandomOfferItem
        ? 0.0
        : (lineSubtotal ?? (price * quantity));

    final payload = <String, dynamic>{
      'product': id,
      'name': name,
      'quantity': payloadQuantity,
      'unitPrice': payloadUnitPrice,
      'status': status,
      'specialNote': specialNote,
    };

    final trimmedNote = specialNote?.trim();
    if (trimmedNote != null && trimmedNote.isNotEmpty) {
      payload['specialNote'] = trimmedNote;
      payload['notes'] = trimmedNote;
      payload['note'] = trimmedNote;
      payload['instructions'] = trimmedNote;
    }

    if (billingItemId != null && billingItemId!.isNotEmpty) {
      payload['id'] = billingItemId;
    }

    if (includeSubtotal) {
      payload['subtotal'] = payloadSubtotal;
    }

    if (includeBranchOverride) {
      payload['branchOverride'] = branchOverrideValue;
    }

    if (unit != null && unit!.isNotEmpty) {
      payload['unit'] = unit;
    }

    if (isOfferFreeItem) {
      payload['isOfferFreeItem'] = true;
    }

    if (offerRuleKey != null && offerRuleKey!.isNotEmpty) {
      payload['offerRuleKey'] = offerRuleKey;
    }

    if (offerTriggerProductId != null && offerTriggerProductId!.isNotEmpty) {
      payload['offerTriggerProduct'] = offerTriggerProductId;
    }

    if (isRandomCustomerOfferItem) {
      payload['isRandomCustomerOfferItem'] = true;
      payload['quantity'] = 1.0;
      payload['unitPrice'] = 0.0;
      if (includeSubtotal) {
        payload['subtotal'] = 0.0;
      }
      payload['effectiveUnitPrice'] = 0.0;
    }

    if (randomCustomerOfferCampaignCode != null &&
        randomCustomerOfferCampaignCode!.isNotEmpty) {
      payload['randomCustomerOfferCampaignCode'] =
          randomCustomerOfferCampaignCode;
    }

    if (isPriceOfferApplied) {
      payload['isPriceOfferApplied'] = true;
    }

    if (priceOfferRuleKey != null && priceOfferRuleKey!.isNotEmpty) {
      payload['priceOfferRuleKey'] = priceOfferRuleKey;
    }

    if (priceOfferDiscountPerUnit > 0) {
      payload['priceOfferDiscountPerUnit'] = priceOfferDiscountPerUnit;
    }

    if (priceOfferAppliedUnits > 0) {
      payload['priceOfferAppliedUnits'] = priceOfferAppliedUnits;
    }

    if (effectiveUnitPrice != null) {
      payload['effectiveUnitPrice'] = effectiveUnitPrice;
    }

    return payload;
  }

  double get lineTotal => lineSubtotal ?? (price * quantity);

  static double parsePercent(dynamic value) {
    if (value is num) {
      final parsed = value.toDouble();
      return parsed < 0 ? 0.0 : parsed;
    }
    if (value is String) {
      final normalized = value.trim().replaceAll('%', '').trim();
      if (normalized.isEmpty) return 0.0;
      final parsed = double.tryParse(normalized);
      if (parsed == null || parsed < 0) return 0.0;
      return parsed;
    }
    return 0.0;
  }

  static String? extractRefId(dynamic value) {
    if (value == null) return null;
    if (value is String) return value.trim().isEmpty ? null : value.trim();
    if (value is num) return value.toString();
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final id = map['id'] ?? map['_id'] ?? map[r'$oid'];
      if (id is String) return id.trim().isEmpty ? null : id.trim();
      if (id is num) return id.toString();
    }
    return null;
  }

  static double resolveProductPrice(
    dynamic product, {
    String? branchId,
    String? tableSection,
  }) {
    if (product is! Map) return 0.0;
    final productMap = Map<String, dynamic>.from(product);
    final normalizedBranchId = branchId?.trim();
    final defaultPriceDetails = _toDynamicMap(
      productMap['defaultPriceDetails'],
    );
    final branchPriceDetails = _extractBranchOverridePriceDetails(
      productMap,
      branchId: normalizedBranchId,
    );

    final sectionSpecificPrice = _resolveSectionSpecificPrice(
      sectionName: tableSection,
      branchPriceDetails: branchPriceDetails,
      defaultPriceDetails: defaultPriceDetails,
    );
    if (sectionSpecificPrice != null) {
      return sectionSpecificPrice;
    }

    final branchBasePrice = _readFirstNonNegativePrice(
      branchPriceDetails,
      const <String>['price', 'rate'],
    );
    if (branchBasePrice != null) {
      return branchBasePrice;
    }

    final defaultBasePrice = _readFirstNonNegativePrice(
      defaultPriceDetails,
      const <String>['price', 'rate'],
    );
    if (defaultBasePrice != null) {
      return defaultBasePrice;
    }

    return _toNonNegativeDouble(productMap['price']);
  }

  static double? _resolveSectionSpecificPrice({
    required String? sectionName,
    required Map<String, dynamic>? branchPriceDetails,
    required Map<String, dynamic>? defaultPriceDetails,
  }) {
    final sectionPriceMode = _sectionPriceMode(sectionName);
    if (sectionPriceMode == null) {
      return null;
    }

    final enableKeys = sectionPriceMode == 'ac'
        ? const <String>['enableAC', 'enableAc']
        : const <String>['enableNonAC', 'enableNonAc'];

    if (branchPriceDetails != null) {
      final enabled = _readFirstBool(branchPriceDetails, enableKeys);
      if (enabled == false) {
        return null;
      }
    }

    final candidatePriceDetails = <Map<String, dynamic>?>[
      branchPriceDetails,
      defaultPriceDetails,
    ];
    for (final details in candidatePriceDetails) {
      final sectionPrice = _sectionPriceFromDetails(
        details,
        sectionPriceMode: sectionPriceMode,
      );
      if (sectionPrice != null) {
        return sectionPrice;
      }
    }
    return null;
  }

  static String? _sectionPriceMode(String? sectionName) {
    final raw = sectionName?.trim().toLowerCase() ?? '';
    if (raw.isEmpty) return null;

    final compact = raw.replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (compact.contains('nonac') || compact.contains('nonaircondition')) {
      return 'non_ac';
    }
    if (RegExp(r'\bnon[\s\-/]*a/?c\b').hasMatch(raw)) {
      return 'non_ac';
    }

    if (compact == 'ac' ||
        raw.contains('air conditioned') ||
        raw.contains('airconditioned') ||
        RegExp(r'\ba/?c\b').hasMatch(raw)) {
      return 'ac';
    }

    return null;
  }

  static double? _sectionPriceFromDetails(
    Map<String, dynamic>? details, {
    required String sectionPriceMode,
  }) {
    if (details == null) return null;

    final enableKeys = sectionPriceMode == 'ac'
        ? const <String>['enableAC', 'enableAc']
        : const <String>['enableNonAC', 'enableNonAc'];
    final priceKeys = sectionPriceMode == 'ac'
        ? const <String>['acPrice', 'ac_rate', 'acRate']
        : const <String>['nonACPrice', 'nonAcPrice', 'non_ac_price'];

    final enabled = _readFirstBool(details, enableKeys);
    if (enabled == false) {
      return null;
    }

    return _readFirstNonNegativePrice(details, priceKeys);
  }

  static Map<String, dynamic>? _extractBranchOverridePriceDetails(
    Map<String, dynamic> productMap, {
    String? branchId,
  }) {
    if (branchId == null || branchId.isEmpty) {
      return null;
    }
    final branchOverrides = productMap['branchOverrides'];
    if (branchOverrides is! List) {
      return null;
    }

    for (final rawOverride in branchOverrides) {
      final override = _toDynamicMap(rawOverride);
      if (override == null) continue;
      final overrideBranchId = extractRefId(override['branch']);
      if (overrideBranchId == branchId) {
        return override;
      }
    }
    return null;
  }

  static Map<String, dynamic>? _toDynamicMap(dynamic value) {
    if (value is! Map) return null;
    return Map<String, dynamic>.from(value);
  }

  static bool? _readFirstBool(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      if (!map.containsKey(key)) continue;
      return _toBool(map[key]);
    }
    return null;
  }

  static bool? _toBool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      if (normalized == 'true' ||
          normalized == '1' ||
          normalized == 'yes' ||
          normalized == 'y') {
        return true;
      }
      if (normalized == 'false' ||
          normalized == '0' ||
          normalized == 'no' ||
          normalized == 'n') {
        return false;
      }
    }
    return null;
  }

  static double? _readFirstNonNegativePrice(
    Map<String, dynamic>? map,
    List<String> keys,
  ) {
    if (map == null) return null;
    for (final key in keys) {
      if (!map.containsKey(key)) continue;
      final parsed = _toNullableDouble(map[key]);
      if (parsed == null || parsed < 0) continue;
      return parsed;
    }
    return null;
  }

  static double _toNonNegativeDouble(dynamic value) {
    final parsed = _toNullableDouble(value);
    if (parsed == null || parsed < 0) return 0;
    return parsed;
  }

  static double? _toNullableDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) {
      final normalized = value.trim();
      if (normalized.isEmpty) return null;
      return double.tryParse(normalized);
    }
    return null;
  }

  static double extractProductGstPercent(dynamic product) {
    if (product is! Map) return 0.0;
    final productMap = Map<String, dynamic>.from(product);
    final defaultPriceDetails = productMap['defaultPriceDetails'];
    if (defaultPriceDetails is Map) {
      final parsed = parsePercent(defaultPriceDetails['gst']);
      if (parsed > 0) return parsed;
    }
    return parsePercent(productMap['gst']);
  }

  static double? extractBranchOverrideGstPercent(
    dynamic product, {
    String? branchId,
  }) {
    final normalizedBranchId = branchId?.trim();
    if (product is! Map ||
        normalizedBranchId == null ||
        normalizedBranchId.isEmpty) {
      return null;
    }
    final productMap = Map<String, dynamic>.from(product);
    final branchOverrides = productMap['branchOverrides'];
    if (branchOverrides is! List) return null;

    for (final rawOverride in branchOverrides) {
      if (rawOverride is! Map) continue;
      final override = Map<String, dynamic>.from(rawOverride);
      final overrideBranchId = extractRefId(override['branch']);
      if (overrideBranchId != normalizedBranchId) continue;
      if (override.containsKey('gst')) {
        return parsePercent(override['gst']);
      }
      return null;
    }
    return null;
  }

  static double extractEffectiveGstPercent(
    dynamic product, {
    String? branchId,
  }) {
    final branchOverrideGst = extractBranchOverrideGstPercent(
      product,
      branchId: branchId,
    );
    if (branchOverrideGst != null) return branchOverrideGst;
    return extractProductGstPercent(product);
  }
}

enum CartType { billing, table }

class CartProvider extends ChangeNotifier {
  static const String sharedTablesSectionName = 'Shared Tables';
  static const Duration _offerSettingsCacheTtl = Duration(seconds: 60);
  CartType _currentType = CartType.billing;

  // New Items (Draft)
  final Map<CartType, List<CartItem>> _itemsMap = {
    CartType.billing: [],
    CartType.table: [],
  };

  // Previously ordered items (Drafting Mode)
  final Map<CartType, List<CartItem>> _recalledItemsMap = {
    CartType.billing: [],
    CartType.table: [],
  };
  final Map<CartType, String?> _recalledBillIdMap = {
    CartType.billing: null,
    CartType.table: null,
  };
  final Map<CartType, String?> _selectedKitchenIdMap = {
    CartType.billing: null,
    CartType.table: null,
  };
  final Map<CartType, String?> _selectedKitchenNameMap = {
    CartType.billing: null,
    CartType.table: null,
  };
  final Map<CartType, String?> _customerNameMap = {
    CartType.billing: null,
    CartType.table: null,
  };
  final Map<CartType, String?> _customerPhoneMap = {
    CartType.billing: null,
    CartType.table: null,
  };
  final Map<CartType, String?> _draftOwnerNameMap = {
    CartType.billing: null,
    CartType.table: null,
  };
  final Map<CartType, String?> _selectedTableMap = {
    CartType.billing: null,
    CartType.table: null,
  };
  final Map<CartType, String?> _selectedSectionMap = {
    CartType.billing: null,
    CartType.table: null,
  };
  final Map<CartType, bool> _preferHomeCategoriesUiMap = {
    CartType.billing: false,
    CartType.table: false,
  };
  final Map<CartType, List<Map<String, dynamic>>> _homeTopCategoriesSeedMap = {
    CartType.billing: const <Map<String, dynamic>>[],
    CartType.table: const <Map<String, dynamic>>[],
  };
  final Map<CartType, bool> _customerDetailsPromptSkippedMap = {
    CartType.billing: false,
    CartType.table: false,
  };

  // Shared state
  String? _branchId;
  String _gstMode = 'inclusive';
  String? _printerIp;
  int _printerPort = 9100;
  String? _printerProtocol = 'esc_pos';
  List<Map<String, dynamic>> _kitchenNotifications = [];
  final Set<String> _readNotificationIds = {};
  final _audioPlayer = AudioPlayer();
  Map<String, dynamic>? _cachedOfferSettings;
  DateTime? _cachedOfferSettingsAt;

  // Getters for current cart
  CartType get currentType => _currentType;
  List<CartItem> get cartItems => _itemsMap[_currentType]!;
  List<CartItem> get recalledItems => _recalledItemsMap[_currentType]!;
  List<Map<String, dynamic>> get kitchenNotifications => _kitchenNotifications;

  void markNotificationAsRead(String id) {
    if (!_readNotificationIds.contains(id)) {
      _readNotificationIds.add(id);
      _kitchenNotifications.removeWhere((item) => item['id'] == id);
      notifyListeners();
    }
  }

  void markBillAsRead(String billId) {
    bool changed = false;
    // Find all notifications matching this billId
    final matchedIds = _kitchenNotifications
        .where((item) => item['billId'] == billId)
        .map((item) => item['id'] as String)
        .toList();

    for (var id in matchedIds) {
      if (!_readNotificationIds.contains(id)) {
        _readNotificationIds.add(id);
        changed = true;
      }
    }

    if (changed) {
      _kitchenNotifications.removeWhere((item) => item['billId'] == billId);
      notifyListeners();
    }
  }

  double get total {
    final subtotal = (cartItems + recalledItems).fold(
      0.0,
      (sum, item) => sum + item.lineTotal,
    );
    if (_gstMode == 'exclusive') {
      final tax = (cartItems + recalledItems).fold(0.0, (sum, item) {
        if (item.isOfferFreeItem || item.isRandomCustomerOfferItem) {
          return sum;
        }
        return sum + (item.lineTotal * item.gstPercent / 100.0);
      });
      return subtotal + tax;
    } else {
      return subtotal;
    }
  }

  String? get recalledBillId => _recalledBillIdMap[_currentType];
  String? get selectedKitchenId => _selectedKitchenIdMap[_currentType];
  String? get selectedKitchenName => _selectedKitchenNameMap[_currentType];
  String? get customerName => _customerNameMap[_currentType];
  String? get customerPhone => _customerPhoneMap[_currentType];
  String? get draftOwnerName => _draftOwnerNameMap[_currentType];
  String? get selectedTable => _selectedTableMap[_currentType];
  String? get selectedSection => _selectedSectionMap[_currentType];
  bool get isSharedTableOrder =>
      _isSharedTablesSection(_selectedSectionMap[_currentType]) ||
      (selectedTable ?? '').contains('-S-');
  bool get preferHomeCategoriesUiForCurrentDraft =>
      _preferHomeCategoriesUiMap[_currentType] == true;
  List<Map<String, dynamic>> get homeTopCategoriesSeedForCurrentDraft =>
      _homeTopCategoriesSeedMap[_currentType]!
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);
  bool get isCustomerDetailsPromptSkippedForCurrentDraft =>
      _customerDetailsPromptSkippedMap[_currentType] == true;

  // Shared getters
  String? get printerIp => _printerIp;
  int get printerPort => _printerPort;
  String? get printerProtocol => _printerProtocol;
  String? get branchId => _branchId;
  String get gstMode => _gstMode;

  CartProvider() {
    _loadCarts();
    importGlobalKotRealtimeServiceIfNeeded();
  }

  void importGlobalKotRealtimeServiceIfNeeded() {
    try {
      // Use dynamic to avoid circular import issues if any, though import is added at top.
      GlobalKotRealtimeService.instance.onUpdate.listen((_) {
        syncKitchenNotifications();
      });
    } catch (_) {}
  }

  void setCartType(CartType type, {bool notify = true}) {
    if (_currentType == type) return;
    _currentType = type;
    if (type == CartType.billing) {
      // Billing flow should never carry table metadata.
      _selectedTableMap[type] = null;
      _selectedSectionMap[type] = null;
    }
    if (notify) notifyListeners();
    _saveCurrentCart();
  }

  void setKitchen(String? id, String? name) {
    _selectedKitchenIdMap[_currentType] = id;
    _selectedKitchenNameMap[_currentType] = name;
    notifyListeners();
    _saveCurrentCart();
  }

  void addOrUpdateItem(CartItem item) {
    final list = _itemsMap[_currentType]!;
    final index = list.indexWhere((i) => i.id == item.id);
    if (index != -1) {
      final existing = list[index];
      final updatedQuantity = existing.quantity + item.quantity;
      final resolvedGstPercent = item.gstPercent > 0
          ? item.gstPercent
          : existing.gstPercent;
      if ((existing.gstPercent - resolvedGstPercent).abs() > 0.001) {
        list[index] = CartItem(
          id: existing.id,
          billingItemId: existing.billingItemId,
          name: existing.name,
          price: existing.price,
          gstPercent: resolvedGstPercent,
          imageUrl: existing.imageUrl,
          quantity: updatedQuantity,
          unit: existing.unit,
          department: existing.department,
          categoryId: existing.categoryId,
          specialNote: existing.specialNote,
          status: existing.status,
          isOfferFreeItem: existing.isOfferFreeItem,
          offerRuleKey: existing.offerRuleKey,
          offerTriggerProductId: existing.offerTriggerProductId,
          isRandomCustomerOfferItem: existing.isRandomCustomerOfferItem,
          randomCustomerOfferCampaignCode:
              existing.randomCustomerOfferCampaignCode,
          isPriceOfferApplied: existing.isPriceOfferApplied,
          priceOfferRuleKey: existing.priceOfferRuleKey,
          priceOfferDiscountPerUnit: existing.priceOfferDiscountPerUnit,
          priceOfferAppliedUnits: existing.priceOfferAppliedUnits,
          effectiveUnitPrice: existing.effectiveUnitPrice,
          lineSubtotal: existing.lineSubtotal,
        );
      } else {
        list[index].quantity = updatedQuantity;
      }
    } else {
      list.add(item);
    }
    notifyListeners();
    _saveCurrentCart();
  }

  void updateNote(String id, String note) {
    final list = _itemsMap[_currentType]!;
    final index = list.indexWhere((i) => i.id == id);
    if (index != -1) {
      list[index].specialNote = note;
      notifyListeners();
      _saveCurrentCart();
    }
  }

  void updateQuantity(String id, double newQuantity) {
    final list = _itemsMap[_currentType]!;
    final index = list.indexWhere((i) => i.id == id);
    if (index != -1 && newQuantity > 0) {
      list[index].quantity = newQuantity;
      notifyListeners();
      _saveCurrentCart();
    } else if (newQuantity <= 0) {
      removeItem(id);
    }
    if (list.isEmpty && _recalledItemsMap[_currentType]!.isEmpty) {
      _clearMetadata(_currentType);
    }
  }

  void removeItem(String id) {
    final list = _itemsMap[_currentType]!;
    list.removeWhere((i) => i.id == id);
    if (list.isEmpty && _recalledItemsMap[_currentType]!.isEmpty) {
      _clearMetadata(_currentType);
    }
    notifyListeners();
    _saveCurrentCart();
  }

  void _clearMetadata(CartType type) {
    _recalledBillIdMap[type] = null;
    _selectedKitchenIdMap[type] = null;
    _selectedKitchenNameMap[type] = null;
    _customerNameMap[type] = null;
    _customerPhoneMap[type] = null;
    _customerDetailsPromptSkippedMap[type] = false;
    _draftOwnerNameMap[type] = null;
    _selectedTableMap[type] = null;
    _selectedSectionMap[type] = null;
    _preferHomeCategoriesUiMap[type] = false;
    _homeTopCategoriesSeedMap[type] = const <Map<String, dynamic>>[];
  }

  void clearCart() {
    _itemsMap[_currentType]!.clear();
    _recalledItemsMap[_currentType]!.clear();
    _clearMetadata(_currentType);
    notifyListeners();
    _saveCurrentCart();
  }

  Future<void> clearAllDrafts({bool notify = true}) async {
    for (final type in CartType.values) {
      _itemsMap[type]!.clear();
      _recalledItemsMap[type]!.clear();
      _clearMetadata(type);
    }
    _branchId = null;

    final prefs = await SharedPreferences.getInstance();
    const draftStorageBases = <String>[
      'cart',
      'recalledItems',
      'recalledBillId',
      'customerName',
      'customerPhone',
      'draftOwnerName',
      'selectedTable',
      'selectedSection',
      'selectedKitchenId',
      'selectedKitchenName',
      'preferHomeCategoriesUi',
      'homeTopCategoriesSeed',
      'customerDetailsPromptSkipped',
    ];

    for (final type in CartType.values) {
      for (final base in draftStorageBases) {
        await prefs.remove(_key(type, base));
      }
    }

    if (notify) {
      notifyListeners();
    }
  }

  bool _isSharedTablesSection(String? section) {
    return (section ?? '').trim().toLowerCase() ==
        sharedTablesSectionName.toLowerCase();
  }

  void startSharedTableOrder({
    bool preserveActiveItems = false,
    String? tableNumber,
  }) {
    final type = _currentType;
    final preservedItems = preserveActiveItems
        ? List<CartItem>.from(_itemsMap[type]!)
        : const <CartItem>[];

    _itemsMap[type]!.clear();
    _recalledItemsMap[type]!.clear();
    _clearMetadata(type);

    if (preserveActiveItems) {
      _itemsMap[type] = List<CartItem>.from(preservedItems);
      final trimmedTable = tableNumber?.trim();
      if (trimmedTable != null && trimmedTable.isNotEmpty) {
        _selectedTableMap[type] = trimmedTable;
      }
    }

    _selectedSectionMap[type] = sharedTablesSectionName;
    notifyListeners();
    _saveCurrentCart();
  }

  void setCurrentDraftHomeCategoriesUi({
    required bool enabled,
    List<Map<String, dynamic>> homeTopCategories =
        const <Map<String, dynamic>>[],
    bool notify = false,
  }) {
    final type = _currentType;
    _preferHomeCategoriesUiMap[type] = enabled;
    _homeTopCategoriesSeedMap[type] = enabled
        ? homeTopCategories
              .map((item) => Map<String, dynamic>.from(item))
              .toList(growable: false)
        : const <Map<String, dynamic>>[];
    if (notify) {
      notifyListeners();
    }
    _saveCurrentCart();
  }

  void setSelectedTable(String? table, String? section) {
    // If switching tables or starting a new selection, clear existing cart data for that type
    if (_selectedTableMap[_currentType] != table ||
        _selectedSectionMap[_currentType] != section) {
      _itemsMap[_currentType]!.clear();
      _recalledItemsMap[_currentType]!.clear();
      _clearMetadata(_currentType);
    }

    _selectedTableMap[_currentType] = table;
    _selectedSectionMap[_currentType] = section;
    notifyListeners();
    _saveCurrentCart();
  }

  void setSelectedTableMetadata(String? table, String? section) {
    _selectedTableMap[_currentType] = table;
    _selectedSectionMap[_currentType] = section;
    notifyListeners();
    _saveCurrentCart();
  }

  void setCustomerDetails({String? name, String? phone}) {
    final trimmedName = name?.trim();
    final trimmedPhone = phone?.trim();

    _customerNameMap[_currentType] =
        (trimmedName == null || trimmedName.isEmpty) ? null : trimmedName;
    _customerPhoneMap[_currentType] =
        (trimmedPhone == null || trimmedPhone.isEmpty) ? null : trimmedPhone;
    final hasCustomerDetails =
        _customerNameMap[_currentType] != null ||
        _customerPhoneMap[_currentType] != null;
    if (hasCustomerDetails) {
      _customerDetailsPromptSkippedMap[_currentType] = false;
    }

    notifyListeners();
    _saveCurrentCart();
  }

  void setCustomerDetailsPromptSkipped(bool skipped, {bool notify = false}) {
    _customerDetailsPromptSkippedMap[_currentType] = skipped;
    if (notify) {
      notifyListeners();
    }
    _saveCurrentCart();
  }

  void setDraftOwnerName(String? name) {
    final trimmedName = name?.trim();
    _draftOwnerNameMap[_currentType] =
        (trimmedName == null || trimmedName.isEmpty) ? null : trimmedName;
    notifyListeners();
    _saveCurrentCart();
  }

  String? draftOwnerNameFor(CartType type) => _draftOwnerNameMap[type];

  bool hasDraftForTableSelection({
    required String table,
    required String section,
  }) {
    final type = CartType.table;
    final normalizedTable = table.trim();
    final normalizedSection = section.trim().toLowerCase();
    final currentTable = _selectedTableMap[type]?.trim();
    final currentSection = (_selectedSectionMap[type] ?? '')
        .trim()
        .toLowerCase();

    if (currentTable != normalizedTable ||
        currentSection != normalizedSection) {
      return false;
    }

    return _recalledBillIdMap[type] != null ||
        _itemsMap[type]!.isNotEmpty ||
        _recalledItemsMap[type]!.isNotEmpty ||
        (_customerNameMap[type]?.trim().isNotEmpty ?? false) ||
        (_customerPhoneMap[type]?.trim().isNotEmpty ?? false);
  }

  void loadKOTItems(
    List<CartItem> items, {
    String? billId,
    String? cName,
    String? cPhone,
    String? tName,
    String? tSection,
    String? kitchenId,
    String? kitchenName,
  }) {
    // Drafting Mode: Move existing items to recalledItems and clear active items
    _recalledItemsMap[_currentType] = List.from(items);
    _itemsMap[_currentType] = [];

    _recalledBillIdMap[_currentType] = billId;
    _customerNameMap[_currentType] = cName;
    _customerPhoneMap[_currentType] = cPhone;
    _selectedTableMap[_currentType] = tName;
    _selectedSectionMap[_currentType] = tSection;
    _preferHomeCategoriesUiMap[_currentType] = false;
    _homeTopCategoriesSeedMap[_currentType] = const <Map<String, dynamic>>[];
    if (kitchenId != null) {
      _selectedKitchenIdMap[_currentType] = kitchenId;
    }
    if (kitchenName != null) {
      _selectedKitchenNameMap[_currentType] = kitchenName;
    }
    notifyListeners();
    _saveCurrentCart();
  }

  void setBranchId(String? branchId) {
    _branchId = branchId;
  }

  void setGstMode(String mode) {
    if (mode == 'inclusive' || mode == 'exclusive') {
      _gstMode = mode;
      notifyListeners();
    }
  }

  void setPrinterDetails(
    String? printerIp,
    int? printerPort,
    String? printerProtocol,
  ) {
    _printerIp = printerIp;
    if (printerPort != null) _printerPort = printerPort;
    if (printerProtocol != null && printerProtocol.isNotEmpty) {
      _printerProtocol = printerProtocol;
    }
    notifyListeners();
  }

  String _key(CartType type, String base) => '${type.name}_$base';

  Future<void> _saveCurrentCart() async {
    final prefs = await SharedPreferences.getInstance();
    final type = _currentType;

    // Save active draft
    final cartList = _itemsMap[type]!;
    final cartJson = cartList.map((item) => item.toJson()).toList();
    await prefs.setString(_key(type, 'cart'), jsonEncode(cartJson));

    // Save recalled items
    final recalledList = _recalledItemsMap[type]!;
    final recalledJson = recalledList.map((item) => item.toJson()).toList();
    await prefs.setString(
      _key(type, 'recalledItems'),
      jsonEncode(recalledJson),
    );

    final recalledId = _recalledBillIdMap[type];
    if (recalledId != null &&
        (cartList.isNotEmpty || recalledList.isNotEmpty)) {
      await prefs.setString(_key(type, 'recalledBillId'), recalledId);
    } else {
      await prefs.remove(_key(type, 'recalledBillId'));
    }

    void saveOrRemove(String base, String? value) async {
      if (value != null) {
        await prefs.setString(_key(type, base), value);
      } else {
        await prefs.remove(_key(type, base));
      }
    }

    saveOrRemove('customerName', _customerNameMap[type]);
    saveOrRemove('customerPhone', _customerPhoneMap[type]);
    saveOrRemove('draftOwnerName', _draftOwnerNameMap[type]);
    saveOrRemove('selectedTable', _selectedTableMap[type]);
    saveOrRemove('selectedSection', _selectedSectionMap[type]);
    saveOrRemove('selectedKitchenId', _selectedKitchenIdMap[type]);
    saveOrRemove('selectedKitchenName', _selectedKitchenNameMap[type]);
    await prefs.setBool(
      _key(type, 'preferHomeCategoriesUi'),
      _preferHomeCategoriesUiMap[type] == true,
    );
    await prefs.setBool(
      _key(type, 'customerDetailsPromptSkipped'),
      _customerDetailsPromptSkippedMap[type] == true,
    );
    final homeTopCategoriesSeed = _homeTopCategoriesSeedMap[type]!;
    if (homeTopCategoriesSeed.isNotEmpty) {
      await prefs.setString(
        _key(type, 'homeTopCategoriesSeed'),
        jsonEncode(homeTopCategoriesSeed),
      );
    } else {
      await prefs.remove(_key(type, 'homeTopCategoriesSeed'));
    }
  }

  Future<void> _loadCarts() async {
    final prefs = await SharedPreferences.getInstance();
    final gstModeString = prefs.getString('gstMode');
    if (gstModeString != null) {
      _gstMode = gstModeString;
    }
    for (var type in CartType.values) {
      // Load active draft
      final cartString = prefs.getString(_key(type, 'cart'));
      if (cartString != null) {
        final List<dynamic> cartJson = jsonDecode(cartString);
        _itemsMap[type] = cartJson
            .map((json) => CartItem.fromJson(json))
            .toList();
      }

      // Load recalled items
      final recalledString = prefs.getString(_key(type, 'recalledItems'));
      if (recalledString != null) {
        final List<dynamic> recalledJson = jsonDecode(recalledString);
        _recalledItemsMap[type] = recalledJson
            .map((json) => CartItem.fromJson(json))
            .toList();
      }

      _recalledBillIdMap[type] = prefs.getString(_key(type, 'recalledBillId'));
      _customerNameMap[type] = prefs.getString(_key(type, 'customerName'));
      _customerPhoneMap[type] = prefs.getString(_key(type, 'customerPhone'));
      _draftOwnerNameMap[type] = prefs.getString(_key(type, 'draftOwnerName'));
      _selectedTableMap[type] = prefs.getString(_key(type, 'selectedTable'));
      _selectedSectionMap[type] = prefs.getString(
        _key(type, 'selectedSection'),
      );
      _selectedKitchenIdMap[type] = prefs.getString(
        _key(type, 'selectedKitchenId'),
      );
      _selectedKitchenNameMap[type] = prefs.getString(
        _key(type, 'selectedKitchenName'),
      );
      _preferHomeCategoriesUiMap[type] =
          prefs.getBool(_key(type, 'preferHomeCategoriesUi')) ?? false;
      _customerDetailsPromptSkippedMap[type] =
          prefs.getBool(_key(type, 'customerDetailsPromptSkipped')) ?? false;
      final homeTopCategoriesSeed = prefs.getString(
        _key(type, 'homeTopCategoriesSeed'),
      );
      if (homeTopCategoriesSeed != null && homeTopCategoriesSeed.isNotEmpty) {
        try {
          final decoded = jsonDecode(homeTopCategoriesSeed);
          if (decoded is List) {
            _homeTopCategoriesSeedMap[type] = decoded
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList(growable: false);
          } else {
            _homeTopCategoriesSeedMap[type] = const <Map<String, dynamic>>[];
          }
        } catch (_) {
          _homeTopCategoriesSeedMap[type] = const <Map<String, dynamic>>[];
        }
      } else {
        _homeTopCategoriesSeedMap[type] = const <Map<String, dynamic>>[];
      }
    }
    notifyListeners();
  }

  /// 🧾 Submits billing and returns the generated invoice number
  Future<String?> submitBilling(BuildContext context) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (token == null) throw Exception('No token found. Please login again.');

      // Merge items for submission
      final mergedItems = [...recalledItems, ...cartItems];

      final items = mergedItems.map((item) => item.toBillingPayload()).toList();

      final hasTableDetailsForSubmit =
          _currentType == CartType.table &&
          ((selectedSection?.trim().isNotEmpty ?? false) ||
              (selectedTable?.trim().isNotEmpty ?? false));
      final payload = <String, dynamic>{
        'branch': _branchId,
        'items': items,
        'totalAmount': total,
        'notes': cartItems
            .where(
              (item) =>
                  item.specialNote != null && item.specialNote!.isNotEmpty,
            )
            .map((item) => '${item.name}: ${item.specialNote}')
            .join(', '),
      };
      final currentTableNumber = selectedTable?.trim() ?? '';
      String finalTableNumber = currentTableNumber.isEmpty
          ? 'T${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}'
          : currentTableNumber;

      String finalSection = selectedSection ?? '';
      if (selectedSection == sharedTablesSectionName &&
          !finalTableNumber.contains('-S-')) {
        finalTableNumber =
            '$finalTableNumber-S-${DateTime.now().millisecondsSinceEpoch.toString().substring(10)}';
        finalSection = 'AC';
      }

      if (hasTableDetailsForSubmit) {
        payload['tableDetails'] = {
          'section': finalSection,
          'tableNumber': finalTableNumber,
        };
      }
      final body = jsonEncode(payload);

      final response = await http.post(
        Uri.parse('https://app.theblackforestcakes.com/api/billings'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
          http.idempotencyHeaderName: http.generateIdempotencyKey(
            scope: 'billings-create',
          ),
        },
        body: body,
      );

      if (response.statusCode == 201 || response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final invoiceNumber = data['invoiceNumber'] ?? 'N/A';
        clearCart();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✅ Billing Successful — Invoice: $invoiceNumber'),
          ),
        );
        return invoiceNumber;
      } else {
        String msg = 'Failed to submit billing (${response.statusCode})';
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map) {
            String serverMsg = decoded['message']?.toString() ?? decoded['error']?.toString() ?? '';
            if (serverMsg.isEmpty && decoded['errors'] is List && (decoded['errors'] as List).isNotEmpty) {
              final first = (decoded['errors'] as List).first;
              if (first is Map && first['message'] != null) {
                serverMsg = first['message'].toString();
              } else if (first is String) {
                serverMsg = first;
              }
            }
            if (serverMsg.isNotEmpty) msg = serverMsg;
          }
        } catch (_) {}
        throw Exception(msg);
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().replaceAll('Exception: ', ''),
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return null;
    }
  }

  Future<void> updateRecalledItemStatus(
    BuildContext context,
    int index,
    String newStatus,
  ) async {
    final list = _recalledItemsMap[_currentType]!;
    if (index < 0 || index >= list.length) return;

    final item = list[index];
    if (item.isOfferFreeItem || item.isRandomCustomerOfferItem) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Offer items are read-only'),
          duration: Duration(seconds: 1),
        ),
      );
      return;
    }
    final oldStatus = item.status;

    // 1. Optimistic Update
    final updatedItem = CartItem(
      id: item.id,
      billingItemId: item.billingItemId,
      name: item.name,
      price: item.price,
      gstPercent: item.gstPercent,
      imageUrl: item.imageUrl,
      quantity: item.quantity,
      unit: item.unit,
      department: item.department,
      categoryId: item.categoryId,
      specialNote: item.specialNote,
      status: newStatus,
      isOfferFreeItem: item.isOfferFreeItem,
      offerRuleKey: item.offerRuleKey,
      offerTriggerProductId: item.offerTriggerProductId,
      isRandomCustomerOfferItem: item.isRandomCustomerOfferItem,
      randomCustomerOfferCampaignCode: item.randomCustomerOfferCampaignCode,
      isPriceOfferApplied: item.isPriceOfferApplied,
      priceOfferRuleKey: item.priceOfferRuleKey,
      priceOfferDiscountPerUnit: item.priceOfferDiscountPerUnit,
      priceOfferAppliedUnits: item.priceOfferAppliedUnits,
      effectiveUnitPrice: item.effectiveUnitPrice,
      lineSubtotal: item.lineSubtotal,
    );
    list[index] = updatedItem;
    notifyListeners();

    // 2. API Call
    try {
      final billId = recalledBillId;
      if (billId == null) throw Exception("No bill ID found");

      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (token == null) throw Exception('No token found');

      // Construct the full updated items list for the PATCH request
      // We must map ALL recalled items back to the API format
      final itemsPayload = list.map((i) => i.toBillingPayload()).toList();

      final response = await http.patch(
        Uri.parse('https://app.theblackforestcakes.com/api/billings/$billId'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
          http.idempotencyHeaderName: http.generateIdempotencyKey(
            scope: 'billings-update-$billId',
          ),
        },
        body: jsonEncode({'items': itemsPayload}),
      );

      if (response.statusCode != 200) {
        throw Exception('Failed to update status: ${response.statusCode}');
      }

      // If cancelled, remove from local list to hide from UI
      if (newStatus == 'cancelled') {
        list.removeAt(index);
        final type = _currentType;
        final hasRecalledItems = _recalledItemsMap[type]!.isNotEmpty;
        final hasActiveCartItems = _itemsMap[type]!.isNotEmpty;

        if (!hasRecalledItems) {
          if (!hasActiveCartItems) {
            // The recalled order is fully cancelled. Reset metadata so the next
            // table order starts as a fresh customer/order flow.
            final preservedTable = _selectedTableMap[type];
            final preservedSection = _selectedSectionMap[type];
            _clearMetadata(type);
            _selectedTableMap[type] = preservedTable;
            _selectedSectionMap[type] = preservedSection;
          } else {
            // Keep the in-progress draft, but don't attach future submits to the
            // now-drained recalled bill.
            _recalledBillIdMap[type] = null;
          }
        }
      }
      notifyListeners();
      _saveCurrentCart();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Item marked as $newStatus'),
          backgroundColor: newStatus == 'cancelled'
              ? Colors.orange
              : Colors.green,
          duration: const Duration(seconds: 1),
        ),
      );
    } catch (e) {
      // 3. Revert on Failure
      list[index] = CartItem(
        id: item.id,
        billingItemId: item.billingItemId,
        name: item.name,
        price: item.price,
        gstPercent: item.gstPercent,
        imageUrl: item.imageUrl,
        quantity: item.quantity,
        unit: item.unit,
        department: item.department,
        categoryId: item.categoryId,
        specialNote: item.specialNote,
        status: oldStatus,
        isOfferFreeItem: item.isOfferFreeItem,
        offerRuleKey: item.offerRuleKey,
        offerTriggerProductId: item.offerTriggerProductId,
        isRandomCustomerOfferItem: item.isRandomCustomerOfferItem,
        randomCustomerOfferCampaignCode: item.randomCustomerOfferCampaignCode,
        isPriceOfferApplied: item.isPriceOfferApplied,
        priceOfferRuleKey: item.priceOfferRuleKey,
        priceOfferDiscountPerUnit: item.priceOfferDiscountPerUnit,
        priceOfferAppliedUnits: item.priceOfferAppliedUnits,
        effectiveUnitPrice: item.effectiveUnitPrice,
        lineSubtotal: item.lineSubtotal,
      );
      notifyListeners();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Network error: Check your internet'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> refreshRecalledBill() async {
    final billId = recalledBillId;
    if (billId == null) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (token == null) return;

      final response = await http.get(
        Uri.parse('https://app.theblackforestcakes.com/api/billings/$billId'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final List<dynamic> serverItems = data['items'] ?? [];
        final localRecalled = _recalledItemsMap[_currentType]!;

        double toSafeDouble(dynamic value) {
          if (value is num) return value.toDouble();
          if (value is String) {
            return double.tryParse(value) ?? 0.0;
          }
          return 0.0;
        }

        double? readOptionalMoney(dynamic source, List<String> keys) {
          if (source is! Map) return null;
          final map = Map<String, dynamic>.from(source);
          for (final key in keys) {
            if (!map.containsKey(key)) continue;
            final value = map[key];
            if (value == null) continue;
            if (value is num) return value.toDouble();
            if (value is String) {
              final parsed = double.tryParse(value);
              if (parsed != null) return parsed;
            }
          }
          return null;
        }

        bool changed = false;
        final Set<int> matchedIndices = {};

        for (var sItem in serverItems) {
          final serverItemID = sItem['id']?.toString();
          final pid = (sItem['product'] is Map)
              ? sItem['product']['id']?.toString()
              : sItem['product']?.toString();
          final sStatus = sItem['status']?.toString().toLowerCase();
          final sIsOfferFreeItem = sItem['isOfferFreeItem'] == true;
          final sNotesValue = (sItem['notes'] ?? sItem['specialNote'] ?? '')
              .toString()
              .trim();
          final sIsRandomCustomerOfferItem =
              sItem['isRandomCustomerOfferItem'] == true ||
              sNotesValue.toUpperCase() == 'RANDOM CUSTOMER OFFER';
          final sRandomCustomerOfferCampaignCode =
              sItem['randomCustomerOfferCampaignCode']?.toString();
          final sIsReadOnlyOfferItem =
              sIsOfferFreeItem || sIsRandomCustomerOfferItem;
          final sOfferRuleKey = sItem['offerRuleKey']?.toString();
          final sOfferTriggerProduct = sItem['offerTriggerProduct'];
          final sOfferTriggerProductId = sOfferTriggerProduct is Map
              ? sOfferTriggerProduct['id']?.toString()
              : sOfferTriggerProduct?.toString();
          final sIsPriceOfferApplied = sItem['isPriceOfferApplied'] == true;
          final sPriceOfferRuleKey = sItem['priceOfferRuleKey']?.toString();
          final sPriceOfferDiscountPerUnit = toSafeDouble(
            sItem['priceOfferDiscountPerUnit'],
          );
          final sPriceOfferAppliedUnits = toSafeDouble(
            sItem['priceOfferAppliedUnits'],
          );
          final hasEffectiveUnitPrice =
              sItem is Map && sItem.containsKey('effectiveUnitPrice');
          final sEffectiveUnitPrice = hasEffectiveUnitPrice
              ? (sIsReadOnlyOfferItem
                    ? 0.0
                    : toSafeDouble(sItem['effectiveUnitPrice']))
              : null;
          final sQuantity = sIsRandomCustomerOfferItem
              ? 1.0
              : toSafeDouble(sItem['quantity']);
          final sPrice = sIsReadOnlyOfferItem
              ? 0.0
              : toSafeDouble(
                  sItem['effectiveUnitPrice'] ??
                      sItem['unitPrice'] ??
                      sItem['price'],
                );
          final hasSubtotal = sItem is Map && sItem.containsKey('subtotal');
          final sExpectedLineTotalFromPrice = (sPrice * sQuantity) < 0
              ? 0.0
              : (sPrice * sQuantity);
          final sExplicitLineTotal = readOptionalMoney(sItem, [
            'finalLineTotal',
            'lineTotalInclusive',
            'lineTotal',
            'finalAmount',
            'amount',
          ]);
          final sSubtotalValue = hasSubtotal
              ? toSafeDouble(sItem['subtotal'])
              : null;
          final sTaxableValue = readOptionalMoney(sItem, [
            'taxableAmount',
            'taxable',
            'subTotal',
            'sub_total',
          ]);

          double sGstPercent = CartItem.extractEffectiveGstPercent(
            sItem['product'],
            branchId: _branchId,
          );
          if (sGstPercent <= 0) {
            sGstPercent = CartItem.parsePercent(
              sItem['gstRate'] ??
                  sItem['gstPercent'] ??
                  sItem['gst'] ??
                  sItem['taxPercent'],
            );
          }
          final sSubtotal = sIsRandomCustomerOfferItem
              ? 0.0
              : sSubtotalValue != null
              ? sSubtotalValue
              : sTaxableValue != null
              ? sTaxableValue
              : sExplicitLineTotal != null && sExplicitLineTotal > 0
              ? (sGstPercent > 0
                    ? (sExplicitLineTotal * 100) / (100 + sGstPercent)
                    : sExplicitLineTotal)
              : sExpectedLineTotalFromPrice > 0
              ? sExpectedLineTotalFromPrice
              : sSubtotalValue;

          // Prefer matching by billing sub-item ID, fallback to product ID.
          int idx = -1;
          if (serverItemID != null && serverItemID.isNotEmpty) {
            for (int i = 0; i < localRecalled.length; i++) {
              if (!matchedIndices.contains(i) &&
                  localRecalled[i].billingItemId == serverItemID) {
                idx = i;
                matchedIndices.add(i);
                break;
              }
            }
          }
          if (idx == -1) {
            for (int i = 0; i < localRecalled.length; i++) {
              if (!matchedIndices.contains(i) && localRecalled[i].id == pid) {
                idx = i;
                matchedIndices.add(i);
                break;
              }
            }
          }

          if (idx != -1) {
            final lItem = localRecalled[idx];
            final resolvedServerGstPercent = sGstPercent > 0
                ? sGstPercent
                : lItem.gstPercent;
            final shouldUpdate =
                lItem.status != sStatus ||
                lItem.isOfferFreeItem != sIsOfferFreeItem ||
                lItem.isRandomCustomerOfferItem != sIsRandomCustomerOfferItem ||
                lItem.randomCustomerOfferCampaignCode !=
                    sRandomCustomerOfferCampaignCode ||
                lItem.offerRuleKey != sOfferRuleKey ||
                lItem.offerTriggerProductId != sOfferTriggerProductId ||
                lItem.isPriceOfferApplied != sIsPriceOfferApplied ||
                lItem.priceOfferRuleKey != sPriceOfferRuleKey ||
                (lItem.priceOfferDiscountPerUnit - sPriceOfferDiscountPerUnit)
                        .abs() >
                    0.001 ||
                (lItem.priceOfferAppliedUnits - sPriceOfferAppliedUnits).abs() >
                    0.001 ||
                (lItem.effectiveUnitPrice ?? -1) !=
                    (sEffectiveUnitPrice ?? -1) ||
                ((lItem.lineSubtotal ?? -1) - (sSubtotal ?? -1)).abs() >
                    0.001 ||
                (lItem.gstPercent - resolvedServerGstPercent).abs() > 0.001 ||
                lItem.billingItemId != serverItemID ||
                (lItem.price - sPrice).abs() > 0.001 ||
                (lItem.quantity - sQuantity).abs() > 0.001;
            if (shouldUpdate) {
              final updatedQuantity = sQuantity > 0
                  ? sQuantity
                  : lItem.quantity;
              final updatedLineSubtotal =
                  sSubtotal ?? (sPrice * updatedQuantity);
              localRecalled[idx] = CartItem(
                id: lItem.id,
                billingItemId: serverItemID ?? lItem.billingItemId,
                name: lItem.name,
                price: sPrice,
                gstPercent: resolvedServerGstPercent,
                imageUrl: lItem.imageUrl,
                quantity: updatedQuantity,
                unit: lItem.unit,
                department: lItem.department,
                categoryId: lItem.categoryId,
                specialNote: lItem.specialNote,
                status: sStatus,
                isOfferFreeItem: sIsOfferFreeItem,
                offerRuleKey: sOfferRuleKey,
                offerTriggerProductId: sOfferTriggerProductId,
                isRandomCustomerOfferItem: sIsRandomCustomerOfferItem,
                randomCustomerOfferCampaignCode:
                    sRandomCustomerOfferCampaignCode,
                isPriceOfferApplied: sIsPriceOfferApplied,
                priceOfferRuleKey: sPriceOfferRuleKey,
                priceOfferDiscountPerUnit: sPriceOfferDiscountPerUnit,
                priceOfferAppliedUnits: sPriceOfferAppliedUnits,
                effectiveUnitPrice: sEffectiveUnitPrice,
                lineSubtotal: updatedLineSubtotal,
              );
              changed = true;
            }
          }
        }

        if (changed) {
          notifyListeners();
          _saveCurrentCart();
        }
      }
    } catch (e) {
      debugPrint("Error refreshing bill: $e");
    }
  }

  Future<void> syncKitchenNotifications() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      final userId = prefs.getString('user_id');
      final branchId = prefs.getString('branchId');
      final sourceStatus = loadKotStatusSourceFromPrefs(prefs);

      if (token == null || userId == null) return;
      final normalizedUserId = userId.trim();
      final normalizedBranchId = branchId?.trim() ?? '';
      final userRole = (prefs.getString('role') ?? '').trim().toLowerCase();
      final chefCatList =
          prefs.getStringList('chef_assigned_category_ids') ?? <String>[];
      final chefCatIds = chefCatList.toSet();
      final isChef = userRole == 'chef' || (userRole == 'kitchen' && chefCatIds.isNotEmpty);

      if (isChef && chefCatIds.isEmpty) {
        if (_kitchenNotifications.isNotEmpty) {
          _kitchenNotifications.clear();
          notifyListeners();
        }
        return;
      }
      final userKeys =
          WaiterCallRangeFilterService.resolveCandidateUserKeysFromPrefs(prefs);
      final assignedRows = normalizedBranchId.isEmpty
          ? const <WaiterCallRangeSelection>[]
          : WaiterCallRangeFilterService.readSelectionsForAnyUser(
              prefs: prefs,
              userKeys: userKeys,
              branchId: normalizedBranchId,
            );
      final hasSelectedTableRows = assignedRows.isNotEmpty;

      final cachedTablesRaw = prefs.getString(
        'cached_tables_$normalizedBranchId',
      );
      List<dynamic> cachedTables = [];
      if (cachedTablesRaw != null) {
        try {
          cachedTables = jsonDecode(cachedTablesRaw) as List<dynamic>;
        } catch (_) {}
      }

      if (cachedTables.isEmpty &&
          normalizedBranchId.isNotEmpty &&
          token.isNotEmpty) {
        try {
          final tablesResponse = await http
              .get(
                Uri.parse(
                  'https://app.theblackforestcakes.com/api/tables?where[branch][equals]=$normalizedBranchId&limit=1&depth=1',
                ),
                headers: {'Authorization': 'Bearer $token'},
              )
              .timeout(const Duration(seconds: 5));
          if (tablesResponse.statusCode == 200) {
            final tablesData = jsonDecode(tablesResponse.body);
            final List<dynamic> allDocs = tablesData['docs'] ?? [];
            final dynamic branchDoc = allDocs.isNotEmpty ? allDocs.first : null;
            if (branchDoc != null) {
              final List<dynamic> sections = branchDoc['sections'] ?? [];
              if (sections.isNotEmpty) {
                cachedTables = sections;
                await prefs.setString(
                  'cached_tables_$normalizedBranchId',
                  jsonEncode(sections),
                );
              }
            }
          }
        } catch (e) {
          debugPrint('Error fetching tables fallback in CartProvider: $e');
        }
      }

      Map<String, dynamic> asMap(dynamic value) => value is Map
          ? Map<String, dynamic>.from(value)
          : const <String, dynamic>{};
      String asText(dynamic value) => value?.toString().trim() ?? '';
      String resolveId(dynamic value) {
        if (value is Map) {
          final map = Map<String, dynamic>.from(value);
          final id = asText(map['id']);
          if (id.isNotEmpty) return id;
          final nestedId = asText(map['_id']);
          if (nestedId.isNotEmpty) return nestedId;
          return asText(map[r'$oid']);
        }
        return asText(value);
      }

      String resolveBillId(Map<String, dynamic> bill) {
        final id = asText(bill['id']);
        if (id.isNotEmpty) return id;
        final nestedId = asText(bill['_id']);
        if (nestedId.isNotEmpty) return nestedId;
        return asText(bill[r'$oid']);
      }

      String resolveSection(Map<String, dynamic> bill) {
        final tableDetails = asMap(bill['tableDetails']);
        final table = asMap(bill['table']);
        final tableSection = asMap(table['section']);

        // Prefer canonical section name from populated table relation.
        final sectionName = asText(tableSection['name']);
        if (sectionName.isNotEmpty) return sectionName;

        final section = asText(tableDetails['section']);
        if (section.isNotEmpty) return section;

        return asText(table['section']);
      }

      String resolveTableNumberToken(Map<String, dynamic> bill) {
        final tableDetails = asMap(bill['tableDetails']);
        final fromDetails = asText(tableDetails['tableNumber']);
        if (fromDetails.isNotEmpty) return fromDetails;

        final table = asMap(bill['table']);
        final tableName = asText(table['name']);
        if (tableName.isEmpty) return '';
        final parsed = WaiterCallRangeFilterService.parseTableToken(tableName);
        return parsed?.toString() ?? tableName;
      }

      String resolveTableLabel(Map<String, dynamic> bill) {
        final table = asMap(bill['table']);
        final tableName = asText(table['name']);
        if (tableName.isNotEmpty) return tableName;
        final tableNumber = resolveTableNumberToken(bill);
        if (tableNumber.isNotEmpty) return 'Table $tableNumber';
        return 'Kitchen';
      }

      bool isAssignedTableOrderForWaiter(Map<String, dynamic> bill) {
        if (assignedRows.isEmpty) {
          return false;
        }
        final section = resolveSection(bill);
        final tableToken = resolveTableNumberToken(bill);
        if (section.isEmpty || tableToken.isEmpty) {
          return false;
        }
        return WaiterCallRangeFilterService.shouldNotifyForCall(
          selections: assignedRows,
          section: section,
          tableNumber: tableToken,
        );
      }

      final now = DateTime.now();
      final todayStart = DateTime(
        now.year,
        now.month,
        now.day,
      ).toIso8601String();

      // Fetch today's active table bills in the branch. Waiter-specific filtering
      // is applied in-app so QR-origin bills can also be matched by table rows.
      String urlString =
          'https://app.theblackforestcakes.com/api/billings?where[status][in][0]=pending&where[status][in][1]=ordered&where[status][in][2]=confirmed&where[status][in][3]=prepared&where[createdAt][greater_than_equal]=$todayStart&limit=50&sort=-createdAt&depth=2';

      if (normalizedBranchId.isNotEmpty) {
        urlString += '&where[branch][equals]=$normalizedBranchId';
      }

      final response = await http.get(
        Uri.parse(urlString),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final List<dynamic> bills = data['docs'] ?? [];
        List<Map<String, dynamic>> readyItems = [];

        for (final rawBill in bills) {
          final bill = asMap(rawBill);
          if (bill.isEmpty) continue;

          final createdById = resolveId(bill['createdBy']);
          final isOwnedByWaiter =
              createdById.isNotEmpty && createdById == normalizedUserId;
          final isAssignedTableOrder = isAssignedTableOrderForWaiter(bill);
          final includeBill = hasSelectedTableRows
              ? isAssignedTableOrder
              : (isOwnedByWaiter || isAssignedTableOrder);
          if (!includeBill) {
            continue;
          }

          // Table allocation check
          final sectionName = resolveSection(bill);
          final tableNumStr = resolveTableNumberToken(bill);
          final tableNumber =
              WaiterCallRangeFilterService.parseTableToken(tableNumStr) ?? 0;
          if (tableNumber > 0 && sectionName.isNotEmpty) {
            bool isAllocated = true;
            if (userKeys.isNotEmpty) {
              final normalizedSearchSection =
                  WaiterCallRangeFilterService.normalizeSection(sectionName);
              bool sectionHasAnyAllocations = false;
              for (final section in cachedTables) {
                if (section is! Map) continue;
                final name = WaiterCallRangeFilterService.normalizeSection(
                  section['name']?.toString() ?? 'General',
                );
                if (name == normalizedSearchSection) {
                  final allocations = section['waiterAllocations'];
                  if (allocations is List && allocations.isNotEmpty) {
                    sectionHasAnyAllocations = true;
                    break;
                  }
                }
              }

              if (sectionHasAnyAllocations) {
                bool foundMatch = false;
                for (final section in cachedTables) {
                  if (section is! Map) continue;
                  final name = WaiterCallRangeFilterService.normalizeSection(
                    section['name']?.toString() ?? 'General',
                  );
                  if (name == normalizedSearchSection) {
                    final allocations = section['waiterAllocations'];
                    if (allocations is List) {
                      for (final alloc in allocations) {
                        if (alloc is! Map) continue;
                        final rawNum =
                            alloc['tableNumber']?.toString().trim() ?? '';
                        if (rawNum != tableNumber.toString()) continue;

                        final waiterVal = alloc['waiter'];
                        String waiterId = '';
                        String waiterName = '';
                        if (waiterVal is String) {
                          waiterId = waiterVal;
                        } else if (waiterVal is Map) {
                          waiterId = (waiterVal['id'] ?? waiterVal['_id'] ?? '')
                              .toString()
                              .trim();
                          waiterName =
                              (waiterVal['name'] ?? waiterVal['username'] ?? '')
                                  .toString()
                                  .trim()
                                  .toLowerCase();
                        }

                        for (final candidate in userKeys) {
                          if (candidate.isNotEmpty &&
                              (candidate == waiterId ||
                                  candidate.toLowerCase() == waiterName)) {
                            foundMatch = true;
                            break;
                          }
                        }
                      }
                    }
                  }
                  if (foundMatch) break;
                }
                isAllocated = foundMatch;
              }
            }

            if (!isAllocated) {
              continue;
            }
          }

          final billId = resolveBillId(bill);
          if (billId.isEmpty) continue;

          final tableLabel = resolveTableLabel(bill);
          final sectionLabel = resolveSection(bill);
          final items = bill['items'] as List?;
          if (items == null) continue;

          for (final item in items) {
            if (item is! Map) continue;
            final status = item['status']?.toString().toLowerCase();
            final String itemId =
                '${billId}_${item['name']}_${status}_${item['updatedAt']}';
            if (_readNotificationIds.contains(itemId)) continue;

            if (status == sourceStatus) {
              if (isChef) {
                final product = item['product'];
                String itemCatId = '';
                if (item['category'] != null) {
                  itemCatId = resolveId(item['category']);
                } else if (item['categoryId'] != null) {
                  itemCatId = asText(item['categoryId']);
                } else if (product is Map) {
                  if (product['category'] != null) {
                    itemCatId = resolveId(product['category']);
                  } else if (product['categoryId'] != null) {
                    itemCatId = asText(product['categoryId']);
                  }
                }
                if (itemCatId.isEmpty || !chefCatIds.contains(itemCatId)) {
                  continue;
                }
              }

              readyItems.add({
                'id': itemId,
                'billId': billId,
                'kotNumber': bill['kotNumber']?.toString() ?? 'N/A',
                'tableName': tableLabel,
                'sectionName': sectionLabel,
                'productName': item['name'],
                'quantity': item['quantity'],
                'unit': item['unit'],
                'status': status,
                'preparedAt': item['updatedAt'],
              });
            }
          }
        }

        if (readyItems.length != _kitchenNotifications.length ||
            readyItems.toString() != _kitchenNotifications.toString()) {
          // Check if there are genuinely NEW notification IDs to play sound
          final existingIds = _kitchenNotifications
              .map((n) => n['id'] as String)
              .toSet();
          final hasNewItems = readyItems.any(
            (n) => !existingIds.contains(n['id'] as String),
          );

          if (hasNewItems) {
            // _audioPlayer.play(AssetSource('sounds/order.wav'));

            // Show visual notification for new items
            final newItems = readyItems
                .where((n) => !existingIds.contains(n['id'] as String))
                .toList();

            if (newItems.isNotEmpty) {
              String bodyText;
              if (newItems.length == 1) {
                final item = newItems.first;
                bodyText =
                    "${item['quantity']} ${item['productName']} is ready";
              } else {
                final names = newItems
                    .take(2)
                    .map((n) => "${n['quantity']} ${n['productName']}")
                    .join(", ");
                bodyText =
                    "$names${newItems.length > 2 ? ' +${newItems.length - 2} more' : ''} ready";
              }

              // NotificationService().showNotification(
              //   id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
              //   title: 'Kitchen Ready',
              //   body: bodyText,
              //   payload: newItems.first['billId'],
              // );
            }
          }

          _kitchenNotifications = readyItems;
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint("Error syncing kitchen notifications: $e");
    }
  }

  Future<void> openBillAndNavigate(BuildContext context, String billId) async {
    final trimmedBillId = billId.trim();
    const nonBillPayloads = {
      'call_incoming',
      'auto_punch_in',
      'profile',
      'chat',
    };
    if (trimmedBillId.isEmpty ||
        nonBillPayloads.contains(trimmedBillId) ||
        trimmedBillId.startsWith('call_') ||
        trimmedBillId.startsWith('chat:')) {
      debugPrint("Ignoring invalid billId in openBillAndNavigate: $billId");
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(child: CircularProgressIndicator()),
    );

    try {
      await loadBillFromServer(trimmedBillId);

      if (!context.mounted) return;
      Navigator.pop(context); // Close loading

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const CartPage()),
      );
    } catch (e) {
      if (context.mounted) {
        if (Navigator.canPop(context)) Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> loadBillFromServer(String billId) async {
    final trimmedBillId = billId.trim();
    const nonBillPayloads = {
      'call_incoming',
      'auto_punch_in',
      'profile',
      'chat',
    };
    if (trimmedBillId.isEmpty ||
        nonBillPayloads.contains(trimmedBillId) ||
        trimmedBillId.startsWith('call_') ||
        trimmedBillId.startsWith('chat:')) {
      debugPrint("Skipping invalid billId for loadBillFromServer: $billId");
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    if (token == null) throw Exception("No token");

    final response = await http.get(
      Uri.parse('https://app.theblackforestcakes.com/api/billings/$trimmedBillId?depth=3'),
      headers: {'Authorization': 'Bearer $token'},
    );

    if (response.statusCode == 200) {
      markBillAsRead(billId);
      final bill = jsonDecode(response.body);

      double toSafeDouble(dynamic value) {
        if (value is num) return value.toDouble();
        if (value is String) {
          return double.tryParse(value) ?? 0.0;
        }
        return 0.0;
      }

      double? readOptionalMoney(
        Map<String, dynamic> source,
        List<String> keys,
      ) {
        for (final key in keys) {
          if (!source.containsKey(key)) continue;
          final value = source[key];
          if (value == null) continue;
          if (value is num) return value.toDouble();
          if (value is String) {
            final parsed = double.tryParse(value);
            if (parsed != null) return parsed;
          }
        }
        return null;
      }

      List<CartItem> recalledItems = (bill['items'] as List)
          .where((item) => item['status']?.toString() != 'cancelled')
          .map((item) {
            final itemMap = item is Map
                ? Map<String, dynamic>.from(item)
                : <String, dynamic>{};
            final prod = item['product'];
            final String pid = (prod is Map)
                ? (prod['id'] ?? prod['_id'] ?? prod[r'$oid']).toString()
                : prod.toString();

            final imageUrl = CartItem.resolveImageUrlFromProduct(
              prod,
              itemMap: itemMap,
            );
            String? dept;
            String? cid;

            if (prod is Map) {
              if (prod['department'] != null) {
                dept = (prod['department'] is Map)
                    ? prod['department']['name']
                    : prod['department'];
              } else if (prod['category'] != null && prod['category'] is Map) {
                final category = prod['category'] as Map;
                if (category['department'] != null) {
                  final catDept = category['department'];
                  dept = (catDept is Map) ? catDept['name'] : catDept;
                }
              }
              if (prod['category'] != null) {
                cid = (prod['category'] is Map)
                    ? prod['category']['id']
                    : prod['category'];
              }
            }

            final isOfferFreeItem = itemMap['isOfferFreeItem'] == true;
            final notesValue =
                (itemMap['notes'] ?? itemMap['specialNote'] ?? '')
                    .toString()
                    .trim();
            final isRandomCustomerOfferItem =
                itemMap['isRandomCustomerOfferItem'] == true ||
                notesValue.toUpperCase() == 'RANDOM CUSTOMER OFFER';
            final isReadOnlyOfferItem =
                isOfferFreeItem || isRandomCustomerOfferItem;
            final hasSubtotal = itemMap.containsKey('subtotal');
            final productGstPercent = CartItem.extractEffectiveGstPercent(
              prod,
              branchId: _branchId,
            );
            final gstPercent = productGstPercent > 0
                ? productGstPercent
                : CartItem.parsePercent(
                    itemMap['gstRate'] ??
                        itemMap['gstPercent'] ??
                        itemMap['gst'] ??
                        itemMap['taxPercent'],
                  );
            final hasEffectiveUnitPrice = itemMap.containsKey(
              'effectiveUnitPrice',
            );
            final effectiveUnitPrice = hasEffectiveUnitPrice
                ? (isReadOnlyOfferItem
                      ? 0.0
                      : toSafeDouble(itemMap['effectiveUnitPrice']))
                : null;
            final quantity = isRandomCustomerOfferItem
                ? 1.0
                : toSafeDouble(item['quantity']);
            final unitPrice = isReadOnlyOfferItem
                ? 0.0
                : toSafeDouble(
                    itemMap['effectiveUnitPrice'] ??
                        itemMap['unitPrice'] ??
                        itemMap['price'],
                  );
            final expectedLineTotalFromPrice = (unitPrice * quantity) < 0
                ? 0.0
                : (unitPrice * quantity);
            final explicitLineTotal = readOptionalMoney(itemMap, [
              'finalLineTotal',
              'lineTotalInclusive',
              'lineTotal',
              'finalAmount',
              'amount',
            ]);
            final subtotalValue = hasSubtotal
                ? toSafeDouble(itemMap['subtotal'])
                : null;
            final taxableValue = readOptionalMoney(itemMap, [
              'taxableAmount',
              'taxable',
              'subTotal',
              'sub_total',
            ]);

            final lineSubtotal = isRandomCustomerOfferItem
                ? 0.0
                : subtotalValue != null
                ? subtotalValue
                : taxableValue != null
                ? taxableValue
                : explicitLineTotal != null && explicitLineTotal > 0
                ? (gstPercent > 0
                      ? (explicitLineTotal * 100) / (100 + gstPercent)
                      : explicitLineTotal)
                : expectedLineTotalFromPrice > 0
                ? expectedLineTotalFromPrice
                : subtotalValue;

            return CartItem(
              id: pid,
              billingItemId: item['id']?.toString(),
              name: item['name'] ?? 'Unknown',
              price: unitPrice,
              gstPercent: gstPercent,
              imageUrl: imageUrl,
              quantity: quantity,
              unit: item['unit']?.toString(),
              department: dept,
              categoryId: cid,
              specialNote: item['specialNote'] ?? item['notes'] ?? item['note'],
              status: item['status']?.toString(),
              isOfferFreeItem: isOfferFreeItem,
              offerRuleKey: item['offerRuleKey']?.toString(),
              offerTriggerProductId: (item['offerTriggerProduct'] is Map)
                  ? item['offerTriggerProduct']['id']?.toString()
                  : item['offerTriggerProduct']?.toString(),
              isRandomCustomerOfferItem: isRandomCustomerOfferItem,
              randomCustomerOfferCampaignCode:
                  itemMap['randomCustomerOfferCampaignCode']?.toString(),
              isPriceOfferApplied: itemMap['isPriceOfferApplied'] == true,
              priceOfferRuleKey: itemMap['priceOfferRuleKey']?.toString(),
              priceOfferDiscountPerUnit: toSafeDouble(
                itemMap['priceOfferDiscountPerUnit'],
              ),
              priceOfferAppliedUnits: toSafeDouble(
                itemMap['priceOfferAppliedUnits'],
              ),
              effectiveUnitPrice: effectiveUnitPrice,
              lineSubtotal: lineSubtotal,
            );
          })
          .toList();

      setCartType(CartType.table);
      loadKOTItems(
        recalledItems,
        billId: billId,
        cName: bill['customerDetails']?['name'] ?? bill['customerName'],
        cPhone:
            bill['customerDetails']?['phoneNumber'] ?? bill['customerPhone'],
        tName: bill['table']?['name'],
        tSection: bill['table']?['section']?['name'],
      );
    } else {
      throw Exception("Failed to load bill: ${response.statusCode}");
    }
  }

  Future<Map<String, dynamic>?> fetchCustomerData(
    String phoneNumber, {
    bool? isTableOrder,
    String? tableSection,
    String? tableNumber,
    bool includeBillHistory = true,
  }) async {
    try {
      final normalizedPhone = phoneNumber.replaceAll(RegExp(r'\D'), '');
      if (normalizedPhone.length < 10) {
        return null;
      }

      final normalizedSection = (tableSection ?? '').trim();
      final normalizedTableNumber = (tableNumber ?? '').trim();
      final hasRequestTableDetails =
          normalizedSection.isNotEmpty || normalizedTableNumber.isNotEmpty;
      final hasLocalTableDetails =
          (selectedSection?.trim().isNotEmpty ?? false) ||
          (selectedTable?.trim().isNotEmpty ?? false);
      final effectiveIsTableOrder =
          isTableOrder ??
          (hasRequestTableDetails ||
              (_currentType == CartType.table && hasLocalTableDetails));
      final effectiveTableSectionForPricing = effectiveIsTableOrder
          ? (normalizedSection.isNotEmpty ? normalizedSection : selectedSection)
          : null;

      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (token == null) throw Exception('No token found');

      final headers = {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      };

      final lookupQuery = <String, String>{
        'phoneNumber': normalizedPhone,
        'limit': includeBillHistory ? '15' : '1',
        'includeCancelled': 'false',
      };
      final activeBranchId = _branchId?.trim();
      if (activeBranchId != null && activeBranchId.isNotEmpty) {
        lookupQuery['branchId'] = activeBranchId;
      }
      final lookupUri = Uri.parse(
        'https://app.theblackforestcakes.com/api/billing/customer-lookup',
      ).replace(queryParameters: lookupQuery);
      final lookupResponse = await http.get(lookupUri, headers: headers);
      if (lookupResponse.statusCode != 200) {
        throw Exception(
          'Failed to fetch customer lookup: ${lookupResponse.statusCode}',
        );
      }
      final lookupDecoded = jsonDecode(lookupResponse.body);
      final lookupData = lookupDecoded is Map
          ? Map<String, dynamic>.from(lookupDecoded)
          : <String, dynamic>{};

      double toNonNegativeDouble(dynamic value) {
        if (value is num) {
          final parsed = value.toDouble();
          return parsed < 0 ? 0 : parsed;
        }
        return 0;
      }

      Map<String, dynamic>? asMap(dynamic value) {
        if (value is Map) return Map<String, dynamic>.from(value);
        return null;
      }

      List<dynamic> asList(dynamic value) {
        if (value is List) return List<dynamic>.from(value);
        return const [];
      }

      int? readCount(dynamic value) {
        if (value is num) return value.toInt();
        if (value is String) return int.tryParse(value);
        return null;
      }

      List<dynamic> readBillsFromLookup(Map<String, dynamic> data) {
        final direct = asList(
          data['bills'] ?? data['billings'] ?? data['docs'] ?? data['history'],
        );
        if (direct.isNotEmpty) return direct;

        final nested = asMap(data['data']) ?? asMap(data['result']);
        if (nested == null) return const [];
        return asList(
          nested['bills'] ??
              nested['billings'] ??
              nested['docs'] ??
              nested['history'],
        );
      }

      var bills = readBillsFromLookup(lookupData);
      var lookupTotalBills =
          readCount(lookupData['totalBills']) ??
          readCount(lookupData['totalDocs']) ??
          readCount(asMap(lookupData['meta'])?['totalDocs']) ??
          readCount(asMap(lookupData['pagination'])?['total']) ??
          bills.length;
      final lookupNestedData =
          asMap(lookupData['data']) ?? asMap(lookupData['result']);
      final lookupSummary =
          asMap(lookupData['summary']) ?? asMap(lookupNestedData?['summary']);
      var lookupTotalAmount = toNonNegativeDouble(
        lookupData['totalAmount'] ??
            lookupData['totalSpent'] ??
            lookupData['totalSpend'] ??
            lookupData['spentAmount'] ??
            lookupData['spent'] ??
            lookupData['lifetimeSpend'] ??
            lookupData['customerSpend'] ??
            lookupNestedData?['totalAmount'] ??
            lookupNestedData?['totalSpent'] ??
            lookupNestedData?['totalSpend'] ??
            lookupNestedData?['spentAmount'] ??
            lookupNestedData?['spent'] ??
            lookupNestedData?['lifetimeSpend'] ??
            lookupNestedData?['customerSpend'] ??
            lookupSummary?['totalAmount'] ??
            lookupSummary?['totalSpent'] ??
            lookupSummary?['totalSpend'] ??
            lookupSummary?['spentAmount'] ??
            lookupSummary?['spent'] ??
            lookupSummary?['lifetimeSpend'] ??
            lookupSummary?['customerSpend'],
      );

      Map<String, dynamic>? customerDoc;
      final customerCandidates = [
        lookupData['customer'],
        lookupData['customerDoc'],
        lookupData['customerDetails'],
      ];
      for (final candidate in customerCandidates) {
        final map = asMap(candidate);
        if (map != null) {
          customerDoc = map;
          break;
        }
      }
      if (customerDoc == null) {
        final customerList = asList(
          lookupData['customers'] ??
              lookupData['customerDocs'] ??
              asMap(lookupData['data'])?['customers'] ??
              asMap(lookupData['data'])?['docs'],
        );
        if (customerList.isNotEmpty && customerList.first is Map) {
          customerDoc = Map<String, dynamic>.from(customerList.first as Map);
        }
      }
      if (lookupTotalAmount <= 0) {
        lookupTotalAmount = toNonNegativeDouble(
          customerDoc?['totalAmount'] ??
              customerDoc?['totalSpent'] ??
              customerDoc?['totalSpend'] ??
              customerDoc?['spentAmount'] ??
              customerDoc?['spent'] ??
              customerDoc?['lifetimeSpend'] ??
              customerDoc?['customerSpend'],
        );
      }

      // If scoped lookup returns customer but no/partial bill history, use
      // preview fallback to hydrate history counters for UI + offer preview.
      if (includeBillHistory) {
        final hasNoHistorySnapshot = lookupTotalBills <= 0 && bills.isEmpty;
        final hasPartialHistorySnapshot =
            lookupTotalBills > bills.length && bills.isNotEmpty;
        if (hasNoHistorySnapshot || hasPartialHistorySnapshot) {
          final fallbackPreview = await fetchCustomerLookupPreview(
            normalizedPhone,
            limit: includeBillHistory ? 15 : 1,
            includeCancelled: false,
            useHeavyFallback: true,
          );
          if (fallbackPreview != null) {
            final fallbackBillsRaw = fallbackPreview['bills'];
            final fallbackBills = fallbackBillsRaw is List
                ? List<dynamic>.from(fallbackBillsRaw)
                : const <dynamic>[];
            final fallbackTotalBills =
                readCount(fallbackPreview['totalBills']) ??
                fallbackBills.length;
            final fallbackTotalAmount = toNonNegativeDouble(
              fallbackPreview['totalAmount'],
            );
            final currentTotalAmount = bills.fold<double>(0.0, (sum, raw) {
              if (raw is! Map) return sum;
              final bill = Map<String, dynamic>.from(raw);
              return sum + toNonNegativeDouble(bill['totalAmount']);
            });

            final shouldUseFallback =
                fallbackTotalBills > lookupTotalBills ||
                (bills.isEmpty && fallbackBills.isNotEmpty) ||
                (currentTotalAmount <= 0 && fallbackTotalAmount > 0) ||
                (fallbackTotalAmount >
                    (lookupTotalAmount > currentTotalAmount
                            ? lookupTotalAmount
                            : currentTotalAmount) +
                        0.01);

            if (shouldUseFallback) {
              bills = fallbackBills;
              lookupTotalBills = fallbackTotalBills;
              if (fallbackTotalAmount > 0) {
                lookupTotalAmount = fallbackTotalAmount;
              }
              final fallbackName =
                  fallbackPreview['name']?.toString().trim() ?? '';
              if (fallbackName.isNotEmpty) {
                customerDoc = <String, dynamic>{
                  ...(customerDoc ?? const <String, dynamic>{}),
                  'name': fallbackName,
                };
              }
            }
          }
        }
      }

      // Always build preview rules from settings in app-side logic for
      // consistent phone/branch/order-type gating.

      final offerSettings = await _getCustomerOfferSettings(headers);

      final isNewCustomer = customerDoc == null;

      bool toBoolWithDefault(dynamic value, {bool defaultValue = true}) {
        if (value is bool) return value;
        return defaultValue;
      }

      dynamic readFirstSettingValue(List<String> keys) {
        final settings = offerSettings;
        if (settings == null) return null;
        for (final key in keys) {
          if (!settings.containsKey(key)) continue;
          final value = settings[key];
          if (value != null) return value;
        }
        return null;
      }

      bool allowForCurrentOrderType({
        required bool allowOnBillings,
        required bool allowOnTableOrders,
      }) {
        return effectiveIsTableOrder ? allowOnTableOrders : allowOnBillings;
      }

      String? relationIdForBranch(dynamic value) {
        if (value == null) return null;
        if (value is String) return value.trim().isEmpty ? null : value.trim();
        if (value is num) return value.toString();
        if (value is Map) {
          final map = Map<String, dynamic>.from(value);
          final id = map['id'] ?? map['_id'] ?? map[r'$oid'];
          if (id is String) return id.trim().isEmpty ? null : id.trim();
          if (id is num) return id.toString();
        }
        return null;
      }

      List<String> relationIdsForBranch(dynamic value) {
        if (value == null) return const <String>[];
        if (value is List) {
          final ids = <String>[];
          for (final entry in value) {
            final id = relationIdForBranch(entry);
            if (id != null && id.isNotEmpty) {
              ids.add(id);
            }
          }
          return ids.toSet().toList();
        }
        final single = relationIdForBranch(value);
        if (single == null || single.isEmpty) return const <String>[];
        return [single];
      }

      bool isBranchEligible(String? branchId, List<String>? allowed) {
        final list = allowed ?? const <String>[];
        if (list.isEmpty) return true;
        if (branchId == null || branchId.isEmpty) return false;
        return list.contains(branchId);
      }

      bool hasOfferPhone(String? phone) =>
          phone != null && phone.trim().isNotEmpty;

      final hasOfferPhoneNumber = hasOfferPhone(phoneNumber);
      final hasOfferBranch =
          activeBranchId != null && activeBranchId.isNotEmpty;
      final hasRequiredOfferIdentity = hasOfferPhoneNumber && hasOfferBranch;
      final customerCreditOfferBranches = relationIdsForBranch(
        offerSettings?['customerCreditOfferBranches'],
      );
      final customerCreditOfferBranchEligible = isBranchEligible(
        activeBranchId,
        customerCreditOfferBranches,
      );

      double loadedBillsTotalAmount = 0;
      double bigBill = 0;
      final Map<String, int> productCounts = {};
      final Map<String, double> productAmounts = {};

      for (var bill in bills) {
        final amount = (bill['totalAmount'] as num?)?.toDouble() ?? 0.0;
        loadedBillsTotalAmount += amount;
        if (amount > bigBill) bigBill = amount;

        final items = bill['items'] as List? ?? [];
        for (var item in items) {
          final productName = item['name'] ?? 'Unknown';
          final quantity = (item['quantity'] as num?)?.toInt() ?? 0;
          final itemAmount = (item['subtotal'] as num?)?.toDouble() ?? 0.0;

          productCounts[productName] =
              (productCounts[productName] ?? 0) + quantity;
          productAmounts[productName] =
              (productAmounts[productName] ?? 0) + itemAmount;
        }
      }

      final totalAmount = lookupTotalAmount > 0
          ? lookupTotalAmount
          : loadedBillsTotalAmount;

      String favouriteProductName = 'N/A';
      int favouriteProductQty = 0;
      double favouriteProductTotal = 0.0;

      if (productCounts.isNotEmpty) {
        final sortedProducts = productCounts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        favouriteProductName = sortedProducts.first.key;
        favouriteProductQty = sortedProducts.first.value;
        favouriteProductTotal = productAmounts[favouriteProductName] ?? 0.0;
      }

      final lastBill = bills.isNotEmpty ? bills.first : null;
      final lastBillCustomer = lastBill?['customerDetails'];
      String customerName = isNewCustomer ? '' : normalizedPhone;
      if (customerDoc?['name'] is String &&
          (customerDoc!['name'] as String).trim().isNotEmpty) {
        customerName = (customerDoc['name'] as String).trim();
      } else if (lastBillCustomer is Map &&
          lastBillCustomer['name'] != null &&
          lastBillCustomer['name'].toString().trim().isNotEmpty) {
        customerName = lastBillCustomer['name'].toString().trim();
      }

      final branch = lastBill?['branch'];
      final lastBranch = (branch is Map) ? branch['name'] ?? 'N/A' : 'N/A';

      final rewardPoints = toNonNegativeDouble(customerDoc?['rewardPoints']);
      final rewardProgressAmount = toNonNegativeDouble(
        customerDoc?['rewardProgressAmount'],
      );
      final allowCustomerCreditOfferOnBillings = toBoolWithDefault(
        offerSettings?['allowCustomerCreditOfferOnBillings'],
      );
      final allowCustomerCreditOfferOnTableOrders = toBoolWithDefault(
        offerSettings?['allowCustomerCreditOfferOnTableOrders'],
      );
      final offerEnabled =
          hasRequiredOfferIdentity &&
          customerCreditOfferBranchEligible &&
          offerSettings?['enabled'] == true &&
          allowForCurrentOrderType(
            allowOnBillings: allowCustomerCreditOfferOnBillings,
            allowOnTableOrders: allowCustomerCreditOfferOnTableOrders,
          );
      final pointsNeededForOffer = toNonNegativeDouble(
        offerSettings?['pointsNeededForOffer'],
      );
      final offerAmount = toNonNegativeDouble(offerSettings?['offerAmount']);
      final spendAmountPerStep = toNonNegativeDouble(
        offerSettings?['spendAmountPerStep'],
      );
      final pointsPerStep = toNonNegativeDouble(
        offerSettings?['pointsPerStep'],
      );
      final resetOnRedeem = offerSettings?['resetOnRedeem'] == true;
      final allowProductToProductOfferOnBillings = toBoolWithDefault(
        offerSettings?['allowProductToProductOfferOnBillings'],
      );
      final allowProductToProductOfferOnTableOrders = toBoolWithDefault(
        offerSettings?['allowProductToProductOfferOnTableOrders'],
      );
      final enableProductToProductOffer =
          hasRequiredOfferIdentity &&
          offerSettings?['enableProductToProductOffer'] == true &&
          allowForCurrentOrderType(
            allowOnBillings: allowProductToProductOfferOnBillings,
            allowOnTableOrders: allowProductToProductOfferOnTableOrders,
          );
      final rawProductToProductOffers =
          offerSettings?['productToProductOffers'];
      final allowProductPriceOfferOnBillings = toBoolWithDefault(
        offerSettings?['allowProductPriceOfferOnBillings'],
      );
      final allowProductPriceOfferOnTableOrders = toBoolWithDefault(
        offerSettings?['allowProductPriceOfferOnTableOrders'],
      );
      final enableProductPriceOffer =
          hasRequiredOfferIdentity &&
          offerSettings?['enableProductPriceOffer'] == true &&
          allowForCurrentOrderType(
            allowOnBillings: allowProductPriceOfferOnBillings,
            allowOnTableOrders: allowProductPriceOfferOnTableOrders,
          );
      final totalPercentageOfferBranches = relationIdsForBranch(
        readFirstSettingValue(['totalPercentageOfferBranches']),
      );
      final totalPercentageOfferBranchEligible = isBranchEligible(
        activeBranchId,
        totalPercentageOfferBranches,
      );
      final rawProductPriceOffers = offerSettings?['productPriceOffers'];
      final allowTotalPercentageOfferOnBillings = toBoolWithDefault(
        offerSettings?['allowTotalPercentageOfferOnBillings'],
      );
      final allowTotalPercentageOfferOnTableOrders = toBoolWithDefault(
        offerSettings?['allowTotalPercentageOfferOnTableOrders'],
      );
      final enableTotalPercentageOffer =
          hasRequiredOfferIdentity &&
          totalPercentageOfferBranchEligible &&
          offerSettings?['enableTotalPercentageOffer'] == true &&
          allowForCurrentOrderType(
            allowOnBillings: allowTotalPercentageOfferOnBillings,
            allowOnTableOrders: allowTotalPercentageOfferOnTableOrders,
          );
      final totalPercentageOfferPercent = toNonNegativeDouble(
        offerSettings?['totalPercentageOfferPercent'],
      );
      final totalPercentageOfferRandomOnly =
          offerSettings?['totalPercentageOfferRandomOnly'] == true;
      final hasTotalPercentageRandomChanceConfig =
          offerSettings?.containsKey(
            'totalPercentageOfferRandomSelectionChancePercent',
          ) ==
          true;
      final totalPercentageOfferRandomSelectionChancePercent =
          toNonNegativeDouble(
            offerSettings?['totalPercentageOfferRandomSelectionChancePercent'],
          );
      final totalPercentageOfferAvailableFromDate = readFirstSettingValue([
        'totalPercentageOfferAvailableFromDate',
        'totalPercentageOfferFromDate',
        'totalPercentageOfferStartDate',
      ]);
      final totalPercentageOfferAvailableToDate = readFirstSettingValue([
        'totalPercentageOfferAvailableToDate',
        'totalPercentageOfferToDate',
        'totalPercentageOfferEndDate',
      ]);
      final totalPercentageOfferDailyStartTime = readFirstSettingValue([
        'totalPercentageOfferDailyStartTime',
        'totalPercentageOfferStartTime',
      ]);
      final totalPercentageOfferDailyEndTime = readFirstSettingValue([
        'totalPercentageOfferDailyEndTime',
        'totalPercentageOfferEndTime',
      ]);
      final totalPercentageOfferMaxOfferCount = toNonNegativeDouble(
        offerSettings?['totalPercentageOfferMaxOfferCount'],
      );
      final totalPercentageOfferMaxCustomerCount = toNonNegativeDouble(
        offerSettings?['totalPercentageOfferMaxCustomerCount'],
      );
      final totalPercentageOfferMaxUsagePerCustomer = toNonNegativeDouble(
        offerSettings?['totalPercentageOfferMaxUsagePerCustomer'],
      );
      final totalPercentageOfferGivenCount = toNonNegativeDouble(
        offerSettings?['totalPercentageOfferGivenCount'],
      );
      final totalPercentageOfferCustomerCount = toNonNegativeDouble(
        offerSettings?['totalPercentageOfferCustomerCount'],
      );
      final rawTotalPercentageOfferCustomers =
          offerSettings?['totalPercentageOfferCustomers'];
      final rawTotalPercentageOfferCustomerUsage =
          offerSettings?['totalPercentageOfferCustomerUsage'];
      final allowCustomerEntryPercentageOfferOnBillings = toBoolWithDefault(
        readFirstSettingValue([
          'allowCustomerEntryPercentageOfferOnBillings',
          'allowCustomerEntryOfferOnBillings',
        ]),
      );
      final allowCustomerEntryPercentageOfferOnTableOrders = toBoolWithDefault(
        readFirstSettingValue([
          'allowCustomerEntryPercentageOfferOnTableOrders',
          'allowCustomerEntryOfferOnTableOrders',
        ]),
      );
      final customerEntryPercentageOfferBranches = relationIdsForBranch(
        readFirstSettingValue([
          'customerEntryPercentageOfferBranches',
          'customerEntryOfferBranches',
        ]),
      );
      final customerEntryPercentageOfferBranchEligible = isBranchEligible(
        activeBranchId,
        customerEntryPercentageOfferBranches,
      );
      final enableCustomerEntryPercentageOffer =
          hasRequiredOfferIdentity &&
          customerEntryPercentageOfferBranchEligible &&
          readFirstSettingValue([
                'enableCustomerEntryPercentageOffer',
                'customerEntryPercentageOfferEnabled',
              ]) ==
              true &&
          allowForCurrentOrderType(
            allowOnBillings: allowCustomerEntryPercentageOfferOnBillings,
            allowOnTableOrders: allowCustomerEntryPercentageOfferOnTableOrders,
          );
      final customerEntryPercentageOfferPercent = toNonNegativeDouble(
        readFirstSettingValue([
          'customerEntryPercentageOfferPercent',
          'customerEntryOfferPercent',
        ]),
      );
      final customerEntryPercentageOfferAvailableFromDate =
          readFirstSettingValue([
            'customerEntryPercentageOfferAvailableFromDate',
            'customerEntryPercentageOfferFromDate',
            'customerEntryPercentageOfferStartDate',
          ]);
      final customerEntryPercentageOfferAvailableToDate =
          readFirstSettingValue([
            'customerEntryPercentageOfferAvailableToDate',
            'customerEntryPercentageOfferToDate',
            'customerEntryPercentageOfferEndDate',
          ]);
      final customerEntryPercentageOfferDailyStartTime = readFirstSettingValue([
        'customerEntryPercentageOfferDailyStartTime',
        'customerEntryPercentageOfferStartTime',
      ]);
      final customerEntryPercentageOfferDailyEndTime = readFirstSettingValue([
        'customerEntryPercentageOfferDailyEndTime',
        'customerEntryPercentageOfferEndTime',
      ]);
      final allowRandomCustomerProductOfferOnBillings = toBoolWithDefault(
        offerSettings?['allowRandomCustomerProductOfferOnBillings'],
      );
      final allowRandomCustomerProductOfferOnTableOrders = toBoolWithDefault(
        offerSettings?['allowRandomCustomerProductOfferOnTableOrders'],
      );
      final enableRandomCustomerProductOffer =
          hasRequiredOfferIdentity &&
          offerSettings?['enableRandomCustomerProductOffer'] == true &&
          allowForCurrentOrderType(
            allowOnBillings: allowRandomCustomerProductOfferOnBillings,
            allowOnTableOrders: allowRandomCustomerProductOfferOnTableOrders,
          );
      final randomCustomerOfferCampaignCode =
          offerSettings?['randomCustomerOfferCampaignCode']
              ?.toString()
              .trim() ??
          '';
      final randomCustomerOfferTimezone =
          offerSettings?['randomCustomerOfferTimezone']?.toString().trim() ??
          '';
      final totalPercentageOfferTimezone =
          readFirstSettingValue([
            'totalPercentageOfferTimezone',
            'totalPercentageOfferTimeZone',
          ])?.toString().trim() ??
          randomCustomerOfferTimezone;
      final customerEntryPercentageOfferTimezone =
          readFirstSettingValue([
            'customerEntryPercentageOfferTimezone',
            'customerEntryPercentageOfferTimeZone',
          ])?.toString().trim() ??
          totalPercentageOfferTimezone;
      final rawRandomCustomerOfferProducts =
          offerSettings?['randomCustomerOfferProducts'];
      final lookupPhoneKey = normalizedPhone.replaceAll(RegExp(r'[^0-9]'), '');

      String? relationId(dynamic value) {
        if (value == null) return null;
        if (value is String) return value;
        if (value is num) return value.toString();
        if (value is Map) {
          final map = Map<String, dynamic>.from(value);
          final id = map['id'] ?? map['_id'] ?? map[r'$oid'];
          if (id is String) return id;
          if (id is num) return id.toString();
        }
        return null;
      }

      String relationName(dynamic value, {String fallback = 'Unknown'}) {
        if (value is Map) {
          final map = Map<String, dynamic>.from(value);
          final name = map['name']?.toString().trim() ?? '';
          if (name.isNotEmpty) return name;
        }
        return fallback;
      }

      List<String> relationIds(dynamic value) {
        if (value == null) return const <String>[];
        if (value is String) {
          return value.trim().isEmpty ? const <String>[] : [value.trim()];
        }
        if (value is num) return [value.toString()];
        if (value is List) {
          final ids = <String>[];
          for (final entry in value) {
            ids.addAll(relationIds(entry));
          }
          return ids.toSet().toList();
        }
        if (value is Map) {
          final map = Map<String, dynamic>.from(value);
          final id = relationId(map);
          if (id != null && id.trim().isNotEmpty) return [id.trim()];
        }
        return const <String>[];
      }

      double relationPrice(dynamic value) {
        if (value is! Map) return 0;
        return CartItem.resolveProductPrice(
          Map<String, dynamic>.from(value),
          branchId: _branchId,
          tableSection: effectiveTableSectionForPricing,
        );
      }

      DateTime? parseDateValue(dynamic value) {
        if (value == null) return null;
        final raw = value.toString().trim();
        if (raw.isEmpty) return null;
        return DateTime.tryParse(raw);
      }

      int? parseMinutesOfDay(dynamic value) {
        if (value == null) return null;
        final raw = value.toString().trim();
        if (raw.isEmpty) return null;
        final parts = raw.split(':');
        if (parts.length < 2) return null;
        final hour = int.tryParse(parts[0]);
        final minute = int.tryParse(parts[1]);
        if (hour == null || minute == null) return null;
        if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
        return hour * 60 + minute;
      }

      int? parseUtcOffsetMinutes(String raw) {
        final value = raw.trim();
        if (value.isEmpty) return null;
        final normalized = value.toUpperCase();
        if (normalized == 'UTC' || normalized == 'GMT') return 0;

        final match = RegExp(r'^([+-])(\d{2}):?(\d{2})$').firstMatch(value);
        if (match == null) return null;
        final sign = match.group(1) == '-' ? -1 : 1;
        final hour = int.tryParse(match.group(2) ?? '');
        final minute = int.tryParse(match.group(3) ?? '');
        if (hour == null || minute == null) return null;
        return sign * (hour * 60 + minute);
      }

      DateTime nowInConfiguredTimezone(String timezoneRaw) {
        final timezone = timezoneRaw.trim();
        if (timezone.isEmpty) return DateTime.now();

        final lower = timezone.toLowerCase();
        const knownOffsets = <String, int>{
          'utc': 0,
          'gmt': 0,
          'asia/kolkata': 330,
          'asia/calcutta': 330,
          'ist': 330,
        };
        final offsetMins =
            knownOffsets[lower] ?? parseUtcOffsetMinutes(timezone);
        if (offsetMins == null) return DateTime.now();

        return DateTime.now().toUtc().add(Duration(minutes: offsetMins));
      }

      bool isNowWithinSchedule({
        required DateTime now,
        dynamic availableFromDate,
        dynamic availableToDate,
        dynamic dailyStartTime,
        dynamic dailyEndTime,
      }) {
        final fromDate = parseDateValue(availableFromDate);
        final toDate = parseDateValue(availableToDate);

        if (fromDate != null && now.isBefore(fromDate)) return false;
        if (toDate != null) {
          final inclusiveEnd = DateTime(
            toDate.year,
            toDate.month,
            toDate.day,
            23,
            59,
            59,
            999,
          );
          if (now.isAfter(inclusiveEnd)) return false;
        }

        final startMins = parseMinutesOfDay(dailyStartTime);
        final endMins = parseMinutesOfDay(dailyEndTime);
        if (startMins == null && endMins == null) return true;

        final nowMins = now.hour * 60 + now.minute;
        if (startMins != null && endMins != null) {
          if (startMins == endMins) return true;
          if (startMins < endMins) {
            return nowMins >= startMins && nowMins <= endMins;
          }
          return nowMins >= startMins || nowMins <= endMins;
        }
        if (startMins != null) return nowMins >= startMins;
        return nowMins <= endMins!;
      }

      int deterministicHash(String seed) {
        var hash = 0;
        for (final codeUnit in seed.codeUnits) {
          hash = (hash * 31 + codeUnit) & 0x7fffffff;
        }
        return hash;
      }

      int deterministicIndex(String seed, int length) {
        if (length <= 0) return -1;
        return deterministicHash(seed) % length;
      }

      bool deterministicChancePass({
        required String seed,
        required double chancePercent,
      }) {
        if (chancePercent >= 100) return true;
        if (chancePercent <= 0) return false;
        final boundedChance = chancePercent.clamp(0, 100).toDouble();
        final randomBucket = (deterministicHash(seed) % 10000) / 100;
        return randomBucket < boundedChance;
      }

      final customerID = relationId(customerDoc);
      final customerRandomOfferCampaignCode =
          customerDoc?['randomCustomerOfferCampaignCode']?.toString().trim() ??
          '';
      final customerRandomOfferRedeemed =
          customerDoc?['randomCustomerOfferRedeemed'] == true;
      final alreadyRedeemedRandomOfferInCampaign =
          customerRandomOfferRedeemed &&
          customerRandomOfferCampaignCode.isNotEmpty &&
          customerRandomOfferCampaignCode == randomCustomerOfferCampaignCode;
      final totalPercentageOfferCustomers = relationIds(
        rawTotalPercentageOfferCustomers,
      );
      final canIdentifyCustomerForPercentage = customerID != null;
      final totalPercentageOfferCustomerUsageRows = <Map<String, dynamic>>[];
      double totalPercentageOfferUsageForCustomer = 0;
      if (rawTotalPercentageOfferCustomerUsage is List) {
        for (final usageRaw in rawTotalPercentageOfferCustomerUsage) {
          if (usageRaw is! Map) continue;
          final usageMap = Map<String, dynamic>.from(usageRaw);
          final usageCustomerId = relationId(usageMap['customer']);
          final usageCount = toNonNegativeDouble(
            usageMap['usageCount'] ??
                usageMap['count'] ??
                usageMap['usedCount'] ??
                usageMap['offerCount'],
          );
          totalPercentageOfferCustomerUsageRows.add({
            'customerId': usageCustomerId,
            'usageCount': usageCount,
          });
          if (customerID != null && usageCustomerId == customerID) {
            totalPercentageOfferUsageForCustomer = usageCount;
          }
        }
      }
      final totalPercentageOfferHasCustomerLimit =
          totalPercentageOfferMaxCustomerCount > 0;
      final totalPercentageOfferHasUsageLimit =
          totalPercentageOfferMaxUsagePerCustomer > 0;
      final totalPercentageOfferRequiresCustomer =
          totalPercentageOfferHasCustomerLimit ||
          totalPercentageOfferHasUsageLimit;
      final totalPercentageOfferBlockedWithoutCustomer =
          totalPercentageOfferRequiresCustomer &&
          !canIdentifyCustomerForPercentage;
      final totalPercentageOfferGlobalRemaining =
          totalPercentageOfferMaxOfferCount > 0
          ? (totalPercentageOfferMaxOfferCount - totalPercentageOfferGivenCount)
                .clamp(0, double.infinity)
                .toDouble()
          : 0.0;
      final totalPercentageOfferCustomerRemaining =
          totalPercentageOfferMaxCustomerCount > 0
          ? (totalPercentageOfferMaxCustomerCount -
                    totalPercentageOfferCustomerCount)
                .clamp(0, double.infinity)
                .toDouble()
          : 0.0;
      final totalPercentageOfferUsageRemaining =
          totalPercentageOfferMaxUsagePerCustomer > 0
          ? (totalPercentageOfferMaxUsagePerCustomer -
                    totalPercentageOfferUsageForCustomer)
                .clamp(0, double.infinity)
                .toDouble()
          : 0.0;
      final totalPercentageOfferGlobalLimitReached =
          totalPercentageOfferMaxOfferCount > 0 &&
          totalPercentageOfferGivenCount >= totalPercentageOfferMaxOfferCount;
      final totalPercentageOfferCustomerLimitReached =
          totalPercentageOfferHasCustomerLimit &&
          totalPercentageOfferCustomerCount >=
              totalPercentageOfferMaxCustomerCount;
      final totalPercentageOfferUsageLimitReached =
          totalPercentageOfferHasUsageLimit &&
          totalPercentageOfferUsageForCustomer >=
              totalPercentageOfferMaxUsagePerCustomer;
      final totalPercentageOfferAlreadyCountedForCustomer =
          customerID != null &&
          totalPercentageOfferCustomers.contains(customerID);
      final nowForRandomOfferPreview = nowInConfiguredTimezone(
        randomCustomerOfferTimezone,
      );
      final nowForTotalPercentagePreview = nowInConfiguredTimezone(
        totalPercentageOfferTimezone,
      );
      final nowForCustomerEntryPercentagePreview = nowInConfiguredTimezone(
        customerEntryPercentageOfferTimezone,
      );
      final totalPercentageOfferScheduleMatched = isNowWithinSchedule(
        now: nowForTotalPercentagePreview,
        availableFromDate: totalPercentageOfferAvailableFromDate,
        availableToDate: totalPercentageOfferAvailableToDate,
        dailyStartTime: totalPercentageOfferDailyStartTime,
        dailyEndTime: totalPercentageOfferDailyEndTime,
      );
      final totalPercentageOfferChancePercent = totalPercentageOfferRandomOnly
          ? (hasTotalPercentageRandomChanceConfig
                ? totalPercentageOfferRandomSelectionChancePercent
                      .clamp(0, 100)
                      .toDouble()
                : 100.0)
          : 100.0;
      final totalPercentageOfferRandomSeed =
          '${lookupPhoneKey.isNotEmpty ? lookupPhoneKey : normalizedPhone}:${randomCustomerOfferCampaignCode.trim()}:total-percentage:${effectiveIsTableOrder ? 'table' : 'billing'}';
      final totalPercentageOfferRandomGatePassed =
          !totalPercentageOfferRandomOnly ||
          deterministicChancePass(
            seed: totalPercentageOfferRandomSeed,
            chancePercent: totalPercentageOfferChancePercent,
          );
      final totalPercentageOfferScheduleBlocked =
          !totalPercentageOfferScheduleMatched;
      final totalPercentageOfferRandomGateBlocked =
          totalPercentageOfferRandomOnly &&
          !totalPercentageOfferRandomGatePassed;
      final totalPercentageOfferPreviewEligible =
          enableTotalPercentageOffer &&
          !totalPercentageOfferBlockedWithoutCustomer &&
          !totalPercentageOfferGlobalLimitReached &&
          !totalPercentageOfferCustomerLimitReached &&
          !totalPercentageOfferUsageLimitReached &&
          !totalPercentageOfferScheduleBlocked &&
          !totalPercentageOfferRandomGateBlocked;
      final hasCustomerEntryForOffer =
          customerName.trim().isNotEmpty || normalizedPhone.trim().isNotEmpty;
      final customerEntryPercentageOfferScheduleMatched = isNowWithinSchedule(
        now: nowForCustomerEntryPercentagePreview,
        availableFromDate: customerEntryPercentageOfferAvailableFromDate,
        availableToDate: customerEntryPercentageOfferAvailableToDate,
        dailyStartTime: customerEntryPercentageOfferDailyStartTime,
        dailyEndTime: customerEntryPercentageOfferDailyEndTime,
      );
      final customerEntryPercentageOfferScheduleBlocked =
          !customerEntryPercentageOfferScheduleMatched;
      final customerEntryPercentageOfferPreviewEligible =
          enableCustomerEntryPercentageOffer &&
          !customerEntryPercentageOfferScheduleBlocked;

      final currentBillItems = [...recalledItems, ...cartItems];
      final Map<String, double> billedQtyByProduct = {};
      final Map<String, double> billedPriceByProduct = {};

      for (final item in currentBillItems) {
        if (item.id.isEmpty ||
            item.isOfferFreeItem ||
            item.isRandomCustomerOfferItem) {
          continue;
        }
        billedQtyByProduct[item.id] =
            (billedQtyByProduct[item.id] ?? 0) + item.quantity;
        billedPriceByProduct[item.id] ??= item.price;
      }

      final List<Map<String, dynamic>> productOfferMatches = [];
      int enabledProductOfferRules = 0;
      if (enableProductToProductOffer && rawProductToProductOffers is List) {
        for (final raw in rawProductToProductOffers) {
          if (raw is! Map) continue;
          final rule = Map<String, dynamic>.from(raw);
          if (rule['enabled'] != true) continue;
          final ruleAllowOnBillings = toBoolWithDefault(
            rule['allowOnBillings'],
          );
          final ruleAllowOnTableOrders = toBoolWithDefault(
            rule['allowOnTableOrders'],
          );
          if (!allowForCurrentOrderType(
            allowOnBillings: ruleAllowOnBillings,
            allowOnTableOrders: ruleAllowOnTableOrders,
          )) {
            continue;
          }
          final ruleBranches = relationIdsForBranch(rule['branches']);
          final ruleBranchEligible = isBranchEligible(
            activeBranchId,
            ruleBranches,
          );
          if (!ruleBranchEligible) {
            continue;
          }
          enabledProductOfferRules += 1;

          final buyProduct = rule['buyProduct'];
          final freeProduct = rule['freeProduct'];

          final buyProductId = relationId(buyProduct);
          final freeProductId = relationId(freeProduct);
          if (buyProductId == null || freeProductId == null) continue;

          final buyQtyStepRaw = toNonNegativeDouble(rule['buyQuantity']);
          final freeQtyStepRaw = toNonNegativeDouble(rule['freeQuantity']);
          final buyQtyStep = buyQtyStepRaw > 0 ? buyQtyStepRaw : 1.0;
          final freeQtyStep = freeQtyStepRaw > 0 ? freeQtyStepRaw : 1.0;
          final maxOfferCount = toNonNegativeDouble(rule['maxOfferCount']);
          final offerGivenCount = toNonNegativeDouble(
            rule['offerGivenCount'] ??
                rule['givenCount'] ??
                rule['appliedCount'] ??
                rule['offerCount'],
          );
          final maxCustomerCount = toNonNegativeDouble(
            rule['maxCustomerCount'],
          );
          final offerCustomers = relationIds(rule['offerCustomers']);
          final offerCustomerCount = toNonNegativeDouble(
            rule['offerCustomerCount'] ??
                rule['customerCount'] ??
                offerCustomers.length,
          );
          final maxUsagePerCustomer = toNonNegativeDouble(
            rule['maxUsagePerCustomer'],
          );
          final hasGlobalLimit = maxOfferCount > 0;
          final globalLimitReached =
              hasGlobalLimit && offerGivenCount >= maxOfferCount;
          final globalRemaining = hasGlobalLimit
              ? (maxOfferCount - offerGivenCount)
                    .clamp(0, double.infinity)
                    .toDouble()
              : 0.0;
          final alreadyCountedForCustomer =
              customerID != null && offerCustomers.contains(customerID);
          final usageLimitEnabled = maxUsagePerCustomer > 0;
          final customerCountLimitEnabled = maxCustomerCount > 0;
          final customerLimitReached =
              customerCountLimitEnabled &&
              offerCustomerCount >= maxCustomerCount &&
              !alreadyCountedForCustomer;
          final customerRemaining = customerCountLimitEnabled
              ? (maxCustomerCount - offerCustomerCount)
                    .clamp(0, double.infinity)
                    .toDouble()
              : 0.0;
          final requiresExistingCustomer =
              usageLimitEnabled || customerCountLimitEnabled;
          const nextBillMessage =
              'This offer will be available from next bill after customer is created.';
          final blockedForNewCustomer =
              isNewCustomer && requiresExistingCustomer;
          final blockedWithoutCustomer =
              (usageLimitEnabled || customerCountLimitEnabled) &&
              customerID == null;
          final rawOfferCustomerUsage = rule['offerCustomerUsage'];
          final List<Map<String, dynamic>> offerCustomerUsage = [];
          double customerUsageCount = 0;

          if (rawOfferCustomerUsage is List) {
            for (final usageRaw in rawOfferCustomerUsage) {
              if (usageRaw is! Map) continue;
              final usageMap = Map<String, dynamic>.from(usageRaw);
              final usageCustomerId = relationId(usageMap['customer']);
              final usageCount = toNonNegativeDouble(
                usageMap['usageCount'] ??
                    usageMap['count'] ??
                    usageMap['usedCount'] ??
                    usageMap['offerCount'],
              );
              offerCustomerUsage.add({
                'customerId': usageCustomerId,
                'usageCount': usageCount,
              });
              if (customerID != null && usageCustomerId == customerID) {
                customerUsageCount = usageCount;
              }
            }
          }

          final usageLimitReached =
              usageLimitEnabled && customerUsageCount >= maxUsagePerCustomer;
          final customerUsageRemaining = usageLimitEnabled
              ? (maxUsagePerCustomer - customerUsageCount)
                    .clamp(0, double.infinity)
                    .toDouble()
              : 0.0;
          final blockedByLimits =
              blockedWithoutCustomer ||
              blockedForNewCustomer ||
              globalLimitReached ||
              customerLimitReached ||
              usageLimitReached;

          final buyQtyInCart = toNonNegativeDouble(
            billedQtyByProduct[buyProductId],
          );
          if (buyQtyInCart <= 0) continue;

          final appliedCycles = (buyQtyInCart / buyQtyStep).floor();
          final predictedFreeQuantity = appliedCycles * freeQtyStep;
          final remainder = buyQtyInCart % buyQtyStep;
          final remainingBuyQuantity = predictedFreeQuantity > 0
              ? 0.0
              : (buyQtyStep - remainder).clamp(0, double.infinity).toDouble();

          final buyName = relationName(buyProduct, fallback: 'Buy Product');
          final freeName = relationName(freeProduct, fallback: 'Free Product');
          final buyUnitPrice =
              billedPriceByProduct[buyProductId] ?? relationPrice(buyProduct);
          final freeUnitPrice = relationPrice(freeProduct);
          final estimatedDiscount = double.parse(
            (predictedFreeQuantity * freeUnitPrice).toStringAsFixed(2),
          );

          productOfferMatches.add({
            'ruleKey':
                relationId(rule['id']) ??
                '$buyProductId:$freeProductId:${buyQtyStep.toStringAsFixed(2)}:${freeQtyStep.toStringAsFixed(2)}',
            'buyProductId': buyProductId,
            'buyProductName': buyName,
            'buyQuantityStep': buyQtyStep,
            'buyQuantityInCart': buyQtyInCart,
            'buyUnitPrice': buyUnitPrice,
            'freeProductId': freeProductId,
            'freeProductName': freeName,
            'freeQuantityStep': freeQtyStep,
            'freeUnitPrice': freeUnitPrice,
            'predictedFreeQuantity': predictedFreeQuantity,
            'estimatedDiscount': estimatedDiscount,
            'remainingBuyQuantity': remainingBuyQuantity,
            'eligible': predictedFreeQuantity > 0 && !blockedByLimits,
            'maxOfferCount': maxOfferCount,
            'offerGivenCount': offerGivenCount,
            'globalLimitReached': globalLimitReached,
            'globalRemaining': globalRemaining,
            'maxCustomerCount': maxCustomerCount,
            'offerCustomerCount': offerCustomerCount,
            'customerLimitReached': customerLimitReached,
            'customerRemaining': customerRemaining,
            'alreadyCountedForCustomer': alreadyCountedForCustomer,
            'maxUsagePerCustomer': maxUsagePerCustomer,
            'customerCountLimitEnabled': customerCountLimitEnabled,
            'requiresExistingCustomer': requiresExistingCustomer,
            'blockedForNewCustomer': blockedForNewCustomer,
            'blockedWithoutCustomer': blockedWithoutCustomer,
            'nextBillMessage': blockedForNewCustomer ? nextBillMessage : null,
            'usageLimitEnabled': usageLimitEnabled,
            'usageLimitReached': usageLimitReached,
            'customerUsageCount': customerUsageCount,
            'customerUsageRemaining': customerUsageRemaining,
            'offerCustomerUsage': offerCustomerUsage,
            'branches': ruleBranches,
            'branchEligible': ruleBranchEligible,
            'allowOnBillings': ruleAllowOnBillings,
            'allowOnTableOrders': ruleAllowOnTableOrders,
          });
        }
      }

      final List<Map<String, dynamic>> productPriceOfferMatches = [];
      int enabledProductPriceOfferRules = 0;
      if (enableProductPriceOffer && rawProductPriceOffers is List) {
        for (final raw in rawProductPriceOffers) {
          if (raw is! Map) continue;
          final rule = Map<String, dynamic>.from(raw);
          if (rule['enabled'] != true) continue;
          final ruleAllowOnBillings = toBoolWithDefault(
            rule['allowOnBillings'],
          );
          final ruleAllowOnTableOrders = toBoolWithDefault(
            rule['allowOnTableOrders'],
          );
          if (!allowForCurrentOrderType(
            allowOnBillings: ruleAllowOnBillings,
            allowOnTableOrders: ruleAllowOnTableOrders,
          )) {
            continue;
          }
          final ruleBranches = relationIdsForBranch(rule['branches']);
          final ruleBranchEligible = isBranchEligible(
            activeBranchId,
            ruleBranches,
          );
          if (!ruleBranchEligible) {
            continue;
          }
          enabledProductPriceOfferRules += 1;

          final productRef =
              rule['product'] ?? rule['buyProduct'] ?? rule['productId'];
          final productId =
              relationId(productRef) ?? rule['productId']?.toString();
          if (productId == null || productId.isEmpty) continue;

          final quantityInCart = toNonNegativeDouble(
            billedQtyByProduct[productId],
          );
          if (quantityInCart <= 0) continue;

          final productName = relationName(productRef, fallback: 'Product');
          final baseUnitPrice =
              billedPriceByProduct[productId] ?? relationPrice(productRef);

          final explicitDiscount = toNonNegativeDouble(
            rule['discountPerUnit'] ??
                rule['offerAmount'] ??
                rule['discountAmount'] ??
                rule['discount'],
          );
          double offerUnitPrice = toNonNegativeDouble(
            rule['offerPrice'] ??
                rule['priceAfterDiscount'] ??
                rule['effectiveUnitPrice'],
          );
          double discountPerUnit = explicitDiscount;

          if (discountPerUnit <= 0 &&
              baseUnitPrice > 0 &&
              offerUnitPrice > 0 &&
              offerUnitPrice < baseUnitPrice) {
            discountPerUnit = baseUnitPrice - offerUnitPrice;
          }

          if (offerUnitPrice <= 0 && baseUnitPrice > 0 && discountPerUnit > 0) {
            offerUnitPrice = (baseUnitPrice - discountPerUnit)
                .clamp(0, double.infinity)
                .toDouble();
          }

          final maxOfferCount = toNonNegativeDouble(rule['maxOfferCount']);
          final offerGivenCount = toNonNegativeDouble(
            rule['offerGivenCount'] ??
                rule['givenCount'] ??
                rule['appliedCount'] ??
                rule['offerCount'],
          );
          final maxCustomerCount = toNonNegativeDouble(
            rule['maxCustomerCount'],
          );
          final offerCustomers = relationIds(rule['offerCustomers']);
          final offerCustomerCount = toNonNegativeDouble(
            rule['offerCustomerCount'] ??
                rule['customerCount'] ??
                offerCustomers.length,
          );
          final maxUsagePerCustomer = toNonNegativeDouble(
            rule['maxUsagePerCustomer'],
          );
          final hasGlobalLimit = maxOfferCount > 0;
          final globalLimitReached =
              hasGlobalLimit && offerGivenCount >= maxOfferCount;
          final globalRemaining = hasGlobalLimit
              ? (maxOfferCount - offerGivenCount)
                    .clamp(0, double.infinity)
                    .toDouble()
              : 0.0;
          final alreadyCountedForCustomer =
              customerID != null && offerCustomers.contains(customerID);
          final usageLimitEnabled = maxUsagePerCustomer > 0;
          final customerCountLimitEnabled = maxCustomerCount > 0;
          final customerLimitReached =
              customerCountLimitEnabled &&
              offerCustomerCount >= maxCustomerCount &&
              !alreadyCountedForCustomer;
          final customerRemaining = customerCountLimitEnabled
              ? (maxCustomerCount - offerCustomerCount)
                    .clamp(0, double.infinity)
                    .toDouble()
              : 0.0;
          final requiresExistingCustomer =
              usageLimitEnabled || customerCountLimitEnabled;
          const nextBillMessage =
              'This offer will be available from next bill after customer is created.';
          final blockedForNewCustomer =
              isNewCustomer && requiresExistingCustomer;
          final blockedWithoutCustomer =
              (usageLimitEnabled || customerCountLimitEnabled) &&
              customerID == null;
          final rawOfferCustomerUsage = rule['offerCustomerUsage'];
          final List<Map<String, dynamic>> offerCustomerUsage = [];
          double customerUsageCount = 0;

          if (rawOfferCustomerUsage is List) {
            for (final usageRaw in rawOfferCustomerUsage) {
              if (usageRaw is! Map) continue;
              final usageMap = Map<String, dynamic>.from(usageRaw);
              final usageCustomerId = relationId(usageMap['customer']);
              final usageCount = toNonNegativeDouble(
                usageMap['usageCount'] ??
                    usageMap['count'] ??
                    usageMap['usedCount'] ??
                    usageMap['offerCount'],
              );
              offerCustomerUsage.add({
                'customerId': usageCustomerId,
                'usageCount': usageCount,
              });
              if (customerID != null && usageCustomerId == customerID) {
                customerUsageCount = usageCount;
              }
            }
          }

          final usageLimitReached =
              usageLimitEnabled && customerUsageCount >= maxUsagePerCustomer;
          final customerUsageRemaining = usageLimitEnabled
              ? (maxUsagePerCustomer - customerUsageCount)
                    .clamp(0, double.infinity)
                    .toDouble()
              : 0.0;
          final blockedByLimits =
              blockedWithoutCustomer ||
              blockedForNewCustomer ||
              globalLimitReached ||
              customerLimitReached ||
              usageLimitReached;
          final predictedAppliedUnits = usageLimitEnabled
              ? (quantityInCart < customerUsageRemaining
                    ? quantityInCart
                    : customerUsageRemaining)
              : quantityInCart;
          final predictedDiscountTotal =
              predictedAppliedUnits > 0 && discountPerUnit > 0
              ? double.parse(
                  (predictedAppliedUnits * discountPerUnit).toStringAsFixed(2),
                )
              : 0.0;
          final predictedSubtotal = double.parse(
            (baseUnitPrice * quantityInCart - predictedDiscountTotal)
                .clamp(0, double.infinity)
                .toStringAsFixed(2),
          );
          final predictedEffectiveUnitPrice = quantityInCart > 0
              ? double.parse(
                  (predictedSubtotal / quantityInCart).toStringAsFixed(4),
                )
              : baseUnitPrice;

          productPriceOfferMatches.add({
            'ruleKey':
                relationId(rule['id']) ??
                '$productId:${discountPerUnit.toStringAsFixed(2)}',
            'productId': productId,
            'productName': productName,
            'quantityInCart': quantityInCart,
            'baseUnitPrice': baseUnitPrice,
            'discountPerUnit': discountPerUnit,
            'offerUnitPrice': offerUnitPrice,
            'predictedAppliedUnits': predictedAppliedUnits,
            'predictedDiscountTotal': predictedDiscountTotal,
            'predictedSubtotal': predictedSubtotal,
            'predictedEffectiveUnitPrice': predictedEffectiveUnitPrice,
            'maxOfferCount': maxOfferCount,
            'offerGivenCount': offerGivenCount,
            'globalLimitReached': globalLimitReached,
            'globalRemaining': globalRemaining,
            'maxCustomerCount': maxCustomerCount,
            'offerCustomerCount': offerCustomerCount,
            'customerLimitReached': customerLimitReached,
            'customerRemaining': customerRemaining,
            'alreadyCountedForCustomer': alreadyCountedForCustomer,
            'maxUsagePerCustomer': maxUsagePerCustomer,
            'customerCountLimitEnabled': customerCountLimitEnabled,
            'requiresExistingCustomer': requiresExistingCustomer,
            'blockedForNewCustomer': blockedForNewCustomer,
            'blockedWithoutCustomer': blockedWithoutCustomer,
            'nextBillMessage': blockedForNewCustomer ? nextBillMessage : null,
            'usageLimitEnabled': usageLimitEnabled,
            'usageLimitReached': usageLimitReached,
            'customerUsageCount': customerUsageCount,
            'customerUsageRemaining': customerUsageRemaining,
            'offerCustomerUsage': offerCustomerUsage,
            'branches': ruleBranches,
            'branchEligible': ruleBranchEligible,
            'eligible':
                predictedAppliedUnits > 0 &&
                discountPerUnit > 0 &&
                !blockedByLimits,
            'allowOnBillings': ruleAllowOnBillings,
            'allowOnTableOrders': ruleAllowOnTableOrders,
          });
        }
      }

      final List<Map<String, dynamic>> randomCustomerOfferMatches = [];
      int enabledRandomCustomerOfferRules = 0;
      if (enableRandomCustomerProductOffer &&
          rawRandomCustomerOfferProducts is List) {
        for (final raw in rawRandomCustomerOfferProducts) {
          if (raw is! Map) continue;
          final rule = Map<String, dynamic>.from(raw);
          if (rule['enabled'] != true) continue;
          final ruleAllowOnBillings = toBoolWithDefault(
            rule['allowOnBillings'],
          );
          final ruleAllowOnTableOrders = toBoolWithDefault(
            rule['allowOnTableOrders'],
          );
          if (!allowForCurrentOrderType(
            allowOnBillings: ruleAllowOnBillings,
            allowOnTableOrders: ruleAllowOnTableOrders,
          )) {
            continue;
          }
          final ruleBranches = relationIdsForBranch(rule['branches']);
          final ruleBranchEligible = isBranchEligible(
            activeBranchId,
            ruleBranches,
          );
          if (!ruleBranchEligible) {
            continue;
          }
          enabledRandomCustomerOfferRules += 1;

          final productRef = rule['product'];
          final productId = relationId(productRef);
          final productName = relationName(
            productRef,
            fallback: productId ?? 'Random Offer Product',
          );
          final winnerCount = toNonNegativeDouble(rule['winnerCount']);
          final redeemedCount = toNonNegativeDouble(rule['redeemedCount']);
          final assignedCount = toNonNegativeDouble(rule['assignedCount']);
          final remainingCount = (winnerCount - redeemedCount)
              .clamp(0, double.infinity)
              .toDouble();
          final ruleKey =
              relationId(rule['id']) ?? '$productId:${winnerCount.toInt()}';
          final maxUsagePerCustomer = toNonNegativeDouble(
            rule['maxUsagePerCustomer'],
          );
          final usageLimitEnabled = maxUsagePerCustomer > 0;
          final hasRandomChanceConfig =
              rule.containsKey('randomSelectionChancePercent') &&
              rule['randomSelectionChancePercent'] != null;
          final randomSelectionChancePercent = hasRandomChanceConfig
              ? toNonNegativeDouble(
                  rule['randomSelectionChancePercent'],
                ).clamp(0, 100).toDouble()
              : 100.0;

          double customerUsageCount = 0;
          final rawOfferCustomerUsage = rule['offerCustomerUsage'];
          if (rawOfferCustomerUsage is List) {
            for (final usageRaw in rawOfferCustomerUsage) {
              if (usageRaw is! Map) continue;
              final usageMap = Map<String, dynamic>.from(usageRaw);
              final usageCustomerId = relationId(usageMap['customer']);
              final usageCount = toNonNegativeDouble(
                usageMap['usageCount'] ??
                    usageMap['count'] ??
                    usageMap['usedCount'] ??
                    usageMap['offerCount'],
              );
              if (customerID != null && usageCustomerId == customerID) {
                customerUsageCount = usageCount;
              }
            }
          }

          final usageLimitReached =
              usageLimitEnabled && customerUsageCount >= maxUsagePerCustomer;
          final customerUsageRemaining = usageLimitEnabled
              ? (maxUsagePerCustomer - customerUsageCount)
                    .clamp(0, double.infinity)
                    .toDouble()
              : 0.0;

          final selectedCustomers = relationIds(rule['selectedCustomers']);
          final selectedForCustomer =
              customerID != null && selectedCustomers.contains(customerID);
          final scheduleMatched = isNowWithinSchedule(
            now: nowForRandomOfferPreview,
            availableFromDate: rule['availableFromDate'],
            availableToDate: rule['availableToDate'],
            dailyStartTime: rule['dailyStartTime'],
            dailyEndTime: rule['dailyEndTime'],
          );
          final randomSeed =
              '${lookupPhoneKey.isNotEmpty ? lookupPhoneKey : normalizedPhone}:${randomCustomerOfferCampaignCode.trim()}:$ruleKey:${effectiveIsTableOrder ? 'table' : 'billing'}';
          final randomChancePassed = deterministicChancePass(
            seed: randomSeed,
            chancePercent: randomSelectionChancePercent,
          );
          final eligible =
              remainingCount > 0 &&
              !usageLimitReached &&
              !alreadyRedeemedRandomOfferInCampaign &&
              scheduleMatched &&
              randomChancePassed;

          randomCustomerOfferMatches.add({
            'ruleKey': ruleKey,
            'productId': productId,
            'productName': productName,
            'winnerCount': winnerCount,
            'assignedCount': assignedCount,
            'redeemedCount': redeemedCount,
            'remainingCount': remainingCount,
            'maxUsagePerCustomer': maxUsagePerCustomer,
            'usageLimitEnabled': usageLimitEnabled,
            'usageLimitReached': usageLimitReached,
            'customerUsageCount': customerUsageCount,
            'customerUsageRemaining': customerUsageRemaining,
            'selectedForCustomer': selectedForCustomer,
            'availableFromDate': rule['availableFromDate'],
            'availableToDate': rule['availableToDate'],
            'dailyStartTime': rule['dailyStartTime']?.toString(),
            'dailyEndTime': rule['dailyEndTime']?.toString(),
            'randomSelectionChancePercent': randomSelectionChancePercent,
            'randomChancePassed': randomChancePassed,
            'scheduleMatched': scheduleMatched,
            'eligible': eligible,
            'branches': ruleBranches,
            'branchEligible': ruleBranchEligible,
            'allowOnBillings': ruleAllowOnBillings,
            'allowOnTableOrders': ruleAllowOnTableOrders,
          });
        }
      }

      final eligibleRandomCustomerOfferMatches = randomCustomerOfferMatches
          .where((match) => match['eligible'] == true)
          .toList();
      Map<String, dynamic>? selectedRandomCustomerOfferMatch;
      if (eligibleRandomCustomerOfferMatches.isNotEmpty) {
        final seed =
            '$lookupPhoneKey:${randomCustomerOfferCampaignCode.trim()}:random-preview';
        final index = deterministicIndex(
          seed,
          eligibleRandomCustomerOfferMatches.length,
        );
        if (index >= 0) {
          selectedRandomCustomerOfferMatch = Map<String, dynamic>.from(
            eligibleRandomCustomerOfferMatches[index],
          );
        }
      }
      final randomCustomerOfferEligible =
          selectedRandomCustomerOfferMatch != null;

      final completedBills =
          bills
              .where(
                (raw) =>
                    raw is Map &&
                    (raw['status']?.toString().toLowerCase() == 'completed'),
              )
              .toList()
            ..sort((a, b) {
              final aDate =
                  DateTime.tryParse(
                    (a is Map ? a['createdAt'] : null)?.toString() ?? '',
                  ) ??
                  DateTime.fromMillisecondsSinceEpoch(0);
              final bDate =
                  DateTime.tryParse(
                    (b is Map ? b['createdAt'] : null)?.toString() ?? '',
                  ) ??
                  DateTime.fromMillisecondsSinceEpoch(0);
              return aDate.compareTo(bDate);
            });

      final completedSpendAmount = completedBills.fold<double>(0.0, (sum, raw) {
        if (raw is! Map) return sum;
        final bill = Map<String, dynamic>.from(raw);
        return sum +
            toNonNegativeDouble(bill['grossAmount'] ?? bill['totalAmount']);
      });

      // History-based reward recompute from completed bills (to align legacy customers).
      double historyDerivedRewardPoints = 0;
      double historyDerivedProgressAmount = 0;
      if (offerEnabled && spendAmountPerStep > 0 && pointsPerStep > 0) {
        for (final raw in completedBills) {
          if (raw is! Map) continue;
          final bill = Map<String, dynamic>.from(raw);

          final grossAmount = toNonNegativeDouble(
            bill['grossAmount'] ?? bill['totalAmount'],
          );
          final offerDiscount = toNonNegativeDouble(
            bill['customerOfferDiscount'],
          );
          final offerWasApplied =
              bill['customerOfferApplied'] == true && offerDiscount > 0;

          if (offerWasApplied && resetOnRedeem) {
            historyDerivedRewardPoints = 0;
            historyDerivedProgressAmount = 0;
            continue;
          }

          final totalProgress = historyDerivedProgressAmount + grossAmount;
          final completedSteps = (totalProgress / spendAmountPerStep).floor();
          final earnedPoints = completedSteps * pointsPerStep;
          final consumedAmount = completedSteps * spendAmountPerStep;

          historyDerivedRewardPoints += earnedPoints;
          historyDerivedProgressAmount = double.parse(
            (totalProgress - consumedAmount)
                .clamp(0, double.infinity)
                .toStringAsFixed(2),
          );
        }
      }

      final historyBasedEligible =
          offerEnabled &&
          !isNewCustomer &&
          pointsNeededForOffer > 0 &&
          historyDerivedRewardPoints >= pointsNeededForOffer;

      // Keep customer lookup read-only. Backend decides and applies final offer.
      const historySyncAttempted = false;
      const historySyncFailed = false;
      const historySyncApplied = false;
      final historySnapshotAhead =
          historyDerivedRewardPoints > rewardPoints ||
          historyDerivedProgressAmount > rewardProgressAmount;
      final useHistorySnapshot = historySnapshotAhead;

      final effectiveRewardPoints = useHistorySnapshot
          ? historyDerivedRewardPoints
          : rewardPoints;
      final effectiveRewardProgressAmount = useHistorySnapshot
          ? historyDerivedProgressAmount
          : rewardProgressAmount;
      final effectiveOfferEligible =
          offerEnabled &&
          !isNewCustomer &&
          (historyBasedEligible ||
              (customerDoc['isOfferEligible'] == true) ||
              (pointsNeededForOffer > 0 &&
                  effectiveRewardPoints >= pointsNeededForOffer));

      final remainingPointsForOffer =
          pointsNeededForOffer > effectiveRewardPoints
          ? pointsNeededForOffer - effectiveRewardPoints
          : 0.0;

      double remainingSpendForOffer = 0;
      if (remainingPointsForOffer > 0 &&
          spendAmountPerStep > 0 &&
          pointsPerStep > 0) {
        final stepsNeeded = (remainingPointsForOffer / pointsPerStep).ceil();
        final progressRemainder =
            effectiveRewardProgressAmount % spendAmountPerStep;

        for (var step = 0; step < stepsNeeded; step++) {
          if (step == 0) {
            final neededForFirstStep = spendAmountPerStep - progressRemainder;
            remainingSpendForOffer += neededForFirstStep > 0
                ? neededForFirstStep
                : 0;
          } else {
            remainingSpendForOffer += spendAmountPerStep;
          }
        }
      }

      return {
        'orderType': effectiveIsTableOrder ? 'table' : 'billing',
        'name': customerName,
        'phoneNumber': normalizedPhone,
        'isNewCustomer': isNewCustomer,
        'totalBills': lookupTotalBills,
        'totalAmount': totalAmount,
        'bigBill': bigBill,
        'favouriteProduct': favouriteProductName,
        'favouriteProductQty': favouriteProductQty,
        'favouriteProductAmount': favouriteProductTotal,
        'lastBillAmount': (lastBill?['totalAmount'] as num?)?.toDouble() ?? 0.0,
        'lastBillDate': lastBill?['createdAt'],
        'lastBranch': lastBranch,
        'bills': bills,
        'offer': {
          'enabled': offerEnabled,
          'requiredPhonePresent': hasOfferPhoneNumber,
          'requiredBranchPresent': hasOfferBranch,
          'requiredIdentityPresent': hasRequiredOfferIdentity,
          'branches': customerCreditOfferBranches,
          'branchEligible': customerCreditOfferBranchEligible,
          'allowOnBillings': allowCustomerCreditOfferOnBillings,
          'allowOnTableOrders': allowCustomerCreditOfferOnTableOrders,
          'rewardPoints': effectiveRewardPoints,
          'rewardProgressAmount': effectiveRewardProgressAmount,
          'pointsNeededForOffer': pointsNeededForOffer,
          'remainingPointsForOffer': remainingPointsForOffer,
          'offerAmount': offerAmount,
          'isOfferEligible': effectiveOfferEligible,
          'spendAmountPerStep': spendAmountPerStep,
          'pointsPerStep': pointsPerStep,
          'remainingSpendForOffer': remainingSpendForOffer,
          'completedBillsCount': completedBills.length,
          'completedSpendAmount': completedSpendAmount,
          'allBillsCount': bills.length,
          'allBillsSpendAmount': totalAmount,
          'historyDerivedRewardPoints': historyDerivedRewardPoints,
          'historyDerivedProgressAmount': historyDerivedProgressAmount,
          'historyBasedEligible': historyBasedEligible,
          'historySyncAttempted': historySyncAttempted,
          'historySyncFailed': historySyncFailed,
          'historySyncApplied': historySyncApplied,
          'totalOffersRedeemed': toNonNegativeDouble(
            customerDoc?['totalOffersRedeemed'],
          ).toInt(),
        },
        'productOfferPreview': {
          'enabled': enableProductToProductOffer,
          'requiredPhonePresent': hasOfferPhoneNumber,
          'requiredBranchPresent': hasOfferBranch,
          'requiredIdentityPresent': hasRequiredOfferIdentity,
          'allowOnBillings': allowProductToProductOfferOnBillings,
          'allowOnTableOrders': allowProductToProductOfferOnTableOrders,
          'rulesConfigured': enabledProductOfferRules,
          'matches': productOfferMatches,
        },
        'productPriceOfferPreview': {
          'enabled': enableProductPriceOffer,
          'requiredPhonePresent': hasOfferPhoneNumber,
          'requiredBranchPresent': hasOfferBranch,
          'requiredIdentityPresent': hasRequiredOfferIdentity,
          'allowOnBillings': allowProductPriceOfferOnBillings,
          'allowOnTableOrders': allowProductPriceOfferOnTableOrders,
          'rulesConfigured': enabledProductPriceOfferRules,
          'matches': productPriceOfferMatches,
        },
        'totalPercentageOfferPreview': {
          'enabled': enableTotalPercentageOffer,
          'requiredPhonePresent': hasOfferPhoneNumber,
          'requiredBranchPresent': hasOfferBranch,
          'requiredIdentityPresent': hasRequiredOfferIdentity,
          'branches': totalPercentageOfferBranches,
          'branchEligible': totalPercentageOfferBranchEligible,
          'allowOnBillings': allowTotalPercentageOfferOnBillings,
          'allowOnTableOrders': allowTotalPercentageOfferOnTableOrders,
          'discountPercent': totalPercentageOfferPercent,
          'timezone': totalPercentageOfferTimezone,
          'randomOnly': totalPercentageOfferRandomOnly,
          'randomSelectionChancePercent': totalPercentageOfferChancePercent,
          'randomGatePassed': totalPercentageOfferRandomGatePassed,
          'randomGateBlocked': totalPercentageOfferRandomGateBlocked,
          'availableFromDate': totalPercentageOfferAvailableFromDate,
          'availableToDate': totalPercentageOfferAvailableToDate,
          'dailyStartTime': totalPercentageOfferDailyStartTime?.toString(),
          'dailyEndTime': totalPercentageOfferDailyEndTime?.toString(),
          'scheduleMatched': totalPercentageOfferScheduleMatched,
          'scheduleBlocked': totalPercentageOfferScheduleBlocked,
          'maxOfferCount': totalPercentageOfferMaxOfferCount,
          'maxCustomerCount': totalPercentageOfferMaxCustomerCount,
          'maxUsagePerCustomer': totalPercentageOfferMaxUsagePerCustomer,
          'givenCount': totalPercentageOfferGivenCount,
          'customerCount': totalPercentageOfferCustomerCount,
          'globalRemaining': totalPercentageOfferGlobalRemaining,
          'customerRemaining': totalPercentageOfferCustomerRemaining,
          'usageForCustomer': totalPercentageOfferUsageForCustomer,
          'usageRemaining': totalPercentageOfferUsageRemaining,
          'requiresCustomer': totalPercentageOfferRequiresCustomer,
          'blockedWithoutCustomer': totalPercentageOfferBlockedWithoutCustomer,
          'globalLimitReached': totalPercentageOfferGlobalLimitReached,
          'customerLimitReached': totalPercentageOfferCustomerLimitReached,
          'usageLimitReached': totalPercentageOfferUsageLimitReached,
          'previewEligible': totalPercentageOfferPreviewEligible,
          'alreadyCountedForCustomer':
              totalPercentageOfferAlreadyCountedForCustomer,
          'customerUsageRows': totalPercentageOfferCustomerUsageRows,
          'finalValidationByServer': true,
        },
        'customerEntryPercentageOfferPreview': {
          'enabled': enableCustomerEntryPercentageOffer,
          'requiredPhonePresent': hasOfferPhoneNumber,
          'requiredBranchPresent': hasOfferBranch,
          'requiredIdentityPresent': hasRequiredOfferIdentity,
          'branches': customerEntryPercentageOfferBranches,
          'branchEligible': customerEntryPercentageOfferBranchEligible,
          'allowOnBillings': allowCustomerEntryPercentageOfferOnBillings,
          'allowOnTableOrders': allowCustomerEntryPercentageOfferOnTableOrders,
          'discountPercent': customerEntryPercentageOfferPercent,
          'timezone': customerEntryPercentageOfferTimezone,
          'availableFromDate': customerEntryPercentageOfferAvailableFromDate,
          'availableToDate': customerEntryPercentageOfferAvailableToDate,
          'dailyStartTime': customerEntryPercentageOfferDailyStartTime
              ?.toString(),
          'dailyEndTime': customerEntryPercentageOfferDailyEndTime?.toString(),
          'requiresCustomerEntry': true,
          'hasCustomerEntry': hasCustomerEntryForOffer,
          'scheduleMatched': customerEntryPercentageOfferScheduleMatched,
          'scheduleBlocked': customerEntryPercentageOfferScheduleBlocked,
          'previewEligible': customerEntryPercentageOfferPreviewEligible,
          'finalValidationByServer': true,
        },
        'randomCustomerOfferPreview': {
          'enabled': enableRandomCustomerProductOffer,
          'requiredPhonePresent': hasOfferPhoneNumber,
          'requiredBranchPresent': hasOfferBranch,
          'requiredIdentityPresent': hasRequiredOfferIdentity,
          'allowOnBillings': allowRandomCustomerProductOfferOnBillings,
          'allowOnTableOrders': allowRandomCustomerProductOfferOnTableOrders,
          'rulesConfigured': enabledRandomCustomerOfferRules,
          'campaignCode': randomCustomerOfferCampaignCode,
          'timezone': randomCustomerOfferTimezone,
          'alreadyRedeemedInCampaign': alreadyRedeemedRandomOfferInCampaign,
          'isEligible': randomCustomerOfferEligible,
          'matches': randomCustomerOfferMatches,
          'selectedMatch': selectedRandomCustomerOfferMatch,
          'finalValidationByServer': true,
        },
      };
    } catch (e) {
      debugPrint("Error fetching customer data: $e");
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> fetchCustomerLookupPreview(
    String phoneNumber, {
    int limit = 15,
    bool includeCancelled = false,
    bool useHeavyFallback = true,
    bool includeGlobalLookup = true,
  }) async {
    try {
      final normalizedPhone = phoneNumber.replaceAll(RegExp(r'\D'), '');
      if (normalizedPhone.length < 10) return null;

      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('token');
      if (token == null) return null;

      final headers = {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      };

      int readCount(dynamic value) {
        if (value is num) return value.toInt();
        if (value is String) return int.tryParse(value) ?? 0;
        return 0;
      }

      double readMoney(dynamic value) {
        if (value is num) return value.toDouble();
        if (value is String) return double.tryParse(value) ?? 0.0;
        return 0.0;
      }

      Map<String, dynamic>? asMap(dynamic value) {
        if (value is Map) return Map<String, dynamic>.from(value);
        return null;
      }

      List<dynamic> asList(dynamic value) {
        if (value is List) return List<dynamic>.from(value);
        return const [];
      }

      int readFirstPositiveCount(List<dynamic> candidates) {
        for (final candidate in candidates) {
          final parsed = readCount(candidate);
          if (parsed > 0) return parsed;
        }
        return 0;
      }

      double readFirstPositiveMoney(List<dynamic> candidates) {
        for (final candidate in candidates) {
          final parsed = readMoney(candidate);
          if (parsed > 0) return parsed;
        }
        return 0.0;
      }

      List<dynamic> extractBills(dynamic raw) {
        if (raw is List) return List<dynamic>.from(raw);
        if (raw is Map) {
          final map = Map<String, dynamic>.from(raw);
          return asList(
            map['bills'] ??
                map['billings'] ??
                map['docs'] ??
                map['history'] ??
                map['items'] ??
                map['rows'] ??
                map['results'] ??
                map['records'],
          );
        }
        return const [];
      }

      List<dynamic> readBillsFromPayload(Map<String, dynamic> payload) {
        final nestedData =
            asMap(payload['data']) ?? asMap(payload['result']) ?? payload;
        final historyMap =
            asMap(payload['history']) ??
            asMap(nestedData['history']) ??
            asMap(asMap(payload['summary'])?['history']) ??
            asMap(asMap(nestedData['summary'])?['history']);
        return extractBills(
          payload['bills'] ??
              payload['billings'] ??
              payload['docs'] ??
              payload['history'] ??
              nestedData['bills'] ??
              nestedData['billings'] ??
              nestedData['docs'] ??
              nestedData['history'] ??
              asMap(payload['summary'])?['bills'] ??
              asMap(payload['summary'])?['docs'] ??
              asMap(nestedData['summary'])?['bills'] ??
              asMap(nestedData['summary'])?['docs'] ??
              historyMap?['bills'] ??
              historyMap?['billings'] ??
              historyMap?['docs'],
        );
      }

      int historyCountOf(Map<String, dynamic>? result) {
        if (result == null) return 0;
        return (result['totalBills'] as num?)?.toInt() ?? 0;
      }

      double historyAmountOf(Map<String, dynamic>? result) {
        if (result == null) return 0.0;
        return (result['totalAmount'] as num?)?.toDouble() ?? 0.0;
      }

      List<dynamic> historyBillsOf(Map<String, dynamic>? result) {
        if (result == null) return const [];
        final bills = result['bills'];
        if (bills is List) return List<dynamic>.from(bills);
        return const [];
      }

      bool hasHistorySnapshot(Map<String, dynamic>? result) {
        if (result == null) return false;
        if (historyCountOf(result) > 0) return true;
        if (historyAmountOf(result) > 0) return true;
        return historyBillsOf(result).isNotEmpty;
      }

      Map<String, dynamic> preferBetterHistory(
        Map<String, dynamic> primary,
        Map<String, dynamic> candidate,
      ) {
        final primaryCount = historyCountOf(primary);
        final candidateCount = historyCountOf(candidate);
        if (candidateCount > primaryCount) return candidate;
        if (primaryCount > candidateCount) return primary;

        final primaryAmount = historyAmountOf(primary);
        final candidateAmount = historyAmountOf(candidate);
        if (candidateAmount > primaryAmount) return candidate;
        if (primaryAmount > candidateAmount) return primary;

        final primaryBills = historyBillsOf(primary).length;
        final candidateBills = historyBillsOf(candidate).length;
        if (candidateBills > primaryBills) return candidate;
        return primary;
      }

      Map<String, dynamic> mergeLookupWithFallback(
        Map<String, dynamic> lookup,
        Map<String, dynamic> fallback,
      ) {
        final merged = Map<String, dynamic>.from(lookup);
        final mergedName = merged['name']?.toString().trim() ?? '';
        final fallbackName = fallback['name']?.toString().trim() ?? '';
        if (mergedName.isEmpty && fallbackName.isNotEmpty) {
          merged['name'] = fallbackName;
        }

        final fallbackBills = historyCountOf(fallback);
        if (fallbackBills > historyCountOf(merged)) {
          merged['totalBills'] = fallbackBills;
        }

        final fallbackAmount = historyAmountOf(fallback);
        if (fallbackAmount > historyAmountOf(merged)) {
          merged['totalAmount'] = fallbackAmount;
        }

        final fallbackBillList = historyBillsOf(fallback);
        if (fallbackBillList.length > historyBillsOf(merged).length) {
          merged['bills'] = fallbackBillList;
        }

        if (historyCountOf(merged) > 0 || historyAmountOf(merged) > 0) {
          merged['isNewCustomer'] = false;
        }

        return merged;
      }

      bool shouldTryBillingFallback(Map<String, dynamic> lookupResult) {
        final totalBills = historyCountOf(lookupResult);
        final totalAmount = historyAmountOf(lookupResult);
        final loadedBills = historyBillsOf(lookupResult).length;
        final hasHistory = hasHistorySnapshot(lookupResult);
        final isNewCustomer = lookupResult['isNewCustomer'] == true;
        final resolvedName = lookupResult['name']?.toString().trim() ?? '';
        if (!hasHistory) {
          return !(isNewCustomer && resolvedName.isEmpty);
        }

        // When API returns large total bill count with limited docs payload, the
        // spent amount can represent only recent/partial history. Fetch fallback
        // snapshot to normalize total amount and count together.
        final hasPartialDocs = totalBills > loadedBills && loadedBills > 0;
        final hasMissingDocs = totalBills > 0 && loadedBills == 0;
        final hasMissingAmount = totalBills > 0 && totalAmount <= 0;
        return hasPartialDocs || hasMissingDocs || hasMissingAmount;
      }

      final clampedLimit = limit.clamp(1, 50).toInt();

      Future<Map<String, dynamic>?> requestLookupData({
        String? branchId,
      }) async {
        final lookupQuery = <String, String>{
          'phoneNumber': normalizedPhone,
          'limit': clampedLimit.toString(),
          'includeCancelled': includeCancelled ? 'true' : 'false',
        };
        final trimmedBranchId = branchId?.trim();
        if (trimmedBranchId != null && trimmedBranchId.isNotEmpty) {
          lookupQuery['branchId'] = trimmedBranchId;
        }

        final lookupUri = Uri.parse(
          'https://app.theblackforestcakes.com/api/billing/customer-lookup',
        ).replace(queryParameters: lookupQuery);
        final lookupResponse = await http.get(lookupUri, headers: headers);
        if (lookupResponse.statusCode != 200) return null;

        final decoded = jsonDecode(lookupResponse.body);
        if (decoded is! Map) return null;
        return Map<String, dynamic>.from(decoded);
      }

      Map<String, dynamic> parseLookupPreview(Map<String, dynamic> lookupData) {
        final nestedData =
            asMap(lookupData['data']) ?? asMap(lookupData['result']);
        final summaryMap =
            asMap(lookupData['summary']) ?? asMap(nestedData?['summary']);
        final statsMap =
            asMap(lookupData['stats']) ?? asMap(nestedData?['stats']);
        final historyMap =
            asMap(lookupData['history']) ??
            asMap(nestedData?['history']) ??
            asMap(summaryMap?['history']) ??
            asMap(statsMap?['history']);
        final bills = extractBills(
          lookupData['bills'] ??
              lookupData['billings'] ??
              lookupData['docs'] ??
              lookupData['history'] ??
              nestedData?['bills'] ??
              nestedData?['billings'] ??
              nestedData?['docs'] ??
              nestedData?['history'] ??
              summaryMap?['bills'] ??
              summaryMap?['docs'] ??
              summaryMap?['history'] ??
              statsMap?['bills'] ??
              statsMap?['docs'] ??
              historyMap?['bills'] ??
              historyMap?['docs'],
        );

        Map<String, dynamic>? customerDoc;
        final customerCandidates = [
          lookupData['customer'],
          lookupData['customerDoc'],
          lookupData['customerDetails'],
          nestedData?['customer'],
          nestedData?['customerDoc'],
          nestedData?['customerDetails'],
          summaryMap?['customer'],
          summaryMap?['customerDoc'],
          summaryMap?['customerDetails'],
          historyMap?['customer'],
          historyMap?['customerDoc'],
          historyMap?['customerDetails'],
          statsMap?['customer'],
          statsMap?['customerDoc'],
          statsMap?['customerDetails'],
        ];
        for (final candidate in customerCandidates) {
          final map = asMap(candidate);
          if (map != null) {
            customerDoc = map;
            break;
          }
        }
        if (customerDoc == null) {
          final customerList = asList(
            lookupData['customers'] ??
                lookupData['customerDocs'] ??
                nestedData?['customers'] ??
                nestedData?['docs'] ??
                summaryMap?['customers'] ??
                summaryMap?['customerDocs'] ??
                historyMap?['customers'] ??
                historyMap?['customerDocs'],
          );
          if (customerList.isNotEmpty && customerList.first is Map) {
            customerDoc = Map<String, dynamic>.from(customerList.first as Map);
          }
        }

        final directName = lookupData['name']?.toString().trim() ?? '';
        final docName = customerDoc?['name']?.toString().trim() ?? '';
        final firstBill = bills.isNotEmpty && bills.first is Map
            ? Map<String, dynamic>.from(bills.first as Map)
            : null;
        final firstBillCustomer = asMap(firstBill?['customerDetails']);
        final billName = firstBillCustomer?['name']?.toString().trim() ?? '';
        final resolvedName = directName.isNotEmpty
            ? directName
            : docName.isNotEmpty
            ? docName
            : billName;

        final meta = asMap(lookupData['meta']);
        final pagination = asMap(lookupData['pagination']);
        final nestedMeta = asMap(nestedData?['meta']);
        final nestedPagination = asMap(nestedData?['pagination']);
        final summaryMeta = asMap(summaryMap?['meta']);
        final summaryPagination = asMap(summaryMap?['pagination']);
        final statsSummary = asMap(statsMap?['summary']);
        final customerHistoryMap = asMap(customerDoc?['history']);
        final customerStatsMap = asMap(customerDoc?['stats']);

        int totalBills = readFirstPositiveCount([
          lookupData['totalBills'],
          lookupData['billCount'],
          lookupData['count'],
          lookupData['historyCount'],
          lookupData['totalDocs'],
          nestedData?['totalBills'],
          nestedData?['billCount'],
          nestedData?['count'],
          nestedData?['historyCount'],
          nestedData?['totalDocs'],
          customerDoc?['totalBills'],
          customerDoc?['billCount'],
          customerDoc?['count'],
          customerDoc?['historyCount'],
          historyMap?['totalBills'],
          historyMap?['billCount'],
          historyMap?['count'],
          historyMap?['historyCount'],
          historyMap?['totalDocs'],
          summaryMap?['totalBills'],
          summaryMap?['billCount'],
          summaryMap?['count'],
          summaryMap?['historyCount'],
          summaryMap?['totalDocs'],
          statsMap?['totalBills'],
          statsMap?['billCount'],
          statsMap?['count'],
          statsMap?['historyCount'],
          statsMap?['totalDocs'],
          customerHistoryMap?['totalBills'],
          customerHistoryMap?['billCount'],
          customerHistoryMap?['count'],
          customerHistoryMap?['historyCount'],
          customerHistoryMap?['totalDocs'],
          customerStatsMap?['totalBills'],
          customerStatsMap?['billCount'],
          customerStatsMap?['count'],
          customerStatsMap?['historyCount'],
          customerStatsMap?['totalDocs'],
          meta?['totalBills'],
          meta?['billCount'],
          meta?['count'],
          meta?['totalDocs'],
          pagination?['total'],
          pagination?['totalDocs'],
          nestedMeta?['totalBills'],
          nestedMeta?['billCount'],
          nestedMeta?['count'],
          nestedMeta?['totalDocs'],
          nestedPagination?['total'],
          nestedPagination?['totalDocs'],
          summaryMeta?['totalBills'],
          summaryMeta?['billCount'],
          summaryMeta?['count'],
          summaryMeta?['totalDocs'],
          summaryPagination?['total'],
          summaryPagination?['totalDocs'],
          statsSummary?['totalBills'],
          statsSummary?['billCount'],
          statsSummary?['count'],
          statsSummary?['totalDocs'],
        ]);
        if (totalBills <= 0) totalBills = bills.length;

        double totalAmount = readFirstPositiveMoney([
          lookupData['totalAmount'],
          lookupData['totalSpent'],
          lookupData['totalSpend'],
          lookupData['spentAmount'],
          lookupData['spent'],
          lookupData['lifetimeSpend'],
          lookupData['customerSpend'],
          nestedData?['totalAmount'],
          nestedData?['totalSpent'],
          nestedData?['totalSpend'],
          nestedData?['spentAmount'],
          nestedData?['spent'],
          nestedData?['lifetimeSpend'],
          nestedData?['customerSpend'],
          customerDoc?['totalAmount'],
          customerDoc?['totalSpent'],
          customerDoc?['spentAmount'],
          customerDoc?['spent'],
          customerDoc?['lifetimeSpend'],
          customerHistoryMap?['totalAmount'],
          customerHistoryMap?['totalSpent'],
          customerHistoryMap?['spentAmount'],
          customerHistoryMap?['spent'],
          customerStatsMap?['totalAmount'],
          customerStatsMap?['totalSpent'],
          customerStatsMap?['spentAmount'],
          customerStatsMap?['spent'],
          historyMap?['totalAmount'],
          historyMap?['totalSpent'],
          historyMap?['spentAmount'],
          historyMap?['spent'],
          summaryMap?['totalAmount'],
          summaryMap?['totalSpent'],
          summaryMap?['spentAmount'],
          summaryMap?['spent'],
          statsMap?['totalAmount'],
          statsMap?['totalSpent'],
          statsMap?['spentAmount'],
          statsMap?['spent'],
          statsSummary?['totalAmount'],
          statsSummary?['totalSpent'],
          statsSummary?['spentAmount'],
          statsSummary?['spent'],
        ]);
        if (totalAmount <= 0 && bills.isNotEmpty) {
          double running = 0.0;
          for (final bill in bills) {
            if (bill is Map) {
              running += readMoney(
                bill['totalAmount'] ??
                    bill['grossAmount'] ??
                    bill['finalAmount'] ??
                    bill['subtotal'] ??
                    bill['amount'],
              );
            }
          }
          totalAmount = running;
        }

        final isNewCustomerFlag = lookupData['isNewCustomer'];
        final isNewCustomer = isNewCustomerFlag is bool
            ? isNewCustomerFlag
            : (customerDoc == null && totalBills == 0);

        final result = <String, dynamic>{
          'name': resolvedName,
          'phoneNumber': normalizedPhone,
          'totalBills': totalBills,
          'totalAmount': totalAmount,
          'isNewCustomer': isNewCustomer,
          'orderType': 'all',
        };

        if (bills.isNotEmpty) {
          result['bills'] = bills;
        }
        return result;
      }

      Future<Map<String, dynamic>?> requestBillingHistoryFallback({
        String? branchId,
      }) async {
        const int fallbackPageLimit = 100;
        const int fallbackMaxPages = 20;
        final trimmedBranchId = branchId?.trim();
        final baseQuery = <String, String>{
          'sort': '-createdAt',
          'limit': fallbackPageLimit.toString(),
          'depth': '0',
        };
        if (trimmedBranchId != null && trimmedBranchId.isNotEmpty) {
          baseQuery['where[branch][equals]'] = trimmedBranchId;
        }

        final possiblePhoneFields = [
          'customerDetails.phoneNumber',
          'customerDetails.phone',
          'customerPhone',
          'phoneNumber',
        ];

        for (final phoneField in possiblePhoneFields) {
          final query = Map<String, String>.from(baseQuery);
          query['where[$phoneField][equals]'] = normalizedPhone;
          final firstPageUri = Uri.parse(
            'https://app.theblackforestcakes.com/api/billings',
          ).replace(queryParameters: query);
          final firstPageResponse = await http.get(
            firstPageUri,
            headers: headers,
          );
          if (firstPageResponse.statusCode != 200) continue;

          final decoded = jsonDecode(firstPageResponse.body);
          if (decoded is! Map) continue;
          final payload = Map<String, dynamic>.from(decoded);

          final collectedBills = <Map<String, dynamic>>[];
          final seenBillIds = <String>{};
          void addBills(dynamic rawBills) {
            final entries = rawBills is List ? rawBills : <dynamic>[];
            for (final entry in entries) {
              if (entry is! Map) continue;
              final bill = Map<String, dynamic>.from(entry);
              final billId =
                  (bill['id'] ??
                          bill['_id'] ??
                          bill[r'$oid'] ??
                          bill['invoiceNumber'] ??
                          '')
                      .toString();
              if (billId.isNotEmpty && seenBillIds.contains(billId)) continue;
              if (billId.isNotEmpty) {
                seenBillIds.add(billId);
              }
              collectedBills.add(bill);
            }
          }

          addBills(readBillsFromPayload(payload));

          final payloadData =
              asMap(payload['data']) ?? asMap(payload['result']);
          final payloadMeta = asMap(payload['meta']);
          final payloadPagination = asMap(payload['pagination']);
          final payloadDataMeta = asMap(payloadData?['meta']);
          final payloadDataPagination = asMap(payloadData?['pagination']);

          final totalBillsHint = readFirstPositiveCount([
            payload['totalBills'],
            payload['billCount'],
            payload['count'],
            payload['historyCount'],
            payload['totalDocs'],
            payloadData?['totalBills'],
            payloadData?['billCount'],
            payloadData?['count'],
            payloadData?['historyCount'],
            payloadData?['totalDocs'],
            payloadMeta?['totalBills'],
            payloadMeta?['billCount'],
            payloadMeta?['count'],
            payloadMeta?['totalDocs'],
            payloadPagination?['total'],
            payloadPagination?['totalDocs'],
            payloadDataMeta?['totalBills'],
            payloadDataMeta?['billCount'],
            payloadDataMeta?['count'],
            payloadDataMeta?['totalDocs'],
            payloadDataPagination?['total'],
            payloadDataPagination?['totalDocs'],
          ]);

          var totalPages = readFirstPositiveCount([
            payload['totalPages'],
            payloadData?['totalPages'],
            payloadMeta?['totalPages'],
            payloadPagination?['totalPages'],
            payloadDataMeta?['totalPages'],
            payloadDataPagination?['totalPages'],
          ]);
          if (totalPages <= 0 && totalBillsHint > 0) {
            totalPages = (totalBillsHint / fallbackPageLimit).ceil();
          }
          if (totalPages < 1) totalPages = 1;

          final pagesToFetch = totalPages > fallbackMaxPages
              ? fallbackMaxPages
              : totalPages;
          for (var page = 2; page <= pagesToFetch; page++) {
            final pagedQuery = Map<String, String>.from(query);
            pagedQuery['page'] = page.toString();
            final pageUri = Uri.parse(
              'https://app.theblackforestcakes.com/api/billings',
            ).replace(queryParameters: pagedQuery);
            final pageResponse = await http.get(pageUri, headers: headers);
            if (pageResponse.statusCode != 200) break;
            final pageDecoded = jsonDecode(pageResponse.body);
            if (pageDecoded is! Map) break;
            final pagePayload = Map<String, dynamic>.from(pageDecoded);
            addBills(readBillsFromPayload(pagePayload));
          }

          var bills = List<Map<String, dynamic>>.from(collectedBills);
          if (!includeCancelled && bills.isNotEmpty) {
            bills = bills.where((bill) {
              final status = bill['status']?.toString().toLowerCase().trim();
              return status != 'cancelled' && status != 'canceled';
            }).toList();
          }

          double totalAmount = 0.0;
          for (final bill in bills) {
            totalAmount += readMoney(
              bill['totalAmount'] ??
                  bill['grossAmount'] ??
                  bill['finalAmount'] ??
                  bill['subtotal'] ??
                  bill['amount'],
            );
          }
          totalAmount = double.parse(totalAmount.toStringAsFixed(2));

          var totalBills = bills.length;
          if (totalBills <= 0 && totalBillsHint > 0) {
            totalBills = totalBillsHint;
          }

          String resolvedName = payload['name']?.toString().trim() ?? '';
          if (resolvedName.isEmpty) {
            for (final bill in bills) {
              final customer = asMap(bill['customerDetails']);
              final billName = customer?['name']?.toString().trim() ?? '';
              if (billName.isNotEmpty) {
                resolvedName = billName;
                break;
              }
            }
          }

          bills.sort((a, b) {
            final aDate =
                DateTime.tryParse(a['createdAt']?.toString() ?? '') ??
                DateTime.fromMillisecondsSinceEpoch(0);
            final bDate =
                DateTime.tryParse(b['createdAt']?.toString() ?? '') ??
                DateTime.fromMillisecondsSinceEpoch(0);
            return bDate.compareTo(aDate);
          });

          final result = <String, dynamic>{
            'name': resolvedName,
            'phoneNumber': normalizedPhone,
            'totalBills': totalBills,
            'totalAmount': totalAmount,
            'isNewCustomer': totalBills == 0,
            'orderType': 'all',
          };
          if (bills.isNotEmpty) {
            result['bills'] = bills.take(clampedLimit).toList();
          }

          if (hasHistorySnapshot(result) || resolvedName.isNotEmpty) {
            return result;
          }
        }

        return null;
      }

      final activeBranchId = _branchId?.trim();
      final scopedLookup = await requestLookupData(branchId: activeBranchId);
      if (scopedLookup == null) return null;
      final scopedResult = parseLookupPreview(scopedLookup);
      var preferredResult = scopedResult;

      final hasScopedBranch =
          activeBranchId != null && activeBranchId.isNotEmpty;
      if (hasScopedBranch && includeGlobalLookup) {
        final globalLookup = await requestLookupData();
        if (globalLookup != null) {
          final globalResult = parseLookupPreview(globalLookup);
          preferredResult = preferBetterHistory(preferredResult, globalResult);
        }
      }

      if (!useHeavyFallback || !shouldTryBillingFallback(preferredResult)) {
        return preferredResult;
      }

      final scopedFallback = await requestBillingHistoryFallback(
        branchId: activeBranchId,
      );
      var bestFallback = scopedFallback;

      if (hasScopedBranch && includeGlobalLookup) {
        final globalFallback = await requestBillingHistoryFallback();
        if (globalFallback != null) {
          bestFallback = bestFallback == null
              ? globalFallback
              : preferBetterHistory(bestFallback, globalFallback);
        }
      }

      if (bestFallback != null) {
        return mergeLookupWithFallback(preferredResult, bestFallback);
      }

      return preferredResult;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _getCustomerOfferSettings(
    Map<String, String> headers,
  ) async {
    final now = DateTime.now();
    final cached = _cachedOfferSettings;
    if (cached != null &&
        _cachedOfferSettingsAt != null &&
        now.difference(_cachedOfferSettingsAt!) < _offerSettingsCacheTtl) {
      return Map<String, dynamic>.from(cached);
    }

    try {
      final response = await http.get(
        Uri.parse(
          'https://app.theblackforestcakes.com/api/globals/customer-offer-settings?depth=0',
        ),
        headers: headers,
      );
      if (response.statusCode != 200) {
        return cached == null ? null : Map<String, dynamic>.from(cached);
      }
      final settingsData = jsonDecode(response.body);
      if (settingsData is! Map) {
        return cached == null ? null : Map<String, dynamic>.from(cached);
      }
      final settingsMap = Map<String, dynamic>.from(settingsData);
      _cachedOfferSettings = settingsMap;
      _cachedOfferSettingsAt = now;
      return Map<String, dynamic>.from(settingsMap);
    } catch (_) {
      return cached == null ? null : Map<String, dynamic>.from(cached);
    }
  }
}
