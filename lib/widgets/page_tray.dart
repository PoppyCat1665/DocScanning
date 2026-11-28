import 'package:flutter/material.dart';

import '../models/scan_page.dart';

/// Multi-page document tray at the bottom of the scanner screen.
/// Supports reordering, deleting, tapping to edit, and exporting as PDF.
class PageTray extends StatelessWidget {
  const PageTray({
    super.key,
    required this.pages,
    required this.onSelectPage,
    required this.onDeletePage,
    required this.onReorderPages,
    required this.onExportPdf,
    this.isExporting = false,
  });

  final List<ScanPage> pages;
  final void Function(int index) onSelectPage;
  final void Function(int index) onDeletePage;
  final void Function(int oldIndex, int newIndex) onReorderPages;
  final VoidCallback onExportPdf;
  final bool isExporting;

  @override
  Widget build(BuildContext context) {
    if (pages.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      height: 108,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF12161C).withOpacity(0.94),
        border: const Border(
          top: BorderSide(color: Color(0xFF262D38), width: 1),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: pages.length,
              onReorder: onReorderPages,
              proxyDecorator: (child, index, animation) => Material(
                color: Colors.transparent,
                child: child,
              ),
              itemBuilder: (context, index) {
                final page = pages[index];
                return Container(
                  key: ValueKey(page.id),
                  width: 64,
                  margin: const EdgeInsets.only(right: 10),
                  child: Stack(
                    children: [
                      GestureDetector(
                        onTap: () => onSelectPage(index),
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: page.handwritingRemoved
                                  ? const Color(0xFF00E676)
                                  : Colors.white24,
                              width: 1.5,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6.5),
                            child: Image.memory(
                              page.displayBytes,
                              fit: BoxFit.cover,
                              width: 64,
                              height: 92,
                              gaplessPlayback: true,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 4,
                        left: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '${index + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: GestureDetector(
                          onTap: () => onDeletePage(index),
                          child: Container(
                            width: 20,
                            height: 20,
                            decoration: const BoxDecoration(
                              color: Colors.black87,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.close,
                              size: 13,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: isExporting ? null : onExportPdf,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF00E5FF),
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: isExporting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.black,
                    ),
                  )
                : const Icon(Icons.picture_as_pdf_rounded, size: 18),
            label: Text(
              'PDF (${pages.length})',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
