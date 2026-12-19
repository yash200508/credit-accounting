import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'bunk.dart';
import 'design.dart';

// Only the rasterized pixels cross the isolate boundary. This strips metadata
// such as location and camera serial numbers before preview and upload.
Uint8List encodeProof((int, int, Uint8List) source) {
  final pixels = source.$3;
  var photo = img.Image.fromBytes(
    width: source.$1,
    height: source.$2,
    bytes: pixels.buffer,
    bytesOffset: pixels.offsetInBytes,
    numChannels: 4,
  );
  for (final q in [84, 72, 60, 54]) {
    final jpeg = img.encodeJpg(photo, quality: q);
    if (jpeg.length < 400000) return jpeg;
    if (q <= 72) {
      photo = img.copyResize(
        photo,
        width: photo.width * 3 ~/ 4,
        interpolation: img.Interpolation.average,
      );
    }
  }
  throw const FormatException('Image too large');
}

Future<Uint8List> compressProof(XFile file) async {
  if (await file.length() > 12000000) throw const FormatException();
  final image = await ui.instantiateImageCodec(
    await file.readAsBytes(),
    targetWidth: 1400,
    allowUpscaling: false,
  );
  try {
    final frame = await image.getNextFrame();
    try {
      final photo = frame.image;
      final raw = await photo.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (raw == null) throw const FormatException();
      return await compute(encodeProof, (
        photo.width,
        photo.height,
        raw.buffer.asUint8List(),
      ));
    } finally {
      frame.image.dispose();
    }
  } finally {
    image.dispose();
  }
}

class ProofDialog extends StatefulWidget {
  const ProofDialog({
    super.key,
    required this.api,
    required this.station,
    required this.entry,
    required this.te,
  });
  final BunkApi api;
  final String station;
  final Json entry;
  final bool te;
  @override
  State<ProofDialog> createState() => _ProofDialogState();
}

class _ProofDialogState extends State<ProofDialog> {
  Uint8List? image;
  bool busy = false, saved = false, unknown = false;
  String? error;
  String t(String en, String te) => widget.te ? te : en;
  @override
  void initState() {
    super.initState();
    perform('read');
  }

  Future<void> perform(String op) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (op == 'choose') {
        final file = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 1400,
          maxHeight: 1400,
          requestFullMetadata: false,
        );
        if (file != null) image = await compressProof(file);
      } else {
        final bytes = await widget.api.proof(
          widget.station,
          widget.entry['id'],
          op == 'save' ? image : null,
        );
        saved = bytes != null;
        if (saved) image = bytes;
        unknown = false;
      }
    } catch (_) {
      unknown = op != 'choose';
      error = unknown
          ? t(
              'Cannot confirm the saved photo. Check again before retrying.',
              'ఫోటో సేవ్ అయిందో మళ్లీ తనిఖీ చేయండి.',
            )
          : t('Choose a smaller photo.', 'చిన్న ఫోటో ఎంచుకోండి.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(t('Receipt photo', 'రసీదు ఫోటో')),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text("${widget.entry['label']} · ${money(widget.entry['amount'])}"),
        gap,
        if (busy)
          const LinearProgressIndicator()
        else if (image != null) ...[
          Image.memory(image!, fit: BoxFit.contain, width: 300, height: 230),
          Text('${(image!.length / 1000).ceil()} KB · JPEG'),
          gap,
        ],
        if (!saved && !unknown && !busy)
          Text(
            t(
              'Choose one photo. It cannot be replaced after saving.',
              'ఒక ఫోటో ఎంచుకోండి. సేవ్ చేశాక మార్చలేరు.',
            ),
          ),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('Close', 'మూసివేయండి')),
      ),
      if (!busy && unknown)
        TextButton(
          onPressed: () => perform('read'),
          child: Text(t('Check again', 'తనిఖీ చేయండి')),
        ),
      if (!busy && !unknown && !saved) ...[
        TextButton(
          onPressed: () => perform('choose'),
          child: Text(t('Choose photo', 'ఫోటో ఎంచుకోండి')),
        ),
        if (image != null)
          FilledButton(
            onPressed: () => perform('save'),
            child: Text(t('Save photo', 'సేవ్ చేయండి')),
          ),
      ],
    ],
  );
}
