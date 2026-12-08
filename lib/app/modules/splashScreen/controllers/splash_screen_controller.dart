import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/user_model.dart';
import 'package:ultimate_alarm_clock/app/data/providers/firestore_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/isar_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/secure_storage_provider.dart';
import 'package:ultimate_alarm_clock/app/utils/utils.dart';

import '../../home/controllers/home_controller.dart';

class SplashScreenController extends GetxController {
  MethodChannel alarmChannel = const MethodChannel('ulticlock');
  MethodChannel timerChannel = const MethodChannel('timer');

  bool shouldAlarmRing = true;
  bool shouldNavigate = true;
  HomeController homeController = Get.find<HomeController>();
  late Rx<AlarmModel> currentlyRingingAlarm =
      homeController.genFakeAlarmModel().obs;

  static bool shouldSkipStaleTrigger({
    required AlarmModel alarm,
    required int? scheduledTriggerAtMs,
  }) {
    if (scheduledTriggerAtMs == null || scheduledTriggerAtMs <= 0) {
      return false;
    }
    return !Utils.isScheduledTriggerValid(
      alarm,
      scheduledTriggerAtMs: scheduledTriggerAtMs,
    );
  }

  getCurrentlyRingingAlarm({String? triggeredAlarmId}) async {
    AlarmModel _alarmRecord = homeController.genFakeAlarmModel();
    AlarmModel latestAlarm = await IsarDb.getLatestAlarm(
      _alarmRecord,
      false,
      triggeredAlarmId: triggeredAlarmId,
    );
    debugPrint('CURRENT RINGING : ${latestAlarm.alarmTime}');
    return latestAlarm;
  }

  getNextAlarm({String? excludedAlarmId}) async {
    UserModel? _userModel = await SecureStorageProvider().retrieveUserModel();
    AlarmModel _alarmRecord = homeController.genFakeAlarmModel();
    AlarmModel isarLatestAlarm = await IsarDb.getLatestAlarm(
      _alarmRecord,
      true,
      excludedAlarmId: excludedAlarmId,
      isExcluded: homeController.isIgnoredLocalAlarmBlocked,
    );
    final selectedShared =
        await HomeController.selectNextEligibleSharedAlarmCandidate(
      initialExcludedIds: {
        if (excludedAlarmId != null && excludedAlarmId.isNotEmpty)
          excludedAlarmId,
        ...homeController.recentlyDismissedAlarmIds,
      },
      fetchCandidate: (excludedIds) => FirestoreDb.getLatestAlarm(
        _userModel,
        homeController.genFakeAlarmModel(),
        true,
        excludedAlarmIds: excludedIds,
        isExcluded: homeController.isIgnoredSharedAlarmBlocked,
      ),
      isBlocked: homeController.isSharedCandidateBlocked,
    );
    final AlarmModel firestoreLatestAlarm = selectedShared ??
        (homeController.genFakeAlarmModel()
          ..minutesSinceMidnight = -1
          ..isEnabled = false
          ..isSharedAlarmEnabled = false);
    AlarmModel latestAlarm = Utils.getFirstScheduledAlarm(
      isarLatestAlarm,
      firestoreLatestAlarm,
      treatCurrentMinuteAsPassed: true,
    );
    debugPrint('LATEST : ${latestAlarm.alarmTime}');

    return latestAlarm;
  }

  // Future<bool> checkWeatherCondition(
  //   LatLng location,
  //   List<int> weatherTypeInt,
  // ) async {
  //   List<WeatherTypes> weatherTypes =
  //       Utils.getWeatherTypesFromInt(weatherTypeInt);
  //   String? apiKey =
  //       await SecureStorageProvider().retrieveApiKey(ApiKeys.openWeatherMap);
  //   WeatherFactory weatherFactory = WeatherFactory(apiKey!);
  //   try {
  //     Weather weatherData = await weatherFactory.currentWeatherByLocation(
  //       location.latitude,
  //       location.longitude,
  //     );
  //     for (var weatherType in weatherTypes) {
  //       bool isConditionMet = false;
  //       switch (weatherType) {
  //         case WeatherTypes.sunny:
  //           isConditionMet =
  //               weatherData.weatherMain?.toLowerCase().contains('clear') ??
  //                   false;
  //           break;
  //         case WeatherTypes.cloudy:
  //           isConditionMet =
  //               weatherData.weatherMain?.toLowerCase().contains('cloud') ??
  //                   false;
  //           break;
  //         case WeatherTypes.rainy:
  //           isConditionMet =
  //               weatherData.weatherMain?.toLowerCase().contains('rain') ??
  //                   false;
  //           break;
  //         case WeatherTypes.windy:
  //           isConditionMet =
  //               weatherData.windSpeed != null && weatherData.windSpeed! >= 15;
  //           break;
  //         case WeatherTypes.stormy:
  //           isConditionMet =
  //               weatherData.weatherMain?.toLowerCase().contains('storm') ??
  //                   false;
  //           break;
  //       }
  //
  //       if (isConditionMet) {
  //         return true;
  //       }
  //     }
  //   } catch (e) {
  //     debugPrint('An error occurred while fetching the weather: $e');
  //   }
  //
  //   return false;
  // }

  @override
  void onInit() async {
    super.onInit();
    
    await IsarDb.fixMaxSnoozeCountInAlarms();
    
    currentlyRingingAlarm.value = homeController.genFakeAlarmModel();
    alarmChannel.setMethodCallHandler((call) async {
      if (call.method == 'alarmIgnoredInBackground') {
        final args = call.arguments as Map?;
        final alarmId = args?['alarmID']?.toString() ?? '';
        final isShared = args?['isSharedAlarm'] == true;
        final scheduledTriggerAtMs =
            (args?['scheduledTriggerAtMs'] as num?)?.toInt();
        if (alarmId.isNotEmpty) {
          await homeController.handleNativeIgnoredAlarm(
            alarmId: alarmId,
            isSharedAlarm: isShared,
            scheduledTriggerAtMs: scheduledTriggerAtMs,
          );
          await homeController.refreshUpcomingAlarms();
        }
        return;
      }
      if (call.method == 'appStartup') {
        bool shouldAlarmRing = call.arguments['shouldAlarmRing'];
        bool isSharedAlarm = call.arguments['isSharedAlarm'] ?? false;
        String? triggeredAlarmId = call.arguments['alarmID'] as String?;
        int? scheduledTriggerAtMs =
            (call.arguments['scheduledTriggerAtMs'] as num?)?.toInt();
        print(
          "shouldring: $shouldAlarmRing, isSharedAlarm: $isSharedAlarm, alarmID: $triggeredAlarmId",
        );
        
        // This indicates the app was started through native code
        if (shouldAlarmRing == true) {
          shouldNavigate = false;
          bool isAlarmIgnored = call.arguments['alarmIgnore'];

          // This exists to implement auto-cancellation using screen for the alarm
          if (isAlarmIgnored == true) {
            shouldAlarmRing = false;
          }
          
          if (shouldAlarmRing) {
            // Get the currently ringing alarm based on its type
            if (isSharedAlarm) {
              // Get shared alarm from Firestore
              UserModel? userModel = await SecureStorageProvider().retrieveUserModel();
              AlarmModel sharedAlarmModel = homeController.genFakeAlarmModel();
              currentlyRingingAlarm.value = await FirestoreDb.getLatestAlarm(
                userModel,
                sharedAlarmModel,
                false,
                triggeredAlarmId: triggeredAlarmId,
              );
              debugPrint('Using SHARED alarm for ring screen: ${currentlyRingingAlarm.value.alarmTime}');
            } else {
              // Get local alarm from Isar
              currentlyRingingAlarm.value = await getCurrentlyRingingAlarm(
                triggeredAlarmId: triggeredAlarmId,
              );
              debugPrint('Using LOCAL alarm for ring screen: ${currentlyRingingAlarm.value.alarmTime}');
            }

            if (currentlyRingingAlarm.value.minutesSinceMidnight < 0 ||
                !currentlyRingingAlarm.value.isEnabled) {
              debugPrint(
                'Skipping alarm ring screen: triggered alarm ($triggeredAlarmId) is disabled or missing',
              );
              Get.offNamed('/bottom-navigation-bar');
              return;
            }

            if (shouldSkipStaleTrigger(
              alarm: currentlyRingingAlarm.value,
              scheduledTriggerAtMs: scheduledTriggerAtMs,
            )) {
              debugPrint(
                'Skipping stale ${isSharedAlarm ? "shared" : "local"} alarm trigger ($triggeredAlarmId, triggerAtMs=$scheduledTriggerAtMs)',
              );
              await homeController.refreshUpcomingAlarms();
              Get.offNamed('/bottom-navigation-bar');
              return;
            }

            // IMPORTANT: For shared alarms, don't refresh Firestore immediately
            // This prevents the "gone off" issue when the owner dismisses the alarm
            if (isSharedAlarm) {
              debugPrint('🔔 Shared alarm is firing - preventing immediate Firestore refresh');
              // Delay the Firestore refresh to allow alarm to ring properly
              homeController.handleSharedAlarmFiring();
            }
            
            // Set the flag in the alarm model to ensure correct handling downstream
            currentlyRingingAlarm.value.isSharedAlarmEnabled = isSharedAlarm;
            
            // Store the alarm type in HomeController for proper cleanup later
            homeController.lastScheduledAlarmIsShared = isSharedAlarm;
            
            // Update max snooze count from database if needed
            if (currentlyRingingAlarm.value.alarmID != null) {
              final dbAlarm = await IsarDb.getAlarm(currentlyRingingAlarm.value.isarId);
              if (dbAlarm != null && dbAlarm.maxSnoozeCount != currentlyRingingAlarm.value.maxSnoozeCount) {
                currentlyRingingAlarm.value.maxSnoozeCount = dbAlarm.maxSnoozeCount;
              }
            }
            
            // Navigate to the alarm ring screen
            Get.offNamed('/alarm-ring', arguments: currentlyRingingAlarm.value);
          } else {
            if (isSharedAlarm) {
              UserModel? userModel = await SecureStorageProvider().retrieveUserModel();
              AlarmModel sharedAlarmModel = homeController.genFakeAlarmModel();
              currentlyRingingAlarm.value = await FirestoreDb.getLatestAlarm(
                userModel,
                sharedAlarmModel,
                false,
                triggeredAlarmId: triggeredAlarmId,
              );
            } else {
              currentlyRingingAlarm.value = await getCurrentlyRingingAlarm(
                triggeredAlarmId: triggeredAlarmId,
              );
            }
            // If the alarm is set to NEVER repeat, disable it (or mark dismissed
            // per-user for shared alarms) before looking up the next alarm so it
            // does not get rescheduled as tomorrow's alarm.
            String? excludedIgnoredAlarmId;
            if (currentlyRingingAlarm.value.minutesSinceMidnight >= 0 &&
                currentlyRingingAlarm.value.isEnabled) {
              excludedIgnoredAlarmId = await homeController.ignoreAlarmOccurrence(
                currentlyRingingAlarm.value,
                isShared: isSharedAlarm,
                scheduledTriggerAtMs: scheduledTriggerAtMs,
              );
            }

            AlarmModel latestAlarm = await getNextAlarm(
              excludedAlarmId: excludedIgnoredAlarmId,
            );

            TimeOfDay latestAlarmTimeOfDay =
                Utils.stringToTimeOfDay(latestAlarm.alarmTime);
// This condition will never satisfy because this will only occur if fake mode
// is returned as latest alarm
            if (latestAlarm.isEnabled == false || latestAlarm.minutesSinceMidnight < 0) {
              debugPrint('STOPPED IF CONDITION with latest = '
                  '${latestAlarmTimeOfDay.toString()} and ');
              if (isSharedAlarm) {
                await homeController.clearSharedAlarmCache(
                  alarmId: currentlyRingingAlarm.value.firestoreId,
                  scheduledTriggerAtMs: scheduledTriggerAtMs,
                );
              }
              await alarmChannel.invokeMethod('cancelAllAlarms');
            } else {
              if (isSharedAlarm && !latestAlarm.isSharedAlarmEnabled) {
                await homeController.clearSharedAlarmCache(
                  alarmId: currentlyRingingAlarm.value.firestoreId,
                  scheduledTriggerAtMs: scheduledTriggerAtMs,
                );
              }
              final nowDateTime = DateTime.now();
              final nextOccurrence = Utils.getNextOccurrenceDateTime(
                latestAlarm,
                now: nowDateTime,
                treatCurrentMinuteAsPassed: true,
              );
              int intervaltoAlarm =
                  nextOccurrence.difference(nowDateTime).inMilliseconds;

              try {
                final rawOutcome = await alarmChannel.invokeMethod<dynamic>(
                  'scheduleAlarm',
                  HomeController.buildNativeScheduleArguments(
                    latestAlarm,
                    intervaltoAlarm,
                    isShared: latestAlarm.isSharedAlarmEnabled,
                    scheduledTriggerAtMs: nextOccurrence.millisecondsSinceEpoch,
                  ),
                );
                final outcome = HomeController.parseScheduleAlarmOutcome(rawOutcome);
                if (!outcome.isArmed) {
                  debugPrint('Native scheduleAlarm did not arm from splash: $rawOutcome');
                } else {
                  print("Scheduled...");
                }
              } on PlatformException catch (e) {
                print("Failed to schedule alarm: ${e.message}");
              }
            }
            SystemNavigator.pop();
            Get.offNamed('/bottom-navigation-bar');

            alarmChannel.invokeMethod('minimizeApp');
          }
        }
      }
    });
    // Process fast local ignores, install normal navigation immediately, and
    // replay shared ignores asynchronously without blocking app startup.
    await homeController.processPendingIgnoredAlarms(
      includeLocal: true,
      includeShared: false,
    );
    // Necessary when hot restarting
    Future.delayed(const Duration(seconds: 0), () {
      if (shouldNavigate == true) {
        Get.offNamed('/bottom-navigation-bar');
      }
    });
    unawaited(
      homeController.processPendingIgnoredAlarms(
        includeLocal: false,
        includeShared: true,
      ),
    );
  }
}
