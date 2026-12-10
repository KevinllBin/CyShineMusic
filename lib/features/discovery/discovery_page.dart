import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/enums.dart';
import 'discovery_controller.dart';
import 'widgets/desktop_discovery_body.dart';
import 'widgets/desktop_discovery_header.dart';
import 'widgets/discovery_source_transition.dart';

/// Desktop-first Discovery page for Windows / macOS / Linux.
///
/// Uses full-width responsive grids for official leaderboards and uniform 1:1
/// square playlist cards, inline platform & category pills, mouse hover quick
/// actions, and desktop scroll/refresh ergonomics.
class DiscoveryPage extends ConsumerStatefulWidget {
  const DiscoveryPage({super.key});

  @override
  ConsumerState<DiscoveryPage> createState() => _DiscoveryPageState();
}

class _DiscoveryPageState extends ConsumerState<DiscoveryPage> {
  bool _refreshing = false;

  Future<void> _refreshSource(MusicSource source) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      ref.invalidate(featuredPlaylistsProvider(source));
      ref.invalidate(leaderboardBoardsProvider(source));
      await Future.wait([
        ref.read(featuredPlaylistsProvider(source).future),
        ref.read(leaderboardBoardsProvider(source).future),
      ]);
    } catch (_) {
      // Section-level error widgets already display retry states.
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = ref.watch(selectedDiscoverySourceProvider);
    final baseTheme = Theme.of(context);
    final isDark = baseTheme.brightness == Brightness.dark;
    final canvasBg = isDark ? const Color(0xFF19191B) : const Color(0xFFFAFAFA);

    return Theme(
      data: baseTheme.copyWith(scaffoldBackgroundColor: canvasBg),
      child: Scaffold(
        backgroundColor: canvasBg,
        body: RepaintBoundary(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DesktopDiscoveryHeader(
                refreshing: _refreshing,
                onRefresh: () => unawaited(_refreshSource(source)),
              ),
              Expanded(
                child: DiscoverySourceTransition(
                  source: source,
                  child: DesktopDiscoverySourceView(
                    key: ValueKey(source),
                    source: source,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
