import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';

import 'brand.dart';

const _body = TextStyle(color: Color(0xFF486071), fontSize: 16, height: 1.55);
const _title = TextStyle(
  color: navy,
  fontSize: 21,
  height: 1.25,
  fontWeight: FontWeight.w700,
  letterSpacing: -.45,
);

class HomeBlock extends StatelessWidget {
  const HomeBlock({
    super.key,
    required this.child,
    this.color = Colors.white,
    this.compact = false,
  });
  final Color color;
  final Widget child;
  final bool compact;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: color,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1232),
        child: LayoutBuilder(
          builder: (_, box) {
            final small = box.maxWidth < 650;
            return Padding(
              padding: EdgeInsets.symmetric(
                horizontal: small ? 20 : 36,
                vertical: compact
                    ? 32
                    : small
                    ? 44
                    : 76,
              ),
              child: child,
            );
          },
        ),
      ),
    ),
  );
}

class LandingHero extends StatelessWidget {
  const LandingHero({
    super.key,
    required this.start,
    required this.explore,
    this.login,
  });
  final VoidCallback start, explore;
  final VoidCallback? login;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final wide = box.maxWidth >= 840;
      final headline = (wide ? box.maxWidth * .055 : box.maxWidth * .1).clamp(
        34.0,
        62.0,
      );
      final intro = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: const [
                TextSpan(text: 'Speak with confidence. '),
                TextSpan(
                  text: 'Grow with every conversation.',
                  style: TextStyle(color: teal),
                ),
              ],
            ),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: headline,
              height: 1.07,
              letterSpacing: -headline * .041,
            ),
          ),
          const SizedBox(height: 22),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 505),
            child: Text(
              'Practise spoken English with an AI partner, from everyday chats to job interviews. Get feedback you can use in your next conversation.',
              style: _body.copyWith(fontSize: wide ? 19 : 17),
            ),
          ),
          const SizedBox(height: 28),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilledButton.icon(
                onPressed: start,
                icon: const Icon(Icons.mic_none_rounded),
                label: const Text('Start Practicing'),
              ),
              OutlinedButton(
                onPressed: explore,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  side: const BorderSide(color: sky),
                ),
                child: const Text('Explore Features'),
              ),
            ],
          ),
          if (login != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextButton(
                onPressed: login,
                child: const Text('Already have an account? Log in'),
              ),
            ),
        ],
      );
      return wide
          ? Row(
              children: [
                Expanded(flex: 6, child: intro),
                const SizedBox(width: 48),
                const Expanded(flex: 5, child: _ConversationPreview()),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 30,
              children: [
                intro,
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 550),
                    child: const _ConversationPreview(),
                  ),
                ),
              ],
            );
    },
  );
}

class _ConversationPreview extends StatelessWidget {
  const _ConversationPreview();
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Example conversation',
    child: LayoutBuilder(
      builder: (_, box) {
        final small = box.maxWidth < 390;
        Widget bubble(bool coach, String text) => Align(
          alignment: coach ? Alignment.centerLeft : Alignment.centerRight,
          child: FractionallySizedBox(
            widthFactor: small ? 0.94 : .86,
            child: Container(
              padding: EdgeInsets.all(small ? 14 : 20),
              decoration: BoxDecoration(
                color: coach ? Colors.white : sky,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(20),
                  topRight: const Radius.circular(20),
                  bottomLeft: Radius.circular(coach ? 4 : 20),
                  bottomRight: Radius.circular(coach ? 20 : 4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Row(
                    children: [
                      Icon(
                        coach
                            ? Icons.graphic_eq_rounded
                            : Icons.mic_none_rounded,
                        size: 19,
                        color: navy,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        coach ? 'AI partner' : 'You',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: navy,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    text,
                    style: TextStyle(
                      fontSize: small ? 16 : 18,
                      height: 1.38,
                      color: navy,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: small ? 16 : 30,
            vertical: small ? 22 : 36,
          ),
          decoration: BoxDecoration(
            color: navy,
            borderRadius: BorderRadius.circular(30),
          ),
          child: Column(
            children: [
              bubble(true, 'What part of your project are you most proud of?'),
              const _VoiceWave(),
              bubble(
                false,
                'I helped my team build a library app. Now students can find books in seconds.',
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// A short, settling voice animation. No audio or microphone access on Home.
class _VoiceWave extends StatelessWidget {
  const _VoiceWave();
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: 76,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 2600),
        builder: (_, t, _) => CustomPaint(
          painter: _WavePainter(t),
          size: const Size(double.infinity, 76),
        ),
      ),
    ),
  );
}

class _WavePainter extends CustomPainter {
  const _WavePainter(this.t);
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    final count = (size.width / 8).floor();
    if (count < 2) return;
    final paint = Paint()
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < count; i++) {
      final k = i / (count - 1);
      final x = 4 + k * (size.width - 8);
      final amplitude = math.sin(math.pi * k);
      final pulse =
          (math.sin(i * 1.62 - t * math.pi * 10) +
                  math.sin(i * .51 + t * math.pi * 6))
              .abs() *
          .5;
      final dy = 1.5 + amplitude * (4 + 17 * pulse);
      paint.color = Color.lerp(teal, beige, amplitude)!;
      canvas.drawLine(
        Offset(x, size.height / 2 - dy),
        Offset(x, size.height / 2 + dy),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter oldDelegate) => oldDelegate.t != t;
}

class FeatureGrid extends StatelessWidget {
  const FeatureGrid({super.key, required this.scroll});
  final ScrollController scroll;
  static const features = [
    (
      Icons.forum_outlined,
      'AI-Led Conversations',
      'Your AI partner asks follow-ups in casual chats, college vivas, HR interviews and office standups.',
    ),
    (
      Icons.mic_none_rounded,
      'User-Led Conversations',
      'Take the lead. Pick a scenario and speak freely with your AI partner.',
    ),
    (
      Icons.volume_up_outlined,
      'Pronunciation Coach',
      'Hear a word, record your voice and compare the two. Save words to revisit later.',
    ),
    (
      Icons.graphic_eq_rounded,
      'Speaking Analysis',
      'Check your pace in words per minute (WPM), spot fillers and repeated words or phrases, and review fluency.',
    ),
    (
      Icons.track_changes_rounded,
      'Personalized Learning',
      'Get practice ideas based on recurring difficulties and see what improves over time.',
    ),
    (
      Icons.emoji_events_outlined,
      'Progress and Gamification',
      'Track sessions, earn XP and celebrate streaks, badges and milestones.',
    ),
  ];
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 28,
    children: [
      _Reveal(
        scroll: scroll,
        child: const _Heading('Features', 'Practice that fits your goals'),
      ),
      _Columns(
        count: features.length,
        builder: (i) => _Reveal(
          scroll: scroll,
          child: _FeatureCard(data: features[i]),
        ),
      ),
    ],
  );
}

class _FeatureCard extends StatefulWidget {
  const _FeatureCard({required this.data});
  final (IconData, String, String) data;
  @override
  State<_FeatureCard> createState() => _FeatureCardState();
}

class _FeatureCardState extends State<_FeatureCard> {
  bool hovered = false;
  @override
  Widget build(BuildContext context) {
    final (icon, title, description) = widget.data;
    return MouseRegion(
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: hovered ? teal : const Color(0xFFE1E9EF)),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: navy.withValues(alpha: hovered ? 0.09 : .025),
              blurRadius: hovered ? 20 : 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: teal, size: 30),
            const SizedBox(height: 22),
            Text(title, style: _title),
            const SizedBox(height: 10),
            Text(description, style: _body),
          ],
        ),
      ),
    );
  }
}

class PracticeSteps extends StatelessWidget {
  const PracticeSteps({super.key, required this.scroll, required this.start});
  final ScrollController scroll;
  final VoidCallback start;
  static const steps = [
    'Choose a speaking scenario.',
    'Speak with your AI partner.',
    'Receive feedback and improve.',
  ];
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 32,
    children: [
      _Reveal(
        scroll: scroll,
        child: const _Heading('How It Works', 'From first words to feedback'),
      ),
      _Columns(
        count: steps.length,
        threeOnly: true,
        builder: (i) => _Reveal(
          scroll: scroll,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 21,
                backgroundColor: beige,
                foregroundColor: navy,
                child: Text(
                  '0${i + 1}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(child: Text(steps[i], style: _title)),
            ],
          ),
        ),
      ),
      FilledButton.icon(
        onPressed: start,
        icon: const Icon(Icons.arrow_forward_rounded),
        label: const Text('Choose a scenario'),
      ),
    ],
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.label, this.title);
  final String label, title;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10,
    children: [
      Text(
        label,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          letterSpacing: .6,
          color: teal,
          fontSize: 16,
        ),
      ),
      Text(
        title,
        style: _title.copyWith(
          fontSize: MediaQuery.sizeOf(context).width < 600 ? 30 : 38,
          letterSpacing: -1,
        ),
      ),
    ],
  );
}

/// Let the tallest card in each row set the height, including at large text sizes.
class _Columns extends StatelessWidget {
  const _Columns({
    required this.count,
    required this.builder,
    this.threeOnly = false,
  });
  final int count;
  final Widget Function(int) builder;
  final bool threeOnly;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final width = box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
      final columns = width >= 900
          ? 3
          : width >= 580 && !threeOnly
          ? 2
          : 1;
      return Column(
        spacing: 18,
        children: [
          for (int start = 0; start < count; start += columns)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 18,
                children: [
                  for (int i = start; i < start + columns; i++)
                    Expanded(child: builder(i)),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _Reveal extends StatefulWidget {
  const _Reveal({required this.scroll, required this.child});
  final ScrollController scroll;
  final Widget child;
  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> {
  bool shown = false;
  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(check);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.sizeOf(context);
    if (!shown) WidgetsBinding.instance.addPostFrameCallback((_) => check());
  }

  void check() {
    if (!mounted || shown || !widget.scroll.hasClients) return;
    final render = context.findRenderObject();
    if (render == null || !render.attached) return;
    final viewport = RenderAbstractViewport.of(render);
    final start = viewport.getOffsetToReveal(render, 0).offset;
    final p = widget.scroll.position;
    if (start <= p.pixels + p.viewportDimension) {
      widget.scroll.removeListener(check);
      setState(() => shown = true);
    }
  }

  @override
  void dispose() {
    widget.scroll.removeListener(check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    const duration = Duration(milliseconds: 380);
    return AnimatedOpacity(
      opacity: shown ? 1 : 0,
      duration: duration,
      curve: Curves.easeOut,
      child: AnimatedSlide(
        offset: shown ? Offset.zero : const Offset(0, .1),
        duration: duration,
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
