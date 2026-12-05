import 'package:flutter/foundation.dart';

/// The destinations of the floating tab bar, in order. The indices double as
/// the music [IndexedStack] order in `SidifyShell`, so they must not change.
enum SidifyTab { home, explore, search, library, together }

/// Music only. (The old Movies mode and its Music/Movies chooser are gone:
/// the shell opens straight onto the music tabs, every launch.)
class SidifyShellController extends ChangeNotifier {
  SidifyTab _tab = SidifyTab.home;
  final List<SidifyTab> _history = <SidifyTab>[];
  String _searchQuery = '';
  int _searchNonce = 0;

  SidifyTab get tab => _tab;
  int get index => _tab.index;
  String get searchQuery => _searchQuery;
  int get searchNonce => _searchNonce;

  void select(SidifyTab tab) {
    if (tab == _tab) return;
    _history.remove(tab);
    _history.add(_tab);
    _tab = tab;
    notifyListeners();
  }

  void goHome() => select(SidifyTab.home);
  void goExplore() => select(SidifyTab.explore);
  void goLibrary() => select(SidifyTab.library);
  void goTogether() => select(SidifyTab.together);

  void goSearch([String query = '']) {
    _searchQuery = query;
    _searchNonce++;
    select(SidifyTab.search);
    notifyListeners();
  }

  bool back() {
    if (_tab == SidifyTab.home) return false;
    if (_history.isEmpty) {
      _tab = SidifyTab.home;
      notifyListeners();
      return true;
    }
    _tab = _history.removeLast();
    notifyListeners();
    return true;
  }
}
