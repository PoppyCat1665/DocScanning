import 'package:flutter/material.dart';

import '../models/scan_page.dart';
import '../services/document_storage_service.dart';
import '../services/offline_cleaner_service.dart';
import '../services/pdf_export_service.dart';
import '../services/vision_service.dart';
import 'edit_screen.dart';
import 'scanner_screen.dart';

class DocumentDetailScreen extends StatefulWidget {
  const DocumentDetailScreen({
    super.key,
    required this.document,
  });

  final ScannedDocument document;

  @override
  State<DocumentDetailScreen> createState() => _DocumentDetailScreenState();
}

class _DocumentDetailScreenState extends State<DocumentDetailScreen> {
  late ScannedDocument _doc;
  bool _isExporting = false;
  bool _isBatchProcessing = false;
  String _batchProgressLabel = '';

  @override
  void initState() {
    super.initState();
    _doc = widget.document;
  }

  Future<void> _editPage(int index) async {
    final updatedPage = await Navigator.of(context).push<ScanPage>(
      MaterialPageRoute(
        builder: (_) => EditScreen(page: _doc.pages[index]),
      ),
    );
    if (updatedPage != null && mounted) {
      final updatedPages = List<ScanPage>.from(_doc.pages);
      updatedPages[index] = updatedPage;
      final updatedDoc = _doc.copyWith(
        pages: updatedPages,
        updatedAt: DateTime.now(),
      );
      await DocumentStorageService.saveDocument(updatedDoc);
      if (mounted) setState(() => _doc = updatedDoc);
    }
  }

  Future<void> _applyFilterToAllPages(FilterPreset preset) async {
    if (_isBatchProcessing) return;
    setState(() {
      _isBatchProcessing = true;
      _batchProgressLabel = 'Applying ${preset.label} to all pages...';
    });

    try {
      final updatedPages = <ScanPage>[];
      for (int i = 0; i < _doc.pages.length; i++) {
        if (mounted) {
          setState(() {
            _batchProgressLabel =
                'Applying ${preset.label} (${i + 1}/${_doc.pages.length})...';
          });
        }
        final pg = _doc.pages[i];
        final filtered =
            await VisionService.applyFilter(pg.croppedBytes, preset);
        updatedPages.add(
          ScanPage(
            id: pg.id,
            originalBytes: pg.originalBytes,
            croppedBytes: pg.croppedBytes,
            displayBytes: filtered,
            preCleanBytes: null,
            handwritingMaskBytes: null,
            corners: pg.corners,
            activeFilter: preset,
            handwritingRemoved: false,
          ),
        );
      }

      final updatedDoc = _doc.copyWith(
        pages: updatedPages,
        updatedAt: DateTime.now(),
      );
      await DocumentStorageService.saveDocument(updatedDoc);
      if (mounted) setState(() => _doc = updatedDoc);
    } finally {
      if (mounted) setState(() => _isBatchProcessing = false);
    }
  }

  Future<void> _removeHandwritingOnAllPages() async {
    if (_isBatchProcessing) return;
    setState(() {
      _isBatchProcessing = true;
      _batchProgressLabel = 'Removing handwriting on all pages...';
    });

    try {
      final updatedPages = <ScanPage>[];
      for (int i = 0; i < _doc.pages.length; i++) {
        if (mounted) {
          setState(() {
            _batchProgressLabel =
                'Cleaning page ${i + 1}/${_doc.pages.length}...';
          });
        }
        final pg = _doc.pages[i];
        final preClean = pg.displayBytes;
        final cleanRes =
            await OfflineCleanerService.removeHandwriting(pg.croppedBytes);
        final finalDisplay = pg.activeFilter == FilterPreset.original
            ? cleanRes.cleanedBytes
            : await VisionService.applyFilter(
                cleanRes.cleanedBytes,
                pg.activeFilter,
              );

        updatedPages.add(
          pg.copyWith(
            preCleanBytes: preClean,
            displayBytes: finalDisplay,
            handwritingMaskBytes: cleanRes.maskBytes,
            handwritingRemoved: true,
          ),
        );
      }

      final updatedDoc = _doc.copyWith(
        pages: updatedPages,
        updatedAt: DateTime.now(),
      );
      await DocumentStorageService.saveDocument(updatedDoc);
      if (mounted) setState(() => _doc = updatedDoc);
    } finally {
      if (mounted) setState(() => _isBatchProcessing = false);
    }
  }

  Future<void> _addPages() async {
    final newPages = await Navigator.of(context).push<List<ScanPage>>(
      MaterialPageRoute(
        builder: (_) => const ScannerScreen(initialBatchMode: true),
      ),
    );
    if (newPages != null && newPages.isNotEmpty && mounted) {
      final updatedDoc = _doc.copyWith(
        pages: [..._doc.pages, ...newPages],
        updatedAt: DateTime.now(),
      );
      await DocumentStorageService.saveDocument(updatedDoc);
      if (mounted) setState(() => _doc = updatedDoc);
    }
  }

  Future<void> _deletePage(int index) async {
    if (_doc.pages.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('A document must have at least 1 page.'),
        ),
      );
      return;
    }
    final updatedPages = List<ScanPage>.from(_doc.pages)..removeAt(index);
    final updatedDoc = _doc.copyWith(
      pages: updatedPages,
      updatedAt: DateTime.now(),
    );
    await DocumentStorageService.saveDocument(updatedDoc);
    if (mounted) setState(() => _doc = updatedDoc);
  }

  Future<void> _renameDocument() async {
    final controller = TextEditingController(text: _doc.title);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Document'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Document name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (newName != null && newName.isNotEmpty && mounted) {
      final updatedDoc = _doc.copyWith(
        title: newName,
        updatedAt: DateTime.now(),
      );
      await DocumentStorageService.saveDocument(updatedDoc);
      if (mounted) setState(() => _doc = updatedDoc);
    }
  }

  Future<void> _exportPdf() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      await PdfExportService.exportAndSharePdf(_doc.pages);
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF12161C),
        title: GestureDetector(
          onTap: _renameDocument,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  _doc.title,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.edit_outlined, size: 16, color: Colors.white54),
            ],
          ),
        ),
        actions: [
          IconButton(
            onPressed: _isBatchProcessing ? null : _addPages,
            icon: const Icon(Icons.add_a_photo_rounded),
            tooltip: 'Add Pages',
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(
              onPressed: (_isExporting || _isBatchProcessing) ? null : _exportPdf,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00E5FF),
                foregroundColor: Colors.black,
              ),
              icon: _isExporting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black,
                      ),
                    )
                  : const Icon(Icons.picture_as_pdf_rounded, size: 18),
              label: const Text(
                'PDF',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Document-wide lighting & handwriting toolbar
              Container(
                color: const Color(0xFF161B22),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const Text(
                        'All Pages:',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                      for (final preset in FilterPreset.values) ...[
                        ActionChip(
                          label: Text(preset.label),
                          onPressed: _isBatchProcessing
                              ? null
                              : () => _applyFilterToAllPages(preset),
                        ),
                        const SizedBox(width: 6),
                      ],
                      ActionChip(
                        avatar: const Icon(
                          Icons.cleaning_services_rounded,
                          size: 16,
                          color: Color(0xFF00E676),
                        ),
                        label: const Text('Clean Handwriting'),
                        onPressed: _isBatchProcessing
                            ? null
                            : _removeHandwritingOnAllPages,
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _doc.pages.length,
                  itemBuilder: (context, index) {
                    final page = _doc.pages[index];
                    return Card(
                      color: const Color(0xFF161B22),
                      margin: const EdgeInsets.only(bottom: 14),
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: Color(0xFF262D38)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AspectRatio(
                            aspectRatio: 0.75,
                            child: GestureDetector(
                              onTap: () => _editPage(index),
                              child: Image.memory(
                                page.displayBytes,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            ),
                          ),
                          Container(
                            color: const Color(0xFF12161C),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Text(
                                  'Page ${index + 1}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white10,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    page.activeFilter.label,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 10,
                                    ),
                                  ),
                                ),
                                if (page.handwritingRemoved) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF00E676)
                                          .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      'Cleaned',
                                      style: TextStyle(
                                        color: Color(0xFF00E676),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                                const Spacer(),
                                TextButton.icon(
                                  onPressed: () => _editPage(index),
                                  icon:
                                      const Icon(Icons.tune_rounded, size: 18),
                                  label: const Text('Edit / Annotate'),
                                ),
                                IconButton(
                                  onPressed: () => _deletePage(index),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: Colors.redAccent,
                                    size: 20,
                                  ),
                                  tooltip: 'Delete page',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          if (_isBatchProcessing)
            Container(
              color: Colors.black54,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: Color(0xFF00E5FF)),
                    const SizedBox(height: 12),
                    Text(
                      _batchProgressLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
