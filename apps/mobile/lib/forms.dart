import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'bunk.dart';

class Field {
  const Field(
    this.id,
    this.title, {
    this.digits,
    this.initial = '',
    this.required = true,
    this.min = 0,
    this.options,
  });
  final String id, title, initial;
  final int? digits;
  final int min;
  final Map<String, String>? options;
  final bool required;
}

Future<Json?> collect(
  BuildContext context,
  String title,
  List<Field> fields,
  bool te, {
  String? note,
}) {
  final form = GlobalKey<FormState>();
  final values = <String, dynamic>{};
  return showDialog<Json>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Form(
        key: form,
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (note != null) Text(note),
              for (final field in fields)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: field.options != null
                      ? DropdownButtonFormField<String>(
                          isExpanded: true,
                          decoration: InputDecoration(labelText: field.title),
                          initialValue:
                              field.options!.containsKey(field.initial)
                              ? field.initial
                              : null,
                          items: [
                            for (final option in field.options!.entries)
                              DropdownMenuItem(
                                value: option.key,
                                child: Text(
                                  option.value,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          validator: (v) => v == null
                              ? (te ? 'ఎంచుకోండి' : 'Choose an option')
                              : null,
                          onChanged: (_) {},
                          onSaved: (v) => values[field.id] = v,
                        )
                      : TextFormField(
                          initialValue: field.initial,
                          decoration: InputDecoration(
                            labelText: field.title,
                            alignLabelWithHint: true,
                          ),
                          minLines: 1,
                          maxLines: field.digits == null ? 2 : 1,
                          keyboardType: field.digits != null
                              ? const TextInputType.numberWithOptions(
                                  decimal: true,
                                )
                              : TextInputType.text,
                          validator: (v) {
                            if ((v ?? '').trim().isEmpty) {
                              return field.required
                                  ? (te ? 'తప్పనిసరి' : 'Required')
                                  : null;
                            }
                            if (field.digits != null &&
                                (scaled(v!, digits: field.digits!) ?? -1) <
                                    field.min) {
                              return te
                                  ? 'సరైన విలువ నమోదు చేయండి'
                                  : 'Enter a valid value';
                            }
                            return null;
                          },
                          onSaved: (v) =>
                              values[field.id] = field.digits == null
                              ? v!.trim()
                              : scaled(v!, digits: field.digits!),
                        ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(te ? 'రద్దు' : 'Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate()) {
              form.currentState!.save();
              Navigator.pop(dialog, values);
            }
          },
          child: Text(te ? 'కొనసాగించండి' : 'Continue'),
        ),
      ],
    ),
  );
}

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, required this.te});
  final bool te;
  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  bool found = false;
  final controller = MobileScannerController(
    formats: [BarcodeFormat.qrCode],
    autoZoom: false,
  );
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.te ? 'QR స్కాన్ చేయండి' : 'Scan account QR'),
      ),
      body: SafeArea(
        child: MobileScanner(
          controller: controller,
          onDetect: (capture) {
            if (found || !mounted) return;
            for (final code in capture.barcodes) {
              final raw = code.rawValue;
              if (raw != null && raw.isNotEmpty && raw.length <= 512) {
                found = true;
                Navigator.pop(context, raw);
                break;
              }
            }
          },
          errorBuilder: (_, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                widget.te
                    ? 'కెమెరా అందుబాటులో లేదు. అనుమతులు తనిఖీ చేయండి.'
                    : 'Camera unavailable. Check camera permissions.',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
