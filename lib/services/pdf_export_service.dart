import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../models/scan_page.dart';

/// 100% offline multi-page PDF generator & local share helper.
class PdfExportService {
  static Future<File> generatePdf(List<ScanPage> pages) async {
    final doc = pw.Document(
      title: 'DocScanning Document',
      creator: 'DocScanning (Offline)',
    );

    for (final page in pages) {
      final image = pw.MemoryImage(page.displayBytes);
      final format = switch (page.pageSize) {
        PageSizePreset.a4 || PageSizePreset.auto => PdfPageFormat.a4,
        PageSizePreset.a3 => PdfPageFormat.a3,
        PageSizePreset.letter => PdfPageFormat.letter,
        PageSizePreset.legal => PdfPageFormat.legal,
      };
      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: const pw.EdgeInsets.all(16),
          build: (context) => pw.Center(
            child: pw.Image(image, fit: pw.BoxFit.contain),
          ),
        ),
      );
    }

    final dir = await getTemporaryDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final file = File(p.join(dir.path, 'DocScanning_$timestamp.pdf'));
    await file.writeAsBytes(await doc.save(), flush: true);
    return file;
  }

  static Future<void> exportAndSharePdf(List<ScanPage> pages) async {
    if (pages.isEmpty) return;
    final pdfFile = await generatePdf(pages);
    await Share.shareXFiles(
      [XFile(pdfFile.path, mimeType: 'application/pdf')],
      subject: 'DocScanning (${pages.length} ${pages.length == 1 ? 'page' : 'pages'})',
    );
  }
}
