import 'package:cloud_firestore/cloud_firestore.dart' as firestore;
import 'package:flutter_test/flutter_test.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/user_model.dart';

// ignore: subtype_of_sealed_class
class _FakeDocumentSnapshot extends Fake
    implements firestore.DocumentSnapshot<Map<String, dynamic>> {
  _FakeDocumentSnapshot(this._id, this._data);

  final String _id;
  final Map<String, dynamic>? _data;

  @override
  String get id => _id;

  @override
  Map<String, dynamic>? data() => _data;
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
      final alarmWithSeconds = AlarmModel.fromMap({
        'alarmTime': '07:45:30',
      });
      final invalidSeconds = AlarmModel.fromMap({
        'alarmTime': '07:45:99',
      });
      final emptyTime = AlarmModel.fromMap({
        'alarmTime': '',
      });

      expect(alarm.alarmTime, '07:45');
      expect(alarm.minutesSinceMidnight, 465);
      expect(alarmWithSeconds.minutesSinceMidnight, 465);
      expect(invalidSeconds.minutesSinceMidnight, 0);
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
      'fromDocumentSnapshot applies per-user offsetDetails and defaults',
      () {
      final user = UserModel(
        fullName: 'Test User',
        firstName: 'Test',
        lastName: 'User',
        email: 'test@example.com',
        id: 'member-1',
      );
      final snapshot = _FakeDocumentSnapshot('fs-99', {
        'firestoreId': 'fs-99',
        'alarmID': 'local-99',
        'alarmTime': '08:00',
        'isSharedAlarmEnabled': true,
        'days': [true, false, false, false, false, false, false],
        'offsetDetails': {
          'member-1': {
            'offsetDuration': 20,
            'offsettedTime': '23:50', // Stale after the owner edited the time.
            'isOffsetBefore': true,
          },
        },
      });

      final model = AlarmModel.fromDocumentSnapshot(
        documentSnapshot: snapshot,
        user: user,
      );

      expect(model.mainAlarmTime, '08:00');
      expect(model.alarmTime, '07:40');
      expect(model.minutesSinceMidnight, 460);
      final saved = AlarmModel.toMap(model);
      expect(saved['alarmTime'], '08:00');
      expect(saved['minutesSinceMidnight'], 480);
      final reloaded = AlarmModel.fromDocumentSnapshot(
        documentSnapshot: _FakeDocumentSnapshot('fs-99', saved),
        user: user,
      );
      expect(reloaded.alarmTime, '07:40');
      expect(model.isSharedAlarmEnabled, isTrue);
      expect(model.days.first, isTrue);
    });

    test(
      'fromDocumentSnapshot tracks midnight-crossing offsets without '
      'mutating base schedule',
      () {
        final user = UserModel(
          fullName: 'Test User',
          firstName: 'Test',
          lastName: 'User',
          email: 'test@example.com',
          id: 'member-1',
        );
        final beforeSnapshot = _FakeDocumentSnapshot('fs-before', {
          'firestoreId': 'fs-before',
          'alarmID': 'local-before',
          'alarmTime': '00:10',
          'isSharedAlarmEnabled': true,
          'alarmDate': '2026-12-07',
          'ringOn': true,
          'days': [true, false, false, false, false, false, false],
          'offsetDetails': {
            'member-1': {
              'offsetDuration': 20,
              'offsettedTime': '23:50',
              'isOffsetBefore': true,
            },
          },
        });

        final beforeModel = AlarmModel.fromDocumentSnapshot(
          documentSnapshot: beforeSnapshot,
          user: user,
        );
        expect(beforeModel.mainAlarmTime, '00:10');
        expect(beforeModel.alarmTime, '23:50');
        expect(beforeModel.minutesSinceMidnight, 1430);
        expect(beforeModel.personalOffsetMinutes, -20);
        expect(AlarmModel.toMap(beforeModel)['alarmTime'], '00:10');
        expect(beforeModel.alarmDate, '2026-12-07');
        expect(beforeModel.days.first, isTrue);

        final afterSnapshot = _FakeDocumentSnapshot('fs-after', {
          'firestoreId': 'fs-after',
          'alarmID': 'local-after',
          'alarmTime': '23:50',
          'isSharedAlarmEnabled': true,
          'days': [false, false, false, false, false, false, true],
          'offsetDetails': {
            'member-1': {
              'offsetDuration': 20,
              'offsettedTime': '00:10',
              'isOffsetBefore': false,
            },
          },
        });

        final afterModel = AlarmModel.fromDocumentSnapshot(
          documentSnapshot: afterSnapshot,
          user: user,
        );
        expect(afterModel.mainAlarmTime, '23:50');
        expect(afterModel.alarmTime, '00:10');
        expect(afterModel.minutesSinceMidnight, 10);
        expect(afterModel.personalOffsetMinutes, 20);
        expect(AlarmModel.toMap(afterModel)['alarmTime'], '23:50');
        expect(afterModel.days.last, isTrue);
      },
    );

    test('toSQFliteMap and fromMapSQFlite round-trip schedule fields', () {
      final original = AlarmModel.fromMap({
        'alarmID': 'sql-7',
        'alarmTime': '06:15',
        'minutesSinceMidnight': 375,
        'days': [true, false, true, false, false, false, false],
        'alarmDate': '2026-12-09',
        'ringOn': true,
        'isEnabled': true,
      });

      final sqlMap = original.toSQFliteMap();
      // SQLite encodes days in Sunday-first order (`Mon+Wed` -> `0101000`).
      expect(sqlMap['days'], '0101000');
      final decoded = AlarmModel.fromMap({}).fromMapSQFlite(sqlMap);

      expect(decoded.alarmID, 'sql-7');
      expect(decoded.alarmTime, '06:15');
      expect(decoded.minutesSinceMidnight, 375);
      expect(decoded.days, [true, false, true, false, false, false, false]);
      expect(decoded.alarmDate, '2026-12-09');
      expect(decoded.ringOn, isTrue);
      expect(decoded.isEnabled, isTrue);
    });
  });
}
