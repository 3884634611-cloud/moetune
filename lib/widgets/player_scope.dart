import 'package:flutter/material.dart';

import '../pages/full_player_page.dart';
import 'mini_player.dart';
import 'player_panel.dart';

/// 页面内自包含的播放面板容器。
///
/// 本地持有面板控制器，在本页 Stack 内叠加底部迷你栏与跟手全屏面板，
/// 不依赖全局悬浮层，Material / Overlay / Directionality 均由本页路由提供。
/// 顶层包一层透明 Material，保证平级叠加的迷你栏 InkWell 能找到 Material 祖先。
class PlayerScope extends StatefulWidget {
  final Widget child;
  const PlayerScope({super.key, required this.child});

  @override
  State<PlayerScope> createState() => _PlayerScopeState();
}

class _PlayerScopeState extends State<PlayerScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _panelCtrl;

  @override
  void initState() {
    super.initState();
    _panelCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
  }

  @override
  void dispose() {
    _panelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: AnimatedBuilder(
        animation: _panelCtrl,
        builder: (context, _) {
          // 面板一旦开始展开就隐藏下层迷你栏，避免白色卡片从面板边缘 /
          // 升起动画间隙透出；收起回到 0 再恢复。
          final expanded = _panelCtrl.value > 0.01;
          // 播放面板是叠在本页 Stack 里的，不是一条独立路由。此前系统返回手势
          // （屏幕左沿往右划）会直接弹出当前页：停在首页时就成了退出 App 回桌面，
          // 与歌单页「返回上一级」的手感不一致。这里把返回手势在面板展开时接管，
          // 先收起面板、留在原页面，收起后再放行给系统正常返回。
          return PopScope(
            canPop: !expanded,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (_panelCtrl.value > 0.01) _panelCtrl.reverse();
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                widget.child,
                // 迷你栏常驻树内：展开时仅透明 + 禁用手势，不在拖拽进行中把它移除，
                // 避免手势 recognizer 随子树卸载而被打断、面板卡在中途不回弹。
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    ignoring: expanded,
                    child: Opacity(
                      opacity: expanded ? 0 : 1,
                      child: MiniPlayer(
                        panelController: _panelCtrl,
                        onExpand: () => _panelCtrl.forward(),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: PlayerPanel(
                    controller: _panelCtrl,
                    body: FullPlayerPage(onDismiss: () => _panelCtrl.reverse()),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
