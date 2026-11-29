import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// PC (Windows / Linux / Mac) par chal rahi hai?
bool get isDesktopApp => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

/// Kitni screens (PageRoute) khuli hain — 1 = sirf main (sidebar wala) hissa.
final ValueNotifier<int> desktopPageDepth = ValueNotifier<int>(0);

/// MaterialApp.navigatorObservers mein. Sirf PageRoute ginta hai (dialog / sheet nahi).
/// Har naye Navigator (MaterialApp ki nayi key) ke saath naya observer — ginti 0 se.
class DesktopRouteCounter extends NavigatorObserver {
  DesktopRouteCounter() {
    _set(0);
  }

  void _set(int d) {
    final v = d < 0 ? 0 : d;
    // Build ke beech value badalna mana hai — agle frame par.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (desktopPageDepth.value != v) desktopPageDepth.value = v;
    });
  }

  int _depth = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _set(++_depth);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _set(--_depth);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _set(--_depth);
  }
}

/// PC: main hissa (dashboard / tabs + sidebar) poori chaurai leta hai; us ke upar khuli screens (form, profile,
/// report) beech mein [maxWidth] tak — bari screen par form khinch kar ajeeb na lagein. Mobile par kuch nahi.
class DesktopFrame extends StatelessWidget {
  const DesktopFrame({super.key, required this.child, required this.background});
  final Widget child;
  final Color background;

  static const double maxWidth = 1100;

  @override
  Widget build(BuildContext context) {
    if (!isDesktopApp) return child;
    return ColoredBox(
      color: background,
      child: ValueListenableBuilder<int>(
        valueListenable: desktopPageDepth,
        child: child,
        builder: (context, depth, c) => depth <= 1
            ? c!
            : Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: maxWidth), child: c)),
      ),
    );
  }
}

/// `ListView.separated` jaisa, magar PC par chaurai ke hisaab se 2-3 cards ek line mein (har card kam se kam
/// [minItemWidth]). Mobile par bilkul pehle jaisa.
class DeskListView extends StatelessWidget {
  const DeskListView({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.padding,
    this.minItemWidth = 420,
    this.maxColumns = 3,
    this.gap = 8,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsetsGeometry? padding;
  final double minItemWidth;
  final int maxColumns;
  final double gap;

  @override
  Widget build(BuildContext context) {
    Widget single() => ListView.separated(
          padding: padding,
          itemCount: itemCount,
          separatorBuilder: (_, __) => SizedBox(height: gap),
          itemBuilder: itemBuilder,
        );
    if (!isDesktopApp) return single();
    return LayoutBuilder(builder: (context, cons) {
      final cols = (cons.maxWidth / minItemWidth).floor().clamp(1, maxColumns);
      if (cols <= 1) return single();
      final rows = (itemCount + cols - 1) ~/ cols;
      return ListView.separated(
        padding: padding,
        itemCount: rows,
        separatorBuilder: (_, __) => SizedBox(height: gap),
        itemBuilder: (context, r) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var j = 0; j < cols; j++) ...[
            if (j > 0) SizedBox(width: gap + 4),
            Expanded(child: r * cols + j < itemCount ? itemBuilder(context, r * cols + j) : const SizedBox.shrink()),
          ],
        ]),
      );
    });
  }
}
