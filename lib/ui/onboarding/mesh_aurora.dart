import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// A palette of the four luminous colours that make one mesh — the Flutter
/// port of BitChord's `MeshPalette`. The welcome's background cycles through a
/// set of these, crossfading from one to the next so the colour never sits
/// still.
@immutable
class MeshPalette {
  const MeshPalette(this.colors);

  /// Four vivid colours, in the order the blobs are laid out: top-left,
  /// top-right, bottom-right, bottom-left.
  final List<Color> colors;

  static MeshPalette lerp(MeshPalette a, MeshPalette b, double t) {
    final int n = math.min(a.colors.length, b.colors.length);
    return MeshPalette(<Color>[
      for (int i = 0; i < n; i++) Color.lerp(a.colors[i], b.colors[i], t)!,
    ]);
  }
}

/// The welcome's palettes — red, violet and ember, the brand's own colours,
/// plus the sunset, ocean, aurora, grape and gold BitChord cycles through.
const List<MeshPalette> welcomeMeshPalettes = <MeshPalette>[
  // Red, violet, ember.
  MeshPalette(<Color>[
    Color(0xFFFA2D48),
    Color(0xFF7B2FF7),
    Color(0xFFFF7A45),
    Color(0xFF2E1A8A),
  ]),
  // Sunset.
  MeshPalette(<Color>[
    Color(0xFFFF4E8A),
    Color(0xFFFF9A3C),
    Color(0xFFE0245E),
    Color(0xFF6A1B9A),
  ]),
  // Ocean.
  MeshPalette(<Color>[
    Color(0xFF1E88E5),
    Color(0xFF00BFA5),
    Color(0xFF5E35B1),
    Color(0xFF0D47A1),
  ]),
  // Aurora.
  MeshPalette(<Color>[
    Color(0xFF00C853),
    Color(0xFF00B8D4),
    Color(0xFF7C4DFF),
    Color(0xFF1A237E),
  ]),
  // Grape and rose.
  MeshPalette(<Color>[
    Color(0xFFD500F9),
    Color(0xFFFF4081),
    Color(0xFF651FFF),
    Color(0xFF4A148C),
  ]),
  // Gold.
  MeshPalette(<Color>[
    Color(0xFFFFB300),
    Color(0xFFFF5252),
    Color(0xFFF06292),
    Color(0xFF6D2E46),
  ]),
];

/// The welcome's second page: warmer, all red and rose — that page leans into
/// the account and the app it lets you into.
const List<MeshPalette> connectMeshPalettes = <MeshPalette>[
  MeshPalette(<Color>[
    Color(0xFFFF1E3C),
    Color(0xFFC2185B),
    Color(0xFFFF8F3D),
    Color(0xFF4A1C8C),
  ]),
  MeshPalette(<Color>[
    Color(0xFFE53935),
    Color(0xFFFF6E40),
    Color(0xFFAD1457),
    Color(0xFF311B92),
  ]),
  MeshPalette(<Color>[
    Color(0xFFFF3D00),
    Color(0xFFD81B60),
    Color(0xFF8E24AA),
    Color(0xFFB71C1C),
  ]),
  MeshPalette(<Color>[
    Color(0xFFF50057),
    Color(0xFFFF9100),
    Color(0xFFC51162),
    Color(0xFF4527A0),
  ]),
];

/// How long one palette holds before the next one is fully in.
const int meshCycleMillis = 9000;

/// The Apple Music "Now Playing" backdrop, used as the welcome's background:
/// four luminous colour blobs drawn as soft radial gradients and blurred into
/// one mesh, drifting slowly so the colour keeps moving. Ported from
/// BitChord's `MeshGradientBackground`.
class MeshAurora extends StatelessWidget {
  const MeshAurora({
    super.key,
    required this.palette,
    this.drift = true,
    this.blurRadius = 64,
    this.dim = 0.2,
    this.child,
  });

  final MeshPalette palette;

  /// Whether the blobs orbit. Off for a still image.
  final bool drift;

  /// How far the four colours smear into each other.
  final double blurRadius;

  /// How far the whole mesh is pulled down towards black, so white type sits
  /// on it comfortably.
  final double dim;

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final Widget mesh = drift
        ? _DriftingMesh(palette: palette, blur: blurRadius, dim: dim)
        : _MeshPaint(palette: palette, phase: 0.8, blur: blurRadius, dim: dim);
    return RepaintBoundary(
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            mesh,
            if (child != null) child!,
          ],
        ),
      ),
    );
  }
}

/// One palette after another, for as long as it is mounted — BitChord's
/// `cyclingMeshPalette`, as a surface. Each palette holds for [stepMillis] and
/// the last quarter of that melts into the next, so the colour steps instead
/// of sliding under a permanent haze. Shows the first palette and holds it
/// when the device has asked for no animation.
class CyclingMeshAurora extends StatefulWidget {
  const CyclingMeshAurora({
    super.key,
    required this.palettes,
    this.stepMillis = meshCycleMillis,
    this.drift = true,
    this.dim = 0.2,
    this.blurRadius = 64,
    this.child,
  });

  final List<MeshPalette> palettes;
  final int stepMillis;
  final bool drift;
  final double dim;
  final double blurRadius;
  final Widget? child;

  @override
  State<CyclingMeshAurora> createState() => _CyclingMeshAuroraState();
}

class _CyclingMeshAuroraState extends State<CyclingMeshAurora>
    with SingleTickerProviderStateMixin {
  // One controller runs the whole list, not one step: it repeats over
  // [stepMillis] × however many palettes there are, so the position inside
  // the list is just the controller's own value times that count. A
  // controller per step would have to be restarted on every wrap, and the
  // restart is exactly where a crossfade would be dropped.
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: _cycle,
  )..repeat();

  MeshPalette? _last;
  Widget? _lastBuilt;

  Duration get _cycle =>
      Duration(milliseconds: widget.stepMillis * math.max(1, widget.palettes.length));

  @override
  void didUpdateWidget(CyclingMeshAurora oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The welcome's two pages carry different lists, and the clock runs the
    // whole list: a shorter one would otherwise step at the old one's pace.
    if (oldWidget.stepMillis != widget.stepMillis ||
        oldWidget.palettes.length != widget.palettes.length) {
      _clock.duration = _cycle;
      _clock
        ..value = 0
        ..repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  /// The colour at [t] ∈ [0, 1) of the whole list's cycle: the current
  /// palette held for most of its step, then melting into the next over the
  /// last quarter.
  MeshPalette _paletteAt(double t) {
    final List<MeshPalette> palettes = widget.palettes;
    if (palettes.isEmpty) {
      return const MeshPalette(<Color>[
        Color(0xFF3A1C71),
        Color(0xFFD76D77),
        Color(0xFF2B5876),
        Color(0xFFFFAF7B),
      ]);
    }
    if (palettes.length == 1) return palettes.first;
    final double pos = t * palettes.length;
    final int step = pos.floor() % palettes.length;
    final double local = pos - pos.floorToDouble();
    final MeshPalette a = palettes[step];
    final MeshPalette b = palettes[(step + 1) % palettes.length];
    final double fade = ((local - 0.74) / 0.26).clamp(0.0, 1.0);
    return MeshPalette.lerp(a, b, Curves.easeInOut.transform(fade));
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return MeshAurora(
        palette: widget.palettes.isEmpty ? _paletteAt(0) : widget.palettes.first,
        drift: false,
        blurRadius: widget.blurRadius,
        dim: widget.dim,
        child: widget.child,
      );
    }
    return ListenableBuilder(
      listenable: _clock,
      builder: (BuildContext context, Widget? _) {
        final MeshPalette palette = _paletteAt(_clock.value);
        // A held palette (most of the cycle) rebuilds nothing: the same widget
        // instance short-circuits the subtree, so the expensive blurred layer
        // is only re-painted while the colour is actually moving.
        if (identical(palette, _last) || _sameColors(palette, _last)) {
          return _lastBuilt!;
        }
        _last = palette;
        return _lastBuilt = MeshAurora(
          palette: palette,
          drift: widget.drift,
          blurRadius: widget.blurRadius,
          dim: widget.dim,
          child: widget.child,
        );
      },
    );
  }

  static bool _sameColors(MeshPalette a, MeshPalette? b) {
    if (b == null || a.colors.length != b.colors.length) return false;
    for (int i = 0; i < a.colors.length; i++) {
      if (a.colors[i] != b.colors[i]) return false;
    }
    return true;
  }
}

/// The blobs on a slow orbit, redrawn around ten times a second rather than
/// every frame — the drift is ambient, and a full-screen blur at refresh rate
/// is the most expensive thing a welcome page can do.
class _DriftingMesh extends StatefulWidget {
  const _DriftingMesh({
    required this.palette,
    required this.blur,
    required this.dim,
  });

  final MeshPalette palette;
  final double blur;
  final double dim;

  @override
  State<_DriftingMesh> createState() => _DriftingMeshState();
}

class _DriftingMeshState extends State<_DriftingMesh> {
  static const Duration _tick = Duration(milliseconds: 90);
  static const double _radiansPerTick = 0.045;

  Timer? _timer;
  double _phase = 0.8;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_tick, (_) {
      if (mounted) setState(() => _phase += _radiansPerTick);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _MeshPaint(
      palette: widget.palette,
      phase: _phase,
      blur: widget.blur,
      dim: widget.dim,
    );
  }
}

class _MeshPaint extends StatelessWidget {
  const _MeshPaint({
    required this.palette,
    required this.phase,
    required this.blur,
    required this.dim,
  });

  final MeshPalette palette;
  final double phase;
  final double blur;
  final double dim;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _MeshPainter(
        palette: palette,
        phase: phase,
        blur: blur,
        dim: dim,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _MeshPainter extends CustomPainter {
  _MeshPainter({
    required this.palette,
    required this.phase,
    required this.blur,
    required this.dim,
  });

  final MeshPalette palette;
  final double phase;
  final double blur;
  final double dim;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    final List<Color> colors = palette.colors;
    final Color base = colors.length >= 4 ? colors[3] : Colors.black;
    final List<Offset> anchors = <Offset>[
      Offset(size.width * 0.16, size.height * 0.12),
      Offset(size.width * 0.88, size.height * 0.26),
      Offset(size.width * 0.74, size.height * 0.9),
      Offset(size.width * 0.1, size.height * 0.8),
    ];
    final double radius = size.shortestSide * 0.78;

    // Everything — base and blobs — is painted inside one blurred layer, so
    // the four colours melt together instead of sitting as four circles.
    canvas.saveLayer(
      rect,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          tileMode: TileMode.decal,
        ),
    );
    canvas.drawRect(rect, Paint()..color = Color.lerp(Colors.black, base, 0.7)!);
    for (int i = 0; i < colors.length && i < anchors.length; i++) {
      final double a = phase + i * (math.pi / 2);
      final Offset c = anchors[i] +
          Offset(
            math.cos(a) * size.width * 0.055,
            math.sin(a * 0.8) * size.height * 0.045,
          );
      canvas.drawCircle(
        c,
        radius,
        Paint()
          ..shader = ui.Gradient.radial(
            c,
            radius,
            <Color>[
              colors[i].withValues(alpha: 0.98),
              colors[i].withValues(alpha: 0),
            ],
            <double>[0, 1],
          ),
      );
    }
    canvas.restore();

    // Pull the mesh down so white type sits on it without a scrim.
    canvas.drawRect(
      rect,
      Paint()..color = Colors.black.withValues(alpha: dim),
    );
  }

  @override
  bool shouldRepaint(_MeshPainter old) =>
      old.phase != phase ||
      old.blur != blur ||
      old.dim != dim ||
      old.palette != palette;
}
