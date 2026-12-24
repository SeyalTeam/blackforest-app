import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'api_service.dart';
import 'geo_settings_manager.dart';

class GeofenceResult {
  final bool isInside;
  final bool isOutside;
  final Position? position;
  final String? branchName;
  final String? branchId;
  final double? distance;
  final double? radius;
  final double? accuracy;
  final bool hasError;
  final String? errorMessage;

  const GeofenceResult({
    required this.isInside,
    this.isOutside = false,
    this.position,
    this.branchName,
    this.branchId,
    this.distance,
    this.radius,
    this.accuracy,
    this.hasError = false,
    this.errorMessage,
  });
}

class GeofenceUtil {
  /// Checks whether the device is inside any branch geofence circle,
  /// or specifically inside [targetBranchId] / [targetBranchName] if provided.
  /// Can be called from any background or foreground service without a BuildContext.
  static Future<GeofenceResult> checkLocationAndGeofence({
    Position? existingPosition,
    String? targetBranchId,
    String? targetBranchName,
    List<dynamic>? customBranches,
    Map<String, dynamic>? customGeoSettings,
    bool forceRefresh = false,
    bool highAccuracyOnly = false,
  }) async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      debugPrint('GeofenceUtil: Location services are disabled.');
      return const GeofenceResult(
        isInside: false,
        hasError: true,
        errorMessage: 'Location services are disabled. Please enable GPS.',
      );
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        debugPrint('GeofenceUtil: Location permissions denied.');
        return const GeofenceResult(
          isInside: false,
          errorMessage: 'Location permissions are denied.',
        );
      }
    }

    if (permission == LocationPermission.deniedForever) {
      debugPrint('GeofenceUtil: Location permissions permanently denied.');
      return const GeofenceResult(
        isInside: false,
        errorMessage: 'Location permissions are permanently denied. Please enable them in device settings.',
      );
    }

    Position? position = existingPosition;
    bool usedStaleLastKnown = false;
    if (position != null) {
      final posAgeSecs = DateTime.now().difference(position.timestamp).inSeconds;
      if (posAgeSecs > 45 || highAccuracyOnly) {
        position = null;
      }
    }
    if (position == null) {
      // 1. Instant check: Use warm cached position if fresh (< 2 mins old and accurate)
      if (!forceRefresh && !highAccuracyOnly) {
        try {
          final lastKnown = await Geolocator.getLastKnownPosition();
          if (lastKnown != null) {
            final age = DateTime.now().difference(lastKnown.timestamp);
            if (age.inMinutes < 2 && lastKnown.accuracy <= 45.0) {
              position = lastKnown;
              debugPrint('GeofenceUtil: Using fresh lastKnownPosition (${lastKnown.accuracy}m, ${age.inSeconds}s old)');
            }
          }
        } catch (_) {}
      }

      // 2. If no fresh cached position, acquire live GPS fix
      if (position == null) {
        try {
          position = await Geolocator.getCurrentPosition(
            locationSettings: LocationSettings(
              accuracy: highAccuracyOnly
                  ? LocationAccuracy.high
                  : LocationAccuracy.medium,
            ),
          ).timeout(
            Duration(milliseconds: highAccuracyOnly ? 6000 : 3500),
          );
        } catch (e) {
          debugPrint('GeofenceUtil location fix failed/timeout (highAccuracy=$highAccuracyOnly): $e');
          if (!highAccuracyOnly) {
            try {
              // 3. Fallback to last known position (marked stale if > 90s so it never triggers exit punch-out)
              final lastKnown = await Geolocator.getLastKnownPosition();
              if (lastKnown != null) {
                position = lastKnown;
                usedStaleLastKnown =
                    DateTime.now().difference(lastKnown.timestamp).inSeconds > 90;
              }
            } catch (_) {}
          }
        }
      }
    }

    if (position == null) {
      debugPrint('GeofenceUtil: Failed to get any GPS position.');
      return const GeofenceResult(
        isInside: false,
        errorMessage: 'Failed to acquire GPS location. Please check signal and try again.',
      );
    }

    debugPrint(
      'GeofenceUtil: Got position (${position.latitude}, ${position.longitude}) with accuracy: ${position.accuracy.toStringAsFixed(1)}m',
    );

    try {
      Map<String, dynamic> data = customGeoSettings ?? {};
      if (data.isEmpty) {
        data = await GeoSettingsManager.getSettings();
      }

      // Helper map to resolve branch names accurately from branch IDs
      Map<String, String> branchNameMap = {};
      List<dynamic> branchesList = customBranches ?? [];
      if (branchesList.isEmpty) {
        try {
          branchesList = await ApiService.instance.fetchBranches();
        } catch (_) {}
      }
      for (var b in branchesList) {
        if (b is! Map) continue;
        final bId = (b['id'] ?? b['_id'])?.toString();
        final bName = b['name']?.toString();
        if (bId != null && bName != null) {
          branchNameMap[bId] = bName;
        }
      }

      // Collect all location targets (from branch-geo-settings AND branches list)
      final List<Map<String, dynamic>> allLocations = [];
      final rawLocations = data['locations'] as List?;
      if (rawLocations != null) {
        for (final loc in rawLocations) {
          if (loc is Map) allLocations.add(Map<String, dynamic>.from(loc));
        }
      }

      // Also ensure branches with lat/lng from branchesList are included
      for (final b in branchesList) {
        if (b is! Map) continue;
        final bId = (b['id'] ?? b['_id'])?.toString() ?? '';
        final bName = b['name']?.toString() ?? '';
        final lat = b['latitude'] ?? (b['location'] is Map ? b['location']['latitude'] : null);
        final lng = b['longitude'] ?? (b['location'] is Map ? b['location']['longitude'] : null);
        final radius = b['radius'] ?? (b['location'] is Map ? b['location']['radius'] : 100.0);
        if (lat != null && lng != null) {
          final exists = allLocations.any((loc) {
            final locB = loc['branch'];
            final locBId = (locB is Map ? (locB['id'] ?? locB['_id']) : locB)?.toString() ?? loc['branchId']?.toString();
            return locBId == bId;
          });
          if (!exists) {
            allLocations.add({
              'branch': b,
              'branchId': bId,
              'name': bName,
              'branchName': bName,
              'latitude': lat,
              'longitude': lng,
              'radius': radius,
            });
          }
        }
      }

      if (allLocations.isNotEmpty) {
        double nearestDistance = double.infinity;
        double nearestRadius = 100.0;
        String? nearestBranchName;
        String? nearestBranchId;

        double targetDistance = double.infinity;
        double targetRadius = 100.0;

        final hasTarget = (targetBranchId != null && targetBranchId.isNotEmpty) ||
            (targetBranchName != null && targetBranchName.isNotEmpty);

        // Collect all branches where the device is currently inside + track exit hysteresis (+40m)
        final insideBranches = <Map<String, dynamic>>[];
        bool anyWithinExitBuffer = false;
        bool targetWithinExitBuffer = false;

        for (var loc in allLocations) {
          final lat = loc['latitude'];
          final lng = loc['longitude'];
          final radiusStr = loc['radius'];
          final radius = (radiusStr is num) ? radiusStr.toDouble() : 100.0;
          // Indoor GPS drift tolerance:
          // Concrete roofs, metal structures, and store layout create 20-50m drift.
          // Base tolerance is 60m. If the phone's reported accuracy uncertainty is higher than 30m,
          // safely incorporate the delta (capped to 60m extra) so users inside the building are not rejected.
          final double extraAccuracy = (position.accuracy > 30.0)
              ? (position.accuracy - 30.0).clamp(0.0, 60.0)
              : 0.0;
          final double effectiveRadius = radius + 60.0 + extraAccuracy;
          final double exitRadius = effectiveRadius + 40.0;

          if (lat != null && lng != null) {
            final double latD = (lat is num)
                ? lat.toDouble()
                : double.parse(lat.toString());
            final double lngD = (lng is num)
                ? lng.toDouble()
                : double.parse(lng.toString());

            final distance = Geolocator.distanceBetween(
              position.latitude,
              position.longitude,
              latD,
              lngD,
            );

            final branchObj = loc['branch'];
            final branchId = (branchObj is Map ? (branchObj['id'] ?? branchObj['_id']) : branchObj)
                    ?.toString() ??
                loc['branchId']?.toString() ??
                '';
            final branchName = (branchObj is Map ? branchObj['name']?.toString() : null) ??
                branchNameMap[branchId] ??
                loc['name']?.toString() ??
                loc['branchName']?.toString() ??
                'Branch';

            if (distance < nearestDistance) {
              nearestDistance = distance;
              nearestRadius = effectiveRadius;
              nearestBranchName = branchName;
              nearestBranchId = branchId;
            }

            // Track target branch distance specifically
            if (hasTarget) {
              final idMatch = targetBranchId != null &&
                  targetBranchId.isNotEmpty &&
                  branchId.isNotEmpty &&
                  branchId.toLowerCase() == targetBranchId.toLowerCase();
              final nameMatch = targetBranchName != null &&
                  targetBranchName.isNotEmpty &&
                  branchName.isNotEmpty &&
                  (branchName.toLowerCase().trim() == targetBranchName.toLowerCase().trim() ||
                   branchName.toLowerCase().contains(targetBranchName.toLowerCase().trim()) ||
                   targetBranchName.toLowerCase().trim().contains(branchName.toLowerCase()));
              if (idMatch || nameMatch) {
                if (distance < targetDistance) {
                  targetDistance = distance;
                  targetRadius = effectiveRadius;
                }
                if (distance <= exitRadius) {
                  targetWithinExitBuffer = true;
                }
              }
            }

            if (distance <= exitRadius) {
              anyWithinExitBuffer = true;
            }

            if (distance <= effectiveRadius) {
              debugPrint(
                'GeofenceUtil: INSIDE branch "$branchName"! distance: ${distance.toStringAsFixed(1)}m <= effective: ${effectiveRadius.toStringAsFixed(1)}m (base: ${radius}m, buffer: ${(effectiveRadius - radius).toStringAsFixed(1)}m)',
              );
              insideBranches.add({
                'branchName': branchName,
                'branchId': branchId,
                'distance': distance,
                'radius': effectiveRadius,
              });
            }
          }
        }

        // If targetBranchId or targetBranchName is specified:
        if (hasTarget) {
          // Check if any of the inside branches matches targetBranchId or name
          final matchedInside = insideBranches.firstWhere(
            (b) {
              final bId = b['branchId']?.toString() ?? '';
              final bName = b['branchName']?.toString() ?? '';
              final idMatch = targetBranchId != null &&
                  targetBranchId.isNotEmpty &&
                  bId.isNotEmpty &&
                  bId.toLowerCase() == targetBranchId.toLowerCase();
              final nameMatch = targetBranchName != null &&
                  targetBranchName.isNotEmpty &&
                  bName.isNotEmpty &&
                  (bName.toLowerCase().trim() == targetBranchName.toLowerCase().trim() ||
                   bName.toLowerCase().contains(targetBranchName.toLowerCase().trim()) ||
                   targetBranchName.toLowerCase().trim().contains(bName.toLowerCase()));
              return idMatch || nameMatch;
            },
            orElse: () => {},
          );

          if (matchedInside.isNotEmpty) {
            return GeofenceResult(
              isInside: true,
              isOutside: false,
              position: position,
              branchName: matchedInside['branchName'],
              branchId: matchedInside['branchId'],
              distance: matchedInside['distance'],
              radius: matchedInside['radius'],
              accuracy: position.accuracy,
            );
          }

          // User is NOT inside the target branch.
          final expName = (targetBranchName != null && targetBranchName.isNotEmpty)
              ? targetBranchName
              : 'assigned branch';
          final double maxOutsideAccuracy = highAccuracyOnly ? 50.0 : 65.0;
          final bool confirmedOutside =
              !usedStaleLastKnown &&
              !targetWithinExitBuffer &&
              (position.accuracy <= maxOutsideAccuracy);

          // Check if user is inside a different branch:
          if (insideBranches.isNotEmpty) {
            final actual = insideBranches.first;
            final actualName = actual['branchName'] ?? 'another branch';
            debugPrint(
              'GeofenceUtil: Inside "$actualName", but expected "$expName"',
            );
            return GeofenceResult(
              isInside: false,
              isOutside: confirmedOutside,
              position: position,
              branchName: actual['branchName'],
              branchId: actual['branchId'],
              distance: actual['distance'],
              radius: actual['radius'],
              accuracy: position.accuracy,
              errorMessage:
                  'GPS mismatch: You are at "$actualName", but this branch PIN is for "$expName". Please enter the PIN for "$actualName".',
            );
          }

          // User is outside all branches
          final distToReport = targetDistance.isFinite ? targetDistance : nearestDistance;
          final targetDistStr = distToReport.isFinite
              ? ' (${distToReport.toStringAsFixed(0)}m away)'
              : '';
          return GeofenceResult(
            isInside: false,
            isOutside: confirmedOutside,
            position: position,
            branchName: nearestBranchName,
            branchId: nearestBranchId,
            distance: distToReport,
            radius: targetDistance.isFinite ? targetRadius : nearestRadius,
            accuracy: position.accuracy,
            errorMessage:
                'You are not inside "$expName"$targetDistStr. Login is only allowed when physically inside the branch.',
          );
        } else if (insideBranches.isNotEmpty) {
          // No specific target branch required, inside at least one branch
          final first = insideBranches.first;
          return GeofenceResult(
            isInside: true,
            isOutside: false,
            position: position,
            branchName: first['branchName'],
            branchId: first['branchId'],
            distance: first['distance'],
            radius: first['radius'],
            accuracy: position.accuracy,
          );
        }

        final double maxOutsideAccuracy = highAccuracyOnly ? 50.0 : 65.0;
        final bool confirmedOutside =
            !usedStaleLastKnown &&
            !anyWithinExitBuffer &&
            (position.accuracy <= maxOutsideAccuracy);
        final nearestDisplay = (nearestBranchName != null && nearestBranchName.isNotEmpty)
            ? nearestBranchName
            : 'branch';
        debugPrint(
          'GeofenceUtil: OUTSIDE all branches. Nearest: ${nearestDistance.toStringAsFixed(1)}m (allowed: ${nearestRadius.toStringAsFixed(1)}m), exitHysteresis: $anyWithinExitBuffer, acc: ${position.accuracy.toStringAsFixed(1)}m',
        );
        return GeofenceResult(
          isInside: false,
          isOutside: confirmedOutside,
          position: position,
          branchName: nearestBranchName,
          branchId: nearestBranchId,
          distance: nearestDistance,
          radius: nearestRadius,
          accuracy: position.accuracy,
          errorMessage:
              'Not inside any branch geofence. Nearest is $nearestDisplay (${nearestDistance.toStringAsFixed(0)}m away).',
        );
      }
    } catch (e) {
      debugPrint('GeofenceUtil API error: $e');
      return GeofenceResult(
        isInside: false,
        hasError: true,
        position: position,
        errorMessage: 'Geofence API error: $e',
      );
    }

    return GeofenceResult(
      isInside: false,
      hasError: true,
      position: position,
      errorMessage: 'Unable to verify location against branch circles.',
    );
  }

  /// Backward-compatible check that can accept an optional BuildContext for snackbars.
  static Future<bool> isInsideAnyBranch(
    BuildContext? context, {
    bool silent = false,
    Position? position,
    String? targetBranchId,
    String? targetBranchName,
  }) async {
    final result = await checkLocationAndGeofence(
      existingPosition: position,
      targetBranchId: targetBranchId,
      targetBranchName: targetBranchName,
    );

    if (!result.isInside && !silent && context != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.errorMessage ?? 'Not inside branch geofence area.'),
          backgroundColor: Colors.red[800],
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          duration: const Duration(seconds: 4),
        ),
      );
    }

    return result.isInside;
  }
}
