import 'package:material_ui/material_ui.dart';

import '../../vision/charge_light.dart';
import '../../vision/charge_monitor.dart';
import '../theme.dart';
import 'section_card.dart';

/// Kameranın gördüğü istasyon ışığı ve şarj durumu.
class ChargeCard extends StatelessWidget {
  const ChargeCard({super.key, required this.charge});

  final ChargeMonitor charge;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: charge,
      builder: (context, _) {
        final on = charge.charging;
        final d = charge.chargingFor;
        final time = '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
        final light = switch (charge.light) {
          ChargeLight.red => 'Işık: kırmızı',
          ChargeLight.blue => 'Işık: mavi',
          ChargeLight.none => 'Işık görünmüyor. Nişangâhı istasyondaki kartın ışığına tut.',
        };
        return SectionCard(
          title: 'Şarj istasyonu',
          icon: Icons.ev_station_rounded,
          child: Row(
            children: [
              Icon(
                on ? Icons.bolt_rounded : Icons.power_off_rounded,
                size: 36,
                color: on ? YtuColors.ok : YtuColors.stale,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      on ? 'Şarj oluyor · $time' : 'Şarj olmuyor',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: on ? YtuColors.ok : YtuColors.navy,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(light, style: const TextStyle(fontSize: 13, color: YtuColors.textMuted)),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
