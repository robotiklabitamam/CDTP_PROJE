import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../vision/vision_config.dart';
import '../../vision/vision_pipeline.dart';
import '../../vision/vision_settings.dart';
import '../theme.dart';
import 'camera_view.dart' show showCalibrationDialog;
import 'section_card.dart';

/// İzlenecek marker'ın ID'si (elle girilir) ve ölçüm ayarları. Test ve Debug
/// sekmelerinde ortak; test sürerken kilitlidir.
class ArucoSettingsCard extends StatelessWidget {
  const ArucoSettingsCard({super.key, required this.vision, this.enabled = true});

  final VisionPipeline vision;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final s = vision.settings;
    final fx = vision.calibration?.fxPerWidth ?? VisionConfig.defaultFxPerWidth;
    // Tam aşağı bakan kamerada 16:9 görüntünün kapsadığı alan ve marker'ın boyu.
    final long = s.cameraHeightCm / fx, short = long * 9 / 16;
    final px = fx * 1920 * s.markerSizeCm / s.cameraHeightCm;
    final height = vision.tracker.plane.plane?.d.abs();
    final mismatch = height != null && (height * 100 / s.cameraHeightCm > 1.4 || height * 100 / s.cameraHeightCm < 0.7);

    return SectionCard(
      title: 'ArUco Marker',
      subtitle: 'DICT_4X4_50 · yalnız bu ID izlenir',
      icon: Icons.qr_code_2_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Field(
            fieldKey: const Key('aruco-id'),
            label: 'Marker ID',
            value: '${s.robotId}',
            enabled: enabled,
            parse: VisionSettings.parseId,
            onSubmit: (v) => _apply(context, vision.settings.copyWith(robotId: v)),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Field(
                  fieldKey: const Key('aruco-height'),
                  label: 'Kamera yüksekliği',
                  suffix: 'cm',
                  value: _n(s.cameraHeightCm),
                  enabled: enabled,
                  parse: (t) => VisionSettings.parseCm(t, VisionSettings.minHeightCm, VisionSettings.maxHeightCm),
                  onSubmit: (v) => _apply(context, vision.settings.copyWith(cameraHeightCm: v)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Field(
                  fieldKey: const Key('aruco-size'),
                  label: 'Marker kenarı',
                  suffix: 'cm',
                  value: _n(s.markerSizeCm),
                  enabled: enabled,
                  parse: (t) => VisionSettings.parseCm(t, VisionSettings.minMarkerCm, VisionSettings.maxMarkerCm),
                  onSubmit: (v) => _apply(context, vision.settings.copyWith(markerSizeCm: v)),
                ),
              ),
            ],
          ),
          SwitchListTile(
            key: const Key('aruco-reversed'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: s.markerReversed,
            onChanged: enabled ? (v) => _apply(context, vision.settings.copyWith(markerReversed: v)) : null,
            title: const Text('Marker ters takılı (180° düzelt)', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Önizlemede çizgi robotun önünü göstermeli'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: s.trackBox,
            onChanged: enabled ? (v) => _apply(context, vision.settings.copyWith(trackBox: v)) : null,
            title: const Text('Kutu marker\'ını da izle (isteğe bağlı)'),
            subtitle: const Text('Kutuda ID ${VisionConfig.boxId} varsa. Kapalıyken kutu "ölçülmedi" yazılır.'),
          ),
          const SizedBox(height: 4),
          Text(
            'Tam aşağı bakınca görüş ≈ ${long.toStringAsFixed(0)} × ${short.toStringAsFixed(0)} cm, '
            'marker ≈ ${px.toStringAsFixed(0)} px (okuma sınırı ~${VisionConfig.minReadableSidePx.toStringAsFixed(0)} px). '
            'Telefonun uzun kenarını robotun gidiş yönüne çevirin.',
            style: TextStyle(
              fontSize: 12,
              color: px < VisionConfig.minReadableSidePx ? YtuColors.danger : YtuColors.textMuted,
            ),
          ),
          if (long < 125)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                '1 m\'lik yol bu yükseklikte kadraja ancak sığar (1,2 m sığmaz): robotu kadrajın kenarından başlatın.',
                style: TextStyle(fontSize: 12, color: YtuColors.warning),
              ),
            ),
          if (px < 2 * VisionConfig.minReadableSidePx)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Bu marker küçük: kamera yükselince ya da eğilince okunmayabilir. Aynı ID\'yi en az 3 cm basıp '
                'kamerayı 1 m\'ye çıkarın ya da gidiş yönüne ~25° eğin.',
                style: TextStyle(fontSize: 12, color: YtuColors.warning),
              ),
            ),
          if (mismatch)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Kamera ~${(height * 100).toStringAsFixed(0)} cm yüksekte görünüyor. Marker kenarı ve yükseklik doğru mu?',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: YtuColors.danger),
              ),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  vision.calibration == null
                      ? 'Kalibrasyon: yok (gerekmez, iPhone varsayılanı)'
                      : 'Kalibrasyon: ${_n(vision.calibration!.distanceCm)} cm\'de yapıldı',
                  style: const TextStyle(fontSize: 12, color: YtuColors.textMuted),
                ),
              ),
              if (vision.calibration != null)
                TextButton(onPressed: enabled ? vision.clearCalibration : null, child: const Text('Sil')),
              TextButton(
                onPressed: enabled ? () => showCalibrationDialog(context, vision) : null,
                child: const Text('Kalibre Et'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _apply(BuildContext context, VisionSettings s) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final err = await vision.updateSettings(s);
    if (err != null && messenger != null && messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(err)));
    }
  }

  static String _n(double v) => v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1).replaceAll('.', ',');
}

/// Doğrulanan sayı alanı: geçerli değer "Bitti" ya da alandan çıkınca uygulanır.
class _Field<T extends num> extends StatefulWidget {
  const _Field({
    required this.fieldKey,
    required this.label,
    required this.value,
    required this.enabled,
    required this.parse,
    required this.onSubmit,
    this.suffix,
  });

  final Key fieldKey;
  final String label;
  final String value;
  final String? suffix;
  final bool enabled;
  final (T?, String?) Function(String) parse;
  final ValueChanged<T> onSubmit;

  @override
  State<_Field<T>> createState() => _FieldState<T>();
}

class _FieldState<T extends num> extends State<_Field<T>> {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();
  String? _error;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_Field<T> old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_focus.hasFocus) {
      _text.text = widget.value;
      _error = null;
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _commit() {
    if (!mounted) return;
    final (v, err) = widget.parse(_text.text);
    setState(() => _error = err);
    if (v != null && _text.text.trim() != widget.value) widget.onSubmit(v);
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: widget.fieldKey,
    controller: _text,
    focusNode: _focus,
    enabled: widget.enabled,
    // signed: iOS'ta onay tuşu olan klavye açılır; dışarı dokununca da değer uygulanır.
    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
    textInputAction: TextInputAction.done,
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9.,-]'))],
    onTapOutside: (_) => _focus.unfocus(),
    onSubmitted: (_) => _commit(),
    decoration: InputDecoration(
      labelText: widget.label,
      suffixText: widget.suffix,
      errorText: _error,
      errorMaxLines: 2,
      isDense: true,
      border: const OutlineInputBorder(),
    ),
  );
}
