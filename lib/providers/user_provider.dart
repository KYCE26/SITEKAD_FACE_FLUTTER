import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart'; // Wajib ada
import '../services/api_service.dart';
import '../models/user_model.dart';

class UserProvider with ChangeNotifier {
  final ApiService _apiService = ApiService();

  UserProfile? _user;
  List<AttendanceRecord> _history = [];
  List<AttendanceRecord> _lemburHistory = [];
  bool _isLoading = false;
  String? _errorMsg; 

  String _attendanceStatus = "Memuat status...";
  bool _canClockIn = false;
  bool _canClockOut = false;

  String _lemburStatus = "Memuat status...";
  bool _isLemburClockedIn = false;
  bool _isLemburClockedOut = false;

  // --- STATE WAJAH ---
  bool _useFaceAttendance = false; 
  bool get useFaceAttendance => _useFaceAttendance;

  bool _isFaceRegistered = false;
  bool get isFaceRegistered => _isFaceRegistered;

  // --- GETTERS ---
  UserProfile? get user => _user;
  List<AttendanceRecord> get history => _history;
  List<AttendanceRecord> get lemburHistory => _lemburHistory;
  bool get isLoading => _isLoading;
  String? get errorMsg => _errorMsg;
  
  String get attendanceStatus => _attendanceStatus;
  bool get canClockIn => _canClockIn;
  bool get canClockOut => _canClockOut;

  String get lemburStatus => _lemburStatus;
  bool get isLemburClockedIn => _isLemburClockedIn;
  bool get isLemburClockedOut => _isLemburClockedOut;

  // --- LOGIC PREFERENCES (SAKLAR) ---
  Future<void> loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    _useFaceAttendance = prefs.getBool('use_face_attendance') ?? false;
    notifyListeners();
  }

  Future<void> setAttendanceMethod(bool isFace) async {
    _useFaceAttendance = isFace;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('use_face_attendance', isFace);
    notifyListeners();
  }

  // --- REFRESH DATA ---
  Future<void> refreshData() async {
    _isLoading = true;
    _errorMsg = null;
    notifyListeners();

    try {
      await Future.wait([
        _fetchProfile(),
        _fetchHistory(),
        _fetchLemburHistory(),
        checkFaceStatus(), // Cek status wajah sekalian refresh
      ]);
    } catch (e) {
      _errorMsg = "Gagal memuat data. Cek koneksi.";
      debugPrint("Error refresh: $e");
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // --- API FETCHING ---
  Future<void> _fetchProfile() async {
    try {
      final response = await _apiService.dio.get('/api/profile');
      if (response.statusCode == 200) {
        final data = response.data['profile'];
        _user = UserProfile.fromJson(data);
      }
    } catch (e) {
      debugPrint("Error profile: $e");
    }
  }

  Future<void> _fetchHistory() async {
    try {
      final response = await _apiService.dio.get('/api/uhistori');
      if (response.statusCode == 200) {
        final List rawList = response.data['history'] ?? [];
        _history = _parseRecords(rawList);
        _calculateAttendanceStatus();
      }
    } catch (e) {
      debugPrint("Error history: $e");
    }
  }

  Future<void> _fetchLemburHistory() async {
    try {
      final response = await _apiService.dio.get('/api/lembur/history');
      if (response.statusCode == 200) {
        final List rawList = response.data['history'] ?? [];
        _lemburHistory = _parseRecords(rawList);
        _calculateLemburStatus();
      }
    } catch (e) {
       debugPrint("Error lembur: $e");
    }
  }

  // --- API WAJAH ---
  Future<void> checkFaceStatus() async {
    try {
      final response = await _apiService.dio.get('/api/face/status');
      if (response.statusCode == 200) {
        _isFaceRegistered = response.data['is_registered'] ?? false;
        // Jangan notifyListeners di sini biar ga tabrakan render, cukup update var
      }
    } catch (e) {
      debugPrint("Error check face status: $e");
    }
  }

  Future<bool> registerFace(List<double> embedding) async {
    try {
      final response = await _apiService.dio.post('/api/face/register', data: {
        "embedding": embedding
      });
      if (response.statusCode == 200 || response.statusCode == 201) {
        await checkFaceStatus(); // Update status lokal
        notifyListeners();
        return true;
      }
      return false;
    } catch (e) {
      debugPrint("Register Face Error: $e");
      return false;
    }
  }

  // --- HELPER & CALCULATIONS ---
  List<AttendanceRecord> _parseRecords(List rawList) {
    List<AttendanceRecord> results = [];
    for (var e in rawList) {
      String dateStr = e['tgl_absen']?.toString() ?? "";
      String displayDate = dateStr;
      try {
          if(dateStr.isNotEmpty) {
            DateTime dt = DateTime.parse(dateStr).toLocal();
            displayDate = DateFormat('EEEE, dd MMM yyyy', 'id_ID').format(dt);
          }
      } catch (_) {}

      results.add(AttendanceRecord(
        date: displayDate,
        day: "",
        clockIn: e['jam_masuk']?.toString() ?? "--:--",
        clockOut: e['jam_keluar']?.toString() ?? "--:--",
      ));
    }
    return results;
  }

  void _calculateAttendanceStatus() {
    final now = DateTime.now();
    final todayStr = DateFormat('EEEE, dd MMM yyyy', 'id_ID').format(now);

    if (_history.isEmpty) {
      _setStatus("Belum Absen Hari Ini", canIn: true, canOut: false);
      return;
    }

    final latest = _history.first;
    if (latest.date == todayStr) {
      if (latest.clockOut == "--:--") {
        _setStatus("Sudah Clock In: ${latest.clockIn}", canIn: false, canOut: true);
      } else {
        _setStatus("Selesai Absen Hari Ini", canIn: false, canOut: false);
      }
    } else {
      if (latest.clockOut == "--:--") {
         _setStatus("Lupa Clock Out tanggal ${latest.date}!", canIn: false, canOut: true);
      } else {
         _setStatus("Belum Absen Hari Ini", canIn: true, canOut: false);
      }
    }
  }

  void _calculateLemburStatus() {
    if (_lemburHistory.isEmpty) {
       _lemburStatus = "Belum Lembur Hari Ini";
       _isLemburClockedIn = false;
       _isLemburClockedOut = false;
       return;
    }
    
    AttendanceRecord? openLembur;
    try {
      openLembur = _lemburHistory.firstWhere(
        (rec) => rec.clockOut == '--:--'
      );
    } catch (_) {}

    if (openLembur != null) {
      _lemburStatus = "Sedang Lembur (Masuk: ${openLembur.clockIn})";
      _isLemburClockedIn = true; 
      _isLemburClockedOut = true;
    } else {
      _lemburStatus = "Belum Lembur Hari Ini";
      _isLemburClockedIn = false;
      _isLemburClockedOut = false;
    }
  }

  void _setStatus(String status, {required bool canIn, required bool canOut}) {
    _attendanceStatus = status;
    _canClockIn = canIn;
    _canClockOut = canOut;
  }

  // --- SUBMIT ACTIONS ---

  Future<bool> startLembur({
    required File splFile,
    required double latitude,
    required double longitude,
    required String qrCode,
  }) async {
    try {
      String androidId = await _getAndroidId();
      String fileName = splFile.path.split('/').last;
      
      FormData formData = FormData.fromMap({
        "latitude": latitude,
        "longitude": longitude,
        "android_id": androidId,
        "kodeqr": qrCode,
        "spl_file": await MultipartFile.fromFile(splFile.path, filename: fileName),
      });

      final response = await _apiService.dio.post('/api/lembur/start', data: formData);

      if (response.statusCode == 200 || response.statusCode == 201) {
        await refreshData();
        return true;
      }
      return false;
    } catch (e) {
      debugPrint("Start Lembur Error: $e");
      return false;
    }
  }

  // UPDATE: Support Face Embedding
  Future<bool> submitAttendance({
    required double latitude,
    required double longitude,
    String? qrCode,           // Opsional
    List<double>? embedding,  // Opsional
    required String type, 
  }) async {
    try {
      String androidId = await _getAndroidId();
      String endpoint = '';
      
      if (type == 'in' || type == 'out') {
        endpoint = '/api/absensi';
      } else if (type == 'out-lembur') {
        endpoint = '/api/lembur/end';
      }
      
      // Tentukan Metode
      String metode = (embedding != null) ? "FACE" : "QR";

      final data = {
        "metode": metode,
        "latitude": latitude,
        "longitude": longitude,
        "android_id": androidId,
      };

      // Tambahkan field opsional sesuai metode
      if (qrCode != null) data["kodeqr"] = qrCode;
      if (embedding != null) data["face_embedding"] = embedding;

      Response response;
      if (type == 'out-lembur') {
         response = await _apiService.dio.put(endpoint, data: data);
      } else {
         response = await _apiService.dio.post(endpoint, data: data);
      }

      if (response.statusCode == 200 || response.statusCode == 201) {
        await refreshData();
        return true;
      }
      return false;
    } catch (e) {
      debugPrint("Error submit: $e");
      if (e.toString().contains("sudah absen") || e.toString().contains("Duplicate")) {
         await refreshData();
         return true;
      }
      return false;
    }
  }

  Future<bool> submitCuti({
    required String alasan,
    required String startDate,
    required String endDate,
    required String description,
    File? suketFile,
  }) async {
    try {
      Map<String, dynamic> dataMap = {
        "alasan": alasan,
        "tanggal_mulai": startDate,
        "tanggal_selesai": endDate,
        "keterangan": description,
      };

      if (suketFile != null) {
        String fileName = suketFile.path.split('/').last;
        dataMap["suket"] = await MultipartFile.fromFile(suketFile.path, filename: fileName);
      }

      FormData formData = FormData.fromMap(dataMap);
      final response = await _apiService.dio.post('/api/cuti', data: formData);

      if (response.statusCode == 200 || response.statusCode == 201) {
        return true;
      }
      return false;
    } catch (e) {
      debugPrint("Submit Cuti Error: $e");
      return false;
    }
  }

  Future<String> _getAndroidId() async {
    DeviceInfoPlugin deviceInfo = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      AndroidDeviceInfo androidInfo = await deviceInfo.androidInfo;
      return androidInfo.id;
    } else if (Platform.isIOS) {
      IosDeviceInfo iosInfo = await deviceInfo.iosInfo;
      return iosInfo.identifierForVendor ?? "ios_uuid";
    }
    return "unknown";
  }
}