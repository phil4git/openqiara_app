import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../services/ip_resolver_client.dart';

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  MobileScannerController? _controller;
  bool _handled = false;
  bool _torchOn = false;
  String? _hintError;

  bool get _isCameraSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    if (_isCameraSupported) {
      _controller = MobileScannerController(
        formats: const [BarcodeFormat.qrCode],
      );
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Uint8List? _extractBytes(Barcode barcode) {
    return switch (barcode.rawDecodedBytes) {
      DecodedBarcodeBytes(:final bytes) => bytes,
      DecodedVisionBarcodeBytes(:final bytes) => bytes,
      null => null,
    };
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final decodedId = IpResolverClient.decodeServerIdFromQr(
        rawBytes: _extractBytes(barcode),
        rawValue: barcode.rawValue,
      );
      if (decodedId != null) {
        _handled = true;
        Navigator.of(context).pop(decodedId);
        return;
      }
    }

    if (capture.barcodes.isNotEmpty && mounted) {
      final first = capture.barcodes.first;
      final len = _extractBytes(first)?.length ?? first.rawValue?.length ?? 0;
      setState(() {
        _hintError =
            'QR code non reconnu comme ID OpenQiara ($len octets lus, 16 ou 32 attendus).';
      });
    }
  }

  Future<void> _toggleTorch() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    await ctrl.toggleTorch();
    if (mounted) setState(() => _torchOn = !_torchOn);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (!_isCameraSupported) {
      return Scaffold(
        appBar: AppBar(title: const Text('Scanner le QR code')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Le scan par caméra n\'est pas disponible sur cette plateforme.\n'
              'Saisissez l\'identifiant manuellement dans les réglages.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Scanner le QR code'),
        actions: [
          IconButton(
            tooltip: _torchOn ? 'Éteindre le flash' : 'Allumer le flash',
            icon: Icon(_torchOn ? Icons.flash_on : Icons.flash_off),
            onPressed: _toggleTorch,
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(
                  color: theme.colorScheme.primary,
                  width: 3,
                ),
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 32,
            child: SafeArea(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _hintError ??
                      'Placez le QR code de la caméra OpenQiara dans le cadre.',
                  style: TextStyle(
                    color: _hintError != null
                        ? const Color(0xFFF27474)
                        : Colors.white,
                    fontWeight: FontWeight.w500,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
