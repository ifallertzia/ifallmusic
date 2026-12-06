import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/branding.dart';
import 'mesh_aurora.dart';

/// Long enough for a full name, short enough that the pill never has to
/// scroll to show it.
const int nameLimit = 40;

/// The welcome, rebuilt the way BitChord opens: the app's own wordmark at the
/// top of a full-bleed colour mesh, one line that says the app's name, then
/// "What should we call you?" and a single pill name field — with the name set
/// in the heading's own face, so what you type reads as part of the page
/// rather than a form on top of it.
///
/// Two pages, like BitChord's: the name, then a page that explains the app is
/// ready — every feature Sidify has, said in three lines — and lets the
/// listener in. Both are drawn dark whatever the theme, because the mesh is
/// the colour and white type is what sits on colour.
class WelcomePage extends StatefulWidget {
  const WelcomePage({
    super.key,
    required this.onNameSaved,
    required this.onFinished,
  });

  /// Called with the listener's name when they press Next on the name page.
  /// The caller saves it and holds the app back: the welcome is still on
  /// screen, showing its second page.
  final Future<void> Function(String name) onNameSaved;

  /// Called when the listener presses Start listening on the second page.
  /// That is the moment the welcome is over and the app may open.
  final VoidCallback onFinished;

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  static const int _pageName = 0;
  static const int _pageWelcome = 1;

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  int _page = _pageName;
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Saves the name the moment Next is pressed, then shows the welcome's
  /// second page. The caller saves the name but keeps the app behind this
  /// screen ([WelcomePage.onNameSaved]); Start listening is what ends it.
  Future<void> _next() async {
    final String name = _controller.text.trim();
    if (name.isEmpty || _busy) return;
    _focus.unfocus();
    setState(() {
      _busy = true;
      _page = _pageWelcome;
    });
    await widget.onNameSaved(name);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _focus.unfocus,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // The mesh cycles, so it never settles on one colour: each
            // crossfade is as long as the hold and runs straight into the
            // next. The two pages each carry their own set of palettes.
            CyclingMeshAurora(
              palettes:
                  _page == _pageName ? welcomeMeshPalettes : connectMeshPalettes,
              dim: 0.18,
              child: const _FootScrim(),
            ),
            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 420),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (
                      Widget child,
                      Animation<double> animation,
                    ) {
                      final bool forward = _page == _pageWelcome;
                      final Animation<Offset> slide = Tween<Offset>(
                        begin: Offset(forward ? 0.18 : -0.18, 0),
                        end: Offset.zero,
                      ).animate(animation);
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(position: slide, child: child),
                      );
                    },
                    child: _page == _pageName
                        ? _NamePage(
                            key: const ValueKey<String>('name'),
                            controller: _controller,
                            focus: _focus,
                            busy: _busy,
                            onNext: _next,
                          )
                        : _WelcomeDonePage(
                            key: const ValueKey<String>('welcome'),
                            name: _controller.text.trim(),
                            busy: _busy,
                            // The page is the welcome's last beat: Start
                            // listening is what lets the app open, and the
                            // caller's name is already saved by now.
                            onDone: widget.onFinished,
                          ),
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

/// The deep foot the mesh's own light cannot give: two full-width buttons and
/// a paragraph want the bottom of the page a shade deeper.
class _FootScrim extends StatelessWidget {
  const _FootScrim();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0x0D000000),
            Colors.transparent,
            Color(0x73000000),
          ],
          stops: <double>[0, 0.55, 1],
        ),
      ),
      child: SizedBox.expand(),
    );
  }
}

/// Page one: the wordmark, the line, and the name.
class _NamePage extends StatefulWidget {
  const _NamePage({
    super.key,
    required this.controller,
    required this.focus,
    required this.busy,
    required this.onNext,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool busy;
  final VoidCallback onNext;

  @override
  State<_NamePage> createState() => _NamePageState();
}

class _NamePageState extends State<_NamePage> {
  @override
  Widget build(BuildContext context) {
    // With the keyboard up there is room for the header or the title, not
    // both — the header is the one that says where you are.
    final bool keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 40;
    // The page is laid out to the screen when it fits and scrolls when it
    // does not — a short window, or a keyboard that took half the screen and
    // a system font scale that nearly ate the rest. The spacer keeps the
    // field and Next at the foot on the phones where there is room.
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                  // The wordmark folds away while the keyboard is up, and the title
                  // follows with it: the field and the Next capsule are what a thumb
                  // is doing there.
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    alignment: Alignment.topLeft,
                    child: keyboardUp
                        ? const SizedBox(width: double.infinity)
                        : const Padding(
                            padding: EdgeInsets.only(top: 40),
                            child: _Wordmark(height: 30),
                          ),
                  ),
                  const SizedBox(height: 24),
                  // The title folds away with the header while the keyboard is up:
                  // what a thumb is doing there is the field and the Next capsule.
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    alignment: Alignment.topLeft,
                    child: keyboardUp
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: _Title(
                              'Millions of songs,\nstream on ${SidifyBranding.appName}',
                            ),
                          ),
                  ),
                  const Spacer(),
                  const Text(
                    'What should we call you?',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: Color(0xC7FFFFFF),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _NameField(
                    controller: widget.controller,
                    focus: widget.focus,
                    busy: widget.busy,
                    onDone: widget.onNext,
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Friends see this when you Listen Together. You can change it '
                    'later in Settings.',
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.35,
                      color: Color(0x8CFFFFFF),
                    ),
                  ),
                  const SizedBox(height: 28),
                  _PillButton(
                    label: 'Next',
                    primary: true,
                    busy: widget.busy,
                    onTap: widget.onNext,
                  ),
                  const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Page two: the name was saved, and the app is ready — what it does, in
/// three short lines, then one capsule that ends the welcome.
class _WelcomeDonePage extends StatelessWidget {
  const _WelcomeDonePage({
    super.key,
    required this.name,
    required this.busy,
    required this.onDone,
  });

  final String name;
  final bool busy;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final String who = name.isEmpty ? 'there' : name.split(' ').first;
    // Same bargain as the name page: the screen when it fits, a scroll when
    // it does not.
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                  const SizedBox(height: 40),
                  const _Wordmark(height: 30),
                  const SizedBox(height: 24),
                  _Title('Welcome, $who'),
                  const SizedBox(height: 14),
                  const Text(
                    'Every song YouTube Music has, a player of your own, and rooms '
                    'where friends hear the same track at the same moment.',
                    style: TextStyle(
                      fontSize: 17,
                      height: 1.4,
                      color: Color(0xB8FFFFFF),
                    ),
                  ),
                  const Spacer(),
                  const _WelcomeFeature(
                    icon: Icons.play_circle_fill_rounded,
                    title: 'Stream anything',
                    subtitle: 'Search and play from all of YouTube Music',
                  ),
                  const SizedBox(height: 14),
                  const _WelcomeFeature(
                    icon: Icons.favorite_rounded,
                    title: 'Keep your library',
                    subtitle: 'Liked songs, playlists, downloads and Replay',
                  ),
                  const SizedBox(height: 14),
                  const _WelcomeFeature(
                    icon: Icons.people_alt_rounded,
                    title: 'Listen together',
                    subtitle: 'Share a room code and play in step',
                  ),
                  const SizedBox(height: 30),
                  _PillButton(
                    label: 'Start listening',
                    primary: true,
                    busy: busy,
                    onTap: onDone,
                  ),
                  const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The app's wordmark on the mesh: the cartoon listener and the name, drawn
/// with the logo asset so the welcome shows the same mark as the launcher.
class _Wordmark extends StatelessWidget {
  const _Wordmark({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Image.asset(
          SidifyBranding.markAsset,
          height: height,
          width: height,
          filterQuality: FilterQuality.high,
        ),
        const SizedBox(width: 10),
        Text(
          SidifyBranding.appName,
          style: TextStyle(
            fontSize: height * 0.86,
            height: 1,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
            color: Colors.white,
          ),
        ),
      ],
    );
  }
}

/// The one line each page exists to say — Replay's heading, scaled up.
class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 40,
        height: 1.1,
        fontWeight: FontWeight.w800,
        letterSpacing: -1.2,
        color: Colors.white,
      ),
    );
  }
}

/// The name, set in the heading's own face and weight so what you type reads
/// as part of the page.
class _NameField extends StatelessWidget {
  const _NameField({
    required this.controller,
    required this.focus,
    required this.busy,
    required this.onDone,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool busy;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    const TextStyle style = TextStyle(
      fontSize: 26,
      height: 1.15,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.6,
      color: Colors.white,
    );
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: TextField(
        controller: controller,
        focusNode: focus,
        enabled: !busy,
        autofocus: true,
        maxLength: nameLimit,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.next,
        cursorColor: Colors.white,
        style: style,
        inputFormatters: <TextInputFormatter>[
          LengthLimitingTextInputFormatter(nameLimit),
        ],
        decoration: InputDecoration(
          isDense: true,
          counterText: '',
          border: InputBorder.none,
          hintText: 'Your name',
          hintStyle: style.copyWith(color: Colors.white.withValues(alpha: 0.38)),
        ),
        onSubmitted: (_) => onDone(),
      ),
    );
  }
}

/// A full-width capsule. Primary is white on the mesh, the way Apple Music's
/// own welcome sheet does it; secondary is the same shape in frosted white.
class _PillButton extends StatefulWidget {
  const _PillButton({
    required this.label,
    required this.primary,
    required this.onTap,
    this.busy = false,
  });

  final String label;
  final bool primary;
  final bool busy;
  final VoidCallback onTap;

  @override
  State<_PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<_PillButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.busy ? null : widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: Container(
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.primary
                ? Colors.white
                : Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
          ),
          child: widget.busy
              ? SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    color: widget.primary ? Colors.black : Colors.white,
                  ),
                )
              : Text(
                  widget.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: widget.primary ? Colors.black : Colors.white,
                  ),
                ),
        ),
      ),
    );
  }
}

class _WelcomeFeature extends StatelessWidget {
  const _WelcomeFeature({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 19, color: Colors.white),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0x99FFFFFF),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
