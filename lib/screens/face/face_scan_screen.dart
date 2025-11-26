import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart'; // Untuk defaultTargetPlatform & WriteBuffer
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:provider/provider.dart';
import 'package:flutter/services.dart'; // Untuk DeviceOrientation

import '../../services/face_service.dart';
import '../../providers/user_provider.dart';
import 'face_confirmation_screen.dart';

enum FaceMode { register, attendance }

class FaceScanScreen extends StatefulWidget {
  final FaceMode mode;
  final String? attendanceType; // 'in' or 'out'

  const FaceScanScreen({super.key, required this.mode, this.attendanceType});

  @override
  State<FaceScanScreen> createState() => _FaceScanScreenState();
}

class _FaceScanScreenState extends State<FaceScanScreen> {
  CameraController? _controller;
  bool _isCameraInitialized = false;
  
  // Konfigurasi ML Kit
  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableClassification: true, // Cek mata/senyum (Liveness)
      enableLandmarks: true,
      performanceMode: FaceDetectorMode.accurate,
    ),
  );
  
  bool _isProcessing = false;
  String _statusMessage = "Posisikan wajah di tengah";

  @override
  void initState() {
    super.initState();
    _initializeCamera();
    FaceService().loadModel(); 
  }

  @override
  void dispose() {
    _controller?.dispose();
    _faceDetector.close();
    super.dispose();
  }

  Future<void> _initializeCamera() async {
    final cameras = await availableCameras();
    // Cari kamera depan
    final frontCamera = cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.front,
      orElse: () => cameras.first,
    );

    _controller = CameraController(frontCamera, ResolutionPreset.medium, enableAudio: false);
    await _controller!.initialize();
    
    if (!mounted) return;
    setState(() => _isCameraInitialized = true);
    
    // Mulai streaming gambar dari kamera
    _controller!.startImageStream(_processCameraImage);
  }

  Future<void> _processCameraImage(CameraImage image) async {
    if (_isProcessing) return;
    _isProcessing = true;

    try {
      // 1. Konversi Format Kamera ke InputImage ML Kit
      final inputImage = _inputImageFromCameraImage(image);
      if (inputImage == null) return;

      // 2. Deteksi Wajah
      final faces = await _faceDetector.processImage(inputImage);

      if (faces.isEmpty) {
        if(mounted) setState(() => _statusMessage = "Wajah tidak terdeteksi");
      } else if (faces.length > 1) {
        if(mounted) setState(() => _statusMessage = "Hanya satu wajah diperbolehkan");
      } else {
        final face = faces.first;
        
        if(mounted) setState(() => _statusMessage = "Wajah terdeteksi! Memproses...");
        
        // 3. Ambil Embedding Wajah (192 dimensi)
        CameraDescription camera = _controller!.description;
        bool isFront = camera.lensDirection == CameraLensDirection.front;
        
        List<double>? embedding = await FaceService().getFaceEmbedding(image, face, isFront);

        if (embedding != null) {
          // Stop kamera agar tidak memproses terus menerus
          await _controller!.stopImageStream(); 
          
          if (widget.mode == FaceMode.register) {
             _handleRegister(embedding);
          } else {
             _handleAttendance(embedding);
          }
          return; 
        }
      }
    } catch (e) {
      debugPrint("Error processing face: $e");
    } finally {
      _isProcessing = false;
    }
  }

  void _handleRegister(List<double> embedding) async {
    if(mounted) setState(() => _statusMessage = "Mendaftarkan wajah...");
    
    final provider = Provider.of<UserProvider>(context, listen: false);
    bool success = await provider.registerFace(embedding);
    
    if (!mounted) return;
    if (success) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Wajah Berhasil Didaftarkan!")));
    } else {
      _resumeCamera();
    }
  }

  void _handleAttendance(List<double> embedding) {
     // Pindah ke layar konfirmasi dengan membawa data embedding
     Navigator.pushReplacement(
        context, 
        MaterialPageRoute(
          builder: (_) => FaceConfirmationScreen(
             embedding: embedding, 
             type: widget.attendanceType!
          )
        )
     );
  }

  void _resumeCamera() {
     _controller!.startImageStream(_processCameraImage);
     if(mounted) setState(() => _statusMessage = "Coba lagi...");
  }

  // --- HELPER: Konversi Buffer Kamera ke ML Kit InputImage ---
  InputImage? _inputImageFromCameraImage(CameraImage image) {
    final camera = _controller!.description;
    final sensorOrientation = camera.sensorOrientation;
    
    final orientations = {
      DeviceOrientation.portraitUp: 0,
      DeviceOrientation.landscapeLeft: 90,
      DeviceOrientation.portraitDown: 180,
      DeviceOrientation.landscapeRight: 270,
    };
    
    final rotationCompensation = (sensorOrientation + orientations[DeviceOrientation.portraitUp]! + 360) % 360;
    
    // Perbaikan: Hapus nullable (?) dan default case menangani sisanya
    InputImageRotation rotation; 
    switch (rotationCompensation) {
      case 90: rotation = InputImageRotation.rotation90deg; break;
      case 180: rotation = InputImageRotation.rotation180deg; break;
      case 270: rotation = InputImageRotation.rotation270deg; break;
      default: rotation = InputImageRotation.rotation0deg; break;
    }

    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    
    // Perbaikan: Hapus cek rotation == null karena rotation sudah pasti terisi
    if (format == null) return null;

    // Gabungkan bytes dari semua plane (Y, U, V)
    final WriteBuffer allBytes = WriteBuffer();
    for (final Plane plane in image.planes) {
      allBytes.putUint8List(plane.bytes);
    }
    final bytes = allBytes.done().buffer.asUint8List();

    final metadata = InputImageMetadata(
      size: Size(image.width.toDouble(), image.height.toDouble()),
      rotation: rotation,
      format: format,
      bytesPerRow: image.planes[0].bytesPerRow,
    );

    return InputImage.fromBytes(bytes: bytes, metadata: metadata);
  }

  @override
  Widget build(BuildContext context) {
     if (!_isCameraInitialized) return const Scaffold(body: Center(child: CircularProgressIndicator()));

     return Scaffold(
       appBar: AppBar(title: Text(widget.mode == FaceMode.register ? "Daftar Wajah" : "Scan Wajah")),
       body: Stack(
         children: [
           // Preview Kamera Full Screen
           SizedBox(
             width: double.infinity,
             height: double.infinity,
             child: CameraPreview(_controller!),
           ),
           
           // Overlay Oval Hijau
           Center(
             child: Container(
               width: 280, height: 380,
               decoration: BoxDecoration(
                 border: Border.all(color: Colors.greenAccent, width: 3),
                 borderRadius: BorderRadius.circular(190) // Membuatnya lonjong
               ),
             ),
           ),

           // Teks Status di Bawah
           Align(
             alignment: Alignment.bottomCenter,
             child: Container(
               margin: const EdgeInsets.only(bottom: 30),
               padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
               decoration: BoxDecoration(
                 color: Colors.black54,
                 borderRadius: BorderRadius.circular(20),
               ),
               child: Text(
                 _statusMessage, 
                 style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)
               ),
             ),
           )
         ],
       ),
     );
  }
}