import 'dart:async';

import 'package:get/get.dart';
import 'package:ultimate_alarm_clock/app/data/models/user_model.dart';
import 'package:ultimate_alarm_clock/app/data/providers/secure_storage_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/isar_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../data/models/alarm_model.dart';
import '../../../data/models/profile_model.dart';
import '../../../data/providers/firestore_provider.dart';
import '../../home/controllers/home_controller.dart';
import '../../../utils/utils.dart';

typedef SharedAlarmScheduleOutcome = ({
  bool scheduled,
  bool staleDiscarded,
  bool blockedNewerNative,
  String? error,
});

typedef SharedAlarmAcceptanceOutcome = ({
  bool accepted,
  bool scheduled,
  bool staleDiscarded,
  bool blockedNewerNative,
  String? scheduleError,
});

class NotificationsController extends GetxController {

  late List notifications = [].obs;
  HomeController homeController = Get.find<HomeController>();
  late List allProfiles = [].obs;
  final selectedProfile = 'Default'.obs;

  @override
  void onInit() async {
    super.onInit();
    debugPrint('🔔 NotificationsController onInit');
    debugPrint('   - User signed in: ${homeController.isUserSignedIn.value}');
    debugPrint('   - User model: ${homeController.userModel.value?.email ?? 'null'}');
    
    notifications = homeController.notifications;
    selectedProfile.value = homeController.selectedProfile.value;
    allProfiles = await getAllProfiles();
    
    debugPrint('   - Initial notifications count: ${notifications.length}');
  }

  Future getAllProfiles() async {
    List allProfiles = await IsarDb.getProfileList();
    return allProfiles;
  }

  Future importProfile(String email, String profileName) async {
    final profileSet = await FirestoreDb.receiveProfile(email, profileName);
    final profile = ProfileModel.fromMap(profileSet['profileData']);
    final List alarmList = profileSet['alarmData'];
    final isPresent = await IsarDb.profileExists(profileName);
    if (isPresent) {
      profile.profileName = '${profile.profileName}(dup)';
      await IsarDb.addProfile(profile);
      for (final alarm in alarmList) {
        final a = AlarmModel.fromMap(alarm);
        a.profile = profile.profileName;
        a.alarmID = Uuid().v4();
        await IsarDb.addAlarm(a);
      }
    } else {
      await IsarDb.addProfile(profile);
      for (final alarm in alarmList) {
        final a = AlarmModel.fromMap(alarm);
        a.alarmID = Uuid().v4();
        await IsarDb.addAlarm(a);
      }
    }
  }

  // Function to import alarm settings that's shared
  Future importAlarm(String email, String alarmName) async {
    final alarmMap = await FirestoreDb.receiveAlarm(email, alarmName);
    final alarm = await AlarmModel.fromMap(alarmMap);
    alarm.alarmID = Uuid().v4();
    alarm.profile = selectedProfile.value;
    await IsarDb.addAlarm(alarm);
  }

  final Map<String, bool> _acceptedInvitationScheduled = <String, bool>{};

  static String invitationKey(Map<dynamic, dynamic> notification) {
    final owner = notification['owner']?.toString() ?? '';
    final type = notification['type']?.toString() ?? '';
    final target =
        (notification['AlarmName'] ?? notification['profileName'] ?? '')
            .toString();
    return '$owner|$type|$target';
  }

  Future<
      ({
        bool accepted,
        bool alarmScheduled,
        bool removed,
        Object? removeError,
      })> acceptOrRetryRemoveInvitation({
    required Map<dynamic, dynamic> notification,
    required bool isAlarm,
    Future<SharedAlarmAcceptanceOutcome> Function(
      String owner,
      String alarmName,
    )? acceptAlarmFn,
    Future<void> Function(String owner, String profileName)? importProfileFn,
    Future<void> Function(dynamic notification)? removeItemFn,
  }) async {
    final key = invitationKey(notification);
    bool alarmScheduled;
    if (_acceptedInvitationScheduled.containsKey(key)) {
      alarmScheduled = _acceptedInvitationScheduled[key]!;
    } else {
      if (isAlarm) {
        final acceptance = await (acceptAlarmFn ?? acceptSharedALarm)(
          notification['owner'],
          notification['AlarmName'],
        );
        alarmScheduled = acceptance.scheduled;
      } else {
        await (importProfileFn ?? importProfile)(
          notification['owner'],
          notification['profileName'],
        );
        alarmScheduled = true;
      }
      _acceptedInvitationScheduled[key] = alarmScheduled;
    }

    try {
      await (removeItemFn ?? FirestoreDb.removeItem)(notification);
      _acceptedInvitationScheduled.remove(key);
      return (
        accepted: true,
        alarmScheduled: alarmScheduled,
        removed: true,
        removeError: null,
      );
    } catch (e) {
      debugPrint('⚠️ Accepted invitation but failed to remove item: $e');
      return (
        accepted: true,
        alarmScheduled: alarmScheduled,
        removed: false,
        removeError: e,
      );
    }
  }

  Future<SharedAlarmAcceptanceOutcome> acceptSharedALarm(
    String alarmOwnerId,
    String alarmId,
  ) async {
    try {
      final alarmMap = await FirestoreDb.receiveAlarm(alarmOwnerId, alarmId);
      final alarm = await AlarmModel.fromMap(alarmMap);
      alarm.alarmID = Uuid().v4();
      alarm.profile = selectedProfile.value;

      // Accept the shared alarm in Firestore first.
      await FirestoreDb.acceptSharedAlarm(alarmOwnerId, alarm);

      // Keep device scheduling separate so stale_discarded / native failure
      // never reports membership failure or triggers duplicate offset writes.
      final scheduleOutcome = await scheduleAcceptedSharedAlarm(alarm);

      debugPrint(
        '✅ Accepted shared alarm ${alarm.alarmTime} (scheduled=${scheduleOutcome.scheduled})',
      );
      return (
        accepted: true,
        scheduled: scheduleOutcome.scheduled,
        staleDiscarded: scheduleOutcome.staleDiscarded,
        blockedNewerNative: scheduleOutcome.blockedNewerNative,
        scheduleError: scheduleOutcome.error,
      );
    } catch (e) {
      debugPrint('❌ Error accepting shared alarm: $e');
      rethrow;
    }
  }

  static Future<SharedAlarmScheduleOutcome> scheduleAlarmWithChannel({
    required AlarmModel alarm,
    required int intervalToAlarm,
    required DateTime nextOccurrence,
    required Future<dynamic> Function(Map<String, dynamic> args)
        invokeScheduleAlarm,
    required Future<void> Function(
      AlarmModel alarm,
      int intervalToAlarm,
      int scheduledTriggerAtMs,
    ) updateCache,
    required void Function({
      required String alarmId,
      required TimeOfDay alarmTime,
      required DateTime occurrence,
    }) updateTracking,
    required Future<void> Function() requestRefresh,
    String? userId,
  }) async {
    dynamic rawOutcome;
    try {
      rawOutcome = await invokeScheduleAlarm(
        HomeController.buildNativeScheduleArguments(
          alarm,
          intervalToAlarm,
          isShared: true,
          scheduledTriggerAtMs: nextOccurrence.millisecondsSinceEpoch,
          userId: userId,
        ),
      );
    } catch (e) {
      unawaited(requestRefresh());
      return (
        scheduled: false,
        staleDiscarded: false,
        blockedNewerNative: false,
        error: e.toString(),
      );
    }
    final outcome = HomeController.parseScheduleAlarmOutcome(rawOutcome);
    if (!outcome.isArmed) {
      unawaited(requestRefresh());
      return (
        scheduled: false,
        staleDiscarded: outcome.isStaleDiscarded,
        blockedNewerNative: outcome.isBlockedNewerNative,
        error: rawOutcome?.toString() ?? 'not_armed',
      );
    }

    await updateCache(
      alarm,
      intervalToAlarm,
      nextOccurrence.millisecondsSinceEpoch,
    );
    updateTracking(
      alarmId: alarm.firestoreId ?? '',
      alarmTime: Utils.stringToTimeOfDay(alarm.alarmTime),
      occurrence: nextOccurrence,
    );
    return (
      scheduled: true,
      staleDiscarded: false,
      blockedNewerNative: false,
      error: null,
    );
  }

  /// Schedules a shared alarm immediately after acceptance without failing acceptance.
  Future<SharedAlarmScheduleOutcome> scheduleAcceptedSharedAlarm(
    AlarmModel alarm,
  ) async {
    try {
      final nowDateTime = DateTime.now();
      final nextOccurrence = Utils.getNextOccurrenceDateTime(
        alarm,
        now: nowDateTime,
        treatCurrentMinuteAsPassed: true,
      );
      final intervalToAlarm = nextOccurrence.difference(nowDateTime).inMilliseconds;

      if (intervalToAlarm <= 0) {
        debugPrint(
          '⏰ Accepted shared alarm time is in the past, not scheduling: ${alarm.alarmTime}',
        );
        return (
          scheduled: false,
          staleDiscarded: false,
          blockedNewerNative: false,
          error: 'Alarm occurrence is in the past',
        );
      }

      debugPrint(
        '📅 Scheduling accepted shared alarm: ${alarm.alarmTime} (${intervalToAlarm}ms from now)',
      );

      final outcome = await scheduleAlarmWithChannel(
        alarm: alarm,
        intervalToAlarm: intervalToAlarm,
        nextOccurrence: nextOccurrence,
        userId: homeController.userModel.value?.id,
        invokeScheduleAlarm: (args) =>
            homeController.alarmChannel.invokeMethod<dynamic>(
          'scheduleAlarm',
          args,
        ),
        updateCache: (targetAlarm, interval, triggerAtMs) =>
            homeController.updateSharedAlarmCache(
          targetAlarm,
          interval,
          scheduledTriggerAtMs: triggerAtMs,
        ),
        updateTracking: ({
          required String alarmId,
          required TimeOfDay alarmTime,
          required DateTime occurrence,
        }) {
          homeController.lastScheduledAlarmId = alarmId;
          homeController.lastScheduledAlarmTime = alarmTime;
          homeController.lastScheduledAlarmOccurrence = occurrence;
          homeController.lastScheduledAlarmIsShared = true;
        },
        requestRefresh: () =>
            homeController.forceRefreshSharedAlarms(preferServerFetch: true),
      );
      if (outcome.scheduled) {
        debugPrint(
          '✅ Successfully scheduled accepted shared alarm: ${alarm.alarmTime}',
        );
      } else {
        debugPrint(
          '⚠️ Accepted shared alarm not immediately armed (${outcome.error}); refresh queued',
        );
      }
      return outcome;
    } catch (e) {
      debugPrint('❌ Error scheduling accepted shared alarm: $e');
      return (
        scheduled: false,
        staleDiscarded: false,
        blockedNewerNative: false,
        error: e.toString(),
      );
    }
  }
}

