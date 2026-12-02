import 'package:material_ui/material_ui.dart';

/// 轻量级可拖动左右分栏组件（桌面端友好，带最小宽度约束与悬停高亮）
class ResizableSplitPane extends StatefulWidget {
  final Widget left;
  final Widget right;
  final double initialLeftFraction;
  final double minLeftWidth;
  final double minRightWidth;

  const ResizableSplitPane({
    super.key,
    required this.left,
    required this.right,
    this.initialLeftFraction = 0.42,
    this.minLeftWidth = 280,
    this.minRightWidth = 420,
  });

  @override
  State<ResizableSplitPane> createState() => _ResizableSplitPaneState();
}

class _ResizableSplitPaneState extends State<ResizableSplitPane> {
  late double _leftFraction;
  bool _hovering = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _leftFraction = widget.initialLeftFraction;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const dividerHitWidth = 7.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        if (totalWidth <= 0) return const SizedBox.shrink();

        final available = (totalWidth - dividerHitWidth).clamp(
          1.0,
          double.infinity,
        );

        // 当窗口较窄无法同时满足两个最小宽度时，按当前比例自适应分配，避免溢出
        final double minLeft = widget.minLeftWidth;
        final double maxLeft = available - widget.minRightWidth;
        double leftWidth;
        if (maxLeft < minLeft) {
          leftWidth = (available * _leftFraction).clamp(
            available * 0.28,
            available * 0.62,
          );
        } else {
          leftWidth = (available * _leftFraction).clamp(minLeft, maxLeft);
        }

        final isActive = _hovering || _dragging;

        return Row(
          children: [
            SizedBox(width: leftWidth, child: widget.left),
            MouseRegion(
              cursor: SystemMouseCursors.resizeColumn,
              onEnter: (_) => setState(() => _hovering = true),
              onExit: (_) => setState(() => _hovering = false),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => setState(() => _dragging = true),
                onHorizontalDragEnd: (_) => setState(() => _dragging = false),
                onHorizontalDragCancel: () => setState(() => _dragging = false),
                onHorizontalDragUpdate: (details) {
                  setState(() {
                    final nextWidth = leftWidth + details.delta.dx;
                    _leftFraction = (nextWidth / available).clamp(0.22, 0.70);
                  });
                },
                onDoubleTap: () {
                  setState(() {
                    _leftFraction = widget.initialLeftFraction;
                  });
                },
                child: SizedBox(
                  width: dividerHitWidth,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: isActive ? 3 : 1,
                      color: isActive
                          ? scheme.primary
                          : scheme.outlineVariant.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: widget.right),
          ],
        );
      },
    );
  }
}
