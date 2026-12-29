import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image/image.dart' as img_lib;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import 'attendance_calendar_page.dart';
import 'attendance_flow_pages.dart';
import 'attendance_manager.dart';
import 'camera_page.dart';
import 'cart_provider.dart';
import 'common_scaffold.dart';
import 'daily_tasks_page.dart';
import 'duty_end_page.dart';
import 'duty_start_page.dart';
import 'employee_settings_page.dart';
import 'geofence_util.dart';
import 'login_page.dart';
import 'notification_service.dart';
import 'rank_card_page.dart';
import 'safe_secure_storage.dart';
import 'session_prefs.dart';

class EmployeePage extends StatefulWidget {
  final bool isLockedForAttendance;

  const EmployeePage({super.key, this.isLockedForAttendance = false});

  @override
  State<EmployeePage> createState() => _EmployeePageState();
}

typedef ProfilePage = EmployeePage;

class _EmployeePageState extends State<EmployeePage> {
  final _storage = const SafeSecureStorage();

  Future<String?> _readTokenWithPrefsFallback() async {
    final stored = (await _storage.read(key: 'token'))?.trim();
    if (stored != null && stored.isNotEmpty) return stored;
    final prefs = await SharedPreferences.getInstance();
    final prefToken = (prefs.getString('token') ?? prefs.getString('auth_token'))?.trim();
    return (prefToken != null && prefToken.isNotEmpty) ? prefToken : null;
  }

  Future<String?> _readUserIdWithPrefsFallback() async {
    final stored = (await _storage.read(key: 'userId'))?.trim();
    if (stored != null && stored.isNotEmpty) return stored;
    final prefs = await SharedPreferences.getInstance();
    final prefUserId = (prefs.getString('userId') ?? prefs.getString('user_id'))?.trim();
    return (prefUserId != null && prefUserId.isNotEmpty) ? prefUserId : null;
  }
  bool _profileLoading = false;
  String? _employeeName;
  String? _employeeRole;
  List<String> _managerCompanyNames = [];
  List<String> _chefCategoryNames = [];
  String? _kitchenName;
  String? _employeeId;
  String? _employeePhotoUrl;
  String? _branchName;
  String? _gpsBranchName;
  String? _employeePhone;
  bool _isLoggingOut = false;
  bool _isProcessingPunch = false;
  String? _attendanceDocId;
  bool _hasActiveSession = false;
  bool _activeSessionHasPhoto = true;
  String? _lastPunchOutType;
  File? _capturedPunchInPhoto;
  List<dynamic> _rawActivities = [];
  String _workStatus = 'not_started'; // 'not_started' | 'in_progress' | 'completed'
  DateTime? _workStartTime;
  DateTime? _workCompletedTime;
  bool _isStartingWork = false;
  bool _isTransitioningToCompleted = false;
  String? _dutyStartPhotoUrl;
  String? _dutyCompletePhotoUrl;
  Map<String, dynamic>? _reportCardData;

  Timer? _timer;
  Timer? _geofenceTimer; // polls GPS every 60s while session is active
  bool _autoPunchOutFired = false; // prevents double-fire on same geofence exit
  bool _autoPunchInFired = false;
  StreamSubscription<String?>? _notificationSubscription;
  StreamSubscription<Map<String, dynamic>>? _attendanceManagerSub;
  Duration _workDuration = Duration.zero;
  Duration? _shiftTargetDuration;
  Duration _breakDuration = Duration.zero;
  List<Map<String, dynamic>> _activities = [];
  String? _dayType; // 'full_day' | 'half_day' | null
  String? _loginBranchName;
  bool _isFetchingInitialAttendance = true;
  int _attendanceFetchSeq = 0;
  bool _loadingTasks = false;
  List<Map<String, dynamic>> _dailyTasks = [];
  final Set<String> _togglingTaskIds = {};

  String? _effectiveBranch() {
    return _gpsBranchName ?? _loginBranchName ?? _branchName;
  }

  @override
  void initState() {
    super.initState();
    _loadEmployeeData();
    _notificationSubscription = NotificationService().onNotificationClick
        .listen((payload) {
          if (payload == 'auto_punch_in') {
            if (_hasActiveSession && !_activeSessionHasPhoto) {
              _attachSelfieToActiveSession();
            } else {
              _autoCaptureAndPunchIn();
            }
          }
        });
    _attendanceManagerSub = AttendanceManager.instance.onAttendanceUpdate
        .listen((event) {
          debugPrint('ProfilePage: received attendance update: $event');
          if (mounted) {
            _fetchAttendance();
          }
        });
    AttendanceManager.instance.checkNow();
    AttendanceManager.isPunchedInNotifier.addListener(_onAttendanceStateChanged);
  }

  void _onAttendanceStateChanged() {
    if (!mounted) return;
    final isPunched = AttendanceManager.isPunchedIn;
    if (_hasActiveSession != isPunched) {
      setState(() {
        _hasActiveSession = isPunched;
      });
      _fetchAttendance();
    }
  }

  @override
  void dispose() {
    AttendanceManager.isPunchedInNotifier.removeListener(_onAttendanceStateChanged);
    _timer?.cancel();
    _geofenceTimer?.cancel();
    _notificationSubscription?.cancel();
    _attendanceManagerSub?.cancel();
    super.dispose();
  }

  Future<void> _loadEmployeeData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedName = (await _storage.read(key: 'userName')) ??
          prefs.getString('userName') ??
          prefs.getString('user_name') ??
          prefs.getString('employee_name');
      final cachedRole = (await _storage.read(key: 'userRole')) ??
          prefs.getString('userRole') ??
          prefs.getString('role');
      final cachedKitchenName = await _storage.read(key: 'userKitchenName');
      final cachedBranchName = (await _storage.read(key: 'userBranchName')) ?? prefs.getString('branchName');
      final cachedEmpId = await _storage.read(key: 'employeeId');
      final cachedCompaniesStr = await _storage.read(key: 'managerCompanyNames');
      final cachedChefCats = prefs.getStringList('chef_assigned_category_names') ?? [];
      final cachedHasPhotoStr = await _storage.read(key: 'activeSessionHasPhoto');
      final cachedPunchIn = await _storage.read(key: 'activePunchIn');
      final cachedPastSecsStr = await _storage.read(key: 'pastWorkSeconds');
      final cachedWorkDateStr = await _storage.read(key: 'activeWorkDate');
      final cachedBreakSecsStr = await _storage.read(key: 'totalBreakSeconds');
      final cachedShiftSecsStr = await _storage.read(key: 'shiftDurationSeconds');
      final cachedShiftSecs = int.tryParse(cachedShiftSecsStr ?? '') ??
          prefs.getInt('shift_duration_seconds');
      final cachedGpsBranchName = prefs.getString('lastGpsBranchName');

      Duration initialWorkDuration = Duration.zero;
      Duration initialBreakDuration = Duration.zero;
      bool hasCachedActive = false;

      final todayDateStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final isCacheFromToday = cachedWorkDateStr == todayDateStr;

      if (cachedPunchIn != null &&
          cachedPunchIn.isNotEmpty &&
          isCacheFromToday) {
        final activeStart = DateTime.tryParse(cachedPunchIn)?.toLocal();
        if (activeStart != null) {
          final now = DateTime.now();
          final localMidnight = DateTime(now.year, now.month, now.day);
          if (!activeStart.isBefore(localMidnight)) {
            final pastWorkSecs = int.tryParse(cachedPastSecsStr ?? '0') ?? 0;
            final pastWork = Duration(seconds: pastWorkSecs);
            initialWorkDuration = pastWork + DateTime.now().difference(activeStart);
            hasCachedActive = true;

            _timer?.cancel();
            _timer = Timer.periodic(const Duration(seconds: 1), (_) {
              if (!mounted) return;
              setState(() {
                _workDuration =
                    pastWork + DateTime.now().difference(activeStart);
              });
            });
          }
        }
      }

      if (cachedBreakSecsStr != null && isCacheFromToday) {
        final breakSecs = int.tryParse(cachedBreakSecsStr) ?? 0;
        if (breakSecs > 0) {
          initialBreakDuration = Duration(seconds: breakSecs);
        }
      }

      if (mounted) {
        setState(() {
          _employeeName = cachedName;
          _employeeRole = cachedRole;
          final effectiveInitialBranch = (cachedGpsBranchName != null && cachedGpsBranchName.isNotEmpty)
              ? cachedGpsBranchName
              : (cachedBranchName != null && cachedBranchName.isNotEmpty ? cachedBranchName : null);
          if (effectiveInitialBranch != null && effectiveInitialBranch.isNotEmpty) {
            _branchName = effectiveInitialBranch;
          }
          if (cachedGpsBranchName != null && cachedGpsBranchName.isNotEmpty) {
            _gpsBranchName = cachedGpsBranchName;
          }
          if (cachedKitchenName != null && cachedKitchenName.isNotEmpty) {
            if (effectiveInitialBranch == null ||
                effectiveInitialBranch.isEmpty ||
                cachedKitchenName.toLowerCase().contains(effectiveInitialBranch.toLowerCase()) ||
                effectiveInitialBranch.toLowerCase().contains(cachedKitchenName.toLowerCase())) {
              _kitchenName = cachedKitchenName;
            } else {
              _kitchenName = null;
            }
          }
          if (cachedEmpId != null && cachedEmpId.isNotEmpty) {
            _employeeId = cachedEmpId;
          }
          if (cachedCompaniesStr != null && cachedCompaniesStr.isNotEmpty) {
            _managerCompanyNames = cachedCompaniesStr.split('||');
          }
          if (cachedChefCats.isNotEmpty) {
            _chefCategoryNames = cachedChefCats;
          }
          if (cachedHasPhotoStr != null) {
            _activeSessionHasPhoto = cachedHasPhotoStr == 'true';
          }
          if (initialBreakDuration > Duration.zero) {
            _breakDuration = initialBreakDuration;
          }
          if (cachedShiftSecs != null && cachedShiftSecs > 0) {
            _shiftTargetDuration = Duration(seconds: cachedShiftSecs);
          }
          if (hasCachedActive) {
            _workDuration = initialWorkDuration;
            _hasActiveSession = true;
            unawaited(
              AttendanceManager.setPunchedInState(
                true,
                punchInTime: cachedPunchIn,
              ),
            );
          } else {
            unawaited(AttendanceManager.setPunchedInState(false));
          }
        });
      }

      await Future.wait([
        _fetchEmployeeProfile(),
        _fetchAttendance(),
        _fetchDailyTasks(),
        _fetchReportCard(),
      ]);
    } catch (e) {
      debugPrint('Error loading employee data: $e');
    } finally {
      if (mounted) {
        setState(() {
          _profileLoading = false;
        });
      }
    }
  }

  String _resolveApiAssetUrl(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return value;
    if (value.startsWith('data:image/')) return value;

    final sanitized = value.replaceAll(' ', '%20');
    final normalizedInput = sanitized.startsWith('//')
        ? 'https:$sanitized'
        : sanitized;

    if (normalizedInput.startsWith('http://') ||
        normalizedInput.startsWith('https://')) {
      return normalizedInput;
    }

    final relative = normalizedInput.startsWith('/')
        ? normalizedInput
        : '/$normalizedInput';

    return 'https://bfc.theblackforestcakes.com$relative';
  }

  Future<void> _fetchEmployeeProfile() async {
    try {
      final profile = await ApiService.instance.fetchUserProfile();
      if (profile.isNotEmpty) {
        final user = profile['user'] ?? profile;
        final employee = user['employee'] ?? {};
        final branch = user['branch'] ?? {};

        final name = user['name']?.toString() ?? employee['name']?.toString();
        final role = user['role']?.toString();
        final code = employee['employeeId']?.toString();
        final empDocId = (employee is Map ? (employee['id'] ?? employee['_id']) : user['employee'])?.toString();
        final phone = employee['phoneNumber']?.toString();
        final bName = branch['name']?.toString();
        final int? shiftDurationSecs = employee is Map
            ? _parseShiftDurationSeconds(Map<String, dynamic>.from(employee))
            : null;

        final photo = employee['photo'];
        String? photoUrl;
        if (photo is Map) {
          photoUrl =
              photo['thumbnailURL']?.toString() ??
              photo['thumbnailUrl']?.toString() ??
              photo['url']?.toString();
        } else if (photo is String) {
          photoUrl = photo;
        }

        String? resolvedUrl;
        if (photoUrl != null && photoUrl.isNotEmpty) {
          resolvedUrl = _resolveApiAssetUrl(photoUrl);
        }

        List<String> companyNames = [];
        if (role == 'manager') {
          final rawCompanies = user['manager_companies'];
          if (rawCompanies is List) {
            for (final c in rawCompanies) {
              if (c is Map && c['name'] != null) {
                companyNames.add(c['name'].toString());
              }
            }
          }
        }

        final prefs = await SharedPreferences.getInstance();
        final currentGps = _gpsBranchName ?? prefs.getString('lastGpsBranchName');
        final currentStoredBranch = _branchName ?? prefs.getString('branchName') ?? (await _storage.read(key: 'userBranchName'));
        final activeBranchName =
            (currentGps != null && currentGps.isNotEmpty)
                ? currentGps
                : (_loginBranchName != null && _loginBranchName!.isNotEmpty)
                    ? _loginBranchName
                    : ((currentStoredBranch != null && currentStoredBranch.isNotEmpty)
                        ? currentStoredBranch
                        : bName);

        String? kName;
        String? kId;

        // 1. Try to find a kitchen that specifically matches the active branch
        if (activeBranchName != null && activeBranchName.isNotEmpty) {
          try {
            final allKitchens = await ApiService.instance.fetchKitchens();
            final targetB = activeBranchName.toLowerCase().trim();
            final targetId = prefs.getString('branchId') ?? await _storage.read(key: 'userBranchId');

            for (final k in allKitchens) {
              if (k is! Map) continue;
              final kBName = (k['branch'] is Map ? k['branch']['name'] : null)?.toString().toLowerCase().trim();
              final kBId = (k['branch'] is Map ? (k['branch']['id'] ?? k['branch']['_id']) : k['branch'])?.toString().trim();

              bool matches = false;
              if (kBName != null && kBName.isNotEmpty) {
                if (kBName == targetB || kBName.contains(targetB) || targetB.contains(kBName)) {
                  matches = true;
                }
              }
              if (!matches && targetId != null && targetId.isNotEmpty && kBId != null && kBId.isNotEmpty) {
                if (kBId == targetId) {
                  matches = true;
                }
              }
              if (matches) {
                kName = k['name']?.toString();
                kId = (k['id'] ?? k['_id'])?.toString();
                break;
              }
            }
          } catch (e) {
            debugPrint('DEBUG: Error matching kitchens to active branch: $e');
          }
        }

        // 2. If no kitchen matched active branch, check user profile kitchen ONLY IF it belongs to active branch
        if (kName == null || kName.isEmpty) {
          String? profileKName;
          String? profileKId;

          final userKitchen = user['kitchen'];
          if (userKitchen is List && userKitchen.isNotEmpty) {
            final firstK = userKitchen.first;
            if (firstK is Map) {
              profileKName = firstK['name']?.toString();
              profileKId = (firstK['id'] ?? firstK['_id'])?.toString();
            } else if (firstK is String && firstK.isNotEmpty) {
              profileKId = firstK;
            }
          } else if (userKitchen is Map) {
            profileKName = userKitchen['name']?.toString();
            profileKId = (userKitchen['id'] ?? userKitchen['_id'])?.toString();
          } else if (userKitchen is String && userKitchen.isNotEmpty) {
            profileKId = userKitchen;
          }

          if (profileKName == null && employee is Map) {
            final empKitchen = employee['kitchen'];
            if (empKitchen is Map) {
              profileKName = empKitchen['name']?.toString();
              profileKId = (empKitchen['id'] ?? empKitchen['_id'])?.toString();
            } else if (empKitchen is String && empKitchen.isNotEmpty) {
              profileKId = empKitchen;
            }
          }

          if ((profileKName == null || profileKName.isEmpty) && profileKId != null && profileKId.isNotEmpty) {
            try {
              final kDetails = await ApiService.instance.fetchKitchenDetails(profileKId);
              profileKName = kDetails['name']?.toString();
            } catch (_) {}
          }

          if (profileKName != null && profileKName.isNotEmpty) {
            final targetB = activeBranchName?.toLowerCase().trim();
            final profileKLower = profileKName.toLowerCase().trim();
            if (targetB == null ||
                targetB.isEmpty ||
                (bName?.toLowerCase().trim() == targetB && (profileKLower.contains(targetB) || targetB.contains(profileKLower))) ||
                profileKLower.contains(targetB) ||
                targetB.contains(profileKLower)) {
              kName = profileKName;
              kId = profileKId;
            }
          }
        }

        if (kName != null && kName.isNotEmpty) {
          await _storage.write(key: 'userKitchenName', value: kName);
        } else {
          await _storage.delete(key: 'userKitchenName');
        }

        if (code != null) await _storage.write(key: 'employeeId', value: code);
        if (empDocId != null && empDocId.isNotEmpty) {
          await _storage.write(key: 'employeeDocId', value: empDocId);
        }
        if (_gpsBranchName == null &&
            _loginBranchName == null &&
            activeBranchName != null &&
            activeBranchName.isNotEmpty) {
          await _storage.write(key: 'userBranchName', value: activeBranchName);
          await prefs.setString('userBranchName', activeBranchName);
          await prefs.setString('branchName', activeBranchName);
        }
        if (companyNames.isNotEmpty) {
          await _storage.write(
            key: 'managerCompanyNames',
            value: companyNames.join('||'),
          );
        }

        List<String> chefCatIds = [];
        List<String> chefCatNames = [];
        final rawCats = user['categories'];
        if (rawCats is List) {
          for (final c in rawCats) {
            final cId = (c is Map ? (c['id'] ?? c['_id'] ?? c[r'$oid']) : c)?.toString().trim() ?? '';
            final cName = (c is Map ? (c['name'] ?? c['title']) : null)?.toString().trim() ?? '';
            if (cId.isNotEmpty) {
              chefCatIds.add(cId);
              if (cName.isNotEmpty) chefCatNames.add(cName);
            }
          }
        }
        await _storage.write(key: 'chefAssignedCategoryIds', value: chefCatIds.join(','));
        await _storage.write(key: 'chefAssignedCategoryNames', value: chefCatNames.join(','));
        await prefs.setStringList('chef_assigned_category_ids', chefCatIds);
        await prefs.setString('chef_assigned_category_ids_csv', chefCatIds.join(','));
        await prefs.setStringList('chef_assigned_category_names', chefCatNames);

        if (shiftDurationSecs != null && shiftDurationSecs > 0) {
          await _storage.write(
            key: 'shiftDurationSeconds',
            value: shiftDurationSecs.toString(),
          );
          await prefs.setInt('shift_duration_seconds', shiftDurationSecs);
        } else {
          await _storage.delete(key: 'shiftDurationSeconds');
          await prefs.remove('shift_duration_seconds');
        }

        if (mounted) {
          setState(() {
            if (name != null) _employeeName = name;
            if (role != null) _employeeRole = role;
            if (code != null) _employeeId = code;
            if (phone != null) _employeePhone = phone;
            if (activeBranchName != null && activeBranchName.isNotEmpty) {
              _branchName = activeBranchName;
            }
            _kitchenName = kName;
            if (resolvedUrl != null) _employeePhotoUrl = resolvedUrl;
            if (companyNames.isNotEmpty) _managerCompanyNames = companyNames;
            _shiftTargetDuration =
                (shiftDurationSecs != null && shiftDurationSecs > 0)
                    ? Duration(seconds: shiftDurationSecs)
                    : null;
            _chefCategoryNames = chefCatNames;
          });
        }
      }
    } catch (e) {
      debugPrint('Error fetching employee profile: $e');
    }
  }

  Future<void> _fetchReportCard() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final empDocId = (await _storage.read(key: 'employeeDocId')) ??
          (await _storage.read(key: 'employeeId')) ??
          prefs.getString('employee_id') ??
          _employeeId ??
          '';
      final role = _employeeRole ?? (await _storage.read(key: 'userRole')) ?? prefs.getString('role') ?? '';
      final branchId = (await _storage.read(key: 'userBranchId')) ?? prefs.getString('branchId') ?? '';
      final branchName = _loginBranchName ?? _branchName ?? (await _storage.read(key: 'userBranchName')) ?? '';
      final now = DateTime.now();
      final monthStr = DateFormat('yyyy-MM').format(now);

      final res = await ApiService.instance.fetchReportCardData(
        employeeId: empDocId.isNotEmpty ? empDocId : null,
        month: monthStr,
        role: role.isNotEmpty ? role : null,
        period: 'month',
        branchId: branchId.isNotEmpty ? branchId : null,
        branchName: branchName.isNotEmpty ? branchName : null,
      );

      if (mounted && res.isNotEmpty && res['error'] == null) {
        final rules = (res['rules'] as List<dynamic>?) ?? [];
        if (rules.isNotEmpty) {
          final computedMax = rules.fold<num>(
            0,
            (sum, r) => sum + ((r is Map ? r['maxMarks'] : 100) as num? ?? 100),
          );
          final computedScore = rules.fold<num>(
            0,
            (sum, r) => sum + ((r is Map ? r['score'] : 0) as num? ?? 0),
          );
          res['totalMaxMarks'] = computedMax;
          res['totalScore'] = computedScore;
          if (computedMax > 0) {
            res['overallScore'] = (computedScore / computedMax * 100).round();
          }
        }
        setState(() {
          _reportCardData = res;
        });
      }
    } catch (e) {
      debugPrint('Error fetching report card data in profile page: $e');
    }
  }

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good Morning';
    if (hour < 17) return 'Good Afternoon';
    return 'Good Evening';
  }

  String _getRoleAndBranchSubtitle() {
    final branch = (_effectiveBranch() ?? '').trim();
    if (_employeeRole == 'manager' && _managerCompanyNames.isNotEmpty) {
      return branch.isNotEmpty
          ? '${_managerCompanyNames.join(' • ')} • $branch'
          : _managerCompanyNames.join(' • ');
    }
    final roleStr = _employeeRole != null && _employeeRole!.isNotEmpty
        ? _employeeRole![0].toUpperCase() + _employeeRole!.substring(1)
        : 'Staff';
    final roleLower = _employeeRole?.toLowerCase() ?? '';
    if ((roleLower == 'chef' || roleLower == 'kitchen') &&
        _kitchenName != null &&
        _kitchenName!.isNotEmpty) {
      final base = branch.isNotEmpty ? '$roleStr • $branch • $_kitchenName' : '$roleStr • $_kitchenName';
      return _chefCategoryNames.isNotEmpty ? '$base (${_chefCategoryNames.join(', ')})' : base;
    }
    if (branch.isNotEmpty) {
      return '$roleStr • $branch';
    }
    return roleStr;
  }

  Future<void> _fetchAttendance() async {
    final fetchSeq = ++_attendanceFetchSeq;
    final token = await _readTokenWithPrefsFallback();
    final userId = await _readUserIdWithPrefsFallback();

    if (token == null || userId == null) {
      if (mounted) setState(() => _isFetchingInitialAttendance = false);
      return;
    }

    final now = DateTime.now();
    final localMidnight = DateTime(now.year, now.month, now.day);
    final queryDate = localMidnight
        .subtract(const Duration(days: 1))
        .toUtc()
        .toIso8601String();

    try {
      final url =
          '${ApiService.baseUrl}/attendance?where[user][equals]=$userId&where[date][greater_than_equal]=$queryDate&sort=-date&limit=10';
      final response = await http.get(
        Uri.parse(url),
        headers: token.isNotEmpty ? {'Authorization': 'Bearer $token'} : {},
      );

      if (response.statusCode != 200 || fetchSeq != _attendanceFetchSeq) {
        if (mounted) setState(() => _isFetchingInitialAttendance = false);
        return;
      }

      final data = jsonDecode(response.body);
      final docs =
          (data is Map<String, dynamic> ? data['docs'] : null) as List?;
      if (docs == null || fetchSeq != _attendanceFetchSeq) {
        if (mounted) setState(() => _isFetchingInitialAttendance = false);
        return;
      }

      final allActivities = <Map<String, dynamic>>[];
      var totalWork = Duration.zero;
      var totalBreak = Duration.zero;
      var activeSessionFound = false;
      var activePhotoFound = true;
      DateTime? activeSessionPunchIn;
      String? latestPunchOutType;
      DateTime? latestPunchOutTime;
      final queryDateStr = DateFormat('yyyy-MM-dd').format(localMidnight);

      if (docs.isNotEmpty && docs.first is Map<String, dynamic>) {
        final firstDoc = docs.first as Map<String, dynamic>;
        final docDateStr = firstDoc['dateString']?.toString() ?? '';

        if (docDateStr == queryDateStr ||
            (firstDoc['date']?.toString().startsWith(queryDateStr) == true)) {
          _attendanceDocId = firstDoc['id']?.toString();
          _rawActivities = (firstDoc['activities'] as List?) ?? [];
          _dayType = firstDoc['dayType']?.toString();
          _workStatus = firstDoc['workStatus']?.toString() ?? 'not_started';
          _workStartTime = _parseWorkTime(firstDoc['workStartTime']);
          _workCompletedTime = _parseWorkTime(firstDoc['workCompletedTime']);

          final dutyPhotoObj = firstDoc['dutyStartPhoto'];
          if (dutyPhotoObj is Map<String, dynamic> && dutyPhotoObj['url'] != null) {
            _dutyStartPhotoUrl = _resolveApiAssetUrl(dutyPhotoObj['url'].toString());
          } else if (dutyPhotoObj is String && dutyPhotoObj.isNotEmpty) {
            _dutyStartPhotoUrl = _resolveApiAssetUrl(dutyPhotoObj);
          } else {
            _dutyStartPhotoUrl = null;
          }

          final dutyCompletePhotoObj = firstDoc['dutyCompletePhoto'];
          if (dutyCompletePhotoObj is Map<String, dynamic> && dutyCompletePhotoObj['url'] != null) {
            _dutyCompletePhotoUrl = _resolveApiAssetUrl(dutyCompletePhotoObj['url'].toString());
          } else if (dutyCompletePhotoObj is String && dutyCompletePhotoObj.isNotEmpty) {
            _dutyCompletePhotoUrl = _resolveApiAssetUrl(dutyCompletePhotoObj);
          } else {
            _dutyCompletePhotoUrl = null;
          }
          
          final prefs = await SharedPreferences.getInstance();
          final loginBranchData = firstDoc['loginBranch'];
          if (loginBranchData is Map<String, dynamic>) {
            final docBranchName = loginBranchData['name']?.toString();
            final docBranchId = loginBranchData['id']?.toString() ?? loginBranchData['_id']?.toString();

            final currentPhysicalBranch = _gpsBranchName;
            if (currentPhysicalBranch != null && currentPhysicalBranch.isNotEmpty) {
              _loginBranchName = currentPhysicalBranch;
              _branchName = currentPhysicalBranch;
            } else if (docBranchName != null && docBranchName.isNotEmpty) {
              _loginBranchName = docBranchName;
              _branchName = docBranchName;
              if (docBranchId != null) {
                await prefs.setString('branchId', docBranchId);
                await prefs.setString('userBranchName', docBranchName);
                await _storage.write(key: 'userBranchName', value: docBranchName);
              }
            }
          } else {
            if (_gpsBranchName != null && _gpsBranchName!.isNotEmpty) {
              _loginBranchName = _gpsBranchName;
              _branchName = _gpsBranchName;
            } else {
              _loginBranchName = null;
            }
          }
        } else {
          _attendanceDocId = null;
          _rawActivities = [];
          _dayType = null;
          if (_gpsBranchName != null && _gpsBranchName!.isNotEmpty) {
            _loginBranchName = _gpsBranchName;
            _branchName = _gpsBranchName;
          } else {
            _loginBranchName = null;
          }
        }
      } else {
        _attendanceDocId = null;
        _rawActivities = [];
        if (_gpsBranchName != null && _gpsBranchName!.isNotEmpty) {
          _loginBranchName = _gpsBranchName;
          _branchName = _gpsBranchName;
        } else {
          _loginBranchName = null;
        }
      }

      for (final dynamic doc in docs) {
        final docMap = doc is Map<String, dynamic> ? doc : null;
        final docDateStr = docMap?['dateString']?.toString() ?? '';
        final docDateIso = docMap?['date']?.toString() ?? '';
        final isTodayDoc = docDateStr == queryDateStr || docDateIso.startsWith(queryDateStr);
        final activities = (docMap?['activities'] as List?) ?? const [];

        for (final dynamic rawActivity in activities) {
          if (rawActivity is! Map<String, dynamic>) continue;
          final type = rawActivity['type'];
          final punchInStr = rawActivity['punchIn']?.toString();
          final punchOutStr = rawActivity['punchOut']?.toString();
          final status = rawActivity['status']?.toString();
          final durationSeconds = _toInt(rawActivity['durationSeconds']);
          final breakDurationSeconds = _toInt(
            rawActivity['breakDurationSeconds'],
          );

          if (punchInStr == null || punchInStr.isEmpty) continue;

          final punchIn = DateTime.tryParse(punchInStr)?.toLocal();
          final punchOut = punchOutStr != null
              ? DateTime.tryParse(punchOutStr)?.toLocal()
              : null;

          if (punchIn == null) continue;

          final inTimeStr = DateFormat('hh:mm a').format(punchIn);
          final outTimeStr = punchOut != null
              ? DateFormat('hh:mm a').format(punchOut)
              : 'Active';

          if (type == 'session') {
            // ── Stale active session guard (FIRST — before any accumulation) ──
            // If active but punchIn was before today's midnight, the employee
            // forgot to punch out. Auto-close it on the server and skip it
            // entirely so it never inflates today's work timer.
            if (status == 'active' && punchIn.isBefore(localMidnight)) {
              final endOfDay = DateTime(
                punchIn.year,
                punchIn.month,
                punchIn.day,
                23,
                59,
                59,
              );
              final durationSecs = endOfDay.difference(punchIn).inSeconds;

              final ownerDoc = docs.firstWhere((d) {
                final acts = (d is Map ? d['activities'] : null) as List?;
                return acts?.any(
                      (a) =>
                          a is Map &&
                          a['punchIn']?.toString() == punchInStr &&
                          a['status'] == 'active',
                    ) ??
                    false;
              }, orElse: () => null);

              if (ownerDoc != null) {
                final ownerDocId = ownerDoc['id']?.toString();
                final ownerActivities = List<dynamic>.from(
                  (ownerDoc['activities'] as List?) ?? [],
                );
                for (final a in ownerActivities) {
                  if (a is Map &&
                      a['punchIn']?.toString() == punchInStr &&
                      a['status'] == 'active') {
                    a['punchOut'] = endOfDay.toUtc().toIso8601String();
                    a['status'] = 'closed';
                    a['durationSeconds'] = durationSecs > 0 ? durationSecs : 0;
                    a['punchOutType'] = 'auto';
                    break;
                  }
                }
                final storedToken = token;
                if (ownerDocId != null &&
                    storedToken != null &&
                    storedToken.isNotEmpty) {
                  http
                      .patch(
                        Uri.parse(
                          '${ApiService.baseUrl}/attendance/$ownerDocId',
                        ),
                        headers: {
                          'Authorization': 'Bearer $storedToken',
                          'Content-Type': 'application/json',
                        },
                        body: jsonEncode({'activities': ownerActivities}),
                      )
                      .then((_) {
                        if (mounted) _fetchAttendance();
                      })
                      .catchError((e) {
                        debugPrint('Stale session auto-close error: $e');
                      });
                }
              }
              // Skip entirely — don't add to totalWork, don't show in UI
              continue;
            }

            // ── Only count today's sessions toward the work timer ─────────
            final isToday = isTodayDoc && !punchIn.isBefore(localMidnight);

            if (isToday && punchOut != null) {
              if (latestPunchOutTime == null ||
                  punchOut.isAfter(latestPunchOutTime)) {
                latestPunchOutTime = punchOut;
                latestPunchOutType = rawActivity['punchOutType']?.toString();
              }
            }

            final duration = punchOut != null
                ? Duration(
                    seconds: durationSeconds > 0
                        ? durationSeconds
                        : punchOut.difference(punchIn).inSeconds,
                  )
                : DateTime.now().difference(punchIn);

            if (isToday) {
              totalWork += duration;
            }

            // Add break card before this session if breakDurationSeconds is stored
            if (isToday && breakDurationSeconds > 0) {
              final breakDur = Duration(seconds: breakDurationSeconds);
              totalBreak += breakDur;
              allActivities.add({
                'type': 'break',
                'title': breakDur.inHours > 0
                    ? '${breakDur.inHours}h ${breakDur.inMinutes % 60}m Break'
                    : breakDur.inMinutes > 0
                    ? '${breakDur.inMinutes} Min Break'
                    : '${breakDur.inSeconds} Sec Break',
                'color': const Color(0xFFFFE0B2),
                'textColor': Colors.orange[900],
                'startTime': punchIn.subtract(
                  Duration(seconds: breakDurationSeconds),
                ),
              });
            }

            if (isToday) {
              allActivities.add({
                'type': 'session',
                'inTime': inTimeStr,
                'outTime': outTimeStr,
                'color': Colors.white,
                'startTime': punchIn,
                'isActive': status == 'active',
              });
            }

            if (isToday && status == 'active') {
              activeSessionFound = true;
              final capturedImg = rawActivity['capturedImage'];
              activePhotoFound =
                  capturedImg != null &&
                  capturedImg.toString().trim().isNotEmpty;
              activeSessionPunchIn = punchIn;
            }
          } else if (type == 'break') {
            if (!isTodayDoc || punchIn.isBefore(localMidnight)) continue;
            final duration = punchOut != null
                ? Duration(
                    seconds: durationSeconds > 0
                        ? durationSeconds
                        : punchOut.difference(punchIn).inSeconds,
                  )
                : Duration.zero;

            totalBreak += duration;

            allActivities.add({
              'type': 'break',
              'title': duration.inMinutes > 0
                  ? '${duration.inMinutes} Min Break'
                  : '${duration.inSeconds} Sec Break',
              'color': const Color(0xFFFFE0B2),
              'textColor': Colors.orange[900],
              'startTime': punchIn,
            });
          }
        }
      }

      if (fetchSeq != _attendanceFetchSeq) return;

      if (activeSessionFound && activeSessionPunchIn != null) {
        final activeStart = activeSessionPunchIn;
        final elapsedActive = DateTime.now().difference(activeStart);
        final pastWork = totalWork > elapsedActive
            ? totalWork - elapsedActive
            : Duration.zero;
        await _storage.write(key: 'activePunchIn', value: activeStart.toIso8601String());
        await _storage.write(key: 'pastWorkSeconds', value: pastWork.inSeconds.toString());
        await _storage.write(key: 'activeWorkDate', value: queryDateStr);
        _timer?.cancel();
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() {
            _workDuration = pastWork + DateTime.now().difference(activeStart);
          });
        });
      } else {
        _timer?.cancel();
        await _storage.delete(key: 'activePunchIn');
        await _storage.delete(key: 'pastWorkSeconds');
        await _storage.write(key: 'activeWorkDate', value: queryDateStr);
      }
      await _storage.write(key: 'totalBreakSeconds', value: totalBreak.inSeconds.toString());
      await _storage.write(key: 'activeSessionHasPhoto', value: activePhotoFound.toString());
      await AttendanceManager.setPunchedInState(
        activeSessionFound,
        punchInTime: activeSessionPunchIn?.toIso8601String(),
      );

      if (!mounted) return;
      setState(() {
        allActivities.sort(
          (a, b) => (b['startTime'] as DateTime).compareTo(
            a['startTime'] as DateTime,
          ),
        );
        _activities = allActivities;
        _workDuration = totalWork;
        _breakDuration = totalBreak;
        _hasActiveSession = activeSessionFound;
        _activeSessionHasPhoto = activePhotoFound;
        _lastPunchOutType = latestPunchOutType;
        // dayType is only meaningful after midnight for a COMPLETED past day.
        // Never show half/full day badge for today's ongoing session.
        final todayStr = DateFormat('yyyy-MM-dd').format(localMidnight);
        final docDateStr2 = docs.isNotEmpty && docs.first is Map
            ? (docs.first as Map)['dateString']?.toString() ?? ''
            : '';
        final isToday = docDateStr2 == todayStr;
        if (!isToday && allActivities.isNotEmpty) {
          // Past date: all sessions closed = full day, any open session = half day
          _dayType = activeSessionFound ? 'half_day' : 'full_day';
        } else {
          _dayType = null; // Today: no judgement yet
        }
      });

      // Start or stop the geofence watcher based on session state
      if (activeSessionFound) {
        _autoPunchOutFired =
            false; // reset so a fresh punch-out can trigger auto punch-out
      } else {
        _autoPunchInFired =
            false; // reset so auto punch-in is enabled whenever not in a session
        _autoPunchOutFired = false;
      }
      _startGeofenceWatcher();

      if (mounted) {
        setState(() {
          _isFetchingInitialAttendance = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetching attendance: $e');
      if (mounted) {
        setState(() {
          _isFetchingInitialAttendance = false;
        });
      }
    }
  }

  int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  String _formatTwoDigits(int n) => n.toString().padLeft(2, '0');

  static Future<List<int>?> _compressImageIsolate(List<int> bytes) async {
    try {
      final image = img_lib.decodeImage(Uint8List.fromList(bytes));
      if (image == null) return null;

      img_lib.Image resized = image;
      if (image.width > 720 || image.height > 720) {
        if (image.width > image.height) {
          resized = img_lib.copyResize(image, width: 720);
        } else {
          resized = img_lib.copyResize(image, height: 720);
        }
      }
      return img_lib.encodeJpg(resized, quality: 70);
    } catch (_) {
      return null;
    }
  }

  Future<File> _prepareImageForUpload(File originalFile) async {
    try {
      if (!await originalFile.exists()) return originalFile;
      final length = await originalFile.length();
      // If already compact (< 100 KB), upload directly
      if (length < 100 * 1024) return originalFile;

      final bytes = await originalFile.readAsBytes();
      final compressedBytes = await compute(_compressImageIsolate, bytes);

      if (compressedBytes == null) return originalFile;

      final tempDir = await getTemporaryDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final tempFile = File('${tempDir.path}/opt_selfie_$timestamp.jpg');
      await tempFile.writeAsBytes(compressedBytes);
      return tempFile;
    } catch (_) {
      return originalFile;
    }
  }

  Future<String?> _uploadMedia(File file) async {
    final uploadFile = await _prepareImageForUpload(file);
    if (!await uploadFile.exists()) return null;

    final token = await _readTokenWithPrefsFallback();
    if (token == null) return null;

    final filename = 'selfie_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final urlStr = '${ApiService.baseUrl}/media?prefix=attendance';

    try {
      final request = http.MultipartRequest('POST', Uri.parse(urlStr));
      request.headers['Authorization'] = 'Bearer $token';
      request.fields['alt'] = 'Attendance Selfie';
      request.fields['prefix'] = 'attendance';

      final multipartFile = await http.MultipartFile.fromPath(
        'file',
        uploadFile.path,
        filename: filename,
        contentType: MediaType('image', 'jpeg'),
      );
      request.files.add(multipartFile);

      final response = await request.send();
      final body = await response.stream.bytesToString();
      debugPrint(
        'DEBUG: Selfie upload response status: ${response.statusCode}, body: $body',
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(body);
        final doc = data['doc'] ?? data;
        return doc['id']?.toString();
      } else {
        debugPrint(
          'DEBUG: Selfie upload failed. Status: ${response.statusCode}, Body: $body',
        );
      }
    } catch (e) {
      debugPrint('Upload error: $e');
    }
    return null;
  }

  Future<void> _capturePhoto() async {
    if (_hasActiveSession || _isProcessingPunch) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You are already punched in.')),
      );
      return;
    }

    final cameras = await availableCameras();
    if (cameras.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No camera found')));
      return;
    }

    final XFile? capturedFile = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CameraPage(cameras: cameras, isFaceCapture: true),
      ),
    );

    if (capturedFile != null) {
      setState(() {
        _capturedPunchInPhoto = File(capturedFile.path);
      });
      await _submitPunchIn(isAuto: true);
    }
  }

  Future<void> _submitPunchIn({bool isAuto = false}) async {
    if (_capturedPunchInPhoto == null ||
        _hasActiveSession ||
        _isProcessingPunch)
      return;

    setState(() {
      _isProcessingPunch = true;
    });

    final role = (_employeeRole ?? await _storage.read(key: 'userRole'))?.toLowerCase();
    final isWatcher = role == 'watcher';

    // GPS Geofence Check (bypassed for watcher working from home).
    // We use checkLocationAndGeofence() directly so we can reuse the
    // already-fetched Position in _punchIn — avoiding a second GPS call
    // that would race against the selfie upload timeout.
    Position? geofencePosition;
    String? geofenceBranchId;
    if (!isWatcher) {
      if (!mounted) return;
      final prefs = await SharedPreferences.getInstance();
      final geo = await GeofenceUtil.checkLocationAndGeofence();
      if (!geo.isInside && mounted) {
        // Show the same error message that isInsideAnyBranch would show
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(geo.errorMessage ?? 'Not inside branch geofence area.')),
        );
        setState(() => _isProcessingPunch = false);
        return; // Block punch in if not inside branch circle
      }
      geofencePosition = geo.position;
      geofenceBranchId = geo.branchId ?? prefs.getString('userBranchId');
      if (geo.branchName != null && geo.branchName!.isNotEmpty) {
        await prefs.setString('lastGpsBranchName', geo.branchName!);
        await prefs.setString('branchName', geo.branchName!);
        await prefs.setString('userBranchName', geo.branchName!);
        await _storage.write(key: 'userBranchName', value: geo.branchName!);
        if (geo.branchId != null && geo.branchId!.isNotEmpty) {
          await prefs.setString('branchId', geo.branchId!);
          await _storage.write(key: 'userBranchId', value: geo.branchId!);
        }
        if (mounted) {
          setState(() {
            _gpsBranchName = geo.branchName;
            _branchName = geo.branchName;
            _loginBranchName = geo.branchName;
            if (_kitchenName != null &&
                !_kitchenName!.toLowerCase().contains(geo.branchName!.toLowerCase())) {
              _kitchenName = null;
            }
          });
        }
      }
    }

    // If we didn't get a position from the geofence check (watcher role or
    // position was null), try to get one now before the upload starts.
    if (geofencePosition == null) {
      try {
        geofencePosition = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
          ),
        ).timeout(const Duration(seconds: 5));
      } catch (e) {
        debugPrint('_submitPunchIn pre-upload location error: $e');
      }
    }

    try {
      final mediaId = await _uploadMedia(_capturedPunchInPhoto!);
      if (mediaId != null) {
        await _punchIn(mediaId, isAuto: isAuto, position: geofencePosition, branchId: geofenceBranchId);
        if (mounted) {
          setState(() {
            _capturedPunchInPhoto = null;
          });
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to upload selfie.')),
          );
        }
      }
    } catch (e) {
      debugPrint('Submit Punch In Error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isProcessingPunch = false;
        });
      }
    }
  }

  Future<void> _punchIn(String mediaId, {bool isAuto = false, Position? position, String? branchId}) async {
    final token = await _readTokenWithPrefsFallback();
    final userId = await _readUserIdWithPrefsFallback();
    if (token == null || userId == null) return;

    // Use the position that was already fetched during the geofence check.
    // If it wasn't provided (e.g. called from an auto-punch path), fall back
    // to a fresh GPS request.
    if (position == null) {
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
          ),
        ).timeout(const Duration(seconds: 5));
      } catch (e) {
        debugPrint('PunchIn location error: $e');
      }
    }

    final now = DateTime.now();
    final newActivity = {
      'type': 'session',
      'punchIn': now.toUtc().toIso8601String(),
      'status': 'active',
      'capturedImage': mediaId,
      'punchInType': isAuto ? 'auto' : 'manual',
      if (position != null) 'latitude': position.latitude,
      if (position != null) 'longitude': position.longitude,
      if (position != null) 'accuracy': position.accuracy,
    };

    try {
      if (_attendanceDocId != null) {
        final updatedActivities = List.from(_rawActivities)..add(newActivity);
        final url = '${ApiService.baseUrl}/attendance/$_attendanceDocId';
        final response = await http.patch(
          Uri.parse(url),
          headers: token.isNotEmpty
              ? {
                  'Authorization': 'Bearer $token',
                  'Content-Type': 'application/json',
                }
              : {},
          body: jsonEncode({'activities': updatedActivities}),
        );
        if (response.statusCode == 200) {
          await _handlePunchInSuccess(now, mediaId);
        }
      } else {
        final localMidnight = DateTime(now.year, now.month, now.day);
        final dateString = DateFormat('yyyy-MM-dd').format(localMidnight);

        final url = '${ApiService.baseUrl}/attendance';
        final response = await http.post(
          Uri.parse(url),
          headers: token.isNotEmpty
              ? {
                  'Authorization': 'Bearer $token',
                  'Content-Type': 'application/json',
                }
              : {},
          body: jsonEncode({
            'user': userId,
            'date': localMidnight.toUtc().toIso8601String(),
            'dateString': dateString,
            'activities': [newActivity],
            if (branchId != null) 'loginBranch': branchId,
          }),
        );
        if (response.statusCode == 200 || response.statusCode == 201) {
          await _handlePunchInSuccess(now, mediaId);
        }
      }
    } catch (e) {
      debugPrint('Punch In Error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isProcessingPunch = false;
        });
      }
    }
  }

  Future<void> _handlePunchInSuccess(DateTime now, String mediaId) async {
    if (widget.isLockedForAttendance && mounted) {
      setState(() {
        _hasActiveSession = true;
        _isProcessingPunch = false;
        _isTransitioningToCompleted = true;
      });
    } else if (mounted) {
      setState(() {
        _hasActiveSession = true;
        _isProcessingPunch = false;
      });
    }

    await AttendanceManager.setPunchedInState(
      true,
      punchInTime: now.toIso8601String(),
    );
    _lastPunchOutType = null;
    await _storage.delete(key: 'lastPunchOutType');

    if (widget.isLockedForAttendance) {
      await _fetchAttendance();
      if (!mounted) return;
      ScaffoldMessenger.of(context).clearSnackBars();
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => AttendanceCompletedPage(
            employeeName: _employeeName ?? 'Team Member',
            employeeRole: _employeeRole ?? '',
            branchName: _loginBranchName ?? _branchName ?? 'Branch',
            punchInTime: now,
            attendanceId: _attendanceDocId,
            punchInMediaId: mediaId,
            needsStartWork: _workStatus == 'not_started',
          ),
        ),
      );
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Successfully punched in! All sections are now unlocked.',
            ),
          ),
        );
      }
      unawaited(Future.wait([
        _fetchEmployeeProfile(),
        _fetchAttendance(),
        _fetchDailyTasks(),
        _fetchReportCard(),
      ]));
    }
  }

  // ── Geofence watcher ────────────────────────────────────────────────────────

  void _startGeofenceWatcher() async {
    _geofenceTimer?.cancel();
    _geofenceTimer = null;

    final role = (_employeeRole ?? await _storage.read(key: 'userRole'))?.toLowerCase();
    if (role == 'watcher') {
      debugPrint('Geofence watcher skipped for watcher role');
      return;
    }

    // Check IMMEDIATELY on start / refresh. Continuous tracking handled by AttendanceManager stream.
    _checkGeofence();
  }

  Future<void> _checkGeofence() async {
    if (!mounted || _isProcessingPunch) return;
    await AttendanceManager.instance.checkNow();
    try {
      final prefs = await SharedPreferences.getInstance();
      final geo = await GeofenceUtil.checkLocationAndGeofence();
      if (geo.branchName != null && geo.branchName!.isNotEmpty) {
        await prefs.setString('lastGpsBranchName', geo.branchName!);
        if (geo.isInside) {
          await prefs.setString('branchName', geo.branchName!);
          await prefs.setString('userBranchName', geo.branchName!);
          await _storage.write(key: 'userBranchName', value: geo.branchName!);
          if (geo.branchId != null && geo.branchId!.isNotEmpty) {
            await prefs.setString('branchId', geo.branchId!);
            await _storage.write(key: 'userBranchId', value: geo.branchId!);
          }
          if (mounted) {
            setState(() {
              _gpsBranchName = geo.branchName;
              _branchName = geo.branchName;
              _loginBranchName = geo.branchName;
              if (_kitchenName != null &&
                  !_kitchenName!.toLowerCase().contains(geo.branchName!.toLowerCase())) {
                _kitchenName = null;
              }
            });
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _autoPunchInWithoutSelfie({Position? position, String? branchId}) async {
    if (_hasActiveSession || _isProcessingPunch) return;

    setState(() {
      _isProcessingPunch = true;
    });

    final token = await _readTokenWithPrefsFallback();
    final userId = await _readUserIdWithPrefsFallback();
    if (token == null || userId == null) {
      setState(() => _isProcessingPunch = false);
      return;
    }

    if (position == null) {
      try {
        position = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
          ),
        ).timeout(const Duration(seconds: 5));
      } catch (e) {
        debugPrint('AutoPunchIn location error: $e');
        try {
          position = await Geolocator.getLastKnownPosition();
        } catch (_) {}
      }
    }

    final now = DateTime.now();
    final newActivity = {
      'type': 'session',
      'punchIn': now.toUtc().toIso8601String(),
      'status': 'active',
      'capturedImage': null,
      'punchInType': 'auto',
      if (position != null) 'latitude': position.latitude,
      if (position != null) 'longitude': position.longitude,
    };

    try {
      if (_attendanceDocId != null) {
        final updatedActivities = List.from(_rawActivities)..add(newActivity);
        final url = '${ApiService.baseUrl}/attendance/$_attendanceDocId';
        final response = await http.patch(
          Uri.parse(url),
          headers: token.isNotEmpty
              ? {
                  'Authorization': 'Bearer $token',
                  'Content-Type': 'application/json',
                }
              : {},
          body: jsonEncode({'activities': updatedActivities}),
        );
        debugPrint(
          'AutoPunchIn PATCH response: ${response.statusCode} -> ${response.body}',
        );
        if (response.statusCode == 200) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Row(
                  children: [
                    Icon(Icons.bolt, color: Colors.amber),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Auto punched in! Please add your selfie photo.',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                backgroundColor: Colors.blue[800],
                duration: const Duration(seconds: 5),
              ),
            );
          }
          await _fetchEmployeeProfile();
          await _fetchAttendance();
          await _fetchDailyTasks();
          _lastPunchOutType = null;
        } else {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Auto punch-in rejected by server (${response.statusCode}): ${response.body}',
                ),
                backgroundColor: Colors.red[800],
                duration: const Duration(seconds: 5),
              ),
            );
          }
        }
      } else {
        final localMidnight = DateTime(now.year, now.month, now.day);
        final dateString = DateFormat('yyyy-MM-dd').format(localMidnight);

        final url = '${ApiService.baseUrl}/attendance';
        final response = await http.post(
          Uri.parse(url),
          headers: token.isNotEmpty
              ? {
                  'Authorization': 'Bearer $token',
                  'Content-Type': 'application/json',
                }
              : {},
          body: jsonEncode({
            'user': userId,
            'date': localMidnight.toUtc().toIso8601String(),
            'dateString': dateString,
            'activities': [newActivity],
            if (branchId != null) 'loginBranch': branchId,
          }),
        );
        debugPrint(
          'AutoPunchIn POST response: ${response.statusCode} -> ${response.body}',
        );
        if (response.statusCode == 200 || response.statusCode == 201) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Row(
                  children: [
                    Icon(Icons.bolt, color: Colors.amber),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Auto punched in! Please add your selfie photo.',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                backgroundColor: Colors.blue[800],
                duration: const Duration(seconds: 5),
              ),
            );
          }
          await _fetchEmployeeProfile();
          await _fetchAttendance();
          await _fetchDailyTasks();
          _lastPunchOutType = null;
        } else {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Auto punch-in rejected by server (${response.statusCode}): ${response.body}',
                ),
                backgroundColor: Colors.red[800],
                duration: const Duration(seconds: 5),
              ),
            );
          }
        }
      }
    } catch (e) {
      debugPrint('Auto punch in error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isProcessingPunch = false;
        });
      }
    }
  }

  Future<void> _attachSelfieToActiveSession() async {
    if (_isProcessingPunch) return;

    final cameras = await availableCameras();
    if (cameras.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No camera found')));
      return;
    }

    final XFile? capturedFile = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CameraPage(cameras: cameras, isFaceCapture: true),
      ),
    );

    if (capturedFile == null) return;

    final photoFile = File(capturedFile.path);
    setState(() {
      _capturedPunchInPhoto = photoFile;
      _isProcessingPunch = true;
    });

    try {
      final mediaId = await _uploadMedia(photoFile);
      if (mediaId == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to upload selfie photo.')),
          );
        }
        return;
      }

      final token = await _readTokenWithPrefsFallback();
      if (token == null || _attendanceDocId == null) return;

      final updatedActivities = List.from(_rawActivities);
      for (var i = updatedActivities.length - 1; i >= 0; i--) {
        final activity = updatedActivities[i];
        if (activity is Map &&
            activity['type'] == 'session' &&
            activity['status'] == 'active') {
          activity['capturedImage'] = mediaId;
          break;
        }
      }

      final url = '${ApiService.baseUrl}/attendance/$_attendanceDocId';
      final response = await http.patch(
        Uri.parse(url),
        headers: token.isNotEmpty
            ? {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              }
            : {},
        body: jsonEncode({'activities': updatedActivities}),
      );

      if (response.statusCode == 200) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Selfie attached successfully! You can now punch out when done.',
              ),
              backgroundColor: Colors.green,
              duration: Duration(seconds: 4),
            ),
          );
        }
        await _fetchAttendance();
        AttendanceManager.instance.checkNow();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Failed to update attendance: ${response.statusCode}',
              ),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Error attaching selfie: $e');
    } finally {
      if (mounted) {
        setState(() => _isProcessingPunch = false);
      }
    }
  }

  Future<void> _autoCaptureAndPunchIn() async {
    if (_hasActiveSession || _isProcessingPunch) return;

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.location_on, color: Colors.white),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Inside branch! Please take a selfie to complete punch-in.',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          backgroundColor: Colors.green[700],
          duration: const Duration(seconds: 4),
        ),
      );
    }

    final cameras = await availableCameras();
    if (cameras.isEmpty) {
      _autoPunchInFired = false;
      return;
    }

    if (!mounted) return;
    final XFile? capturedFile = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CameraPage(cameras: cameras, isFaceCapture: true),
      ),
    );

    if (capturedFile != null) {
      setState(() {
        _capturedPunchInPhoto = File(capturedFile.path);
      });
      await _submitPunchIn(isAuto: true);
    } else {
      // User cancelled camera without taking photo: allow re-trigger
      _autoPunchInFired = false;
    }
  }

  void _stopGeofenceWatcher() {
    _geofenceTimer?.cancel();
    _geofenceTimer = null;
  }

  /// Identical to _punchOut() but stamps punchOutType:'auto' and shows a
  /// different banner explaining the reason.
  Future<void> _autoPunchOut() async {
    if (!_hasActiveSession || _attendanceDocId == null || _isProcessingPunch)
      return;

    setState(() => _isProcessingPunch = true);

    final token = await _readTokenWithPrefsFallback();
    if (token == null) {
      setState(() => _isProcessingPunch = false);
      return;
    }

    try {
      final updatedActivities = List.from(_rawActivities);

      for (var i = updatedActivities.length - 1; i >= 0; i--) {
        final activity = updatedActivities[i];
        if (activity['type'] == 'session' && activity['status'] == 'active') {
          final punchInTime = DateTime.parse(activity['punchIn']);
          final punchOutTime = DateTime.now();
          final durationSecs = punchOutTime.difference(punchInTime).inSeconds;

          activity['punchOut'] = punchOutTime.toUtc().toIso8601String();
          activity['status'] = 'closed';
          activity['durationSeconds'] = durationSecs;
          activity['punchOutType'] =
              'auto'; // ← marks this as geofence-triggered
          break;
        }
      }

      final url = '${ApiService.baseUrl}/attendance/$_attendanceDocId';
      final response = await http.patch(
        Uri.parse(url),
        headers: token.isNotEmpty
            ? {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              }
            : {},
        body: jsonEncode({'activities': updatedActivities}),
      );

      if (response.statusCode == 200) {
        _lastPunchOutType = 'auto';
        _autoPunchInFired = false;
        _stopGeofenceWatcher();
        await _fetchEmployeeProfile();
        await _fetchAttendance();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Row(
                children: [
                  Icon(Icons.location_off, color: Colors.white),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Auto punched out — you left the branch area.',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              backgroundColor: Colors.orange[800],
              duration: const Duration(seconds: 5),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Auto Punch Out Error: $e');
      _autoPunchOutFired = false; // allow retry on next tick if network failed
    } finally {
      if (mounted) setState(() => _isProcessingPunch = false);
    }
  }

  // ── Manual Punch Out ────────────────────────────────────────────────────────

  Future<void> _punchOut() async {
    if (!_hasActiveSession || _attendanceDocId == null || _isProcessingPunch)
      return;

    if (!_activeSessionHasPhoto) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.red, size: 28),
              SizedBox(width: 8),
              Text('Photo Required'),
            ],
          ),
          content: const Text(
            'You cannot punch out yet! Please add your selfie photo to complete today\'s attendance first.',
            style: TextStyle(fontSize: 15),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                Navigator.pop(ctx);
                _attachSelfieToActiveSession();
              },
              icon: const Icon(Icons.camera_alt, size: 18),
              label: const Text('Add Photo Now'),
            ),
          ],
        ),
      );
      return;
    }

    setState(() {
      _isProcessingPunch = true;
    });

    // Enforce completion of all pending non-random "before_punch_out" tasks before manual punch out
    try {
      final tasksRes = await ApiService.instance.fetchMyDailyTasks();
      if (tasksRes['success'] == true && tasksRes['tasks'] is List) {
        final rawTasks = List<Map<String, dynamic>>.from(
          (tasksRes['tasks'] as List).map(
            (e) => Map<String, dynamic>.from(e as Map),
          ),
        );
        final punchOutTasks = rawTasks
            .where(
              (t) =>
                  (t['frequency']?.toString() ?? '').toLowerCase().trim() !=
                      'random' &&
                  (t['taskTiming']?.toString() ?? 'after_punch_in')
                          .toLowerCase()
                          .trim() ==
                      'before_punch_out',
            )
            .toList();

        final pendingTasks = punchOutTasks.where((t) {
          final status = t['status']?.toString().toLowerCase().trim();
          final hasStatus = status != null && status.isNotEmpty;
          final completedFlag = t['completed'] == true;
          return !hasStatus && !completedFlag;
        }).toList();

        if (pendingTasks.isNotEmpty) {
          if (mounted) {
            setState(() {
              _isProcessingPunch = false;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'You have ${pendingTasks.length} punch-out task(s)! Complete them first, then tap Punch Out again.',
                ),
                backgroundColor: const Color(0xFFEA580C),
                duration: const Duration(seconds: 4),
              ),
            );
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => BeforePunchOutTasksPage(
                  employeeName: _employeeName ?? 'Team Member',
                  employeeRole: _employeeRole ?? '',
                  attendanceId: _attendanceDocId,
                ),
              ),
            );
            await _fetchAttendance();
            await _fetchDailyTasks();
          }
          return;
        }
      }
    } catch (e) {
      debugPrint('Error checking pending tasks before punch out: $e');
    }

    final token = await _readTokenWithPrefsFallback();
    if (token == null) {
      if (mounted) {
        setState(() {
          _isProcessingPunch = false;
        });
      }
      return;
    }

    try {
      final updatedActivities = List.from(_rawActivities);

      for (var i = updatedActivities.length - 1; i >= 0; i--) {
        final activity = updatedActivities[i];
        if (activity['type'] == 'session' && activity['status'] == 'active') {
          final punchInTime = DateTime.parse(activity['punchIn']);
          final punchOutTime = DateTime.now();
          final durationSecs = punchOutTime.difference(punchInTime).inSeconds;

          activity['punchOut'] = punchOutTime.toUtc().toIso8601String();
          activity['status'] = 'closed';
          activity['durationSeconds'] = durationSecs;
          activity['punchOutType'] = 'manual'; // ← employee tapped the button
          break;
        }
      }

      final url = '${ApiService.baseUrl}/attendance/$_attendanceDocId';
      final response = await http.patch(
        Uri.parse(url),
        headers: token.isNotEmpty
            ? {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              }
            : {},
        body: jsonEncode({'activities': updatedActivities}),
      );

      if (response.statusCode == 200) {
        if (_workStatus != 'completed') {
          try {
            final cwRes = await ApiService.instance.completeWork(
              attendanceId: _attendanceDocId,
            );
            if (cwRes['success'] == true && mounted) {
              setState(() {
                _workStatus = 'completed';
                _workCompletedTime = DateTime.now();
              });
            }
          } catch (cwErr) {
            debugPrint('completeWork after punch-out error: $cwErr');
          }
        }
        if (mounted) {
          setState(() {
            _hasActiveSession = false;
            _isProcessingPunch = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('All tasks verified & successfully punched out!'),
            ),
          );
        }
        unawaited(AttendanceManager.setPunchedInState(false));
        _autoPunchInFired = false;
        _lastPunchOutType = 'manual';
        unawaited(_storage.write(key: 'lastPunchOutType', value: 'manual'));
        unawaited(Future.wait([
          _fetchEmployeeProfile(),
          _fetchAttendance(),
          _fetchDailyTasks(),
        ]));
      }
    } catch (e) {
      debugPrint('Punch Out Error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isProcessingPunch = false;
        });
      }
    }
  }

  Future<void> _confirmLogout() async {
    if (_isLoggingOut || !mounted) return;
    final shouldLogout = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Logout'),
          content: const Text('Do you want to logout from this device?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.red[600],
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Logout'),
            ),
          ],
        );
      },
    );

    if (shouldLogout == true) {
      await _logout();
    }
  }

  Future<void> _logout() async {
    setState(() {
      _isLoggingOut = true;
    });

    try {
      AttendanceManager.instance.stopForegroundWatcher();
      await _storage.deleteAll();
      final prefs = await SharedPreferences.getInstance();
      try {
        await Provider.of<CartProvider>(
          context,
          listen: false,
        ).clearAllDrafts(notify: false);
      } catch (_) {}
      await clearSessionPreservingFavorites(prefs);
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (context) => const LoginPage()),
          (route) => false,
        );
      }
    } catch (e) {
      debugPrint('Logout Error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Logout failed. Please try again.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoggingOut = false;
        });
      }
    }
  }

  void _openEmployeeSettingsPage() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const EmployeeSettingsPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLockedForAttendance) {
      if (!_hasActiveSession ||
          _isProcessingPunch ||
          _isTransitioningToCompleted) {
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            ScaffoldMessenger.of(context).clearSnackBars();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Please punch in attendance to start your work.',
                ),
                backgroundColor: Colors.black87,
                behavior: SnackBarBehavior.floating,
              ),
            );
          },
          child: _buildLockedAttendanceOnlyScaffold(),
        );
      }

      return AttendanceCompletedPage(
        employeeName: _employeeName ?? 'Team Member',
        employeeRole: _employeeRole ?? '',
        branchName: _loginBranchName ?? _branchName ?? 'Branch',
        punchInTime: DateTime.now(),
        attendanceId: _attendanceDocId,
        needsStartWork: _workStatus == 'not_started',
      );
    }

    return CommonScaffold(
      title: 'Profile',
      pageType: PageType.employee,
      appBarActions: [
        IconButton(
          icon: const Icon(Icons.refresh_rounded),
          tooltip: 'Refresh',
          onPressed: () async {
            await _fetchEmployeeProfile();
            await _fetchAttendance();
            await _fetchDailyTasks();
            await _fetchReportCard();
            _autoPunchInFired = false;
            await _checkGeofence();
          },
        ),
        IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: 'Settings',
          onPressed: _openEmployeeSettingsPage,
        ),
      ],
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: AttendanceFlowTheme.pageGradient,
        child: AnimatedCrossFade(
          duration: const Duration(milliseconds: 250),
          crossFadeState: _profileLoading
              ? CrossFadeState.showFirst
              : CrossFadeState.showSecond,
          firstChild: const Center(
            child: CircularProgressIndicator(
              color: AttendanceFlowTheme.pinkGlow,
            ),
          ),
          secondChild: RefreshIndicator(
            color: AttendanceFlowTheme.pinkGlow,
            onRefresh: () async {
              await _fetchEmployeeProfile();
              await _fetchAttendance();
              await _fetchDailyTasks();
              await _fetchReportCard();
              _autoPunchInFired = false;
              await _checkGeofence();
            },
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: Column(
                children: [
                  _buildPurpleTopHeader(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                    child: Column(
                      children: [
                        _buildLivePerformanceCard(),
                        const SizedBox(height: 14),
                        _buildSquareGrid(),
                        const SizedBox(height: 14),
                        _buildPunchAndLogoutSection(),
                        _buildRoutineTasksSection(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  int? _parseShiftDurationSeconds(Map<String, dynamic> emp) {
    final rawHours = emp['workingHours'];
    final numHours = rawHours is num
        ? rawHours.toDouble()
        : double.tryParse(rawHours?.toString() ?? '');
    if (numHours != null && numHours > 0) {
      return (numHours * 3600).round();
    }

    int? parseTimeMinutes(dynamic raw) {
      if (raw == null) return null;
      final normalized = raw.toString().trim().replaceAll('_', ':');
      final parts = normalized.split(':');
      if (parts.length < 2) return null;
      final h = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (h == null || m == null) return null;
      return (h * 60) + m;
    }

    final inMins = parseTimeMinutes(emp['loginTime']);
    final outMins = parseTimeMinutes(emp['logoutTime']);
    if (inMins != null && outMins != null) {
      var diffMins = outMins - inMins;
      if (diffMins <= 0) {
        diffMins += 24 * 60; // Overnight shift
      }
      return diffMins * 60;
    }
    return null;
  }

  Widget _buildPurpleTopHeader() {
    final shiftTarget = _shiftTargetDuration;
    final bool hasShiftTarget = shiftTarget != null && shiftTarget > Duration.zero;
    final bool isOvertime = hasShiftTarget && _workDuration >= shiftTarget;
    final Duration displayDuration = !hasShiftTarget
        ? _workDuration
        : (isOvertime ? (_workDuration - shiftTarget) : (shiftTarget - _workDuration));

    final hours = _formatTwoDigits(displayDuration.inHours);
    final minutes = _formatTwoDigits(displayDuration.inMinutes % 60);
    final seconds = _formatTwoDigits(displayDuration.inSeconds % 60);
    final timerText = isOvertime ? '+$hours:$minutes:$seconds' : '$hours:$minutes:$seconds';
    final timerLabel = !hasShiftTarget
        ? 'WORKED'
        : (isOvertime ? 'OVERTIME' : 'SHIFT LEFT');
    final Color timerColor = isOvertime ? const Color(0xFFFDE047) : Colors.white;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 2),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFF6A118E),
            Color(0xFFD90479),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.62),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.42),
            blurRadius: 16,
            offset: const Offset(0, 7),
          ),
          BoxShadow(
            color: AttendanceFlowTheme.pinkGlow.withValues(alpha: 0.42),
            blurRadius: 18,
            spreadRadius: 1,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          GestureDetector(
            onTap: _hasActiveSession
                ? (!_activeSessionHasPhoto
                      ? _attachSelfieToActiveSession
                      : null)
                : _capturePhoto,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _hasActiveSession
                          ? (_activeSessionHasPhoto
                                ? const Color(0xFF10B981)
                                : const Color(0xFFEF4444))
                          : Colors.white.withValues(alpha: 0.85),
                      width: 2.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.15),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _capturedPunchInPhoto != null
                        ? Image.file(_capturedPunchInPhoto!, fit: BoxFit.cover)
                        : (_employeePhotoUrl != null &&
                                _employeePhotoUrl!.isNotEmpty
                            ? Image.network(
                                _employeePhotoUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  color: Colors.white24,
                                  child: const Icon(
                                    Icons.person,
                                    color: Colors.white,
                                    size: 26,
                                  ),
                                ),
                              )
                            : Container(
                                color: Colors.white24,
                                child: const Icon(
                                  Icons.person,
                                  color: Colors.white,
                                  size: 26,
                                ),
                              )),
                  ),
                ),
                Positioned(
                  bottom: -2,
                  right: -2,
                  child: Container(
                    padding: const EdgeInsets.all(3.5),
                    decoration: BoxDecoration(
                      color: _hasActiveSession && !_activeSessionHasPhoto
                          ? const Color(0xFFEF4444)
                          : const Color(0xFF2563EB),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.2),
                    ),
                    child: Icon(
                      _hasActiveSession && !_activeSessionHasPhoto
                          ? Icons.add_a_photo
                          : Icons.camera_alt,
                      color: Colors.white,
                      size: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _getGreeting(),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  _employeeName ?? 'User',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  _getRoleAndBranchSubtitle(),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.8),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.34),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isOvertime
                    ? const Color(0xFFFDE047).withValues(alpha: 0.75)
                    : Colors.white.withValues(alpha: 0.55),
                width: 1.2,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7.5,
                      height: 7.5,
                      decoration: BoxDecoration(
                        color: _hasActiveSession
                            ? (isOvertime
                                  ? const Color(0xFFFDE047)
                                  : const Color(0xFF4ADE80))
                            : const Color(0xFF94A3B8),
                        shape: BoxShape.circle,
                        boxShadow: _hasActiveSession
                            ? [
                                BoxShadow(
                                  color: (isOvertime
                                          ? const Color(0xFFFDE047)
                                          : const Color(0xFF4ADE80))
                                      .withValues(alpha: 0.65),
                                  blurRadius: 5,
                                  spreadRadius: 1.2,
                                ),
                              ]
                            : null,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      timerText,
                      style: TextStyle(
                        color: timerColor,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  timerLabel,
                  style: TextStyle(
                    color: isOvertime
                        ? const Color(0xFFFDE047)
                        : Colors.white.withValues(alpha: 0.78),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLivePerformanceCard() {
    final overallScore = (_reportCardData?['overallScore'] ?? 0) as num;
    final rules = _reportCardData?['rules'] as List<dynamic>? ?? [];
    final totalMax = _reportCardData?['totalMaxMarks'] != null
        ? (_reportCardData!['totalMaxMarks'] as num)
        : (rules.isNotEmpty
            ? rules.fold<num>(
                0,
                (sum, r) =>
                    sum + ((r is Map ? r['maxMarks'] : 100) as num? ?? 100),
              )
            : 1000);
    final totalScore = _reportCardData?['totalScore'] != null
        ? (_reportCardData!['totalScore'] as num)
        : (rules.isNotEmpty
            ? rules.fold<num>(
                0,
                (sum, r) => sum + ((r is Map ? r['score'] : 0) as num? ?? 0),
              )
            : ((overallScore / 100) * totalMax).round());

    final double percentage = totalMax > 0 ? (totalScore / totalMax) : 0.0;
    final double progress = percentage.clamp(0.0, 1.0);
    final scoreStr = totalScore % 1 == 0
        ? totalScore.toInt().toString()
        : totalScore.toStringAsFixed(1);
    final totalMaxStr = totalMax % 1 == 0
        ? totalMax.toInt().toString()
        : totalMax.toStringAsFixed(0);

    String statusTag;
    Color statusColor;
    if (percentage >= 0.85) {
      statusTag = 'EXCELLENT';
      statusColor = const Color(0xFF10B981);
    } else if (percentage >= 0.70) {
      statusTag = 'TARGET MET';
      statusColor = const Color(0xFF10B981);
    } else if (percentage >= 0.50) {
      statusTag = 'GOOD';
      statusColor = const Color(0xFF10B981);
    } else if (percentage >= 0.35) {
      statusTag = 'AVERAGE';
      statusColor = const Color(0xFFF59E0B);
    } else {
      statusTag = 'NEEDS FOCUS';
      statusColor = const Color(0xFFEF4444);
    }

    final todayChange = _reportCardData?['todayChange']?.toString() ??
        '+${(totalScore * 0.05).round() > 0 ? (totalScore * 0.05).round() : 10}';
    final weekChange = _reportCardData?['weekChange']?.toString() ??
        '+${(totalScore * 0.15).round() > 0 ? (totalScore * 0.15).round() : 34}';
    final monthChange = _reportCardData?['monthChange']?.toString() ??
        '+${(totalScore * 0.25).round() > 0 ? (totalScore * 0.25).round() : 63}';

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE6DAFA), Color(0xFFD3C0F2)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFC0A5EE), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.32),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
          BoxShadow(
            color: AttendanceFlowTheme.pinkGlow.withValues(alpha: 0.14),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => const RankCardPage(),
              ),
            ).then((_) => _fetchReportCard());
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const SizedBox(width: 20),
                    const Text(
                      'LIVE PERFORMANCE SCORE',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1E293B),
                        letterSpacing: 0.6,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(
                        color: Color(0xFFF1F5F9),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 10,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: 210,
                  height: 145,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CustomPaint(
                        size: const Size(210, 145),
                        painter: _PerformanceSpeedometerGauge(
                          progress: progress,
                        ),
                      ),
                      Positioned(
                        top: 30,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              scoreStr,
                              style: const TextStyle(
                                fontSize: 36,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF1E293B),
                                height: 1.0,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '/$totalMaxStr',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF64748B),
                                height: 1.0,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Text(
                                statusTag,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                  color: statusColor,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildMiniStatBox(
                          label: "Today's Change",
                          value: todayChange.startsWith('+')
                              ? todayChange
                              : '+$todayChange',
                          color: const Color(0xFF10B981),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _buildMiniStatBox(
                          label: 'This Week',
                          value: weekChange.startsWith('+')
                              ? weekChange
                              : '+$weekChange',
                          color: const Color(0xFF10B981),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _buildMiniStatBox(
                          label: 'This Month',
                          value: monthChange.startsWith('+')
                              ? monthChange
                              : '+$monthChange',
                          color: const Color(0xFF10B981),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMiniStatBox({
    required String label,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: Color(0xFF64748B),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSquareGrid() {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _buildSquareGridItem(
                icon: _workStatus == 'completed'
                    ? Icons.check_circle_rounded
                    : (_workStatus == 'in_progress'
                        ? Icons.hourglass_top_rounded
                        : Icons.play_arrow_rounded),
                iconBgColor: _workStatus == 'completed'
                    ? const Color(0xFF2E7D32)
                    : (_workStatus == 'in_progress'
                        ? const Color(0xFFFB8C00)
                        : const Color(0xFF00C853)),
                label: _workStatus == 'completed'
                    ? 'Duty Done'
                    : (_workStatus == 'in_progress' ? 'End Duty' : 'Duty Start'),
                onTap: () {
                  if (_workStatus == 'not_started') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => DutyStartPage(
                          attendanceId: _attendanceDocId,
                          branchName:
                              _loginBranchName ?? _branchName ?? 'Branch',
                          employeePhotoUrl: _employeePhotoUrl,
                          dutyStartPhotoUrl: _dutyStartPhotoUrl,
                          initialSelfie: _capturedPunchInPhoto,
                          hasActiveSession: _hasActiveSession,
                          isAlreadyStarted: false,
                          dutyStartTime: _workStartTime,
                          onPunchInRequired: (photo) async {
                            _capturedPunchInPhoto = photo;
                            await _submitPunchIn(isAuto: false);
                          },
                          onStartDuty: _handleStartWork,
                        ),
                      ),
                    ).then((_) {
                      _fetchAttendance();
                      _fetchDailyTasks();
                    });
                  } else if (_workStatus == 'in_progress') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => DutyEndPage(
                          attendanceId: _attendanceDocId,
                          branchName:
                              _loginBranchName ?? _branchName ?? 'Branch',
                          employeePhotoUrl: _employeePhotoUrl,
                          dutyCompletePhotoUrl: _dutyCompletePhotoUrl,
                          completedTasks: _dailyTasks
                              .where(
                                (t) =>
                                    (t['frequency']?.toString() ?? '')
                                            .toLowerCase()
                                            .trim() !=
                                        'random' &&
                                    (t['completed'] == true ||
                                        t['status'] == 'completed' ||
                                        t['status'] == 'yes' ||
                                        t['status'] == 'no' ||
                                        t['status'] == 'no_complaint'),
                              )
                              .toList(),
                          onDutyEnded: () async {
                            setState(() {
                              _workStatus = 'completed';
                              _workCompletedTime = DateTime.now();
                            });
                            await _fetchAttendance();
                            await _fetchDailyTasks();
                          },
                        ),
                      ),
                    ).then((_) {
                      _fetchAttendance();
                      _fetchDailyTasks();
                    });
                  } else {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) =>
                            DailyTasksPage(attendanceId: _attendanceDocId),
                      ),
                    ).then((_) {
                      _fetchAttendance();
                      _fetchDailyTasks();
                    });
                  }
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildSquareGridItem(
                icon: Icons.speed_rounded,
                iconBgColor: const Color(0xFF7C3AED),
                label: 'My Score',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const RankCardPage(),
                    ),
                  ).then((_) => _fetchReportCard());
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildSquareGridItem(
                icon: Icons.assignment_turned_in_rounded,
                iconBgColor: const Color(0xFFEA580C),
                label: 'My Tasks',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) =>
                          DailyTasksPage(attendanceId: _attendanceDocId),
                    ),
                  ).then((_) {
                    _fetchAttendance();
                    _fetchDailyTasks();
                  });
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildSquareGridItem(
                icon: Icons.coffee_rounded,
                iconBgColor: const Color(0xFFD97706),
                label: 'Break / Lunch',
                onTap: () => _showActivitiesBottomSheet(context),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildSquareGridItem(
                icon: Icons.calendar_month_rounded,
                iconBgColor: const Color(0xFFE11D48),
                label: 'Attendance',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const AttendanceCalendarPage(),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildSquareGridItem(
                icon: Icons.account_circle_outlined,
                iconBgColor: const Color(0xFF0284C7),
                label: 'My Profile',
                onTap: _showProfileDetailsModal,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSquareGridItem({
    required IconData icon,
    required Color iconBgColor,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFFE6DAFA), Color(0xFFD3C0F2)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFC0A5EE), width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.30),
                blurRadius: 12,
                offset: const Offset(0, 5),
              ),
              BoxShadow(
                color: AttendanceFlowTheme.pinkGlow.withValues(alpha: 0.12),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconBgColor,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: iconBgColor.withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Icon(
                  icon,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF210A3A),
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPunchAndLogoutSection() {
    return Column(
      children: [
        if (_breakDuration > Duration.zero) ...[
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFE0B2),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.orange.withValues(alpha: 0.15),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: Colors.orange[800],
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.coffee, color: Colors.white, size: 18),
                ),
                const SizedBox(width: 14),
                Text(
                  'Total Break  ',
                  style: TextStyle(
                    color: Colors.orange[900],
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const Spacer(),
                Text(
                  '${_formatTwoDigits(_breakDuration.inHours)}h : ${_formatTwoDigits(_breakDuration.inMinutes % 60)}m',
                  style: TextStyle(
                    color: Colors.orange[900],
                    fontWeight: FontWeight.w900,
                    fontSize: 20,
                    letterSpacing: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
        if (!_hasActiveSession) ...[
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFE3F2FD),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF90CAF9)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: const BoxDecoration(
                    color: Color(0xFF1976D2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.my_location,
                    color: Colors.white,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _lastPunchOutType == 'auto'
                            ? 'Auto Punch-In Ready (Auto Punched Out)'
                            : 'Punched Out (Manual)',
                        style: const TextStyle(
                          color: Color(0xFF0D47A1),
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        _lastPunchOutType == 'auto'
                            ? 'Will auto punch-in when you enter branch'
                            : 'Manual punch out active. Use camera to punch in.',
                        style: const TextStyle(
                          color: Color(0xFF1565C0),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1976D2),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed:
                      _isProcessingPunch ? null : () => _checkGeofence(),
                  child: _isProcessingPunch
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Text(
                          'Check Now',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
        if (_hasActiveSession && !_activeSessionHasPhoto) ...[
          GestureDetector(
            onTap: _attachSelfieToActiveSession,
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFEBEE),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.redAccent, width: 1.5),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: const BoxDecoration(
                      color: Colors.red,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Selfie Required for Punch-In',
                          style: TextStyle(
                            color: Colors.red,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Tap here to add selfie. Punch-out is blocked until added.',
                          style: TextStyle(
                            color: Colors.black87,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.camera_alt, color: Colors.red, size: 20),
                ],
              ),
            ),
          ),
        ],
        if (!_hasActiveSession && _capturedPunchInPhoto != null) ...[
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              onPressed:
                  _isProcessingPunch ? null : () => _submitPunchIn(isAuto: false),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00C853),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: _isProcessingPunch
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.login, size: 20),
              label: Text(
                _isProcessingPunch ? 'Punching in...' : 'Punch In',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (_hasActiveSession) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.orange[800],
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed:
                  (_isLoggingOut || _isProcessingPunch) ? null : _punchOut,
              icon: _isProcessingPunch
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : const Icon(Icons.punch_clock, size: 20),
              label: Text(
                _isProcessingPunch ? 'Processing...' : 'Punch Out',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        SizedBox(
          width: double.infinity,
          child: _hasActiveSession
              ? OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFD32F2F),
                    side: const BorderSide(color: Color(0xFFEF5350), width: 1.5),
                    backgroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed:
                      (_isLoggingOut || _isProcessingPunch) ? null : _confirmLogout,
                  icon: _isLoggingOut
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Color(0xFFD32F2F),
                            ),
                          ),
                        )
                      : const Icon(Icons.logout_rounded, size: 20),
                  label: Text(
                    _isLoggingOut ? 'Logging out...' : 'Logout',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              : FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFD32F2F),
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed:
                      (_isLoggingOut || _isProcessingPunch) ? null : _confirmLogout,
                  icon: _isLoggingOut
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Colors.white,
                            ),
                          ),
                        )
                      : const Icon(Icons.logout_rounded, size: 20),
                  label: Text(
                    _isLoggingOut ? 'Logging out...' : 'Logout',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  void _showProfileDetailsModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFE6DAFA), Color(0xFFD3C0F2)],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 20),
              CircleAvatar(
                radius: 40,
                backgroundColor: const Color(0xFF5B36AC).withValues(alpha: 0.1),
                backgroundImage: _capturedPunchInPhoto != null
                    ? FileImage(_capturedPunchInPhoto!) as ImageProvider
                    : (_employeePhotoUrl != null &&
                            _employeePhotoUrl!.isNotEmpty
                        ? NetworkImage(_employeePhotoUrl!)
                        : null),
                child: _capturedPunchInPhoto == null &&
                        (_employeePhotoUrl == null || _employeePhotoUrl!.isEmpty)
                    ? const Icon(
                        Icons.person,
                        size: 40,
                        color: Color(0xFF5B36AC),
                      )
                    : null,
              ),
              const SizedBox(height: 12),
              Text(
                _employeeName ?? 'Staff Member',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF1E293B),
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF5B36AC).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  (_employeeRole ?? 'Staff').toUpperCase(),
                  style: const TextStyle(
                    color: Color(0xFF5B36AC),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              _buildProfileInfoTile(
                Icons.badge_outlined,
                'Employee ID',
                _employeeId ?? '-',
              ),
              _buildProfileInfoTile(
                Icons.store_outlined,
                'Branch',
                _effectiveBranch() ?? '-',
              ),
              if (_managerCompanyNames.isNotEmpty)
                _buildProfileInfoTile(
                  Icons.business_outlined,
                  'Companies',
                  _managerCompanyNames.join(' • '),
                ),
              if (_kitchenName != null && _kitchenName!.isNotEmpty)
                _buildProfileInfoTile(
                  Icons.restaurant_outlined,
                  'Kitchen',
                  _kitchenName!,
                ),
              if (_chefCategoryNames.isNotEmpty)
                _buildProfileInfoTile(
                  Icons.category_outlined,
                  'Assigned Categories',
                  _chefCategoryNames.join(' • '),
                ),
              if (_employeePhone != null && _employeePhone!.isNotEmpty)
                _buildProfileInfoTile(
                  Icons.phone_outlined,
                  'Phone',
                  _employeePhone!,
                ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF5B36AC),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text(
                    'Close',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildProfileInfoTile(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFD0BEF2),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: const Color(0xFF3E196B)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF5B4378),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF210A3A),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showActivitiesBottomSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.7,
          decoration: const BoxDecoration(
            color: Color(0xFFF8F9FA),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              Container(
                margin: const EdgeInsets.only(top: 10, bottom: 20),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 24),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Your Activity',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 8,
                  ),
                  children: [
                    if (_activities.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Center(
                          child: Text(
                            'No activity for today',
                            style: TextStyle(color: Colors.black54),
                          ),
                        ),
                      ),
                    ..._activities.map((activity) {
                      if (activity['type'] == 'break') {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: activity['color'] as Color,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Center(
                            child: Text(
                              activity['title']?.toString() ?? '',
                              style: TextStyle(
                                color:
                                    (activity['textColor'] as Color?) ??
                                    Colors.orange[900],
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        );
                      }
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.grey[200]!),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.03),
                              blurRadius: 10,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: IntrinsicHeight(
                          child: Row(
                            children: [
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: Colors.green.withValues(alpha: 0.1),
                                    borderRadius: const BorderRadius.only(
                                      topLeft: Radius.circular(12),
                                      bottomLeft: Radius.circular(12),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.login,
                                            size: 18,
                                            color: Colors.green,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            'Punch In',
                                            style: TextStyle(
                                              color: Colors.green[800],
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        activity['inTime']?.toString() ?? '-',
                                        style: const TextStyle(
                                          color: Colors.black87,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 16,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Container(width: 1, color: Colors.grey[300]),
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: activity['isActive'] == true
                                        ? Colors.white
                                        : Colors.red.withValues(alpha: 0.08),
                                    borderRadius: const BorderRadius.only(
                                      topRight: Radius.circular(12),
                                      bottomRight: Radius.circular(12),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            Icons.logout,
                                            size: 18,
                                            color: activity['isActive'] == true
                                                ? Colors.grey
                                                : Colors.red,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            'Punch Out',
                                            style: TextStyle(
                                              color:
                                                  activity['isActive'] == true
                                                  ? Colors.grey[600]
                                                  : Colors.red[800],
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        activity['outTime']?.toString() ?? '-',
                                        style: TextStyle(
                                          color: activity['isActive'] == true
                                              ? Colors.green[700]
                                              : Colors.red[700],
                                          fontWeight: FontWeight.w600,
                                          fontSize: 16,
                                        ),
                                      ),
                                    ],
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
              ),
            ],
          ),
        );
      },
    );
  }

  DateTime? _parseWorkTime(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    try {
      final parsed = DateTime.tryParse(str);
      return parsed?.toLocal();
    } catch (_) {
      return null;
    }
  }

  Future<void> _fetchDailyTasks() async {
    try {
      if (mounted) setState(() => _loadingTasks = true);
      final res = await ApiService.instance.fetchMyDailyTasks();
      if (res['success'] == true && res['tasks'] is List) {
        if (mounted) {
          setState(() {
            _dailyTasks = List<Map<String, dynamic>>.from(
              (res['tasks'] as List).map((e) => Map<String, dynamic>.from(e as Map)),
            );
            if (res['workStatus'] != null) {
              _workStatus = res['workStatus'].toString();
            }
            if (res['workStartTime'] != null) {
              _workStartTime = _parseWorkTime(res['workStartTime']);
            }
            if (res['workCompletedTime'] != null) {
              _workCompletedTime = _parseWorkTime(res['workCompletedTime']);
            }
          });
        }
      }
    } catch (e) {
      debugPrint('Error loading daily tasks: $e');
    } finally {
      if (mounted) setState(() => _loadingTasks = false);
    }
  }

  Future<void> _toggleTask(String taskId, bool currentCompleted) async {
    if (_togglingTaskIds.contains(taskId)) return;

    final targetCompleted = !currentCompleted;

    // Optimistic UI update
    setState(() {
      _togglingTaskIds.add(taskId);
      final index = _dailyTasks.indexWhere((t) => t['id']?.toString() == taskId);
      if (index != -1) {
        _dailyTasks[index]['completed'] = targetCompleted;
        if (targetCompleted) {
          _dailyTasks[index]['completedAt'] = DateTime.now().toIso8601String();
        } else {
          _dailyTasks[index]['completedAt'] = null;
        }
      }
    });

    try {
      final res = await ApiService.instance.toggleDailyTask(
        taskId: taskId,
        completed: targetCompleted,
      );
      if (res['success'] != true) {
        // Revert on failure
        if (mounted) {
          setState(() {
            final index = _dailyTasks.indexWhere((t) => t['id']?.toString() == taskId);
            if (index != -1) {
              _dailyTasks[index]['completed'] = currentCompleted;
            }
          });
        }
      }
    } catch (e) {
      debugPrint('Error toggling task: $e');
      if (mounted) {
        setState(() {
          final index = _dailyTasks.indexWhere((t) => t['id']?.toString() == taskId);
          if (index != -1) {
            _dailyTasks[index]['completed'] = currentCompleted;
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update task: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _togglingTaskIds.remove(taskId);
        });
      }
    }
  }

  Future<void> _handleStartWork() async {
    if (_isStartingWork) return;
    setState(() => _isStartingWork = true);

    try {
      if (_attendanceDocId == null) {
        await _fetchAttendance();
      }
      final res = await ApiService.instance.startWork(attendanceId: _attendanceDocId);
      if (res['success'] == true) {
        final now = DateTime.now();
        setState(() {
          _workStatus = 'in_progress';
          _workStartTime = now;
          _workCompletedTime = null;
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Row(
                children: [
                  Icon(Icons.play_circle_fill, color: Colors.white),
                  SizedBox(width: 8),
                  Expanded(child: Text('Work officially started! 🚀 Good luck!')),
                ],
              ),
              backgroundColor: Color(0xFF00C853),
              duration: Duration(seconds: 3),
            ),
          );

          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => DailyTasksPage(attendanceId: _attendanceDocId)),
          ).then((_) {
            _fetchAttendance();
            _fetchDailyTasks();
          });
        }
      } else {
        throw Exception(res['message'] ?? 'Failed to start work');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not start work: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isStartingWork = false);
    }
  }

  bool _isRoutineTask(Map<String, dynamic> task) {
    final labels = task['labels'];
    if (labels is List) {
      for (final l in labels) {
        if (l is Map) {
          final text = (l['text'] ?? l['name'] ?? l['label'])?.toString().toLowerCase().trim();
          if (text == 'routine') return true;
        } else if (l is String) {
          if (l.toLowerCase().trim() == 'routine') return true;
        }
      }
    }
    final singleLabel = task['label']?.toString().toLowerCase().trim();
    if (singleLabel == 'routine') return true;
    return false;
  }

  bool _isTaskYes(Map<String, dynamic> task) {
    final status = task['status']?.toString().toLowerCase().trim();
    if (status == 'yes') return true;
    if (status == null && task['completed'] == true) return true;
    return false;
  }

  bool _isTaskNo(Map<String, dynamic> task) {
    final status = task['status']?.toString().toLowerCase().trim();
    return status == 'no';
  }

  bool _isTaskNoComplaint(Map<String, dynamic> task) {
    final status = task['status']?.toString().toLowerCase().trim();
    return status == 'no_complaint';
  }

  bool _isTaskAnswered(Map<String, dynamic> task) {
    final status = task['status']?.toString().toLowerCase().trim();
    if (status != null && status.isNotEmpty) return true;
    if (task['completed'] == true) return true;
    return _isTaskYes(task) || _isTaskNo(task) || _isTaskNoComplaint(task);
  }

  String _getYesButtonText(Map<String, dynamic> task) {
    final customYes = task['yesText']?.toString().trim();
    if (customYes != null && customYes.isNotEmpty) {
      return customYes.contains('✓') ? customYes : '$customYes ✓';
    }
    final title = task['title']?.toString() ?? '';
    final desc = task['description']?.toString() ?? '';
    final lower = '$title $desc'.toLowerCase();
    if (lower.contains('தயாரா') || lower.contains('ready')) {
      return "Yes, I'm Ready ✓";
    }
    return 'Yes ✓';
  }

  Widget _buildTaskIconWidget(Map<String, dynamic> task) {
    final title = task['title']?.toString() ?? '';
    final desc = task['description']?.toString() ?? '';
    final iconField = task['icon']?.toString().trim() ?? '';

    String emoji = '';
    if (iconField.isNotEmpty) {
      switch (iconField) {
        case 'smile':
          final lowerCase = '$title $desc'.toLowerCase();
          if (lowerCase.contains('தயாரா') || lowerCase.contains('ready') || lowerCase.contains('smile') || lowerCase.contains('மனநிலை')) {
            emoji = '😊';
          }
          break;
        case 'brain':
          emoji = '🧠';
          break;
        case 'cleaning':
          emoji = '🧹';
          break;
        case 'settings':
          emoji = '⚙️';
          break;
        case 'complaint':
          emoji = '💬';
          break;
        case 'team':
          emoji = '👥';
          break;
        case 'checklist':
          emoji = '📋';
          break;
        case 'hygiene':
          emoji = '🧼';
          break;
        case 'cash':
          emoji = '💰';
          break;
        case 'inventory':
          emoji = '📦';
          break;
        case 'time':
          emoji = '⏰';
          break;
        case 'uniform':
          emoji = '⭐';
          break;
        case 'food':
          emoji = '🍲';
          break;
        case 'cake':
          emoji = '🎂';
          break;
        default:
          emoji = iconField;
      }
    }

    if (emoji.isEmpty) {
      final lower = '$title $desc'.toLowerCase();
      if (lower.contains('தயாரா') || lower.contains('ready') || lower.contains('work') || lower.contains('வேலைக்கு')) {
        emoji = '😊';
      } else if (lower.contains('மனநிலை') || lower.contains('mind') || lower.contains('mental') || lower.contains('brain')) {
        emoji = '🧠';
      } else if (lower.contains('complaint') || lower.contains('புகார்') || lower.contains('customer') || lower.contains('வாடிக்கையாளர்')) {
        emoji = '💬';
      } else if (lower.contains('clean') || lower.contains('neat') || lower.contains('sweep') || lower.contains('தூய்மை') || lower.contains('சுத்தம்')) {
        emoji = '🧹';
      } else if (lower.contains('equipment') || lower.contains('machine') || lower.contains('கருவி') || lower.contains('maintain')) {
        emoji = '⚙️';
      } else if (lower.contains('team') || lower.contains('support') || lower.contains('குழு') || lower.contains('உதவி')) {
        emoji = '👥';
      } else if (lower.contains('stock') || lower.contains('inventory') || lower.contains('பொருட்கள்')) {
        emoji = '📦';
      } else if (lower.contains('cash') || lower.contains('bill') || lower.contains('money') || lower.contains('பணம்')) {
        emoji = '💰';
      } else if (lower.contains('kitchen') || lower.contains('food') || lower.contains('cake') || lower.contains('சமையல்')) {
        emoji = '🍲';
      } else {
        emoji = '📋';
      }
    }

    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      child: FittedBox(
        fit: BoxFit.contain,
        child: Text(
          emoji,
          style: const TextStyle(fontSize: 18),
        ),
      ),
    );
  }

  Future<void> _handleTaskAction(Map<String, dynamic> task, String targetStatus) async {
    final taskId = task['id']?.toString() ?? '';
    final currentStatus = task['status']?.toString();
    if (currentStatus == targetStatus) return;

    if (_togglingTaskIds.contains(taskId)) return;

    final index = _dailyTasks.indexWhere((t) => t['id']?.toString() == taskId);
    if (index == -1) return;

    final bool targetCompleted = targetStatus == 'yes' || targetStatus == 'no_complaint';

    // Optimistic UI update
    setState(() {
      _togglingTaskIds.add(taskId);
      _dailyTasks[index]['status'] = targetStatus;
      _dailyTasks[index]['completed'] = targetCompleted;
      _dailyTasks[index]['completedAt'] = DateTime.now().toIso8601String();
    });

    try {
      final res = await ApiService.instance.toggleDailyTask(
        taskId: taskId,
        status: targetStatus,
        completed: targetCompleted,
      );
      if (res['success'] != true) {
        // Revert on failure
        if (mounted) {
          setState(() {
            _dailyTasks[index]['status'] = currentStatus;
            _dailyTasks[index]['completed'] = currentStatus == 'yes';
          });
        }
      } else {
        // Brief delay so user sees tap confirmation before removal
        await Future.delayed(const Duration(milliseconds: 300));
      }
    } catch (e) {
      debugPrint('Error updating task: $e');
      if (mounted) {
        setState(() {
          _dailyTasks[index]['status'] = currentStatus;
          _dailyTasks[index]['completed'] = currentStatus == 'yes';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _togglingTaskIds.remove(taskId);
        });
      }
    }
  }

  Widget _buildRoutineTasksSection() {
    // Only show routine tasks after employee has punched in and clicked 'Start My Work'
    if (!_hasActiveSession || _workStatus != 'in_progress') return const SizedBox.shrink();

    final allRoutineTasks = _dailyTasks.where((t) => _isRoutineTask(t)).toList();
    if (allRoutineTasks.isEmpty) return const SizedBox.shrink();

    // Show only pending/unanswered routine tasks (or currently toggling ones)
    final pendingRoutineTasks = allRoutineTasks.where((t) {
      final taskId = t['id']?.toString() ?? '';
      if (_togglingTaskIds.contains(taskId)) return true;
      return !_isTaskAnswered(t);
    }).toList();

    if (pendingRoutineTasks.isEmpty) return const SizedBox.shrink();

    final answeredCount = allRoutineTasks.where((t) => _isTaskAnswered(t)).length;

    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Routine',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$answeredCount/${allRoutineTasks.length}',
                  style: const TextStyle(
                    color: Color(0xFF2E7D32),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: pendingRoutineTasks.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final task = pendingRoutineTasks[index];
              final taskId = task['id']?.toString() ?? '';
              final isYes = _isTaskYes(task);
              final isNo = _isTaskNo(task);
              final isNoComplaint = _isTaskNoComplaint(task);
              final isAnswered = _isTaskAnswered(task);
              final isToggling = _togglingTaskIds.contains(taskId);
              final title = task['title']?.toString() ?? 'Task';
              final desc = task['description']?.toString() ?? '';
              final hasComplaintOption = title.toLowerCase().contains('complaint') ||
                  title.contains('புகார்') ||
                  desc.toLowerCase().contains('complaint') ||
                  desc.contains('புகார்');
              final yesButtonText = _getYesButtonText(task);

              return AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                decoration: BoxDecoration(
                  color: isYes
                      ? const Color(0xFFF0FDF4)
                      : (isNo
                          ? const Color(0xFFFEF2F2)
                          : (isNoComplaint ? const Color(0xFFF0F9FF) : Colors.white)),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.03),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                  border: Border.all(
                    color: isYes
                        ? const Color(0xFF86EFAC)
                        : (isNo
                            ? const Color(0xFFFECACA)
                            : (isNoComplaint ? const Color(0xFFBAE6FD) : Colors.grey[200]!)),
                    width: isAnswered ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildTaskIconWidget(task),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: isYes
                                  ? const Color(0xFF15803D)
                                  : (isNo ? const Color(0xFF991B1B) : const Color(0xFF1E293B)),
                              height: 1.25,
                            ),
                          ),
                          if (desc.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              desc,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFF64748B),
                                height: 1.25,
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: isToggling ? null : () => _handleTaskAction(task, 'yes'),
                                    borderRadius: BorderRadius.circular(8),
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 180),
                                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                                      decoration: BoxDecoration(
                                        color: isNo
                                            ? const Color(0xFFDCFCE7)
                                            : const Color(0xFF00C853),
                                        borderRadius: BorderRadius.circular(8),
                                        border: isNo
                                            ? Border.all(color: const Color(0xFF86EFAC), width: 1)
                                            : null,
                                        boxShadow: !isNo
                                            ? [
                                                BoxShadow(
                                                  color: const Color(0xFF00C853).withValues(alpha: 0.25),
                                                  blurRadius: 4,
                                                  offset: const Offset(0, 2),
                                                )
                                              ]
                                            : null,
                                      ),
                                      alignment: Alignment.center,
                                      child: isToggling && isYes
                                          ? const SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                            )
                                          : Text(
                                              yesButtonText,
                                              maxLines: 1,
                                              softWrap: false,
                                              style: TextStyle(
                                                color: isNo ? const Color(0xFF15803D) : Colors.white,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13,
                                              ),
                                            ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: isToggling ? null : () => _handleTaskAction(task, 'no'),
                                    borderRadius: BorderRadius.circular(8),
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 180),
                                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 7),
                                      decoration: BoxDecoration(
                                        color: isNo ? const Color(0xFFDC2626) : const Color(0xFFFEE2E2),
                                        borderRadius: BorderRadius.circular(8),
                                        border: isNo ? null : Border.all(color: const Color(0xFFFECACA), width: 1),
                                        boxShadow: isNo
                                            ? [
                                                BoxShadow(
                                                  color: const Color(0xFFDC2626).withValues(alpha: 0.25),
                                                  blurRadius: 4,
                                                  offset: const Offset(0, 2),
                                                )
                                              ]
                                            : null,
                                      ),
                                      alignment: Alignment.center,
                                      child: isToggling && isNo
                                          ? const SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                            )
                                          : Text(
                                              'No',
                                              maxLines: 1,
                                              softWrap: false,
                                              style: TextStyle(
                                                color: isNo ? Colors.white : const Color(0xFFDC2626),
                                                fontWeight: FontWeight.bold,
                                                fontSize: 13,
                                              ),
                                            ),
                                    ),
                                  ),
                                ),
                                if (hasComplaintOption) ...[
                                  const SizedBox(width: 8),
                                  Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      onTap: isToggling ? null : () => _handleTaskAction(task, 'no_complaint'),
                                      borderRadius: BorderRadius.circular(8),
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 180),
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: isNoComplaint ? const Color(0xFF0284C7) : const Color(0xFFE0F2FE),
                                          borderRadius: BorderRadius.circular(8),
                                          border: isNoComplaint ? null : Border.all(color: const Color(0xFFBAE6FD), width: 0.8),
                                        ),
                                        child: Text(
                                          'No Complaint',
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(
                                            color: isNoComplaint ? Colors.white : const Color(0xFF0284C7),
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildLockedAttendanceOnlyScaffold() {
    final now = DateTime.now();
    final dateTimeStr = DateFormat('EEE, dd MMM yyyy, hh:mm a').format(now);
    final branchLabel = _effectiveBranch() ?? 'Branch Location';
    final hasPhoto = _capturedPunchInPhoto != null;

    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: AttendanceFlowTheme.pageGradient,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
                      tooltip: 'Refresh',
                      onPressed: () async {
                        await _fetchEmployeeProfile();
                        await _fetchAttendance();
                        await _checkGeofence();
                      },
                    ),
                    const Expanded(
                      child: Column(
                        children: [
                          BlackForestBrandTitle(),
                          Text(
                            'Billing & Work App',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.settings_rounded, color: Colors.white70),
                      tooltip: 'Settings',
                      onPressed: _openEmployeeSettingsPage,
                    ),
                    IconButton(
                      icon: _isLoggingOut
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : const Icon(Icons.logout_rounded, color: Colors.white70),
                      tooltip: 'Logout',
                      onPressed: (_isLoggingOut || _isProcessingPunch)
                          ? null
                          : _confirmLogout,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: AttendanceFlowTheme.pinkGlow.withValues(alpha: 0.55),
                      width: 1.2,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.event_available_rounded,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Attendance',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'Punch In to Start Your Work',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                GestureDetector(
                  onTap: _isProcessingPunch ? null : _capturePhoto,
                  child: Container(
                    width: 215,
                    height: 215,
                    decoration: BoxDecoration(
                      color: AttendanceFlowTheme.cardDark,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: hasPhoto
                            ? AttendanceFlowTheme.emerald
                            : AttendanceFlowTheme.pinkGlow.withValues(alpha: 0.65),
                        width: 2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: (hasPhoto
                                  ? AttendanceFlowTheme.emerald
                                  : AttendanceFlowTheme.magenta)
                              .withValues(alpha: 0.3),
                          blurRadius: 18,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (hasPhoto)
                            Image.file(_capturedPunchInPhoto!, fit: BoxFit.cover)
                          else if (_employeePhotoUrl != null &&
                              _employeePhotoUrl!.isNotEmpty)
                            ColorFiltered(
                              colorFilter: ColorFilter.mode(
                                Colors.black.withValues(alpha: 0.35),
                                BlendMode.darken,
                              ),
                              child: Image.network(
                                _employeePhotoUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _lockedPhotoPlaceholder(),
                              ),
                            )
                          else
                            _lockedPhotoPlaceholder(),
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _ReticleCornerPainter(
                                color: hasPhoto
                                    ? AttendanceFlowTheme.emerald
                                    : const Color(0xFF4ADE80),
                              ),
                            ),
                          ),
                          if (!hasPhoto)
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                color: Colors.black.withValues(alpha: 0.55),
                                child: const Text(
                                  'Tap to capture face selfie',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                GestureDetector(
                  onTap: _isProcessingPunch ? null : _capturePhoto,
                  child: Column(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AttendanceFlowTheme.pinkGlow,
                            width: 2.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AttendanceFlowTheme.magenta.withValues(alpha: 0.45),
                              blurRadius: 14,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.camera_alt_rounded,
                          color: AttendanceFlowTheme.bgMid,
                          size: 26,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        hasPhoto ? 'Retake Selfie' : 'Take Selfie',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: AttendanceFlowTheme.pinkGlow.withValues(alpha: 0.45),
                      width: 1.1,
                    ),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.location_on_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Location',
                                  style: TextStyle(
                                    color: Colors.white60,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  branchLabel,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.check_circle_rounded,
                            color: AttendanceFlowTheme.emerald,
                            size: 20,
                          ),
                        ],
                      ),
                      const Divider(height: 16, color: Colors.white24),
                      Row(
                        children: [
                          const Icon(
                            Icons.access_time_filled_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Date & Time',
                                  style: TextStyle(
                                    color: Colors.white60,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  dateTimeStr,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                GlowingPrimaryButton(
                  label: _isProcessingPunch ? 'PUNCHING IN...' : 'PUNCH IN',
                  icon: Icons.fingerprint_rounded,
                  isLoading: _isProcessingPunch,
                  enabled: hasPhoto,
                  onPressed: hasPhoto ? () => _submitPunchIn(isAuto: false) : null,
                ),
                if (!hasPhoto) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Take a selfie above to enable Punch In',
                    style: TextStyle(
                      color: Colors.white60,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _lockedPhotoPlaceholder() {
    return Container(
      color: AttendanceFlowTheme.cardDark,
      child: const Center(
        child: Icon(
          Icons.face_retouching_natural_rounded,
          color: Colors.white54,
          size: 72,
        ),
      ),
    );
  }
}

class _ReticleCornerPainter extends CustomPainter {
  final Color color;

  _ReticleCornerPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    const pad = 16.0;
    const len = 22.0;

    canvas.drawPath(
      Path()
        ..moveTo(pad, pad + len)
        ..lineTo(pad, pad)
        ..lineTo(pad + len, pad),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(size.width - pad - len, pad)
        ..lineTo(size.width - pad, pad)
        ..lineTo(size.width - pad, pad + len),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(pad, size.height - pad - len)
        ..lineTo(pad, size.height - pad)
        ..lineTo(pad + len, size.height - pad),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(size.width - pad - len, size.height - pad)
        ..lineTo(size.width - pad, size.height - pad)
        ..lineTo(size.width - pad, size.height - pad - len),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _ReticleCornerPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

class _PerformanceSpeedometerGauge extends CustomPainter {
  final double progress;

  _PerformanceSpeedometerGauge({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.58);
    final radius = size.width * 0.36;
    const strokeWidth = 12.0;

    const startAngle = 140 * math.pi / 180;
    const totalSweep = 260 * math.pi / 180;

    final trackPaint = Paint()
      ..color = const Color(0xFFF1F5F9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final arcRect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawArc(
      arcRect,
      startAngle,
      totalSweep,
      false,
      trackPaint,
    );

    final clampedProgress = progress.clamp(0.0, 1.0);
    if (clampedProgress > 0) {
      final activeSweep = totalSweep * clampedProgress;

      const gradient = SweepGradient(
        startAngle: startAngle,
        endAngle: startAngle + totalSweep,
        colors: [
          Color(0xFFF59E0B),
          Color(0xFF10B981),
        ],
      );

      final activePaint = Paint()
        ..shader = gradient.createShader(arcRect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(
        arcRect,
        startAngle,
        activeSweep,
        false,
        activePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PerformanceSpeedometerGauge oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
