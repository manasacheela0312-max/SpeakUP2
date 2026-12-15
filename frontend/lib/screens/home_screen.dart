import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';

import '../widgets/brand.dart';
import '../widgets/home_sections.dart';

enum _Section {
  home('Home'),
  features('Features'),
  steps('How It Works');

  const _Section(this.label);
  final String label;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    required this.signedIn,
    required this.onOpen,
  });
  final ScrollController controller;
  final bool signedIn;
  final Future<void> Function(AppDestination destination, {bool register})
  onOpen;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final anchors = {for (final section in _Section.values) section: GlobalKey()};
  _Section active = _Section.home;
  static const destinations = [
    AppDestination.dashboard,
    AppDestination.practice,
    AppDestination.pronunciation,
    AppDestination.profile,
  ];

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(trackSection);
  }

  @override
  void dispose() {
    widget.controller.removeListener(trackSection);
    super.dispose();
  }

  double offset(_Section section) {
    final render = anchors[section]!.currentContext?.findRenderObject();
    if (render == null || !render.attached) return 0;
    return RenderAbstractViewport.of(render)
        .getOffsetToReveal(render, 0)
        .offset;
  }

  void trackSection() {
    if (!mounted || !widget.controller.hasClients) return;
    final position = widget.controller.position;
    if (!position.hasContentDimensions) return;
    final marker = position.pixels + position.viewportDimension * .24;
    final current = position.extentAfter < 2 && position.pixels > 0
        ? _Section.steps
        : _Section.values.lastWhere(
            (s) => offset(s) <= marker,
            orElse: () => _Section.home,
          );
    if (current != active) setState(() => active = current);
  }

  void scrollTo(_Section section) {
    final controller = widget.controller;
    final target = offset(section)
        .clamp(0.0, controller.position.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpTo(target);
    } else {
      controller.animateTo(
        target,
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  void navigate(String label) {
    for (final s in _Section.values) {
      if (s.label == label) {
        scrollTo(s);
        return;
      }
    }
    widget.onOpen(destinations.firstWhere((d) => d.label == label));
  }

  Widget link(String label, {bool footer = false}) {
    final selected = active.label == label && !footer;
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: () => navigate(label),
        style: TextButton.styleFrom(
          foregroundColor: footer ? Colors.white : navy,
          backgroundColor: selected ? sky.withValues(alpha: .5) : null,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = [
      for (final s in _Section.values) s.label,
      for (final d in destinations) d.label,
    ];
    final links = Row(
      mainAxisSize: MainAxisSize.min,
      children: [for (final label in labels) link(label)],
    );
    final brand = SpeakUpBrand(onPressed: () => scrollTo(_Section.home));
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Material(
              color: Colors.white,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1232),
                  child: LayoutBuilder(
                    builder: (_, box) {
                      final full =
                          box.maxWidth >=
                          1110 *
                              MediaQuery.textScalerOf(context).scale(14) /
                              14;
                      return Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: box.maxWidth < 600 ? 16 : 32,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            if (full)
                              Flexible(flex: 2, child: brand)
                            else
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: brand,
                                ),
                              ),
                            if (full)
                              Flexible(
                                flex: 9,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: links,
                                ),
                              ),

                            if (!widget.signedIn)
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 42),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                ),
                                onPressed: () => widget.onOpen(
                                  AppDestination.dashboard,
                                  register: true,
                                ),
                                child: const Text('Create account'),
                              ),
                            if (!full)
                              PopupMenuButton<String>(
                                tooltip: 'Navigation menu',
                                icon: const Icon(Icons.menu_rounded),
                                onSelected: navigate,
                                itemBuilder: (_) => [
                                  for (final label in labels)
                                    PopupMenuItem(
                                      value: label,
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              label,
                                              style: TextStyle(
                                                fontWeight:
                                                    active.label == label
                                                    ? FontWeight.bold
                                                    : null,
                                              ),
                                            ),
                                          ),
                                          if (active.label == label)
                                            const Icon(
                                              Icons.check_rounded,
                                              color: teal,
                                              size: 18,
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            const Divider(height: 1, thickness: 1, color: Color(0xFFE5EBEF)),
            Expanded(
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => trackSection(),
                  );
                  return false;
                },
                child: SingleChildScrollView(
                  controller: widget.controller,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      HomeBlock(
                        key: anchors[_Section.home],
                        child: LandingHero(
                          start: () => widget.onOpen(
                            AppDestination.practice,
                            register: !widget.signedIn,
                          ),
                          explore: () => scrollTo(_Section.features),
                          login: widget.signedIn
                              ? null
                              : () => widget.onOpen(AppDestination.dashboard),
                        ),
                      ),
                      HomeBlock(
                        key: anchors[_Section.features],
                        color: const Color(0xFFF5F8FA),
                        child: FeatureGrid(scroll: widget.controller),
                      ),
                      HomeBlock(
                        key: anchors[_Section.steps],
                        child: PracticeSteps(
                          scroll: widget.controller,
                          start: () => widget.onOpen(
                            AppDestination.practice,
                            register: !widget.signedIn,
                          ),
                        ),
                      ),
                      Material(
                        color: navy,
                        child: HomeBlock(
                          color: Colors.transparent,
                          compact: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SpeakUpBrand(
                                inverse: true,
                                onPressed: () => scrollTo(_Section.home),
                              ),
                              const Text(
                                'Better English, one conversation at a time.',
                                style: TextStyle(color: sky, fontSize: 16),
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                children: [
                                  for (final label in labels)
                                    link(label, footer: true),
                                ],
                              ),
                              const Divider(height: 42, color: teal),
                              Text(
                                '© ${DateTime.now().year} SpeakUp',
                                style: const TextStyle(color: sky),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
