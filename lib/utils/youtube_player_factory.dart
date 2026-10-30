import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import 'youtube_id.dart';

bool _youtubeInteropGuardInstalled = false;

bool isYoutubeInteropError(Object error) {
  final msg = error.toString();
  return msg.contains('youtube_player_iframe') ||
      msg.contains('video_information') ||
      msg.contains("type 'int' is not a subtype of type 'Map<String, dynamic>'") ||
      msg.contains("type 'double' is not a subtype of type 'Map<String, dynamic>'") ||
      msg.contains('Map<String, dynamic>') ||
      msg.contains(r'map[$_get]') ||
      // iframe postMessage noise: non-JSON strings from other frames / YT internals
      error is FormatException ||
      msg.contains('FormatException') ||
      msg.contains('Unexpected token') ||
      msg.contains('is not valid JSON') ||
      (msg.contains('TypeError') &&
          (msg.contains('is not a function') || msg.contains('Map')));
}

/// Marks known youtube_player_iframe JS-interop TypeErrors as handled so they
/// cannot kill Dart microtasks (engine poll / stopRecording Completers).
void installYoutubeInteropErrorGuard() {
  if (_youtubeInteropGuardInstalled) return;
  _youtubeInteropGuardInstalled = true;
  final previous = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    if (isYoutubeInteropError(error)) {
      // Keep console quieter for expected iframe JSON spam.
      if (error is FormatException ||
          error.toString().contains('FormatException') ||
          error.toString().contains('is not valid JSON')) {
        return true;
      }
      debugPrint('Ignored YouTube interop error to keep listener alive: $error');
      return true;
    }
    return previous?.call(error, stack) ?? false;
  };
  final previousFlutter = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    final exception = details.exception;
    if (isYoutubeInteropError(exception)) {
      if (exception is FormatException ||
          exception.toString().contains('FormatException') ||
          exception.toString().contains('is not valid JSON')) {
        return;
      }
      debugPrint('Ignored YouTube FlutterError: $exception');
      return;
    }
    previousFlutter?.call(details);
  };
}

/// Player params for embedded playback.
///
/// [YoutubePlayerParams.origin] is also used as the YT.Player `host`, which
/// becomes the iframe src (`{host}/embed/{videoId}`). It must stay on YouTube,
/// never the Flutter web origin (e.g. `http://localhost:xxxxx`).
///
/// On web, the package still injects `Uri.base.origin` into playerVars for the
/// IFrame API origin check.
///
/// Home keeps Studio in an [IndexedStack], so the same controller (and iframe
/// cache) survives tab switches. Use [loopiYoutubePlayer] (`keepAlive: true`)
/// for players that may go offstage inside a scrollable or tab view.
///
/// Captions default off and native chrome is hidden because Loopi uses custom
/// transport controls plus a [PointerInterceptor] shield over the iframe
/// (users cannot reach YouTube's CC / quality buttons).
YoutubePlayerParams loopiYoutubeParams({bool showControls = false}) {
  return YoutubePlayerParams(
    mute: false,
    enableCaption: false,
    showControls: showControls,
    showFullscreenButton: false,
    showVideoAnnotations: false,
    loop: false,
    origin: 'https://www.youtube.com',
    playsInline: true,
    enableJavaScript: true,
    enableKeyboard: true,
  );
}

/// Best-effort highest quality + caption unload via the IFrame JS API.
///
/// Must run after the iframe `onReady` (quality levels are often empty before
/// that). `youtube_player_iframe` 5.x has no Dart `setPlaybackQuality`; this
/// calls the JS API and retries while levels are still unavailable.
Future<void> preferHighestYoutubeQuality(YoutubePlayerController controller) {
  return safeYoutubePlayerCall(() async {
    // Public getters await iframe readiness (same gate as package `_eval`).
    try {
      await controller.playbackRate;
    } catch (_) {}
    await controller.webViewController.runJavaScript(r'''
(function () {
  function pickQuality(levels) {
    var order = ['highres','hd2160','hd1440','hd1080','hd720','large','medium','small','tiny'];
    if (!levels || !levels.length) return 'highres';
    for (var i = 0; i < order.length; i++) {
      if (levels.indexOf(order[i]) >= 0) return order[i];
    }
    for (var j = 0; j < levels.length; j++) {
      if (levels[j] && levels[j] !== 'auto') return levels[j];
    }
    return 'highres';
  }
  function apply(attempt) {
    try {
      if (typeof player === 'undefined' || !player) {
        if (attempt < 24) setTimeout(function () { apply(attempt + 1); }, 250);
        return;
      }
      var levels = [];
      try { levels = player.getAvailableQualityLevels() || []; } catch (e) {}
      var pick = pickQuality(levels);
      try { player.setPlaybackQuality(pick); } catch (e) {}
      try {
        if (player.unloadModule) {
          player.unloadModule('captions');
          player.unloadModule('cc');
        }
      } catch (e) {}
      // Levels often appear only after the first buffer/play — keep trying.
      var emptyOrAutoOnly = !levels.length || (levels.length === 1 && levels[0] === 'auto');
      if (emptyOrAutoOnly && attempt < 30) {
        setTimeout(function () { apply(attempt + 1); }, 400);
      }
    } catch (e) {
      if (attempt < 24) setTimeout(function () { apply(attempt + 1); }, 250);
    }
  }
  apply(0);
})();
''');
  });
}

const _kLowYoutubeQualities = {
  'tiny',
  'small',
  'medium',
  'large',
  'hd720',
  'auto',
};

/// Applies highest quality after iframe ready / playing, and again if YouTube
/// downgrades (common when the embed is briefly laid out small on web).
void armLoopiYoutubeEmbedPreferences(YoutubePlayerController controller) {
  var sawReadyState = false;
  var sawPlaying = false;
  String? lastQuality;
  Timer? debounce;

  void schedulePrefer({Duration delay = const Duration(milliseconds: 200)}) {
    debounce?.cancel();
    debounce = Timer(delay, () {
      unawaited(preferHighestYoutubeQuality(controller));
    });
  }

  listenYoutubeStream<YoutubePlayerValue>(
    controller.stream,
    (value) {
      final state = value.playerState;

      // First non-idle state ≈ after onReady + content available.
      if (!sawReadyState &&
          state != PlayerState.unknown &&
          state != PlayerState.unStarted) {
        sawReadyState = true;
        schedulePrefer();
      }

      // Quality levels are most reliable once playback/buffering starts.
      if (!sawPlaying &&
          (state == PlayerState.playing || state == PlayerState.buffering)) {
        sawPlaying = true;
        unawaited(
          Future<void>.delayed(const Duration(milliseconds: 350), () {
            unawaited(preferHighestYoutubeQuality(controller));
          }),
        );
        // Second pass after layout / bitrate negotiation settles (web often
        // starts small then expands, which would otherwise lock ~720p).
        unawaited(
          Future<void>.delayed(const Duration(milliseconds: 1200), () {
            unawaited(preferHighestYoutubeQuality(controller));
          }),
        );
      }

      final quality = value.playbackQuality;
      if (quality != null && quality != lastQuality) {
        lastQuality = quality;
        if (_kLowYoutubeQualities.contains(quality)) {
          schedulePrefer(delay: const Duration(milliseconds: 500));
        }
      }
    },
  );
}

String? resolveYoutubeVideoId({String? videoId, String? videoUrl}) {
  return extractYoutubeVideoId(videoId ?? '') ?? extractYoutubeVideoId(videoUrl ?? '');
}

/// Canonical embed URL: `https://www.youtube.com/embed/{VIDEO_ID}`.
String youtubeEmbedUrl(String videoId, {double? startSeconds}) {
  final id = extractYoutubeVideoId(videoId);
  if (id == null) {
    throw ArgumentError.value(videoId, 'videoId', 'Not a valid YouTube id or URL');
  }
  final start = startSeconds;
  return Uri.https('www.youtube.com', '/embed/$id', {
    'enablejsapi': '1',
    // Hint only — YouTube may ignore; Dart quality arm still required.
    'vq': 'hd2160',
    if (start != null && start >= 0) 'start': '${start.round()}',
  }).toString();
}

Widget loopiYoutubePlayer({
  required YoutubePlayerController controller,
  double aspectRatio = 16 / 9,
  Color? backgroundColor,
}) {
  return YoutubePlayer(
    controller: controller,
    aspectRatio: aspectRatio,
    keepAlive: true,
    // Avoid harsh black letterboxing around Shorts / vertical embeds.
    backgroundColor: backgroundColor ?? Colors.transparent,
  );
}

/// Creates a YouTube controller cued at [startSeconds] (section start), not 0.
///
/// `youtube_player_iframe` has no `YoutubePlayerParams.startAt` — the start
/// offset must be passed to [YoutubePlayerController.fromVideoId] /
/// `cueVideoById` as [startSeconds].
YoutubePlayerController createLoopiYoutubeController({
  required String videoId,
  bool autoPlay = false,
  double? startSeconds,
  double? endSeconds,
}) {
  installYoutubeInteropErrorGuard();
  final clean = extractYoutubeVideoId(videoId);
  if (clean == null) {
    throw ArgumentError.value(videoId, 'videoId', 'Not a valid YouTube id or URL');
  }
  final start = startSeconds != null && startSeconds.isFinite && startSeconds >= 0
      ? startSeconds
      : null;
  final end = endSeconds != null && endSeconds.isFinite && start != null && endSeconds > start
      ? endSeconds
      : null;
  final controller = YoutubePlayerController.fromVideoId(
    videoId: clean,
    autoPlay: autoPlay,
    startSeconds: start,
    endSeconds: end,
    params: loopiYoutubeParams(),
  );
  armLoopiYoutubeEmbedPreferences(controller);
  return controller;
}

/// Guards iframe calls. On Flutter web the controller throws if the player
/// is not ready, was disposed, or the widget unmounted mid-await.
/// Also swallows JS-interop TypeErrors (e.g. int vs Map) so callers stay alive.
Future<T?> safeYoutubePlayerCall<T>(
  Future<T> Function() action, {
  bool Function()? isAlive,
}) async {
  if (isAlive != null && !isAlive()) return null;
  try {
    return await action();
  } catch (error, stack) {
    if (isYoutubeInteropError(error)) {
      debugPrint('Ignored YouTube interop error to keep listener alive: $error');
      return null;
    }
    debugPrint('Ignored YouTube interop error to keep listener alive: $error');
    assert(() {
      debugPrint('$stack');
      return true;
    }());
    return null;
  }
}

StreamSubscription<T> listenYoutubeStream<T>(
  Stream<T> stream,
  void Function(T event) onData, {
  bool Function()? isAlive,
}) {
  return stream.listen(
    (event) {
      if (isAlive != null && !isAlive()) return;
      try {
        onData(event);
      } catch (error) {
        debugPrint('YouTube stream handler ignored: $error');
      }
    },
    onError: (Object error, StackTrace stack) {
      debugPrint('YouTube stream error ignored: $error');
    },
    cancelOnError: false,
  );
}

Future<T?> safeYoutubePlayerCallOn<T>(
  YoutubePlayerController? controller,
  Future<T> Function(YoutubePlayerController player) action, {
  bool Function()? isAlive,
}) {
  if (controller == null) return Future<T?>.value(null);
  return safeYoutubePlayerCall(() => action(controller), isAlive: isAlive);
}

/// Pauses and closes the iframe. Must be awaited (or [unawaited] with this
/// helper) because [YoutubePlayerController.close] is async and otherwise
/// surfaces as an unhandled exception on Flutter web.
Future<void> closeYoutubePlayerSafely(YoutubePlayerController? controller) async {
  if (controller == null) return;
  await safeYoutubePlayerCall(controller.pauseVideo);
  await safeYoutubePlayerCall(controller.close);
}
