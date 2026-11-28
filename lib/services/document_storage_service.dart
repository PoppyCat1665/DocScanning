import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/scan_page.dart';

class ScannedDocument {
  ScannedDocument({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.pages,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ScanPage> pages;

  ScannedDocument copyWith({
    String? title,
    DateTime? updatedAt,
    List<ScanPage>? pages,
  }) {
    return ScannedDocument(
      id: id,
      title: title ?? this.title,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      pages: pages ?? this.pages,
    );
  }
}

/// Persists scanned documents and their page images locally on-device.
class DocumentStorageService {
  static Future<Directory> _rootDir() async {
    final docsDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docsDir.path, 'docscanning_library'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<List<ScannedDocument>> loadAll() async {
    final root = await _rootDir();
    final indexFile = File(p.join(root.path, 'index.json'));
    if (!await indexFile.exists()) return [];

    try {
      final raw = jsonDecode(await indexFile.readAsString()) as List<dynamic>;
      final docs = <ScannedDocument>[];

      for (final item in raw) {
        final map = item as Map<String, dynamic>;
        final docId = map['id'] as String;
        final docDir = Directory(p.join(root.path, docId));
        if (!await docDir.exists()) continue;

        final pagesJson = (map['pages'] as List<dynamic>? ?? []);
        final pages = <ScanPage>[];
        for (final pItem in pagesJson) {
          final pMap = pItem as Map<String, dynamic>;
          final pageId = pMap['id'] as String;
          final displayFile = File(p.join(docDir.path, '${pageId}_display.png'));
          if (!await displayFile.exists()) continue;

          final displayBytes = await displayFile.readAsBytes();
          final origFile = File(p.join(docDir.path, '${pageId}_orig.png'));
          final cropFile = File(p.join(docDir.path, '${pageId}_crop.png'));
          final preCleanFile = File(p.join(docDir.path, '${pageId}_preclean.png'));
          final maskFile = File(p.join(docDir.path, '${pageId}_mask.png'));

          final filterName = pMap['activeFilter'] as String? ?? 'smartColor';
          final activeFilter = FilterPreset.values.firstWhere(
            (f) => f.name == filterName,
            orElse: () => FilterPreset.smartColor,
          );

          pages.add(
            ScanPage(
              id: pageId,
              originalBytes: await origFile.exists()
                  ? await origFile.readAsBytes()
                  : displayBytes,
              croppedBytes: await cropFile.exists()
                  ? await cropFile.readAsBytes()
                  : displayBytes,
              displayBytes: displayBytes,
              preCleanBytes: await preCleanFile.exists()
                  ? await preCleanFile.readAsBytes()
                  : null,
              handwritingMaskBytes:
                  await maskFile.exists() ? await maskFile.readAsBytes() : null,
              corners: const [],
              activeFilter: activeFilter,
              handwritingRemoved: pMap['handwritingRemoved'] as bool? ?? false,
            ),
          );
        }

        if (pages.isNotEmpty) {
          docs.add(
            ScannedDocument(
              id: docId,
              title: map['title'] as String? ?? 'Scanned Document',
              createdAt: DateTime.tryParse(map['createdAt'] as String? ?? '') ??
                  DateTime.now(),
              updatedAt: DateTime.tryParse(map['updatedAt'] as String? ?? '') ??
                  DateTime.now(),
              pages: pages,
            ),
          );
        }
      }

      docs.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return docs;
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveDocument(ScannedDocument doc) async {
    final root = await _rootDir();
    final docDir = Directory(p.join(root.path, doc.id));
    if (!await docDir.exists()) {
      await docDir.create(recursive: true);
    }

    for (final page in doc.pages) {
      await File(p.join(docDir.path, '${page.id}_orig.png'))
          .writeAsBytes(page.originalBytes, flush: true);
      await File(p.join(docDir.path, '${page.id}_crop.png'))
          .writeAsBytes(page.croppedBytes, flush: true);
      await File(p.join(docDir.path, '${page.id}_display.png'))
          .writeAsBytes(page.displayBytes, flush: true);

      final preCleanFile = File(p.join(docDir.path, '${page.id}_preclean.png'));
      if (page.preCleanBytes != null) {
        await preCleanFile.writeAsBytes(page.preCleanBytes!, flush: true);
      } else if (await preCleanFile.exists()) {
        await preCleanFile.delete();
      }

      final maskFile = File(p.join(docDir.path, '${page.id}_mask.png'));
      if (page.handwritingMaskBytes != null) {
        await maskFile.writeAsBytes(page.handwritingMaskBytes!, flush: true);
      } else if (await maskFile.exists()) {
        await maskFile.delete();
      }
    }

    final existing = await loadAll();
    final updated = [
      doc,
      ...existing.where((d) => d.id != doc.id),
    ];
    await _writeIndex(root, updated);
  }

  static Future<void> deleteDocument(String docId) async {
    final root = await _rootDir();
    final docDir = Directory(p.join(root.path, docId));
    if (await docDir.exists()) {
      await docDir.delete(recursive: true);
    }
    final existing = await loadAll();
    await _writeIndex(root, existing.where((d) => d.id != docId).toList());
  }

  static Future<void> _writeIndex(
    Directory root,
    List<ScannedDocument> docs,
  ) async {
    final encoded = jsonEncode(
      docs
          .map((d) => {
                'id': d.id,
                'title': d.title,
                'createdAt': d.createdAt.toIso8601String(),
                'updatedAt': d.updatedAt.toIso8601String(),
                'pages': d.pages
                    .map((pg) => {
                          'id': pg.id,
                          'activeFilter': pg.activeFilter.name,
                          'handwritingRemoved': pg.handwritingRemoved,
                        })
                    .toList(),
              })
          .toList(),
    );
    await File(p.join(root.path, 'index.json'))
        .writeAsString(encoded, flush: true);
  }
}
