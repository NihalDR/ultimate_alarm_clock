import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/user_model.dart';
import 'package:ultimate_alarm_clock/app/data/providers/firestore_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/isar_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/secure_storage_provider.dart';

import '../../home/controllers/home_controller.dart';

class SplashScreenController extends GetxController {
  MethodChannel alarmChannel = const MethodChannel('ulticlock');
  MethodChannel timerChannel = const MethodChannel('timer');

  bool shouldAlarmRing = true;
  bool shouldNavigate = true;
  HomeController homeController = Get.find<HomeController>();
  late Rx<AlarmModel> currentlyRingingAlarm =
      homeController.genFakeAlarmModel().obs;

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

  Future<void> _reconcileNextAlarmAfterRejectedTrigger({
    required bool isSharedAlarm,
  }) async {
    try {
      await homeController.scheduleNextAlarm(
        shared: isSharedAlarm,
        user: isSharedAlarm ? await SecureStorageProvider().retrieveUserModel() : null,
        force: true,
      );
    } catch (e) {
      debugPrint('Failed to reconcile next alarm after stale trigger: $e');
    }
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
      if (call.method == 'appStartup') {
        bool shouldAlarmRing = call.arguments['shouldAlarmRing'];
        bool isSharedAlarm = call.arguments['isSharedAlarm'] ?? false;
        String? triggeredAlarmId = call.arguments['alarmID'] as String?;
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
                'Resolved firing alarm is missing or disabled, navigating home',
              );
              await _reconcileNextAlarmAfterRejectedTrigger(
                isSharedAlarm: isSharedAlarm,
              );
              Get.offNamed('/bottom-navigation-bar');
              return;
            }

            // IMPORTANT: For shared alarms, don't refresh Firestore immediately
            // This prevents the "gone off" issue when the owner dismisses the alarm
            if (isSharedAlarm) {
              debugPrint('🔔 Shared alarm is firing - preventing immediate Firestore refresh');
              homeController.handleSharedAlarmFiring();
            }

            // Set the flag in the alarm model to ensure correct handling downstream
            currentlyRingingAlarm.value.isSharedAlarmEnabled = isSharedAlarm;
            
            // Store the alarm type in HomeController for proper cleanup later
            homeController.lastScheduledAlarmIsShared = isSharedAlarm;
            
            // Update max snooze count from database if needed
            if (!isSharedAlarm && currentlyRingingAlarm.value.isarId > 0) {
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
            // If the alarm is set to NEVER repeat, disable it before looking up
            // the next alarm so it does not get rescheduled as tomorrow's alarm.
            if (currentlyRingingAlarm.value.minutesSinceMidnight >= 0 &&
                currentlyRingingAlarm.value.isEnabled) {
              currentlyRingingAlarm.value.isSharedAlarmEnabled = isSharedAlarm;
              if (currentlyRingingAlarm.value.days
                  .every((element) => element == false)) {
                currentlyRingingAlarm.value.isEnabled = false;

                if (currentlyRingingAlarm.value.isSharedAlarmEnabled == false) {
                  await IsarDb.updateAlarm(currentlyRingingAlarm.value);
                } else {
                  await FirestoreDb.updateAlarm(
                    currentlyRingingAlarm.value.ownerId,
                    currentlyRingingAlarm.value,
                  );
                }
              }
            }

            await _reconcileNextAlarmAfterRejectedTrigger(isSharedAlarm: isSharedAlarm);
            SystemNavigator.pop();
            Get.offNamed('/bottom-navigation-bar');

            alarmChannel.invokeMethod('minimizeApp');
          }
        }
      }
    });
    // Necessary when hot restarting
    Future.delayed(const Duration(seconds: 0), () {
      if (shouldNavigate == true) {
        Get.offNamed('/bottom-navigation-bar');
      }
    });
  }
}
