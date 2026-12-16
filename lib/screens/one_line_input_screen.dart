// 한 줄 입력 시험판(#65) — 문장을 적고, 미리보기에서 확인·수정한 뒤에 저장한다.
//
// 이 화면이 지키는 것
//  1. 문장은 기기 안의 규칙 파서(utils/one_line_parser.dart)로만 푼다. 이 파일은
//     네트워크·Supabase를 import하지 않는다 — 저장은 주입받은 [OneLineInputScreen.onSave]가 한다.
//  2. '저장'을 누르기 전에는 아무것도 쓰지 않는다. 미리보기는 계산만 한다.
//  3. 오전/오후가 애매한 구간은 대신 골라 주지 않는다. 사용자가 고르기 전에는 저장 버튼이 잠긴다.
//
// todo_screen 안에 두지 않고 뺀 이유는 todo_import_menu와 같다 — 그 화면은 Supabase 없이는
// 뜨지 않아서 위젯 테스트를 걸 수 없다.

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/time_record.dart';
import '../models/todo.dart';
import '../utils/one_line_parser.dart';
import '../utils/one_line_plan.dart';
import '../utils/one_line_save.dart';
import '../utils/planner_colors.dart';

/// 입력란에 흐리게 보이는 예시. 이슈 #65의 문장 그대로다.
const kOneLineExample = '8시~7시반 근무, 12~1시 헬스';

/// 투두 화면 입력창 위에 놓는 진입 줄. 기능 플래그가 켜져 있을 때만 화면에 들어간다.
class OneLineEntryBar extends StatelessWidget {
  final VoidCallback onTap;

  const OneLineEntryBar({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
          child: Row(
            children: [
              Icon(Icons.edit_note_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Text('한 줄로 기록',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                  )),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  kOneLineExample,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: cs.onSurface.withValues(alpha: 0.38),
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  size: 18, color: cs.onSurface.withValues(alpha: 0.3)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 그 날짜에 이미 있는 할 일(화면 순서)과 시간 기록(todoId → 기록들).
typedef OneLineExisting = ({
  List<Todo> todos,
  Map<int, List<TimeRecord>> records,
});

class OneLineInputScreen extends StatefulWidget {
  /// 기록할 날짜.
  final DateTime date;

  /// 그 날짜에 이미 있는 할 일. 화면에 보이는 순서 그대로.
  final List<Todo> existingTodos;

  /// 그 날짜의 시간 기록 (todoId → 기록들).
  final Map<int, List<TimeRecord>> existingRecords;

  /// 위 둘을 서버에서 새로 읽어 온다. 화면을 열 때 한 번 부른다.
  ///
  /// 투두 화면이 들고 있는 값은 그 날짜를 고른 시점의 것이다. 그 사이 다른 기기나 외부
  /// 비서가 넣은 기록을 모르면, 미리보기가 "겹치지 않는다"고 보여 준 블록이 이미 있는
  /// 기록 위에 겹쳐 저장된다. 읽기에 실패하면 넘겨받은 값으로 계속한다.
  final Future<OneLineExisting> Function()? refreshExisting;

  /// 확인된 계획을 저장한다. 이 화면은 이 함수 말고는 밖으로 아무것도 내보내지 않는다.
  final Future<OneLineSaveResult> Function(OneLineSavePlan plan) onSave;

  /// 처음부터 채워 둘 문장.
  final String initialText;

  /// [initialText]를 바로 풀어 미리보기로 연다. 화면 캡처 도구와 테스트가 쓴다.
  final bool previewOnOpen;

  const OneLineInputScreen({
    super.key,
    required this.date,
    required this.onSave,
    this.existingTodos = const [],
    this.existingRecords = const {},
    this.refreshExisting,
    this.initialText = '',
    this.previewOnOpen = false,
  });

  @override
  State<OneLineInputScreen> createState() => _OneLineInputScreenState();
}

class _OneLineInputScreenState extends State<OneLineInputScreen> {
  late final TextEditingController _controller;
  final _focus = FocusNode();

  // null이면 입력 단계, 아니면 미리보기 단계.
  List<OneLineDraft>? _drafts;
  bool _saving = false;

  // 저장이 반쯤 된 경우(할 일은 생기고 시간 기록은 실패) 생긴 할 일. 다시 저장하면 여기에
  // 시간이 붙고, 그냥 나가면 투두 화면에 넘겨 목록에 보이게 한다.
  final List<Todo> _partialTodos = [];

  late List<Todo> _existingTodos = widget.existingTodos;
  late Map<int, List<TimeRecord>> _existingRecords = widget.existingRecords;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    final refresh = widget.refreshExisting;
    if (refresh != null) unawaited(_refreshExisting(refresh));
    if (widget.previewOnOpen) {
      final drafts = draftsFromParsed(parseOneLine(widget.initialText));
      if (drafts.isNotEmpty) _drafts = drafts;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _refreshExisting(Future<OneLineExisting> Function() load) async {
    try {
      final fresh = await load();
      if (!mounted) return;
      setState(() {
        _existingTodos = fresh.todos;
        _existingRecords = fresh.records;
      });
    } catch (_) {
      // 못 읽으면 넘겨받은 값으로 계속한다. 저장할 때 할 일 이름은 서버에서 다시 읽으므로
      // 같은 이름의 할 일이 두 번 생기지는 않는다.
    }
  }

  List<Todo> get _knownTodos => [
        ..._existingTodos,
        for (final t in _partialTodos)
          if (!_existingTodos.any((x) => x.id == t.id)) t,
      ];

  /// 이미 저장돼 있는 시간 블록. 끝 시각이 없는 기록(진행 중인 타이머)과 자정을 넘겨
  /// 저장된 옛 기록은 길이를 알 수 없어 뺀다.
  List<ExistingBlock> get _existingBlocks {
    final out = <ExistingBlock>[];
    for (final todo in _existingTodos) {
      for (final r in _existingRecords[todo.id] ?? const <TimeRecord>[]) {
        final s = Todo.parseMinutes(r.startTime);
        final e = Todo.parseMinutes(r.endTime);
        if (s == null || e == null || s < 0 || e <= s || e > kDayEndMinute) {
          continue;
        }
        out.add(ExistingBlock(todo.text.trim(), MinuteRange(s, e)));
      }
    }
    return out;
  }

  // ─── 단계 전환 ───────────────────────────────────────────────────────────────
  void _openPreview() {
    final drafts = draftsFromParsed(parseOneLine(_controller.text));
    if (drafts.isEmpty) {
      // 쉼표·기호만 적은 경우. 버튼이 아무 반응 없이 넘어가지 않게 알린다.
      _showSnack('기록할 내용을 찾지 못했어요');
      return;
    }
    _focus.unfocus();
    setState(() => _drafts = drafts);
  }

  void _backToInput() {
    setState(() => _drafts = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _leave() {
    if (_saving) return;
    Navigator.of(context).pop(_partialTodos.isEmpty
        ? null
        : OneLineSaveResult(
            todos: List.of(_partialTodos),
            createdCount: _partialTodos.length,
            recordCount: 0,
          ));
  }

  // ─── 저장 ────────────────────────────────────────────────────────────────────
  Future<void> _save(OneLineSavePlan plan) async {
    if (_saving) return; // 연타 방지 — 두 번 들어가면 같은 기록이 두 벌 생긴다.
    setState(() => _saving = true);
    try {
      final result = await widget.onSave(plan);
      if (!mounted) return;
      // 앞선 시도에서 반쯤 만들어진 할 일도 함께 넘긴다(같은 할 일은 한 번만).
      final byId = <int?, Todo>{
        for (final t in [..._partialTodos, ...result.todos]) t.id: t,
      };
      Navigator.of(context).pop(OneLineSaveResult(
        todos: byId.values.toList(),
        createdCount: result.createdCount + _partialTodos.length,
        recordCount: result.recordCount,
      ));
    } on OneLinePartialSave catch (e) {
      if (!mounted) return;
      setState(() {
        _partialTodos.addAll(e.createdTodos);
        _saving = false;
      });
      _showSnack('할 일은 추가됐지만 시간 기록을 저장하지 못했어요. 다시 저장해주세요');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showSnack('저장하지 못했어요. 다시 시도해주세요');
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ─── 미리보기에서 고치기 ─────────────────────────────────────────────────────
  Future<void> _rename(OneLineDraft draft) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initial: draft.name),
    );
    final trimmed = name?.trim();
    if (trimmed == null || trimmed.isEmpty || !mounted) return;
    setState(() {
      draft.name = trimmed;
      mergeDraftsByName(_drafts!);
    });
  }

  /// 시각 선택기로 구간을 직접 고른다. [range]가 null이면 새 구간을 더한다.
  Future<void> _pickTimes(OneLineDraft draft, OneLineDraftRange? range) async {
    final from = range?.chosen?.start ?? range?.loneTime ?? 9 * 60;
    final start = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: from ~/ 60, minute: from % 60),
      helpText: '시작 시간',
    );
    if (start == null || !mounted) return;
    final startMin = start.hour * 60 + start.minute;
    final to = range?.chosen?.end ?? (startMin + 60).clamp(0, kDayEndMinute);
    final end = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: to ~/ 60, minute: to % 60),
      helpText: '종료 시간',
    );
    if (end == null || !mounted) return;
    var endMin = end.hour * 60 + end.minute;
    // 직접 입력과 같은 규칙 — 끝을 00:00으로 고르면 "자정까지"로 읽어 23:59로 닫는다.
    if (endMin == 0 && startMin != 0) endMin = kDayEndMinute;
    if (endMin <= startMin) {
      _showSnack('끝이 시작보다 일러요. 자정을 넘긴 기록은 날짜별로 나눠 적어주세요');
      return;
    }
    final picked = MinuteRange(startMin, endMin);
    setState(() {
      if (range == null) {
        draft.ranges.add(OneLineDraftRange.picked(picked));
      } else {
        final at = draft.ranges.indexOf(range);
        draft.ranges[at] =
            OneLineDraftRange.picked(picked, source: range.source);
      }
    });
  }

  // ─── 빌드 ────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final drafts = _drafts;
    return PopScope<Object?>(
      // 미리보기에서 뒤로 가면 문장으로 돌아간다. 반쯤 저장된 게 있으면 그걸 들고 나간다.
      canPop: drafts == null && _partialTodos.isEmpty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _saving) return;
        if (_drafts != null) {
          _backToInput();
        } else {
          _leave();
        }
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        appBar: AppBar(
          backgroundColor: cs.surface,
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: IconButton(
            icon: Icon(Icons.arrow_back_ios_new,
                size: 18, color: cs.onSurface.withValues(alpha: 0.6)),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('한 줄로 기록',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  )),
              Text(_dateLabel(widget.date),
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.45),
                  )),
            ],
          ),
        ),
        body: SafeArea(
          child: drafts == null ? _buildInput(cs) : _buildPreview(cs, drafts),
        ),
      ),
    );
  }

  static String _dateLabel(DateTime d) {
    const weekdayKo = ['월', '화', '수', '목', '금', '토', '일'];
    return '${d.month}월 ${d.day}일 ${weekdayKo[d.weekday - 1]}요일';
  }

  // ─── 입력 단계 ───────────────────────────────────────────────────────────────
  Widget _buildInput(ColorScheme cs) {
    final caption = TextStyle(
      fontSize: 13,
      height: 1.55,
      color: cs.onSurface.withValues(alpha: 0.5),
    );
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            children: [
              TextField(
                key: const ValueKey('one-line-input'),
                controller: _controller,
                focusNode: _focus,
                autofocus: true,
                minLines: 3,
                maxLines: 6,
                // 하루치 한 줄로는 넉넉한 길이. 긴 글을 통째로 붙여 넣으면 미리보기가
                // 항목 수백 개를 그리다 멈춘다.
                maxLength: 500,
                keyboardType: TextInputType.multiline,
                style: TextStyle(
                    fontSize: 18, height: 1.45, color: cs.onSurface),
                decoration: InputDecoration(
                  hintText: kOneLineExample,
                  hintStyle: TextStyle(
                    fontSize: 18,
                    color: cs.onSurface.withValues(alpha: 0.28),
                  ),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  counterText: '',
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 20),
              Text('쉼표로 여러 개를 한 번에 적을 수 있어요.', style: caption),
              Text('겹치는 시간은 짧은 쪽이 긴 쪽을 잘라요 — 근무 중 헬스는 근무를 둘로 나눠요.',
                  style: caption),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Icon(Icons.lock_outline_rounded,
                        size: 14, color: cs.onSurface.withValues(alpha: 0.45)),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '적은 문장은 이 기기 안에서만 풀어요. 미리보기에서 확인하기 전에는 아무것도 저장하지 않아요.',
                      style: caption,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        _bottomBar(
          cs,
          child: FilledButton(
            key: const ValueKey('one-line-preview-button'),
            onPressed: _controller.text.trim().isEmpty ? null : _openPreview,
            style: _buttonStyle,
            child: const Text('미리보기'),
          ),
        ),
      ],
    );
  }

  static final _buttonStyle = FilledButton.styleFrom(
    minimumSize: const Size.fromHeight(48),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
  );

  Widget _bottomBar(ColorScheme cs, {String? note, required Widget child}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(
          top: BorderSide(color: Theme.of(context).dividerColor, width: 0.5),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (note != null) ...[
            Text(note,
                key: const ValueKey('one-line-status'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: cs.onSurface.withValues(alpha: 0.55),
                )),
            const SizedBox(height: 8),
          ],
          child,
        ],
      ),
    );
  }

  // ─── 미리보기 단계 ───────────────────────────────────────────────────────────
  Widget _buildPreview(ColorScheme cs, List<OneLineDraft> drafts) {
    final layouts = layoutDrafts(drafts, existing: _existingBlocks);
    final plan = buildSavePlan(drafts, layouts);
    final known = _knownTodos;
    final knownNames = {for (final t in known) t.text.trim()};

    // 플래너와 투두 목록은 "그날 목록에서 몇 번째인가"로 색을 정한다. 저장 뒤의 순서를
    // 미리 셈해서 같은 색을 보여 준다.
    final colorOf = <String, Color>{};
    var nextIndex = known.length;
    for (final d in drafts) {
      final name = d.name.trim();
      if (name.isEmpty || colorOf.containsKey(name)) continue;
      final at = known.indexWhere((t) => t.text.trim() == name);
      colorOf[name] = plannerColorAt(at != -1 ? at : nextIndex++);
    }
    Color colorFor(OneLineDraft d) =>
        colorOf[d.name.trim()] ?? cs.onSurface.withValues(alpha: 0.25);

    final unresolved = drafts.fold<int>(
        0, (n, d) => n + d.ranges.where((r) => r.chosen == null).length);
    final unnamed = drafts.where((d) => d.name.trim().isEmpty).length;
    final nothingNew = plan != null && plan.addsNothingTo(knownNames);

    final String note;
    if (drafts.isEmpty) {
      note = '기록할 항목이 없어요';
    } else if (unresolved > 0) {
      note = '시각을 정해야 하는 곳이 $unresolved개 남았어요';
    } else if (unnamed > 0) {
      note = '이름 없는 항목이 있어요';
    } else if (nothingNew) {
      note = '새로 기록할 것이 없어요';
    } else {
      final blocks = plan!.blockCount;
      note = blocks == 0
          ? '할 일 ${plan.todos.length}개'
          : '할 일 ${plan.todos.length}개 · 시간 블록 $blocks개';
    }
    final canSave = plan != null && !nothingNew && !_saving;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            children: [
              _sentenceCard(cs),
              const SizedBox(height: 18),
              _DayStrip(
                blocks: [
                  for (final ex in _existingBlocks)
                    (
                      range: ex.range,
                      color: _existingColor(ex.todoName, cs),
                      existing: true
                    ),
                  for (int i = 0; i < drafts.length; i++)
                    for (final b in layouts[i].blocks)
                      (range: b, color: colorFor(drafts[i]), existing: false),
                ],
              ),
              const SizedBox(height: 20),
              Text('이렇게 기록돼요',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface.withValues(alpha: 0.55),
                  )),
              const SizedBox(height: 8),
              for (int i = 0; i < drafts.length; i++)
                _itemCard(
                  cs,
                  index: i,
                  draft: drafts[i],
                  layout: layouts[i],
                  color: colorFor(drafts[i]),
                  isExistingTodo: knownNames.contains(drafts[i].name.trim()),
                ),
            ],
          ),
        ),
        _bottomBar(
          cs,
          note: note,
          child: FilledButton(
            key: const ValueKey('one-line-save-button'),
            onPressed: canSave ? () => _save(plan) : null,
            style: _buttonStyle,
            child: _saving
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: cs.onPrimary),
                  )
                : const Text('저장'),
          ),
        ),
      ],
    );
  }

  Color _existingColor(String todoName, ColorScheme cs) {
    final at =
        _existingTodos.indexWhere((t) => t.text.trim() == todoName);
    return at == -1 ? cs.onSurface.withValues(alpha: 0.25) : plannerColorAt(at);
  }

  Widget _sentenceCard(ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _controller.text.trim(),
              style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: cs.onSurface.withValues(alpha: 0.75),
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('one-line-edit-sentence'),
            onPressed: _saving ? null : _backToInput,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            child: const Text('문장 고치기'),
          ),
        ],
      ),
    );
  }

  Widget _itemCard(
    ColorScheme cs, {
    required int index,
    required OneLineDraft draft,
    required OneLineItemLayout layout,
    required Color color,
    required bool isExistingTodo,
  }) {
    final name = draft.name.trim();
    final faint = cs.onSurface.withValues(alpha: 0.45);
    final confirmed = draft.ranges.where((r) => r.chosen != null).toList();
    final pending = draft.ranges.where((r) => r.chosen == null).toList();

    final notes = <String>[
      for (final cut in layout.cuts)
        '${cut.byExisting ? '이미 기록된 ' : ''}${_withGwa(cut.byName)} 겹치는 '
            '${cut.range} 구간은 뺐어요',
      for (final ex in layout.overlapsExisting)
        '이미 기록된 ${ex.todoName} ${ex.range} 기록과 겹쳐요 — 기존 기록은 그대로 둬요',
      if (confirmed.isNotEmpty && layout.blocks.isEmpty)
        '다른 기록에 전부 가려져 남는 시간이 없어요',
      if (draft.ranges.isEmpty) '시각 없이 할 일만 추가해요',
    ];

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration:
                    BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  key: ValueKey('item-name-$index'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _saving ? null : () => _rename(draft),
                  child: Text(
                    name.isEmpty ? '이름을 적어주세요' : name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: name.isEmpty ? cs.error : cs.onSurface,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(isExistingTodo ? '있는 할 일에 추가' : '새 할 일',
                  style: TextStyle(fontSize: 12, color: faint)),
              IconButton(
                key: ValueKey('remove-item-$index'),
                tooltip: '이 항목 빼기',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 18, color: faint),
                onPressed: _saving
                    ? null
                    : () => setState(() => _drafts!.remove(draft)),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 20, right: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // 저장될 블록. 누르면 그 블록이 나온 구간을 다시 고른다.
                    for (final block in layout.blocks)
                      _timeChip(
                        cs,
                        label: '${formatClock(block.start)} ~ '
                            '${formatClock(block.end)}',
                        color: color,
                        onTap: () => _pickTimes(
                            draft,
                            confirmed.firstWhere(
                              (r) => r.chosen!.overlaps(block),
                              orElse: () => confirmed.first,
                            )),
                      ),
                    if (pending.isEmpty)
                      _ghostChip(
                        cs,
                        key: ValueKey('add-time-$index'),
                        label: draft.ranges.isEmpty ? '시각 넣기' : '시각 더하기',
                        onTap: () => _pickTimes(draft, null),
                      ),
                  ],
                ),
                for (final r in pending) _pendingRange(cs, index, draft, r),
                for (final n in notes)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(n,
                        style: TextStyle(
                            fontSize: 12, height: 1.4, color: faint)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 아직 확정되지 않은 구간 — 왜 그런지와 고칠 길을 보여 준다.
  Widget _pendingRange(
      ColorScheme cs, int index, OneLineDraft draft, OneLineDraftRange range) {
    final at = draft.ranges.indexOf(range);
    final String message;
    switch (range.issue) {
      case OneLineRangeIssue.ambiguous:
        message = '"${range.source}" — 오전인지 오후인지 골라주세요';
      case OneLineRangeIssue.incomplete:
        message = '"${range.source}" — 시각이 하나뿐이에요. 시작과 끝을 골라주세요';
      default:
        message = '"${range.source}" — 끝이 시작보다 일러요. 시각을 다시 골라주세요';
    }
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: cs.error.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(Icons.error_outline_rounded,
                    size: 15, color: cs.error),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(message,
                    style: TextStyle(
                        fontSize: 13, height: 1.4, color: cs.error)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (int c = 0; c < range.candidates.length; c++)
                _choiceChip(
                  cs,
                  key: ValueKey('candidate-$index-$at-$c'),
                  label: _candidateLabel(range.candidates[c]),
                  onTap: () =>
                      setState(() => range.chosen = range.candidates[c]),
                ),
              _choiceChip(
                cs,
                key: ValueKey('pick-time-$index-$at'),
                label: '직접 고르기',
                onTap: () => _pickTimes(draft, range),
              ),
              _choiceChip(
                cs,
                key: ValueKey('drop-time-$index-$at'),
                label: '시각 빼기',
                onTap: () => setState(() => draft.ranges.remove(range)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// "헬스와" / "근무와" / "수업과" — 받침에 맞춰 조사를 붙인다.
  static String _withGwa(String word) {
    if (word.isEmpty) return '다른 항목과';
    final code = word.codeUnitAt(word.length - 1);
    final hasFinal =
        code >= 0xAC00 && code <= 0xD7A3 && (code - 0xAC00) % 28 != 0;
    return '$word${hasFinal ? '과' : '와'}';
  }

  /// 후보를 오전/오후 말로 풀어 쓴다 — "07:00~09:00"만 보고는 왜 둘인지 알기 어렵다.
  static String _candidateLabel(MinuteRange r) {
    final startHalf = r.start < 720 ? '오전' : '오후';
    final endHalf = r.end <= 720 ? '오전' : '오후';
    final half = startHalf == endHalf ? startHalf : '$startHalf~$endHalf';
    return '$half ${formatClock(r.start)}~${formatClock(r.end)}';
  }

  Widget _timeChip(ColorScheme cs,
      {required String label, required Color color, VoidCallback? onTap}) {
    return GestureDetector(
      onTap: _saving ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: cs.onSurface.withValues(alpha: 0.85),
            )),
      ),
    );
  }

  Widget _ghostChip(ColorScheme cs,
      {Key? key, required String label, VoidCallback? onTap}) {
    return GestureDetector(
      key: key,
      onTap: _saving ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_rounded,
                size: 14, color: cs.onSurface.withValues(alpha: 0.45)),
            const SizedBox(width: 2),
            Text(label,
                style: TextStyle(
                  fontSize: 13,
                  color: cs.onSurface.withValues(alpha: 0.55),
                )),
          ],
        ),
      ),
    );
  }

  Widget _choiceChip(ColorScheme cs,
      {Key? key, required String label, VoidCallback? onTap}) {
    return GestureDetector(
      key: key,
      onTap: _saving ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: cs.error.withValues(alpha: 0.35)),
        ),
        child: Text(label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: cs.onSurface.withValues(alpha: 0.8),
            )),
      ),
    );
  }
}

/// 할 일 이름을 고치는 대화상자.
///
/// 상태를 가진 위젯으로 둔 이유: 입력 컨트롤러를 대화상자가 닫히는 애니메이션이 끝난 뒤에
/// 치워야 한다. 닫자마자 치우면 사라지는 중인 입력란이 치워진 컨트롤러를 건드린다.
class _RenameDialog extends StatefulWidget {
  final String initial;

  const _RenameDialog({required this.initial});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      backgroundColor: cs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text('할 일 이름',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      content: TextField(
        key: const ValueKey('one-line-rename-field'),
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        style: const TextStyle(fontSize: 15),
        decoration: const InputDecoration(hintText: '예: 근무'),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('취소',
              style: TextStyle(color: cs.onSurface.withValues(alpha: 0.5))),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('확인'),
        ),
      ],
    );
  }
}

typedef _StripBlock = ({MinuteRange range, Color color, bool existing});

/// 하루를 한 줄 띠로 보여 준다 — 잘린 결과(근무가 헬스 앞뒤로 나뉜 것)가 한눈에 보이게.
/// 플래너 그림을 흉내 낸 것이 아니라 확인용 요약이다. 이미 있던 기록은 흐리게 그린다.
class _DayStrip extends StatelessWidget {
  final List<_StripBlock> blocks;

  const _DayStrip({required this.blocks});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = TextStyle(
      fontSize: 12,
      color: cs.onSurface.withValues(alpha: 0.4),
    );
    return Column(
      children: [
        SizedBox(
          height: 26,
          width: double.infinity,
          child: CustomPaint(
            painter: _DayStripPainter(
              blocks: blocks,
              track: cs.onSurface.withValues(alpha: 0.06),
              tick: cs.onSurface.withValues(alpha: 0.14),
            ),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 16,
          child: Stack(
            children: [
              for (final h in const [0, 6, 12, 18, 24])
                Align(
                  alignment: FractionalOffset(h / 24, 0),
                  child: Text('$h', style: label),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DayStripPainter extends CustomPainter {
  final List<_StripBlock> blocks;
  final Color track;
  final Color tick;

  const _DayStripPainter({
    required this.blocks,
    required this.track,
    required this.tick,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const radius = Radius.circular(8);
    final full = RRect.fromRectAndRadius(Offset.zero & size, radius);
    canvas.drawRRect(full, Paint()..color = track);
    canvas.save();
    canvas.clipRRect(full);
    double x(int minute) => size.width * minute / (24 * 60);
    for (final b in blocks) {
      // 블록 사이에 1px 틈을 둬서 맞닿은 블록(근무·헬스·근무)이 한 덩어리로 안 보이게 한다.
      final rect = Rect.fromLTRB(
          x(b.range.start) + 0.5, 0, x(b.range.end) - 0.5, size.height);
      if (rect.width <= 0) continue;
      canvas.drawRect(
        rect,
        Paint()..color = b.color.withValues(alpha: b.existing ? 0.35 : 1.0),
      );
    }
    final tickPaint = Paint()
      ..color = tick
      ..strokeWidth = 1;
    for (final h in const [6, 12, 18]) {
      final at = x(h * 60);
      canvas.drawLine(Offset(at, 0), Offset(at, size.height), tickPaint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DayStripPainter old) =>
      old.blocks != blocks || old.track != track || old.tick != tick;
}
