
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sensors_plus/sensors_plus.dart';

const apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://10.0.2.2:8000',
);

const campus = LatLng(8.8575, 76.6680); // Approximate campus fallback
const bg = Color(0xFF080B12);
const panelColor = Color(0xFF111827);
const cyan = Color(0xFF00D9FF);

void main() => runApp(const QuickSOSApp());

class QuickSOSApp extends StatelessWidget {
  const QuickSOSApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Quick SOS Campus',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: cyan,
          brightness: Brightness.dark,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: bg,
          foregroundColor: Colors.white,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: panelColor,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      home: const LoginPage(),
    );
  }
}

// --------------------------------------------------
// API CLIENT
// --------------------------------------------------

class Api {
  static String? token;
  static Map<String, dynamic>? user;

  static Map<String, String> get headers => {
    'Content-Type': 'application/json',
    if (token != null) 'Authorization': 'Bearer $token',
  };

  static dynamic decode(http.Response response) {
    dynamic body;

    try {
      body = jsonDecode(response.body);
    } catch (_) {
      body = {'detail': response.body};
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = body is Map ? body['detail'] : null;
      throw Exception(
        detail?.toString() ?? 'Request failed (${response.statusCode})',
      );
    }

    return body;
  }

  static Future<dynamic> post(
      String path,
      Map<String, dynamic> body, {
        bool auth = true,
      }) async {
    final response = await http.post(
      Uri.parse('$apiBaseUrl$path'),
      headers: auth
          ? headers
          : {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );

    return decode(response);
  }

  static Future<dynamic> get(String path) async {
    final response = await http.get(
      Uri.parse('$apiBaseUrl$path'),
      headers: headers,
    );

    return decode(response);
  }

  static Future<dynamic> patch(
      String path,
      Map<String, dynamic> body,
      ) async {
    final response = await http.patch(
      Uri.parse('$apiBaseUrl$path'),
      headers: headers,
      body: jsonEncode(body),
    );

    return decode(response);
  }

  static Future<dynamic> delete(String path) async {
    final response = await http.delete(
      Uri.parse('$apiBaseUrl$path'),
      headers: headers,
    );

    return decode(response);
  }

  static Future<void> saveSession(
      Map<String, dynamic> data,
      ) async {
    token = data['access_token'] as String;
    user = Map<String, dynamic>.from(data['user'] as Map);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('access_token', token!);
    await prefs.setString('user_json', jsonEncode(user));
  }

  static Future<bool> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    token = prefs.getString('access_token');

    final raw = prefs.getString('user_json');

    if (token == null || raw == null) return false;

    user = Map<String, dynamic>.from(jsonDecode(raw));

    try {
      await get('/me');
      return true;
    } catch (_) {
      await logout();
      return false;
    }
  }

  static Future<void> logout() async {
    token = null;
    user = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('access_token');
    await prefs.remove('user_json');
  }
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

Widget inputField(
    TextEditingController controller,
    String label, {
      bool obscure = false,
      TextInputType type = TextInputType.text,
    }) {
  return TextField(
    controller: controller,
    obscureText: obscure,
    keyboardType: type,
    decoration: InputDecoration(labelText: label),
  );
}

Widget panel(Widget child) {
  return Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: panelColor,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white10),
    ),
    child: child,
  );
}

// --------------------------------------------------
// LOGIN
// --------------------------------------------------

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final idController = TextEditingController();
  final passwordController = TextEditingController();

  bool isAdmin = false;
  bool busy = false;
  bool restoring = true;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final ok = await Api.restoreSession();

    if (!mounted) return;

    setState(() => restoring = false);

    if (ok) _goDashboard();
  }

  void _goDashboard() {
    final isAdminUser = Api.user?['role'] == 'admin';

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => isAdminUser
            ? const AdminDashboard()
            : const StudentDashboard(),
      ),
    );
  }

  Future<void> _login() async {
    if (idController.text.trim().isEmpty ||
        passwordController.text.isEmpty) {
      showMessage(context, 'Enter your login details.');
      return;
    }

    setState(() => busy = true);

    try {
      final result = await Api.post(
        isAdmin ? '/auth/admin/login' : '/auth/student/login',
        isAdmin
            ? {
          'email': idController.text.trim(),
          'password': passwordController.text,
        }
            : {
          'register_number': idController.text.trim(),
          'password': passwordController.text,
        },
        auth: false,
      );

      await Api.saveSession(
        Map<String, dynamic>.from(result),
      );

      if (mounted) _goDashboard();
    } catch (e) {
      if (mounted) {
        showMessage(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    idController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(
                    Icons.health_and_safety,
                    color: cyan,
                    size: 72,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'QUICK SOS CAMPUS',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Campus Safety • UKFCET Parippally',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60),
                  ),
                  const SizedBox(height: 32),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        label: Text('Student'),
                        icon: Icon(Icons.school),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text('Admin'),
                        icon: Icon(Icons.admin_panel_settings),
                      ),
                    ],
                    selected: {isAdmin},
                    onSelectionChanged: (values) {
                      setState(() {
                        isAdmin = values.first;
                        idController.clear();
                        passwordController.clear();
                      });
                    },
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: idController,
                    keyboardType: isAdmin
                        ? TextInputType.emailAddress
                        : TextInputType.text,
                    decoration: InputDecoration(
                      labelText:
                      isAdmin ? 'Admin email' : 'Register number',
                      prefixIcon: Icon(
                        isAdmin ? Icons.email_outlined : Icons.badge_outlined,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: passwordController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      prefixIcon: Icon(Icons.lock_outline),
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: busy || restoring ? null : _login,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        restoring
                            ? 'Checking session...'
                            : busy
                            ? 'Signing in...'
                            : 'Login',
                      ),
                    ),
                  ),
                  if (!isAdmin)
                    TextButton(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const RegisterPage(),
                        ),
                      ),
                      child: const Text('Create student account'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --------------------------------------------------
// STUDENT REGISTRATION
// --------------------------------------------------

class RegisterPage extends StatefulWidget {
  const RegisterPage({super.key});

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final name = TextEditingController();
  final registerNumber = TextEditingController();
  final department = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();

  bool busy = false;

  Future<void> _register() async {
    if ([
      name,
      registerNumber,
      department,
      email,
      password,
    ].any((c) => c.text.trim().isEmpty)) {
      showMessage(context, 'Please complete every field.');
      return;
    }

    if (password.text.length < 8) {
      showMessage(context, 'Password must contain at least 8 characters.');
      return;
    }

    setState(() => busy = true);

    try {
      final result = await Api.post(
        '/auth/student/register',
        {
          'name': name.text.trim(),
          'register_number': registerNumber.text.trim(),
          'department': department.text.trim(),
          'email': email.text.trim(),
          'password': password.text,
        },
        auth: false,
      );

      await Api.saveSession(
        Map<String, dynamic>.from(result),
      );

      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder: (_) => const StudentDashboard(),
          ),
              (_) => false,
        );
      }
    } catch (e) {
      if (mounted) {
        showMessage(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    name.dispose();
    registerNumber.dispose();
    department.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Student registration')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          inputField(name, 'Student name'),
          const SizedBox(height: 12),
          inputField(registerNumber, 'Register number'),
          const SizedBox(height: 12),
          inputField(department, 'Department / class'),
          const SizedBox(height: 12),
          inputField(
            email,
            'Email address',
            type: TextInputType.emailAddress,
          ),
          const SizedBox(height: 12),
          inputField(
            password,
            'Password (minimum 8 characters)',
            obscure: true,
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: busy ? null : _register,
            child: Text(busy ? 'Creating account...' : 'Register'),
          ),
        ],
      ),
    );
  }
}

// --------------------------------------------------
// STUDENT DASHBOARD
// --------------------------------------------------

class StudentDashboard extends StatefulWidget {
  const StudentDashboard({super.key});

  @override
  State<StudentDashboard> createState() => _StudentDashboardState();
}

class _StudentDashboardState extends State<StudentDashboard> {
  List<dynamic> alerts = [];
  List<dynamic> contacts = [];

  bool loading = true;
  bool sending = false;
  bool shakeToSos = false;
  bool guardianMode = false;
  bool demoMode = false;
  String campusSafetyStatus = 'Safe';
  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;
  DateTime _lastShake = DateTime.fromMillisecondsSinceEpoch(0);
  final List<Map<String, dynamic>> demoAlerts = [];

  int countdown = 5;
  Timer? timer;

  String emergencyType = 'Medical Emergency';
  Position? position;

  String locationLabel =
      'UKFCET, Parippally (campus fallback)';

  final contactName = TextEditingController();
  final contactPhone = TextEditingController();
  final contactRelationship = TextEditingController();

  final emergencyTypes = const [
    'Medical Emergency',
    'Accident',
    'Feeling Unsafe',
    'Lost',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    _load();
    _loadSafetyPreferences();
  }

  Future<void> _loadSafetyPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      shakeToSos = prefs.getBool('shake_to_sos') ?? false;
      guardianMode = prefs.getBool('guardian_mode') ?? false;
      demoMode = prefs.getBool('demo_mode') ?? false;
      campusSafetyStatus = prefs.getString('campus_safety_status') ?? 'Safe';
    });
    _updateShakeListener();
  }

  Future<void> _saveSafetySetting(String key, dynamic value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value is bool) await prefs.setBool(key, value);
    if (value is String) await prefs.setString(key, value);
  }

  void _updateShakeListener() {
    _accelerometerSubscription?.cancel();
    _accelerometerSubscription = null;
    if (!shakeToSos) return;
    _accelerometerSubscription = accelerometerEventStream().listen((event) {
      final magnitude = math.sqrt(event.x * event.x + event.y * event.y + event.z * event.z);
      final now = DateTime.now();
      if (magnitude > 22 &&
          now.difference(_lastShake) > const Duration(seconds: 3) &&
          timer == null && !sending) {
        _lastShake = now;
        if (mounted) {
          showMessage(context, 'Shake detected. SOS countdown started.');
          _startSOS();
        }
      }
    }, onError: (_) {
      if (mounted) showMessage(context, 'Motion sensor is unavailable on this device.');
    });
  }

  @override
  void dispose() {
    _accelerometerSubscription?.cancel();
    timer?.cancel();
    contactName.dispose();
    contactPhone.dispose();
    contactRelationship.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final resultAlerts = await Api.get('/alerts/mine');
      final resultContacts = await Api.get('/contacts');

      if (!mounted) return;

      setState(() {
        alerts = resultAlerts as List;
        contacts = resultContacts as List;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => loading = false);
      showMessage(
        context,
        e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  Future<void> _getLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        showMessage(
          context,
          'Location is off. Campus fallback will be used.',
        );
        return;
      }

      var permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        showMessage(
          context,
          'GPS permission denied. Campus fallback will be used.',
        );
        return;
      }

      final result = await Geolocator.getCurrentPosition();

      if (!mounted) return;

      setState(() {
        position = result;
        locationLabel = 'Device GPS location';
      });
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Unable to retrieve device location.');
      }
    }
  }

  void _startSOS() {
    if (sending || timer != null) return;

    setState(() => countdown = 5);

    timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        timer = null;
        return;
      }

      if (countdown <= 1) {
        t.cancel();
        timer = null;
        setState(() => countdown = 0);
        _sendSOS();
      } else {
        setState(() => countdown--);
      }
    });
  }

  void _cancelSOS() {
    timer?.cancel();
    timer = null;
    setState(() => countdown = 5);
  }

  Future<void> _sendSOS() async {
    setState(() => sending = true);

    if (demoMode) {
      demoAlerts.insert(0, {
        'emergency_type': emergencyType,
        'status': 'demo',
        'location_label': locationLabel,
        'created_at': DateTime.now().toLocal().toString(),
      });
      if (mounted) {
        showMessage(context, 'DEMO: SOS preview created. No alert was sent to the server.');
        setState(() { sending = false; countdown = 5; });
      }
      return;
    }

    try {
      await Api.post('/alerts', {
        'emergency_type': emergencyType,
        'details': 'SOS submitted from Quick SOS Campus',
        'latitude': position?.latitude,
        'longitude': position?.longitude,
        'location_label': locationLabel,
      });

      if (!mounted) return;

      showMessage(
        context,
        'SOS alert saved. Admin can view the alert.',
      );

      await _load();
    } catch (e) {
      if (mounted) {
        showMessage(
          context,
          'Could not save SOS: ${e.toString().replaceFirst('Exception: ', '')}',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          sending = false;
          countdown = 5;
        });
      }
    }
  }

  Future<void> _addContact() async {
    if (contactName.text.trim().isEmpty ||
        contactPhone.text.trim().isEmpty) {
      showMessage(context, 'Enter contact name and phone number.');
      return;
    }

    try {
      await Api.post('/contacts', {
        'name': contactName.text.trim(),
        'phone': contactPhone.text.trim(),
        'relationship': contactRelationship.text.trim().isEmpty
            ? null
            : contactRelationship.text.trim(),
      });

      contactName.clear();
      contactPhone.clear();
      contactRelationship.clear();

      await _load();

      if (mounted) showMessage(context, 'Contact saved.');
    } catch (e) {
      if (mounted) {
        showMessage(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  Future<void> _deleteContact(int id) async {
    try {
      await Api.delete('/contacts/$id');
      await _load();
    } catch (e) {
      if (mounted) {
        showMessage(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  Future<void> _logout() async {
    timer?.cancel();
    await Api.logout();

    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginPage()),
          (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentLocation = position == null
        ? campus
        : LatLng(position!.latitude, position!.longitude);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Student safety'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
          IconButton(onPressed: _logout, icon: const Icon(Icons.logout)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Hi, ${Api.user?['name'] ?? 'Student'}',
                    style: const TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${Api.user?['register_number'] ?? ''} • '
                        '${Api.user?['department'] ?? ''}',
                    style: const TextStyle(color: Colors.white60),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'UIT, UKFCET, Parippally',
                    style: TextStyle(color: cyan),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // SOS
            panel(
              Column(
                children: [
                  const Text(
                    'EMERGENCY SOS',
                    style: TextStyle(
                      color: cyan,
                      letterSpacing: 2,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    value: emergencyType,
                    decoration: const InputDecoration(
                      labelText: 'Emergency type',
                    ),
                    items: emergencyTypes
                        .map((type) => DropdownMenuItem(
                      value: type,
                      child: Text(type),
                    ))
                        .toList(),
                    onChanged: (value) {
                      setState(() {
                        emergencyType = value ?? emergencyTypes.first;
                      });
                    },
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: 156,
                    height: 156,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.red.shade800,
                        shape: const CircleBorder(),
                      ),
                      onPressed: sending ? null : _startSOS,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.sos, size: 45),
                          Text(
                            countdown < 5 ? '$countdown' : 'SOS',
                            style: const TextStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (timer != null)
                    OutlinedButton(
                      onPressed: _cancelSOS,
                      child: const Text('Cancel countdown'),
                    ),
                  if (sending) const CircularProgressIndicator(),
                  const SizedBox(height: 8),
                  const Text(
                    'Creates a database alert. Does not automatically call '
                        'emergency services.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Campus location and map
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'CAMPUS LOCATION',
                    style: TextStyle(
                      color: cyan,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(locationLabel),
                  if (position != null)
                    Text(
                      '${position!.latitude}, ${position!.longitude}',
                      style: const TextStyle(color: Colors.white60),
                    ),
                  OutlinedButton.icon(
                    onPressed: _getLocation,
                    icon: const Icon(Icons.my_location),
                    label: const Text('Use device GPS'),
                  ),
                  SizedBox(
                    height: 220,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: FlutterMap(
                        options: MapOptions(
                          initialCenter: currentLocation,
                          initialZoom: 15,
                        ),
                        children: [
                          TileLayer(
                            urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName:
                            'in.vikastra.quicksoscampus',
                          ),
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: currentLocation,
                                width: 44,
                                height: 44,
                                child: const Icon(
                                  Icons.location_pin,
                                  color: Colors.red,
                                  size: 42,
                                ),
                              ),
                            ],
                          ),
                          const RichAttributionWidget(
                            attributions: [
                              TextSourceAttribution(
                                '© OpenStreetMap contributors',
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Campus marker is approximate until verified. '
                        'GPS coordinates are shown only when obtained from device.',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Campus safety, safe zones, guardian and demo controls
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('CAMPUS SAFETY STATUS', style: TextStyle(color: cyan, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: campusSafetyStatus,
                    decoration: const InputDecoration(labelText: 'Current campus status'),
                    items: const [
                      DropdownMenuItem(value: 'Safe', child: Text('Safe / Normal')),
                      DropdownMenuItem(value: 'Caution', child: Text('Caution')),
                      DropdownMenuItem(value: 'Emergency', child: Text('Emergency reported')),
                    ],
                    onChanged: (value) async {
                      if (value == null) return;
                      setState(() => campusSafetyStatus = value);
                      await _saveSafetySetting('campus_safety_status', value);
                      showMessage(context, 'Status saved on this device. It is not broadcast to other students.');
                    },
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Shake-to-SOS'),
                    subtitle: const Text('Shake the phone firmly to start the 5-second SOS countdown.'),
                    value: shakeToSos,
                    onChanged: (value) async {
                      setState(() => shakeToSos = value);
                      await _saveSafetySetting('shake_to_sos', value);
                      _updateShakeListener();
                    },
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Guardian Mode'),
                    subtitle: const Text('Keep guardian mode enabled on this device; trusted contacts are managed below.'),
                    value: guardianMode,
                    onChanged: (value) async {
                      setState(() => guardianMode = value);
                      await _saveSafetySetting('guardian_mode', value);
                      showMessage(context, value ? 'Guardian Mode enabled on this device.' : 'Guardian Mode disabled.');
                    },
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Demo Mode'),
                    subtitle: const Text('Preview SOS without saving a real alert to the backend.'),
                    value: demoMode,
                    onChanged: (value) async {
                      setState(() => demoMode = value);
                      await _saveSafetySetting('demo_mode', value);
                    },
                  ),
                  const Divider(color: Colors.white12),
                  const Text('SAFE ZONES', style: TextStyle(color: cyan, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  const Text('Campus main building • Approximate campus reference point'),
                  const Text('Main gate • Verify the real location with campus administration'),
                  const Text('Security / help desk • Add the verified desk location before real use'),
                  const SizedBox(height: 12),
                  const Text('NEARBY HELP POINTS', style: TextStyle(color: cyan, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.local_hospital_outlined, color: cyan),
                    title: Text('Medical help'),
                    subtitle: Text('Use the verified campus/nearby medical contact. Location not configured.'),
                  ),
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.security_outlined, color: cyan),
                    title: Text('Campus security'),
                    subtitle: Text('Ask campus administration to configure the real security desk details.'),
                  ),
                  if (demoAlerts.isNotEmpty) ...[
                    const Divider(color: Colors.white12),
                    const Text('DEMO SOS PREVIEWS', style: TextStyle(color: cyan, fontWeight: FontWeight.bold)),
                    for (final demoAlert in demoAlerts)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.science_outlined, color: Colors.orange),
                        title: Text(demoAlert['emergency_type'].toString()),
                        subtitle: Text('${demoAlert['location_label']}\n${demoAlert['created_at']}'),
                        trailing: const Text('DEMO'),
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Trusted contacts
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'TRUSTED CONTACTS',
                    style: TextStyle(
                      color: cyan,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  inputField(contactName, 'Contact name'),
                  const SizedBox(height: 8),
                  inputField(
                    contactPhone,
                    'Phone number',
                    type: TextInputType.phone,
                  ),
                  const SizedBox(height: 8),
                  inputField(
                    contactRelationship,
                    'Relationship (optional)',
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    onPressed: _addContact,
                    icon: const Icon(Icons.person_add),
                    label: const Text('Save contact'),
                  ),
                  for (final contact in contacts)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(contact['name'] ?? ''),
                      subtitle: Text(contact['phone'] ?? ''),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () =>
                            _deleteContact(contact['id'] as int),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // History
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'MY SOS HISTORY',
                    style: TextStyle(
                      color: cyan,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (loading) const LinearProgressIndicator(),
                  if (!loading && alerts.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('No SOS alerts recorded yet.'),
                    ),
                  for (final alert in alerts)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        alert['status'] == 'resolved'
                            ? Icons.check_circle
                            : Icons.warning_amber,
                        color: alert['status'] == 'resolved'
                            ? Colors.green
                            : Colors.orange,
                      ),
                      title: Text(alert['emergency_type'] ?? 'SOS'),
                      subtitle: Text(
                        '${alert['location_label'] ?? ''}\n'
                            '${alert['created_at'] ?? ''}',
                      ),
                      trailing: Text(alert['status'] ?? ''),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// --------------------------------------------------
// ADMIN DASHBOARD
// --------------------------------------------------

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key});

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  Map<String, dynamic> stats = {};
  List<dynamic> alerts = [];
  List<dynamic> students = [];
  String studentSearch = '';
  bool studentsLoading = false;
  String studentLoadMessage = 'Student directory has not been loaded.';

  bool loading = true;
  String filter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final resultStats = await Api.get('/admin/stats');
      final resultAlerts = await Api.get('/admin/alerts');

      if (!mounted) return;

      setState(() {
        stats = Map<String, dynamic>.from(resultStats);
        alerts = resultAlerts as List;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() => loading = false);

      showMessage(
        context,
        e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  Future<void> _loadStudents() async {
    setState(() { studentsLoading = true; studentLoadMessage = ''; });
    try {
      final result = await Api.get('/admin/students');
      if (!mounted) return;
      setState(() {
        students = result as List;
        studentsLoading = false;
        studentLoadMessage = students.isEmpty ? 'No students found.' : '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        studentsLoading = false;
        studentLoadMessage = 'Student directory needs backend endpoint GET /admin/students. Current backend may not provide it.';
      });
    }
  }

  Future<void> _changeStatus(
      int id,
      String currentStatus,
      ) async {
    try {
      await Api.patch('/admin/alerts/$id/status', {
        'status': currentStatus == 'resolved' ? 'active' : 'resolved',
      });

      await _load();
    } catch (e) {
      if (mounted) {
        showMessage(
          context,
          e.toString().replaceFirst('Exception: ', ''),
        );
      }
    }
  }

  Future<void> _logout() async {
    await Api.logout();

    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginPage()),
          (_) => false,
    );
  }

  Widget statCard(
      String title,
      dynamic value,
      IconData icon,
      Color color,
      ) {
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: color),
          const SizedBox(height: 8),
          Text(
            '$value',
            style: const TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(title, style: const TextStyle(color: Colors.white60)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visibleAlerts = alerts.where((alert) {
      return filter == 'all' || alert['status'] == filter;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin dashboard'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
          IconButton(onPressed: _logout, icon: const Icon(Icons.logout)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Welcome, ${Api.user?['name'] ?? 'Admin'}',
              style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 14),
            if (loading) const LinearProgressIndicator(),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 1.55,
              children: [
                statCard(
                  'Students',
                  stats['total_students'] ?? 0,
                  Icons.school,
                  cyan,
                ),
                statCard(
                  'Total alerts',
                  stats['total_alerts'] ?? 0,
                  Icons.notifications_active,
                  cyan,
                ),
                statCard(
                  'Active alerts',
                  stats['active_alerts'] ?? 0,
                  Icons.warning_amber,
                  Colors.orange,
                ),
                statCard(
                  'Resolved',
                  stats['resolved_alerts'] ?? 0,
                  Icons.check_circle,
                  Colors.green,
                ),
              ],
            ),
            const SizedBox(height: 20),
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('STUDENT MANAGEMENT', style: TextStyle(color: cyan, fontWeight: FontWeight.bold, letterSpacing: 1.2)),
                  const SizedBox(height: 8),
                  TextField(
                    decoration: const InputDecoration(labelText: 'Search loaded students by name or register number', prefixIcon: Icon(Icons.search)),
                    onChanged: (value) => setState(() => studentSearch = value.toLowerCase().trim()),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(onPressed: studentsLoading ? null : _loadStudents, icon: const Icon(Icons.people_outline), label: Text(studentsLoading ? 'Loading students...' : 'Load student directory')),
                  if (studentLoadMessage.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(studentLoadMessage, style: const TextStyle(color: Colors.white60, fontSize: 12))),
                  for (final student in students.where((item) {
                    final value = '${item['name'] ?? ''} ${item['register_number'] ?? ''} ${item['department'] ?? ''}'.toLowerCase();
                    return value.contains(studentSearch);
                  }))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const CircleAvatar(child: Icon(Icons.school_outlined)),
                      title: Text(student['name']?.toString() ?? 'Student'),
                      subtitle: Text('${student['register_number'] ?? ''} • ${student['department'] ?? ''}\n${student['email'] ?? ''}'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'SOS ALERTS',
              style: TextStyle(
                color: cyan,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.4,
              ),
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'all', label: Text('All')),
                ButtonSegment(value: 'active', label: Text('Active')),
                ButtonSegment(value: 'resolved', label: Text('Resolved')),
              ],
              selected: {filter},
              onSelectionChanged: (values) {
                setState(() => filter = values.first);
              },
            ),
            const SizedBox(height: 10),
            if (visibleAlerts.isEmpty)
              panel(const Text('No alerts in this filter.')),
            for (final alert in visibleAlerts)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              alert['emergency_type'] ?? 'SOS',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          Text(
                            (alert['status'] ?? 'active').toString().toUpperCase(),
                            style: TextStyle(
                              color: alert['status'] == 'resolved'
                                  ? Colors.green
                                  : Colors.orange,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${alert['student_name'] ?? 'Student'} • '
                            '${alert['register_number'] ?? ''}',
                      ),
                      Text(
                        '${alert['department'] ?? ''}\n'
                            '${alert['created_at'] ?? ''}',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(alert['location_label'] ?? 'Location unavailable'),
                      if (alert['latitude'] != null &&
                          alert['longitude'] != null)
                        Text(
                          'GPS: ${alert['latitude']}, ${alert['longitude']}',
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12,
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          onPressed: () => _changeStatus(
                            alert['id'] as int,
                            alert['status'] as String,
                          ),
                          icon: Icon(
                            alert['status'] == 'resolved'
                                ? Icons.undo
                                : Icons.check,
                          ),
                          label: Text(
                            alert['status'] == 'resolved'
                                ? 'Reopen'
                                : 'Mark resolved',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
