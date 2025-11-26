import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../../providers/user_provider.dart';

class FaceConfirmationScreen extends StatefulWidget {
  final List<double> embedding;
  final String type; // 'in' atau 'out'

  const FaceConfirmationScreen({
    super.key,
    required this.embedding,
    required this.type,
  });

  @override
  State<FaceConfirmationScreen> createState() => _FaceConfirmationScreenState();
}

class _FaceConfirmationScreenState extends State<FaceConfirmationScreen> {
  Position? _currentPosition;
  String _locationStatus = "Mencari lokasi...";
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _getCurrentLocation();
  }

  Future<void> _getCurrentLocation() async {
    var status = await Permission.location.status;
    if (!status.isGranted) {
      status = await Permission.location.request();
      if (!status.isGranted) {
        setState(() => _locationStatus = "Izin lokasi ditolak");
        return;
      }
    }

    if (!await Geolocator.isLocationServiceEnabled()) {
      setState(() => _locationStatus = "GPS tidak aktif");
      return;
    }

    try {
      Position position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      );
      setState(() {
        _currentPosition = position;
        _locationStatus = "Lokasi ditemukan!";
      });
    } catch (e) {
      setState(() => _locationStatus = "Gagal: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    final userProvider = Provider.of<UserProvider>(context);
    final now = DateTime.now();

    return Scaffold(
      appBar: AppBar(title: const Text("Konfirmasi Wajah")),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          children: [
            const Icon(Icons.face_retouching_natural, size: 80, color: Colors.blue),
            const SizedBox(height: 16),
            Text(
              widget.type == 'in' ? "CLOCK IN WAJAH" : "CLOCK OUT WAJAH",
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 32),

            Card(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: [
                     _buildRow("Waktu", DateFormat("HH:mm:ss").format(now)),
                     const Divider(),
                     _buildRow("Status Lokasi", _locationStatus),
                     if (_currentPosition != null)
                        Text(
                          "${_currentPosition!.latitude}, ${_currentPosition!.longitude}",
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 48),

            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: (_currentPosition == null || _isSubmitting)
                    ? null
                    : () async {
                        setState(() => _isSubmitting = true);
                        
                        final scaffoldMessenger = ScaffoldMessenger.of(context);
                        final navigator = Navigator.of(context);

                        // KIRIM DATA KE PROVIDER
                        final success = await userProvider.submitAttendance(
                          latitude: _currentPosition!.latitude,
                          longitude: _currentPosition!.longitude,
                          embedding: widget.embedding,
                          type: widget.type,
                        );

                        setState(() => _isSubmitting = false);

                        if (!mounted) return;

                        if (success) {
                          navigator.pop(); // Tutup Layar Konfirmasi
                          navigator.pop(); // Tutup Layar Kamera (Balik ke Home)
                          scaffoldMessenger.showSnackBar(
                            const SnackBar(content: Text("Absensi Wajah Berhasil!"), backgroundColor: Colors.green),
                          );
                        } else {
                          scaffoldMessenger.showSnackBar(
                            const SnackBar(content: Text("Gagal absen. Coba lagi."), backgroundColor: Colors.red),
                          );
                        }
                      },
                child: _isSubmitting
                    ? const CircularProgressIndicator(color: Colors.white)
                    : const Text("KIRIM ABSENSI"),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.grey)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}