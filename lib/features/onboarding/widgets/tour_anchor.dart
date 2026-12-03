import 'package:material_ui/material_ui.dart';

import '../state/first_run_tour.dart';

export '../state/first_run_tour.dart' show TourTarget;

/// Marks a widget as a place the first run tour can point at. It adds nothing
/// to the layout and draws nothing, it only lets the tour measure where its
/// child sits on screen.
///
/// Give bookId when the child belongs to one book, so the tour can pick the
/// right cover among many.
class TourAnchor extends StatefulWidget {
  const TourAnchor({
    super.key,
    required this.target,
    this.bookId,
    required this.child,
  });

  final TourTarget target;
  final int? bookId;
  final Widget child;

  @override
  State<TourAnchor> createState() => _TourAnchorState();
}

class _TourAnchorState extends State<TourAnchor> implements TourAnchorHandle {
  @override
  void initState() {
    super.initState();
    FirstRunTour.instance.register(widget.target, this);
  }

  @override
  void didUpdateWidget(TourAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target != widget.target) {
      FirstRunTour.instance.unregister(oldWidget.target, this);
      FirstRunTour.instance.register(widget.target, this);
    }
  }

  @override
  void dispose() {
    FirstRunTour.instance.unregister(widget.target, this);
    super.dispose();
  }

  @override
  int? get bookId => widget.bookId;

  @override
  Rect? get rect {
    if (!mounted) return null;
    final object = context.findRenderObject();
    if (object is! RenderBox || !object.attached || !object.hasSize) {
      return null;
    }
    return object.localToGlobal(Offset.zero) & object.size;
  }

  @override
  void bringIntoView(double centerY) {
    final box = rect;
    if (!mounted || box == null) return;
    final scrollable = Scrollable.maybeOf(context, axis: Axis.vertical);
    if (scrollable == null) return;
    final position = scrollable.position;
    final target = (position.pixels + box.center.dy - centerY)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((target - position.pixels).abs() < 1) return;
    position.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
