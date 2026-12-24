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

/// Kriterlerin ölçülen değerleri ve eşikleri.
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
                        c.notMeasured
                            ? '${c.measured} · sonuca katılmadı'
                            : '${c.measured}  ·  eşik ${c.threshold}',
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
