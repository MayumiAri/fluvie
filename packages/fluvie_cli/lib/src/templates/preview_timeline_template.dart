/// Timeline controls included in the generated preview app.
const previewTimeline = r'''

String _timecode(int frame, int fps) {
  String pad(int value) => value.toString().padLeft(2, '0');
  final magnitude = frame.abs();
  final seconds = magnitude ~/ fps;
  return '${frame < 0 ? '-' : ''}${pad(seconds ~/ 60)}:${pad(seconds % 60)}:${pad(magnitude % fps)}';
}

class _Timeline extends StatefulWidget {
  const _Timeline({required this.timeline, required this.frames, required this.selected,
    required this.firstScene, required this.lastScene, required this.seek, required this.selectScene,
    required this.markA, required this.markB, required this.selectAB,
    required this.waveform, required this.showWaveform});

  final TimelineIntrospection timeline;
  final ValueListenable<int> frames;
  final FrameSpan? selected;
  final int? firstScene;
  final int? lastScene;
  final ValueChanged<int> seek;
  final ValueChanged<int> selectScene;
  final int? markA;
  final int? markB;
  final void Function(int first, int last) selectAB;
  final PreviewWaveformTrack? waveform;
  final bool showWaveform;

  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  final _scroll = ScrollController();
  double? _pixelsPerFrame;
  int? _dragA;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _setScale(double? factor, {required double offset}) {
    setState(() => _pixelsPerFrame = factor);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(offset.clamp(0.0, _scroll.position.maxScrollExtent));
    });
  }

  void _wheel(PointerSignalEvent event, double scale, double fit) {
    if (event is! PointerScrollEvent || !_scroll.hasClients) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!HardwareKeyboard.instance.isControlPressed) {
        final delta = event.scrollDelta.dx == 0 ? event.scrollDelta.dy : event.scrollDelta.dx;
        _scroll.jumpTo((_scroll.offset + delta).clamp(0.0, _scroll.position.maxScrollExtent));
        return;
      }
      final scaleAfter = (scale * math.exp(-event.scrollDelta.dy / 400))
          .clamp(fit, math.max(fit, 32.0)).toDouble();
      final focal = event.localPosition.dx - _scroll.offset;
      _setScale(scaleAfter, offset: event.localPosition.dx / scale * scaleAfter - focal);
    });
  }

  void _buttonZoom(double scale, double fit, double viewport, double factor) {
    final currentLeft = _scroll.hasClients ? _scroll.offset : 0.0;
    final playhead = widget.frames.value * scale - currentLeft;
    final focus = playhead >= 0 && playhead <= viewport ? playhead : viewport / 2;
    final next = (scale * factor).clamp(fit, math.max(fit, 32.0)).toDouble();
    _setScale(next, offset: (currentLeft + focus) / scale * next - focus);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final timeline = widget.timeline;
    final viewport = constraints.maxWidth;
    if (viewport <= 0) return const SizedBox.shrink();
    final fit = viewport / timeline.totalFrames;
    final scale = math.max(fit, _pixelsPerFrame ?? fit);
    final sceneRows = <int>[];
    final rowEnds = <int>[];
    for (final scene in timeline.scenes) {
      var row = rowEnds.indexWhere((end) => end <= scene.span.start);
      if (row == -1) {
        row = rowEnds.length;
        rowEnds.add(scene.span.end);
      } else {
        rowEnds[row] = scene.span.end;
      }
      sceneRows.add(row);
    }
    final selection = widget.selected;
    final selectedStart = widget.firstScene == null ? -1 : math.min(widget.firstScene!, widget.lastScene!);
    final selectedEnd = widget.firstScene == null ? -1 : math.max(widget.firstScene!, widget.lastScene!);
    const rulerHeight = 28.0;
    final waveHeight = widget.showWaveform ? 56.0 : 0.0;
    final laneTop = rulerHeight + waveHeight;
    final contentHeight = laneTop + rowEnds.length * 29;
    int frameAt(double x) => (x / scale).floor().clamp(0, timeline.totalFrames - 1);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(alignment: WrapAlignment.end, spacing: 4, children: [
        IconButton(tooltip: '缩小时间轴', icon: const Icon(Icons.zoom_out),
          onPressed: () => _buttonZoom(scale, fit, viewport, 1 / 1.5)),
        IconButton(tooltip: '放大时间轴', icon: const Icon(Icons.zoom_in),
          onPressed: () => _buttonZoom(scale, fit, viewport, 1.5)),
        TextButton(onPressed: () => _setScale(null, offset: 0), child: const Text('适应整片')),
        TextButton(onPressed: selection == null ? null : () {
          final target = viewport / math.max(1, selection.durationFrames);
          _setScale(target, offset: selection.start * target);
        }, child: const Text('适应选区')),
      ]),
      SizedBox(height: math.min(contentHeight, 140.0) + 14, child: Scrollbar(
        controller: _scroll, thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _scroll, scrollDirection: Axis.horizontal,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerSignal: (event) => _wheel(event, scale, fit),
            child: SizedBox(width: math.max(viewport, timeline.totalFrames * scale), child: SingleChildScrollView(
              primary: false,
              child: SizedBox(height: contentHeight, child: Stack(children: [
                Positioned.fill(child: CustomPaint(painter: _Ruler(
                  scale: scale, fps: timeline.fps, selected: selection,
                  waveHeight: waveHeight, waveform: widget.waveform,
                  scroll: _scroll, viewport: viewport,
                ))),
                Positioned(top: 0, left: 0, right: 0, height: laneTop, child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onTapUp: (details) => widget.seek(frameAt(details.localPosition.dx)),
                  onHorizontalDragStart: (details) {
                    final frame = frameAt(details.localPosition.dx);
                    if (HardwareKeyboard.instance.isShiftPressed) {
                      _dragA = frame;
                      widget.selectAB(frame, frame);
                    } else {
                      widget.seek(frame);
                    }
                  },
                  onHorizontalDragUpdate: (details) {
                    final frame = frameAt(details.localPosition.dx);
                    if (_dragA case final first?) {
                      widget.selectAB(first, frame);
                    } else {
                      widget.seek(frame);
                    }
                  },
                  onHorizontalDragEnd: (_) => _dragA = null,
                  onHorizontalDragCancel: () => _dragA = null,
                )),
                for (final (index, scene) in timeline.scenes.indexed)
                  Positioned(left: scene.span.start * scale, width: math.max(1.0, scene.span.durationFrames * scale),
                    top: laneTop + sceneRows[index] * 29, height: 28,
                    child: Tooltip(message: 'Scene ${index + 1} · ${_timecode(scene.span.start, timeline.fps)}',
                      child: GestureDetector(onTap: () => widget.selectScene(index), child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: index >= selectedStart && index <= selectedEnd
                            ? Theme.of(context).colorScheme.primaryContainer : const Color(0xFF323746),
                          border: Border.all(color: const Color(0xFF52596D)),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Align(alignment: Alignment.centerLeft, child: Text('Scene ${index + 1}',
                            maxLines: 1, overflow: TextOverflow.clip, softWrap: false))),
                      )),
                    ),
                  ),
                if (widget.markA case final mark?) _marker('A', mark * scale, timeline.totalFrames * scale),
                if (widget.markB case final mark?) _marker('B', mark * scale, timeline.totalFrames * scale),
                ValueListenableBuilder<int>(valueListenable: widget.frames, builder: (context, frame, _) =>
                  Positioned(top: 0, bottom: 0, left: frame * scale,
                    child: const IgnorePointer(child: SizedBox(width: 2, child: ColoredBox(color: Colors.amber)))),
                ),
              ])),
            )),
          ),
        ),
      )),
    ]);
  });

  Widget _marker(String label, double x, double width) => Positioned(
    top: 0, bottom: 0, left: math.min(x, width - 2),
    child: IgnorePointer(child: DecoratedBox(
      decoration: const BoxDecoration(border: Border(left: BorderSide(color: Color(0xFF65D8CB), width: 2))),
      child: Align(alignment: Alignment.topLeft, child: Transform.translate(
        offset: Offset(x > width - 18 ? -16 : 0, 0),
        child: ColoredBox(color: const Color(0xFF126257), child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3), child: Text(label),
        )),
      )),
    )),
  );
}

class _Ruler extends CustomPainter {
  _Ruler({required this.scale, required this.fps, required this.selected,
    required this.waveHeight, required this.waveform, required this.scroll, required this.viewport})
      : super(repaint: scroll);

  final double scale;
  final int fps;
  final FrameSpan? selected;
  // Retained painters from before a hot reload can have null in new fields.
  final double? waveHeight;
  final PreviewWaveformTrack? waveform;
  final ScrollController? scroll;
  final double? viewport;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF1D202A));
    if (selected case final range?) {
      canvas.drawRect(Rect.fromLTRB(range.start * scale, 0, range.end * scale, size.height),
        Paint()..color = const Color(0xFF32313D));
    }
    final scroll = this.scroll;
    final left = scroll != null && scroll.hasClients ? scroll.offset : 0.0;
    final right = math.min(size.width, left + (viewport ?? size.width));
    final heightOfWaveform = waveHeight ?? 0.0;
    if (heightOfWaveform > 0) {
      final center = 28 + heightOfWaveform / 2;
      canvas.drawLine(Offset(left, center), Offset(right, center), Paint()..color = const Color(0xFF455561));
      if (waveform case final track?) {
        final ink = Paint()..color = const Color(0xFF65D8CB)..strokeWidth = 1.2;
        for (var x = (left / 2).floor() * 2.0; x < right; x += 2) {
          final height = track.peakBetweenFrames(x / scale, (x + 2) / scale) * (heightOfWaveform / 2 - 3);
          if (height > 0) canvas.drawLine(Offset(x, center - height), Offset(x, center + height), ink);
        }
      }
    }
    final step = [1, 2, 5, 10, fps, fps * 2, fps * 5, fps * 10, fps * 30, fps * 60]
      .where((frames) => frames * scale >= 68)
      .fold<int?>(null, (best, frames) => best == null ? frames : math.min(best, frames))
      ?? math.max(1, (68 / scale).ceil());
    final paint = Paint()..color = const Color(0xFF798091);
    final text = TextPainter(textDirection: TextDirection.ltr, maxLines: 1);
    for (var frame = (left / scale / step).floor() * step; frame * scale < right; frame += step) {
      final x = frame * scale;
      canvas.drawLine(Offset(x, 19), Offset(x, 27), paint);
      text.text = TextSpan(text: _timecode(frame, fps), style: const TextStyle(color: Colors.white70, fontSize: 11));
      text.layout();
      text.paint(canvas, Offset(x + 4, 3));
    }
    text.dispose();
  }

  @override
  bool shouldRepaint(_Ruler old) => old.scale != scale || old.fps != fps || old.selected != selected ||
      old.waveHeight != waveHeight || old.waveform != waveform || old.viewport != viewport;
}
''';
