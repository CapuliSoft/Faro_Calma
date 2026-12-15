import 'dart:math';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:gtc6/core/theme/colors.dart';

class Ball {
  Offset position;
  Offset velocity;
  double radius;
  Color color;
  double opacity;

  Ball({
    required this.position,
    required this.velocity,
    required this.radius,
    required this.color,
    this.opacity = 1.0,
  });

  /// Updates ball physics and returns `true` if the ball hit the bottom or
  /// side boundary and should be removed.
  bool updatePhysics(Size bounds, double gravity, double friction) {
    // Apply gravity
    velocity = Offset(velocity.dx, velocity.dy + gravity);

    // Apply friction/air resistance
    velocity = Offset(velocity.dx * friction, velocity.dy * friction);

    // Update position
    position += velocity;

    // Remove ball when it reaches left, right, or bottom screen limit
    if (position.dx - radius <= 0 ||
        position.dx + radius >= bounds.width ||
        position.dy + radius >= bounds.height) {
      return true;
    }

    // Bounce off top wall
    if (position.dy - radius < 0) {
      position = Offset(position.dx, radius);
      velocity = Offset(velocity.dx, -velocity.dy * 0.8);
    }

    return false;
  }
}

class _PopEffect {
  final Offset position;
  final double startRadius;
  final Color color;
  double progress;

  _PopEffect({
    required this.position,
    required this.startRadius,
    required this.color,
  }) : progress = 0.0;
}

class BouncingBallsCanvas extends StatefulWidget {
  const BouncingBallsCanvas({super.key});

  @override
  State<BouncingBallsCanvas> createState() => _BouncingBallsCanvasState();
}

class _BouncingBallsCanvasState extends State<BouncingBallsCanvas>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const int _maxBalls = 35;
  static const int _audioPoolSize = 3;
  static const Duration _soundCooldown = Duration(milliseconds: 80);

  late AnimationController _controller;
  final List<Ball> _balls = [];
  final List<_PopEffect> _popEffects = [];
  final Random _random = Random();

  Size _canvasSize = Size.zero;
  double _gravity = 0.3;
  final double _friction = 0.99;
  bool _useGravity = true;
  bool _soundEnabled = true;
  bool _isAppInBackground = false;

  final List<AudioPlayer> _audioPool = [];
  final List<Uint8List> _cachedBubbleWavs = [];
  int _nextPlayerIndex = 0;
  DateTime _lastSoundTime = DateTime.fromMillisecondsSinceEpoch(0);

  // ── Pre-cached bubble sound synthesis ───────────────────────────

  void _initAudioPool() {
    for (int i = 0; i < _audioPoolSize; i++) {
      final player = AudioPlayer();
      player.setReleaseMode(ReleaseMode.stop);
      _audioPool.add(player);
    }

    // Pre-generate 5 pitch-varied bubble WAVs using sine-sweep synthesis
    // once so tapping/dragging never blocks the UI thread.
    const pitches = [420.0, 520.0, 620.0, 740.0, 860.0];
    for (final baseFreq in pitches) {
      _cachedBubbleWavs.add(_buildBubbleWav(baseFreq));
    }
  }

  Uint8List _buildBubbleWav(double baseFreq) {
    const int sampleRate = 22050;
    const int durationMs = 90;
    const int numSamples = sampleRate * durationMs ~/ 1000;

    final ByteData pcm = ByteData(numSamples * 2);
    for (int i = 0; i < numSamples; i++) {
      final double t = i / sampleRate;
      final double freq =
          baseFreq + (baseFreq * 1.5) * (t / (durationMs / 1000));
      final double envelope =
          (1.0 - (i / numSamples)) *
          (i < numSamples * 0.1 ? i / (numSamples * 0.1) : 1.0);
      final double sample = sin(2 * pi * freq * t) * envelope * 0.7;
      pcm.setInt16(
        i * 2,
        (sample * 32767).round().clamp(-32768, 32767),
        Endian.little,
      );
    }

    final int dataSize = numSamples * 2;
    final ByteData header = ByteData(44);
    header.setUint8(0, 0x52);
    header.setUint8(1, 0x49);
    header.setUint8(2, 0x46);
    header.setUint8(3, 0x46);
    header.setUint32(4, 36 + dataSize, Endian.little);
    header.setUint8(8, 0x57);
    header.setUint8(9, 0x41);
    header.setUint8(10, 0x56);
    header.setUint8(11, 0x45);
    header.setUint8(12, 0x66);
    header.setUint8(13, 0x6D);
    header.setUint8(14, 0x74);
    header.setUint8(15, 0x20);
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, 1, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * 2, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    header.setUint8(36, 0x64);
    header.setUint8(37, 0x61);
    header.setUint8(38, 0x74);
    header.setUint8(39, 0x61);
    header.setUint32(40, dataSize, Endian.little);

    final Uint8List wav = Uint8List(44 + dataSize);
    wav.setRange(0, 44, header.buffer.asUint8List());
    wav.setRange(44, 44 + dataSize, pcm.buffer.asUint8List());
    return wav;
  }

  void _playBubble() {
    if (!_soundEnabled || _isAppInBackground || _cachedBubbleWavs.isEmpty) {
      return;
    }

    final now = DateTime.now();
    if (now.difference(_lastSoundTime) < _soundCooldown) {
      return;
    }
    _lastSoundTime = now;

    final player = _audioPool[_nextPlayerIndex];
    _nextPlayerIndex = (_nextPlayerIndex + 1) % _audioPool.length;
    final wav = _cachedBubbleWavs[_random.nextInt(_cachedBubbleWavs.length)];

    player.play(BytesSource(wav), volume: 0.65).catchError((_) {});
  }

  void _stopAllAudio() {
    for (final player in _audioPool) {
      player.stop().catchError((_) {});
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initAudioPool();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..addListener(_updatePhysics);
    _controller.repeat();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isAppInBackground = true;
      _controller.stop();
      _stopAllAudio();
    } else if (state == AppLifecycleState.resumed) {
      _isAppInBackground = false;
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    }
  }

  void _updatePhysics() {
    if (_isAppInBackground || _canvasSize.isEmpty) return;
    if (_balls.isEmpty && _popEffects.isEmpty) return;

    setState(() {
      final double g = _useGravity ? _gravity : 0.0;

      for (int i = _balls.length - 1; i >= 0; i--) {
        final ball = _balls[i];
        final hitEdge = ball.updatePhysics(_canvasSize, g, _friction);
        if (hitEdge) {
          _popEffects.add(
            _PopEffect(
              position: Offset(
                ball.position.dx.clamp(ball.radius, _canvasSize.width - ball.radius),
                ball.position.dy.clamp(ball.radius, _canvasSize.height - ball.radius),
              ),
              startRadius: ball.radius,
              color: ball.color,
            ),
          );
          _balls.removeAt(i);
        }
      }

      // Handle ball-to-ball collisions
      for (int i = 0; i < _balls.length; i++) {
        for (int j = i + 1; j < _balls.length; j++) {
          _checkBallCollision(_balls[i], _balls[j]);
        }
      }

      // Advance pop animations
      for (int i = _popEffects.length - 1; i >= 0; i--) {
        _popEffects[i].progress += 0.08;
        if (_popEffects[i].progress >= 1.0) {
          _popEffects.removeAt(i);
        }
      }
    });
  }

  void _checkBallCollision(Ball b1, Ball b2) {
    final double dx = b2.position.dx - b1.position.dx;
    final double dy = b2.position.dy - b1.position.dy;
    final double distance = sqrt(dx * dx + dy * dy);
    final double minDistance = b1.radius + b2.radius;

    if (distance < minDistance) {
      final double overlap = minDistance - distance;
      final double divisor = distance == 0 ? 0.001 : distance;
      final Offset normal = Offset(dx / divisor, dy / divisor);

      b1.position -= normal * (overlap * 0.5);
      b2.position += normal * (overlap * 0.5);

      final Offset relativeVelocity = b2.velocity - b1.velocity;
      final double velAlongNormal =
          relativeVelocity.dx * normal.dx + relativeVelocity.dy * normal.dy;

      if (velAlongNormal < 0) {
        const double restitution = 0.85;
        double impulse = -(1 + restitution) * velAlongNormal;
        impulse /= (1 / b1.radius + 1 / b2.radius);

        final Offset impulseVector = normal * impulse;
        b1.velocity -= impulseVector * (1 / b1.radius);
        b2.velocity += impulseVector * (1 / b2.radius);
      }
    }
  }

  void _addBall(Offset touchPosition) {
    if (_canvasSize.isEmpty) return;

    final double radius = _random.nextDouble() * 20 + 20;
    // Clamp spawn position inside canvas so it doesn't pop immediately on tap
    final Offset safePos = Offset(
      touchPosition.dx.clamp(radius + 2, max(radius + 2, _canvasSize.width - radius - 2)),
      touchPosition.dy.clamp(radius + 2, max(radius + 2, _canvasSize.height - radius - 2)),
    );

    final List<Color> colors = SensoryColors.gameColors;
    setState(() {
      _balls.add(
        Ball(
          position: safePos,
          velocity: Offset(
            (_random.nextDouble() - 0.5) * 12,
            (_random.nextDouble() - 0.5) * 12,
          ),
          radius: radius,
          color: colors[_random.nextInt(colors.length)],
        ),
      );

      if (_balls.length > _maxBalls) {
        _balls.removeAt(0);
      }
    });
    _playBubble();
  }

  void _handleTap(TapUpDetails details) {
    _addBall(details.localPosition);
  }

  void _handleDrag(DragUpdateDetails details) {
    if (_random.nextDouble() < 0.25) {
      _addBall(details.localPosition);
    }
  }

  void _clearBalls() {
    setState(() {
      _balls.clear();
      _popEffects.clear();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    for (final player in _audioPool) {
      player.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isEs = Localizations.localeOf(context).languageCode == 'es';
    return Column(
      children: [
        // Controls Column
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Text(
                        isEs ? 'Gravedad' : 'Gravity',
                        style: TextStyle(
                          color: SensoryColors.textDark.withValues(alpha: 0.8),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Switch(
                        value: _useGravity,
                        activeThumbColor: SensoryColors.primary,
                        onChanged: (value) {
                          setState(() {
                            _useGravity = value;
                          });
                        },
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          _soundEnabled
                              ? Icons.volume_up_rounded
                              : Icons.volume_off_rounded,
                        ),
                        color: _soundEnabled
                            ? SensoryColors.primary
                            : SensoryColors.textDark.withValues(alpha: 0.5),
                        tooltip: _soundEnabled
                            ? (isEs ? 'Silenciar sonido' : 'Mute sound')
                            : (isEs ? 'Activar sonido' : 'Unmute sound'),
                        onPressed: () {
                          setState(() => _soundEnabled = !_soundEnabled);
                          if (!_soundEnabled) _stopAllAudio();
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded),
                        color: SensoryColors.textDark,
                        onPressed: _clearBalls,
                      ),
                    ],
                  ),
                ],
              ),
              if (_useGravity)
                Row(
                  children: [
                    Text(
                      isEs ? 'Fuerza: ' : 'Strength: ',
                      style: TextStyle(
                        color: SensoryColors.textDark.withValues(alpha: 0.8),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: _gravity,
                        min: 0.1,
                        max: 1.0,
                        activeColor: SensoryColors.primary,
                        inactiveColor: SensoryColors.primary.withValues(
                          alpha: 0.2,
                        ),
                        onChanged: (value) {
                          setState(() {
                            _gravity = value;
                          });
                        },
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),

        // Interaction Canvas
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _canvasSize = Size(constraints.maxWidth, constraints.maxHeight);
              return ClipRect(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: _handleTap,
                  onPanUpdate: _handleDrag,
                  child: CustomPaint(
                    size: _canvasSize,
                    painter: BallsPainter(
                      balls: _balls,
                      popEffects: _popEffects,
                    ),
                  ),
                ),
              );
            },
          ),
        ),

        // Instructional Bottom Sheet / Text
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: Text(
            isEs
                ? '¡Toca o arrastra el dedo por la pantalla para crear bolitas!'
                : 'Tap or drag your finger on the screen to create balls!',
            style: TextStyle(
              color: SensoryColors.textLight,
              fontSize: 14,
              fontStyle: FontStyle.italic,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}

class BallsPainter extends CustomPainter {
  final List<Ball> balls;
  final List<_PopEffect> popEffects;

  final Paint _glowPaint = Paint()..style = PaintingStyle.fill;
  final Paint _fillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _highlightPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.4)
    ..style = PaintingStyle.fill;
  final Paint _borderPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.6)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;
  final Paint _popPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.0;

  BallsPainter({required this.balls, required this.popEffects});

  @override
  void paint(Canvas canvas, Size size) {
    for (final ball in balls) {
      // Soft outer halo (no expensive MaskFilter.blur per frame)
      _glowPaint.color = ball.color.withValues(alpha: 0.16);
      canvas.drawCircle(ball.position, ball.radius + 4, _glowPaint);

      // Main ball body
      _fillPaint.color = ball.color.withValues(alpha: 0.95);
      canvas.drawCircle(ball.position, ball.radius, _fillPaint);

      // Highlight for 3D look (soft bubble effect)
      canvas.drawCircle(
        Offset(
          ball.position.dx - ball.radius * 0.35,
          ball.position.dy - ball.radius * 0.35,
        ),
        ball.radius * 0.25,
        _highlightPaint,
      );

      // Outer delicate ring
      canvas.drawCircle(ball.position, ball.radius, _borderPaint);
    }

    for (final pop in popEffects) {
      final double alpha = (1.0 - pop.progress).clamp(0.0, 1.0);
      _popPaint.color = pop.color.withValues(alpha: alpha * 0.7);
      canvas.drawCircle(
        pop.position,
        pop.startRadius * (1.0 + pop.progress * 0.5),
        _popPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant BallsPainter oldDelegate) {
    return true;
  }
}
