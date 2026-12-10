import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:home_widget/home_widget.dart';

import '../../../core/database/app_database.dart' show Book;
import '../../../core/database/tables.dart' show BookStatus;
import '../../../shared/state/widget_sync.dart';
import '../../home/state/home_tip_store.dart';
import '../../library/state/book_repository.dart';
import 'onboarding_store.dart';

/// The steps of the guided tour, in order. Each one waits for the reader to
/// do the real thing on the real app.
enum TourStep {
  addBook,
  moveBook,
  logPage,
  home,
  holdHome,
  widget,
  backup,
  finish,
}

/// The places on screen the tour can point at. A widget marks itself with a
/// TourAnchor so the tour can find where it sits.
enum TourTarget {
  navLibrary,
  navHome,
  navProfile,
  libraryAdd,
  libraryWidget,
  cover,
  detailAction,
  detailBack,
  profileBackup,
}

/// What the navigator is showing right now.
@immutable
class TourRoutes {
  const TourRoutes({this.pageDepth = 1, this.modalOpen = false});

  /// How many full screens are stacked. One means only the three main screens.
  final int pageDepth;

  /// True while a sheet, dialog or menu is open on top.
  final bool modalOpen;

  @override
  bool operator ==(Object other) {
    return other is TourRoutes &&
        other.pageDepth == pageDepth &&
        other.modalOpen == modalOpen;
  }

  @override
  int get hashCode => Object.hash(pageDepth, modalOpen);
}

/// Implemented by the state of a TourAnchor so the tour can ask where it is.
abstract class TourAnchorHandle {
  /// The book this anchor belongs to, or null when it belongs to no book.
  int? get bookId;

  /// Where the anchor is on screen, or null when it cannot be measured.
  Rect? get rect;

  /// Scrolls the list the anchor sits in so its middle lands at centerY, a
  /// height in logical pixels from the top of the screen. Does nothing when
  /// the anchor sits in no vertical list.
  void bringIntoView(double centerY);
}

/// Tells the tour which screens are open, by watching the navigator.
class TourRouteObserver extends NavigatorObserver {
  final List<Route<dynamic>> _stack = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
    _publish();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _publish();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _publish();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute != null) {
        _stack[index] = newRoute;
      } else {
        _stack.removeAt(index);
      }
    } else if (newRoute != null) {
      _stack.add(newRoute);
    }
    _publish();
  }

  void _publish() {
    var depth = 0;
    for (final route in _stack) {
      if (route is PageRoute) depth++;
    }
    final modal = _stack.isNotEmpty && _stack.last is PopupRoute;
    FirstRunTour.instance.setRoutes(
      TourRoutes(pageDepth: depth, modalOpen: modal),
    );
  }
}

/// The brain of the first run tour.
///
/// The tour walks a new reader through the real app: add a book, move it
/// with the cover bubbles, log a page, find Home, the widget and backups.
/// It never keeps its own copy of the data. Each step is finished by watching
/// what really happens, such as a book appearing or a page changing, so the
/// tour can be closed and reopened at any moment and carry on.
///
/// This class holds the progress and the facts. The overlay that draws the
/// dimming, the highlight and the card lives in tour_overlay.dart.
class FirstRunTour {
  FirstRunTour._() {
    tab.addListener(_evaluate);
    routes.addListener(_evaluate);
  }

  static final FirstRunTour instance = FirstRunTour._();

  /// The step the reader is on, or null when no tour is running.
  final ValueNotifier<TourStep?> current = ValueNotifier<TourStep?>(null);

  /// The main screen showing: 0 Library, 1 Home, 2 Profile.
  final ValueNotifier<int> tab = ValueNotifier<int>(1);

  /// The screens and sheets open on top of the main screens.
  final ValueNotifier<TourRoutes> routes =
      ValueNotifier<TourRoutes>(const TourRoutes());

  /// True while the cover bubbles are open in the Library.
  final ValueNotifier<bool> moveActive = ValueNotifier<bool>(false);

  final ValueNotifier<int> _booksTick = ValueNotifier<int>(0);

  /// Fires when anything the overlay depends on changes.
  late final Listenable changes = Listenable.merge(<Listenable>[
    current,
    tab,
    routes,
    moveActive,
    _booksTick,
  ]);

  /// Give this to the app so screen changes are noticed.
  final TourRouteObserver routeObserver = TourRouteObserver();

  final Map<TourTarget, List<TourAnchorHandle>> _anchors =
      <TourTarget, List<TourAnchorHandle>>{};

  List<TourStep> _plan = const <TourStep>[];
  List<Book> _books = const <Book>[];
  StreamSubscription<List<Book>>? _booksSub;
  bool _started = false;
  bool _widgetSupported = false;

  // While the widget step shows, a timer looks for the widget being added.
  Timer? _widgetWatch;
  int _widgetsAtEntry = 0;

  // Facts captured when a step begins, so the step can tell what changed.
  BookStatus? _statusAtEntry;
  int _pageAtEntry = 0;
  bool _modalSeen = false;
  bool _pageSeen = false;

  /// The steps this reader will go through, used for the progress dots.
  List<TourStep> get plan => _plan;

  /// The book the tour works with, or null when there is none.
  Book? get tourBook {
    final id = OnboardingStore.instance.tourBookId;
    if (id == null || id < 0) return null;
    for (final book in _books) {
      if (book.id == id) return book;
    }
    return null;
  }

  // Facts reported by the app. Each one is applied a moment later, never in
  // the middle of a build.

  void setTab(int index) => _defer(() => tab.value = index);

  void setRoutes(TourRoutes value) => _defer(() => routes.value = value);

  void setMoveActive(bool active) => _defer(() => moveActive.value = active);

  void _defer(VoidCallback action) => scheduleMicrotask(action);

  // Anchors.

  void register(TourTarget target, TourAnchorHandle anchor) {
    _anchors.putIfAbsent(target, () => <TourAnchorHandle>[]).add(anchor);
  }

  void unregister(TourTarget target, TourAnchorHandle anchor) {
    _anchors[target]?.remove(anchor);
  }

  /// Where a target is on screen right now, or null when it is not showing.
  Rect? rectOf(TourTarget target, {int? bookId}) {
    final list = _anchors[target];
    if (list == null) return null;
    for (final anchor in list) {
      if (bookId != null && anchor.bookId != bookId) continue;
      final rect = anchor.rect;
      if (rect != null) return rect;
    }
    return null;
  }

  /// Scrolls the screen holding a target so the target comes into view.
  /// Does nothing when the target is not built or sits in no scrollable.
  void bringIntoView(TourTarget target, {int? bookId, required double centerY}) {
    final list = _anchors[target];
    if (list == null) return;
    for (final anchor in list) {
      if (bookId != null && anchor.bookId != bookId) continue;
      if (anchor.rect == null) continue;
      anchor.bringIntoView(centerY);
      return;
    }
  }

  // Starting.

  /// Starts the tour, or carries on where it stopped. Does nothing when the
  /// tour was already finished or skipped. Safe to call more than once.
  Future<void> start() async {
    if (_started) return;
    _started = true;

    final store = OnboardingStore.instance;
    await store.load();
    if (store.tourDone.value) return;

    _widgetSupported = await _checkWidgetSupport();
    try {
      _books = await BookRepository.instance.watchAll().first;
    } catch (error) {
      debugPrint('FirstRunTour: could not read the library ($error)');
    }
    // A library that already has books belongs to a reader who has been here
    // before. The tour then leaves every book alone.
    if (store.tourBookId == null && _books.isNotEmpty) {
      await store.saveTour(bookId: -1);
    }

    _plan = _buildPlan();
    _booksSub = BookRepository.instance.watchAll().listen(
      _onBooks,
      onError: (Object error) {
        debugPrint('FirstRunTour: could not watch the library ($error)');
      },
    );

    final saved = store.tourStep;
    final first = saved >= 0 && saved < TourStep.values.length
        ? TourStep.values[saved]
        : TourStep.addBook;
    _enter(first);
  }

  Future<bool> _checkWidgetSupport() => WidgetSync.canAddWidget();

  List<TourStep> _buildPlan() {
    final withBooks = OnboardingStore.instance.tourBookId != -1;
    return <TourStep>[
      for (final step in TourStep.values)
        if ((withBooks || !_isBookStep(step)) &&
            (_widgetSupported || step != TourStep.widget))
          step,
    ];
  }

  bool _isBookStep(TourStep step) {
    return step == TourStep.addBook ||
        step == TourStep.moveBook ||
        step == TourStep.logPage;
  }

  // Moving between steps.

  /// Goes to the next step. Used by the Next and Skip step buttons.
  void advance() {
    final step = current.value;
    if (step == null) return;
    final next = _after(step);
    if (next == null) {
      _finish();
    } else {
      _enter(next);
    }
  }

  /// Ends the tour for good.
  void endTour() => _finish();

  /// Forgets everything and stops, so the tour can start again from the top.
  /// Used by Erase all data.
  void reset() {
    _stopWidgetWatch();
    _booksSub?.cancel();
    _booksSub = null;
    _started = false;
    _plan = const <TourStep>[];
    _books = const <Book>[];
    _widgetSupported = false;
    _statusAtEntry = null;
    _pageAtEntry = 0;
    _modalSeen = false;
    _pageSeen = false;
    tab.value = 1;
    moveActive.value = false;
    current.value = null;
  }

  TourStep? _after(TourStep step) {
    final index = step.index + 1;
    return index < TourStep.values.length ? TourStep.values[index] : null;
  }

  void _finish() {
    _stopWidgetWatch();
    current.value = null;
    _booksSub?.cancel();
    _booksSub = null;
    unawaited(OnboardingStore.instance.saveTour(done: true));
  }

  /// Whether a step still makes sense at the moment it would begin.
  bool _enterable(TourStep step) {
    final book = tourBook;
    switch (step) {
      case TourStep.addBook:
        return OnboardingStore.instance.tourBookId == null;
      case TourStep.moveBook:
        // The tour asks the reader to move the book with the cover bubbles.
        // Only a book that has not been started is used, so the step never
        // touches real reading progress.
        return book != null &&
            book.status != BookStatus.finished &&
            book.currentPage == 0;
      case TourStep.logPage:
        return book != null && book.status != BookStatus.finished;
      case TourStep.widget:
        return _widgetSupported;
      case TourStep.home:
      case TourStep.holdHome:
      case TourStep.backup:
      case TourStep.finish:
        return true;
    }
  }

  void _enter(TourStep from) {
    TourStep? step = from;
    while (step != null && !_enterable(step)) {
      step = _after(step);
    }
    if (step == null) {
      _finish();
      return;
    }

    final book = tourBook;
    _stopWidgetWatch();
    _modalSeen = false;
    _pageSeen = false;
    _statusAtEntry = book?.status;
    _pageAtEntry = book?.currentPage ?? 0;

    current.value = step;
    if (step == TourStep.widget) unawaited(_startWidgetWatch());
    unawaited(OnboardingStore.instance.saveTour(step: step.index));
    if (step == TourStep.finish) {
      // The last card explains the Home shortcut, so the small tip on Home
      // would only repeat it.
      unawaited(HomeTipStore.instance.dismiss());
    }
    _evaluate();
  }

  // The widget step.

  /// Counts the widgets of this app on the home screen, or minus one when
  /// the phone cannot say.
  Future<int> _installedWidgetCount() async {
    try {
      return (await HomeWidget.getInstalledWidgets()).length;
    } catch (error) {
      debugPrint('FirstRunTour: could not count widgets ($error)');
      return -1;
    }
  }

  /// While the widget step is showing, looks once a second for a new widget
  /// on the home screen. The tour moves on by itself once the reader has
  /// confirmed adding one, not when the button is only pressed.
  Future<void> _startWidgetWatch() async {
    final before = await _installedWidgetCount();
    if (before < 0 || current.value != TourStep.widget) return;
    _widgetsAtEntry = before;
    _widgetWatch?.cancel();
    _widgetWatch = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (current.value != TourStep.widget) {
        _stopWidgetWatch();
        return;
      }
      final now = await _installedWidgetCount();
      if (current.value == TourStep.widget && now > _widgetsAtEntry) {
        _stopWidgetWatch();
        advance();
      }
    });
  }

  void _stopWidgetWatch() {
    _widgetWatch?.cancel();
    _widgetWatch = null;
  }

  // Watching what the reader does.

  void _onBooks(List<Book> books) {
    _books = books;
    final store = OnboardingStore.instance;
    if (current.value == TourStep.addBook &&
        store.tourBookId == null &&
        books.isNotEmpty) {
      var newest = books.first;
      for (final book in books) {
        if (book.addedAt.isAfter(newest.addedAt)) newest = book;
      }
      unawaited(store.saveTour(bookId: newest.id));
    }
    _booksTick.value++;
    _evaluate();
  }

  void _evaluate() {
    final step = current.value;
    if (step == null) return;
    if (step == TourStep.holdHome && routes.value.modalOpen) {
      _modalSeen = true;
    }
    if (step == TourStep.backup && routes.value.pageDepth > 1) {
      _pageSeen = true;
    }
    if (_isDone(step)) advance();
  }

  bool _isDone(TourStep step) {
    final book = tourBook;
    switch (step) {
      case TourStep.addBook:
        return OnboardingStore.instance.tourBookId != null;
      case TourStep.moveBook:
        return book == null || book.status != _statusAtEntry;
      case TourStep.logPage:
        return book == null ||
            book.status != _statusAtEntry ||
            book.currentPage != _pageAtEntry;
      case TourStep.home:
        return tab.value == 1 && routes.value.pageDepth <= 1;
      case TourStep.holdHome:
        return _modalSeen && !routes.value.modalOpen;
      case TourStep.backup:
        // The reader opened Data and backup and came back.
        return _pageSeen && routes.value.pageDepth <= 1;
      case TourStep.widget:
      case TourStep.finish:
        // The widget step moves on by itself when the widget is added, see
        // the widget watch. Otherwise the reader uses the button on the card.
        return false;
    }
  }
}
