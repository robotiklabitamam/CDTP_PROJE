import 'package:material_ui/material_ui.dart';

import '../../test_engine/test_trace.dart';
import '../theme.dart';

/// Büyük GEÇTİ / KALDI etiketi.
class ResultBanner extends StatelessWidget {
  const ResultBanner({super.key, required this.pass, this.compact = false});

  final bool pass;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = pass ? YtuColors.ok : YtuColors.danger;
    if (compact) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
        child: Text(
          pass ? 'GEÇTİ' : 'KALDI',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(pass ? Icons.verified_rounded : Icons.cancel_rounded, color: Colors.white, size: 34),
          const SizedBox(width: 10),
          Text(
            pass ? 'GEÇTİ' : 'KALDI',
            style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 2),
          ),
        ],
      ),
    );
  }
}

/// Kriterin ekrandaki açıklaması. Mesafe, dönüş açısı ve bunların kabul
/// aralıkları yazılmaz (eski kayıtlarda da); süre ve gövde eğimi yazılır.
String criterionText(Criterion c) {
  if (c.notMeasured) return '${c.measured} · sonuca katılmadı';
  const timed = {'duration', 'marker_visible', 'reaction', 'tilt', 'no_fall'};
  if (timed.contains(c.id) || c.id.startsWith('recovery')) return '${c.measured}  ·  eşik ${c.threshold}';
  // "İleri (98 cm)" → "İleri"; "oynama 1,2 cm", "0,98 m ileri", "92° sola" → sağlandı/sağlanmadı.
  final text = c.measured.replaceAll(RegExp(r'\s*\([^)]*cm\)'), '');
  if (RegExp(r'\d\s*(cm|m\b|°)').hasMatch(text)) return c.pass ? 'sağlandı' : 'sağlanmadı';
  return text;
}

/// Kriterlerin sonuçları.
class CriteriaTable extends StatelessWidget {
  const CriteriaTable({super.key, required this.criteria});

  final List<Criterion> criteria;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final c in criteria)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  c.notMeasured
                      ? Icons.visibility_off_rounded
                      : c.pass
                      ? Icons.check_circle_rounded
                      : Icons.cancel_rounded,
                  size: 20,
                  color: c.notMeasured
                      ? YtuColors.textMuted
                      : c.pass
                      ? YtuColors.ok
                      : YtuColors.danger,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.label, style: const TextStyle(fontWeight: FontWeight.w700, color: YtuColors.navy)),
                      Text(
                        criterionText(c),
                        style: const TextStyle(fontSize: 12, color: YtuColors.textMuted, fontFeatures: tabularFigures),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
