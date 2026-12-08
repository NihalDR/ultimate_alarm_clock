import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:googleapis/calendar/v3.dart' as CalendarApi;
import 'package:intl/intl.dart';
import 'package:rxdart/rxdart.dart' as rx;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_expandable_fab/flutter_expandable_fab.dart';
import 'package:get/get.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/quote_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/user_model.dart';
import 'package:ultimate_alarm_clock/app/data/providers/firestore_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/get_storage_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/isar_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/secure_storage_provider.dart';
import 'package:ultimate_alarm_clock/app/modules/settings/controllers/theme_controller.dart';
import 'package:ultimate_alarm_clock/app/utils/constants.dart';
import 'package:ultimate_alarm_clock/app/utils/utils.dart';
import 'package:ultimate_alarm_clock/app/modules/timer/controllers/timer_controller.dart';

import '../../../data/models/profile_model.dart';
import '../../../data/providers/google_cloud_api_provider.dart';

class Pair<T, U> {
  final T first;
  final U second;

  Pair(this.first, this.second);
}

class HomeController extends GetxController {
  MethodChannel alarmChannel = const MethodChannel('ulticlock');

  Stream<QuerySnapshot>? firestoreStreamAlarms;
  Stream<QuerySnapshot>? sharedAlarmsStream;
  Stream? isarStreamAlarms;
  Stream? streamAlarms;
  List<AlarmModel> latestFirestoreAlarms = [];
  List<AlarmModel> latestIsarAlarms = [];
  List<AlarmModel> latestSharedAlarms = [];
  final alarmTime = 'No upcoming alarms!'.obs;
  bool refreshTimer = false;
  bool isEmpty = true;
  Timer? _delayTimer;
  Timer _timer = Timer.periodic(const Duration(milliseconds: 1), (timer) {});
  List alarms = [].obs;
  List notifications = [].obs;

  int lastRefreshTime = DateTime.now().millisecondsSinceEpoch;
  Timer? delayToSchedule;
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: <String>[
      CalendarApi.CalendarApi.calendarScope,
    ],
  );
  final Rx<UserModel?> userModel = Rx<UserModel?>(null);
  final RxBool isUserSignedIn = false.obs;
  final floatingButtonKey = GlobalKey<ExpandableFabState>();
  final floatingButtonKeyLoggedOut = GlobalKey<ExpandableFabState>();

  final alarmIdController = TextEditingController();

  ScrollController scrollController = ScrollController();
  RxDouble scalingFactor = 1.0.obs;

  RxBool isSortedAlarmListEnabled = true.obs;
  RxBool inMultipleSelectMode = false.obs;
  RxBool isAnyAlarmHolded = false.obs;
  RxBool isAllAlarmsSelected = false.obs;
  RxInt numberOfAlarmsSelected = 0.obs;
  Pair<List<AlarmModel>, List<RxBool>> alarmListPairs = Pair([], []);

  Set<Pair<dynamic, bool>> selectedAlarmSet = {};

  final RxInt duration = 3.obs;
  final RxDouble selecteddurationDouble = 0.0.obs;

  ThemeController themeController = Get.find<ThemeController>();
  RxList Calendars = [].obs;
  RxList Events = [].obs;
  final RxString calendarFetchStatus = 'Loading'.obs;
  final RxString selectedCalendar = ''.obs;
  RxBool isCalender = true.obs;
  RxBool expandProfile = false.obs;

  RxBool isProfile = false.obs;
  RxString selectedProfile = ''.obs;
  Rx<ProfileModel> profileModel = Utils.genDefaultProfileModel().obs;

  final storage = Get.find<GetStorageProvider>();

  RxBool isProfileUpdate = false.obs;

  
  String? lastScheduledAlarmId;
  TimeOfDay? lastScheduledAlarmTime;
  DateTime? lastScheduledAlarmOccurrence;
  bool? lastScheduledAlarmIsShared;
  
  
  String? lastScheduledLocalAlarmId;
  TimeOfDay? lastScheduledLocalAlarmTime;
  DateTime? lastScheduledLocalAlarmOccurrence;

  
  bool isRefreshing = false;
  
  // Cache to prevent rapid rescheduling of the same alarm
  Map<String, int> _recentScheduleCache = {};

  
  bool preventSharedAlarmRescheduling = false;
  
  Timer? _preventReschedulingTimer;
  
  String? lastDismissedSharedAlarmId;
  TimeOfDay? lastDismissedSharedAlarmTime;

  
  Set<String> recentlyDismissedAlarmIds = {};
  Timer? _dismissedAlarmsCleanupTimer;
  final Map<String, ({AlarmModel snapshot, bool pendingRetry})>
      _ignoredSharedAlarms = {};
  final Map<String, AlarmModel> _pendingIgnoredLocalAlarms = {};

  
  late StreamSubscription<QuerySnapshot> _sharedAlarmSubscription;
  StreamSubscription<QuerySnapshot>? _userNotificationSubscription;
  
  
  Timer? _periodicSharedAlarmTimer;

  loginWithGoogle() async {
    // Logging in again to ensure right details if User has linked account
    if (await SecureStorageProvider().retrieveUserModel() != null) {
      if (await _googleSignIn.isSignedIn()) {
        GoogleSignInAccount? googleSignInAccount =
            await _googleSignIn.signInSilently();
        String fullName = googleSignInAccount!.displayName.toString();
        List<String> parts = fullName.split(' ');
        String lastName = ' ';
        if (parts.length == 3) {
          if (parts[parts.length - 1].length == 1) {
            lastName = parts[1].toLowerCase().capitalizeFirst.toString();
          } else {
            lastName = parts[parts.length - 1]
                .toLowerCase()
                .capitalizeFirst
                .toString();
          }
        } else {
          lastName =
              parts[parts.length - 1].toLowerCase().capitalizeFirst.toString();
        }
        String firstName = parts[0].toLowerCase().capitalizeFirst.toString();

        userModel.value = UserModel(
          id: googleSignInAccount.id,
          fullName: fullName,
          firstName: firstName,
          lastName: lastName,
          email: googleSignInAccount.email,
        );
        await SecureStorageProvider().storeUserModel(userModel.value!);
        isUserSignedIn.value = true;
      }
    }
  }

  initStream(UserModel? user) async {
    debugPrint('🔧 Initializing alarm streams...');
    debugPrint('   - User: ${user?.email ?? 'null'}');
    debugPrint('   - User ID: ${user?.id ?? 'null'}');
    debugPrint('   - Selected Profile: ${selectedProfile.value}');
    
    // Always create local alarm stream
    isarStreamAlarms = IsarDb.getAlarms(selectedProfile.value);
    
    if (user != null) {
      // Only create Firestore stream if user is signed in
      firestoreStreamAlarms = FirestoreDb.getSharedAlarms(user);
      debugPrint('✅ Streams created - Isar: ${isarStreamAlarms != null}, Firestore: ${firestoreStreamAlarms != null}');
      
      Stream<List<AlarmModel>> streamAlarms = rx.Rx.combineLatest2(
        firestoreStreamAlarms!,
        isarStreamAlarms!,
        (firestoreData, isarData) {
        debugPrint('📊 Stream data received:');
        debugPrint('   - Firestore docs: ${firestoreData.docs.length}');
        debugPrint('   - Isar alarms: ${(isarData as List).length}');
        
        List<DocumentSnapshot> firestoreDocuments = firestoreData.docs;
        latestFirestoreAlarms = firestoreDocuments.map((doc) {
          return AlarmModel.fromDocumentSnapshot(
            documentSnapshot: doc,
            user: user,
          );
        }).where((alarm) {
          
          if (alarm.isSharedAlarmEnabled && user != null) {
            final docData = firestoreDocuments
                .firstWhere((d) => d.id == alarm.firestoreId)
                .data() as Map<String, dynamic>?;
            
            if (docData != null) {
              final dismissedByUsers = List<String>.from(docData['dismissedByUsers'] ?? []);
              if (dismissedByUsers.contains(user.id)) {
                debugPrint('🚫 Filtering out dismissed shared alarm: ${alarm.firestoreId}');
                return false; // Exclude this alarm
              }
            }
          }
          return true;
        }).toList();

        latestIsarAlarms = isarData as List<AlarmModel>;

        List<AlarmModel> alarms = [
          ...latestFirestoreAlarms,
          ...latestIsarAlarms,
        ];
        
        debugPrint('📋 Combined alarm list: ${alarms.length} total');
        debugPrint('   - Shared alarms: ${latestFirestoreAlarms.length}');
        debugPrint('   - Local alarms: ${latestIsarAlarms.length}');
        for (int i = 0; i < alarms.length && i < 3; i++) {
          debugPrint('   - Alarm ${i + 1}: ${alarms[i].alarmTime} (${alarms[i].isSharedAlarmEnabled ? 'Shared' : 'Local'})');
        }

        _sortAlarms(alarms);

        return alarms;
      },
    );

    return streamAlarms;
    } else {
      // User not signed in - only use local alarms
      debugPrint('✅ Streams created - Isar: ${isarStreamAlarms != null}, Firestore: false (user not signed in)');
      
      Stream<List<AlarmModel>> streamAlarms = isarStreamAlarms!.map((isarData) {
        debugPrint('📊 Stream data received (local only):');
        debugPrint('   - Isar alarms: ${(isarData as List).length}');
        
        latestFirestoreAlarms = [];
        latestIsarAlarms = isarData as List<AlarmModel>;

        List<AlarmModel> alarms = [...latestIsarAlarms];
        
        debugPrint('📋 Combined alarm list: ${alarms.length} total');
        debugPrint('   - Shared alarms: 0 (user not signed in)');
        debugPrint('   - Local alarms: ${latestIsarAlarms.length}');
        for (int i = 0; i < alarms.length && i < 3; i++) {
          debugPrint('   - Alarm ${i + 1}: ${alarms[i].alarmTime} (Local)');
        }

        _sortAlarms(alarms);

        return alarms;
      });

      return streamAlarms;
    }
  }

  void _sortAlarms(List<AlarmModel> alarms) {
    if (isSortedAlarmListEnabled.value) {
      alarms.sort((a, b) {
        DateTime dateTimeA = DateFormat('HH:mm').parse(a.alarmTime);
        DateTime dateTimeB = DateFormat('HH:mm').parse(b.alarmTime);
        return dateTimeA.compareTo(dateTimeB);
      });
    } else {
      final currentTime = DateTime.now();
      alarms.sort((a, b) {
        if (a.isEnabled != b.isEnabled) {
          return a.isEnabled ? -1 : 1;
        }

        final aUpcomingTime = Utils.getMinutesUntilNextOccurrence(
          a,
          now: currentTime,
          treatCurrentMinuteAsPassed: true,
        );
        final bUpcomingTime = Utils.getMinutesUntilNextOccurrence(
          b,
          now: currentTime,
          treatCurrentMinuteAsPassed: true,
        );

        return aUpcomingTime.compareTo(bUpcomingTime);
      });
    }
  }

  void readProfileName() async {
    String profileName = await storage.readProfile();
    selectedProfile.value = profileName;
    ProfileModel? p = await IsarDb.getProfile(profileName);
    if (p != null)
    {
      profileModel.value = p!;
    }
    
  }

  void writeProfileName(String name) async {
    await storage.writeProfile(name);
    selectedProfile.value = name;
    ProfileModel? p = await IsarDb.getProfile(name);
    if (p != null)
    {
      profileModel.value = p!;
    }
  }

  @override
  void onInit() async {
    super.onInit();
    
    // Clear all alarm tracking on init to ensure clean startup
    recentlyDismissedAlarmIds.clear();
    lastScheduledAlarmId = null;
    lastScheduledAlarmTime = null;
    lastScheduledAlarmOccurrence = null;
    lastScheduledAlarmIsShared = null;
    lastScheduledLocalAlarmId = null;
    lastScheduledLocalAlarmTime = null;
    lastScheduledLocalAlarmOccurrence = null;
    lastDismissedSharedAlarmId = null;
    lastDismissedSharedAlarmTime = null;
    preventSharedAlarmRescheduling = false;
    
    final checkDefault = await IsarDb.getProfile('Default');
    if (checkDefault == null) {
      IsarDb.addProfile(Utils.genDefaultProfileModel());
      await storage.writeProfile("Default");
      profileModel.value = Utils.genDefaultProfileModel();
    }
    readProfileName();

    userModel.value = await SecureStorageProvider().retrieveUserModel();
    debugPrint('🔐 User authentication check:');
    debugPrint('   - Stored user model: ${userModel.value?.email ?? 'null'}');
    debugPrint('   - Firebase user: ${FirebaseAuth.instance.currentUser?.email ?? 'null'}');
    
    if (userModel.value == null){
      debugPrint('❌ No stored user model found, setting up auth listener');
      FirebaseAuth.instance.authStateChanges().listen((user) {
        if (user == null) {
          debugPrint('🚫 User signed out');
          isUserSignedIn.value = false;
        } else {
          debugPrint('✅ User signed in: ${user.email}');
          isUserSignedIn.value = true;
          // Try to retrieve user model again after sign in
          _initializeUserAfterAuth();
        }
      });
    }
    else {
        debugPrint('✅ User model found, setting signed in state');
        isUserSignedIn.value = true;
        
        // Ensure user document exists in Firestore with receivedItems field
        try {
          await FirestoreDb.addUser(userModel.value!);
          debugPrint('✅ Ensured user document exists in Firestore');
        } catch (e) {
          debugPrint('⚠️ Error ensuring user document exists: $e');
        }
        
        try {
          await forceRefreshSharedAlarms();
          
          
          await checkAndReschedulePersistedSharedAlarms();
        } catch (e) {
          debugPrint('Error during initial shared alarm refresh: $e');
          
        }
        
        
        setupSharedAlarmListener();
        
        
        setupPeriodicSharedAlarmCheck();
        
        
        setupUserNotificationListener();
    }


    isSortedAlarmListEnabled.value = await SecureStorageProvider()
        .readSortedAlarmListValue(key: 'sorted_alarm_list');

    scrollController.addListener(() {
      final offset = scrollController.offset;
      const maxOffset = 100.0;
      const minFactor = 0.8;
      const maxFactor = 1.0;

      final newFactor = 1.0 - (offset / maxOffset).clamp(0.0, 1.0);
      scalingFactor.value = (minFactor + (maxFactor - minFactor) * newFactor);
    });

    refreshUpcomingAlarms();
  }
  
  /// Initialize user-related functionality after authentication
  Future<void> _initializeUserAfterAuth() async {
    try {
      debugPrint('🔄 Initializing user after authentication...');
      userModel.value = await SecureStorageProvider().retrieveUserModel();
      
      if (userModel.value != null) {
        debugPrint('✅ User model retrieved: ${userModel.value!.email}');
        
        // Initialize shared alarm functionality
        await forceRefreshSharedAlarms();
        await checkAndReschedulePersistedSharedAlarms();
        setupSharedAlarmListener();
        setupPeriodicSharedAlarmCheck();
        setupUserNotificationListener();
        
        // Refresh the alarm streams
        refreshUpcomingAlarms();
      } else {
        debugPrint('❌ No stored user model found, creating from Firebase user...');
        await _createUserModelFromFirebaseUser();
      }
    } catch (e) {
      debugPrint('❌ Error initializing user after auth: $e');
    }
  }
  
  /// Create user model from Firebase user when stored model is missing
  Future<void> _createUserModelFromFirebaseUser() async {
    try {
      final firebaseUser = FirebaseAuth.instance.currentUser;
      if (firebaseUser != null) {
        debugPrint('🔧 Creating user model from Firebase user: ${firebaseUser.email}');
        
        // Extract name parts
        String fullName = firebaseUser.displayName ?? firebaseUser.email ?? 'User';
        List<String> parts = fullName.split(' ');
        String firstName = parts.isNotEmpty ? parts[0].toLowerCase().capitalizeFirst ?? 'User' : 'User';
        String lastName = parts.length > 1 ? parts.last.toLowerCase().capitalizeFirst ?? '' : '';
        
        // Create user model
        var newUserModel = UserModel(
          id: firebaseUser.uid,
          fullName: fullName,
          firstName: firstName,
          lastName: lastName,
          email: firebaseUser.email ?? '',
        );
        
        // Store in Firestore and secure storage
        await FirestoreDb.addUser(newUserModel);
        await SecureStorageProvider().storeUserModel(newUserModel);
        
        debugPrint('✅ User document created in Firestore: ${newUserModel.id}');
        
        // Update controller state
        userModel.value = newUserModel;
        isUserSignedIn.value = true;
        
        debugPrint('✅ User model created and stored: ${newUserModel.email}');
        
        // Initialize shared alarm functionality
        await forceRefreshSharedAlarms();
        await checkAndReschedulePersistedSharedAlarms();
        setupSharedAlarmListener();
        setupPeriodicSharedAlarmCheck();
        setupUserNotificationListener();
        
        // Refresh the alarm streams
        refreshUpcomingAlarms();
      } else {
        debugPrint('❌ No Firebase user found');
      }
    } catch (e) {
      debugPrint('❌ Error creating user model from Firebase user: $e');
    }
  }

  
  
  Future<void> checkAndReschedulePersistedSharedAlarms() async {
    try {
      debugPrint('🔍 Checking for persisted shared alarms on app startup...');
      
      final result = await alarmChannel.invokeMethod('checkPersistedSharedAlarm');
      
      if (result != null && result['hasActiveSharedAlarm'] == true) {
        final alarmTime = result['alarmTime'] as String;
        final alarmId = result['alarmId'] as String;
        
        debugPrint('✅ Found persisted shared alarm: $alarmTime (ID: $alarmId)');
        
        
        final now = DateTime.now();
        final scheduledTriggerAtMs =
            (result['scheduledTriggerAtMs'] as num?)?.toInt();
        final bool isStillValid;
        if (scheduledTriggerAtMs != null && scheduledTriggerAtMs > 0) {
          isStillValid =
              scheduledTriggerAtMs > now.millisecondsSinceEpoch;
        } else {
          final todayDate = DateFormat('yyyy-MM-dd').format(now);
          final alarmDateTime = DateTime.parse('$todayDate $alarmTime:00');
          isStillValid = alarmDateTime.isAfter(now);
        }

        if (isStillValid) {
          debugPrint('⏰ Persisted shared alarm is still valid, keeping it scheduled');
        } else {
          debugPrint('🗑️ Persisted shared alarm is in the past, clearing it');
          await clearSharedAlarmCache(
            alarmId: alarmId,
            scheduledTriggerAtMs: scheduledTriggerAtMs,
          );
        }
      } else {
        debugPrint('❌ No persisted shared alarm found');
      }
    } catch (e) {
      debugPrint('❌ Error checking persisted shared alarms: $e');
    }
  }

  
  void setupSharedAlarmListener() {
    if (userModel.value == null) return;
    
    debugPrint('🎧 Setting up real-time shared alarm listener...');
    
  
    _sharedAlarmSubscription = FirebaseFirestore.instance
        .collection('sharedAlarms')
        .where(Filter.or(
          Filter('sharedUserIds', arrayContains: userModel.value!.id),
          Filter('ownerId', isEqualTo: userModel.value!.id),
        ))
        .snapshots(includeMetadataChanges: false)
        .listen((QuerySnapshot snapshot) {
      
      debugPrint('📡 Received shared alarm update: ${snapshot.docChanges.length} changes');
      
      for (DocumentChange change in snapshot.docChanges) {
        if (change.type == DocumentChangeType.modified) {
          try {
            AlarmModel updatedAlarm = AlarmModel.fromDocumentSnapshot(
              documentSnapshot: change.doc,
              user: userModel.value!,
            );
            
            // Check if this alarm was updated by another user (not current user)
            Map<String, dynamic>? docData = change.doc.data() as Map<String, dynamic>?;
            String? lastEditedUserId = docData?['lastEditedUserId'];
            String? currentUserId = userModel.value?.id;
            
            debugPrint('🔍 Alarm update detected:');
            debugPrint('   - Alarm ID: ${updatedAlarm.firestoreId}');
            debugPrint('   - Alarm Time: ${updatedAlarm.alarmTime}');
            debugPrint('   - Edited by: $lastEditedUserId');
            debugPrint('   - Current user: $currentUserId');
            debugPrint('   - Is enabled: ${updatedAlarm.isEnabled}');
            debugPrint('   - Is shared: ${updatedAlarm.isSharedAlarmEnabled}');
            

            final isDismissedByCurrentUser = currentUserId != null &&
                FirestoreDb.isDocDismissedByUser(change.doc, currentUserId);
            final isIgnoredBlocked = isIgnoredSharedAlarmBlocked(updatedAlarm);

            if (!isDismissedByCurrentUser &&
                !isIgnoredBlocked &&
                updatedAlarm.isEnabled &&
                updatedAlarm.isSharedAlarmEnabled) {
              

              final now = DateTime.now();
              final nextOccurrence = Utils.getNextOccurrenceDateTime(
                updatedAlarm,
                now: now,
                treatCurrentMinuteAsPassed: true,
              );
              int intervalToAlarm = nextOccurrence.difference(now).inMilliseconds;
              
              if (intervalToAlarm > 0) {
                debugPrint('🔄 Applying shared alarm update: ${updatedAlarm.alarmTime}');
                

                clearAlarmTracking(updatedAlarm.firestoreId ?? '', true);
                

                updateSharedAlarmCache(
                  updatedAlarm,
                  intervalToAlarm,
                  scheduledTriggerAtMs: nextOccurrence.millisecondsSinceEpoch,
                );
                
                debugPrint('✅ Automatically updated shared alarm to new time: ${updatedAlarm.alarmTime}');
                

                refreshTimer = true;
                refreshUpcomingAlarms();
                

                if (lastEditedUserId != null && 
                    currentUserId != null && 
                    lastEditedUserId != currentUserId) {
                  debugPrint('👥 Alarm updated by another user - this is a receiver update');
                  

                  showSharedAlarmUpdateNotification(
                    updatedAlarm.alarmTime,
                    updatedAlarm.ownerName ?? 'Someone',
                  );
                }
              } else {
                debugPrint('⏰ Updated shared alarm time is in the past, clearing cache');
                clearSharedAlarmCache(
                  alarmId: updatedAlarm.firestoreId,
                  expectedScheduleVersion: updatedAlarm.scheduleVersion,
                );
              }
            } else {
              debugPrint('❌ Updated alarm is disabled, dismissed, or not shared, clearing cache');
              if (!updatedAlarm.isEnabled ||
                  lastScheduledAlarmId == updatedAlarm.firestoreId) {
                clearSharedAlarmCache(
                  alarmId: updatedAlarm.firestoreId,
                  expectedScheduleVersion: updatedAlarm.scheduleVersion,
                );
              }
              if (isDismissedByCurrentUser) {
                refreshTimer = true;
                refreshUpcomingAlarms();
              }
            }
          } catch (e) {
            debugPrint('❌ Error processing shared alarm update: $e');
          }
        }
      }
    }, onError: (error) {
      debugPrint('❌ Error in shared alarm listener: $error');
    });
  }

  
  static int _fallbackSharedFetchSeq = 0;

  Future<({int? cacheGeneration, int? fcmArmGeneration, int fetchGeneration})>
      _captureSharedFetchBaseline({bool reserveFetchSeq = true}) async {
    try {
      final raw = await alarmChannel.invokeMethod<dynamic>(
        'getSharedAlarmCacheState',
        {'reserveFetchSeq': reserveFetchSeq},
      );
      if (raw is Map) {
        final cacheGen = (raw['cacheGeneration'] as num?)?.toInt();
        final fcmGen = (raw['fcmArmGeneration'] as num?)?.toInt();
        final fetchGen = (raw['fetchGeneration'] as num?)?.toInt();
        return (
          cacheGeneration: cacheGen,
          fcmArmGeneration: fcmGen,
          fetchGeneration: (fetchGen != null && fetchGen > 0)
              ? fetchGen
              : ++_fallbackSharedFetchSeq,
        );
      }
    } catch (_) {}
    return (
      cacheGeneration: null,
      fcmArmGeneration: null,
      fetchGeneration: ++_fallbackSharedFetchSeq,
    );
  }

  Future<void> forceRefreshSharedAlarms({
    bool preferServerFetch = true,
  }) async {
    if (userModel.value == null) return;

    try {
      debugPrint('🔄 Force refreshing shared alarms from Firestore...');

      final fetchBaseline = await _captureSharedFetchBaseline();
      bool serverFetchSucceeded = false;
      QuerySnapshot sharedAlarmsSnapshot;
      final query = FirebaseFirestore.instance
          .collection('sharedAlarms')
          .where(Filter.or(
            Filter('sharedUserIds', arrayContains: userModel.value!.id),
            Filter('ownerId', isEqualTo: userModel.value!.id),
          ))
          .where('isEnabled', isEqualTo: true);
      if (preferServerFetch) {
        try {
          sharedAlarmsSnapshot =
              await query.get(const GetOptions(source: Source.server));
          serverFetchSucceeded = true;
        } catch (e) {
          debugPrint(
            '⚠️ Server fetch unavailable during shared refresh ($e); falling back to local cache',
          );
          sharedAlarmsSnapshot = await query.get();
        }
      } else {
        sharedAlarmsSnapshot = await query.get();
      }

      debugPrint(
        '📊 Found ${sharedAlarmsSnapshot.docs.length} enabled shared alarms in Firestore',
      );

      if (sharedAlarmsSnapshot.docs.isEmpty) {
        if (serverFetchSucceeded || !preferServerFetch) {
          debugPrint('❌ No shared alarms found, clearing cache');
          await clearSharedAlarmCache(
            expectedCacheGeneration: fetchBaseline.cacheGeneration,
            authoritativeFetchGeneration:
                serverFetchSucceeded ? fetchBaseline.fetchGeneration : null,
          );
        }
        return;
      }

      AlarmModel? latestSharedAlarm;
      DateTime? latestOccurrence;
      int shortestInterval = -1;
      final now = DateTime.now();

      for (DocumentSnapshot doc in sharedAlarmsSnapshot.docs) {
        try {
          if (FirestoreDb.isDocDismissedByUser(doc, userModel.value!.id)) {
            continue;
          }
          AlarmModel alarm = AlarmModel.fromDocumentSnapshot(
            documentSnapshot: doc,
            user: userModel.value!,
          );
          if (!alarm.isEnabled ||
              alarm.minutesSinceMidnight < 0 ||
              isIgnoredSharedAlarmBlocked(alarm) ||
              isBlockedSharedAlarm(alarm.firestoreId)) {
            continue;
          }

          final nextOccurrence = Utils.getNextOccurrenceDateTime(
            alarm,
            now: now,
            treatCurrentMinuteAsPassed: true,
          );
          int intervalToAlarm = nextOccurrence.difference(now).inMilliseconds;

          debugPrint(
            '⏰ Checking alarm ${alarm.firestoreId}: ${alarm.alarmTime}, interval: ${intervalToAlarm}ms',
          );

          if (intervalToAlarm > 0 &&
              (shortestInterval == -1 || intervalToAlarm < shortestInterval)) {
            latestSharedAlarm = alarm;
            latestOccurrence = nextOccurrence;
            shortestInterval = intervalToAlarm;
            debugPrint('✅ This is now the closest alarm to ring');
          }
        } catch (e) {
          debugPrint('❌ Error processing shared alarm ${doc.id}: $e');
        }
      }

      if (latestSharedAlarm != null && shortestInterval > 0) {
        debugPrint(
          '🎯 Selected shared alarm: ${latestSharedAlarm.alarmTime} (ID: ${latestSharedAlarm.firestoreId})',
        );
        final sharedId = latestSharedAlarm.firestoreId ?? '';
        if (lastScheduledAlarmId != sharedId ||
            lastScheduledAlarmOccurrence != latestOccurrence) {
          clearAlarmTracking(sharedId, true);
        }

        // Commit schedule and recovery metadata atomically under native
        // sharedCacheLock without overwriting an active FCM_ARMED timer.
        await scheduleAlarmIfNeeded(
          latestSharedAlarm,
          true,
          authoritativeFetchFcmArmGen:
              serverFetchSucceeded ? fetchBaseline.fcmArmGeneration : null,
          authoritativeFetchGeneration:
              serverFetchSucceeded ? fetchBaseline.fetchGeneration : null,
          triggerRefreshOnBlocked: false,
        );

        refreshTimer = true;
        refreshUpcomingAlarms();
      } else if (serverFetchSucceeded || !preferServerFetch) {
        debugPrint(
          '⏰ No valid shared alarms found or all are in the past, clearing cache',
        );
        await clearSharedAlarmCache(
          expectedCacheGeneration: fetchBaseline.cacheGeneration,
          authoritativeFetchGeneration:
              serverFetchSucceeded ? fetchBaseline.fetchGeneration : null,
        );
      }
    } catch (e) {
      debugPrint('❌ Error force refreshing shared alarms: $e');
    }
  }
  
  
  static Map<String, dynamic> buildSharedCacheArguments(
    AlarmModel sharedAlarm,
    int intervalToAlarm, {
    int? scheduledTriggerAtMs,
    int? authoritativeFetchFcmArmGen,
    int? authoritativeFetchGeneration,
    String? userId,
  }) {
    final hasRepeatDays = sharedAlarm.days.any((day) => day);
    final useRepeatingOffset =
        hasRepeatDays && sharedAlarm.memberOffsetMinutes > 0;
    final effectiveTargetTime = useRepeatingOffset &&
            sharedAlarm.mainTargetAlarmTime != null &&
            sharedAlarm.mainTargetAlarmTime!.isNotEmpty
        ? sharedAlarm.mainTargetAlarmTime!
        : (sharedAlarm.targetAlarmTime ?? '');
    final effectiveTargetDate = useRepeatingOffset &&
            sharedAlarm.mainTargetAlarmDate != null &&
            sharedAlarm.mainTargetAlarmDate!.isNotEmpty
        ? sharedAlarm.mainTargetAlarmDate!
        : (sharedAlarm.targetAlarmDate ?? '');
    final effectiveMainTime = useRepeatingOffset &&
            sharedAlarm.mainAlarmTime != null &&
            sharedAlarm.mainAlarmTime!.isNotEmpty
        ? sharedAlarm.mainAlarmTime!
        : '';
    return {
      'alarmTime': sharedAlarm.alarmTime,
      'alarmID': sharedAlarm.firestoreId ?? '',
      'intervalToAlarm': intervalToAlarm,
      if (scheduledTriggerAtMs != null && scheduledTriggerAtMs > 0)
        'scheduledTriggerAtMs': scheduledTriggerAtMs,
      if (authoritativeFetchFcmArmGen != null)
        'authoritativeFetchFcmArmGen': authoritativeFetchFcmArmGen,
      if (authoritativeFetchGeneration != null &&
          authoritativeFetchGeneration > 0)
        'authoritativeFetchGeneration': authoritativeFetchGeneration,
      if (sharedAlarm.scheduleVersion != null &&
          sharedAlarm.scheduleVersion! > 0)
        'scheduleVersion': sharedAlarm.scheduleVersion,
      if (userId != null && userId.isNotEmpty) 'userId': userId,
      'isActivityEnabled': sharedAlarm.isActivityEnabled,
      'isLocationEnabled': sharedAlarm.isLocationEnabled,
      'location': sharedAlarm.location,
      'locationConditionType': sharedAlarm.locationConditionType,
      'isWeatherEnabled': sharedAlarm.isWeatherEnabled,
      'weatherConditionType': sharedAlarm.weatherConditionType,
      'weatherTypes': jsonEncode(sharedAlarm.weatherTypes),
      'days': sharedAlarm.boolListToString(sharedAlarm.days),
      'alarmDate': sharedAlarm.alarmDate,
      'ringOn': sharedAlarm.ringOn,
      'isTimezoneEnabled': sharedAlarm.isTimezoneEnabled,
      'timezoneId': sharedAlarm.timezoneId,
      'targetAlarmTime': effectiveTargetTime,
      'targetAlarmDate': effectiveTargetDate,
      'mainAlarmTime': effectiveMainTime,
      'memberOffsetMinutes':
          useRepeatingOffset ? sharedAlarm.memberOffsetMinutes : 0,
      'memberOffsetBefore': sharedAlarm.memberOffsetBefore,
    };
  }

  static Map<String, dynamic> buildNativeScheduleArguments(
    AlarmModel alarm,
    int intervalToAlarm, {
    required bool isShared,
    int? scheduledTriggerAtMs,
    int? authoritativeFetchFcmArmGen,
    int? authoritativeFetchGeneration,
    String? userId,
  }) {
    final alarmId = isShared ? (alarm.firestoreId ?? '') : alarm.alarmID;
    final hasRepeatDays = alarm.days.any((day) => day);
    final useRepeatingOffset =
        isShared && hasRepeatDays && alarm.memberOffsetMinutes > 0;
    final effectiveTargetTime = useRepeatingOffset &&
            alarm.mainTargetAlarmTime != null &&
            alarm.mainTargetAlarmTime!.isNotEmpty
        ? alarm.mainTargetAlarmTime!
        : (alarm.targetAlarmTime ?? '');
    final effectiveTargetDate = useRepeatingOffset &&
            alarm.mainTargetAlarmDate != null &&
            alarm.mainTargetAlarmDate!.isNotEmpty
        ? alarm.mainTargetAlarmDate!
        : (alarm.targetAlarmDate ?? '');
    final effectiveMainTime = useRepeatingOffset &&
            alarm.mainAlarmTime != null &&
            alarm.mainAlarmTime!.isNotEmpty
        ? alarm.mainAlarmTime!
        : '';
    return {
      'isSharedAlarm': isShared,
      'isActivityEnabled': alarm.isActivityEnabled,
      'isLocationEnabled': alarm.isLocationEnabled,
      'locationConditionType': alarm.locationConditionType,
      'isWeatherEnabled': alarm.isWeatherEnabled,
      'weatherConditionType': alarm.weatherConditionType,
      'intervalToAlarm': intervalToAlarm,
      if (scheduledTriggerAtMs != null && scheduledTriggerAtMs > 0)
        'scheduledTriggerAtMs': scheduledTriggerAtMs,
      if (isShared && authoritativeFetchFcmArmGen != null)
        'authoritativeFetchFcmArmGen': authoritativeFetchFcmArmGen,
      if (isShared &&
          authoritativeFetchGeneration != null &&
          authoritativeFetchGeneration > 0)
        'authoritativeFetchGeneration': authoritativeFetchGeneration,
      if (isShared &&
          alarm.scheduleVersion != null &&
          alarm.scheduleVersion! > 0)
        'scheduleVersion': alarm.scheduleVersion,
      if (isShared && userId != null && userId.isNotEmpty) 'userId': userId,
      'location': alarm.location,
      'weatherTypes': jsonEncode(alarm.weatherTypes),
      'alarmID': alarmId,
      'smartControlCombinationType': alarm.smartControlCombinationType,
      if (isShared) ...{
        'days': alarm.boolListToString(alarm.days),
        'alarmDate': alarm.alarmDate,
        'ringOn': alarm.ringOn,
        'isTimezoneEnabled': alarm.isTimezoneEnabled,
        'timezoneId': alarm.timezoneId,
        'targetAlarmTime': effectiveTargetTime,
        'targetAlarmDate': effectiveTargetDate,
        'mainAlarmTime': effectiveMainTime,
        'memberOffsetMinutes':
            useRepeatingOffset ? alarm.memberOffsetMinutes : 0,
        'memberOffsetBefore': alarm.memberOffsetBefore,
      },
    };
  }

  Future<void> updateSharedAlarmCache(
    AlarmModel sharedAlarm,
    int intervalToAlarm, {
    int? scheduledTriggerAtMs,
    int? authoritativeFetchFcmArmGen,
    int? authoritativeFetchGeneration,
    String? userId,
  }) async {
    try {
      await alarmChannel.invokeMethod(
        'updateSharedAlarmCache',
        buildSharedCacheArguments(
          sharedAlarm,
          intervalToAlarm,
          scheduledTriggerAtMs: scheduledTriggerAtMs,
          authoritativeFetchFcmArmGen: authoritativeFetchFcmArmGen,
          authoritativeFetchGeneration: authoritativeFetchGeneration,
          userId: userId ?? userModel.value?.id,
        ),
      );
      debugPrint('✅ Updated native SharedPreferences cache for shared alarm');
    } catch (e) {
      debugPrint('❌ Error updating shared alarm cache: $e');
    }
  }
  
  
  Future<void> clearSharedAlarmCache({
    String? alarmId,
    int? scheduledTriggerAtMs,
    int? expectedCacheGeneration,
    int? authoritativeFetchGeneration,
    int? expectedScheduleVersion,
  }) async {
    try {
      final args = <String, dynamic>{
        if (alarmId != null && alarmId.isNotEmpty) 'alarmID': alarmId,
        if (scheduledTriggerAtMs != null && scheduledTriggerAtMs > 0)
          'scheduledTriggerAtMs': scheduledTriggerAtMs,
        if (expectedCacheGeneration != null)
          'expectedCacheGeneration': expectedCacheGeneration,
        if (authoritativeFetchGeneration != null &&
            authoritativeFetchGeneration > 0)
          'authoritativeFetchGeneration': authoritativeFetchGeneration,
        if (expectedScheduleVersion != null && expectedScheduleVersion > 0)
          'expectedScheduleVersion': expectedScheduleVersion,
      };
      await alarmChannel.invokeMethod(
        'clearSharedAlarmCache',
        args.isNotEmpty ? args : null,
      );
      debugPrint('✅ Cleared native SharedPreferences shared alarm cache');
    } catch (e) {
      debugPrint('❌ Error clearing shared alarm cache: $e');
    }
  }

  final Set<String> _inFlightNativeIgnoredKeys = <String>{};

  void _scheduleLocalDisableRetry(
    AlarmModel targetAlarm, {
    required bool repairSqliteOnly,
    int? expectedMutationGeneration,
    int remainingAttempts = 2,
    Future<void> Function()? onSettled,
  }) {
    if (remainingAttempts <= 0) {
      return;
    }
    Future.delayed(const Duration(seconds: 5), () async {
      final retryOutcome = await IsarDb.retryDisableLocalAlarm(
        targetAlarm,
        repairSqliteOnly: repairSqliteOnly,
        expectedMutationGeneration: expectedMutationGeneration,
      );
      if (retryOutcome.isarCommitted ||
          retryOutcome.persisted ||
          retryOutcome.conflicted) {
        clearPendingIgnoredLocalAlarmIfMatching(targetAlarm);
      }
      if (retryOutcome.persisted || retryOutcome.conflicted) {
        if (onSettled != null) {
          await onSettled();
        }
        await refreshUpcomingAlarms();
        return;
      }
      _scheduleLocalDisableRetry(
        targetAlarm,
        repairSqliteOnly: retryOutcome.isarCommitted,
        expectedMutationGeneration: expectedMutationGeneration,
        remainingAttempts: remainingAttempts - 1,
        onSettled: onSettled,
      );
    });
  }

  /// Validates a queued native background-ignore event against [target] and
  /// returns whether to dismiss the occurrence and whether to acknowledge the
  /// queued native event.
  static ({bool shouldDismiss, bool shouldAcknowledge})
      evaluateNativeIgnoredEvent({
    required AlarmModel? target,
    required int? scheduledTriggerAtMs,
  }) {
    if (target == null) {
      return (shouldDismiss: false, shouldAcknowledge: false);
    }
    if (target.minutesSinceMidnight < 0 || !target.isEnabled) {
      return (shouldDismiss: false, shouldAcknowledge: true);
    }
    // Unstamped queued events cannot be verified against a specific occurrence,
    // so drop them rather than risking disabling a later schedule for the same ID.
    if (scheduledTriggerAtMs == null || scheduledTriggerAtMs <= 0) {
      return (shouldDismiss: false, shouldAcknowledge: true);
    }
    if (!Utils.isScheduledTriggerValid(
      target,
      scheduledTriggerAtMs: scheduledTriggerAtMs,
    )) {
      return (shouldDismiss: false, shouldAcknowledge: true);
    }
    return (shouldDismiss: true, shouldAcknowledge: false);
  }

  Future<void> _acknowledgePendingIgnoredAlarm(
    String alarmId,
    bool isSharedAlarm,
    int scheduledTriggerAtMs,
  ) async {
    try {
      await alarmChannel.invokeMethod('acknowledgePendingIgnoredAlarm', {
        'alarmID': alarmId,
        'isSharedAlarm': isSharedAlarm,
        'scheduledTriggerAtMs': scheduledTriggerAtMs,
      });
    } catch (e) {
      debugPrint('Could not acknowledge pending ignored alarm $alarmId: $e');
    }
  }

  /// Persists an ignored/cancelled non-repeating occurrence for [targetAlarm]
  /// and returns an exclusion ID if persistence is still pending retry.
  Future<String?> ignoreAlarmOccurrence(
    AlarmModel targetAlarm, {
    bool isShared = false,
    int? scheduledTriggerAtMs,
    Future<void> Function()? onRetrySettled,
  }) async {
    if (targetAlarm.minutesSinceMidnight < 0 || !targetAlarm.isEnabled) {
      return null;
    }
    targetAlarm.isSharedAlarmEnabled =
        targetAlarm.isSharedAlarmEnabled || isShared;
    if (!targetAlarm.days.every((element) => element == false)) {
      return null;
    }

    final targetId = targetAlarm.isSharedAlarmEnabled
        ? (targetAlarm.firestoreId ?? targetAlarm.alarmID)
        : targetAlarm.alarmID;

    if (!targetAlarm.isSharedAlarmEnabled) {
      final outcome = await IsarDb.disableLocalAlarm(targetAlarm);
      if (!outcome.persisted && !outcome.conflicted) {
        if (!outcome.isarCommitted) {
          markPendingIgnoredLocalAlarm(targetAlarm);
        } else {
          clearPendingIgnoredLocalAlarmIfMatching(targetAlarm);
        }
        _scheduleLocalDisableRetry(
          targetAlarm,
          repairSqliteOnly: outcome.isarCommitted,
          expectedMutationGeneration: outcome.mutationGeneration,
          onSettled: onRetrySettled,
        );
        return targetId.isNotEmpty ? targetId : null;
      }
      clearPendingIgnoredLocalAlarmIfMatching(targetAlarm);
      return null;
    }

    final currentUser =
        userModel.value ?? await SecureStorageProvider().retrieveUserModel();
    markIgnoredSharedAlarm(targetAlarm, pendingRetry: true);
    final outcome = await FirestoreDb.ignoreSharedAlarmForUser(
      currentUser,
      targetAlarm,
    );
    if (outcome.persisted) {
      markIgnoredSharedAlarm(targetAlarm, pendingRetry: false);
      await clearSharedAlarmCache(
        alarmId: targetAlarm.firestoreId,
        scheduledTriggerAtMs: scheduledTriggerAtMs,
      );
      return null;
    }
    if (outcome.conflicted) {
      clearIgnoredSharedAlarm(targetAlarm.firestoreId);
      return null;
    }

    blockSharedAlarmRescheduling(
      targetAlarm.firestoreId,
      targetAlarm.alarmTime,
    );
    _scheduleSharedDisableRetry(
      currentUser,
      targetAlarm,
      repairFirestoreOnly: outcome.sqliteCommitted,
      repairSqliteOnly: outcome.firestoreCommitted,
      scheduledTriggerAtMs: scheduledTriggerAtMs,
      onSettled: onRetrySettled,
    );
    return targetId.isNotEmpty ? targetId : null;
  }

  void _scheduleSharedDisableRetry(
    UserModel? currentUser,
    AlarmModel targetAlarm, {
    required bool repairFirestoreOnly,
    required bool repairSqliteOnly,
    int remainingAttempts = 2,
    int? scheduledTriggerAtMs,
    Future<void> Function()? onSettled,
  }) {
    if (remainingAttempts <= 0) {
      return;
    }
    Future.delayed(const Duration(seconds: 5), () async {
      final retryOutcome = await FirestoreDb.retryIgnoreSharedAlarmForUser(
        currentUser,
        targetAlarm,
        repairFirestoreOnly: repairFirestoreOnly,
        repairSqliteOnly: repairSqliteOnly,
      );
      if (retryOutcome.conflicted) {
        clearIgnoredSharedAlarm(targetAlarm.firestoreId);
      } else {
        markIgnoredSharedAlarm(
          targetAlarm,
          pendingRetry: !retryOutcome.persisted,
        );
      }
      if (retryOutcome.persisted) {
        await clearSharedAlarmCache(
          alarmId: targetAlarm.firestoreId,
          scheduledTriggerAtMs: scheduledTriggerAtMs,
        );
      }
      if (retryOutcome.persisted || retryOutcome.conflicted) {
        if (onSettled != null) {
          await onSettled();
        }
        await refreshUpcomingAlarms();
        return;
      }
      _scheduleSharedDisableRetry(
        currentUser,
        targetAlarm,
        repairFirestoreOnly: retryOutcome.sqliteCommitted,
        repairSqliteOnly: retryOutcome.firestoreCommitted,
        remainingAttempts: remainingAttempts - 1,
        scheduledTriggerAtMs: scheduledTriggerAtMs,
        onSettled: onSettled,
      );
    });
  }

  /// Repairs a half-committed shared ignore (Firestore dismissed or deleted,
  /// SQLite mirror still enabled) before allowing a replayed background ignore
  /// event to acknowledge.
  static Future<bool> reconcilePendingSharedDisableReplay({
    required String alarmId,
    required int? scheduledTriggerAtMs,
    required Future<bool> Function(String alarmId) hasEnabledSqliteRow,
    required Future<({AlarmModel alarm, bool isDismissedForUser})?> Function(
      String alarmId,
    ) findRemoteSharedAlarm,
    Future<AlarmModel?> Function(String alarmId)? findEnabledSqliteAlarm,
    required Future<
            ({
              bool firestoreCommitted,
              bool sqliteCommitted,
              bool persisted,
              bool conflicted,
            })>
        Function(AlarmModel expectedSnapshot) retryRepairSqlite,
    required void Function(AlarmModel expectedSnapshot) scheduleSqliteRetry,
    Future<void> Function(AlarmModel expectedSnapshot)? onRepaired,
  }) async {
    final sqliteStillEnabled = await hasEnabledSqliteRow(alarmId);
    if (!sqliteStillEnabled) {
      return true;
    }
    final remote = await findRemoteSharedAlarm(alarmId);
    if (remote != null && !remote.isDismissedForUser) {
      return true;
    }
    if (scheduledTriggerAtMs == null || scheduledTriggerAtMs <= 0) {
      return true;
    }

    AlarmModel targetForRepair;
    if (remote != null) {
      final remoteAlarm = remote.alarm;
      if (!Utils.isScheduledTriggerValid(
        remoteAlarm,
        scheduledTriggerAtMs: scheduledTriggerAtMs,
        requireEnabled: false,
      )) {
        return true;
      }
      targetForRepair = remoteAlarm;
    } else {
      if (findEnabledSqliteAlarm == null) {
        return true;
      }
      final sqliteAlarm = await findEnabledSqliteAlarm(alarmId);
      if (sqliteAlarm == null || !sqliteAlarm.isSharedAlarmEnabled) {
        return true;
      }
      if (!Utils.isScheduledTriggerValid(
        sqliteAlarm,
        scheduledTriggerAtMs: scheduledTriggerAtMs,
        requireEnabled: false,
      )) {
        return true;
      }
      if (sqliteAlarm.firestoreId != null &&
          sqliteAlarm.firestoreId!.isNotEmpty &&
          sqliteAlarm.firestoreId != alarmId) {
        final altRemote = await findRemoteSharedAlarm(sqliteAlarm.firestoreId!);
        if (altRemote != null && !altRemote.isDismissedForUser) {
          return true;
        }
      }
      targetForRepair = sqliteAlarm;
    }

    final retryOutcome = await retryRepairSqlite(targetForRepair);
    if (retryOutcome.persisted || retryOutcome.conflicted) {
      if (retryOutcome.persisted && onRepaired != null) {
        await onRepaired(targetForRepair);
      }
      return true;
    }
    scheduleSqliteRetry(targetForRepair);
    return false;
  }

  /// Repairs a half-committed local disable (Isar disabled, SQLite still enabled)
  /// before allowing a replayed background ignore event to be acknowledged.
  static Future<bool> reconcilePendingLocalDisableReplay({
    required String alarmId,
    required int? scheduledTriggerAtMs,
    required Future<bool> Function(String alarmId) hasEnabledSqliteRow,
    required Future<AlarmModel?> Function(String alarmId) findLocalAlarm,
    required Future<({bool isarCommitted, bool persisted, bool conflicted})>
        Function(AlarmModel expectedSnapshot)
            retryRepairSqlite,
    required void Function(AlarmModel expectedSnapshot) scheduleSqliteRetry,
  }) async {
    final sqliteStillEnabled = await hasEnabledSqliteRow(alarmId);
    if (!sqliteStillEnabled) {
      return true;
    }
    final isarAlarm = await findLocalAlarm(alarmId);
    if (isarAlarm == null ||
        isarAlarm.isSharedAlarmEnabled ||
        isarAlarm.isEnabled) {
      return true;
    }
    if (scheduledTriggerAtMs == null ||
        scheduledTriggerAtMs <= 0 ||
        !Utils.isScheduledTriggerValid(
          isarAlarm,
          scheduledTriggerAtMs: scheduledTriggerAtMs,
          requireEnabled: false,
        )) {
      return true;
    }
    final retryOutcome = await retryRepairSqlite(isarAlarm);
    if (retryOutcome.persisted || retryOutcome.conflicted) {
      return true;
    }
    scheduleSqliteRetry(isarAlarm);
    return false;
  }

  /// Processes one native background ignore event if it still matches the
  /// intended occurrence, retaining queued events across transient failures.
  Future<bool> handleNativeIgnoredAlarm({
    required String alarmId,
    required bool isSharedAlarm,
    int? scheduledTriggerAtMs,
  }) async {
    if (alarmId.isEmpty) return true;
    final triggerMs = scheduledTriggerAtMs ?? -1;
    final key = '$alarmId|$isSharedAlarm|$triggerMs';
    if (_inFlightNativeIgnoredKeys.contains(key)) {
      return false;
    }
    _inFlightNativeIgnoredKeys.add(key);
    try {
      AlarmModel? target;
      try {
        if (isSharedAlarm) {
          final currentUser = userModel.value ??
              await SecureStorageProvider().retrieveUserModel();
          target = await FirestoreDb.getLatestAlarm(
            currentUser,
            genFakeAlarmModel(),
            false,
            triggeredAlarmId: alarmId,
          );
        } else {
          target = await IsarDb.getLatestAlarm(
            genFakeAlarmModel(),
            false,
            triggeredAlarmId: alarmId,
          );
        }
      } catch (e) {
        debugPrint(
          'Retaining native ignored event for $alarmId due to lookup error: $e',
        );
        return false;
      }

      final decision = evaluateNativeIgnoredEvent(
        target: target,
        scheduledTriggerAtMs: scheduledTriggerAtMs,
      );
      if (!decision.shouldDismiss) {
        if (decision.shouldAcknowledge && !isSharedAlarm) {
          try {
            final shouldAcknowledge =
                await reconcilePendingLocalDisableReplay(
              alarmId: alarmId,
              scheduledTriggerAtMs: scheduledTriggerAtMs,
              hasEnabledSqliteRow: IsarDb.hasEnabledSqliteAlarm,
              findLocalAlarm: IsarDb.findLocalAlarmById,
              retryRepairSqlite: (expectedSnapshot) =>
                  IsarDb.retryDisableLocalAlarm(
                expectedSnapshot,
                repairSqliteOnly: true,
              ),
              scheduleSqliteRetry: (expectedSnapshot) =>
                  _scheduleLocalDisableRetry(
                expectedSnapshot,
                repairSqliteOnly: true,
                onSettled: () => _acknowledgePendingIgnoredAlarm(
                  alarmId,
                  isSharedAlarm,
                  triggerMs,
                ),
              ),
            );
            if (!shouldAcknowledge) {
              return false;
            }
          } catch (e) {
            debugPrint(
              'Retaining native ignored event for $alarmId due to SQLite repair check error: $e',
            );
            return false;
          }
        } else if (decision.shouldAcknowledge && isSharedAlarm) {
          try {
            final currentUser = userModel.value ??
                await SecureStorageProvider().retrieveUserModel();
            final shouldAcknowledge =
                await reconcilePendingSharedDisableReplay(
              alarmId: alarmId,
              scheduledTriggerAtMs: scheduledTriggerAtMs,
              hasEnabledSqliteRow: FirestoreDb.hasEnabledSharedSqliteAlarm,
              findRemoteSharedAlarm: (id) =>
                  FirestoreDb.findSharedAlarmById(currentUser, id),
              findEnabledSqliteAlarm: FirestoreDb.findEnabledSharedSqliteAlarm,
              retryRepairSqlite: (expectedSnapshot) =>
                  FirestoreDb.retryIgnoreSharedAlarmForUser(
                currentUser,
                expectedSnapshot,
                repairSqliteOnly: true,
              ),
              scheduleSqliteRetry: (expectedSnapshot) =>
                  _scheduleSharedDisableRetry(
                currentUser,
                expectedSnapshot,
                repairFirestoreOnly: false,
                repairSqliteOnly: true,
                scheduledTriggerAtMs: scheduledTriggerAtMs,
                onSettled: () => _acknowledgePendingIgnoredAlarm(
                  alarmId,
                  isSharedAlarm,
                  triggerMs,
                ),
              ),
              onRepaired: (expectedSnapshot) => clearSharedAlarmCache(
                alarmId: expectedSnapshot.firestoreId ?? alarmId,
                scheduledTriggerAtMs: scheduledTriggerAtMs,
              ),
            );
            if (!shouldAcknowledge) {
              return false;
            }
          } catch (e) {
            debugPrint(
              'Retaining native ignored event for shared alarm $alarmId due to SQLite repair check error: $e',
            );
            return false;
          }
        }
        if (decision.shouldAcknowledge) {
          await _acknowledgePendingIgnoredAlarm(
            alarmId,
            isSharedAlarm,
            triggerMs,
          );
        }
        return decision.shouldAcknowledge;
      }

      final excludedId = await ignoreAlarmOccurrence(
        target,
        isShared: isSharedAlarm,
        scheduledTriggerAtMs: scheduledTriggerAtMs,
        onRetrySettled: () => _acknowledgePendingIgnoredAlarm(
          alarmId,
          isSharedAlarm,
          triggerMs,
        ),
      );
      if (excludedId == null) {
        await _acknowledgePendingIgnoredAlarm(
          alarmId,
          isSharedAlarm,
          triggerMs,
        );
        return true;
      }
      return false;
    } finally {
      _inFlightNativeIgnoredKeys.remove(key);
    }
  }

  Future<void> processPendingIgnoredAlarms({
    bool includeLocal = true,
    bool includeShared = true,
  }) async {
    try {
      final pending = await alarmChannel.invokeListMethod<dynamic>(
        'getPendingIgnoredAlarms',
      );
      if (pending == null || pending.isEmpty) {
        return;
      }
      for (final rawItem in pending) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        final alarmId = item['alarmID']?.toString() ?? '';
        final isShared = item['isSharedAlarm'] == true;
        if (isShared && !includeShared) continue;
        if (!isShared && !includeLocal) continue;
        final scheduledTriggerAtMs =
            (item['scheduledTriggerAtMs'] as num?)?.toInt();
        if (alarmId.isEmpty) continue;
        await handleNativeIgnoredAlarm(
          alarmId: alarmId,
          isSharedAlarm: isShared,
          scheduledTriggerAtMs: scheduledTriggerAtMs,
        );
      }
    } catch (e) {
      debugPrint('Could not process pending ignored alarms: $e');
    }
  }

  /// Selects the next eligible shared alarm while skipping ignored or
  /// dismissed alarms so they never block subsequent shared alarms.
  static Future<AlarmModel?> selectNextEligibleSharedAlarmCandidate({
    required Set<String> initialExcludedIds,
    required Future<AlarmModel> Function(Set<String> excludedIds) fetchCandidate,
    required Future<bool> Function(AlarmModel candidate) isBlocked,
    int maxAttempts = 10,
  }) async {
    final excludedIds = Set<String>.from(initialExcludedIds);
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      final candidate = await fetchCandidate(excludedIds);
      if (candidate.minutesSinceMidnight < 0 ||
          !candidate.isEnabled ||
          !candidate.isSharedAlarmEnabled) {
        return null;
      }
      if (!await isBlocked(candidate)) {
        return candidate;
      }
      final candidateId = candidate.firestoreId ?? candidate.alarmID;
      if (candidateId.isEmpty || !excludedIds.add(candidateId)) {
        return null;
      }
    }
    return null;
  }

  Future<bool> isSharedCandidateBlocked(AlarmModel candidate) async {
    if (isIgnoredSharedAlarmBlocked(candidate)) {
      debugPrint(
        'Blocking ignored shared alarm in refresh: ${candidate.alarmTime}, ID: ${candidate.firestoreId}',
      );
      return true;
    }
    if (isBlockedSharedAlarm(candidate.firestoreId)) {
      debugPrint(
        'Blocking blocked shared alarm in refresh: ${candidate.alarmTime}, ID: ${candidate.firestoreId}',
      );
      return true;
    }
    if (userModel.value != null) {
      try {
        final alarmDoc = await FirebaseFirestore.instance
            .collection('sharedAlarms')
            .doc(candidate.firestoreId)
            .get();
        if (alarmDoc.exists) {
          final data = alarmDoc.data() as Map<String, dynamic>;
          final isDocEnabled = data['isEnabled'] == true;
          if (!isDocEnabled) {
            clearIgnoredSharedAlarm(candidate.firestoreId);
            debugPrint(
              '🚫 Shared alarm disabled in Firestore, blocking stale schedule: ${candidate.alarmTime}',
            );
            return true;
          }
          if (FirestoreDb.isRawDataDismissedByUser(
            data,
            userModel.value!.id,
          )) {
            debugPrint(
              '🚫 Shared alarm dismissed by current user, blocking: ${candidate.alarmTime}',
            );
            return true;
          }
        } else {
          clearIgnoredSharedAlarm(candidate.firestoreId);
          return true;
        }
      } catch (e) {
        debugPrint('⚠️ Error checking dismissal status: $e');
      }
    }
    return false;
  }

  refreshUpcomingAlarms() async {
    // Stronger debounce mechanism to prevent rapid successive calls
    if (isRefreshing) {
      debugPrint('Skipping refresh - already in progress');
      return;
    }
    
    // Increase minimum delay between refresh calls to 5 seconds
    final currentTime = DateTime.now().millisecondsSinceEpoch;
    if (currentTime - lastRefreshTime < 5000) {
      debugPrint('Skipping refresh - too soon since last refresh (${currentTime - lastRefreshTime}ms ago)');
      delayToSchedule?.cancel();
      return;
    }

    if (delayToSchedule != null && delayToSchedule!.isActive) {
      debugPrint('Skipping refresh - delay timer already active');
      return;
    }

    // Increase delay to 3 seconds to ensure stability
    delayToSchedule = Timer(const Duration(seconds: 3), () async {
      isRefreshing = true;
      try {
        debugPrint('Starting alarm refresh...');
        lastRefreshTime = DateTime.now().millisecondsSinceEpoch;
        // Cancel timer if we have to refresh
        if (refreshTimer == true) {
          if (_timer.isActive) _timer.cancel();
          if (_delayTimer != null) _delayTimer?.cancel();
          refreshTimer = false;
        }

        // Process local native ignores before selecting/arming the local alarm,
        // and defer shared-ignore Firestore network work until local is armed.
        await processPendingIgnoredAlarms(
          includeLocal: true,
          includeShared: false,
        );
        AlarmModel alarmRecord = genFakeAlarmModel();
        
        // Get local non-shared alarms from Isar and schedule immediately so
        // multi-round Firestore shared candidate selection cannot push local
        // scheduling past an imminent trigger minute.
        AlarmModel isarLatestAlarm = await IsarDb.getLatestAlarm(
          alarmRecord,
          true,
          isExcluded: isIgnoredLocalAlarmBlocked,
        );

        if (isarLatestAlarm.minutesSinceMidnight >= 0 && isarLatestAlarm.isEnabled) {
          await scheduleAlarmIfNeeded(isarLatestAlarm, false);
          debugPrint('Scheduled local alarm: ${isarLatestAlarm.alarmTime}');
        } else {
          debugPrint('No valid local alarm to schedule');
        }

        await processPendingIgnoredAlarms(
          includeLocal: false,
          includeShared: true,
        );

        // Get next eligible shared alarm from Firestore, excluding ignored and
        // dismissed alarms before candidate selection so they never block later ones
        final selectedSharedAlarm =
            await selectNextEligibleSharedAlarmCandidate(
          initialExcludedIds: recentlyDismissedAlarmIds,
          fetchCandidate: (excludedIds) => FirestoreDb.getLatestAlarm(
            userModel.value,
            genFakeAlarmModel(),
            true,
            excludedAlarmIds: excludedIds,
            isExcluded: isIgnoredSharedAlarmBlocked,
          ),
          isBlocked: isSharedCandidateBlocked,
        );
        final AlarmModel firestoreLatestAlarm =
            selectedSharedAlarm ?? (genFakeAlarmModel()
              ..minutesSinceMidnight = -1
              ..isEnabled = false
              ..isSharedAlarmEnabled = false);
        final bool isFirestoreAlarmBlocked = selectedSharedAlarm == null;
        
        // 2. Schedule the shared alarm if it's valid and not blocked
        if (firestoreLatestAlarm.minutesSinceMidnight >= 0 && 
            firestoreLatestAlarm.isEnabled &&
            firestoreLatestAlarm.isSharedAlarmEnabled &&
            !isFirestoreAlarmBlocked) {
          await scheduleAlarmIfNeeded(firestoreLatestAlarm, true);
          debugPrint('Scheduled shared alarm: ${firestoreLatestAlarm.alarmTime}');
        } else if (isFirestoreAlarmBlocked) {
          debugPrint('Skipped blocked shared alarm: ${firestoreLatestAlarm.alarmTime}');
        } else {
          debugPrint('No valid shared alarm to schedule');
        }
        
        // For display purposes only, determine which is the next to ring
        AlarmModel? displayAlarm;
        bool hasValidAlarm = false;
        
        if (isarLatestAlarm.minutesSinceMidnight >= 0 && isarLatestAlarm.isEnabled &&
            firestoreLatestAlarm.minutesSinceMidnight >= 0 && firestoreLatestAlarm.isEnabled &&
            !isFirestoreAlarmBlocked) {
          displayAlarm = Utils.getFirstScheduledAlarm(
            isarLatestAlarm,
            firestoreLatestAlarm,
            now: DateTime.now(),
            treatCurrentMinuteAsPassed: true,
          );
          hasValidAlarm = true;
        } else if (isarLatestAlarm.minutesSinceMidnight >= 0 && isarLatestAlarm.isEnabled) {
          displayAlarm = isarLatestAlarm;
          hasValidAlarm = true;
        } else if (firestoreLatestAlarm.minutesSinceMidnight >= 0 && firestoreLatestAlarm.isEnabled && !isFirestoreAlarmBlocked) {
          displayAlarm = firestoreLatestAlarm;
          hasValidAlarm = true;
        } else {
          // No valid alarms - don't use fake alarm data for display
          debugPrint('No valid alarms found for display');
          hasValidAlarm = false;
        }

        if (hasValidAlarm && displayAlarm != null) {
          final alarmToDisplay = displayAlarm;
          String timeToAlarm = Utils.timeUntilNextOccurrence(
            alarmToDisplay,
            treatCurrentMinuteAsPassed: true,
          );
          alarmTime.value = 'Rings in $timeToAlarm';

          // Cancel any existing timer to prevent leaks
          if (_timer.isActive) _timer.cancel();
          if (_delayTimer != null && _delayTimer!.isActive) {
            _delayTimer!.cancel();
          }

          // Start a periodic timer that updates every 30 seconds for accuracy
          _timer = Timer.periodic(const Duration(seconds: 30), (timer) {
            try {
              String updatedTimeToAlarm = Utils.timeUntilNextOccurrence(
                alarmToDisplay,
                treatCurrentMinuteAsPassed: true,
              );
              alarmTime.value = 'Rings in $updatedTimeToAlarm';
              debugPrint('Updated time-to-alarm: $updatedTimeToAlarm');
            } catch (e) {
              debugPrint('Error updating time display: $e');
            }
          });
        } else {
          // No valid alarms - stop any existing timer and show appropriate message
          if (_timer.isActive) _timer.cancel();
          if (_delayTimer != null && _delayTimer!.isActive) _delayTimer!.cancel();
          alarmTime.value = 'No upcoming alarms!';
          debugPrint('Set display to: No upcoming alarms!');
        }
        
        debugPrint('Alarm refresh completed successfully');
      } catch (e) {
        debugPrint('Error in refreshUpcomingAlarms: $e');
      } finally {
        isRefreshing = false;
      }
    });
  }

  // Helper method to schedule an alarm if needed
  static bool shouldSkipSharedSchedule({
    required String? trackedId,
    required TimeOfDay? trackedTime,
    required DateTime? trackedOccurrence,
    required bool? trackedIsShared,
    required String targetId,
    required TimeOfDay targetTime,
    required DateTime nextOccurrence,
    required bool nativeResyncPending,
  }) {
    if (nativeResyncPending || trackedIsShared != true) {
      return false;
    }
    return trackedId == targetId &&
        trackedTime?.hour == targetTime.hour &&
        trackedTime?.minute == targetTime.minute &&
        trackedOccurrence == nextOccurrence;
  }

  int _lastNativeRefreshRequestMs = 0;

  static ({
    bool needsResync,
    bool hasNewerNativeSchedule,
    bool missingNativeTimer,
  }) parseNativeSharedResync(dynamic raw) {
    if (raw is Map) {
      return (
        needsResync: raw['needsResync'] == true,
        hasNewerNativeSchedule: raw['hasNewerNativeSchedule'] == true,
        missingNativeTimer: raw['missingNativeTimer'] == true,
      );
    }
    if (raw is bool) {
      return (
        needsResync: raw,
        hasNewerNativeSchedule: false,
        missingNativeTimer: false,
      );
    }
    return (
      needsResync: false,
      hasNewerNativeSchedule: false,
      missingNativeTimer: false,
    );
  }

  static ({
    bool isArmed,
    bool isStaleDiscarded,
    bool isBlockedNewerNative,
    bool isFailed,
  }) parseScheduleAlarmOutcome(dynamic raw) {
    if (raw is Map) {
      final status = raw['status']?.toString() ?? '';
      if (status == 'stale_discarded') {
        return (
          isArmed: false,
          isStaleDiscarded: true,
          isBlockedNewerNative: false,
          isFailed: false,
        );
      }
      if (status == 'blocked_newer_native') {
        return (
          isArmed: false,
          isStaleDiscarded: false,
          isBlockedNewerNative: true,
          isFailed: false,
        );
      }
      if (status == 'failed' || raw['scheduled'] == false) {
        return (
          isArmed: false,
          isStaleDiscarded: false,
          isBlockedNewerNative: false,
          isFailed: true,
        );
      }
      return (
        isArmed: raw['scheduled'] == true ||
            status == 'scheduled' ||
            status == 'already_scheduled',
        isStaleDiscarded: false,
        isBlockedNewerNative: false,
        isFailed: false,
      );
    }
    if (raw is String) {
      final lower = raw.toLowerCase();
      if (lower.contains('stale') || lower == 'stale_discarded') {
        return (
          isArmed: false,
          isStaleDiscarded: true,
          isBlockedNewerNative: false,
          isFailed: false,
        );
      }
      if (lower.contains('blocked_newer_native')) {
        return (
          isArmed: false,
          isStaleDiscarded: false,
          isBlockedNewerNative: true,
          isFailed: false,
        );
      }
      if (lower.contains('failed')) {
        return (
          isArmed: false,
          isStaleDiscarded: false,
          isBlockedNewerNative: false,
          isFailed: true,
        );
      }
    }
    return (
      isArmed: true,
      isStaleDiscarded: false,
      isBlockedNewerNative: false,
      isFailed: false,
    );
  }

  void _triggerDebouncedNativeSharedRefresh() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastNativeRefreshRequestMs < 5000) {
      return;
    }
    _lastNativeRefreshRequestMs = nowMs;
    unawaited(forceRefreshSharedAlarms(preferServerFetch: true));
  }

  Future<void> scheduleAlarmIfNeeded(
    AlarmModel alarm,
    bool isShared, {
    int? authoritativeFetchFcmArmGen,
    int? authoritativeFetchGeneration,
    bool triggerRefreshOnBlocked = true,
  }) async {
    if (!alarm.isEnabled) {
      debugPrint('Alarm is disabled, not scheduling: ${alarm.alarmTime}');
      return;
    }

    if (!isShared && isIgnoredLocalAlarmBlocked(alarm)) {
      debugPrint(
        'Ignored local alarm disable pending, not scheduling: ${alarm.alarmTime}',
      );
      return;
    }

    if (isShared && isIgnoredSharedAlarmBlocked(alarm)) {
      debugPrint(
        'Ignored shared alarm disable pending or committed, not scheduling: ${alarm.alarmTime}',
      );
      return;
    }
    
    // Note: Dismissal check is now handled at the higher level in refreshUpcomingAlarms()
    // to avoid duplicate checks and improve performance
    
    if (alarm.minutesSinceMidnight < 0) {
      debugPrint('Invalid alarm sentinel, not scheduling: ${alarm.alarmTime}');
      return;
    }

    // Calculate time to alarm from the selected next occurrence (respecting
    // repeat days and date-specific alarms)
    final nowDateTime = DateTime.now();
    TimeOfDay alarmTimeOfDay = Utils.stringToTimeOfDay(alarm.alarmTime);
    final nextOccurrence = Utils.getNextOccurrenceDateTime(
      alarm,
      now: nowDateTime,
      treatCurrentMinuteAsPassed: true,
    );
    int intervalToAlarm = nextOccurrence.difference(nowDateTime).inMilliseconds;
    
    if (intervalToAlarm <= 0) {
      debugPrint('Alarm time is in the past, not scheduling: ${alarm.alarmTime}');
      return;
    }
    
    String alarmId = isShared ? (alarm.firestoreId ?? '') : alarm.alarmID.toString();
    
    // Enhanced tracking to prevent duplicate scheduling
    bool nativeResyncPending = false;
    if (isShared) {
      try {
        final rawResync = await alarmChannel.invokeMethod<dynamic>(
          'hasPendingNativeSharedResync',
          {
            'alarmID': alarmId,
            'scheduledTriggerAtMs': nextOccurrence.millisecondsSinceEpoch,
            if (authoritativeFetchFcmArmGen != null)
              'authoritativeFetchFcmArmGen': authoritativeFetchFcmArmGen,
            if (authoritativeFetchGeneration != null &&
                authoritativeFetchGeneration > 0)
              'authoritativeFetchGeneration': authoritativeFetchGeneration,
            if (alarm.scheduleVersion != null && alarm.scheduleVersion! > 0)
              'scheduleVersion': alarm.scheduleVersion,
          },
        );
        final resyncState = parseNativeSharedResync(rawResync);
        if (resyncState.hasNewerNativeSchedule) {
          debugPrint(
            'Newer native FCM shared schedule active; refusing to overwrite with stale candidate $alarmId ($nextOccurrence)',
          );
          if (triggerRefreshOnBlocked) {
            _triggerDebouncedNativeSharedRefresh();
          }
          return;
        }
        nativeResyncPending = resyncState.needsResync;
      } catch (_) {
        nativeResyncPending = false;
      }
    }
    bool alreadyScheduled = false;
    final occurrenceKey =
        '${nextOccurrence.year}-${nextOccurrence.month}-${nextOccurrence.day}_${nextOccurrence.hour}:${nextOccurrence.minute}';
    String trackingKey = "${isShared ? 'shared' : 'local'}_${alarmId}_$occurrenceKey";
    
    if (isShared) {
      alreadyScheduled = shouldSkipSharedSchedule(
        trackedId: lastScheduledAlarmId,
        trackedTime: lastScheduledAlarmTime,
        trackedOccurrence: lastScheduledAlarmOccurrence,
        trackedIsShared: lastScheduledAlarmIsShared,
        targetId: alarmId,
        targetTime: alarmTimeOfDay,
        nextOccurrence: nextOccurrence,
        nativeResyncPending: nativeResyncPending,
      );
    } else {
      alreadyScheduled = lastScheduledLocalAlarmId == alarmId &&
                        lastScheduledLocalAlarmTime?.hour == alarmTimeOfDay.hour &&
                        lastScheduledLocalAlarmTime?.minute == alarmTimeOfDay.minute &&
                        lastScheduledLocalAlarmOccurrence == nextOccurrence;
    }
    
    if (alreadyScheduled) {
      debugPrint('${isShared ? "Shared" : "Local"} alarm already scheduled with same time, skipping: ${alarm.alarmTime} (ID: $alarmId)');
      return;
    }
    
    // Prevent rapid rescheduling of the same alarm within 10 seconds
    final now = DateTime.now().millisecondsSinceEpoch;
    final lastScheduleKey = '${trackingKey}_lastScheduled';
    final lastScheduleTime = _recentScheduleCache[lastScheduleKey] ?? 0;

    if (!nativeResyncPending && now - lastScheduleTime < 10000) {
      debugPrint('Preventing rapid rescheduling of ${isShared ? "shared" : "local"} alarm: ${alarm.alarmTime} (scheduled ${now - lastScheduleTime}ms ago)');
      return;
    }
    
    // If we reach here, either it's a new alarm or the time has changed, so schedule it
    try {
      debugPrint('Scheduling ${isShared ? "shared" : "local"} alarm: ${alarm.alarmTime}, id: $alarmId');
      
      // Schedule the alarm via native code
      final rawOutcome = await alarmChannel.invokeMethod<dynamic>(
        'scheduleAlarm',
        buildNativeScheduleArguments(
          alarm,
          intervalToAlarm,
          isShared: isShared,
          scheduledTriggerAtMs: nextOccurrence.millisecondsSinceEpoch,
          authoritativeFetchFcmArmGen: authoritativeFetchFcmArmGen,
          authoritativeFetchGeneration: authoritativeFetchGeneration,
          userId: userModel.value?.id,
        ),
      );
      final outcome = parseScheduleAlarmOutcome(rawOutcome);
      if (!outcome.isArmed) {
        debugPrint(
          'Native scheduleAlarm did not arm ${isShared ? "shared" : "local"} alarm $alarmId ($rawOutcome); skipping tracking update',
        );
        if (isShared && outcome.isBlockedNewerNative && triggerRefreshOnBlocked) {
          _triggerDebouncedNativeSharedRefresh();
        }
        return;
      }
      
      // Track each alarm type separately - never override the other type
      if (isShared) {
        lastScheduledAlarmId = alarmId;
        lastScheduledAlarmTime = alarmTimeOfDay;
        lastScheduledAlarmOccurrence = nextOccurrence;
        lastScheduledAlarmIsShared = true;
        debugPrint('Updated shared alarm tracking: $alarmId at ${alarm.alarmTime} ($nextOccurrence)');
      } else {
        lastScheduledLocalAlarmId = alarmId;
        lastScheduledLocalAlarmTime = alarmTimeOfDay;
        lastScheduledLocalAlarmOccurrence = nextOccurrence;
        debugPrint('Updated local alarm tracking: $alarmId at ${alarm.alarmTime} ($nextOccurrence)');
      }
      
      // Update cache to prevent rapid rescheduling
      _recentScheduleCache[lastScheduleKey] = now;
      
      debugPrint('✅ Scheduled ${isShared ? "shared" : "local"} alarm successfully');
    } catch (e) {
      debugPrint('❌ Error scheduling ${isShared ? "shared" : "local"} alarm: $e');
    }
  }

  @override
  void onClose() {
    super.onClose();
    
    // Cancel all timers
    _timer.cancel();
    _delayTimer?.cancel();
    delayToSchedule?.cancel();
    _periodicSharedAlarmTimer?.cancel();
    _preventReschedulingTimer?.cancel();
    _dismissedAlarmsCleanupTimer?.cancel();
    
    // Cancel all stream subscriptions
    try {
      _sharedAlarmSubscription.cancel();
    } catch (e) {
      debugPrint('Error cancelling shared alarm subscription: $e');
    }
    
    _userNotificationSubscription?.cancel();
    
    // Clear data structures
    recentlyDismissedAlarmIds.clear();
    _ignoredSharedAlarms.clear();
    _pendingIgnoredLocalAlarms.clear();
    
    // Dispose of text controllers
    alarmIdController.dispose();
    
    debugPrint('🧹 HomeController disposed - all resources cleaned up');
  }

  Future<void> fetchGoogleCalendars() async {
    Calendars.value = (await GoogleCloudProvider.getCalenders()) ?? [];
    if (Calendars.value.isEmpty) {
      calendarFetchStatus.value = 'Empty';
    } else {
      calendarFetchStatus.value = 'Loaded';
    }
  }

  Future<void> fetchEvents(String calenderId) async {
    Events.value = await GoogleCloudProvider.getEvents(calenderId) ?? [];
    if (Events.value.isEmpty) {
      calendarFetchStatus.value = 'Empty';
      // print("DEBUG: Events list is empty. Setting status to Empty.");
      Get.snackbar('Events', 'No events available');
    } else {
      calendarFetchStatus.value = 'Loaded';
      isCalender.value = false;
    }
    print(Events.value);
  }

  Future<void> setAlarmFromEvent(CalendarApi.Event event, String date) async {
    AlarmModel alarmModel = genFakeAlarmModel();
    alarmModel.alarmTime = Utils.formatDateTimeToHHMMSS(
      event.start?.dateTime?.toLocal() ?? event.start!.date!.toLocal(),
    );
    alarmModel.isEnabled = true;
    alarmModel.intervalToAlarm = Utils.calculateTimeDifference(
      event.start?.dateTime ?? event.start!.date!,
    );
    alarmModel.ringOn = true;

    alarmModel.label = event.summary!;
    alarmModel.isOneTime = true;
    isProfile.value = false;
    Get.toNamed(
      '/add-update-alarm',
      arguments: alarmModel,
    );
  }

  // Add all alarms to seleted alarm set
  void addAllAlarmsToSelectedAlarmSet() {
    for (int index = 0; index < alarmListPairs.first.length; index++) {
      AlarmModel alarm = alarmListPairs.first[index];
      alarmListPairs.second[index].value = true;
      selectedAlarmSet.add(
        alarm.isSharedAlarmEnabled
            ? Pair(
                alarm.firestoreId,
                true,
              )
            : Pair(
                alarm.isarId,
                false,
              ),
      );
    }
  }

  // Remove all alarms from the selected alarm set
  void removeAllAlarmsFromSelectedAlarmSet() {
    for (int index = 0; index < alarmListPairs.first.length; index++) {
      alarmListPairs.second[index].value = false;
      selectedAlarmSet.clear();
    }
  }

  // Delete alarms mentioned in the selected alarm set
  Future<void> deleteAlarms() async {
    try {
      if (selectedAlarmSet.isEmpty) {
        Get.snackbar(
          'Error',
          'No alarms selected for deletion',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.red,
          colorText: Colors.white,
        );
        return;
      }

      int successCount = 0;
      List<AlarmModel> deletedAlarms = [];

      for (var alarm in selectedAlarmSet) {
        var alarmId = alarm.first;
        var isSharedAlarmEnabled = alarm.second;

        try {
          if (isSharedAlarmEnabled) {
            
            AlarmModel? alarmToDelete = await FirestoreDb.getAlarm(userModel.value, alarmId);
            if (alarmToDelete != null) {
              deletedAlarms.add(alarmToDelete);
              
              // Cancel the native Android alarm BEFORE deleting from database
              try {
                await alarmChannel.invokeMethod('cancelAlarmById', {
                  'alarmID': alarmId,
                  'isSharedAlarm': true,
                });
                debugPrint('🗑️ Canceled native shared alarm before deletion: $alarmId');
              } catch (e) {
                debugPrint('⚠️ Error canceling native shared alarm: $e');
              }
              
              await FirestoreDb.deleteAlarm(userModel.value, alarmId);
              successCount++;
            }
          } else {
            
            AlarmModel? alarmToDelete = await IsarDb.getAlarm(alarmId);
            if (alarmToDelete != null) {
              deletedAlarms.add(alarmToDelete);
              
              // Cancel the native Android alarm BEFORE deleting from database
              try {
                await alarmChannel.invokeMethod('cancelAlarmById', {
                  'alarmID': alarmToDelete.alarmID,
                  'isSharedAlarm': false,
                });
                debugPrint('🗑️ Canceled native local alarm before deletion: ${alarmToDelete.alarmID}');
              } catch (e) {
                debugPrint('⚠️ Error canceling native local alarm: $e');
              }
              
              await IsarDb.deleteAlarm(alarmId);
              successCount++;
            }
          }
        } catch (e) {
          debugPrint('Error deleting alarm: $e');
          continue;
        }
      }

      if (successCount > 0) {
        if (Get.isSnackbarOpen) {
          Get.closeAllSnackbars();
        }

        Get.snackbar(
          'Success',
          '$successCount ${successCount == 1 ? 'alarm' : 'alarms'} deleted',
          duration: Duration(seconds: duration.toInt()),
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.green,
          colorText: Colors.white,
          margin: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 15,
          ),
          mainButton: TextButton(
            onPressed: () async {
              
              for (var alarm in deletedAlarms) {
                if (alarm.isSharedAlarmEnabled) {
                  await FirestoreDb.addAlarm(userModel.value, alarm);
                } else {
                  await IsarDb.addAlarm(alarm);
                }
              }
              
              refreshTimer = true;
              refreshUpcomingAlarms();
            },
            child: Text(
              'Undo',
              style: TextStyle(color: Colors.white),
            ),
          ),
        );

        
        selectedAlarmSet.clear();
        numberOfAlarmsSelected.value = 0;
      } else {
        Get.snackbar(
          'Error',
          'No alarms were deleted',
          snackPosition: SnackPosition.BOTTOM,
          backgroundColor: Colors.red,
          colorText: Colors.white,
        );
      }
    } catch (e) {
      debugPrint('Error in deleteAlarms: $e');
      Get.snackbar(
        'Error',
        'Failed to delete alarms',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.red,
        colorText: Colors.white,
      );
    }
  }

  Future<void> swipeToDeleteAlarm(UserModel? user, AlarmModel alarm) async {
    AlarmModel? alarmToDelete;

    if (alarm.isSharedAlarmEnabled == true) {
      alarmToDelete = await FirestoreDb.getAlarm(user, alarm.firestoreId!);
      
      // Cancel the native Android alarm BEFORE deleting from database
      try {
        await alarmChannel.invokeMethod('cancelAlarmById', {
          'alarmID': alarm.firestoreId!,
          'isSharedAlarm': true,
        });
        debugPrint('🗑️ Canceled native shared alarm before deletion: ${alarm.firestoreId}');
      } catch (e) {
        debugPrint('⚠️ Error canceling native shared alarm: $e');
      }
      
      await FirestoreDb.deleteAlarm(user, alarm.firestoreId!);
    } else {
      alarmToDelete = await IsarDb.getAlarm(alarm.isarId);
      
      // Cancel the native Android alarm BEFORE deleting from database
      try {
        await alarmChannel.invokeMethod('cancelAlarmById', {
          'alarmID': alarm.alarmID,
          'isSharedAlarm': false,
        });
        debugPrint('🗑️ Canceled native local alarm before deletion: ${alarm.alarmID}');
      } catch (e) {
        debugPrint('⚠️ Error canceling native local alarm: $e');
      }
      
      await IsarDb.deleteAlarm(alarm.isarId);
    }

    if (Get.isSnackbarOpen) {
      Get.closeAllSnackbars();
    }

    Get.snackbar(
      'Alarm deleted',
      'The alarm has been deleted.',
      duration: Duration(seconds: duration.toInt()),
      snackPosition: SnackPosition.BOTTOM,
      margin: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 15,
      ),
      mainButton: TextButton(
        onPressed: () async {
          if (alarm.isSharedAlarmEnabled == true) {
            await FirestoreDb.addAlarm(user, alarmToDelete!);
          } else {
            await IsarDb.addAlarm(alarmToDelete!);
          }
        },
        child: Text('Undo'.tr),
      ),
    );
  }

  void showDeleteConfirmationDialog(BuildContext context) async {
    Get.defaultDialog(
      titlePadding: const EdgeInsets.symmetric(
        vertical: 20,
      ),
      backgroundColor: themeController.secondaryBackgroundColor.value,
      title: 'Are you sure you want to delete these alarms?'.tr,
      titleStyle: Theme.of(context).textTheme.displaySmall,
      content: Column(
        children: [
          Text(
            'This action will permanently delete these alarms from your device.'
                .tr,
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          Padding(
            padding: const EdgeInsets.only(
              top: 20,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                TextButton(
                  onPressed: () {
                    Get.back();
                  },
                  style: ButtonStyle(
                    backgroundColor: MaterialStateProperty.all(kprimaryColor),
                  ),
                  child: Text(
                    'Cancel'.tr,
                    style: Theme.of(context).textTheme.displaySmall!.copyWith(
                          color: kprimaryBackgroundColor,
                        ),
                  ),
                ),
                Obx(
                  () => OutlinedButton(
                    onPressed: () async {
                      await deleteAlarms();

                      // Closing the multiple select mode
                      inMultipleSelectMode.value = false;
                      isAnyAlarmHolded.value = false;
                      isAllAlarmsSelected.value = false;

                      numberOfAlarmsSelected.value = 0;
                      selectedAlarmSet.clear();
                      // After deleting alarms, refreshing to schedule latest one
                      refreshTimer = true;
                      refreshUpcomingAlarms();

                      Get.offNamedUntil(
                        '/bottom-navigation-bar',
                        (route) => route.settings.name == '/splash-screen',
                      );
                    },
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                        color: Colors.red,
                        width: 1,
                      ),
                    ),
                    child: Text(
                      'Okay'.tr,
                      style: Theme.of(context).textTheme.displaySmall!.copyWith(
                            color: Colors.red,
                          ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  getCurrentProfileModel() async {
    profileModel.value = (await IsarDb.getProfile(selectedProfile.value))!;
  }

  AlarmModel genFakeAlarmModel() {
    return AlarmModel(
        volMax: profileModel.value.volMax,
        volMin: profileModel.value.volMin,
        snoozeDuration: profileModel.value.snoozeDuration,
        gradient: profileModel.value.gradient,
        label: profileModel.value.label,
        isOneTime: profileModel.value.isOneTime,
        deleteAfterGoesOff: profileModel.value.deleteAfterGoesOff,
        offsetDetails: profileModel.value.offsetDetails,
        mainAlarmTime: Utils.timeOfDayToString(TimeOfDay.now()),
        lastEditedUserId: profileModel.value.lastEditedUserId,
        mutexLock: profileModel.value.mutexLock,
        ownerName: profileModel.value.ownerName,
        ownerId: profileModel.value.ownerId,
        alarmID: '',
        activityInterval: profileModel.value.activityInterval,
        isMathsEnabled: profileModel.value.isMathsEnabled,
        numMathsQuestions: profileModel.value.numMathsQuestions,
        mathsDifficulty: profileModel.value.mathsDifficulty,
        qrValue: profileModel.value.qrValue,
        isQrEnabled: profileModel.value.isQrEnabled,
        isShakeEnabled: profileModel.value.isShakeEnabled,
        shakeTimes: profileModel.value.shakeTimes,
        isPedometerEnabled: profileModel.value.isPedometerEnabled,
        numberOfSteps: profileModel.value.numberOfSteps,
        days: profileModel.value.days,
        weatherTypes: profileModel.value.weatherTypes,
        isWeatherEnabled: profileModel.value.isWeatherEnabled,
        weatherConditionType: 0, 
        activityConditionType: 0,
        isEnabled: profileModel.value.isEnabled,
        isActivityEnabled: profileModel.value.isActivityEnabled,
        isLocationEnabled: profileModel.value.isLocationEnabled,
        locationConditionType: 0, 
        isSharedAlarmEnabled: profileModel.value.isSharedAlarmEnabled,
        intervalToAlarm: 0,
        location: profileModel.value.location,
        alarmTime: Utils.timeOfDayToString(TimeOfDay.now()),
        minutesSinceMidnight: Utils.timeOfDayToInt(TimeOfDay.now()),
        ringtoneName: profileModel.value.ringtoneName,
        note: profileModel.value.note,
        showMotivationalQuote: profileModel.value.showMotivationalQuote,
        activityMonitor: profileModel.value.activityMonitor,
        alarmDate: profileModel.value.alarmDate,
        profile: profileModel.value.profileName,
        isGuardian: profileModel.value.isGuardian,
        guardianTimer: profileModel.value.guardianTimer,
        guardian: profileModel.value.guardian,
        isCall: profileModel.value.isCall,
        ringOn: false,
        isSunriseEnabled: false,
        sunriseDuration: 30,
        sunriseIntensity: 1.0,
        sunriseColorScheme: 0);
  }

  // Method to clear the last scheduled alarm tracking data
  Future<void> clearLastScheduledAlarm() async {
    // Check if we have a valid alarm type flag
    if (lastScheduledAlarmIsShared == null) {
      debugPrint('⚠️ Warning: lastScheduledAlarmIsShared is null, defaulting to false');
      lastScheduledAlarmIsShared = false;
    }
    
    bool isShared = lastScheduledAlarmIsShared ?? false;
    debugPrint('🔔 Clearing ${isShared ? "SHARED" : "LOCAL"} alarm');
    
    // Use the cancelSpecificAlarm method in our native channel
    // This will only cancel the specific alarm type (shared or local) that rang
    // without canceling other scheduled alarms
    await alarmChannel.invokeMethod('cancelSpecificAlarm', {
      'isSharedAlarm': isShared,
    });
    
    // Only clear tracking for the specific type of alarm
    if (isShared) {
      lastScheduledAlarmId = null;
      lastScheduledAlarmTime = null;
      lastScheduledAlarmOccurrence = null;
      lastScheduledAlarmIsShared = null;
      debugPrint('🔔 Cleared last scheduled shared alarm');
    } else {
      lastScheduledLocalAlarmId = null;
      lastScheduledLocalAlarmTime = null;
      lastScheduledLocalAlarmOccurrence = null;
      debugPrint('🔔 Cleared last scheduled local alarm');
    }
  }
  
  // Method to clear alarm tracking for a specific alarm being updated
  void clearAlarmTracking(String alarmId, bool isShared) {
    if (isShared) {
      if (lastScheduledAlarmId == alarmId) {
        lastScheduledAlarmId = null;
        lastScheduledAlarmTime = null;
        lastScheduledAlarmOccurrence = null;
        lastScheduledAlarmIsShared = null;
        debugPrint('🔄 Cleared shared alarm tracking for update: $alarmId');
      }
    } else {
      if (lastScheduledLocalAlarmId == alarmId) {
        lastScheduledLocalAlarmId = null;
        lastScheduledLocalAlarmTime = null;
        lastScheduledLocalAlarmOccurrence = null;
        debugPrint('🔄 Cleared local alarm tracking for update: $alarmId');
      }
    }
  }
  
  // Method to clear all alarm prevention and tracking
  Future<void> clearAllAlarmTracking() async {
    // For complete cancellation, use the cancelAllAlarms method
    await alarmChannel.invokeMethod('cancelAllAlarms');
    
    // Clear all tracking variables
    lastScheduledAlarmId = null;
    lastScheduledAlarmTime = null;
    lastScheduledAlarmOccurrence = null;
    lastScheduledAlarmIsShared = null;
    lastScheduledLocalAlarmId = null;
    lastScheduledLocalAlarmTime = null;
    lastScheduledLocalAlarmOccurrence = null;
    
    lastDismissedSharedAlarmId = null;
    lastDismissedSharedAlarmTime = null;
    preventSharedAlarmRescheduling = false;
    _preventReschedulingTimer?.cancel();
    debugPrint('🔔 Cleared all alarms and tracking data');
  }

  // Method to temporarily prevent shared alarm scheduling (used after dismissal)
  void temporarilyPreventSharedAlarmRescheduling() {
    preventSharedAlarmRescheduling = true;
    // Cancel any existing timer
    _preventReschedulingTimer?.cancel();
    // Reset the flag after 5 seconds to allow scheduling again
    _preventReschedulingTimer = Timer(const Duration(seconds: 5), () {
      preventSharedAlarmRescheduling = false;
      debugPrint('Shared alarm scheduling prevention cleared');
    });
    debugPrint('Temporarily prevented shared alarm rescheduling');
  }

  // Method to block a specific shared alarm from being rescheduled
  void blockSharedAlarmRescheduling(String? firestoreId, String alarmTime) {
    if (firestoreId == null) return;
    
    // Add the alarm ID to the blocked set
    recentlyDismissedAlarmIds.add(firestoreId);
    debugPrint('Blocked rescheduling of shared alarm: $alarmTime, ID: $firestoreId');
    
    // Cancel any existing cleanup timer
    _dismissedAlarmsCleanupTimer?.cancel();
    
    // Clear the blocked list after 10 seconds to prevent memory leaks
    // and allow rescheduling in the future if needed
    _dismissedAlarmsCleanupTimer = Timer(const Duration(seconds: 10), () {
      recentlyDismissedAlarmIds.clear();
      debugPrint('Cleared blocked shared alarm IDs list');
    });
  }
  
  // Method to check if an alarm is in the blocked list
  bool isBlockedSharedAlarm(String? firestoreId) {
    if (firestoreId == null) return false;
    return recentlyDismissedAlarmIds.contains(firestoreId);
  }

  void markPendingIgnoredLocalAlarm(AlarmModel alarm) {
    final id = alarm.alarmID;
    if (id.isEmpty) return;
    _pendingIgnoredLocalAlarms[id] = alarm;
  }

  void clearPendingIgnoredLocalAlarm(String? alarmId) {
    if (alarmId == null || alarmId.isEmpty) return;
    _pendingIgnoredLocalAlarms.remove(alarmId);
  }

  /// Clears a pending ignored-local exclusion only if it still matches
  /// [targetAlarm], preserving newer edits made for the same alarm ID.
  bool clearPendingIgnoredLocalAlarmIfMatching(AlarmModel targetAlarm) {
    final pending = _pendingIgnoredLocalAlarms[targetAlarm.alarmID];
    if (pending != null &&
        Utils.hasMatchingAlarmSchedule(pending, targetAlarm)) {
      clearPendingIgnoredLocalAlarm(targetAlarm.alarmID);
      return true;
    }
    return false;
  }

  bool isIgnoredLocalAlarmBlocked(AlarmModel alarm) {
    final id = alarm.alarmID;
    if (id.isEmpty) return false;
    final snapshot = _pendingIgnoredLocalAlarms[id];
    if (snapshot == null) return false;
    if (Utils.hasMatchingAlarmSchedule(alarm, snapshot)) {
      return true;
    }
    _pendingIgnoredLocalAlarms.remove(id);
    return false;
  }

  /// Tracks an ignored non-repeating shared alarm across stale async reads
  /// until Firestore reflects the disabled state or a newer edit supersedes it.
  void markIgnoredSharedAlarm(
    AlarmModel alarm, {
    required bool pendingRetry,
  }) {
    final id = alarm.firestoreId;
    if (id == null || id.isEmpty) return;
    _ignoredSharedAlarms[id] = (snapshot: alarm, pendingRetry: pendingRetry);
  }

  void clearIgnoredSharedAlarm(String? firestoreId) {
    if (firestoreId == null || firestoreId.isEmpty) return;
    _ignoredSharedAlarms.remove(firestoreId);
  }

  bool isIgnoredSharedAlarmBlocked(AlarmModel alarm) {
    final id = alarm.firestoreId;
    if (id == null || id.isEmpty) return false;
    final entry = _ignoredSharedAlarms[id];
    if (entry == null) return false;
    if (Utils.hasMatchingAlarmSchedule(alarm, entry.snapshot)) {
      return true;
    }
    if (!entry.pendingRetry) {
      _ignoredSharedAlarms.remove(id);
    }
    return false;
  }

  // Force a refresh of alarm schedules
  void forceRefreshAlarms() {
    refreshTimer = true;
    refreshUpcomingAlarms();
  }
  
  // Force refresh alarms after an alarm update, clearing tracking first
  void forceRefreshAfterAlarmUpdate(String? alarmId, bool isShared) {
    debugPrint('🔄 Force refreshing alarms after ${isShared ? "shared" : "local"} alarm update: $alarmId');
    
    // Clear tracking for this specific alarm so it will be rescheduled
    if (alarmId != null) {
      if (isShared) {
        clearIgnoredSharedAlarm(alarmId);
      } else {
        clearPendingIgnoredLocalAlarm(alarmId);
      }
      clearAlarmTracking(alarmId, isShared);
    }
    
    // Force a complete refresh
    refreshTimer = true;
    refreshUpcomingAlarms();
  }

  /// Sets up periodic checks for shared alarm updates (every 30 seconds when app is active)
  void setupPeriodicSharedAlarmCheck() {
    // Cancel existing timer first to prevent multiple timers
    _periodicSharedAlarmTimer?.cancel();
    
    // Create new timer and store reference for proper disposal
    _periodicSharedAlarmTimer = Timer.periodic(const Duration(seconds: 30), (timer) async {
      try {
        if (userModel.value != null) {
          // Silently check for shared alarm updates
          await forceRefreshSharedAlarms();
        }
      } catch (e) {
        debugPrint('Error in periodic shared alarm check: $e');
      }
    });
    
    debugPrint('🔄 Started periodic shared alarm check timer');
  }

  /// Shows a notification when a shared alarm is updated by another user
  void showSharedAlarmUpdateNotification(String alarmTime, String ownerName) {
    try {
      // Show a snackbar notification for immediate user feedback
      Get.snackbar(
        'Shared Alarm Updated! 🔔',
        '$ownerName updated the alarm time to $alarmTime',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.blueAccent.withOpacity(0.9),
        colorText: Colors.white,
        duration: const Duration(seconds: 5),
        margin: const EdgeInsets.all(10),
        borderRadius: 10,
        icon: const Icon(
          Icons.alarm,
          color: Colors.white,
          size: 30,
        ),
        shouldIconPulse: true,
        barBlur: 20,
        isDismissible: true,
        dismissDirection: DismissDirection.horizontal,
        forwardAnimationCurve: Curves.easeOutBack,
      );
      
      // Also send a native notification for better visibility
      try {
        alarmChannel.invokeMethod('showAlarmUpdateNotification', {
          'title': 'Shared Alarm Updated',
          'message': '$ownerName updated the alarm time to $alarmTime',
          'alarmTime': alarmTime,
        });
      } catch (e) {
        debugPrint('⚠️ Could not send native notification: $e');
      }
      
      debugPrint('🔔 Showed alarm update notification: $ownerName -> $alarmTime');
    } catch (e) {
      debugPrint('❌ Error showing shared alarm update notification: $e');
    }
  }

  /// Sets up a listener for user notifications (works as backup when push notifications fail)
  void setupUserNotificationListener() {
    if (userModel.value == null) return;
    
    // Cancel existing subscription first to prevent multiple listeners
    _userNotificationSubscription?.cancel();
    
    debugPrint('🔔 Setting up user notification listener...');
    
    _userNotificationSubscription = FirebaseFirestore.instance
        .collection('userNotifications')
        .doc(userModel.value!.id)
        .collection('notifications')
        .where('read', isEqualTo: false)
        .where('type', isEqualTo: 'alarm_update')
        .orderBy('timestamp', descending: true)
        .limit(10)
        .snapshots()
        .listen((QuerySnapshot snapshot) {
      
      for (DocumentChange change in snapshot.docChanges) {
        if (change.type == DocumentChangeType.added) {
          try {
            Map<String, dynamic> notificationData = change.doc.data() as Map<String, dynamic>;
            
            String title = notificationData['title'] ?? 'Alarm Updated';
            String message = notificationData['message'] ?? 'Your shared alarm has been updated';
            String alarmId = notificationData['alarmId'] ?? '';
            String newAlarmTime = notificationData['newAlarmTime'] ?? '';
            String ownerName = notificationData['ownerName'] ?? 'Someone';
            
            debugPrint('📬 Received Firestore notification: $title');
            
            // Show the notification to the user
            showSharedAlarmUpdateNotification(newAlarmTime, ownerName);
            
            // Mark the notification as read
            change.doc.reference.update({'read': true});
            
            // Trigger a shared alarm refresh to apply the update
            if (alarmId.isNotEmpty) {
              debugPrint('🔄 Triggering alarm refresh due to notification');
              forceRefreshSharedAlarms();
            }
            
          } catch (e) {
            debugPrint('❌ Error processing user notification: $e');
          }
        }
      }
    }, onError: (error) {
      debugPrint('❌ Error in user notification listener: $error');
    });
    
    debugPrint('🔔 User notification listener setup completed');
  }

  // Add method to handle shared alarm firing state
  Future<void> handleSharedAlarmFiring() async {
    try {
      debugPrint('🔔 Shared alarm is firing, preventing immediate Firestore refresh');
      
      // Wait 10 seconds before refreshing to allow alarm to ring properly
      await Future.delayed(Duration(seconds: 10));
      
      debugPrint('🔄 Delayed refresh after shared alarm fired');
      await forceRefreshSharedAlarms();
    } catch (e) {
      debugPrint('❌ Error handling shared alarm firing: $e');
    }
  }
}