import 'dart:convert';
import 'dart:typed_data';

/// كاتب PDF بسيط يضمّن صور JPEG كما هي (DCTDecode) صفحة لكل صورة.
/// [pages] قائمة (بايتات JPEG، العرض، الارتفاع).
Uint8List buildPdf(List<(Uint8List, int, int)> pages) {
  final out = BytesBuilder();
  final offsets = <int>[];
  void write(String s) => out.add(ascii.encode(s));

  write('%PDF-1.4\n');
  // كائنات: 1 كتالوج، 2 صفحات، ثم لكل صفحة: صفحة/محتوى/صورة.
  final pageObjectIds = <int>[];
  var nextId = 3;
  final objects = <int, void Function()>{};

  for (final (bytes, width, height) in pages) {
    final pageId = nextId++;
    final contentId = nextId++;
    final imageId = nextId++;
    pageObjectIds.add(pageId);
    final w = width <= 0 ? 800 : width;
    final h = height <= 0 ? 1200 : height;
    objects[pageId] = () {
      write('$pageId 0 obj\n<< /Type /Page /Parent 2 0 R '
          '/MediaBox [0 0 $w $h] /Contents $contentId 0 R '
          '/Resources << /XObject << /Im0 $imageId 0 R >> >> >>\nendobj\n');
    };
    objects[contentId] = () {
      final stream = 'q $w 0 0 $h 0 0 cm /Im0 Do Q';
      write('$contentId 0 obj\n<< /Length ${stream.length} >>\n'
          'stream\n$stream\nendstream\nendobj\n');
    };
    objects[imageId] = () {
      write('$imageId 0 obj\n<< /Type /XObject /Subtype /Image '
          '/Width $w /Height $h /ColorSpace /DeviceRGB '
          '/BitsPerComponent 8 /Filter /DCTDecode '
          '/Length ${bytes.length} >>\nstream\n');
      out.add(bytes);
      write('\nendstream\nendobj\n');
    };
  }

  objects[1] = () {
    write('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
  };
  objects[2] = () {
    final kids = pageObjectIds.map((id) => '$id 0 R').join(' ');
    write('2 0 obj\n<< /Type /Pages /Kids [$kids] '
        '/Count ${pageObjectIds.length} >>\nendobj\n');
  };

  final ids = objects.keys.toList()..sort();
  for (final id in ids) {
    while (offsets.length < id) {
      offsets.add(0);
    }
    offsets[id - 1] = out.length;
    objects[id]!();
  }
  final xrefPos = out.length;
  final count = ids.length + 1;
  write('xref\n0 $count\n');
  write('0000000000 65535 f \n');
  for (var i = 1; i < count; i++) {
    write('${offsets[i - 1].toString().padLeft(10, '0')} 00000 n \n');
  }
  write('trailer\n<< /Size $count /Root 1 0 R >>\n'
      'startxref\n$xrefPos\n%%EOF\n');
  return out.toBytes();
}
