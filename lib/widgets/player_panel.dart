import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../player/player_store.dart';
import '../theme/app_theme.dart';

/// 面板拖拽手势：把垂直拖动距离映射到 [AnimationController]（0 收起 / 1 展开）。
/// 由持有同一 controller 的 State 复用，迷你栏拖起与面板把手下拉走同一套判定。
mixin PanelDragHandler<T extends StatefulWidget> on State<T> {
  AnimationController? get panelController;

  double? _dragStartValue;
  double? _dragStartDy;

  void onPanelDragStart(DragStartDetails details) {
    final c = panelController;
    // 面板已展开时不响应垂直拖拽，避免手势穿透到下层迷你栏把面板收起；
    // 展开态的拖拽收起 / 甩动切歌由外层 PlayerPanel 统一处理。
    if (c == null || c.value > 0.5) return;
    _dragStartValue = c.value;
    _dragStartDy = details.globalPosition.dy;
  }

  void onPanelDragUpdate(DragUpdateDetails details) {
    final c = panelController;
    if (c == null || _dragStartValue == null || _dragStartDy == null) return;
    final height = MediaQuery.of(context).size.height;
    final dy = details.globalPosition.dy - _dragStartDy!;
    // 迷你栏可拖区域小，位移映射放大 1.5 倍，跟手更灵敏。
    c.value = (_dragStartValue! - (dy / height) * 1.5).clamp(0.0, 1.0);
  }

  void onPanelDragEnd(DragEndDetails details) {
    final c = panelController;
    if (c == null || _dragStartValue == null) return;
    final velocity = details.velocity.pixelsPerSecond.dy;
    // 拖过三分之一，或上甩速度够快 → 展开；否则回弹收起。
    if (c.value > 0.35 || velocity < -200) {
      c.forward();
    } else {
      c.reverse();
    }
    _dragStartValue = null;
    _dragStartDy = null;
  }
}

/// 覆盖在主页之上的全屏播放面板，随 [controller] 垂直平移跟手展开 / 收起。
class PlayerPanel extends StatefulWidget {
  final AnimationController controller;
  final Widget body;

  const PlayerPanel({
    super.key,
    required this.controller,
    required this.body,
  });

  @override
  State<PlayerPanel> createState() => _PlayerPanelState();
}

class _PlayerPanelState extends State<PlayerPanel> {
  double? _dragStartValue;
  double? _dragStartDy;
  double? _edgeDragStartDx;

  void _onDragStart(DragStartDetails details) {
    _dragStartValue = widget.controller.value;
    _dragStartDy = details.globalPosition.dy;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final c = widget.controller;
    if (_dragStartValue == null || _dragStartDy == null) return;
    final height = MediaQuery.of(context).size.height;
    final dy = details.globalPosition.dy - _dragStartDy!;
    // 位移映射放大 1.7 倍：下拉不用拉满屏即可越过收起阈值，跟手更省力。
    c.value = (_dragStartValue! - (dy / height) * 1.7).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    final c = widget.controller;
    final vy = details.velocity.pixelsPerSecond.dy;
    final store = context.read<PlayerStore>();
    // 快速甩动判为切歌：上滑下一首、下滑上一首，面板回弹展开，不收起。
    if (vy < -450) {
      store.next();
      c.forward();
    } else if (vy > 450) {
      store.prev();
      c.forward();
    } else if (c.value < 0.6 || vy > 180) {
      // 下拉到六成以下，或中速下甩 → 松手即收起，不用拉到底。
      c.reverse();
    } else {
      c.forward();
    }
    _dragStartValue = null;
    _dragStartDy = null;
  }

  void _dismiss() {
    if (widget.controller.value > 0.2) {
      widget.controller.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, child) {
        final v = widget.controller.value;
        // 完全收起且未在动画时不占位、不拦截主页手势。
        if (v == 0 && !widget.controller.isAnimating) {
          return const SizedBox.shrink();
        }
        return FractionalTranslation(
          translation: Offset(0, 1 - v),
          child: child!,
        );
      },
      child: GestureDetector(
        onVerticalDragStart: _onDragStart,
        onVerticalDragUpdate: _onDragUpdate,
        onVerticalDragEnd: _onDragEnd,
        behavior: HitTestBehavior.translucent,
        child: Material(
          color: theme.bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: RepaintBoundary(child: widget.body),
              ),
              // 左边缘返回条：从屏幕左沿往右划 = 收起播放页。
              // 安卓的同一手势由系统返回接管（PopScope 已接住），iOS 没有系统级
              // 返回手势，靠这条补上，横竖屏都挂，保证两端手感一致。
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 84,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: (d) =>
                      _edgeDragStartDx = d.globalPosition.dx,
                  onHorizontalDragEnd: (d) {
                    final startDx = _edgeDragStartDx;
                    final movedRight =
                        startDx != null && (d.globalPosition.dx - startDx) > 30;
                    if (movedRight || d.velocity.pixelsPerSecond.dx > 150) {
                      _dismiss();
                    }
                    _edgeDragStartDx = null;
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
