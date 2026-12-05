import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../explore/explore_page.dart';
import '../home/home_page.dart';
import '../library/library_page.dart';
import '../rooms/listen_together_page.dart';
import '../search/search_page.dart';
import 'sidify_shell_controller.dart';

/// The music shell: five tabs in an [IndexedStack] so each page keeps its
/// scroll position and state while the others are away.
class SidifyShell extends StatelessWidget {
  const SidifyShell({super.key});

  @override
  Widget build(BuildContext context) {
    final SidifyShellController shell = context.watch<SidifyShellController>();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop && !shell.back()) SystemNavigator.pop();
      },
      child: Scaffold(
        body: IndexedStack(
          index: shell.index,
          children: const <Widget>[
            HomePage(),
            ExplorePage(),
            SearchPage(),
            LibraryPage(),
            ListenTogetherPage(),
          ],
        ),
      ),
    );
  }
}
