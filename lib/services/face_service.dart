import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart'; // Untuk debugPrint
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:tflite_flutter/tflite_flutter.dart';
import 'package:image/image.dart' as img;

class FaceService {
  Interpreter? _interpreter;
  
  static final FaceService _instance = FaceService._internal();
  factory FaceService() => _instance;
  FaceService._internal();

  Future<void> loadModel() async {
    try {
      _interpreter = await Interpreter.fromAsset('mobile_face_net.tflite');
      debugPrint('Model Loaded Successfully');
    } catch (e) {
      debugPrint('Failed to load model: $e');
    }
  }

  Future<List<double>?> getFaceEmbedding(CameraImage cameraImage, Face face, bool isFrontCamera) async {
    if (_interpreter == null) return null;

    // 1. Konversi YUV420 ke Image (RGB)
    img.Image? image = _convertYUV420ToImage(cameraImage);
    if (image == null) return null;

    // 2. Rotasi & Flip
    if (isFrontCamera) {
      image = img.copyRotate(image, angle: -90);
      image = img.copyFlip(image, direction: img.FlipDirection.horizontal);
    } else {
       image = img.copyRotate(image, angle: 90);
    }

    // 3. Crop Wajah
    int x = face.boundingBox.left.toInt();
    int y = face.boundingBox.top.toInt();
    int w = face.boundingBox.width.toInt();
    int h = face.boundingBox.height.toInt();
    
    // Safety check biar gak crop di luar batas
    if (x < 0) x = 0;
    if (y < 0) y = 0;
    if (x + w > image.width) w = image.width - x;
    if (y + h > image.height) h = image.height - y;

    img.Image croppedFace = img.copyCrop(image, x: x, y: y, width: w, height: h);

    // 4. Resize ke 112x112 (Sesuai input model MobileFaceNet)
    img.Image resizedFace = img.copyResize(croppedFace, width: 112, height: 112);

    // 5. Preprocessing (Standardize & Normalize)
    // Input Model: [1, 112, 112, 3]
    var input = List.generate(1, (i) => List.generate(112, (j) => List.generate(112, (k) => List.filled(3, 0.0))));

    for (int y = 0; y < 112; y++) {
      for (int x = 0; x < 112; x++) {
        var pixel = resizedFace.getPixel(x, y);
        
        // Normalisasi (Pixel - 127.5) / 128.0
        // Agar rentang nilai menjadi antara -1.0 sampai 1.0
        input[0][y][x][0] = (pixel.r - 127.5) / 128.0;
        input[0][y][x][1] = (pixel.g - 127.5) / 128.0;
        input[0][y][x][2] = (pixel.b - 127.5) / 128.0;
      }
    }

    // 6. Jalankan Inference
    // Output: [1, 192]
    var output = List.filled(1 * 192, 0.0).reshape([1, 192]);
    _interpreter!.run(input, output);

    // Kembalikan sebagai List<double> datar
    return List<double>.from(output[0]);
  }

  // Helper: Konversi YUV CameraImage ke Library Image (RGB)
  img.Image? _convertYUV420ToImage(CameraImage cameraImage) {
    final int width = cameraImage.width;
    final int height = cameraImage.height;
    
    // Validasi basic
    if (cameraImage.planes.length < 3) return null;

    final int uvRowStride = cameraImage.planes[1].bytesPerRow;
    final int? uvPixelStride = cameraImage.planes[1].bytesPerPixel;
    
    if (uvPixelStride == null) return null;

    var image = img.Image(width: width, height: height);

    for (int w = 0; w < width; w++) {
      for (int h = 0; h < height; h++) {
        final int uvIndex =
            uvPixelStride * (w / 2).floor() + uvRowStride * (h / 2).floor();
        final int index = h * width + w;

        final y = cameraImage.planes[0].bytes[index];
        final u = cameraImage.planes[1].bytes[uvIndex];
        final v = cameraImage.planes[2].bytes[uvIndex];

        // Rumus Konversi YUV ke RGB
        int r = (y + v * 1.402 - 179.456).toInt();
        int g = (y - u * 0.34414 - v * 0.71414 + 135.459).toInt();
        int b = (y + u * 1.772 - 226.816).toInt();

        // Clamp nilai agar tetap 0-255
        r = r.clamp(0, 255);
        g = g.clamp(0, 255);
        b = b.clamp(0, 255);

        image.setPixel(w, h, img.ColorRgb8(r, g, b));
      }
    }
    return image;
  }
}