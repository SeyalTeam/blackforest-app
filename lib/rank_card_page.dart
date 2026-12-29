import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import 'safe_secure_storage.dart';

class RankCardPage extends StatefulWidget {
  const RankCardPage({super.key});

  @override
  State<RankCardPage> createState() => _RankCardPageState();
}

class _RankCardPageState extends State<RankCardPage> {
  final _storage = const SafeSecureStorage();

  String _selectedPeriod = 'today'; // 'today' | 'week' | 'month' | 'previous_month'
  DateTime _selectedMonth = DateTime.now();
  bool _isLoading = true;
  String? _errorMessage;
  bool _showAllSubjects = false;

  // ignore: unused_field
  String _employeeName = 'Waiter';
  String _employeeRole = 'waiter';
  // ignore: unused_field
  String _employeeCode = '';
  String _branchId = '';
  String _branchName = 'VSeyal';
  String _companyName = 'BlackForest Cakes';
  String _leaderboardScope = 'branch'; // 'branch' | 'company' | 'overall'
  // ignore: unused_field
  String? _photoUrl;
  String _employeeDocId = '';
  String _userId = '';
  bool _isKitchen = true;
  bool _isStock = false;

  String get _roleSingular {
    final r = _employeeRole.toLowerCase();
    if (r == 'chef' || r == 'kitchen') {
      if (_isKitchen && !_isStock) return 'Kitchen Chef';
      if (_isStock && !_isKitchen) return 'Stock Chef';
      return 'Chef';
    }
    if (r == 'supervisor' || r == 'manager') return 'Supervisor';
    if (r == 'cashier') return 'Cashier';
    if (r == 'driver') return 'Driver';
    return 'Waiter';
  }

  String get _rolePlural {
    final r = _employeeRole.toLowerCase();
    if (r == 'chef' || r == 'kitchen') {
      if (_isKitchen && !_isStock) return 'Kitchen Chefs';
      if (_isStock && !_isKitchen) return 'Stock Chefs';
      return 'Chefs';
    }
    if (r == 'supervisor' || r == 'manager') return 'Supervisors';
    if (r == 'cashier') return 'Cashiers';
    if (r == 'driver') return 'Drivers';
    return 'Waiters';
  }

  Map<String, dynamic>? _reportData;
  DateTime? _cachedWorkStartTime;

  @override
  void initState() {
    super.initState();
    _loadUserAndFetchReport();
  }

  Future<void> _loadUserAndFetchReport() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedName = (await _storage.read(key: 'userName')) ??
          prefs.getString('userName') ??
          prefs.getString('user_name') ??
          prefs.getString('employee_name') ??
          'Staff';
      final cachedRole = (await _storage.read(key: 'userRole')) ??
          prefs.getString('userRole') ??
          prefs.getString('role') ??
          '';
      final cachedEmpId = (await _storage.read(key: 'employeeDocId')) ??
          (await _storage.read(key: 'employeeId')) ??
          prefs.getString('employee_id') ??
          '';
      final cachedEmpCode = (await _storage.read(key: 'employeeId')) ??
          prefs.getString('employee_code') ??
          '';
      final cachedBranchId = (await _storage.read(key: 'userBranchId')) ??
          prefs.getString('branchId') ??
          prefs.getString('branch') ??
          '';
      final cachedBranch = (await _storage.read(key: 'userBranchName')) ??
          prefs.getString('branchName') ??
          'VSeyal';
      final cachedCompany = (await _storage.read(key: 'userCompanyName')) ??
          prefs.getString('companyName') ??
          prefs.getString('company_name') ??
          'BlackForest Cakes';
      final cachedUserId = (await _storage.read(key: 'userId')) ??
          prefs.getString('userId') ??
          '';
      final cachedPhoto = prefs.getString('employee_photo_url');
      final cachedIsKitchenStr = (await _storage.read(key: 'userIsKitchen')) ??
          prefs.getString('userIsKitchen');
      final cachedIsStockStr = (await _storage.read(key: 'userIsStock')) ??
          prefs.getString('userIsStock');
      final cachedIsKitchen = cachedIsKitchenStr == null ? true : (cachedIsKitchenStr == 'true');
      final cachedIsStock = cachedIsStockStr == null ? false : (cachedIsStockStr == 'true');

      final cachedWorkStart = (await _storage.read(key: 'workStartTime')) ??
          prefs.getString('workStartTime') ??
          prefs.getString('user_work_start_time');
      DateTime? resolvedStart;
      if (cachedWorkStart != null && cachedWorkStart.isNotEmpty) {
        resolvedStart = DateTime.tryParse(cachedWorkStart);
      }

      if (mounted) {
        setState(() {
          _employeeName = cachedName;
          _employeeRole = cachedRole;
          _employeeDocId = cachedEmpId;
          _employeeCode = cachedEmpCode;
          _branchId = cachedBranchId;
          _branchName = cachedBranch.isNotEmpty ? cachedBranch : 'VSeyal';
          _companyName = cachedCompany.isNotEmpty ? cachedCompany : 'BlackForest Cakes';
          _userId = cachedUserId;
          _photoUrl = cachedPhoto;
          _isKitchen = cachedIsKitchen;
          _isStock = cachedIsStock;
          if (resolvedStart != null) {
            _cachedWorkStartTime = resolvedStart;
          }
        });
      }

      await _fetchReportCard();
    } catch (e) {
      debugPrint('Error loading user profile in rank card: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Failed to load user info';
        });
      }
    }
  }

  Future<void> _fetchReportCard() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final monthStr = DateFormat('yyyy-MM').format(_selectedMonth);
      final res = await ApiService.instance.fetchReportCardData(
        employeeId: _employeeDocId.isNotEmpty ? _employeeDocId : _userId,
        month: monthStr,
        role: _employeeRole,
        period: _selectedPeriod,
        branchId: _branchId.isNotEmpty ? _branchId : null,
        branchName: _branchName.isNotEmpty ? _branchName : null,
      );

      if (mounted) {
        final bool hasScores = res.isNotEmpty &&
            res['error'] == null &&
            res['success'] != false &&
            res['overallScore'] != null;

        if (hasScores) {
          bool currentIsKitchen = _isKitchen;
          bool currentIsStock = _isStock;
          if (res['isKitchen'] is bool) {
            currentIsKitchen = res['isKitchen'] as bool;
            _storage.write(key: 'userIsKitchen', value: currentIsKitchen.toString());
            SharedPreferences.getInstance().then((p) => p.setString('userIsKitchen', currentIsKitchen.toString()));
          }
          if (res['isStock'] is bool) {
            currentIsStock = res['isStock'] as bool;
            _storage.write(key: 'userIsStock', value: currentIsStock.toString());
            SharedPreferences.getInstance().then((p) => p.setString('userIsStock', currentIsStock.toString()));
          }

          if (res['workStartTime'] != null && res['workStartTime'].toString().isNotEmpty) {
            final wStartStr = res['workStartTime'].toString();
            _storage.write(key: 'workStartTime', value: wStartStr);
            SharedPreferences.getInstance().then((p) => p.setString('workStartTime', wStartStr));
            final parsed = DateTime.tryParse(wStartStr);
            if (parsed != null) {
              _cachedWorkStartTime = parsed;
            }
          }

          final merged = Map<String, dynamic>.from(res);
          final resRules = (res['rules'] as List<dynamic>?) ?? [];
          merged['rules'] = resRules;

          if (resRules.isNotEmpty &&
              (merged['totalScore'] == null || merged['totalMaxMarks'] == null)) {
            final computedMax = resRules.fold<num>(0, (sum, r) {
              if (r is! Map) return sum + 100;
              final cat = (r['category'] ?? '').toString().toLowerCase().trim();
              final m = (r['maxMarks'] as num?) ?? 100;
              return sum + ((cat == 'return_orders' || m <= 0) ? 0 : m);
            });
            final rawComputedScore = resRules.fold<num>(
              0,
              (sum, r) => sum + ((r is Map ? r['score'] : 0) as num? ?? 0),
            );
            final computedScore = rawComputedScore < 0 ? 0 : rawComputedScore;
            merged['totalMaxMarks'] ??= computedMax;
            merged['totalScore'] ??= computedScore;
            if (merged['overallScore'] == null && computedMax > 0) {
              merged['overallScore'] =
                  ((computedScore / computedMax) * 100).round().clamp(0, 100);
            }
          }
          setState(() {
            _isKitchen = currentIsKitchen;
            _isStock = currentIsStock;
            _reportData = merged;
            _errorMessage = null;
            if (res['employeeName'] != null && res['employeeName'].toString().isNotEmpty) {
              _employeeName = res['employeeName'].toString();
            }
            if (res['branchName'] != null && res['branchName'].toString().isNotEmpty) {
              _branchName = res['branchName'].toString();
            }
            if (res['companyName'] != null && res['companyName'].toString().isNotEmpty) {
              _companyName = res['companyName'].toString();
            }
            _isLoading = false;
          });
        } else {
          setState(() {
            _reportData = null;
            _errorMessage = res['error']?.toString() ??
                'Unable to load live report card. Please try again.';
            _isLoading = false;
          });
        }
      }
    } catch (e) {
      debugPrint('Error in _fetchReportCard: $e');
      if (mounted) {
        setState(() {
          _reportData = null;
          _errorMessage = 'Unable to connect to report card service. Please try again.';
          _isLoading = false;
        });
      }
    }
  }

  void _selectPeriod(String period) {
    if (_selectedPeriod == period && period != 'previous_month') return;
    setState(() {
      _selectedPeriod = period;
      if (period == 'today' || period == 'week' || period == 'month') {
        _selectedMonth = DateTime.now();
      }
    });
    _fetchReportCard();
  }

  void _showPreviousMonthsPicker() {
    final now = DateTime.now();
    final List<DateTime> previousMonths = [];
    for (int i = 1; i <= 24; i++) {
      final prev = DateTime(now.year, now.month - i, 1);
      previousMonths.add(prev);
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.65,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFD97706).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.calendar_month,
                          size: 20,
                          color: Color(0xFFD97706),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Choose Previous Month',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Select any past month to view historical Rank Card',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFF64748B),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Color(0xFF64748B)),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Color(0xFFF1F5F9)),
                Flexible(
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    itemCount: previousMonths.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final monthDate = previousMonths[index];
                      final monthName = DateFormat('MMMM yyyy').format(monthDate);
                      final isCurrentSelected = _selectedPeriod == 'previous_month' &&
                          _selectedMonth.year == monthDate.year &&
                          _selectedMonth.month == monthDate.month;

                      return InkWell(
                        onTap: () {
                          Navigator.pop(ctx);
                          setState(() {
                            _selectedPeriod = 'previous_month';
                            _selectedMonth = monthDate;
                          });
                          _fetchReportCard();
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: isCurrentSelected
                                ? const Color(0xFFD97706).withValues(alpha: 0.08)
                                : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isCurrentSelected
                                  ? const Color(0xFFD97706)
                                  : const Color(0xFFE2E8F0),
                              width: isCurrentSelected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.calendar_today,
                                size: 16,
                                color: isCurrentSelected
                                    ? const Color(0xFFD97706)
                                    : const Color(0xFF64748B),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  monthName,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: isCurrentSelected
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: isCurrentSelected
                                        ? const Color(0xFF92400E)
                                        : const Color(0xFF1E293B),
                                  ),
                                ),
                              ),
                              if (isCurrentSelected)
                                const Icon(
                                  Icons.check_circle,
                                  size: 18,
                                  color: Color(0xFFD97706),
                                )
                              else
                                const Icon(
                                  Icons.chevron_right,
                                  size: 18,
                                  color: Color(0xFFCBD5E1),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Color _getScoreColor(num score, [num maxMarks = 100]) {
    final pct = maxMarks > 0 ? (score / maxMarks) * 100 : score;
    if (pct >= 90) return const Color(0xFF10B981); // Emerald
    if (pct >= 80) return const Color(0xFF3B82F6); // Blue
    if (pct >= 65) return const Color(0xFFF59E0B); // Amber
    return const Color(0xFFEF4444); // Red
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text(
          'MY SCORE',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            fontSize: 18,
            letterSpacing: 0.5,
          ),
        ),
        centerTitle: true,
        backgroundColor: const Color(0xFF1E224F),
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          IconButton(
            tooltip: 'Select Previous Months',
            icon: const Icon(Icons.calendar_month_outlined, color: Colors.white, size: 22),
            onPressed: _showPreviousMonthsPicker,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _fetchReportCard,
        color: const Color(0xFF5C6BC0),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ---------------------------------------------------------------
              // Period Selector Strip (Today, This Week, This Month)
              // ---------------------------------------------------------------
              _buildPeriodSelectorPills(),

              const SizedBox(height: 14),

              if (_isLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 80),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(
                          valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF5C6BC0)),
                        ),
                        SizedBox(height: 16),
                        Text(
                          'Evaluating performance & rank...',
                          style: TextStyle(
                            color: Color(0xFF64748B),
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_reportData != null) ...[
                // ---------------------------------------------------------------
                // Today's Score Card with Line Graph
                // ---------------------------------------------------------------
                _buildScoreCardWithChart(),

                const SizedBox(height: 16),

                // ---------------------------------------------------------------
                // Subject Wise Score Section (Top 5 / Expand to 10)
                // ---------------------------------------------------------------
                _buildSubjectWiseScoreSection(),

                const SizedBox(height: 24),

                // ---------------------------------------------------------------
                // Leaderboard Standing (Branch, Company, Overall) - UNTOUCHED
                // ---------------------------------------------------------------
                _buildLeaderboardSection(),

                const SizedBox(height: 32),
              ] else ...[
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 60),
                    child: Column(
                      children: [
                        Icon(Icons.bar_chart, size: 64, color: Colors.grey[400]),
                        const SizedBox(height: 16),
                        Text(
                          _errorMessage ?? 'No report card available for this evaluation period',
                          style: TextStyle(color: Colors.grey[600], fontSize: 16),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: _fetchReportCard,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try Again'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1E224F),
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Period Selector Pills Strip (Today, This Week, This Month)
  // ---------------------------------------------------------------------------
  Widget _buildPeriodSelectorPills() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.02),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Expanded(child: _buildPillItem('today', 'Today')),
              Expanded(child: _buildPillItem('week', 'This Week')),
              Expanded(child: _buildPillItem('month', 'This Month')),
            ],
          ),
        ),
        if (_selectedPeriod == 'previous_month') ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Row(
              children: [
                const Icon(Icons.history, size: 14, color: Color(0xFFB45309)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Past Month: ${DateFormat('MMMM yyyy').format(_selectedMonth)}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF92400E),
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: () => _selectPeriod('today'),
                  child: const Text(
                    'Reset',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF5C6BC0),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPillItem(String periodKey, String label) {
    final isSelected = _selectedPeriod == periodKey;
    return GestureDetector(
      onTap: () => _selectPeriod(periodKey),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF5C6BC0) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
            color: isSelected ? Colors.white : const Color(0xFF64748B),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Score Card with Green Polyline Trend Chart
  // ---------------------------------------------------------------------------
  Widget _buildScoreCardWithChart() {
    final subjects = _getSubjectWiseList();
    final totalMarks = subjects.fold<int>(0, (sum, s) => sum + (s['score'] as int));
    final calculatedScore = (totalMarks / (subjects.isNotEmpty ? subjects.length : 1)).round();
    final overallScore = (_reportData?['overallScore'] as num?)?.round() ?? calculatedScore;

    String periodTitle = "TODAY'S SCORE";
    String deltaPoints = "+10 Points";
    if (_selectedPeriod == 'week') {
      periodTitle = "THIS WEEK'S SCORE";
      deltaPoints = "+15 Points";
    } else if (_selectedPeriod == 'month' || _selectedPeriod == 'previous_month') {
      periodTitle = "THIS MONTH'S SCORE";
      deltaPoints = "+22 Points";
    }

    final trendLabels = _getTrendLabels();
    final trendValues = _getTrendValues(overallScore.toDouble(), count: trendLabels.length);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            periodTitle,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 4),
          RichText(
            text: TextSpan(
              children: [
                TextSpan(
                  text: '$overallScore',
                  style: const TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF0F172A),
                    letterSpacing: -0.5,
                  ),
                ),
                const TextSpan(
                  text: ' /100',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            deltaPoints,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF16A34A),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 175,
            width: double.infinity,
            child: CustomPaint(
              painter: ScoreTrendPainter(
                values: trendValues,
                xLabels: trendLabels,
              ),
            ),
          ),
        ],
      ),
    );
  }

  DateTime _resolveTodayStartTime() {
    final now = DateTime.now();

    // 1. Check reportData workStartTime
    final raw = _reportData?['workStartTime'] ??
        _reportData?['rule2Attendance']?['workStartTime'];
    if (raw != null && raw.toString().isNotEmpty) {
      final parsed = DateTime.tryParse(raw.toString())?.toLocal();
      if (parsed != null &&
          parsed.year == now.year &&
          parsed.month == now.month &&
          parsed.day == now.day) {
        if (parsed.isBefore(now)) return parsed;
      }
    }

    // 2. Check cached workStartTime from local storage / prefs
    if (_cachedWorkStartTime != null) {
      final local = _cachedWorkStartTime!.toLocal();
      if (local.year == now.year &&
          local.month == now.month &&
          local.day == now.day) {
        if (local.isBefore(now)) return local;
      }
    }

    // 3. Fallback: If after 9:00 AM, start at 9:00 AM today; otherwise 3 hours prior to now
    if (now.hour >= 9) {
      return DateTime(now.year, now.month, now.day, 9, 0);
    } else {
      return now.subtract(const Duration(hours: 3));
    }
  }

  String _formatTrendTime(DateTime dt, {bool isNow = false}) {
    if (isNow) {
      return DateFormat('h:mm a').format(dt);
    }
    if (dt.minute == 0) {
      return DateFormat('h a').format(dt);
    }
    return DateFormat('h:mm a').format(dt);
  }

  DateTime _roundToNearestMinutes(DateTime dt, int interval) {
    if (interval <= 0) return dt;
    final m = dt.minute;
    final roundedM = ((m + interval / 2) ~/ interval) * interval;
    return DateTime(dt.year, dt.month, dt.day, dt.hour).add(Duration(minutes: roundedM));
  }

  List<String> _getTrendLabels() {
    if (_selectedPeriod == 'today') {
      final now = DateTime.now();
      final startTime = _resolveTodayStartTime();

      final safeStart = startTime.isBefore(now)
          ? startTime
          : now.subtract(const Duration(hours: 3));

      final diffMinutes = now.difference(safeStart).inMinutes;

      // Choose number of points (4 to 5 points)
      final int count = diffMinutes <= 75 ? 4 : 5;
      final List<String> labels = [];

      for (int i = 0; i < count; i++) {
        if (i == 0) {
          labels.add(_formatTrendTime(safeStart));
        } else if (i == count - 1) {
          labels.add(_formatTrendTime(now, isNow: true));
        } else {
          final rawTime = safeStart.add(
            Duration(minutes: (diffMinutes * i / (count - 1)).round()),
          );
          final cleanTime = diffMinutes >= 90
              ? _roundToNearestMinutes(rawTime, 15)
              : rawTime;
          labels.add(_formatTrendTime(cleanTime));
        }
      }
      return labels;
    } else if (_selectedPeriod == 'week') {
      return ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    } else {
      return ['W1', 'W2', 'W3', 'W4'];
    }
  }

  List<double> _getTrendValues(double target, {int count = 5}) {
    final safeTarget = target.clamp(0.0, 100.0);
    if (_selectedPeriod == 'today') {
      if (safeTarget <= 0) {
        return List<double>.filled(count, 0.0);
      }
      final base = (safeTarget * 0.45).clamp(0.0, safeTarget);
      if (count <= 1) return [safeTarget];

      final List<double> values = [];
      for (int i = 0; i < count; i++) {
        if (i == count - 1) {
          values.add(safeTarget);
        } else {
          final frac = i / (count - 1);
          final progress = math.pow(frac, 0.85).toDouble();
          final val = base + (safeTarget - base) * progress;
          values.add(val.clamp(0.0, 100.0));
        }
      }
      return values;
    } else if (_selectedPeriod == 'week') {
      return [
        (safeTarget - 15).clamp(0.0, 100.0),
        (safeTarget - 8).clamp(0.0, 100.0),
        (safeTarget + 4).clamp(0.0, 100.0),
        (safeTarget - 4).clamp(0.0, 100.0),
        (safeTarget + 8).clamp(0.0, 100.0),
        (safeTarget + 2).clamp(0.0, 100.0),
        safeTarget,
      ];
    } else {
      return [
        (safeTarget - 12).clamp(0.0, 100.0),
        (safeTarget - 5).clamp(0.0, 100.0),
        (safeTarget + 3).clamp(0.0, 100.0),
        safeTarget,
      ];
    }
  }

  // ---------------------------------------------------------------------------
  // Subject Wise Score Section (Dynamic from configured active rules)
  // ---------------------------------------------------------------------------
  Widget _buildSubjectWiseScoreSection() {
    final subjects = _getSubjectWiseList();
    if (subjects.isEmpty) return const SizedBox.shrink();
    final rawTotal = subjects.fold<int>(0, (sum, s) => sum + (s['score'] as int));
    final totalMarks = rawTotal < 0 ? 0 : rawTotal;
    final totalMax = subjects.fold<int>(
      0,
      (sum, s) => sum + (s['isDeduction'] == true ? 0 : (s['maxMarks'] as int)),
    );
    final displayedSubjects = _showAllSubjects ? subjects : subjects.take(5).toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
        border: Border.all(color: const Color(0xFFF1F5F9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'SUBJECT WISE SCORE',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0F172A),
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              const Text(
                'Total   ',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF64748B),
                ),
              ),
              Text(
                '$totalMarks ',
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0F172A),
                ),
              ),
              Text(
                '/$totalMax',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: displayedSubjects.length,
            separatorBuilder: (_, __) => const SizedBox(height: 14),
            itemBuilder: (context, idx) {
              final item = displayedSubjects[idx];
              final score = item['score'] as int;
              final maxMarks = item['maxMarks'] as int;
              final isReturnDeduction = item['isDeduction'] == true;
              final color = item['color'] as Color;
              final summary = (item['summary'] ?? '').toString();

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item['title'] as String,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  if (summary.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      summary,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: isReturnDeduction
                                ? (score.abs() / 100.0).clamp(0.0, 1.0)
                                : (maxMarks > 0 ? (score / maxMarks).clamp(0.0, 1.0) : 0.0),
                            minHeight: 6.5,
                            backgroundColor: const Color(0xFFF1F5F9),
                            valueColor: AlwaysStoppedAnimation<Color>(color),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Text(
                        isReturnDeduction ? (score < 0 ? '$score pts' : '0 pts') : '$score/$maxMarks',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
          if (subjects.length > 5) ...[
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: ElevatedButton(
                onPressed: () {
                  setState(() => _showAllSubjects = !_showAllSubjects);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1E224F),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(
                  _showAllSubjects
                      ? 'SHOW LESS'
                      : 'VIEW ALL (${subjects.length} RULES)',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _getSubjectWiseList() {
    final rules = (_reportData?['rules'] as List<dynamic>?) ?? [];
    if (rules.isEmpty) return [];

    Color getBarColor(int s) {
      if (s >= 70) return const Color(0xFF22C55E); // Green
      if (s >= 65) return const Color(0xFFF59E0B); // Amber
      if (s >= 55) return const Color(0xFFEA580C); // Orange/Coral
      return const Color(0xFFEF4444); // Red
    }

    return rules.map((r) {
      final map = r is Map ? r : <String, dynamic>{};
      final cat = (map['category'] ?? '').toString().toLowerCase().trim();
      final rawTitle = (map['title'] ?? '').toString();
      // Remove leading emojis and strip legacy SLA label if cached rule titles had it
      var cleanTitle = rawTitle
          .replaceAll(RegExp(r'^[\u{1F300}-\u{1FAFF}\u{2190}-\u{2BFF}\u{FE0F}\s]+', unicode: true), '')
          .replaceAll(RegExp(r'\bSLA\b', caseSensitive: false), '')
          .replaceAll(
            RegExp(r'\s*\(Positive\s*[\/vs]+\s*Negative\)', caseSensitive: false),
            '',
          )
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .trim();
      final score = ((map['score'] as num?) ?? 0).round();
      final rawMaxMarks = ((map['maxMarks'] as num?) ?? 100).round();
      final isDeduction = cat == 'return_orders' || rawMaxMarks <= 0 || score < 0;
      final maxMarks = isDeduction ? 0 : rawMaxMarks;
      final percent = maxMarks > 0 ? ((score / maxMarks) * 100).round() : score;
      final rawSummary = (map['summary'] ?? map['ratingLabel'] ?? '').toString();
      final summaryText = rawSummary
          .replaceAll(RegExp(r'\bSLA\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'\s{2,}'), ' ')
          .trim();
      return {
        'title': cleanTitle.isNotEmpty ? cleanTitle : rawTitle,
        'category': cat,
        'isDeduction': isDeduction,
        'score': score,
        'maxMarks': maxMarks,
        'color': isDeduction
            ? (score < 0 ? const Color(0xFFEF4444) : const Color(0xFF22C55E))
            : getBarColor(percent),
        'summary': summaryText,
      };
    }).toList();
  }

  String _cleanBranchName(String raw) {
    if (raw.trim().isEmpty) return '';
    final cleaned = raw.replaceAll(RegExp(r'[\s\-•/]*\bbranch\b[\s\-•/]*', caseSensitive: false), '').trim();
    return cleaned.isNotEmpty ? cleaned : raw.trim();
  }

  // ---------------------------------------------------------------------------
  // Leaderboard Section (Branch, Company, Overall)
  // ---------------------------------------------------------------------------
  Widget _buildLeaderboardSection() {
    // Resolve scope data
    Map<String, dynamic>? activeScopeData;
    String scopeTitle = 'Branch';
    String scopeSubtitle = 'Classroom ranking among ${_rolePlural.toLowerCase()} at ${_branchName.isNotEmpty ? _branchName : "your branch"}';

    if (_leaderboardScope == 'branch') {
      activeScopeData = _reportData?['branchRanking'] as Map<String, dynamic>?;
      scopeTitle = activeScopeData?['scopeName']?.toString() ?? (_branchName.isNotEmpty ? _branchName : 'Branch');
      scopeSubtitle = 'All ${_rolePlural.toLowerCase()} at $scopeTitle branch';
    } else if (_leaderboardScope == 'company') {
      activeScopeData = _reportData?['companyRanking'] as Map<String, dynamic>?;
      scopeTitle = activeScopeData?['scopeName']?.toString() ?? (_companyName.isNotEmpty ? _companyName : 'Blackforest Foods');
      scopeSubtitle = 'All ${_rolePlural.toLowerCase()} in $scopeTitle across all branches';
    } else {
      activeScopeData = _reportData?['overallRanking'] as Map<String, dynamic>?;
      scopeTitle = activeScopeData?['scopeName']?.toString() ?? 'All Companies & Branches';
      scopeSubtitle = 'All ${_rolePlural.toLowerCase()} across all companies and all branches';
    }

    List<dynamic> rankingList = (activeScopeData?['rankingList'] as List<dynamic>?) ?? [];

    // STRICT DEFENSIVE FILTER FOR BRANCH VIEW:
    // When viewing branch scope, strictly isolate peers belonging to the user's branch
    if (_leaderboardScope == 'branch') {
      final targetBranchClean = _cleanBranchName(_branchName.isNotEmpty ? _branchName : scopeTitle).toLowerCase();
      rankingList = rankingList.where((p) {
        if (p is! Map) return false;
        if (p['isCurrent'] == true) return true;
        final pBranch = _cleanBranchName(p['branchName']?.toString() ?? '').toLowerCase();
        return pBranch.isEmpty || pBranch == targetBranchClean;
      }).toList();
    }

    if (rankingList.isEmpty || _reportData == null) return const SizedBox.shrink();

    num userRank = activeScopeData?['rank'] ?? _reportData?['rank'] ?? 1;
    if (userRank == 0 || userRank > rankingList.length) {
      final curIdx = rankingList.indexWhere((p) => p is Map && p['isCurrent'] == true);
      if (curIdx != -1) {
        userRank = curIdx + 1;
      }
    }
    final totalRanked = activeScopeData?['totalRanked'] ?? (rankingList.isNotEmpty ? rankingList.length : _reportData?['totalRanked'] ?? 1);
    final userOverallScore = (_reportData?['overallScore'] ?? 0) as num;
    final rules = _reportData?['rules'] as List<dynamic>? ?? [];
    final userTotalMax = _reportData?['totalMaxMarks'] != null
        ? (_reportData!['totalMaxMarks'] as num)
        : (rules.isNotEmpty
            ? rules.fold<num>(0, (sum, r) {
                if (r is! Map) return sum + 100;
                final c = (r['category'] ?? '').toString().toLowerCase().trim();
                final m = (r['maxMarks'] as num?) ?? 100;
                return sum + ((c == 'return_orders' || m <= 0) ? 0 : m);
              })
            : 700);
    final userTotalScore = _reportData?['totalScore'] != null
        ? (_reportData!['totalScore'] as num)
        : (rules.isNotEmpty
            ? rules.fold<num>(0, (sum, r) => sum + ((r is Map ? r['score'] : 0) as num? ?? 0))
            : ((userOverallScore / 100) * userTotalMax).round());
    final userTotalScoreStr = userTotalScore % 1 == 0
        ? userTotalScore.toInt().toString()
        : userTotalScore.toStringAsFixed(1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Title Row
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD97706).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.emoji_events,
                    size: 18,
                    color: Color(0xFFD97706),
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Leaderboard Standing',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          scopeSubtitle,
          style: const TextStyle(
            fontSize: 12,
            color: Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 12),

        // 3-Option Scope Selector: [ Branch ] [ Company ] [ Overall ]
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            children: [
              Expanded(
                child: _buildScopeTab(
                  scopeKey: 'branch',
                  title: 'Branch',
                  icon: Icons.storefront_outlined,
                  countLabel: _reportData?['branchRanking']?['totalRanked'] != null
                      ? '${_reportData?['branchRanking']['totalRanked']}'
                      : null,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _buildScopeTab(
                  scopeKey: 'company',
                  title: 'Company',
                  icon: Icons.business_outlined,
                  countLabel: _reportData?['companyRanking']?['totalRanked'] != null
                      ? '${_reportData?['companyRanking']['totalRanked']}'
                      : null,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _buildScopeTab(
                  scopeKey: 'overall',
                  title: 'Overall',
                  icon: Icons.public_outlined,
                  countLabel: _reportData?['overallRanking']?['totalRanked'] != null
                      ? '${_reportData?['overallRanking']['totalRanked']}'
                      : null,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Prominent Waiter Rank Spotlight Banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFFFFFBEB), // Amber 50
                Color(0xFFFEF3C7), // Amber 100
              ],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFFDE68A)),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFD97706).withValues(alpha: 0.08),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              // Large Medal Avatar
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFD97706).withValues(alpha: 0.2),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: Text(
                  userRank == 1
                      ? '🏆'
                      : userRank == 2
                          ? '🥈'
                          : userRank == 3
                              ? '🥉'
                              : '🎖️',
                  style: const TextStyle(fontSize: 20),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'YOUR ${_leaderboardScope.toUpperCase()} RANKING',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: Color(0xFFB45309),
                      ),
                    ),
                    const SizedBox(height: 2),
                    RichText(
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: 'Rank #$userRank ',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF78350F),
                            ),
                          ),
                          TextSpan(
                            text: 'of $totalRanked $_rolePlural',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF92400E),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _leaderboardScope == 'branch'
                          ? '📍 $scopeTitle'
                          : _leaderboardScope == 'company'
                              ? '🏢 $scopeTitle • All Branches'
                              : '🌐 All Companies & All Branches',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF92400E),
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              // Score & Grade Pill
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '$userTotalScoreStr / $userTotalMax',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        color: _getScoreColor(userOverallScore),
                      ),
                    ),
                    Text(
                      '${userOverallScore.round()}% • ${_reportData?['grade']?.toString() ?? 'Grade A'}',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Leaderboard Peer List
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.02),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              // Header strip showing list title and total count
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
                  border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.format_list_numbered,
                          size: 14,
                          color: Color(0xFF64748B),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'ALL ${_rolePlural.toUpperCase()} (${rankingList.length})',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Text(
                        _leaderboardScope == 'branch'
                            ? '📍 $scopeTitle'
                            : _leaderboardScope == 'company'
                                ? '🏢 $scopeTitle'
                                : '🌐 All Companies & Branches',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: rankingList.length,
                separatorBuilder: (_, __) => const Divider(color: Color(0xFFF1F5F9), height: 1),
                itemBuilder: (context, idx) {
                  final peer = rankingList[idx] as Map<String, dynamic>;
                  final rankNum = peer['rank'] ?? (idx + 1);
                  final name = peer['name']?.toString() ?? _roleSingular;
                  final score = (peer['score'] ?? 0) as num;
                  final isCurrent = peer['isCurrent'] == true;
                  final peerGrade = peer['grade']?.toString() ?? 'Grade A';
                  final branchLocation = peer['branchName']?.toString() ?? '';
                  final displayBranch = _cleanBranchName(branchLocation);

                  String medalIcon = '';
                  if (rankNum == 1) {
                    medalIcon = '🏆';
                  } else if (rankNum == 2) {
                    medalIcon = '🥈';
                  } else if (rankNum == 3) {
                    medalIcon = '🥉';
                  }

                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    color: isCurrent
                        ? const Color(0xFFFEF3C7).withValues(alpha: 0.4)
                        : Colors.transparent,
                    child: Row(
                      children: [
                        // Rank badge
                        SizedBox(
                          width: 32,
                          child: medalIcon.isNotEmpty
                              ? Text(medalIcon, style: const TextStyle(fontSize: 18))
                              : Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: isCurrent
                                        ? const Color(0xFFD97706).withValues(alpha: 0.15)
                                        : const Color(0xFFF1F5F9),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    '#$rankNum',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: isCurrent
                                          ? const Color(0xFF92400E)
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),

                        // Name + You Pill + Branch details
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      name,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600,
                                        color: isCurrent ? const Color(0xFF92400E) : const Color(0xFF1E293B),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (isCurrent) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFD97706),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'YOU',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 9,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              if (displayBranch.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Icon(
                                      _leaderboardScope == 'branch'
                                          ? Icons.storefront
                                          : Icons.location_on,
                                      size: 11,
                                      color: const Color(0xFF94A3B8),
                                    ),
                                    const SizedBox(width: 2),
                                    Expanded(
                                      child: Text(
                                        displayBranch,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w500,
                                          color: Color(0xFF64748B),
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),

                        // Grade + Score
                        Builder(
                          builder: (context) {
                            final peerTotalScore = peer['totalScore'] != null
                                ? (peer['totalScore'] as num)
                                : ((score / 100) * userTotalMax).round();
                            final peerTotalMax = (peer['totalMaxMarks'] as num?) ?? userTotalMax;
                            final pScoreStr = peerTotalScore % 1 == 0
                                ? peerTotalScore.toInt().toString()
                                : peerTotalScore.toStringAsFixed(1);

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '$pScoreStr / $peerTotalMax',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: _getScoreColor(score),
                                  ),
                                ),
                                Text(
                                  '${score.round()}% • $peerGrade',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF94A3B8),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildScopeTab({
    required String scopeKey,
    required String title,
    required IconData icon,
    String? countLabel,
  }) {
    final isSelected = _leaderboardScope == scopeKey;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          if (_leaderboardScope != scopeKey) {
            setState(() {
              _leaderboardScope = scopeKey;
            });
          }
        },
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF0F172A) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.15),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: isSelected ? const Color(0xFFFFB300) : const Color(0xFF64748B),
              ),
              const SizedBox(width: 5),
              Text(
                title,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: isSelected ? Colors.white : const Color(0xFF475569),
                ),
              ),
              if (countLabel != null) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Colors.white.withValues(alpha: 0.2)
                        : const Color(0xFFE2E8F0),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    countLabel,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? Colors.white : const Color(0xFF64748B),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}


class ScoreTrendPainter extends CustomPainter {
  final List<double> values;
  final List<String> xLabels;
  final double maxY;
  final double minY;

  ScoreTrendPainter({
    required this.values,
    required this.xLabels,
    this.maxY = 100,
    this.minY = 0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;

    const double leftPadding = 34.0;
    const double rightPadding = 16.0;
    const double topPadding = 12.0;
    const double bottomPadding = 22.0;

    final double plotWidth = size.width - leftPadding - rightPadding;
    final double plotHeight = size.height - topPadding - bottomPadding;

    if (plotWidth <= 0 || plotHeight <= 0) return;

    final gridPaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1.0;

    const textStyle = TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w600,
      color: Color(0xFF94A3B8),
    );

    // 1. Draw horizontal grid lines & Y labels (100, 75, 50, 25, 0)
    final yTicks = [100.0, 75.0, 50.0, 25.0, 0.0];
    for (final tick in yTicks) {
      final normY = (tick - minY) / (maxY - minY);
      final y = topPadding + (1.0 - normY) * plotHeight;

      if (tick > 0) {
        canvas.drawLine(
          Offset(leftPadding, y),
          Offset(size.width - rightPadding, y),
          gridPaint,
        );
      }

      final tp = TextPainter(
        text: TextSpan(text: tick.toInt().toString(), style: textStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftPadding - tp.width - 8, y - tp.height / 2));
    }

    // 2. Draw X labels
    if (xLabels.isNotEmpty) {
      final step = xLabels.length > 1 ? plotWidth / (xLabels.length - 1) : 0.0;
      for (int i = 0; i < xLabels.length; i++) {
        final x = leftPadding + (i * step);
        final tp = TextPainter(
          text: TextSpan(text: xLabels[i], style: textStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        double drawX = x - tp.width / 2;
        if (i == 0) {
          drawX = drawX.clamp(0.0, math.max(0.0, size.width - tp.width));
        } else if (i == xLabels.length - 1) {
          drawX = drawX.clamp(0.0, math.max(0.0, size.width - tp.width - 2));
        }
        tp.paint(canvas, Offset(drawX, size.height - tp.height));
      }
    }

    // 3. Compute data point offsets
    final List<Offset> points = [];
    final xStep = values.length > 1 ? plotWidth / (values.length - 1) : 0.0;
    for (int i = 0; i < values.length; i++) {
      final val = values[i].clamp(minY, maxY);
      final normY = (val - minY) / (maxY - minY);
      final x = leftPadding + (i * xStep);
      final y = topPadding + (1.0 - normY) * plotHeight;
      points.add(Offset(x, y));
    }

    // 4. Fill gradient area under line
    final fillPath = Path();
    fillPath.moveTo(points.first.dx, topPadding + plotHeight);
    fillPath.lineTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      fillPath.lineTo(points[i].dx, points[i].dy);
    }
    fillPath.lineTo(points.last.dx, topPadding + plotHeight);
    fillPath.close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFF22C55E).withValues(alpha: 0.30),
          const Color(0xFF22C55E).withValues(alpha: 0.02),
        ],
      ).createShader(Rect.fromLTWH(leftPadding, topPadding, plotWidth, plotHeight))
      ..style = PaintingStyle.fill;

    canvas.drawPath(fillPath, fillPaint);

    // 5. Draw green trend line
    final linePath = Path();
    linePath.moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      linePath.lineTo(points[i].dx, points[i].dy);
    }

    final linePaint = Paint()
      ..color = const Color(0xFF22C55E)
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(linePath, linePaint);

    // 6. Draw dots on data points
    final dotPaint = Paint()
      ..color = const Color(0xFF22C55E)
      ..style = PaintingStyle.fill;

    for (int i = 0; i < points.length - 1; i++) {
      canvas.drawCircle(points[i], 3.5, dotPaint);
    }

    // Last point highlighted with halo ring (like in mockup!)
    final lastPt = points.last;
    final outerHaloPaint = Paint()
      ..color = const Color(0xFF22C55E).withValues(alpha: 0.35)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(lastPt, 8.0, outerHaloPaint);

    final innerCirclePaint = Paint()
      ..color = const Color(0xFF16A34A)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(lastPt, 4.8, innerCirclePaint);

    final centerDotPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawCircle(lastPt, 2.0, centerDotPaint);
  }

  @override
  bool shouldRepaint(covariant ScoreTrendPainter oldDelegate) {
    return oldDelegate.values != values || oldDelegate.xLabels != xLabels;
  }
}
