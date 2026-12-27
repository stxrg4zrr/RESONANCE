import 'package:flutter/material.dart';

import '../theme.dart';

/// Tape Eater style sort pop-up: a small dark card that opens right under the
/// filter button (not a bottom sheet). The chosen field has an accent check,
/// the last row is the direction (arrow up = Ascending, arrow down =
/// Descending); tapping it flips the direction.
Future<void> showSortMenu(
  BuildContext anchor, {
  required List<String> labels,
  required int selected,
  required bool descending,
  required ValueChanged<int> onPick,
  required ValueChanged<bool> onDirection,
}) async {
  const double w = 164;
  final box = anchor.findRenderObject() as RenderBox;
  final overlay =
      Navigator.of(anchor).overlay!.context.findRenderObject() as RenderBox;
  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  final top = topLeft.dy + box.size.height;
  final left = overlay.size.width - 12 - w;

  Widget row(IconData? icon, String text) => SizedBox(
        width: w,
        child: Row(
          children: [
            const SizedBox(width: 14),
            SizedBox(
              width: 24,
              child: icon == null ? null : Icon(icon, size: 22, color: kChipOrange),
            ),
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: kPoppins,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      );

  final picked = await showMenu<int>(
    context: anchor,
    position: RelativeRect.fromLTRB(
        left, top, overlay.size.width - left - w, overlay.size.height - top),
    color: const Color(0xFF1F1F27),
    surfaceTintColor: Colors.transparent,
    elevation: 8,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    menuPadding: EdgeInsets.zero,
    items: [
      for (var i = 0; i < labels.length; i++)
        PopupMenuItem<int>(
          value: i,
          height: 48,
          padding: EdgeInsets.zero,
          child: row(i == selected ? Icons.check_rounded : null, labels[i]),
        ),
      PopupMenuItem<int>(
        value: -1,
        height: 48,
        padding: EdgeInsets.zero,
        child: row(descending ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
            descending ? 'Descending' : 'Ascending'),
      ),
    ],
  );
  if (picked == null) return;
  if (picked == -1) {
    onDirection(!descending);
  } else {
    onPick(picked);
  }
}
