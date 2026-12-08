import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/user_model.dart';
import 'package:ultimate_alarm_clock/app/data/providers/firestore_provider.dart';
import 'package:ultimate_alarm_clock/app/utils/timezone_utils.dart';
import 'package:ultimate_alarm_clock/app/utils/utils.dart';

// ignore: subtype_of_sealed_class
class _FakeSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  _FakeSnapshot(this._id, this._data);

  final String _id;
  final Map<String, dynamic> _data;

  @override
  String get id => _id;

  @override
  bool get exists => true;

  @override
  Map<String, dynamic>? data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

    test(
      'fromDocumentSnapshot ignores malformed mainAlarmTime when targetAlarmTime is valid',
      () {
        final user = UserModel(
          fullName: 'Member One',
          firstName: 'Member',
          lastName: 'One',
          email: 'member1@example.com',
          id: 'user-1',
        );
        final snapshot = _FakeSnapshot('doc-bad-main-time', {
          'alarmID': 'alarm-bad-main-time',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': 'not-a-time',
          'mainAlarmTime': 'bad-time',
          'isTimezoneEnabled': true,
          'timezoneId': 'America/New_York',
          'targetAlarmTime': '14:30',
          'targetAlarmDate': '2026-12-10',
          'alarmDate': '2026-12-10',
          'ringOn': false,
          'days': List<bool>.filled(7, false),
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
          'offsetDetails': <String, dynamic>{
            'user-1': <String, dynamic>{
              'offsetDuration': 30,
              'isOffsetBefore': false,
              'offsettedTime': 'not-a-time',
            },
          },
        });

        final alarm = AlarmModel.fromDocumentSnapshot(
          documentSnapshot: snapshot,
          user: user,
        );

        expect(alarm.isTimezoneEnabled, isTrue);
        expect(alarm.timezoneId, 'America/New_York');
        expect(alarm.targetAlarmTime, '15:00');
        expect(alarm.mainTargetAlarmTime, '14:30');
        expect(alarm.targetAlarmDate, '2026-12-10');
        expect(alarm.memberOffsetMinutes, 30);
        expect(alarm.memberOffsetBefore, isFalse);
      },
    );

    test(
      'shared payloads keep base alarmDate and ringOn independent of member offsets',
      () {
        final nonRingOnShared = AlarmModel.fromMap({
          'alarmID': 'shared-non-ring-on',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': '23:45',
          'mainAlarmTime': '23:45',
          'alarmDate': '2026-12-08',
          'mainAlarmDate': '',
          'ringOn': true,
          'mainRingOn': false,
          'days': [false, true, false, false, false, false, false],
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
          'offsetDetails': {
            'user-2': {
              'offsetDuration': 30,
              'isOffsetBefore': false,
              'offsettedTime': '00:15',
            },
          },
        });

        final toMapPayload = AlarmModel.toMap(nonRingOnShared);
        expect(toMapPayload['alarmTime'], '23:45');
        expect(toMapPayload['mainAlarmTime'], '23:45');
        expect(toMapPayload['alarmDate'], '');
        expect(toMapPayload['mainAlarmDate'], '');
        expect(toMapPayload['ringOn'], isFalse);
        expect(toMapPayload['mainRingOn'], isFalse);

        final ownerSavedShared = AlarmModel.fromMap({
          'alarmID': 'shared-owner-saved',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': '23:45',
          'mainAlarmTime': '23:45',
          'alarmDate': '',
          'mainAlarmDate': '',
          'ringOn': false,
          'mainRingOn': false,
          'days': [false, true, false, false, false, false, false],
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
          'offsetDetails': {
            'user-2': {
              'offsetDuration': 30,
              'isOffsetBefore': false,
              'offsettedTime': '00:15',
            },
          },
        });

        final updatePayload = FirestoreDb.buildSharedUpdatePayload(
          liveData: {
            'mainAlarmTime': '23:45',
            'alarmDate': '2026-12-11',
            'mainAlarmDate': '2026-12-11',
            'ringOn': true,
            'mainRingOn': true,
            'offsetDetails': {
              'user-2': {
                'offsetDuration': 30,
                'isOffsetBefore': false,
                'offsettedTime': '00:15',
              },
            },
          },
          alarmRecord: ownerSavedShared,
        );
        expect(updatePayload['alarmTime'], '23:45');
        expect(updatePayload['mainAlarmTime'], '23:45');
        expect(updatePayload['alarmDate'], '');
        expect(updatePayload['mainAlarmDate'], '');
        expect(updatePayload['ringOn'], isFalse);
        expect(updatePayload['mainRingOn'], isFalse);

        final explicitRingOnShared = AlarmModel.fromMap({
          'alarmID': 'shared-explicit-ring-on',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': '23:45',
          'mainAlarmTime': '23:45',
          'alarmDate': '2026-12-15',
          'mainAlarmDate': '2026-12-15',
          'ringOn': true,
          'mainRingOn': true,
          'days': List<bool>.filled(7, false),
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
        });

        final ringOnMap = AlarmModel.toMap(explicitRingOnShared);
        expect(ringOnMap['alarmDate'], '2026-12-15');
        expect(ringOnMap['mainAlarmDate'], '2026-12-15');
        expect(ringOnMap['ringOn'], isTrue);
        expect(ringOnMap['mainRingOn'], isTrue);
      },
    );

    test(
      'fromDocumentSnapshot recomputes shifted date and time despite stale offsettedTime and falls back when base time is unparseable',
      () {
        final user = UserModel(
          fullName: 'Member One',
          firstName: 'Member',
          lastName: 'One',
          email: 'member1@example.com',
          id: 'user-1',
        );

        final recomputedSnapshot = _FakeSnapshot('doc-stale-offset', {
          'alarmID': 'shared-stale-offset',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': '08:00',
          'mainAlarmTime': '23:30',
          'alarmDate': '2026-12-10',
          'mainAlarmDate': '2026-12-10',
          'ringOn': true,
          'mainRingOn': true,
          'days': List<bool>.filled(7, false),
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
          'offsetDetails': {
            'user-1': {
              'offsetDuration': 45,
              'isOffsetBefore': false,
              'offsettedTime': '08:00',
            },
          },
        });

        final recomputed = AlarmModel.fromDocumentSnapshot(
          documentSnapshot: recomputedSnapshot,
          user: user,
        );
        expect(recomputed.alarmTime, '00:15');
        expect(recomputed.minutesSinceMidnight, 15);
        expect(recomputed.alarmDate.trim(), '2026-12-11');
        expect(recomputed.ringOn, isTrue);
        expect(recomputed.mainAlarmTime, '23:30');
        expect(recomputed.mainAlarmDate, '2026-12-10');
        expect(recomputed.mainRingOn, isTrue);

        final fallbackSnapshot = _FakeSnapshot('doc-fallback-offset', {
          'alarmID': 'shared-fallback-offset',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': 'bad-time',
          'mainAlarmTime': 'bad-main-time',
          'alarmDate': '',
          'ringOn': false,
          'days': List<bool>.filled(7, false),
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
          'offsetDetails': {
            'user-1': {
              'offsetDuration': 45,
              'isOffsetBefore': false,
              'offsettedTime': '06:45',
            },
          },
        });

        final fallback = AlarmModel.fromDocumentSnapshot(
          documentSnapshot: fallbackSnapshot,
          user: user,
        );
        expect(fallback.alarmTime, '06:45');
        expect(fallback.minutesSinceMidnight, 405);
      },
    );

    test(
      'AlarmModel.fromMapSQFlite factory decodes SQLite days mask and restores firestoreId',
      () {
        final decoded = AlarmModel.fromMapSQFlite({
          'firestoreId': 'shared-doc-42',
          'alarmTime': '07:15',
          'alarmID': 'local-row-42',
          'isEnabled': 1,
          'isLocationEnabled': 0,
          'locationConditionType': 2,
          'isSharedAlarmEnabled': 1,
          'isWeatherEnabled': 0,
          'weatherConditionType': 2,
          'activityConditionType': 2,
          'location': '0.0,0.0',
          'activityInterval': 0,
          'minutesSinceMidnight': 435,
          // Sunday-first SQLite string: Sun=1, Mon=0, Tue=1, Wed..Sat=0
          'days': '1010000',
          'weatherTypes': '[]',
          'isMathsEnabled': 0,
          'mathsDifficulty': 0,
          'numMathsQuestions': 0,
          'isShakeEnabled': 0,
          'shakeTimes': 0,
          'isQrEnabled': 0,
          'qrValue': '',
          'isPedometerEnabled': 0,
          'numberOfSteps': 0,
          'intervalToAlarm': 12345,
          'isActivityEnabled': 0,
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'lastEditedUserId': 'owner-1',
          'mutexLock': 0,
          'mainAlarmTime': '07:15',
          'label': 'SQLite Sync',
          'isOneTime': 0,
          'snoozeDuration': 5,
          'maxSnoozeCount': 3,
          'gradient': 0,
          'ringtoneName': 'Default',
          'note': '',
          'deleteAfterGoesOff': 0,
          'showMotivationalQuote': 0,
          'volMin': 0.0,
          'volMax': 1.0,
          'activityMonitor': 0,
          'alarmDate': '2026-12-08',
          'profile': 'Default',
          'isGuardian': 0,
          'guardianTimer': 0,
          'guardian': '',
          'isCall': 0,
          'ringOn': 0,
        });

        expect(decoded.firestoreId, 'shared-doc-42');
        expect(decoded.alarmID, 'local-row-42');
        expect(decoded.isSharedAlarmEnabled, isTrue);
        // Monday-first List<bool>: [Mon=false, Tue=true, Wed=false, Thu=false, Fri=false, Sat=false, Sun=true]
        expect(
          decoded.days,
          [false, true, false, false, false, false, true],
        );
      },
    );

    test(
      'scheduleVersion parses from DocumentSnapshot/map and increments in buildSharedUpdatePayload',
      () {
        final user = UserModel(
          fullName: 'Owner',
          firstName: 'Owner',
          lastName: 'User',
          email: 'owner@example.com',
          id: 'owner-1',
        );
        final snapshot = _FakeSnapshot('shared-ver-1', {
          'alarmID': 'alarm-ver-1',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': '08:00',
          'mainAlarmTime': '08:00',
          'minutesSinceMidnight': 480,
          'days': [true, false, false, true, false, false, false],
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
          'scheduleVersion': 4,
        });
        final parsed = AlarmModel.fromDocumentSnapshot(
          documentSnapshot: snapshot,
          user: user,
        );
        expect(parsed.scheduleVersion, 4);

        final edited = AlarmModel.fromMap({
          'firestoreId': 'shared-ver-1',
          'alarmID': 'alarm-ver-1',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': '08:00',
          'mainAlarmTime': '08:00',
          'minutesSinceMidnight': 480,
          'days': [false, false, false, true, false, false, false],
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
          'scheduleVersion': 4,
        });
        final payload = FirestoreDb.buildSharedUpdatePayload(
          liveData: snapshot.data(),
          alarmRecord: edited,
        );
        expect(payload['scheduleVersion'], 5);
        expect(payload['dismissedByUsers'], isEmpty);
      },
    );
  });
}
