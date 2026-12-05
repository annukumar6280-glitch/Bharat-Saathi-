import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'utility_modules.dart';
import 'live_location_page.dart';
import 'ai_teacher_academy.dart';
const supabaseUrl='https://nlfdqkkrwthobvwqfepl.supabase.co';
const supabasePublishableKey='sb_publishable_m7oDiOBmOztXrL93smgRsQ_MQXfbqKk';
const privacyPolicyUrl='https://annukumar6280-glitch.github.io/Bharat-Saathi-/privacy-policy.html';
const termsConditionsUrl='https://annukumar6280-glitch.github.io/Bharat-Saathi-/terms-and-conditions.html';
const termsVersion='1.0';

/// Formats an amount using Indian digit grouping for the app's rupee displays.
String money(num amount){
 final negative=amount<0;
 final absolute=amount.abs();
 final fixed=absolute.toStringAsFixed(2);
 final parts=fixed.split('.');
 final integer=parts.first;
 final grouped=integer.length<=3?integer:'${integer.substring(0,integer.length-3).replaceAllMapped(RegExp(r'\B(?=(\d{2})+(?!\d))'),(m)=>',')},${integer.substring(integer.length-3)}';
 final decimals=parts.length>1&&parts[1]!='00'?'.${parts[1]}':'';
 return '${negative?'−':''}$grouped$decimals';
}
Future<void> main()async{WidgetsFlutterBinding.ensureInitialized();var ready=false;try{await Supabase.initialize(url:supabaseUrl,publishableKey:supabasePublishableKey);ready=true;}catch(_){}if(!kIsWeb&&(defaultTargetPlatform==TargetPlatform.android||defaultTargetPlatform==TargetPlatform.iOS)){await MobileAds.instance.initialize();}runApp(BharatSaathiApp(supabaseAvailable:ready,requireAuth:true));if(ready){WidgetsBinding.instance.addPostFrameCallback((_)async{try{await LiveLocationTracker.instance.resumeIfEnabled(Supabase.instance.client);}catch(_){}});}}

bool bannerAdsEnabled=true;
const String _bannerAdUnitId='ca-app-pub-3940256099942544/6300978111';

class BannerAdSlot extends StatefulWidget{
 const BannerAdSlot({super.key});
 @override State<BannerAdSlot> createState()=>_BannerAdSlotState();
}
class _BannerAdSlotState extends State<BannerAdSlot>{
 BannerAd? _banner;
 bool _loaded=false;
 bool get _supported=>bannerAdsEnabled&&!kIsWeb&&(defaultTargetPlatform==TargetPlatform.android||defaultTargetPlatform==TargetPlatform.iOS);
 @override void initState(){super.initState();if(_supported){final ad=BannerAd(adUnitId:_bannerAdUnitId,size:AdSize.banner,request:const AdRequest(),listener:BannerAdListener(onAdLoaded:(ad){if(mounted)setState(()=>_loaded=true);},onAdFailedToLoad:(ad,error){ad.dispose();if(mounted)setState(()=>_loaded=false);}));_banner=ad;ad.load();}}
 @override void dispose(){_banner?.dispose();super.dispose();}
 @override Widget build(BuildContext context){final ad=_banner;if(!_loaded||ad==null)return const SizedBox.shrink();return Container(width:double.infinity,height:ad.size.height.toDouble(),alignment:Alignment.center,child:AdWidget(ad:ad));}
}

class LocalStore {
 static Database? _db;
 static Future<Database> get database async {
  if(_db!=null)return _db!;
  final root=await databaseFactory.getDatabasesPath();
  _db=await databaseFactory.openDatabase(p.join(root,'bharat_saathi.db'),options:OpenDatabaseOptions(version:2,onCreate:(db,version)async{
   await db.execute('CREATE TABLE app_state (user_id TEXT PRIMARY KEY, payload TEXT NOT NULL, updated_at TEXT NOT NULL)');
   await db.execute('CREATE TABLE app_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
  },onUpgrade:(db,oldVersion,newVersion)async{
   if(oldVersion<2){
    await db.execute('ALTER TABLE app_state RENAME TO legacy_app_state');
    await db.execute('CREATE TABLE app_state (user_id TEXT PRIMARY KEY, payload TEXT NOT NULL, updated_at TEXT NOT NULL)');
    await db.execute('CREATE TABLE app_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
   }
  }));
  return _db!;
 }
 static Future<bool> hasUnassignedLegacyData(String? preferencesLegacy)async{
  final db=await database;
  final marker=await db.query('app_meta',columns:['value'],where:'key = ?',whereArgs:['legacy_data_assigned'],limit:1);
  if(marker.isNotEmpty)return false;
  final oldTable=await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='legacy_app_state'");
  if(oldTable.isNotEmpty){
   final rows=await db.query('legacy_app_state',columns:['payload'],where:'id = ?',whereArgs:[1],limit:1);
   if(rows.isNotEmpty&&rows.first['payload'] is String&&(rows.first['payload'] as String).isNotEmpty)return true;
  }
  return preferencesLegacy!=null&&preferencesLegacy.isNotEmpty;
 }
 static Future<bool> wasLegacyDeclinedForUser(String userId)async{
  final db=await database;
  final rows=await db.query('app_meta',columns:['value'],where:'key = ?',whereArgs:['legacy_declined_$userId'],limit:1);
  return rows.isNotEmpty;
 }
 static Future<void> declineLegacyForUser(String userId)async{
  final db=await database;
  await db.insert('app_meta',{'key':'legacy_declined_$userId','value':'1'},conflictAlgorithm:ConflictAlgorithm.replace);
 }
 static Map<String,dynamic>? _withoutRetiredFields(String? raw){
  if(raw==null||raw.isEmpty)return null;
  try{
   final decoded=jsonDecode(raw);
   if(decoded is! Map)return null;
   final cleaned=Map<String,dynamic>.from(decoded);
   for(final key in const ['products','sales','purchases','supplierLedger','salesReturns','stockAdjustments']){cleaned.remove(key);}
   return cleaned;
  }catch(_){return null;}
 }
 static Future<String?> sanitizeLegacyInventoryData(String? preferencesLegacy)async{
  final db=await database;
  await db.transaction((txn)async{
   final states=await txn.query('app_state',columns:['user_id','payload']);
   for(final row in states){
    final raw=row['payload'] as String?;
    final cleaned=_withoutRetiredFields(raw);
    if(cleaned!=null&&raw!=null&&jsonEncode(cleaned)!=raw){
     await txn.update('app_state',{'payload':jsonEncode(cleaned)},where:'user_id = ?',whereArgs:[row['user_id']]);
    }
   }
   final oldTable=await txn.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='legacy_app_state'");
   if(oldTable.isNotEmpty){
    final rows=await txn.query('legacy_app_state',columns:['id','payload']);
    for(final row in rows){
     final raw=row['payload'] as String?;
     final cleaned=_withoutRetiredFields(raw);
     if(cleaned!=null&&raw!=null&&jsonEncode(cleaned)!=raw){
      await txn.update('legacy_app_state',{'payload':jsonEncode(cleaned)},where:'id = ?',whereArgs:[row['id']]);
     }
    }
   }
  });
  final cleaned=_withoutRetiredFields(preferencesLegacy);
  return cleaned==null?preferencesLegacy:jsonEncode(cleaned);
 }
 static Future<bool> migrateLegacyForUser(String userId,String? preferencesLegacy)async{
  final db=await database;
  return db.transaction((txn)async{
   final marker=await txn.query('app_meta',columns:['value'],where:'key = ?',whereArgs:['legacy_data_assigned'],limit:1);
   if(marker.isNotEmpty)return true;
   String? legacyPayload;
   String? legacyUpdatedAt;
   final oldTable=await txn.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='legacy_app_state'");
   if(oldTable.isNotEmpty){
    final rows=await txn.query('legacy_app_state',columns:['payload','updated_at'],where:'id = ?',whereArgs:[1],limit:1);
    if(rows.isNotEmpty){final oldPayload=rows.first['payload'] as String?;if(oldPayload!=null&&oldPayload.isNotEmpty)legacyPayload=oldPayload;legacyUpdatedAt=rows.first['updated_at'] as String?;}
   }
   legacyPayload??=(preferencesLegacy!=null&&preferencesLegacy.isNotEmpty?preferencesLegacy:null);
   if(legacyPayload!=null){
    final existing=await txn.query('app_state',columns:['user_id'],where:'user_id = ?',whereArgs:[userId],limit:1);
    if(existing.isNotEmpty){
     await txn.insert('app_meta',{'key':'legacy_declined_$userId','value':'1'},conflictAlgorithm:ConflictAlgorithm.replace);
     return false;
    }
    await txn.insert('app_state',{'user_id':userId,'payload':legacyPayload,'updated_at':legacyUpdatedAt??DateTime.now().toUtc().toIso8601String()},conflictAlgorithm:ConflictAlgorithm.abort);
   }
   if(oldTable.isNotEmpty)await txn.execute('DROP TABLE legacy_app_state');
   await txn.insert('app_meta',{'key':'legacy_data_assigned','value':'1'},conflictAlgorithm:ConflictAlgorithm.replace);
   await txn.delete('app_meta',where:'key = ?',whereArgs:['legacy_declined_$userId']);
   return true;
  });
 }
 static Future<String?> read(String userId)async{
  final db=await database;
  final rows=await db.query('app_state',columns:['payload'],where:'user_id = ?',whereArgs:[userId],limit:1);
  return rows.isEmpty?null:rows.first['payload'] as String;
 }
 static Future<DateTime?> readUpdatedAt(String userId)async{
  final db=await database;
  final rows=await db.query('app_state',columns:['updated_at'],where:'user_id = ?',whereArgs:[userId],limit:1);
  if(rows.isEmpty)return null;
  return DateTime.tryParse(rows.first['updated_at'] as String);
 }
 static Future<void> clear([String? userId])async{
  final db=await database;
  if(userId==null){
   await db.delete('app_state');
   await db.delete('app_meta');
   final oldTable=await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name='legacy_app_state'");
   if(oldTable.isNotEmpty)await db.delete('legacy_app_state');
  }else{
   await db.delete('app_state',where:'user_id = ?',whereArgs:[userId]);
  }
 }
 static Future<void> write(String userId,String payload)async{
  final db=await database;
  await db.transaction((txn)async{
   await txn.insert('app_state',{'user_id':userId,'payload':payload,'updated_at':DateTime.now().toUtc().toIso8601String()},conflictAlgorithm:ConflictAlgorithm.replace);
  });
 }
}
final ValueNotifier<int> homeTabRequest=ValueNotifier<int>(0);
bool get darkModeEnabled=>false;
Color get navy=>const Color(0xFF25205C);
Color get blue=>const Color(0xFF6246EA);
Color get gold=>const Color(0xFFFFB02E);
Color get bg=>const Color(0xFFECEBFF);
Color get muted=>const Color(0xFF68708F);
Color get green=>const Color(0xFF0B9F83);
Color get red=>const Color(0xFFDC4C64);
Color get surfaceColor=>const Color(0xFFFFFBFF);
Color get appBgColor=>const Color(0xFFF7F8FD);
Color get borderColor=>const Color(0xFFD9D7F5);
ThemeData buildAppTheme(bool dark){
 const ink=Color(0xFF25205C),primary=Color(0xFF6246EA),teal=Color(0xFF00A995),amber=Color(0xFFFFB02E),canvas=Color(0xFFF7F8FD),line=Color(0xFFE5E9F2);
 final scheme=ColorScheme.fromSeed(seedColor:primary,brightness:Brightness.light).copyWith(primary:primary,secondary:teal,tertiary:amber,surface:const Color(0xFFFFFBFF),onSurface:ink);
 return ThemeData(
  useMaterial3:true,brightness:Brightness.light,scaffoldBackgroundColor:canvas,colorScheme:scheme,
  appBarTheme:const AppBarTheme(backgroundColor:Color(0xFFF0EEFF),foregroundColor:ink,elevation:0,scrolledUnderElevation:0,centerTitle:false,toolbarHeight:62,titleTextStyle:TextStyle(color:ink,fontSize:19,fontWeight:FontWeight.w800),iconTheme:IconThemeData(color:primary)),
  cardTheme:CardThemeData(color:const Color(0xFFFFFBFF),elevation:4,shadowColor:Color(0x333D2A9A),margin:const EdgeInsets.symmetric(vertical:6),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(22),side:const BorderSide(color:line))),
  inputDecorationTheme:InputDecorationTheme(filled:true,fillColor:const Color(0xFFF6F3FF),contentPadding:const EdgeInsets.symmetric(horizontal:16,vertical:15),hintStyle:const TextStyle(color:Color(0xFF8583A5)),border:OutlineInputBorder(borderRadius:BorderRadius.circular(15),borderSide:const BorderSide(color:line)),enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(15),borderSide:const BorderSide(color:line)),focusedBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(15),borderSide:const BorderSide(color:primary,width:1.8))),
  filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(backgroundColor:primary,foregroundColor:Colors.white,minimumSize:const Size(0,49),padding:const EdgeInsets.symmetric(horizontal:18,vertical:13),textStyle:const TextStyle(fontWeight:FontWeight.w800),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(15)))),
  outlinedButtonTheme:OutlinedButtonThemeData(style:OutlinedButton.styleFrom(foregroundColor:primary,minimumSize:const Size(0,46),side:const BorderSide(color:Color(0xFFBEB6F1),width:1.2),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)))),
  snackBarTheme:const SnackBarThemeData(behavior:SnackBarBehavior.floating,backgroundColor:ink,contentTextStyle:TextStyle(color:Colors.white,fontWeight:FontWeight.w600)),
  dividerColor:line,
  navigationBarTheme:NavigationBarThemeData(backgroundColor:const Color(0xFF30266F),elevation:12,indicatorColor:amber,labelTextStyle:WidgetStateProperty.resolveWith((states)=>TextStyle(fontSize:11,fontWeight:states.contains(WidgetState.selected)?FontWeight.w900:FontWeight.w500,color:Colors.white)),iconTheme:WidgetStateProperty.resolveWith((states)=>IconThemeData(color:states.contains(WidgetState.selected)?ink:Colors.white,size:23))),
 );
}
class BharatSaathiApp extends StatelessWidget{
 final bool supabaseAvailable,requireAuth,testModeSkipRestore;
 const BharatSaathiApp({super.key,this.supabaseAvailable=false,this.requireAuth=false,this.testModeSkipRestore=false});
 @override Widget build(BuildContext context)=>MaterialApp(title:'Bharat Saathi',debugShowCheckedModeBanner:false,theme:buildAppTheme(false),themeMode:ThemeMode.light,home:requireAuth?AuthGate(supabaseAvailable:supabaseAvailable):RetailerHome(supabaseAvailable:supabaseAvailable,testModeSkipRestore:testModeSkipRestore));
}
class AuthGate extends StatefulWidget{
 final bool supabaseAvailable;
 const AuthGate({super.key,required this.supabaseAvailable});
 @override State<AuthGate> createState()=>_AuthGateState();
}
class _AuthGateState extends State<AuthGate>{
 bool _signedIn=false;
 StreamSubscription<AuthState>? _authSubscription;
 @override void initState(){
  super.initState();
  if(widget.supabaseAvailable){
   _signedIn=Supabase.instance.client.auth.currentSession!=null;
   _authSubscription=Supabase.instance.client.auth.onAuthStateChange.listen((state){
    if(state.session!=null){unawaited(_ensureProfileAndAccountsForSignedInUser(Supabase.instance.client));}
    if(mounted)setState(()=>_signedIn=state.session!=null);
   },onError:(Object error,StackTrace stackTrace){
    if(mounted&&Supabase.instance.client.auth.currentSession==null)setState(()=>_signedIn=false);
   });
  }
 }
 @override void dispose(){_authSubscription?.cancel();super.dispose();}
 @override Widget build(BuildContext context){
  if(!widget.supabaseAvailable)return const AuthPage(supabaseAvailable:false);
  return _signedIn?RetailerHome(key:ValueKey(widget.supabaseAvailable?Supabase.instance.client.auth.currentUser?.id:'local'),supabaseAvailable:widget.supabaseAvailable):AuthPage(supabaseAvailable:widget.supabaseAvailable);
 }
}
IconData _recordIconFromCodePoint(int? codePoint) {
 if (codePoint == Icons.payments_outlined.codePoint) return Icons.payments_outlined;
 if (codePoint == Icons.people_outline.codePoint) return Icons.people_outline;
 if (codePoint == Icons.person.codePoint) return Icons.person;
 if (codePoint == Icons.person_outline.codePoint) return Icons.person_outline;
 if (codePoint == Icons.trending_up.codePoint) return Icons.trending_up;
 return Icons.receipt_long;
}

class Record {
 String name, detail;
 double amount;
 IconData icon;
 DateTime? createdAt;
 Record(this.name, this.detail, this.amount, this.icon, [DateTime? timestamp])
     : createdAt = timestamp ?? DateTime.now();

 Map<String, dynamic> toJson() => {
  'name': name,
  'detail': detail,
  'amount': amount,
  'icon': icon.codePoint,
  'createdAt': createdAt?.toIso8601String(),
 };

 factory Record.fromJson(Map<String, dynamic> json) {
  final timestamp = json['createdAt'] is String
      ? DateTime.tryParse(json['createdAt'] as String)
      : null;
  final iconCode = (json['icon'] as num?)?.toInt();
  return Record(
    json['name']?.toString() ?? 'रिकॉर्ड',
    json['detail']?.toString() ?? '',
    (json['amount'] as num?)?.toDouble() ?? 0,
    _recordIconFromCodePoint(iconCode),
    timestamp,
  )..createdAt = timestamp;
 }
}
class KhataCustomer{final String id;String name,phone;KhataCustomer({required this.id,required this.name,this.phone=''});Map<String,dynamic> toJson()=>{'id':id,'name':name,'phone':phone};factory KhataCustomer.fromJson(Map<String,dynamic> j)=>KhataCustomer(id:(j['id']??'').toString(),name:(j['name']??'').toString(),phone:(j['phone']??'').toString());}
class RetailerHome extends StatefulWidget{final bool supabaseAvailable,testModeSkipRestore;const RetailerHome({super.key,this.supabaseAvailable=false,this.testModeSkipRestore=false});@override State<RetailerHome> createState()=>_RetailerHomeState();}
class _RetailerHomeState extends State<RetailerHome> with WidgetsBindingObserver{
 Timer? _autoSyncDebounce;
 Timer? _autoSyncRetry;
 bool _cloudSyncBusy=false;
 int tab=0;double cash=0,expenses=0,personalBudget=0;String personalBudgetName='व्यक्तिगत खर्च सीमा';bool loaded=false,english=false,darkMode=false;
 final _prefs=SharedPreferencesAsync();
 late final String _localUserId;

 final expensesList=<Record>[];
 final personalTransactions=<Record>[];
 final personalKhata=<Record>[];
 final khata=<Record>[];
 final shopCustomers=<KhataCustomer>[];
 final personalCustomers=<KhataCustomer>[];
final serviceTransactions=<Record>[];
 @override void initState(){super.initState();_localUserId=widget.supabaseAvailable?(Supabase.instance.client.auth.currentUser?.id??'local'):'local';WidgetsBinding.instance.addObserver(this);homeTabRequest.addListener(_returnToHomeTab);_autoSyncRetry=Timer.periodic(const Duration(seconds:60),(_)=>_syncCloudNow());if(widget.testModeSkipRestore){loaded=true;}else{_restore();}}
  void _returnToHomeTab(){if(mounted&&tab!=0)setState(()=>tab=0);}
  @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.resumed)_syncCloudNow();}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);homeTabRequest.removeListener(_returnToHomeTab);_autoSyncDebounce?.cancel();_autoSyncRetry?.cancel();super.dispose();}
  void _scheduleCloudSync(){if(!widget.supabaseAvailable||Supabase.instance.client.auth.currentUser==null)return;_autoSyncDebounce?.cancel();_autoSyncDebounce=Timer(const Duration(seconds:3),_syncCloudNow);}
  Future<void> _uploadCloudSnapshot(User user,String raw,DateTime localUpdatedAt)async{
   final decoded=jsonDecode(raw);
   if(decoded is! Map<String,dynamic>)throw const FormatException('स्थानीय रिकॉर्ड का प्रारूप सही नहीं है।');
   for(final key in const ['products','sales','purchases','supplierLedger','salesReturns','stockAdjustments']){ decoded.remove(key); }
   await Supabase.instance.client.from('user_backups').upsert({'user_id':user.id,'payload':decoded,'schema_version':1,'updated_at':localUpdatedAt.toUtc().toIso8601String()});
  }
  Future<String?> _reconcileCloudSnapshot(String? raw)async{
   final user=widget.supabaseAvailable?Supabase.instance.client.auth.currentUser:null;
   if(user==null)return raw;
   final client=Supabase.instance.client;
   final row=await client.from('user_backups').select('payload,schema_version,updated_at').eq('user_id',user.id).maybeSingle();
   if(row==null){if(raw!=null){final localAt=await LocalStore.readUpdatedAt(user.id);if(localAt!=null)await _uploadCloudSnapshot(user,raw,localAt);}return raw;}
   if((row['schema_version'] as num?)?.toInt()!=1)return raw;
   final remoteAt=DateTime.tryParse(row['updated_at'] as String? ?? '');
   final localAt=await LocalStore.readUpdatedAt(user.id);
   if(raw==null||(remoteAt!=null&&(localAt==null||remoteAt.isAfter(localAt)))){
    raw=jsonEncode(row['payload']);
    await LocalStore.write(user.id,raw);
    return raw;
   }
   if(localAt!=null&&(remoteAt==null||localAt.isAfter(remoteAt)))await _uploadCloudSnapshot(user,raw,localAt);
   return raw;
  }
  Future<void> _syncCloudNow()async{
   if(_cloudSyncBusy||!mounted||!widget.supabaseAvailable)return;
   final user=Supabase.instance.client.auth.currentUser;if(user==null)return;
   _cloudSyncBusy=true;
   try{
    final before=await LocalStore.read(user.id);
    if(before==null){_cloudSyncBusy=false;return;}
    final beforeAt=await LocalStore.readUpdatedAt(user.id);
    final resolved=await _reconcileCloudSnapshot(before);
    if(resolved!=before){await _restore(syncCloud:false);}
    else{
     final afterAt=await LocalStore.readUpdatedAt(user.id);
     if(afterAt!=null&&beforeAt!=null&&afterAt.isAfter(beforeAt))_scheduleCloudSync();
    }
   }catch(_){
    // Keep the local copy. The periodic and foreground retry will try again.
   }finally{_cloudSyncBusy=false;}
  }
 Future<void> _restore({bool syncCloud=true})async{
  if(mounted)setState(()=>loaded=false);
  cash=0;expenses=0;personalBudget=0;personalBudgetName='व्यक्तिगत खर्च सीमा';
  expensesList.clear();khata.clear();personalKhata.clear();shopCustomers.clear();personalCustomers.clear();personalTransactions.clear();serviceTransactions.clear();
  var shouldSanitizeSnapshot=false;
  try{
   final userId=_localUserId;
   if(!widget.testModeSkipRestore){
   var legacyPrefs=await _prefs.getString('bharat_saathi_store_v1').timeout(const Duration(seconds:2));
   legacyPrefs=await LocalStore.sanitizeLegacyInventoryData(legacyPrefs);
   if(legacyPrefs!=null)await _prefs.setString('bharat_saathi_store_v1',legacyPrefs);
   final legacyDeclined=await LocalStore.wasLegacyDeclinedForUser(userId);
   final hasLegacy=await LocalStore.hasUnassignedLegacyData(legacyPrefs);
   if(hasLegacy&&!legacyDeclined&&widget.supabaseAvailable){
    if(!mounted)return;
    final importLegacy=await showDialog<bool>(context:context,barrierDismissible:false,builder:(dialogContext)=>AlertDialog(
     title:const Text('पुराने डेटा की पहचान / Legacy data found'),
     content:const Text('इस फोन में पिछले संस्करण के रिकॉर्ड मिले हैं। उन्हें केवल उसी अकाउंट में जोड़ें जो पहले इस फोन पर इस्तेमाल होता था। अगर यह दूसरा अकाउंट है, तो “अभी नहीं” चुनें। पुराना डेटा किसी दूसरे अकाउंट में अपने-आप नहीं जाएगा।\n\nLegacy records from an earlier app version were found. Import them only into the account that previously used this phone. Choose “Not now” if this is a different account. The data will not be assigned automatically to another account.'),
     actions:[
      TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('अभी नहीं / Not now')),
      TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:const Text('इस अकाउंट में नहीं जोड़ें / Do not add')),
      FilledButton(onPressed:()=>Navigator.pop(dialogContext,true),child:const Text('इसी अकाउंट में जोड़ें / Add to this account')),
     ],
    ));
    if(!mounted)return;
    if(importLegacy==true){
    final migrated=await LocalStore.migrateLegacyForUser(userId,legacyPrefs);
     if(migrated&&legacyPrefs!=null)await _prefs.remove('bharat_saathi_store_v1');
     if(!migrated){
      if(!mounted)return;
      await showDialog<void>(context:context,builder:(dialogContext)=>AlertDialog(
       title:const Text('पुराना डेटा अभी नहीं जोड़ा गया / Legacy data not imported'),
       content:const Text('इस अकाउंट में पहले से रिकॉर्ड हैं। उन्हें सुरक्षित रखने के लिए पुराने रिकॉर्ड से बदला नहीं गया। पुराना डेटा अलग रखा गया है; दूसरे सही अकाउंट से लॉगिन करके उसे जोड़ सकते हैं।\n\nThis account already has records. They were not overwritten. The older snapshot remains separate and can be assigned to another correct account.'),
       actions:[FilledButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('ठीक है / OK'))],
      ));
     }
    }else if(importLegacy==false){
     await LocalStore.declineLegacyForUser(userId);
    }
   }else if(!legacyDeclined&&!hasLegacy){
    final migrated=await LocalStore.migrateLegacyForUser(userId,legacyPrefs);
    if(migrated&&legacyPrefs!=null)await _prefs.remove('bharat_saathi_store_v1');
   }
   }
   var raw=await LocalStore.read(userId).timeout(const Duration(seconds:2));
   if(syncCloud)raw=await _reconcileCloudSnapshot(raw);
   if(raw!=null){final d=jsonDecode(raw) as Map<String,dynamic>;cash=(d['cash'] as num?)?.toDouble()??0;expenses=(d['expenses'] as num?)?.toDouble()??0;personalBudget=(d['personalBudget'] as num?)?.toDouble()??0;personalBudgetName=(d['personalBudgetName'] as String?)??'व्यक्तिगत खर्च सीमा';english=(d['language'] as String?)=='en';darkMode=false;personalKhata.addAll((d['personalKhata'] as List? ?? []).map((e)=>Record.fromJson(Map<String,dynamic>.from(e as Map))));shopCustomers.addAll((d['shopCustomers'] as List? ?? []).map((e)=>KhataCustomer.fromJson(Map<String,dynamic>.from(e as Map))));personalCustomers.addAll((d['personalCustomers'] as List? ?? []).map((e)=>KhataCustomer.fromJson(Map<String,dynamic>.from(e as Map))));expensesList.addAll((d['expensesList'] as List? ?? []).map((e)=>Record.fromJson(Map<String,dynamic>.from(e as Map))));khata.addAll((d['khata'] as List? ?? []).map((e)=>Record.fromJson(Map<String,dynamic>.from(e as Map))));personalTransactions.addAll((d['personalTransactions'] as List? ?? []).map((e)=>Record.fromJson(Map<String,dynamic>.from(e as Map))));serviceTransactions.addAll((d['serviceTransactions'] as List? ?? []).map((e)=>Record.fromJson(Map<String,dynamic>.from(e as Map))));for(final row in khata){if(!shopCustomers.any((c)=>c.name.trim().toLowerCase()==row.name.trim().toLowerCase()))shopCustomers.add(KhataCustomer(id:'legacy-shop-${row.name.trim().toLowerCase()}',name:row.name));}for(final row in personalKhata){if(!personalCustomers.any((c)=>c.name.trim().toLowerCase()==row.name.trim().toLowerCase()))personalCustomers.add(KhataCustomer(id:'legacy-personal-${row.name.trim().toLowerCase()}',name:row.name));}shouldSanitizeSnapshot=true;}
  }catch(error,stackTrace){
   debugPrint('Bharat Saathi restore failed: $error');
   debugPrintStack(stackTrace:stackTrace);
  }
  if(mounted)setState(()=>loaded=true);
  if(shouldSanitizeSnapshot){await _persist();}else if(syncCloud){_scheduleCloudSync();}
 }
 Future<void> _persist()async{try{await LocalStore.write(_localUserId,jsonEncode({'cash':cash,'expenses':expenses,'personalBudget':personalBudget,'personalBudgetName':personalBudgetName,'expensesList':expensesList.map((e)=>e.toJson()).toList(),'khata':khata.map((e)=>e.toJson()).toList(),'personalTransactions':personalTransactions.map((e)=>e.toJson()).toList(),'personalKhata':personalKhata.map((e)=>e.toJson()).toList(),'shopCustomers':shopCustomers.map((e)=>e.toJson()).toList(),'personalCustomers':personalCustomers.map((e)=>e.toJson()).toList(),'language':english?'en':'hi','darkMode':darkMode,'serviceTransactions':serviceTransactions.map((e)=>e.toJson()).toList()}));_scheduleCloudSync();}catch(_){if(mounted)msg('डेटा इस डिवाइस पर डेटाबेस में सेव नहीं हो पाया');}}
 void msg(String s)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s),behavior:SnackBarBehavior.floating));
 Future<void> form(String title,String label,String valueLabel,void Function(String,double) save)async{
 final n=TextEditingController(),v=TextEditingController();
 await showModalBottomSheet<void>(context:context,isScrollControlled:true,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(24))),builder:(c)=>Padding(padding:EdgeInsets.fromLTRB(20,22,20,20+MediaQuery.of(c).viewInsets.bottom),child:Column(mainAxisSize:MainAxisSize.min,children:[
 Text(title,style:TextStyle(fontSize:21,fontWeight:FontWeight.w900,color:navy)),SizedBox(height:16),
 TextField(controller:n,decoration:InputDecoration(labelText:label,prefixIcon:const Icon(Icons.edit_outlined))),
 const SizedBox(height:10),TextField(controller:v,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:valueLabel,prefixIcon:const Icon(Icons.currency_rupee))),
 SizedBox(height:18),SizedBox(width:double.infinity,child:FilledButton(style:FilledButton.styleFrom(backgroundColor:navy,padding:EdgeInsets.all(15)),onPressed:(){final a=double.tryParse(v.text);if(n.text.trim().isEmpty||a==null||a<=0){msg('सही जानकारी भरें');return;}save(n.text.trim(),a);Navigator.pop(c);},child:Text('सेव करें')))
 ])));
 }
 Future<void> expense()=>form('खर्च दर्ज करें','खर्च का विवरण','खर्च राशि (₹)',(n,a){setState((){expenses+=a;cash-=a;expensesList.insert(0,Record(n,'खर्च • ${DateTime.now().toLocal().toString().substring(0,16)}',a,Icons.payments_outlined));});_persist();msg('खर्च इस डिवाइस पर सेव हुआ');});
 Future<void> editExpense(Record record)async{
  final name=TextEditingController(text:record.name),detail=TextEditingController(text:record.detail),amount=TextEditingController(text:record.amount.toString());
  await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('खर्च एडिट करें'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:name,decoration:const InputDecoration(labelText:'खर्च का नाम')),TextField(controller:detail,decoration:const InputDecoration(labelText:'विवरण / वजह')),TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'राशि (₹)'))])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('रद्द करें')),FilledButton(onPressed:(){final value=double.tryParse(amount.text);if(name.text.trim().isEmpty||value==null||value<=0){msg('सही जानकारी भरें');return;}final delta=value-record.amount;setState((){record.name=name.text.trim();record.detail=detail.text.trim();record.amount=value;expenses+=delta;cash-=delta;});_persist();Navigator.pop(c);msg('खर्च अपडेट हो गया');},child:const Text('सेव करें'))]));
  WidgetsBinding.instance.addPostFrameCallback((_) {name.dispose();detail.dispose();amount.dispose();});
 }
 Future<void> _ledgerEntry(List<Record> target,{required bool payment,required bool personal,String? fixedPerson})async{
  final person=TextEditingController(text:fixedPerson??''),reason=TextEditingController(),items=TextEditingController(),amount=TextEditingController();
  await showModalBottomSheet<void>(context:context,isScrollControlled:true,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(24))),builder:(c)=>Padding(padding:EdgeInsets.fromLTRB(18,20,18,20+MediaQuery.of(c).viewInsets.bottom),child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
   Text(payment?(personal?'रकम घटाएँ / वापसी':'भुगतान दर्ज करें'):(personal?'रकम जोड़ें':'उधार दर्ज करें'),style:TextStyle(fontSize:20,fontWeight:FontWeight.w900,color:navy)),
   const SizedBox(height:12),if(fixedPerson==null)TextField(controller:person,decoration:InputDecoration(labelText:personal?'व्यक्ति का नाम':'ग्राहक का नाम')),
   const SizedBox(height:9),TextField(controller:reason,decoration:const InputDecoration(labelText:'किस वजह से? (जरूरी)')),
   const SizedBox(height:9),TextField(controller:items,maxLines:2,decoration:const InputDecoration(labelText:'सामान की लिस्ट (वैकल्पिक)',hintText:'जैसे चावल 5 किलो, तेल 2 लीटर')),
   const SizedBox(height:9),TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'राशि (₹)')),
   const SizedBox(height:14),SizedBox(width:double.infinity,child:FilledButton(onPressed:()async{
    final n=(fixedPerson??person.text).trim(),why=reason.text.trim(),value=double.tryParse(amount.text);
    if(n.isEmpty||why.isEmpty||value==null||value<=0){msg('नाम, वजह और सही राशि भरें');return;}
    final due=target.where((e)=>e.name.toLowerCase()==n.toLowerCase()).fold<double>(0,(sum,e)=>sum+e.amount);
    if(payment&&(due<=0||value>due)){msg('घटाई जाने वाली रकम मौजूदा बकाया से अधिक नहीं हो सकती');return;}
    final detail='$why${items.text.trim().isEmpty?'':' • सामान: ${items.text.trim()}'} • ${DateTime.now().toLocal().toString().substring(0,16)}';
    setState(()=>target.insert(0,Record(n,detail,payment?-value:value,personal?Icons.people_outline:(payment?Icons.payments_outlined:Icons.person))));
    _persist();if(!mounted)return;Navigator.of(context).pop();msg('खाता रिकॉर्ड सेव हो गया');
   },child:const Text('सेव करें')))
  ]))));
  WidgetsBinding.instance.addPostFrameCallback((_) {person.dispose();reason.dispose();items.dispose();amount.dispose();});
 }
 Future<void> entry([bool payment=false,String? customer])=>_ledgerEntry(khata,payment:payment,personal:false,fixedPerson:customer);
 Future<void> personalLoanEntry([bool payment=false,String? customer])=>_ledgerEntry(personalKhata,payment:payment,personal:true,fixedPerson:customer);
 Future<void> addLedgerPerson(List<Record> target)async{
  final name=TextEditingController(),phone=TextEditingController();final personal=identical(target,personalKhata);
  final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(personal?'नया व्यक्ति जोड़ें':'नया ग्राहक जोड़ें'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:name,autofocus:true,decoration:const InputDecoration(labelText:'नाम')),const SizedBox(height:10),TextField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'WhatsApp मोबाइल नंबर (वैकल्पिक)'))])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('रद्द करें')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('सेव करें'))]));
  if(ok!=true)return;final value=name.text.trim(),list=personal?personalCustomers:shopCustomers;if(value.isEmpty){msg('नाम दर्ज करें');return;}if(list.any((c)=>c.name.trim().toLowerCase()==value.toLowerCase())){msg('यह नाम पहले से मौजूद है');return;}
  setState(()=>list.add(KhataCustomer(id:'${personal?'personal':'shop'}-${DateTime.now().microsecondsSinceEpoch}',name:value,phone:phone.text.trim())));await _persist();if(mounted)msg('ग्राहक प्रोफाइल सेव हो गई');
 }
 Future<void> editKhataCustomer(KhataCustomer customer,bool personal)async{
  final name=TextEditingController(text:customer.name),phone=TextEditingController(text:customer.phone);
  final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('ग्राहक की जानकारी एडिट करें'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:name,decoration:const InputDecoration(labelText:'नाम')),const SizedBox(height:10),TextField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'WhatsApp मोबाइल नंबर (वैकल्पिक)'))])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('रद्द करें')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('सेव करें'))]));
  if(ok!=true)return;final newName=name.text.trim(),oldName=customer.name;if(newName.isEmpty){msg('नाम दर्ज करें');return;}final customers=personal?personalCustomers:shopCustomers;if(customers.any((c)=>c.id!=customer.id&&c.name.trim().toLowerCase()==newName.toLowerCase())){msg('यह नाम पहले से मौजूद है');return;}
  final records=personal?personalKhata:khata;setState((){customer.name=newName;customer.phone=phone.text.trim();for(final row in records){if(row.name.trim().toLowerCase()==oldName.trim().toLowerCase())row.name=newName;}});await _persist();if(mounted)msg('ग्राहक प्रोफाइल अपडेट हो गई');
 }
 Future<void> deleteKhataCustomer(KhataCustomer customer,bool personal)async{
  final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('ग्राहक प्रोफाइल हटाएँ?'),content:Text('“${customer.name}” की प्रोफाइल हटेगी। पुराने लेन-देन रिकॉर्ड सुरक्षित रहेंगे।'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('रद्द करें')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('हटाएँ'))]));
  if(ok!=true)return;setState(()=>(personal?personalCustomers:shopCustomers).removeWhere((c)=>c.id==customer.id));await _persist();if(mounted)msg('प्रोफाइल हट गई; लेन-देन रिकॉर्ड सुरक्षित हैं');
 }
 Future<void> addBalanceCorrection(String name,bool personal)async{
  final amount=TextEditingController(),reason=TextEditingController();final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('हिसाब में सुधार दर्ज करें'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true,signed:true),decoration:const InputDecoration(labelText:'राशि (+ बढ़ाएँ / − घटाएँ)')),TextField(controller:reason,maxLines:2,decoration:const InputDecoration(labelText:'सुधार का कारण'))])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('रद्द करें')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('सुधार सेव करें'))]));
  if(ok!=true)return;final value=double.tryParse(amount.text.trim()),why=reason.text.trim();if(value==null||value==0||why.isEmpty){msg('राशि और सुधार का कारण दर्ज करें');return;}final rows=personal?personalKhata:khata;final due=rows.where((r)=>r.name.trim().toLowerCase()==name.trim().toLowerCase()).fold<double>(0,(sum,r)=>sum+r.amount);if(due+value<0){msg('सुधार के बाद बकाया शून्य से कम नहीं हो सकता');return;}
  setState(()=>rows.insert(0,Record(name,'हिसाब सुधार • कारण: $why',value,Icons.edit_note,DateTime.now())));await _persist();if(mounted)msg('सुधार अलग रिकॉर्ड के रूप में सेव हुआ');
 }
 Future<void> addGoodsEntry(String name)async{
  final item=TextEditingController(),qty=TextEditingController(text:'1'),amount=TextEditingController();String unit='piece';final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('सामान की एंट्री'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:item,decoration:const InputDecoration(labelText:'सामान का नाम')),TextField(controller:qty,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'मात्रा')),DropdownButtonFormField<String>(initialValue:unit,decoration:const InputDecoration(labelText:'यूनिट'),items:const [DropdownMenuItem(value:'piece',child:Text('पीस')),DropdownMenuItem(value:'kg',child:Text('किलो')),DropdownMenuItem(value:'g',child:Text('ग्राम')),DropdownMenuItem(value:'packet',child:Text('पैकेट')),DropdownMenuItem(value:'litre',child:Text('लीटर'))],onChanged:(v){if(v!=null)unit=v;}),TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'कुल कीमत (₹)'))])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('रद्द करें')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('सामान जोड़ें'))]));
  if(ok!=true)return;final q=double.tryParse(qty.text.trim()),value=double.tryParse(amount.text.trim());if(item.text.trim().isEmpty||q==null||q<=0||value==null||value<=0){msg('सामान, मात्रा और सही कीमत भरें');return;}final label={'piece':'पीस','kg':'किलो','g':'ग्राम','packet':'पैकेट','litre':'लीटर'}[unit]??unit;final detail='सामान: ${item.text.trim()} • मात्रा: ${qty.text.trim()} $label • कुल कीमत';
  setState(()=>khata.insert(0,Record(name,detail,value,Icons.inventory_2_outlined,DateTime.now())));await _persist();if(mounted)msg('सामान और ₹${money(value)} बकाया में जोड़ा गया');
 }
 Future<void> sendKhataReminder(KhataCustomer customer,bool personal)async{
  final records=personal?personalKhata:khata;final due=records.where((r)=>r.name.trim().toLowerCase()==customer.name.trim().toLowerCase()).fold<double>(0,(sum,r)=>sum+r.amount);var digits=customer.phone.replaceAll(RegExp(r'[^0-9]'),'');if(digits.startsWith('0'))digits=digits.substring(1);if(digits.length==10)digits='91$digits';if(!RegExp(r'^91[6-9][0-9]{9}$').hasMatch(digits)){msg('पहले सही WhatsApp मोबाइल नंबर जोड़ें');return;}
  final message='नमस्ते ${customer.name}, आपके खाते में ₹${money(due)} बकाया है। कृपया हिसाब देखकर भुगतान करें।';final uri=Uri.parse('https://wa.me/$digits?text=${Uri.encodeComponent(message)}');if(!await launchUrl(uri,mode:LaunchMode.externalApplication)&&mounted)msg('WhatsApp नहीं खुल पाया');
 }
 Future<void> renameLedgerPerson(String oldName,List<Record> target)async{
  final name=TextEditingController(text:oldName);
  await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('नाम एडिट करें'),content:TextField(controller:name,decoration:const InputDecoration(labelText:'नया नाम')),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('रद्द करें')),FilledButton(onPressed:()async{final value=name.text.trim();if(value.isEmpty){msg('नाम खाली नहीं हो सकता');return;}if(value.toLowerCase()!=oldName.toLowerCase()&&target.any((r)=>r.name.toLowerCase()==value.toLowerCase())){msg('यह नाम पहले से मौजूद है');return;}setState((){for(final r in target){if(r.name==oldName)r.name=value;}});_persist();if(!mounted)return;Navigator.of(context,rootNavigator:true).pop();msg('नाम अपडेट हो गया');},child:const Text('सेव करें'))]));
  WidgetsBinding.instance.addPostFrameCallback((_) {name.dispose();});
 }
 Future<void> editLedgerRecord(Record record,List<Record> target)async{
  final name=TextEditingController(text:record.name),detail=TextEditingController(text:record.detail),amount=TextEditingController(text:record.amount.abs().toString());
  await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('खाता एंट्री एडिट करें'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:name,decoration:const InputDecoration(labelText:'नाम')),TextField(controller:detail,maxLines:3,decoration:const InputDecoration(labelText:'वजह / सामान की लिस्ट')),TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'राशि (₹)'))])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('रद्द करें')),FilledButton(onPressed:(){final value=double.tryParse(amount.text);if(name.text.trim().isEmpty||value==null||value<=0){msg('सही जानकारी भरें');return;}setState((){record.name=name.text.trim();record.detail=detail.text.trim();record.amount=record.amount<0?-value:value;});_persist();Navigator.pop(c);msg('खाता एंट्री अपडेट हो गई');},child:const Text('सेव करें'))]));
  WidgetsBinding.instance.addPostFrameCallback((_) {name.dispose();detail.dispose();amount.dispose();});
 }

 void setPersonalBudget()=>form('खर्च सीमा सेट करें','सीमा का नाम','अधिकतम राशि (₹)',(n,a){setState((){personalBudget=a;personalBudgetName=n;});_persist();msg('खर्च सीमा सेव हुई');});
 void personalEntry(bool income)=>form(income?'व्यक्तिगत आय दर्ज करें':'व्यक्तिगत खर्च दर्ज करें',income?'आय का स्रोत':'खर्च का विवरण',income?'आय राशि (₹)':'खर्च राशि (₹)',(n,a){setState(()=>personalTransactions.insert(0,Record(n,income?'आय • अभी':'खर्च • अभी',income?a:-a,income?Icons.trending_up:Icons.payments_outlined)));_persist();msg('व्यक्तिगत रिकॉर्ड इस डिवाइस पर सेव हुआ');});
 @override Widget build(BuildContext context){
 final currentUser=widget.supabaseAvailable?Supabase.instance.client.auth.currentUser:null;
 final metadataName=currentUser?.userMetadata?['full_name'];
 final accountName=metadataName is String&&metadataName.trim().isNotEmpty?metadataName.trim():(currentUser?.email?.split('@').first??'').trim();
 final pages=<Widget>[
  Dashboard(english:english,supabaseAvailable:widget.supabaseAvailable,accountName:accountName,onKhata:()=>setState(()=>tab=1),onDocument:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>const BillListPage())),onTools:(kind)=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>switch(kind){'location'=>LiveLocationPage(supabaseAvailable:widget.supabaseAvailable,english:english),'academy'=>AiTeacherAcademyPage(supabaseAvailable:widget.supabaseAvailable,english:english),_=>UtilityModulePage(kind:kind,title:const {'qr':'QR Code Maker','poster':'AI Poster Maker & Video Maker','reminders':'Reminders & Notes','calculator':'Smart Calculator'}[kind]??'Tools')}))),
  KhataHubPage(shop:khata,personal:personalKhata,onShop:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>LocalLedgerPage(title:'दुकानदार का खाता',items:khata,customers:shopCustomers,personal:false,onAddPerson:()=>addLedgerPerson(khata),onCreditForPerson:(n)=>entry(false,n),onPaymentForPerson:(n)=>entry(true,n),onGoods:(n)=>addGoodsEntry(n),onCorrection:(n)=>addBalanceCorrection(n,false),onEditRecord:(r)=>editLedgerRecord(r,khata),onRenamePerson:(n)=>renameLedgerPerson(n,khata),onEditCustomer:(c)=>editKhataCustomer(c,false),onDeleteCustomer:(c)=>deleteKhataCustomer(c,false),onReminder:(c)=>sendKhataReminder(c,false)))),onPersonal:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>LocalLedgerPage(title:'पर्सनल उधार',items:personalKhata,customers:personalCustomers,personal:true,onAddPerson:()=>addLedgerPerson(personalKhata),onCreditForPerson:(n)=>personalLoanEntry(false,n),onPaymentForPerson:(n)=>personalLoanEntry(true,n),onGoods:(n)=>Future<void>.value(),onCorrection:(n)=>addBalanceCorrection(n,true),onEditRecord:(r)=>editLedgerRecord(r,personalKhata),onRenamePerson:(n)=>renameLedgerPerson(n,personalKhata),onEditCustomer:(c)=>editKhataCustomer(c,true),onDeleteCustomer:(c)=>deleteKhataCustomer(c,true),onReminder:(c)=>sendKhataReminder(c,true)))),onLinked:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>LinkedKhataPage(supabaseAvailable:widget.supabaseAvailable)))),
   ExpenseOnlyPage(items:expensesList,onAdd:expense,onEdit:editExpense),
   ProfilePage(supabaseAvailable:widget.supabaseAvailable,onRestore:_restore,english:english,darkMode:darkMode,onDarkMode:(v){setState(()=>darkMode=v);_persist();},onLanguage:(v){setState(()=>english=v);_persist();},expensesList:expensesList,khata:khata,personalTransactions:personalTransactions)
 ];
 return Scaffold(appBar:AppBar(titleSpacing:17,backgroundColor:const Color(0xFFF9FAFF),foregroundColor:navy,title:Row(children:[Container(width:48,height:48,decoration:BoxDecoration(gradient:const LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xFF292260),Color(0xFF51429B)]),borderRadius:BorderRadius.circular(16),boxShadow:[BoxShadow(color:navy.withValues(alpha:.15),blurRadius:12,offset:const Offset(0,4))]),child:const Icon(Icons.auto_stories_rounded,color:Color(0xFFFFB02E),size:30)),const SizedBox(width:11),Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[RichText(text:TextSpan(children:[TextSpan(text:english?'Bharat ':'भारत ',style:const TextStyle(color:Color(0xFFE97824),fontSize:21,fontWeight:FontWeight.w900,letterSpacing:-.5)),TextSpan(text:english?'Saathi':'साथी',style:const TextStyle(color:Color(0xFF16864B),fontSize:21,fontWeight:FontWeight.w900,letterSpacing:-.5))])),Text(english?'Smart Khata & Expenses':'स्मार्ट खाता और खर्च',style:const TextStyle(fontSize:11,color:Color(0xFF68708F),fontWeight:FontWeight.w600))])]),actions:[IconButton(onPressed:()=>setState(()=>tab=3),icon:Icon(Icons.person_outline,size:26))]),body:SafeArea(child:loaded?Column(children:[Expanded(child:IndexedStack(index:tab,children:pages))]):Center(child:CircularProgressIndicator())),bottomNavigationBar:SafeArea(top:false,child:Column(mainAxisSize:MainAxisSize.min,children:[if(tab==1||tab==2||tab==3)const BannerAdSlot(),NavigationBar(height:64,backgroundColor:const Color(0xFF30266F),indicatorColor:const Color(0xFFFFB02E),labelBehavior:NavigationDestinationLabelBehavior.alwaysShow,selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),destinations:[NavigationDestination(icon:Icon(Icons.home_outlined),label:english?'Home':'होम'),NavigationDestination(icon:Icon(Icons.menu_book_outlined),label:english?'Khata':'खाता'),NavigationDestination(icon:Icon(Icons.payments_outlined),label:english?'Expenses':'खर्च'),NavigationDestination(icon:Icon(Icons.person_outline),label:english?'Profile':'प्रोफाइल')]) ])));
 }
 Widget fab(String s,VoidCallback f)=>FloatingActionButton.extended(onPressed:f,backgroundColor:navy,foregroundColor:Colors.white,icon:Icon(Icons.add),label:Text(s));
}

class Dashboard extends StatelessWidget {
  final bool english;
  final bool supabaseAvailable;
  final String accountName;
  final VoidCallback onKhata, onDocument;
  final ValueChanged<String> onTools;

  const Dashboard({
    super.key,
    required this.english,
    required this.supabaseAvailable,
    required this.accountName,
    required this.onKhata,
    required this.onDocument,
    required this.onTools,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: appBgColor,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 26),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(17),
              border: Border.all(color: const Color(0xFFE7EAF4)),
              boxShadow: const [BoxShadow(color: Color(0x0D26336A), blurRadius: 12, offset: Offset(0, 3))],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                accountName.isNotEmpty ? accountName : 'Bharat Saathi',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF25205C), fontSize: 17, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 6),
              FutureBuilder<Map<String,dynamic>?>(
                future: !supabaseAvailable || Supabase.instance.client.auth.currentUser == null
                  ? Future<Map<String,dynamic>?>.value(null)
                  : Supabase.instance.client.from('commerce_wallets').select('wallet_balance_paise').eq('user_id',Supabase.instance.client.auth.currentUser!.id).maybeSingle(),
                builder: (context,snapshot) {
                  final paise=(snapshot.data?['wallet_balance_paise'] as num?)?.toInt()??0;
                  return Row(children: [
                    const Icon(Icons.account_balance_wallet_outlined, size: 17, color: Color(0xFF16864B)),
                    const SizedBox(width: 6),
                    Expanded(child: Text(
                      snapshot.connectionState == ConnectionState.waiting ? 'वॉलेट बैलेंस लोड हो रहा है' : '₹${(paise / 100).toStringAsFixed(2)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false,
                      style: const TextStyle(color: Color(0xFF16864B), fontSize: 14, fontWeight: FontWeight.w900),
                    )),
                  ]);
                },
              ),
            ]),
          ),
          const SizedBox(height: 17),
          Row(children: [
            Expanded(child: Text(english ? 'Everyday Essentials' : 'ज़रूरी सुविधाएँ',
              style: const TextStyle(color: Color(0xFF25205C), fontSize: 20, fontWeight: FontWeight.w900))),
            Text(english ? '2 tools' : '2 सुविधाएँ',
              style: const TextStyle(color: Color(0xFF737C95), fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 11),
          LayoutBuilder(builder: (context, constraints) {
            final columns = constraints.maxWidth < 350 ? 1 : 2;
            final ratio = columns == 1 ? 3.45 : (constraints.maxWidth < 390 ? 1.72 : 1.95);
            return GridView.count(
            shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: columns, crossAxisSpacing: 12, mainAxisSpacing: 12,
            childAspectRatio: ratio,
            children: [
              _tile(english ? 'Khata Book' : 'खाता बुक',
                english ? 'Shop and personal ledger' : 'दुकान और पर्सनल हिसाब',
                Icons.menu_book_rounded, const Color(0xFFE6EEFF), const Color(0xFF5473B9), onKhata),
              _tile(english ? 'Bill / Item List' : 'बिल / सामान लिस्ट',
                english ? 'Create bill or shopping list' : 'बिल या सामान की पर्ची बनाएँ',
                Icons.receipt_long_rounded, const Color(0xFFFFEBDD), const Color(0xFFD58B45), onDocument),
            ],
          );
          }),
          const SizedBox(height: 22),
          Row(children: [
            Expanded(child: Text(english ? 'Smart Tools & Features' : 'स्मार्ट टूल और सुविधाएँ',
              style: const TextStyle(color: Color(0xFF25205C), fontSize: 20, fontWeight: FontWeight.w900))),
            Text(english ? '6 useful features' : '6 उपयोगी सुविधाएँ',
              style: const TextStyle(color: Color(0xFF737C95), fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 11),
          LayoutBuilder(builder: (context, constraints) {
            final columns = constraints.maxWidth < 350 ? 1 : 2;
            final ratio = columns == 1 ? 3.45 : (constraints.maxWidth < 390 ? 1.72 : 1.95);
            return GridView.count(
            shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: columns, crossAxisSpacing: 12, mainAxisSpacing: 12,
            childAspectRatio: ratio,
            children: [
              _tile('AI Teacher Academy', 'सीखें, अभ्यास करें और AI टीचर से पूछें',
                Icons.school_rounded, const Color(0xFFEAE3FF), const Color(0xFF7660C7), () => onTools('academy')),
              _tile('AI Poster Maker & Video Maker', 'AI से पोस्टर, फोटो और वीडियो बनाएँ',
                Icons.movie_creation_rounded, const Color(0xFFFFE4F1), const Color(0xFFC45D98), () => onTools('poster')),
              _tile('QR Code Maker', 'QR बनाएँ और स्कैन करें',
                Icons.qr_code_2_rounded, const Color(0xFFE0F3FF), const Color(0xFF3889B7), () => onTools('qr')),
              _tile('Reminders & Notes', 'काम और भुगतान याद रखें',
                Icons.notifications_active_rounded, const Color(0xFFE0F7EC), const Color(0xFF3C9A75), () => onTools('reminders')),
              _tile('Smart Calculator', 'GST, छूट और मुनाफा',
                Icons.calculate_rounded, const Color(0xFFFFF0D6), const Color(0xFFC28B32), () => onTools('calculator')),
              _tile('Family & Friends Live Location', 'फैमिली की लाइव लोकेशन',
                Icons.location_on_rounded, const Color(0xFFFFE5E0), const Color(0xFFC86D62), () => onTools('location')),
            ],
          );
          }),
          const SizedBox(height: 13),
          Center(child: Text(
            english ? 'Simple tools for your everyday life' : 'आपकी रोज़मर्रा की ज़िंदगी के लिए आसान सुविधाएँ',
            style: const TextStyle(color: Color(0xFF7A839A), fontSize: 11, fontWeight: FontWeight.w600),
          )),
        ],
      ),
    );
  }

  Widget _tile(String title, String subtitle, IconData icon, Color tint, Color accent, VoidCallback tap) {
    return Material(
      color: Colors.white,
      elevation: 1,
      shadowColor: const Color(0x122A3768),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: tap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [tint, Color.lerp(tint, Colors.white, .55)!]),
            border: Border.all(color: Color.lerp(accent, Colors.white, .55)!, width: 1),
          ),
          child: Row(children: [
            Container(
              width: 43, height: 43,
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: .75), borderRadius: BorderRadius.circular(13)),
              child: Icon(icon, color: accent, size: 26),
            ),
            const SizedBox(width: 9),
            Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFF25205C), fontSize: 13, fontWeight: FontWeight.w900, height: 1.15))),
          ]),
        ),
      ),
    );
  }
}

double calculateBillLineTotal(double quantity,double unitPrice)=>quantity*unitPrice;
double calculateBillTotal(Iterable<double> lineTotals)=>lineTotals.fold<double>(0,(sum,value)=>sum+value);

class BillListPage extends StatefulWidget{
 const BillListPage({super.key});
 @override State<BillListPage> createState()=>_BillListPageState();
}
class _BillListPageState extends State<BillListPage>{
 final _name=TextEditingController(),_phone=TextEditingController();
 final List<_BillRow> _rows=[_BillRow()];
 String _mode='bill';bool _started=false,_pdfBusy=false,_homeUse=false;
 List<Map<String,dynamic>> _history=[];
 String get _historyKey{try{return 'bs_bill_history_${Supabase.instance.client.auth.currentUser?.id??'guest'}';}catch(_){return 'bs_bill_history_guest';}}
 static const Map<String,String> _units={'kg':'किलो','g':'ग्राम','packet':'पैकेट','piece':'पीस','ft':'फिट','m':'मीटर'};
 @override void initState(){super.initState();_watch(_rows.first);_loadHistory();}
 Future<void> _loadHistory()async{final p=await SharedPreferences.getInstance();final raw=p.getString(_historyKey);if(raw!=null){try{_history=List<Map<String,dynamic>>.from(jsonDecode(raw));}catch(_){}}if(mounted)setState((){});}
 Future<void> _persistHistory()async{final p=await SharedPreferences.getInstance();await p.setString(_historyKey,jsonEncode(_history));}
 Future<void> _saveCurrentToHistory()async{
  if(_validRows.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('सेव करने के लिए कम से कम एक सामान जोड़ें।')));return;}
  final now=DateTime.now();
  final record=<String,dynamic>{'id':now.microsecondsSinceEpoch.toString(),'mode':_mode,'homeUse':_homeUse,'name':_name.text.trim(),'phone':_phone.text.trim(),'createdAt':now.toIso8601String(),'rows':_validRows.map((r)=>{'item':r.item.text.trim(),'qty':r.qty.text.trim(),'price':r.price.text.trim(),'unit':r.unit}).toList()};
  _history.insert(0,record);if(_history.length>100)_history.removeLast();
  await _persistHistory();if(mounted){setState((){});ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('बिल / सामान लिस्ट इस फोन में सेव हो गई।')));}
 }
 void _loadSavedRecord(Map<String,dynamic> record){
  for(final row in _rows){row.dispose();}
  _rows.clear();
  final savedRows=record['rows'] is List?List<Map<String,dynamic>>.from(record['rows'] as List):<Map<String,dynamic>>[];
  for(final saved in savedRows){final row=_BillRow();row.item.text=saved['item']?.toString()??'';row.qty.text=saved['qty']?.toString()??'1';row.price.text=saved['price']?.toString()??'0';row.unit=saved['unit']?.toString()??'piece';_watch(row);_rows.add(row);}
  if(_rows.isEmpty){final row=_BillRow();_watch(row);_rows.add(row);}
  _name.text=record['name']?.toString()??'';_phone.text=record['phone']?.toString()??'';_mode=record['mode']=='list'?'list':'bill';_homeUse=record['homeUse']==true;_started=true;
  setState((){});
 }
 Future<void> _openHistory()async{
  await showModalBottomSheet<void>(
   context:context,isScrollControlled:true,showDragHandle:true,
   builder:(sheetContext)=>StatefulBuilder(builder:(sheetContext,setSheetState)=>SafeArea(
    child:SizedBox(height:MediaQuery.of(sheetContext).size.height*0.72,child:Column(children:[
     const Padding(padding:EdgeInsets.all(16),child:Text('सेव किए गए बिल / लिस्ट',style:TextStyle(fontSize:18,fontWeight:FontWeight.w900))),
     Expanded(child:_history.isEmpty
      ?const Center(child:Text('अभी कोई बिल या लिस्ट सेव नहीं है।'))
      :ListView.builder(itemCount:_history.length,itemBuilder:(context,index){
       final record=_history[index];
       final rows=record['rows'] is List?(record['rows'] as List).length:0;
       final created=DateTime.tryParse(record['createdAt']?.toString()??'');
       final title=record['name']?.toString().isNotEmpty==true?record['name'].toString():'बिना नाम का दस्तावेज़';
       return ListTile(
        leading:Icon(record['mode']=='list'?Icons.shopping_bag_outlined:Icons.receipt_long),
        title:Text(title),
        subtitle:Text('${record['mode']=='list'?'सामान लिस्ट':'बिल'} • $rows सामान • ${created==null?'तारीख उपलब्ध नहीं':created.toLocal().toString().substring(0,16)}'),
        onTap:(){_loadSavedRecord(record);Navigator.pop(sheetContext);},
        trailing:IconButton(tooltip:'हटाएँ',icon:const Icon(Icons.delete_outline),onPressed:()async{
         _history.removeAt(index);await _persistHistory();if(mounted)setState((){});setSheetState((){});
        }),
       );
      })),
    ])),
   )),
  );
 }
 void _watch(_BillRow r){r.item.addListener(_refresh);r.qty.addListener(_refresh);r.price.addListener(_refresh);}
 void _refresh(){if(mounted)setState((){});}
 @override void dispose(){_name.dispose();_phone.dispose();for(final r in _rows){r.dispose();}super.dispose();}
 double _qty(_BillRow r)=>double.tryParse(r.qty.text.trim())??0;
 double _price(_BillRow r)=>double.tryParse(r.price.text.trim())??0;
 double _lineTotal(_BillRow r)=>calculateBillLineTotal(_qty(r),_price(r));
 String? _validateRows(){if(_validRows.isEmpty)return 'कम से कम एक सामान का नाम भरें।';for(var i=0;i<_rows.length;i++){final r=_rows[i];if(r.item.text.trim().isEmpty)continue;final q=double.tryParse(r.qty.text.trim());if(q==null||!q.isFinite||q<=0)return 'सामान ${i+1} की मात्रा शून्य से अधिक भरें।';final raw=r.price.text.trim();if(raw.isNotEmpty){final p=double.tryParse(raw);if(p==null||!p.isFinite||p<0)return 'सामान ${i+1} की कीमत सही भरें।';}if(_mode=='bill'&&raw.isEmpty)return 'बिल में सामान ${i+1} की कीमत भरें।';}return null;}
 double get _total=>calculateBillTotal(_rows.where((r)=>r.item.text.trim().isNotEmpty).map(_lineTotal));
 String _qtyText(_BillRow r){final v=double.tryParse(r.qty.text.trim())??0;return v==v.roundToDouble()?v.toInt().toString():v.toString();}
 String _phoneForWhatsApp(){var p=_phone.text.replaceAll(RegExp(r'[^0-9]'),'');if(p.length==10)p='91$p';if(p.startsWith('0')&&p.length==11)p='91${p.substring(1)}';return p;}
 void _addRow(){final r=_BillRow();_watch(r);setState(()=>_rows.add(r));}
 void _removeRow(int i){if(_rows.length==1)return;setState(()=>_rows.removeAt(i).dispose());}
 List<_BillRow> get _validRows=>_rows.where((r)=>r.item.text.trim().isNotEmpty).toList();
 String _message(){
  final b=StringBuffer();b.writeln(_mode=='bill'?'*बिल*':'*सामान मंगवाने की लिस्ट*');if(_name.text.trim().isNotEmpty)b.writeln('ग्राहक / दुकान: ${_name.text.trim()}');b.writeln('WhatsApp: ${_phone.text.trim()}');b.writeln('--------------------');
  var i=0;for(final r in _validRows){i++;final q=_qtyText(r);final unit=_units[r.unit]??r.unit;final rate=double.tryParse(r.price.text.trim())??0;b.writeln('$i. ${r.item.text.trim()} — $q $unit${_mode=='bill'?' × ₹${rate.toStringAsFixed(2)} = ₹${_lineTotal(r).toStringAsFixed(2)}':''}');}
  if(_mode=='bill')b.writeln('कुल राशि: *₹${_total.toStringAsFixed(2)}*');b.writeln('धन्यवाद');return b.toString();
 }
 Future<Uint8List> _buildPdf()async{
  final regular=await PdfGoogleFonts.notoSansDevanagariRegular();
  final bold=await PdfGoogleFonts.notoSansDevanagariBold();
  final doc=pw.Document();
  doc.addPage(pw.MultiPage(
   theme:pw.ThemeData.withFont(base:regular,bold:bold),
   pageFormat:PdfPageFormat.a4,
   build:(context)=>[
    pw.Center(child:pw.Text(_mode=='bill'?'बिल / रसीद':'सामान मंगवाने की लिस्ट',style:pw.TextStyle(fontSize:20,fontWeight:pw.FontWeight.bold))),
    pw.SizedBox(height:14),
    if(_name.text.trim().isNotEmpty)pw.Text('ग्राहक / दुकान: ${_name.text.trim()}'),
    pw.Text('WhatsApp: ${_phone.text.trim()}'),
    pw.Text('दिनांक: ${DateTime.now().toLocal().toString().substring(0,16)}'),
    pw.Divider(),
    ..._validRows.asMap().entries.map((entry){
     final r=entry.value;final qty='${_qtyText(r)} ${_units[r.unit]??r.unit}';
     return pw.Padding(padding:const pw.EdgeInsets.symmetric(vertical:6),child:pw.Row(children:[
      pw.Expanded(child:pw.Text('${entry.key+1}. ${r.item.text.trim()}')),
      pw.SizedBox(width:105,child:pw.Text(qty,textAlign:pw.TextAlign.right)),
      if(_mode=='bill')pw.SizedBox(width:90,child:pw.Text('₹${(double.tryParse(r.price.text.trim())??0).toStringAsFixed(2)} × ${_qtyText(r)} = ₹${_lineTotal(r).toStringAsFixed(2)}',textAlign:pw.TextAlign.right))
     ]));
    }),
    pw.Divider(),
    if(_mode=='bill')pw.Align(alignment:pw.Alignment.centerRight,child:pw.Text('कुल राशि: ₹${_total.toStringAsFixed(2)}',style:pw.TextStyle(fontSize:16,fontWeight:pw.FontWeight.bold))),
    pw.SizedBox(height:18),
    pw.Text('Bharat Saathi',style:pw.TextStyle(fontWeight:pw.FontWeight.bold))
   ],
  ));
  return doc.save();
 }
 Future<void> _sharePdf()async{
  final validation=_validateRows();if(validation!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(validation)));return;}
  setState(()=>_pdfBusy=true);
  try{
   final bytes=await _buildPdf();
   final safeName=_name.text.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'),'_');
   final fileName='${_mode=='bill'?'BharatSaathi_Bill':'BharatSaathi_List'}_${safeName.isEmpty?'document':safeName}.pdf';
   await Share.shareXFiles([XFile.fromData(bytes,name:fileName,mimeType:'application/pdf')],text:_mode=='bill'?'बिल की PDF रसीद':'सामान की लिस्ट की PDF');
  }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('PDF नहीं बन पाया: $e')));}
  finally{if(mounted)setState(()=>_pdfBusy=false);}
 }
 Future<void> _printPdf()async{
  final validation=_validateRows();if(validation!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(validation)));return;}
  setState(()=>_pdfBusy=true);
  try{final bytes=await _buildPdf();await Printing.layoutPdf(onLayout:(_)=>bytes);}
  catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('PDF प्रिंट नहीं हो पाया: $e')));}
  finally{if(mounted)setState(()=>_pdfBusy=false);}
 }
 Future<void> _sendWhatsApp()async{
  final validation=_validateRows();if(validation!=null){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(validation)));return;}
  final phone=_phoneForWhatsApp();if(!RegExp(r'^(91)?[6-9][0-9]{9}$').hasMatch(phone)){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('भारत का सही 10 अंकों का WhatsApp नंबर दर्ज करें।')));return;}
  final uri=Uri.parse('https://wa.me/$phone?text=${Uri.encodeComponent(_message())}');
  if(!await launchUrl(uri,mode:LaunchMode.externalApplication)&&mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('WhatsApp नहीं खुल पाया।')));}
 }
 @override Widget build(BuildContext context){
  return Scaffold(appBar:AppBar(title:const Text('बिल / सामान लिस्ट')),body:!_started?ListView(padding:const EdgeInsets.all(18),children:[
   const Text('किस तरह इस्तेमाल करना है?',style:TextStyle(fontSize:18,fontWeight:FontWeight.w900)),
   const SizedBox(height:8),OutlinedButton.icon(onPressed:_openHistory,icon:const Icon(Icons.history),label:const Text('सेव किए गए बिल / लिस्ट खोलें')),
   const SizedBox(height:12),Wrap(spacing:10,children:[ChoiceChip(label:const Text('दुकानदार'),selected:!_homeUse,onSelected:(_)=>setState(()=>_homeUse=false)),ChoiceChip(label:const Text('घर के लिए'),selected:_homeUse,onSelected:(_)=>setState((){_homeUse=true;_mode='list';}))]),
   const SizedBox(height:14),if(!_homeUse)TextField(controller:_name,decoration:const InputDecoration(labelText:'ग्राहक / दुकान का नाम',border:OutlineInputBorder())),
   if(!_homeUse)const SizedBox(height:12),TextField(controller:_phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'WhatsApp मोबाइल नंबर',hintText:'10 अंकों का नंबर',border:OutlineInputBorder())),
   const SizedBox(height:18),FilledButton(onPressed:(){if((!_homeUse&&_name.text.trim().isEmpty)||!RegExp(r'^(91)?[6-9][0-9]{9}$').hasMatch(_phoneForWhatsApp())){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('सही जानकारी और भारत का 10 अंकों का WhatsApp नंबर भरें।')));return;}setState(()=>_started=true);},child:const Text('आगे बढ़ें'))
  ]):ListView(padding:const EdgeInsets.all(16),children:[
   Text(_name.text.trim().isNotEmpty?'दुकान / ग्राहक: ${_name.text.trim()}  •  WhatsApp: ${_phone.text.trim()}':'WhatsApp: ${_phone.text.trim()}',style:const TextStyle(fontWeight:FontWeight.w800)),
   Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:_openHistory,icon:const Icon(Icons.history),label:const Text('पुराने बिल'))),
   const SizedBox(height:12),if(!_homeUse)SegmentedButton<String>(segments:const [ButtonSegment(value:'bill',label:Text('बिल'),icon:Icon(Icons.receipt_long)),ButtonSegment(value:'list',label:Text('सामान लिस्ट'),icon:Icon(Icons.shopping_bag_outlined))],selected:{_mode},onSelectionChanged:(v)=>setState(()=>_mode=v.first)) else const Text('घर के लिए सामान लिस्ट',style:TextStyle(fontWeight:FontWeight.w900,color:Color(0xFF0D9488))),
   const SizedBox(height:8),
   Text(_mode=='bill'?'हर सामान की मात्रा और प्रति यूनिट कीमत भरें; कुल राशि अपने-आप निकलेगी।':'सामान का नाम, मात्रा और उसकी यूनिट चुनें। कीमत भरना जरूरी नहीं है।',style:TextStyle(color:muted,fontSize:12)),
   const SizedBox(height:8),
   ...List.generate(_rows.length,(i){final r=_rows[i];return Card(color:surfaceColor,child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[
    Row(children:[Expanded(child:Text('सामान ${i+1}',style:const TextStyle(fontWeight:FontWeight.w800))),IconButton(onPressed:()=>_removeRow(i),icon:const Icon(Icons.delete_outline))]),
    TextField(controller:r.item,decoration:const InputDecoration(labelText:'सामान का नाम',border:OutlineInputBorder())),
    const SizedBox(height:8),
    Row(children:[
     Expanded(flex:3,child:TextField(controller:r.qty,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'मात्रा (जैसे 200 या 2)',border:OutlineInputBorder()))),
     const SizedBox(width:8),
     Expanded(flex:2,child:DropdownButtonFormField<String>(isExpanded:true,initialValue:r.unit,decoration:const InputDecoration(labelText:'यूनिट',border:OutlineInputBorder()),items:_units.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v){if(v!=null)setState(()=>r.unit=v);})),
    ]),
    Padding(padding:const EdgeInsets.only(top:8),child:TextField(controller:r.price,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:_mode=='bill'?'प्रति यूनिट कीमत (₹)':'कीमत (वैकल्पिक ₹)',hintText:_mode=='bill'?'उदाहरण: 45':'खाली छोड़ सकते हैं',border:const OutlineInputBorder())))
   ])));}),
   OutlinedButton.icon(onPressed:_addRow,icon:const Icon(Icons.add),label:const Text('एक और सामान जोड़ें')),
   if(_mode=='bill')Padding(padding:const EdgeInsets.symmetric(vertical:14),child:Text('कुल राशि: ₹${_total.toStringAsFixed(2)}',textAlign:TextAlign.right,style:const TextStyle(fontSize:21,fontWeight:FontWeight.w900))),
   const SizedBox(height:8),FilledButton.icon(onPressed:_sendWhatsApp,icon:const Icon(Icons.chat),label:const Text('WhatsApp पर टेक्स्ट भेजें')),
   const SizedBox(height:8),OutlinedButton.icon(onPressed:()=>Share.share(_message()),icon:const Icon(Icons.share),label:const Text('टेक्स्ट लिस्ट शेयर करें')),
   const SizedBox(height:8),OutlinedButton.icon(onPressed:_pdfBusy?null:_sharePdf,icon:_pdfBusy?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.picture_as_pdf),label:Text(_pdfBusy?'PDF तैयार हो रहा है...':'PDF बनाएं / डाउनलोड या शेयर करें')),
   const SizedBox(height:8),FilledButton.icon(onPressed:_pdfBusy?null:_sharePdf,icon:const Icon(Icons.picture_as_pdf),label:const Text('PDF WhatsApp पर भेजें')),
   if(_mode=='bill')OutlinedButton.icon(onPressed:_pdfBusy?null:_printPdf,icon:const Icon(Icons.print_outlined),label:const Text('प्रिंट / PDF सेव करें')),
   const SizedBox(height:8),OutlinedButton.icon(onPressed:_saveCurrentToHistory,icon:const Icon(Icons.save_outlined),label:const Text('बिल / लिस्ट सेव करें')),
   const SizedBox(height:8),const Text('WhatsApp टेक्स्ट भेजने पर संदेश पहले से लिखा हुआ खुलेगा। PDF शेयर करने पर WhatsApp, Drive या उपलब्ध ऐप चुन सकते हैं। भेजने के लिए चुने हुए ऐप में Send दबाएँ।',style:TextStyle(fontSize:11,color:Colors.grey))
  ]));
 }
}
class _BillRow{
 final item=TextEditingController();final qty=TextEditingController(text:'1');final price=TextEditingController(text:'0');String unit='piece';
 void dispose(){item.dispose();qty.dispose();price.dispose();}
}
class KhataHubPage extends StatelessWidget{
 final List<Record> shop,personal;final VoidCallback onShop,onPersonal,onLinked;
 const KhataHubPage({super.key,required this.shop,required this.personal,required this.onShop,required this.onPersonal,required this.onLinked});
 double _sum(List<Record> a)=>a.fold<double>(0,(s,e)=>s+e.amount);
 @override Widget build(BuildContext context)=>ListView(padding:EdgeInsets.all(17),children:[heading('खाता बुक','दुकान और पर्सनल उधार'),_card('दुकानदार का खाता','ग्राहक को कितना उधार दिया और कितना वापस मिला','₹'+money(_sum(shop)),onShop),_card('पर्सनल उधार','दोस्तों और रिश्तेदारों का हिसाब','₹'+money(_sum(personal)),onPersonal),_card('ऐप वाले ग्राहक से जोड़ें','मोबाइल नंबर से साझा खाता लिंक करें','',onLinked),Text('यह डिजिटल खाता है; बैंक या UPI से अपने-आप पैसे नहीं कटते।',style:TextStyle(color:muted,fontSize:11))]);
 Widget _card(String a,String b,String c,VoidCallback f)=>Card(color:surfaceColor,child:ListTile(title:Text(a,style:TextStyle(color:navy,fontWeight:FontWeight.w900)),subtitle:Text(b),trailing:c.isEmpty?Icon(Icons.chevron_right):Text(c),onTap:f));
}
class LocalLedgerPage extends StatefulWidget{
 final String title;final List<Record> items;final List<KhataCustomer> customers;final bool personal;final Future<void> Function() onAddPerson;final Future<void> Function(String) onCreditForPerson,onPaymentForPerson,onGoods,onCorrection;final Future<void> Function(Record) onEditRecord;final Future<void> Function(String) onRenamePerson;final Future<void> Function(KhataCustomer) onEditCustomer,onDeleteCustomer,onReminder;
 const LocalLedgerPage({super.key,required this.title,required this.items,required this.customers,required this.personal,required this.onAddPerson,required this.onCreditForPerson,required this.onPaymentForPerson,required this.onGoods,required this.onCorrection,required this.onEditRecord,required this.onRenamePerson,required this.onEditCustomer,required this.onDeleteCustomer,required this.onReminder});
 @override State<LocalLedgerPage> createState()=>_LocalLedgerPageState();
}
class _LocalLedgerPageState extends State<LocalLedgerPage>{
 @override Widget build(BuildContext context){
  final names=<String>{...widget.customers.map((c)=>c.name),...widget.items.map((r)=>r.name)};final dueAll=widget.items.fold<double>(0,(sum,r)=>sum+r.amount);
  return Scaffold(bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:Text(widget.title)),body:ListView(padding:const EdgeInsets.all(16),children:[
   Text('कुल बकाया: ₹${money(dueAll)}',style:TextStyle(color:navy,fontWeight:FontWeight.w900,fontSize:21)),const SizedBox(height:12),
   SizedBox(width:double.infinity,child:OutlinedButton.icon(onPressed:()async{await widget.onAddPerson();if(mounted)setState((){});},icon:const Icon(Icons.person_add_alt_1),label:Text(widget.personal?'व्यक्ति जोड़ें':'ग्राहक जोड़ें'))),
   if(names.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Text('अभी कोई ग्राहक नहीं है। पहले नया ग्राहक जोड़ें।')),
   ...names.map((name){final customer=widget.customers.where((c)=>c.name.trim().toLowerCase()==name.trim().toLowerCase()).firstOrNull;final rows=widget.items.where((r)=>r.name.trim().toLowerCase()==name.trim().toLowerCase()).toList();final due=rows.fold<double>(0,(sum,r)=>sum+r.amount);
    return Card(color:surfaceColor,child:ListTile(leading:const CircleAvatar(child:Icon(Icons.person_outline)),title:Text(name,style:TextStyle(color:navy,fontWeight:FontWeight.w900)),subtitle:Text(customer?.phone.isNotEmpty==true?customer!.phone:'WhatsApp नंबर नहीं जोड़ा'),trailing:Row(mainAxisSize:MainAxisSize.min,children:[Text('₹${money(due)}',style:TextStyle(color:due>0?red:green,fontWeight:FontWeight.w900)),if(customer!=null)PopupMenuButton<String>(onSelected:(a)async{if(a=='edit'){await widget.onEditCustomer(customer);}else if(a=='delete'){await widget.onDeleteCustomer(customer);}else{await widget.onReminder(customer);}if(mounted)setState((){});},itemBuilder:(_)=>const[PopupMenuItem(value:'edit',child:Text('नाम / नंबर एडिट करें')),PopupMenuItem(value:'remind',child:Text('WhatsApp रिमाइंडर')),PopupMenuItem(value:'delete',child:Text('प्रोफाइल हटाएँ'))])]),onTap:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>CustomerLedgerPage(name:name,items:widget.items,onCredit:()=>widget.onCreditForPerson(name),onPayment:()=>widget.onPaymentForPerson(name),onEditRecord:widget.onEditRecord,onGoods:widget.personal?null:()=>widget.onGoods(name),onCorrection:()=>widget.onCorrection(name),onReminder:customer==null?null:()=>widget.onReminder(customer))))));
   })
  ]));
 }
}
class CustomerLedgerPage extends StatefulWidget{
 final String name;final List<Record> items;final Future<void> Function() onCredit,onPayment;final Future<void> Function(Record) onEditRecord;final Future<void> Function()? onGoods,onCorrection,onReminder;
 const CustomerLedgerPage({super.key,required this.name,required this.items,required this.onCredit,required this.onPayment,required this.onEditRecord,this.onGoods,this.onCorrection,this.onReminder});
 @override State<CustomerLedgerPage> createState()=>_CustomerLedgerPageState();
}
class _CustomerLedgerPageState extends State<CustomerLedgerPage>{
 @override Widget build(BuildContext context){
  final allRecords=widget.items.where((r)=>r.name==widget.name).toList();
  final records=allRecords.where((r)=>r.amount!=0).toList()..sort((a,b)=>(b.createdAt??DateTime(2000)).compareTo(a.createdAt??DateTime(2000)));
  final due=allRecords.fold<double>(0,(sum,r)=>sum+r.amount);
  return Scaffold(bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:Text(widget.name)),body:ListView(padding:const EdgeInsets.all(16),children:[
   Card(color:surfaceColor,child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('कुल बकाया',style:TextStyle(color:muted)),Text('₹${money(due)}',style:TextStyle(color:navy,fontSize:26,fontWeight:FontWeight.w900)),
   ]))),
   Row(children:[
    Expanded(child:FilledButton.icon(onPressed:()async{await widget.onCredit();if(mounted)setState((){});},icon:const Icon(Icons.add),label:const Text('उधार जोड़ें'))),
    const SizedBox(width:8),
    Expanded(child:OutlinedButton.icon(onPressed:()async{await widget.onPayment();if(mounted)setState((){});},icon:const Icon(Icons.remove),label:const Text('पैसे घटाएँ'))),
   ]),
   const SizedBox(height:12),
   Wrap(spacing:8,runSpacing:8,children:[if(widget.onGoods!=null)OutlinedButton.icon(onPressed:widget.onGoods,icon:const Icon(Icons.inventory_2_outlined),label:const Text('सामान जोड़ें')),if(widget.onCorrection!=null)OutlinedButton.icon(onPressed:widget.onCorrection,icon:const Icon(Icons.edit_note),label:const Text('हिसाब सुधारें')),if(widget.onReminder!=null)OutlinedButton.icon(onPressed:widget.onReminder,icon:const Icon(Icons.chat_outlined),label:const Text('WhatsApp रिमाइंडर'))]),
   const SizedBox(height:12),
   if(records.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Text('इस ग्राहक का अभी कोई लेन-देन नहीं है।')),
   ...records.map((record)=>Card(color:surfaceColor,child:ListTile(
    title:Text(record.detail.isEmpty?'लेन-देन':record.detail),
    subtitle:Text(record.createdAt?.toLocal().toString().substring(0,16)??''),
    leading:Icon(record.amount<0?Icons.call_received:Icons.call_made,color:record.amount<0?green:red),
    trailing:Row(mainAxisSize:MainAxisSize.min,children:[
     Text('${record.amount<0?'−':'+'} ₹${money(record.amount.abs())}',style:TextStyle(fontWeight:FontWeight.w900,color:record.amount<0?green:red)),
     IconButton(tooltip:'एंट्री एडिट करें',onPressed:()=>widget.onEditRecord(record),icon:const Icon(Icons.edit_note)),
    ]),
   ))),
  ]));
 }
}
class ExpenseOnlyPage extends StatefulWidget{
 final List<Record> items;final Future<void> Function() onAdd;final Future<void> Function(Record) onEdit;
 const ExpenseOnlyPage({super.key,required this.items,required this.onAdd,required this.onEdit});
 @override State<ExpenseOnlyPage> createState()=>_ExpenseOnlyPageState();
}
class _ExpenseOnlyPageState extends State<ExpenseOnlyPage>{
 int selectedMonth=DateTime.now().month;
 int selectedYear=DateTime.now().year;
 static const months=['जनवरी','फरवरी','मार्च','अप्रैल','मई','जून','जुलाई','अगस्त','सितंबर','अक्टूबर','नवंबर','दिसंबर'];
 double _totalFor(int month)=>widget.items.where((e)=>e.createdAt!=null&&e.createdAt!.year==selectedYear&&e.createdAt!.month==month).fold<double>(0,(sum,e)=>sum+e.amount);
 @override Widget build(BuildContext context){
  final rows=widget.items.where((e)=>e.createdAt!=null&&e.createdAt!.year==selectedYear&&e.createdAt!.month==selectedMonth).toList();
  final total=rows.fold<double>(0,(sum,e)=>sum+e.amount);
  final years=widget.items.where((e)=>e.createdAt!=null).map((e)=>e.createdAt!.year).toSet()..add(DateTime.now().year);
  final sortedYears=years.toList()..sort((a,b)=>b.compareTo(a));
  return Scaffold(appBar:AppBar(title:const Text('महीने का खर्च')),body:ListView(padding:const EdgeInsets.all(16),children:[
   Row(children:[const Text('साल चुनें',style:TextStyle(fontWeight:FontWeight.w800)),const SizedBox(width:12),SizedBox(width:120,child:DropdownButton<int>(isExpanded:true,value:selectedYear,items:sortedYears.map((y)=>DropdownMenuItem(value:y,child:Text('$y'))).toList(),onChanged:(y){if(y!=null)setState(()=>selectedYear=y);}))]),
   FilledButton.icon(onPressed:()async{await widget.onAdd();if(mounted)setState((){});},icon:const Icon(Icons.add),label:const Text('खर्च जोड़ें')),
   const SizedBox(height:10),
   Container(padding:const EdgeInsets.all(15),decoration:BoxDecoration(color:navy,borderRadius:BorderRadius.circular(17)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${months[selectedMonth-1]} $selectedYear का खर्च',style:const TextStyle(color:Colors.white70)),Text('₹${money(total)}',style:const TextStyle(color:Colors.white,fontSize:25,fontWeight:FontWeight.w900))])),
   const SizedBox(height:14),const Text('महीने के अनुसार खर्च',style:TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
   ...List.generate(12,(i){final month=i+1;final amount=_totalFor(month);final active=selectedMonth==month;return Card(color:active?const Color(0xFFE9EDFF):surfaceColor,child:ListTile(onTap:()=>setState(()=>selectedMonth=month),title:Text(months[i],style:TextStyle(fontWeight:active?FontWeight.w900:FontWeight.w600,color:navy)),subtitle:Text('${widget.items.where((e)=>e.createdAt!=null&&e.createdAt!.year==selectedYear&&e.createdAt!.month==month).length} एंट्री'),trailing:Text('₹${money(amount)}',style:TextStyle(color:active?blue:navy,fontWeight:FontWeight.w900))));}),
   const SizedBox(height:10),Text('${months[selectedMonth-1]} की एंट्री',style:const TextStyle(fontSize:16,fontWeight:FontWeight.w900)),
   if(rows.isEmpty)const Padding(padding:EdgeInsets.all(18),child:Text('इस महीने कोई खर्च दर्ज नहीं है।')),
   ...rows.map((e)=>Card(color:surfaceColor,child:ListTile(title:Text(e.name,style:const TextStyle(fontWeight:FontWeight.w800)),subtitle:Text(e.detail),leading:const Icon(Icons.payments_outlined),trailing:Row(mainAxisSize:MainAxisSize.min,children:[Text('₹${money(e.amount)}',style:TextStyle(color:red,fontWeight:FontWeight.w900)),IconButton(tooltip:'एडिट करें',onPressed:()async{await widget.onEdit(e);if(mounted)setState((){});},icon:const Icon(Icons.edit_outlined))]))))
  ]));
 }
}
class LinkedKhataPage extends StatefulWidget{final bool supabaseAvailable;const LinkedKhataPage({super.key,required this.supabaseAvailable});@override State<LinkedKhataPage> createState()=>_LinkedKhataPageState();}
class _LinkedKhataPageState extends State<LinkedKhataPage>{
 List<Map<String,dynamic>> rows=[];bool busy=false;SupabaseClient get c=>Supabase.instance.client;
 @override void initState(){super.initState();load();}
 Future<void> load()async{final u=c.auth.currentUser;if(!widget.supabaseAvailable||u==null)return;setState(()=>busy=true);try{final a=await c.from('khata_links').select('id,retailer_id,customer_id,shop_name,retailer_name,customer_name,retailer_phone,customer_phone,status').eq('retailer_id',u.id);final b=await c.from('khata_links').select('id,retailer_id,customer_id,shop_name,retailer_name,customer_name,retailer_phone,customer_phone,status').eq('customer_id',u.id);final m=<String,Map<String,dynamic>>{};for(final e in [...a,...b]){m[e['id']]=Map<String,dynamic>.from(e);}if(mounted)setState(()=>rows=m.values.toList());}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}if(mounted)setState(()=>busy=false);}
 Future<void> request()async{final p=TextEditingController(),shop=TextEditingController(text:'मेरी दुकान');await showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(x)=>Padding(padding:EdgeInsets.fromLTRB(18,18,18,18+MediaQuery.of(x).viewInsets.bottom),child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:shop,decoration:const InputDecoration(labelText:'दुकान का नाम')),TextField(controller:p,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'ग्राहक का रजिस्टर्ड मोबाइल')),FilledButton(onPressed:()async{Navigator.pop(x);try{await c.rpc('request_khata_link',params:{'p_phone':p.text,'p_shop_name':shop.text});await load();}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}},child:const Text('लिंक अनुरोध भेजें'))])));}
 Future<void> respond(String id,bool ok)async{await c.rpc('respond_khata_link',params:{'p_link_id':id,'p_accept':ok});await load();}

 Future<void> addEntry(Map<String,dynamic> link,String type)async{
 final amount=TextEditingController(),note=TextEditingController();
 await showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(ctx)=>Padding(
  padding:EdgeInsets.fromLTRB(18,18,18,18+MediaQuery.of(ctx).viewInsets.bottom),
  child:Column(mainAxisSize:MainAxisSize.min,children:[
   TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'राशि (₹)')),
   TextField(controller:note,decoration:const InputDecoration(labelText:'विवरण')),
   FilledButton(onPressed:()async{
    final v=double.tryParse(amount.text);if(v==null||v<=0)return;
    Navigator.pop(ctx);
    try{await Supabase.instance.client.rpc('add_khata_transaction',params:{'p_link_id':link['id'],'p_type':type,'p_amount':v,'p_note':note.text});await load();}
    catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
   },child:const Text('सेव करें'))
  ])));
 }
 @override Widget build(BuildContext context){final u=c.auth.currentUser;if(!widget.supabaseAvailable||u==null)return Scaffold(bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:Text('लिंक किया हुआ खाता')),body:Center(child:Text('पहले ईमेल और पासवर्ड से लॉगिन करें।')));return Scaffold(bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:Text('लिंक किया हुआ खाता'),actions:[IconButton(onPressed:load,icon:Icon(Icons.refresh))]),body:ListView(padding:EdgeInsets.all(16),children:[Text('ग्राहक का रजिस्टर्ड मोबाइल नंबर डालें। ग्राहक की स्वीकृति के बाद दोनों तरफ एक ही खाता दिखेगा।'),FilledButton(onPressed:request,child:Text('ग्राहक को जोड़ें')),if(busy)LinearProgressIndicator(),...rows.map((r){final retailer=r['retailer_id']==u.id;final pending=r['status']=='pending';final name=retailer?(r['customer_name']??'ग्राहक'):(r['retailer_name']??'दुकानदार');return Card(color:surfaceColor,child:ListTile(title:Text(name.toString()),subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(r['status'].toString()),if(r['status']=='accepted')_LinkedDetails(link:r,retailer:retailer,onCredit:()=>addEntry(r,'credit'),onPayment:()=>addEntry(r,'payment'))]),trailing:pending&&!retailer?TextButton(onPressed:()=>respond(r['id'],true),child:Text('स्वीकार करें')):null));})]));}
}
class Chart extends StatelessWidget {
  const Chart({super.key});

  @override
  Widget build(BuildContext context) {
    const values = [0.42, 0.68, 0.50, 0.88, 0.62, 1.0, 0.76];
    const days = ['सोम', 'मंगल', 'बुध', 'गुरु', 'शुक्र', 'शनि', 'रवि'];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(18)),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('₹24,860', style: TextStyle(color: navy, fontSize: 20, fontWeight: FontWeight.w900)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(color: const Color(0xFFE8F5EE), borderRadius: BorderRadius.circular(20)),
                child: Text('+12.8%', style: TextStyle(color: green, fontSize: 10, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 90,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(7, (i) {
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: 19,
                              height: 70 * values[i],
                              decoration: BoxDecoration(
                                color: i == 5 ? gold : Color(0xFFDCE5EF),
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(days[i], style: TextStyle(fontSize: 9, color: muted)),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}
Widget mini(String a,String b,IconData i)=>Row(children:[Icon(i,color:gold,size:14),SizedBox(width:4),Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(a,style:TextStyle(color:Colors.white60,fontSize:9)),Text(b,style:TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w800))])]);
Widget metric(String a,String b,IconData i,Color c)=>Container(padding:EdgeInsets.all(13),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[Expanded(child:Text(a,style:TextStyle(color:muted,fontSize:10))),Icon(i,color:c,size:18)]),SizedBox(height:7),FittedBox(alignment:Alignment.centerLeft,child:Text(b,style:TextStyle(color:navy,fontSize:18,fontWeight:FontWeight.w900)))]));
Widget section(String a,String b)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(a,style:TextStyle(color:navy,fontSize:16,fontWeight:FontWeight.w900)),Text(b,style:TextStyle(color:muted,fontSize:10))]);
Widget quick(String a,IconData i,Color bgc,Color fg,VoidCallback f)=>InkWell(onTap:f,borderRadius:BorderRadius.circular(16),child:Container(padding:EdgeInsets.symmetric(vertical:14,horizontal:3),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(16)),child:Column(children:[Container(width:42,height:42,decoration:BoxDecoration(color:bgc,borderRadius:BorderRadius.circular(13)),child:Icon(i,color:fg)),SizedBox(height:8),Text(a,style:TextStyle(color:navy,fontSize:10,fontWeight:FontWeight.w800))])));
Widget activity(Record r)=>Container(margin:EdgeInsets.only(top:7),padding:EdgeInsets.all(12),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(14)),child:Row(children:[CircleAvatar(backgroundColor:Color(0xFFEAF0F6),child:Icon(r.icon,color:blue,size:18)),SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(r.name,style:TextStyle(color:navy,fontWeight:FontWeight.w800,fontSize:12)),Text(r.detail,style:TextStyle(color:muted,fontSize:10))])),Text('₹${money(r.amount)}',style:TextStyle(color:green,fontWeight:FontWeight.w900,fontSize:12))]));
class PersonalFinancePage extends StatelessWidget{
 final List<Record> items;final double budget;final String budgetName;final VoidCallback onSetBudget,onIncome,onExpense;
 const PersonalFinancePage({super.key,required this.items,required this.budget,required this.budgetName,required this.onSetBudget,required this.onIncome,required this.onExpense});
 @override Widget build(BuildContext context){
 final income=items.where((e)=>e.amount>0).fold<double>(0,(s,e)=>s+e.amount);
 final now=DateTime.now();final spent=items.where((e){final d=e.createdAt;return e.amount<0&&d!=null&&d.year==now.year&&d.month==now.month;}).fold<double>(0,(s,e)=>s+e.amount.abs());
 return ListView(padding:const EdgeInsets.all(17),children:[
 heading('पर्सनल फाइनेंस','अपनी आय और मासिक खर्च का हिसाब रखें'),const SizedBox(height:14),
 Container(padding:EdgeInsets.all(18),decoration:BoxDecoration(color:navy,borderRadius:BorderRadius.circular(18)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 const Text('कुल बचत / शेष',style:TextStyle(color:Colors.white70,fontSize:11)),
 Text('₹${money(income-spent)}',style:const TextStyle(color:Colors.white,fontSize:28,fontWeight:FontWeight.w900)),
 const SizedBox(height:12),Row(children:[Expanded(child:mini('कुल आय','₹${money(income)}',Icons.trending_up)),Expanded(child:mini('कुल खर्च','₹${money(spent)}',Icons.payments_outlined))])
 ])),const SizedBox(height:14),
 Row(children:[Expanded(child:FilledButton.icon(onPressed:onIncome,icon:Icon(Icons.add),label:Text('आय जोड़ें'),style:FilledButton.styleFrom(backgroundColor:green))),SizedBox(width:9),Expanded(child:FilledButton.icon(onPressed:onExpense,icon:Icon(Icons.remove),label:Text('खर्च जोड़ें'),style:FilledButton.styleFrom(backgroundColor:red)))]),
 SizedBox(height:20),section('मासिक खर्च सीमा',budgetName),SizedBox(height:8),Container(padding:EdgeInsets.all(14),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(15)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[Text(budget>0?'₹${money(spent)} / ₹${money(budget)}':'सीमा तय नहीं है',style:TextStyle(color:navy,fontWeight:FontWeight.w800)),TextButton(onPressed:onSetBudget,child:Text(budget>0?'बदलें':'सेट करें'))]),if(budget>0)LinearProgressIndicator(value:(spent/budget).clamp(0.0,1.0).toDouble(),backgroundColor:bg,color:spent>budget?red:green),if(budget>0)Padding(padding:EdgeInsets.only(top:7),child:Text(spent>budget?'खर्च तय सीमा से अधिक है।':'सीमा में शेष ₹${money((budget-spent).clamp(0.0,double.infinity))}',style:TextStyle(color:spent>budget?red:muted,fontSize:11)))])),SizedBox(height:20),section('लेन-देन','इस डिवाइस पर सेव रिकॉर्ड'),
 if(items.isEmpty)Padding(padding:EdgeInsets.symmetric(vertical:24),child:Center(child:Text('अभी कोई व्यक्तिगत लेन-देन नहीं है।',style:TextStyle(color:muted))))
 else ...items.map((e)=>Container(margin:EdgeInsets.only(top:8),padding:EdgeInsets.all(13),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(14)),child:Row(children:[CircleAvatar(backgroundColor:e.amount>=0?Color(0xFFE3F4EC):Color(0xFFFFE8E8),child:Icon(e.icon,color:e.amount>=0?green:red)),SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(e.name,style:TextStyle(color:navy,fontWeight:FontWeight.w800,fontSize:12)),Text(e.detail,style:TextStyle(color:muted,fontSize:10))])),Text('${e.amount>=0?'+':'−'} ₹${money(e.amount.abs())}',style:TextStyle(color:e.amount>=0?green:red,fontWeight:FontWeight.w900))])))
 ]);
 }
}
class KhataPage extends StatelessWidget {
  final List<Record> items;final VoidCallback onPayment;
  const KhataPage({super.key, required this.items,required this.onPayment});

  @override
  Widget build(BuildContext context) {
    final due = items.fold<double>(0, (sum, entry) => sum + entry.amount);
    return ListView(
      padding: const EdgeInsets.all(17),
      children: [
        heading('ग्राहक खाता', 'उधार और भुगतान का हिसाब'),
        const SizedBox(height: 15),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: navy, borderRadius: BorderRadius.circular(18)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('कुल ग्राहक बकाया', style: TextStyle(color: Colors.white70, fontSize: 11)),
              Text('₹${money(due)}', style: const TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w900)),
            ],
          ),
        ),
        SizedBox(width:double.infinity,child:FilledButton.icon(onPressed:onPayment,icon:Icon(Icons.payments_outlined),label:Text('ग्राहक से भुगतान दर्ज करें'),style:FilledButton.styleFrom(backgroundColor:green))),
        const SizedBox(height:8),
        ...items.map((entry) {
          return Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(color:surfaceColor, borderRadius: BorderRadius.circular(14)),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: const Color(0xFFEAF0F6),
                  child: Text(entry.name[0], style: TextStyle(color: navy, fontWeight: FontWeight.w800)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.name, style: TextStyle(color: navy, fontWeight: FontWeight.w800, fontSize: 12)),
                      Text(entry.detail, style: TextStyle(color: muted, fontSize: 10)),
                    ],
                  ),
                ),
                Text(
                  '${entry.amount < 0 ? '−' : '+'} ₹${money(entry.amount.abs())}',
                  style: TextStyle(color: entry.amount < 0 ? green : red, fontWeight: FontWeight.w900, fontSize: 12),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}
String _normalizeIndianMobile(String value){var digits=value.replaceAll(RegExp(r'[^0-9]'),'');if(digits.length==12&&digits.startsWith('91'))digits=digits.substring(2);if(digits.length==11&&digits.startsWith('0'))digits=digits.substring(1);return digits;}
String _uuidV4(){final random=Random.secure();final bytes=List<int>.generate(16,(_)=>random.nextInt(256));bytes[6]=(bytes[6]&0x0f)|0x40;bytes[8]=(bytes[8]&0x3f)|0x80;final h=bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';}
Future<void> _ensureProfileAndAccountsForSignedInUser(SupabaseClient client)async{
 try{
  final user=client.auth.currentUser;if(user==null)return;
  final metadata=user.userMetadata??<String,dynamic>{};
  final name=(metadata['full_name']??metadata['name']??(user.email??'Bharat Saathi').split('@').first).toString();
  final phone=_normalizeIndianMobile((metadata['phone']??'').toString());
  await client.from('profiles').upsert({'id':user.id,'full_name':name,'phone':phone,'preferred_language':'hi'});
  final existing=await client.from('accounts').select('id,account_type').eq('created_by',user.id);
  final types=<String>{for(final row in existing)(row['account_type'] as String)};
  for(final type in ['personal','retailer']){
   if(types.contains(type))continue;
   final id=_uuidV4();
   await client.from('accounts').insert({'id':id,'account_type':type,'display_name':type=='personal'?'व्यक्तिगत खाता':'मेरा रिटेल स्टोर','currency_code':'INR','created_by':user.id});
   await client.from('account_members').insert({'account_id':id,'user_id':user.id,'role':'owner'});
  }
 }catch(_){}
}
class AuthPage extends StatefulWidget{final bool supabaseAvailable;const AuthPage({super.key,required this.supabaseAvailable});@override State<AuthPage> createState()=>_AuthPageState();}
class _AuthPageState extends State<AuthPage>{
 final email=TextEditingController(),password=TextEditingController(),fullName=TextEditingController(),phone=TextEditingController();bool signUp=false,busy=false,showPassword=false,acceptedLegalTerms=false;String? notice;bool errorNotice=false;
 SupabaseClient get client=>Supabase.instance.client;
 void message(String text,{bool error=false}){if(!mounted)return;setState((){notice=text;errorNotice=error;});}
 Future<void> _ensureProfileAndAccounts({String? nameOverride,String? mobileOverride})async{
 final user=client.auth.currentUser;if(user==null)throw const AuthException('लॉगिन सत्र उपलब्ध नहीं है');
 final enteredName=nameOverride?.trim()??'';
 final name=enteredName.isNotEmpty?enteredName:(user.email??'Bharat Saathi').split('@').first;
 final mobile=_normalizeIndianMobile(mobileOverride??(user.userMetadata?['phone'] as String? ?? ''));
  await client.from('profiles').upsert({'id':user.id,'full_name':name,'phone':mobile,'preferred_language':'hi'});
 final existing=await client.from('accounts').select('id,account_type').eq('created_by',user.id);
 final types=<String>{for(final row in existing)(row['account_type'] as String)};
 for(final type in ['personal','retailer']){
 if(types.contains(type))continue;
 final id=_uuidV4();
 await client.from('accounts').insert({'id':id,'account_type':type,'display_name':type=='personal'?'व्यक्तिगत खाता':'मेरा रिटेल स्टोर','currency_code':'INR','created_by':user.id});
 await client.from('account_members').insert({'account_id':id,'user_id':user.id,'role':'owner'});
 }
 }
 Future<void> submit()async{
 if(!widget.supabaseAvailable){message('लॉगिन सेवा उपलब्ध नहीं है। इंटरनेट कनेक्शन जाँचें।',error:true);return;}
 final mobile=_normalizeIndianMobile(phone.text.trim());
 final mail=email.text.trim();
 final enteredName=fullName.text.trim();
 final validMobile=RegExp(r'^[6-9][0-9]{9}$').hasMatch(mobile);
 if(signUp&&!acceptedLegalTerms){message('रजिस्ट्रेशन जारी रखने के लिए Privacy Policy और Terms & Conditions से सहमति दें।',error:true);return;}
 if(password.text.length<8||!validMobile||(signUp&&(!mail.contains('@')||fullName.text.trim().isEmpty))){
  message(signUp?'नाम, सही ईमेल, 10 अंकों का मोबाइल और कम-से-कम 8 अक्षर का पासवर्ड भरें।':'10 अंकों का सही मोबाइल नंबर और कम-से-कम 8 अक्षर का पासवर्ड भरें।',error:true);return;
 }
 setState(()=>busy=true);
 var returnToHome=false;
 try{
  if(signUp){
   final response=await client.auth.signUp(
    email:mail,password:password.text,
    data:{'full_name':enteredName,'phone':mobile,'accepted_terms':true,'terms_version':termsVersion,'terms_accepted_at':DateTime.now().toUtc().toIso8601String()},
    emailRedirectTo:'bharatsaathi://login-callback'
   );
   if(response.session==null){if(mounted)setState(()=>signUp=false);message('रजिस्ट्रेशन हो गया। ईमेल पर आए लिंक से अकाउंट कन्फर्म करें। उसके बाद मोबाइल नंबर और पासवर्ड से लॉगिन करें।');}
   else{await _ensureProfileAndAccounts(nameOverride:enteredName,mobileOverride:mobile);try{await LiveLocationTracker.instance.resumeIfEnabled(client);}catch(_){}returnToHome=true;}
  }else{
   final response=await client.functions.invoke('phone-password-login',body:{'phone':mobile,'password':password.text});
   final payload=response.data;
   if(response.status!=200||payload is! Map||payload['refresh_token'] is! String){
    final serverMessage=payload is Map?payload['error']?.toString():null;
    throw AuthException(serverMessage??'मोबाइल नंबर या पासवर्ड गलत है, या ईमेल सत्यापन बाकी है।');
   }
   await client.auth.setSession(payload['refresh_token'] as String);
   await _ensureProfileAndAccounts(mobileOverride:mobile);
   try{await LiveLocationTracker.instance.resumeIfEnabled(client);}catch(_){}
   returnToHome=true;
  }
 }on AuthException catch(e){message(e.message,error:true);}
 on PostgrestException catch(e){message(e.message.contains('profiles_phone_normalized_unique')?'यह मोबाइल नंबर किसी दूसरे अकाउंट से जुड़ा हुआ है। दूसरा नंबर इस्तेमाल करें।':'डेटाबेस सेटअप त्रुटि: ${e.message}',error:true);}
 catch(e){
  final detail=e.toString().toLowerCase();
  message(detail.contains('401')||detail.contains('invalid login')||detail.contains('unauthorized')?'मोबाइल नंबर या पासवर्ड गलत है, या ईमेल सत्यापन बाकी है।':'कनेक्शन या अकाउंट सेटअप पूरा नहीं हुआ। दोबारा प्रयास करें।',error:true);
 }
 if(mounted)setState(()=>busy=false);
 if(returnToHome&&mounted){homeTabRequest.value=homeTabRequest.value+1;Navigator.of(context).popUntil((route)=>route.isFirst);}
}
 Future<void> signInWithGoogle()async{
 if(!widget.supabaseAvailable){message('लॉगिन सेवा उपलब्ध नहीं है। इंटरनेट कनेक्शन जाँचें।',error:true);return;}
 setState(()=>busy=true);
 try{
  final launched=await client.auth.signInWithOAuth(
   OAuthProvider.google,
   redirectTo:'bharatsaathi://login-callback',
   authScreenLaunchMode:LaunchMode.externalApplication,
  );
  if(!launched)message('Google लॉगिन शुरू नहीं हो सका। दोबारा प्रयास करें।',error:true);
 }on AuthException catch(e){message(e.message,error:true);}
 catch(e){message('Google लॉगिन सेटअप अधूरा है। Supabase में Google Provider और Redirect URL जाँचें।',error:true);}
 if(mounted)setState(()=>busy=false);
}
 Future<void> resendVerification()async{
 if(!widget.supabaseAvailable){message('Supabase कनेक्शन उपलब्ध नहीं है।',error:true);return;}
 final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
  title:const Text('वेरिफिकेशन लिंक दोबारा भेजें'),
  content:TextField(controller:email,keyboardType:TextInputType.emailAddress,autocorrect:false,decoration:const InputDecoration(labelText:'रजिस्ट्रेशन वाला ईमेल')),
  actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('रद्द करें')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('लिंक भेजें'))]
 ));
 if(confirmed!=true)return;
 final mail=email.text.trim();
 if(!mail.contains('@')){message('रजिस्ट्रेशन वाला सही ईमेल भरें।',error:true);return;}
 setState(()=>busy=true);
 try{
  await client.auth.resend(
   type:OtpType.signup,
   email:mail,
   emailRedirectTo:'https://annukumar6280-glitch.github.io/Bharat-Saathi-/email-confirmed.html'
  );
  message('यदि इस ईमेल का रजिस्ट्रेशन अभी कन्फर्म नहीं हुआ है, तो नया लिंक भेजने का अनुरोध सफल हुआ। Inbox और Spam फ़ोल्डर देखें।');
 }on AuthException catch(e){message(e.message,error:true);}
 catch(_){message('वेरिफिकेशन ईमेल नहीं भेजा जा सका। ईमेल और Auth/SMTP सेटिंग जाँचें।',error:true);}
 if(mounted)setState(()=>busy=false);
}
 Future<void> resetPassword()async{
 if(!widget.supabaseAvailable){message('Supabase कनेक्शन उपलब्ध नहीं है।',error:true);return;}
 final resetEmail=TextEditingController();
 final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
  title:const Text('पासवर्ड रीसेट करें'),
  content:TextField(controller:resetEmail,keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'रजिस्ट्रेशन वाला ईमेल')),
  actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('रद्द करें')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('रीसेट ईमेल भेजें'))]
 ));
 if(confirmed!=true){resetEmail.dispose();return;}
 final resetMail=resetEmail.text.trim();resetEmail.dispose();
 if(!resetMail.contains('@')){message('पासवर्ड रीसेट के लिए सही रजिस्ट्रेशन ईमेल भरें।',error:true);return;}
 setState(()=>busy=true);
 try{await client.auth.resetPasswordForEmail(resetMail);message('पासवर्ड रीसेट ईमेल भेजने का अनुरोध सफल हुआ।');}
 on AuthException catch(e){message(e.message,error:true);}catch(_){message('रीसेट ईमेल नहीं भेजा जा सका। ईमेल और SMTP सेटिंग जाँचें।',error:true);}
 if(mounted)setState(()=>busy=false);
}
 Future<void> signOut()async{setState(()=>busy=true);try{try{await client.rpc('set_location_sharing',params:{'p_enabled':false});}catch(_){}await LiveLocationTracker.instance.stop();await client.auth.signOut();if(mounted)Navigator.of(context).popUntil((route)=>route.isFirst);}catch(_){message('लॉगआउट पूरा नहीं हुआ।',error:true);}if(mounted)setState(()=>busy=false);}
 @override void dispose(){email.dispose();password.dispose();fullName.dispose();phone.dispose();super.dispose();}
 @override Widget build(BuildContext context){
 final user=widget.supabaseAvailable?client.auth.currentUser:null;
 return Scaffold(bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:const Text('अकाउंट और सुरक्षा')),body:ListView(padding:const EdgeInsets.all(20),children:[
 Container(padding:EdgeInsets.all(18),decoration:BoxDecoration(color:navy,borderRadius:BorderRadius.circular(18)),child:const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Bharat Saathi अकाउंट',style:TextStyle(color:Colors.white,fontSize:20,fontWeight:FontWeight.w900)),SizedBox(height:6),Text('ईमेल से सुरक्षित लॉगिन। SMS OTP अभी Coming Soon है।',style:TextStyle(color:Colors.white70,fontSize:12))])),
 const SizedBox(height:18),
 if(!widget.supabaseAvailable)Text('अकाउंट सेवा से कनेक्शन उपलब्ध नहीं है। इंटरनेट कनेक्शन जाँचें।',style:TextStyle(color:red)),
 if(user!=null)...[
 Text('लॉगिन सफल',style:TextStyle(color:green,fontSize:18,fontWeight:FontWeight.w900)),SizedBox(height:6),Text(user.email??'',style:TextStyle(color:navy)),SizedBox(height:12),Text('आपके रिकॉर्ड पहले इस फोन में सुरक्षित सेव होते हैं। इंटरनेट उपलब्ध होने पर वे अपने-आप क्लाउड से सिंक होते हैं और दूसरे फोन पर लॉगिन करने पर वापस आ सकते हैं। इंटरनेट न होने पर सिंक बाद में दोबारा होगा।',style:TextStyle(color:muted,fontSize:12)),SizedBox(height:18),FilledButton(onPressed:busy?null:signOut,child:Text(busy?'कृपया प्रतीक्षा करें':'लॉगआउट करें'))
 ]else...[
 if(signUp)TextField(controller:fullName,decoration:const InputDecoration(labelText:'पूरा नाम',prefixIcon:Icon(Icons.person_outline))),
 if(signUp)const SizedBox(height:10),
 if(signUp)TextField(controller:email,keyboardType:TextInputType.emailAddress,autocorrect:false,decoration:const InputDecoration(labelText:'ईमेल आईडी (कन्फर्मेशन के लिए)',prefixIcon:Icon(Icons.email_outlined))),
 if(signUp)const SizedBox(height:10),
 TextField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'मोबाइल नंबर (10 अंक)',prefixIcon:Icon(Icons.phone_android),hintText:'जैसे 9876543210')),
 const SizedBox(height:10),
 TextField(controller:password,obscureText:!showPassword,decoration:InputDecoration(labelText:'पासवर्ड (कम-से-कम 8 अक्षर)',prefixIcon:const Icon(Icons.lock_outline),suffixIcon:IconButton(onPressed:()=>setState(()=>showPassword=!showPassword),icon:Icon(showPassword?Icons.visibility_off:Icons.visibility)))),
 if(signUp)Padding(padding:const EdgeInsets.only(top:8),child:Text('रजिस्ट्रेशन के बाद ईमेल पर आए लिंक से अकाउंट कन्फर्म करें। लॉगिन मोबाइल नंबर और पासवर्ड से होगा।',style:TextStyle(color:muted,fontSize:11))),
 if(signUp)Padding(padding:const EdgeInsets.only(top:4),child:Text('मोबाइल नंबर अभी SMS OTP से verify नहीं होता। केवल अपना नंबर दें। / This number is not verified by SMS OTP yet; enter only a number you own.',style:TextStyle(color:muted,fontSize:11))),
 if(signUp)Padding(padding:const EdgeInsets.only(top:10),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
  Checkbox(value:acceptedLegalTerms,onChanged:busy?null:(value)=>setState(()=>acceptedLegalTerms=value??false),materialTapTargetSize:MaterialTapTargetSize.shrinkWrap,visualDensity:VisualDensity.compact),
  Expanded(child:Padding(padding:const EdgeInsets.only(top:8),child:Wrap(crossAxisAlignment:WrapCrossAlignment.center,children:[
   const Text('मैंने पढ़ लिया है और सहमत हूँ: ',style:TextStyle(fontSize:11)),
   InkWell(onTap:()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>const PrivacyPolicyPage(english:true))),child:const Text('Privacy Policy',style:TextStyle(color:Color(0xFF2367B2),fontSize:11,decoration:TextDecoration.underline,fontWeight:FontWeight.w700))),
   const Text(' और ',style:TextStyle(fontSize:11)),
   InkWell(onTap:()=>launchUrl(Uri.parse(termsConditionsUrl),mode:LaunchMode.externalApplication),child:const Text('Terms & Conditions',style:TextStyle(color:Color(0xFF2367B2),fontSize:11,decoration:TextDecoration.underline,fontWeight:FontWeight.w700))),
   const Text('।',style:TextStyle(fontSize:11))
  ])))
 ])),
 SizedBox(height:16),FilledButton(onPressed:busy?null:submit,style:FilledButton.styleFrom(backgroundColor:navy,padding:EdgeInsets.all(15)),child:Text(busy?'कृपया प्रतीक्षा करें':signUp?'अकाउंट बनाएं':'मोबाइल नंबर से लॉगिन करें')),
 const SizedBox(height:10),
 OutlinedButton.icon(onPressed:busy?null:signInWithGoogle,icon:const Icon(Icons.account_circle_outlined),label:const Text('Google से जारी रखें'),style:OutlinedButton.styleFrom(padding:const EdgeInsets.symmetric(vertical:13),foregroundColor:navy,side:BorderSide(color:borderColor))),
 Padding(padding:const EdgeInsets.only(top:6),child:Row(children:[
  Expanded(child:OutlinedButton(onPressed:busy?null:()=>setState(()=>signUp=false),style:OutlinedButton.styleFrom(minimumSize:const Size(0,34),padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),visualDensity:VisualDensity.compact),child:Text('लॉगिन करें',style:TextStyle(fontSize:12,fontWeight:!signUp?FontWeight.w800:FontWeight.w500)))),
  const SizedBox(width:8),
  Expanded(child:OutlinedButton(onPressed:busy?null:()=>setState(()=>signUp=true),style:OutlinedButton.styleFrom(minimumSize:const Size(0,34),padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),visualDensity:VisualDensity.compact,side:BorderSide(color:signUp?blue:borderColor,width:signUp?1.5:1)),child:Text('रजिस्टर करें',style:TextStyle(fontSize:12,fontWeight:signUp?FontWeight.w800:FontWeight.w500))))
 ])),
 if(!signUp)TextButton(onPressed:busy?null:resendVerification,child:const Text('वेरिफिकेशन लिंक दोबारा भेजें')),
 if(!signUp)TextButton(onPressed:busy?null:resetPassword,child:const Text('पासवर्ड भूल गए? ईमेल से रीसेट करें'))
 ],
 if(notice!=null)Padding(padding:EdgeInsets.only(top:14),child:Text(notice!,style:TextStyle(color:errorNotice?red:green,fontSize:12,fontWeight:FontWeight.w700)))
 ]));
 }
}
class CloudBackupPage extends StatefulWidget{final bool supabaseAvailable;final Future<void> Function() onRestore;const CloudBackupPage({super.key,required this.supabaseAvailable,required this.onRestore});@override State<CloudBackupPage> createState()=>_CloudBackupPageState();}
class _CloudBackupPageState extends State<CloudBackupPage>{
 bool busy=false;String? notice;bool noticeError=false;SupabaseClient get client=>Supabase.instance.client;
 void showMessage(String text,{bool error=false}){if(mounted)setState((){notice=text;noticeError=error;});}
 Future<void> _login()async{await Navigator.push<void>(context,MaterialPageRoute<void>(builder:(_)=>AuthPage(supabaseAvailable:widget.supabaseAvailable)));if(mounted)setState(()=>notice=null);}
 Future<void> restore()async{
 if(!widget.supabaseAvailable){showMessage('Supabase कनेक्शन उपलब्ध नहीं है।',error:true);return;}
 final user=client.auth.currentUser;if(user==null){showMessage('पहले लॉगिन करें।',error:true);return;}
 setState(()=>busy=true);
 try{
 final row=await client.from('user_backups').select('payload,schema_version,updated_at').eq('user_id',user.id).maybeSingle();
 if(row==null){showMessage('इस अकाउंट का कोई क्लाउड बैकअप नहीं मिला।');}
 else if((row['schema_version'] as num?)?.toInt()!=1){showMessage('यह बैकअप इस ऐप संस्करण के अनुकूल नहीं है।',error:true);}
 else{
 if(!mounted)return;
 final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(title:const Text('क्लाउड बैकअप रीस्टोर करें?'),content:const Text('यह इस फोन के मौजूदा स्थानीय रिकॉर्ड को क्लाउड बैकअप से बदल देगा। रीस्टोर करने के बाद इस फोन के पुराने स्थानीय रिकॉर्ड वापस नहीं मिलेंगे।'),actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('रद्द करें')),FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('रीस्टोर करें'))]));
 if(confirmed==true){await LocalStore.write(user.id,jsonEncode(row['payload']));await widget.onRestore();showMessage('क्लाउड बैकअप इस डिवाइस पर रीस्टोर हो गया।');}
 }
 }on PostgrestException catch(e){showMessage('रीस्टोर त्रुटि: ${e.message}',error:true);}catch(_){showMessage('रीस्टोर पूरा नहीं हुआ। इंटरनेट और लॉगिन जाँचें।',error:true);}
 if(mounted)setState(()=>busy=false);
 }
 @override Widget build(BuildContext context){
 final user=widget.supabaseAvailable?client.auth.currentUser:null;
 return Scaffold(bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:const Text('डेटा बैकअप')),body:ListView(padding:const EdgeInsets.all(20),children:[
 Container(padding:EdgeInsets.all(18),decoration:BoxDecoration(color:navy,borderRadius:BorderRadius.circular(18)),child:const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('आपके रिकॉर्ड का सुरक्षित बैकअप',style:TextStyle(color:Colors.white,fontSize:18,fontWeight:FontWeight.w900)),SizedBox(height:7),Text('लॉगिन रहने पर आपके रिकॉर्ड अपने-आप क्लाउड में सिंक होते रहते हैं। इंटरनेट न होने पर रिकॉर्ड फोन में सुरक्षित रहते हैं; कनेक्शन लौटने पर ऐप चलते समय या दोबारा खोलने पर सिंक फिर शुरू होता है। ऐप पूरी तरह बंद रहने पर बैकग्राउंड सिंक की गारंटी नहीं है। जरूरत पड़ने पर आप क्लाउड से रिकॉर्ड रीस्टोर कर सकते हैं। यह अभी स्नैपशॉट सिंक है; एक ही अकाउंट को एक समय पर एक फोन पर इस्तेमाल करें। दो फोन पर एक साथ किए गए बदलाव अपने-आप मर्ज नहीं होते।',style:TextStyle(color:Colors.white70,fontSize:12))])),
 const SizedBox(height:18),
 if(!widget.supabaseAvailable)Text('Supabase कनेक्शन उपलब्ध नहीं है।',style:TextStyle(color:red))
 else if(user==null)...[Text('क्लाउड बैकअप के लिए पहले लॉगिन करें।',style:TextStyle(color:navy,fontWeight:FontWeight.w700)),SizedBox(height:10),FilledButton(onPressed:busy?null:_login,child:Text('लॉगिन करें'))]
 else ...[Text('लॉगिन अकाउंट: ${user.email??'ईमेल उपलब्ध नहीं'}',style:TextStyle(color:navy,fontWeight:FontWeight.w700)),SizedBox(height:14),OutlinedButton.icon(onPressed:busy?null:restore,icon:Icon(Icons.cloud_download_outlined),label:Text('क्लाउड बैकअप रीस्टोर करें'))],
 if(busy)const Padding(padding:EdgeInsets.all(18),child:Center(child:CircularProgressIndicator())),
 if(notice!=null)Padding(padding:EdgeInsets.only(top:14),child:Text(notice!,style:TextStyle(color:noticeError?red:green,fontSize:12,fontWeight:FontWeight.w700)))
 ]));
 }
}
class PrivacyPolicyPage extends StatelessWidget{
 final bool english;
 const PrivacyPolicyPage({super.key,this.english=false});
 static const List<List<String>> _hi=[
  ['1. यह नीति किस पर लागू है','यह नीति Bharat Saathi Android ऐप, अकाउंट, खाता बुक, बिल/सामान लिस्ट, AI क्रिएटिव टूल, AI Teacher Academy, रिमाइंडर, लाइव लोकेशन और स्वचालित क्लाउड सिंक पर लागू होती है। ऐप इस्तेमाल करने के लिए अकाउंट और लॉगिन आवश्यक है।'],
  ['2. ऐप में दर्ज और डिवाइस पर सेव डेटा','आप नाम, ईमेल, मोबाइल नंबर, व्यक्तिगत और दुकान के खाते, खर्च तथा सेवा रिकॉर्ड दर्ज कर सकते हैं। रिकॉर्ड पहले डिवाइस के स्थानीय SQLite डेटाबेस में सेव होते हैं। Family & Friends Live Location इस्तेमाल करने पर ऐप GPS लोकेशन और उसकी अपडेट का समय Supabase में सेव करता है। यह लोकेशन केवल उन Bharat Saathi सदस्यों को दिखाई देती है जिनके साथ आपने मोबाइल नंबर के माध्यम से कनेक्शन स्वीकार किया है और जिनके लिए लोकेशन शेयरिंग चालू है। दोनों सदस्य अपनी लोकेशन अलग-अलग बंद कर सकते हैं। सेव किए गए बिल/सामान लिस्ट, नोट्स और रिमाइंडर का डेटा डिवाइस पर अकाउंट के अनुसार अलग लोकल स्टोरेज में रखा जाता है। रिमाइंडर के लिए समय पर Android नोटिफिकेशन की अनुमति माँगी जाती है। ऐप वर्तमान लोकेशन रखता है, लोकेशन हिस्ट्री नहीं। बैकग्राउंड अपडेट के लिए Android लोकेशन और Foreground Service अनुमति जरूरी है; Force Stop, परमिशन हटाने, GPS/इंटरनेट बंद होने या बैटरी प्रतिबंध से अपडेट रुक सकते हैं।'],
  ['3. अकाउंट और लॉगिन जानकारी','रजिस्ट्रेशन में Supabase Auth ईमेल और पासवर्ड संभालता है। आपका नाम और 10 अंकों का मोबाइल नंबर प्रोफाइल से जुड़ता है। ईमेल कन्फर्म होने के बाद मोबाइल नंबर और पासवर्ड से लॉगिन होता है। मोबाइल नंबर अभी SMS OTP से सत्यापित नहीं होता। लॉगिन से पहले मोबाइल नंबर खोजने की सेवा ईमेल नहीं दिखाती; सफल लॉगिन के बाद अकाउंट ईमेल बैकअप स्क्रीन पर दिख सकता है। पासवर्ड ऐप में पढ़ने योग्य रूप में सेव नहीं होता।'],
  ['4. हर अकाउंट का अलग डेटा और ऑटोमैटिक क्लाउड सिंक','डिवाइस पर स्थानीय रिकॉर्ड लॉगिन किए हुए अकाउंट की अलग पहचान के अंतर्गत रखे जाते हैं। एक ही फोन पर अलग अकाउंट का स्थानीय डेटा अलग रहता है। लॉगिन रहने और इंटरनेट उपलब्ध होने पर ऐप रिकॉर्ड का स्नैपशॉट उसी अकाउंट के Supabase क्लाउड बैकअप में अपने-आप सिंक करता है। बदलाव के बाद सिंक शेड्यूल होता है; ऐप चलते समय समय-समय पर और दोबारा खुलने पर पुनः प्रयास होता है। ऑफलाइन रिकॉर्ड डिवाइस पर रहते हैं। ऐप पूरी तरह बंद रहने पर बैकग्राउंड सिंक की गारंटी नहीं है। उसी अकाउंट से दूसरे डिवाइस पर लॉगिन करके उपलब्ध बैकअप रीस्टोर किया जा सकता है। यह स्नैपशॉट बैकअप है, हर रिकॉर्ड का अलग सर्वर-लेजर सिंक नहीं। एक ही अकाउंट को एक समय पर एक फोन पर इस्तेमाल करें; अलग-अलग फोन पर एक साथ किए गए बदलाव अपने-आप मर्ज नहीं होते। पुराने संस्करण से अपडेट करने पर पुराने स्थानीय स्नैपशॉट को किसी अकाउंट में जोड़ने से पहले ऐप पुष्टि पूछता है। केवल सही पुराने अकाउंट की पुष्टि करने पर और तभी डेटा जोड़ा जाएगा जब उस अकाउंट में पहले से रिकॉर्ड न हों। मौजूदा रिकॉर्ड कभी ओवरराइट नहीं होंगे; इसलिए पहले उसी अकाउंट से लॉगिन करें जो पहले इस फोन पर इस्तेमाल होता था।'],
  ['5. लिंक्ड खाता जानकारी','लिंक्ड खाता इस्तेमाल करने पर संबंधित मोबाइल नंबर, दुकान/प्रदर्शन नाम, जुड़े खातों का संबंध और प्रतिभागियों द्वारा दर्ज उधारी/भुगतान तथा नोट Supabase में प्रोसेस होते हैं। यह जानकारी केवल संबंधित लिंक्ड खाते के सदस्यों को दिखाई जाती है।'],
  ['6. विज्ञापन और तकनीकी जानकारी','ऐप में Google Mobile Ads SDK का बैनर विज्ञापन घटक शामिल है। मौजूदा डेवलपमेंट बिल्ड में Google के टेस्ट विज्ञापन आईडी हैं। Google SDK IP पता, विज्ञापन/ऐप पहचानकर्ता, विज्ञापन इंटरैक्शन और डायग्नोस्टिक जानकारी प्रोसेस कर सकता है। वास्तविक प्रोसेसिंग SDK संस्करण और डिवाइस सेटिंग पर निर्भर करती है।'],
  ['7. डेटा का उपयोग और सेवा प्रदाता','जानकारी का उपयोग अकाउंट लॉगिन, खाता और बिल/लिस्ट रिकॉर्ड, रिमाइंडर, लाइव लोकेशन, क्लाउड बैकअप और AI सुविधाएँ देने के लिए होता है। AI Teacher में आपके सवाल और संबंधित पाठ-संदर्भ Supabase Edge Function के माध्यम से OpenAI या Gemini को भेजे जा सकते हैं। AI Poster/Video Maker में आपके दिए गए प्रॉम्प्ट और वैकल्पिक चुनी हुई फोटो AI सेवा प्रदाता को भेजी जा सकती है। AI Teacher में बोलकर सवाल पूछने पर माइक्रोफोन से आवाज़ Android के उपलब्ध Speech Recognition सेवा को दी जाती है ताकि उसे टेक्स्ट में बदला जा सके; यह टेक्स्ट AI जवाब के लिए Supabase और चुने गए AI प्रदाता तक जाता है। Bharat Saathi ऐप आवाज़ की रिकॉर्डिंग सेव नहीं करता; जवाब की आवाज़ डिवाइस के Text-to-Speech इंजन से बनती है। AI Teacher की वॉइस सीमा आपके सक्रिय प्लान के अनुसार Starter में 5 मिनट, Premium में 10 मिनट और Pro में 20 मिनट प्रतिदिन है; माइक दबाकर बोलने की अवधि ही गिनी जाती है, माइक छोड़ते ही टाइमर रुकता है और AI का बोला हुआ जवाब इस सीमा में नहीं गिना जाता। वॉइस उपयोग Supabase में प्रति अकाउंट दर्ज होता है। ऐप रुपये वाले वॉलेट का बैलेंस, लेन-देन, Reward Coins, रेफरल संबंध और AI Teacher सदस्यता की स्थिति/अवधि प्रोसेस करता है। 100 Reward Coins को ₹10 वॉलेट बैलेंस में बदला जा सकता है। AI फोटो जनरेशन की कीमत ₹6, 5 सेकंड वीडियो ₹50 और 10 सेकंड वीडियो ₹100 है; असफल वीडियो जनरेशन पर आरक्षित राशि वापस की जाती है। AI Poster/Video में आपका प्रॉम्प्ट और वैकल्पिक फोटो Fal AI को भेजे जाते हैं। AI API keys सर्वर पर रहती हैं, ऐप में नहीं। Supabase Auth, डेटाबेस और Edge Functions देता है; Google Mobile Ads विज्ञापन SDK देता है। हम व्यक्तिगत जानकारी बेचते नहीं हैं। AI टूल में पासवर्ड, OTP या अत्यधिक संवेदनशील निजी जानकारी न डालें।'],
  ['8. सुरक्षा, स्टोरेज और डेटा की अवधि','डिवाइस और सर्वर के बीच संचार HTTPS/TLS से होता है। स्थानीय रिकॉर्ड ऐप के निजी डिवाइस स्टोरेज में रहते हैं; डिवाइस बैकअप चालू होने पर Android सिस्टम बैकअप में भी ऐप का निजी डेटा शामिल हो सकता है, जिसकी गारंटी नहीं है। यह Supabase क्लाउड सिंक से अलग है। ऐप-स्तर पर SQLite डेटाबेस एन्क्रिप्शन अलग से लागू होने की पुष्टि नहीं है। ऐप डेटा साफ करने या ऐप हटाने से स्थानीय कॉपी मिट सकती है। क्लाउड रिकॉर्ड अकाउंट सक्रिय रहने या सेवा देने के लिए आवश्यक अवधि तक रखे जा सकते हैं। किसी ऑनलाइन सेवा में पूर्ण सुरक्षा की गारंटी नहीं दी जा सकती।'],
  ['9. अकाउंट हटाना और आपकी पसंद','ऐप में अभी अकाउंट हटाने का बटन उपलब्ध नहीं है। अकाउंट हटाने के लिए बाहरी अनुरोध पेज https://annukumar6280-glitch.github.io/Bharat-Saathi-/delete-account.html खोलें या सहायता WhatsApp पर संपर्क करें। अकाउंट का स्वामित्व सत्यापित करने के बाद अनुरोध की समीक्षा की जाएगी। दूसरे डिवाइस पर पहले से सेव स्थानीय कॉपी अपने-आप मिटने की गारंटी नहीं है। इंटरनेट न होने पर पहले से लॉगिन सत्र में स्थानीय रिकॉर्ड उपलब्ध हो सकते हैं; नया लॉगिन करने के लिए इंटरनेट आवश्यक है।'],
  ['10. बच्चों की गोपनीयता','Bharat Saathi सामान्य उत्पादकता, खाता और खर्च प्रबंधन ऐप है, बच्चों के लिए बनाया गया ऐप नहीं है। बच्चे की व्यक्तिगत जानकारी दर्ज न करें।'],
  ['11. नीति में बदलाव','ऐप की सुविधाओं, SDK या कानूनी आवश्यकताओं में बदलाव होने पर नीति अपडेट की जाएगी। प्रभावी तारीख इस पेज पर दिखाई जाएगी।'],
  ['12. संपर्क','गोपनीयता, डेटा या अकाउंट अनुरोध के लिए Bharat Saathi सहायता WhatsApp 916283398317 पर संपर्क करें। पासवर्ड या OTP कभी साझा न करें।']
 ];
 static const List<List<String>> _en=[
  ['1. Scope','This policy applies to the Bharat Saathi Android app, user accounts, Khata Book, Bill / Item List, AI creative tools, AI Teacher Academy, reminders, live location and automatic cloud synchronization. An account and sign-in are required to use the app.'],
  ['2. Information entered and stored on the device','You may provide your name, email address and mobile number, and enter personal or shop khata entries, linked-khata records, expenses and service records. Records are first saved in the device’s local SQLite database. If you use Family & Friends Live Location, the app collects GPS coordinates and update timestamps and stores the latest location in Supabase. It is visible only to Bharat Saathi users with whom you have accepted a phone-number connection and while your location sharing is enabled. Each member can stop sharing independently. Saved bills/item lists, notes and reminders are kept in account-specific local device storage. Android notification permission is requested for scheduled reminders. The app stores the current location, not a location history. Android location and foreground-service permissions are required for background updates; Force Stop, revoked permissions, disabled GPS/network or battery restrictions can interrupt updates.'],
  ['3. Account and login information','Supabase Auth handles email/password registration and Google sign-in. If you choose Google, Google shares the account details permitted by your consent, such as your email address and profile name, with Supabase Auth to create your session. Your name and optional 10-digit mobile number are associated with your Bharat Saathi profile. Email/password users can sign in using the credentials they registered. The app does not store your password in readable form.'],
  ['4. Account separation and automatic cloud sync','Local records are stored under the identity of the signed-in account, separately from other accounts on the same device. While signed in and connected to the internet, the app automatically synchronizes a snapshot to that account’s Supabase cloud-backup record. Sync is scheduled after changes and retried periodically while the app is running and when it resumes. Offline records remain on the device. Background sync is not guaranteed while the app is fully closed. The latest available snapshot can be restored on another device by signing in to the same account. This is snapshot backup, not row-by-row synchronization to a server-side accounting ledger. Use one device per account at a time; concurrent edits on different devices are not automatically merged. When upgrading from an older version, the app asks which account should receive the previous single local snapshot. It is assigned only after confirmation; sign in first with the account that previously used the phone and confirm only if it is the correct account.'],
  ['5. Linked khata information','If you use linked khata, the app processes relevant mobile numbers, shop/display names, account relationships and credit/payment entries and notes created by participants. This information is available only to the relevant linked-account members.'],
  ['6. Advertising and diagnostics','The app includes the Google Mobile Ads SDK banner-ad component. The current development build uses Google test ad identifiers. The SDK may process IP address, advertising or app-set identifiers, ad interactions and diagnostic information. Actual processing depends on SDK version and device settings.'],
  ['7. Uses and service providers','Information is used for account login, khata and bill/list records, reminders, live location, cloud backup and AI features. AI Teacher questions and relevant lesson context may be sent through a Supabase Edge Function to OpenAI or Gemini. Prompts and optional reference photos submitted to AI Poster/Video Maker may be sent to the selected AI provider. When you ask AI Teacher a question by voice, the microphone audio is sent to the Android speech-recognition service available on the device for conversion to text; that text is then sent through Supabase to the selected AI provider for an answer. The Bharat Saathi app does not store an audio recording; spoken answers are produced by the device’s Text-to-Speech engine. AI Teacher voice limits are 5 minutes per day on Starter, 10 minutes on Premium, and 20 minutes on Pro. Only the time while the user presses and holds the microphone is counted; the timer stops when the microphone is released, and spoken AI answers are excluded. Voice usage is recorded in Supabase per account. The app processes the INR wallet balance and transaction history, Reward Coin balance, referral relationship, and AI Teacher subscription status and period. 100 Reward Coins can be converted to ₹10 wallet balance. AI image generation costs ₹6, a 5-second video costs ₹50, and a 10-second video costs ₹100; a reserved charge is refunded if video generation fails. AI Poster/Video prompts and optional reference photos are sent to Fal AI. AI API keys are kept server-side, not in the app. Supabase provides authentication, database and Edge Functions; Google provides the mobile advertising SDK. We do not sell personal information. Do not enter passwords, OTPs or highly sensitive personal information into AI tools.'],
  ['8. Security, storage and retention','Data sent between the device and servers uses HTTPS/TLS. Local records are stored in the app’s private device storage. Android system backup may also include app-private data if device backup is enabled; this is controlled by Android/Google settings and is not guaranteed. It is separate from Supabase cloud sync. Separate app-level encryption of the SQLite database has not been implemented. Local data may be erased if you clear app data or uninstall the app. Cloud account data may be retained while your account is active or as needed to provide the service. No online service can guarantee absolute security.'],
  ['9. Account deletion and your choices','The app currently has no in-app account-deletion button. To request deletion, use the external request page at https://annukumar6280-glitch.github.io/Bharat-Saathi-/delete-account.html or contact support through WhatsApp. We review requests after verifying account ownership. Local copies already stored on other devices may not be erased automatically. An existing signed-in session may access local records offline; internet is required for a new sign-in.'],
  ['10. Children’s privacy','Bharat Saathi is a general productivity, khata and expense-management app and is not designed for children. Do not enter a child’s personal information.'],
  ['11. Policy changes','We may update this policy when app features, SDKs or legal requirements change. The effective date will be shown on this page.'],
  ['12. Contact','For privacy, data or account requests, contact Bharat Saathi support on WhatsApp: +91 6283398317. Never share your password or OTP.']
 ];
 @override Widget build(BuildContext context){
  final sections=english?_en:_hi;
  return Scaffold(appBar:AppBar(title:Text(english?'Privacy Policy':'प्राइवेसी पॉलिसी')),body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,28),children:[
   Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(color:navy,borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(english?'Bharat Saathi Privacy Policy':'भारत साथी – गोपनीयता नीति',style:const TextStyle(color:Colors.white,fontSize:21,fontWeight:FontWeight.w900)),
    const SizedBox(height:6),Text(english?'Effective date: 30 November 2026':'प्रभावी तारीख: 30 नवंबर 2026',style:const TextStyle(color:Colors.white70,fontSize:12))
   ])),
   const SizedBox(height:8),
   Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(14),border:Border.all(color:borderColor)),child:Text(english?'Summary: Your records are stored locally under your signed-in account. When you are signed in and internet is available, the app automatically syncs that account’s snapshot to the cloud.':'सारांश: आपके रिकॉर्ड आपके लॉगिन अकाउंट के अनुसार अलग सेव होते हैं। लॉगिन और इंटरनेट उपलब्ध होने पर ऐप उसी अकाउंट का स्नैपशॉट अपने-आप क्लाउड बैकअप में सिंक करता है।',style:TextStyle(color:navy,fontWeight:FontWeight.w700))),
   for(final section in sections)Card(color:surfaceColor,margin:const EdgeInsets.only(top:10),child:Padding(padding:const EdgeInsets.all(15),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(section[0],style:TextStyle(color:navy,fontSize:15,fontWeight:FontWeight.w900)),
    const SizedBox(height:7),Text(section[1],style:TextStyle(color:muted,fontSize:13,height:1.55))
   ]))),
   const SizedBox(height:14),Center(child:Text('© 2026 Bharat Saathi',style:TextStyle(color:muted,fontSize:11)))
  ]));
 }
}

class ProfilePage extends StatelessWidget{
 final bool supabaseAvailable,english,darkMode;final Future<void> Function() onRestore;final ValueChanged<bool> onLanguage,onDarkMode;
 final List<Record> expensesList,khata,personalTransactions;
 const ProfilePage({super.key,required this.supabaseAvailable,required this.onRestore,required this.expensesList,required this.khata,required this.personalTransactions,required this.english,required this.onLanguage,required this.darkMode,required this.onDarkMode});
 @override Widget build(BuildContext context){
  
  return ListView(padding:const EdgeInsets.all(17),children:[
   heading(english?'Profile & Settings':'प्रोफाइल और सेटिंग',english?'Manage your account':'अपने अकाउंट को मैनेज करें'),
   setting(Icons.lock_outline,english?'Account & Security':'अकाउंट और सुरक्षा',english?'Login or create your account':'लॉगिन करें या नया अकाउंट रजिस्टर करें',()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>AuthPage(supabaseAvailable:supabaseAvailable)))),
   setting(Icons.privacy_tip_outlined,english?'Privacy Policy':'प्राइवेसी पॉलिसी',english?'How Bharat Saathi handles your data':'आपका डेटा कैसे उपयोग होता है',()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>const PrivacyPolicyPage(english:false)))),
   Card(color:surfaceColor,child:ListTile(leading:Icon(Icons.language),title:Text('भाषा / Language'),trailing:DropdownButton<bool>(value:english,items:const[DropdownMenuItem(value:false,child:Text('हिंदी')),DropdownMenuItem(value:true,child:Text('English'))],onChanged:(v){if(v!=null)onLanguage(v);}))),
   setting(Icons.account_balance_wallet_outlined,english?'Rupee Wallet':'रुपये वाला वॉलेट',english?'INR balance and AI subscription':'रुपये का बैलेंस और AI सब्सक्रिप्शन',()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>RupeeWalletPage(supabaseAvailable:supabaseAvailable)))),
    setting(Icons.card_giftcard,english?'Rewards & Refer':'रिवॉर्ड कॉइन और रेफरल',english?'Reward Coins and referral rewards':'Reward Coins और रेफरल',()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>RewardReferralPage(supabaseAvailable:supabaseAvailable)))),
    setting(Icons.sync,english?'Connected Khata':'लिंक किया हुआ खाता',english?'Shared shopkeeper and customer ledger':'दुकानदार और ग्राहक का साझा खाता',()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>LinkedKhataPage(supabaseAvailable:supabaseAvailable)))),
   setting(Icons.help_outline,english?'Help Centre':'सहायता केंद्र','WhatsApp: 6283398317',()=>launchUrl(Uri.parse('https://wa.me/916283398317?text='+Uri.encodeComponent('नमस्ते Bharat Saathi सहायता केंद्र')),mode:LaunchMode.externalApplication)),
   setting(Icons.cloud_sync,english?'Automatic cloud sync':'ऑटोमैटिक क्लाउड सिंक',english?'Records sync automatically; restore from cloud':'रिकॉर्ड अपने-आप सिंक होते हैं; क्लाउड से रीस्टोर करें',()=>Navigator.push(context,MaterialPageRoute<void>(builder:(_)=>CloudBackupPage(supabaseAvailable:supabaseAvailable,onRestore:onRestore)))),
  ]);
 }
}
class RupeeWalletPage extends StatefulWidget{
 final bool supabaseAvailable;
 const RupeeWalletPage({super.key,required this.supabaseAvailable});
 @override State<RupeeWalletPage> createState()=>_RupeeWalletPageState();
}
class _RupeeWalletPageState extends State<RupeeWalletPage>{
 bool loading=true,working=false,subscriptionActive=false;
 int balancePaise=0;
 String activePlan='free';String? subscriptionExpiry,error,message;
 List<Map<String,dynamic>> history=[];
 final TextEditingController depositAmountController=TextEditingController(text:'1');
 @override void initState(){super.initState();_load();}
 @override void dispose(){depositAmountController.dispose();super.dispose();}
 Future<void> _submitWalletTopup()async{
  final raw=depositAmountController.text.trim().replaceAll(',','');
  final parts=raw.split('.');
  final whole=parts.isNotEmpty?parts[0]:'';
  final fraction=parts.length>1?parts[1]:'';
  final wholeDigits=whole.isNotEmpty&&whole.codeUnits.every((c)=>c>=48&&c<=57);
  final fractionDigits=fraction.isEmpty||fraction.codeUnits.every((c)=>c>=48&&c<=57);
  if(!wholeDigits||!fractionDigits||parts.length>2||fraction.length>2){
   setState(()=>error='राशि सही दर्ज करें। उदाहरण: 1 या 125.50');return;
  }
  final rupees=int.tryParse(whole);
  final paise=fraction.isEmpty?0:int.tryParse(fraction.padRight(2,'0'))??0;
  if(rupees==null||rupees<1){setState(()=>error='न्यूनतम डिपॉजिट ₹1 है।');return;}
  if(rupees>90071992547409){setState(()=>error='यह राशि पेमेंट सिस्टम की तकनीकी सीमा से अधिक है।');return;}
  final amountPaise=rupees*100+paise;
  if(amountPaise<100){setState(()=>error='न्यूनतम डिपॉजिट ₹1 है।');return;}
  await _startWalletTopup(amountPaise);
 }
 Future<void> _load()async{
  final client=Supabase.instance.client;final user=client.auth.currentUser;
  if(!widget.supabaseAvailable||user==null){if(mounted)setState(()=>loading=false);return;}
  try{
   final results=await Future.wait([
    client.from('commerce_wallets').select('wallet_balance_paise').eq('user_id',user.id).maybeSingle(),
    client.from('commerce_wallet_ledger').select('direction,amount_paise,entry_type,description,created_at').eq('user_id',user.id).order('created_at',ascending:false).limit(40),
    client.from('ai_teacher_subscriptions').select('plan_tier,status,expires_at').eq('user_id',user.id).maybeSingle(),
   ]);
   if(!mounted)return;
   final wallet=results[0] as Map<String,dynamic>?;
   final transactions=results[1] as List;
   final subscription=results[2] as Map<String,dynamic>?;
   setState((){
    balancePaise=(wallet?['wallet_balance_paise'] as num?)?.toInt()??0;
    history=transactions.map((e)=>Map<String,dynamic>.from(e as Map)).toList();
    activePlan=subscription?['plan_tier']?.toString()??'free';
    subscriptionActive=subscription?['status']=='active' && (DateTime.tryParse(subscription?['expires_at']?.toString()??'')?.isAfter(DateTime.now().toUtc())??false);
    subscriptionExpiry=subscription?['expires_at']?.toString();
    loading=false;error=null;
   });
  }catch(e){if(mounted)setState((){loading=false;error=e.toString();});}
 }

 Future<void> _startWalletTopup(int amountPaise)async{
  if(!widget.supabaseAvailable||Supabase.instance.client.auth.currentUser==null){
   setState(()=>error='पेमेंट करने के लिए पहले लॉगिन करें।');return;
  }
  setState(()=>working=true);
  try{
   final response=await Supabase.instance.client.functions.invoke(
    'gram-wallet-payments',
    body:{'action':'create','amountPaise':amountPaise},
   );
   if(response.status<200||response.status>=300)throw Exception('पेमेंट ऑर्डर नहीं बन पाया ('+response.status.toString()+')');
   final raw=response.data;
   if(raw is! Map)throw Exception('पेमेंट सर्वर से गलत जवाब मिला।');
   final data=Map<String,dynamic>.from(raw);
   if(data['success']!=true)throw Exception(data['error']?.toString()??'पेमेंट ऑर्डर नहीं बन पाया।');
   final orderId=data['orderId']?.toString()??'';
   final paymentUrl=data['paymentUrl']?.toString()??'';
   final qrUrl=data['qrUrl']?.toString()??'';
   if(orderId.isEmpty||(paymentUrl.isEmpty&&qrUrl.isEmpty))throw Exception('पेमेंट लिंक या QR उपलब्ध नहीं है।');
   if(!mounted)return;
   await showDialog<void>(
    context:context,
    barrierDismissible:false,
    builder:(dialogContext)=>AlertDialog(
     title:const Text('UPI पेमेंट करें'),
     content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      Text('रिचार्ज राशि: ₹'+(amountPaise/100).toStringAsFixed(2),style:const TextStyle(fontWeight:FontWeight.w900,fontSize:18)),
      const SizedBox(height:12),
      if(qrUrl.isNotEmpty)Image.network(qrUrl,height:210,width:210,fit:BoxFit.contain,
       errorBuilder:(_,__,___)=>const Text('QR इमेज लोड नहीं हुई। नीचे UPI पेमेंट लिंक खोलें।')),
      Text('ऑर्डर: '+orderId,style:const TextStyle(fontSize:11)),
      const SizedBox(height:8),
      const Text('पेमेंट पूरा करने के बाद “पेमेंट जाँचें” दबाएँ। पैसा तभी वॉलेट में जुड़ेगा जब गेटवे भुगतान की पुष्टि करेगा।',style:TextStyle(fontSize:12)),
     ])),
     actions:[
      if(paymentUrl.isNotEmpty)TextButton(
       onPressed:()=>launchUrl(Uri.parse(paymentUrl),mode:LaunchMode.externalApplication),
       child:const Text('UPI पेमेंट खोलें'),
      ),
      FilledButton(
       onPressed:()=>_verifyWalletTopup(orderId,dialogContext),
       child:const Text('पेमेंट जाँचें'),
      ),
      TextButton(onPressed:()=>Navigator.of(dialogContext).pop(),child:const Text('बंद करें')),
     ],
    ),
   );
  }catch(e){
   if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));
  }finally{if(mounted)setState(()=>working=false);}
 }
 Future<void> _verifyWalletTopup(String orderId,BuildContext dialogContext)async{
  try{
   final response=await Supabase.instance.client.functions.invoke(
    'gram-wallet-payments',
    body:{'action':'verify','orderId':orderId},
   );
   final raw=response.data;
   if(response.status<200||response.status>=300||raw is! Map){
    throw Exception('पेमेंट की पुष्टि नहीं हो सकी। थोड़ी देर बाद फिर जाँचें।');
   }
   final data=Map<String,dynamic>.from(raw);
   final status=data['status']?.toString().toUpperCase()??'';
   if(data['success']==true&&status=='PAID'){
    if(dialogContext.mounted)Navigator.of(dialogContext).pop();
    await _load();
    if(mounted)setState(()=>message='पेमेंट सफलतापूर्वक वेरिफाई हुआ और वॉलेट अपडेट हो गया।');
   }else{
    if(mounted)setState(()=>message=data['message']?.toString()??'अभी पेमेंट कन्फर्म नहीं हुआ है।');
   }
  }catch(e){
   if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));
  }
 }

 Future<void> _buyPlan(String plan)async{
  setState(()=>working=true);
  try{
   await Supabase.instance.client.rpc('purchase_ai_teacher_subscription',params:{'p_plan_tier':plan});
   if(!mounted)return;
   setState(()=>message='AI Teacher का $plan प्लान सफलतापूर्वक सक्रिय हो गया।');
   await _load();
  }catch(e){if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));}
  finally{if(mounted)setState(()=>working=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(
  bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:const Text('रुपये वाला वॉलेट')),
  body:loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[
   if(!widget.supabaseAvailable||Supabase.instance.client.auth.currentUser==null)const Text('वॉलेट के लिए पहले लॉगिन करें।'),
   if(error!=null)Padding(padding:const EdgeInsets.only(bottom:8),child:Text(error!,style:TextStyle(color:red))),
   if(message!=null)Padding(padding:const EdgeInsets.only(bottom:8),child:Text(message!,style:TextStyle(color:green,fontWeight:FontWeight.w700))),
   Container(padding:const EdgeInsets.all(20),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xFF24345B),Color(0xFF52628A)]),borderRadius:BorderRadius.circular(20)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('रुपये वाला वॉलेट',style:TextStyle(color:Colors.white70)),
    const SizedBox(height:7),Text('₹${(balancePaise/100).toStringAsFixed(2)}',style:TextStyle(color:gold,fontSize:32,fontWeight:FontWeight.w900)),
    const SizedBox(height:7),const Text('AI फोटो, AI वीडियो और AI Teacher सब्सक्रिप्शन के लिए बैलेंस।',style:TextStyle(color:Colors.white70,fontSize:12))
   ])),
   const SizedBox(height:12),
   Card(color:surfaceColor,child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('वॉलेट में पैसे जोड़ें',style:TextStyle(fontWeight:FontWeight.w900,fontSize:16)),
    const SizedBox(height:5),
    const Text('UPI से सुरक्षित रिचार्ज • न्यूनतम ₹1 • अधिकतम राशि की कोई तय सीमा नहीं',style:TextStyle(fontSize:12)),
    const SizedBox(height:10),
    TextField(
     controller:depositAmountController,
     enabled:!working,
     keyboardType:const TextInputType.numberWithOptions(decimal:true),
     inputFormatters:[FilteringTextInputFormatter.allow(RegExp(r'^\\d*\\.?\\d{0,2}'))],
     decoration:const InputDecoration(
      labelText:'डिपॉजिट राशि (₹)',
      hintText:'राशि दर्ज करें',
      prefixText:'₹ ',
      border:OutlineInputBorder(),
     ),
    ),
    const SizedBox(height:10),
    SizedBox(width:double.infinity,child:FilledButton.icon(
     onPressed:working?null:_submitWalletTopup,
     icon:const Icon(Icons.qr_code_2),
     label:const Text('UPI पेमेंट जनरेट करें'),
    )),
    if(working)const Padding(padding:EdgeInsets.only(top:10),child:LinearProgressIndicator()),
   ]))),
   const SizedBox(height:10),
   Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('AI Teacher Monthly Plans',style:TextStyle(fontSize:17,fontWeight:FontWeight.w900)),
    const SizedBox(height:5),Text(subscriptionActive?'सक्रिय प्लान: ${activePlan.toUpperCase()} • समाप्ति: ${subscriptionExpiry??''}':'कोई पेड प्लान सक्रिय नहीं है। खरीदारी इसी रुपये वाले वॉलेट से होगी।',style:TextStyle(color:subscriptionActive?green:muted,fontSize:12,fontWeight:FontWeight.w700)),
    const SizedBox(height:8),
    for(final plan in const [('starter','Starter','₹349 / महीना','5 मिनट रोज़'),('premium','Premium','₹499 / महीना','10 मिनट रोज़'),('pro','Pro','₹999 / महीना','20 मिनट रोज़')])
     Card(color:Colors.white,child:ListTile(
      title:Text(plan.$2,style:const TextStyle(fontWeight:FontWeight.w900)),
      subtitle:Text('${plan.$3} • ${plan.$4} केवल माइक दबाकर बोलने का समय'),
      trailing:FilledButton(onPressed:working?null:()=>_buyPlan(plan.$1),child:const Text('चुनें')),
     )),
    Text('माइक छोड़ते ही टाइमर रुकता है। AI Teacher का जवाब सुनने का समय नहीं कटता। लिखकर सवाल-जवाब सभी प्लान में उपलब्ध हैं।',style:TextStyle(color:muted,fontSize:12)),
   ])),
   const SizedBox(height:14),Text('रुपये वाले वॉलेट की हिस्ट्री',style:TextStyle(color:navy,fontSize:17,fontWeight:FontWeight.w900)),
   if(history.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('अभी कोई वॉलेट ट्रांजैक्शन नहीं है।')),
   ...history.map((row){final credit=row['direction']=='credit';final amount=(row['amount_paise'] as num).toInt();final date=row['created_at']?.toString()??'';return Card(color:surfaceColor,child:ListTile(leading:Icon(credit?Icons.add_circle_outline:Icons.remove_circle_outline,color:credit?green:red),title:Text(row['description']?.toString()??row['entry_type'].toString()),subtitle:Text(date.replaceFirst('T',' ').substring(0,date.length>16?16:date.length)),trailing:Text('${credit?'+':'−'}₹${(amount/100).toStringAsFixed(2)}',style:TextStyle(color:credit?green:red,fontWeight:FontWeight.w900))));})
  ])
 );
}
class RewardReferralPage extends StatefulWidget{
 final bool supabaseAvailable;
 const RewardReferralPage({super.key,required this.supabaseAvailable});
 @override State<RewardReferralPage> createState()=>_RewardReferralPageState();
}
class _RewardReferralPageState extends State<RewardReferralPage>{
 bool loading=true,working=false,referralApplied=false;
 int rewardCoins=0;
 String referralCode='';
 List<Map<String,dynamic>> history=[];
 final referralController=TextEditingController();
 String? error,message;
 @override void initState(){super.initState();_load();}
 @override void dispose(){referralController.dispose();super.dispose();}
 Future<void> _load()async{
  final client=Supabase.instance.client;final user=client.auth.currentUser;
  if(!widget.supabaseAvailable||user==null){if(mounted)setState(()=>loading=false);return;}
  try{
   final results=await Future.wait([
    client.from('reward_coin_wallets').select('balance').eq('user_id',user.id).maybeSingle(),
    client.from('reward_coin_ledger').select('direction,amount,entry_type,description,created_at').eq('user_id',user.id).order('created_at',ascending:false).limit(40),
    client.from('commerce_profiles').select('referral_code,referred_by').eq('user_id',user.id).maybeSingle(),
   ]);
   if(!mounted)return;
   final wallet=results[0] as Map<String,dynamic>?;
   final transactions=results[1] as List;
   final profile=results[2] as Map<String,dynamic>?;
   setState((){
    rewardCoins=(wallet?['balance'] as num?)?.toInt()??0;
    history=transactions.map((e)=>Map<String,dynamic>.from(e as Map)).toList();
    referralCode=profile?['referral_code']?.toString()??'';
    referralApplied=profile?['referred_by']!=null;
    loading=false;error=null;
   });
  }catch(e){if(mounted)setState((){loading=false;error=e.toString();});}
 }
 Future<void> _applyReferral()async{
  final code=referralController.text.trim();
  if(code.isEmpty){setState(()=>error='रेफरल कोड लिखें।');return;}
  setState(()=>working=true);
  try{
   await Supabase.instance.client.rpc('apply_bharat_saathi_referral_code',params:{'p_referral_code':code});
   if(!mounted)return;
   referralController.clear();setState(()=>message='रेफरल सफल! दोनों अकाउंट में 5-5 Reward Coins जोड़े गए।');
   await _load();
  }catch(e){if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));}
  finally{if(mounted)setState(()=>working=false);}
 }
 Future<void> _convertRewards()async{
  final coins=(rewardCoins~/100)*100;
  if(coins<100){setState(()=>error='कन्वर्ट करने के लिए कम-से-कम 100 Reward Coins चाहिए।');return;}
  setState(()=>working=true);
  try{
   await Supabase.instance.client.rpc('convert_reward_coins_to_wallet',params:{'p_coins':coins});
   if(!mounted)return;
   setState(()=>message='$coins Reward Coins रुपये वाले वॉलेट में बदल दिए गए।');
   await _load();
  }catch(e){if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));}
  finally{if(mounted)setState(()=>working=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(
  bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:const Text('Reward Coins और Refer & Earn')),
  body:loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[
   if(!widget.supabaseAvailable||Supabase.instance.client.auth.currentUser==null)const Text('Reward Coins के लिए पहले लॉगिन करें।'),
   if(error!=null)Padding(padding:const EdgeInsets.only(bottom:8),child:Text(error!,style:TextStyle(color:red))),
   if(message!=null)Padding(padding:const EdgeInsets.only(bottom:8),child:Text(message!,style:TextStyle(color:green,fontWeight:FontWeight.w700))),
   Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xFF4A347C),Color(0xFF8564B7)]),borderRadius:BorderRadius.circular(18)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('आपके Reward Coins',style:TextStyle(color:Colors.white70)),
    const SizedBox(height:5),Text('$rewardCoins',style:TextStyle(color:gold,fontSize:32,fontWeight:FontWeight.w900)),
    const Text('यह बैलेंस रुपये वाले वॉलेट से अलग है।',style:TextStyle(color:Colors.white70,fontSize:12)),
   ])),
   const SizedBox(height:12),
   Card(color:surfaceColor,child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('Reward Coins को रुपये में बदलें',style:TextStyle(fontWeight:FontWeight.w900,fontSize:16)),
    const SizedBox(height:5),const Text('100 Reward Coins = ₹10. बदले गए रुपये आपके अलग INR वॉलेट में जमा होंगे।',style:TextStyle(fontSize:12)),
    const SizedBox(height:8),FilledButton(onPressed:working||rewardCoins<100?null:_convertRewards,child:Text('₹${((rewardCoins~/100)*10)} में बदलें')),
   ]))),
   Card(color:surfaceColor,child:const ListTile(leading:Icon(Icons.ondemand_video),title:Text('Rewarded Ad'),subtitle:Text('एक पूरा rewarded ad = 1 Reward Coin। विज्ञापन का सर्वर-साइड सत्यापन जुड़ने के बाद ही कॉइन मिलेंगे।'))),
   const SizedBox(height:12),
   Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('Refer & Earn',style:TextStyle(fontSize:17,fontWeight:FontWeight.w900)),
    const SizedBox(height:6),const Text('आपके रेफरल से नया यूज़र जुड़कर कोड सफलतापूर्वक लागू करेगा, तो दोनों को 5-5 Reward Coins मिलेंगे।',style:TextStyle(fontSize:12)),
    const SizedBox(height:10),Row(children:[Expanded(child:SelectableText(referralCode.isEmpty?'रेफरल कोड लोड नहीं हुआ':referralCode,style:TextStyle(color:navy,fontWeight:FontWeight.w900,fontSize:18))),IconButton(onPressed:referralCode.isEmpty?null:()=>Clipboard.setData(ClipboardData(text:referralCode)),icon:const Icon(Icons.copy))]),
    if(!referralApplied)...[
     TextField(controller:referralController,decoration:const InputDecoration(labelText:'किसी का रेफरल कोड डालें',border:OutlineInputBorder())),
     const SizedBox(height:8),FilledButton(onPressed:working?null:_applyReferral,child:const Text('रेफरल कोड लागू करें')),
    ]else Text('आपका रेफरल कोड पहले ही लागू हो चुका है।',style:TextStyle(color:green,fontWeight:FontWeight.w700)),
   ])),
   const SizedBox(height:14),Text('Reward Coins की हिस्ट्री',style:TextStyle(color:navy,fontSize:17,fontWeight:FontWeight.w900)),
   if(history.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('अभी कोई Reward Coin ट्रांजैक्शन नहीं है。')),
   ...history.map((row){final credit=row['direction']=='credit';final amount=(row['amount'] as num).toInt();final date=row['created_at']?.toString()??'';return Card(color:surfaceColor,child:ListTile(leading:Icon(credit?Icons.add_circle_outline:Icons.remove_circle_outline,color:credit?green:red),title:Text(row['description']?.toString()??row['entry_type'].toString()),subtitle:Text(date.replaceFirst('T',' ').substring(0,date.length>16?16:date.length)),trailing:Text('${credit?'+':'−'}$amount',style:TextStyle(color:credit?green:red,fontWeight:FontWeight.w900))));})
  ])
 );
}
Widget heading(String a,String b)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(a,style:TextStyle(color:navy,fontSize:22,fontWeight:FontWeight.w900)),Text(b,style:TextStyle(color:muted,fontSize:11))]);
Widget setting(IconData i,String a,String b,[VoidCallback? onTap])=>InkWell(onTap:onTap,borderRadius:BorderRadius.circular(14),child:Container(margin:EdgeInsets.only(top:9),padding:EdgeInsets.all(14),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(14)),child:Row(children:[Icon(i,color:blue),SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(a,style:TextStyle(color:navy,fontWeight:FontWeight.w800,fontSize:12)),Text(b,style:TextStyle(color:muted,fontSize:10))])),Icon(Icons.chevron_right,color:muted)])));

class _LinkedDetails extends StatefulWidget{
 final Map<String,dynamic> link;final bool retailer;final VoidCallback onCredit,onPayment;
 const _LinkedDetails({required this.link,required this.retailer,required this.onCredit,required this.onPayment});
 @override State<_LinkedDetails> createState()=>_LinkedDetailsState();
}
class _LinkedDetailsState extends State<_LinkedDetails>{
 List<Map<String,dynamic>> rows=[];double due=0;bool loading=true;RealtimeChannel? channel;
 @override void initState(){super.initState();_load();channel=Supabase.instance.client.channel('khata-detail-'+widget.link['id'].toString()).onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'khata_transactions',callback:(_)=>_load()).subscribe();}
 @override void dispose(){if(channel!=null)Supabase.instance.client.removeChannel(channel!);super.dispose();}
 Future<void> _load()async{try{final r=await Supabase.instance.client.from('khata_transactions').select('transaction_type,amount,note,created_at').eq('link_id',widget.link['id']).order('created_at',ascending:false);if(mounted)setState((){rows=r.map((e)=>Map<String,dynamic>.from(e)).toList();due=rows.fold<double>(0,(s,e)=>s+((e['transaction_type']=='credit'?1:-1)*(e['amount'] as num).toDouble()));loading=false;});}catch(_){if(mounted)setState(()=>loading=false);}}
 @override Widget build(BuildContext context){final phone=widget.retailer?(widget.link['customer_phone'] as String? ?? ''):(widget.link['retailer_phone'] as String? ?? '');return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 Text('कुल बाकी: ₹'+money(due),style:TextStyle(color:due>0?red:green,fontWeight:FontWeight.w900)),
 if(widget.retailer)Row(children:[Expanded(child:FilledButton(onPressed:widget.onCredit,child:Text('उधार दर्ज करें'))),SizedBox(width:6),Expanded(child:OutlinedButton(onPressed:widget.onPayment,child:Text('वापसी दर्ज करें')))])else OutlinedButton(onPressed:widget.onPayment,child:Text('वापसी दर्ज करें')),
 if(widget.retailer&&phone.isNotEmpty)TextButton.icon(onPressed:()=>launchUrl(Uri.parse('https://wa.me/91'+phone.replaceAll(RegExp(r'[^0-9]'),'')+'?text='+Uri.encodeComponent('नमस्ते, आपके Bharat Saathi खाते का बकाया ₹'+money(due)+' है।')),mode:LaunchMode.externalApplication),icon:const Icon(Icons.chat),label:const Text('WhatsApp संदेश')),
 if(loading)LinearProgressIndicator()else ...rows.take(8).map((e)=>Text((e['transaction_type']=='credit'?'उधार +₹':'वापसी −₹')+money((e['amount'] as num).toDouble())+' • '+(e['note']??''),style:TextStyle(color:muted,fontSize:11)))
 ]);}
}
).hasMatch(raw)){
   setState(()=>error='राशि सही दर्ज करें। उदाहरण: 1 या 125.50');return;
  }
  final parts=raw.split('.');
  final rupees=int.tryParse(parts[0]);
  final paise=parts.length>1?int.tryParse(parts[1].padRight(2,'0'))??0:0;
  if(rupees==null||rupees<1||(rupees==1&&paise<0)){
   setState(()=>error='न्यूनतम डिपॉजिट ₹1 है।');return;
  }
  if(rupees>90071992547409){
   setState(()=>error='यह राशि पेमेंट सिस्टम की तकनीकी सीमा से अधिक है।');return;
  }
  final amountPaise=rupees*100+paise;
  if(amountPaise<100){
   setState(()=>error='न्यूनतम डिपॉजिट ₹1 है।');return;
  }
  await _startWalletTopup(amountPaise);
 }
 Future<void> _load()async{
  final client=Supabase.instance.client;final user=client.auth.currentUser;
  if(!widget.supabaseAvailable||user==null){if(mounted)setState(()=>loading=false);return;}
  try{
   final results=await Future.wait([
    client.from('commerce_wallets').select('wallet_balance_paise').eq('user_id',user.id).maybeSingle(),
    client.from('commerce_wallet_ledger').select('direction,amount_paise,entry_type,description,created_at').eq('user_id',user.id).order('created_at',ascending:false).limit(40),
    client.from('ai_teacher_subscriptions').select('plan_tier,status,expires_at').eq('user_id',user.id).maybeSingle(),
   ]);
   if(!mounted)return;
   final wallet=results[0] as Map<String,dynamic>?;
   final transactions=results[1] as List;
   final subscription=results[2] as Map<String,dynamic>?;
   setState((){
    balancePaise=(wallet?['wallet_balance_paise'] as num?)?.toInt()??0;
    history=transactions.map((e)=>Map<String,dynamic>.from(e as Map)).toList();
    activePlan=subscription?['plan_tier']?.toString()??'free';
    subscriptionActive=subscription?['status']=='active' && (DateTime.tryParse(subscription?['expires_at']?.toString()??'')?.isAfter(DateTime.now().toUtc())??false);
    subscriptionExpiry=subscription?['expires_at']?.toString();
    loading=false;error=null;
   });
  }catch(e){if(mounted)setState((){loading=false;error=e.toString();});}
 }

 Future<void> _startWalletTopup(int amountPaise)async{
  if(!widget.supabaseAvailable||Supabase.instance.client.auth.currentUser==null){
   setState(()=>error='पेमेंट करने के लिए पहले लॉगिन करें।');return;
  }
  setState(()=>working=true);
  try{
   final response=await Supabase.instance.client.functions.invoke(
    'gram-wallet-payments',
    body:{'action':'create','amountPaise':amountPaise},
   );
   if(response.status<200||response.status>=300)throw Exception('पेमेंट ऑर्डर नहीं बन पाया ('+response.status.toString()+')');
   final raw=response.data;
   if(raw is! Map)throw Exception('पेमेंट सर्वर से गलत जवाब मिला।');
   final data=Map<String,dynamic>.from(raw);
   if(data['success']!=true)throw Exception(data['error']?.toString()??'पेमेंट ऑर्डर नहीं बन पाया।');
   final orderId=data['orderId']?.toString()??'';
   final paymentUrl=data['paymentUrl']?.toString()??'';
   final qrUrl=data['qrUrl']?.toString()??'';
   if(orderId.isEmpty||(paymentUrl.isEmpty&&qrUrl.isEmpty))throw Exception('पेमेंट लिंक या QR उपलब्ध नहीं है।');
   if(!mounted)return;
   await showDialog<void>(
    context:context,
    barrierDismissible:false,
    builder:(dialogContext)=>AlertDialog(
     title:const Text('UPI पेमेंट करें'),
     content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      Text('रिचार्ज राशि: ₹'+(amountPaise/100).toStringAsFixed(2),style:const TextStyle(fontWeight:FontWeight.w900,fontSize:18)),
      const SizedBox(height:12),
      if(qrUrl.isNotEmpty)Image.network(qrUrl,height:210,width:210,fit:BoxFit.contain,
       errorBuilder:(_,__,___)=>const Text('QR इमेज लोड नहीं हुई। नीचे UPI पेमेंट लिंक खोलें।')),
      Text('ऑर्डर: '+orderId,style:const TextStyle(fontSize:11)),
      const SizedBox(height:8),
      const Text('पेमेंट पूरा करने के बाद “पेमेंट जाँचें” दबाएँ। पैसा तभी वॉलेट में जुड़ेगा जब गेटवे भुगतान की पुष्टि करेगा।',style:TextStyle(fontSize:12)),
     ])),
     actions:[
      if(paymentUrl.isNotEmpty)TextButton(
       onPressed:()=>launchUrl(Uri.parse(paymentUrl),mode:LaunchMode.externalApplication),
       child:const Text('UPI पेमेंट खोलें'),
      ),
      FilledButton(
       onPressed:()=>_verifyWalletTopup(orderId,dialogContext),
       child:const Text('पेमेंट जाँचें'),
      ),
      TextButton(onPressed:()=>Navigator.of(dialogContext).pop(),child:const Text('बंद करें')),
     ],
    ),
   );
  }catch(e){
   if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));
  }finally{if(mounted)setState(()=>working=false);}
 }
 Future<void> _verifyWalletTopup(String orderId,BuildContext dialogContext)async{
  try{
   final response=await Supabase.instance.client.functions.invoke(
    'gram-wallet-payments',
    body:{'action':'verify','orderId':orderId},
   );
   final raw=response.data;
   if(response.status<200||response.status>=300||raw is! Map){
    throw Exception('पेमेंट की पुष्टि नहीं हो सकी। थोड़ी देर बाद फिर जाँचें।');
   }
   final data=Map<String,dynamic>.from(raw);
   final status=data['status']?.toString().toUpperCase()??'';
   if(data['success']==true&&status=='PAID'){
    if(dialogContext.mounted)Navigator.of(dialogContext).pop();
    await _load();
    if(mounted)setState(()=>message='पेमेंट सफलतापूर्वक वेरिफाई हुआ और वॉलेट अपडेट हो गया।');
   }else{
    if(mounted)setState(()=>message=data['message']?.toString()??'अभी पेमेंट कन्फर्म नहीं हुआ है।');
   }
  }catch(e){
   if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));
  }
 }

 Future<void> _buyPlan(String plan)async{
  setState(()=>working=true);
  try{
   await Supabase.instance.client.rpc('purchase_ai_teacher_subscription',params:{'p_plan_tier':plan});
   if(!mounted)return;
   setState(()=>message='AI Teacher का $plan प्लान सफलतापूर्वक सक्रिय हो गया।');
   await _load();
  }catch(e){if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));}
  finally{if(mounted)setState(()=>working=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(
  bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:const Text('रुपये वाला वॉलेट')),
  body:loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[
   if(!widget.supabaseAvailable||Supabase.instance.client.auth.currentUser==null)const Text('वॉलेट के लिए पहले लॉगिन करें।'),
   if(error!=null)Padding(padding:const EdgeInsets.only(bottom:8),child:Text(error!,style:TextStyle(color:red))),
   if(message!=null)Padding(padding:const EdgeInsets.only(bottom:8),child:Text(message!,style:TextStyle(color:green,fontWeight:FontWeight.w700))),
   Container(padding:const EdgeInsets.all(20),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xFF24345B),Color(0xFF52628A)]),borderRadius:BorderRadius.circular(20)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('रुपये वाला वॉलेट',style:TextStyle(color:Colors.white70)),
    const SizedBox(height:7),Text('₹${(balancePaise/100).toStringAsFixed(2)}',style:TextStyle(color:gold,fontSize:32,fontWeight:FontWeight.w900)),
    const SizedBox(height:7),const Text('AI फोटो, AI वीडियो और AI Teacher सब्सक्रिप्शन के लिए बैलेंस।',style:TextStyle(color:Colors.white70,fontSize:12))
   ])),
   const SizedBox(height:12),
   Card(color:surfaceColor,child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('वॉलेट में पैसे जोड़ें',style:TextStyle(fontWeight:FontWeight.w900,fontSize:16)),
    const SizedBox(height:5),
    const Text('UPI से सुरक्षित रिचार्ज • न्यूनतम ₹50',style:TextStyle(fontSize:12)),
    const SizedBox(height:10),
    Wrap(spacing:8,runSpacing:8,children:[
     for(final amount in const [5000,10000,20000,50000])
      FilledButton(onPressed:working?null:()=>_startWalletTopup(amount),child:Text('₹'+(amount~/100).toString()+' जोड़ें')),
    ]),
    if(working)const Padding(padding:EdgeInsets.only(top:10),child:LinearProgressIndicator()),
   ]))),
   const SizedBox(height:10),
   Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('AI Teacher Monthly Plans',style:TextStyle(fontSize:17,fontWeight:FontWeight.w900)),
    const SizedBox(height:5),Text(subscriptionActive?'सक्रिय प्लान: ${activePlan.toUpperCase()} • समाप्ति: ${subscriptionExpiry??''}':'कोई पेड प्लान सक्रिय नहीं है। खरीदारी इसी रुपये वाले वॉलेट से होगी।',style:TextStyle(color:subscriptionActive?green:muted,fontSize:12,fontWeight:FontWeight.w700)),
    const SizedBox(height:8),
    for(final plan in const [('starter','Starter','₹349 / महीना','5 मिनट रोज़'),('premium','Premium','₹499 / महीना','10 मिनट रोज़'),('pro','Pro','₹999 / महीना','20 मिनट रोज़')])
     Card(color:Colors.white,child:ListTile(
      title:Text(plan.$2,style:const TextStyle(fontWeight:FontWeight.w900)),
      subtitle:Text('${plan.$3} • ${plan.$4} केवल माइक दबाकर बोलने का समय'),
      trailing:FilledButton(onPressed:working?null:()=>_buyPlan(plan.$1),child:const Text('चुनें')),
     )),
    Text('माइक छोड़ते ही टाइमर रुकता है। AI Teacher का जवाब सुनने का समय नहीं कटता। लिखकर सवाल-जवाब सभी प्लान में उपलब्ध हैं।',style:TextStyle(color:muted,fontSize:12)),
   ])),
   const SizedBox(height:14),Text('रुपये वाले वॉलेट की हिस्ट्री',style:TextStyle(color:navy,fontSize:17,fontWeight:FontWeight.w900)),
   if(history.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('अभी कोई वॉलेट ट्रांजैक्शन नहीं है।')),
   ...history.map((row){final credit=row['direction']=='credit';final amount=(row['amount_paise'] as num).toInt();final date=row['created_at']?.toString()??'';return Card(color:surfaceColor,child:ListTile(leading:Icon(credit?Icons.add_circle_outline:Icons.remove_circle_outline,color:credit?green:red),title:Text(row['description']?.toString()??row['entry_type'].toString()),subtitle:Text(date.replaceFirst('T',' ').substring(0,date.length>16?16:date.length)),trailing:Text('${credit?'+':'−'}₹${(amount/100).toStringAsFixed(2)}',style:TextStyle(color:credit?green:red,fontWeight:FontWeight.w900))));})
  ])
 );
}
class RewardReferralPage extends StatefulWidget{
 final bool supabaseAvailable;
 const RewardReferralPage({super.key,required this.supabaseAvailable});
 @override State<RewardReferralPage> createState()=>_RewardReferralPageState();
}
class _RewardReferralPageState extends State<RewardReferralPage>{
 bool loading=true,working=false,referralApplied=false;
 int rewardCoins=0;
 String referralCode='';
 List<Map<String,dynamic>> history=[];
 final referralController=TextEditingController();
 String? error,message;
 @override void initState(){super.initState();_load();}
 @override void dispose(){referralController.dispose();super.dispose();}
 Future<void> _load()async{
  final client=Supabase.instance.client;final user=client.auth.currentUser;
  if(!widget.supabaseAvailable||user==null){if(mounted)setState(()=>loading=false);return;}
  try{
   final results=await Future.wait([
    client.from('reward_coin_wallets').select('balance').eq('user_id',user.id).maybeSingle(),
    client.from('reward_coin_ledger').select('direction,amount,entry_type,description,created_at').eq('user_id',user.id).order('created_at',ascending:false).limit(40),
    client.from('commerce_profiles').select('referral_code,referred_by').eq('user_id',user.id).maybeSingle(),
   ]);
   if(!mounted)return;
   final wallet=results[0] as Map<String,dynamic>?;
   final transactions=results[1] as List;
   final profile=results[2] as Map<String,dynamic>?;
   setState((){
    rewardCoins=(wallet?['balance'] as num?)?.toInt()??0;
    history=transactions.map((e)=>Map<String,dynamic>.from(e as Map)).toList();
    referralCode=profile?['referral_code']?.toString()??'';
    referralApplied=profile?['referred_by']!=null;
    loading=false;error=null;
   });
  }catch(e){if(mounted)setState((){loading=false;error=e.toString();});}
 }
 Future<void> _applyReferral()async{
  final code=referralController.text.trim();
  if(code.isEmpty){setState(()=>error='रेफरल कोड लिखें।');return;}
  setState(()=>working=true);
  try{
   await Supabase.instance.client.rpc('apply_bharat_saathi_referral_code',params:{'p_referral_code':code});
   if(!mounted)return;
   referralController.clear();setState(()=>message='रेफरल सफल! दोनों अकाउंट में 5-5 Reward Coins जोड़े गए।');
   await _load();
  }catch(e){if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));}
  finally{if(mounted)setState(()=>working=false);}
 }
 Future<void> _convertRewards()async{
  final coins=(rewardCoins~/100)*100;
  if(coins<100){setState(()=>error='कन्वर्ट करने के लिए कम-से-कम 100 Reward Coins चाहिए।');return;}
  setState(()=>working=true);
  try{
   await Supabase.instance.client.rpc('convert_reward_coins_to_wallet',params:{'p_coins':coins});
   if(!mounted)return;
   setState(()=>message='$coins Reward Coins रुपये वाले वॉलेट में बदल दिए गए।');
   await _load();
  }catch(e){if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));}
  finally{if(mounted)setState(()=>working=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(
  bottomNavigationBar:const BannerAdSlot(),appBar:AppBar(title:const Text('Reward Coins और Refer & Earn')),
  body:loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[
   if(!widget.supabaseAvailable||Supabase.instance.client.auth.currentUser==null)const Text('Reward Coins के लिए पहले लॉगिन करें।'),
   if(error!=null)Padding(padding:const EdgeInsets.only(bottom:8),child:Text(error!,style:TextStyle(color:red))),
   if(message!=null)Padding(padding:const EdgeInsets.only(bottom:8),child:Text(message!,style:TextStyle(color:green,fontWeight:FontWeight.w700))),
   Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xFF4A347C),Color(0xFF8564B7)]),borderRadius:BorderRadius.circular(18)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('आपके Reward Coins',style:TextStyle(color:Colors.white70)),
    const SizedBox(height:5),Text('$rewardCoins',style:TextStyle(color:gold,fontSize:32,fontWeight:FontWeight.w900)),
    const Text('यह बैलेंस रुपये वाले वॉलेट से अलग है।',style:TextStyle(color:Colors.white70,fontSize:12)),
   ])),
   const SizedBox(height:12),
   Card(color:surfaceColor,child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('Reward Coins को रुपये में बदलें',style:TextStyle(fontWeight:FontWeight.w900,fontSize:16)),
    const SizedBox(height:5),const Text('100 Reward Coins = ₹10. बदले गए रुपये आपके अलग INR वॉलेट में जमा होंगे।',style:TextStyle(fontSize:12)),
    const SizedBox(height:8),FilledButton(onPressed:working||rewardCoins<100?null:_convertRewards,child:Text('₹${((rewardCoins~/100)*10)} में बदलें')),
   ]))),
   Card(color:surfaceColor,child:const ListTile(leading:Icon(Icons.ondemand_video),title:Text('Rewarded Ad'),subtitle:Text('एक पूरा rewarded ad = 1 Reward Coin। विज्ञापन का सर्वर-साइड सत्यापन जुड़ने के बाद ही कॉइन मिलेंगे।'))),
   const SizedBox(height:12),
   Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('Refer & Earn',style:TextStyle(fontSize:17,fontWeight:FontWeight.w900)),
    const SizedBox(height:6),const Text('आपके रेफरल से नया यूज़र जुड़कर कोड सफलतापूर्वक लागू करेगा, तो दोनों को 5-5 Reward Coins मिलेंगे।',style:TextStyle(fontSize:12)),
    const SizedBox(height:10),Row(children:[Expanded(child:SelectableText(referralCode.isEmpty?'रेफरल कोड लोड नहीं हुआ':referralCode,style:TextStyle(color:navy,fontWeight:FontWeight.w900,fontSize:18))),IconButton(onPressed:referralCode.isEmpty?null:()=>Clipboard.setData(ClipboardData(text:referralCode)),icon:const Icon(Icons.copy))]),
    if(!referralApplied)...[
     TextField(controller:referralController,decoration:const InputDecoration(labelText:'किसी का रेफरल कोड डालें',border:OutlineInputBorder())),
     const SizedBox(height:8),FilledButton(onPressed:working?null:_applyReferral,child:const Text('रेफरल कोड लागू करें')),
    ]else Text('आपका रेफरल कोड पहले ही लागू हो चुका है।',style:TextStyle(color:green,fontWeight:FontWeight.w700)),
   ])),
   const SizedBox(height:14),Text('Reward Coins की हिस्ट्री',style:TextStyle(color:navy,fontSize:17,fontWeight:FontWeight.w900)),
   if(history.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('अभी कोई Reward Coin ट्रांजैक्शन नहीं है。')),
   ...history.map((row){final credit=row['direction']=='credit';final amount=(row['amount'] as num).toInt();final date=row['created_at']?.toString()??'';return Card(color:surfaceColor,child:ListTile(leading:Icon(credit?Icons.add_circle_outline:Icons.remove_circle_outline,color:credit?green:red),title:Text(row['description']?.toString()??row['entry_type'].toString()),subtitle:Text(date.replaceFirst('T',' ').substring(0,date.length>16?16:date.length)),trailing:Text('${credit?'+':'−'}$amount',style:TextStyle(color:credit?green:red,fontWeight:FontWeight.w900))));})
  ])
 );
}
Widget heading(String a,String b)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(a,style:TextStyle(color:navy,fontSize:22,fontWeight:FontWeight.w900)),Text(b,style:TextStyle(color:muted,fontSize:11))]);
Widget setting(IconData i,String a,String b,[VoidCallback? onTap])=>InkWell(onTap:onTap,borderRadius:BorderRadius.circular(14),child:Container(margin:EdgeInsets.only(top:9),padding:EdgeInsets.all(14),decoration:BoxDecoration(color:surfaceColor,borderRadius:BorderRadius.circular(14)),child:Row(children:[Icon(i,color:blue),SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(a,style:TextStyle(color:navy,fontWeight:FontWeight.w800,fontSize:12)),Text(b,style:TextStyle(color:muted,fontSize:10))])),Icon(Icons.chevron_right,color:muted)])));

class _LinkedDetails extends StatefulWidget{
 final Map<String,dynamic> link;final bool retailer;final VoidCallback onCredit,onPayment;
 const _LinkedDetails({required this.link,required this.retailer,required this.onCredit,required this.onPayment});
 @override State<_LinkedDetails> createState()=>_LinkedDetailsState();
}
class _LinkedDetailsState extends State<_LinkedDetails>{
 List<Map<String,dynamic>> rows=[];double due=0;bool loading=true;RealtimeChannel? channel;
 @override void initState(){super.initState();_load();channel=Supabase.instance.client.channel('khata-detail-'+widget.link['id'].toString()).onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'khata_transactions',callback:(_)=>_load()).subscribe();}
 @override void dispose(){if(channel!=null)Supabase.instance.client.removeChannel(channel!);super.dispose();}
 Future<void> _load()async{try{final r=await Supabase.instance.client.from('khata_transactions').select('transaction_type,amount,note,created_at').eq('link_id',widget.link['id']).order('created_at',ascending:false);if(mounted)setState((){rows=r.map((e)=>Map<String,dynamic>.from(e)).toList();due=rows.fold<double>(0,(s,e)=>s+((e['transaction_type']=='credit'?1:-1)*(e['amount'] as num).toDouble()));loading=false;});}catch(_){if(mounted)setState(()=>loading=false);}}
 @override Widget build(BuildContext context){final phone=widget.retailer?(widget.link['customer_phone'] as String? ?? ''):(widget.link['retailer_phone'] as String? ?? '');return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
 Text('कुल बाकी: ₹'+money(due),style:TextStyle(color:due>0?red:green,fontWeight:FontWeight.w900)),
 if(widget.retailer)Row(children:[Expanded(child:FilledButton(onPressed:widget.onCredit,child:Text('उधार दर्ज करें'))),SizedBox(width:6),Expanded(child:OutlinedButton(onPressed:widget.onPayment,child:Text('वापसी दर्ज करें')))])else OutlinedButton(onPressed:widget.onPayment,child:Text('वापसी दर्ज करें')),
 if(widget.retailer&&phone.isNotEmpty)TextButton.icon(onPressed:()=>launchUrl(Uri.parse('https://wa.me/91'+phone.replaceAll(RegExp(r'[^0-9]'),'')+'?text='+Uri.encodeComponent('नमस्ते, आपके Bharat Saathi खाते का बकाया ₹'+money(due)+' है।')),mode:LaunchMode.externalApplication),icon:const Icon(Icons.chat),label:const Text('WhatsApp संदेश')),
 if(loading)LinearProgressIndicator()else ...rows.take(8).map((e)=>Text((e['transaction_type']=='credit'?'उधार +₹':'वापसी −₹')+money((e['amount'] as num).toDouble())+' • '+(e['note']??''),style:TextStyle(color:muted,fontSize:11)))
 ]);}
}
