import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:blackforest_app/app_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:blackforest_app/api_config.dart';
import 'package:blackforest_app/auth_session_manager.dart';

class StockProvider extends ChangeNotifier {
  // ========== STEP SYSTEM ==========
  String _step = "categories";
  String get step => _step;
  set step(String value) {
    _step = value;
    notifyListeners();
  }

  // ========== DELIVERY DATE ==========
  DateTime? _deliveryDate;
  bool _isSameDay = false;

  DateTime? get deliveryDate => _deliveryDate;
  bool get isSameDay => _isSameDay;

  set deliveryDate(DateTime? v) {
    _deliveryDate = v;
    notifyListeners();
  }

  void toggleSameDay() {
    _isSameDay = !_isSameDay;
    final now = DateTime.now();
    if (_isSameDay) {
      _deliveryDate = now;
    } else {
      _deliveryDate = DateTime(
        now.year,
        now.month,
        now.day,
      ).add(const Duration(days: 1, hours: 10));
    }
    notifyListeners();
  }

  // Explicit setters for UI buttons
  void setStockMode() {
    _isSameDay = false;
    final now = DateTime.now();
    _deliveryDate = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 1, hours: 10));
    notifyListeners();
  }

  void setLiveMode() {
    _isSameDay = true;
    _deliveryDate = DateTime.now();
    notifyListeners();
  }

  // ========== CATEGORY DATA ==========
  List<dynamic> _categories = [];
  List<dynamic> get categories => _categories;

  // ========== PRODUCT DATA ==========
  List<dynamic> _products = [];
  List<dynamic> _filteredProducts = [];
  List<dynamic> get products => _products;
  List<dynamic> get filteredProducts => _filteredProducts;

  // ========== REPORT DATA ==========
  List<dynamic> _stockReports = [];
  List<dynamic> get stockReports => _stockReports;
  String? _reportError;
  String? get reportError => _reportError;

  bool _isLoading = true;
  bool get isLoading => _isLoading;

  String? _selectedCategoryId;
  String? _selectedCategoryName;
  String? get selectedCategoryId => _selectedCategoryId;
  String? get selectedCategoryName => _selectedCategoryName;

  bool _isSubmitting = false;
  bool get isSubmitting => _isSubmitting;

  String? _userRole;
  String? _companyId;
  String? _branchId;
  String? get userRole => _userRole;
  String? get companyId => _companyId;
  String? get branchId => _overrideBranchId ?? _branchId;

  bool _isChef = false;
  bool get isChef => _isChef;
  final Set<String> _assignedChefCategoryIds = {};
  Set<String> get assignedChefCategoryIds => _assignedChefCategoryIds;

  // ========== SUPERADMIN BRANCH SELECTION ==========
  List<dynamic> _availableBranches = [];
  String? _overrideBranchId;

  List<dynamic> get availableBranches => _availableBranches;
  String? get overrideBranchId => _overrideBranchId;

  // ========== FIELD MAPS ==========
  final Map<String, double?> _requiredQty = {};
  final Map<String, double?> _inStock = {};
  final Map<String, bool> _selected = {};
  final Map<String, TextEditingController> _requiredCtrl = {};
  final Map<String, TextEditingController> _stockCtrl = {};
  final Map<String, String> _productNames = {};
  final Map<String, double> _prices = {};
  final Map<String, String> _units = {};
  final Map<String, double> _baseQuantities = {};

  final TextEditingController _searchCtrl = TextEditingController();

  Map<String, double?> get quantities => _requiredQty;
  Map<String, double?> get inStock => _inStock;
  Map<String, bool> get selected => _selected;
  Map<String, TextEditingController> get qtyCtrl => _requiredCtrl;
  Map<String, TextEditingController> get stockCtrl => _stockCtrl;
  Map<String, String> get productNames => _productNames;
  Map<String, double> get prices => _prices;
  Map<String, String> get units => _units;
  Map<String, double> get baseQuantities => _baseQuantities;
  TextEditingController get searchCtrl => _searchCtrl;

  // ========== CONSTRUCTOR ==========
  StockProvider() {
    _loadStockCategories();
    _searchCtrl.addListener(_filterProducts);

    final now = DateTime.now();
    _deliveryDate = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 1, hours: 10));
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _requiredCtrl.forEach((_, c) => c.dispose());
    _stockCtrl.forEach((_, c) => c.dispose());
    super.dispose();
  }

  // ========== SYNC BRANCH ID ==========
  Future<void> syncBranchId() async {
    final prefs = await SharedPreferences.getInstance();
    final localBranchId =
        prefs.getString("branchId") ?? prefs.getString("branch");
    if (localBranchId != null && localBranchId.isNotEmpty) {
      if (_branchId != localBranchId) {
        _branchId = localBranchId;
        notifyListeners();
      }
    }
  }

  // ========== IP HELPERS ==========
  int _ipToInt(String ip) {
    final parts = ip.split('.').map(int.parse).toList();
    return (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3];
  }

  bool _ipInRange(String ip, String range) {
    final parts = range.split("-");
    if (parts.length != 2) return false;

    final start = _ipToInt(parts[0].trim());
    final end = _ipToInt(parts[1].trim());
    final device = _ipToInt(ip);

    return device >= start && device <= end;
  }

  Future<String?> _deviceIp() async {
    try {
      final info = NetworkInfo();
      return await info.getWifiIP();
    } catch (_) {
      return null;
    }
  }

  // ========== LOAD USER DATA ==========
  Future<void> _loadUserData(String token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final localBranchId =
          prefs.getString("branchId") ?? prefs.getString("branch");

      final res = await http.get(
        Uri.parse("${ApiConfig.baseUrl}/users/me?depth=2"),
        headers: {
          ...ApiConfig.getHeaders(token),
          http.skipUnauthorizedLogoutHeaderName: 'true',
        },
      );

      if (res.statusCode != 200) return;

      final data = jsonDecode(res.body);
      final user = data["user"] ?? data;

      _userRole = user["role"];
      final roleLower = _userRole?.toLowerCase() ?? '';
      _isChef = roleLower == 'chef';

      _assignedChefCategoryIds.clear();
      final userCats = user["categories"];
      if (userCats is List) {
        for (var c in userCats) {
          final cId = (c is Map ? (c['id'] ?? c['_id'] ?? c[r'$oid']) : c)?.toString().trim() ?? '';
          if (cId.isNotEmpty) _assignedChefCategoryIds.add(cId);
        }
      } else if (userCats is Map) {
        final cId = (userCats['id'] ?? userCats['_id'] ?? userCats[r'$oid'])?.toString().trim() ?? '';
        if (cId.isNotEmpty) _assignedChefCategoryIds.add(cId);
      }
      if (roleLower == 'kitchen' && _assignedChefCategoryIds.isNotEmpty) {
        _isChef = true;
      }

      if (_isChef) {
        await prefs.setStringList('chef_assigned_category_ids', _assignedChefCategoryIds.toList());
        await prefs.setString('chef_assigned_category_ids_csv', _assignedChefCategoryIds.join(','));
      }

      if (_userRole == "company") {
        _companyId = user["company"] is Map
            ? user["company"]["id"]
            : user["company"];
      }

      if (localBranchId != null && localBranchId.isNotEmpty) {
        _branchId = localBranchId;
        try {
          final bRes = await http.get(
            Uri.parse("${ApiConfig.baseUrl}/branches/$localBranchId?depth=1"),
            headers: {
              ...ApiConfig.getHeaders(token),
              http.skipUnauthorizedLogoutHeaderName: 'true',
            },
          );
          if (bRes.statusCode == 200) {
            final bData = jsonDecode(bRes.body);
            final comp = bData["company"];
            _companyId = comp is Map ? comp["id"] : comp;
          }
        } catch (_) {}
      } else if (user["branch"] != null) {
        _branchId = user["branch"] is Map
            ? user["branch"]["id"]
            : user["branch"];
        final comp = user["branch"] is Map ? user["branch"]["company"] : null;
        _companyId = comp is Map ? comp["id"] : comp;
      } else if (_userRole == "waiter" ||
          _userRole == "kitchen" ||
          _userRole == "chef" ||
          _userRole == "manager" ||
          _userRole == "cashier") {
        await _detectWaiterBranch(token);
      }

      if (_userRole == "superadmin") {
        await fetchBranches(token);
      }

      notifyListeners();
    } catch (_) {}
  }

  Future<void> _detectWaiterBranch(String token) async {
    final ip = await _deviceIp();
    if (ip == null) return;

    final res = await http.get(
      Uri.parse("${ApiConfig.baseUrl}/branches?depth=1"),
      headers: ApiConfig.getHeaders(token),
    );

    if (res.statusCode != 200) return;

    final docs = jsonDecode(res.body)["docs"] ?? [];

    for (var b in docs) {
      final range = b["ipAddress"]?.toString().trim();

      if (range != null && (_ipInRange(ip, range) || ip == range)) {
        _branchId = b["id"];

        final comp = b["company"];
        _companyId = comp is Map ? comp["id"] : comp;

        break;
      }
    }

    notifyListeners();
  }

  Future<List<String>> _matchingCompanies(String token, String? ip) async {
    if (ip == null) return [];
    List<String> out = [];

    final res = await http.get(
      Uri.parse("${ApiConfig.baseUrl}/branches?depth=1"),
      headers: ApiConfig.getHeaders(token),
    );

    if (res.statusCode != 200) return [];

    final docs = jsonDecode(res.body)["docs"] ?? [];

    for (var b in docs) {
      final range = b["ipAddress"]?.toString().trim();
      if (range != null && _ipInRange(ip, range)) {
        final comp = b["company"];
        final cid = comp is Map ? comp["id"] : comp?.toString();
        if (cid != null) out.add(cid);
      }
    }

    return out;
  }

  // ========== FETCH BRANCHES (SUPERADMIN) ==========
  Future<void> fetchBranches(String token) async {
    try {
      final res = await http.get(
        Uri.parse("${ApiConfig.baseUrl}/branches?depth=1&limit=100"),
        headers: ApiConfig.getHeaders(token),
      );
      if (res.statusCode == 200) {
        _availableBranches = jsonDecode(res.body)["docs"] ?? [];
      }
    } catch (_) {}
  }

  // ========== SET OVERRIDE BRANCH ==========
  Future<void> setOverrideBranch(String? branchId) async {
    _overrideBranchId = branchId;
    notifyListeners();
    if (_selectedCategoryId != null) {
      await loadProducts();
    }
  }

  // ========== LOAD STOCK CATEGORIES ==========
  Future<void> loadStockCategories() async {
    await _loadStockCategories();
  }

  Future<void> _loadStockCategories() async {
    _isLoading = true;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString("token");

    if (token == null) return;

    if (_userRole == null) await _loadUserData(token);

    final bool isChefUser = _isChef || _userRole?.toLowerCase() == 'chef';
    if (isChefUser) {
      if (_assignedChefCategoryIds.isEmpty) {
        final cached = prefs.getStringList('chef_assigned_category_ids');
        if (cached != null && cached.isNotEmpty) {
          _assignedChefCategoryIds.addAll(cached);
        }
      }

      if (_assignedChefCategoryIds.isEmpty) {
        // If no category assigned to chef, don't show any orders/categories
        _categories = [];
        _isLoading = false;
        notifyListeners();
        return;
      }
    }

    String query = "where[isStock][equals]=true";

    if (_userRole != "superadmin") {
      if (_companyId != null) {
        query += "&where[company][equals]=$_companyId";
      } else if (_userRole == "waiter" ||
          _userRole == "kitchen" ||
          _userRole == "chef" ||
          _userRole == "manager" ||
          _userRole == "cashier") {
        final ip = await _deviceIp();
        final matches = await _matchingCompanies(token, ip);

        if (matches.isNotEmpty) {
          query += "&where[company][in]=${matches.join(",")}";
        }
      }
    }

    final res = await http.get(
      Uri.parse("${ApiConfig.baseUrl}/categories?$query&limit=100&depth=1"),
      headers: ApiConfig.getHeaders(token),
    );

    if (res.statusCode == 401) {
      await AuthSessionManager.instance.handleUnauthorized();
      return;
    }

    if (res.statusCode == 200) {
      final allDocs = jsonDecode(res.body)["docs"] ?? [];
      if (isChefUser) {
        _categories = (allDocs as List).where((cat) {
          final cId = (cat is Map ? (cat['id'] ?? cat['_id'] ?? cat[r'$oid']) : cat)
                  ?.toString()
                  .trim() ??
              '';
          return cId.isNotEmpty && _assignedChefCategoryIds.contains(cId);
        }).toList();
      } else {
        _categories = allDocs;
      }
    }

    _isLoading = false;
    notifyListeners();
  }

  // ========== LOAD PRODUCTS ==========
  Future<void> loadProducts() async {
    if (_selectedCategoryId == null) return;

    _isLoading = true;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString("token");

    if (token == null) return;

    final url =
        "${ApiConfig.baseUrl}/products?where[category][equals]=$_selectedCategoryId&limit=200&depth=1";

    final res = await http.get(
      Uri.parse(url),
      headers: ApiConfig.getHeaders(token),
    );

    if (res.statusCode == 401) {
      await AuthSessionManager.instance.handleUnauthorized();
      return;
    }

    if (res.statusCode == 200) {
      final docs = jsonDecode(res.body)["docs"] ?? [];

      _products = docs;
      _filteredProducts = docs;

      for (var p in docs) {
        final id = p["id"];

        // APPLY BRANCH OVERRIDES
        dynamic priceDetails = p['defaultPriceDetails'];
        final currentBranch = _overrideBranchId ?? _branchId;

        if (currentBranch != null && p['branchOverrides'] != null) {
          for (var override in p['branchOverrides']) {
            var b = override['branch'];
            String bId = b is Map ? b['id'] ?? b['_id'] : b;
            if (bId == currentBranch) {
              priceDetails = override;
              break;
            }
          }
        }

        _productNames[id] = p["name"] ?? "Unknown";
        _prices[id] = (priceDetails['price'] as num?)?.toDouble() ?? 0.0;
        _units[id] =
            "${priceDetails['quantity'] ?? ''}${priceDetails['unit'] ?? ''}";
        _baseQuantities[id] =
            (priceDetails['quantity'] as num?)?.toDouble() ?? 1.0;
        if (_baseQuantities[id] == 0) _baseQuantities[id] = 1.0;

        _requiredQty.putIfAbsent(id, () => null);
        _inStock.putIfAbsent(id, () => null);
        _selected.putIfAbsent(id, () => false);

        _requiredCtrl.putIfAbsent(id, () => TextEditingController());
        _stockCtrl.putIfAbsent(id, () => TextEditingController());
      }
    }

    _isLoading = false;
    notifyListeners();
  }

  // ========== FILTER PRODUCTS ==========
  void _filterProducts() {
    final q = _searchCtrl.text.toLowerCase();
    _filteredProducts = _products
        .where((p) => p["name"].toString().toLowerCase().contains(q))
        .toList();

    notifyListeners();
  }

  // ========== HELPER METHODS FOR UI ==========
  void toggleSelection(String productId, bool value) {
    _selected[productId] = value;
    notifyListeners();
  }

  void updateQuantity(String productId, double quantity) {
    _requiredQty[productId] = quantity;
    _selected[productId] = quantity > 0;
    notifyListeners();
  }

  void updateInStock(String productId, double stock) {
    _inStock[productId] = stock;
    final req = _requiredQty[productId] ?? 0;
    _selected[productId] = req > 0;
    notifyListeners();
  }

  void registerProduct(dynamic p) {
    if (p == null) return;
    final id = p["id"] ?? p["_id"];
    if (id == null) return;
    final String sId = id.toString();

    dynamic priceDetails = p['defaultPriceDetails'] ?? {};
    final currentBranch = _overrideBranchId ?? _branchId;

    if (currentBranch != null && p['branchOverrides'] != null) {
      for (var override in p['branchOverrides']) {
        var b = override['branch'];
        String bId = b is Map ? b['id'] ?? b['_id'] : b?.toString() ?? '';
        if (bId == currentBranch) {
          priceDetails = override;
          break;
        }
      }
    }

    _productNames[sId] = p["name"] ?? "Unknown";
    _prices[sId] = (priceDetails['price'] as num?)?.toDouble() ?? 0.0;
    _units[sId] =
        "${priceDetails['quantity'] ?? ''}${priceDetails['unit'] ?? ''}";
    _baseQuantities[sId] =
        (priceDetails['quantity'] as num?)?.toDouble() ?? 1.0;
    if (_baseQuantities[sId] == 0) _baseQuantities[sId] = 1.0;

    _requiredQty.putIfAbsent(sId, () => null);
    _inStock.putIfAbsent(sId, () => null);
    _selected.putIfAbsent(sId, () => false);

    _requiredCtrl.putIfAbsent(sId, () => TextEditingController());
    _stockCtrl.putIfAbsent(sId, () => TextEditingController());

    notifyListeners();
  }

  // ========== SUBMIT STOCK ORDER ==========
  Future<Map<String, dynamic>?> submitStockOrder(BuildContext context) async {
    if (_isSubmitting) return null;
    _isSubmitting = true;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString("token");

      if (token == null) return null;

      final DateTime now = DateTime.now();

      if (_isSameDay) {
        final selectedTime = _deliveryDate ?? now;
        _deliveryDate = DateTime(
          now.year,
          now.month,
          now.day,
          selectedTime.hour,
          selectedTime.minute,
        );
      }

      if (_deliveryDate == null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Please select delivery date & time")),
          );
        }
        return null;
      }

      // Prevent past date/time (allow 1 min buffer)
      if (_deliveryDate!.isBefore(now.subtract(const Duration(minutes: 1)))) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Cannot place order for a past date or time"),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
        return null;
      }

      List<Map<String, dynamic>> items = [];
      Map<String, String> tempNames = {};
      Map<String, double> tempPrices = {};

      for (var entry in _selected.entries) {
        if (entry.value) {
          final pid = entry.key;
          final name = _productNames[pid] ?? "Item";
          items.add({
            "product": pid,
            "name": name,
            "inStock": _inStock[pid] ?? 0.0,
            "requiredQty": _requiredQty[pid] ?? 0.0,
          });
          tempNames[pid] = name;
          tempPrices[pid] = _prices[pid] ?? 0.0;
        }
      }

      if (items.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text("No items selected")));
        }
        return null;
      }

      // Accurately capture Waiter / User ID and Name
      final cashierId =
          prefs.getString('user_id') ??
          prefs.getString('userId') ??
          prefs.getString('employee_id') ??
          '';
      final cashierName =
          (prefs.getString('employee_name')?.trim().isNotEmpty == true)
              ? prefs.getString('employee_name')!.trim()
              : ((prefs.getString('user_name')?.trim().isNotEmpty == true)
                  ? prefs.getString('user_name')!.trim()
                  : ((prefs.getString('userName')?.trim().isNotEmpty == true)
                      ? prefs.getString('userName')!.trim()
                      : ((prefs.getString('username')?.trim().isNotEmpty == true)
                          ? prefs.getString('username')!.trim()
                          : 'Waiter')));

      // Resolve branch: prioritize active attendance/login branch (like billing)
      final localBranchId =
          prefs.getString('branchId') ?? prefs.getString('branch') ?? prefs.getString('userBranchId');
      String? targetBranchId = _overrideBranchId ?? localBranchId ?? _branchId;

      if (targetBranchId == null || targetBranchId.isEmpty) {
        try {
          final userRes = await http.get(
            Uri.parse("${ApiConfig.baseUrl}/users/me?depth=1"),
            headers: ApiConfig.getHeaders(token),
          );
          if (userRes.statusCode == 200) {
            final userData = jsonDecode(userRes.body);
            final u = userData["user"] ?? userData;
            final userBranch = u["lastLoginBranch"] ?? u["branch"];
            if (userBranch != null) {
              targetBranchId = userBranch is Map
                  ? (userBranch["id"] ?? userBranch["_id"])?.toString()
                  : userBranch.toString();
            }
          }
        } catch (_) {}
      }

      if (targetBranchId == null || targetBranchId.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Branch not found. Please log in again to sync your branch."),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
        return null;
      }

      final body = jsonEncode({
        "branch": targetBranchId,
        if (_companyId != null && _companyId!.isNotEmpty) "company": _companyId,
        "cashierId": cashierId,
        "cashierName": cashierName,
        "deliveryDate": _deliveryDate!.toUtc().toIso8601String(),
        "items": items,
      });

      final res = await http.post(
        Uri.parse("${ApiConfig.baseUrl}/stock-orders"),
        headers: ApiConfig.getHeaders(token),
        body: body,
      );

      if (res.statusCode == 401) {
        await AuthSessionManager.instance.handleUnauthorized();
        return null;
      }

      if (res.statusCode == 200 || res.statusCode == 201) {
        final jsonResponse = jsonDecode(res.body);
        Map<String, dynamic> orderDoc = jsonResponse['doc'] != null
            ? Map<String, dynamic>.from(jsonResponse['doc'])
            : Map<String, dynamic>.from(jsonResponse);

        // Inject names and prices into response doc for printing
        if (orderDoc['items'] != null && orderDoc['items'] is List) {
          List<dynamic> respItems = orderDoc['items'];
          for (var i = 0; i < respItems.length; i++) {
            var item = respItems[i];
            String? pid;
            if (item['product'] is Map) {
              pid = item['product']['id'];
            } else {
              pid = item['product'];
            }

            if (pid != null) {
              Map<String, dynamic> newItem = Map<String, dynamic>.from(item);
              if (tempNames.containsKey(pid)) newItem['name'] = tempNames[pid];
              if (tempPrices.containsKey(pid)) {
                newItem['price'] = tempPrices[pid];
              }
              newItem['baseQuantity'] = _baseQuantities[pid] ?? 1.0;
              respItems[i] = newItem;
            }
          }
          orderDoc['items'] = respItems;
        }

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Stock Order Submitted Successfully!")),
          );
        }

        // RESET
        _requiredQty.clear();
        _inStock.clear();
        _selected.clear();
        _productNames.clear();
        _prices.clear();

        _requiredCtrl.forEach((_, c) => c.dispose());
        _requiredCtrl.clear();
        _stockCtrl.forEach((_, c) => c.dispose());
        _stockCtrl.clear();

        _isSameDay = false;
        final nowReset = DateTime.now();
        _deliveryDate = DateTime(
          nowReset.year,
          nowReset.month,
          nowReset.day,
        ).add(const Duration(days: 1, hours: 10));

        _step = "categories";
        _selectedCategoryId = null;
        _selectedCategoryName = null;

        _products = [];
        _filteredProducts = [];
        _overrideBranchId = null;

        await _loadStockCategories();
        notifyListeners();

        return orderDoc;
      }

      if (context.mounted) {
        String errMsg = "Failed: ${res.statusCode}";
        try {
          final errBody = jsonDecode(res.body);
          if (errBody is Map) {
            if (errBody['errors'] is List && (errBody['errors'] as List).isNotEmpty) {
              final first = (errBody['errors'] as List)[0];
              if (first is Map && first['message'] != null) {
                errMsg = first['message'].toString();
              }
            } else if (errBody['message'] != null) {
              errMsg = errBody['message'].toString();
            }
          }
        } catch (_) {}
        if (res.statusCode == 403) {
          try {
            final meRes = await http.get(
              Uri.parse("${ApiConfig.baseUrl}/users/me?depth=0"),
              headers: {
                ...ApiConfig.getHeaders(token),
                http.skipUnauthorizedLogoutHeaderName: 'true',
              },
            );
            final meData = jsonDecode(meRes.body);
            final serverUser = meData is Map ? meData['user'] : null;
            debugPrint(
              "Stock order 403 /users/me check (${meRes.statusCode}): user=${serverUser is Map ? {'id': serverUser['id'], 'role': serverUser['role'], 'additionalRoles': serverUser['additionalRoles']} : serverUser}",
            );
            if (serverUser == null) {
              await AuthSessionManager.instance.handleUnauthorized();
              return null;
            }
          } catch (e) {
            debugPrint("Stock order 403 /users/me check failed: $e");
          }
        }
        debugPrint(
          "Stock order submission error ${res.statusCode} (role=${prefs.getString('role')}, additionalRoles=${prefs.getStringList('additionalRoles')}): ${res.body}",
        );
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(errMsg), backgroundColor: Colors.redAccent));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Error: $e")));
      }
    } finally {
      _isSubmitting = false;
      notifyListeners();
    }

    return null;
  }

  // ========== CLEAR CART ==========
  void clearCart() {
    _requiredQty.clear();
    _inStock.clear();
    _selected.clear();
    _requiredCtrl.forEach((_, c) => c.dispose());
    _requiredCtrl.clear();
    _stockCtrl.forEach((_, c) => c.dispose());
    _stockCtrl.clear();
    notifyListeners();
  }

  // ========== SELECT CATEGORY ==========
  Future<void> selectCategory(dynamic category) async {
    _selectedCategoryId = category["id"];
    _selectedCategoryName = category["name"];

    _step = "products";
    notifyListeners();

    await loadProducts();
  }

  // ========== GO BACK ==========
  void goBackToCategories() {
    _step = "categories";
    _selectedCategoryId = null;
    _selectedCategoryName = null;

    _products = [];
    _filteredProducts = [];

    _searchCtrl.clear();

    notifyListeners();
  }

  // ========== REPORT LOGIC ==========
  Future<void> fetchStockReports({DateTime? date}) async {
    _isLoading = true;
    _reportError = null;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString("token");
      if (token == null || token.isEmpty) {
        _reportError = 'No token found. Please login again.';
        _stockReports = [];
        _isLoading = false;
        notifyListeners();
        return;
      }

      if (_userRole == null) await _loadUserData(token);

      final now = date ?? DateTime.now();
      final startOfDay = DateTime(
        now.year,
        now.month,
        now.day,
      ).toIso8601String();
      final endOfDay = DateTime(
        now.year,
        now.month,
        now.day,
        23,
        59,
        59,
      ).toIso8601String();

      String query =
          "where[deliveryDate][greater_than_equal]=$startOfDay&where[deliveryDate][less_than_equal]=$endOfDay";

      if (_branchId != null) {
        query += "&where[branch][equals]=$_branchId";
      }

      final res = await http.get(
        Uri.parse("${ApiConfig.baseUrl}/stock-orders?$query&limit=100&depth=2"),
        headers: {
          ...ApiConfig.getHeaders(token),
          http.skipUnauthorizedLogoutHeaderName: 'true',
        },
      );

      if (res.statusCode == 200) {
        _stockReports = jsonDecode(res.body)["docs"] ?? [];
      } else {
        _reportError = 'Failed to load stock orders (${res.statusCode})';
      }
    } catch (e) {
      _reportError = 'Unable to load stock orders. Please try again.';
    }

    _isLoading = false;
    notifyListeners();
  }

  Future<bool> updateStockOrderReceipt(
    String orderId,
    List<Map<String, dynamic>> items,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString("token");
      if (token == null || token.isEmpty) return false;

      final res = await http.patch(
        Uri.parse("${ApiConfig.baseUrl}/stock-orders/$orderId"),
        headers: {
          ...ApiConfig.getHeaders(token),
          http.skipUnauthorizedLogoutHeaderName: 'true',
        },
        body: jsonEncode({"items": items}),
      );

      if (res.statusCode == 200 || res.statusCode == 202) {
        return true;
      }
    } catch (e) {
      debugPrint("Error updating receipt: $e");
    }
    return false;
  }

  void updateOrderLocally(String orderId, List<dynamic> updatedItems) {
    final index = _stockReports.indexWhere(
      (o) => (o["id"] ?? o["_id"])?.toString() == orderId,
    );
    if (index != -1) {
      final newOrder = Map<String, dynamic>.from(_stockReports[index]);
      newOrder["items"] = updatedItems;
      _stockReports[index] = newOrder;
      notifyListeners();
    }
  }
}
