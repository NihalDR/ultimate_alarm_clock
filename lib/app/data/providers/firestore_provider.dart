import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/user_model.dart';
import 'package:ultimate_alarm_clock/app/data/providers/isar_provider.dart';
import 'package:ultimate_alarm_clock/app/utils/timezone_utils.dart';
import 'package:ultimate_alarm_clock/app/utils/utils.dart';
import 'package:sqflite/sqflite.dart';

import '../../modules/home/controllers/home_controller.dart';
import 'get_storage_provider.dart';

class FirestoreDb {
  static final FirebaseFirestore _firebaseFirestore =
      FirebaseFirestore.instance;

  static final CollectionReference _usersCollection =
      FirebaseFirestore.instance.collection('users');

  static final _firebaseAuthInstance = FirebaseAuth.instance;

  static final storage = Get.find<GetStorageProvider>();

  Future<Database?> getSQLiteDatabase() async {
    Database? db;

    final dir = await getDatabasesPath();
    final dbPath = '$dir/alarms.db';
    print(dir);
    db = await openDatabase(
      dbPath,
      version: 7,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return db;
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    await IsarDb.upgradeAlarmsTable(db, oldVersion, newVersion);
  }

  Future<void> _onCreate(Database db, int version) async {
    await IsarDb.createAlarmsTable(db);
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ringtones (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ringtoneName TEXT NOT NULL,
        ringtonePath TEXT NOT NULL,
        currentCounterOfUsage INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  static CollectionReference _alarmsCollection(UserModel? user) {
    // Always use sharedAlarms collection since we're using shared alarm functionality
    return _firebaseFirestore.collection('sharedAlarms');
  }

  static Future<void> addUser(UserModel userModel) async {
    try {
      debugPrint('🔥 Attempting to add user to Firestore:');
      debugPrint('   - User ID: ${userModel.id}');
      debugPrint('   - Firebase Auth User: ${_firebaseAuthInstance.currentUser?.uid}');
      debugPrint('   - User Email: ${userModel.email}');
      
      final DocumentReference docRef = _usersCollection.doc(userModel.id);
      final user = await docRef.get();
      
      if (!user.exists) {
        // Ensure receivedItems is initialized as an empty array
        Map<String, dynamic> userData = userModel.toJson();
        userData['receivedItems'] = userData['receivedItems'] ?? [];
        
        debugPrint('🔥 Creating new user document...');
        await docRef.set(userData);
        debugPrint('✅ Created new user document with receivedItems: ${userModel.id}');
      } else {
        // Check if existing user has receivedItems field, add it if missing
        final data = user.data() as Map<String, dynamic>?;
        if (data != null && !data.containsKey('receivedItems')) {
          debugPrint('🔥 Adding receivedItems field to existing user...');
          await docRef.update({'receivedItems': []});
          debugPrint('✅ Added receivedItems field to existing user: ${userModel.id}');
        } else {
          debugPrint('✅ User document already exists with receivedItems: ${userModel.id}');
        }
      }
    } catch (e) {
      debugPrint('❌ Error adding user to Firestore: $e');
      rethrow;
    }
  }

  static addAlarm(UserModel? user, AlarmModel alarmRecord) async {
    if (user == null) {
      return alarmRecord;
    }
    
    if (alarmRecord.isSharedAlarmEnabled) {
      // Create shared alarm in Firestore
      await _firebaseFirestore
          .collection('sharedAlarms')
          .add(AlarmModel.toMap(alarmRecord))
          .then((value) => alarmRecord.firestoreId = value.id);
      debugPrint('✅ Created shared alarm in Firestore: ${alarmRecord.firestoreId}');
      
      // Detailed shared alarm creation log (NORMAL - always visible) 
      String detailedMessage = IsarDb.buildDetailedAlarmCreationMessage(alarmRecord, 'SHARED');
      await IsarDb().insertLog(
        detailedMessage,
        status: Status.success,
        type: LogType.normal,
      );
    } else {
      // Create local alarm in SQLite
      final sql = await FirestoreDb().getSQLiteDatabase();
      try {
        await sql!.insert('alarms', alarmRecord.toSQFliteMap());
      } catch (e) {
        if (IsarDb.hasMissingOptionalAlarmColumnError(e)) {
          await sql!.insert(
            'alarms',
            IsarDb.stripOptionalSqliteAlarmColumns(
              alarmRecord.toSQFliteMap(),
            ),
          );
          debugPrint(
            'insert success (backward compatibility)',
          );
        } else {
          rethrow;
        }
      }
      debugPrint('✅ Created normal alarm in SQLite');
    }
    
    return alarmRecord;
  }

  static Future<UserModel?> fetchUserDetails(String userId) async {
    final DocumentSnapshot userSnapshot =
        await _usersCollection.doc(userId).get();

    if (userSnapshot.exists) {
      final UserModel user =
          UserModel.fromJson(userSnapshot.data() as Map<String, dynamic>);
      return user;
    }

    return null;
  }

  static Future<bool> doesAlarmExist(UserModel? user, String alarmID) async {
    QuerySnapshot snapshot = await _alarmsCollection(user)
        .where('alarmID', isEqualTo: alarmID)
        .limit(1)
        .get();

    return snapshot.docs.isNotEmpty;
  }

  static Future<AlarmModel> getTriggeredAlarm(
    UserModel? user,
    String time,
  ) async {
    HomeController homeController = Get.find<HomeController>();
    if (user == null) return homeController.genFakeAlarmModel();
    QuerySnapshot snapshot = await _alarmsCollection(user)
        .where('isEnabled', isEqualTo: true)
        .where('alarmTime', isEqualTo: time)
        .get();

    List list = snapshot.docs.map((DocumentSnapshot document) {
      return AlarmModel.fromDocumentSnapshot(
        documentSnapshot: document,
        user: user,
      );
    }).toList();

    return list[0];
  }

  static bool isRawDataDismissedByUser(
    Map<String, dynamic> rawData,
    String userId,
  ) {
    if (userId.isEmpty) return false;
    final storedRevision =
        rawData['dismissalScheduleRevision']?.toString().trim() ?? '';
    if (storedRevision.isNotEmpty) {
      final docRevision = Utils.scheduleRevisionKey(
        AlarmModel.fromMap(rawData),
        includeMemberOffsets: false,
      );
      if (storedRevision != docRevision) {
        return false;
      }
    }
    final dismissed = rawData['dismissedByUsers'];
    if (dismissed is List) {
      return dismissed.any((id) => id?.toString() == userId);
    }
    return false;
  }

  static bool isDocDismissedByUser(DocumentSnapshot doc, String userId) {
    if (userId.isEmpty) return false;
    final rawData = doc.data();
    if (rawData is! Map) return false;
    return isRawDataDismissedByUser(
      Map<String, dynamic>.from(rawData),
      userId,
    );
  }

  static Set<String> _allAcceptedSharedUsers(Map<String, dynamic> data) {
    final ownerId = data['ownerId']?.toString() ?? '';
    final offsetDetailsRaw = data['offsetDetails'];
    final acceptedUsers = <String>{};

    if (offsetDetailsRaw is Map) {
      final offsetDetails = Map<String, dynamic>.from(offsetDetailsRaw);
      acceptedUsers.addAll(offsetDetails.keys.map((k) => k.toString()));
    } else if (offsetDetailsRaw is List) {
      for (final item in offsetDetailsRaw) {
        if (item is Map && item.containsKey('userId')) {
          final id = item['userId']?.toString() ?? '';
          if (id.isNotEmpty) {
            acceptedUsers.add(id);
          }
        }
      }
    }

    final allUsers = <String>{};
    if (ownerId.isNotEmpty) {
      allUsers.add(ownerId);
    }
    allUsers.addAll(acceptedUsers);
    return allUsers;
  }

  static Future<AlarmModel> getLatestAlarm(
    UserModel? user,
    AlarmModel alarmRecord,
    bool wantNextAlarm, {
    String? triggeredAlarmId,
    String? excludedAlarmId,
    Set<String>? excludedAlarmIds,
    bool Function(AlarmModel)? isExcluded,
    DateTime? now,
  }) async {
    if (user == null) {
      alarmRecord
        ..minutesSinceMidnight = -1
        ..isEnabled = false;
      return alarmRecord;
    }

    final currentTime = now ?? DateTime.now();

    QuerySnapshot snapshotSharedAlarms = await _firebaseFirestore
        .collection('sharedAlarms')
        .where('isEnabled', isEqualTo: true)
        .where(
          Filter.or(
            Filter('sharedUserIds', arrayContains: user.id),
            Filter('ownerId', isEqualTo: user.id),
          ),
        )
        .get();

    final alarms = snapshotSharedAlarms.docs
        .where((doc) => !isDocDismissedByUser(doc, user.id))
        .map((DocumentSnapshot document) {
      return AlarmModel.fromDocumentSnapshot(
        documentSnapshot: document,
        user: user,
      );
    }).where((alarm) {
      if (!wantNextAlarm) return true;
      final matchesExcludedSet = excludedAlarmIds != null &&
          ((alarm.firestoreId != null &&
                  excludedAlarmIds.contains(alarm.firestoreId)) ||
              (alarm.alarmID.isNotEmpty &&
                  excludedAlarmIds.contains(alarm.alarmID)));
      if (matchesExcludedSet) {
        return false;
      }
      if (isExcluded != null && isExcluded(alarm)) {
        return false;
      }
      return true;
    }).toList();

    if (!wantNextAlarm &&
        triggeredAlarmId != null &&
        triggeredAlarmId.isNotEmpty &&
        triggeredAlarmId != excludedAlarmId &&
        !(excludedAlarmIds?.contains(triggeredAlarmId) ?? false) &&
        !alarms.any(
          (alarm) =>
              alarm.alarmID == triggeredAlarmId ||
              alarm.firestoreId == triggeredAlarmId,
        )) {
      try {
        final doc = await _firebaseFirestore
            .collection('sharedAlarms')
            .doc(triggeredAlarmId)
            .get();
        if (doc.exists && !isDocDismissedByUser(doc, user.id)) {
          final triggeredAlarm = AlarmModel.fromDocumentSnapshot(
            documentSnapshot: doc,
            user: user,
          );
          final isMember = triggeredAlarm.ownerId == user.id ||
              (triggeredAlarm.sharedUserIds?.contains(user.id) ?? false);
          if (triggeredAlarm.isEnabled &&
              isMember &&
              (isExcluded == null || !isExcluded(triggeredAlarm))) {
            return triggeredAlarm;
          }
        }
      } catch (e) {
        debugPrint(
          'Failed direct lookup for triggered shared alarm $triggeredAlarmId: $e',
        );
      }
      alarmRecord
        ..minutesSinceMidnight = -1
        ..isEnabled = false;
      return alarmRecord;
    }

    return Utils.selectLatestAlarm(
      alarms,
      alarmRecord,
      wantNextAlarm: wantNextAlarm,
      triggeredAlarmId: triggeredAlarmId,
      excludedAlarmId: excludedAlarmId,
      now: currentTime,
    );
  }

  static Map<String, dynamic> buildSharedUpdatePayload({
    required Map<String, dynamic>? liveData,
    required AlarmModel alarmRecord,
  }) {
    final payload = AlarmModel.toMap(alarmRecord);
    if (alarmRecord.isSharedAlarmEnabled &&
        alarmRecord.memberOffsetMinutes != 0 &&
        alarmRecord.mainAlarmTime != null &&
        alarmRecord.mainAlarmTime!.isNotEmpty) {
      final mainTime =
          TimezoneUtils.parseTargetTimeOfDay(alarmRecord.mainAlarmTime!);
      if (mainTime != null) {
        payload['alarmTime'] = alarmRecord.mainAlarmTime!;
        payload['minutesSinceMidnight'] = Utils.timeOfDayToInt(mainTime);
      }
    }
    if (alarmRecord.isSharedAlarmEnabled &&
        alarmRecord.mainAlarmDate != null) {
      payload['alarmDate'] = alarmRecord.mainAlarmDate!;
      if (alarmRecord.mainAlarmDate!.isNotEmpty) {
        payload['mainAlarmDate'] = alarmRecord.mainAlarmDate!;
      }
    }
    if (alarmRecord.isSharedAlarmEnabled && alarmRecord.mainRingOn != null) {
      payload['ringOn'] = alarmRecord.mainRingOn!;
    }
    if (liveData == null) {
      return payload;
    }

    final liveMap = Map<String, dynamic>.from(liveData);
    liveMap.putIfAbsent(
      'firestoreId',
      () => alarmRecord.firestoreId ?? liveData['firestoreId'],
    );
    liveMap.putIfAbsent('alarmID', () => alarmRecord.alarmID);
    final liveAlarm = AlarmModel.fromMap(liveMap);
    final canonicalTarget = AlarmModel.fromMap(payload);

    final scheduleChanged =
        Utils.scheduleRevisionKey(liveAlarm, includeMemberOffsets: false) !=
            Utils.scheduleRevisionKey(
              canonicalTarget,
              includeMemberOffsets: false,
            );
    final reEnabled = !liveAlarm.isEnabled && alarmRecord.isEnabled;
    if (scheduleChanged || reEnabled) {
      payload['dismissedByUsers'] = <String>[];
      payload['dismissalScheduleRevision'] = Utils.scheduleRevisionKey(
        canonicalTarget,
        includeMemberOffsets: false,
      );
    } else {
      if (liveData.containsKey('dismissedByUsers')) {
        payload['dismissedByUsers'] = liveData['dismissedByUsers'];
      }
      if (liveData.containsKey('dismissalScheduleRevision')) {
        payload['dismissalScheduleRevision'] =
            liveData['dismissalScheduleRevision'];
      }
    }
    return payload;
  }

  /// Updates only the shared-alarm edit lock fields without touching schedule
  /// fields or clearing existing per-user dismissals.
  static Future<void> updateSharedAlarmLock(
    String? firestoreId, {
    required bool mutexLock,
    required String lastEditedUserId,
  }) async {
    if (firestoreId == null || firestoreId.isEmpty) {
      return;
    }
    await _firebaseFirestore.collection('sharedAlarms').doc(firestoreId).update({
      'mutexLock': mutexLock,
      'lastEditedUserId': lastEditedUserId,
    });
  }

  /// Runs best-effort SQLite mirror synchronization after Firestore has already
  /// committed so mirror failures never propagate as failed remote updates or
  /// block alarm rescheduling.
  static Future<bool> runPostCommitSqliteSync(
    Future<void> Function() syncSqlite,
  ) async {
    try {
      await syncSqlite();
      return true;
    } catch (e) {
      debugPrint(
        'WARNING: Firestore committed update, but SQLite mirror sync failed: $e',
      );
      return false;
    }
  }

  static final Map<String, int> _sqliteMirrorGenerations = <String, int>{};

  static int _bumpMirrorGeneration(String alarmKey) {
    if (alarmKey.isEmpty) return 0;
    final next = (_sqliteMirrorGenerations[alarmKey] ?? 0) + 1;
    _sqliteMirrorGenerations[alarmKey] = next;
    return next;
  }

  static Future<void> _writeSharedAlarmToSqlite(AlarmModel alarmRecord) async {
    final sql = await FirestoreDb().getSQLiteDatabase();
    final sqlmap = alarmRecord.toSQFliteMap();
    try {
      // Mirror to SQLite only after Firestore commits so failed edits never
      // leave an enabled divergent schedule behind.
      await sql!.update(
        'alarms',
        sqlmap,
        where: 'alarmID = ?',
        whereArgs: [alarmRecord.alarmID],
      );
    } catch (e) {
      if (IsarDb.hasMissingOptionalAlarmColumnError(e)) {
        await sql!.update(
          'alarms',
          IsarDb.stripOptionalSqliteAlarmColumns(sqlmap),
          where: 'alarmID = ?',
          whereArgs: [alarmRecord.alarmID],
        );
        debugPrint(
          'Updated alarm without new columns (backward compatibility)',
        );
      } else {
        rethrow;
      }
    }
  }

  /// Retries a failed post-commit SQLite mirror write only if no newer local
  /// mirror write or remote schedule/state edit has superseded [alarmRecord].
  static Future<({bool persisted, bool conflicted})> executeSharedMirrorRepair({
    required int expectedGeneration,
    required int Function() currentGeneration,
    required Future<bool> Function() isRemoteMatching,
    required Future<void> Function() writeSqlite,
  }) async {
    if (currentGeneration() != expectedGeneration) {
      return (persisted: false, conflicted: true);
    }
    try {
      final remoteMatches = await isRemoteMatching();
      if (!remoteMatches) {
        return (persisted: false, conflicted: true);
      }
      if (currentGeneration() != expectedGeneration) {
        return (persisted: false, conflicted: true);
      }
      await writeSqlite();
      return (persisted: true, conflicted: false);
    } catch (e) {
      debugPrint('Shared SQLite mirror repair failed: $e');
      return (persisted: false, conflicted: false);
    }
  }

  static AlarmModel canonicalSharedAlarmRecord(AlarmModel alarmRecord) {
    final canonicalPayload = buildSharedUpdatePayload(
      liveData: null,
      alarmRecord: alarmRecord,
    );
    return AlarmModel.fromMap(canonicalPayload);
  }

  static String? _resolveLocalMirrorUserId({String? explicitUserId}) {
    if (explicitUserId != null && explicitUserId.isNotEmpty) {
      return explicitUserId;
    }
    if (Get.isRegistered<HomeController>()) {
      final homeUserId = Get.find<HomeController>().userModel.value?.id;
      if (homeUserId != null && homeUserId.isNotEmpty) {
        return homeUserId;
      }
    }
    if (Firebase.apps.isNotEmpty) {
      final authUid = _firebaseAuthInstance.currentUser?.uid;
      if (authUid != null && authUid.isNotEmpty) {
        return authUid;
      }
    }
    return null;
  }

  static bool matchesRemoteSharedAlarmDocument(
    Map<String, dynamic> liveData,
    AlarmModel alarmRecord, {
    String? currentUserId,
  }) {
    final liveMap = Map<String, dynamic>.from(liveData);
    liveMap.putIfAbsent(
      'firestoreId',
      () => alarmRecord.firestoreId ?? liveData['firestoreId'],
    );
    liveMap.putIfAbsent('alarmID', () => alarmRecord.alarmID);
    final liveAlarm = AlarmModel.fromMap(liveMap);
    final canonicalRecord = canonicalSharedAlarmRecord(alarmRecord);
    if (canonicalRecord.isEnabled &&
        currentUserId != null &&
        currentUserId.isNotEmpty &&
        isRawDataDismissedByUser(liveData, currentUserId)) {
      return false;
    }
    return liveAlarm.isEnabled == canonicalRecord.isEnabled &&
        liveAlarm.label == canonicalRecord.label &&
        Utils.hasMatchingAlarmSchedule(liveAlarm, canonicalRecord);
  }

  static Future<bool> _isRemoteSharedAlarmMatching(
    AlarmModel alarmRecord, {
    String? currentUserId,
  }) async {
    final docId = alarmRecord.firestoreId;
    if (docId == null || docId.isEmpty) {
      return true;
    }
    final snapshot =
        await _firebaseFirestore.collection('sharedAlarms').doc(docId).get();
    if (!snapshot.exists) {
      return false;
    }
    final rawData = snapshot.data() as Map<String, dynamic>? ?? {};
    return matchesRemoteSharedAlarmDocument(
      rawData,
      alarmRecord,
      currentUserId: currentUserId,
    );
  }

  static String _sharedSerializationKey(AlarmModel alarmRecord) {
    if (alarmRecord.alarmID.isNotEmpty) {
      return alarmRecord.alarmID;
    }
    return alarmRecord.firestoreId ?? '';
  }

  static void _scheduleSharedMirrorRepair(
    AlarmModel alarmRecord, {
    required int expectedGeneration,
    int remainingAttempts = 2,
    String? mirrorUserId,
  }) {
    if (remainingAttempts <= 0) {
      return;
    }
    final lockKey = _sharedSerializationKey(alarmRecord);
    Future.delayed(const Duration(seconds: 5), () async {
      final outcome = await IsarDb.serializedAlarmWrite(
        lockKey,
        () => executeSharedMirrorRepair(
          expectedGeneration: expectedGeneration,
          currentGeneration: () => _sqliteMirrorGenerations[lockKey] ?? 0,
          isRemoteMatching: () => _isRemoteSharedAlarmMatching(
            alarmRecord,
            currentUserId: mirrorUserId,
          ),
          writeSqlite: () => _writeSharedAlarmToSqlite(alarmRecord),
        ),
      );
      if (!outcome.persisted && !outcome.conflicted) {
        _scheduleSharedMirrorRepair(
          alarmRecord,
          expectedGeneration: expectedGeneration,
          remainingAttempts: remainingAttempts - 1,
          mirrorUserId: mirrorUserId,
        );
      }
    });
  }

  static Future<void> updateAlarm(
    String? userId,
    AlarmModel alarmRecord, {
    String? mirrorUserId,
  }) async {
    final lockKey = _sharedSerializationKey(alarmRecord);
    final resolvedMirrorUserId =
        _resolveLocalMirrorUserId(explicitUserId: mirrorUserId);
    int expectedGeneration = 0;
    final sqliteSynced = await IsarDb.serializedAlarmWrite(
      lockKey,
      () async {
        await _firebaseFirestore.runTransaction((transaction) async {
          final docRef = _firebaseFirestore
              .collection('sharedAlarms')
              .doc(alarmRecord.firestoreId);
          final snapshot = await transaction.get(docRef);
          final payload = buildSharedUpdatePayload(
            liveData: snapshot.data(),
            alarmRecord: alarmRecord,
          );
          transaction.update(docRef, payload);
        });

        expectedGeneration = _bumpMirrorGeneration(lockKey);
        return runPostCommitSqliteSync(
          () => _writeSharedAlarmToSqlite(alarmRecord),
        );
      },
    );
    if (!sqliteSynced) {
      _scheduleSharedMirrorRepair(
        alarmRecord,
        expectedGeneration: expectedGeneration,
        mirrorUserId: resolvedMirrorUserId,
      );
    }
  }

  static Future<bool> hasEnabledSharedSqliteAlarm(String alarmId) async {
    if (alarmId.isEmpty) {
      return false;
    }
    final sql = await FirestoreDb().getSQLiteDatabase();
    final rows = await sql!.query(
      'alarms',
      columns: ['alarmID'],
      where: '(alarmID = ? OR firestoreId = ?) AND isEnabled = 1',
      whereArgs: [alarmId, alarmId],
    );
    return rows.isNotEmpty;
  }

  static Future<AlarmModel?> findEnabledSharedSqliteAlarm(
    String alarmId,
  ) async {
    if (alarmId.isEmpty) {
      return null;
    }
    final sql = await FirestoreDb().getSQLiteDatabase();
    final rows = await sql!.query(
      'alarms',
      where: '(alarmID = ? OR firestoreId = ?) AND isEnabled = 1',
      whereArgs: [alarmId, alarmId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = Map<String, dynamic>.from(rows.first);
    final template = AlarmModel(
      alarmTime: '00:00',
      minutesSinceMidnight: 0,
      alarmID: '',
      ownerId: '',
      ownerName: '',
      lastEditedUserId: '',
      mutexLock: false,
      days: List<bool>.filled(7, false),
      intervalToAlarm: 0,
      isActivityEnabled: false,
      locationConditionType: 2,
      isLocationEnabled: false,
      isSharedAlarmEnabled: true,
      isWeatherEnabled: false,
      weatherConditionType: 2,
      activityConditionType: 2,
      location: '0.0, 0.0',
      weatherTypes: const [],
      isMathsEnabled: false,
      mathsDifficulty: 0,
      numMathsQuestions: 0,
      isShakeEnabled: false,
      shakeTimes: 0,
      isQrEnabled: false,
      qrValue: '',
      isPedometerEnabled: false,
      numberOfSteps: 0,
      activityInterval: 0,
      mainAlarmTime: null,
      label: '',
      isOneTime: false,
      snoozeDuration: 0,
      gradient: 0,
      ringtoneName: 'Digital Alarm 1',
      note: '',
      deleteAfterGoesOff: false,
      showMotivationalQuote: false,
      volMax: 1.0,
      volMin: 0.0,
      activityMonitor: 0,
      ringOn: false,
      alarmDate: '',
      profile: 'Default',
      isGuardian: false,
      guardianTimer: 0,
      guardian: '',
      isCall: false,
      isSunriseEnabled: false,
      sunriseDuration: 30,
      sunriseIntensity: 1.0,
      sunriseColorScheme: 0,
    );
    return template.fromMapSQFlite(row)
      ..firestoreId = row['firestoreId']?.toString();
  }

  static Future<({AlarmModel alarm, bool isDismissedForUser})?>
      findSharedAlarmById(UserModel? user, String alarmId) async {
    if (alarmId.isEmpty) {
      return null;
    }
    DocumentSnapshot<Object?>? doc;
    final direct =
        await _firebaseFirestore.collection('sharedAlarms').doc(alarmId).get();
    if (direct.exists) {
      doc = direct;
    } else {
      final query = await _firebaseFirestore
          .collection('sharedAlarms')
          .where('alarmID', isEqualTo: alarmId)
          .limit(1)
          .get();
      if (query.docs.isNotEmpty) {
        doc = query.docs.first;
      }
    }
    if (doc == null || !doc.exists) {
      return null;
    }
    final alarm = AlarmModel.fromDocumentSnapshot(
      documentSnapshot: doc,
      user: user,
    );
    final isDismissedForUser = !alarm.isEnabled ||
        (user != null && user.id.isNotEmpty && isDocDismissedByUser(doc, user.id));
    return (alarm: alarm, isDismissedForUser: isDismissedForUser);
  }

  static ({String where, List<Object?> args}) _sharedAlarmSqlitePredicate(
    AlarmModel alarmRecord,
  ) {
    final clauses = <String>[];
    final args = <Object?>[];
    if (alarmRecord.alarmID.isNotEmpty) {
      clauses.add('alarmID = ?');
      args.add(alarmRecord.alarmID);
    }
    final firestoreId = alarmRecord.firestoreId;
    if (firestoreId != null && firestoreId.isNotEmpty) {
      clauses.add('firestoreId = ?');
      args.add(firestoreId);
    }
    if (clauses.isEmpty) {
      return (where: '1 = 0', args: const []);
    }
    return (where: '(${clauses.join(' OR ')})', args: args);
  }

  /// Evaluates shared-alarm SQLite disable state, confirming remote state
  /// before touching SQLite so a concurrent re-enable of the same schedule
  /// never gets overwritten by an older cleanup.
  static Future<({bool sqliteCommitted, bool conflicted})>
      reconcileSharedAlarmSqliteDisable({
    required bool allowScheduleMismatchReconcile,
    required Future<int> Function() updateMatchingRows,
    required Future<List<Map<String, Object?>>> Function() queryEnabledRows,
    required Future<int> Function() reconcileMismatchedRows,
    Future<bool> Function()? confirmRemoteStillHandled,
  }) async {
    if (confirmRemoteStillHandled != null) {
      final stillHandled = await confirmRemoteStillHandled();
      if (!stillHandled) {
        return (sqliteCommitted: false, conflicted: true);
      }
    }

    final updatedRows = await updateMatchingRows();
    if (updatedRows > 0) {
      final remainingAfterMatch = await queryEnabledRows();
      if (remainingAfterMatch.isEmpty) {
        return (sqliteCommitted: true, conflicted: false);
      }
    }

    final enabledRows = await queryEnabledRows();
    if (enabledRows.isEmpty) {
      return (sqliteCommitted: true, conflicted: false);
    }

    if (!allowScheduleMismatchReconcile) {
      return (sqliteCommitted: false, conflicted: false);
    }

    await reconcileMismatchedRows();
    final remainingEnabled = await queryEnabledRows();
    return (sqliteCommitted: remainingEnabled.isEmpty, conflicted: false);
  }

  static Future<bool> _isRemoteSharedAlarmStillHandled(
    AlarmModel alarmRecord, {
    required bool perUserDismissOnly,
    required String? userId,
  }) async {
    final docId = alarmRecord.firestoreId;
    if (docId == null || docId.isEmpty) {
      return true;
    }
    final snapshot =
        await _firebaseFirestore.collection('sharedAlarms').doc(docId).get();
    if (!snapshot.exists) {
      return true;
    }
    final rawData = snapshot.data() as Map<String, dynamic>? ?? {};
    final liveAlarm = AlarmModel.fromMap({
      ...rawData,
      'firestoreId': docId,
      'alarmID': rawData['alarmID'] ?? alarmRecord.alarmID,
    });
    return !liveAlarm.isEnabled ||
        (perUserDismissOnly &&
            userId != null &&
            isRawDataDismissedByUser(rawData, userId));
  }

  static Future<({bool sqliteCommitted, bool conflicted})>
      _disableSharedAlarmInSqliteLocked(
    AlarmModel alarmRecord, {
    required bool allowScheduleMismatchReconcile,
    bool perUserDismissOnly = false,
    String? userId,
  }) async {
    _bumpMirrorGeneration(_sharedSerializationKey(alarmRecord));
    final predicate = _sharedAlarmSqlitePredicate(alarmRecord);
    if (predicate.where == '1 = 0') {
      return (sqliteCommitted: true, conflicted: false);
    }
    final sql = await FirestoreDb().getSQLiteDatabase();
    return reconcileSharedAlarmSqliteDisable(
      allowScheduleMismatchReconcile: allowScheduleMismatchReconcile,
      confirmRemoteStillHandled: allowScheduleMismatchReconcile
          ? () => _isRemoteSharedAlarmStillHandled(
                alarmRecord,
                perUserDismissOnly: perUserDismissOnly,
                userId: userId,
              )
          : null,
      updateMatchingRows: () => sql!.update(
        'alarms',
        {'isEnabled': 0},
        where:
            '${predicate.where} AND isEnabled = 1 AND minutesSinceMidnight = ? AND alarmDate = ? AND ringOn = ? AND isTimezoneEnabled = ? AND timezoneId = ? AND COALESCE(targetAlarmTime, \'\') = ? AND COALESCE(targetAlarmDate, \'\') = ?',
        whereArgs: [
          ...predicate.args,
          alarmRecord.minutesSinceMidnight,
          alarmRecord.alarmDate,
          alarmRecord.ringOn ? 1 : 0,
          alarmRecord.isTimezoneEnabled ? 1 : 0,
          alarmRecord.timezoneId,
          alarmRecord.targetAlarmTime ?? '',
          alarmRecord.targetAlarmDate ?? '',
        ],
      ),
      queryEnabledRows: () => sql!.query(
        'alarms',
        columns: ['isEnabled'],
        where: '${predicate.where} AND isEnabled = 1',
        whereArgs: predicate.args,
      ),
      reconcileMismatchedRows: () async {
        final stillHandled = await _isRemoteSharedAlarmStillHandled(
          alarmRecord,
          perUserDismissOnly: perUserDismissOnly,
          userId: userId,
        );
        if (!stillHandled) {
          return 0;
        }
        return sql!.update(
          'alarms',
          {'isEnabled': 0},
          where: '${predicate.where} AND isEnabled = 1',
          whereArgs: predicate.args,
        );
      },
    );
  }

  static Future<
      ({
        bool firestoreCommitted,
        bool sqliteCommitted,
        bool persisted,
        bool conflicted,
      })> _applySharedDisableOrIgnore(
    UserModel? user,
    AlarmModel expectedSnapshot, {
    required bool perUserDismissOnly,
    bool repairFirestoreOnly = false,
    bool repairSqliteOnly = false,
  }) async {
    if (perUserDismissOnly && (user == null || user.id.isEmpty)) {
      return (
        firestoreCommitted: false,
        sqliteCommitted: false,
        persisted: false,
        conflicted: false,
      );
    }

    return IsarDb.serializedAlarmWrite(
      _sharedSerializationKey(expectedSnapshot),
      () async {
        bool firestoreCommitted = repairSqliteOnly;
        bool sqliteCommitted = repairFirestoreOnly;
        bool conflicted = false;

        try {
          if (repairSqliteOnly && !repairFirestoreOnly) {
            DocumentSnapshot<Object?>? snapshot;
            final docId = expectedSnapshot.firestoreId;
            if (docId != null && docId.isNotEmpty) {
              final direct = await _firebaseFirestore
                  .collection('sharedAlarms')
                  .doc(docId)
                  .get();
              if (direct.exists) {
                snapshot = direct;
              }
            }
            if (snapshot == null && expectedSnapshot.alarmID.isNotEmpty) {
              final query = await _firebaseFirestore
                  .collection('sharedAlarms')
                  .where('alarmID', isEqualTo: expectedSnapshot.alarmID)
                  .limit(1)
                  .get();
              if (query.docs.isNotEmpty) {
                snapshot = query.docs.first;
              }
            }
            if (snapshot != null && snapshot.exists) {
              final liveAlarm = AlarmModel.fromDocumentSnapshot(
                documentSnapshot: snapshot,
                user: user,
              );
              final alreadyHandled = !liveAlarm.isEnabled ||
                  (perUserDismissOnly &&
                      isDocDismissedByUser(snapshot, user!.id));
              if (!alreadyHandled) {
                if (!Utils.hasMatchingAlarmSchedule(
                      liveAlarm,
                      expectedSnapshot,
                    ) ||
                    liveAlarm.label != expectedSnapshot.label) {
                  return (
                    firestoreCommitted: false,
                    sqliteCommitted: false,
                    persisted: false,
                    conflicted: true,
                  );
                }
                firestoreCommitted = await _commitSharedDocMutation(
                  user,
                  expectedSnapshot,
                  perUserDismissOnly: perUserDismissOnly,
                );
                conflicted = !firestoreCommitted;
              }
            }
          } else if (!repairSqliteOnly) {
            firestoreCommitted = await _commitSharedDocMutation(
              user,
              expectedSnapshot,
              perUserDismissOnly: perUserDismissOnly,
            );
            conflicted = !firestoreCommitted;
          }
        } catch (e) {
          debugPrint(
            'Failed Firestore ${perUserDismissOnly ? "ignore" : "disable"} for ${expectedSnapshot.firestoreId}: $e',
          );
          firestoreCommitted = false;
        }

        if (conflicted) {
          return (
            firestoreCommitted: false,
            sqliteCommitted: false,
            persisted: false,
            conflicted: true,
          );
        }

        if (!repairFirestoreOnly) {
          try {
            final sqliteResult = await _disableSharedAlarmInSqliteLocked(
              expectedSnapshot,
              allowScheduleMismatchReconcile: firestoreCommitted,
              perUserDismissOnly: perUserDismissOnly,
              userId: user?.id,
            );
            sqliteCommitted = sqliteResult.sqliteCommitted;
            if (sqliteResult.conflicted) {
              return (
                firestoreCommitted: false,
                sqliteCommitted: false,
                persisted: false,
                conflicted: true,
              );
            }
          } catch (e) {
            debugPrint(
              'Failed SQLite cleanup for shared alarm ${expectedSnapshot.firestoreId}: $e',
            );
            sqliteCommitted = false;
          }
        }

        return (
          firestoreCommitted: firestoreCommitted,
          sqliteCommitted: sqliteCommitted,
          persisted: firestoreCommitted && sqliteCommitted,
          conflicted: false,
        );
      },
    );
  }

  /// Marks a one-time shared alarm dismissed only for [user] when ignored,
  /// leaving other recipients active while reconciling any local SQLite mirror.
  static Future<
      ({
        bool firestoreCommitted,
        bool sqliteCommitted,
        bool persisted,
        bool conflicted,
      })> ignoreSharedAlarmForUser(
    UserModel? user,
    AlarmModel alarmRecord,
  ) {
    return _applySharedDisableOrIgnore(
      user,
      alarmRecord,
      perUserDismissOnly: true,
    );
  }

  /// Retries an incomplete per-user ignore write only if the Firestore record
  /// still matches [expectedSnapshot].
  static Future<
      ({
        bool firestoreCommitted,
        bool sqliteCommitted,
        bool persisted,
        bool conflicted,
      })> retryIgnoreSharedAlarmForUser(
    UserModel? user,
    AlarmModel expectedSnapshot, {
    bool repairFirestoreOnly = false,
    bool repairSqliteOnly = false,
  }) {
    return _applySharedDisableOrIgnore(
      user,
      expectedSnapshot,
      perUserDismissOnly: true,
      repairFirestoreOnly: repairFirestoreOnly,
      repairSqliteOnly: repairSqliteOnly,
    );
  }

  /// Explicitly disables a shared alarm globally across Firestore and SQLite
  /// boundaries using a transaction so retries never overwrite concurrent edits.
  static Future<
      ({
        bool firestoreCommitted,
        bool sqliteCommitted,
        bool persisted,
        bool conflicted,
      })> disableSharedAlarm(
    UserModel? user,
    AlarmModel alarmRecord,
  ) {
    alarmRecord.isEnabled = false;
    return _applySharedDisableOrIgnore(
      user,
      alarmRecord,
      perUserDismissOnly: false,
    );
  }

  /// Retries only the incomplete group-wide disable write if Firestore still
  /// holds the unmodified enabled alarm matching [expectedSnapshot].
  static Future<
      ({
        bool firestoreCommitted,
        bool sqliteCommitted,
        bool persisted,
        bool conflicted,
      })> retryDisableSharedAlarm(
    UserModel? user,
    AlarmModel expectedSnapshot, {
    bool repairFirestoreOnly = false,
    bool repairSqliteOnly = false,
  }) {
    return _applySharedDisableOrIgnore(
      user,
      expectedSnapshot,
      perUserDismissOnly: false,
      repairFirestoreOnly: repairFirestoreOnly,
      repairSqliteOnly: repairSqliteOnly,
    );
  }

  static ({
    bool committed,
    bool conflicted,
    bool deleteDocument,
    Map<String, Object?>? updateFields,
  }) evaluateSharedDocMutation({
    required bool docExists,
    required Map<String, dynamic> rawData,
    required AlarmModel? liveAlarm,
    required AlarmModel expectedSnapshot,
    required UserModel? user,
    required bool perUserDismissOnly,
  }) {
    if (!docExists || liveAlarm == null || !liveAlarm.isEnabled) {
      return (
        committed: true,
        conflicted: false,
        deleteDocument: false,
        updateFields: null,
      );
    }
    if (perUserDismissOnly &&
        user != null &&
        isRawDataDismissedByUser(rawData, user.id)) {
      return (
        committed: true,
        conflicted: false,
        deleteDocument: false,
        updateFields: null,
      );
    }
    if (!Utils.hasMatchingAlarmSchedule(liveAlarm, expectedSnapshot) ||
        liveAlarm.label != expectedSnapshot.label) {
      return (
        committed: false,
        conflicted: true,
        deleteDocument: false,
        updateFields: null,
      );
    }

    if (perUserDismissOnly) {
      final userId = user?.id ?? '';
      if (userId.isEmpty) {
        return (
          committed: false,
          conflicted: false,
          deleteDocument: false,
          updateFields: null,
        );
      }
      final docRevision = Utils.scheduleRevisionKey(
        AlarmModel.fromMap(rawData),
        includeMemberOffsets: false,
      );
      final storedRevision =
          rawData['dismissalScheduleRevision']?.toString().trim() ?? '';
      final dismissed = (storedRevision.isEmpty || storedRevision == docRevision)
          ? List<String>.from(rawData['dismissedByUsers'] ?? const [])
          : <String>[];
      final updatedDismissed = <String>{...dismissed, userId};
      final allUsers = _allAcceptedSharedUsers(rawData);
      if (allUsers.isNotEmpty && allUsers.every(updatedDismissed.contains)) {
        return (
          committed: true,
          conflicted: false,
          deleteDocument: true,
          updateFields: null,
        );
      }
      return (
        committed: true,
        conflicted: false,
        deleteDocument: false,
        updateFields: {
          'dismissedByUsers': storedRevision.isEmpty ||
                  storedRevision == docRevision
              ? FieldValue.arrayUnion([userId])
              : [userId],
          'dismissalScheduleRevision': docRevision,
          'lastDismissedAt': FieldValue.serverTimestamp(),
        },
      );
    }

    return (
      committed: true,
      conflicted: false,
      deleteDocument: false,
      updateFields: {'isEnabled': false},
    );
  }

  static Future<bool> _commitSharedDocMutation(
    UserModel? user,
    AlarmModel expectedSnapshot, {
    required bool perUserDismissOnly,
  }) async {
    final docId = expectedSnapshot.firestoreId;
    if (docId == null || docId.isEmpty) {
      return false;
    }
    final docRef = _firebaseFirestore.collection('sharedAlarms').doc(docId);
    return _firebaseFirestore.runTransaction<bool>((tx) async {
      final snapshot = await tx.get(docRef);
      final rawData = snapshot.data() as Map<String, dynamic>? ?? {};
      final liveAlarm = snapshot.exists
          ? AlarmModel.fromDocumentSnapshot(
              documentSnapshot: snapshot,
              user: user,
            )
          : null;
      final decision = evaluateSharedDocMutation(
        docExists: snapshot.exists,
        rawData: rawData,
        liveAlarm: liveAlarm,
        expectedSnapshot: expectedSnapshot,
        user: user,
        perUserDismissOnly: perUserDismissOnly,
      );
      if (!decision.committed || decision.conflicted) {
        return false;
      }
      if (decision.deleteDocument) {
        tx.delete(docRef);
      } else if (decision.updateFields != null) {
        tx.update(docRef, decision.updateFields!);
      }
      return true;
    });
  }

static Future<String> userExists(String email) async {
  final querySnapshot = await _firebaseFirestore
      .collection('users')
      .where('email', isEqualTo: email)
      .limit(1)
      .get();

  if (querySnapshot.docs.isNotEmpty) {
    return querySnapshot.docs.first.data()['fullName'];
  }

  return 'error';
}

  static shareProfile(List emails) async {
    final profileSet = await IsarDb.getProfileAlarms();
    final currentProfileName = await storage.readProfile();

    final currentUserEmail = _firebaseAuthInstance.currentUser!.email;
    profileSet['owner'] = currentUserEmail;
    Map sharedItem = {
      'type': 'profile',
      'profileName': currentProfileName,
      'owner': currentUserEmail
    };
    await _firebaseFirestore
        .collection('users')
        .doc(currentUserEmail)
        .collection('sharedProfile')
        .doc(currentProfileName)
        .set(profileSet)
        .then((v) {
      Get.snackbar('Notification', 'Item Shared!');
    });
    ;
    for (final email in emails) {
      await _firebaseFirestore.collection('users').doc(email).update({
        'receivedItems': FieldValue.arrayUnion([sharedItem])
      });
    }
  }

static Future<List<String>> getUserIdsByEmails(List emails) async {
  List<String> userIds = [];

  const batchSize = 10;
  for (int i = 0; i < emails.length; i += batchSize) {
    final batch = emails.sublist(i, i + batchSize > emails.length ? emails.length : i + batchSize);
    final querySnapshot = await _firebaseFirestore
        .collection('users')
        .where('email', whereIn: batch)
        .get();

    for (var doc in querySnapshot.docs) {
      userIds.add(doc.id);
    }
  }

  return userIds;
}


  static Future<void> shareAlarm(List emails, AlarmModel alarm) async {
    debugPrint('🚀 shareAlarm called with ${emails.length} emails');
    
    if (emails.isEmpty) {
      debugPrint('❌ No emails provided for sharing');
      return;
    }

    final currentUserEmail = _firebaseAuthInstance.currentUser!.email;
    final currentUserId = _firebaseAuthInstance.currentUser!.uid;
    
    debugPrint('👤 Current user: $currentUserEmail (ID: $currentUserId)');
    
    // Get current user's name for the notification
    String ownerName = currentUserEmail ?? 'Someone';
    try {
      final currentUserDoc = await _firebaseFirestore
          .collection('users')
          .doc(currentUserId)
          .get();
      if (currentUserDoc.exists) {
        final userData = currentUserDoc.data() as Map<String, dynamic>;
        ownerName = userData['fullName'] ?? currentUserEmail ?? 'Someone';
        debugPrint('✅ Found owner name: $ownerName');
      }
    } catch (e) {
      debugPrint('❌ Could not fetch owner name: $e');
    }
    
    alarm.profile = 'Default';
    final alarmData = AlarmModel.toMap(alarm);
    Map sharedItem = {
      'type': 'alarm',
      'AlarmName': alarm.firestoreId,
      'owner': ownerName,  // Use readable name instead of userId
      'alarmTime': alarm.alarmTime
    };

    debugPrint('🔄 Sharing alarm with ${emails.length} users');
    debugPrint('   - Alarm ID: ${alarm.firestoreId}');
    debugPrint('   - Alarm Time: ${alarm.alarmTime}');
    debugPrint('   - Owner: $ownerName');
    debugPrint('   - Recipients: $emails');
    debugPrint('   - Shared item: $sharedItem');

    try {
      int successCount = 0;
      for (int i = 0; i < emails.length; i++) {
        final email = emails[i];
        debugPrint('📧 Processing recipient ${i + 1}/${emails.length}: $email');
        
        try {
          bool success = await addItemToUserByEmail(email, sharedItem);
          if (success) {
            successCount++;
            debugPrint('✅ Successfully shared alarm with $email');
          } else {
            debugPrint('❌ Failed to share alarm with $email - user not found');
          }
        } catch (e) {
          debugPrint('❌ Error sharing alarm with $email: $e');
        }
      }
      
      if (successCount > 0) {
        debugPrint('✅ Alarm shared successfully with $successCount/${emails.length} recipients');
      } else {
        debugPrint('❌ Failed to share alarm with any recipients');
      }
    } catch (e) {
      debugPrint('❌ Error in shareAlarm: $e');
      debugPrint('❌ Stack trace: ${StackTrace.current}');
    }
  }

static Future<bool> addItemToUserByEmail(String email, dynamic sharedItem) async {
  try {
    debugPrint('🔍 Looking up user by email: $email');
    final querySnapshot = await _firebaseFirestore
        .collection('users')
        .where('email', isEqualTo: email)
        .limit(1)
        .get();

    if (querySnapshot.docs.isNotEmpty) {
      final docId = querySnapshot.docs.first.id;
      final userData = querySnapshot.docs.first.data() as Map<String, dynamic>;
      debugPrint('✅ Found user: ${userData['fullName']} (ID: $docId)');
      debugPrint('📦 Current receivedItems: ${userData['receivedItems']}');
      debugPrint('📦 Adding shared item to receivedItems: $sharedItem');
      
      // Verify the document update
      await _firebaseFirestore.collection('users').doc(docId).update({
        'receivedItems': FieldValue.arrayUnion([sharedItem])
      });
      
      // Verify the update was successful
      final updatedDoc = await _firebaseFirestore.collection('users').doc(docId).get();
      final updatedData = updatedDoc.data() as Map<String, dynamic>;
      debugPrint('✅ Updated receivedItems: ${updatedData['receivedItems']}');
      debugPrint('✅ Successfully added shared item to user $email');
      return true;
    } else {
      debugPrint('❌ User not found with email: $email');
      return false;
    }
  } catch (e) {
    debugPrint('❌ Error adding item to user $email: $e');
    debugPrint('❌ Stack trace: ${StackTrace.current}');
    return false; 
  }
}


  static Future receiveProfile(String email, String profileName) async {
    final profile = await _firebaseFirestore
        .collection('users')
        .doc(email)
        .collection('sharedProfile')
        .doc(profileName)
        .get();
    return profile.data();
  }

  static Future receiveAlarm(String ownerId, String alarmId) async {
    final alarm = await _firebaseFirestore
        .collection('sharedAlarms')
        .doc(alarmId)
        .get();
    return alarm.data();
  }

  static Future<void> deleteOneTimeAlarm(
    String? ownerId,
    String? firestoreId,
  ) async {
    try {
      // Delete alarm remotely (from Firestore)
      await FirebaseFirestore.instance
          .collection('sharedAlarms')
          .doc(firestoreId)
          .delete();
      
      
      final sql = await FirestoreDb().getSQLiteDatabase();
      await sql!.delete('alarms', where: 'firestoreId = ?', whereArgs: [firestoreId]);

      debugPrint('Alarm deleted successfully from Firestore.');
    } catch (e) {
      debugPrint('Error deleting alarm from Firestore: $e');
    }
  }

  static Future<void> markSharedAlarmDismissedByUser(
    String firestoreId,
    String userId,
  ) async {
    try {
      
      await FirebaseFirestore.instance
          .collection('sharedAlarms')
          .doc(firestoreId)
          .update({
        'dismissedByUsers': FieldValue.arrayUnion([userId]),
        'lastDismissedAt': FieldValue.serverTimestamp(),
      });
      
      debugPrint('Marked shared alarm as dismissed by user: $userId');
      
      
      final alarmDoc = await FirebaseFirestore.instance
          .collection('sharedAlarms')
          .doc(firestoreId)
          .get();
      
      if (alarmDoc.exists) {
        final data = alarmDoc.data() as Map<String, dynamic>;
        final sharedUserIds = List<String>.from(data['sharedUserIds'] ?? []);
        final ownerId = data['ownerId'] as String?;
        final dismissedByUsers = List<String>.from(data['dismissedByUsers'] ?? []);
        final allUsers = _allAcceptedSharedUsers(data);
        final acceptedUsers =
            allUsers.where((id) => id != ownerId).toList();
        
      
        debugPrint('🔍 Dismissal check for alarm $firestoreId:');
        debugPrint('   - sharedUserIds (invited): $sharedUserIds');
        debugPrint('   - acceptedUsers (from offsetDetails): $acceptedUsers');
        debugPrint('   - ownerId: $ownerId');
        debugPrint('   - dismissedByUsers: $dismissedByUsers');
        debugPrint('   - allUsers (who actually have the alarm): $allUsers');
        debugPrint('   - dismissedByUsers.length: ${dismissedByUsers.length}');
        debugPrint('   - allUsers.length: ${allUsers.length}');
        
      
        if (allUsers.isNotEmpty && allUsers.every(dismissedByUsers.contains)) {
          await FirebaseFirestore.instance
              .collection('sharedAlarms')
              .doc(firestoreId)
              .delete();
          debugPrint('✅ All users who have the alarm dismissed it - deleted shared alarm completely: $firestoreId');
        } else {
          debugPrint('⏳ Not all users who have the alarm have dismissed yet - keeping alarm: $firestoreId');
        }
      }
    } catch (e) {
      debugPrint('Error marking shared alarm as dismissed by user: $e');
    }
  }

  static getAlarm(UserModel? user, String id) async {
    if (user == null) return null;
    return await _alarmsCollection(user).doc(id).get();
  }

  // static Stream<QuerySnapshot<Object?>> getAlarms(UserModel? user) {
  //   return _alarmsCollection(user)
  //       .orderBy('minutesSinceMidnight', descending: false)
  //       .snapshots();
  // }

  static Stream<QuerySnapshot<Object?>> getSharedAlarms(UserModel? user) {
    if (user != null) {
      Stream<QuerySnapshot<Object?>> sharedAlarmsStream = _firebaseFirestore
          .collection('sharedAlarms')
        .where(      
        Filter.or(
        Filter('sharedUserIds', arrayContains:  user.id),
        Filter('ownerId', isEqualTo: user.id),
      ),)          .snapshots();

      return sharedAlarmsStream;
    } else {
      // Return a stream that emits from an empty collection to provide a proper QuerySnapshot
      // This prevents the StreamBuilder from hanging on loading
      return _firebaseFirestore
          .collection('_empty_shared_alarms_placeholder')
          .limit(0)
          .snapshots();
    }
  }

  static Stream<QuerySnapshot<Object?>> getAlarms(UserModel? user) {
    if (user != null) {
      Stream<QuerySnapshot<Object?>> userAlarmsStream = _alarmsCollection(user)
                .where(      
        Filter.or(
        Filter('sharedUserIds', arrayContains:  user.id),
        Filter('ownerId', isEqualTo: user.id),
      ),)
          .snapshots(includeMetadataChanges: true);

      return userAlarmsStream;
    } else {
      return _alarmsCollection(user)
          .orderBy('minutesSinceMidnight', descending: false)
          .snapshots();
    }
  }

  static deleteAlarm(UserModel? user, String id) async {
    if (user == null) return;
    
    try {
      
      await _firebaseFirestore
          .collection('sharedAlarms')
          .doc(id)
          .delete();
      
      
      final sql = await FirestoreDb().getSQLiteDatabase();
      await sql!.delete('alarms', where: 'firestoreId = ?', whereArgs: [id]);
    } catch (e) {
      debugPrint('Error deleting alarm: $e');
    }
  }

  static addUserToAlarmSharedUsers(UserModel? userModel, String alarmID) async {
    String userModelId = userModel!.id;

    final alarmQuerySnapshot = await _firebaseFirestore
        .collectionGroup('alarms')
        .where('alarmID', isEqualTo: alarmID)
        .get();

    if (alarmQuerySnapshot.size == 0) {
      return false;
    }
    final alarmDoc = alarmQuerySnapshot.docs[0];

    if (alarmDoc.data()['ownerId'] == userModelId) {
      return null;
    }

    final sharedUserIds =
        List<String>.from(alarmDoc.data()['sharedUserIds'] ?? []);
    final offsetDetails =
        Map<String, dynamic>.from(alarmDoc.data()['offsetDetails'] ?? {});

    offsetDetails[userModelId] = {
      'isOffsetBefore': true,
      'offsetDuration': 0,
      'offsettedTime': alarmDoc.data()['alarmTime'],
    };

    if (!sharedUserIds.contains(userModelId)) {
      sharedUserIds.add(userModelId);
      await alarmDoc.reference.update(
        {'sharedUserIds': sharedUserIds, 'offsetDetails': offsetDetails},
      );
    }
    return true;
  }

  static Future<List<String>> removeUserFromAlarmSharedUsers(
    UserModel? userModel,
    String alarmID,
  ) async {
    String userModelId = userModel!.id;

    final alarmQuerySnapshot = await _firebaseFirestore
        .collection('alarms')
        .where('alarmID', isEqualTo: alarmID)
        .get();

    if (alarmQuerySnapshot.size == 0) {
      return []; // Return an empty list if the alarm is not found
    }

    final alarmDoc = alarmQuerySnapshot.docs[0];
    final sharedUserIds =
        List<String>.from(alarmDoc.data()['sharedUserIds'] ?? []);

    if (sharedUserIds.contains(userModelId)) {
      sharedUserIds.remove(userModelId); // Remove the userId from the list
      await alarmDoc.reference.update({'sharedUserIds': sharedUserIds});
    }

    return sharedUserIds; // Return the updated sharedUserIds list
  }

  static Stream<DocumentSnapshot<Map<String, dynamic>>>
      getNotifications() async* {
    // Check if user is authenticated
    if (_firebaseAuthInstance.currentUser == null) {
      // Return empty stream that never emits anything for unauthenticated users
      return;
    }
    
    Stream<DocumentSnapshot<Map<String, dynamic>>> userNotifications =
        _firebaseFirestore
            .collection('users')
            .doc(_firebaseAuthInstance.currentUser!.uid)
            .snapshots();

    yield* userNotifications;
  }

  static removeItem(Map item) async {
    print(item);

    await _firebaseFirestore
        .collection('users')
        .doc(_firebaseAuthInstance.currentUser!.uid)
        .update({
      'receivedItems': FieldValue.arrayRemove([item])
    });
  }


  static updateToken(String token) async {
    try {
      if (_firebaseAuthInstance.currentUser != null) {
        await _firebaseFirestore
            .collection('users')
            .doc(_firebaseAuthInstance.currentUser!.uid)
            .update({
          'fcmToken': token
        });
      } else {
        debugPrint('No authenticated user found when updating FCM token');
      }
    } catch (e) {
      debugPrint('Error updating FCM token: $e');
    }
  }

  static acceptSharedAlarm(String alarmOwnerId, AlarmModel alarm) async {
    String? currentUserId = _firebaseAuthInstance.currentUser!.uid;
    
    
    final alarmDoc = await _firebaseFirestore
        .collection('sharedAlarms')
        .doc(alarm.firestoreId)
        .get();
    
    if (alarmDoc.exists) {
      final data = alarmDoc.data() as Map<String, dynamic>;
      
      
      final offsetDetailsRaw = data['offsetDetails'];
      Map<String, dynamic> offsetDetails = {};
      
      if (offsetDetailsRaw is Map) {

        offsetDetails = Map<String, dynamic>.from(offsetDetailsRaw);
      } else if (offsetDetailsRaw is List) {

        final offsetDetailsList = List<dynamic>.from(offsetDetailsRaw);
        for (final item in offsetDetailsList) {
          if (item is Map && item.containsKey('userId')) {
            final userId = item['userId'].toString();
            offsetDetails[userId] = {
              'isOffsetBefore': item['isOffsetBefore'] ?? true,
              'offsetDuration': item['offsetDuration'] ?? 0,
              'offsettedTime': item['offsettedTime'] ?? alarm.alarmTime,
            };
          }
        }
        debugPrint('🔧 Converted offsetDetails from Array to Map format');
      }
      

      offsetDetails[currentUserId!] = {
        'isOffsetBefore': true,
        'offsetDuration': 0,
        'offsettedTime': alarm.alarmTime,
      };
      
await _firebaseFirestore
    .collection('sharedAlarms')
    .doc(alarm.firestoreId)
    .update({
        'offsetDetails': offsetDetails,
  'sharedUserIds': FieldValue.arrayUnion([currentUserId]), 
});
      
      debugPrint('✅ User $currentUserId accepted shared alarm and added to offsetDetails');
    }
  }

  static Future<AlarmModel> saveSharedAlarm(UserModel? user, AlarmModel alarmRecord) async {
    if (user == null) {
      return alarmRecord;
    }
    

    alarmRecord.isSharedAlarmEnabled = true;
    

    await _firebaseFirestore
        .collection('sharedAlarms')
        .add(AlarmModel.toMap(alarmRecord))
        .then((value) => alarmRecord.firestoreId = value.id);
    
    return alarmRecord;
  }

  static Future<void> triggerRescheduleUpdate(AlarmModel alarmData) async {
    try {


      await _firebaseFirestore
          .collection('sharedAlarms')
          .doc(alarmData.firestoreId)
          .update({
        'lastUpdated': FieldValue.serverTimestamp(),
        'lastEditedUserId': _firebaseAuthInstance.currentUser?.uid,

        'alarmTime': alarmData.alarmTime,
        'minutesSinceMidnight': alarmData.minutesSinceMidnight,
        'isEnabled': alarmData.isEnabled,
      });
      
      debugPrint('✅ Triggered Firestore update for shared alarm reschedule: ${alarmData.firestoreId}');
    } catch (e) {
      debugPrint('❌ Error triggering Firestore reschedule update: $e');
    }
  }
}
