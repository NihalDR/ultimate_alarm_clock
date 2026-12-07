import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/utils/timezone_utils.dart';
import 'package:ultimate_alarm_clock/app/utils/utils.dart';

void main() {
  group('AlarmModel serialization and coercion', () {
    test('fromMap handles partial maps with safe defaults', () {
      final alarm = AlarmModel.fromMap({
        'alarmTime': '07:30',
        'minutesSinceMidnight': 450,
        'days': [true, false, true, false, false, false, false],
      });

      expect(alarm.alarmTime, '07:30');
      expect(alarm.minutesSinceMidnight, 450);
      expect(
        alarm.days,
        [true, false, true, false, false, false, false],
      );
      expect(alarm.isEnabled, isTrue);
      expect(alarm.isSharedAlarmEnabled, isFalse);
      expect(alarm.mainAlarmTime, isNull);
      expect(alarm.maxSnoozeCount, 3);
      expect(alarm.volMin, 0.0);
      expect(alarm.volMax, 1.0);
      expect(alarm.sunriseDuration, 30);
      expect(alarm.smartControlCombinationType, 0);
    });

    test(
      'fromMap derives minutesSinceMidnight from alarmTime when omitted',
      () {
      final alarm = AlarmModel.fromMap({
        'alarmTime': '07:45',
      });
      final emptyTime = AlarmModel.fromMap({
        'alarmTime': '',
      });

      expect(alarm.alarmTime, '07:45');
      expect(alarm.minutesSinceMidnight, 465);
      expect(emptyTime.alarmTime, '00:00');
      expect(emptyTime.minutesSinceMidnight, 0);
    });

    test('fromMap converts map-based offsetDetails into list format', () {
      final alarm = AlarmModel.fromMap({
        'alarmTime': '08:00',
        'minutesSinceMidnight': 480,
        'isSharedAlarmEnabled': true,
        'offsetDetails': {
          'user-1': {
            'offsetDuration': 15,
            'offsettedTime': '08:15',
            'isOffsetBefore': false,
          },
        },
      });

      expect(alarm.isSharedAlarmEnabled, isTrue);
      expect(alarm.mainAlarmTime, '08:00');
      expect(alarm.offsetDetails, isNotNull);
      expect(alarm.offsetDetails, hasLength(1));
      expect(alarm.offsetDetails!.first['userId'], 'user-1');
      expect(alarm.offsetDetails!.first['offsetDuration'], 15);
      expect(alarm.offsetDetails!.first['offsettedTime'], '08:15');
    });

    test('toJson and fromJson round-trip shared and custom fields', () {
      final original = AlarmModel.fromMap({
        'firestoreId': 'doc-42',
        'alarmID': 'alarm-42',
        'alarmTime': '06:45',
        'mainAlarmTime': '06:30',
        'minutesSinceMidnight': 405,
        'days': [true, true, true, true, true, false, false],
        'isSharedAlarmEnabled': true,
        'offsetDetails': [
          {
            'userId': 'user-42',
            'offsetDuration': 15,
            'offsettedTime': '06:45',
            'isOffsetBefore': false,
          },
        ],
        'smartControlCombinationType': 1,
        'isSunriseEnabled': true,
        'sunriseDuration': 20,
      });

      final json = AlarmModel.toJson(original);
      final decoded = AlarmModel.fromJson(json, null);

      expect(decoded.firestoreId, 'doc-42');
      expect(decoded.alarmID, 'alarm-42');
      expect(decoded.alarmTime, '06:45');
      expect(decoded.mainAlarmTime, '06:30');
      expect(decoded.minutesSinceMidnight, 405);
      expect(
        decoded.days,
        [true, true, true, true, true, false, false],
      );
      expect(decoded.isSharedAlarmEnabled, isTrue);
      expect(decoded.offsetDetails?.first['userId'], 'user-42');
      expect(decoded.smartControlCombinationType, 1);
      expect(decoded.isSunriseEnabled, isTrue);
      expect(decoded.sunriseDuration, 20);
    });

    test(
      'Isar AlarmModelSchema persists timezone fields and restores 08:00 UTC on Kolkata device',
      () async {
        final packageConfigFile = File('.dart_tool/package_config.json');
        expect(packageConfigFile.existsSync(), isTrue);
        final packageConfig = jsonDecode(
          packageConfigFile.readAsStringSync(),
        ) as Map<String, dynamic>;
        final packages = packageConfig['packages'] as List<dynamic>;
        final isarLibsPkg = packages.cast<Map<String, dynamic>>().firstWhere(
              (pkg) => pkg['name'] == 'isar_flutter_libs',
            );
        final rootUri = Uri.parse(isarLibsPkg['rootUri'] as String);
        final pkgDir = rootUri.isAbsolute
            ? Directory.fromUri(rootUri)
            : Directory.fromUri(
                packageConfigFile.uri.resolve(rootUri.toString()),
              );
        if (!Platform.isLinux && !Platform.isMacOS && !Platform.isWindows) {
          markTestSkipped('Isar Core test requires Linux, macOS, or Windows');
          return;
        }
        final libPath = Platform.isLinux
            ? '${pkgDir.path}/linux/libisar.so'
            : Platform.isMacOS
                ? '${pkgDir.path}/macos/libisar.dylib'
                : '${pkgDir.path}/windows/isar.dll';
        expect(
          File(libPath).existsSync(),
          isTrue,
          reason: 'Expected Isar native library at $libPath',
        );
        await Isar.initializeIsarCore(libraries: {Abi.current(): libPath});
        await TimezoneUtils.init();

        final tempDir = await Directory.systemTemp.createTemp('isar_tz_test_');
        final isar = await Isar.open(
          [AlarmModelSchema],
          directory: tempDir.path,
          name: 'tz_round_trip_${DateTime.now().microsecondsSinceEpoch}',
        );
        try {
          final saveSchedule = TimezoneUtils.resolveScheduleWithOffset(
            selectedTime: DateTime(2026, 6, 8, 8, 0),
            selectedDate: DateTime(2026, 6, 8),
            isFutureDate: false,
            isTimezoneEnabled: true,
            targetTimezoneId: 'UTC',
            localTimezoneId: 'Asia/Kolkata',
            applyOffset: false,
            offsetDuration: 0,
            isOffsetBefore: true,
            now: DateTime(2026, 6, 8, 12, 0),
          );
          expect(saveSchedule.baseDateTime, DateTime(2026, 6, 8, 13, 30));

          final alarm = AlarmModel.fromMap({
            'alarmID': 'isar-tz-roundtrip',
            'alarmTime': '13:30',
            'mainAlarmTime': '13:30',
            'minutesSinceMidnight': 810,
            'days': List<bool>.filled(7, false),
            'isEnabled': true,
            'alarmDate': '2026-06-08 ',
            'ringOn': saveSchedule.ringOn,
            'isTimezoneEnabled': true,
            'timezoneId': 'UTC',
            'targetTimezoneOffset': -330,
            'smartControlCombinationType': 1,
            'targetAlarmTime': '08:00',
            'targetAlarmDate': '2026-06-08',
          });

          await isar.writeTxn(() async {
            await isar.alarmModels.put(alarm);
          });

          final reopened = await isar.alarmModels
              .filter()
              .alarmIDEqualTo('isar-tz-roundtrip')
              .findFirst();
          expect(reopened, isNotNull);
          expect(reopened!.isTimezoneEnabled, isTrue);
          expect(reopened.timezoneId, 'UTC');
          expect(reopened.targetTimezoneOffset, -330);
          expect(reopened.smartControlCombinationType, 1);
          expect(reopened.alarmTime, '13:30');
          expect(reopened.mainAlarmTime, '13:30');
          expect(reopened.minutesSinceMidnight, 810);
          expect(reopened.targetAlarmTime, '08:00');
          expect(reopened.targetAlarmDate, '2026-06-08');

          final reopenedDate = Utils.tryParseAlarmDate(reopened.alarmDate);
          final reopenedTime = Utils.stringToTimeOfDay(reopened.alarmTime);
          final reopenedMainTime = (reopened.mainAlarmTime != null &&
                  reopened.mainAlarmTime!.isNotEmpty)
              ? Utils.stringToTimeOfDay(reopened.mainAlarmTime!)
              : null;

          final restored = TimezoneUtils.restoreEditorScheduleFromLocal(
            storedAlarmDate: reopenedDate,
            storedAlarmTime: reopenedTime,
            storedMainAlarmTime: reopenedMainTime,
            isSharedAlarmEnabled: reopened.isSharedAlarmEnabled,
            offsetDuration: 0,
            isOffsetBefore: true,
            storedRingOn: reopened.ringOn,
            isTimezoneEnabled: reopened.isTimezoneEnabled,
            targetTimezoneId: reopened.timezoneId,
            localTimezoneId: 'Asia/Kolkata',
            now: DateTime(2026, 6, 8, 12, 0),
          );
          expect(restored.selectedDate, reopenedDate);
          expect(restored.selectedTime.hour, 8);
          expect(restored.selectedTime.minute, 0);
        } finally {
          await isar.close(deleteFromDisk: true);
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );
  });
}
