import 'package:blackforest_app/api_config.dart';
import 'package:blackforest_app/app_grid_settings.dart';
import 'package:blackforest_app/common_scaffold.dart';
import 'package:blackforest_app/stock_provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

class StockReceivePage extends StatefulWidget {
  const StockReceivePage({super.key});

  @override
  State<StockReceivePage> createState() => _StockReceivePageState();
}

class _StockReceivePageState extends State<StockReceivePage> {
  DateTime _selectedDate = DateTime.now();
  String _statusFilter = 'ALL'; // ALL, PENDING, RECEIVED
  String? _selectedOrderId;
  String _selectedCategory = 'ALL';
  bool _isReportView = false;

  final TextEditingController _searchCtrl = TextEditingController();
  final Map<String, TextEditingController> _qtyControllers = {};
  final Map<String, double> _localEditedQty = {};
  final Set<String> _typingKeys = {};
  final Set<String> _updatingKeys = {};

  @override
  void initState() {
    super.initState();
    AppGridSettings.init();
    _searchCtrl.addListener(() {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fetchData();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    for (final c in _qtyControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _fetchData() async {
    await Provider.of<StockProvider>(
      context,
      listen: false,
    ).fetchStockReports(date: _selectedDate);
    if (!mounted) return;
    _localEditedQty.clear();
    _typingKeys.clear();
    setState(() {});
  }

  Future<void> _selectDate(BuildContext context) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024),
      lastDate: DateTime.now().add(const Duration(days: 7)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: Color(0xFF0F766E),
              onPrimary: Colors.white,
              onSurface: Colors.black,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && picked != _selectedDate) {
      setState(() {
        _selectedDate = picked;
        _selectedOrderId = null;
      });
      await _fetchData();
    }
  }

  void _shiftDate(int days) {
    setState(() {
      _selectedDate = _selectedDate.add(Duration(days: days));
      _selectedOrderId = null;
    });
    _fetchData();
  }

  String _formatQty(dynamic val) {
    if (val == null) return '0';
    final d = (val is num)
        ? val.toDouble()
        : (double.tryParse(val.toString()) ?? 0.0);
    if (d == d.floorToDouble()) return d.toInt().toString();
    return d.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  String _getProductId(Map<String, dynamic> item) {
    final p = item['product'];
    if (p is Map) {
      return (p['id'] ?? p['_id'] ?? '').toString();
    }
    return p?.toString() ?? '';
  }

  String _getProductName(Map<String, dynamic> item) {
    final p = item['product'];
    if (p is Map) {
      return (p['name'] ?? 'Unknown').toString();
    }
    return (item['name'] ?? 'Unknown').toString();
  }

  String _getCategoryName(Map<String, dynamic> item) {
    final p = item['product'];
    if (p is Map && p['category'] is Map) {
      return (p['category']['name'] ?? 'Other').toString();
    }
    return 'Other';
  }

  String? _getProductImageUrl(Map<String, dynamic> item) {
    final p = item['product'];
    if (p is Map &&
        p['images'] is List &&
        (p['images'] as List).isNotEmpty &&
        p['images'][0] is Map &&
        p['images'][0]['image'] is Map &&
        p['images'][0]['image']['url'] != null) {
      String url = p['images'][0]['image']['url'].toString();
      if (url.startsWith('/')) {
        url = '${ApiConfig.domain}$url';
      }
      return url;
    }
    return null;
  }

  double _getProductPrice(Map<String, dynamic> item) {
    final p = item['product'];
    if (p is Map && p['defaultPriceDetails'] is Map) {
      final price = p['defaultPriceDetails']['price'];
      if (price is num) return price.toDouble();
    }
    if (item['price'] is num) return (item['price'] as num).toDouble();
    return 0.0;
  }

  TextEditingController _controllerFor(String key, double initialVal) {
    return _qtyControllers.putIfAbsent(
      key,
      () => TextEditingController(text: _formatQty(initialVal)),
    );
  }

  double _defaultEditableQty(Map<String, dynamic> item) {
    final isReceived = item['status'] == 'received';
    final rec = ((item['receivedQty'] as num?) ?? 0).toDouble();
    final picked = ((item['pickedQty'] as num?) ?? 0).toDouble();
    final req = ((item['requiredQty'] as num?) ?? 0).toDouble();
    if (isReceived) return rec;
    if (picked > 0) return picked;
    return req;
  }

  Future<void> _confirmReceiveItem({
    required String orderId,
    required List<dynamic> orderItems,
    required Map<String, dynamic> itemToUpdate,
    required StockProvider sp,
    required String itemKey,
  }) async {
    if (itemToUpdate['status'] == 'received') return;
    if (_updatingKeys.contains(itemKey)) return;

    final picked = ((itemToUpdate['pickedQty'] as num?) ?? 0).toDouble();
    if (picked <= 0) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Waiting for driver to pick before receiving.'),
          backgroundColor: Colors.orange,
          duration: Duration(milliseconds: 1400),
        ),
      );
      return;
    }

    final qty = _localEditedQty[itemKey] ??
        double.tryParse(_qtyControllers[itemKey]?.text ?? '') ??
        _defaultEditableQty(itemToUpdate);

    setState(() {
      _updatingKeys.add(itemKey);
      _typingKeys.remove(itemKey);
    });

    final targetPid = _getProductId(itemToUpdate);
    final List<Map<String, dynamic>> apiItems = [];
    final List<Map<String, dynamic>> localItems = [];

    for (final raw in orderItems) {
      final item = Map<String, dynamic>.from(raw as Map);
      final pid = _getProductId(item);
      final localItem = Map<String, dynamic>.from(item);
      final apiItem = Map<String, dynamic>.from(item);

      if (pid == targetPid) {
        localItem['receivedQty'] = qty;
        localItem['status'] = 'received';
        apiItem['receivedQty'] = qty;
        apiItem['status'] = 'received';
      }

      apiItem['product'] = pid;
      localItems.add(localItem);
      apiItems.add(apiItem);
    }

    bool success = false;
    try {
      success = await sp.updateStockOrderReceipt(orderId, apiItems);
    } finally {
      if (mounted) {
        setState(() {
          _updatingKeys.remove(itemKey);
        });
      }
    }

    if (!mounted) return;
    if (success) {
      sp.updateOrderLocally(orderId, localItems);
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${_formatQty(qty)} ${_getProductName(itemToUpdate)} Received'),
          backgroundColor: Colors.green.shade700,
          duration: const Duration(milliseconds: 900),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to update stock receipt'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  List<_ReceiveEntry> _buildEntries(List<dynamic> orders) {
    final List<_ReceiveEntry> entries = [];
    final query = _searchCtrl.text.trim().toLowerCase();

    for (final rawOrder in orders) {
      if (rawOrder is! Map) continue;
      final order = Map<String, dynamic>.from(rawOrder);
      final orderId = (order['id'] ?? order['_id'] ?? '').toString();
      if (_selectedOrderId != null && orderId != _selectedOrderId) continue;

      final invoice = (order['invoiceNumber'] ?? 'Order').toString();
      final items = (order['items'] as List?) ?? [];

      for (final rawItem in items) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        final pid = _getProductId(item);
        final name = _getProductName(item);
        final category = _getCategoryName(item);
        final isReceived = item['status'] == 'received';

        if (_statusFilter == 'PENDING' && isReceived) continue;
        if (_statusFilter == 'RECEIVED' && !isReceived) continue;
        if (_selectedCategory != 'ALL' && category != _selectedCategory) continue;
        if (query.isNotEmpty && !name.toLowerCase().contains(query)) continue;

        entries.add(
          _ReceiveEntry(
            key: '${orderId}_$pid',
            orderId: orderId,
            invoiceNumber: invoice,
            orderItems: items,
            item: item,
            productName: name,
            categoryName: category,
            imageUrl: _getProductImageUrl(item),
            price: _getProductPrice(item),
            requiredQty: ((item['requiredQty'] as num?) ?? 0).toDouble(),
            sendingQty: ((item['sendingQty'] as num?) ?? 0).toDouble(),
            confirmedQty: ((item['confirmedQty'] as num?) ?? 0).toDouble(),
            pickedQty: ((item['pickedQty'] as num?) ?? 0).toDouble(),
            receivedQty: ((item['receivedQty'] as num?) ?? 0).toDouble(),
            isReceived: isReceived,
          ),
        );
      }
    }

    // Pending items first, received items below (matching Tracker sorting)
    entries.sort((a, b) {
      if (a.isReceived != b.isReceived) {
        return a.isReceived ? 1 : -1;
      }
      return a.productName.toLowerCase().compareTo(b.productName.toLowerCase());
    });

    return entries;
  }

  Set<String> _extractCategories(List<dynamic> orders) {
    final cats = <String>{'ALL'};
    for (final rawOrder in orders) {
      if (rawOrder is! Map) continue;
      final items = (rawOrder['items'] as List?) ?? [];
      for (final rawItem in items) {
        if (rawItem is! Map) continue;
        cats.add(_getCategoryName(Map<String, dynamic>.from(rawItem)));
      }
    }
    return cats;
  }

  @override
  Widget build(BuildContext context) {
    return CommonScaffold(
      title: 'Stock Received',
      pageType: PageType.stock,
      body: Consumer<StockProvider>(
        builder: (context, sp, _) {
          final orders = sp.stockReports;
          final categories = _extractCategories(orders);
          if (!categories.contains(_selectedCategory)) {
            _selectedCategory = 'ALL';
          }
          final entries = _buildEntries(orders);

          return Column(
            children: [
              _buildTopHeader(context, sp),
              if (orders.isNotEmpty) _buildOrderSelectorBar(orders),
              _buildFilterAndSearchBar(categories),
              Expanded(
                child: sp.isLoading
                    ? const Center(
                        child: CircularProgressIndicator(
                          color: Color(0xFF0F766E),
                        ),
                      )
                    : sp.reportError != null
                        ? _buildEmptyState(message: sp.reportError!)
                        : orders.isEmpty
                            ? _buildEmptyState()
                        : _isReportView
                            ? _buildReportView(orders, sp)
                            : entries.isEmpty
                                ? _buildEmptyState(
                                    message: 'No matching stock items',
                                  )
                                : _buildTrackerGridView(entries, sp),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTopHeader(BuildContext context, StockProvider sp) {
    final dateStr = DateFormat('EEE, MMM d, yyyy').format(_selectedDate);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => _shiftDate(-1),
            icon: const Icon(Icons.chevron_left_rounded),
            visualDensity: VisualDensity.compact,
            tooltip: 'Previous Day',
          ),
          Expanded(
            child: InkWell(
              onTap: () => _selectDate(context),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F766E).withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: const Color(0xFF0F766E).withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.calendar_today_rounded,
                      size: 15,
                      color: Color(0xFF0F766E),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      dateStr,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: Color(0xFF0F766E),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: () => _shiftDate(1),
            icon: const Icon(Icons.chevron_right_rounded),
            visualDensity: VisualDensity.compact,
            tooltip: 'Next Day',
          ),
          const SizedBox(width: 4),
          IconButton(
            onPressed: () => setState(() => _isReportView = !_isReportView),
            icon: Icon(
              _isReportView
                  ? Icons.grid_view_rounded
                  : Icons.table_chart_rounded,
              color: const Color(0xFF0F766E),
            ),
            tooltip: _isReportView ? 'Grid View' : 'Report Table View',
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            onPressed: _fetchData,
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF0F766E)),
            tooltip: 'Refresh',
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _buildOrderSelectorBar(List<dynamic> orders) {
    return Container(
      height: 44,
      color: Colors.grey.shade50,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6, top: 6, bottom: 6),
            child: ChoiceChip(
              label: Text('All (${orders.length})'),
              selected: _selectedOrderId == null,
              selectedColor: const Color(0xFF0F766E),
              labelStyle: TextStyle(
                color: _selectedOrderId == null ? Colors.white : Colors.black87,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              onSelected: (_) => setState(() => _selectedOrderId = null),
            ),
          ),
          ...orders.map((raw) {
            final order = Map<String, dynamic>.from(raw as Map);
            final id = (order['id'] ?? order['_id'] ?? '').toString();
            final inv = (order['invoiceNumber'] ?? 'Order').toString();
            final shortInv = inv.length > 10 ? inv.substring(inv.length - 8) : inv;
            final items = (order['items'] as List?) ?? [];
            final pendingCount = items
                .where((i) => i is Map && i['status'] != 'received')
                .length;
            final isSelected = _selectedOrderId == id;

            return Padding(
              padding: const EdgeInsets.only(right: 6, top: 6, bottom: 6),
              child: ChoiceChip(
                label: Text('$shortInv ($pendingCount)'),
                selected: isSelected,
                selectedColor: const Color(0xFF0F766E),
                labelStyle: TextStyle(
                  color: isSelected ? Colors.white : Colors.black87,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
                onSelected: (_) => setState(() => _selectedOrderId = id),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildFilterAndSearchBar(Set<String> categories) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Search stock product...',
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade500,
                      ),
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16),
                              onPressed: () => _searchCtrl.clear(),
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(vertical: 0),
                      filled: true,
                      fillColor: Colors.grey.shade100,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _buildStatusPill('ALL', 'All'),
              const SizedBox(width: 4),
              _buildStatusPill('PENDING', 'Pending'),
              const SizedBox(width: 4),
              _buildStatusPill('RECEIVED', 'Rec'),
            ],
          ),
          if (categories.length > 2) ...[
            const SizedBox(height: 6),
            SizedBox(
              height: 30,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: categories.map((cat) {
                  final selected = _selectedCategory == cat;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InkWell(
                      onTap: () => setState(() => _selectedCategory = cat),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? const Color(0xFF0F766E)
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          cat == 'ALL' ? 'All Categories' : cat,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: selected ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusPill(String value, String label) {
    final selected = _statusFilter == value;
    return InkWell(
      onTap: () => setState(() => _statusFilter = value),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF0F766E) : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : Colors.black87,
          ),
        ),
      ),
    );
  }

  Widget _buildTrackerGridView(List<_ReceiveEntry> entries, StockProvider sp) {
    return ValueListenableBuilder<int>(
      valueListenable: AppGridSettings.stockReceivingColumnCount,
      builder: (context, colCount, _) {
        final crossAxisCount = (colCount == 3) ? 3 : 2;
        final aspectRatio = crossAxisCount == 2 ? 0.85 : 0.72;
        final spacing = crossAxisCount == 2 ? 10.0 : 8.0;
        return RefreshIndicator(
          onRefresh: _fetchData,
          color: const Color(0xFF0F766E),
          child: GridView.builder(
            padding: const EdgeInsets.all(10),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: spacing,
              mainAxisSpacing: spacing,
              childAspectRatio: aspectRatio,
            ),
            itemCount: entries.length,
            itemBuilder: (_, index) {
              return _buildTrackerGridCard(entries[index], sp);
            },
          ),
        );
      },
    );
  }

  Widget _buildTrackerGridCard(_ReceiveEntry entry, StockProvider sp) {
    final isLocked = entry.isReceived || _updatingKeys.contains(entry.key);
    final canReceive = entry.pickedQty > 0;
    final defaultQty = _defaultEditableQty(entry.item);
    final displayQtyVal = _localEditedQty[entry.key] ?? defaultQty;
    final displayQty = _formatQty(displayQtyVal);
    final ctrl = _controllerFor(entry.key, displayQtyVal);

    if (!_typingKeys.contains(entry.key) && ctrl.text != displayQty) {
      ctrl.text = displayQty;
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            spreadRadius: 1,
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Background Product Image (Tracker style)
          Positioned.fill(
            child: GestureDetector(
              onDoubleTap: isLocked
                  ? null
                  : () => _confirmReceiveItem(
                        orderId: entry.orderId,
                        orderItems: entry.orderItems,
                        itemToUpdate: entry.item,
                        sp: sp,
                        itemKey: entry.key,
                      ),
              child: entry.imageUrl != null && entry.imageUrl!.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: entry.imageUrl!,
                      fit: BoxFit.cover,
                      placeholder: (_, __) => _buildFallbackImage(),
                      errorWidget: (_, __, ___) => _buildFallbackImage(),
                    )
                  : _buildFallbackImage(),
            ),
          ),

          // Top Left: Ordered & Picked Qty
          Positioned(
            top: 4,
            left: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                entry.pickedQty > 0
                    ? 'PIC: ${_formatQty(entry.pickedQty)}'
                    : 'ORD: ${_formatQty(entry.requiredQty)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 10,
                ),
              ),
            ),
          ),

          // Top Right Corner: Received Count (Tracker style)
          Positioned(
            top: 4,
            right: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: entry.isReceived
                    ? Colors.green.shade700.withValues(alpha: 0.90)
                    : Colors.black.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                'REC: ${_formatQty(entry.receivedQty)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 10,
                ),
              ),
            ),
          ),

          // Middle: Editable Quantity Box (Tracker style)
          Positioned.fill(
            child: Align(
              alignment: const Alignment(0, -0.25),
              child: GestureDetector(
                onTap: (isLocked || !canReceive)
                    ? null
                    : () {
                        setState(() {
                          _typingKeys.add(entry.key);
                          ctrl.selection = TextSelection(
                            baseOffset: 0,
                            extentOffset: ctrl.text.length,
                          );
                        });
                      },
                child: Container(
                  constraints: const BoxConstraints(minWidth: 46, minHeight: 40),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.40),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.50),
                      width: 1,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: _typingKeys.contains(entry.key)
                      ? SizedBox(
                          width: 52,
                          height: 24,
                          child: TextField(
                            controller: ctrl,
                            autofocus: true,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            textAlign: TextAlign.center,
                            textAlignVertical: TextAlignVertical.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              height: 1.0,
                            ),
                            cursorColor: Colors.white,
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                              isCollapsed: true,
                            ),
                            textInputAction: TextInputAction.done,
                            onTapOutside: (_) {
                              final parsed = double.tryParse(ctrl.text) ?? 0;
                              setState(() {
                                _localEditedQty[entry.key] = parsed;
                                _typingKeys.remove(entry.key);
                              });
                              FocusManager.instance.primaryFocus?.unfocus();
                            },
                            onSubmitted: (val) {
                              final parsed = double.tryParse(val) ?? 0;
                              setState(() {
                                _localEditedQty[entry.key] = parsed;
                                _typingKeys.remove(entry.key);
                              });
                              FocusManager.instance.primaryFocus?.unfocus();
                            },
                          ),
                        )
                      : Text(
                          displayQty,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 20,
                            height: 1,
                          ),
                        ),
                ),
              ),
            ),
          ),

          // Bottom Section: Product Name + RECEIVE / RECEIVED Button
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  color: Colors.black.withValues(alpha: 0.45),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            entry.productName,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 12,
                              height: 1.1,
                            ),
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                      Text(
                        'Ord ${_formatQty(entry.requiredQty)} • Snt ${_formatQty(entry.sendingQty)} • Con ${_formatQty(entry.confirmedQty)}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: isLocked
                      ? null
                      : () => _confirmReceiveItem(
                            orderId: entry.orderId,
                            orderItems: entry.orderItems,
                            itemToUpdate: entry.item,
                            sp: sp,
                            itemKey: entry.key,
                          ),
                  child: Container(
                    width: double.infinity,
                    color: entry.isReceived
                        ? Colors.green.shade700
                        : (!canReceive
                            ? Colors.grey.shade700
                            : const Color(0xFFC62828)),
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    alignment: Alignment.center,
                    child: _updatingKeys.contains(entry.key)
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            entry.isReceived
                                ? 'RECEIVED'
                                : (!canReceive ? 'WAITING' : 'RECEIVE'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 12,
                              letterSpacing: 0.8,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFallbackImage() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFE8E1D6), Color(0xFFB39A7D)],
        ),
      ),
      child: Icon(
        Icons.fastfood_rounded,
        color: Colors.white.withValues(alpha: 0.75),
        size: 40,
      ),
    );
  }

  Widget _buildReportView(List<dynamic> orders, StockProvider sp) {
    final visibleOrders = _selectedOrderId == null
        ? orders
        : orders
            .where(
              (o) =>
                  o is Map &&
                  (o['id'] ?? o['_id'])?.toString() == _selectedOrderId,
            )
            .toList();

    return RefreshIndicator(
      onRefresh: _fetchData,
      color: const Color(0xFF0F766E),
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: visibleOrders.length,
        itemBuilder: (_, index) {
          final order = Map<String, dynamic>.from(visibleOrders[index] as Map);
          final orderId = (order['id'] ?? order['_id'] ?? '').toString();
          final invoice = (order['invoiceNumber'] ?? 'Stock Order').toString();
          final items = (order['items'] as List?) ?? [];

          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        invoice,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        '${items.where((i) => i is Map && i['status'] == 'received').length}/${items.length} Rec',
                        style: const TextStyle(
                          color: Color(0xFF0F766E),
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  color: const Color(0xFFEFEBE9),
                  child: const Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text(
                          'Product',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 1,
                        child: Center(
                          child: Text(
                            'Ord',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 1,
                        child: Center(
                          child: Text(
                            'Snt',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 1,
                        child: Center(
                          child: Text(
                            'Con',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 1,
                        child: Center(
                          child: Text(
                            'Pic',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 1,
                        child: Center(
                          child: Text(
                            'Rec',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                ...items.map((raw) {
                  if (raw is! Map) return const SizedBox.shrink();
                  final item = Map<String, dynamic>.from(raw);
                  final pid = _getProductId(item);
                  final key = '${orderId}_$pid';
                  final isReceived = item['status'] == 'received';
                  final req = ((item['requiredQty'] as num?) ?? 0).toDouble();
                  final snt = ((item['sendingQty'] as num?) ?? 0).toDouble();
                  final con = ((item['confirmedQty'] as num?) ?? 0).toDouble();
                  final pic = ((item['pickedQty'] as num?) ?? 0).toDouble();
                  final rec = ((item['receivedQty'] as num?) ?? 0).toDouble();

                  return InkWell(
                    onDoubleTap: isReceived
                        ? null
                        : () => _confirmReceiveItem(
                              orderId: orderId,
                              orderItems: items,
                              itemToUpdate: item,
                              sp: sp,
                              itemKey: key,
                            ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: isReceived
                            ? Colors.green.withValues(alpha: 0.08)
                            : Colors.white,
                        border: Border(
                          bottom: BorderSide(color: Colors.grey.shade100),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Text(
                              _getProductName(item),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 1,
                            child: Center(
                              child: Text(
                                _formatQty(req),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 1,
                            child: Center(
                              child: Text(
                                _formatQty(snt),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 1,
                            child: Center(
                              child: Text(
                                _formatQty(con),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 1,
                            child: Center(
                              child: Text(
                                _formatQty(pic),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 1,
                            child: Center(
                              child: Text(
                                _formatQty(rec),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: isReceived
                                      ? Colors.green.shade700
                                      : Colors.red.shade700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState({String message = 'No stock orders found for this date'}) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.inventory_2_outlined,
            size: 56,
            color: Colors.grey.shade400,
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: Colors.grey.shade600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReceiveEntry {
  final String key;
  final String orderId;
  final String invoiceNumber;
  final List<dynamic> orderItems;
  final Map<String, dynamic> item;
  final String productName;
  final String categoryName;
  final String? imageUrl;
  final double price;
  final double requiredQty;
  final double sendingQty;
  final double confirmedQty;
  final double pickedQty;
  final double receivedQty;
  final bool isReceived;

  const _ReceiveEntry({
    required this.key,
    required this.orderId,
    required this.invoiceNumber,
    required this.orderItems,
    required this.item,
    required this.productName,
    required this.categoryName,
    required this.imageUrl,
    required this.price,
    required this.requiredQty,
    required this.sendingQty,
    required this.confirmedQty,
    required this.pickedQty,
    required this.receivedQty,
    required this.isReceived,
  });
}
