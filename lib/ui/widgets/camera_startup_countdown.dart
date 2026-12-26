import 'dart:math' as math;
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Animation pure-code Material 3 de type compte à rebours cinéma/TV
/// affichée dans le cadre 16:9 de la caméra pendant l'ouverture du flux HLS.
class CameraStartupCountdown extends StatefulWidget {
  /// Durée du compte à rebours principal (en secondes, ex. 12 → 1).
  final int countdownSeconds;

  const CameraStartupCountdown({
    super.key,
    this.countdownSeconds = 12,
  }) : assert(countdownSeconds > 0);

  @override
  State<CameraStartupCountdown> createState() => _CameraStartupCountdownState();
}

class _CameraStartupCountdownState extends State<CameraStartupCountdown>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<Duration> _elapsed = ValueNotifier<Duration>(Duration.zero);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      _elapsed.value = elapsed;
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _elapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = scheme.primary;
    final secondaryAccent = scheme.tertiary;

    final centerBg = Color.lerp(const Color(0xFF151925), accent, 0.14)!;
    const edgeBg = Color(0xFF0A0D14);

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment.center,
          radius: 0.95,
          colors: [centerBg, edgeBg],
        ),
      ),
      child: ValueListenableBuilder<Duration>(
        valueListenable: _elapsed,
        builder: (context, elapsed, _) {
          final totalMs = elapsed.inMilliseconds;
          final secondsElapsed = totalMs ~/ 1000;
          final subSecond = (totalMs % 1000) / 1000.0;
          final remaining = widget.countdownSeconds - secondsElapsed;
          final inCountdown = remaining > 0;

          // Légère pulsation à l'apparition de chaque seconde (1.14 → 1.0).
          final pulseT = (subSecond / 0.24).clamp(0.0, 1.0);
          final digitScale = inCountdown
              ? 1.14 - 0.14 * Curves.easeOutCubic.transform(pulseT)
              : 0.94 + 0.08 * math.sin(subSecond * 2 * math.pi);

          final statusText = inCountdown
              ? 'Ouverture du flux vidéo…'
              : 'Connexion au flux…';

          return LayoutBuilder(
            builder: (context, constraints) {
              final minDim = math.min(
                constraints.maxWidth,
                constraints.maxHeight,
              );
              final digitSize = (minDim * 0.30).clamp(24.0, 64.0);
              final compact = minDim < 150;

              return Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: _CameraCountdownPainter(
                      sweepProgress: subSecond,
                      accentColor: accent,
                      secondaryColor: secondaryAccent,
                      inCountdown: inCountdown,
                    ),
                  ),
                  Center(
                    child: Transform.scale(
                      scale: digitScale,
                      child: inCountdown
                          ? Text(
                              '$remaining',
                              key: ValueKey('countdown_digit_$remaining'),
                              style: theme.textTheme.displayMedium?.copyWith(
                                fontSize: digitSize,
                                fontWeight: FontWeight.w700,
                                height: 1.0,
                                color: Colors.white,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                shadows: [
                                  Shadow(
                                    color: accent.withValues(alpha: 0.55),
                                    blurRadius: 18,
                                  ),
                                ],
                              ),
                            )
                          : Icon(
                              Icons.videocam_rounded,
                              key: const ValueKey('countdown_connecting_icon'),
                              size: digitSize * 0.72,
                              color: Colors.white.withValues(alpha: 0.92),
                            ),
                    ),
                  ),
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: compact ? 8 : 12,
                    child: Center(
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: compact ? 10 : 12,
                          vertical: compact ? 4 : 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0E121C).withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.32),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: accent.withValues(
                                  alpha: 0.45 +
                                      0.55 *
                                          (0.5 +
                                              0.5 *
                                                  math.cos(
                                                    subSecond * 2 * math.pi,
                                                  )),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                statusText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.90),
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _CameraCountdownPainter extends CustomPainter {
  final double sweepProgress;
  final Color accentColor;
  final Color secondaryColor;
  final bool inCountdown;

  const _CameraCountdownPainter({
    required this.sweepProgress,
    required this.accentColor,
    required this.secondaryColor,
    required this.inCountdown,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final minDim = math.min(size.width, size.height);
    final outerRadius = minDim * 0.34;
    final innerRadius = minDim * 0.27;
    final sweepAngle = sweepProgress * 2 * math.pi;
    const startAngle = -math.pi / 2;

    // 1. Réticule central discret (axes horizontal et vertical)
    final crosshairPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.11)
      ..strokeWidth = 1.0;
    canvas.drawLine(
      Offset(0, center.dy),
      Offset(size.width, center.dy),
      crosshairPaint,
    );
    canvas.drawLine(
      Offset(center.dx, 0),
      Offset(center.dx, size.height),
      crosshairPaint,
    );

    // 2. Repères d'angles modernes (viseur caméra Material 3)
    final bracketMargin = (minDim * 0.085).clamp(10.0, 20.0);
    final bracketLen = (minDim * 0.08).clamp(10.0, 18.0);
    final bracketPaint = Paint()
      ..color = accentColor.withValues(alpha: 0.42)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    void drawCorner(Offset corner, double dx, double dy) {
      canvas.drawLine(corner, Offset(corner.dx + dx, corner.dy), bracketPaint);
      canvas.drawLine(corner, Offset(corner.dx, corner.dy + dy), bracketPaint);
    }

    drawCorner(Offset(bracketMargin, bracketMargin), bracketLen, bracketLen);
    drawCorner(
      Offset(size.width - bracketMargin, bracketMargin),
      -bracketLen,
      bracketLen,
    );
    drawCorner(
      Offset(bracketMargin, size.height - bracketMargin),
      bracketLen,
      -bracketLen,
    );
    drawCorner(
      Offset(size.width - bracketMargin, size.height - bracketMargin),
      -bracketLen,
      -bracketLen,
    );

    // 3. Secteur de balayage radar rotatif (traînée lumineuse)
    final sectorRect = Rect.fromCircle(center: center, radius: outerRadius);
    final sweepGradient = SweepGradient(
      startAngle: 0,
      endAngle: 2 * math.pi,
      colors: [
        Colors.transparent,
        Colors.transparent,
        accentColor.withValues(alpha: 0.08),
        accentColor.withValues(alpha: 0.34),
      ],
      stops: const [0.0, 0.58, 0.84, 1.0],
      transform: GradientRotation(startAngle + sweepAngle - 2 * math.pi),
    );
    final radarFillPaint = Paint()
      ..shader = sweepGradient.createShader(sectorRect)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, outerRadius, radarFillPaint);

    // 4. Disque central sombre tonal pour assurer la lisibilité du chiffre
    final corePaint = Paint()
      ..color = const Color(0xFF101420).withValues(alpha: 0.72)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, innerRadius, corePaint);

    // 5. Double anneau concentrique + 12 graduations
    final outerRingPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, outerRadius, outerRingPaint);

    final innerRingPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.12)
      ..strokeWidth = 1.25
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, innerRadius, innerRingPaint);

    final tickPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.24)
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 12; i++) {
      final angle = startAngle + i * (math.pi / 6);
      final isMajor = i % 3 == 0;
      final r1 = outerRadius - (isMajor ? 7.0 : 4.0);
      final r2 = outerRadius;
      canvas.drawLine(
        Offset(center.dx + r1 * math.cos(angle), center.dy + r1 * math.sin(angle)),
        Offset(center.dx + r2 * math.cos(angle), center.dy + r2 * math.sin(angle)),
        tickPaint,
      );
    }

    // 6. Arc de progression Material 3 sur l'anneau externe
    final progressPaint = Paint()
      ..color = inCountdown ? accentColor : secondaryColor
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    if (inCountdown) {
      canvas.drawArc(
        sectorRect,
        startAngle,
        sweepAngle,
        false,
        progressPaint,
      );
    } else {
      // En mode attente prolongée (> 12 s), fait tourner l'arc de manière continue
      canvas.drawArc(
        sectorRect,
        startAngle + sweepAngle - math.pi * 0.65,
        math.pi * 0.65,
        false,
        progressPaint..color = accentColor,
      );
    }

    // 7. Aiguille de balayage + point lumineux sur le bord
    final leadAngle = startAngle + sweepAngle;
    final tip = Offset(
      center.dx + outerRadius * math.cos(leadAngle),
      center.dy + outerRadius * math.sin(leadAngle),
    );
    final armStart = Offset(
      center.dx + innerRadius * math.cos(leadAngle),
      center.dy + innerRadius * math.sin(leadAngle),
    );
    canvas.drawLine(
      armStart,
      tip,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      tip,
      4.5,
      Paint()..color = accentColor.withValues(alpha: 0.35),
    );
    canvas.drawCircle(
      tip,
      2.5,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant _CameraCountdownPainter oldDelegate) {
    return oldDelegate.sweepProgress != sweepProgress ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.secondaryColor != secondaryColor ||
        oldDelegate.inCountdown != inCountdown;
  }
}
