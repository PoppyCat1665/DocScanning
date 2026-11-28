import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/scan_page.dart';
import '../services/document_storage_service.dart';
import '../services/pdf_export_service.dart';
import '../services/update_service.dart';
import '../services/vision_service.dart';
import 'crop_screen.dart';
import 'document_detail_screen.dart';
import 'scanner_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final ImagePicker _picker = ImagePicker();
  List<ScannedDocument> _documents = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadDocuments();
    _checkAutoUpdate();
  }

  Future<void> _loadDocuments() async {
    final docs = await DocumentStorageService.loadAll();
    if (mounted) {
      setState(() {
        _documents = docs;
        _isLoading = false;
      });
    }
  }

  Future<void> _checkAutoUpdate({bool showNoUpdateMessage = false}) async {
    final update = await UpdateService.checkForUpdate();
    if (!mounted) return;

    if (update == null) {
      if (showNoUpdateMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('DocScanning is up to date (v${UpdateService.currentVersion}).'),
          ),
        );
      }
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Update Available (v${update.latestVersion})'),
        content: Text(
          update.releaseNotes.isEmpty
              ? 'A new version of DocScanning is available on GitHub.'
              : update.releaseNotes,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Later'),
          ),
          FilledButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              await UpdateService.openDownloadUrl(update.downloadUrl);
            },
            icon: const Icon(Icons.download_rounded),
            label: const Text('Download APK'),
          ),
        ],
      ),
    );
  }

  Future<void> _startScan() async {
    final scannedPages = await Navigator.of(context).push<List<ScanPage>>(
      MaterialPageRoute(
        builder: (_) => const ScannerScreen(),
      ),
    );
    if (scannedPages != null && scannedPages.isNotEmpty && mounted) {
      await _saveNewDocument(scannedPages);
    }
  }

  Future<void> _importFromGallery() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;

    final bytes = await picked.readAsBytes();
    final detected = await VisionService.detectPaperCorners(bytes);
    if (!mounted) return;

    final page = await Navigator.of(context).push<ScanPage>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          originalBytes: bytes,
          initialCorners: detected.corners,
        ),
      ),
    );

    if (page != null && mounted) {
      await _saveNewDocument([page]);
    }
  }

  Future<void> _saveNewDocument(List<ScanPage> pages) async {
    final now = DateTime.now();
    final doc = ScannedDocument(
      id: now.microsecondsSinceEpoch.toString(),
      title:
          'Scan ${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
      createdAt: now,
      updatedAt: now,
      pages: pages,
    );
    await DocumentStorageService.saveDocument(doc);
    await _loadDocuments();
    if (!mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DocumentDetailScreen(document: doc),
      ),
    );
    await _loadDocuments();
  }

  Future<void> _openDocument(ScannedDocument doc) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DocumentDetailScreen(document: doc),
      ),
    );
    await _loadDocuments();
  }

  Future<void> _deleteDocument(ScannedDocument doc) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Document?'),
        content: Text('Delete "${doc.title}" (${doc.pages.length} pages)?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await DocumentStorageService.deleteDocument(doc.id);
      await _loadDocuments();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF12161C),
        title: Row(
          children: [
            const Icon(
              Icons.document_scanner_rounded,
              color: Color(0xFF00E5FF),
              size: 24,
            ),
            const SizedBox(width: 10),
            const Text(
              'DocScanning',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF00E676).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: const Color(0xFF00E676).withValues(alpha: 0.5),
                ),
              ),
              child: const Text(
                'OFFLINE',
                style: TextStyle(
                  color: Color(0xFF00E676),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _importFromGallery,
            icon: const Icon(Icons.photo_library_rounded),
            tooltip: 'Import from Gallery',
          ),
          IconButton(
            onPressed: () => _checkAutoUpdate(showNoUpdateMessage: true),
            icon: const Icon(Icons.system_update_rounded),
            tooltip: 'Check for Updates',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF00E5FF)),
            )
          : _documents.isEmpty
              ? _buildEmptyState()
              : RefreshIndicator(
                  onRefresh: _loadDocuments,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
                    itemCount: _documents.length,
                    itemBuilder: (context, index) {
                      final doc = _documents[index];
                      return _DocumentCard(
                        document: doc,
                        onOpen: () => _openDocument(doc),
                        onExportPdf: () =>
                            PdfExportService.exportAndSharePdf(doc.pages),
                        onDelete: () => _deleteDocument(doc),
                      );
                    },
                  ),
                ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _startScan,
        backgroundColor: const Color(0xFF00E5FF),
        foregroundColor: Colors.black,
        icon: const Icon(Icons.camera_alt_rounded),
        label: const Text(
          'Scan Document',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.description_outlined,
              size: 72,
              color: Colors.white.withValues(alpha: 0.25),
            ),
            const SizedBox(height: 16),
            const Text(
              'No Scanned Documents Yet',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Scan worksheets, forms, or notes 100% offline. Remove handwriting, annotate, and export to PDF.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60, fontSize: 13),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _startScan,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF00E5FF),
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 14,
                    ),
                  ),
                  icon: const Icon(Icons.camera_alt_rounded),
                  label: const Text(
                    'Start Scanning',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: _importFromGallery,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                  ),
                  icon: const Icon(Icons.photo_library_rounded),
                  label: const Text('Import'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    required this.document,
    required this.onOpen,
    required this.onExportPdf,
    required this.onDelete,
  });

  final ScannedDocument document;
  final VoidCallback onOpen;
  final VoidCallback onExportPdf;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final thumbBytes = document.pages.first.displayBytes;
    final dateStr =
        '${document.updatedAt.year}-${document.updatedAt.month.toString().padLeft(2, '0')}-${document.updatedAt.day.toString().padLeft(2, '0')}';

    return Card(
      color: const Color(0xFF161B22),
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF262D38)),
      ),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(
                  thumbBytes,
                  width: 60,
                  height: 80,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${document.pages.length} ${document.pages.length == 1 ? 'page' : 'pages'} • $dateStr',
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: onOpen,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.edit_rounded, size: 15),
                          label: const Text(
                            'Edit',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: onExportPdf,
                          icon: const Icon(
                            Icons.picture_as_pdf_rounded,
                            size: 20,
                            color: Color(0xFF00E5FF),
                          ),
                          tooltip: 'Export PDF',
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          onPressed: onDelete,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: Colors.redAccent,
                          ),
                          tooltip: 'Delete',
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
