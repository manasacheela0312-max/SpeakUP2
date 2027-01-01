import 'package:material_ui/material_ui.dart';

const navy = Color(0xFF2F4156),
    teal = Color(0xFF567C8D),
    sky = Color(0xFFC8D9E6),
    beige = Color(0xFFF5EFEB);

enum AppDestination {
  dashboard('Dashboard'),
  practice('Practice'),
  scenarios('Scenarios'),
  reading('Reading'),
  pronunciation('Pronunciation'),
  progress('Progress'),
  profile('Profile');

  const AppDestination(this.label);
  final String label;
}

/// Above the Navigator so pushed pages and modal sheets share the same Home action.
class HomeNavigation extends InheritedWidget {
  const HomeNavigation({super.key, required this.open, required super.child});
  final VoidCallback open;

  @override
  bool updateShouldNotify(HomeNavigation oldWidget) => open != oldWidget.open;
}

class SpeakUpBrand extends StatelessWidget {
  const SpeakUpBrand({
    super.key,
    this.onPressed,
    this.enabled = true,
    this.inverse = false,
  });
  final VoidCallback? onPressed;
  final bool enabled, inverse;

  @override
  Widget build(BuildContext context) {
    final home = context.dependOnInheritedWidgetOfExactType<HomeNavigation>();
    return Tooltip(
      message: 'Go to Home',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? (onPressed ?? home?.open) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.graphic_eq_rounded,
                  color: inverse ? sky : teal,
                  size: 31,
                ),
                const SizedBox(width: 7),
                Text(
                  'SpeakUp',
                  style: TextStyle(
                    color: inverse ? Colors.white : navy,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.8,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
