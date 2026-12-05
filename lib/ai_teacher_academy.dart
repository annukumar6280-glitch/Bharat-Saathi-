import 'dart:convert';
import 'ai_teacher_curriculum.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image_picker/image_picker.dart';

class AiTeacherAcademyPage extends StatefulWidget {
  final bool supabaseAvailable;
  final bool english;
  const AiTeacherAcademyPage({super.key, required this.supabaseAvailable, required this.english});

  @override
  State<AiTeacherAcademyPage> createState() => _AiTeacherAcademyPageState();
}

class _AiTeacherAcademyPageState extends State<AiTeacherAcademyPage> with WidgetsBindingObserver {
  final _question = TextEditingController();
  final ImagePicker _imagePicker = ImagePicker();
  XFile? _selectedImage;
  final List<Map<String, dynamic>> _notebookEntries = <Map<String, dynamic>>[];
  String _voiceRecognizedText = '';
  bool _voiceQuestionSubmitted = false;
  Timer? _voiceFinalizeTimer;
  String _studentName = '';
  String _studentClass = '';
  String _learningPath = 'school';
  bool _teacherEnglish = false;
  int _selectedNotebookIndex = 0;
  String _otherLearningGoal = '';
  final Set<String> _learningGoals = <String>{};
  bool _profileLoaded = false;
  bool _showDailyGreeting = false;
  final GlobalKey _notebookSectionKey = GlobalKey();
  static const _skillCourseOptions = <String>[
    'कंप्यूटर', 'कोडिंग और प्रोग्रामिंग', 'तकनीकी स्किल', 'डिजिटल स्किल',
    'सामान्य ज्ञान', 'प्रतियोगी परीक्षा', 'नौकरी की तैयारी',
    'बिजनेस और उद्यमिता', 'कला और संगीत', 'व्यक्तित्व विकास',
  ];

  List<String> _subjectOptionsForClass(String studyClass) {
    if (studyClass == 'कॉलेज / विश्वविद्यालय') {
      return ['हिंदी', 'अंग्रेज़ी', 'गणित', 'भौतिक विज्ञान', 'रसायन विज्ञान',
        'जीव विज्ञान', 'कंप्यूटर साइंस', 'इतिहास', 'राजनीति विज्ञान',
        'अर्थशास्त्र', 'वाणिज्य', 'लेखांकन', 'कानून', 'मनोविज्ञान'];
    }
    if (studyClass == 'नौकरी / प्रतियोगी परीक्षा') {
      return ['हिंदी', 'अंग्रेज़ी', 'गणित', 'रीजनिंग', 'सामान्य ज्ञान',
        'सामान्य विज्ञान', 'भारतीय इतिहास', 'भूगोल', 'संविधान', 'करंट अफेयर्स'];
    }
    if (studyClass == 'स्वयं सीखना / अन्य') {
      return ['हिंदी', 'अंग्रेज़ी', 'गणित', 'विज्ञान', 'सामाजिक विज्ञान'];
    }
    final match = RegExp(r'कक्षा (\d+)').firstMatch(studyClass);
    final grade = int.tryParse(match?.group(1) ?? '') ?? 5;
    if (grade <= 2) return ['हिंदी', 'अंग्रेज़ी', 'गणित', 'पर्यावरण अध्ययन'];
    if (grade <= 5) return ['हिंदी', 'अंग्रेज़ी', 'गणित', 'पर्यावरण अध्ययन', 'सामान्य ज्ञान'];
    if (grade <= 8) return ['हिंदी', 'अंग्रेज़ी', 'गणित', 'विज्ञान', 'सामाजिक विज्ञान', 'संस्कृत'];
    if (grade <= 10) {
      return ['हिंदी', 'अंग्रेज़ी', 'गणित', 'विज्ञान', 'सामाजिक विज्ञान',
        'इतिहास', 'भूगोल', 'नागरिक शास्त्र', 'अर्थशास्त्र', 'संस्कृत'];
    }
    return ['हिंदी', 'अंग्रेज़ी', 'गणित', 'भौतिक विज्ञान', 'रसायन विज्ञान',
      'जीव विज्ञान', 'इतिहास', 'भूगोल', 'राजनीति विज्ञान', 'अर्थशास्त्र',
      'लेखांकन', 'व्यवसाय अध्ययन', 'कंप्यूटर साइंस', 'इन्फॉर्मेटिक्स प्रैक्टिसेज', 'संस्कृत'];
  }

  List<String> _availableLearningOptions(String studyClass, {String? path}) => (path ?? _learningPath) == 'school' ? _subjectOptionsForClass(studyClass) : _skillCourseOptions;

  String _courseForGoal(String goal) {
    if (goal == 'अंग्रेज़ी' || goal == 'English') return 'English Skills';
    if (goal == 'कंप्यूटर' || goal == 'डिजिटल स्किल' || goal == 'कोडिंग और प्रोग्रामिंग' || goal == 'तकनीकी स्किल' || goal == 'कंप्यूटर साइंस') return 'Computer & Digital Skills';
    if (goal == 'सामान्य ज्ञान' || goal == 'प्रतियोगी परीक्षा' || goal == 'गणित' || goal == 'विज्ञान' || goal == 'सामान्य विज्ञान') return 'Maths & General Knowledge';
    if (goal == 'बिजनेस और उद्यमिता' || goal == 'व्यवसाय अध्ययन' || goal == 'लेखांकन') return 'Business Skills';
    return goal;
  }
  static const _classOptions = <String>[
    'कक्षा 1', 'कक्षा 2', 'कक्षा 3', 'कक्षा 4', 'कक्षा 5', 'कक्षा 6',
    'कक्षा 7', 'कक्षा 8', 'कक्षा 9', 'कक्षा 10', 'कक्षा 11', 'कक्षा 12',
    'कॉलेज / विश्वविद्यालय', 'नौकरी / प्रतियोगी परीक्षा', 'स्वयं सीखना / अन्य',
  ];
  final SpeechToText _speech = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  final Stopwatch _voiceStopwatch = Stopwatch();
  Timer? _voiceTimer;
  bool _speechInitialized = false, _listening = false, _speaking = false;
  bool _voiceConversationMode = false;
  bool _micPointerHeld = false;
  int _voiceUsedSeconds = 0;
  int _voiceDailyLimitSeconds = 300;
  String _voicePlanTier = 'free';
  final Set<String> _completedQuizzes = {};
  bool _asking = false;
  String? _answer;
  String? _error;
  String _topic = 'English Skills';
  String _part = 'Level 1 • English Foundations';
  String _lesson = 'Alphabet and pronunciation';


  // Course -> Part -> Lesson curriculum. Keep each level selectable so learners
  // can study only the skill they need instead of being forced through one long list.
  static const _courseParts = AiTeacherCurriculum.courseParts;

  List<({String title, List<String> lessons})> get _selectedParts {
    final existing = _courseParts[_topic];
    if (existing != null) return existing;
    if (_teacherEnglish) {
      return [
        (title: 'Level 1 • Foundations', lessons: ['Introduction to $_topic', 'Key terms and concepts', 'Basic tools and methods', 'Simple everyday examples', 'Foundation practice']),
        (title: 'Level 2 • Core Skills', lessons: ['Core principles of $_topic', 'Step-by-step methods', 'Guided examples', 'Common beginner mistakes', 'Core skills practice']),
        (title: 'Level 3 • Building Confidence', lessons: ['Intermediate concepts', 'Using knowledge in real situations', 'Problem solving methods', 'Practice with feedback', 'Level review']),
        (title: 'Level 4 • Practical Application', lessons: ['Practical workflows', 'Tools and techniques', 'Real-world case studies', 'Independent exercises', 'Practical assessment']),
        (title: 'Level 5 • Advanced Skills', lessons: ['Advanced concepts', 'Complex problem solving', 'Planning and execution', 'Projects and case studies', 'Advanced assessment']),
        (title: 'Level 6 • Mastery', lessons: ['Expert methods and best practices', 'Independent project', 'Troubleshooting and improvement', 'Portfolio or practical demonstration', 'Final mastery assessment']),
      ];
    }
    return [
      (title: 'स्तर 1 • बुनियादी जानकारी', lessons: ['$_topic का परिचय', 'जरूरी शब्द और अर्थ', 'बुनियादी तरीके और साधन', 'रोजमर्रा के सरल उदाहरण', 'शुरुआती अभ्यास']),
      (title: 'स्तर 2 • मुख्य कौशल', lessons: ['$_topic के मुख्य सिद्धांत', 'काम करने के सही चरण', 'समझाए हुए उदाहरण', 'शुरुआती गलतियाँ और समाधान', 'मुख्य कौशल का अभ्यास']),
      (title: 'स्तर 3 • अभ्यास और समझ', lessons: ['मध्यम स्तर की अवधारणाएँ', 'वास्तविक जीवन में उपयोग', 'समस्या हल करने के तरीके', 'अभ्यास और सुधार', 'स्तर की पुनरावृत्ति']),
      (title: 'स्तर 4 • व्यावहारिक उपयोग', lessons: ['व्यावहारिक प्रक्रिया', 'जरूरी उपकरण और तकनीक', 'वास्तविक उदाहरण और केस स्टडी', 'स्वयं करने वाले अभ्यास', 'व्यावहारिक मूल्यांकन']),
      (title: 'स्तर 5 • उन्नत कौशल', lessons: ['उन्नत अवधारणाएँ', 'जटिल समस्याओं का समाधान', 'योजना बनाना और लागू करना', 'प्रोजेक्ट और केस स्टडी', 'उन्नत मूल्यांकन']),
      (title: 'स्तर 6 • विशेषज्ञ स्तर', lessons: ['विशेषज्ञ तरीके और अच्छे अभ्यास', 'स्वतंत्र प्रोजेक्ट', 'गलतियों की पहचान और सुधार', 'सीखे हुए कौशल का प्रदर्शन', 'अंतिम मूल्यांकन']),
    ];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadVoiceUsage();
    _loadProgress();
    _loadLearnerProfile();
    _loadNotebook();
    _tts.awaitSpeakCompletion(true);
    _tts.setSpeechRate(0.42);
    _tts.setPitch(1.02);
    _tts.setCompletionHandler(() { if (mounted) setState(() => _speaking = false); });
    _tts.setErrorHandler((_) { if (mounted) setState(() => _speaking = false); });
  }

  String get _accountId {
    try { return Supabase.instance.client.auth.currentUser?.id ?? 'guest'; }
    catch (_) { return 'guest'; }
  }

  String get _learnerProfileKey => 'bs_ai_teacher_profile_' + _accountId;

  String get _notebookKey => 'bs_ai_teacher_notebook_' + _accountId;

  String get _dailyGreetingKey => 'bs_ai_teacher_greeting_' + _accountId;

  Future<void> _loadNotebook() async {
    final prefs=await SharedPreferences.getInstance(),raw=prefs.getString(_notebookKey);
    if(raw==null||raw.isEmpty)return;
    try{
      final decoded=jsonDecode(raw);
      if(decoded is List){
        final migrated=decoded.whereType<Map>().map((e){final item=Map<String,dynamic>.from(e);item['id']??=DateTime.now().microsecondsSinceEpoch.toString();item['pinned']??=false;return item;}).toList();
        migrated.sort((x,y)=>(y['pinned']==true?1:0).compareTo(x['pinned']==true?1:0));        _notebookEntries..clear()..addAll(migrated);
        await prefs.setString(_notebookKey,jsonEncode(_notebookEntries));
        if(mounted)setState((){});
      }
    }catch(_){if(mounted)setState(()=>_error='पुरानी नोटबुक पढ़ने में समस्या आई; सेव डेटा हटाया नहीं गया है।');}
  }

  String _cleanNotebookText(String value) {
    var text = value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    text = text.replaceAll(String.fromCharCode(96), '');
    text = text.replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]+\)'), (m) => m[1] ?? '');
    text = text.replaceAll(RegExp(r'^\s{0,3}#{1,6}\s*', multiLine: true), '');
    text = text.replaceAll(RegExp(r'^\s*[-*•]\s+', multiLine: true), '');
    text = text.replaceAll(RegExp(r'^\s*\d+[.)]\s+', multiLine: true), '');
    text = text.replaceAll(RegExp(r'[*_~]{1,3}'), '');
    text = text.replaceAll(RegExp(r'^\s*[-_]{3,}\s*$', multiLine: true), '');
    text = text.replaceAll(RegExp(r'[ \t]+\n'), '\n');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  Future<void> _saveNotebookEntry(String question, String answer, {String? imageName, bool isLesson = false}) async {
    final entry = <String, dynamic>{
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'pinned': false,
      'type': isLesson ? 'lesson' : 'qa',
      'question': _cleanNotebookText(question),
      'answer': _cleanNotebookText(answer),
      'imageName': imageName,
      'createdAt': DateTime.now().toIso8601String(),
      'subject': _topic,
      'studyClass': _studentClass,
    };
    _notebookEntries.insert(0, entry);
    _notebookEntries.sort((a,b)=>(b['pinned']==true?1:0).compareTo(a['pinned']==true?1:0));
    if (_notebookEntries.length > 100) _notebookEntries.removeRange(100, _notebookEntries.length);
    _selectedNotebookIndex = _notebookEntries.indexOf(entry);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_notebookKey, jsonEncode(_notebookEntries));
    if (mounted) setState(() {});
  }

  Future<void> _persistNotebook() async {final p=await SharedPreferences.getInstance();await p.setString(_notebookKey,jsonEncode(_notebookEntries));}
  Future<void> _toggleNotebookPin(Map<String,dynamic> e) async {
    setState(()=>e['pinned']=e['pinned']!=true);
    _notebookEntries.sort((a,b)=>(b['pinned']==true?1:0).compareTo(a['pinned']==true?1:0));
    _selectedNotebookIndex=_notebookEntries.indexOf(e).clamp(0,math.max(0,_notebookEntries.length-1));
    await _persistNotebook();if(mounted)setState((){});
  }
  Future<void> _deleteNotebookEntry(Map<String,dynamic> e) async {
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('नोट डिलीट करें?'),content:const Text('सवाल और जवाब नोटबुक से हट जाएगा।'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('रद्द करें')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('डिलीट करें'))]));
    if(yes!=true)return;setState(() { _notebookEntries.remove(e); _selectedNotebookIndex=_selectedNotebookIndex.clamp(0,math.max(0,_notebookEntries.length-1)); });await _persistNotebook();
  }
  Future<void> _readNotebookEntry(Map<String,dynamic> e) async {
    final answer = _cleanNotebookText(e['answer']?.toString() ?? '');
    if (e['type'] == 'lesson') {
      await _speakText(answer);
    } else {
      await _speakText('सवाल। ' + _cleanNotebookText(e['question']?.toString() ?? '') + '। जवाब। ' + answer);
    }
  }

  Future<void> _chooseQuestionPhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.camera_alt_outlined), title: const Text('कैमरे से फोटो लें'), onTap: () => Navigator.pop(sheetContext, ImageSource.camera)),
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('गैलरी से फोटो चुनें'), onTap: () => Navigator.pop(sheetContext, ImageSource.gallery)),
      ])),
    );
    if (source == null) return;
    try {
      final image = await _imagePicker.pickImage(source: source, imageQuality: 72, maxWidth: 1600, maxHeight: 2200);
      if (image == null || !mounted) return;
      final bytes = await image.length();
      if (bytes > 4 * 1024 * 1024) {
        setState(() => _error = 'फोटो 4 MB से बड़ी है। कृपया छोटी या साफ फोटो चुनें।');
        return;
      }
      setState(() { _selectedImage = image; _error = null; });
    } catch (_) {
      if (mounted) setState(() => _error = 'फोटो नहीं खुल पाई। दोबारा कोशिश करें।');
    }
  }

  Future<void> _loadLearnerProfile() async {
    final prefs = await SharedPreferences.getInstance();
    _studentName = prefs.getString(_learnerProfileKey + '_name') ?? '';
    final today = DateTime.now().toIso8601String().substring(0, 10);
    _showDailyGreeting = _studentName.trim().isNotEmpty && prefs.getString(_dailyGreetingKey) != today;
    if (_showDailyGreeting) await prefs.setString(_dailyGreetingKey, today);
    _studentClass = prefs.getString(_learnerProfileKey + '_class') ?? '';
    _learningPath = prefs.getString(_learnerProfileKey + '_path') ?? 'school';
    _teacherEnglish = prefs.getBool(_learnerProfileKey + '_english') ?? widget.english;
    _otherLearningGoal = prefs.getString(_learnerProfileKey + '_other') ?? '';
    _learningGoals
      ..clear()
      ..addAll(prefs.getStringList(_learnerProfileKey + '_goals') ?? <String>[]);
    if (_learningGoals.isNotEmpty && !_learningGoals.contains(_topic)) {
      _topic = _courseForGoal(_learningGoals.first);
      _part = _selectedParts.first.title;
      _lesson = _selectedParts.first.lessons.first;
    }
    if (mounted) {
      setState(() => _profileLoaded = true);
      if (_studentName.trim().isEmpty || _learningGoals.isEmpty || (_learningPath == 'school' && _studentClass.isEmpty)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showLearnerProfileDialog(isRequired: true);
        });
      }
    }
  }

  Future<void> _showLearnerProfileDialog({bool isRequired = false}) async {
    final goals = Set<String>.from(_learningGoals);
    String selectedClass = _studentClass, selectedPath = _learningPath;
    bool selectedEnglish = _teacherEnglish;
    final otherController = TextEditingController(text: _otherLearningGoal);
    final nameController = TextEditingController(text: _studentName);
    final saved = await showDialog<bool>(context: context, barrierDismissible: !isRequired,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
        title: const Text('AI Teacher की पढ़ाई सेट करें'),
        content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('पढ़ाई की भाषा चुनें'),
          const SizedBox(height: 6),
          SegmentedButton<bool>(segments: const [ButtonSegment(value: false,label: Text('हिंदी')),ButtonSegment(value: true,label: Text('English'))],selected: {selectedEnglish},onSelectionChanged: (v)=>setDialogState(()=>selectedEnglish=v.first)),
          const SizedBox(height: 14),
          const Text('आप क्या सीखना चाहते हैं?'),
          DropdownButtonFormField<String>(initialValue:selectedPath,isExpanded:true,decoration:const InputDecoration(border:OutlineInputBorder(),labelText:'सीखने का रास्ता'),
            items:const [DropdownMenuItem(value:'school',child:Text('स्कूल की पढ़ाई')),DropdownMenuItem(value:'skills',child:Text('स्किल / दूसरी जानकारी'))],
            onChanged:(v)=>setDialogState(() { selectedPath=v??'school'; selectedClass=''; goals.clear(); })),
          const SizedBox(height: 12),
          TextField(controller:nameController,decoration:const InputDecoration(labelText:'आपका नाम',border:OutlineInputBorder())),
          if(selectedPath=='school') ...[
            const SizedBox(height:12),
            DropdownButtonFormField<String>(initialValue:selectedClass.isEmpty?null:selectedClass,isExpanded:true,decoration:const InputDecoration(labelText:'कक्षा चुनें',border:OutlineInputBorder()),
              items:_classOptions.where((v)=>v.startsWith('कक्षा ')).map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),
              onChanged:(v)=>setDialogState(() { selectedClass=v??''; goals.clear(); })),
          ],
          const SizedBox(height:12),
          Text(selectedPath=='school'?'कक्षा के विषय':'सीखने की स्किल',style:const TextStyle(fontWeight:FontWeight.w700)),
          if(selectedPath=='school'&&selectedClass.isEmpty)
            const Padding(padding:EdgeInsets.all(12),child:Text('पहले कक्षा चुनें, फिर उसी कक्षा के विषय दिखेंगे।'))
          else ..._availableLearningOptions(selectedClass, path: selectedPath).map((goal)=>CheckboxListTile(contentPadding:EdgeInsets.zero,dense:true,value:goals.contains(goal),title:Text(goal),controlAffinity:ListTileControlAffinity.leading,onChanged:(v)=>setDialogState(() { if(v==true){goals.add(goal);}else{goals.remove(goal);} }))),
          TextField(controller:otherController,decoration:InputDecoration(labelText:selectedPath=='school'?'दूसरा स्कूल विषय':'दूसरी स्किल',hintText:selectedPath=='school'?'जैसे विज्ञान, संस्कृत':'जैसे इलेक्ट्रॉनिक्स, नेटवर्किंग',border:const OutlineInputBorder())),
        ]))),
        actions:[
          if(!isRequired)TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:const Text('बाद में')),
          FilledButton(onPressed:(){
            if(nameController.text.trim().isEmpty||(selectedPath=='school'&&selectedClass.isEmpty)||(goals.isEmpty&&otherController.text.trim().isEmpty)){
              ScaffoldMessenger.of(dialogContext).showSnackBar(const SnackBar(content:Text('नाम, पढ़ाई का रास्ता और कम-से-कम एक विषय/स्किल चुनें।')));return;
            }
            Navigator.pop(dialogContext,true);
          },child:const Text('सेव करें'))
        ],
      )));
    if(saved==true){
      final name=nameController.text.trim(),other=otherController.text.trim();
      if(other.isNotEmpty)goals.add(other);
      final prefs=await SharedPreferences.getInstance();
      await prefs.setString(_learnerProfileKey+'_name',name);
      await prefs.setString(_learnerProfileKey+'_class',selectedPath=='school'?selectedClass:'');
      await prefs.setString(_learnerProfileKey+'_path',selectedPath);
      await prefs.setBool(_learnerProfileKey+'_english',selectedEnglish);
      await prefs.setString(_learnerProfileKey+'_other',other);
      await prefs.setStringList(_learnerProfileKey+'_goals',goals.toList());
      if(!mounted)return;
      setState((){
        _studentName=name;_studentClass=selectedPath=='school'?selectedClass:'';
        _learningPath=selectedPath;_teacherEnglish=selectedEnglish;_otherLearningGoal=other;
        _learningGoals..clear()..addAll(goals);
        _topic=_courseForGoal(goals.first);
        _part=_selectedParts.first.title;
        _lesson=_selectedParts.first.lessons.first;
        _answer=null;_error=null;
      });
    }
    nameController.dispose();otherController.dispose();
  }

  String get _learnerContext =>
      'Student name: $_studentName. Learning path: $_learningPath. Study level/class: ${_studentClass.isEmpty ? 'not applicable' : _studentClass}. '
      'Learning interests: ${_learningGoals.join(', ')}. '
      'Additional requested subject: ${_otherLearningGoal.isEmpty ? 'None' : _otherLearningGoal}. '
      'Selected subject/course: $_topic. Selected part: $_part. Selected lesson: $_lesson. '
      'If this is a custom subject, create a complete, accurate, age-appropriate curriculum for it. Adapt vocabulary, explanations, examples, lesson difficulty, homework and quiz difficulty to this learner. '
      'Address the learner by their first name naturally when helpful. Do not assume knowledge above their class level.';

  String get _voiceUsageKey {
    final userId = _accountId;
    final day = DateTime.now().toIso8601String().substring(0, 10);
    return 'bs_ai_teacher_voice_' + userId + '_' + day;
  }

  int get _voiceRemaining => (_voiceDailyLimitSeconds - _voiceUsedSeconds).clamp(0, _voiceDailyLimitSeconds).toInt();

  String get _progressKey {
    final userId = _accountId;
    return 'bs_ai_teacher_quiz_progress_' + userId;
  }

  Future<void> _loadProgress() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_progressKey) ?? <String>[];
    // Progress is tracked per lesson, not merely per course. Ignore legacy
    // course-only entries so the displayed 12-lesson total stays accurate.
    final completedLessons = saved.where((value) => value.split('::').length == 3).toSet();
    if (mounted) {
      setState(() {
        _completedQuizzes..clear()..addAll(completedLessons);
      });
    }
  }

  String get _voicePendingKey {
    final userId = _accountId;
    return 'bs_ai_teacher_voice_pending_' + userId;
  }
  String get _voicePendingSessionKey => _voicePendingKey + '_session';

  Future<bool> _refreshVoiceUsageFromServer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pending = prefs.getInt(_voicePendingKey) ?? 0;
      if (pending > 0) {
        var sessionId = prefs.getString(_voicePendingSessionKey);
        sessionId ??= '${_accountId}_${DateTime.now().microsecondsSinceEpoch}';
        await prefs.setString(_voicePendingSessionKey, sessionId);
        await Supabase.instance.client.rpc(
          'consume_ai_teacher_voice_seconds',
          params: {'p_seconds': pending.clamp(1, 1200).toInt(), 'p_session_id': sessionId},
        );
        await prefs.remove(_voicePendingKey);
        await prefs.remove(_voicePendingSessionKey);
      }
      final result = await Supabase.instance.client.rpc('get_ai_teacher_voice_usage');
      if (result is! List || result.isEmpty || result.first is! Map) {
        throw Exception('Invalid voice quota response');
      }
      final row = result.first as Map;
      final used = (row['used_seconds'] as num?)?.toInt() ?? 0;
      await prefs.setInt(_voiceUsageKey, used.clamp(0, 1200).toInt());
      if (mounted) setState(() { _voiceUsedSeconds = used.clamp(0, 1200).toInt(); _voiceDailyLimitSeconds = ((row['daily_limit_seconds'] as num?)?.toInt() ?? 300).clamp(300, 1200).toInt(); _voicePlanTier = row['plan_tier']?.toString() ?? 'free'; });
      return true;
    } catch (_) {
      if (mounted) setState(() => _error = 'वॉइस सीमा जाँचने के लिए इंटरनेट कनेक्शन जरूरी है।');
      return false;
    }
  }

  Future<void> _loadVoiceUsage() async {
    final prefs = await SharedPreferences.getInstance();
    final used = prefs.getInt(_voiceUsageKey) ?? 0;
    if (mounted) setState(() => _voiceUsedSeconds = used.clamp(0, 1200).toInt());
    await _refreshVoiceUsageFromServer();
  }

  Future<void> _finishVoiceSession() async {
    if (!_voiceStopwatch.isRunning) return;
    _voiceStopwatch.stop();
    final elapsed = _voiceStopwatch.elapsed.inSeconds;
    _voiceStopwatch.reset();
    var updated = (_voiceUsedSeconds + elapsed).clamp(0, _voiceDailyLimitSeconds).toInt();
    final prefs = await SharedPreferences.getInstance();
    if (elapsed > 0) {
      final pending = prefs.getInt(_voicePendingKey) ?? 0;
      final pendingSeconds = (pending + elapsed).clamp(1, 1200).toInt();
      final sessionId = '${Supabase.instance.client.auth.currentUser?.id ?? 'user'}_${DateTime.now().microsecondsSinceEpoch}';
      await prefs.setInt(_voicePendingKey, pendingSeconds);
      await prefs.setString(_voicePendingSessionKey, sessionId);
      try {
        final result = await Supabase.instance.client.rpc(
          'consume_ai_teacher_voice_seconds',
          params: {'p_seconds': pendingSeconds, 'p_session_id': sessionId},
        );
        if (result is! List || result.isEmpty || result.first is! Map) {
          throw Exception('Invalid voice quota response');
        }
        final row = result.first as Map;
        updated = ((row['used_seconds'] as num?)?.toInt() ?? updated).clamp(0, _voiceDailyLimitSeconds).toInt();
        _voiceDailyLimitSeconds = ((row['daily_limit_seconds'] as num?)?.toInt() ?? _voiceDailyLimitSeconds).clamp(300,1200).toInt();
        _voicePlanTier = row['plan_tier']?.toString() ?? _voicePlanTier;
        await prefs.setInt(_voiceUsageKey, updated);
        await prefs.remove(_voicePendingKey);
        await prefs.remove(_voicePendingSessionKey);
      } catch (_) {
        updated = _voiceDailyLimitSeconds;
        if (mounted) setState(() => _error = 'वॉइस उपयोग सर्वर से सिंक नहीं हुआ। इंटरनेट जुड़ने पर दोबारा जाँचें।');
      }
    }
    if (mounted) setState(() { _voiceUsedSeconds = updated; _listening = false; });
  }

  Future<void> _startVoiceInput() async {
    if (_listening) return;
    if (!await _refreshVoiceUsageFromServer()) return;
    if (!mounted) return;
    final remaining = _voiceRemaining;
    if (remaining <= 0) {
      setState(() => _error = 'आज की आपकी दैनिक वॉइस सीमा पूरी हो गई है।');
      return;
    }
    final microphone = await Permission.microphone.request();
    if (!mounted) return;
    if (!microphone.isGranted) {
      setState(() => _error = 'बोलकर सवाल पूछने के लिए माइक्रोफोन की अनुमति दें।');
      return;
    }
    if (!_speechInitialized) {      _speechInitialized = await _speech.initialize(
        onStatus: (status) {
          if (status == 'notListening') {
            _voiceFinalizeTimer?.cancel();
            if (_voiceConversationMode && _voiceRecognizedText.trim().isNotEmpty) {
              _voiceFinalizeTimer = Timer(const Duration(milliseconds: 350), _submitVoiceQuestion);
            } else {
              _finishVoiceSession();
            }
          }
        },
        onError: (_) {
          _voiceFinalizeTimer?.cancel();
          _voiceConversationMode = false;
          _finishVoiceSession();
          if (mounted) setState(() => _error = 'आवाज़ पहचान नहीं हो पाई। दोबारा कोशिश करें।');
        },
      );
      if (!mounted) return;
    }
    if (!_speechInitialized) {
      setState(() => _error = 'इस फोन में Speech Recognition उपलब्ध नहीं है।');
      return;
    }
    setState(() { _listening = true; _voiceConversationMode = true; });
    _voiceRecognizedText = '';
    _voiceQuestionSubmitted = false;
    _voiceStopwatch.start();
    try {
      await _speech.listen(
        onResult: (result) {
          if (result.recognizedWords.isNotEmpty) _voiceRecognizedText = result.recognizedWords;
          if (result.finalResult) {
            _voiceFinalizeTimer?.cancel();
            _speech.stop();
            _submitVoiceQuestion();
          }
        },
        listenOptions: SpeechListenOptions(
          localeId: _teacherEnglish ? 'en-IN' : 'hi-IN',
          listenFor: Duration(seconds: remaining),
          pauseFor: const Duration(seconds: 5),
        ),
      );
      if (!_micPointerHeld) await _releaseVoiceInput();
    } catch (_) {
      await _finishVoiceSession();
      if (mounted) setState(() => _error = 'माइक्रोफोन शुरू नहीं हो पाया।');
    }
  }

  Future<void> _releaseVoiceInput() async {
    if (!_listening) return;
    await _speech.stop();
    await _finishVoiceSession();
  }

  void _submitVoiceQuestion() {
    if (_voiceQuestionSubmitted || !_voiceConversationMode || _voiceRecognizedText.trim().isEmpty) return;
    _voiceQuestionSubmitted = true;
    _voiceConversationMode = false;
    _question.text = _voiceRecognizedText.trim();
    _handleVoiceQuestion();
  }

  Future<void> _handleVoiceQuestion() async {
    await _finishVoiceSession();
    if (!mounted) return;
    await _askTeacher();
    if (mounted && _answer != null) await _speakAnswer();
  }

  Future<void> _speakAnswer() async {if(_answer!=null)await _speakText(_answer!);}
  Future<void> _speakText(String text) async {
    final cleanText = _cleanNotebookText(text);
    if (cleanText.isEmpty) return;
    try {
      await _tts.stop();
      await _tts.setLanguage(_teacherEnglish ? 'en-IN' : 'hi-IN');
      await _tts.awaitSpeakCompletion(true);
      await _tts.setSpeechRate(_teacherEnglish ? 0.48 : 0.46);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
      final voices = await _tts.getVoices;
      if (voices is List) {
        final locale = _teacherEnglish ? 'en-IN' : 'hi-IN';
        final matches = voices.whereType<Map>().where((v) =>
          (v['locale']?.toString().toLowerCase() ?? '').replaceAll('_', '-') == locale.toLowerCase()
        ).toList();
        if (matches.isNotEmpty) {
          matches.sort((a, b) => ((b['quality'] is num ? b['quality'] as num : 0)
              .compareTo(a['quality'] is num ? a['quality'] as num : 0)));
          final voice = matches.first;
          if (voice['name'] != null && voice['locale'] != null) {
            await _tts.setVoice({'name': voice['name'].toString(), 'locale': voice['locale'].toString()});
          }
        }
      }
      if (!mounted) return;
      setState(() => _speaking = true);
      final sentences = cleanText
          .replaceAllMapped(RegExp(r'([.!?।])\s+'), (m) => m.group(1)! + '\u0000')
          .split('\u0000');
      var chunk = '';
      for (final sentence in sentences) {
        final part = sentence.trim();
        if (part.isEmpty) continue;
        if (chunk.isNotEmpty && chunk.length + part.length + 1 > 3500) {
          if (!mounted) break;
          await _tts.speak(chunk);
          chunk = '';
        }
        chunk = chunk.isEmpty ? part : chunk + ' ' + part;
      }
      if (mounted && chunk.isNotEmpty) await _tts.speak(chunk);
      if (mounted) setState(() => _speaking = false);
    } catch (_) {
      if (mounted) {
        setState(() {
          _speaking = false;
          _error = 'इस फोन में चुनी गई भाषा की आवाज़ उपलब्ध नहीं है।';
        });
      }
    }
  }



  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _voiceStopwatch.isRunning) {
      if (_listening) _speech.stop();
      if (_speaking) _tts.stop();
      _voiceTimer?.cancel();
      _voiceTimer = null;
      _finishVoiceSession();
      if (mounted) setState(() { _listening = false; _speaking = false; });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _voiceTimer?.cancel();
    _voiceFinalizeTimer?.cancel();
    _speech.cancel();
    _tts.stop();
    _question.dispose();
    super.dispose();
  }

  Future<void> _askTeacher({bool isLesson = false}) async {
    final question = _question.text.trim();
    final image = _selectedImage;
    if (question.isEmpty && image == null) {
      if (mounted) setState(() => _error = 'सवाल लिखें या किताब के पेज की फोटो लगाएँ।');
      return;
    }
    if (!widget.supabaseAvailable || Supabase.instance.client.auth.currentUser == null) {
      if (mounted) setState(() => _error = 'AI टीचर से सवाल पूछने के लिए पहले Bharat Saathi में लॉगिन करें।');
      return;
    }
    setState(() { _asking = true; _error = null; _answer = null; });
    try {
      String? imageBase64;
      String? imageMimeType;
      if (image != null) {
        imageBase64 = base64Encode(await image.readAsBytes());
        final lowerPath = image.path.toLowerCase();
        imageMimeType = lowerPath.endsWith('.png') ? 'image/png'
            : lowerPath.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
      }
      final promptQuestion = question.isEmpty
          ? 'इस किताब के फोटो में लिखे विषय को पहचानकर ${_studentClass.isEmpty ? 'शुरुआती स्तर' : _studentClass + ' के स्तर'} पर सरल भाषा में समझाएँ। मुख्य बिंदु, उदाहरण और अभ्यास भी दें।'
          : question;
      final response = await Supabase.instance.client.functions.invoke(
        'ai-teacher-assistant',
        body: {
          'question': _learnerContext + '\nLearner question: ' + promptQuestion,
          'course': _topic,
          'part': _part,
          'lesson': _lesson,
          'language': _teacherEnglish ? 'English' : 'Hindi',
          if (imageBase64 != null) 'imageBase64': imageBase64,
          if (imageMimeType != null) 'imageMimeType': imageMimeType,
        },
      );
      final data = response.data;
      if (data is! Map || data['answer'] is! String) {
        throw Exception(data is Map && data['error'] is String
            ? data['error'] : 'AI टीचर से सही जवाब नहीं मिला।');
      }
      final answer = _cleanNotebookText(data['answer'] as String);
      if (!mounted) return;
      setState(() { _answer = answer; _question.clear(); _selectedImage = null; });
      await _saveNotebookEntry(
        isLesson ? 'आज का लेसन: $_lesson' : (question.isEmpty ? 'अपलोड की गई किताब की फोटो' : question),
        answer,
        imageName: image?.name,
        isLesson: isLesson,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'जवाब नहीं मिल पाया: ' + e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Teacher'),
        actions: [
          IconButton(
            tooltip: 'विद्यार्थी की जानकारी',
            onPressed: () => _showLearnerProfileDialog(),
            icon: const Icon(Icons.account_circle_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (!_profileLoaded) const LinearProgressIndicator(),
          if (_showDailyGreeting && _studentName.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('नमस्ते, $_studentName',
                style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.blueGrey)),
            ),
          Row(key: _notebookSectionKey, children:[const Icon(Icons.edit_note_rounded,size:26),const SizedBox(width:8),const Expanded(child:Text('आपकी पढ़ाई की नोटबुक',style:TextStyle(fontSize:18,fontWeight:FontWeight.w900))),Text('${_notebookEntries.length} नोट्स',style:const TextStyle(fontSize:12,color:Colors.blueGrey))]),
          const SizedBox(height:8),
          if(_notebookEntries.isEmpty) Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(children:const[Icon(Icons.menu_book_outlined,size:42,color:Colors.blueGrey),SizedBox(height:8),Text('अभी आपकी नोटबुक खाली है',style:TextStyle(fontWeight:FontWeight.w700)),Text('AI Teacher से सवाल पूछें। सवाल और जवाब अपने-आप सेव होंगे।',textAlign:TextAlign.center)])))
          else ...[
            Card(child:Padding(padding:const EdgeInsets.all(10),child:Row(children:[const Text('नोट नंबर'),const SizedBox(width:10),Expanded(child:DropdownButtonFormField<int>(initialValue:_selectedNotebookIndex.clamp(0,_notebookEntries.length-1),isExpanded:true,decoration:const InputDecoration(isDense:true,border:OutlineInputBorder()),items:List.generate(_notebookEntries.length,(i)=>DropdownMenuItem(value:i,child:Text('${i+1}. ${_notebookEntries[i]['question']??'नोट'}',maxLines:1,overflow:TextOverflow.ellipsis))),onChanged:(v)=>setState(()=>_selectedNotebookIndex=v??0)))]))),
            Builder(builder:(context){final e=_notebookEntries[_selectedNotebookIndex.clamp(0,_notebookEntries.length-1)];return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Row(children:[Expanded(child:Text('नोट ${_selectedNotebookIndex+1}',style:const TextStyle(fontWeight:FontWeight.w900,fontSize:16))),IconButton(tooltip:'पिन करें',onPressed:()=>_toggleNotebookPin(e),icon:Icon(e['pinned']==true?Icons.push_pin:Icons.push_pin_outlined)),IconButton(tooltip:'नोट सुनें',onPressed:()=>_readNotebookEntry(e),icon:const Icon(Icons.volume_up_outlined)),IconButton(tooltip:'डिलीट',onPressed:()=>_deleteNotebookEntry(e),icon:const Icon(Icons.delete_outline,color:Colors.red))]),
              const Text('आपका सवाल',style:TextStyle(fontWeight:FontWeight.w800,color:Colors.indigo)),const SizedBox(height:5),SelectableText(e['question']?.toString()??'',style:const TextStyle(fontWeight:FontWeight.w600,height:1.4)),const Divider(height:22),
              const Text('AI Teacher का जवाब',style:TextStyle(fontWeight:FontWeight.w800,color:Colors.deepPurple)),const SizedBox(height:5),SelectableText(e['answer']?.toString()??'',style:const TextStyle(height:1.55)),const SizedBox(height:8),
              Row(children:[OutlinedButton.icon(onPressed:_selectedNotebookIndex>0?()=>setState(()=>_selectedNotebookIndex--):null,icon:const Icon(Icons.chevron_left),label:const Text('पिछला')),const Spacer(),OutlinedButton.icon(onPressed:_selectedNotebookIndex<_notebookEntries.length-1?()=>setState(()=>_selectedNotebookIndex++):null,icon:const Icon(Icons.chevron_right),label:const Text('अगला'))])
            ])));}),
          ],
          const SizedBox(height: 18),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(children: [
                if (_selectedImage != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: .07),
                      borderRadius: BorderRadius.circular(10)),
                    child: Row(children: [
                      const Icon(Icons.image_outlined, size: 19),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_selectedImage!.name, overflow: TextOverflow.ellipsis)),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _selectedImage = null),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ]),
                  ),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  IconButton.filledTonal(
                    tooltip: 'गैलरी से फोटो जोड़ें',
                    onPressed: _asking ? null : _chooseQuestionPhoto,
                    icon: const Icon(Icons.photo_library_outlined),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: TextField(
                    controller: _question,
                    minLines: 2,
                    maxLines: 4,
                    textInputAction: TextInputAction.newline,
                    decoration: const InputDecoration(
                      hintText: 'यहाँ अपना सवाल लिखें…',
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.all(10),
                    ),
                  )),
                  const SizedBox(width: 6),
                  Listener(
                    onPointerDown: (_) {
                      _micPointerHeld = true;
                      if (!_asking && !_listening) _startVoiceInput();
                    },
                    onPointerUp: (_) {
                      _micPointerHeld = false;
                      if (_listening) _releaseVoiceInput();
                    },
                    onPointerCancel: (_) {
                      _micPointerHeld = false;
                      if (_listening) _releaseVoiceInput();
                    },
                    child: IconButton.filledTonal(
                      tooltip: _listening ? 'बोलना पूरा होने पर छोड़ें' : 'बोलकर सवाल पूछें',
                      onPressed: () {},
                      icon: Icon(_listening ? Icons.mic_rounded : Icons.mic_none_rounded),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                SizedBox(width: double.infinity, child: FilledButton.icon(
                  onPressed: _asking ? null : _askTeacher,
                  icon: _asking
                    ? const SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.send_rounded),
                  label: Text(_asking ? 'जवाब तैयार हो रहा है…' : 'पूछें'),
                )),
                if (_error != null)
                  Padding(padding: const EdgeInsets.only(top: 8),
                    child: Align(alignment: Alignment.centerLeft,
                      child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)))),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          const Text('आपके सवाल और AI Teacher के जवाब इस फोन में नोटबुक में सेव रहेंगे, ताकि आप बाद में दोबारा पढ़ सकें।',
            style: TextStyle(color: Colors.blueGrey, fontSize: 11, height: 1.4)),
        ],
      ),
    );
  }
}

class AnimatedTeacherAvatar extends StatelessWidget {
  final bool speaking;
  final bool listening;
  const AnimatedTeacherAvatar({super.key, required this.speaking, required this.listening});

  @override
  Widget build(BuildContext context) {
    final statusColor = speaking ? const Color(0xFF16A34A) : listening ? const Color(0xFF2563EB) : const Color(0xFF64748B);
    return SizedBox(
      height: 280,
      width: 230,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Image.asset(
              'assets/images/ai_teacher_portrait.jpg',
              width: 230,
              height: 280,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              errorBuilder: (context, error, stackTrace) => Container(
                width: 230, height: 280, color: const Color(0xFFE8EEFF),
                alignment: Alignment.center,
                child: const Icon(Icons.school_rounded, size: 76, color: Color(0xFF304A8A)),
              ),
            ),
          ),
          Positioned(
            bottom: 9,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: statusColor, width: 1.4),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                Text(speaking ? 'समझा रही हूँ…' : listening ? 'सुन रही हूँ…' : 'आपकी AI टीचर',
                  style: TextStyle(color: statusColor, fontWeight: FontWeight.w800, fontSize: 12)),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

