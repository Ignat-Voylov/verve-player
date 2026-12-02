import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'app_settings.dart';
import 'app_theme.dart';
import 'gif_timing.dart';
import 'main_menu.dart';
import 'music_library.dart';
import 'playback_controller.dart';
import 'skins.dart';

// ЭКРАН ИНТРО
// Заставка играет, пока приложение готовит обложку и картинки. Когда видео
// закончилось (или его пропустили), сразу открывается главное меню.
class IntroScreen extends StatefulWidget {
  const IntroScreen({
    super.key,
    required this.playback,
    required this.settings,
    required this.library,
  });

  final PlaybackController playback;
  final AppSettings settings;
  final MusicLibrary library;

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen> {
  late final VideoPlayerController _controller = VideoPlayerController.asset(
    'assets/verveintro.mp4',
  );
  bool _isInitialized = false;
  bool _videoFailed = false;
  bool _finishing = false;
  Timer? _fallbackTimer;

  @override
  void initState() {
    super.initState();
    // Отключаем звук для обхода политики autoplay в браузерах.
    _controller.setVolume(0.0);
    _startVideo();
  }

  Future<void> _startVideo() async {
    try {
      await _controller.initialize();
      if (!mounted) return;
      setState(() {
        _isInitialized = true;
        _controller.play();
      });
      _controller.addListener(_videoListener);
    } catch (_) {
      await _useFallback();
    }
  }

  // На Windows/Linux видео-бэкенда нет: вместо бесконечного спиннера
  // показываем логотип и ждём ровно один проход GIF-анимации. Длительность
  // читаем из самого файла скина — у разных скинов она отличается.
  Future<void> _useFallback() async {
    if (!mounted) return;
    setState(() => _videoFailed = true);
    var hold = const Duration(milliseconds: 1200);
    try {
      final bytes = await SkinManager.instance.loadBytes('Verve.gif');
      final duration = bytes == null ? null : gifPlaybackDuration(bytes);
      if (duration != null && duration > const Duration(milliseconds: 500)) {
        // Небольшой запас, чтобы последний кадр успел показаться.
        hold = duration + const Duration(milliseconds: 240);
      }
    } catch (_) {
      // Не смогли прочитать GIF — оставляем короткую паузу.
    }
    if (!mounted) return;
    _fallbackTimer ??= Timer(hold, _finishIntro);
  }

  void _videoListener() {
    final value = _controller.value;
    if (!value.isInitialized || value.duration <= Duration.zero) return;
    // Последний кадр видео держим чуть дольше: иначе заставка обрывается
    // ровно на финальной ноте и переход начинается слишком резко.
    if (value.position >= value.duration) {
      _fallbackTimer ??= Timer(const Duration(milliseconds: 220), _finishIntro);
    }
  }

  // Заставка закончилась (или её пропустили): держим последний кадр и
  // переходим в меню. Обложка и картинки полос догружаются уже в меню.
  void _finishIntro() {
    if (_finishing) return;
    _finishing = true;
    _fallbackTimer?.cancel();
    _controller.pause();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 380),
        pageBuilder: (context, _, _) => MainMenuScreen(
          playback: widget.playback,
          settings: widget.settings,
          library: widget.library,
        ),
        transitionsBuilder: (context, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  void dispose() {
    _fallbackTimer?.cancel();
    _controller.removeListener(_videoListener);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finishIntro,
        child: Center(
          child: _isInitialized
              ? AspectRatio(
                  aspectRatio: _controller.value.aspectRatio,
                  child: VideoPlayer(_controller),
                )
              : _videoFailed
              // Видео не поддерживается — показываем логотип, пока
              // таймер готовит переход в меню.
              ? _fallbackLogo()
              // Спиннер только на время инициализации видео.
              : SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.purple,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _fallbackLogo() {
    // Заставка — это логотип приложения, а не обложка трека: скин может
    // подставить сюда свой Verve.gif.
    final provider = SkinManager.instance.provider('Verve.gif');
    return SizedBox(
      width: 180,
      height: 180,
      child: provider == null
          ? Icon(Icons.music_note_rounded, size: 90, color: AppColors.purple)
          : ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image(image: provider, fit: BoxFit.cover),
            ),
    );
  }
}
